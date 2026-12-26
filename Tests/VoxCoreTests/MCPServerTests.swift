import XCTest
import Darwin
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
        XCTAssertEqual(serverInfo?["name"] as? String, "powerwave")

        // Notification returns nil (HTTP 202)
        let notif = try await rpc(["jsonrpc": "2.0", "method": "notifications/initialized"])
        XCTAssertNil(notif)

        // Ping
        let ping = try await rpc(["jsonrpc": "2.0", "id": 2, "method": "ping"])
        XCTAssertNotNil(ping?["result"])

        // Unknown method -> -32601
        let unk = try await rpc(["jsonrpc": "2.0", "id": 3, "method": "bogus/method"])
        XCTAssertEqual((unk?["error"] as? [String: Any])?["code"] as? Int, -32601)

        // tools/list returns >= 50 complete schemas
        let listResp = try await rpc(["jsonrpc": "2.0", "id": 4, "method": "tools/list"])
        let tools = try XCTUnwrap((listResp?["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(tools.count, 50)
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
        XCTAssertEqual(st["app"] as? String, "PowerWave")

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

    func testMCPV14RelativeLinkMultiAppAndMicrophoneLibrary() async throws {
        // 1. Microphone library list & select
        let (mics, e1) = try await callTool("list_microphones")
        XCTAssertFalse(e1)
        XCTAssertEqual(mics["count"] as? Int, 20)

        let (selRes, e2) = try await callTool("select_microphone", args: [
            "micId": "ev-re20",
            "applyPreset": true
        ])
        XCTAssertFalse(e2)
        XCTAssertEqual(selRes["micProfileId"] as? String, "ev-re20")
        XCTAssertEqual(state.channels[0].micProfileID, "ev-re20")
        XCTAssertEqual(state.channels[0].dsp.hpfFreqHz, 75, accuracy: 0.1)

        // 2. Multi-app channel create & update via bundleIds
        let (addRes, e3) = try await callTool("add_channel", args: [
            "kind": "appTap",
            "name": "Music",
            "bundleIds": ["com.spotify.client", "com.apple.Music"]
        ])
        XCTAssertFalse(e3)
        let cid = try XCTUnwrap(addRes["channelId"] as? String)
        XCTAssertEqual(addRes["bundleIDs"] as? [String], ["com.spotify.client", "com.apple.Music"])

        let (updRes, e4) = try await callTool("update_channel_routing", args: [
            "channelId": cid,
            "bundleIds": ["com.spotify.client", "com.apple.Music", "com.google.Chrome"]
        ])
        XCTAssertFalse(e4)
        XCTAssertEqual((updRes["bundleIDs"] as? [String])?.count, 3)

        // 3. Relative-delta link/unlink via set_channel_mix
        let (_, e5) = try await callTool("set_channel_mix", args: [
            "channelId": cid,
            "linkMonitorStream": false,
            "monitorGainDb": -4.0,
            "streamGainDb": -10.0
        ])
        XCTAssertFalse(e5)
        let (linked, e6) = try await callTool("set_channel_mix", args: [
            "channelId": cid,
            "linkMonitorStream": true
        ])
        XCTAssertFalse(e6)
        XCTAssertEqual(try XCTUnwrap(linked["linkOffsetDb"] as? Double), -6.0, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(linked["monitorGainDb"] as? Double), -4.0, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(linked["streamGainDb"] as? Double), -10.0, accuracy: 0.1)

        let (shifted, e7) = try await callTool("set_channel_mix", args: [
            "channelId": cid,
            "monitorGainDb": -2.0
        ])
        XCTAssertFalse(e7)
        XCTAssertEqual(try XCTUnwrap(shifted["monitorGainDb"] as? Double), -2.0, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(shifted["streamGainDb"] as? Double), -8.0, accuracy: 0.1)

        // 4. Interface library & onboarding MCP tools
        let (ifaces, e8) = try await callTool("list_interfaces")
        XCTAssertFalse(e8)
        XCTAssertEqual(ifaces["count"] as? Int, 20)

        let (selIface, e9) = try await callTool("select_interface", args: ["interfaceId": "focusrite-scarlett-4i4-3rd"])
        XCTAssertFalse(e9)
        XCTAssertEqual(selIface["interfaceProfileId"] as? String, "focusrite-scarlett-4i4-3rd")
        XCTAssertEqual(state.channels[0].interfaceProfileID, "focusrite-scarlett-4i4-3rd")

        let (onbOpen, e10) = try await callTool("manage_onboarding", args: ["action": "open", "step": 2])
        XCTAssertFalse(e10)
        XCTAssertEqual(onbOpen["isOpen"] as? Bool, true)
        XCTAssertEqual(onbOpen["step"] as? Int, 2)

        let (onbDone, e11) = try await callTool("manage_onboarding", args: ["action": "complete"])
        XCTAssertFalse(e11)
        XCTAssertEqual(onbDone["onboardingCompleted"] as? Bool, true)
        XCTAssertEqual(state.showOnboarding, false)
    }

    func testMCPTokenPersistenceAndPermissions() throws {
        let tokenDir = tmpDir.appendingPathComponent("token-store", isDirectory: true)
        let token1 = try VoxCoreStorage.loadOrCreateMCPToken(baseDir: tokenDir)
        XCTAssertEqual(token1.count, 64)
        let hexSet = CharacterSet(charactersIn: "0123456789abcdef")
        XCTAssertTrue(token1.unicodeScalars.allSatisfy { hexSet.contains($0) })

        let tokenURL = VoxCoreStorage.mcpTokenURL(baseDir: tokenDir)
        let attrs1 = try FileManager.default.attributesOfItem(atPath: tokenURL.path)
        let perms1 = (attrs1[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms1, 0o600)

        let token2 = try VoxCoreStorage.loadOrCreateMCPToken(baseDir: tokenDir)
        XCTAssertEqual(token2, token1)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: tokenURL.path)
        let token3 = try VoxCoreStorage.loadOrCreateMCPToken(baseDir: tokenDir)
        XCTAssertEqual(token3, token1)
        let attrs3 = try FileManager.default.attributesOfItem(atPath: tokenURL.path)
        let perms3 = (attrs3[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(perms3, 0o600)
    }

    func testChunkedBodyDecoding() {
        let chunked = Data("7;ext=1\r\n{\"jsonr\r\n11\r\npc\":\"2.0\",\"id\":1}\r\n0\r\n\r\n".utf8)
        XCTAssertEqual(
            ControlServer.decodeChunkedBody(chunked),
            .complete(Data("{\"jsonrpc\":\"2.0\",\"id\":1}".utf8))
        )

        let withTrailer = Data("2\r\n{}\r\n0\r\nX-Test: 1\r\n\r\n".utf8)
        XCTAssertEqual(ControlServer.decodeChunkedBody(withTrailer), .complete(Data("{}".utf8)))

        let truncated = Data("5\r\n{\"a\":\r\n".utf8)
        XCTAssertEqual(ControlServer.decodeChunkedBody(truncated), .incomplete)

        let badHex = Data("zz\r\nhello\r\n0\r\n\r\n".utf8)
        XCTAssertEqual(ControlServer.decodeChunkedBody(badHex), .invalid)
    }

    func testControlServerMCPBearerAuthAndStreamableHTTP() async throws {
        let token = state.mcpToken
        XCTAssertEqual(token.count, 64)
        let tokenPath = state.mcpTokenURL.path
        let snapshot = state.buildAPISnapshot()

        let server = ControlServer(port: 0)
        server.mcpAuthToken = token
        server.requireMCPAuth = true
        server.onGetState = { snapshot }
        server.onGetMCPInfo = {
            [
                "name": "voxcore",
                "protocol": "mcp-streamable-http",
                "mcpAuthRequired": true,
                "mcpTokenPath": tokenPath,
                "toolCount": VoxCoreMCPServer.toolCount
            ]
        }
        server.onMCPRequest = { [weak self] body in
            guard let self = self else { return nil }
            return await VoxCoreMCPServer.handleRequest(state: self.state, body: body)
        }

        let readyExp = expectation(description: "ControlServer ready on loopback")
        var actualPort: UInt16 = 0
        server.onReady = { p in
            actualPort = p
            readyExp.fulfill()
        }
        server.start()
        defer { server.stop() }
        await fulfillment(of: [readyExp], timeout: 5.0)
        XCTAssertGreaterThan(actualPort, 0)

        let baseURL = URL(string: "http://127.0.0.1:\(actualPort)")!
        let session = URLSession(configuration: .ephemeral)
        let initBody = try JSONSerialization.data(withJSONObject: [
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": ["protocolVersion": "2025-03-26"]
        ])

        // 1. POST /mcp without token -> 401 + WWW-Authenticate: Bearer
        var noAuthReq = URLRequest(url: baseURL.appendingPathComponent("mcp"))
        noAuthReq.httpMethod = "POST"
        noAuthReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        noAuthReq.httpBody = initBody
        let (_, noAuthResp) = try await session.data(for: noAuthReq)
        let noAuthHTTP = try XCTUnwrap(noAuthResp as? HTTPURLResponse)
        XCTAssertEqual(noAuthHTTP.statusCode, 401)
        XCTAssertTrue(noAuthHTTP.value(forHTTPHeaderField: "WWW-Authenticate")?.contains("Bearer") == true)

        // 2. POST /mcp with wrong token -> 401
        var badAuthReq = noAuthReq
        badAuthReq.setValue("Bearer deadbeef", forHTTPHeaderField: "Authorization")
        let (_, badAuthResp) = try await session.data(for: badAuthReq)
        XCTAssertEqual((badAuthResp as? HTTPURLResponse)?.statusCode, 401)

        // 3. GET /mcp without token -> 401
        let (_, getNoAuthResp) = try await session.data(from: baseURL.appendingPathComponent("mcp"))
        XCTAssertEqual((getNoAuthResp as? HTTPURLResponse)?.statusCode, 401)

        // 4. OPTIONS /mcp without token -> 204 + Authorization in CORS Allow-Headers
        var optReq = URLRequest(url: baseURL.appendingPathComponent("mcp"))
        optReq.httpMethod = "OPTIONS"
        let (_, optResp) = try await session.data(for: optReq)
        let optHTTP = try XCTUnwrap(optResp as? HTTPURLResponse)
        XCTAssertEqual(optHTTP.statusCode, 204)
        XCTAssertTrue(optHTTP.value(forHTTPHeaderField: "Access-Control-Allow-Headers")?.contains("Authorization") == true)

        func authedPOST(path: String, json: Any) async throws -> (Data, HTTPURLResponse) {
            var req = URLRequest(url: URL(string: "http://127.0.0.1:\(actualPort)\(path)")!)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            req.httpBody = try JSONSerialization.data(withJSONObject: json)
            let (d, r) = try await session.data(for: req)
            return (d, try XCTUnwrap(r as? HTTPURLResponse))
        }

        // 5. initialize, notifications/initialized (202), tools/list (>= 42), tools/call get_state
        let (initData, initHTTP) = try await authedPOST(path: "/mcp", json: [
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": ["protocolVersion": "2025-03-26"]
        ])
        XCTAssertEqual(initHTTP.statusCode, 200)
        let initJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: initData) as? [String: Any])
        XCTAssertEqual(((initJSON["result"] as? [String: Any])?["serverInfo"] as? [String: Any])?["name"] as? String, "powerwave")

        let (notifData, notifHTTP) = try await authedPOST(path: "/mcp", json: [
            "jsonrpc": "2.0", "method": "notifications/initialized"
        ])
        XCTAssertEqual(notifHTTP.statusCode, 202)
        XCTAssertTrue(notifData.isEmpty)

        let (listData, listHTTP) = try await authedPOST(path: "/mcp", json: [
            "jsonrpc": "2.0", "id": 2, "method": "tools/list"
        ])
        XCTAssertEqual(listHTTP.statusCode, 200)
        let listJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: listData) as? [String: Any])
        let tools = try XCTUnwrap((listJSON["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(tools.count, 42)

        let (callData, callHTTP) = try await authedPOST(path: "/mcp", json: [
            "jsonrpc": "2.0", "id": 3, "method": "tools/call",
            "params": ["name": "get_state", "arguments": [:]]
        ])
        XCTAssertEqual(callHTTP.statusCode, 200)
        let callJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: callData) as? [String: Any])
        XCTAssertEqual((callJSON["result"] as? [String: Any])?["isError"] as? Bool, false)

        // 6. Trailing slash /mcp/ + JSON-RPC batch
        let (batchData, batchHTTP) = try await authedPOST(path: "/mcp/", json: [
            ["jsonrpc": "2.0", "id": 9, "method": "ping"],
            ["jsonrpc": "2.0", "method": "notifications/initialized"]
        ])
        XCTAssertEqual(batchHTTP.statusCode, 200)
        let batchJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: batchData) as? [[String: Any]])
        XCTAssertEqual(batchJSON.count, 1)
        XCTAssertEqual(batchJSON[0]["id"] as? Int, 9)

        // 7. GET /mcp with Accept: text/event-stream -> 405 + Allow: POST, OPTIONS
        var sseReq = URLRequest(url: baseURL.appendingPathComponent("mcp"))
        sseReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        sseReq.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        let (_, sseResp) = try await session.data(for: sseReq)
        let sseHTTP = try XCTUnwrap(sseResp as? HTTPURLResponse)
        XCTAssertEqual(sseHTTP.statusCode, 405)
        XCTAssertEqual(sseHTTP.value(forHTTPHeaderField: "Allow"), "POST, OPTIONS")

        // 8. GET /mcp with Accept: application/json -> 200 discovery JSON
        var infoReq = URLRequest(url: baseURL.appendingPathComponent("mcp"))
        infoReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        infoReq.setValue("application/json", forHTTPHeaderField: "Accept")
        let (infoData, infoResp) = try await session.data(for: infoReq)
        XCTAssertEqual((infoResp as? HTTPURLResponse)?.statusCode, 200)
        let infoJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: infoData) as? [String: Any])
        XCTAssertEqual(infoJSON["mcpAuthRequired"] as? Bool, true)

        // 9. DELETE /mcp -> 405
        var delReq = URLRequest(url: baseURL.appendingPathComponent("mcp"))
        delReq.httpMethod = "DELETE"
        delReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (_, delResp) = try await session.data(for: delReq)
        XCTAssertEqual((delResp as? HTTPURLResponse)?.statusCode, 405)

        // 10. Raw TCP chunked Transfer-Encoding POST /mcp
        let chunkedResponse = try await Task.detached { () -> String in
            let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            defer { Darwin.close(fd) }

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = actualPort.bigEndian
            addr.sin_addr.s_addr = inet_addr("127.0.0.1")

            let connectRes = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard connectRes == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }

            let payload = "{\"jsonrpc\":\"2.0\",\"id\":77,\"method\":\"ping\"}"
            let pBytes = Array(payload.utf8)
            let split = 12
            let c1 = String(bytes: pBytes[0..<split], encoding: .utf8)!
            let c2 = String(bytes: pBytes[split...], encoding: .utf8)!
            let reqStr =
                "POST /mcp HTTP/1.1\r\n" +
                "Host: 127.0.0.1:\(actualPort)\r\n" +
                "Authorization: Bearer \(token)\r\n" +
                "Content-Type: application/json\r\n" +
                "Transfer-Encoding: chunked\r\n" +
                "Connection: close\r\n\r\n" +
                "\(String(split, radix: 16))\r\n\(c1)\r\n" +
                "\(String(pBytes.count - split, radix: 16))\r\n\(c2)\r\n" +
                "0\r\n\r\n"

            let reqBytes = Array(reqStr.utf8)
            _ = reqBytes.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, reqBytes.count, 0) }

            var received = Data()
            var buf = [UInt8](repeating: 0, count: 4096)
            while true {
                let n = Darwin.recv(fd, &buf, buf.count, 0)
                if n <= 0 { break }
                received.append(contentsOf: buf[0..<n])
            }
            return String(decoding: received, as: UTF8.self)
        }.value
        XCTAssertTrue(chunkedResponse.hasPrefix("HTTP/1.1 200 OK"), "Got: \(chunkedResponse)")
        XCTAssertTrue(chunkedResponse.contains("\"id\":77"))
        XCTAssertTrue(chunkedResponse.contains("\"result\":{}"))

        // 11. GET /api/state without token -> 200, metadata present, token secret absent
        let (stateData, stateResp) = try await session.data(from: baseURL.appendingPathComponent("api/state"))
        XCTAssertEqual((stateResp as? HTTPURLResponse)?.statusCode, 200)
        let stateStr = String(decoding: stateData, as: UTF8.self)
        XCTAssertFalse(stateStr.contains(token), "mcpToken must never appear in /api/state")
        let stateJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: stateData) as? [String: Any])
        XCTAssertEqual(stateJSON["mcpAuthRequired"] as? Bool, true)
        XCTAssertEqual(stateJSON["mcpTokenPath"] as? String, tokenPath)
    }

    func testVoiceLabWaveformAndAuditionMCPTools() async throws {
        let frames = 24000
        let rawL = (0..<frames).map { i -> Float in
            let t = Float(i) / 48000.0
            return sinf(2 * .pi * 45 * t) * 0.35 + sinf(2 * .pi * 880 * t) * 0.2
        }
        let metrics = VoiceLabAnalyzer.analyze(rawL: rawL, rawR: rawL, procL: rawL, procR: rawL, sampleRate: 48000)
        let audio = VoiceLabCapturedAudio(rawL: rawL, rawR: rawL, procL: rawL, procR: rawL, sampleRate: 48000, metrics: metrics)
        let hw = VoiceLabHardwareSnapshot(
            channelId: "mic-1", channelName: "SM7B Mic",
            inputDeviceUID: "u", inputDeviceName: "Scarlett", inputMode: "Mono Ch 1",
            inputGainDb: 0, monitorOutputUID: "m", monitorOutputName: "Nova",
            routing: VoiceLabRoutingSnapshot(
                monitorVolume: 1, streamVolume: 1, micFXVolume: 1,
                mutedMonitor: false, mutedStream: false, mutedMicFX: false, driverLoaded: true
            )
        )
        let dspSnap = VoiceLabDSPSnapshot(
            activePresetName: "Raw Bypass", bypassAll: true,
            voiceIsolationEnabled: false, voiceIsolationStrength: 0.65,
            settings: DSPSettingsModel()
        )
        let take = try state.voiceLabStore.saveTake(audio: audio, hardware: hw, dsp: dspSnap, plugins: [], bufferFrames: 64, label: "MCP Audition Take")
        state.voiceLabTakes = [take]
        state.selectVoiceLabTake(take)

        let origMonVol = state.channels[0].monitorVolume
        let origTap = state.channels[0].monitorTapMode

        let (wf, e1) = try await callTool("voice_lab_get_waveform", args: ["id": take.id, "buckets": 64])
        XCTAssertFalse(e1)
        XCTAssertEqual(wf["buckets"] as? Int, 64)
        XCTAssertEqual((wf["raw"] as? [[String: Any]])?.count, 64)
        XCTAssertEqual((wf["audition"] as? [[String: Any]])?.count, 64)

        let (aud, e2) = try await callTool("voice_lab_audition_preset", args: [
            "takeId": take.id,
            "preset": "SM7B Crisp Podcast",
            "dsp": ["inputGainDb": 3.5],
            "autoplay": true,
            "loop": true
        ])
        XCTAssertFalse(e2)
        XCTAssertEqual(aud["presetName"] as? String, "SM7B Crisp Podcast")
        XCTAssertEqual(aud["playing"] as? Bool, true)
        XCTAssertEqual(aud["loop"] as? Bool, true)

        let (pb, e3) = try await callTool("voice_lab_playback", args: ["action": "switch", "slot": "takeAAudition", "seekFraction": 0.4, "loop": true])
        XCTAssertFalse(e3)
        XCTAssertEqual(pb["slot"] as? String, "takeAAudition")

        let (app, e4) = try await callTool("voice_lab_apply_audition", args: ["channelId": "mic-1"])
        XCTAssertFalse(e4)
        XCTAssertEqual(app["appliedPreset"] as? String, "SM7B Crisp Podcast")
        XCTAssertEqual(app["canUndo"] as? Bool, true)
        XCTAssertEqual(state.channels[0].monitorVolume, origMonVol, accuracy: 1e-4)
        XCTAssertEqual(state.channels[0].monitorTapMode, origTap)

        let (undone, e5) = try await callTool("voice_lab_apply_audition", args: ["undo": true])
        XCTAssertFalse(e5)
        XCTAssertEqual(undone["undone"] as? Bool, true)
        state.engine.voiceLab.stopPlayback()
    }

    func testExpandedPreferencesAnd32FrameBufferMCP() async throws {
        XCTAssertEqual(VoxCoreMCPServer.toolCount, 50)
        let origToken = state.mcpToken

        let (bufRes, eBuf) = try await callTool("set_buffer_frames", args: ["bufferFrames": 32])
        XCTAssertFalse(eBuf)
        XCTAssertEqual(bufRes["bufferFrames"] as? Int, 32)
        XCTAssertEqual(state.bufferFrames, 32)

        let (setRes, eSet) = try await callTool("set_preferences", args: [
            "showMenuBarIcon": false,
            "keepAliveInMenuBar": true,
            "autoDownloadUpdates": true,
            "updateChannel": "dev",
            "voiceLabDefaultDurationSeconds": 10.0,
            "voiceLabMaxTakes": 50,
            "rotateMcpToken": true,
            "resetDspDefaults": true,
            "checkForUpdates": true
        ])
        XCTAssertFalse(eSet)
        XCTAssertEqual(setRes["tokenRotated"] as? Bool, true)
        XCTAssertEqual(setRes["dspReset"] as? Bool, true)
        XCTAssertNotEqual(state.mcpToken, origToken)
        XCTAssertFalse(state.preferences.showMenuBarIcon)
        XCTAssertFalse(state.preferences.keepAliveInMenuBar, "Hiding menu bar icon must disable keep-alive")
        XCTAssertTrue(state.preferences.autoDownloadUpdates)
        XCTAssertEqual(state.preferences.updateChannel, "dev")
        XCTAssertEqual(state.voiceLabDurationSeconds, 10.0, accuracy: 0.01)
        XCTAssertEqual(state.preferences.voiceLabMaxTakes, 50)

        let (getRes, eGet) = try await callTool("get_preferences")
        XCTAssertFalse(eGet)
        XCTAssertEqual(getRes["mcpToolCount"] as? Int, 50)
        XCTAssertEqual(getRes["bufferFrames"] as? Int, 32)
        XCTAssertEqual(getRes["updateChannel"] as? String, "dev")
        XCTAssertEqual(getRes["voiceLabMaxTakes"] as? Int, 50)
        XCTAssertNotNil(getRes["voxcoreMcpCliPath"] as? String)
        XCTAssertNotEqual(getRes["updateStatus"] as? String, "idle")
    }
}
