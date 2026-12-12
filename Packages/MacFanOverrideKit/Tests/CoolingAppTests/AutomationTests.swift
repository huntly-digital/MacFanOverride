import CoolingApp
import CoolingCore
import Foundation
import Observation
import Testing

struct AutomationTests {
    private let xcodeOpen = Activity(appID: "com.apple.dt.Xcode", running: ["com.apple.dt.Xcode"])

    @MainActor @Test func triggersRunWithoutWindow() async throws {
        let (model, _, _, activity, clock) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        model.ingest(thermals: cpu(60))
        let xcode = try model.save(preset: customPreset(triggers: [.xcode]), editing: nil).preset
        model.select(profile: CoolingPreset.adaptiveID)
        activity.current = Activity(appID: "com.apple.dt.Xcode", running: ["com.apple.dt.Xcode"])
        await clock.advance(by: 10)
        model.tick(visible: false)
        #expect(model.selectedID == xcode.id)
        activity.current = Activity()
        await clock.advance(by: 10)
        model.tick(visible: false)
        #expect(model.selectedID == CoolingPreset.adaptiveID)
    }

    @MainActor @Test func triggerMatchPostsAlertWhenEnabled() async throws {
        let (model, _, notifier, activity, clock) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        model.ingest(thermals: cpu(60))
        let xcode = try model.save(preset: customPreset(triggers: [.xcode]), editing: nil).preset
        model.select(profile: CoolingPreset.adaptiveID)
        model.prefs.alertAutoSwitch = true
        activity.current = Activity(appID: "com.apple.dt.Xcode", running: ["com.apple.dt.Xcode"])
        await clock.advance(by: 10)
        model.tick(visible: false)
        #expect(notifier.posts.count == 1 && notifier.posts[0].body == xcode.displayName)
    }

    @MainActor @Test func triggerMatchingAtLaunchAppliesOnceTheHelperAndReadingsAreThere() async throws {
        let (model, channel, notifier, activity, clock) = makeModel()
        model.ingest(fans: twoFans)
        let xcode = try model.save(preset: customPreset(triggers: [.xcode]), editing: nil).preset
        // As at launch: System Auto, no reply from the helper, no readings.
        model.select(profile: CoolingPreset.system.id)
        model.ingest(fans: .stale)
        model.prefs.alertAutoSwitch = true
        activity.current = xcodeOpen
        model.tick(visible: false)
        #expect(model.selectedID == CoolingPreset.system.id && notifier.posts.isEmpty)

        await waitUntil { model.activeID == CoolingPreset.system.id }
        await clock.advance(by: 10)
        model.tick(visible: false)
        #expect(model.selectedID == CoolingPreset.system.id && notifier.posts.isEmpty)
        #expect(await channel.applied.isEmpty)

        model.ingest(fans: twoFans)
        await clock.advance(by: 10)
        model.tick(visible: false)
        await waitUntil { model.activeID == xcode.id }
        #expect(model.activeID == xcode.id && model.selectedID == xcode.id)
        await clock.advance(by: 10)
        model.tick(visible: false)
        #expect(notifier.posts.map(\.body) == [xcode.displayName])
    }

    @MainActor @Test func manualChoiceWinsOverATriggerThatIsStillWaiting() async throws {
        let (model, _, notifier, activity, clock) = makeModel()
        model.ingest(fans: twoFans)
        let xcode = try model.save(preset: customPreset(triggers: [.xcode]), editing: nil).preset
        model.prefs.alertAutoSwitch = true
        model.select(profile: CoolingPreset.system.id)
        activity.current = xcodeOpen
        model.tick(visible: false) // no helper reply yet, so the trigger waits
        model.select(profile: CoolingPreset.turbo.id)
        await connect(model)
        await clock.advance(by: 10)
        model.tick(visible: false)
        #expect(model.selectedID == CoolingPreset.turbo.id && notifier.posts.isEmpty)

        // The choice holds until the trigger ends; the next match switches again.
        activity.current = Activity()
        await clock.advance(by: 10)
        model.tick(visible: false)
        activity.current = xcodeOpen
        await clock.advance(by: 10)
        model.tick(visible: false)
        #expect(model.selectedID == xcode.id)
    }

    /// Adaptive is chosen, then the trigger has switched `preset` on and the helper has confirmed it.
    @MainActor private func triggered(from preset: CoolingPreset? = nil) async throws
        -> (AppModel, FakeNotifier, FakeActivity, ManualClock, CoolingPreset) {
        let (model, _, notifier, activity, clock) = makeModel()
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(60))
        await connect(model)
        let xcode = try model.save(preset: customPreset(triggers: [.xcode]), editing: nil).preset
        if let preset { _ = try model.save(preset: preset, editing: nil) } else { model.select(profile: CoolingPreset.adaptiveID) }
        model.prefs.alertAutoSwitch = true
        activity.current = xcodeOpen
        model.tick(visible: false)
        await waitUntil { model.activeID == xcode.id }
        #expect(model.activeID == xcode.id)
        return (model, notifier, activity, clock, xcode)
    }

    @MainActor @Test func restoreThatCannotBeAppliedYetHappensLater() async throws {
        let (model, notifier, activity, clock, xcode) = try await triggered()
        model.cooling.disconnect()
        activity.current = Activity()
        await clock.advance(by: 10)
        model.tick(visible: false)
        #expect(model.selectedID == xcode.id)
        await waitUntil { model.activeID == CoolingPreset.system.id }
        await clock.advance(by: 10)
        model.tick(visible: false)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        #expect(model.activeID == CoolingPreset.adaptiveID && model.selectedID == CoolingPreset.adaptiveID)
        #expect(notifier.posts.count == 1)
    }

    @MainActor @Test func triggerRestoresAdaptiveWhenThePreviousPresetWasDeleted() async throws {
        let previous = customPreset(name: "Previous")
        let (model, _, activity, clock, _) = try await triggered(from: previous)
        try model.delete(preset: previous.id)
        activity.current = Activity()
        await clock.advance(by: 10)
        model.tick(visible: false)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        #expect(model.activeID == CoolingPreset.adaptiveID && model.selectedID == CoolingPreset.adaptiveID)
    }

    @MainActor @Test func triggerCheckWaitsTenSeconds() async {
        let (model, _, _, activity, clock) = makeModel()
        model.tick(visible: false)
        await clock.advance(by: 5)
        model.tick(visible: false)
        #expect(activity.activityCalls == 1)
        await clock.advance(by: 5)
        model.tick(visible: false)
        #expect(activity.activityCalls == 2)
    }

    @MainActor @Test func manualScenarioChoiceUnderAutoIsLearned() {
        let (model, _, _, activity, _) = makeModel()
        model.prefs.learnPerApp = true
        model.prefs.scenarioID = Scenario.autoID
        activity.lastApp = FrontApp(id: "com.x", name: "X")
        model.choose(scenario: "silent")
        #expect(model.prefs.appScenarios["com.x"] == "silent")
        #expect(model.prefs.scenarioID == "silent")
        #expect(model.toast == "Auto will use \(model.scenarioName("silent")) for X")
    }

    @MainActor @Test func choosingScenarioEndsBoost() async {
        let (model, _, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        model.select(profile: CoolingPreset.adaptiveID)
        model.toggleBoost()
        model.choose(scenario: "silent")
        #expect(model.selectedID == CoolingPreset.adaptiveID && !model.boost)
    }

    @MainActor @Test func resetLearningClearsStats() {
        let (model, _, _, _, _) = makeModel()
        model.prefs.appScenarios = ["com.x": "silent"]
        model.prefs.appStats = ["com.x": AppStat(name: "X", peak: 50, seconds: 4)]
        let notified = Locked(false)
        withObservationTracking { _ = model.prefs.appStats } onChange: { notified.withLock { $0 = true } }
        model.resetLearning()
        #expect(model.prefs.appScenarios.isEmpty && model.prefs.appStats.isEmpty && notified.value)
    }

    @MainActor @Test func scenarioShapesLiveTargets() async {
        let (model, _, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        model.select(profile: CoolingPreset.adaptiveID)
        model.ingest(thermals: cpu(75))
        model.choose(scenario: "gaming")
        model.tick(visible: true)
        let gaming = model.targets
        model.choose(scenario: "silent")
        model.tick(visible: true)
        #expect(gaming != model.targets)
    }
}
