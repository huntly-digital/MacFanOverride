import SwiftUI
import CoolingApp
import CoolingCore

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
        .accessibilityValue(isOn ? L("On") : L("Off"))
        .accessibilityAddTraits(.isButton)
    }
}

struct Chip: View {
    let title: String
    var selected = false
    var fill: Color?
    var foreground: Color = Tone.light
    var ring: Color?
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
