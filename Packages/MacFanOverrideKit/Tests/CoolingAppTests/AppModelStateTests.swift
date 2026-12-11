import CoolingApp
import CoolingCore
import Foundation
import Testing

struct AppModelStateTests {
    @MainActor @Test func setPrefWritesThroughAndBumpsRevision() {
        let (model, _, _, _, _) = makeModel()
        model.setPref(\.lookAheadMinutes, 4)
        #expect(model.prefs.lookAheadMinutes == 4 && model.revision == 1)
    }

    @MainActor @Test func addScenarioAppendsANumberedCustomScenario() {
        let (model, _, _, _, _) = makeModel()
        let before = model.scenarios.count
        model.addScenario()
        #expect(model.scenarios.count == before + 1 && model.scenarioCard == model.scenarios.last?.id)
    }
}
