import CoolingApp
import CoolingCore
import Foundation
import Testing

struct ReadingsTests {
    @MainActor @Test func staleThermalsKeepSensorsAsMissing() {
        let (model, _, _, _, _) = makeModel()
        model.ingest(thermals: .values([SensorReading(id: "cpu.average", label: "CPU", celsius: 50)], Date()))
        model.ingest(thermals: .stale)
        #expect(model.sensors.map(\.celsius) == [nil])
        #expect(model.thermalNote == "Temperature readings are stale · waiting for sensors")
        #expect(model.sampledAt == nil)
    }

    @MainActor @Test func driveSensorIsAppendedAndDroppedWhenAbsent() {
        let (model, _, _, _, _) = makeModel()
        model.ingest(drive: .measured(SensorReading(id: "ssd.internal", label: "SSD", celsius: 40)))
        #expect(model.sensors.last?.id == "ssd.internal")
        model.ingest(drive: .absent)
        #expect(!model.sensors.contains { $0.id == "ssd.internal" })
    }

    @MainActor @Test func trendArrowNeedsTwoDegrees() {
        let (model, _, _, _, _) = makeModel()
        model.prefs.statusLayout = StatusLayout(icon: .color, fan: .none, sensorID: "cpu.average", showsTrend: true, showTenths: false)
        model.ingest(thermals: cpu(50))
        model.ingest(thermals: cpu(51))
        #expect(model.menuTrend == nil)
        model.ingest(thermals: cpu(53))
        #expect(model.menuTrend == "↑")
    }

    @MainActor @Test func fansReportChangeOnceAndKeepCountWhenStale() {
        let (model, _, _, _, _) = makeModel()
        #expect(model.ingest(fans: twoFans))
        #expect(!model.ingest(fans: twoFans))
        model.ingest(fans: .stale)
        #expect(model.fans.count == 2 && model.fans.allSatisfy { $0.actual == nil })
        #expect(model.fanNote == "Fan readings are stale · waiting for the controller")
    }

    @MainActor @Test func manualClockWakesSleepersAndThrowsOnCancel() async throws {
        let clock = ManualClock()
        let slept = Task { try await clock.sleep(seconds: 5) }
        await waitUntil { clock.pendingSleepers == 1 }
        await clock.advance(by: 4)
        let cancelled = Task { try await clock.sleep(seconds: 100) }
        await waitUntil { clock.pendingSleepers == 2 }
        cancelled.cancel()
        await clock.advance(by: 1)
        try await slept.value
        await #expect(throws: CancellationError.self) { try await cancelled.value }
    }

    @MainActor @Test func scriptedChannelActivatesAProfile() async {
        let (model, channel, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        _ = model.cooling.activate(CoolingPreset.turbo) { [5500, 5500] }
        await waitUntil { model.cooling.activeProfileID == CoolingPreset.turbo.id }
        #expect(model.cooling.activeProfileID == CoolingPreset.turbo.id)
        #expect(await channel.applied.count >= 1)
    }
}

struct BackgroundSensorTests {
    @MainActor @Test func backgroundReadsCoverAlertsMenuBarAndEveryPresetRule() async throws {
        let (model, _, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        model.ingest(thermals: .values(["cpu.average", "Tg05", "TB0T", "TB1T"].map {
            SensorReading(id: $0, label: $0, celsius: 40)
        }, Date()))
        await connect(model)
        model.prefs.statusLayout = StatusLayout(icon: .color, fan: .none, sensorID: "TB0T", showsTrend: false, showTenths: false)
        let rule = FanRule.curve(sensorID: "Tg05", lowerTemperature: 40, upperTemperature: 80, minimumRPM: 1500, maximumRPM: 5000)
        _ = try model.save(preset: CoolingPreset(name: "GPU curve", rules: [rule, rule]), editing: nil)
        let ids = model.backgroundSensorIDs
        #expect(ids.isSuperset(of: ["cpu.average", "TB0T", "Tg05"]))
        #expect(!ids.contains("TB1T"))
    }
}
