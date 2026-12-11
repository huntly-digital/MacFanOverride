import AppKit

enum AppLanguage: String, CaseIterable {
    case system, russian = "ru", english = "en"
}

enum TemperatureUnit: String {
    case celsius = "C", fahrenheit = "F"
    var symbol: String { "°" + rawValue }
}

enum StatusIcon: String, CaseIterable, Codable {
    case color, mono, spin, none

    @MainActor var image: NSImage? {
        switch self {
        case .color: return Self.colorImage
        case .mono, .spin: return Self.templateImage
        case .none: return nil
        }
    }

    @MainActor static let templateImage: NSImage? = {
        let file = Bundle.main.url(forResource: "RotorTemplate", withExtension: "png")
        let image = file.flatMap { NSImage(contentsOf: $0) }
            ?? NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: nil)
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = true
        return image
    }()

    @MainActor private static let colorImage: NSImage? = {
        guard let file = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
              let source = NSImage(contentsOf: file) else { return templateImage }
        // Keep only a menu-sized bitmap; the app icon contains large Dock representations.
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
        image.lockFocus()
        source.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .sourceOver, fraction: 1)
        image.unlockFocus()
        image.isTemplate = false
        return image
    }()
}

enum StatusFan: String, CaseIterable, Codable {
    case none, first, second, all
}

struct StatusLayout: Equatable, Codable {
    var icon: StatusIcon
    var fan: StatusFan
    var sensorID: String?
    var showsTrend: Bool
    var showTenths: Bool

    static let basic = Self(icon: .color, fan: .none, sensorID: "cpu.average", showsTrend: false, showTenths: false)

    fileprivate var visible: Self {
        var layout = self
        if layout.sensorID?.isEmpty == true { layout.sensorID = nil }
        if layout.icon == .none && layout.fan == .none && layout.sensorID == nil {
            layout.icon = .mono
        }
        return layout
    }
}

struct MenuBarReading: Equatable {
    let title: String
    let help: String
    let icon: StatusIcon
}

final class AppPreferences {
    // Replace at startup when using an isolated defaults suite.
    private static let sharedLock = NSLock()
    // Guarded by sharedLock.
    nonisolated(unsafe) private static var current = AppPreferences(defaults: .standard)
    static var shared: AppPreferences {
        get { sharedLock.lock(); defer { sharedLock.unlock() }; return current }
        set { sharedLock.lock(); defer { sharedLock.unlock() }; current = newValue }
    }

    private let defaults: UserDefaults
    var onChange: (() -> Void)?

    private var savedLayout: StatusLayout
    private var savedTheme: AppTheme

    init(defaults: UserDefaults) {
        self.defaults = defaults
        savedTheme = defaults.string(forKey: Key.theme).flatMap(AppTheme.init(rawValue:)) ?? .graphite
        if let data = defaults.data(forKey: Key.layout),
           let config = try? PropertyListDecoder().decode(StatusLayout.self, from: data) {
            savedLayout = config.visible
        } else if let id = defaults.string(forKey: Key.indicator), !id.isEmpty {
            savedLayout = StatusLayout(icon: .mono, fan: id == "rpm" ? .all : .none,
                                       sensorID: id == "rpm" ? nil : id, showsTrend: false,
                                       showTenths: defaults.object(forKey: Key.precise) as? Bool ?? true)
        } else {
            savedLayout = .basic
        }
    }

    private enum Key {
        static let language = "appLanguage"
        static let unit = "temperatureUnit"
        static let precise = "preciseTemperatures"
        static let indicator = "statusIndicator"
        static let layout = "menuBarLayout"
        static let dock = "showInDock"
        static let accent = "accentColor"
        static let percent = "menuBarPercent"
        static let profile = "menuBarProfile"
        static let theme = "theme"
        static let scenarios = "scenarios"
        static let scenarioID = "scenario"
        static let autoMap = "autoScenarios"
        static let appScenarios = "appScenarios"
        static let dashboard = "dashboard"
        static let lookAhead = "adaptiveLookAhead"
        static let perApp = "learnPerApp"
        static let appStats = "appStats"
        static let warnAbove = "warnAbove"
        static let alertSwitch = "alertAutoSwitch"
        static let alertFan = "alertFanFailure"
    }

    private func set<T: Equatable>(_ value: T, _ key: String, current: T) {
        guard value != current else { return }
        defaults.set(value, forKey: key)
        onChange?()
    }

    private func setJSON<T: Encodable & Equatable>(_ value: T, _ key: String, current: T) {
        guard value != current, let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
        onChange?()
    }

    private func json<T: Decodable>(_ key: String, _ fallback: T) -> T {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } ?? fallback
    }

    static let accents = ["#0A84FF", "#5E5CE6", "#30B0C7", "#30D158", "#FF9F0A"]
    var accentHex: String {
        get { defaults.string(forKey: Key.accent).flatMap { Self.accents.contains($0) ? $0 : nil } ?? Self.accents[0] }
        set { set(newValue, Key.accent, current: accentHex) }
    }
    var menuBarPercent: Bool {
        get { defaults.bool(forKey: Key.percent) }
        set { set(newValue, Key.percent, current: menuBarPercent) }
    }
    var menuBarProfile: Bool {
        get { defaults.bool(forKey: Key.profile) }
        set { set(newValue, Key.profile, current: menuBarProfile) }
    }
    var theme: AppTheme {
        get { savedTheme }
        set {
            guard newValue != savedTheme else { return }
            savedTheme = newValue
            defaults.set(newValue.rawValue, forKey: Key.theme)
            onChange?()
        }
    }
    /// Built-in scenarios first, then the user's; a missing built-in is restored with its defaults.
    var scenarios: [Scenario] {
        get {
            let saved: [Scenario] = json(Key.scenarios, [])
            let builtIn = Scenario.defaults.map { d in saved.first { $0.id == d.id } ?? d }
            return builtIn + saved.filter { !$0.isBuiltIn }
        }
        set { setJSON(newValue, Key.scenarios, current: scenarios) }
    }
    /// "auto" or a scenario ID.
    var scenarioID: String {
        get { defaults.string(forKey: Key.scenarioID).flatMap { id in id == Scenario.autoID || scenarios.contains { $0.id == id } ? id : nil } ?? Scenario.autoID }
        set { set(newValue, Key.scenarioID, current: scenarioID) }
    }
    /// Auto's choice per activity, keyed by `AutoCategory.rawValue`.
    var autoMap: [String: String] {
        get { json(Key.autoMap, AutoCategory.defaultMap) }
        set { setJSON(newValue, Key.autoMap, current: autoMap) }
    }
    /// Scenario Auto uses for an app bundle ID, learned from manual switches.
    var appScenarios: [String: String] {
        get { json(Key.appScenarios, [:]) }
        set { setJSON(newValue, Key.appScenarios, current: appScenarios) }
    }
    var dashboard: [WidgetSlot] {
        get {
            // Kinds are decoded by name so a board saved with a since-removed widget (fan speed) keeps the rest.
            struct Stored: Decodable { let kind: String; let span: Int }
            guard let data = defaults.data(forKey: Key.dashboard),
                  let stored = try? JSONDecoder().decode([Stored].self, from: data) else { return WidgetSlot.defaultBoard }
            return stored.compactMap { slot in WidgetKind(rawValue: slot.kind).map { WidgetSlot(kind: $0, span: slot.span) } }
        }
        set { setJSON(newValue, Key.dashboard, current: dashboard) }
    }
    var lookAheadMinutes: Int {
        get { min(5, max(1, defaults.object(forKey: Key.lookAhead) as? Int ?? 3)) }
        set { set(min(5, max(1, newValue)), Key.lookAhead, current: lookAheadMinutes) }
    }
    var learnPerApp: Bool {
        get { defaults.object(forKey: Key.perApp) as? Bool ?? true }
        set { set(newValue, Key.perApp, current: learnPerApp) }
    }
    /// Observed peaks per app bundle ID. Stays on this Mac.
    var appStats: [String: AppStat] {
        get { json(Key.appStats, [:]) }
        // Written every few seconds while learning, so it does not notify observers.
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.appStats) }
    }
    var warnAbove: Int {
        get { min(100, max(70, defaults.object(forKey: Key.warnAbove) as? Int ?? 92)) }
        set { set(min(100, max(70, newValue)), Key.warnAbove, current: warnAbove) }
    }
    var alertAutoSwitch: Bool {
        get { defaults.object(forKey: Key.alertSwitch) as? Bool ?? true }
        set { set(newValue, Key.alertSwitch, current: alertAutoSwitch) }
    }
    var alertFanFailure: Bool {
        get { defaults.object(forKey: Key.alertFan) as? Bool ?? true }
        set { set(newValue, Key.alertFan, current: alertFanFailure) }
    }

    var language: AppLanguage {
        get { defaults.string(forKey: Key.language).flatMap(AppLanguage.init(rawValue:)) ?? .system }
        set {
            guard language != newValue else { return }
            defaults.set(newValue.rawValue, forKey: Key.language)
            onChange?()
        }
    }

    var unit: TemperatureUnit {
        get { defaults.string(forKey: Key.unit).flatMap(TemperatureUnit.init(rawValue:)) ?? .celsius }
        set {
            guard unit != newValue else { return }
            defaults.set(newValue.rawValue, forKey: Key.unit)
            onChange?()
        }
    }

    var preciseTemperatures: Bool {
        get { defaults.object(forKey: Key.precise) as? Bool ?? true }
        set {
            guard preciseTemperatures != newValue else { return }
            defaults.set(newValue, forKey: Key.precise)
            onChange?()
        }
    }

    var statusLayout: StatusLayout {
        get { savedLayout }
        set {
            let config = newValue.visible
            guard config != savedLayout,
                  let data = try? PropertyListEncoder().encode(config) else { return }
            defaults.set(data, forKey: Key.layout)
            savedLayout = config
            onChange?()
        }
    }

    var showInDock: Bool {
        get { defaults.object(forKey: Key.dock) as? Bool ?? true }
        set {
            guard showInDock != newValue else { return }
            defaults.set(newValue, forKey: Key.dock)
            onChange?()
        }
    }

    func menuBarReading(fans: [FanSample], sensors: [SensorReading], trend: String?, profile: String? = nil) -> MenuBarReading {
        let layout = statusLayout
        var fields: [String] = []
        var details: [String] = []
        if let sensorID = layout.sensorID {
            let sensor = sensors.first { $0.id == sensorID }
            var value = formattedTemperature(sensor?.celsius, tenths: layout.showTenths, space: "")
            if layout.showsTrend, sensor?.celsius?.isFinite == true, let trend, !trend.isEmpty {
                value += " " + trend
            }
            fields.append(value)
            let sensorName = sensor?.displayName ?? L("Sensor") + " " + sensorID
            details.append(sensorName + " · " + value)
        }
        if layout.fan != .none {
            let indices: [Int]
            switch layout.fan {
            case .first: indices = [0]
            case .second: indices = [1]
            case .all: indices = Array(fans.indices)
            case .none: indices = []
            }
            let speeds = indices.map { index -> String in
                let actual = fans.indices.contains(index) ? fans[index].actual : nil
                return actual.map(String.init) ?? "—"
            }
            fields.append((speeds.isEmpty ? "—" : speeds.joined(separator: " / ")) + " RPM")
            for (index, speed) in zip(indices, speeds) {
                details.append(FanSample.displayName(index: index) + " · " + speed + " RPM")
            }
        }
        if menuBarPercent, let fan = fans.first, let actual = fan.actual, let low = fan.minimum, let high = fan.maximum, high > low {
            let percent = Int((Double(actual - low) / Double(high - low) * 100).rounded())
            fields.append("\(min(100, max(0, percent)))%")
        }
        if menuBarProfile, let profile {
            fields.append(profile)
            details.append(L("Profile") + " · " + profile)
        }
        return MenuBarReading(title: fields.joined(separator: " · "),
                              help: details.joined(separator: "\n"), icon: layout.icon)
    }

    var usesRussian: Bool {
        switch language {
        case .russian: return true
        case .english: return false
        case .system:
            let supported = Locale.preferredLanguages.lazy.compactMap { tag -> String? in
                let code = tag.lowercased().prefix { $0 != "-" && $0 != "_" }
                return code == "ru" || code == "en" ? String(code) : nil
            }
            return supported.first == "ru"
        }
    }

    var stringsURL: URL? { usesRussian ? Self.russianStrings : Self.englishStrings }
    private static let russianStrings = Bundle.main.url(forResource: "ru", withExtension: "lproj")
    private static let englishStrings = Bundle.main.url(forResource: "en", withExtension: "lproj")

    func temperature(_ celsius: Double?) -> String {
        formattedTemperature(celsius, tenths: preciseTemperatures, space: " ")
    }

    private func formattedTemperature(_ celsius: Double?, tenths: Bool, space: String) -> String {
        let unit = unit
        guard let celsius, celsius.isFinite else { return "—" + space + unit.symbol }
        let value = unit == .fahrenheit ? celsius * 9 / 5 + 32 : celsius
        let result = String(format: tenths ? "%.1f" : "%.0f", value)
        return (usesRussian ? result.replacingOccurrences(of: ".", with: ",") : result) + space + unit.symbol
    }
}

struct AppStat: Codable, Equatable, Sendable {
    var name: String
    var peak: Double
    var seconds: Double
}

/// Looks `text` up in Localizable.xcstrings in the language chosen in Settings, which may differ from the system one.
/// Reads from that language's .lproj: overriding `locale` instead makes Foundation reparse the table on every call (~40x slower).
func L(_ text: LocalizedStringResource) -> String {
    guard let strings = AppPreferences.shared.stringsURL else { return String(localized: text) }
    return String(localized: LocalizedStringResource(text.defaultValue, table: text.table, bundle: .atURL(strings)))
}
