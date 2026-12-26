import SwiftUI

private final class BrowserUIState: ObservableObject {
    @Published var query: String = ""
    @Published var filter: String = "ALL"
}

/// Searchable Audio Unit (.component) + VST3 (.vst3) Browser Sheet
public struct PluginBrowserSheet: View {
    @ObservedObject var state: AppState
    let targetChannelID: String
    @Environment(\.dismiss) private var dismiss

    @StateObject private var ui = BrowserUIState()

    private var filtered: [AvailablePlugin] {
        state.availablePlugins.filter { p in
            let matchFilter: Bool
            switch ui.filter {
            case "ELGATO": matchFilter = p.isElgato
            case "3RD":    matchFilter = !p.isApple
            case "APPLE":  matchFilter = p.isApple
            case "VST3":   matchFilter = p.format == .vst3
            default:       matchFilter = true
            }
            if !matchFilter { return false }
            if ui.query.isEmpty { return true }
            return p.name.localizedCaseInsensitiveContains(ui.query) || p.vendor.localizedCaseInsensitiveContains(ui.query)
        }
    }

    public var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Add Audio Unit / VST3 Plugin")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Theme.text0)
                Spacer()
                Button("Rescan") { state.rescanPlugins() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button { dismiss() } label: {
                    VoxPrimaryButtonLabel("Done")
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                TextField("Search Elgato, Voice Focus, EQ, Compressor, FabFilter...", text: $ui.query)
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: $ui.filter) {
                    Text("All (\(state.availablePlugins.count))").tag("ALL")
                    Text("Elgato").tag("ELGATO")
                    Text("3rd Party").tag("3RD")
                    Text("VST3").tag("VST3")
                    Text("Apple").tag("APPLE")
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 300)
            }

            List(filtered) { plugin in
                HStack(spacing: 10) {
                    VoxMetadataPill(plugin.format.rawValue, fontSize: 9)
                        .frame(width: 40)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(plugin.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.text0)
                        Text(plugin.vendor)
                            .font(.system(size: 10))
                            .foregroundColor(Theme.text2)
                    }

                    Spacer()

                    Button {
                        state.addFXPlugin(plugin, toChannelID: targetChannelID)
                        dismiss()
                    } label: {
                        VoxSecondaryButtonLabel("Add", compact: true)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset)
        }
        .padding(14)
        .frame(width: 600, height: 460)
        .background(Theme.bg1)
    }
}

private final class TapPickerUIState: ObservableObject {
    @Published var mode: String = "APPS"
    @Published var apps: [RunningAudioApp] = []
    @Published var selectedBundleIDs: Set<String> = []
    @Published var groupName: String = ""
    @Published var selectedDeviceUID: String = ""
    @Published var inputMode: HardwareInputMode = .monoCh1
    @Published var hwName: String = ""
}

/// Unified Add Channel sheet — Multi-App Process Tap group OR Hardware Mic input!
public struct AddAppTapSheet: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ui = TapPickerUIState()

    private let templates: [(name: String, ids: [String])] = [
        ("Music", ["com.spotify.client", "com.apple.Music"]),
        ("Browser", ["com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser"]),
        ("Comms", ["com.hnc.Discord", "us.zoom.xos", "com.tinyspeck.slackmacgap"]),
        ("Sounds", ["com.kitze.freedeck"])
    ]

    public var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Add Channel")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.text0)
                Spacer()
                Picker("", selection: $ui.mode) {
                    Text("App Group").tag("APPS")
                    Text("Hardware Mic").tag("HW")
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 210)
                .controlSize(.small)
                Button("Close") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            if ui.mode == "APPS" {
                appGroupTab
            } else {
                hardwareMicTab
            }
        }
        .padding(16)
        .frame(width: 560, height: 500)
        .background(Theme.bg1)
        .preferredColorScheme(.dark)
        .onAppear {
            if ui.selectedDeviceUID.isEmpty, let first = state.inputDevices.first {
                ui.selectedDeviceUID = first.uid
                ui.hwName = first.name
            }
            applyPreselection()
            reloadApps()
        }
        .onChange(of: state.addAppPreselectedBundleIDs) { _, _ in
            applyPreselection()
        }
        .onChange(of: state.addAppPreselectedGroupName) { _, _ in
            applyPreselection()
        }
        .onChange(of: state.addAppExcludedBundleIDs) { _, _ in
            reloadApps()
        }
    }

    private func applyPreselection() {
        if !state.addAppPreselectedBundleIDs.isEmpty {
            ui.selectedBundleIDs = Set(state.addAppPreselectedBundleIDs)
        }
        if !state.addAppPreselectedGroupName.isEmpty {
            ui.groupName = state.addAppPreselectedGroupName
        }
    }

    private func reloadApps() {
        let excluded = state.addAppExcludedBundleIDs
        let onlyIcons = state.addAppOnlyWithIcons
        Task.detached(priority: .userInitiated) {
            let apps = CoreAudioDevices.runningAppsForTapping().filter {
                !excluded.contains($0.bundleID.lowercased())
            }
            await MainActor.run {
                if onlyIcons {
                    ui.apps = apps.filter { AppIconCache.shared.icon(forBundleID: $0.bundleID) != nil }
                } else {
                    ui.apps = apps
                }
            }
        }
    }

    private var appGroupTab: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(templates, id: \.name) { tmpl in
                    Button(tmpl.name) {
                        ui.groupName = tmpl.name
                        ui.selectedBundleIDs = Set(tmpl.ids)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help("Quick-select apps for a \(tmpl.name) channel")
                }
                Spacer()
                Button("Refresh") {
                    AppIconCache.shared.resetMissing()
                    reloadApps()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }

            List(ui.apps) { app in
                let checked = ui.selectedBundleIDs.contains(app.bundleID)
                HStack(spacing: 10) {
                    Button {
                        if checked {
                            ui.selectedBundleIDs.remove(app.bundleID)
                        } else {
                            ui.selectedBundleIDs.insert(app.bundleID)
                        }
                    } label: {
                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                            .font(.system(size: 14))
                            .foregroundColor(checked ? Theme.cyan : Theme.text2)
                    }
                    .buttonStyle(.plain)
                    .help("Include \(app.name) in a multi-app group")

                    AppIconStackView(
                        apps: [TappedApp(bundleID: app.bundleID, appName: app.name)],
                        size: 24
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.text0)
                        Text(app.bundleID)
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text2)
                    }

                    Spacer()

                    if app.isActiveAudio {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Theme.signal)
                                .frame(width: 5, height: 5)
                            Text("ACTIVE")
                                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                .foregroundColor(Theme.metadata)
                        }
                    }

                    Button("Add") {
                        state.addAppTapChannel(bundleID: app.bundleID, appName: app.name)
                        dismiss()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Create a channel capturing only \(app.name)")
                }
            }
            .listStyle(.inset)

            if !ui.selectedBundleIDs.isEmpty {
                HStack(spacing: 8) {
                    TextField("Group name (e.g. Music, Browser, Comms)", text: $ui.groupName)
                        .textFieldStyle(.roundedBorder)
                        .controlSize(.small)
                    Button {
                        let byID = Dictionary(uniqueKeysWithValues: ui.apps.map { ($0.bundleID, $0.name) })
                        let selected = ui.selectedBundleIDs.sorted().map { bid in
                            TappedApp(bundleID: bid, appName: byID[bid] ?? bid)
                        }
                        state.addAppTapChannel(apps: selected, name: ui.groupName.isEmpty ? nil : ui.groupName)
                        dismiss()
                    } label: {
                        VoxPrimaryButtonLabel("Add Group (\(ui.selectedBundleIDs.count))")
                    }
                    .buttonStyle(.plain)
                    .help("Create one mixer strip combining all selected apps")
                }
                .padding(.top, 2)
            }
        }
    }

    private var hardwareMicTab: some View {
        let selectedDev = state.inputDevices.first { $0.uid == ui.selectedDeviceUID }
        let detection = selectedDev.map {
            MicrophoneLibrary.detect(deviceName: $0.name, manufacturer: $0.manufacturer, uid: $0.uid)
        }

        return Form {
            Section("Input Device") {
                Picker("Device", selection: Binding(
                    get: { ui.selectedDeviceUID },
                    set: { uid in
                        ui.selectedDeviceUID = uid
                        if let dev = state.inputDevices.first(where: { $0.uid == uid }) {
                            ui.hwName = dev.name
                        }
                    }
                )) {
                    ForEach(state.inputDevices) { dev in
                        Text(dev.name).tag(dev.uid)
                    }
                }

                Picker("Channels", selection: $ui.inputMode) {
                    ForEach(HardwareInputMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }

                TextField("Strip Name", text: $ui.hwName)
                    .textFieldStyle(.roundedBorder)
            }

            if let det = detection {
                Section("Detected Hardware") {
                    switch det {
                    case .exactMic(let profile, _):
                        HStack(spacing: 10) {
                            MicThumbnailView(profile: profile, size: 38, cornerRadius: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.displayName)
                                    .font(.system(size: 12, weight: .semibold))
                                Text(profile.tagline)
                                    .font(Theme.mono10)
                                    .foregroundColor(Theme.text2)
                                    .lineLimit(2)
                            }
                        }
                    case .xlrInterface(let ifaceID, let iface, _, _, _):
                        HStack(spacing: 10) {
                            if let profile = InterfaceLibrary.profile(id: ifaceID) {
                                FloatingHardwareCutoutView(audioInterface: profile, width: 64, height: 40, shadowTier: .thumbnail)
                            } else {
                                Image(systemName: "cable.connector")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(Theme.text1)
                            }
                            Text("\(iface) — pick your XLR mic in Studio after adding")
                                .font(.system(size: 11))
                                .foregroundColor(Theme.text1)
                        }
                    case .generic(let name):
                        Text(name)
                            .font(.system(size: 11))
                            .foregroundColor(Theme.text2)
                    }
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button("Add Hardware Channel") {
                        guard !ui.selectedDeviceUID.isEmpty else { return }
                        let label = ui.hwName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let finalName = label.isEmpty ? (selectedDev?.name ?? "Mic") : label
                        let added = state.addHardwareChannel(deviceUID: ui.selectedDeviceUID, inputMode: ui.inputMode, name: finalName)
                        if case .exactMic(let profile, _) = detection {
                            state.selectMicrophoneProfile(profile, forChannelID: added.id, applyPreset: true)
                        }
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.cyan)
                    .disabled(ui.selectedDeviceUID.isEmpty)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
