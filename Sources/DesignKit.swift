import SwiftUI

// MARK: - Tokens (V3 design: Graphite, Midnight, Light)

extension Color {
    init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(.sRGB, red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255, opacity: 1)
    }
}

extension AppTheme {
    /// Design tokens: `THEMES` in V3App.dc.html plus the V2 extras the editor and settings use.
    fileprivate static let colors = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.palette.mapValues(Color.init(hex:))) })

    private var palette: [String: String] {
        switch self {
        case .graphite: return [
            "window": "#1B1B1E", "sidebar": "#232327", "card": "#26262A", "card2": "#2E2E33", "menu": "#2C2C31",
            "well": "#1E1E21", "control": "#2C2C30", "chip": "#323236", "track": "#3A3A40", "button": "#3A3A3F",
            "off": "#48484E", "segment": "#55555C", "footer": "#202023", "text": "#F2F2F7", "text2": "#AEAEB2",
            "text3": "#98989F", "soft": "#D1D1D6", "light": "#E5E5EA", "blade": "#C9C9CE", "hub": "#2E2E33",
            "cyan": "#64D2FF", "yellow": "#FFD60A", "orange": "#FF9F0A", "red": "#FF6961", "danger": "#FF453A",
            "dangerText": "#FF8A80", "green": "#30D158", "warn": "#FF9F0A", "grid": "#2F2F34"]
        case .midnight: return [
            "window": "#0F1117", "sidebar": "#151822", "card": "#1A1E2A", "card2": "#232838", "menu": "#20253A",
            "well": "#121520", "control": "#1F2433", "chip": "#262C3D", "track": "#2F3548", "button": "#2F3548",
            "off": "#3A4258", "segment": "#3A4258", "footer": "#131620", "text": "#EEF1F8", "text2": "#A9B1C4",
            "text3": "#9099AE", "soft": "#CBD2E0", "light": "#DDE2EE", "blade": "#C8D0E0", "hub": "#232838",
            "cyan": "#64D2FF", "yellow": "#FFD60A", "orange": "#FF9F0A", "red": "#FF6961", "danger": "#FF453A",
            "dangerText": "#FF8A80", "green": "#30D158", "warn": "#FF9F0A", "grid": "#262C3D"]
        case .light: return [
            "window": "#F5F5F7", "sidebar": "#EAEAEE", "card": "#FFFFFF", "card2": "#EDEDF0", "menu": "#FFFFFF",
            "well": "#F4F4F6", "control": "#EDEDF0", "chip": "#E5E5EA", "track": "#DCDCE1", "button": "#E3E3E8",
            "off": "#C7C7CC", "segment": "#FFFFFF", "footer": "#EDEDF0", "text": "#1D1D1F", "text2": "#55555C",
            "text3": "#6B6B72", "soft": "#3A3A3F", "light": "#2C2C2E", "blade": "#8C8C94", "hub": "#E5E5EA",
            "cyan": "#007AA3", "yellow": "#9A6200", "orange": "#C45100", "red": "#D70015", "danger": "#D70015",
            "dangerText": "#D70015", "green": "#248A3D", "warn": "#C45100", "grid": "#E5E5EA"]
        }
    }
}

/// Colors of the current theme. The window and popover roots carry `.id(theme)`,
/// so a theme change rebuilds every view that read these.
enum Tone {
    private static func c(_ key: String) -> Color { AppTheme.colors[AppPreferences.shared.theme]?[key] ?? .pink }
    static var window: Color { c("window") }
    static var sidebar: Color { c("sidebar") }
    static var card: Color { c("card") }
    static var card2: Color { c("card2") }
    static var menu: Color { c("menu") }
    static var well: Color { c("well") }
    static var control: Color { c("control") }
    static var chip: Color { c("chip") }
    static var track: Color { c("track") }
    static var button: Color { c("button") }
    static var off: Color { c("off") }
    static var segment: Color { c("segment") }
    static var footer: Color { c("footer") }
    static var separator: Color { AppPreferences.shared.theme.isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.07) }
    static var text: Color { c("text") }
    static var text2: Color { c("text2") }
    static var text3: Color { c("text3") }
    static var soft: Color { c("soft") }
    static var light: Color { c("light") }
    static var blade: Color { c("blade") }
    static var hub: Color { c("hub") }
    static var grid: Color { c("grid") }
    static var cyan: Color { c("cyan") }
    static var yellow: Color { c("yellow") }
    static var orange: Color { c("orange") }
    static var red: Color { c("red") }
    static var danger: Color { c("danger") }
    static var dangerText: Color { c("dangerText") }
    static var green: Color { c("green") }
    static var warn: Color { c("warn") }
    static var warnBackground: Color { Color(hex: "#FF9F0A").opacity(0.14) }
    /// Swatch shown for a theme in the sidebar picker.
    static func swatch(_ theme: AppTheme) -> Color { AppTheme.colors[theme]?[theme == .graphite ? "control" : "card"] ?? .gray }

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
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .foregroundStyle(foreground)
            .padding(.horizontal, padding)
            .frame(height: height)
            .background(fill.opacity(configuration.isPressed ? 0.75 : 1), in: RoundedRectangle(cornerRadius: radius))
            .contentShape(RoundedRectangle(cornerRadius: radius))
            .opacity(isEnabled ? 1 : 0.45)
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
                        .foregroundStyle(on ? Tone.text : Tone.text2)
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

// MARK: - Fan rotor: see FanRotor.swift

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
    enum Screen { case dashboard, scenarios, editor, settings }

    var screen = Screen.dashboard
    var customizing = false
    /// Scenario open on the scenarios screen.
    var scenarioCard = "efficient"
    /// Auto's current pick and why, refreshed every few seconds.
    var autoScenarioID = "efficient"
    var autoReason = ""
    var tune: TuneRun?
    var needsHelper = false
    var rpmHistory: [Double] = []
    var power = PowerReading.none
    var heat: [HeatSource] = []
    var fans: [FanSample] = []
    var sensors: [SensorReading] = []
    var presets: [CoolingPreset] = []
    var selectedID = CoolingPreset.system.id
    var activeID: String?
    var targets: [Int?] = []
    var history: [Double] = []
    var trend = 0.0
    var boost = false
    /// When a running boost hands control back, and to which profile.
    var boostEnds: Date?
    var boostReturnName: String?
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
    @ObservationIgnored var onOpenWindow: () -> Void = {}
    @ObservationIgnored var onOpenSettings: () -> Void = {}
    @ObservationIgnored var onLaunchAtLogin: (Bool) -> Void = { _ in }
    @ObservationIgnored var onResetLearning: () -> Void = {}
    @ObservationIgnored var onScenario: (String) -> Void = { _ in }
    @ObservationIgnored var onRunTune: (String) -> Void = { _ in }
    @ObservationIgnored var onCancelTune: () -> Void = {}
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    init(prefs: AppPreferences) { store = prefs }

    var accent: Color { Color(hex: prefs.accentHex) }
    var selected: CoolingPreset { presets.first { $0.id == selectedID } ?? .system }
    var cpu: Double? { sensors.first { $0.id == "cpu.average" }?.celsius ?? sensors.first { $0.celsius != nil }?.celsius }
    var limits: ClosedRange<Int> { fanLimits(fans) }
    var isAdaptive: Bool { selectedID == CoolingPreset.adaptiveID }

    // MARK: Scenarios

    var scenarios: [Scenario] { prefs.scenarios }
    /// The chosen scenario, or Auto's pick when Auto is chosen.
    var resolvedScenarioID: String { prefs.scenarioID == Scenario.autoID ? autoScenarioID : prefs.scenarioID }
    func scenario(_ id: String) -> Scenario? { scenarios.first { $0.id == id } }
    func scenarioName(_ id: String) -> String { scenario(id)?.displayName ?? Scenario.displayName(id) ?? id }
    var activeParams: ScenarioParams? { scenario(resolvedScenarioID)?.params(limits: limits) }
    /// "Auto · Efficient" or "Gaming".
    var scenarioLabel: String {
        let name = scenarioName(resolvedScenarioID)
        return prefs.scenarioID == Scenario.autoID ? "Auto · " + name : name
    }

    func updateScenario(_ id: String, _ change: (inout Scenario) -> Void) {
        var list = scenarios
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[index])
        pref(\.scenarios).wrappedValue = list
    }

    func addScenario() {
        var list = scenarios
        let number = (1...).first { n in !list.contains { $0.name == L("Свой \(n)", "Custom \(n)") } } ?? 1
        let d = Scenario.fromPriority(50, limits: limits)
        let new = Scenario(id: "c" + UUID().uuidString.prefix(8), name: L("Свой \(number)", "Custom \(number)"), priority: 50,
                           target: d.target, ceiling: d.ceiling)
        list.append(new)
        pref(\.scenarios).wrappedValue = list
        scenarioCard = new.id
    }

    func deleteScenario(_ id: String) {
        guard scenario(id)?.isBuiltIn == false else { return }
        pref(\.scenarios).wrappedValue = scenarios.filter { $0.id != id }
        if prefs.scenarioID == id { onScenario(Scenario.autoID) }
        scenarioCard = Scenario.autoID
    }

    // MARK: Dashboard board

    func setBoard(_ change: (inout [WidgetSlot]) -> Void) {
        var board = prefs.dashboard
        change(&board)
        pref(\.dashboard).wrappedValue = board
    }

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
