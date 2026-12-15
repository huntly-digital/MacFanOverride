import CoolingApp
import CoolingCore
import Foundation
import Observation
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

    /// Commits up to `n` control ticks; a tick is skipped while a helper request is in flight.
    @MainActor private func ticks(_ model: AppModel, _ n: Int) async {
        for _ in 0..<n {
            model.tick(visible: true)
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
    }

    /// Adaptive in control at 69 °C with a 10 → 40 W load jump committed.
    @MainActor private func jumped() async -> (AppModel, ManualClock) {
        let (model, _, _, _, clock) = makeModel()
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(69))
        await connect(model)
        model.select(profile: CoolingPreset.adaptiveID)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        model.ingest(power: PowerReading(system: 10))
        model.ingest(power: PowerReading(system: 40))
        await tick(model) { model.adaptiveStage == .loadJump }
        #expect(model.adaptiveStage == .loadJump)
        // 11 s later the 10 W sample is gone: no new jump, the old floor is still fading.
        await clock.advance(by: 11)
        model.ingest(power: PowerReading(system: 40))
        return (model, clock)
    }

    @MainActor @Test func wakeResetsController() async {
        let (model, clock) = await jumped()
        model.willSleep()
        model.didWake()
        await connect(model)
        await waitUntil { clock.pendingSleepers == 1 }
        await clock.advance(by: 5)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        await tick(model) { model.adaptiveStage == .hold }
        #expect(model.adaptiveStage == .hold)
    }

    @MainActor @Test func switchingBackToAdaptiveResetsController() async {
        let (model, _) = await jumped()
        model.select(profile: CoolingPreset.system.id)
        await waitUntil { model.activeID == CoolingPreset.system.id }
        model.select(profile: CoolingPreset.adaptiveID)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        await tick(model) { model.adaptiveStage == .hold }
        #expect(model.adaptiveStage == .hold)
    }

    @MainActor @Test func reselectingAdaptiveKeepsController() async {
        let (model, _) = await jumped()
        model.select(profile: CoolingPreset.adaptiveID)
        await ticks(model, 10)
        #expect(model.adaptiveStage == .loadJump)
    }

    @MainActor @Test func forecastOffIsNotScored() async {
        let (model, _, _, _, clock) = makeModel()
        model.prefs.forecastEnabled = false
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(65))
        await connect(model)
        model.select(profile: CoolingPreset.adaptiveID)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        for _ in 0..<30 {
            await clock.advance(by: 1)
            await ticks(model, 2)
        }
        #expect(model.forecastError == nil)
    }

    @MainActor @Test func forecastSettingChangeResetsAccuracy() async {
        let (model, _, _, _, clock) = makeModel()
        model.prefs.lookAheadMinutes = 1
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(65))
        await connect(model)
        model.select(profile: CoolingPreset.adaptiveID)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        await ticks(model, 60)
        await clock.advance(by: 61)
        await ticks(model, 5)
        #expect(model.forecastError != nil)
        model.prefs.lookAheadMinutes = 2
        #expect(model.forecastError == nil)
    }

    @MainActor @Test func wattsPolledOnlyWhileAdaptiveIsInControl() async {
        let (model, _, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(65))
        model.select(profile: CoolingPreset.adaptiveID)
        #expect(model.isAdaptive && !model.needsSystemWatts)
        await connect(model)
        model.select(profile: CoolingPreset.adaptiveID)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        #expect(model.needsSystemWatts)
    }

    @MainActor @Test func unchangedWishIsNotRewritten() async {
        let (model, _) = await driving(65)
        await ticks(model, 3)
        let notified = Locked(false)
        withObservationTracking { _ = model.wantsLowPower } onChange: { notified.withLock { $0 = true } }
        await ticks(model, 10)
        #expect(!notified.value)
    }

    @MainActor @Test func gameBoostRespondsFast() async {
        let game = Activity(appID: "com.example.game", appName: "Game", gameInFront: true)
        let (model, _, _, fake, _) = makeModel()
        model.prefs.autoMap = ["games": "efficient", "dev": "build", "quiet": "silent", "other": "efficient"]
        fake.current = game
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(72))
        await connect(model)
        model.select(profile: CoolingPreset.adaptiveID)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        #expect(model.resolvedScenarioID == "efficient")
        // Efficient answers with normal gain (2250 RPM at 72 °C); a game uses the fast one.
        await tick(model) { model.adaptiveStage == .game && model.targets == [2788, 2788] }
        #expect(model.targets == [2788, 2788])
    }
}
