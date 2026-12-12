import CoolingApp
import CoolingContract
import CoolingCore
import Foundation
import Testing

struct TuneTests {
    /// Advances one simulated second at a time, ticking the model, until the tune ends or `seconds` pass.
    @MainActor private func run(_ model: AppModel, _ clock: ManualClock, seconds: Int, each: (Int) -> Void = { _ in }) async {
        for second in 0..<seconds {
            await waitUntil { clock.pendingSleepers > 0 || model.tune == nil }
            if model.tune == nil { return }
            each(second)
            await clock.advance(by: 1)
            model.tick(visible: false)
        }
    }

    @MainActor private func started(_ id: String = "efficient") async -> (AppModel, ScriptedChannel, FakeNotifier, ManualClock) {
        let (model, channel, notifier, _, clock) = makeModel()
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(60))
        model.tick(visible: false)
        await waitUntil { !model.cooling.needsSetup }
        model.runTune(id)
        return (model, channel, notifier, clock)
    }

    @MainActor @Test func tuneStoresOnePointPerStep() async {
        let (model, channel, _, clock) = await started()
        #expect(model.tune != nil)
        await run(model, clock, seconds: TuneRun.steps * Int(TuneRun.secondsPerStep) + 5)
        await waitUntil { model.tune == nil }
        #expect(model.scenario("efficient")?.tune.count == TuneRun.steps)
        let first = TuneRun.speeds(model.limits).first
        #expect(await channel.applied.contains { $0.allSatisfy { $0 == first } })
    }

    @MainActor @Test func tuneAbortsAtNinetyTwoDegrees() async {
        let (model, _, _, clock) = await started()
        await run(model, clock, seconds: 3) { second in if second == 1 { model.ingest(thermals: cpu(92)) } }
        await waitUntil { model.tune == nil }
        #expect(model.tune == nil)
        #expect(model.toast == "Tune stopped: CPU at 92°")
        #expect(model.scenario("efficient")?.tune.isEmpty == true)
    }

    @MainActor @Test func choosingAnotherProfileStopsTheTune() async {
        let (model, _, _, _) = await started()
        #expect(model.tune != nil)
        model.select(profile: CoolingPreset.system.id)
        #expect(model.tune == nil)
    }

    /// Runs the tune until it is well into a later step (progress past one half).
    @MainActor private func intoLaterStep(_ model: AppModel, _ clock: ManualClock) async {
        for _ in 0..<(TuneRun.steps * Int(TuneRun.secondsPerStep)) where (model.tune?.progress ?? 0) <= 0.5 {
            await run(model, clock, seconds: 1)
        }
    }

    @MainActor @Test func cancelledTuneStoresNothingAndStopsPinningSpeed() async {
        let (model, channel, _, clock) = await started()
        await intoLaterStep(model, clock)
        let pinned = TuneRun.speeds(model.limits)[3]
        #expect(pinned != TuneRun.speeds(model.limits).first)
        // The fans really were held at the pinned step speed.
        for _ in 0..<200 where await channel.applied.last?.allSatisfy({ $0 == pinned }) != true {
            model.tick(visible: false)
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        #expect(await channel.applied.last?.allSatisfy { $0 == pinned } == true)

        model.cancelTune()
        #expect(model.tune == nil)
        let before = await channel.applied.count
        for _ in 0..<200 where await channel.applied.count == before {
            model.tick(visible: false)
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        let after = await channel.applied
        #expect(after.count > before)
        #expect(after.last?.allSatisfy { $0 == pinned } == false)
        await clock.advance(by: 30)
        #expect(model.scenario("efficient")?.tune.isEmpty == true)
    }

    @MainActor @Test func secondTuneIgnoresTheCancelledOnesWakeUp() async {
        let (model, _, _, clock) = await started()
        await intoLaterStep(model, clock)
        #expect((model.tune?.progress ?? 0) > 0.5)
        model.cancelTune()
        model.runTune("efficient")
        // Let the cancelled run's sleeper wake up; a stale one would write its old progress here.
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(model.tune?.progress == 0)
        await run(model, clock, seconds: 1)
        #expect(model.tune != nil)
        #expect((model.tune?.progress ?? 1) < 0.02)
    }

    @MainActor @Test func tuneDoesNotStartTwice() async {
        let (model, _, _, clock) = await started()
        await run(model, clock, seconds: 2)
        let progress = model.tune?.progress
        model.runTune("efficient")
        #expect(model.tune?.progress == progress)
    }
}
