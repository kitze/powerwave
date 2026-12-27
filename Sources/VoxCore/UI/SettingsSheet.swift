import SwiftUI
import AppKit
import GlinkKit

private final class SettingsUIState: ObservableObject {
    @Published var driverStatusMessage: String? = nil
    @Published var devImportMessage: String? = nil
    @Published var showUninstallConfirm: Bool = false
    @Published var showRotateTokenConfirm: Bool = false
    @Published var showResetDSPConfirm: Bool = false
    @Published var copiedTag: String? = nil
    @Published var tokenMessage: String? = nil
    @Published var portDraft: String = ""
    @Published var portSavedNote: String? = nil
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

    private var maskedMCPToken: String {
        let t = state.mcpToken
        guard t.count > 10 else { return "••••••••" }
        return "\(t.prefix(6))••••••••••••\(t.suffix(4))"
    }

    private var isCheckingUpdates: Bool {
        if case .checking = state.updateCheckStatus { return true }
        return false
    }

    public var body: some View {
        VStack(spacing: 0) {
            settingsHeader
            Rectangle().frame(height: 0.75).foregroundColor(Theme.hairline)

            if state.selectedSettingsTab == .reports {
                reportsTab
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Form {
                    switch state.selectedSettingsTab {
                    case .general: generalTab
                    case .audio: audioTab
                    case .driver: driverTab
                    case .integrations: integrationsTab
                    case .voiceLab: voiceLabTab
                    case .reports: EmptyView()
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(width: 680, height: 560)
        .background(Theme.windowBg)
        .preferredColorScheme(.dark)
        .onAppear {
            ui.portDraft = String(state.apiPort)
        }
        .alert("Uninstall PowerWave Audio Driver?", isPresented: $ui.showUninstallConfirm) {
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
            Text("Removes /Library/Audio/Plug-Ins/HAL/PowerWaveAudio.driver and restarts coreaudiod.")
        }
        .alert("Rotate MCP Bearer Token?", isPresented: $ui.showRotateTokenConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Rotate Token", role: .destructive) {
                do {
                    _ = try state.rotateMCPToken()
                    ui.tokenMessage = "Token rotated · update external clients"
                } catch {
                    ui.tokenMessage = "Rotate failed: \(error.localizedDescription)"
                }
            }
        } message: {
            Text("Existing MCP clients using the previous token will receive 401 Unauthorized until updated.")
        }
        .alert("Reset DSP to Defaults?", isPresented: $ui.showResetDSPConfirm) {
            Button("Cancel", role: .cancel) {}
            Button("Reset DSP", role: .destructive) {
                state.resetPrimaryDSPToDefaults()
            }
        } message: {
            Text("Resets EQ, Gate, De-Esser, Compressor, Limiter, and Voice Isolation on your primary mic to its default profile.")
        }
    }

    // MARK: - Header & 5-Tab Switcher

    private var settingsHeader: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Settings")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.text0)
                Spacer()
                VoxMetadataPill("v\(VoxCoreStorage.appVersion) · \(String(VoxCoreStorage.gitCommit.prefix(7)))", fontSize: 9.5)
                Button { dismiss() } label: {
                    VoxPrimaryButtonLabel("Done")
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 4) {
                ForEach(SettingsTab.allCases) { tab in
                    let selected = state.selectedSettingsTab == tab
                    Button {
                        state.selectedSettingsTab = tab
                    } label: {
                        HStack(spacing: 5) {
                            Text(tab.rawValue)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                .foregroundColor(selected ? Theme.text0 : Theme.text1)
                            if tab == .driver && state.driverStatus.needsAttention {
                                Circle()
                                    .fill(Theme.danger)
                                    .frame(width: 6, height: 6)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            selected ? Theme.controlSurface : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Theme.recessedTrack, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(Theme.deckBg)
    }

    // MARK: - My Reports (GlinkKit 0.4.0)

    @ViewBuilder
    private var reportsTab: some View {
        if let store = state.glinkStore {
            GlinkMyReportsView(store: store, includeDiagnosticsByDefault: false)
                .background(Theme.windowBg)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "tray")
                    .font(.system(size: 28, weight: .light))
                    .foregroundColor(Theme.text2)
                Text("My Reports")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(Theme.text0)
                Text("In-app reporting is enabled in official PowerWave builds.")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.text2)
                    .multilineTextAlignment(.center)
                Button("Open GitHub Issues") {
                    if let url = URL(string: "https://github.com/kitze/powerwave/issues") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.windowBg)
        }
    }

    // MARK: - General

    @ViewBuilder
    private var generalTab: some View {
        Section("Startup & Menu Bar") {
            Toggle("Launch at Login", isOn: Binding(
                get: { state.preferences.launchAtLogin },
                set: { state.setLaunchAtLogin($0) }
            ))
            Toggle("Show Menu Bar Icon", isOn: Binding(
                get: { state.preferences.showMenuBarIcon },
                set: { state.setShowMenuBarIcon($0) }
            ))
            Toggle("Keep Running in Menu Bar", isOn: Binding(
                get: { state.preferences.keepAliveInMenuBar },
                set: { state.setKeepAliveInMenuBar($0) }
            ))
            .disabled(!state.preferences.showMenuBarIcon)
        }

        Section("Updates") {
            Toggle("Auto-Check for Updates", isOn: Binding(
                get: { state.preferences.autoCheckUpdates },
                set: { state.setAutoCheckUpdates($0) }
            ))
            .disabled(VoxCoreStorage.isDevBuild)

            Toggle("Auto-Download Updates", isOn: Binding(
                get: { state.preferences.autoDownloadUpdates },
                set: { state.setAutoDownloadUpdates($0) }
            ))
            .disabled(VoxCoreStorage.isDevBuild || !state.preferences.autoCheckUpdates)

            Picker("Update Channel", selection: Binding(
                get: { state.preferences.updateChannel },
                set: { state.setUpdateChannel($0) }
            )) {
                Text("Stable").tag("stable")
                Text("Dev").tag("dev")
            }
            .pickerStyle(.segmented)

            LabeledContent("Current Build") {
                HStack(spacing: 6) {
                    VoxMetadataPill("v\(VoxCoreStorage.appVersion)", fontSize: 9.5)
                    VoxMetadataPill(String(VoxCoreStorage.gitCommit.prefix(7)), fontSize: 9.5)
                    if VoxCoreStorage.isDevBuild {
                        VoxMetadataPill("DEV", fontSize: 9.5)
                    }
                }
            }

            HStack {
                if let msg = state.updateCheckStatus.displayText {
                    HStack(spacing: 6) {
                        statusDot(for: state.updateCheckStatus)
                        Text(msg)
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text1)
                            .lineLimit(2)
                    }
                }
                Spacer()
                Button {
                    state.checkForUpdates()
                } label: {
                    VoxSecondaryButtonLabel(isCheckingUpdates ? "Checking…" : "Check for Updates Now…", compact: true)
                }
                .buttonStyle(.plain)
                .disabled(isCheckingUpdates)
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

    @ViewBuilder
    private func statusDot(for status: UpdateCheckStatus) -> some View {
        switch status {
        case .checking:
            ProgressView().controlSize(.mini)
        case .upToDate:
            Circle().fill(Theme.signal).frame(width: 6, height: 6)
        case .feedUnavailable:
            Circle().fill(Theme.warning).frame(width: 6, height: 6)
        case .error:
            Circle().fill(Theme.danger).frame(width: 6, height: 6)
        case .idle:
            EmptyView()
        }
    }

    // MARK: - Audio

    @ViewBuilder
    private var audioTab: some View {
        let ioMs = (Double(state.bufferFrames) / max(8000.0, state.sampleRate)) * 1000.0 * 2.0

        Section("Engine") {
            HStack {
                Picker("Default Monitor Output", selection: Binding(
                    get: { state.monitorOutputUID },
                    set: { state.setMonitorOutput($0) }
                )) {
                    ForEach(state.outputDevices) { dev in
                        Text(dev.name).tag(dev.uid)
                    }
                }
                Button("Refresh") {
                    state.refreshDevicesAndReconnect()
                }
                .controlSize(.small)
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

            Picker("Buffer Size (frames)", selection: Binding(
                get: { state.bufferFrames },
                set: { state.setBufferFrames($0) }
            )) {
                Text("32").tag(UInt32(32))
                Text("64").tag(UInt32(64))
                Text("128").tag(UInt32(128))
                Text("256").tag(UInt32(256))
                Text("512").tag(UInt32(512))
            }
            .pickerStyle(.segmented)

            LabeledContent("Latency") {
                Text(String(format: "%.1f ms Monitor · %.1f ms I/O", state.latencyMs, ioMs))
                    .font(Theme.mono11)
                    .foregroundColor(Theme.text0)
                    .monospacedDigit()
            }
        }

        Section("Rig & Defaults") {
            HStack {
                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        state.openOnboarding(step: 1)
                    }
                } label: {
                    VoxPrimaryButtonLabel("Run Hardware Setup Wizard…")
                }
                .buttonStyle(.plain)

                Spacer()

                Button("Reset DSP to Defaults") {
                    ui.showResetDSPConfirm = true
                }
                .buttonStyle(.bordered)
                .tint(Theme.danger)
                .controlSize(.small)
            }
        }
    }

    // MARK: - Driver

    @ViewBuilder
    private var driverTab: some View {
        Section {
            LabeledContent("PowerWaveAudio.driver") {
                HStack(spacing: 8) {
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
                Text("HAL Virtual Audio Driver")
                if state.driverStatus.needsAttention {
                    HStack(spacing: 4) {
                        Circle().fill(Theme.danger).frame(width: 5, height: 5)
                        Text(driverBadgeText)
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(Theme.danger)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.danger.opacity(0.14), in: Capsule())
                } else {
                    HStack(spacing: 4) {
                        Circle().fill(Theme.signal).frame(width: 5, height: 5)
                        Text("LIVE")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(Theme.signal)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Theme.signal.opacity(0.12), in: Capsule())
                }
            }
        }

        Section("Virtual Buses") {
            LabeledContent("PowerWave MicFX") {
                busStatusBadge(connected: state.engine.isMicFXDriverConnected)
            }
            LabeledContent("PowerWave Stream") {
                busStatusBadge(connected: state.engine.isStreamDriverConnected)
            }
        }
    }

    private func busStatusBadge(connected: Bool) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(connected ? Theme.signal : Theme.text2)
                .frame(width: 6, height: 6)
            Text(connected ? "Connected" : "Offline")
                .font(Theme.mono11)
                .foregroundColor(connected ? Theme.text0 : Theme.text2)
        }
    }

    // MARK: - Integrations

    @ViewBuilder
    private var integrationsTab: some View {
        let mcpURL = "http://127.0.0.1:\(state.apiPort)/mcp"
        let cliPath = VoxCoreStorage.voxcoreMCPCLIPath()

        Section("MCP Server") {
            LabeledContent("Endpoint") {
                HStack(spacing: 8) {
                    Text("\(mcpURL) · \(VoxCoreMCPServer.toolCount) tools")
                        .font(Theme.mono10)
                        .foregroundColor(Theme.text1)
                    Button(ui.copiedTag == "url" ? "Copied" : "Copy URL") {
                        copyText(mcpURL, tag: "url")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }

            LabeledContent("Bearer Token") {
                HStack(spacing: 8) {
                    Text(maskedMCPToken)
                        .font(Theme.mono10)
                        .foregroundColor(Theme.text2)
                    Button(ui.copiedTag == "token" ? "Copied" : "Copy Token") {
                        copyText(state.mcpToken, tag: "token")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    Button("Rotate Token") {
                        ui.showRotateTokenConfirm = true
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.danger)
                    .controlSize(.mini)
                }
            }

            if let msg = ui.tokenMessage {
                Text(msg)
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text1)
            }

            LabeledContent("CLI Bridge") {
                HStack(spacing: 8) {
                    Text(cliPath)
                        .font(Theme.mono10)
                        .foregroundColor(Theme.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button(ui.copiedTag == "cli" ? "Copied" : "Copy Path") {
                        copyText(cliPath, tag: "cli")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }

        Section("Freedeck & Control Port") {
            LabeledContent("WebSocket") {
                Text("ws://127.0.0.1:\(String(state.apiPort)) · \(DriverInstaller.isFreedeckPluginInstalled ? "Installed" : "Not found") · \(state.wsClientsCount) client(s)")
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text1)
            }

            LabeledContent("Control Port") {
                HStack(spacing: 8) {
                    TextField("", text: $ui.portDraft)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .font(Theme.mono11)
                        .frame(width: 84)
                    Button("Apply") {
                        if let p = Int(ui.portDraft.trimmingCharacters(in: .whitespaces)), p >= 1024, p <= 65535 {
                            state.apiPort = UInt16(p)
                            state.saveConfiguration()
                            ui.portSavedNote = "Saved (restart to bind :\(p))"
                        } else {
                            ui.portSavedNote = "Enter 1024–65535"
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
            if let note = ui.portSavedNote {
                Text(note)
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text2)
            }
        }
    }

    // MARK: - Voice Lab

    @ViewBuilder
    private var voiceLabTab: some View {
        Section("Recordings") {
            LabeledContent("Folder") {
                Text(state.voiceLabStore.directory.path)
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text2)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            HStack {
                VoxMetadataPill("\(state.voiceLabTakes.count) takes saved", fontSize: 9.5)
                Spacer()
                Button(ui.copiedTag == "rec" ? "Copied" : "Copy Path") {
                    copyText(state.voiceLabStore.directory.path, tag: "rec")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button {
                    state.openRecordingsFolder()
                } label: {
                    VoxPrimaryButtonLabel("Reveal in Finder")
                }
                .buttonStyle(.plain)
            }
        }

        Section("Defaults & Retention") {
            Picker("Default Record Length", selection: Binding(
                get: {
                    let cur = state.preferences.voiceLabDefaultDurationSeconds
                    if cur >= 12.5 { return 15.0 }
                    if cur >= 7.5 { return 10.0 }
                    return 5.0
                },
                set: { state.setVoiceLabDefaultDuration($0) }
            )) {
                Text("5 s").tag(5.0)
                Text("10 s").tag(10.0)
                Text("15 s").tag(15.0)
            }
            .pickerStyle(.segmented)

            Picker("Max Takes Retention", selection: Binding(
                get: { state.preferences.voiceLabMaxTakes },
                set: { state.setVoiceLabMaxTakes($0) }
            )) {
                Text("Unlimited").tag(0)
                Text("25 takes").tag(25)
                Text("50 takes").tag(50)
                Text("100 takes").tag(100)
            }
        }
    }

    private func copyText(_ value: String, tag: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
        ui.copiedTag = tag
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            if ui.copiedTag == tag { ui.copiedTag = nil }
        }
    }
}
