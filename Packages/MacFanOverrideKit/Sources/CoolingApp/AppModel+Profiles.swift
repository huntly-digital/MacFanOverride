import CoolingCore
import Foundation

extension AppModel {
    /// Built-ins first, matching the sidebar; adaptive and silent follow the detected fans.
    public var presets: [CoolingPreset] {
        _ = revision // saving or deleting a preset bumps it
        let smart = CoolingPreset.smartPresets(fans: fans, goal: .balanced)
        return [smart.adaptive, .system, smart.silent, .turbo] + presetStore.custom
    }
    public var selected: CoolingPreset { presets.first { $0.id == selectedID } ?? .system }

    public var boost: Bool { boostReturnID != nil }
    public var boostReturnName: String? { boostReturnID.flatMap { id in presets.first { $0.id == id }?.displayName } }

    // MARK: Cooling state

    public var activeID: String? { observedCooling.activeProfileID }
    public var needsHelper: Bool { observedCooling.needsSetup }
    public var targets: [Int?] {
        _ = coolingRevision // `shaped` is not observed; it changes on the cooling tick
        return liveTargets(for: selected, commit: false)
    }
    /// The design has no helper panel; surface the helper only while the chosen profile is not in effect.
    public var notice: String { needsAttention ? observedCooling.statusText(for: selected) : "" }
    public var setupTitle: String? {
        let action = observedCooling.action(for: selected)
        guard needsAttention, action == .setup || action == .qualify || needsHelper else { return nil }
        return action == .qualify ? cooling.actionTitle(for: selected) : cooling.setupTitle
    }

    private var needsAttention: Bool { activeID != selected.id || needsHelper }
    /// The coordinator is not observable; reading it here subscribes to `coolingRevision`.
    private var observedCooling: CoolingCoordinator { _ = coolingRevision; return cooling }

    // MARK: Choosing

    /// Returns whether the coordinator accepted the profile; `false` for an unknown id.
    @discardableResult
    public func select(profile id: String, automatic: Bool = false, keepBoost: Bool = false) -> Bool {
        guard let preset = presets.first(where: { $0.id == id }) else { return false }
        if !keepBoost {
            boostReturnID = nil
            boostEnds = nil
            boostTask?.cancel()
        }
        if !automatic { triggers.manualChoice() }
        if tune != nil, id != selectedID { onCancelTune() }
        selectedID = id
        shaped = nil
        return cooling.activate(preset) { [weak self] in
            self?.liveTargets(for: preset, commit: true) ?? []
        }
    }

    public func open(profile id: String) {
        screen = .dashboard
        select(profile: id)
    }

    public func toggleBoost() {
        if let back = boostReturnID {
            select(profile: back)
        } else {
            let back = selectedID
            select(profile: CoolingPreset.turbo.id, keepBoost: true)
            boostReturnID = back
            boostEnds = clock.now.addingTimeInterval(5 * 60)
            boostTask = Task { [weak self, clock] in
                try? await clock.sleep(seconds: 5 * 60)
                guard !Task.isCancelled, let self, let back = self.boostReturnID else { return }
                self.select(profile: back)
            }
        }
    }

    // MARK: Helper

    public func setUp() {
        switch cooling.action(for: selected) {
        case .activate: select(profile: selectedID)
        case .setup: cooling.setup()
        case .qualify: if cooling.needsQualification { qualifyPrompt = selected } else { cooling.setup() }
        case .wait, .unavailable: break
        }
    }

    /// Answers `qualifyPrompt`: the fan check moves a real fan, so it runs only after a yes.
    public func confirmQualification(_ yes: Bool) {
        guard let preset = qualifyPrompt else { return }
        qualifyPrompt = nil
        if yes { cooling.qualifyNext(for: preset) }
    }

    // MARK: Custom presets

    public func save(preset: CoolingPreset, editing: String?) throws -> CoolingPreset {
        let saved = try presetStore.save(preset, fans: fans, sensors: sensors)
        if let editing { cooling.retirePreset(editing) }
        revision += 1
        select(profile: saved.id)
        return saved
    }

    public func delete(preset id: String) throws {
        guard let preset = presetStore.custom.first(where: { $0.id == id }) else { throw PresetError.deleted }
        try presetStore.delete(preset)
        cooling.retirePreset(id)
        revision += 1
        if selectedID == id { select(profile: CoolingPreset.adaptiveID) }
    }

    // MARK: Targets

    /// One poll of the coordinator. Readings age and the helper's registration changes without
    /// `cooling.onChange`, so views re-read the cooling state on every tick as well.
    public func tickCooling(visible: Bool) {
        cooling.tick(presetTargets: { liveTargets(for: $0, commit: true) }, visible: visible)
        coolingRevision += 1
    }

    /// Targets for the latest version of a preset, with live trend, the Adaptive AI scenario and smoothing.
    func liveTargets(for preset: CoolingPreset, commit: Bool) -> [Int?] {
        let current = presets.first { $0.id == preset.id } ?? preset
        var context = CoolingContext(trendPerMinute: trendPerMinute, lookAheadMinutes: Double(prefs.lookAheadMinutes))
        if current.id == CoolingPreset.adaptiveID {
            if let rpm = tuneRPM {
                // A sweet-spot run holds every fan at one step speed.
                return fans.map { fan in fan.actual == nil ? nil : min(fan.maximum ?? rpm, max(fan.minimum ?? rpm, rpm)) }
            }
            if let params = activeParams {
                context.setpoint = Double(params.target)
                context.ceiling = params.ceiling
                context.gain = params.response.gain
                if !params.preCool { context.lookAheadMinutes = 0.5 }
            }
        }
        let raw = current.targets(fans: fans, sensors: sensors, context: context)
        guard current.id != CoolingPreset.turbo.id else { return raw }
        let h = Double(current.options.hysteresis)
        let warmer = sensors.map { SensorReading(id: $0.id, label: $0.label, celsius: $0.celsius.map { $0 + h }) }
        let hot = current.targets(fans: fans, sensors: warmer, context: context)
        let last = shaped?.id == current.id ? shaped?.targets ?? [] : []
        let result = current.options.shaped(raw: raw, hot: hot, last: last)
        if commit { shaped = (current.id, result) }
        return result
    }
}
