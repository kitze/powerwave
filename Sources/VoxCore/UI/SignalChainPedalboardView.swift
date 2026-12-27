import SwiftUI
import AppKit

public enum ChainStage: String, CaseIterable, Identifiable {
    case isolation = "Voice Isolation"
    case inputHPF = "Input & HPF"
    case gate = "Noise Gate"
    case eq = "4-Band EQ"
    case deEsser = "De-Esser"
    case compressor = "Compressor"
    case limiter = "ClipGuard Limiter"
    case plugins = "AU / VST3 Plugins"

    public var id: String { rawValue }

    public var compactTitle: String {
        switch self {
        case .isolation: return "Isolation"
        case .inputHPF: return "Input · HPF"
        case .gate: return "Gate"
        case .eq: return "EQ"
        case .deEsser: return "De-Esser"
        case .compressor: return "Comp"
        case .limiter: return "ClipGuard"
        case .plugins: return "AU / VST3"
        }
    }

    public var actionKey: String {
        switch self {
        case .isolation: return "isolation"
        case .inputHPF: return "inputhpf"
        case .gate: return "gate"
        case .eq: return "eq"
        case .deEsser: return "deesser"
        case .compressor: return "compressor"
        case .limiter: return "limiter"
        case .plugins: return "plugins"
        }
    }

    public static func from(actionKey: String) -> ChainStage? {
        let key = actionKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "isolation", "voiceisolation", "voice_isolation": return .isolation
        case "input", "hpf", "inputhpf", "input_hpf": return .inputHPF
        case "gate", "noisegate", "noise_gate": return .gate
        case "eq", "4bandeq", "4-band eq": return .eq
        case "deesser", "de-esser", "de_esser": return .deEsser
        case "compressor", "comp": return .compressor
        case "limiter", "clipguard": return .limiter
        case "plugins", "plugin", "fx": return .plugins
        default:
            return ChainStage.allCases.first { $0.rawValue.lowercased() == key }
        }
    }

    public var glyphKind: DSPGlyphKind {
        switch self {
        case .isolation: return .isolation
        case .inputHPF: return .inputHPF
        case .gate: return .gate
        case .eq: return .eq
        case .deEsser: return .deEsser
        case .compressor: return .compressor
        case .limiter: return .limiter
        case .plugins: return .plugins
        }
    }

    public var affectedByMasterBypass: Bool {
        switch self {
        case .inputHPF, .gate, .eq, .deEsser, .compressor, .limiter:
            return true
        case .isolation, .plugins:
            return false
        }
    }

    public var helperTooltip: String {
        switch self {
        case .isolation: return "Apple Neural Engine strips room reverb, fans, and keyboard noise (76 ms latency)"
        case .inputHPF: return "Preamp trim, polarity invert, and 24 dB/oct high-pass rumble filter"
        case .gate: return "Smoothly attenuates background room noise when you stop speaking"
        case .eq: return "4-band parametric equalizer for chest warmth, mud cut, clarity, and air"
        case .deEsser: return "Dynamically softens harsh 'S' and 'SH' sibilance without dulling your voice"
        case .compressor: return "Evens out quiet and loud syllables for a consistent broadcast voice"
        case .limiter: return "Lookahead brickwall ceiling prevents digital clipping on sudden peaks"
        case .plugins: return "Third-party Audio Unit (.component) and VST3 (.vst3) insert slots"
        }
    }
}

public enum PedalboardMode {
    case studio
    case voiceLab
}

private enum PedalFinish {
    case brushed // Input & EQ
    case satin   // Isolation, AU/VST3, Output
    case matte   // Gate, De-Esser, Comp, ClipGuard

    var sheenStart: Double {
        switch self {
        case .brushed: return 0.06
        case .satin:   return 0.04
        case .matte:   return 0.02
        }
    }
}

private struct PedalHairlines: View {
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 2.0
            let lineColor = Color.white.opacity(0.015)
            var y: CGFloat = 1.0
            while y < size.height {
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y))
                p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(lineColor), lineWidth: 0.5)
                y += step
            }
        }
        .allowsHitTesting(false)
    }
}

private struct PedalLED: View {
    let isLit: Bool
    let isHollow: Bool

    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.recessedTrack)
                .frame(width: 8, height: 8)
            if isLit {
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 6, height: 6)
                    .shadow(color: Theme.accent.opacity(0.24), radius: 3)
            } else if isHollow {
                Circle()
                    .strokeBorder(Theme.silver.opacity(0.65), lineWidth: 1.0)
                    .frame(width: 6, height: 6)
            } else {
                Circle()
                    .fill(Theme.text2.opacity(0.32))
                    .frame(width: 5, height: 5)
            }
        }
    }
}

/// 10-segment 4x6 gain reduction ladder (leaf-observed so 30fps updates never re-render knobs or board).
private struct PedalGRLadder: View {
    let grDb: Float
    let maxDb: Float
    let active: Bool
    let showDashes: Bool

    private let segments = 10

    var body: some View {
        HStack(spacing: 2) {
            let litCount: Int = {
                guard active, !showDashes, maxDb > 0 else { return 0 }
                let norm = Double(max(0, min(maxDb, grDb)) / maxDb)
                return Int((norm * Double(segments)).rounded(.up))
            }()
            ForEach(0..<segments, id: \.self) { i in
                let isLit = i < litCount
                RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                    .fill(isLit ? (i >= 8 ? Theme.warning : Theme.silver) : (showDashes ? Theme.text2.opacity(0.18) : Theme.recessedTrack))
                    .frame(width: 4, height: showDashes ? 2 : 6)
                    .overlay {
                        if !showDashes {
                            RoundedRectangle(cornerRadius: 1.2, style: .continuous)
                                .strokeBorder(Color.white.opacity(isLit ? 0.14 : 0.05), lineWidth: 0.5)
                        }
                    }
            }
        }
        .accessibilityLabel(showDashes ? "Gain reduction unavailable" : String(format: "Gain reduction %.1f dB", grDb))
    }
}

private struct StudioPedalGRLeaf: View {
    @ObservedObject var meters: MeterBus
    let channelID: String
    let stage: ChainStage
    let active: Bool

    var body: some View {
        let m = meters.channelMeters[channelID] ?? MeterData()
        let (gr, maxDb): (Float, Float) = {
            switch stage {
            case .gate: return (m.gateGR, 36)
            case .deEsser: return (m.deesserGR, 12)
            case .compressor: return (m.compGR, 18)
            case .limiter: return (m.limiterGR, 12)
            default: return (0, 12)
            }
        }()
        PedalGRLadder(grDb: gr, maxDb: maxDb, active: active, showDashes: false)
    }
}

private struct VoiceLabPedalGRLeaf: View {
    @ObservedObject var telemetry: VoiceLabTelemetry
    let stage: ChainStage
    let active: Bool
    let isAuditionActive: Bool

    var body: some View {
        let (gr, maxDb): (Float, Float) = {
            switch stage {
            case .gate: return (telemetry.auditionGateGR, 36)
            case .deEsser: return (telemetry.auditionDeesserGR, 12)
            case .compressor: return (telemetry.auditionCompGR, 18)
            case .limiter: return (telemetry.auditionLimiterGR, 12)
            default: return (0, 12)
            }
        }()
        PedalGRLadder(grDb: gr, maxDb: maxDb, active: active, showDashes: !isAuditionActive)
    }
}

private struct VoiceLabOutputReadoutLeaf: View {
    @ObservedObject var telemetry: VoiceLabTelemetry
    let isAuditionActive: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(isAuditionActive && telemetry.auditionPeakDb > -90 ? String(format: "%.1f", telemetry.auditionPeakDb) : "--")
                    .font(.system(size: 16, weight: .semibold, design: .monospaced))
                    .foregroundColor(telemetry.auditionPeakDb > -0.5 && isAuditionActive ? Theme.danger : Theme.text0)
                    .monospacedDigit()
                Text("dBFS")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundColor(Theme.text2)
            }
            HStack(spacing: 4) {
                Text(isAuditionActive && telemetry.auditionLufs > -69 ? String(format: "%.1f LUFS", telemetry.auditionLufs) : "-- LUFS")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(Theme.metadata)
                    .monospacedDigit()
                Spacer(minLength: 0)
            }
            GeometryReader { geo in
                let norm = isAuditionActive
                    ? CGFloat(max(0, min(1, (telemetry.auditionPeakDb + 60) / 60)))
                    : 0
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.recessedTrack)
                    Capsule()
                        .fill(telemetry.auditionPeakDb > -1.0 ? Theme.danger : Theme.signal)
                        .frame(width: max(norm > 0.01 ? 4 : 0, geo.size.width * norm))
                }
            }
            .frame(height: 6)
        }
    }
}

/// Recessed machined silver footswitch with 32x32 hit target and 1pt press travel.
private struct PedalStompSwitch: View {
    let isOn: Bool
    let isDisabled: Bool
    let label: String
    let onToggle: () -> Void

    @State private var isPressed: Bool = false

    var body: some View {
        Button {
            guard !isDisabled else { return }
            withAnimation(.easeInOut(duration: 0.07)) { isPressed = true }
            onToggle()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                withAnimation(.easeInOut(duration: 0.07)) { isPressed = false }
            }
        } label: {
            ZStack {
                Circle()
                    .fill(Theme.recessedTrack)
                    .frame(width: 28, height: 28)
                    .overlay(
                        Circle()
                            .stroke(Color.black.opacity(0.60), lineWidth: 2)
                            .blur(radius: 1.5)
                            .clipShape(Circle())
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6)
                    )

                Circle()
                    .fill(
                        LinearGradient(
                            stops: [
                                .init(color: Color(hex: 0xE1E4EA), location: 0.0),
                                .init(color: Color(hex: 0x9298A2), location: 0.55),
                                .init(color: Color(hex: 0xC1C6CE), location: 1.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 20, height: 20)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.82), Color.black.opacity(0.45)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1.0
                            )
                    )
                    .shadow(color: .black.opacity(0.55), radius: isPressed ? 0.5 : 1.5, y: isPressed ? 0 : 1)
                    .offset(y: isPressed ? 1.0 : 0.0)
                    .opacity(isDisabled ? 0.42 : (isOn ? 1.0 : 0.78))
            }
            .frame(width: 32, height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(isDisabled)
        .help(isDisabled ? "\(label) unavailable" : (isOn ? "Bypass \(label)" : "Enable \(label)"))
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Bypassed")
    }
}

/// Compact pedal rotary knob (28pt compact / 36pt regular) with 160pt drag, Shift x10 fine, double-click reset, numeric popover.
private struct PedalKnob: View {
    let label: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let defaultValue: Float
    let unit: String
    let decimals: Int
    let diameter: CGFloat
    let bipolar: Bool
    let invertedDisplay: Bool
    let dimmed: Bool
    let onCommit: () -> Void

    @State private var dragStartValue: Float? = nil
    @State private var localDragValue: Float? = nil
    @State private var showNumericPopover: Bool = false
    @State private var numericDraft: String = ""

    private var displayed: Float { localDragValue ?? value }
    private var span: Float { max(0.0001, range.upperBound - range.lowerBound) }

    private var normalized: Double {
        let raw = Double(max(range.lowerBound, min(range.upperBound, displayed)) - range.lowerBound) / Double(span)
        return invertedDisplay ? (1.0 - raw) : raw
    }

    private func valueFromNormalized(_ norm: Double) -> Float {
        let clamped = max(0.0, min(1.0, norm))
        let mapped = invertedDisplay ? (1.0 - clamped) : clamped
        return range.lowerBound + Float(mapped) * span
    }

    private var formattedValue: String {
        if unit == " dB" && bipolar && abs(displayed) >= 0.05 {
            return String(format: "%+.\(decimals)f%@", displayed, unit == " dB" ? "" : unit)
        }
        if unit == " Hz" && displayed >= 1000 {
            return String(format: "%.1fk", displayed / 1000.0)
        }
        if unit == " dB" {
            return String(format: "%.\(decimals)f", displayed)
        }
        return String(format: "%.\(decimals)f%@", displayed, unit)
    }

    var body: some View {
        let startDeg = 135.0
        let sweepDeg = 270.0
        let currentAngle = startDeg + normalized * sweepDeg
        let capDia = diameter - 6

        VStack(spacing: 1) {
            ZStack {
                PedalArcShape(startAngle: .degrees(startDeg), endAngle: .degrees(startDeg + sweepDeg))
                    .stroke(Theme.recessedTrack, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .frame(width: diameter, height: diameter)

                if bipolar {
                    let zeroRaw = Double(max(range.lowerBound, min(range.upperBound, defaultValue)) - range.lowerBound) / Double(span)
                    let zeroNorm = invertedDisplay ? (1.0 - zeroRaw) : zeroRaw
                    let zeroDeg = startDeg + zeroNorm * sweepDeg
                    let fromDeg = min(zeroDeg, currentAngle)
                    let toDeg = max(zeroDeg, currentAngle)
                    if abs(toDeg - fromDeg) > 1.0 {
                        PedalArcShape(startAngle: .degrees(fromDeg), endAngle: .degrees(toDeg))
                            .stroke(dimmed ? Theme.text2 : Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                            .frame(width: diameter, height: diameter)
                    }
                } else if normalized > 0.01 {
                    PedalArcShape(startAngle: .degrees(startDeg), endAngle: .degrees(currentAngle))
                        .stroke(dimmed ? Theme.text2 : Theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: diameter, height: diameter)
                }

                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: 0x454851), Color(hex: 0x26282E)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: capDia, height: capDia)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.6))
                    .shadow(color: .black.opacity(0.45), radius: 1.5, y: 1)

                Capsule()
                    .fill(dimmed ? Theme.text2 : Color(hex: 0xE1E4EA))
                    .frame(width: 1.5, height: 7)
                    .offset(y: -(capDia * 0.5 - 4.5))
                    .rotationEffect(.degrees(currentAngle + 90.0))
            }
            .frame(width: diameter + 2, height: diameter + 2)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if dragStartValue == nil { dragStartValue = value }
                        let start = dragStartValue ?? value
                        let startRaw = Double(start - range.lowerBound) / Double(span)
                        let startNorm = invertedDisplay ? (1.0 - startRaw) : startRaw
                        let fine = NSEvent.modifierFlags.contains(.shift)
                        let nextNorm = startNorm + Double(-g.translation.height) / (fine ? 1600.0 : 160.0)
                        let nextVal = valueFromNormalized(nextNorm)
                        localDragValue = nextVal
                        value = nextVal
                    }
                    .onEnded { _ in
                        dragStartValue = nil
                        localDragValue = nil
                        onCommit()
                    }
            )
            .onTapGesture(count: 2) {
                value = max(range.lowerBound, min(range.upperBound, defaultValue))
                onCommit()
            }
            .help("\(label) · Drag vertically (Shift for fine) · Double-click to reset · Click value to type")

            Text(label)
                .font(.system(size: 8.5, weight: .medium))
                .foregroundColor(dimmed ? Theme.text2 : Theme.text1)
                .lineLimit(1)

            Button {
                numericDraft = String(format: "%.\(decimals)f", value)
                showNumericPopover = true
            } label: {
                Text(formattedValue)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundColor(dimmed ? Theme.text2 : Theme.text0)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .popover(isPresented: $showNumericPopover, arrowEdge: .bottom) {
                VStack(spacing: 6) {
                    Text(label)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.text0)
                    TextField("", text: $numericDraft, onCommit: {
                        if let parsed = Float(numericDraft.trimmingCharacters(in: .whitespaces)) {
                            value = max(range.lowerBound, min(range.upperBound, parsed))
                            onCommit()
                        }
                        showNumericPopover = false
                    })
                    .textFieldStyle(.roundedBorder)
                    .font(Theme.mono11)
                    .frame(width: 90)
                }
                .padding(10)
                .background(Theme.raisedSurface)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(formattedValue)
    }
}

private struct PedalArcShape: Shape {
    let startAngle: Angle
    let endAngle: Angle

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) * 0.5
        path.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: false)
        return path
    }
}

/// Shared machined-graphite stompbox Pedalboard used identically in Studio and Voice Lab.
public struct SignalChainPedalboardView: View {
    public let mode: PedalboardMode
    public let availableWidth: CGFloat
    public let channelID: String
    public let meters: MeterBus
    public let voiceLabTelemetry: VoiceLabTelemetry?
    @Binding public var dsp: DSPSettingsModel
    @Binding public var voiceIsolationEnabled: Bool
    @Binding public var voiceIsolationStrength: Float
    @Binding public var rackBypassed: Bool
    public let fxSlots: [FXSlotModel]
    @Binding public var expandedStage: ChainStage?
    @Binding public var selectedEQBandIndex: Int
    public let voiceIsolationLatencyMs: Double
    public let voiceIsolationSkippedOnMonitor: Bool
    public let voiceLabANERendering: Bool
    public let voiceLabANEUnavailable: Bool
    public let isVoiceLabAuditionActive: Bool
    public let onCommitDSP: () -> Void
    public let onToggleVoiceIsolation: ((Bool) -> Void)?
    public let onOpenPluginBrowser: (() -> Void)?
    public let onToggleFXSlotBypass: ((String) -> Void)?
    public let onMoveFXSlot: ((String, Int) -> Void)?
    public let onOpenPluginUI: ((String) -> Void)?
    public let onRemoveFXSlot: ((String) -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredStage: ChainStage? = nil

    public init(
        mode: PedalboardMode,
        availableWidth: CGFloat,
        channelID: String,
        meters: MeterBus,
        voiceLabTelemetry: VoiceLabTelemetry? = nil,
        dsp: Binding<DSPSettingsModel>,
        voiceIsolationEnabled: Binding<Bool>,
        voiceIsolationStrength: Binding<Float>,
        rackBypassed: Binding<Bool>,
        fxSlots: [FXSlotModel] = [],
        expandedStage: Binding<ChainStage?>,
        selectedEQBandIndex: Binding<Int>,
        voiceIsolationLatencyMs: Double = 76,
        voiceIsolationSkippedOnMonitor: Bool = true,
        voiceLabANERendering: Bool = false,
        voiceLabANEUnavailable: Bool = false,
        isVoiceLabAuditionActive: Bool = false,
        onCommitDSP: @escaping () -> Void,
        onToggleVoiceIsolation: ((Bool) -> Void)? = nil,
        onOpenPluginBrowser: (() -> Void)? = nil,
        onToggleFXSlotBypass: ((String) -> Void)? = nil,
        onMoveFXSlot: ((String, Int) -> Void)? = nil,
        onOpenPluginUI: ((String) -> Void)? = nil,
        onRemoveFXSlot: ((String) -> Void)? = nil
    ) {
        self.mode = mode
        self.availableWidth = availableWidth
        self.channelID = channelID
        self.meters = meters
        self.voiceLabTelemetry = voiceLabTelemetry
        self._dsp = dsp
        self._voiceIsolationEnabled = voiceIsolationEnabled
        self._voiceIsolationStrength = voiceIsolationStrength
        self._rackBypassed = rackBypassed
        self.fxSlots = fxSlots
        self._expandedStage = expandedStage
        self._selectedEQBandIndex = selectedEQBandIndex
        self.voiceIsolationLatencyMs = voiceIsolationLatencyMs
        self.voiceIsolationSkippedOnMonitor = voiceIsolationSkippedOnMonitor
        self.voiceLabANERendering = voiceLabANERendering
        self.voiceLabANEUnavailable = voiceLabANEUnavailable
        self.isVoiceLabAuditionActive = isVoiceLabAuditionActive
        self.onCommitDSP = onCommitDSP
        self.onToggleVoiceIsolation = onToggleVoiceIsolation
        self.onOpenPluginBrowser = onOpenPluginBrowser
        self.onToggleFXSlotBypass = onToggleFXSlotBypass
        self.onMoveFXSlot = onMoveFXSlot
        self.onOpenPluginUI = onOpenPluginUI
        self.onRemoveFXSlot = onRemoveFXSlot
    }

    private var useFourColumns: Bool { availableWidth >= 576 }
    private var cellHeight: CGFloat { (mode == .voiceLab || !useFourColumns) ? 116 : 136 }
    private var compact: Bool { cellHeight < 126 }

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                if useFourColumns {
                    GridRow {
                        pedalCell(.isolation)
                        pedalCell(.inputHPF)
                        pedalCell(.gate)
                        pedalCell(.eq)
                    }
                    GridRow {
                        pedalCell(.deEsser)
                        pedalCell(.compressor)
                        pedalCell(.limiter)
                        if mode == .studio {
                            pedalCell(.plugins)
                        } else {
                            voiceLabOutputTile
                        }
                    }
                } else {
                    GridRow {
                        pedalCell(.isolation)
                        pedalCell(.inputHPF)
                        pedalCell(.gate)
                    }
                    GridRow {
                        pedalCell(.eq)
                        pedalCell(.deEsser)
                        pedalCell(.compressor)
                    }
                    GridRow {
                        pedalCell(.limiter)
                        if mode == .studio {
                            pedalCell(.plugins)
                                .gridCellColumns(2)
                        } else {
                            voiceLabOutputTile
                                .gridCellColumns(2)
                        }
                    }
                }
            }
            .frame(maxWidth: 936, alignment: .leading)

            if let stage = expandedStage {
                inspectorDrawer(for: stage)
                    .frame(maxWidth: 936, alignment: .leading)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        .onKeyPress(.escape) {
            guard expandedStage != nil else { return .ignored }
            closeDrawer()
            return .handled
        }
    }

    private func closeDrawer() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) {
            expandedStage = nil
        }
    }

    private func finish(for stage: ChainStage) -> PedalFinish {
        switch stage {
        case .inputHPF, .eq: return .brushed
        case .isolation, .plugins: return .satin
        case .gate, .deEsser, .compressor, .limiter: return .matte
        }
    }

    private func stageIsOn(_ stage: ChainStage) -> Bool {
        switch stage {
        case .isolation: return voiceIsolationEnabled
        case .inputHPF: return dsp.hpfEnabled
        case .gate: return dsp.gateEnabled
        case .eq: return dsp.eqEnabled
        case .deEsser: return dsp.deesserEnabled
        case .compressor: return dsp.compEnabled
        case .limiter: return dsp.limiterEnabled
        case .plugins: return !fxSlots.isEmpty && !rackBypassed && fxSlots.contains(where: { !$0.bypassed })
        }
    }

    private func toggleStage(_ stage: ChainStage) {
        switch stage {
        case .isolation:
            let next = !voiceIsolationEnabled
            voiceIsolationEnabled = next
            if let cb = onToggleVoiceIsolation {
                cb(next)
            } else {
                onCommitDSP()
            }
        case .inputHPF:
            dsp.hpfEnabled.toggle()
            onCommitDSP()
        case .gate:
            dsp.gateEnabled.toggle()
            onCommitDSP()
        case .eq:
            dsp.eqEnabled.toggle()
            onCommitDSP()
        case .deEsser:
            dsp.deesserEnabled.toggle()
            onCommitDSP()
        case .compressor:
            dsp.compEnabled.toggle()
            onCommitDSP()
        case .limiter:
            dsp.limiterEnabled.toggle()
            onCommitDSP()
        case .plugins:
            guard !fxSlots.isEmpty else { return }
            rackBypassed.toggle()
            onCommitDSP()
        }
    }

    private func pedalCell(_ stage: ChainStage) -> some View {
        let isSelected = (expandedStage == stage)
        let isHovered = (hoveredStage == stage)
        let savedOn = stageIsOn(stage)
        let masterDim = stage.affectedByMasterBypass && dsp.bypassAll
        let isLit = savedOn && !masterDim
        let isHollow = (savedOn && masterDim) || !savedOn
        let fin = finish(for: stage)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let vPad: CGFloat = compact ? 6 : 8
        let headerH: CGFloat = compact ? 18 : 20
        let controlsH: CGFloat = compact ? 54 : 64
        let railH: CGFloat = compact ? 32 : 36
        let knobDia: CGFloat = compact ? 28 : 36

        return ZStack {
            // Enclosure surface + sheen + brushed hairlines
            shape.fill(
                LinearGradient(
                    stops: [
                        .init(color: Color(hex: 0x383B42), location: 0.0),
                        .init(color: Color(hex: 0x2D2F35), location: 0.35),
                        .init(color: Color(hex: 0x22242A), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                shape.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(fin.sheenStart), Color.clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            )
            .overlay {
                if fin == .brushed {
                    PedalHairlines().clipShape(shape)
                }
            }
            .shadow(color: .black.opacity(0.42), radius: 3, x: 0, y: 2)
            .shadow(color: .black.opacity(0.28), radius: 0, x: 0, y: 1)

            // Sibling full-face button opens/closes Inspector Drawer
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.14)) {
                    expandedStage = isSelected ? nil : stage
                }
            } label: {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help(stage.helperTooltip)
            .accessibilityLabel("\(stage.rawValue) inspector")

            // Foreground layout (knobs & switch stay above face hit layer)
            VStack(spacing: 0) {
                // Header: glyph + short title + LED socket
                HStack(spacing: 5) {
                    ProAudioGlyph(kind: stage.glyphKind, color: isLit ? Theme.text0 : Theme.text2, size: 14)
                    Text(stage.compactTitle)
                        .font(.system(size: compact ? 11 : 12, weight: .semibold))
                        .foregroundColor(isLit ? Theme.text0 : Theme.text2)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    PedalLED(isLit: isLit, isHollow: isHollow)
                }
                .frame(height: headerH)
                .allowsHitTesting(false)

                // Middle controls
                pedalControls(stage, knobDia: knobDia, dimmed: !isLit)
                    .frame(height: controlsH)
                    .frame(maxWidth: .infinity)

                // Bottom rail: GR ladder / status + machined stomp switch
                HStack(spacing: 4) {
                    pedalRailLeft(stage, active: isLit)
                    Spacer(minLength: 2)
                    PedalStompSwitch(
                        isOn: savedOn,
                        isDisabled: (stage == .plugins && fxSlots.isEmpty),
                        label: stage == .inputHPF ? "HPF" : stage.rawValue,
                        onToggle: { toggleStage(stage) }
                    )
                }
                .frame(height: railH)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, vPad)

            // Bevel stroke + optional selected ice-blue inset stroke
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(isHovered ? 0.29 : 0.23),
                        Color.white.opacity(isHovered ? 0.12 : 0.06),
                        Color.black.opacity(0.62)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
            .allowsHitTesting(false)

            if isSelected {
                shape.strokeBorder(Theme.accent, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: cellHeight)
        .onHover { hovering in
            hoveredStage = hovering ? stage : (hoveredStage == stage ? nil : hoveredStage)
        }
    }

    private var voiceLabOutputTile: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return ZStack {
            shape.fill(
                LinearGradient(
                    stops: [
                        .init(color: Color(hex: 0x383B42), location: 0.0),
                        .init(color: Color(hex: 0x2D2F35), location: 0.35),
                        .init(color: Color(hex: 0x22242A), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(
                shape.fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.04), Color.clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            )
            .shadow(color: .black.opacity(0.42), radius: 3, x: 0, y: 2)
            .shadow(color: .black.opacity(0.28), radius: 0, x: 0, y: 1)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isVoiceLabAuditionActive ? Theme.signal : Theme.text2)
                    Text("Output")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.text0)
                    Spacer(minLength: 2)
                    Circle()
                        .fill(isVoiceLabAuditionActive ? Theme.signal : Theme.text2.opacity(0.4))
                        .frame(width: 6, height: 6)
                }
                .frame(height: 18)

                if let tel = voiceLabTelemetry {
                    VoiceLabOutputReadoutLeaf(telemetry: tel, isAuditionActive: isVoiceLabAuditionActive)
                        .frame(height: 54)
                } else {
                    Text("--")
                        .font(Theme.mono11)
                        .foregroundColor(Theme.text2)
                        .frame(height: 54, alignment: .leading)
                }

                HStack {
                    Text(isVoiceLabAuditionActive ? "Audition Bus" : "Bypassed")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(Theme.text2)
                    Spacer()
                }
                .frame(height: 32)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)

            shape.strokeBorder(
                LinearGradient(
                    colors: [Color.white.opacity(0.23), Color.white.opacity(0.06), Color.black.opacity(0.62)],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
            .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity)
        .frame(height: cellHeight)
        .help("Live Voice Lab audition output peak & momentary loudness")
    }

    @ViewBuilder
    private func pedalControls(_ stage: ChainStage, knobDia: CGFloat, dimmed: Bool) -> some View {
        switch stage {
        case .isolation:
            HStack(spacing: 6) {
                PedalKnob(
                    label: "Amount",
                    value: Binding(
                        get: { voiceIsolationStrength * 100.0 },
                        set: { voiceIsolationStrength = max(0.1, min(1.0, $0 / 100.0)) }
                    ),
                    range: 10...100,
                    defaultValue: 65,
                    unit: "%",
                    decimals: 0,
                    diameter: knobDia,
                    bipolar: false,
                    invertedDisplay: false,
                    dimmed: !voiceIsolationEnabled,
                    onCommit: { onCommitDSP() }
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(Int(voiceIsolationLatencyMs.rounded())) ms")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Theme.metadata)
                    if mode == .voiceLab {
                        Text(voiceLabANERendering ? "Rendering…" : (voiceLabANEUnavailable ? "Unavailable" : (voiceIsolationEnabled ? "Cached" : "Off")))
                            .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                            .foregroundColor(voiceLabANEUnavailable ? Theme.warning : Theme.text2)
                            .lineLimit(1)
                    } else {
                        Text(voiceIsolationSkippedOnMonitor ? "Stream/MFX" : "All Buses")
                            .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                            .foregroundColor(Theme.text2)
                            .lineLimit(1)
                    }
                }
                .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, alignment: .center)

        case .inputHPF:
            HStack(spacing: compact ? 8 : 12) {
                PedalKnob(
                    label: "Gain",
                    value: $dsp.inputGainDb,
                    range: -12...24,
                    defaultValue: 0,
                    unit: " dB",
                    decimals: 1,
                    diameter: knobDia,
                    bipolar: true,
                    invertedDisplay: false,
                    dimmed: false,
                    onCommit: { onCommitDSP() }
                )
                PedalKnob(
                    label: "HPF",
                    value: $dsp.hpfFreqHz,
                    range: 30...180,
                    defaultValue: 80,
                    unit: " Hz",
                    decimals: 0,
                    diameter: knobDia,
                    bipolar: false,
                    invertedDisplay: false,
                    dimmed: dimmed,
                    onCommit: { onCommitDSP() }
                )
            }

        case .gate:
            HStack(spacing: 8) {
                PedalKnob(
                    label: "Thresh",
                    value: $dsp.gateThresholdDb,
                    range: -70...(-15),
                    defaultValue: -44,
                    unit: " dB",
                    decimals: 0,
                    diameter: knobDia,
                    bipolar: false,
                    invertedDisplay: false,
                    dimmed: dimmed,
                    onCommit: { onCommitDSP() }
                )
            }

        case .eq:
            let safeIdx = max(0, min(max(0, dsp.eqBands.count - 1), selectedEQBandIndex))
            HStack(spacing: 6) {
                if dsp.eqBands.indices.contains(safeIdx) {
                    PedalKnob(
                        label: "Gain",
                        value: Binding(
                            get: { dsp.eqBands[safeIdx].gainDb },
                            set: { dsp.eqBands[safeIdx].gainDb = $0 }
                        ),
                        range: -15...15,
                        defaultValue: 0,
                        unit: " dB",
                        decimals: 1,
                        diameter: knobDia,
                        bipolar: true,
                        invertedDisplay: false,
                        dimmed: dimmed || !dsp.eqBands[safeIdx].enabled,
                        onCommit: { onCommitDSP() }
                    )
                    Menu {
                        ForEach(0..<dsp.eqBands.count, id: \.self) { i in
                            Button {
                                selectedEQBandIndex = i
                            } label: {
                                if i == safeIdx {
                                    Label(dsp.eqBands[i].name, systemImage: "checkmark")
                                } else {
                                    Text(dsp.eqBands[i].name)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 2) {
                            Text(dsp.eqBands[safeIdx].name)
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(Theme.text0)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 7, weight: .semibold))
                                .foregroundColor(Theme.text2)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Theme.recessedTrack, in: Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .focusEffectDisabled()
                    .help("Select EQ band without opening the inspector")
                }
            }

        case .deEsser:
            PedalKnob(
                label: "Freq",
                value: $dsp.deesserFreqHz,
                range: 4500...9500,
                defaultValue: 6800,
                unit: " Hz",
                decimals: 0,
                diameter: knobDia,
                bipolar: false,
                invertedDisplay: false,
                dimmed: dimmed,
                onCommit: { onCommitDSP() }
            )

        case .compressor:
            HStack(spacing: compact ? 8 : 12) {
                PedalKnob(
                    label: "Thresh",
                    value: $dsp.compThresholdDb,
                    range: -36...(-4),
                    defaultValue: -18,
                    unit: " dB",
                    decimals: 0,
                    diameter: knobDia,
                    bipolar: false,
                    invertedDisplay: true,
                    dimmed: dimmed,
                    onCommit: { onCommitDSP() }
                )
                PedalKnob(
                    label: "Ratio",
                    value: $dsp.compRatio,
                    range: 1.2...10.0,
                    defaultValue: 3.2,
                    unit: ":1",
                    decimals: 1,
                    diameter: knobDia,
                    bipolar: false,
                    invertedDisplay: false,
                    dimmed: dimmed,
                    onCommit: { onCommitDSP() }
                )
            }

        case .limiter:
            PedalKnob(
                label: "Ceiling",
                value: $dsp.limiterCeilingDb,
                range: -6.0...(-0.1),
                defaultValue: -1.0,
                unit: " dB",
                decimals: 1,
                diameter: knobDia,
                bipolar: false,
                invertedDisplay: false,
                dimmed: dimmed,
                onCommit: { onCommitDSP() }
            )

        case .plugins:
            if fxSlots.isEmpty {
                VStack(spacing: 4) {
                    Text("0 inserts")
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Theme.text2)
                    if let add = onOpenPluginBrowser {
                        Button(action: add) {
                            Text("+ Add")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(Theme.text0)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3.5)
                                .background(Theme.controlSurface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help("Browse installed Audio Unit & VST3 plugins")
                    }
                }
            } else {
                let activeCount = rackBypassed ? 0 : fxSlots.filter { !$0.bypassed }.count
                VStack(spacing: 5) {
                    Text("\(activeCount) / \(fxSlots.count) active")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(Theme.text0)
                        .monospacedDigit()
                    HStack(spacing: 5) {
                        ForEach(fxSlots.prefix(6)) { slot in
                            Circle()
                                .fill(!rackBypassed && !slot.bypassed ? Theme.accent : Theme.text2.opacity(0.35))
                                .frame(width: 6, height: 6)
                        }
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder
    private func pedalRailLeft(_ stage: ChainStage, active: Bool) -> some View {
        switch stage {
        case .gate, .deEsser, .compressor, .limiter:
            if mode == .voiceLab, let tel = voiceLabTelemetry {
                VoiceLabPedalGRLeaf(
                    telemetry: tel,
                    stage: stage,
                    active: active,
                    isAuditionActive: isVoiceLabAuditionActive
                )
            } else {
                StudioPedalGRLeaf(
                    meters: meters,
                    channelID: channelID,
                    stage: stage,
                    active: active
                )
            }
        case .isolation:
            Text(voiceIsolationEnabled ? "ANE ON" : "OFF")
                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                .foregroundColor(Theme.text2)
        case .inputHPF:
            Text(dsp.phaseInvert ? "Ø 24dB" : "24dB/oct")
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundColor(Theme.text2)
        case .eq:
            Text("\(dsp.eqBands.filter(\.enabled).count)/4 on")
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundColor(Theme.text2)
        case .plugins:
            Text(fxSlots.isEmpty ? "Empty" : (rackBypassed ? "Bypass" : "Rack"))
                .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                .foregroundColor(Theme.text2)
        }
    }

    // MARK: - Single Expandable Inspector Drawer

    private func inspectorDrawer(for stage: ChainStage) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ProAudioGlyph(kind: stage.glyphKind, color: Theme.text1, size: 13)
                Text(stage.rawValue)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.text0)
                if stage.affectedByMasterBypass && dsp.bypassAll {
                    VoxMetadataPill("MASTER BYPASS", fontSize: 8.5)
                }
                Spacer()
                Button {
                    closeDrawer()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(Theme.text2)
                        .frame(width: 22, height: 22)
                        .background(Theme.controlSurface.opacity(0.6), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help("Close inspector (Esc)")
            }
            .frame(height: 28)

            drawerFields(for: stage)
        }
        .padding(12)
        .background(Theme.raisedSurface, in: shape)
        .overlay(shape.strokeBorder(Theme.accent.opacity(0.32), lineWidth: 0.75))
    }

    private var adaptiveColumns: [GridItem] {
        [GridItem(.adaptive(minimum: 168), spacing: 8)]
    }

    @ViewBuilder
    private func drawerFields(for stage: ChainStage) -> some View {
        switch stage {
        case .isolation:
            LazyVGrid(columns: adaptiveColumns, spacing: 8) {
                StudioSliderRow(
                    label: "Strength",
                    value: Binding(
                        get: { voiceIsolationStrength * 100.0 },
                        set: { voiceIsolationStrength = max(0.1, min(1.0, $0 / 100.0)); onCommitDSP() }
                    ),
                    range: 10...100,
                    unit: "%",
                    decimals: 0,
                    accent: Theme.accent
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text("Latency")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Theme.text2)
                    Text(String(format: "%.1f ms · %@", voiceIsolationLatencyMs, mode == .voiceLab
                        ? (voiceLabANERendering ? "Rendering…" : (voiceLabANEUnavailable ? "Unavailable (using raw)" : (voiceIsolationEnabled ? "Ready" : "Off")))
                        : (voiceIsolationSkippedOnMonitor ? "Skipped on Monitor" : "Active on Monitor")))
                        .font(Theme.mono10)
                        .foregroundColor(voiceLabANEUnavailable ? Theme.warning : Theme.text1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }

        case .inputHPF:
            LazyVGrid(columns: adaptiveColumns, spacing: 8) {
                StudioSliderRow(
                    label: "Preamp Trim",
                    value: $dsp.inputGainDb,
                    range: -12...24,
                    unit: " dB",
                    accent: Theme.accent,
                    onCommit: onCommitDSP
                )
                StudioSliderRow(
                    label: "HPF Cutoff (24 dB/oct)",
                    value: $dsp.hpfFreqHz,
                    range: 30...180,
                    unit: " Hz",
                    decimals: 0,
                    accent: Theme.accent,
                    onCommit: onCommitDSP
                )
                Toggle("Polarity Invert (Ø)", isOn: Binding(
                    get: { dsp.phaseInvert },
                    set: { dsp.phaseInvert = $0; onCommitDSP() }
                ))
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Theme.text0)
                .tint(Theme.accent)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }

        case .gate:
            LazyVGrid(columns: adaptiveColumns, spacing: 8) {
                StudioSliderRow(label: "Threshold", value: $dsp.gateThresholdDb, range: -70...(-15), unit: " dB", decimals: 0, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Ratio", value: $dsp.gateRatio, range: 1.2...10.0, unit: ":1", decimals: 1, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Floor", value: $dsp.gateRangeDb, range: -60...0, unit: " dB", decimals: 0, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Attack", value: $dsp.gateAttackMs, range: 0.5...30, unit: " ms", decimals: 1, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Hold", value: $dsp.gateHoldMs, range: 0...500, unit: " ms", decimals: 0, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Release", value: $dsp.gateReleaseMs, range: 20...600, unit: " ms", decimals: 0, accent: Theme.accent, onCommit: onCommitDSP)
            }

        case .eq:
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 8)], spacing: 8) {
                ForEach(0..<dsp.eqBands.count, id: \.self) { idx in
                    let isActiveBand = (selectedEQBandIndex == idx)
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Toggle("", isOn: Binding(
                                get: { dsp.eqBands[idx].enabled },
                                set: { dsp.eqBands[idx].enabled = $0; onCommitDSP() }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(Theme.accent)
                            .controlSize(.mini)

                            Button {
                                selectedEQBandIndex = idx
                            } label: {
                                Text(dsp.eqBands[idx].name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(isActiveBand ? Theme.accent : Theme.text0)
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()

                            Spacer()

                            Picker("", selection: Binding(
                                get: { dsp.eqBands[idx].type },
                                set: { dsp.eqBands[idx].type = $0; onCommitDSP() }
                            )) {
                                Text("Low").tag(EQBandTypeModel.lowShelf)
                                Text("Bell").tag(EQBandTypeModel.peak)
                                Text("High").tag(EQBandTypeModel.highShelf)
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .controlSize(.mini)
                            .frame(width: 68)
                        }
                        StudioSliderRow(
                            label: "Freq",
                            value: Binding(get: { dsp.eqBands[idx].freqHz }, set: { dsp.eqBands[idx].freqHz = $0; onCommitDSP() }),
                            range: 30...18000, unit: " Hz", decimals: 0, accent: Theme.accent
                        )
                        StudioSliderRow(
                            label: "Gain",
                            value: Binding(get: { dsp.eqBands[idx].gainDb }, set: { dsp.eqBands[idx].gainDb = $0; onCommitDSP() }),
                            range: -15...15, unit: " dB", decimals: 1, accent: Theme.accent
                        )
                        StudioSliderRow(
                            label: "Q",
                            value: Binding(get: { dsp.eqBands[idx].q }, set: { dsp.eqBands[idx].q = $0; onCommitDSP() }),
                            range: 0.3...4.0, unit: "", decimals: 2, accent: Theme.accent
                        )
                    }
                    .padding(8)
                    .background(Theme.recessedTrack.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(isActiveBand ? Theme.accent.opacity(0.55) : Theme.hairline, lineWidth: isActiveBand ? 1 : 0.6)
                    )
                }
            }

        case .deEsser:
            LazyVGrid(columns: adaptiveColumns, spacing: 8) {
                StudioSliderRow(label: "Frequency", value: $dsp.deesserFreqHz, range: 4500...9500, unit: " Hz", decimals: 0, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Threshold", value: $dsp.deesserThresholdDb, range: -40...(-8), unit: " dB", decimals: 0, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Max Cut", value: $dsp.deesserMaxCutDb, range: 0...14, unit: " dB", decimals: 1, accent: Theme.accent, onCommit: onCommitDSP)
            }

        case .compressor:
            LazyVGrid(columns: adaptiveColumns, spacing: 8) {
                StudioSliderRow(label: "Threshold", value: $dsp.compThresholdDb, range: -36...(-4), unit: " dB", decimals: 0, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Ratio", value: $dsp.compRatio, range: 1.2...10.0, unit: ":1", decimals: 1, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Attack", value: $dsp.compAttackMs, range: 0.5...50, unit: " ms", decimals: 1, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Release", value: $dsp.compReleaseMs, range: 20...500, unit: " ms", decimals: 0, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Knee", value: $dsp.compKneeDb, range: 0...12, unit: " dB", decimals: 1, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Makeup", value: $dsp.compMakeupDb, range: 0...16, unit: " dB", decimals: 1, accent: Theme.accent, onCommit: onCommitDSP)
            }

        case .limiter:
            LazyVGrid(columns: adaptiveColumns, spacing: 8) {
                StudioSliderRow(label: "Ceiling", value: $dsp.limiterCeilingDb, range: -6.0...(-0.1), unit: " dBTP", decimals: 1, accent: Theme.accent, onCommit: onCommitDSP)
                StudioSliderRow(label: "Release", value: $dsp.limiterReleaseMs, range: 20...300, unit: " ms", decimals: 0, accent: Theme.accent, onCommit: onCommitDSP)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lookahead")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(Theme.text2)
                    Text("1.0 ms true-peak hold")
                        .font(Theme.mono10)
                        .foregroundColor(Theme.text1)
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }

        case .plugins:
            VStack(spacing: 6) {
                ForEach(Array(fxSlots.enumerated()), id: \.element.id) { idx, slot in
                    HStack(spacing: 8) {
                        Button { onToggleFXSlotBypass?(slot.id) } label: {
                            Circle()
                                .fill((rackBypassed || slot.bypassed) ? Theme.text2.opacity(0.35) : Theme.accent)
                                .frame(width: 8, height: 8)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help(slot.bypassed ? "Enable \(slot.plugin.name)" : "Bypass \(slot.plugin.name)")

                        VoxMetadataPill(slot.plugin.format.rawValue, fontSize: 9)

                        Text(slot.plugin.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor((rackBypassed || slot.bypassed) ? Theme.text2 : Theme.text0)
                            .lineLimit(1)

                        Text(slot.plugin.vendor)
                            .font(.system(size: 10.5))
                            .foregroundColor(Theme.text2)
                            .lineLimit(1)

                        Spacer()

                        Button { onMoveFXSlot?(slot.id, -1) } label: {
                            Image(systemName: "chevron.up").font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .disabled(idx == 0)
                        .foregroundColor(idx == 0 ? Theme.text2.opacity(0.3) : Theme.text1)

                        Button { onMoveFXSlot?(slot.id, 1) } label: {
                            Image(systemName: "chevron.down").font(.system(size: 9))
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .disabled(idx == fxSlots.count - 1)
                        .foregroundColor(idx == fxSlots.count - 1 ? Theme.text2.opacity(0.3) : Theme.text1)

                        Button("Editor") { onOpenPluginUI?(slot.id) }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .focusEffectDisabled()

                        Button { onRemoveFXSlot?(slot.id) } label: {
                            Image(systemName: "trash").font(.system(size: 10)).foregroundColor(Theme.coral)
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Theme.recessedTrack.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                HStack {
                    if fxSlots.isEmpty {
                        Text("No third-party plugins loaded")
                            .font(.system(size: 11))
                            .foregroundColor(Theme.text2)
                    } else if rackBypassed {
                        Text("Rack bypassed — individual slot switches preserved")
                            .font(Theme.mono10)
                            .foregroundColor(Theme.text2)
                    }
                    Spacer()
                    if let add = onOpenPluginBrowser {
                        Button(action: add) {
                            VoxPrimaryButtonLabel("+ Add Plugin")
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                    }
                }
            }
        }
    }
}
