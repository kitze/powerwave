import SwiftUI
import AppKit

public enum Theme {
    // Astra 6.3 High Liquid Glass x GarageBand Studio Graphite Palette
    public static let windowBg       = Color(hex: 0x101114)
    public static let deckBg         = Color(hex: 0x16171B)
    public static let raisedSurface  = Color(hex: 0x202126)
    public static let controlSurface = Color(hex: 0x2D2F35)
    public static let recessedTrack  = Color(hex: 0x0B0C0F)

    // Backwards-compatible aliases used across sheets/views
    public static let bg0       = recessedTrack
    public static let bg1       = windowBg
    public static let bg2       = raisedSurface
    public static let bg3       = controlSurface
    public static let hairline  = Color.white.opacity(0.08)

    public static let text0     = Color(hex: 0xF5F5F7)
    public static let text1     = Color(hex: 0xA5A7AF)
    public static let text2     = Color(hex: 0x737680)
    public static let metadata  = Color(hex: 0xBFC2CA)

    // Astra 6.3 High Unified Palette: Graphite. One ice-blue accent. Real signal colors.
    public static let accent    = Color(hex: 0x78B6FF) // Selection, interaction, primary actions
    public static let signal    = Color(hex: 0x55D98A) // Actual audio activity
    public static let warning   = Color(hex: 0xFFB84D) // Actionable warnings
    public static let danger    = Color(hex: 0xFF6268) // Clip, mute, recording, failure

    // Semantic aliases mapped strictly into the restrained palette (violet retired)
    public static let cyan      = accent
    public static let violet    = metadata
    public static let emerald   = signal
    public static let amber     = warning
    public static let coral     = danger
    public static let silver    = text1

    public static let mono10 = Font.system(size: 10, weight: .medium, design: .monospaced)
    public static let mono11 = Font.system(size: 11, weight: .medium, design: .monospaced)
    public static let mono12 = Font.system(size: 12, weight: .semibold, design: .monospaced)
}

public extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: alpha
        )
    }

    init(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0x64D2FF
        Scanner(string: cleaned).scanHexInt64(&int)
        self.init(hex: UInt32(int & 0xFFFFFF))
    }
}

// MARK: - Liquid Glass Material Helpers (macOS 26+ native with macOS 15 fallback)

private struct VoxGlassModifier: ViewModifier {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if reduceTransparency {
            content
                .background(Theme.raisedSurface, in: shape)
                .overlay {
                    shape.strokeBorder(Theme.hairline, lineWidth: 0.75)
                }
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.18), .white.opacity(0.05)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.5
                    )
                }
        }
    }
}

public extension View {
    func voxGlass(radius: CGFloat = 16) -> some View {
        modifier(VoxGlassModifier(radius: radius))
    }
}

public struct VoxGlassGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content

    public init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    public var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer {
                content()
            }
        } else {
            content()
        }
    }
}

// MARK: - Shared Neutral Metadata & Button Primitives

public struct VoxMetadataPill: View {
    let text: String
    var fontSize: CGFloat = 8.5

    public init(_ text: String, fontSize: CGFloat = 8.5) {
        self.text = text
        self.fontSize = fontSize
    }

    public var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .semibold, design: .monospaced))
            .foregroundColor(Theme.metadata)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.white.opacity(0.06), in: Capsule())
    }
}

public struct VoxPrimaryButtonLabel: View {
    let title: String
    var isCapsule: Bool = false

    public init(_ title: String, isCapsule: Bool = false) {
        self.title = title
        self.isCapsule = isCapsule
    }

    public var body: some View {
        Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(Theme.windowBg)
            .padding(.horizontal, 12)
            .padding(.vertical, 5.5)
            .background {
                if isCapsule {
                    Capsule().fill(Theme.accent)
                } else {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Theme.accent)
                }
            }
    }
}

public struct VoxSecondaryButtonLabel: View {
    let title: String
    var foreground: Color = Theme.text0
    var compact: Bool = false

    public init(_ title: String, foreground: Color = Theme.text0, compact: Bool = false) {
        self.title = title
        self.foreground = foreground
        self.compact = compact
    }

    public var body: some View {
        Text(title)
            .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
            .foregroundColor(foreground)
            .padding(.horizontal, compact ? 9 : 11)
            .padding(.vertical, compact ? 4 : 5)
            .background(Theme.controlSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

// MARK: - Native Frameless Window Drag Surface

public struct WindowDragArea: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSView {
        DraggableWindowView()
    }

    public func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DraggableWindowView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

/// Vertically centers the red/yellow/green macOS traffic-light buttons inside a custom unified header
/// and narrows the titlebar container width so it never blocks SwiftUI clicks on the header.
public struct WindowTrafficLightAligner: NSViewRepresentable {
    let headerHeight: CGFloat

    public init(headerHeight: CGFloat = 52) {
        self.headerHeight = headerHeight
    }

    public func makeNSView(context: Context) -> NSView {
        let view = AlignerView()
        view.headerHeight = headerHeight
        return view
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        if let v = nsView as? AlignerView {
            v.headerHeight = headerHeight
            v.scheduleAlign()
        }
    }

    private final class AlignerView: NSView {
        var headerHeight: CGFloat = 52
        private var observers: [NSObjectProtocol] = []
        private weak var observedWindow: NSWindow?

        deinit {
            removeObservers()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeObservers()
            guard let win = window else { return }
            observedWindow = win
            win.titlebarAppearsTransparent = true
            win.titleVisibility = .hidden
            win.styleMask.insert(.fullSizeContentView)

            let nc = NotificationCenter.default
            let names: [Notification.Name] = [
                NSWindow.didResizeNotification,
                NSWindow.didEndLiveResizeNotification,
                NSWindow.didExitFullScreenNotification,
                NSWindow.didBecomeKeyNotification,
                NSWindow.didUpdateNotification
            ]
            for name in names {
                let token = nc.addObserver(forName: name, object: win, queue: .main) { [weak self] _ in
                    self?.alignTrafficLights()
                }
                observers.append(token)
            }
            scheduleAlign()
        }

        private func removeObservers() {
            for token in observers {
                NotificationCenter.default.removeObserver(token)
            }
            observers.removeAll()
        }

        func scheduleAlign() {
            DispatchQueue.main.async { [weak self] in
                self?.alignTrafficLights()
            }
        }

        func alignTrafficLights() {
            guard let win = observedWindow ?? window,
                  !win.styleMask.contains(.fullScreen),
                  let closeBtn = win.standardWindowButton(.closeButton),
                  let miniBtn = win.standardWindowButton(.miniaturizeButton),
                  let zoomBtn = win.standardWindowButton(.zoomButton),
                  let titlebarView = closeBtn.superview,
                  let titlebarContainer = titlebarView.superview,
                  let themeFrame = titlebarContainer.superview else {
                return
            }

            let targetContainerHeight = headerHeight
            let targetContainerWidth: CGFloat = 82
            let targetContainerY = themeFrame.bounds.height - targetContainerHeight
            let targetContainerFrame = NSRect(x: 0, y: targetContainerY, width: targetContainerWidth, height: targetContainerHeight)
            if abs(titlebarContainer.frame.origin.y - targetContainerFrame.origin.y) > 0.5 ||
               abs(titlebarContainer.frame.size.height - targetContainerFrame.size.height) > 0.5 ||
               abs(titlebarContainer.frame.size.width - targetContainerFrame.size.width) > 0.5 {
                titlebarContainer.setFrameSize(targetContainerFrame.size)
                titlebarContainer.setFrameOrigin(targetContainerFrame.origin)
            }

            if titlebarView.frame != titlebarContainer.bounds {
                titlebarView.frame = titlebarContainer.bounds
            }

            let buttons: [(NSButton, CGFloat)] = [
                (closeBtn, 18),
                (miniBtn, 38),
                (zoomBtn, 58)
            ]
            for (btn, x) in buttons {
                let targetY = round((targetContainerHeight - btn.frame.height) * 0.5)
                if abs(btn.frame.origin.x - x) > 0.5 || abs(btn.frame.origin.y - targetY) > 0.5 {
                    btn.setFrameOrigin(NSPoint(x: x, y: targetY))
                }
            }
        }
    }
}

// MARK: - GarageBand-Inspired Precision Rotary Knob

public struct StudioKnob: View {
    let label: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let defaultValue: Float
    let unit: String
    let decimals: Int
    let accent: Color
    let size: CGFloat
    let bipolar: Bool
    let invertedDisplay: Bool
    let bypassed: Bool
    let onCommit: () -> Void

    @State private var dragStartValue: Float? = nil
    @State private var localDragValue: Float? = nil
    @State private var showNumericPopover: Bool = false
    @State private var numericDraft: String = ""

    public init(
        label: String,
        value: Binding<Float>,
        range: ClosedRange<Float>,
        defaultValue: Float? = nil,
        unit: String = "",
        decimals: Int = 1,
        accent: Color = Theme.cyan,
        size: CGFloat = 56,
        bipolar: Bool = false,
        invertedDisplay: Bool = false,
        bypassed: Bool = false,
        onCommit: @escaping () -> Void = {}
    ) {
        self.label = label
        self._value = value
        self.range = range
        self.defaultValue = defaultValue ?? (bipolar ? 0 : range.lowerBound)
        self.unit = unit
        self.decimals = decimals
        self.accent = accent
        self.size = size
        self.bipolar = bipolar
        self.invertedDisplay = invertedDisplay
        self.bypassed = bypassed
        self.onCommit = onCommit
    }

    private var displayedValue: Float {
        localDragValue ?? value
    }

    private var span: Float { max(0.0001, range.upperBound - range.lowerBound) }

    private var normalized: Double {
        let raw = Double(max(range.lowerBound, min(range.upperBound, displayedValue)) - range.lowerBound) / Double(span)
        return invertedDisplay ? (1.0 - raw) : raw
    }

    private func valueFromNormalized(_ norm: Double) -> Float {
        let clamped = max(0.0, min(1.0, norm))
        let mapped = invertedDisplay ? (1.0 - clamped) : clamped
        return range.lowerBound + Float(mapped) * span
    }

    private var formattedValue: String {
        if unit == " dB" && bipolar && abs(displayedValue) >= 0.05 {
            return String(format: "%+.\(decimals)f%@", displayedValue, unit)
        }
        return String(format: "%.\(decimals)f%@", displayedValue, unit)
    }

    public var body: some View {
        let startDeg = 135.0
        let sweepDeg = 270.0
        let currentAngle = startDeg + normalized * sweepDeg
        let activeColor = bypassed ? Theme.text2 : accent.opacity(0.90)
        let tickLen = max(7.0, size * 0.21)
        let knobDia = size - 10
        let arcStroke: CGFloat = size >= 48 ? 3.0 : 2.5

        VStack(spacing: size >= 48 ? 5 : 3) {
            ZStack {
                // Recessed 270° track arc
                ArcShape(startAngle: .degrees(startDeg), endAngle: .degrees(startDeg + sweepDeg))
                    .stroke(Theme.recessedTrack, style: StrokeStyle(lineWidth: arcStroke, lineCap: .round))
                    .frame(width: size, height: size)

                // Active value arc
                if bipolar {
                    let zeroNormRaw = Double(max(range.lowerBound, min(range.upperBound, defaultValue)) - range.lowerBound) / Double(span)
                    let zeroNorm = invertedDisplay ? (1.0 - zeroNormRaw) : zeroNormRaw
                    let zeroDeg = startDeg + zeroNorm * sweepDeg
                    let fromDeg = min(zeroDeg, currentAngle)
                    let toDeg = max(zeroDeg, currentAngle)
                    if abs(toDeg - fromDeg) > 0.8 {
                        ArcShape(startAngle: .degrees(fromDeg), endAngle: .degrees(toDeg))
                            .stroke(activeColor, style: StrokeStyle(lineWidth: arcStroke, lineCap: .round))
                            .frame(width: size, height: size)
                    }
                } else if normalized > 0.004 {
                    ArcShape(startAngle: .degrees(startDeg), endAngle: .degrees(currentAngle))
                        .stroke(activeColor, style: StrokeStyle(lineWidth: arcStroke, lineCap: .round))
                        .frame(width: size, height: size)
                }

                // Machined GarageBand-style knob cap
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: 0x3B3D44), Color(hex: 0x24252A)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: knobDia, height: knobDia)
                    .shadow(color: .black.opacity(0.32), radius: 4, y: 2)
                    .overlay {
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [.white.opacity(0.18), .white.opacity(0.03)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                    }

                // White radial pointer tick
                Capsule()
                    .fill(bypassed ? Theme.text2 : Color.white.opacity(0.95))
                    .frame(width: 2.0, height: tickLen)
                    .offset(y: -(knobDia * 0.5 - tickLen * 0.5 - 3.0))
                    .rotationEffect(.degrees(currentAngle + 90.0))
            }
            .frame(width: size + 4, height: size + 4)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        if dragStartValue == nil {
                            dragStartValue = value
                        }
                        let startVal = dragStartValue ?? value
                        let startNormRaw = Double(startVal - range.lowerBound) / Double(span)
                        let startNorm = invertedDisplay ? (1.0 - startNormRaw) : startNormRaw
                        let isFine = NSEvent.modifierFlags.contains(.shift)
                        let travel: Double = isFine ? 1600.0 : 160.0
                        let nextNorm = startNorm + Double(-g.translation.height) / travel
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

            VStack(spacing: 1) {
                Text(label)
                    .font(.system(size: size >= 48 ? 11 : 10, weight: .medium))
                    .foregroundColor(bypassed ? Theme.text2 : Theme.text1)
                    .lineLimit(1)

                Button {
                    numericDraft = String(format: "%.\(decimals)f", value)
                    showNumericPopover = true
                } label: {
                    Text(formattedValue)
                        .font(.system(size: size >= 48 ? 11 : 10, weight: .medium, design: .monospaced))
                        .foregroundColor(bypassed ? Theme.text2 : Theme.text0)
                        .monospacedDigit()
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .popover(isPresented: $showNumericPopover, arrowEdge: .bottom) {
                    VStack(spacing: 8) {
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
                        .frame(width: 96)
                    }
                    .padding(10)
                    .background(Theme.raisedSurface)
                }
            }
        }
        .opacity(bypassed ? 0.55 : 1.0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(formattedValue)
        .accessibilityAdjustableAction { direction in
            let step = span / 25.0
            switch direction {
            case .increment:
                value = max(range.lowerBound, min(range.upperBound, value + (invertedDisplay ? -step : step)))
                onCommit()
            case .decrement:
                value = max(range.lowerBound, min(range.upperBound, value + (invertedDisplay ? step : -step)))
                onCommit()
            @unknown default:
                break
            }
        }
    }
}

private struct ArcShape: Shape {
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

// MARK: - Studio Sliders & Cards

public struct StudioSliderRow: View {
    let label: String
    @Binding var value: Float
    let range: ClosedRange<Float>
    let unit: String
    let decimals: Int
    let accent: Color
    let onCommit: (() -> Void)?

    public init(
        label: String,
        value: Binding<Float>,
        range: ClosedRange<Float>,
        unit: String = "",
        decimals: Int = 1,
        accent: Color = Theme.cyan,
        onCommit: (() -> Void)? = nil
    ) {
        self.label = label
        self._value = value
        self.range = range
        self.unit = unit
        self.decimals = decimals
        self.accent = accent
        self.onCommit = onCommit
    }

    public var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(label)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundColor(Theme.text1)
                Spacer()
                Text(String(format: "%.\(decimals)f%@", value, unit))
                    .font(Theme.mono11)
                    .foregroundColor(Theme.text0)
                    .monospacedDigit()
            }
            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { value = Float($0) }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound),
                onEditingChanged: { editing in
                    if !editing { onCommit?() }
                }
            )
            .tint(accent)
            .controlSize(.small)
        }
    }
}

public struct ModuleCard<Content: View>: View {
    let title: String
    let enabled: Binding<Bool>?
    let accent: Color
    let badge: String?
    @ViewBuilder let content: () -> Content

    public init(title: String, enabled: Binding<Bool>? = nil, accent: Color = Theme.accent, badge: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.enabled = enabled
        self.accent = accent
        self.badge = badge
        self.content = content
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                if let enabled = enabled {
                    Button(action: { enabled.wrappedValue.toggle() }) {
                        Circle()
                            .fill(enabled.wrappedValue ? accent : Theme.text2.opacity(0.35))
                            .frame(width: 8, height: 8)
                    }
                    .buttonStyle(.plain)
                }
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor((enabled?.wrappedValue ?? true) ? Theme.text0 : Theme.text2)
                Spacer()
                if let badge = badge {
                    VoxMetadataPill(badge, fontSize: 9.5)
                }
            }
            content()
                .opacity((enabled?.wrappedValue ?? true) ? 1.0 : 0.45)
        }
        .padding(12)
        .background(Theme.raisedSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.75)
        }
    }
}

// MARK: - Resizable Console Split Divider

public struct MixerSplitDivider: View {
    let activeWidth: CGFloat
    let windowWidth: CGFloat
    let laneCount: Int
    let onDragWidth: (CGFloat) -> Void
    let onResetAuto: () -> Void

    @State private var isHovering: Bool = false
    @State private var isDragging: Bool = false
    @State private var dragStartWidth: CGFloat? = nil

    public init(
        activeWidth: CGFloat,
        windowWidth: CGFloat,
        laneCount: Int,
        onDragWidth: @escaping (CGFloat) -> Void,
        onResetAuto: @escaping () -> Void
    ) {
        self.activeWidth = activeWidth
        self.windowWidth = windowWidth
        self.laneCount = laneCount
        self.onDragWidth = onDragWidth
        self.onResetAuto = onResetAuto
    }

    public var body: some View {
        ZStack {
            // 1pt visible hairline separator
            Rectangle()
                .fill(Theme.hairline)
                .frame(width: 1)

            // Drag wash (8pt at 12% ice blue)
            if isDragging {
                Rectangle()
                    .fill(Theme.accent.opacity(0.12))
                    .frame(width: 8)
            }

            // 3 x 32 capsule grip
            Capsule()
                .fill(isDragging ? Theme.accent : (isHovering ? Theme.accent.opacity(0.65) : Theme.silver.opacity(0.30)))
                .frame(width: 3, height: 32)
        }
        .frame(width: 1)
        .overlay {
            // Centered 11pt hit target without stealing layout width
            Color.clear
                .frame(width: 11)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .onHover { hovering in
                    isHovering = hovering
                    if hovering {
                        NSCursor.resizeLeftRight.push()
                    } else {
                        NSCursor.pop()
                    }
                }
                .onTapGesture(count: 2) {
                    onResetAuto()
                }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .named("powerwave-console"))
                        .onChanged { value in
                            if dragStartWidth == nil {
                                dragStartWidth = activeWidth
                                isDragging = true
                            }
                            let start = dragStartWidth ?? activeWidth
                            let raw = start + value.translation.width
                            let snapped = MixerSplitLayout.snapDeckWidth(raw, windowWidth: windowWidth, laneCount: laneCount)
                            onDragWidth(snapped)
                        }
                        .onEnded { _ in
                            dragStartWidth = nil
                            isDragging = false
                        }
                )
        }
        .zIndex(20)
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) {
            let step: CGFloat = NSEvent.modifierFlags.contains(.option) ? MixerSplitLayout.laneStride : 8
            let bounds = MixerSplitLayout.deckBounds(windowWidth: windowWidth, laneCount: laneCount)
            onDragWidth(max(bounds.lowerBound, activeWidth - step))
            return .handled
        }
        .onKeyPress(.rightArrow) {
            let step: CGFloat = NSEvent.modifierFlags.contains(.option) ? MixerSplitLayout.laneStride : 8
            let bounds = MixerSplitLayout.deckBounds(windowWidth: windowWidth, laneCount: laneCount)
            onDragWidth(min(bounds.upperBound, activeWidth + step))
            return .handled
        }
        .help("Drag to resize mixer deck · Double-click to Auto-fit · Option-Arrow steps one lane")
        .accessibilityLabel("Resize mixer pane")
        .onDisappear {
            if isHovering {
                NSCursor.pop()
                isHovering = false
            }
        }
    }
}
