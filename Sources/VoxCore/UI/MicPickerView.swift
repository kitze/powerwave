import SwiftUI
import AppKit

private final class MicPickerUIState: ObservableObject {
    @Published var query: String = ""
    @Published var filter: String = "ALL"
}

private final class InterfacePickerUIState: ObservableObject {
    @Published var query: String = ""
}

/// Lifted flat graphite hardware backdrop — silhouette separation with zero white spotlight or glow.
public struct StudioHardwareBackdrop: View {
    public var cornerRadius: CGFloat

    public init(cornerRadius: CGFloat = 12) {
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        shape.fill(
            LinearGradient(
                stops: [
                    .init(color: Color(hex: 0x37393F), location: 0),
                    .init(color: Color(hex: 0x303238), location: 0.55),
                    .init(color: Color(hex: 0x26282D), location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(
            shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75)
        )
    }
}

/// Floating transparent RGBA cutout view for microphones or audio interfaces — zero boxy borders.
public struct FloatingHardwareCutoutView: View {
    public enum Subject {
        case microphone(MicrophoneProfile?)
        case audioInterface(AudioInterfaceProfile?)
    }

    public enum ShadowTier {
        case hero      // 32%, r=7, y=4
        case gallery   // 30%, r=5, y=3
        case thumbnail // 22%, r=2, y=1

        var opacity: Double {
            switch self {
            case .hero: return 0.32
            case .gallery: return 0.30
            case .thumbnail: return 0.22
            }
        }
        var radius: CGFloat {
            switch self {
            case .hero: return 7
            case .gallery: return 5
            case .thumbnail: return 2
            }
        }
        var y: CGFloat {
            switch self {
            case .hero: return 4
            case .gallery: return 3
            case .thumbnail: return 1
            }
        }
    }

    let subject: Subject
    let width: CGFloat
    let height: CGFloat
    let shadowTier: ShadowTier

    public init(
        mic: MicrophoneProfile?,
        size: CGFloat,
        shadowTier: ShadowTier = .gallery
    ) {
        self.subject = .microphone(mic)
        self.width = size
        self.height = size
        self.shadowTier = shadowTier
    }

    public init(
        audioInterface: AudioInterfaceProfile?,
        width: CGFloat,
        height: CGFloat,
        shadowTier: ShadowTier = .hero
    ) {
        self.subject = .audioInterface(audioInterface)
        self.width = width
        self.height = height
        self.shadowTier = shadowTier
    }

    private var loadedImage: NSImage? {
        switch subject {
        case .microphone(let p):
            return p.flatMap { MicImageLoader.image(forImageName: $0.imageName) }
        case .audioInterface(let p):
            return p.flatMap { InterfaceImageLoader.image(forImageName: $0.imageName) }
        }
    }

    private var fallbackSymbol: String {
        switch subject {
        case .microphone: return "mic.fill"
        case .audioInterface: return "slider.horizontal.below.rectangle"
        }
    }

    public var body: some View {
        Group {
            if let img = loadedImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: width, height: height)
                    .shadow(color: .black.opacity(shadowTier.opacity), radius: shadowTier.radius, x: 0, y: shadowTier.y)
            } else {
                ZStack {
                    Circle()
                        .fill(Color.white.opacity(0.06))
                        .frame(width: min(width, height) * 0.72, height: min(width, height) * 0.72)
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: min(width, height) * 0.34, weight: .semibold))
                        .foregroundColor(Theme.text1)
                }
                .frame(width: width, height: height)
            }
        }
    }
}

/// Crisp small badge thumbnail (channel strip / header) rendering transparent mic PNG over lifted graphite tile.
public struct MicThumbnailView: View {
    let profile: MicrophoneProfile?
    let size: CGFloat
    let cornerRadius: CGFloat

    public init(profile: MicrophoneProfile?, size: CGFloat = 36, cornerRadius: CGFloat = 8) {
        self.profile = profile
        self.size = size
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            StudioHardwareBackdrop(cornerRadius: cornerRadius)
            if let p = profile, let img = MicImageLoader.image(forImageName: p.imageName) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(max(1.5, size * 0.06))
                    .shadow(color: .black.opacity(0.22), radius: 2, x: 0, y: 1)
            } else {
                Image(systemName: "mic.fill")
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundColor(Theme.text1)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
    }
}

private struct GalleryPrimaryActionButton: View {
    let title: String
    let isActive: Bool
    let action: () -> Void
    @State private var isHovering: Bool = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if isActive {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(Theme.accent)
                }
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(isActive ? Theme.text0 : (isHovering ? Theme.accent : Theme.text0))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4.5)
            .background(Theme.controlSurface, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}

/// Compact searchable 2-column picker popover for all 20 audio interfaces + Auto-Detect reset.
public struct InterfacePickerPopover: View {
    @ObservedObject var state: AppState
    let channelID: String
    @Binding var isPresented: Bool
    @StateObject private var ui = InterfacePickerUIState()

    private var channel: ChannelModel? {
        state.channels.first { $0.id == channelID }
    }

    private var activeInterfaceID: String? {
        guard let ch = channel else { return nil }
        return state.activeInterfaceProfile(for: ch)?.id
    }

    private var filtered: [AudioInterfaceProfile] {
        InterfaceLibrary.search(ui.query)
    }

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Audio Interface")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.text0)
                Spacer()
                Button {
                    state.selectInterfaceProfile(nil, forChannelID: channelID)
                    isPresented = false
                } label: {
                    VoxSecondaryButtonLabel("Auto-Detect", compact: true)
                }
                .buttonStyle(.plain)
                .help("Clear manual override and auto-detect interface from CoreAudio")
            }

            TextField("Search Focusrite, Wave XLR, RØDE, UA, SSL…", text: $ui.query)
                .textFieldStyle(.roundedBorder)
                .controlSize(.small)

            ScrollView {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(filtered) { iface in
                        let isActive = activeInterfaceID == iface.id
                        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                        Button {
                            state.selectInterfaceProfile(iface, forChannelID: channelID)
                            isPresented = false
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack {
                                    StudioHardwareBackdrop(cornerRadius: 8)
                                    FloatingHardwareCutoutView(
                                        audioInterface: iface,
                                        width: 148,
                                        height: 68,
                                        shadowTier: .gallery
                                    )
                                    .padding(6)
                                }
                                .frame(height: 80)

                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(iface.shortName)
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundColor(Theme.text0)
                                            .lineLimit(1)
                                        Text("\(iface.preampChannels) ch · \(iface.maxGainDb) dB")
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundColor(Theme.text2)
                                    }
                                    Spacer()
                                    if isActive {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundColor(Theme.accent)
                                    }
                                }
                            }
                            .padding(8)
                            .background {
                                shape.fill(Theme.raisedSurface)
                                if isActive { shape.fill(Theme.accent.opacity(0.04)) }
                            }
                            .overlay(shape.strokeBorder(isActive ? Theme.accent.opacity(0.85) : Theme.hairline, lineWidth: isActive ? 1.5 : 0.75))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(12)
        .frame(width: 416, height: 470)
        .background(Theme.windowBg)
        .preferredColorScheme(.dark)
    }
}

/// 20-Mic Studio Gallery Picker Sheet with Transparent Cutouts on Lifted Graphite Cards.
public struct MicPickerSheet: View {
    @ObservedObject var state: AppState
    let channelID: String
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ui = MicPickerUIState()

    private var channel: ChannelModel? {
        state.channels.first { $0.id == channelID }
    }

    private var detection: HardwareDetectionResult? {
        channel.flatMap { state.detectedHardware(for: $0) }
    }

    private var activeInterface: AudioInterfaceProfile? {
        channel.flatMap { state.activeInterfaceProfile(for: $0) }
    }

    private var filtered: [MicrophoneProfile] {
        let cat: MicCategory? = {
            switch ui.filter {
            case "DYNAMIC": return .dynamic
            case "CONDENSER": return .condenser
            case "SHOTGUN": return .shotgun
            default: return nil
            }
        }()
        let conn: MicConnection? = {
            switch ui.filter {
            case "USB": return .usb
            case "XLR": return .xlr
            default: return nil
            }
        }()
        let list = MicrophoneLibrary.search(ui.query, category: cat, connection: conn)
        guard ui.query.isEmpty, ui.filter == "ALL", let suggested = activeInterface?.suggestedMicIDs, !suggested.isEmpty else {
            return list
        }
        let rank = Dictionary(uniqueKeysWithValues: suggested.enumerated().map { ($0.element, $0.offset) })
        return list.sorted { a, b in
            let ra = rank[a.id] ?? Int.max
            let rb = rank[b.id] ?? Int.max
            if ra != rb { return ra < rb }
            return false
        }
    }

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    public var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Microphone Library")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.text0)
                Text("\(MicrophoneLibrary.all.count) studio profiles")
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text2)
                Spacer()
                Button { dismiss() } label: {
                    VoxPrimaryButtonLabel("Done")
                }
                .buttonStyle(.plain)
            }

            if let det = detection {
                detectionBanner(det)
            }

            HStack(spacing: 8) {
                TextField("Search Shure, RØDE, Elgato, Neumann, RE20…", text: $ui.query)
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: $ui.filter) {
                    Text("All").tag("ALL")
                    Text("Dynamic").tag("DYNAMIC")
                    Text("Condenser").tag("CONDENSER")
                    Text("USB").tag("USB")
                    Text("XLR").tag("XLR")
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 310)
            }

            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(filtered) { mic in
                        micCard(mic)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        .padding(16)
        .frame(width: 740, height: 630)
        .background(Theme.windowBg)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func detectionBanner(_ det: HardwareDetectionResult) -> some View {
        switch det {
        case .exactMic(let profile, let dev):
            HStack(spacing: 10) {
                FloatingHardwareCutoutView(mic: profile, size: 42, shadowTier: .thumbnail)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Detected \(profile.displayName)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.text0)
                    Text(dev)
                        .font(Theme.mono10)
                        .foregroundColor(Theme.metadata)
                }
                Spacer()
                Button {
                    state.selectMicrophoneProfile(profile, forChannelID: channelID, applyPreset: true)
                    dismiss()
                } label: {
                    VoxPrimaryButtonLabel("Apply Profile")
                }
                .buttonStyle(.plain)
            }
            .padding(10)
            .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))

        case .xlrInterface(let ifaceID, let ifaceName, _, let dev, let suggested):
            HStack(spacing: 12) {
                if let profile = InterfaceLibrary.profile(id: ifaceID) {
                    FloatingHardwareCutoutView(audioInterface: profile, width: 64, height: 40, shadowTier: .thumbnail)
                } else {
                    Image(systemName: "cable.connector")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Theme.text1)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Detected \(ifaceName) (\(dev))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.text0)
                    Text("Pick your XLR mic — suggested: \(suggested.compactMap { MicrophoneLibrary.profile(id: $0)?.model }.prefix(4).joined(separator: ", "))")
                        .font(Theme.mono10)
                        .foregroundColor(Theme.text2)
                        .lineLimit(1)
                }
                Spacer()
            }
            .padding(10)
            .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))

        case .generic:
            EmptyView()
        }
    }

    private func micCard(_ mic: MicrophoneProfile) -> some View {
        let isSelected = channel?.micProfileID == mic.id
        let isRecommended = activeInterface?.suggestedMicIDs.contains(mic.id) ?? false
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return VStack(alignment: .leading, spacing: 8) {
            ZStack {
                StudioHardwareBackdrop(cornerRadius: 10)

                FloatingHardwareCutoutView(mic: mic, size: 112, shadowTier: .gallery)
                    .padding(.vertical, 6)

                VStack {
                    HStack {
                        if isRecommended {
                            VoxMetadataPill("PAIRING", fontSize: 8)
                        }
                        Spacer()
                        VoxMetadataPill(mic.connection.rawValue, fontSize: 8)
                    }
                    Spacer()
                }
                .padding(7)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 132)

            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(mic.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.text0)
                        .lineLimit(1)
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundColor(Theme.accent)
                    }
                }
                Text(mic.category.rawValue)
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text2)
                Text(mic.tagline)
                    .font(.system(size: 10))
                    .foregroundColor(Theme.text1)
                    .lineLimit(2)
                    .frame(height: 28, alignment: .topLeading)
            }

            HStack(spacing: 6) {
                GalleryPrimaryActionButton(
                    title: isSelected ? "Active" : "Use + EQ",
                    isActive: isSelected
                ) {
                    state.selectMicrophoneProfile(mic, forChannelID: channelID, applyPreset: true)
                    dismiss()
                }

                Button {
                    state.selectMicrophoneProfile(mic, forChannelID: channelID, applyPreset: false)
                    dismiss()
                } label: {
                    VoxSecondaryButtonLabel("Icon", compact: true)
                }
                .buttonStyle(.plain)
                .help("Assign microphone photo only without changing DSP settings")
            }
        }
        .padding(10)
        .background {
            shape.fill(Theme.raisedSurface)
            if isSelected { shape.fill(Theme.accent.opacity(0.04)) }
        }
        .overlay(shape.strokeBorder(isSelected ? Theme.accent.opacity(0.85) : Theme.hairline, lineWidth: isSelected ? 1.5 : 0.75))
    }
}
