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

    private var driverIsUpToDate: Bool {
        if case .upToDate = state.driverStatus { return true }
        return false
    }

    private var driverActionTitle: String {
        switch state.driverStatus {
        case .updateAvailable: return "Update Driver"
        case .notInstalled: return "Install Driver"
        case .installedNotLoaded: return "Reload Driver"
        case .upToDate: return "Reinstall"
        }
    }

    private var driverBadgeText: String {
        switch state.driverStatus {
        case .updateAvailable: return "UPDATE"
        case .notInstalled: return "INSTALL"
        case .installedNotLoaded: return "RELOAD"
        case .upToDate: return "LIVE"
        }
    }

    private var driverVersionLine: String {
        switch state.driverStatus {
        case .upToDate(let v):
            return "v\(v.display) live"
        case .updateAvailable(let inst, let bundled):
            return "v\(inst.display) → v\(bundled.display)"
        case .installedNotLoaded(let v):
            return "v\(v.display) installed, not loaded"
        case .notInstalled(let bundled):
            if let b = bundled { return "Not installed (bundled v\(b.display))" }
            return "Not installed"
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.text0)
                Spacer()
                Button { dismiss() } label: {
                    VoxPrimaryButtonLabel("Done")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .overlay(Rectangle().frame(height: 0.75).foregroundColor(Theme.hairline), alignment: .bottom)

            Form {
                Section("Audio") {
                    Picker("Monitor Output", selection: Binding(
                        get: { state.monitorOutputUID },
                        set: { state.setMonitorOutput($0) }
                    )) {
                        ForEach(state.outputDevices) { dev in
                            Text(dev.name).tag(dev.uid)
                        }
                    }

                    Picker("Sample Rate", selection: Binding(
                        get: { state.sampleRate },
                        set: { state.setSampleRate($0) }
                    )) {
                        Text("44.1 kHz").tag(44100.0)
                        Text("48 kHz").tag(48000.0)
                        Text("96 kHz").tag(96000.0)
                    }
                    .pickerStyle(.segmented)

                    Picker("Buffer Size", selection: Binding(
                        get: { state.bufferFrames },
                        set: { state.setBufferFrames($0) }
                    )) {
                        Text("64").tag(UInt32(64))
                        Text("128").tag(UInt32(128))
                        Text("256").tag(UInt32(256))
                        Text("512").tag(UInt32(512))
                    }
                    .pickerStyle(.segmented)

                    LabeledContent("Estimated Latency") {
                        Text(String(format: "%.1f ms", state.latencyMs))
                            .font(Theme.mono11)
                            .foregroundColor(Theme.text0)
                            .monospacedDigit()
                    }
                }

                Section {
                    LabeledContent("VoxCoreAudio.driver") {
                        HStack(spacing: 8) {
                            if state.driverStatus.needsAttention {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 11))
                                    .foregroundColor(Theme.warning)
                            }
                            Text(driverVersionLine)
                                .font(Theme.mono11)
                                .foregroundColor(Theme.text1)
                            Button {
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
                            } label: {
                                if driverIsUpToDate {
                                    VoxSecondaryButtonLabel(driverActionTitle, compact: true)
                                } else {
                                    VoxPrimaryButtonLabel(driverActionTitle)
                                }
                            }
                            .buttonStyle(.plain)

                            if DriverInstaller.isDriverInstalledOnDisk {
                                Button("Uninstall") { ui.showUninstallConfirm = true }
                                    .buttonStyle(.bordered)
                                    .tint(Theme.danger)
                                    .controlSize(.small)
                            }
                        }
                    }
                    if let msg = ui.driverStatusMessage {
                        Text(msg)
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text1)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text("Driver")
                        if state.driverStatus.needsAttention {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Theme.warning)
                                    .frame(width: 5, height: 5)
                                Text(driverBadgeText)
                                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                    .foregroundColor(Theme.warning)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.warning.opacity(0.12), in: Capsule())
                        }
                    }
                }

                Section("Integrations") {
                    LabeledContent("MCP Endpoint") {
                        Text("127.0.0.1:\(String(state.apiPort))/mcp · Bearer · \(VoxCoreMCPServer.toolCount) tools")
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text1)
                    }
                    LabeledContent("Token File") {
                        Text(state.mcpTokenURL.path)
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text2)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    LabeledContent("Freedeck") {
                        Text("\(DriverInstaller.isFreedeckPluginInstalled ? "Installed" : "Not found") · \(state.wsClientsCount) client(s)")
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text1)
                    }
                    Button("Refresh Audio Devices") {
                        state.refreshDevicesAndReconnect()
                    }
                    .controlSize(.small)
                }

                Section("General") {
                    Toggle("Launch at Login", isOn: Binding(
                        get: { state.preferences.launchAtLogin },
                        set: { state.setLaunchAtLogin($0) }
                    ))
                    if !VoxCoreStorage.isDevBuild {
                        Toggle("Auto-check Updates", isOn: Binding(
                            get: { state.preferences.autoCheckUpdates },
                            set: { state.setAutoCheckUpdates($0) }
                        ))
                    }
                    Button("Run Hardware Setup…") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            state.openOnboarding(step: 1)
                        }
                    }
                    .controlSize(.small)
                    .help("Launch the interactive 3-step hardware detection, mic pairing, and mic check wizard")
                    LabeledContent("Version") {
                        Text("\(VoxCoreStorage.appVersion) (\(String(VoxCoreStorage.gitCommit.prefix(7))))")
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text2)
                    }
                }

                if VoxCoreStorage.isDevBuild {
                    Section("Dev Namespace") {
                        LabeledContent("Data Directory") {
                            Text(state.dataDirectory.path)
                                .font(Theme.mono10)
                                .foregroundColor(Theme.text2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        HStack {
                            if let msg = ui.devImportMessage {
                                Text(msg)
                                    .font(Theme.mono10)
                                    .foregroundColor(Theme.text1)
                            }
                            Spacer()
                            Button("Import Stable Config") {
                                ui.devImportMessage = state.importStableConfigIfDev()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .frame(width: 580, height: VoxCoreStorage.isDevBuild ? 560 : 490)
        .background(Theme.windowBg)
        .preferredColorScheme(.dark)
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
            Text("Removes /Library/Audio/Plug-Ins/HAL/VoxCoreAudio.driver and restarts coreaudiod.")
        }
    }
}
