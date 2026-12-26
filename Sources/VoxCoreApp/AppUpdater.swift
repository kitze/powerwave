import Foundation
import Sparkle
import VoxCoreCore

@MainActor
public final class AppUpdater: ObservableObject {
    private let controller: SPUStandardUpdaterController
    public let isPackagedApp: Bool
    private let feedURLString: String
    private var preflightTask: Task<Void, Never>?

    public init() {
        let rawFeed = (Bundle.main.infoDictionary?["SUFeedURL"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.feedURLString = rawFeed
        #if DEBUG
        let packaged = false
        #else
        let path = Bundle.main.bundlePath
        let packaged = path.hasSuffix(".app")
            && !path.contains(".build")
            && !path.contains("DerivedData")
            && !path.contains("Xcode")
            && !VoxCoreStorage.isDevBuild
            && !rawFeed.isEmpty
        #endif
        self.isPackagedApp = packaged
        self.controller = SPUStandardUpdaterController(
            startingUpdater: packaged,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    public func syncPreferences(autoCheck: Bool, autoDownload: Bool, channel: String) {
        guard isPackagedApp else { return }
        controller.updater.automaticallyChecksForUpdates = autoCheck
        controller.updater.automaticallyDownloadsUpdates = autoDownload
    }

    public func checkForUpdates(state: AppState, openSettingsOnInlineStatus: Bool = false) {
        if VoxCoreStorage.isDevBuild {
            state.updateCheckStatus = .feedUnavailable("Updates disabled in Dev builds.")
            if openSettingsOnInlineStatus {
                state.selectedSettingsTab = .general
                state.showSettings = true
            }
            return
        }
        guard isPackagedApp, let feedURL = URL(string: feedURLString) else {
            state.updateCheckStatus = .feedUnavailable("Install a signed release build to check for updates.")
            if openSettingsOnInlineStatus {
                state.selectedSettingsTab = .general
                state.showSettings = true
            }
            return
        }

        preflightTask?.cancel()
        state.updateCheckStatus = .checking
        let version = VoxCoreStorage.appVersion

        preflightTask = Task { [weak self] in
            var req = URLRequest(url: feedURL)
            req.httpMethod = "GET"
            req.timeoutInterval = 6.0
            req.cachePolicy = .reloadIgnoringLocalCacheData

            let result: UpdateCheckStatus
            var feedReady = false
            do {
                let (data, response) = try await URLSession.shared.data(for: req)
                guard !Task.isCancelled else { return }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 404 || status == 410 {
                    result = .feedUnavailable("Update feed not published yet · v\(version)")
                } else if !(200...299).contains(status) {
                    result = .error("Update server unreachable (HTTP \(status))")
                } else {
                    let body = String(data: data.prefix(4096), encoding: .utf8)?.lowercased() ?? ""
                    if body.contains("<rss") || body.contains("<feed") {
                        feedReady = true
                        result = .idle
                    } else {
                        result = .feedUnavailable("Update feed not published yet · v\(version)")
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                result = .error("Update server unreachable — check connection and try again.")
            }

            await MainActor.run {
                state.updateCheckStatus = result
                if feedReady {
                    self?.controller.checkForUpdates(nil)
                } else if openSettingsOnInlineStatus {
                    state.selectedSettingsTab = .general
                    state.showSettings = true
                }
            }
        }
    }
}
