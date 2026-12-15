import Foundation

public enum AppTheme: String, CaseIterable, Codable, Sendable {
    case graphite, midnight, light

    public var name: String {
        switch self {
        case .graphite: return "Graphite"
        case .midnight: return "Midnight"
        case .light: return L("Light")
        }
    }

    public var isLight: Bool { self == .light }
}

// MARK: - Scenarios (Adaptive AI, V3 design)

public enum ScenarioResponse: String, Codable, CaseIterable, Sendable {
    case calm, normal, fast

    /// Multiplies the adaptive controller's RPM per degree.
    public var gain: Double {
        switch self {
        case .calm: return 0.67
        case .normal: return 1
        case .fast: return 1.43
        }
    }

    public var displayName: String {
        switch self {
        case .calm: return L("Calm")
        case .normal: return L("Normal")
        case .fast: return L("Fast")
        }
    }
}

public enum ScenarioTrigger: String, Codable, CaseIterable, Sendable {
    case adapter, battery, fullScreen, microphone, steam, xcode, docker, blender, night

    public var displayName: String {
        switch self {
        case .adapter: return L("On power adapter")
        case .battery: return L("On battery")
        case .fullScreen: return L("Full-screen app")
        case .microphone: return L("Microphone in use")
        case .steam: return "Steam"
        case .xcode: return "Xcode"
        case .docker: return "Docker"
        case .blender: return "Blender"
        case .night: return "22:00–08:00"
        }
    }
}

/// Where Auto looks when no learned app or trigger decides.
public enum AutoCategory: String, CaseIterable, Sendable {
    case games, dev, quiet, other

    public static let defaultMap = ["games": "gaming", "dev": "build", "quiet": "silent", "other": "efficient"]

    public var title: String {
        switch self {
        case .games: return L("Games and full-screen apps")
        case .dev: return L("Builds and exports")
        case .quiet: return L("Quiet hours or microphone on")
        case .other: return L("Everything else")
        }
    }

    public var hint: String {
        switch self {
        case .games: return L("Steam, Apple Arcade, any full-screen game")
        case .dev: return "Xcode, Docker, Final Cut Pro, Blender"
        case .quiet: return L("22:00–08:00, calls and recordings")
        case .other: return L("Browsing, writing, light work")
        }
    }
}

public struct TunePoint: Codable, Equatable, Sendable {
    public var rpm: Int
    public var celsius: Double

    public init(rpm: Int, celsius: Double) {
        self.rpm = rpm
        self.celsius = celsius
    }
}

public struct ScenarioParams: Equatable, Sendable {
    public var target: Int
    public var ceiling: Int
    public var response: ScenarioResponse
    public var preCool: Bool

    public init(target: Int, ceiling: Int, response: ScenarioResponse, preCool: Bool) {
        self.target = target
        self.ceiling = ceiling
        self.response = response
        self.preCool = preCool
    }
}

public struct Scenario: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    /// 0 is silence first, 100 is cooling first.
    public var priority: Int
    /// True once the user moved a fine-tune control; the slider no longer drives the values.
    public var manual = false
    public var target: Int
    public var ceiling: Int
    public var response = ScenarioResponse.normal
    public var preCool = true
    public var tuned = false
    public var triggers: [ScenarioTrigger] = []
    /// Measurements of the last "Find the sweet spot" run.
    public var tune: [TunePoint] = []

    public init(id: String, name: String, priority: Int, manual: Bool = false, target: Int, ceiling: Int,
                response: ScenarioResponse = .normal, preCool: Bool = true, tuned: Bool = false,
                triggers: [ScenarioTrigger] = [], tune: [TunePoint] = []) {
        (self.id, self.name, self.priority, self.manual, self.target, self.ceiling) = (id, name, priority, manual, target, ceiling)
        (self.response, self.preCool, self.tuned, self.triggers, self.tune) = (response, preCool, tuned, triggers, tune)
    }

    public static let autoID = "auto"
    public static let builtInIDs = ["gaming", "build", "efficient", "silent"]
    public static let defaults = [
        Scenario(id: "gaming", name: "Gaming", priority: 85, target: 61, ceiling: 4850, response: .fast, triggers: [.steam]),
        Scenario(id: "build", name: "Build", priority: 65, target: 67, ceiling: 4150, triggers: [.xcode, .docker]),
        Scenario(id: "efficient", name: "Efficient", priority: 40, target: 75, ceiling: 3300),
        Scenario(id: "silent", name: "Silent", priority: 12, target: 84, ceiling: 2300, response: .calm, preCool: false,
                 triggers: [.night, .microphone])
    ]

    public var isBuiltIn: Bool { Self.builtInIDs.contains(id) }

    public var displayName: String { Self.displayName(id) ?? name }

    public static func displayName(_ id: String) -> String? {
        switch id {
        case autoID: return "Auto"
        case "gaming": return L("Gaming")
        case "build": return L("Build")
        case "efficient": return L("Efficient")
        case "silent": return L("Quiet")
        default: return nil
        }
    }

    public static func symbol(_ id: String) -> String {
        switch id {
        case autoID: return "sparkles"
        case "gaming": return "gamecontroller"
        case "build": return "hammer"
        case "efficient": return "leaf"
        case "silent": return "speaker.slash"
        default: return "slider.horizontal.3"
        }
    }

    public static func description(_ id: String) -> String {
        switch id {
        case autoID: return L("Switches scenario by app, time and power source")
        case "gaming": return L("Keeps frame rates steady: cools hard and early")
        case "build": return L("Compiles and exports: strong cooling, tolerable noise")
        case "efficient": return L("Cools well without getting loud")
        case "silent": return L("Quiet first: lets the Mac run warmer")
        default: return L("Your own scenario")
        }
    }

    /// The slider's values, scaled to the detected fans (design range 1 458–5 349 RPM).
    public static func fromPriority(_ p: Int, limits: ClosedRange<Int>) -> (target: Int, ceiling: Int, response: ScenarioResponse) {
        let span = Double(limits.upperBound - limits.lowerBound)
        let raw = Double(limits.lowerBound) + span * (0.11 + 0.89 * Double(p) / 100)
        let ceiling = min(limits.upperBound, max(limits.lowerBound + 1, Int((raw / 50).rounded()) * 50))
        return (Int((88 - Double(p) * 0.32).rounded()), ceiling, p < 35 ? .calm : p < 70 ? .normal : .fast)
    }

    /// Degrees added to the user's Adaptive target. Built-ins are fixed; custom ones follow the slider.
    public var targetOffset: Double {
        switch id {
        case "gaming": return -5
        case "build": return -3
        case "efficient": return 0
        case "silent": return 6
        default: return Double(50 - priority) / 50 * 8
        }
    }

    public func params(limits: ClosedRange<Int>, base: Double) -> ScenarioParams {
        let target = Int(min(76, manual ? Double(self.target) : base + targetOffset).rounded())
        if manual {
            return ScenarioParams(target: target, ceiling: min(limits.upperBound, max(limits.lowerBound + 1, ceiling)),
                                  response: response, preCool: preCool)
        }
        let d = Self.fromPriority(priority, limits: limits)
        return ScenarioParams(target: target, ceiling: d.ceiling, response: d.response, preCool: preCool)
    }

    /// Copies the slider's values into the fine-tune fields before a manual edit.
    public mutating func makeManual(limits: ClosedRange<Int>, base: Double) {
        guard !manual else { return }
        let p = params(limits: limits, base: base)
        target = p.target
        ceiling = p.ceiling
        response = p.response
        manual = true
    }

    public static func priorityLabel(_ p: Int) -> String {
        p < 20 ? L("Silence first") : p < 40 ? L("Leaning quiet")
            : p < 60 ? L("Balanced") : p < 80 ? L("Leaning cool") : L("Cooling first")
    }

    public static func noise(ceiling: Int, limits: ClosedRange<Int>) -> String {
        let f = Double(ceiling - limits.lowerBound) / Double(max(1, limits.upperBound - limits.lowerBound))
        return f < 0.24 ? L("whisper") : f < 0.5 ? L("quiet") : f < 0.76 ? L("noticeable") : L("loud")
    }

    /// The quietest measured speed whose temperature is within a tolerance of the coolest one.
    /// Higher priority accepts less extra heat in exchange for silence.
    public static func sweetSpot(_ points: [TunePoint], priority: Int) -> TunePoint? {
        guard points.count >= 2, let coolest = points.map(\.celsius).min() else { return nil }
        let tolerance = 1.5 + Double(100 - max(0, min(100, priority))) / 100 * 5
        return points.sorted { $0.rpm < $1.rpm }.first { $0.celsius <= coolest + tolerance }
    }
}

/// Largest common speed range of the detected fans.
public func fanLimits(_ fans: [FanSample]) -> ClosedRange<Int> {
    let ranges = fans.compactMap { fan -> ClosedRange<Int>? in
        guard let a = fan.minimum, let b = fan.maximum, a >= 0, a < b else { return nil }
        return a...b
    }
    let low = ranges.map(\.lowerBound).max() ?? 1458
    return low...max(low + 100, ranges.map(\.upperBound).min() ?? 5349)
}

// MARK: - What the Mac is doing

public struct Activity: Equatable, Sendable {
    public var appID: String?
    public var appName: String?
    public var running: Set<String> = []
    public var gameInFront = false
    public var fullScreen = false
    public var onBattery = false
    public var night = false
    public var microphone = false
    /// Internal battery charge in percent; nil on a Mac without one.
    public var batteryPercent: Int?

    public var isGame: Bool { gameInFront || appID == Self.steam }

    public init(appID: String? = nil, appName: String? = nil, running: Set<String> = [], gameInFront: Bool = false,
                fullScreen: Bool = false, onBattery: Bool = false, night: Bool = false, microphone: Bool = false,
                batteryPercent: Int? = nil) {
        self.batteryPercent = batteryPercent
        (self.appID, self.appName, self.running, self.gameInFront) = (appID, appName, running, gameInFront)
        (self.fullScreen, self.onBattery, self.night, self.microphone) = (fullScreen, onBattery, night, microphone)
    }

    public static let devApps = ["com.apple.dt.Xcode": "Xcode", "com.docker.docker": "Docker",
                          "com.apple.FinalCut": "Final Cut Pro", "org.blenderfoundation.blender": "Blender"]
    public static let steam = "com.valvesoftware.steam"

    public func matches(_ trigger: ScenarioTrigger) -> Bool {
        switch trigger {
        case .adapter: return !onBattery
        case .battery: return onBattery
        case .fullScreen: return fullScreen
        case .microphone: return microphone
        case .steam: return appID == Self.steam
        case .xcode: return running.contains("com.apple.dt.Xcode")
        case .docker: return running.contains("com.docker.docker")
        case .blender: return running.contains("org.blenderfoundation.blender")
        case .night: return night
        }
    }

    /// First matching activity in the order the design lists them, with a reason for the UI.
    public var category: (AutoCategory, String) {
        if isGame { return (.games, L("\(appName ?? L("A game")) is in front")) }
        if let dev = Self.devApps.first(where: { running.contains($0.key) }) {
            return (.dev, L("\(dev.value) is running"))
        }
        if microphone { return (.quiet, L("Microphone is on")) }
        if night { return (.quiet, L("Quiet hours")) }
        return (.other, L("No heavy app"))
    }

    /// Auto's pick: a learned app wins, then the first scenario whose trigger matches, then the activity rules.
    public func resolve(scenarios: [Scenario], autoMap: [String: String], learned: [String: String]?) -> (id: String, reason: String) {
        let ids = Set(scenarios.map(\.id))
        if let appID, let id = learned?[appID], ids.contains(id) {
            return (id, L("\(appName ?? appID): your choice"))
        }
        for scenario in scenarios {
            if let trigger = scenario.triggers.first(where: matches) { return (scenario.id, trigger.displayName) }
        }
        let (category, reason) = self.category
        let id = autoMap[category.rawValue].flatMap { ids.contains($0) ? $0 : nil } ?? AutoCategory.defaultMap[category.rawValue] ?? "efficient"
        return (id, reason)
    }

}

// MARK: - Sweet spot tuning

public struct TuneRun: Equatable, Sendable {
    public let scenarioID: String
    public var progress = 0.0
    public var step = 0
    public var points: [TunePoint] = []
    public var done = false

    public init(scenarioID: String) {
        self.scenarioID = scenarioID
    }

    public static let steps = 6
    public static let secondsPerStep = 20.0
    /// The run stops and hands control back if the CPU reaches this.
    public static let abortCelsius = 92.0

    public static func speeds(_ limits: ClosedRange<Int>) -> [Int] {
        (0..<steps).map { limits.lowerBound + (limits.upperBound - limits.lowerBound) * $0 / (steps - 1) }
    }

    public var stepText: String {
        switch min(3, Int(progress * 4)) {
        case 0: return L("Measuring the idle baseline…")
        case 1: return L("Stepping the fans up…")
        case 2: return L("Recording how temperature responds…")
        default: return L("Finding where extra speed stops helping…")
        }
    }
}

// MARK: - Dashboard widgets

public enum WidgetKind: String, Codable, CaseIterable, Sendable {
    case forecast, sensors, system, power, quick, heat

    public var title: String {
        switch self {
        case .forecast: return L("Forecast")
        case .sensors: return L("Sensors")
        case .system: return L("This Mac")
        case .power: return L("Power")
        case .quick: return L("Quick actions")
        case .heat: return L("Heat sources")
        }
    }

    public var symbol: String {
        switch self {
        case .forecast: return "sparkles"
        case .sensors: return "thermometer.medium"
        case .system: return "cpu"
        case .power: return "powerplug"
        case .quick: return "bolt"
        case .heat: return "flame"
        }
    }

    public var spans: [Int] {
        switch self {
        case .forecast: return [2]
        case .power, .quick: return [1]
        default: return [1, 2]
        }
    }
}

public struct WidgetSlot: Codable, Equatable, Sendable {
    public var kind: WidgetKind
    public var span: Int

    public init(kind: WidgetKind, span: Int) {
        self.kind = kind
        self.span = span
    }

    public static let defaultBoard = [WidgetSlot(kind: .forecast, span: 2), WidgetSlot(kind: .sensors, span: 1),
                               WidgetSlot(kind: .system, span: 1), WidgetSlot(kind: .power, span: 1),
                               WidgetSlot(kind: .quick, span: 1)]
}
