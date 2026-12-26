import SwiftUI

private final class OnboardingUIState: ObservableObject {
    @Published var micQuery: String = ""
    @Published var micFilter: String = "ALL"
    @Published var driverActionMessage: String? = nil
    @Published var driverActionFailed: Bool = false
    @Published var isInstallingDriver: Bool = false
}

private struct OnboardingLiveCheckMeter: View {
    @ObservedObject var meters: MeterBus
    let channelID: String

    var body: some View {
        let m = meters.channelMeters[channelID] ?? MeterData()
        let peak = max(m.inputPeakL, m.inputPeakR)
        let status: (label: String, color: Color) = {
            if peak > -1.0 { return ("Too hot — lower gain", Theme.danger) }
            if peak > -28.0 { return ("Clean signal", Theme.signal) }
            if peak > -48.0 { return ("Speaking quietly", Theme.warning) }
            return ("Listening… say check 1–2", Theme.text2)
        }()

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(status.color)
                        .frame(width: 7, height: 7)
                    Text(status.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(status.color)
                }
                Spacer()
                Text(peak <= -90 ? "IN --" : String(format: "IN %.1f dBFS", peak))
                    .font(Theme.mono11)
                    .foregroundColor(Theme.text0)
                    .monospacedDigit()
                Text(m.lufs <= -69 ? "-- LUFS" : String(format: "%.1f LUFS", m.lufs))
                    .font(Theme.mono10)
                    .foregroundColor(Theme.text1)
                    .monospacedDigit()
            }

            HorizontalStereoLEDMeter(
                peakL: m.inputPeakL,
                peakR: m.inputPeakR,
                rmsL: m.rmsL,
                rmsR: m.rmsR,
                segments: 38
            )
            .frame(height: 18)
        }
    }
}

/// Apple-native 3-step Interactive Hardware Setup Wizard:
/// 1. Auto-Detect Rig (Interface or USB Mic + Monitor output)
/// 2. Pick Your Mic & Load Preset (with live rig pairing preview)
/// 3. Live Mic Check & HAL Driver Ready
public struct OnboardingWizardView: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ui = OnboardingUIState()

    public init(state: AppState) {
        self._state = ObservedObject(wrappedValue: state)
    }

    private var primaryMicIndex: Int? {
        if let idx = state.channels.firstIndex(where: { $0.id == state.selectedChannelID && $0.kind.isHardware }) {
            return idx
        }
        return state.channels.firstIndex(where: { $0.kind.isHardware })
    }

    private var primaryMic: ChannelModel? {
        primaryMicIndex.map { state.channels[$0] }
    }

    private var detection: HardwareDetectionResult? {
        primaryMic.flatMap { state.detectedHardware(for: $0) }
    }

    private var activeMicProfile: MicrophoneProfile? {
        if let id = primaryMic?.micProfileID, let p = MicrophoneLibrary.profile(id: id) {
            return p
        }
        if case .exactMic(let p, _) = detection {
            return p
        }
        return MicrophoneLibrary.profile(id: "shure-sm7b")
    }

    private var activeInterfaceProfile: AudioInterfaceProfile? {
        primaryMic.flatMap { state.activeInterfaceProfile(for: $0) }
    }

    private var isExactUSBMic: Bool {
        if case .exactMic = detection { return true }
        return false
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .overlay(Rectangle().fill(Theme.hairline).frame(height: 0.75), alignment: .bottom)

            Group {
                switch state.onboardingStep {
                case 1: stepOneDetectRig
                case 2: stepTwoPickMic
                default: stepThreeMicCheck
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(20)

            footerBar
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Theme.deckBg)
                .overlay(Rectangle().fill(Theme.hairline).frame(height: 0.75), alignment: .top)
        }
        .frame(width: 780, height: 640)
        .background(Theme.windowBg)
        .preferredColorScheme(.dark)
    }

    // MARK: - Header & Footer

    private var headerBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 7) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Theme.accent)
                Text("Hardware Setup")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.text0)
            }

            Spacer()

            HStack(spacing: 6) {
                stepPill(number: 1, title: "Your Rig")
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundColor(Theme.text2)
                stepPill(number: 2, title: "Microphone")
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundColor(Theme.text2)
                stepPill(number: 3, title: "Mic Check")
            }

            Spacer()

            Button("Skip") {
                state.completeOnboarding()
                dismiss()
            }
            .buttonStyle(.plain)
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(Theme.text2)
            .help("Close setup wizard and jump straight to the mixer")
        }
    }

    private func stepPill(number: Int, title: String) -> some View {
        let active = state.onboardingStep == number
        let done = state.onboardingStep > number
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) { state.onboardingStep = number }
        } label: {
            HStack(spacing: 5) {
                if done {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.silver)
                } else {
                    Text("\(number)")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(active ? Theme.windowBg : Theme.text2)
                        .frame(width: 16, height: 16)
                        .background(active ? Theme.accent : Theme.controlSurface, in: Circle())
                }
                Text(title)
                    .font(.system(size: 11, weight: active ? .semibold : .medium))
                    .foregroundColor(active ? Theme.text0 : Theme.text2)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(active ? Theme.controlSurface : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var footerBar: some View {
        HStack {
            if state.onboardingStep > 1 {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { state.onboardingStep -= 1 }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        Text("Back").font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundColor(Theme.text0)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(Theme.controlSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    state.refreshDevices()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .semibold))
                        Text("Rescan").font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundColor(Theme.text0)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(Theme.controlSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Re-scan CoreAudio inputs and outputs")
            }

            Spacer()

            if state.onboardingStep < 3 {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { state.onboardingStep += 1 }
                } label: {
                    VoxPrimaryButtonLabel(state.onboardingStep == 1 ? "Continue" : "Next: Mic Check")
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    state.completeOnboarding()
                    state.selectedWorkspaceTab = .studio
                    dismiss()
                } label: {
                    VoxPrimaryButtonLabel("Start Mixing")
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Step 1: Auto-Detect Rig

    private var stepOneDetectRig: some View {
        VStack(spacing: 16) {
            ZStack {
                StudioHardwareBackdrop(cornerRadius: 18)
                HStack(spacing: 26) {
                    if isExactUSBMic, let mic = activeMicProfile {
                        FloatingHardwareCutoutView(mic: mic, size: 170, shadowTier: .hero)
                        VStack(alignment: .leading, spacing: 8) {
                            VoxMetadataPill("USB Mic Auto-Detected", fontSize: 9.5)
                            Text(mic.displayName)
                                .font(.system(size: 24, weight: .bold))
                                .foregroundColor(Theme.text0)
                            Text(mic.tagline)
                                .font(.system(size: 12))
                                .foregroundColor(Theme.text1)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Recommended EQ, gate & compression preset ready.")
                                .font(Theme.mono10)
                                .foregroundColor(Theme.text1)
                        }
                    } else if let iface = activeInterfaceProfile {
                        FloatingHardwareCutoutView(audioInterface: iface, width: 224, height: 146, shadowTier: .hero)
                        VStack(alignment: .leading, spacing: 8) {
                            VoxMetadataPill(
                                detection?.interfaceProfile?.id == iface.id ? "Interface Detected" : "Selected Interface",
                                fontSize: 9.5
                            )
                            Text(iface.displayName)
                                .font(.system(size: 22, weight: .bold))
                                .foregroundColor(Theme.text0)
                            Text("\(iface.preampChannels) preamp\(iface.preampChannels == 1 ? "" : "s") · \(iface.maxGainDb) dB max gain · \(iface.category.rawValue)")
                                .font(Theme.mono10)
                                .foregroundColor(Theme.text1)
                            Text(iface.tagline)
                                .font(.system(size: 12))
                                .foregroundColor(Theme.text1)
                                .fixedSize(horizontal: false, vertical: true)
                            Text("Pick the XLR mic plugged in on the next step.")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Theme.text2)
                        }
                    } else {
                        FloatingHardwareCutoutView(mic: activeMicProfile, size: 150, shadowTier: .hero)
                        VStack(alignment: .leading, spacing: 8) {
                            VoxMetadataPill("Standard Input", fontSize: 9.5)
                            Text(primaryMic?.name ?? "Select Input")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundColor(Theme.text0)
                            Text("Choose your input device below, or pick your audio interface from the gallery so PowerWave tailors your signal path.")
                                .font(.system(size: 12))
                                .foregroundColor(Theme.text1)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 20)
            }
            .frame(height: 220)

            // Routing Controls Row
            if let micIdx = primaryMicIndex, case .hardwareInput(let uid, let mode) = state.channels[micIdx].kind {
                VStack(spacing: 10) {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Input Device")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(Theme.text1)
                            Picker("", selection: Binding(
                                get: { uid },
                                set: { newUID in
                                    state.channels[micIdx].kind = .hardwareInput(deviceUID: newUID, inputMode: mode)
                                    state.channels[micIdx].interfaceProfileID = nil
                                    state.channelDidMutate(state.channels[micIdx])
                                }
                            )) {
                                ForEach(state.inputDevices) { dev in
                                    Text(dev.name).tag(dev.uid)
                                }
                            }
                            .labelsHidden()
                        }
                        .frame(maxWidth: .infinity)

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Channel Jack")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(Theme.text1)
                            Picker("", selection: Binding(
                                get: { mode },
                                set: { newMode in
                                    state.channels[micIdx].kind = .hardwareInput(deviceUID: uid, inputMode: newMode)
                                    state.channelDidMutate(state.channels[micIdx])
                                }
                            )) {
                                ForEach(HardwareInputMode.allCases) { m in
                                    Text(m.rawValue).tag(m)
                                }
                            }
                            .labelsHidden()
                        }
                        .frame(width: 210)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Monitor Headphones / Output")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Theme.text1)
                        Picker("", selection: Binding(
                            get: { state.monitorOutputUID },
                            set: { state.setMonitorOutput($0) }
                        )) {
                            ForEach(state.outputDevices) { dev in
                                Text(dev.name).tag(dev.uid)
                            }
                        }
                        .labelsHidden()
                    }
                }
                .padding(14)
                .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
            }

            // Quick Interface Picker Strip
            VStack(alignment: .leading, spacing: 8) {
                Text("Popular Interfaces")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.text1)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(InterfaceLibrary.all) { iface in
                            let selected = activeInterfaceProfile?.id == iface.id
                            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                            Button {
                                if let micID = primaryMic?.id {
                                    state.selectInterfaceProfile(iface, forChannelID: micID)
                                }
                            } label: {
                                VStack(spacing: 4) {
                                    ZStack {
                                        StudioHardwareBackdrop(cornerRadius: 8)
                                        FloatingHardwareCutoutView(audioInterface: iface, width: 92, height: 48, shadowTier: .gallery)
                                            .padding(4)
                                    }
                                    .frame(width: 108, height: 60)
                                    Text(iface.shortName)
                                        .font(.system(size: 10, weight: selected ? .semibold : .medium))
                                        .foregroundColor(selected ? Theme.text0 : Theme.text1)
                                        .lineLimit(1)
                                }
                                .padding(6)
                                .background {
                                    shape.fill(Theme.raisedSurface)
                                    if selected { shape.fill(Theme.accent.opacity(0.04)) }
                                }
                                .overlay(shape.strokeBorder(selected ? Theme.accent.opacity(0.85) : Theme.hairline, lineWidth: selected ? 1.5 : 0.75))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Step 2: Pick Your Mic & Load Preset

    private var filteredMics: [MicrophoneProfile] {
        let cat: MicCategory? = {
            switch ui.micFilter {
            case "DYNAMIC": return .dynamic
            case "CONDENSER": return .condenser
            case "SHOTGUN": return .shotgun
            default: return nil
            }
        }()
        let conn: MicConnection? = {
            switch ui.micFilter {
            case "USB": return .usb
            case "XLR": return .xlr
            default: return nil
            }
        }()
        let list = MicrophoneLibrary.search(ui.micQuery, category: cat, connection: conn)
        guard ui.micQuery.isEmpty, ui.micFilter == "ALL", let suggested = activeInterfaceProfile?.suggestedMicIDs, !suggested.isEmpty else {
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

    private var stepTwoPickMic: some View {
        VStack(spacing: 12) {
            // Live Rig Pairing Strip
            HStack(spacing: 16) {
                HStack(spacing: 10) {
                    FloatingHardwareCutoutView(mic: activeMicProfile, size: 54, shadowTier: .thumbnail)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(activeMicProfile?.displayName ?? "Select Microphone")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.text0)
                        Text(isExactUSBMic ? "Auto-matched USB preset active" : "Preset: \(state.activePresetName)")
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text1)
                    }
                }
                if let iface = activeInterfaceProfile {
                    Image(systemName: "arrow.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.text1)
                    HStack(spacing: 10) {
                        FloatingHardwareCutoutView(audioInterface: iface, width: 78, height: 48, shadowTier: .thumbnail)
                        Text(iface.shortName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Theme.text1)
                    }
                }
                Spacer()
                if isExactUSBMic {
                    VoxMetadataPill("USB Matched", fontSize: 9)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))

            HStack(spacing: 8) {
                TextField("Search 20 studio microphones…", text: $ui.micQuery)
                    .textFieldStyle(.roundedBorder)
                Picker("", selection: $ui.micFilter) {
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

            let columns = [
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10),
                GridItem(.flexible(), spacing: 10)
            ]

            ScrollView {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(filteredMics) { mic in
                        let isSelected = primaryMic?.micProfileID == mic.id
                        let isRec = activeInterfaceProfile?.suggestedMicIDs.contains(mic.id) ?? false
                        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                        Button {
                            if let micID = primaryMic?.id {
                                state.selectMicrophoneProfile(mic, forChannelID: micID, applyPreset: true)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack {
                                    StudioHardwareBackdrop(cornerRadius: 9)
                                    FloatingHardwareCutoutView(mic: mic, size: 96, shadowTier: .gallery)
                                        .padding(6)
                                    VStack {
                                        HStack {
                                            if isRec {
                                                VoxMetadataPill("RECOMMENDED", fontSize: 7.5)
                                            }
                                            Spacer()
                                            VoxMetadataPill(mic.connection.rawValue, fontSize: 8)
                                        }
                                        Spacer()
                                    }
                                    .padding(6)
                                }
                                .frame(height: 112)

                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(mic.displayName)
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .foregroundColor(Theme.text0)
                                            .lineLimit(1)
                                        Text(mic.category.rawValue)
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundColor(Theme.text2)
                                    }
                                    Spacer()
                                    if isSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 14))
                                            .foregroundColor(Theme.accent)
                                    }
                                }
                            }
                            .padding(8)
                            .background {
                                shape.fill(Theme.raisedSurface)
                                if isSelected { shape.fill(Theme.accent.opacity(0.04)) }
                            }
                            .overlay(shape.strokeBorder(isSelected ? Theme.accent.opacity(0.85) : Theme.hairline, lineWidth: isSelected ? 1.5 : 0.75))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    // MARK: - Step 3: Live Mic Check & HAL Driver Ready

    private var stepThreeMicCheck: some View {
        VStack(spacing: 14) {
            // Big Floating Chain Hero
            ZStack {
                StudioHardwareBackdrop(cornerRadius: 16)
                HStack(spacing: 24) {
                    Spacer()
                    VStack(spacing: 6) {
                        FloatingHardwareCutoutView(mic: activeMicProfile, size: 112, shadowTier: .hero)
                            .frame(height: 112)
                        Text(activeMicProfile?.displayName ?? (primaryMic?.name ?? "Microphone"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.text0)
                    }
                    if let iface = activeInterfaceProfile {
                        Image(systemName: "arrow.right")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(Theme.text1)
                            .padding(.bottom, 22)
                        VStack(spacing: 6) {
                            FloatingHardwareCutoutView(audioInterface: iface, width: 158, height: 100, shadowTier: .hero)
                                .frame(height: 112)
                            Text(iface.shortName)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Theme.text0)
                        }
                    }
                    Spacer()
                }
                .padding(.vertical, 14)
            }
            .frame(height: 160)

            // Live Input Meter Card
            if let micIdx = primaryMicIndex {
                VStack(alignment: .leading, spacing: 12) {
                    OnboardingLiveCheckMeter(meters: state.meters, channelID: state.channels[micIdx].id)

                    HStack(spacing: 12) {
                        Text("Preamp Trim")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Theme.text1)
                            .frame(width: 82, alignment: .leading)
                        Slider(
                            value: Binding(
                                get: { Double(state.channels[micIdx].dsp.inputGainDb) },
                                set: {
                                    state.channels[micIdx].dsp.inputGainDb = Float($0)
                                    state.channelDidMutate(state.channels[micIdx], liveDrag: true)
                                }
                            ),
                            in: -12...24,
                            onEditingChanged: { editing in
                                if !editing { state.channelDidMutate(state.channels[micIdx]) }
                            }
                        )
                        .tint(Theme.accent)
                        Text(String(format: "%+.1f dB", state.channels[micIdx].dsp.inputGainDb))
                            .font(Theme.mono11)
                            .foregroundColor(Theme.text0)
                            .frame(width: 58, alignment: .trailing)
                            .monospacedDigit()
                    }
                }
                .padding(14)
                .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))

                // Voice Isolation Quick Toggle
                HStack(spacing: 12) {
                    ProAudioGlyph(kind: .isolation, color: Theme.text1, size: 18)
                        .frame(width: 32, height: 32)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Apple Voice Isolation")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.text0)
                        Text("Strips keyboard & fan noise on MicFX/Stream while low-latency Monitor stays instant.")
                            .font(.system(size: 10.5))
                            .foregroundColor(Theme.text2)
                    }
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { state.channels[micIdx].voiceIsolationEnabled },
                        set: {
                            state.channels[micIdx].voiceIsolationEnabled = $0
                            state.channelDidMutate(state.channels[micIdx])
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
                }
                .padding(12)
                .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.75))
            }

            // HAL Virtual Driver Ready Card
            let driverOK = !state.driverStatus.needsAttention
            HStack(spacing: 12) {
                Image(systemName: driverOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(driverOK ? Theme.text1 : Theme.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text(driverOK ? "Virtual Audio Driver Ready" : "Virtual Audio Driver Needed")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Theme.text0)
                    Text(ui.driverActionMessage ?? (driverOK
                        ? "PowerWave MicFX & PowerWave Stream are live in CoreAudio."
                        : "Install PowerWaveAudio.driver to route processed mic & app mixes to OBS, Zoom, or Discord."))
                        .font(.system(size: 10.5))
                        .foregroundColor(ui.driverActionFailed ? Theme.danger : Theme.text1)
                        .lineLimit(2)
                }
                Spacer()
                if !driverOK {
                    Button {
                        ui.isInstallingDriver = true
                        let res = DriverInstaller.installDriverPrivileged()
                        ui.isInstallingDriver = false
                        ui.driverActionMessage = res.message
                        ui.driverActionFailed = !res.ok
                        if res.ok {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                state.refreshDevicesAndReconnect()
                            }
                        }
                    } label: {
                        VoxSecondaryButtonLabel(
                            ui.isInstallingDriver ? "Installing…" : (state.driverStatus.needsUpdate ? "Update Driver" : "Install Driver"),
                            compact: true
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(ui.isInstallingDriver)
                } else {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Theme.signal)
                            .frame(width: 5, height: 5)
                        Text("LIVE")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(Theme.metadata)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.06), in: Capsule())
                }
            }
            .padding(12)
            .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(driverOK ? Theme.hairline : Theme.warning.opacity(0.28), lineWidth: 0.75))
        }
    }
}
