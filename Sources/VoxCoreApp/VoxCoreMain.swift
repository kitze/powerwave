import AppKit
import SwiftUI
import VoxCoreCore

@MainActor
final class VoxCoreAppDelegate: NSObject, NSApplicationDelegate {
    var onWillTerminate: (() -> Void)?
    var shouldKeepAlive: (() -> Bool)?
    var onOpenSettings: (() -> Void)?
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if mods == .command && event.charactersIgnoringModifiers == "," {
                    self?.onOpenSettings?()
                    return nil
                }
                return event
            }
        }
    }

    @objc private func openSettingsMenuAction(_ sender: Any?) {
        onOpenSettings?()
    }

    func installSettingsMenuItem() {
        guard let appMenu = NSApp.mainMenu?.items.first?.submenu else { return }
        if appMenu.items.contains(where: { $0.action == #selector(openSettingsMenuAction(_:)) }) {
            return
        }
        var insertIdx = 1
        for (idx, item) in appMenu.items.enumerated() {
            let t = item.title
            if t.hasPrefix("About") || t.hasPrefix("Check for Updates") {
                insertIdx = idx + 1
            }
        }
        let targetIdx = min(appMenu.items.count, insertIdx)
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsMenuAction(_:)), keyEquivalent: ",")
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        appMenu.insertItem(NSMenuItem.separator(), at: targetIdx)
        appMenu.insertItem(settingsItem, at: targetIdx + 1)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(shouldKeepAlive?() ?? true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        onWillTerminate?()
    }
}

@main
struct VoxCoreApplication: App {
    @NSApplicationDelegateAdaptor(VoxCoreAppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()
    @StateObject private var updater = AppUpdater()

    private var windowTitle: String {
        VoxCoreStorage.isDevBuild ? "PowerWave Dev" : "PowerWave"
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
                    appDelegate.onOpenSettings = { [weak state] in
                        showMainConsole()
                        state?.showSettings = true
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
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        appDelegate.installSettingsMenuItem()
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 820)
        .windowResizability(.contentMinSize)
        .commands {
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
            CommandGroup(after: .help) {
                if state.glinkStore != nil {
                    Button("Send Feedback / Report a Bug…") {
                        showMainConsole()
                        state.showFeedbackSheet = true
                    }
                }
            }
        }

        MenuBarExtra(isInserted: Binding(
            get: { state.preferences.showMenuBarIcon },
            set: { newValue in
                guard state.preferences.showMenuBarIcon != newValue else { return }
                DispatchQueue.main.async {
                    state.setShowMenuBarIcon(newValue)
                }
            }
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
            if state.glinkStore != nil {
                Button("Send Feedback / Report a Bug…") {
                    showMainConsole()
                    state.showFeedbackSheet = true
                }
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
