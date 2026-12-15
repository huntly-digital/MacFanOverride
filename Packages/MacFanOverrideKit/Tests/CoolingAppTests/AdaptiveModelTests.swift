import CoolingApp
import CoolingCore
import Foundation
import Testing

struct AdaptiveModelTests {
    /// Adaptive chosen and confirmed by the helper at `celsius`.
    @MainActor private func driving(_ celsius: Double, activity: Activity = Activity()) async -> (AppModel, FakeActivity) {
        let (model, _, _, fake, _) = makeModel()
        fake.current = activity
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(celsius))
        await connect(model)
        model.select(profile: CoolingPreset.adaptiveID)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        #expect(model.activeID == CoolingPreset.adaptiveID)
        return (model, fake)
    }

    /// Ticks until `condition` holds; a tick is skipped while a helper request is in flight.
    @MainActor private func tick(_ model: AppModel, until condition: () -> Bool) async {
        await waitUntil { model.tick(visible: true); return condition() }
    }

    @MainActor @Test func adaptiveHoldsSeventyNotSeventyFive() {
        let (model, _, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(72))
        model.select(profile: CoolingPreset.adaptiveID)
        #expect(model.resolvedScenarioID == "efficient")
        #expect(model.targets.allSatisfy { ($0 ?? 0) > 1000 + 500 })
    }

    @MainActor @Test func criticalTargetsMaximumWithQuickRamp() async {
        let (model, _) = await driving(60)
        #expect(model.targets == [1000, 1000])
        model.ingest(thermals: cpu(81))
        #expect(model.targets == [5500, 5500])
        await tick(model) { model.adaptiveStage == .critical }
        #expect(model.adaptiveStage == .critical)
    }

    @MainActor @Test func gameBoostOnlyUnderAuto() async {
        let steam = Activity(appID: Activity.steam, appName: "Steam", gameInFront: true)
        let (model, _) = await driving(60, activity: steam)
        await tick(model) { model.adaptiveStage == .game }
        #expect(model.adaptiveStage == .game)
        model.choose(scenario: "silent")
        await tick(model) { model.adaptiveStage == .hold }
        #expect(model.adaptiveStage == .hold)
    }

    @MainActor @Test func missingCPUSensorYieldsNoTargets() {
        let (model, _, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        model.ingest(thermals: .values([SensorReading(id: "cpu.average", label: "CPU", celsius: nil)], Date()))
        model.select(profile: CoolingPreset.adaptiveID)
        #expect(model.targets == [nil, nil])
    }

    @MainActor @Test func perFanClampKeepsOwnLimits() {
        let (model, _, _, _, _) = makeModel()
        model.ingest(fans: .values([FanSample(actual: 1500, minimum: 1200, maximum: 6000),
                                    FanSample(actual: 1500, minimum: 1500, maximum: 5000)]))
        model.ingest(thermals: cpu(81))
        model.select(profile: CoolingPreset.adaptiveID)
        #expect(model.targets == [6000, 5000])
    }

    @MainActor @Test func customAdaptivePresetUnchanged() throws {
        let (model, _, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(75))
        let rule = FanRule.adaptive(sensorID: "cpu.average", goal: .quiet, ceiling: 4000)
        let (saved, _) = try model.save(preset: CoolingPreset(name: "Quiet AI", rules: [rule, rule]), editing: nil)
        #expect(model.selectedID == saved.id)
        // Before this change: the rule's own formula at 75 °C, goal 72, look-ahead 3 min, flat trend.
        #expect(model.targets == saved.targets(fans: model.fans, sensors: model.sensors))
        #expect(model.targets == [2500, 2500])
        #expect(model.adaptiveStage == nil)
    }

    @MainActor @Test func lowPowerWishFollowsBattery() async {
        let (model, _) = await driving(72, activity: Activity(onBattery: true, batteryPercent: 20))
        model.choose(scenario: "efficient")
        model.prefs.lowPowerOnLowBattery = true
        await tick(model) { model.wantsLowPower }
        #expect(model.wantsLowPower)
        model.prefs.lowPowerOnLowBattery = false
        await tick(model) { !model.wantsLowPower }
        #expect(!model.wantsLowPower)
    }

    @MainActor @Test func lowPowerChangeReapplies() async {
        let (model, channel, _, activity, _) = makeModel()
        activity.current = Activity(onBattery: true, batteryPercent: 20)
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(72))
        await connect(model)
        model.select(profile: CoolingPreset.adaptiveID)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        model.choose(scenario: "efficient")
        await tick(model) { model.activeID == CoolingPreset.adaptiveID }
        let before = await channel.applied.count
        let targets = await channel.applied.last
        #expect(await channel.lowPowers.last == false)
        model.prefs.lowPowerOnLowBattery = true
        for _ in 0..<200 where await channel.lowPowers.last != true {
            model.tick(visible: true)
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        #expect(await channel.lowPowers.last == true)
        let applied = await channel.applied
        // Re-applied for the wish alone: the targets are the ones already sent.
        #expect(applied.count > before && applied.last == targets)
    }
}
