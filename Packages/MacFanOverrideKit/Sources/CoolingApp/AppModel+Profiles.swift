import CoolingCore
import Foundation

extension AppModel {
    /// Sensors something needs while the window is closed: Adaptive and the heat alert (CPU average),
    /// the menu bar, and every preset's rules, so an automatic switch never meets an unread sensor.
    public var backgroundSensorIDs: Set<String> {
        var ids: Set<String> = ["cpu.average"]
        if let id = prefs.statusLayout.sensorID { ids.insert(id) }
        for preset in presets {
            for rule in preset.rules {
                if let id = rule.sensorID { ids.insert(id) }
            }
        }
        return ids
    }

    /// Built-ins first, matching the sidebar; adaptive and silent follow the detected fans.
    public var presets: [CoolingPreset] {
        let smart = CoolingPreset.smartPresets(fans: fans, goal: .balanced)
        return [smart.adaptive, .system, smart.silent, .turbo] + presetStore.custom
    }
    public var selected: CoolingPreset { presets.first { $0.id == selectedID } ?? .system }

    public var boost: Bool { boostReturnID != nil }
    public var boostReturnName: String? { boostReturnID.flatMap { id in presets.first { $0.id == id }?.displayName } }

    // MARK: Cooling state

    public var activeID: String? { observedCooling.activeProfileID }
    /// The controller reports that this Mac has no fans: there is nothing to control and no helper to set up.
    public var fanless: Bool { fanReading == .values([]) }
    /// The chosen profile waits for the fan check of an untested Mac.
    public var needsCheck: Bool { !fanless && selectedID != CoolingPreset.system.id && observedCooling.needsCheck }
    /// Profiles only advise until the helper is set up.
    public var needsHelper: Bool { !fanless && (observedCooling.needsSetup || needsCheck) }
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

    private var needsAttention: Bool { !fanless && (activeID != selected.id || needsHelper) }
    /// The coordinator is not observable; reading it here subscribes to `coolingRevision`.
    public var observedCooling: CoolingCoordinator { _ = coolingRevision; return cooling }

    // MARK: Choosing

    /// Returns whether the coordinator accepted the profile; `false` for an unknown id.
    @discardableResult
    public func select(profile id: String, automatic: Bool = false, keepBoost: Bool = false) -> Bool {
        guard let preset = presets.first(where: { $0.id == id }) else { return false }
        // The end of a boost may hand back to a trigger's preset, which nobody chose.
        if !automatic, !keepBoost, id != boostReturnID { prefs.chosenProfileID = id }
        resumeID = nil
        if !keepBoost {
            boostReturnID = nil
            boostEnds = nil
            boostTask?.cancel()
        }
        if !automatic { triggers.manualChoice() }
        if tune != nil, id != selectedID { cancelTune() }
        // A fresh Adaptive session starts from a clean controller; re-selecting it keeps the state.
        if id == CoolingPreset.adaptiveID, id != selectedID { controller = AdaptiveController() }
        selectedID = id
        shaped = nil
        wantsLowPower = false
        // A new profile's first apply must not carry Adaptive's last wish.
        if id != CoolingPreset.adaptiveID { cooling.lowPower = false }
        return cooling.activate(preset, automatic: automatic) { [weak self] in
            self?.liveTargets(for: preset, commit: true) ?? []
        }
    }

    /// Whether `select(profile:)` would be accepted now: the helper is ready and every fan the profile drives has a target.
    func canApply(_ id: String) -> Bool {
        guard let preset = presets.first(where: { $0.id == id }), cooling.action(for: preset) == .activate else { return false }
        if id == CoolingPreset.system.id { return true }
        let targets = liveTargets(for: preset, commit: false)
        return !targets.isEmpty && targets.indices.allSatisfy { i in
            targets[i] != nil || (preset.rules.indices.contains(i) && preset.rules[i] == .system)
        }
    }

    public func open(profile id: String) {
        screen = .dashboard
        select(profile: id)
    }

    public func toggleBoost() {
        if let back = boostReturnID {
            select(profile: back)
        } else if !canApply(CoolingPreset.turbo.id) {
            // Nothing starts: the chosen profile stays, and the person gets the missing step or the reason.
            if !fanless, !prepare(.turbo) { showToast(cooling.statusText(for: .turbo)) }
        } else {
            let back = resumeID ?? selectedID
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
        if cooling.action(for: selected) == .activate { select(profile: selectedID) } else { prepare(selected) }
    }

    /// Opens the step `preset` needs first: the helper's setup or the fan check. `false` when there is none to open.
    @discardableResult
    private func prepare(_ preset: CoolingPreset) -> Bool {
        switch cooling.action(for: preset) {
        case .setup: cooling.setup()
        case .qualify: if cooling.needsQualification || cooling.needsCheck { qualifyPrompt = preset } else { cooling.setup() }
        case .activate, .wait, .unavailable: return false
        }
        return true
    }

    /// After a pass the chosen profile takes over on the next tick, like after a restart.
    func finishCheck(_ failure: String?) {
        checkResult = CheckResult(failure: failure)
        if failure == nil, selectedID != CoolingPreset.system.id { resumeID = selectedID }
    }

    public func dismissCheckResult() { checkResult = nil }

    /// Answers `qualifyPrompt`: the fan check moves real fans, so it runs only after a yes.
    public func confirmQualification(_ yes: Bool) {
        guard let preset = qualifyPrompt else { return }
        qualifyPrompt = nil
        if yes { cooling.qualifyNext(for: preset) }
    }

    // MARK: Custom presets

    /// `accepted` is what `select(profile:)` returned for the saved preset.
    public func save(preset: CoolingPreset, editing: String?) throws -> (preset: CoolingPreset, accepted: Bool) {
        let saved = try presetStore.save(preset, fans: fans, sensors: sensors)
        // Select first: the live session then carries the new targets. Refused, the old version must not keep driving.
        let accepted = select(profile: saved.id)
        if !accepted, let editing { cooling.retirePreset(editing) }
        return (saved, accepted)
    }

    public func delete(preset id: String) throws {
        guard let preset = presetStore.custom.first(where: { $0.id == id }) else { throw PresetError.deleted }
        try presetStore.delete(preset)
        if boostReturnID == id { boostReturnID = CoolingPreset.adaptiveID }
        if resumeID == id { resumeID = CoolingPreset.adaptiveID }
        if prefs.chosenProfileID == id { prefs.chosenProfileID = CoolingPreset.adaptiveID }
        // Adaptive takes over the live session; the session ends only when Adaptive is refused.
        if selectedID != id || !select(profile: CoolingPreset.adaptiveID) { cooling.retirePreset(id) }
    }

    // MARK: Targets

    /// Targets for the latest version of a preset, with live trend, the Adaptive scenario and smoothing.
    func liveTargets(for preset: CoolingPreset, commit: Bool) -> [Int?] {
        // A deleted preset has no targets, so a session it still holds goes back to macOS on the next tick.
        guard let current = presets.first(where: { $0.id == preset.id }) else { return [] }
        let context = CoolingContext(trendPerMinute: trendPerMinute, lookAheadMinutes: Double(prefs.lookAheadMinutes))
        if current.id == CoolingPreset.adaptiveID {
            if let rpm = tuneRPM {
                // A sweet-spot run holds every fan at one step speed.
                if commit { commitStage(nil, lowPower: false) }
                return fans.map { fan in fan.actual == nil ? nil : min(fan.maximum ?? rpm, max(fan.minimum ?? rpm, rpm)) }
            }
            return adaptiveTargets(for: current, commit: commit)
        }
        let raw = current.targets(fans: fans, sensors: sensors, context: context)
        guard current.id != CoolingPreset.turbo.id else { return raw }
        let h = Double(current.options.hysteresis)
        let warmer = sensors.map { SensorReading(id: $0.id, label: $0.label, celsius: $0.celsius.map { $0 + h }) }
        let hot = current.targets(fans: fans, sensors: warmer, context: context)
        return shape(raw: raw, hot: hot, for: current, options: current.options, commit: commit)
    }

    private func shape(raw: [Int?], hot: [Int?], for preset: CoolingPreset, options: PresetOptions, commit: Bool) -> [Int?] {
        let last = shaped?.id == preset.id ? shaped?.targets ?? [] : []
        let result = options.shaped(raw: raw, hot: hot, last: last)
        if commit { shaped = (preset.id, result) }
        return result
    }

    /// The built-in Adaptive: the multi-signal controller on the CPU temperature, clamped to each fan's own range.
    private func adaptiveTargets(for preset: CoolingPreset, commit: Bool) -> [Int?] {
        guard let celsius = cpu, celsius.isFinite, celsius > 0, celsius <= 125 else {
            if commit { commitStage(nil, lowPower: false) }
            return fans.map { _ in nil }
        }
        let now = clock.uptime
        let params = activeParams
        let lookAhead = !prefs.forecastEnabled ? 0 : params?.preCool == false ? 0.5 : Double(prefs.lookAheadMinutes)
        let recent = wattSamples.filter { $0.time >= now - 10 }.map(\.value)
        var inputs = AdaptiveInputs(
            now: now, celsius: celsius, target: Double(params?.target ?? prefs.adaptiveTarget),
            trendPerMinute: trendPerMinute, lookAheadMinutes: lookAhead, forecastWeight: forecast.weight,
            watts: power.system, wattsBaseline: recent.min(),
            game: gameBoost && prefs.scenarioID == Scenario.autoID,
            onBattery: lastActivity.onBattery, batteryPercent: lastActivity.batteryPercent,
            lowBatteryThreshold: prefs.lowBatteryThreshold, lowPowerAllowed: prefs.lowPowerOnLowBattery,
            scenarioCeiling: params?.ceiling ?? limits.upperBound, gain: params?.response.gain ?? 1)
        if inputs.game { inputs.gain = max(inputs.gain, ScenarioResponse.fast.gain) }
        let (output, next) = controller.evaluate(inputs, limits: limits)
        var warmer = inputs
        warmer.celsius += Double(preset.options.hysteresis)
        let hotRPM = controller.evaluate(warmer, limits: limits).output.rpm
        // Maximum means each fan's own maximum, also when the fans' common range is narrower.
        func perFan(_ rpm: Int) -> [Int?] {
            fans.map { fan in
                guard let actual = fan.actual, actual >= 0, let low = fan.minimum, let high = fan.maximum,
                      low >= 0, low < high else { return nil }
                return rpm >= limits.upperBound ? high : min(high, max(low, rpm))
            }
        }
        var options = preset.options
        if output.quickRamp { options.ramp = .quick }
        let result = shape(raw: perFan(output.rpm), hot: perFan(hotRPM), for: preset, options: options, commit: commit)
        if commit {
            controller = next
            commitStage(output.stage, lowPower: output.lowPower)
            // Under a minute of look-ahead there is no forecast worth scoring.
            if lookAhead >= 1 {
                let ahead = max(-15, min(15, trendPerMinute * lookAhead))
                forecast.tick(now: now, actual: celsius, predicted: celsius + ahead, at: now + lookAhead * 60)
            }
        }
        return result
    }

    /// Writes only changes, so views observing these don't redraw every tick.
    private func commitStage(_ new: AdaptiveStage?, lowPower: Bool) {
        if stage != new { stage = new }
        if wantsLowPower != lowPower { wantsLowPower = lowPower }
    }
}
