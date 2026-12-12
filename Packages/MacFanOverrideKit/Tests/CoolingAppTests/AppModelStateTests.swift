import CoolingApp
import CoolingCore
import Foundation
import Testing

struct AppModelStateTests {
    @MainActor @Test func setPrefWritesThroughAndBumpsRevision() {
        let (model, _, _, _, _) = makeModel()
        // appStats writes skip onChange, so only `setPref` bumps.
        model.setPref(\.appStats, ["x": AppStat(name: "X", peak: 50, seconds: 4)])
        #expect(model.prefs.appStats["x"]?.seconds == 4 && model.revision == 1)
    }

    @MainActor @Test func addScenarioAppendsANumberedCustomScenario() {
        let (model, _, _, _, _) = makeModel()
        let before = model.scenarios.count
        model.addScenario()
        #expect(model.scenarios.count == before + 1 && model.scenarioCard == model.scenarios.last?.id)
    }
}
