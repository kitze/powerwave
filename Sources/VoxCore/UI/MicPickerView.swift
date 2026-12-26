import SwiftUI
import AppKit

private final class MicPickerUIState: ObservableObject {
    @Published var query: String = ""
    @Published var filter: String = "ALL"
}

private final class InterfacePickerUIState: ObservableObject {
    @Published var query: String = ""
}

/// Shared studio radial card backdrop used behind transparent RGBA mic & interface cutouts.
public struct StudioHardwareRadialBackdrop: View {
    public var cornerRadius: CGFloat
    public var accentGlow: Color

    public init(cornerRadius: CGFloat = 12, accentGlow: Color = Theme.cyan) {
        self.cornerRadius = cornerRadius
        self.accentGlow = accentGlow
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            RadialGradient(
                colors: [
                    Color(hex: 0x262933),
                    Color(hex: 0x15171D),
                    Color(hex: 0x0E0F13)
                ],
                center: UnitPoint(x: 0.5, y: 0.42),
                startRadius: 8,
                endRadius: 120
            )
            RadialGradient(
                colors: [accentGlow.opacity(0.09), Color.clear],
                center: UnitPoint(x: 0.5, y: 0.48),
                startRadius: 4,
                endRadius: 80
            )
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.07), lineWidth: 0.75))
    }
}

/// Floating transparent RGBA cutout view for microphones or audio interfaces — zero boxy borders.
public struct FloatingHardwareCutoutView: View {
    public enum Subject {
        case microphone(MicrophoneProfile?)
        case audioInterface(AudioInterfaceProfile?)
    }

    let subject: Subject
    let width: CGFloat
    let height: CGFloat
    var shadowRadius: CGFloat = 10
    var shadowY: CGFloat = 5

    public init(
        mic: MicrophoneProfile?,
        size: CGFloat,
        shadowRadius: CGFloat = 10,
        shadowY: CGFloat = 5
    ) {
        self.subject = .microphone(mic)
        self.width = size
        self.height = size
        self.shadowRadius = shadowRadius
        self.shadowY = shadowY
    }

    public init(
        audioInterface: AudioInterfaceProfile?,
        width: CGFloat,
        height: CGFloat,
        shadowRadius: CGFloat = 10,
        shadowY: CGFloat = 5
    ) {
        self.subject = .audioInterface(audioInterface)
        self.width = width
        self.height = height
        self.shadowRadius = shadowRadius
        self.shadowY = shadowY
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
                    .shadow(color: .black.opacity(0.55), radius: shadowRadius, x: 0, y: shadowY)
            } else {
                ZStack {
                    Circle()
                        .fill(Theme.controlSurface.opacity(0.65))
                        .frame(width: min(width, height) * 0.72, height: min(width, height) * 0.72)
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: min(width, height) * 0.34, weight: .semibold))
                        .foregroundColor(Theme.cyan)
                }
                .frame(width: width, height: height)
            }
        }
    }
}

/// Crisp small badge thumbnail (channel strip / header) rendering transparent mic PNG over subtle radial dark tile.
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
            StudioHardwareRadialBackdrop(cornerRadius: cornerRadius, accentGlow: Theme.cyan)
            if let p = profile, let img = MicImageLoader.image(forImageName: p.imageName) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(max(1.5, size * 0.06))
            } else {
                Image(systemName: "mic.fill")
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundColor(Theme.cyan)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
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
                Button("Auto-Detect") {
                    state.selectInterfaceProfile(nil, forChannelID: channelID)
                    isPresented = false
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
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
                                    StudioHardwareRadialBackdrop(
                                        cornerRadius: 8,
                                        accentGlow: isActive ? Theme.emerald : Theme.cyan
                                    )
                                    FloatingHardwareCutoutView(
                                        audioInterface: iface,
                                        width: 148,
                                        height: 68,
                                        shadowRadius: 7,
                                        shadowY: 3
                                    )
                                    .padding(6)
                                }
                                .frame(height: 80)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(iface.shortName)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(Theme.text0)
                                        .lineLimit(1)
                                    Text("\(iface.preampChannels) ch · \(iface.maxGainDb) dB")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundColor(Theme.text2)
                                }
                            }
                            .padding(8)
                            .background(Theme.raisedSurface, in: shape)
                            .overlay(shape.strokeBorder(isActive ? Theme.emerald : Theme.hairline, lineWidth: isActive ? 1.4 : 0.75))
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

/// 20-Mic Studio Gallery Picker Sheet with Transparent Cutouts on Dark Radial Cards & Auto-Detection Banner.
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
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.cyan)
                    .controlSize(.small)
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
                FloatingHardwareCutoutView(mic: profile, size: 42, shadowRadius: 6, shadowY: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Detected \(profile.displayName)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.text0)
                    Text(dev)
                        .font(Theme.mono10)
                        .foregroundColor(Theme.emerald)
                }
                Spacer()
                Button("Apply Profile") {
                    state.selectMicrophoneProfile(profile, forChannelID: channelID, applyPreset: true)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.emerald)
                .controlSize(.small)
            }
            .padding(10)
            .background(Theme.emerald.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.emerald.opacity(0.35), lineWidth: 0.75))

        case .xlrInterface(let ifaceID, let ifaceName, _, let dev, let suggested):
            HStack(spacing: 12) {
                if let profile = InterfaceLibrary.profile(id: ifaceID) {
                    FloatingHardwareCutoutView(audioInterface: profile, width: 64, height: 40, shadowRadius: 6, shadowY: 3)
                } else {
                    Image(systemName: "cable.connector")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(Theme.cyan)
                        .frame(width: 34, height: 34)
                        .background(Theme.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
                StudioHardwareRadialBackdrop(
                    cornerRadius: 10,
                    accentGlow: isSelected ? Theme.emerald : (isRecommended ? Theme.cyan : Color.white)
                )

                FloatingHardwareCutoutView(mic: mic, size: 112, shadowRadius: 10, shadowY: 5)
                    .padding(.vertical, 6)

                VStack {
                    HStack {
                        if isRecommended {
                            Text("PAIRING")
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundColor(Theme.emerald)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color.black.opacity(0.65), in: Capsule())
                        }
                        Spacer()
                        Text(mic.connection.rawValue)
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(mic.connection == .xlr ? Theme.amber : Theme.cyan)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.black.opacity(0.65), in: Capsule())
                    }
                    Spacer()
                }
                .padding(7)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 132)

            VStack(alignment: .leading, spacing: 2) {
                Text(mic.displayName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.text0)
                    .lineLimit(1)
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
                Button(isSelected ? "Active" : "Use + EQ") {
                    state.selectMicrophoneProfile(mic, forChannelID: channelID, applyPreset: true)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .tint(isSelected ? Theme.emerald : Theme.cyan)
                .controlSize(.small)

                Button("Icon") {
                    state.selectMicrophoneProfile(mic, forChannelID: channelID, applyPreset: false)
                    dismiss()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Assign microphone photo only without changing DSP settings")
            }
        }
        .padding(10)
        .background(Theme.raisedSurface, in: shape)
        .overlay(shape.strokeBorder(isSelected ? Theme.emerald : Theme.hairline, lineWidth: isSelected ? 1.5 : 0.75))
    }
}
