import SwiftUI

private final class SettingsUIState: ObservableObject {
    @Published var driverStatusMessage: String? = nil
}

public struct SettingsSheet: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ui = SettingsUIState()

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
                    Text("Buffer Size (48 kHz)")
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
                accent: state.driverLoaded ? Theme.emerald : Theme.amber,
                badge: state.driverLoaded ? "LIVE" : "NOT INSTALLED"
            ) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(state.driverLoaded
                             ? "CoreAudio HAL driver loaded. Select 'VoxCore MicFX' as mic in Discord, Zoom, Riverside, OBS, or macOS Sound."
                             : "Install VoxCoreAudio.driver into /Library/Audio/Plug-Ins/HAL/ to expose system-wide virtual mic & stream devices.")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.text1)
                        if let msg = ui.driverStatusMessage {
                            Text(msg)
                                .font(Theme.mono10)
                                .foregroundColor(Theme.cyan)
                        }
                    }
                    Spacer()
                    Button(state.driverLoaded ? "Reinstall Driver" : "Install Driver") {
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
                    .tint(state.driverLoaded ? Theme.bg3 : Theme.emerald)
                    .controlSize(.small)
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
                        Text("Connected WebSocket clients: \(state.wsClientsCount)")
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
        }
        .padding(16)
        .frame(width: 560)
        .background(Theme.bg1)
    }
}
