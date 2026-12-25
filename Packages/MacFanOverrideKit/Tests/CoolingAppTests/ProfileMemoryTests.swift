import CoolingApp
import CoolingCore
import Foundation
import Testing

/// Two models over the same defaults stand for the app before and after a restart.
@MainActor struct ProfileMemoryTests {
    private let defaults = UserDefaults(suiteName: "test-" + UUID().uuidString)!
    private let xcodeOpen = Activity(appID: "com.apple.dt.Xcode", running: ["com.apple.dt.Xcode"])

    /// The app with the helper and the sensors ready.
    private func ready() async -> (AppModel, FakeActivity, ManualClock) {
        let (model, _, _, activity, clock) = makeModel(defaults: defaults)
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(60))
        await connect(model)
        return (model, activity, clock)
    }

    private func profileAfterRestart() async -> String {
        let (model, _, _) = await ready()
        model.tick(visible: false)
        return model.selectedID
    }

    @Test func chosenProfileReturnsOnceTheHelperAndReadingsAreThere() async {
        await ready().0.select(profile: CoolingPreset.adaptiveID)

        let (model, channel, _, _, _) = makeModel(defaults: defaults)
        model.tick(visible: false)
        await connect(model)
        model.tick(visible: false)
        #expect(model.selectedID == CoolingPreset.system.id)
        #expect(await channel.applied.isEmpty)

        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(60))
        model.tick(visible: false)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        #expect(model.activeID == CoolingPreset.adaptiveID && model.selectedID == CoolingPreset.adaptiveID)
    }

    @Test func systemAutoStaysSystemAuto() async {
        let (model, _, _) = await ready()
        model.select(profile: CoolingPreset.adaptiveID)
        model.select(profile: CoolingPreset.system.id)
        #expect(await profileAfterRestart() == CoolingPreset.system.id)
    }

    @Test func choiceMadeBeforeTheReturnWins() async {
        await ready().0.select(profile: CoolingPreset.adaptiveID)
        let (model, _, _) = await ready()
        model.select(profile: CoolingPreset.system.id)
        model.tick(visible: false)
        #expect(model.selectedID == CoolingPreset.system.id)
        #expect(await profileAfterRestart() == CoolingPreset.system.id)
    }

    @Test func boostIsNotRemembered() async {
        let (model, _, _) = await ready()
        model.select(profile: CoolingPreset.adaptiveID)
        model.toggleBoost()
        #expect(model.selectedID == CoolingPreset.turbo.id)
        #expect(await profileAfterRestart() == CoolingPreset.adaptiveID)
    }

    @Test func boostStartedBeforeTheReturnHandsBackToTheRememberedProfile() async {
        await ready().0.select(profile: CoolingPreset.adaptiveID)
        let (model, _, _) = await ready()
        model.toggleBoost()
        model.toggleBoost()
        #expect(model.selectedID == CoolingPreset.adaptiveID)
    }

    @Test func triggeredPresetIsNotRememberedEvenAfterABoost() async throws {
        let (model, activity, clock) = await ready()
        let xcode = try model.save(preset: customPreset(triggers: [.xcode]), editing: nil).preset
        model.select(profile: CoolingPreset.adaptiveID)
        activity.current = xcodeOpen
        await clock.advance(by: 10)
        model.tick(visible: false)
        #expect(model.selectedID == xcode.id)
        model.toggleBoost()
        model.toggleBoost()
        #expect(model.selectedID == xcode.id)
        #expect(await profileAfterRestart() == CoolingPreset.adaptiveID)
    }

    @Test func triggerMatchingAtLaunchHandsBackToTheRememberedProfile() async throws {
        let (first, _, _) = await ready()
        let xcode = try first.save(preset: customPreset(triggers: [.xcode]), editing: nil).preset
        first.select(profile: CoolingPreset.adaptiveID)

        let (model, activity, clock) = await ready()
        activity.current = xcodeOpen
        model.tick(visible: false)
        #expect(model.selectedID == xcode.id)
        activity.current = Activity()
        await clock.advance(by: 10)
        model.tick(visible: false)
        #expect(model.selectedID == CoolingPreset.adaptiveID)
    }

    @Test func deletedPresetIsReplacedByAdaptive() async throws {
        let (model, _, _) = await ready()
        let custom = try model.save(preset: customPreset(), editing: nil).preset
        model.toggleBoost()
        try model.delete(preset: custom.id)
        #expect(await profileAfterRestart() == CoolingPreset.adaptiveID)
    }

    @Test func presetDeletedBeforeTheReturnIsReplacedByAdaptive() async throws {
        let custom = try await ready().0.save(preset: customPreset(), editing: nil).preset
        let (model, _, _) = await ready()
        try model.delete(preset: custom.id)
        model.toggleBoost()
        model.toggleBoost()
        #expect(model.selectedID == CoolingPreset.adaptiveID && !model.boost)
    }

    @Test func unknownRememberedPresetLeavesSystemAuto() async {
        defaults.set("gone", forKey: "chosenProfile")
        let (model, _, _) = await ready()
        model.toggleBoost()
        model.toggleBoost()
        #expect(model.selectedID == CoolingPreset.system.id && !model.boost)
    }
}
