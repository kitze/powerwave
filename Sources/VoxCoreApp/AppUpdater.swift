import Foundation
import Sparkle
import VoxCoreCore

@MainActor
public final class AppUpdater: ObservableObject {
    private let controller: SPUStandardUpdaterController
    public let isPackagedApp: Bool

    public init() {
        #if DEBUG
        let packaged = false
        #else
        let path = Bundle.main.bundlePath
        let feedURL = (Bundle.main.infoDictionary?["SUFeedURL"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let packaged = path.hasSuffix(".app")
            && !path.contains(".build")
            && !path.contains("DerivedData")
            && !path.contains("Xcode")
            && !VoxCoreStorage.isDevBuild
            && !feedURL.isEmpty
        #endif
        self.isPackagedApp = packaged
        self.controller = SPUStandardUpdaterController(
            startingUpdater: packaged,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
    }

    public func checkForUpdates() {
        guard isPackagedApp else { return }
        controller.checkForUpdates(nil)
    }
}
