import CoolingCore
import Foundation

extension AppModel {
    /// One poll of the logic. Runs with the window and popover closed: `visible` only
    /// tells the coordinator whether anyone is looking.
    public func tick(visible: Bool) {
        checkTriggers()
        cooling.tick(presetTargets: { liveTargets(for: $0, commit: true) }, visible: visible)
        coolingRevision += 1 // `activeID` expires by age without `cooling.onChange`
    }

    /// A manual scenario pick; while Auto was on, Auto learns it for the app in use.
    public func choose(scenario id: String) {
        let wasAuto = store.scenarioID == Scenario.autoID
        if wasAuto, id != Scenario.autoID, store.learnPerApp, let app = activity.lastApp {
            var learned = store.appScenarios
            learned[app.id] = id
            store.appScenarios = learned
            showToast(L("Auto will use \(scenarioName(id)) for \(app.name)"))
        }
        store.scenarioID = id
        if boost { select(profile: CoolingPreset.adaptiveID) }
        shaped = nil
    }

    public func resetLearning() {
        store.appStats = [:]
        store.appScenarios = [:]
        revision += 1
    }

    private func checkTriggers() {
        let now = clock.uptime
        guard now - lastTriggerCheck >= 10 else { return }
        lastTriggerCheck = now
        let current = activity.activity()
        (autoScenarioID, autoReason) = current.resolve(scenarios: store.scenarios, autoMap: store.autoMap,
                                                       learned: store.learnPerApp ? store.appScenarios : nil)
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
        let decision = next.evaluate(match: match?.id, selected: selectedID, boosting: boost || tune != nil)
        let id: String
        switch decision {
        case .none: triggers = next; return
        case .activate(let preset): id = preset
        case .restore(let previous): id = presets.contains { $0.id == previous } ? previous : CoolingPreset.adaptiveID
        }
        // Not possible yet: keep the decision open, so the next check makes it again unless the person chooses meanwhile.
        guard canApply(id) else { triggers.waitingID = match?.id; return }
        triggers = next
        guard select(profile: id, automatic: true), case .activate = decision, store.alertAutoSwitch else { return }
        notifier.post(title: L("Preset switched on"), body: selected.displayName)
    }
}
