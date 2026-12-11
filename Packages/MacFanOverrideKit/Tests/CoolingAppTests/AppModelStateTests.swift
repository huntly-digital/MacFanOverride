import CoolingApp
import CoolingCore
import Foundation
import Testing

struct AppModelStateTests {
    @MainActor @Test func setPrefWritesThroughAndBumpsRevision() {
        let prefs = AppPreferences(defaults: UserDefaults(suiteName: "test-" + UUID().uuidString)!)
        let model = AppModel(prefs: prefs)
        model.setPref(\.lookAheadMinutes, 4)
        #expect(prefs.lookAheadMinutes == 4 && model.revision == 1)
    }

    @MainActor @Test func addScenarioAppendsANumberedCustomScenario() {
        let model = AppModel(prefs: AppPreferences(defaults: UserDefaults(suiteName: "test-" + UUID().uuidString)!))
        let before = model.scenarios.count
        model.addScenario()
        #expect(model.scenarios.count == before + 1 && model.scenarioCard == model.scenarios.last?.id)
    }
}
