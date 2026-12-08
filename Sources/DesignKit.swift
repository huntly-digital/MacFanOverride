import SwiftUI

// MARK: - Tokens (V2 design, dark only)

extension Color {
    init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(.sRGB, red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}

enum Tone {
    static let window = Color(hex: "#1B1B1E")
    static let sidebar = Color(hex: "#232327")
    static let card = Color(hex: "#26262A")
    static let well = Color(hex: "#1E1E21")
    static let control = Color(hex: "#2C2C30")
    static let chip = Color(hex: "#323236")
    static let track = Color(hex: "#38383D")
    static let button = Color(hex: "#3A3A3F")
    static let off = Color(hex: "#48484E")
    static let segment = Color(hex: "#55555C")
    static let footer = Color(hex: "#202023")
    static let separator = Color.white.opacity(0.06)
    static let text = Color(hex: "#F2F2F7")
    static let text2 = Color(hex: "#AEAEB2")
    static let text3 = Color(hex: "#98989F")
    static let soft = Color(hex: "#D1D1D6")
    static let light = Color(hex: "#E5E5EA")
    static let cyan = Color(hex: "#64D2FF")
    static let yellow = Color(hex: "#FFD60A")
    static let orange = Color(hex: "#FF9F0A")
    static let red = Color(hex: "#FF6961")
    static let danger = Color(hex: "#FF453A")
    static let dangerText = Color(hex: "#FF8A80")
    static let green = Color(hex: "#30D158")

    static func temperature(_ celsius: Double) -> Color {
        celsius < 50 ? cyan : celsius < 68 ? text : celsius < 80 ? yellow : celsius < 90 ? orange : red
    }
}

extension Font {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font { .system(size: size, weight: weight) }
}

// MARK: - Shared formatting

func groupedRPM(_ value: Int) -> String {
    let digits = String(abs(value))
    var out = ""
    for (index, char) in digits.enumerated() {
        if index > 0 && (digits.count - index) % 3 == 0 { out.append(" ") }
        out.append(char)
    }
    return (value < 0 ? "-" : "") + out
}

func displayDegrees(_ celsius: Double, digits: Int) -> String {
    let prefs = AppPreferences.shared
    let value = prefs.unit == .fahrenheit ? celsius * 9 / 5 + 32 : celsius
    let text = String(format: "%.\(digits)f", value)
    return prefs.usesRussian ? text.replacingOccurrences(of: ".", with: ",") : text
}

/// SF Symbol for the design's preset icon keys.
func presetSymbol(_ key: String) -> String {
    switch key {
    case "sparkle": return "sparkles"
    case "gauge": return "gauge"
    case "leaf": return "leaf"
    case "bolt": return "bolt"
    case "cube": return "cube"
    case "moon": return "moon"
    case "film": return "film"
    case "game": return "gamecontroller"
    case "music": return "music.note"
    default: return "chevron.left.forwardslash.chevron.right"
    }
}

let presetIconKeys = ["code", "cube", "film", "game", "music", "moon", "leaf", "bolt", "gauge", "sparkle"]

// MARK: - Controls

struct CardBackground: ViewModifier {
    var radius: CGFloat = 12
    func body(content: Content) -> some View {
        content
            .background(Tone.card, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(Tone.separator))
    }
}

extension View {
    func card(_ radius: CGFloat = 12) -> some View { modifier(CardBackground(radius: radius)) }
}

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.ui(10.5, .semibold))
            .tracking(0.6)
            .foregroundStyle(Tone.text3)
    }
}

/// Flat button used throughout the design: no bezel, explicit fill.
struct FlatButtonStyle: ButtonStyle {
    var fill: Color = Tone.button
    var foreground: Color = Tone.text
    var height: CGFloat = 28
    var padding: CGFloat = 14
    var radius: CGFloat = 7
    var font: Font = .ui(13)

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .foregroundStyle(foreground)
            .padding(.horizontal, padding)
            .frame(height: height)
            .background(fill.opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: radius))
            .contentShape(RoundedRectangle(cornerRadius: radius))
    }
}

struct Segmented<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value
    var height: CGFloat = 26
    var well = Tone.control
    var stretch = false
    var fontSize: CGFloat = 12
    var label: String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                let on = value == selection
                Button { selection = value } label: {
                    Text(title)
                        .font(.ui(fontSize, .medium))
                        .foregroundStyle(on ? Color.white : Tone.text2)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: stretch ? .infinity : nil)
                        .frame(height: height - 4)
                        .background(on ? Tone.segment : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(well, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

struct SwitchToggle: View {
    @Binding var isOn: Bool
    let label: String
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { isOn.toggle() } label: {
            Capsule()
                .fill(isOn ? model.accent : Tone.off)
                .frame(width: 34, height: 20)
                .overlay(alignment: .leading) {
                    Circle().fill(.white).frame(width: 16, height: 16)
                        .offset(x: isOn ? 16 : 2)
                }
                .animation(.easeOut(duration: 0.15), value: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? L("Вкл", "On") : L("Выкл", "Off"))
        .accessibilityAddTraits(.isButton)
    }
}

struct Chip: View {
    let title: String
    var selected = false
    var fill: Color? = nil
    var foreground: Color = Tone.light
    var ring: Color? = nil
    var height: CGFloat = 22
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.ui(11.5))
                .foregroundStyle(foreground)
                .padding(.horizontal, 9)
                .frame(height: height)
                .background(fill ?? Tone.chip, in: Capsule())
                .overlay(Capsule().strokeBorder(ring ?? .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - Fan rotor

/// Accumulates rotation so speed changes do not make the blades jump.
final class SpinPhase {
    private var angle = 0.0
    private var last: Date?
    func advance(to date: Date, revolutionsPerSecond: Double) -> Double {
        if let last { angle = (angle + date.timeIntervalSince(last) * revolutionsPerSecond * 360).truncatingRemainder(dividingBy: 360) }
        last = date
        return angle
    }
}

struct FanBlades: View {
    var ring: Color = Color(hex: "#3A3A3F")
    var ringWidth: CGFloat = 2
    var hub: Color? = nil

    var body: some View {
        Canvas { context, size in
            let s = size.width / 124
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: s, y: s)
            let disc = Path(ellipseIn: CGRect(x: -60, y: -60, width: 120, height: 120))
            context.fill(disc, with: .color(Tone.well))
            context.stroke(disc, with: .color(ring), lineWidth: ringWidth)
            var blade = Path()
            blade.move(to: CGPoint(x: 3, y: -14))
            blade.addCurve(to: CGPoint(x: 27, y: -50), control1: CGPoint(x: 15, y: -19), control2: CGPoint(x: 30, y: -28))
            blade.addCurve(to: CGPoint(x: -5, y: -14), control1: CGPoint(x: 16, y: -53), control2: CGPoint(x: 3, y: -42))
            blade.closeSubpath()
            for i in 0..<7 {
                context.fill(blade.applying(CGAffineTransform(rotationAngle: CGFloat(i) * .pi * 2 / 7)), with: .color(Color(hex: "#C9C9CE")))
            }
            let cap = Path(ellipseIn: CGRect(x: -15, y: -15, width: 30, height: 30))
            context.fill(cap, with: .color(Tone.control))
            context.stroke(cap, with: .color(Color(hex: "#4A4A50")), lineWidth: 1)
            if let hub { context.fill(Path(ellipseIn: CGRect(x: -5.5, y: -5.5, width: 11, height: 11)), with: .color(hub)) }
        }
    }
}

struct SpinningFan: View {
    let rpm: Double
    let size: CGFloat
    var ring: Color = Color(hex: "#3A3A3F")
    var ringWidth: CGFloat = 2
    var hub: Color? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = SpinPhase()

    var body: some View {
        let still = reduceMotion || rpm <= 0
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still)) { timeline in
            FanBlades(ring: ring, ringWidth: ringWidth, hub: hub)
                .rotationEffect(.degrees(still ? 0 : phase.advance(to: timeline.date, revolutionsPerSecond: rpm / 1000)))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Shared app state

struct EditorDraft: Equatable {
    enum Mode: Hashable { case curve, fixed, ai }
    enum Shape: CaseIterable { case quiet, balanced, aggressive }

    var name = ""
    var icon = "code"
    var mode = Mode.curve
    var linked = true
    var left: [CurvePoint]
    var right: [CurvePoint]
    var fixed: Int
    var goal = AdaptiveGoal.balanced
    var cap: Int
    var options = PresetOptions()
    let low: Int, high: Int

    /// Shapes are defined on the M3 Pro range and rescaled to the detected fans.
    static func shape(_ kind: Shape, low: Int, high: Int) -> [CurvePoint] {
        let base: [(Double, Int)]
        switch kind {
        case .quiet: base = [(40, 1458), (60, 1458), (72, 2000), (85, 3200), (95, 4600)]
        case .balanced: base = [(35, 1458), (50, 1800), (65, 2700), (80, 4000), (92, 5349)]
        case .aggressive: base = [(30, 1700), (45, 2600), (60, 3600), (72, 4600), (85, 5349)]
        }
        return base.map { CurvePoint(celsius: $0.0, rpm: low + Int(Double($0.1 - 1458) / 3891 * Double(high - low))) }
    }

    init(preset: CoolingPreset?, fans: [FanSample]) {
        let ranges = fans.compactMap { fan -> ClosedRange<Int>? in
            guard let a = fan.minimum, let b = fan.maximum, a >= 0, a < b else { return nil }
            return a...b
        }
        low = ranges.map(\.lowerBound).max() ?? 1458
        high = max(low + 100, ranges.map(\.upperBound).min() ?? 5349)
        left = Self.shape(.balanced, low: low, high: high)
        right = left
        fixed = min(high, max(low, low + (high - low) * 30 / 100))
        cap = min(high, max(low, low + (high - low) * 70 / 100))
        guard let preset else { return }
        name = preset.name
        options = preset.options
        icon = preset.options.icon
        linked = preset.linkedFans || preset.rules.count < 2
        func points(_ rule: FanRule) -> [CurvePoint]? {
            switch rule {
            case let .points(_, p): return p
            case let .curve(_, t0, t1, r0, r1):
                return (0..<5).map { i in
                    let f = Double(i) / 4
                    return CurvePoint(celsius: (t0 + (t1 - t0) * f).rounded(), rpm: r0 + Int(Double(r1 - r0) * f))
                }
            default: return nil
            }
        }
        switch preset.rules.first {
        case let .fixed(rpm)?: mode = .fixed; fixed = rpm
        case let .adaptive(_, g, c)?: mode = .ai; goal = g; cap = min(high, max(low, c))
        case let rule?:
            mode = .curve
            if let p = points(rule) { left = p }
            right = preset.rules.dropFirst().first.flatMap(points) ?? left
        case nil: break
        }
    }

    func preset(id: String?, fanCount: Int, sensors: [SensorReading]) -> CoolingPreset {
        let sensor = sensors.contains { $0.id == "cpu.average" } ? "cpu.average" : (sensors.first?.id ?? "cpu.average")
        let rules: [FanRule] = (0..<max(1, fanCount)).map { index in
            switch mode {
            case .fixed: return .fixed(rpm: fixed)
            case .ai: return .adaptive(sensorID: sensor, goal: goal, ceiling: cap)
            case .curve: return .points(sensorID: sensor, points: linked || index == 0 ? left : right)
            }
        }
        var options = options
        options.icon = icon
        return CoolingPreset(id: id ?? UUID().uuidString, name: name, rules: rules, linkedFans: linked, options: options)
    }

    /// Preview speed for one side at a test temperature.
    func rpm(side: Int, at temperature: Double) -> Int {
        let preview = preset(id: nil, fanCount: 2, sensors: [])
        return preview.rules[side].rpm(at: temperature, limits: low...high) ?? low
    }
}

@MainActor
@Observable
final class AppModel {
    enum Screen { case dashboard, editor, settings }

    var screen = Screen.dashboard
    var fans: [FanSample] = []
    var sensors: [SensorReading] = []
    var presets: [CoolingPreset] = []
    var selectedID = CoolingPreset.system.id
    var activeID: String?
    var targets: [Int?] = []
    var history: [Double] = []
    var trend = 0.0
    var boost = false
    var notice = ""
    var setupTitle: String?
    var menuPreview = ""
    var toast: String?
    var draft: EditorDraft?
    var editingID: String?
    /// Bumped on every preference write; reading `prefs` subscribes a view to it.
    var revision = 0
    var launchAtLogin = false

    @ObservationIgnored private let store: AppPreferences
    var prefs: AppPreferences { _ = revision; return store }
    @ObservationIgnored var onSelect: (String) -> Void = { _ in }
    @ObservationIgnored var onBoost: () -> Void = {}
    @ObservationIgnored var onSetup: () -> Void = {}
    @ObservationIgnored var onSave: (CoolingPreset, String?) throws -> CoolingPreset = { preset, _ in preset }
    @ObservationIgnored var onDelete: (String) throws -> Void = { _ in }
    @ObservationIgnored var onAbout: () -> Void = {}
    @ObservationIgnored var onLaunchAtLogin: (Bool) -> Void = { _ in }
    @ObservationIgnored var onResetLearning: () -> Void = {}
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    init(prefs: AppPreferences) { store = prefs }

    var accent: Color { Color(hex: prefs.accentHex) }
    var selected: CoolingPreset { presets.first { $0.id == selectedID } ?? .system }
    var cpu: Double? { sensors.first { $0.id == "cpu.average" }?.celsius ?? sensors.first { $0.celsius != nil }?.celsius }

    func showToast(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    func newPreset() {
        draft = EditorDraft(preset: nil, fans: fans)
        editingID = nil
        screen = .editor
    }

    func edit(_ id: String) {
        guard let preset = presets.first(where: { $0.id == id }), !preset.isBuiltIn else { return }
        draft = EditorDraft(preset: preset, fans: fans)
        editingID = id
        screen = .editor
    }

    func closeEditor() {
        draft = nil
        editingID = nil
        screen = .dashboard
    }

    /// Binding into preferences that re-renders views after a write.
    func pref<T>(_ key: ReferenceWritableKeyPath<AppPreferences, T>) -> Binding<T> {
        Binding(get: { self.prefs[keyPath: key] }, set: { self.store[keyPath: key] = $0; self.revision += 1 })
    }
}
