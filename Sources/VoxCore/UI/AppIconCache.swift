import SwiftUI
import AppKit

/// Thread-safe cache of real macOS application icons loaded via NSWorkspace.
@MainActor
public final class AppIconCache {
    public static let shared = AppIconCache()

    private let cache = NSCache<NSString, NSImage>()
    private var missingBundleIDs = Set<String>()

    private var extraAppURLsByBundleID: [String: URL] = [:]

    private init() {
        cache.countLimit = 128
        let args = CommandLine.arguments
        var i = 0
        while i + 1 < args.count {
            if args[i] == "--extra-app-path" {
                let path = args[i + 1]
                let plistURL = URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")
                if let data = try? Data(contentsOf: plistURL),
                   let dict = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
                   let bid = dict["CFBundleIdentifier"] as? String, !bid.isEmpty {
                    extraAppURLsByBundleID[bid] = URL(fileURLWithPath: path)
                }
                i += 2
            } else {
                i += 1
            }
        }
    }

    public func icon(forBundleID bundleID: String) -> NSImage? {
        let key = bundleID as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        if missingBundleIDs.contains(bundleID) {
            return nil
        }

        var resolved: NSImage? = nil
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let url = running.bundleURL {
            resolved = NSWorkspace.shared.icon(forFile: url.path)
        } else if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            resolved = NSWorkspace.shared.icon(forFile: appURL.path)
        } else if let extraURL = extraAppURLsByBundleID[bundleID] {
            resolved = NSWorkspace.shared.icon(forFile: extraURL.path)
        }

        if let img = resolved {
            cache.setObject(img, forKey: key)
            return img
        }
        missingBundleIDs.insert(bundleID)
        return nil
    }

    public func resetMissing() {
        missingBundleIDs.removeAll()
    }
}

/// Renders a real macOS app icon for a single app, or overlapping mini icons for a multi-app group.
public struct AppIconStackView: View {
    let apps: [TappedApp]
    let size: CGFloat
    let fallbackSymbol: String
    let accent: Color

    public init(apps: [TappedApp], size: CGFloat = 20, fallbackSymbol: String = "app.badge.fill", accent: Color = Theme.text1) {
        self.apps = apps
        self.size = size
        self.fallbackSymbol = fallbackSymbol
        self.accent = accent
    }

    public var body: some View {
        let visible = Array(apps.prefix(3))
        let extra = max(0, apps.count - 3)
        let overlap = max(4, size * 0.36)

        if visible.isEmpty {
            Image(systemName: fallbackSymbol)
                .font(.system(size: size * 0.65, weight: .semibold))
                .foregroundColor(accent)
                .frame(width: size, height: size)
        } else if visible.count == 1 {
            singleIcon(visible[0], diameter: size)
        } else {
            HStack(spacing: -overlap) {
                ForEach(Array(visible.enumerated()), id: \.element.bundleID) { idx, app in
                    singleIcon(app, diameter: size)
                        .overlay(
                            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                                .strokeBorder(Theme.raisedSurface, lineWidth: 1.25)
                        )
                        .zIndex(Double(visible.count - idx))
                }
                if extra > 0 {
                    Text("+\(extra)")
                        .font(.system(size: max(8, size * 0.42), weight: .bold, design: .monospaced))
                        .foregroundColor(Theme.text0)
                        .frame(width: size * 0.9, height: size * 0.9)
                        .background(Theme.controlSurface, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.raisedSurface, lineWidth: 1.25))
                        .zIndex(0)
                }
            }
        }
    }

    @ViewBuilder
    private func singleIcon(_ app: TappedApp, diameter: CGFloat) -> some View {
        if let nsImage = AppIconCache.shared.icon(forBundleID: app.bundleID) {
            Image(nsImage: nsImage)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: diameter, height: diameter)
                .clipShape(RoundedRectangle(cornerRadius: diameter * 0.22, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: diameter * 0.22, style: .continuous)
                    .fill(Color.white.opacity(0.06))
                Image(systemName: fallbackSymbol)
                    .font(.system(size: diameter * 0.52, weight: .semibold))
                    .foregroundColor(Theme.text1)
            }
            .frame(width: diameter, height: diameter)
        }
    }
}
