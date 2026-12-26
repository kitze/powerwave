import AppKit
import SwiftUI
import VoxCoreCore

@MainActor
final class VoxCoreAppDelegate: NSObject, NSApplicationDelegate {
    var onWillTerminate: (() -> Void)?
    var shouldKeepAlive: (() -> Bool)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(shouldKeepAlive?() ?? true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        onWillTerminate?()
    }
}

@main
struct VoxCoreApplication: App {
    @NSApplicationDelegateAdaptor(VoxCoreAppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()
    @StateObject private var updater = AppUpdater()

    private var windowTitle: String {
        VoxCoreStorage.isDevBuild ? "VoxCore Dev" : "VoxCore"
    }

    private func showMainConsole() {
        NSApp.activate(ignoringOtherApps: true)
        for w in NSApp.windows where w.title == windowTitle || w.isVisible {
            w.makeKeyAndOrderFront(nil)
        }
    }

    var body: some Scene {
        WindowGroup(windowTitle) {
            MainConsoleView(state: state)
                .onAppear {
                    appDelegate.onWillTerminate = { [weak state] in
                        state?.prepareForTermination()
                    }
                    appDelegate.shouldKeepAlive = { [weak state] in
                        guard let state else { return true }
                        return state.preferences.keepAliveInMenuBar && state.preferences.showMenuBarIcon
                    }
                    state.onCheckForUpdates = { [weak state, weak updater] in
                        guard let state else { return }
                        updater?.checkForUpdates(state: state, openSettingsOnInlineStatus: false)
                    }
                    state.onSyncUpdaterPreferences = { [weak updater] autoCheck, autoDownload, channel in
                        updater?.syncPreferences(autoCheck: autoCheck, autoDownload: autoDownload, channel: channel)
                    }
                    updater.syncPreferences(
                        autoCheck: state.preferences.autoCheckUpdates,
                        autoDownload: state.preferences.autoDownloadUpdates,
                        channel: state.preferences.updateChannel
                    )
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 820)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    showMainConsole()
                    state.showSettings = true
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("View") {
                Button("Studio") { state.selectedWorkspaceTab = .studio }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Voice Lab") { state.selectedWorkspaceTab = .voiceLab }
                    .keyboardShortcut("2", modifiers: .command)
            }
            if !VoxCoreStorage.isDevBuild {
                CommandGroup(after: .appInfo) {
                    Button("Check for Updates…") {
                        showMainConsole()
                        updater.checkForUpdates(state: state, openSettingsOnInlineStatus: true)
                    }
                }
            }
        }

        MenuBarExtra(isInserted: Binding(
            get: { state.preferences.showMenuBarIcon },
            set: { state.setShowMenuBarIcon($0) }
        )) {
            if let mic = state.channels.first {
                Button(mic.mutedMicFX ? "Unmute SM7B MicFX" : "Mute SM7B MicFX") {
                    var updated = mic
                    updated.mutedMicFX.toggle()
                    state.channelDidMutate(updated)
                }
                Button(mic.voiceIsolationEnabled ? "Disable Voice Isolation (ANE)" : "Enable Voice Isolation (ANE)") {
                    var updated = mic
                    updated.voiceIsolationEnabled.toggle()
                    state.channelDidMutate(updated)
                }
                Divider()
                Menu("SM7B Preset (\(state.activePresetName))") {
                    ForEach(SM7BPresets.all) { p in
                        Button(p.name) { state.applyPreset(p, toChannelID: mic.id) }
                    }
                }
            }
            Divider()
            Button("Show \(windowTitle) Console") {
                showMainConsole()
            }
            Button("Settings…") {
                showMainConsole()
                state.showSettings = true
            }
            if !VoxCoreStorage.isDevBuild {
                Button("Check for Updates…") {
                    showMainConsole()
                    updater.checkForUpdates(state: state, openSettingsOnInlineStatus: true)
                }
            }
            Divider()
            Button("Quit \(windowTitle)") {
                state.prepareForTermination()
                NSApp.terminate(nil)
            }
        } label: {
            let muted = state.channels.first?.mutedMicFX ?? false
            Image(systemName: muted ? "mic.slash.fill" : "waveform")
        }
    }
}
