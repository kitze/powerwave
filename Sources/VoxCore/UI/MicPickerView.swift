import SwiftUI

private final class MicPickerUIState: ObservableObject {
    @Published var query: String = ""
    @Published var filter: String = "ALL"
}

/// Crisp 32x32 / 36x36 / card microphone studio render loaded from VoxCoreCore Resources/Mics.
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
        Group {
            if let p = profile, let img = MicImageLoader.image(forImageName: p.imageName) {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipped()
            } else {
                ZStack {
                    Color(hex: 0x18191E)
                    Image(systemName: "mic.fill")
                        .font(.system(size: size * 0.44, weight: .semibold))
                        .foregroundColor(Theme.cyan)
                }
                .frame(width: size, height: size)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.75))
    }
}

/// 20-Mic Studio Gallery Picker Sheet with Auto-Detection Banner & 1-Click Preset Application.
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
        return MicrophoneLibrary.search(ui.query, category: cat, connection: conn)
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
        .frame(width: 720, height: 610)
        .background(Theme.windowBg)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func detectionBanner(_ det: HardwareDetectionResult) -> some View {
        switch det {
        case .exactMic(let profile, let dev):
            HStack(spacing: 10) {
                MicThumbnailView(profile: profile, size: 36, cornerRadius: 8)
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

        case .xlrInterface(let iface, _, let dev, let suggested):
            HStack(spacing: 10) {
                Image(systemName: "cable.connector")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.cyan)
                    .frame(width: 32, height: 32)
                    .background(Theme.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Detected \(iface) (\(dev))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.text0)
                    Text("Pick the XLR mic plugged in — suggested: \(suggested.compactMap { MicrophoneLibrary.profile(id: $0)?.model }.prefix(4).joined(separator: ", "))")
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
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let img = MicImageLoader.image(forImageName: mic.imageName) {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 36, weight: .semibold))
                            .foregroundColor(Theme.cyan)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 128)
                .background(Color(hex: 0x111216))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))

                HStack(spacing: 4) {
                    Text(mic.connection.rawValue)
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundColor(mic.connection == .xlr ? Theme.amber : Theme.cyan)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.black.opacity(0.65), in: Capsule())
                }
                .padding(6)
            }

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
