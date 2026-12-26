import XCTest
@testable import VoxCoreCore

@MainActor
final class MCPServerTests: XCTestCase {
    private var tmpDir: URL!
    private var state: AppState!

    override func setUp() async throws {
        tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("voxcore-mcp-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        state = AppState(dataDirectoryOverride: tmpDir, startEngineAndServer: false)
    }

    override func tearDown() async throws {
        state = nil
        if let dir = tmpDir { try? FileManager.default.removeItem(at: dir) }
    }

    private func rpc(_ obj: [String: Any]) async throws -> [String: Any]? {
        let data = try JSONSerialization.data(withJSONObject: obj)
        guard let reply = await VoxCoreMCPServer.handleRequest(state: state, body: data) else {
            return nil
        }
        return try JSONSerialization.jsonObject(with: reply) as? [String: Any]
    }

    private func callTool(_ name: String, args: [String: Any] = [:]) async throws -> (json: [String: Any], isError: Bool) {
        let resp = try await rpc([
            "jsonrpc": "2.0",
            "id": 100,
            "method": "tools/call",
            "params": ["name": name, "arguments": args]
        ])
        let result = try XCTUnwrap(resp?["result"] as? [String: Any])
        let isError = (result["isError"] as? Bool) ?? false
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        let text = try XCTUnwrap(content.first?["text"] as? String)
        let parsed = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
        return (parsed, isError)
    }

    func testInitializeListToolsAndErrorHandling() async throws {
        // Parse error
        let bad = await VoxCoreMCPServer.handleRequest(state: state, body: Data("{not json".utf8))
        let badObj = try JSONSerialization.jsonObject(with: try XCTUnwrap(bad)) as? [String: Any]
        XCTAssertEqual((badObj?["error"] as? [String: Any])?["code"] as? Int, -32700)

        // Initialize
        let initResp = try await rpc([
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": ["protocolVersion": "2025-03-26"]
        ])
        let serverInfo = ((initResp?["result"] as? [String: Any])?["serverInfo"] as? [String: Any])
        XCTAssertEqual(serverInfo?["name"] as? String, "voxcore")

        // Notification returns nil (HTTP 202)
        let notif = try await rpc(["jsonrpc": "2.0", "method": "notifications/initialized"])
        XCTAssertNil(notif)

        // Ping
        let ping = try await rpc(["jsonrpc": "2.0", "id": 2, "method": "ping"])
        XCTAssertNotNil(ping?["result"])

        // Unknown method -> -32601
        let unk = try await rpc(["jsonrpc": "2.0", "id": 3, "method": "bogus/method"])
        XCTAssertEqual((unk?["error"] as? [String: Any])?["code"] as? Int, -32601)

        // tools/list returns >= 40 complete schemas
        let listResp = try await rpc(["jsonrpc": "2.0", "id": 4, "method": "tools/list"])
        let tools = try XCTUnwrap((listResp?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(tools.count, 40)
        for t in tools {
            XCTAssertNotNil(t["name"] as? String)
            XCTAssertNotNil(t["description"] as? String)
            XCTAssertNotNil(t["inputSchema"] as? [String: Any])
        }

        // Unknown tool -> isError true
        let (_, isErr) = try await callTool("definitely_does_not_exist")
        XCTAssertTrue(isErr)
    }

    func testFullMonitorTapDSPPresetPluginAndPreferencesFlow() async throws {
        // 1. State / meters / devices / latency
        let (st, e1) = try await callTool("get_state")
        XCTAssertFalse(e1)
        XCTAssertEqual(st["app"] as? String, "VoxCore")

        let (_, e2) = try await callTool("get_meters", args: ["includeSpectrum": true])
        XCTAssertFalse(e2)

        let (devs, e3) = try await callTool("list_devices")
        XCTAssertFalse(e3)
        XCTAssertNotNil(devs["inputs"])

        let (lat, e4) = try await callTool("get_latency_breakdown")
        XCTAssertFalse(e4)
        XCTAssertNotNil(lat["monitorTotalMs"])

        // 2. Monitor tap mode + independent monitor gainDb
        let (tapRes, e5) = try await callTool("set_monitor_tap_mode", args: [
            "mode": "lowLatencyPlugins",
            "monitorGainDb": -6.0,
            "mutedMonitor": false
        ])
        XCTAssertFalse(e5)
        XCTAssertEqual(tapRes["monitorTapMode"] as? String, "lowLatencyPlugins")
        XCTAssertEqual(try XCTUnwrap(tapRes["monitorGainDb"] as? Double), -6.0, accuracy: 0.2)
        XCTAssertEqual(state.channels[0].monitorTapMode, .lowLatencyPlugins)
        XCTAssertEqual(state.channels[0].streamVolume, 1.0, accuracy: 1e-4, "Stream volume must remain independent")

        // 3. Full DSP tuning
        let (_, e6) = try await callTool("set_dsp", args: [
            "hpfFreqHz": 95,
            "gateThresholdDb": -42,
            "compRatio": 4.0,
            "deesserMaxCutDb": 7.5,
            "limiterCeilingDb": -1.5,
            "voiceIsolationEnabled": true,
            "voiceIsolationStrength": 0.72,
            "eqBands": [["id": 1, "gainDb": -3.5, "freqHz": 260]]
        ])
        XCTAssertFalse(e6)
        let (dspOut, e7) = try await callTool("get_dsp")
        XCTAssertFalse(e7)
        let dsp = try XCTUnwrap(dspOut["dsp"] as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(dsp["hpfFreqHz"] as? Double), 95, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(dsp["compRatio"] as? Double), 4.0, accuracy: 0.1)

        // 4. Presets CRUD
        let (_, e8) = try await callTool("save_preset", args: ["name": "MCP Night Voice", "tag": "Test"])
        XCTAssertFalse(e8)
        let (presetsRes, _) = try await callTool("list_presets")
        let presetNames = ((presetsRes["presets"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
        XCTAssertTrue(presetNames.contains("MCP Night Voice"))

        let (_, e9) = try await callTool("load_preset", args: ["preset": "Raw Bypass"])
        XCTAssertFalse(e9)
        XCTAssertTrue(state.channels[0].dsp.bypassAll)

        let (_, e10) = try await callTool("load_preset", args: ["preset": "MCP Night Voice"])
        XCTAssertFalse(e10)
        XCTAssertFalse(state.channels[0].dsp.bypassAll)
        XCTAssertEqual(state.channels[0].dsp.hpfFreqHz, 95, accuracy: 0.1)

        let (_, e11) = try await callTool("delete_preset", args: ["preset": "MCP Night Voice"])
        XCTAssertFalse(e11)

        // 5. Voice Lab list & preferences & driver status
        let (vl, e12) = try await callTool("voice_lab_list_recordings")
        XCTAssertFalse(e12)
        XCTAssertEqual(vl["count"] as? Int, 0)

        let (prefs, e13) = try await callTool("set_preferences", args: ["autoCheckUpdates": false])
        XCTAssertFalse(e13)
        XCTAssertEqual((prefs["preferences"] as? [String: Any])?["autoCheckUpdates"] as? Bool, false)

        let (_, e14) = try await callTool("manage_driver", args: ["action": "status"])
        XCTAssertFalse(e14)

        // 6. Live AUSoundIsolation parameter inspection & set via MCP (without starting CoreAudio hardware)
        let iso = HostedPluginInstance(slotID: "ane-iso", info: PluginScanner.appleSoundIsolationPlugin(), bypassed: false)
        let loaded = await iso.load(sampleRate: 48000, maxFrames: 1024)
        XCTAssertTrue(loaded)
        let rt = ChannelRuntime(model: state.channels[0], sampleRate: 48000)
        rt.setVoiceIsolationPlugin(iso)
        state.engine.registerRuntimeForTesting(rt)

        let (params, e15) = try await callTool("get_plugin_parameters", args: ["slotId": "ane-iso"])
        XCTAssertFalse(e15)
        XCTAssertFalse(((params["parameters"] as? [[String: Any]]) ?? []).isEmpty)

        let (setRes, e16) = try await callTool("set_plugin_parameter", args: [
            "slotId": "ane-iso",
            "address": 0,
            "value": 64.0
        ])
        XCTAssertFalse(e16)
        let updatedParam = try XCTUnwrap(setRes["parameter"] as? [String: Any])
        XCTAssertEqual(try XCTUnwrap(updatedParam["value"] as? Double), 64.0, accuracy: 0.2)
        iso.unload()
    }
}
