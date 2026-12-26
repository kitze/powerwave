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
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.cyan)
                    .controlSize(.small)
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
                    Text(plugin.format.rawValue)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(plugin.format == .audioUnit ? Theme.cyan : Theme.violet)
                        .frame(width: 34)
                        .padding(.vertical, 2)
                        .background(Theme.bg0)
                        .cornerRadius(4)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(plugin.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.text0)
                        Text(plugin.vendor)
                            .font(.system(size: 10))
                            .foregroundColor(Theme.text2)
                    }

                    Spacer()

                    Button("Add") {
                        state.addFXPlugin(plugin, toChannelID: targetChannelID)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.cyan)
                    .controlSize(.small)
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
    @Published var apps: [RunningAudioApp] = []
}

/// Native macOS CoreAudio Process Tap App Picker (Spotify, Freedeck, Chrome, Discord, etc.)
public struct AddAppTapSheet: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ui = TapPickerUIState()

    public var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text("Add App Audio Channel (CoreAudio Process Tap)")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(Theme.text0)
                Spacer()
                Button("Refresh") { ui.apps = CoreAudioDevices.runningAppsForTapping() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Button("Close") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            List(ui.apps) { app in
                HStack(spacing: 10) {
                    Circle()
                        .fill(app.isActiveAudio ? Theme.emerald : Theme.text2.opacity(0.4))
                        .frame(width: 8, height: 8)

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
                        Text("ACTIVE")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(Theme.emerald)
                    }

                    Button("Add Strip") {
                        state.addAppTapChannel(bundleID: app.bundleID, appName: app.name)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.cyan)
                    .controlSize(.small)
                }
            }
            .listStyle(.inset)
        }
        .padding(14)
        .frame(width: 500, height: 420)
        .background(Theme.bg1)
        .onAppear {
            ui.apps = CoreAudioDevices.runningAppsForTapping()
        }
    }
}
