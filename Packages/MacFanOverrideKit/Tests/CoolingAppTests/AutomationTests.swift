import CoolingApp
import CoolingCore
import Foundation
import Testing

struct AutomationTests {
    @MainActor @Test func triggersRunWithoutWindow() async throws {
        let (model, _, _, activity, clock) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        model.ingest(thermals: cpu(60))
        let xcode = try model.save(preset: customPreset(triggers: [.xcode]), editing: nil)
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
        let xcode = try model.save(preset: customPreset(triggers: [.xcode]), editing: nil)
        model.select(profile: CoolingPreset.adaptiveID)
        model.setPref(\.alertAutoSwitch, true)
        activity.current = Activity(appID: "com.apple.dt.Xcode", running: ["com.apple.dt.Xcode"])
        await clock.advance(by: 10)
        model.tick(visible: false)
        #expect(notifier.posts.count == 1 && notifier.posts[0].body == xcode.displayName)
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
        model.setPref(\.learnPerApp, true)
        model.setPref(\.scenarioID, Scenario.autoID)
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
        model.setPref(\.appScenarios, ["com.x": "silent"])
        model.setPref(\.appStats, ["com.x": AppStat(name: "X", peak: 50, seconds: 4)])
        let before = model.revision
        model.resetLearning()
        #expect(model.prefs.appScenarios.isEmpty && model.prefs.appStats.isEmpty && model.revision > before)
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
