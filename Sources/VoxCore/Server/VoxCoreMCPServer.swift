import Foundation

/// Full-coverage Streamable HTTP JSON-RPC 2.0 MCP server for PowerWave (50 tools).
/// Exposes every device, routing, monitor tap mode, C11 DSP, AU/VST3 plugin parameter,
/// preset CRUD, Voice Lab take history, microphone/interface library, onboarding, preference, and HAL driver control live.
public enum VoxCoreMCPServer {
    public static var toolCount: Int { toolDefinitions().count }

    @MainActor
    public static func handleRequest(state: AppState, body: Data) async -> Data? {
        guard let parsed = try? JSONSerialization.jsonObject(with: body) else {
            return makeJSONRPCError(id: NSNull(), code: -32700, message: "Parse error")
        }

        if let batch = parsed as? [Any] {
            if batch.isEmpty {
                return makeJSONRPCError(id: NSNull(), code: -32600, message: "Invalid Request")
            }
            var responses: [[String: Any]] = []
            for item in batch {
                if let req = item as? [String: Any] {
                    if let resp = await handleSingleObject(state: state, req: req) {
                        responses.append(resp)
                    }
                } else {
                    responses.append(makeJSONRPCErrorObject(id: NSNull(), code: -32600, message: "Invalid Request"))
                }
            }
            if responses.isEmpty {
                return nil
            }
            return try? JSONSerialization.data(withJSONObject: responses)
        }

        guard let req = parsed as? [String: Any] else {
            return makeJSONRPCError(id: NSNull(), code: -32600, message: "Invalid Request")
        }
        guard let resp = await handleSingleObject(state: state, req: req) else {
            return nil
        }
        return try? JSONSerialization.data(withJSONObject: resp)
    }

    @MainActor
    private static func handleSingleObject(state: AppState, req: [String: Any]) async -> [String: Any]? {
        guard let method = req["method"] as? String else {
            return makeJSONRPCErrorObject(id: req["id"] ?? NSNull(), code: -32600, message: "Invalid Request")
        }

        let id = req["id"]
        let params = (req["params"] as? [String: Any]) ?? [:]

        // JSON-RPC notifications carry no `id`
        if id == nil {
            return nil
        }

        switch method {
        case "initialize":
            let clientProto = (params["protocolVersion"] as? String) ?? "2025-03-26"
            let result: [String: Any] = [
                "protocolVersion": clientProto,
                "capabilities": [
                    "tools": ["listChanged": false]
                ],
                "serverInfo": [
                    "name": "powerwave",
                    "version": VoxCoreStorage.appVersion
                ]
            ]
            return makeJSONRPCResultObject(id: id!, result: result)

        case "ping":
            return makeJSONRPCResultObject(id: id!, result: [:])

        case "tools/list":
            return makeJSONRPCResultObject(id: id!, result: ["tools": toolDefinitions()])

        case "tools/call":
            let toolName = (params["name"] as? String) ?? ""
            let args = (params["arguments"] as? [String: Any]) ?? [:]
            let (text, isError) = await executeTool(state: state, name: toolName, args: args)
            return makeJSONRPCResultObject(id: id!, result: [
                "content": [["type": "text", "text": text]],
                "isError": isError
            ])

        default:
            return makeJSONRPCErrorObject(id: id!, code: -32601, message: "Method not found: \(method)")
        }
    }

    // MARK: - Tool Dispatch

    @MainActor
    private static func executeTool(state: AppState, name: String, args: [String: Any]) async -> (String, Bool) {
        func jsonString(_ obj: Any) -> String {
            guard JSONSerialization.isValidJSONObject(obj),
                  let d = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
                  let s = String(data: d, encoding: .utf8) else {
                return "{\"ok\":true}"
            }
            return s
        }
        func ok(_ obj: Any) -> (String, Bool) { (jsonString(obj), false) }
        func fail(_ msg: String) -> (String, Bool) { (jsonString(["error": msg]), true) }

        func doubleArg(_ key: String) -> Double? {
            if let d = args[key] as? Double { return d }
            if let i = args[key] as? Int { return Double(i) }
            if let f = args[key] as? Float { return Double(f) }
            if let n = args[key] as? NSNumber { return n.doubleValue }
            return nil
        }
        func intArg(_ key: String) -> Int? {
            if let i = args[key] as? Int { return i }
            if let d = args[key] as? Double { return Int(d) }
            if let n = args[key] as? NSNumber { return n.intValue }
            return nil
        }
        func boolArg(_ key: String) -> Bool? {
            if let b = args[key] as? Bool { return b }
            return nil
        }
        func strArg(_ key: String) -> String? {
            args[key] as? String
        }
        func resolveChannelIndex() -> Int? {
            if let cid = strArg("channelId"), !cid.isEmpty {
                return state.channels.firstIndex {
                    $0.id == cid || $0.name.caseInsensitiveCompare(cid) == .orderedSame
                }
            }
            return state.channels.firstIndex { $0.kind.isHardware } ?? (state.channels.isEmpty ? nil : 0)
        }
        func resolveInputMode(_ raw: String) -> HardwareInputMode? {
            let lower = raw.lowercased()
            switch lower {
            case "monoch1", "ch1", "1", "in1", "in 1": return .monoCh1
            case "monoch2", "ch2", "2", "in2", "in 2": return .monoCh2
            case "monoch3", "ch3", "3", "in3", "in 3", "line3", "dbx": return .monoCh3
            case "monoch4", "ch4", "4", "in4", "in 4", "line4": return .monoCh4
            case "stereo12", "1-2", "12": return .stereo12
            case "stereo34", "3-4", "34": return .stereo34
            default:
                return HardwareInputMode.allCases.first {
                    $0.rawValue.lowercased() == lower || $0.shortName.lowercased() == lower
                }
            }
        }
        func resolveMonitorTapMode(_ raw: String) -> MonitorTapMode? {
            switch raw.lowercased() {
            case "raw": return .raw
            case "dsponly", "dsp_only", "dsp": return .dspOnly
            case "lowlatencyplugins", "low_latency_plugins", "lowlatency", "low": return .lowLatencyPlugins
            case "full": return .full
            default: return nil
            }
        }
        func encodeCodable<T: Encodable>(_ value: T) -> Any {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            guard let data = try? enc.encode(value),
                  let obj = try? JSONSerialization.jsonObject(with: data) else { return [:] }
            return obj
        }

        switch name {
        // 1. State & Telemetry
        case "get_state":
            return ok(state.buildAPISnapshot())

        case "get_meters":
            let includeSpec = boolArg("includeSpectrum") ?? false
            let live = state.engine.readAllMeters()
            let statuses = state.engine.channelRuntimeStatuses()
            var chOut: [String: Any] = [:]
            for (cid, m) in live.channels {
                let st = statuses[cid]
                var d: [String: Any] = [
                    "inputPeakL": m.inputPeakL, "inputPeakR": m.inputPeakR,
                    "outputPeakL": m.outputPeakL, "outputPeakR": m.outputPeakR,
                    "rmsL": m.rmsL, "rmsR": m.rmsR, "lufs": m.lufs,
                    "gateGR": m.gateGR, "deesserGR": m.deesserGR,
                    "compGR": m.compGR, "limiterGR": m.limiterGR,
                    "clipped": m.clipped,
                    "ioCallbacks": st?.ioCallbacks ?? 0,
                    "monitorUnderruns": st?.monitorUnderruns ?? 0,
                    "monitorOverruns": st?.monitorOverruns ?? 0,
                    "micFXUnderruns": st?.micFXUnderruns ?? 0,
                    "micFXOverruns": st?.micFXOverruns ?? 0,
                    "streamUnderruns": st?.streamUnderruns ?? 0,
                    "streamOverruns": st?.streamOverruns ?? 0
                ]
                if includeSpec { d["spectrumDb"] = m.spectrum }
                chOut[cid] = d
            }
            var busOut: [String: Any] = [:]
            for (bus, m) in live.buses {
                busOut[bus.rawValue] = [
                    "outputPeakL": m.outputPeakL, "outputPeakR": m.outputPeakR,
                    "rmsL": m.rmsL, "rmsR": m.rmsR, "lufs": m.lufs, "clipped": m.clipped
                ]
            }
            return ok([
                "cpuLoadPercent": state.engine.cpuLoadPercent,
                "xrunCount": state.engine.xrunCount,
                "channels": chOut,
                "buses": busOut
            ])

        case "list_devices":
            state.refreshDevices()
            func mapDev(_ d: CoreAudioDeviceInfo) -> [String: Any] {
                [
                    "uid": d.uid, "name": d.name, "manufacturer": d.manufacturer,
                    "inputChannels": d.inputChannels, "outputChannels": d.outputChannels,
                    "sampleRate": d.sampleRate, "isVirtual": d.isVirtual
                ]
            }
            return ok([
                "inputs": state.inputDevices.map(mapDev),
                "outputs": state.outputDevices.map(mapDev),
                "monitorOutputUID": state.monitorOutputUID,
                "driverLoaded": state.driverLoaded,
                "driverStatus": state.driverStatusSummary()
            ])

        case "list_running_apps":
            let apps = CoreAudioDevices.runningAppsForTapping().map { a in
                ["bundleID": a.bundleID, "name": a.name, "pid": a.pid, "isActiveAudio": a.isActiveAudio] as [String: Any]
            }
            return ok(["apps": apps])

        case "get_latency_breakdown":
            guard let idx = resolveChannelIndex() else { return fail("No channel found") }
            let ch = state.channels[idx]
            return ok(state.buildLatencyBreakdownDict(for: ch))

        // 2. Hardware Engine & Routing
        case "set_monitor_output":
            state.refreshDevices()
            let targetUID: String?
            if let uid = strArg("deviceUID"), !uid.isEmpty {
                targetUID = uid
            } else if let name = strArg("deviceName"), !name.isEmpty {
                targetUID = state.outputDevices.first { $0.name.localizedCaseInsensitiveContains(name) }?.uid
            } else {
                return fail("Provide deviceUID or deviceName")
            }
            guard let uid = targetUID, state.outputDevices.contains(where: { $0.uid == uid }) else {
                return fail("Output device not found")
            }
            state.setMonitorOutput(uid)
            return ok(["ok": true, "monitorOutputUID": uid, "monitorOutputName": state.outputDevices.first { $0.uid == uid }?.name ?? ""])

        case "set_buffer_frames":
            guard let frames = intArg("bufferFrames"), [32, 64, 128, 256, 512].contains(frames) else {
                return fail("bufferFrames must be 32, 64, 128, 256, or 512")
            }
            state.setBufferFrames(UInt32(frames))
            return ok(["ok": true, "bufferFrames": frames, "latencyMs": state.latencyMs])

        case "set_sample_rate":
            guard let sr = doubleArg("sampleRate"), [44100.0, 48000.0, 96000.0].contains(sr) else {
                return fail("sampleRate must be 44100, 48000, or 96000")
            }
            state.setSampleRate(sr)
            return ok(["ok": true, "sampleRate": sr])

        case "refresh_devices":
            state.refreshDevicesAndReconnect()
            return ok(["ok": true, "state": state.buildAPISnapshot()])

        case "set_master_bus":
            guard let busStr = strArg("bus"), let bus = BusID(rawValue: busStr) else {
                return fail("bus must be monitor, stream, or micFX")
            }
            let vol: Float?
            if let v = doubleArg("volume") {
                vol = max(0, min(1.5, Float(v)))
            } else if let db = doubleArg("gainDb") {
                vol = ChannelModel.dbToLinear(Float(db))
            } else {
                vol = nil
            }
            let muted = boolArg("muted")
            switch bus {
            case .monitor:
                if let v = vol { state.monitorMasterVolume = v }
                if let m = muted { state.monitorMasterMuted = m }
            case .stream:
                if let v = vol { state.streamMasterVolume = v }
                if let m = muted { state.streamMasterMuted = m }
            case .micFX:
                if let v = vol { state.micFXMasterVolume = v }
                if let m = muted { state.micFXMasterMuted = m }
            }
            state.mastersDidMutate()
            return ok(["ok": true, "bus": bus.rawValue, "state": state.buildAPISnapshot()["masters"] ?? [:]])

        // 3. Channels & Monitor Tap Mode
        case "add_channel":
            let kindStr = (strArg("kind") ?? "").lowercased()
            if kindStr == "hardware" {
                state.refreshDevices()
                let dev: CoreAudioDeviceInfo?
                if let uid = strArg("deviceUID"), !uid.isEmpty {
                    dev = state.inputDevices.first { $0.uid == uid }
                } else if let dname = strArg("deviceName"), !dname.isEmpty {
                    dev = state.inputDevices.first { $0.name.localizedCaseInsensitiveContains(dname) }
                } else {
                    dev = state.inputDevices.first
                }
                guard let chosen = dev else { return fail("Input device not found") }
                let mode = strArg("inputMode").flatMap(resolveInputMode) ?? .monoCh1
                let ch = state.addHardwareChannel(deviceUID: chosen.uid, inputMode: mode, name: strArg("name") ?? chosen.name)
                return ok(["ok": true, "channelId": ch.id, "name": ch.name])
            } else if kindStr == "apptap" || kindStr == "app_tap" || kindStr == "app" {
                let runningByID = Dictionary(uniqueKeysWithValues: CoreAudioDevices.runningAppsForTapping().map { ($0.bundleID, $0.name) })
                var apps: [TappedApp] = []
                if let rawApps = args["apps"] as? [[String: Any]] {
                    for item in rawApps {
                        if let bid = item["bundleID"] as? String ?? item["bundleId"] as? String, !bid.isEmpty {
                            let n = (item["appName"] as? String) ?? (item["name"] as? String) ?? runningByID[bid] ?? bid
                            apps.append(TappedApp(bundleID: bid, appName: n))
                        }
                    }
                } else if let bids = args["bundleIds"] as? [String] ?? args["bundleIDs"] as? [String] {
                    for bid in bids where !bid.isEmpty {
                        apps.append(TappedApp(bundleID: bid, appName: runningByID[bid] ?? bid))
                    }
                } else if let bundleID = strArg("bundleID") ?? strArg("bundleId"), !bundleID.isEmpty {
                    let appName = strArg("appName") ?? strArg("name") ?? runningByID[bundleID] ?? bundleID
                    apps.append(TappedApp(bundleID: bundleID, appName: appName))
                }
                guard !apps.isEmpty else {
                    return fail("bundleID, bundleIds, or apps is required for appTap channel")
                }
                let channelName = strArg("name") ?? strArg("appName")
                guard let added = state.addAppTapChannel(apps: apps, name: channelName) else {
                    return fail("Could not create appTap channel")
                }
                return ok([
                    "ok": true,
                    "channelId": added.id,
                    "name": added.name,
                    "bundleIDs": added.kind.tappedBundleIDs,
                    "apps": added.kind.tappedApps.map { ["bundleID": $0.bundleID, "appName": $0.appName] }
                ])
            }
            return fail("kind must be 'hardware' or 'appTap'")

        case "remove_channel":
            guard let cid = strArg("channelId"), !cid.isEmpty else { return fail("channelId is required") }
            guard state.channels.count > 1 else { return fail("Cannot remove the last channel") }
            guard state.channels.contains(where: { $0.id == cid }) else { return fail("Channel not found: \(cid)") }
            state.removeChannel(cid)
            return ok(["ok": true, "removed": cid])

        case "update_channel_routing":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            var ch = state.channels[idx]
            if let n = strArg("name"), !n.isEmpty { ch.name = n }
            if let link = boolArg("linkMonitorStream") { ch.setLinkMonitorStream(link) }
            if let solo = boolArg("solo") { ch.solo = solo }
            if case .hardwareInput(let curUID, let curMode) = ch.kind {
                var newUID = curUID
                var newMode = curMode
                if let u = strArg("deviceUID"), !u.isEmpty { newUID = u }
                else if let dn = strArg("deviceName"), !dn.isEmpty {
                    state.refreshDevices()
                    guard let d = state.inputDevices.first(where: { $0.name.localizedCaseInsensitiveContains(dn) }) else {
                        return fail("Input device not found: \(dn)")
                    }
                    newUID = d.uid
                }
                if let ms = strArg("inputMode") {
                    guard let parsed = resolveInputMode(ms) else { return fail("Invalid inputMode: \(ms)") }
                    newMode = parsed
                }
                if let micID = strArg("micProfileId") ?? strArg("micId") {
                    if micID.isEmpty {
                        ch.micProfileID = nil
                    } else if let mic = MicrophoneLibrary.profile(id: micID) {
                        ch.micProfileID = mic.id
                    } else {
                        return fail("Microphone profile not found: \(micID)")
                    }
                }
                ch.kind = .hardwareInput(deviceUID: newUID, inputMode: newMode)
                state.channelDidMutate(ch)
            } else {
                let runningByID = Dictionary(uniqueKeysWithValues: CoreAudioDevices.runningAppsForTapping().map { ($0.bundleID, $0.name) })
                var updatedApps: [TappedApp]? = nil
                if let rawApps = args["apps"] as? [[String: Any]] {
                    updatedApps = rawApps.compactMap { item in
                        guard let bid = item["bundleID"] as? String ?? item["bundleId"] as? String, !bid.isEmpty else { return nil }
                        let n = (item["appName"] as? String) ?? (item["name"] as? String) ?? runningByID[bid] ?? bid
                        return TappedApp(bundleID: bid, appName: n)
                    }
                } else if let bids = args["bundleIds"] as? [String] ?? args["bundleIDs"] as? [String] {
                    updatedApps = bids.filter { !$0.isEmpty }.map { TappedApp(bundleID: $0, appName: runningByID[$0] ?? $0) }
                }
                state.channelDidMutate(ch)
                if let apps = updatedApps, !apps.isEmpty {
                    state.updateAppTapChannel(channelID: ch.id, apps: apps, name: strArg("name"))
                }
            }
            let latest = state.channels.first { $0.id == ch.id } ?? ch
            return ok([
                "ok": true,
                "channelId": latest.id,
                "name": latest.name,
                "linkMonitorStream": latest.linkMonitorStream,
                "linkOffsetDb": latest.linkOffsetDb,
                "bundleIDs": latest.kind.tappedBundleIDs,
                "micProfileId": latest.micProfileID as Any
            ])

        case "set_channel_mix":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            var ch = state.channels[idx]
            if let link = boolArg("linkMonitorStream") { ch.setLinkMonitorStream(link) }
            let hasMon = (doubleArg("monitorVolume") != nil || doubleArg("monitorGainDb") != nil)
            let hasStr = (doubleArg("streamVolume") != nil || doubleArg("streamGainDb") != nil)
            if hasMon && hasStr {
                if let v = doubleArg("monitorVolume") { ch.setVolumeIndependent(Float(v), for: .monitor) }
                if let db = doubleArg("monitorGainDb") { ch.setVolumeIndependent(ChannelModel.dbToLinear(Float(db)), for: .monitor) }
                if let v = doubleArg("streamVolume") { ch.setVolumeIndependent(Float(v), for: .stream) }
                if let db = doubleArg("streamGainDb") { ch.setVolumeIndependent(ChannelModel.dbToLinear(Float(db)), for: .stream) }
            } else {
                if let v = doubleArg("monitorVolume") { ch.setVolume(Float(v), for: .monitor) }
                if let db = doubleArg("monitorGainDb") { ch.setGainDb(Float(db), for: .monitor) }
                if let v = doubleArg("streamVolume") { ch.setVolume(Float(v), for: .stream) }
                if let db = doubleArg("streamGainDb") { ch.setGainDb(Float(db), for: .stream) }
            }
            if let v = doubleArg("micFXVolume") { ch.setVolume(Float(v), for: .micFX) }
            if let db = doubleArg("micFXGainDb") { ch.setGainDb(Float(db), for: .micFX) }
            if let m = boolArg("mutedMonitor") { ch.mutedMonitor = m }
            if let m = boolArg("mutedStream") { ch.mutedStream = m }
            if let m = boolArg("mutedMicFX") { ch.mutedMicFX = m }
            if let s = boolArg("solo") { ch.solo = s }
            if let modeStr = strArg("monitorTapMode") {
                guard let mode = resolveMonitorTapMode(modeStr) else { return fail("Invalid monitorTapMode: \(modeStr)") }
                ch.monitorTapMode = mode
            }
            state.channelDidMutate(ch)
            return ok([
                "ok": true,
                "channelId": ch.id,
                "monitorTapMode": ch.monitorTapMode.rawValue,
                "linkMonitorStream": ch.linkMonitorStream,
                "linkOffsetDb": ch.linkOffsetDb,
                "monitorVolume": ch.monitorVolume,
                "monitorGainDb": ch.gainDb(for: .monitor),
                "mutedMonitor": ch.mutedMonitor,
                "streamVolume": ch.streamVolume,
                "streamGainDb": ch.gainDb(for: .stream),
                "mutedStream": ch.mutedStream,
                "micFXVolume": ch.micFXVolume,
                "micFXGainDb": ch.gainDb(for: .micFX),
                "mutedMicFX": ch.mutedMicFX,
                "solo": ch.solo
            ])

        case "set_monitor_tap_mode":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            guard let modeStr = strArg("mode"), let mode = resolveMonitorTapMode(modeStr) else {
                return fail("mode must be raw, dspOnly, lowLatencyPlugins, or full")
            }
            var ch = state.channels[idx]
            ch.monitorTapMode = mode
            if let v = doubleArg("monitorVolume") {
                ch.setVolumeIndependent(Float(v), for: .monitor)
            }
            if let db = doubleArg("monitorGainDb") {
                ch.setVolumeIndependent(ChannelModel.dbToLinear(Float(db)), for: .monitor)
            }
            if let m = boolArg("mutedMonitor") { ch.mutedMonitor = m }
            state.channelDidMutate(ch)
            return ok([
                "ok": true,
                "channelId": ch.id,
                "monitorTapMode": ch.monitorTapMode.rawValue,
                "monitorVolume": ch.monitorVolume,
                "monitorGainDb": ch.gainDb(for: .monitor),
                "mutedMonitor": ch.mutedMonitor,
                "latency": state.buildLatencyBreakdownDict(for: ch)
            ])

        // 4. Full C11 DSP
        case "get_dsp":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            let ch = state.channels[idx]
            return ok([
                "channelId": ch.id,
                "activePreset": state.activePresetName,
                "voiceIsolationEnabled": ch.voiceIsolationEnabled,
                "voiceIsolationStrength": ch.voiceIsolationStrength,
                "monitorTapMode": ch.monitorTapMode.rawValue,
                "dsp": encodeCodable(ch.dsp)
            ])

        case "set_dsp":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            var ch = state.channels[idx]
            if let b = boolArg("bypassAll") { ch.dsp.bypassAll = b }
            if let g = doubleArg("inputGainDb") { ch.dsp.inputGainDb = max(-12, min(24, Float(g))) }
            if let b = boolArg("phaseInvert") { ch.dsp.phaseInvert = b }
            if let b = boolArg("voiceIsolationEnabled") { ch.voiceIsolationEnabled = b }
            if let s = doubleArg("voiceIsolationStrength") { ch.voiceIsolationStrength = max(0, min(1, Float(s))) }

            if let b = boolArg("hpfEnabled") { ch.dsp.hpfEnabled = b }
            if let f = doubleArg("hpfFreqHz") { ch.dsp.hpfFreqHz = max(20, min(250, Float(f))) }

            if let b = boolArg("gateEnabled") { ch.dsp.gateEnabled = b }
            if let v = doubleArg("gateThresholdDb") { ch.dsp.gateThresholdDb = max(-80, min(-10, Float(v))) }
            if let v = doubleArg("gateRatio") { ch.dsp.gateRatio = max(1.5, min(20, Float(v))) }
            if let v = doubleArg("gateRangeDb") { ch.dsp.gateRangeDb = max(-60, min(0, Float(v))) }
            if let v = doubleArg("gateAttackMs") { ch.dsp.gateAttackMs = max(0.5, min(30, Float(v))) }
            if let v = doubleArg("gateHoldMs") { ch.dsp.gateHoldMs = max(10, min(500, Float(v))) }
            if let v = doubleArg("gateReleaseMs") { ch.dsp.gateReleaseMs = max(20, min(800, Float(v))) }

            if let b = boolArg("eqEnabled") { ch.dsp.eqEnabled = b }
            if let bands = args["eqBands"] as? [[String: Any]] {
                for bandDict in bands {
                    guard let bid = (bandDict["id"] as? Int) ?? (bandDict["index"] as? Int),
                          bid >= 0, bid < ch.dsp.eqBands.count else { continue }
                    if let en = bandDict["enabled"] as? Bool { ch.dsp.eqBands[bid].enabled = en }
                    if let f = bandDict["freqHz"] as? Double { ch.dsp.eqBands[bid].freqHz = max(20, min(20000, Float(f))) }
                    else if let f = bandDict["freqHz"] as? Int { ch.dsp.eqBands[bid].freqHz = max(20, min(20000, Float(f))) }
                    if let g = bandDict["gainDb"] as? Double { ch.dsp.eqBands[bid].gainDb = max(-18, min(18, Float(g))) }
                    else if let g = bandDict["gainDb"] as? Int { ch.dsp.eqBands[bid].gainDb = max(-18, min(18, Float(g))) }
                    if let q = bandDict["q"] as? Double { ch.dsp.eqBands[bid].q = max(0.2, min(18, Float(q))) }
                    if let t = bandDict["type"] as? String {
                        switch t.lowercased() {
                        case "lowshelf", "low_shelf": ch.dsp.eqBands[bid].type = .lowShelf
                        case "peak", "bell": ch.dsp.eqBands[bid].type = .peak
                        case "highshelf", "high_shelf": ch.dsp.eqBands[bid].type = .highShelf
                        default: break
                        }
                    }
                }
            }

            if let b = boolArg("deesserEnabled") { ch.dsp.deesserEnabled = b }
            if let v = doubleArg("deesserFreqHz") { ch.dsp.deesserFreqHz = max(4000, min(10000, Float(v))) }
            if let v = doubleArg("deesserThresholdDb") { ch.dsp.deesserThresholdDb = max(-45, min(-5, Float(v))) }
            if let v = doubleArg("deesserMaxCutDb") { ch.dsp.deesserMaxCutDb = max(0, min(18, Float(v))) }

            if let b = boolArg("compEnabled") { ch.dsp.compEnabled = b }
            if let v = doubleArg("compThresholdDb") { ch.dsp.compThresholdDb = max(-40, min(0, Float(v))) }
            if let v = doubleArg("compRatio") { ch.dsp.compRatio = max(1, min(20, Float(v))) }
            if let v = doubleArg("compKneeDb") { ch.dsp.compKneeDb = max(0, min(18, Float(v))) }
            if let v = doubleArg("compAttackMs") { ch.dsp.compAttackMs = max(0.5, min(100, Float(v))) }
            if let v = doubleArg("compReleaseMs") { ch.dsp.compReleaseMs = max(20, min(1000, Float(v))) }
            if let v = doubleArg("compMakeupDb") { ch.dsp.compMakeupDb = max(-6, min(24, Float(v))) }

            if let b = boolArg("limiterEnabled") { ch.dsp.limiterEnabled = b }
            if let v = doubleArg("limiterCeilingDb") { ch.dsp.limiterCeilingDb = max(-6, min(-0.1, Float(v))) }
            if let v = doubleArg("limiterReleaseMs") { ch.dsp.limiterReleaseMs = max(20, min(300, Float(v))) }

            state.channelDidMutate(ch)
            return ok([
                "ok": true,
                "channelId": ch.id,
                "voiceIsolationEnabled": ch.voiceIsolationEnabled,
                "voiceIsolationStrength": ch.voiceIsolationStrength,
                "dsp": encodeCodable(ch.dsp)
            ])

        // 5. AU & VST3 Plugins
        case "list_available_plugins":
            if boolArg("rescan") == true { state.rescanPlugins() }
            let query = strArg("query")?.lowercased()
            let fmt = strArg("format")?.uppercased()
            let filtered = state.availablePlugins.filter { p in
                if let fmt = fmt, !fmt.isEmpty, p.format.rawValue.uppercased() != fmt { return false }
                if let q = query, !q.isEmpty {
                    return p.name.localizedCaseInsensitiveContains(q)
                        || p.vendor.localizedCaseInsensitiveContains(q)
                        || p.id.localizedCaseInsensitiveContains(q)
                }
                return true
            }
            return ok([
                "count": filtered.count,
                "plugins": filtered.map {
                    ["id": $0.id, "name": $0.name, "vendor": $0.vendor, "format": $0.format.rawValue] as [String: Any]
                }
            ])

        case "list_channel_plugins":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            let ch = state.channels[idx]
            let runtime = state.engine.pluginRuntimeInfos(forChannel: ch.id)
            return ok([
                "channelId": ch.id,
                "voiceIsolationEnabled": ch.voiceIsolationEnabled,
                "voiceIsolationStrength": ch.voiceIsolationStrength,
                "plugins": runtime.map { r in
                    [
                        "slotId": r.slotID,
                        "pluginId": r.info.id,
                        "name": r.info.name,
                        "vendor": r.info.vendor,
                        "format": r.info.format.rawValue,
                        "bypassed": r.bypassed,
                        "latencyMs": r.latencyMs,
                        "parameterCount": r.parameterCount,
                        "uiOpen": r.uiOpen
                    ] as [String: Any]
                }
            ])

        case "add_plugin":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            let ch = state.channels[idx]
            let target: AvailablePlugin?
            if let pid = strArg("pluginId"), !pid.isEmpty {
                target = (pid == "au:aufx:vois:appl" ? PluginScanner.appleSoundIsolationPlugin() : nil)
                    ?? state.availablePlugins.first { $0.id == pid }
            } else if let q = strArg("query"), !q.isEmpty {
                target = state.availablePlugins.first { $0.name.localizedCaseInsensitiveContains(q) || $0.vendor.localizedCaseInsensitiveContains(q) }
            } else {
                return fail("Provide pluginId or query")
            }
            guard let plugin = target else { return fail("Plugin not found") }
            let slot = FXSlotModel(plugin: plugin, bypassed: false)
            state.channels[idx].fxSlots.append(slot)
            let okLoaded = await state.engine.addPlugin(plugin, toChannel: ch.id, slotID: slot.id)
            state.saveConfiguration()
            return ok(["ok": okLoaded, "channelId": ch.id, "slotId": slot.id, "pluginName": plugin.name])

        case "remove_plugin":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            guard let slotID = strArg("slotId"), !slotID.isEmpty else { return fail("slotId is required") }
            let ch = state.channels[idx]
            state.removeFXSlot(channelID: ch.id, slotID: slotID)
            return ok(["ok": true, "channelId": ch.id, "removedSlotId": slotID])

        case "reorder_plugins":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            guard let slotIds = args["slotIds"] as? [String], !slotIds.isEmpty else { return fail("slotIds array is required") }
            let ch = state.channels[idx]
            state.reorderFXSlots(channelID: ch.id, orderedSlotIDs: slotIds)
            return ok(["ok": true, "channelId": ch.id, "slotIds": state.channels[idx].fxSlots.map(\.id)])

        case "set_plugin_bypass":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            guard let slotID = strArg("slotId"), let bypassed = boolArg("bypassed") else {
                return fail("slotId and bypassed are required")
            }
            var ch = state.channels[idx]
            if slotID == "ane-iso" {
                ch.voiceIsolationEnabled = !bypassed
                state.channelDidMutate(ch)
                return ok(["ok": true, "slotId": slotID, "bypassed": bypassed])
            }
            guard let sIdx = ch.fxSlots.firstIndex(where: { $0.id == slotID }) else {
                return fail("Slot not found: \(slotID)")
            }
            ch.fxSlots[sIdx].bypassed = bypassed
            state.channelDidMutate(ch)
            return ok(["ok": true, "slotId": slotID, "bypassed": bypassed])

        case "get_plugin_parameters":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            guard let slotID = strArg("slotId"), !slotID.isEmpty else { return fail("slotId is required") }
            let ch = state.channels[idx]
            guard let inst = state.engine.pluginInstance(channelID: ch.id, slotID: slotID) else {
                return fail("Plugin slot not loaded: \(slotID)")
            }
            return ok([
                "channelId": ch.id,
                "slotId": slotID,
                "name": inst.info.name,
                "latencyMs": inst.latencyMs,
                "parameters": encodeCodable(inst.detailedParameters())
            ])

        case "set_plugin_parameter":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            guard let slotID = strArg("slotId"), let val = doubleArg("value") else {
                return fail("slotId and value are required")
            }
            let ch = state.channels[idx]
            guard let inst = state.engine.pluginInstance(channelID: ch.id, slotID: slotID) else {
                return fail("Plugin slot not loaded: \(slotID)")
            }
            let addr = intArg("address").map { UInt64(max(0, $0)) }
            guard let updated = inst.setParameter(address: addr, identifierOrName: strArg("parameter"), value: val) else {
                return fail("Parameter not found on slot \(slotID)")
            }
            if slotID == "ane-iso" && updated.id == 0 {
                state.channels[idx].voiceIsolationStrength = Float(max(0, min(1, updated.value / max(1, updated.maxValue))))
            }
            state.saveConfiguration()
            return ok(["ok": true, "slotId": slotID, "parameter": encodeCodable(updated)])

        case "toggle_plugin_ui":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            guard let slotID = strArg("slotId"), let open = boolArg("open") else {
                return fail("slotId and open are required")
            }
            let ch = state.channels[idx]
            guard let inst = state.engine.pluginInstance(channelID: ch.id, slotID: slotID) else {
                return fail("Plugin slot not loaded: \(slotID)")
            }
            inst.setUIOpen(open)
            return ok(["ok": true, "slotId": slotID, "open": open])

        // 6. Presets CRUD
        case "list_presets":
            return ok([
                "activePreset": state.activePresetName,
                "presets": state.allPresets().map { p in
                    [
                        "id": p.id, "name": p.name, "tag": p.tag, "isBuiltIn": p.isBuiltIn,
                        "voiceIsolation": p.voiceIsolation, "voiceIsolationStrength": p.voiceIsolationStrength,
                        "monitorTapMode": p.monitorTapMode?.rawValue as Any
                    ] as [String: Any]
                }
            ])

        case "load_preset":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            guard let nameOrId = strArg("preset"), !nameOrId.isEmpty else { return fail("preset is required") }
            guard let preset = state.findPreset(named: nameOrId) else { return fail("Preset not found: \(nameOrId)") }
            state.applyPreset(preset, toChannelID: state.channels[idx].id)
            return ok(["ok": true, "activePreset": preset.name, "channelId": state.channels[idx].id])

        case "save_preset":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            guard let pName = strArg("name")?.trimmingCharacters(in: .whitespacesAndNewlines), !pName.isEmpty else {
                return fail("name is required")
            }
            let overwrite = boolArg("overwrite") ?? true
            let tag = strArg("tag") ?? "Custom"
            do {
                let saved = try state.saveCustomPreset(name: pName, tag: tag, fromChannelID: state.channels[idx].id, overwrite: overwrite)
                return ok(["ok": true, "preset": encodeCodable(saved)])
            } catch {
                return fail(error.localizedDescription)
            }

        case "delete_preset":
            guard let nameOrId = strArg("preset"), !nameOrId.isEmpty else { return fail("preset is required") }
            guard state.deleteCustomPreset(named: nameOrId) else {
                return fail("Custom preset not found (built-in presets cannot be deleted): \(nameOrId)")
            }
            return ok(["ok": true, "deleted": nameOrId])

        // 7. Voice Lab Full Control
        case "voice_lab_start_recording":
            let dur = doubleArg("durationSeconds") ?? state.voiceLabDurationSeconds
            state.voiceLabDurationSeconds = max(1.0, min(15.0, dur))
            if !state.isVoiceLabRecording {
                state.toggleVoiceLabRecord()
            }
            return ok(["ok": true, "recording": state.isVoiceLabRecording, "durationSeconds": state.voiceLabDurationSeconds])

        case "voice_lab_stop_recording":
            if state.isVoiceLabRecording {
                state.toggleVoiceLabRecord()
            }
            if let latest = state.voiceLabTakes.first {
                return ok(["ok": true, "recording": false, "takeId": latest.id, "folderPath": latest.folderURL.path, "metrics": encodeCodable(latest.snapshot.metrics)])
            }
            return ok(["ok": true, "recording": false, "message": state.voiceLabStatusMessage ?? "No active take captured"])

        case "voice_lab_list_recordings":
            return ok(state.buildVoiceLabListResponse())

        case "voice_lab_get_recording":
            guard let rawId = strArg("id"), !rawId.isEmpty else { return fail("id is required") }
            let targetId = rawId == "latest" ? (state.voiceLabTakes.first?.id ?? "") : rawId
            guard let detail = state.buildVoiceLabDetailResponse(id: targetId) else {
                return fail("Recording not found: \(rawId)")
            }
            return ok(detail)

        case "voice_lab_update_recording":
            guard let id = strArg("id"), let existing = state.voiceLabStore.loadTake(id: id) else {
                return fail("Recording not found")
            }
            let newLabel = strArg("label") ?? existing.snapshot.label
            let newNotes = strArg("notes") ?? existing.snapshot.notes
            state.updateVoiceLabTakeMetadata(id: id, label: newLabel, notes: newNotes)
            return ok(["ok": true, "id": id, "label": newLabel, "notes": newNotes])

        case "voice_lab_delete_recording":
            guard let id = strArg("id"), state.voiceLabStore.loadTake(id: id) != nil else {
                return fail("Recording not found")
            }
            state.deleteVoiceLabTake(id: id)
            return ok(["ok": true, "deleted": id])

        case "voice_lab_diff_recordings":
            guard let idA = strArg("takeAId"), let idB = strArg("takeBId"),
                  let takeA = state.voiceLabStore.loadTake(id: idA),
                  let takeB = state.voiceLabStore.loadTake(id: idB) else {
                return fail("Both takeAId and takeBId must exist")
            }
            let diffs = VoiceLabTakeSnapshot.diffDSP(from: takeA.snapshot, to: takeB.snapshot).map {
                ["id": $0.id, "label": $0.label, "from": $0.fromValue, "to": $0.toValue, "summary": $0.summary]
            }
            return ok([
                "takeAId": idA, "takeBId": idB,
                "dspDiffs": diffs,
                "metricsA": encodeCodable(takeA.snapshot.metrics.processed),
                "metricsB": encodeCodable(takeB.snapshot.metrics.processed)
            ])

        case "voice_lab_restore_recording":
            guard let id = strArg("id"), let take = state.voiceLabStore.loadTake(id: id) else {
                return fail("Recording not found")
            }
            guard let idx = resolveChannelIndex() else { return fail("No channel found") }
            state.restoreDSPFromTake(take, toChannelID: state.channels[idx].id)
            return ok(["ok": true, "restoredId": id, "channelId": state.channels[idx].id])

        case "voice_lab_playback":
            let action = (strArg("action") ?? "").lowercased()
            if let takeId = strArg("takeId"), let t = state.voiceLabStore.loadTake(id: takeId) {
                state.selectVoiceLabTake(t)
            }
            if let cmpId = strArg("compareTakeId"), let t = state.voiceLabStore.loadTake(id: cmpId) {
                if state.compareTakeID != t.id { state.toggleCompareTake(t) }
            }
            if let loop = boolArg("loop") {
                state.setVoiceLabLoop(loop)
            }
            if let seekFrac = doubleArg("seekFraction") {
                state.seekVoiceLab(toFraction: seekFrac)
            }
            switch action {
            case "stop":
                state.engine.voiceLab.stopPlayback()
                state.voiceLabPlaying = false
                state.voiceLabTelemetry.playbackProgress = 0
            case "play", "switch":
                let slotStr = strArg("slot") ?? "takeAProcessed"
                let slot = VoiceLabRecorder.PlaybackSlot(rawValue: slotStr) ?? .takeAProcessed
                if action == "switch" && state.engine.voiceLab.isPlaying {
                    state.switchVoiceLabSlotLive(slot)
                } else {
                    state.playOrSwitchVoiceLab(slot: slot)
                }
            default:
                return fail("action must be play, switch, or stop")
            }
            return ok([
                "ok": true,
                "playing": state.voiceLabPlaying,
                "slot": state.voiceLabPlaybackSlot.rawValue,
                "loop": state.voiceLabLoopEnabled,
                "progress": state.voiceLabTelemetry.playbackProgress
            ])

        case "voice_lab_get_waveform":
            guard let rawId = strArg("id"), !rawId.isEmpty else { return fail("id is required") }
            let targetId = rawId == "latest" ? (state.voiceLabTakes.first?.id ?? "") : rawId
            guard let take = state.voiceLabStore.loadTake(id: targetId) else {
                return fail("Recording not found: \(rawId)")
            }
            let buckets = max(16, min(512, intArg("buckets") ?? 160))
            let includeAudition = boolArg("includeAudition") ?? true
            do {
                let (raw, proc) = try state.voiceLabStore.loadAudio(for: take)
                let rawEnv = VoiceLabWaveform.buildEnvelope(left: raw.left, right: raw.right, buckets: buckets)
                let procEnv = VoiceLabWaveform.buildEnvelope(left: proc.left, right: proc.right, buckets: buckets)
                func encodeBuckets(_ arr: [WaveformBucket]) -> [[String: Double]] {
                    arr.map { ["min": Double($0.min), "max": Double($0.max), "rms": Double($0.rms)] }
                }
                var resp: [String: Any] = [
                    "id": take.id,
                    "buckets": rawEnv.count,
                    "durationSeconds": take.snapshot.durationSeconds,
                    "sampleRate": take.snapshot.sampleRate,
                    "raw": encodeBuckets(rawEnv),
                    "processed": encodeBuckets(procEnv)
                ]
                if includeAudition {
                    let audRes = VoiceLabAuditionRenderer.renderAudition(
                        rawL: raw.left, rawR: raw.right,
                        sampleRate: raw.sampleRate,
                        dsp: state.voiceLabAuditionDSP,
                        buckets: buckets
                    )
                    resp["auditionPreset"] = state.voiceLabAuditionPresetName
                    resp["audition"] = encodeBuckets(audRes.waveform)
                    resp["auditionMetrics"] = encodeCodable(audRes.metrics)
                }
                return ok(resp)
            } catch {
                return fail("Failed to load take audio: \(error.localizedDescription)")
            }

        case "voice_lab_audition_preset":
            let rawTakeId = strArg("takeId") ?? state.selectedTakeID ?? state.voiceLabTakes.first?.id ?? ""
            let targetId = rawTakeId == "latest" ? (state.voiceLabTakes.first?.id ?? "") : rawTakeId
            guard let take = state.voiceLabStore.loadTake(id: targetId) else {
                return fail("Recording not found: \(rawTakeId)")
            }
            if state.selectedTakeID != take.id {
                state.selectVoiceLabTake(take)
            }
            if let presetName = strArg("preset") {
                guard let preset = state.allPresets().first(where: {
                    $0.name.caseInsensitiveCompare(presetName) == .orderedSame ||
                    $0.id.caseInsensitiveCompare(presetName) == .orderedSame
                }) else {
                    return fail("Preset not found: \(presetName)")
                }
                state.selectAuditionPreset(preset)
            }
            var nextDSP = state.voiceLabAuditionDSP
            if let dspDict = args["dsp"] as? [String: Any] {
                func dNum(_ key: String) -> Float? {
                    if let d = dspDict[key] as? Double { return Float(d) }
                    if let i = dspDict[key] as? Int { return Float(i) }
                    if let n = dspDict[key] as? NSNumber { return n.floatValue }
                    return nil
                }
                if let v = dspDict["bypassAll"] as? Bool { nextDSP.bypassAll = v }
                if let v = dNum("inputGainDb") { nextDSP.inputGainDb = max(-12, min(24, v)) }
                if let v = dspDict["hpfEnabled"] as? Bool { nextDSP.hpfEnabled = v }
                if let v = dNum("hpfFreqHz") { nextDSP.hpfFreqHz = max(30, min(180, v)) }
                if let v = dspDict["gateEnabled"] as? Bool { nextDSP.gateEnabled = v }
                if let v = dNum("gateThresholdDb") { nextDSP.gateThresholdDb = max(-70, min(-15, v)) }
                if let v = dspDict["eqEnabled"] as? Bool { nextDSP.eqEnabled = v }
                if let v = dspDict["deesserEnabled"] as? Bool { nextDSP.deesserEnabled = v }
                if let v = dspDict["compEnabled"] as? Bool { nextDSP.compEnabled = v }
                if let v = dNum("compThresholdDb") { nextDSP.compThresholdDb = max(-36, min(-4, v)) }
                if let v = dNum("compRatio") { nextDSP.compRatio = max(1.2, min(10, v)) }
                if let v = dNum("compMakeupDb") { nextDSP.compMakeupDb = max(0, min(16, v)) }
                if let v = dNum("limiterCeilingDb") { nextDSP.limiterCeilingDb = max(-6, min(-0.1, v)) }
            }
            let aneOn = boolArg("voiceIsolationEnabled")
            let aneStr = doubleArg("voiceIsolationStrength").map { Float(max(0.0, min(1.0, $0))) }
            if args["dsp"] != nil || aneOn != nil || aneStr != nil {
                state.updateAuditionDSP(nextDSP, voiceIsolationEnabled: aneOn, voiceIsolationStrength: aneStr)
            }
            if let loop = boolArg("loop") {
                state.setVoiceLabLoop(loop)
            }
            let autoplay = boolArg("autoplay") ?? false
            if autoplay {
                state.playOrSwitchVoiceLab(slot: .takeAAudition)
            } else {
                state.voiceLabPlaybackSlot = .takeAAudition
            }
            let rawAudio = try? state.voiceLabStore.loadAudio(for: take).raw
            let audRes = rawAudio.map {
                VoiceLabAuditionRenderer.renderAudition(
                    rawL: $0.left, rawR: $0.right,
                    sampleRate: $0.sampleRate,
                    dsp: state.voiceLabAuditionDSP,
                    buckets: 160
                )
            }
            return ok([
                "ok": true,
                "takeId": take.id,
                "presetName": state.voiceLabAuditionPresetName,
                "playing": state.voiceLabPlaying,
                "loop": state.voiceLabLoopEnabled,
                "waveformBucketCount": audRes?.waveform.count ?? state.voiceLabAuditionWaveform.count,
                "metrics": [
                    "raw": encodeCodable(take.snapshot.metrics.raw),
                    "savedProcessed": encodeCodable(take.snapshot.metrics.processed),
                    "audition": encodeCodable(audRes?.metrics ?? state.voiceLabAuditionMetrics ?? take.snapshot.metrics.processed)
                ]
            ])

        case "voice_lab_apply_audition":
            let undo = boolArg("undo") ?? false
            if undo {
                guard state.canUndoLiveMicApply else {
                    return fail("No audition apply to undo")
                }
                state.undoApplyAuditionToLiveMic()
                return ok(["ok": true, "undone": true, "activePreset": state.activePresetName])
            }
            guard let idx = resolveChannelIndex() else { return fail("No channel found") }
            let chID = state.channels[idx].id
            state.applyAuditionToLiveMic(channelID: chID)
            return ok([
                "ok": true,
                "channelId": chID,
                "appliedPreset": state.activePresetName,
                "canUndo": state.canUndoLiveMicApply
            ])

        // 8. Microphone Library & Auto-Detection
        case "list_microphones":
            let q = strArg("query") ?? ""
            let cat = strArg("category").flatMap { raw in
                MicCategory.allCases.first { $0.rawValue.caseInsensitiveCompare(raw) == .orderedSame }
            }
            let conn = strArg("connection").flatMap { raw -> MicConnection? in
                switch raw.lowercased() {
                case "usb": return .usb
                case "xlr": return .xlr
                case "usb / xlr", "usbandxlr", "both": return .usbAndXlr
                default: return nil
                }
            }
            let matches = MicrophoneLibrary.search(q, category: cat, connection: conn)
            let ch = resolveChannelIndex().map { state.channels[$0] }
            let detection = ch.flatMap { state.detectedHardware(for: $0)?.toDictionary() }
            return ok([
                "count": matches.count,
                "activeMicProfileId": ch?.micProfileID as Any,
                "detectedHardware": detection as Any,
                "microphones": matches.map { m in
                    [
                        "id": m.id,
                        "brand": m.brand,
                        "model": m.model,
                        "displayName": m.displayName,
                        "category": m.category.rawValue,
                        "connection": m.connection.rawValue,
                        "imageName": m.imageName,
                        "tagline": m.tagline,
                        "recommendedVoiceIsolation": m.recommendedVoiceIsolation
                    ] as [String: Any]
                }
            ])

        case "select_microphone":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            let ch = state.channels[idx]
            guard ch.kind.isHardware else { return fail("select_microphone requires a hardware mic channel") }
            let target: MicrophoneProfile?
            if let micID = strArg("micId") ?? strArg("micProfileId"), !micID.isEmpty {
                target = MicrophoneLibrary.profile(id: micID)
            } else if let q = strArg("query"), !q.isEmpty {
                target = MicrophoneLibrary.search(q).first
            } else {
                return fail("Provide micId or query")
            }
            guard let profile = target else { return fail("Microphone profile not found") }
            let applyPreset = boolArg("applyPreset") ?? true
            state.selectMicrophoneProfile(profile, forChannelID: ch.id, applyPreset: applyPreset)
            return ok([
                "ok": true,
                "channelId": ch.id,
                "micProfileId": profile.id,
                "displayName": profile.displayName,
                "appliedPreset": applyPreset,
                "activePreset": state.activePresetName
            ])

        // 9. Audio Interface Library & Onboarding
        case "list_interfaces":
            let q = strArg("query") ?? ""
            let brand = strArg("brand")
            let cat = strArg("category").flatMap { raw in
                InterfaceCategory.allCases.first { $0.rawValue.caseInsensitiveCompare(raw) == .orderedSame }
            }
            let matches = InterfaceLibrary.search(q, brand: brand, category: cat)
            let ch = resolveChannelIndex().map { state.channels[$0] }
            let detected = ch.flatMap { state.detectedInterface(for: $0) }
            let active = ch.flatMap { state.activeInterfaceProfile(for: $0) }
            return ok([
                "count": matches.count,
                "activeInterfaceId": active?.id as Any,
                "detectedInterfaceId": detected?.id as Any,
                "interfaces": matches.map { i in
                    [
                        "id": i.id,
                        "brand": i.brand,
                        "model": i.model,
                        "displayName": i.displayName,
                        "shortName": i.shortName,
                        "category": i.category.rawValue,
                        "imageName": i.imageName,
                        "preampChannels": i.preampChannels,
                        "maxGainDb": i.maxGainDb,
                        "tagline": i.tagline,
                        "suggestedMicIds": i.suggestedMicIDs
                    ] as [String: Any]
                }
            ])

        case "select_interface":
            guard let idx = resolveChannelIndex() else { return fail("Channel not found") }
            let ch = state.channels[idx]
            guard ch.kind.isHardware else { return fail("select_interface requires a hardware mic channel") }
            if boolArg("clear") == true {
                state.selectInterfaceProfile(nil, forChannelID: ch.id)
                let auto = state.activeInterfaceProfile(for: state.channels[idx])
                return ok(["ok": true, "channelId": ch.id, "interfaceProfileId": NSNull(), "detectedInterfaceId": auto?.id as Any])
            }
            let target: AudioInterfaceProfile?
            if let ifaceID = strArg("interfaceId") ?? strArg("interfaceProfileId"), !ifaceID.isEmpty {
                target = InterfaceLibrary.profile(id: ifaceID)
            } else if let q = strArg("query"), !q.isEmpty {
                target = InterfaceLibrary.search(q).first
            } else {
                return fail("Provide interfaceId, query, or clear=true")
            }
            guard let profile = target else { return fail("Audio interface profile not found") }
            state.selectInterfaceProfile(profile, forChannelID: ch.id)
            return ok([
                "ok": true,
                "channelId": ch.id,
                "interfaceProfileId": profile.id,
                "displayName": profile.displayName
            ])

        case "manage_onboarding":
            let action = (strArg("action") ?? "status").lowercased()
            switch action {
            case "status":
                return ok([
                    "onboardingCompleted": state.preferences.onboardingCompleted,
                    "isOpen": state.showOnboarding,
                    "step": state.onboardingStep
                ])
            case "open":
                let step = intArg("step") ?? state.onboardingStep
                state.openOnboarding(step: step)
                return ok(["ok": true, "isOpen": true, "step": state.onboardingStep])
            case "close":
                state.showOnboarding = false
                return ok(["ok": true, "isOpen": false, "onboardingCompleted": state.preferences.onboardingCompleted])
            case "complete":
                state.completeOnboarding()
                return ok(["ok": true, "isOpen": false, "onboardingCompleted": true])
            case "reset":
                state.preferences.onboardingCompleted = false
                let step = intArg("step") ?? 1
                state.openOnboarding(step: step)
                state.saveConfiguration()
                return ok(["ok": true, "isOpen": true, "step": state.onboardingStep, "onboardingCompleted": false])
            default:
                return fail("action must be status, open, close, complete, or reset")
            }

        // 10. App Preferences & Driver
        case "get_preferences":
            return ok([
                "launchAtLogin": state.preferences.launchAtLogin,
                "showMenuBarIcon": state.preferences.showMenuBarIcon,
                "keepAliveInMenuBar": state.preferences.keepAliveInMenuBar,
                "autoCheckUpdates": state.preferences.autoCheckUpdates,
                "autoDownloadUpdates": state.preferences.autoDownloadUpdates,
                "updateChannel": state.preferences.updateChannel,
                "updateStatus": state.updateCheckStatus.statusKey,
                "updateStatusMessage": state.updateCheckStatus.displayText as Any,
                "appVersion": VoxCoreStorage.appVersion,
                "buildCommit": VoxCoreStorage.gitCommit,
                "onboardingCompleted": state.preferences.onboardingCompleted,
                "sampleRate": state.sampleRate,
                "bufferFrames": state.bufferFrames,
                "latencyMs": state.latencyMs,
                "monitorOutputUID": state.monitorOutputUID,
                "apiPort": state.apiPort,
                "mcpEndpoint": "http://127.0.0.1:\(state.apiPort)/mcp",
                "mcpToolCount": VoxCoreMCPServer.toolCount,
                "mcpTokenPath": state.mcpTokenURL.path,
                "voxcoreMcpCliPath": VoxCoreStorage.voxcoreMCPCLIPath(),
                "wsClientsCount": state.wsClientsCount,
                "freedeckPluginInstalled": DriverInstaller.isFreedeckPluginInstalled,
                "voiceLabDefaultDurationSeconds": state.preferences.voiceLabDefaultDurationSeconds,
                "voiceLabMaxTakes": state.preferences.voiceLabMaxTakes,
                "voiceLabTakeCount": state.voiceLabTakes.count,
                "isDevBuild": VoxCoreStorage.isDevBuild,
                "dataDirectory": state.dataDirectory.path,
                "recordingsDirectory": state.voiceLabStore.directory.path,
                "driverStatus": state.driverStatusSummary()
            ])

        case "set_preferences":
            if let launch = boolArg("launchAtLogin") { state.setLaunchAtLogin(launch) }
            if let showIcon = boolArg("showMenuBarIcon") { state.setShowMenuBarIcon(showIcon) }
            if let keepAlive = boolArg("keepAliveInMenuBar") { state.setKeepAliveInMenuBar(keepAlive) }
            if let auto = boolArg("autoCheckUpdates") { state.setAutoCheckUpdates(auto) }
            if let autoDL = boolArg("autoDownloadUpdates") { state.setAutoDownloadUpdates(autoDL) }
            if let channel = strArg("updateChannel") { state.setUpdateChannel(channel) }
            if let done = boolArg("onboardingCompleted") {
                state.preferences.onboardingCompleted = done
                state.saveConfiguration()
            }
            if let p = intArg("apiPort"), p >= 1024, p <= 65535 {
                state.apiPort = UInt16(p)
                state.saveConfiguration()
            }
            if let dur = doubleArg("voiceLabDefaultDurationSeconds") {
                state.setVoiceLabDefaultDuration(dur)
            }
            if let maxTakes = intArg("voiceLabMaxTakes") {
                state.setVoiceLabMaxTakes(maxTakes)
            }
            var tokenRotated = false
            if boolArg("rotateMcpToken") == true {
                do {
                    _ = try state.rotateMCPToken()
                    tokenRotated = true
                } catch {
                    return fail("Failed to rotate MCP token: \(error.localizedDescription)")
                }
            }
            var dspReset = false
            if boolArg("resetDspDefaults") == true {
                state.resetPrimaryDSPToDefaults()
                dspReset = true
            }
            if boolArg("checkForUpdates") == true {
                state.checkForUpdates()
            }
            return ok([
                "ok": true,
                "preferences": encodeCodable(state.preferences),
                "apiPort": state.apiPort,
                "tokenRotated": tokenRotated,
                "dspReset": dspReset,
                "updateStatus": state.updateCheckStatus.statusKey,
                "updateStatusMessage": state.updateCheckStatus.displayText as Any
            ])

        case "manage_driver":
            let action = (strArg("action") ?? "status").lowercased()
            switch action {
            case "status":
                state.refreshDevices()
                return ok(state.driverStatusSummary())
            case "install", "update":
                let res = DriverInstaller.installDriverPrivileged()
                state.refreshDevicesAndReconnect()
                return ok(["ok": res.ok, "message": res.message, "driverStatus": state.driverStatusSummary()])
            case "uninstall":
                let res = DriverInstaller.uninstallDriverPrivileged()
                state.refreshDevicesAndReconnect()
                return ok(["ok": res.ok, "message": res.message, "driverStatus": state.driverStatusSummary()])
            default:
                return fail("action must be status, install, update, or uninstall")
            }

        default:
            return fail("Unknown tool: \(name)")
        }
    }

    // MARK: - JSON-RPC Helpers

    private static func makeJSONRPCResultObject(id: Any, result: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private static func makeJSONRPCErrorObject(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private static func makeJSONRPCResult(id: Any, result: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: makeJSONRPCResultObject(id: id, result: result))
    }

    private static func makeJSONRPCError(id: Any, code: Int, message: String) -> Data? {
        try? JSONSerialization.data(withJSONObject: makeJSONRPCErrorObject(id: id, code: code, message: message))
    }

    // MARK: - Tool Schema Definitions (50 Tools)

    private static func tool(_ name: String, _ desc: String, properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { schema["required"] = required }
        return ["name": name, "description": desc, "inputSchema": schema]
    }

    private static func prop(_ type: String, _ desc: String, enumValues: [String]? = nil) -> [String: Any] {
        var d: [String: Any] = ["type": type, "description": desc]
        if let e = enumValues { d["enum"] = e }
        return d
    }

    public static func toolDefinitions() -> [[String: Any]] {
        let chID = prop("string", "Channel ID or name (defaults to primary hardware mic)")
        let tapModes = ["raw", "dspOnly", "lowLatencyPlugins", "full"]
        return [
            tool("get_state", "Get full PowerWave state: channels, routing, monitor tap modes, masters, driver health, presets, and Voice Lab summary."),
            tool("get_meters", "Read live peak/RMS/LUFS/GR meters and buffer underrun/overrun counters.", properties: [
                "includeSpectrum": prop("boolean", "Include 96-bin FFT spectrum array")
            ]),
            tool("list_devices", "List CoreAudio input/output devices, active monitor output, and HAL driver status."),
            tool("list_running_apps", "List running apps available for native macOS CoreAudio Process Tap capture."),
            tool("get_latency_breakdown", "Get per-plugin and per-bus latency breakdown (Monitor vs MicFX vs Stream).", properties: ["channelId": chID]),

            tool("set_monitor_output", "Set the Monitor output hardware device (e.g. Arctis Nova Pro Wireless).", properties: [
                "deviceUID": prop("string", "CoreAudio output device UID"),
                "deviceName": prop("string", "Substring match on device name")
            ]),
            tool("set_buffer_frames", "Set CoreAudio buffer size in frames (32, 64, 128, 256, or 512).", properties: [
                "bufferFrames": prop("integer", "Buffer frames (32/64/128/256/512)")
            ], required: ["bufferFrames"]),
            tool("set_sample_rate", "Set engine sample rate in Hz (44100, 48000, or 96000).", properties: [
                "sampleRate": prop("number", "Sample rate Hz (44100, 48000, or 96000)")
            ], required: ["sampleRate"]),
            tool("refresh_devices", "Re-enumerate CoreAudio hardware and force-reconnect all streams."),
            tool("set_master_bus", "Set Monitor, Stream, or MicFX master volume/gainDb/mute.", properties: [
                "bus": prop("string", "Master bus ID", enumValues: ["monitor", "stream", "micFX"]),
                "volume": prop("number", "Linear volume 0.0 to 1.5 (1.0 = 0 dB)"),
                "gainDb": prop("number", "Gain in dB (-60 to +3.5)"),
                "muted": prop("boolean", "Mute state")
            ], required: ["bus"]),

            tool("add_channel", "Add a hardware input channel or single/multi-app native CoreAudio Process Tap channel.", properties: [
                "kind": prop("string", "Channel kind", enumValues: ["hardware", "appTap"]),
                "deviceUID": prop("string", "Input device UID (hardware)"),
                "deviceName": prop("string", "Input device name match (hardware)"),
                "inputMode": prop("string", "Ch1/Ch2/Ch3/Ch4/1-2/3-4"),
                "bundleID": prop("string", "Single macOS bundle ID (legacy appTap)"),
                "bundleIds": ["type": "array", "description": "Multiple macOS bundle IDs for a grouped appTap channel", "items": ["type": "string"]],
                "apps": ["type": "array", "description": "Array of {bundleID, appName} objects for a grouped appTap channel", "items": ["type": "object"]],
                "appName": prop("string", "Display app name (appTap)"),
                "name": prop("string", "Optional strip label")
            ], required: ["kind"]),
            tool("remove_channel", "Remove a channel strip.", properties: ["channelId": prop("string", "Channel ID")], required: ["channelId"]),
            tool("update_channel_routing", "Rename a channel, switch input device/channel mode, update multi-app bundleIds, assign micProfileId, toggle relative link, or solo.", properties: [
                "channelId": chID,
                "name": prop("string", "New display name"),
                "deviceUID": prop("string", "Hardware input UID"),
                "deviceName": prop("string", "Hardware input name match"),
                "inputMode": prop("string", "monoCh1/monoCh2/monoCh3/monoCh4/stereo12/stereo34"),
                "micProfileId": prop("string", "Microphone library profile ID (hardware)"),
                "bundleIds": ["type": "array", "description": "Replace tapped app bundle IDs (appTap)", "items": ["type": "string"]],
                "apps": ["type": "array", "description": "Replace tapped apps [{bundleID, appName}] (appTap)", "items": ["type": "object"]],
                "linkMonitorStream": prop("boolean", "Link Monitor and Stream faders with relative dB offset"),
                "solo": prop("boolean", "Solo channel")
            ]),
            tool("set_channel_mix", "Adjust channel Monitor/Stream/MicFX volumes (linear or dB), mutes, solo, link, or monitor tap mode.", properties: [
                "channelId": chID,
                "monitorVolume": prop("number", "Monitor linear volume 0.0..1.5"),
                "monitorGainDb": prop("number", "Monitor gain in dB (independent of MicFX/Stream)"),
                "mutedMonitor": prop("boolean", "Mute on Monitor bus"),
                "streamVolume": prop("number", "Stream linear volume 0.0..1.5"),
                "streamGainDb": prop("number", "Stream gain in dB"),
                "mutedStream": prop("boolean", "Mute on Stream bus"),
                "micFXVolume": prop("number", "MicFX linear volume 0.0..1.5"),
                "micFXGainDb": prop("number", "MicFX gain in dB"),
                "mutedMicFX": prop("boolean", "Mute on MicFX bus"),
                "solo": prop("boolean", "Solo toggle"),
                "linkMonitorStream": prop("boolean", "Link Monitor and Stream"),
                "monitorTapMode": prop("string", "Monitor tap mode", enumValues: tapModes)
            ]),
            tool("set_monitor_tap_mode", "Set per-channel Monitor bus tap point (raw, dspOnly, lowLatencyPlugins <=5ms, or full) and optional independent monitor level.", properties: [
                "channelId": chID,
                "mode": prop("string", "Monitor tap mode", enumValues: tapModes),
                "monitorVolume": prop("number", "Optional linear Monitor volume 0.0..1.5"),
                "monitorGainDb": prop("number", "Optional Monitor gain in dB"),
                "mutedMonitor": prop("boolean", "Optional Monitor mute state")
            ], required: ["mode"]),

            tool("get_dsp", "Read every C11 DSP parameter and Voice Isolation state for a channel.", properties: ["channelId": chID]),
            tool("set_dsp", "Update any C11 DSP parameter (HPF, Gate, 4-band EQ, De-Esser, Comp, Limiter, preamp gain, ANE Voice Isolation).", properties: [
                "channelId": chID,
                "bypassAll": prop("boolean", "Bypass entire C11 DSP chain"),
                "inputGainDb": prop("number", "Preamp trim (-12..+24 dB)"),
                "phaseInvert": prop("boolean", "Invert polarity"),
                "voiceIsolationEnabled": prop("boolean", "Enable Apple Neural Engine AUSoundIsolation"),
                "voiceIsolationStrength": prop("number", "ANE Voice Isolation wet mix 0.0..1.0"),
                "hpfEnabled": prop("boolean", "Enable 24 dB/oct Butterworth HPF"),
                "hpfFreqHz": prop("number", "HPF cutoff Hz (20..250)"),
                "gateEnabled": prop("boolean", "Enable hysteresis noise gate"),
                "gateThresholdDb": prop("number", "Gate threshold dB (-80..-10)"),
                "gateRatio": prop("number", "Gate ratio (1.5..20)"),
                "gateRangeDb": prop("number", "Gate attenuation floor dB (-60..0)"),
                "gateAttackMs": prop("number", "Gate attack ms (0.5..30)"),
                "gateHoldMs": prop("number", "Gate hold ms (10..500)"),
                "gateReleaseMs": prop("number", "Gate release ms (20..800)"),
                "eqEnabled": prop("boolean", "Enable 4-band parametric EQ"),
                "eqBands": ["type": "array", "description": "Array of band patches {id:0..3, enabled?, type?, freqHz?, gainDb?, q?}", "items": ["type": "object"]],
                "deesserEnabled": prop("boolean", "Enable split-band de-esser"),
                "deesserFreqHz": prop("number", "De-esser frequency Hz (4000..10000)"),
                "deesserThresholdDb": prop("number", "De-esser threshold dB (-45..-5)"),
                "deesserMaxCutDb": prop("number", "De-esser max cut dB (0..18)"),
                "compEnabled": prop("boolean", "Enable soft-knee compressor"),
                "compThresholdDb": prop("number", "Comp threshold dB (-40..0)"),
                "compRatio": prop("number", "Comp ratio (1..20)"),
                "compKneeDb": prop("number", "Comp knee dB (0..18)"),
                "compAttackMs": prop("number", "Comp attack ms (0.5..100)"),
                "compReleaseMs": prop("number", "Comp release ms (20..1000)"),
                "compMakeupDb": prop("number", "Comp makeup gain dB (-6..24)"),
                "limiterEnabled": prop("boolean", "Enable ClipGuard limiter"),
                "limiterCeilingDb": prop("number", "Limiter ceiling dBTP (-6..-0.1)"),
                "limiterReleaseMs": prop("number", "Limiter release ms (20..300)")
            ]),

            tool("list_available_plugins", "Scan/list installed macOS Audio Units (.component) and VST3 (.vst3) plugins.", properties: [
                "rescan": prop("boolean", "Force fresh scan"),
                "query": prop("string", "Search filter"),
                "format": prop("string", "Filter format", enumValues: ["AU", "VST3"])
            ]),
            tool("list_channel_plugins", "List loaded plugins on a channel (including ane-iso) with latency & parameter count.", properties: ["channelId": chID]),
            tool("add_plugin", "Load an AU or VST3 plugin onto a channel FX rack.", properties: [
                "channelId": chID,
                "pluginId": prop("string", "Exact plugin ID from list_available_plugins"),
                "query": prop("string", "Fallback name/vendor substring")
            ]),
            tool("remove_plugin", "Remove a plugin slot from a channel FX rack.", properties: [
                "channelId": chID, "slotId": prop("string", "FX slot ID")
            ], required: ["slotId"]),
            tool("reorder_plugins", "Reorder FX rack slots on a channel.", properties: [
                "channelId": chID,
                "slotIds": ["type": "array", "description": "Ordered array of slot IDs", "items": ["type": "string"]]
            ], required: ["slotIds"]),
            tool("set_plugin_bypass", "Bypass or enable any loaded plugin slot (use slotId 'ane-iso' for AUSoundIsolation).", properties: [
                "channelId": chID, "slotId": prop("string", "Slot ID or 'ane-iso'"), "bypassed": prop("boolean", "Bypass state")
            ], required: ["slotId", "bypassed"]),
            tool("get_plugin_parameters", "Inspect every parameter (address, range, unit, value) on a loaded AU/VST3 plugin.", properties: [
                "channelId": chID, "slotId": prop("string", "Slot ID or 'ane-iso'")
            ], required: ["slotId"]),
            tool("set_plugin_parameter", "Set any parameter on a loaded AU/VST3 plugin (including AUSoundIsolation Wet/Dry Mix 0..100).", properties: [
                "channelId": chID,
                "slotId": prop("string", "Slot ID or 'ane-iso'"),
                "address": prop("integer", "AU parameter address or VST3 param ID"),
                "parameter": prop("string", "Parameter name or identifier"),
                "value": prop("number", "Target value (clamped to parameter range)")
            ], required: ["slotId", "value"]),
            tool("toggle_plugin_ui", "Open or close a plugin's native Cocoa GUI window.", properties: [
                "channelId": chID, "slotId": prop("string", "Slot ID or 'ane-iso'"), "open": prop("boolean", "true to open, false to close")
            ], required: ["slotId", "open"]),

            tool("list_presets", "List built-in and custom voice presets."),
            tool("load_preset", "Apply a built-in or custom preset to a channel.", properties: [
                "preset": prop("string", "Preset name or ID"), "channelId": chID
            ], required: ["preset"]),
            tool("save_preset", "Save a channel's current DSP + ANE + Monitor Tap state as a custom preset.", properties: [
                "name": prop("string", "Preset name"), "channelId": chID,
                "tag": prop("string", "Short badge label"), "overwrite": prop("boolean", "Overwrite existing custom preset")
            ], required: ["name"]),
            tool("delete_preset", "Delete a custom preset by name or ID.", properties: [
                "preset": prop("string", "Custom preset name or ID")
            ], required: ["preset"]),

            tool("voice_lab_start_recording", "Start recording a synchronized stereo Raw + Processed Voice Lab take.", properties: [
                "durationSeconds": prop("number", "Duration 1..15 seconds (default 5)")
            ]),
            tool("voice_lab_stop_recording", "Stop recording and persist raw.wav, processed.wav, and snapshot.json."),
            tool("voice_lab_list_recordings", "List all saved Voice Lab takes with file paths and acoustic metrics."),
            tool("voice_lab_get_recording", "Get full snapshot.json and WAV paths for a take (supports id='latest').", properties: [
                "id": prop("string", "Take ID or 'latest'")
            ], required: ["id"]),
            tool("voice_lab_update_recording", "Edit label or notes on a saved Voice Lab take.", properties: [
                "id": prop("string", "Take ID"), "label": prop("string", "New label"), "notes": prop("string", "New notes")
            ], required: ["id"]),
            tool("voice_lab_delete_recording", "Delete a saved Voice Lab take directory.", properties: [
                "id": prop("string", "Take ID")
            ], required: ["id"]),
            tool("voice_lab_diff_recordings", "Diff DSP settings and processed metrics between two Voice Lab takes.", properties: [
                "takeAId": prop("string", "Take A ID"), "takeBId": prop("string", "Take B ID")
            ], required: ["takeAId", "takeBId"]),
            tool("voice_lab_restore_recording", "Restore a saved take's DSP & ANE settings onto a channel.", properties: [
                "id": prop("string", "Take ID"), "channelId": chID
            ], required: ["id"]),
            tool("voice_lab_playback", "Control sample-accurate Take A/B & live preset audition playback on the Monitor bus.", properties: [
                "action": prop("string", "Playback action", enumValues: ["play", "switch", "stop"]),
                "takeId": prop("string", "Take A ID to load"),
                "compareTakeId": prop("string", "Take B ID to load"),
                "slot": prop("string", "Playback slot", enumValues: ["takeARaw", "takeAProcessed", "takeBRaw", "takeBProcessed", "takeAAudition"]),
                "loop": prop("boolean", "Enable/disable looping playback"),
                "seekFraction": prop("number", "Seek cursor 0.0..1.0")
            ], required: ["action"]),
            tool("voice_lab_get_waveform", "Get downsampled Raw, Processed, and optional live Audition waveform envelopes for a saved take.", properties: [
                "id": prop("string", "Take ID or 'latest'"),
                "buckets": prop("integer", "Number of envelope buckets (16..512, default 160)"),
                "includeAudition": prop("boolean", "Include rendered preview waveform for current audition DSP")
            ], required: ["id"]),
            tool("voice_lab_audition_preset", "Re-process a saved take's raw.wav through a preset or DSP overrides in real time and return updated metrics.", properties: [
                "takeId": prop("string", "Take ID or 'latest'"),
                "preset": prop("string", "Preset name or ID to audition"),
                "dsp": prop("object", "Optional partial DSP overrides (inputGainDb, hpfFreqHz, compThresholdDb, compRatio, etc.)"),
                "voiceIsolationEnabled": prop("boolean", "Optional ANE Voice Isolation toggle for audition"),
                "voiceIsolationStrength": prop("number", "Optional ANE strength 0.0..1.0"),
                "autoplay": prop("boolean", "Start looping audition playback on Monitor bus"),
                "loop": prop("boolean", "Enable/disable looping (default true)")
            ]),
            tool("voice_lab_apply_audition", "Apply the current Voice Lab audition preset/DSP to the live mic channel (preserving faders, mutes, monitor tap mode) or undo.", properties: [
                "channelId": chID,
                "undo": prop("boolean", "Revert the last audition apply")
            ]),

            tool("list_microphones", "List the 20 built-in studio microphone profiles and hardware auto-detection result for a channel.", properties: [
                "channelId": chID,
                "query": prop("string", "Optional search filter"),
                "category": prop("string", "Optional filter", enumValues: ["Dynamic", "Condenser", "Shotgun"]),
                "connection": prop("string", "Optional filter", enumValues: ["USB", "XLR"])
            ]),
            tool("select_microphone", "Assign a studio microphone profile to a hardware mic channel and optionally apply its tuned DSP preset.", properties: [
                "channelId": chID,
                "micId": prop("string", "Exact microphone profile ID from list_microphones"),
                "query": prop("string", "Fallback name/model substring"),
                "applyPreset": prop("boolean", "Apply the microphone's recommended DSP preset (default true)")
            ]),
            tool("list_interfaces", "List the 20 built-in studio audio interface profiles and auto-detection result for a hardware channel.", properties: [
                "channelId": chID,
                "query": prop("string", "Optional search filter"),
                "brand": prop("string", "Optional brand filter (e.g. Focusrite, Elgato, RØDE)"),
                "category": prop("string", "Optional filter", enumValues: ["Desktop", "Broadcast", "Rack", "Inline"])
            ]),
            tool("select_interface", "Assign a studio audio interface profile to a hardware mic channel (or clear manual override to auto-detect).", properties: [
                "channelId": chID,
                "interfaceId": prop("string", "Exact interface profile ID from list_interfaces"),
                "query": prop("string", "Fallback brand/model substring"),
                "clear": prop("boolean", "Clear manual override and revert to CoreAudio auto-detection")
            ]),
            tool("manage_onboarding", "Inspect, open, jump steps, close, complete, or reset the interactive 3-step Hardware Setup wizard.", properties: [
                "action": prop("string", "Onboarding action", enumValues: ["status", "open", "close", "complete", "reset"]),
                "step": prop("integer", "Optional wizard step (1, 2, or 3)")
            ], required: ["action"]),
            tool("get_preferences", "Read all app preferences (General, Updates, Audio, Driver, Integrations/MCP, Voice Lab defaults & retention)."),
            tool("set_preferences", "Update app preferences across General, Updates, Integrations, and Voice Lab.", properties: [
                "launchAtLogin": prop("boolean", "Register/unregister login item"),
                "showMenuBarIcon": prop("boolean", "Show PowerWave icon in macOS menu bar"),
                "keepAliveInMenuBar": prop("boolean", "Keep engine running in menu bar when window closes"),
                "autoCheckUpdates": prop("boolean", "Automatic Sparkle update checks"),
                "autoDownloadUpdates": prop("boolean", "Automatic background update downloads"),
                "updateChannel": prop("string", "Update channel", enumValues: ["stable", "dev"]),
                "onboardingCompleted": prop("boolean", "Mark first-run hardware onboarding completed or pending"),
                "apiPort": prop("integer", "HTTP/WS/MCP port (takes effect on restart)"),
                "voiceLabDefaultDurationSeconds": prop("number", "Default Voice Lab recording duration (1..15s)"),
                "voiceLabMaxTakes": prop("integer", "Max saved Voice Lab takes (0 = unlimited)"),
                "rotateMcpToken": prop("boolean", "Atomically rotate MCP Bearer token (mode 0600)"),
                "resetDspDefaults": prop("boolean", "Reset primary mic DSP to its default profile"),
                "checkForUpdates": prop("boolean", "Trigger an update check with inline feed pre-flight")
            ]),
            tool("manage_driver", "Check status, install/update, or uninstall the PowerWaveAudio HAL virtual audio driver.", properties: [
                "action": prop("string", "Driver action", enumValues: ["status", "install", "update", "uninstall"])
            ], required: ["action"])
        ]
    }
}
