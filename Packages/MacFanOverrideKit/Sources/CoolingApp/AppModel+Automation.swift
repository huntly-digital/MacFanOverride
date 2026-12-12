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
        switch triggers.evaluate(match: match?.id, selected: selectedID, boosting: boost || tune != nil) {
        case .none: break
        case .activate(let id):
            select(profile: id, automatic: true)
            if store.alertAutoSwitch, let match {
                notifier.post(title: L("Preset switched on"), body: match.displayName)
            }
        case .restore(let id):
            select(profile: id, automatic: true)
        }
    }
}
