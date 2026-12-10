import AppKit
import CoreAudio
import IOKit.ps

enum AppTheme: String, CaseIterable, Codable {
    case graphite, midnight, light

    var name: String {
        switch self {
        case .graphite: return "Graphite"
        case .midnight: return "Midnight"
        case .light: return L("Светлая", "Light")
        }
    }

    var isLight: Bool { self == .light }
}

// MARK: - Scenarios (Adaptive AI, V3 design)

enum ScenarioResponse: String, Codable, CaseIterable, Sendable {
    case calm, normal, fast

    /// Multiplies the adaptive controller's RPM per degree.
    var gain: Double {
        switch self {
        case .calm: return 0.67
        case .normal: return 1
        case .fast: return 1.43
        }
    }

    var displayName: String {
        switch self {
        case .calm: return L("Спокойно", "Calm")
        case .normal: return L("Обычно", "Normal")
        case .fast: return L("Быстро", "Fast")
        }
    }
}

enum ScenarioTrigger: String, Codable, CaseIterable, Sendable {
    case adapter, battery, fullScreen, microphone, steam, xcode, docker, blender, night

    var displayName: String {
        switch self {
        case .adapter: return L("От адаптера", "On power adapter")
        case .battery: return L("От батареи", "On battery")
        case .fullScreen: return L("Полноэкранное приложение", "Full-screen app")
        case .microphone: return L("Включён микрофон", "Microphone in use")
        case .steam: return "Steam"
        case .xcode: return "Xcode"
        case .docker: return "Docker"
        case .blender: return "Blender"
        case .night: return "22:00–08:00"
        }
    }
}

/// Where Auto looks when no learned app or trigger decides.
enum AutoCategory: String, CaseIterable, Sendable {
    case games, dev, quiet, other

    static let defaultMap = ["games": "gaming", "dev": "build", "quiet": "silent", "other": "efficient"]

    var title: String {
        switch self {
        case .games: return L("Игры и полноэкранные приложения", "Games and full-screen apps")
        case .dev: return L("Сборки и экспорт", "Builds and exports")
        case .quiet: return L("Тихие часы или микрофон", "Quiet hours or microphone on")
        case .other: return L("Всё остальное", "Everything else")
        }
    }

    var hint: String {
        switch self {
        case .games: return L("Steam, Apple Arcade, игры на весь экран", "Steam, Apple Arcade, any full-screen game")
        case .dev: return "Xcode, Docker, Final Cut Pro, Blender"
        case .quiet: return L("22:00–08:00, звонки и запись", "22:00–08:00, calls and recordings")
        case .other: return L("Браузер, тексты, лёгкая работа", "Browsing, writing, light work")
        }
    }
}

struct TunePoint: Codable, Equatable, Sendable {
    var rpm: Int
    var celsius: Double
}

struct ScenarioParams: Equatable {
    var target: Int
    var ceiling: Int
    var response: ScenarioResponse
    var preCool: Bool
}

struct Scenario: Codable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    /// 0 is silence first, 100 is cooling first.
    var priority: Int
    /// True once the user moved a fine-tune control; the slider no longer drives the values.
    var manual = false
    var target: Int
    var ceiling: Int
    var response = ScenarioResponse.normal
    var preCool = true
    var tuned = false
    var triggers: [ScenarioTrigger] = []
    /// Measurements of the last "Find the sweet spot" run.
    var tune: [TunePoint] = []

    static let autoID = "auto"
    static let builtInIDs = ["gaming", "build", "efficient", "silent"]
    static let defaults = [
        Scenario(id: "gaming", name: "Gaming", priority: 85, target: 61, ceiling: 4850, response: .fast, triggers: [.steam]),
        Scenario(id: "build", name: "Build", priority: 65, target: 67, ceiling: 4150, triggers: [.xcode, .docker]),
        Scenario(id: "efficient", name: "Efficient", priority: 40, target: 75, ceiling: 3300),
        Scenario(id: "silent", name: "Silent", priority: 12, target: 84, ceiling: 2300, response: .calm, preCool: false,
                 triggers: [.night, .microphone])
    ]

    var isBuiltIn: Bool { Self.builtInIDs.contains(id) }

    var displayName: String { Self.displayName(id) ?? name }

    static func displayName(_ id: String) -> String? {
        switch id {
        case autoID: return "Auto"
        case "gaming": return L("Игры", "Gaming")
        case "build": return L("Сборка", "Build")
        case "efficient": return L("Экономно", "Efficient")
        case "silent": return L("Тихо", "Silent")
        default: return nil
        }
    }

    static func symbol(_ id: String) -> String {
        switch id {
        case autoID: return "sparkles"
        case "gaming": return "gamecontroller"
        case "build": return "hammer"
        case "efficient": return "leaf"
        case "silent": return "speaker.slash"
        default: return "slider.horizontal.3"
        }
    }

    static func description(_ id: String) -> String {
        switch id {
        case autoID: return L("Выбирает сценарий по приложению, времени и питанию", "Switches scenario by app, time and power source")
        case "gaming": return L("Ровная частота кадров: охлаждает сильно и заранее", "Keeps frame rates steady: cools hard and early")
        case "build": return L("Сборка и экспорт: сильное охлаждение, терпимый шум", "Compiles and exports: strong cooling, tolerable noise")
        case "efficient": return L("Хорошо охлаждает и не шумит", "Cools well without getting loud")
        case "silent": return L("Сначала тишина: Mac может быть теплее", "Quiet first: lets the Mac run warmer")
        default: return L("Ваш сценарий", "Your own scenario")
        }
    }

    /// The slider's values, scaled to the detected fans (design range 1 458–5 349 RPM).
    static func fromPriority(_ p: Int, limits: ClosedRange<Int>) -> (target: Int, ceiling: Int, response: ScenarioResponse) {
        let span = Double(limits.upperBound - limits.lowerBound)
        let raw = Double(limits.lowerBound) + span * (0.11 + 0.89 * Double(p) / 100)
        let ceiling = min(limits.upperBound, max(limits.lowerBound + 1, Int((raw / 50).rounded()) * 50))
        return (Int((88 - Double(p) * 0.32).rounded()), ceiling, p < 35 ? .calm : p < 70 ? .normal : .fast)
    }

    func params(limits: ClosedRange<Int>) -> ScenarioParams {
        if manual {
            return ScenarioParams(target: target, ceiling: min(limits.upperBound, max(limits.lowerBound + 1, ceiling)),
                                  response: response, preCool: preCool)
        }
        let d = Self.fromPriority(priority, limits: limits)
        return ScenarioParams(target: d.target, ceiling: d.ceiling, response: d.response, preCool: preCool)
    }

    /// Copies the slider's values into the fine-tune fields before a manual edit.
    mutating func makeManual(limits: ClosedRange<Int>) {
        guard !manual else { return }
        let p = params(limits: limits)
        target = p.target
        ceiling = p.ceiling
        response = p.response
        manual = true
    }

    static func priorityLabel(_ p: Int) -> String {
        p < 20 ? L("Сначала тишина", "Silence first") : p < 40 ? L("Ближе к тишине", "Leaning quiet")
            : p < 60 ? L("Баланс", "Balanced") : p < 80 ? L("Ближе к холоду", "Leaning cool") : L("Сначала охлаждение", "Cooling first")
    }

    static func noise(ceiling: Int, limits: ClosedRange<Int>) -> String {
        let f = Double(ceiling - limits.lowerBound) / Double(max(1, limits.upperBound - limits.lowerBound))
        return f < 0.24 ? L("шёпот", "whisper") : f < 0.5 ? L("тихо", "quiet") : f < 0.76 ? L("заметно", "noticeable") : L("громко", "loud")
    }

    /// The quietest measured speed whose temperature is within a tolerance of the coolest one.
    /// Higher priority accepts less extra heat in exchange for silence.
    static func sweetSpot(_ points: [TunePoint], priority: Int) -> TunePoint? {
        guard points.count >= 2, let coolest = points.map(\.celsius).min() else { return nil }
        let tolerance = 1.5 + Double(100 - max(0, min(100, priority))) / 100 * 5
        return points.sorted { $0.rpm < $1.rpm }.first { $0.celsius <= coolest + tolerance }
    }
}

/// Largest common speed range of the detected fans.
func fanLimits(_ fans: [FanSample]) -> ClosedRange<Int> {
    let ranges = fans.compactMap { fan -> ClosedRange<Int>? in
        guard let a = fan.minimum, let b = fan.maximum, a >= 0, a < b else { return nil }
        return a...b
    }
    let low = ranges.map(\.lowerBound).max() ?? 1458
    return low...max(low + 100, ranges.map(\.upperBound).min() ?? 5349)
}

// MARK: - What the Mac is doing

struct Activity: Equatable, Sendable {
    var appID: String?
    var appName: String?
    var running: Set<String> = []
    var gameInFront = false
    var fullScreen = false
    var onBattery = false
    var night = false
    var microphone = false

    static let devApps = ["com.apple.dt.Xcode": "Xcode", "com.docker.docker": "Docker",
                          "com.apple.FinalCut": "Final Cut Pro", "org.blenderfoundation.blender": "Blender"]
    static let steam = "com.valvesoftware.steam"

    func matches(_ trigger: ScenarioTrigger) -> Bool {
        switch trigger {
        case .adapter: return !onBattery
        case .battery: return onBattery
        case .fullScreen: return fullScreen
        case .microphone: return microphone
        case .steam: return running.contains(Self.steam)
        case .xcode: return running.contains("com.apple.dt.Xcode")
        case .docker: return running.contains("com.docker.docker")
        case .blender: return running.contains("org.blenderfoundation.blender")
        case .night: return night
        }
    }

    /// First matching activity in the order the design lists them, with a reason for the UI.
    var category: (AutoCategory, String) {
        if gameInFront || appID == Self.steam { return (.games, L("\(appName ?? "Игра") на переднем плане", "\(appName ?? "A game") is in front")) }
        if let dev = Self.devApps.first(where: { running.contains($0.key) }) {
            return (.dev, L("Запущен \(dev.value)", "\(dev.value) is running"))
        }
        if microphone { return (.quiet, L("Включён микрофон", "Microphone is on")) }
        if night { return (.quiet, L("Тихие часы", "Quiet hours")) }
        return (.other, L("Нет тяжёлых приложений", "No heavy app"))
    }

    /// Auto's pick: a learned app wins, then the first scenario whose trigger matches, then the activity rules.
    func resolve(scenarios: [Scenario], autoMap: [String: String], learned: [String: String]?) -> (id: String, reason: String) {
        let ids = Set(scenarios.map(\.id))
        if let appID, let id = learned?[appID], ids.contains(id) {
            return (id, L("\(appName ?? appID): выбрано вами", "\(appName ?? appID): your choice"))
        }
        for scenario in scenarios {
            if let trigger = scenario.triggers.first(where: matches) { return (scenario.id, trigger.displayName) }
        }
        let (category, reason) = self.category
        let id = autoMap[category.rawValue].flatMap { ids.contains($0) ? $0 : nil } ?? AutoCategory.defaultMap[category.rawValue] ?? "efficient"
        return (id, reason)
    }

    /// `front` is the last app the user worked in other than MacFanOverride.
    @MainActor static func current(front: NSRunningApplication?) -> Activity {
        var a = Activity()
        a.running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        a.appID = front?.bundleIdentifier
        a.appName = front?.localizedName
        if let url = front?.bundleURL, let category = Bundle(url: url)?.infoDictionary?["LSApplicationCategoryType"] as? String {
            a.gameInFront = category.contains("games")
        }
        if let pid = front?.processIdentifier, front?.isActive == true { a.fullScreen = coversScreen(pid: pid) }
        let hour = Calendar.current.component(.hour, from: Date())
        a.night = hour >= 22 || hour < 8
        let source = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        a.onBattery = source.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? } == kIOPSBatteryPowerValue
        a.microphone = microphoneInUse()
        return a
    }

    /// A normal-layer window of the app that is as large as a screen. Window bounds need no screen-recording permission.
    @MainActor private static func coversScreen(pid: pid_t) -> Bool {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
        let screens = NSScreen.screens.map(\.frame.size)
        return list.contains { info in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid, info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            return screens.contains { $0.width == rect.width && $0.height == rect.height }
        }
    }

    private static func microphoneInUse() -> Bool {
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != 0 else { return false }
        var running = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr && running != 0
    }
}

// MARK: - Sweet spot tuning

struct TuneRun: Equatable {
    let scenarioID: String
    var progress = 0.0
    var step = 0
    var points: [TunePoint] = []
    var done = false

    static let steps = 6
    static let secondsPerStep = 20.0
    /// The run stops and hands control back if the CPU reaches this.
    static let abortCelsius = 92.0

    static func speeds(_ limits: ClosedRange<Int>) -> [Int] {
        (0..<steps).map { limits.lowerBound + (limits.upperBound - limits.lowerBound) * $0 / (steps - 1) }
    }

    var stepText: String {
        switch min(3, Int(progress * 4)) {
        case 0: return L("Меряем базовую температуру…", "Measuring the idle baseline…")
        case 1: return L("Поднимаем обороты ступенями…", "Stepping the fans up…")
        case 2: return L("Записываем, как отвечает температура…", "Recording how temperature responds…")
        default: return L("Ищем, где обороты перестают помогать…", "Finding where extra speed stops helping…")
        }
    }
}

// MARK: - Dashboard widgets

enum WidgetKind: String, Codable, CaseIterable, Sendable {
    case forecast, sensors, system, history, power, quick, heat

    var title: String {
        switch self {
        case .forecast: return L("Прогноз", "Forecast")
        case .sensors: return L("Датчики", "Sensors")
        case .system: return L("Этот Mac", "This Mac")
        case .history: return L("Обороты", "Fan speed")
        case .power: return L("Питание", "Power")
        case .quick: return L("Быстрые действия", "Quick actions")
        case .heat: return L("Источники тепла", "Heat sources")
        }
    }

    var symbol: String {
        switch self {
        case .forecast: return "sparkles"
        case .sensors: return "thermometer.medium"
        case .system: return "cpu"
        case .history: return "waveform.path.ecg"
        case .power: return "powerplug"
        case .quick: return "bolt"
        case .heat: return "flame"
        }
    }

    var spans: [Int] {
        switch self {
        case .forecast: return [2]
        case .power, .quick: return [1]
        default: return [1, 2]
        }
    }
}

struct WidgetSlot: Codable, Equatable, Sendable {
    var kind: WidgetKind
    var span: Int

    static let defaultBoard = [WidgetSlot(kind: .forecast, span: 2), WidgetSlot(kind: .sensors, span: 1),
                               WidgetSlot(kind: .system, span: 1), WidgetSlot(kind: .history, span: 1),
                               WidgetSlot(kind: .quick, span: 1)]
}
