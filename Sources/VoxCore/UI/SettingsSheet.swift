import SwiftUI

private final class SettingsUIState: ObservableObject {
    @Published var driverStatusMessage: String? = nil
    @Published var devImportMessage: String? = nil
    @Published var showUninstallConfirm: Bool = false
}

public struct SettingsSheet: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ui = SettingsUIState()

    private var driverBadge: String {
        switch state.driverStatus {
        case .upToDate: return "LIVE"
        case .updateAvailable: return "UPDATE"
        case .installedNotLoaded: return "RELOAD"
        case .notInstalled: return "NOT INSTALLED"
        }
    }

    private var driverIsUpToDate: Bool {
        if case .upToDate = state.driverStatus { return true }
        return false
    }

    private var driverAccent: Color {
        switch state.driverStatus {
        case .upToDate: return Theme.emerald
        case .updateAvailable, .installedNotLoaded, .notInstalled: return Theme.amber
        }
    }

    private var driverActionTitle: String {
        switch state.driverStatus {
        case .updateAvailable: return "Update Driver"
        case .notInstalled: return "Install Driver"
        case .installedNotLoaded: return "Reload Driver"
        case .upToDate: return "Reinstall"
        }
    }

    private var driverVersionLine: String {
        switch state.driverStatus {
        case .upToDate(let v):
            return "Installed v\(v.display) — CoreAudio HAL live (VoxCore MicFX & VoxCore Stream)."
        case .updateAvailable(let inst, let bundled):
            return "Update available: installed v\(inst.display) → bundled v\(bundled.display)."
        case .installedNotLoaded(let v):
            return "Installed v\(v.display) on disk, not loaded in coreaudiod yet."
        case .notInstalled(let bundled):
            if let b = bundled {
                return "Not installed. Bundled driver v\(b.display) ready to install into /Library/Audio/Plug-Ins/HAL/."
            }
            return "Install VoxCoreAudio.driver into /Library/Audio/Plug-Ins/HAL/ to expose virtual devices."
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("VoxCore Engine & System")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Theme.text0)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.cyan)
                    .controlSize(.small)
            }

            // Monitor output & buffer latency
            ModuleCard(title: "AUDIO ENGINE", accent: Theme.cyan, badge: String(format: "%.1f ms", state.latencyMs)) {
                HStack {
                    Text("Monitor Output")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.text1)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { state.monitorOutputUID },
                        set: { state.setMonitorOutput($0) }
                    )) {
                        ForEach(state.outputDevices) { dev in
                            Text(dev.name).tag(dev.uid)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }

                HStack {
                    Text("Sample Rate")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.text1)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { state.sampleRate },
                        set: { state.setSampleRate($0) }
                    )) {
                        Text("44.1 kHz").tag(44100.0)
                        Text("48 kHz").tag(48000.0)
                        Text("96 kHz").tag(96000.0)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 240)
                }

                HStack {
                    Text("Buffer Size")
                        .font(.system(size: 11))
                        .foregroundColor(Theme.text1)
                    Spacer()
                    Picker("", selection: Binding(
                        get: { state.bufferFrames },
                        set: { state.setBufferFrames($0) }
                    )) {
                        Text("64 (1.3ms)").tag(UInt32(64))
                        Text("128 (2.7ms)").tag(UInt32(128))
                        Text("256 (5.3ms)").tag(UInt32(256))
                        Text("512 (10.7ms)").tag(UInt32(512))
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 310)
                }
            }

            // Virtual Audio HAL Driver Installer
            ModuleCard(
                title: "VIRTUAL AUDIO DRIVER (VoxCore MicFX & VoxCore Stream)",
                accent: driverAccent,
                badge: driverBadge
            ) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(driverVersionLine)
                            .font(.system(size: 11))
                            .foregroundColor(Theme.text1)
                        if let msg = ui.driverStatusMessage {
                            Text(msg)
                                .font(Theme.mono10)
                                .foregroundColor(Theme.cyan)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        Button(driverActionTitle) {
                            let res = DriverInstaller.installDriverPrivileged()
                            ui.driverStatusMessage = res.message
                            if res.ok {
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                    state.refreshDevicesAndReconnect()
                                }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                                    state.refreshDevices()
                                    state.startEngine(forceRestart: false)
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(driverIsUpToDate ? Theme.bg3 : driverAccent)
                        .controlSize(.small)

                        if DriverInstaller.isDriverInstalledOnDisk {
                            Button("Uninstall") {
                                ui.showUninstallConfirm = true
                            }
                            .buttonStyle(.bordered)
                            .tint(Theme.coral)
                            .controlSize(.mini)
                        }
                    }
                }
            }

            // Freedeck & Local Control Server
            ModuleCard(
                title: "FREEDECK PLUGIN & LOCAL API",
                accent: Theme.violet,
                badge: "ws://127.0.0.1:\(state.apiPort)"
            ) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Freedeck .sdPlugin: \(DriverInstaller.isFreedeckPluginInstalled ? "Installed in ~/Library/Application Support/Freedeck/Plugins" : "Not found")")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.text1)
                        Text("MCP: http://127.0.0.1:\(state.apiPort)/mcp · Bearer auth · \(VoxCoreMCPServer.toolCount) tools")
                            .font(Theme.mono10)
                            .foregroundColor(Theme.cyan)
                        Text("Connected WebSocket clients: \(state.wsClientsCount) · Version \(VoxCoreStorage.appVersion) (\(String(VoxCoreStorage.gitCommit.prefix(7))))")
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text2)
                    }
                    Spacer()
                    Button("Refresh Devices") {
                        state.refreshDevicesAndReconnect()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            // Preferences
            ModuleCard(title: "PREFERENCES", accent: Theme.emerald) {
                HStack(spacing: 16) {
                    Toggle("Launch at Login", isOn: Binding(
                        get: { state.preferences.launchAtLogin },
                        set: { state.setLaunchAtLogin($0) }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                    .foregroundColor(Theme.text0)

                    if !VoxCoreStorage.isDevBuild {
                        Toggle("Auto-check Updates", isOn: Binding(
                            get: { state.preferences.autoCheckUpdates },
                            set: { state.setAutoCheckUpdates($0) }
                        ))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                        .foregroundColor(Theme.text0)
                    }
                    Spacer()
                }
            }

            if VoxCoreStorage.isDevBuild {
                ModuleCard(title: "DEV NAMESPACE", accent: Theme.amber, badge: "PORT \(state.apiPort)") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(state.dataDirectory.path)
                                .font(Theme.mono10)
                                .foregroundColor(Theme.text2)
                                .lineLimit(1)
                            if let msg = ui.devImportMessage {
                                Text(msg)
                                    .font(Theme.mono10)
                                    .foregroundColor(Theme.emerald)
                            }
                        }
                        Spacer()
                        Button("Import Stable Config") {
                            ui.devImportMessage = state.importStableConfigIfDev()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 580)
        .background(Theme.bg1)
        .alert("Uninstall VoxCore Audio Driver?", isPresented: $ui.showUninstallConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Uninstall", role: .destructive) {
                let res = DriverInstaller.uninstallDriverPrivileged()
                ui.driverStatusMessage = res.message
                if res.ok {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        state.refreshDevicesAndReconnect()
                    }
                }
            }
        } message: {
            Text("Removes /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver and restarts coreaudiod. VoxCore MicFX and VoxCore Stream will disappear until reinstalled.")
        }
    }
}
