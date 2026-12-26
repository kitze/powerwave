import AppKit
import SwiftUI
import VoxCoreCore

@MainActor
final class VoxCoreAppDelegate: NSObject, NSApplicationDelegate {
    var onWillTerminate: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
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

    var body: some Scene {
        WindowGroup(windowTitle) {
            MainConsoleView(state: state)
                .onAppear {
                    appDelegate.onWillTerminate = { [weak state] in
                        state?.prepareForTermination()
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 820)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("View") {
                Button("Tone") { state.selectedWorkspaceTab = .tone }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Chain") { state.selectedWorkspaceTab = .chain }
                    .keyboardShortcut("2", modifiers: .command)
                Button("Voice Lab") { state.selectedWorkspaceTab = .voiceLab }
                    .keyboardShortcut("3", modifiers: .command)
            }
            if !VoxCoreStorage.isDevBuild {
                CommandGroup(after: .appInfo) {
                    Button("Check for Updates…") {
                        updater.checkForUpdates()
                    }
                    .disabled(!updater.isPackagedApp)
                }
            }
        }

        MenuBarExtra {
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
                NSApp.activate(ignoringOtherApps: true)
                for w in NSApp.windows where w.title == windowTitle || w.isVisible {
                    w.makeKeyAndOrderFront(nil)
                }
            }
            if !VoxCoreStorage.isDevBuild {
                Button("Check for Updates…") {
                    updater.checkForUpdates()
                }
                .disabled(!updater.isPackagedApp)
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
