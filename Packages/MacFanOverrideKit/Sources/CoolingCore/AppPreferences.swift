import Foundation
import Observation

public enum AppLanguage: String, CaseIterable, Sendable {
    case system, russian = "ru", english = "en"
}

public enum TemperatureUnit: String, Sendable {
    case celsius = "C", fahrenheit = "F"
    public var symbol: String { "°" + rawValue }
}

public enum StatusIcon: String, CaseIterable, Codable, Sendable {
    case color, mono, spin, none
}

public enum StatusFan: String, CaseIterable, Codable, Sendable {
    case none, first, second, all
}

public struct StatusLayout: Equatable, Codable, Sendable {
    public var icon: StatusIcon
    public var fan: StatusFan
    public var sensorID: String?
    public var showsTrend: Bool
    public var showTenths: Bool

    public init(icon: StatusIcon, fan: StatusFan, sensorID: String? = nil, showsTrend: Bool, showTenths: Bool) {
        self.icon = icon
        self.fan = fan
        self.sensorID = sensorID
        self.showsTrend = showsTrend
        self.showTenths = showTenths
    }

    public static let basic = Self(icon: .color, fan: .none, sensorID: "cpu.average", showsTrend: false, showTenths: false)

    fileprivate var visible: Self {
        var layout = self
        if layout.sensorID?.isEmpty == true { layout.sensorID = nil }
        if layout.icon == .none && layout.fan == .none && layout.sensorID == nil {
            layout.icon = .mono
        }
        return layout
    }
}

public struct MenuBarReading: Equatable, Sendable {
    public let title: String
    public let help: String
    public let icon: StatusIcon

    public init(title: String, help: String, icon: StatusIcon) {
        self.title = title
        self.help = help
        self.icon = icon
    }
}

/// Values live in `defaults`, so each accessor reports its own reads and writes to Observation.
@Observable
public final class AppPreferences {
    // Replace at startup when using an isolated defaults suite.
    private static let sharedLock = NSLock()
    // Guarded by sharedLock.
    nonisolated(unsafe) private static var current = AppPreferences(defaults: .standard)
    public static var shared: AppPreferences {
        get { sharedLock.lock(); defer { sharedLock.unlock() }; return current }
        set { sharedLock.lock(); defer { sharedLock.unlock() }; current = newValue }
    }

    private let defaults: UserDefaults
    @ObservationIgnored public var onChange: (() -> Void)?

    private var savedLayout: StatusLayout
    private var savedTheme: AppTheme

    public init(defaults: UserDefaults) {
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
        static let chosenProfile = "chosenProfile"
        static let theme = "theme"
        static let scenarios = "scenarios"
        static let scenarioID = "scenario"
        static let autoMap = "autoScenarios"
        static let appScenarios = "appScenarios"
        static let dashboard = "dashboard"
        static let lookAhead = "adaptiveLookAhead"
        static let perApp = "learnPerApp"
        static let adaptiveTarget = "adaptiveTarget"
        static let forecast = "forecastEnabled"
        static let lowBattery = "lowBatteryThreshold"
        static let lowPower = "lowPowerOnLowBattery"
        static let appStats = "appStats"
        static let warnAbove = "warnAbove"
        static let alertSwitch = "alertAutoSwitch"
        static let alertFan = "alertFanFailure"
    }

    private func tracked<T>(_ path: KeyPath<AppPreferences, T>, _ value: T) -> T {
        access(keyPath: path)
        return value
    }

    private func set<T: Equatable>(_ path: KeyPath<AppPreferences, T>, _ value: T, _ key: String) {
        guard value != self[keyPath: path] else { return }
        withMutation(keyPath: path) { defaults.set(value, forKey: key) }
        onChange?()
    }

    private func setJSON<T: Encodable & Equatable>(_ path: KeyPath<AppPreferences, T>, _ value: T, _ key: String) {
        guard value != self[keyPath: path], let data = try? JSONEncoder().encode(value) else { return }
        withMutation(keyPath: path) { defaults.set(data, forKey: key) }
        onChange?()
    }

    private func json<T: Decodable>(_ key: String, _ fallback: T) -> T {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } ?? fallback
    }

    public static let accents = ["#0A84FF", "#5E5CE6", "#30B0C7", "#30D158", "#FF9F0A"]
    public var accentHex: String {
        get { tracked(\.accentHex, defaults.string(forKey: Key.accent).flatMap { Self.accents.contains($0) ? $0 : nil } ?? Self.accents[0]) }
        set { set(\.accentHex, newValue, Key.accent) }
    }
    public var menuBarPercent: Bool {
        get { tracked(\.menuBarPercent, defaults.bool(forKey: Key.percent)) }
        set { set(\.menuBarPercent, newValue, Key.percent) }
    }
    public var menuBarProfile: Bool {
        get { tracked(\.menuBarProfile, defaults.bool(forKey: Key.profile)) }
        set { set(\.menuBarProfile, newValue, Key.profile) }
    }
    /// The profile the user last chose, brought back after a restart. Boost and triggers don't change it.
    public var chosenProfileID: String {
        get { tracked(\.chosenProfileID, defaults.string(forKey: Key.chosenProfile) ?? CoolingPreset.system.id) }
        set { set(\.chosenProfileID, newValue, Key.chosenProfile) }
    }
    public var theme: AppTheme {
        get { savedTheme }
        set {
            guard newValue != savedTheme else { return }
            savedTheme = newValue
            defaults.set(newValue.rawValue, forKey: Key.theme)
            onChange?()
        }
    }
    /// Built-in scenarios first, then the user's; a missing built-in is restored with its defaults.
    public var scenarios: [Scenario] {
        get {
            access(keyPath: \.scenarios)
            let saved: [Scenario] = json(Key.scenarios, [])
            let builtIn = Scenario.defaults.map { d in saved.first { $0.id == d.id } ?? d }
            return builtIn + saved.filter { !$0.isBuiltIn }
        }
        set { setJSON(\.scenarios, newValue, Key.scenarios) }
    }
    /// "auto" or a scenario ID.
    public var scenarioID: String {
        get { tracked(\.scenarioID, defaults.string(forKey: Key.scenarioID).flatMap { id in id == Scenario.autoID || scenarios.contains { $0.id == id } ? id : nil } ?? Scenario.autoID) }
        set { set(\.scenarioID, newValue, Key.scenarioID) }
    }
    /// Auto's choice per activity, keyed by `AutoCategory.rawValue`.
    public var autoMap: [String: String] {
        get { tracked(\.autoMap, json(Key.autoMap, AutoCategory.defaultMap)) }
        set { setJSON(\.autoMap, newValue, Key.autoMap) }
    }
    /// Scenario Auto uses for an app bundle ID, learned from manual switches.
    public var appScenarios: [String: String] {
        get { tracked(\.appScenarios, json(Key.appScenarios, [:])) }
        set { setJSON(\.appScenarios, newValue, Key.appScenarios) }
    }
    public var dashboard: [WidgetSlot] {
        get {
            access(keyPath: \.dashboard)
            // Kinds are decoded by name so a board saved with a since-removed widget (fan speed) keeps the rest.
            struct Stored: Decodable { let kind: String; let span: Int }
            guard let data = defaults.data(forKey: Key.dashboard),
                  let stored = try? JSONDecoder().decode([Stored].self, from: data) else { return WidgetSlot.defaultBoard }
            return stored.compactMap { slot in WidgetKind(rawValue: slot.kind).map { WidgetSlot(kind: $0, span: slot.span) } }
        }
        set { setJSON(\.dashboard, newValue, Key.dashboard) }
    }
    public var lookAheadMinutes: Int {
        get { tracked(\.lookAheadMinutes, min(5, max(1, defaults.object(forKey: Key.lookAhead) as? Int ?? 3))) }
        set { set(\.lookAheadMinutes, min(5, max(1, newValue)), Key.lookAhead) }
    }
    public var learnPerApp: Bool {
        get { tracked(\.learnPerApp, defaults.object(forKey: Key.perApp) as? Bool ?? true) }
        set { set(\.learnPerApp, newValue, Key.perApp) }
    }
    public var adaptiveTarget: Int {
        get { tracked(\.adaptiveTarget, min(76, max(60, defaults.object(forKey: Key.adaptiveTarget) as? Int ?? 70))) }
        set { set(\.adaptiveTarget, min(76, max(60, newValue)), Key.adaptiveTarget) }
    }
    public var forecastEnabled: Bool {
        get { tracked(\.forecastEnabled, defaults.object(forKey: Key.forecast) as? Bool ?? true) }
        set { set(\.forecastEnabled, newValue, Key.forecast) }
    }
    public var lowBatteryThreshold: Int {
        get { tracked(\.lowBatteryThreshold, min(40, max(15, defaults.object(forKey: Key.lowBattery) as? Int ?? 25))) }
        set { set(\.lowBatteryThreshold, min(40, max(15, newValue)), Key.lowBattery) }
    }
    public var lowPowerOnLowBattery: Bool {
        get { tracked(\.lowPowerOnLowBattery, defaults.object(forKey: Key.lowPower) as? Bool ?? false) }
        set { set(\.lowPowerOnLowBattery, newValue, Key.lowPower) }
    }
    /// Observed peaks per app bundle ID. Stays on this Mac.
    public var appStats: [String: AppStat] {
        get { tracked(\.appStats, json(Key.appStats, [:])) }
        // Written every few seconds while learning, so it skips `onChange`.
        set { withMutation(keyPath: \.appStats) { defaults.set(try? JSONEncoder().encode(newValue), forKey: Key.appStats) } }
    }
    public var warnAbove: Int {
        get { tracked(\.warnAbove, min(100, max(70, defaults.object(forKey: Key.warnAbove) as? Int ?? 92))) }
        set { set(\.warnAbove, min(100, max(70, newValue)), Key.warnAbove) }
    }
    public var alertAutoSwitch: Bool {
        get { tracked(\.alertAutoSwitch, defaults.object(forKey: Key.alertSwitch) as? Bool ?? true) }
        set { set(\.alertAutoSwitch, newValue, Key.alertSwitch) }
    }
    public var alertFanFailure: Bool {
        get { tracked(\.alertFanFailure, defaults.object(forKey: Key.alertFan) as? Bool ?? true) }
        set { set(\.alertFanFailure, newValue, Key.alertFan) }
    }

    public var language: AppLanguage {
        get { tracked(\.language, defaults.string(forKey: Key.language).flatMap(AppLanguage.init(rawValue:)) ?? .system) }
        set {
            guard language != newValue else { return }
            withMutation(keyPath: \.language) { defaults.set(newValue.rawValue, forKey: Key.language) }
            onChange?()
        }
    }

    public var unit: TemperatureUnit {
        get { tracked(\.unit, defaults.string(forKey: Key.unit).flatMap(TemperatureUnit.init(rawValue:)) ?? .celsius) }
        set {
            guard unit != newValue else { return }
            withMutation(keyPath: \.unit) { defaults.set(newValue.rawValue, forKey: Key.unit) }
            onChange?()
        }
    }

    public var preciseTemperatures: Bool {
        get { tracked(\.preciseTemperatures, defaults.object(forKey: Key.precise) as? Bool ?? true) }
        set { set(\.preciseTemperatures, newValue, Key.precise) }
    }

    public var statusLayout: StatusLayout {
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

    public var showInDock: Bool {
        get { tracked(\.showInDock, defaults.object(forKey: Key.dock) as? Bool ?? true) }
        set { set(\.showInDock, newValue, Key.dock) }
    }

    public func menuBarReading(fans: [FanSample], sensors: [SensorReading], trend: String?, profile: String? = nil) -> MenuBarReading {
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

    public var usesRussian: Bool {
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

    public func temperature(_ celsius: Double?) -> String {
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

public struct AppStat: Codable, Equatable, Sendable {
    public var name: String
    public var peak: Double
    public var seconds: Double

    public init(name: String, peak: Double, seconds: Double) {
        self.name = name
        self.peak = peak
        self.seconds = seconds
    }
}
