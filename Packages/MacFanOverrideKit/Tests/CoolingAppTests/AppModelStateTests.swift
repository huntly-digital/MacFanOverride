import CoolingApp
import CoolingCore
import Foundation
import Observation
import Testing

struct AppModelStateTests {
    @MainActor @Test func preferenceWriteReachesOnlyItsReaders() {
        let (model, _, _, _, _) = makeModel()
        let unit = Locked(false), warnAbove = Locked(false), menuBar = Locked(false)
        withObservationTracking { _ = model.prefs.unit } onChange: { unit.withLock { $0 = true } }
        withObservationTracking { _ = model.prefs.warnAbove } onChange: { warnAbove.withLock { $0 = true } }
        withObservationTracking { _ = model.menuBarReading } onChange: { menuBar.withLock { $0 = true } }
        model.prefs.unit = .fahrenheit
        #expect(model.prefs.unit == .fahrenheit && unit.value && menuBar.value && !warnAbove.value)
    }

    @MainActor @Test func addScenarioAppendsANumberedCustomScenario() {
        let (model, _, _, _, _) = makeModel()
        let before = model.scenarios.count
        model.addScenario()
        #expect(model.scenarios.count == before + 1 && model.scenarioCard == model.scenarios.last?.id)
    }
}
