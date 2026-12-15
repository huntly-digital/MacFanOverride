import Foundation
import Testing
@testable import CoolingCore

struct ScenarioOffsetTests {
    let limits = 1458...5349

    private func custom(_ priority: Int) -> Scenario {
        Scenario(id: "c1", name: "C", priority: priority, target: 70, ceiling: 3000)
    }

    @Test func builtInOffsets() {
        let targets = Scenario.defaults.map { $0.params(limits: limits, base: 70).target }
        #expect(targets == [65, 67, 70, 76])
    }

    @Test func customOffsetFromPriority() {
        #expect(custom(100).params(limits: limits, base: 70).target == 62)
        #expect(custom(0).params(limits: limits, base: 70).target == 76)
        #expect(custom(50).params(limits: limits, base: 70).target == 70)
    }

    @Test func manualTargetKeptAndCapped() {
        var s = custom(50)
        s.manual = true
        s.target = 84
        #expect(s.params(limits: limits, base: 70).target == 76)
        s.target = 60
        #expect(s.params(limits: limits, base: 70).target == 60)
    }

    @Test func steamInBackgroundIsNotAGame() {
        let background = Activity(appID: "com.apple.Safari", appName: "Safari", running: [Activity.steam])
        #expect(!background.isGame)
        #expect(background.resolve(scenarios: Scenario.defaults, autoMap: AutoCategory.defaultMap, learned: nil).id != "gaming")
        #expect(Activity(appID: Activity.steam, running: [Activity.steam]).isGame)
    }

    @Test func preferencesClampAndDefault() {
        let prefs = AppPreferences(defaults: UserDefaults(suiteName: "ScenarioOffsetTests-" + UUID().uuidString)!)
        #expect(prefs.adaptiveTarget == 70 && prefs.forecastEnabled && prefs.lowBatteryThreshold == 25 && !prefs.lowPowerOnLowBattery)
        prefs.adaptiveTarget = 90
        #expect(prefs.adaptiveTarget == 76)
        prefs.adaptiveTarget = 50
        #expect(prefs.adaptiveTarget == 60)
        prefs.lowBatteryThreshold = 5
        #expect(prefs.lowBatteryThreshold == 15)
    }
}
