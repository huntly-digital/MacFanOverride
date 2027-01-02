import CoolingCore
import Foundation

extension AppModel {
    /// One poll of the logic. Runs with the window and popover closed: `visible` only
    /// tells the coordinator whether anyone is looking.
    public func tick(visible: Bool) {
        checkTriggers()
        // Resuming the profile that is still selected, after a fan check, must not end its boost.
        if let resumeID, canApply(resumeID) { select(profile: resumeID, automatic: true, keepBoost: boost && resumeID == selectedID) }
        resumeAfterHelperStop()
        // Only the built-in Adaptive's own applies carry the wish; it outlives a session otherwise.
        cooling.lowPower = selectedID == CoolingPreset.adaptiveID && wantsLowPower
        cooling.tick(presetTargets: { liveTargets(for: $0, commit: true) }, visible: visible)
        coolingRevision += 1 // `activeID` expires by age without `cooling.onChange`
    }

    /// A manual scenario pick; while Auto was on, Auto learns it for the app in use.
    public func choose(scenario id: String) {
        let wasAuto = prefs.scenarioID == Scenario.autoID
        if wasAuto, id != Scenario.autoID, prefs.learnPerApp, let app = activity.lastApp {
            var learned = prefs.appScenarios
            learned[app.id] = id
            prefs.appScenarios = learned
            showToast(L("Auto will use \(scenarioName(id)) for \(app.name)"))
        }
        prefs.scenarioID = id
        if boost { select(profile: CoolingPreset.adaptiveID) }
        shaped = nil
    }

    /// Seconds until the chosen profile is tried again; nil when no retry is planned.
    public var retryIn: Int? {
        guard let ended = observedCooling.helperEnded, ended.issue.passes, selectedID != CoolingPreset.system.id,
              cooling.activeProfileID != selectedID, cooling.startingProfileID == nil else { return nil }
        return max(0, Int((ended.at + 30 - clock.uptime).rounded(.up)))
    }

    /// A momentary condition (a failed sensor read, a heat spike, a lost heartbeat) made the helper hand the
    /// fans to macOS. Take them back 30 s later, again and again while it lasts.
    private func resumeAfterHelperStop() {
        guard retryIn == 0, !asleep, canApply(selectedID) else { return }
        select(profile: selectedID, automatic: true, keepBoost: true)
    }

    public func resetLearning() {
        prefs.appStats = [:]
        prefs.appScenarios = [:]
    }

    private func checkTriggers() {
        let now = clock.uptime
        guard now - lastTriggerCheck >= 10 else { return }
        lastTriggerCheck = now
        let current = activity.activity()
        let learned = prefs.learnPerApp ? prefs.appScenarios : nil
        (autoScenarioID, autoReason) = current.resolve(scenarios: prefs.scenarios, autoMap: prefs.autoMap, learned: learned)
        lastActivity = current
        // A game the person taught Auto a scenario for gets that scenario, not the boost.
        gameBoost = current.isGame && current.appID.flatMap { learned?[$0] } == nil
        let match = presetStore.custom.first { preset in
            preset.options.triggers.contains { trigger in
                switch trigger {
                case .xcode: return current.matches(.xcode)
                case .night: return current.night
                case .battery: return current.onBattery
                }
            }
        }
        var next = triggers
        let decision = next.evaluate(match: match?.id, selected: resumeID ?? selectedID, boosting: boost || tune != nil)
        let id: String
        switch decision {
        case .none: triggers = next; return
        case .activate(let preset): id = preset
        case .restore(let previous): id = presets.contains { $0.id == previous } ? previous : CoolingPreset.adaptiveID
        }
        // Not possible yet: keep the decision open, so the next check makes it again unless the person chooses meanwhile.
        guard canApply(id) else { triggers.waitingID = match?.id; return }
        triggers = next
        guard select(profile: id, automatic: true), case .activate = decision, prefs.alertAutoSwitch else { return }
        notifier.post(title: L("Preset switched on"), body: selected.displayName)
    }
}
