import CoolingCore
import Foundation
import Observation

@MainActor
@Observable
public final class AppModel {
    public struct CheckResult: Equatable, Sendable {
        /// Why the check failed; nil when it passed.
        public let failure: String?
    }

    public enum Screen { case dashboard, scenarios, editor, settings }

    public var screen = Screen.dashboard
    public var customizing = false
    /// Scenario open on the scenarios screen.
    public var scenarioCard = "efficient"
    /// Auto's current pick and why, refreshed every few seconds.
    public internal(set) var autoScenarioID = "efficient"
    public internal(set) var autoReason = ""
    public internal(set) var tune: TuneRun?
    public internal(set) var power = PowerReading.none
    public internal(set) var heat: [HeatSource] = []
    public internal(set) var fans: [FanSample] = []
    public internal(set) var sensors: [SensorReading] = []
    public internal(set) var selectedID = CoolingPreset.system.id
    /// CPU samples of the last 3 minutes; `history` and `trend` are what views show.
    var cpuSamples: [(time: Double, value: Double)] = []
    /// CPU slope over the last minute.
    var trendPerMinute = 0.0
    /// The profile a running boost hands control back to, and when.
    var boostReturnID: String?
    public internal(set) var boostEnds: Date?
    /// Set while the user has to confirm a fan check; answered by `confirmQualification(_:)`.
    public internal(set) var qualifyPrompt: CoolingPreset?
    /// Set when the fan check of an untested Mac ends, until the shell has shown it.
    public internal(set) var checkResult: CheckResult?
    /// Bumped whenever the coordinator's state may have changed; see `observedCooling`.
    var coolingRevision = 0
    public internal(set) var toast: String?
    public var draft: EditorDraft?
    public var editingID: String?
    public internal(set) var launchAtLogin = false
    public internal(set) var notificationsBlocked = false
    /// Between `willSleep()` and `didWake()`; the shell does not poll then.
    public internal(set) var asleep = false

    /// Last fan reading, as delivered; `fans` is what it shows.
    public internal(set) var fanReading: FanReadings?
    /// Recomputed on read so a language switch re-translates it.
    public var fanNote: String? { (fanReading ?? .waiting).note }
    public internal(set) var thermalNote: String?
    public internal(set) var sampledAt: String?
    /// "↑" or "↓" after the menu-bar sensor moved 2° or more since the last sample.
    public internal(set) var menuTrend: String?

    public let prefs: AppPreferences
    @ObservationIgnored let presetStore: PresetStore
    @ObservationIgnored public let cooling: CoolingCoordinator
    @ObservationIgnored let notifier: Notifier
    @ObservationIgnored let activity: ActivitySource
    @ObservationIgnored let clock: AppClock
    @ObservationIgnored let loginItem: LoginItem
    @ObservationIgnored var boardSensors: [SensorReading] = []
    @ObservationIgnored var driveSensor: SensorReading?
    @ObservationIgnored var lastThermalReading = ThermalReadings.waiting
    @ObservationIgnored var trendSensorID: String?
    @ObservationIgnored var previousTemperature: Double?
    @ObservationIgnored let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
    @ObservationIgnored var hotWarned = false
    /// The threshold `hotWarned` refers to: a new one re-arms the alert.
    @ObservationIgnored var armedWarnAbove: Int
    @ObservationIgnored var triggers = ProfileTriggers()
    @ObservationIgnored var lastTriggerCheck = -Double.infinity
    /// The profile from before the restart, until it can be applied or another one is selected.
    @ObservationIgnored var resumeID: String?
    @ObservationIgnored var shaped: (id: String, targets: [Int?])?
    var tuneRPM: Int?
    /// Built-in Adaptive's controller and forecast scoring; both advance only on a control tick.
    @ObservationIgnored var controller = AdaptiveController()
    var forecast = ForecastTracker()
    /// Forecast settings the tracker's scores belong to; a change starts it over.
    @ObservationIgnored var forecastSettings: (enabled: Bool, minutes: Int)
    /// Last committed stage; `adaptiveStage` hides it once Adaptive is not in control.
    var stage: AdaptiveStage?
    /// Last committed `AdaptiveOutput.lowPower`.
    public internal(set) var wantsLowPower = false
    /// Read every 10 s by `checkTriggers`.
    @ObservationIgnored var lastActivity = Activity()
    @ObservationIgnored var gameBoost = false
    /// System watts of the last 10 s.
    @ObservationIgnored var wattSamples: [(time: Double, value: Double)] = []
    @ObservationIgnored var tuneTask: Task<Void, Never>?
    @ObservationIgnored var boostTask: Task<Void, Never>?
    @ObservationIgnored var wakeTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    /// `store` reads the same defaults as `prefs`.
    public init(prefs: AppPreferences, store: PresetStore, cooling: CoolingCoordinator, notifier: Notifier,
                activity: ActivitySource, clock: AppClock, loginItem: LoginItem) {
        (self.prefs, presetStore, self.cooling) = (prefs, store, cooling)
        (self.notifier, self.activity, self.clock, self.loginItem) = (notifier, activity, clock, loginItem)
        armedWarnAbove = prefs.warnAbove
        forecastSettings = (prefs.forecastEnabled, prefs.lookAheadMinutes)
        resumeID = presets.first { $0.id == prefs.chosenProfileID && $0.id != CoolingPreset.system.id }?.id
        prefs.onChange = { [weak self] in self?.preferencesChanged() }
        cooling.onChange = { [weak self] in self?.coolingRevision += 1 }
        cooling.onFanStall = { [weak self] in self?.warnAboutStall($0) }
        cooling.onCheckFinished = { [weak self] in self?.finishCheck($0) }
    }

    public var history: [Double] { cpuSamples.suffix(30).map(\.value) }
    public var trend: Double { (trendPerMinute * 10).rounded() / 10 }
    public var cpu: Double? { sensors.first { $0.id == "cpu.average" }?.celsius ?? sensors.first { $0.celsius != nil }?.celsius }
    /// What the shown CPU temperature averages: named cores, or every zone on a Mac without a sensor map.
    public var cpuName: String {
        (sensors.first { $0.id == "cpu.average" } ?? SensorReading(id: "cpu.average", label: "", celsius: nil)).displayName
    }
    public var limits: ClosedRange<Int> { fanLimits(fans) }
    public var isAdaptive: Bool { selectedID == CoolingPreset.adaptiveID }
    /// The shell polls system watts with the window closed only while this is true.
    public var needsSystemWatts: Bool { activeID == CoolingPreset.adaptiveID }
    public var adaptiveStage: AdaptiveStage? { activeID == CoolingPreset.adaptiveID ? stage : nil }
    public var forecastError: Double? { forecast.meanError }

    // MARK: Scenarios

    public var scenarios: [Scenario] { prefs.scenarios }
    /// The chosen scenario, or Auto's pick when Auto is chosen.
    public var resolvedScenarioID: String { prefs.scenarioID == Scenario.autoID ? autoScenarioID : prefs.scenarioID }
    public func scenario(_ id: String) -> Scenario? { scenarios.first { $0.id == id } }
    public func scenarioName(_ id: String) -> String { scenario(id)?.displayName ?? Scenario.displayName(id) ?? id }
    public var activeParams: ScenarioParams? { scenario(resolvedScenarioID)?.params(limits: limits, base: Double(prefs.adaptiveTarget)) }
    /// "Auto · Efficient" or "Gaming".
    public var scenarioLabel: String {
        let name = scenarioName(resolvedScenarioID)
        return prefs.scenarioID == Scenario.autoID ? "Auto · " + name : name
    }

    public func updateScenario(_ id: String, _ change: (inout Scenario) -> Void) {
        var list = scenarios
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[index])
        prefs.scenarios = list
    }

    public func addScenario() {
        var list = scenarios
        let number = (1...).first { n in !list.contains { $0.name == L("Custom \(n)") } } ?? 1
        let d = Scenario.fromPriority(50, limits: limits)
        let new = Scenario(id: "c" + UUID().uuidString.prefix(8), name: L("Custom \(number)"), priority: 50,
                           target: d.target, ceiling: d.ceiling)
        list.append(new)
        prefs.scenarios = list
        scenarioCard = new.id
    }

    public func deleteScenario(_ id: String) {
        guard scenario(id)?.isBuiltIn == false else { return }
        prefs.scenarios = scenarios.filter { $0.id != id }
        if prefs.scenarioID == id { choose(scenario: Scenario.autoID) }
        scenarioCard = Scenario.autoID
    }

    // MARK: Dashboard board

    public func setBoard(_ change: (inout [WidgetSlot]) -> Void) {
        change(&prefs.dashboard)
    }

    public func showToast(_ text: String) {
        toastTask?.cancel()
        toast = text
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    public func newPreset() {
        draft = EditorDraft(preset: nil, fans: fans)
        editingID = nil
        screen = .editor
    }

    public func edit(_ id: String) {
        guard let preset = presets.first(where: { $0.id == id }), !preset.isBuiltIn else { return }
        draft = EditorDraft(preset: preset, fans: fans)
        editingID = id
        screen = .editor
    }

    public func closeEditor() {
        draft = nil
        editingID = nil
        screen = .dashboard
    }
}
