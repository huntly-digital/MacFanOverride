import CoolingApp
import CoolingCore
import Foundation
import Testing

struct SafetyTests {
    private let turbo = CoolingPreset.turbo.id
    private let adaptive = CoolingPreset.adaptiveID

    /// A model whose helper has confirmed `id`.
    @MainActor private func driving(_ id: String) async -> (AppModel, ScriptedChannel, FakeActivity, ManualClock) {
        let (model, channel, _, activity, clock) = makeModel()
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(60))
        await connect(model)
        model.select(profile: id)
        await waitUntil { model.activeID == id }
        #expect(model.activeID == id)
        return (model, channel, activity, clock)
    }

    /// Sleep drops the helper's reply, so after wake the app first has to hear from it again.
    @MainActor private func wake(_ model: AppModel) async {
        model.didWake()
        await connect(model)
    }

    /// Waits until the wake resume is counting down.
    @MainActor private func resumeScheduled(_ clock: ManualClock, sleepers: Int = 1) async {
        await waitUntil { clock.pendingSleepers == sleepers }
        #expect(clock.pendingSleepers == sleepers)
    }

    /// Ends the 5 s wait and gives an unwanted apply time to reach the channel.
    @MainActor private func finishResume(_ clock: ManualClock) async {
        await clock.advance(by: 5)
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

    @MainActor @Test func sleepReleasesAndStopsTune() async {
        let (model, channel, _, clock) = await driving(adaptive)
        model.runTune("efficient")
        await waitUntil { clock.pendingSleepers == 1 }
        #expect(model.tune != nil && clock.pendingSleepers == 1)
        let before = channel.disconnects
        model.willSleep()
        #expect(model.asleep)
        #expect(channel.disconnects == before + 1)
        #expect(model.cooling.activeProfileID == nil)
        #expect(model.tune == nil)
        #expect(clock.pendingSleepers == 0)
        #expect(model.selectedID == adaptive)
    }

    @MainActor @Test func wakeResumesChosenProfile() async {
        let (model, channel, _, clock) = await driving(adaptive)
        model.willSleep()
        let before = await channel.applied.count
        await wake(model)
        #expect(!model.asleep)
        await resumeScheduled(clock)
        await clock.advance(by: 4)
        #expect(clock.pendingSleepers == 1 && model.activeID == CoolingPreset.system.id)
        await clock.advance(by: 1)
        await waitUntil { model.activeID == adaptive }
        #expect(model.activeID == adaptive)
        #expect(await channel.applied.count == before + 1)
    }

    @MainActor @Test func wakeDoesNotResumeSystem() async {
        let (model, channel, _, _, clock) = makeModel()
        model.ingest(fans: twoFans)
        model.willSleep()
        model.didWake()
        // Queued behind the wake task, so once this one sleeps the wake task has had its turn.
        let marker = Task { try await clock.sleep(seconds: 5) }
        await resumeScheduled(clock)
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(clock.pendingSleepers == 1)
        await finishResume(clock)
        #expect(await marker.result.isSuccess)
        #expect(model.selectedID == CoolingPreset.system.id)
        #expect(await channel.applied.isEmpty)
    }

    @MainActor @Test func wakeKeepsAProfileChosenMeanwhile() async {
        let (model, channel, _, clock) = await driving(adaptive)
        model.willSleep()
        await wake(model)
        await resumeScheduled(clock)
        model.select(profile: turbo)
        await waitUntil { model.activeID == turbo }
        let before = await channel.applied
        #expect(before.last == [5500, 5500])
        await finishResume(clock)
        #expect(clock.pendingSleepers == 0)
        #expect(model.selectedID == turbo && model.activeID == turbo)
        #expect(await channel.applied == before)
    }

    /// A choice made right after wake is refused until the helper answers; the resume applies it, not the old one.
    @MainActor @Test func wakeResumesAProfileChosenBeforeTheFirstReply() async {
        let (model, channel, _, clock) = await driving(adaptive)
        model.willSleep()
        let before = await channel.applied
        model.didWake()
        #expect(!model.select(profile: turbo))
        await connect(model)
        await resumeScheduled(clock)
        await finishResume(clock)
        await waitUntil { model.activeID == turbo }
        #expect(clock.pendingSleepers == 0)
        #expect(model.selectedID == turbo && model.activeID == turbo)
        #expect(await channel.applied == before + [[5500, 5500]])
    }

    @MainActor @Test func wakeResumesTheProfileATriggerPickedAndStillHandsItBack() async throws {
        let (model, _, activity, clock) = await driving(adaptive)
        let xcode = try model.save(preset: customPreset(triggers: [.xcode]), editing: nil).preset
        model.select(profile: adaptive)
        activity.current = Activity(appID: "com.apple.dt.Xcode", running: ["com.apple.dt.Xcode"])
        model.tick(visible: false)
        await waitUntil { model.activeID == xcode.id }
        #expect(model.activeID == xcode.id)
        model.willSleep()
        await wake(model)
        await resumeScheduled(clock)
        await clock.advance(by: 5)
        await waitUntil { model.activeID == xcode.id }
        #expect(model.activeID == xcode.id)
        // The resume was not a manual choice, so the trigger still returns to Adaptive.
        activity.current = Activity()
        await clock.advance(by: 5)
        model.tick(visible: false)
        #expect(model.selectedID == adaptive)
    }

    @MainActor @Test func sleepingAgainCancelsThePendingResume() async {
        let (model, channel, _, clock) = await driving(adaptive)
        model.willSleep()
        await wake(model)
        await resumeScheduled(clock)
        let before = await channel.applied
        model.willSleep()
        #expect(clock.pendingSleepers == 0)
        await finishResume(clock)
        #expect(model.asleep && model.activeID == nil)
        #expect(await channel.applied == before)
    }

    @MainActor @Test func quickSleepAndWakeRestartsTheFiveSeconds() async {
        let (model, channel, _, clock) = await driving(adaptive)
        model.willSleep()
        await wake(model)
        await resumeScheduled(clock)
        await clock.advance(by: 4)
        let before = await channel.applied
        model.willSleep()
        await wake(model)
        await resumeScheduled(clock)
        await clock.advance(by: 4)
        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(clock.pendingSleepers == 1 && model.activeID == CoolingPreset.system.id)
        #expect(await channel.applied == before)
        await clock.advance(by: 1)
        await waitUntil { model.activeID == adaptive }
        #expect(model.activeID == adaptive)
    }

    @MainActor @Test func boostOutlivesSleepAndResumes() async {
        let (model, _, _, clock) = await driving(adaptive)
        model.toggleBoost()
        await waitUntil { model.activeID == turbo && clock.pendingSleepers == 1 }
        model.willSleep()
        #expect(model.boost && model.activeID == nil)
        await wake(model)
        await resumeScheduled(clock, sleepers: 2)
        await clock.advance(by: 5)
        await waitUntil { model.activeID == turbo }
        #expect(model.activeID == turbo && model.boost && clock.pendingSleepers == 1)
    }

    @MainActor @Test func quitDisconnects() async throws {
        let (model, channel, _, _) = await driving(adaptive)
        let custom = try model.save(preset: customPreset(), editing: nil).preset
        await waitUntil { model.activeID == custom.id }
        #expect(model.activeID == custom.id && channel.disconnects == 0)
        model.willTerminate()
        #expect(channel.disconnects == 1 && model.activeID == nil)
    }
}

private extension Result {
    var isSuccess: Bool { if case .success = self { true } else { false } }
}
