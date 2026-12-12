import CoolingApp
import CoolingCore
import Foundation
import Observation
import Testing

struct ProfileTests {
    @MainActor @Test func boostRunsTurboAndReturnsAfterFiveMinutes() async {
        let (model, _, _, _, clock) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        model.select(profile: CoolingPreset.adaptiveID)
        model.toggleBoost()
        #expect(model.selectedID == CoolingPreset.turbo.id && model.boost)
        #expect(model.boostEnds == clock.now.addingTimeInterval(5 * 60))
        #expect(model.boostReturnName == model.presets.first { $0.id == CoolingPreset.adaptiveID }?.displayName)
        await waitUntil { clock.pendingSleepers > 0 }
        await clock.advance(by: 5 * 60 - 1)
        #expect(model.boost)
        await clock.advance(by: 1)
        await waitUntil { model.selectedID == CoolingPreset.adaptiveID }
        #expect(model.selectedID == CoolingPreset.adaptiveID)
        #expect(!model.boost && model.boostReturnName == nil && model.boostEnds == nil)
    }

    @MainActor @Test func stoppingBoostReturnsAtOnce() async {
        let (model, _, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        model.select(profile: CoolingPreset.adaptiveID)
        model.toggleBoost()
        model.toggleBoost()
        #expect(model.selectedID == CoolingPreset.adaptiveID && !model.boost)
    }

    @MainActor @Test func choosingAProfileEndsBoostForGood() async {
        let (model, _, _, _, clock) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        model.select(profile: CoolingPreset.adaptiveID)
        model.toggleBoost()
        await waitUntil { clock.pendingSleepers > 0 }
        model.select(profile: CoolingPreset.system.id)
        #expect(!model.boost)
        await clock.advance(by: 5 * 60)
        #expect(model.selectedID == CoolingPreset.system.id)
    }

    @MainActor @Test func selectingUnknownProfileIsIgnored() {
        let (model, _, _, _, _) = makeModel()
        #expect(model.select(profile: "nope") == false && model.selectedID == CoolingPreset.system.id)
    }

    @MainActor @Test func openingAProfileShowsTheDashboard() {
        let (model, _, _, _, _) = makeModel()
        model.screen = .settings
        model.open(profile: CoolingPreset.turbo.id)
        #expect(model.screen == .dashboard && model.selectedID == CoolingPreset.turbo.id)
    }

    @MainActor @Test func selectedProfileReachesTheHelperAndTheViews() async {
        let (model, channel, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        #expect(model.select(profile: CoolingPreset.turbo.id))
        #expect(model.targets == [5500, 5500])
        let notified = Locked(false)
        withObservationTracking { _ = model.activeID } onChange: { notified.withLock { $0 = true } }
        await waitUntil { model.activeID == CoolingPreset.turbo.id }
        #expect(model.activeID == CoolingPreset.turbo.id && notified.value)
        #expect(model.notice.isEmpty && model.setupTitle == nil && !model.needsHelper)
        #expect(await channel.applied == [[5500, 5500]])
    }

    @MainActor @Test func tickRereadsCoolingStateThatAgesSilently() async {
        let (model, _, _, _, clock) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        model.select(profile: CoolingPreset.turbo.id)
        await waitUntil { model.activeID == CoolingPreset.turbo.id }
        await clock.advance(by: 10)
        #expect(model.activeID == nil)
        let notified = Locked(false)
        withObservationTracking { _ = model.activeID } onChange: { notified.withLock { $0 = true } }
        model.tick(visible: false)
        #expect(notified.value)
    }

    @MainActor @Test func deletingSelectedPresetFallsBackToAdaptive() async throws {
        let (model, _, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        let saved = try model.save(preset: customPreset(), editing: nil)
        #expect(model.selectedID == saved.id && model.presets.contains { $0.id == saved.id })
        try model.delete(preset: saved.id)
        #expect(model.selectedID == CoolingPreset.adaptiveID)
        #expect(!model.presets.contains { $0.id == saved.id })
        #expect(throws: PresetError.self) { try model.delete(preset: saved.id) }
    }

    @MainActor @Test func deletingAnotherPresetKeepsTheSelectionAndRefreshesTheList() async throws {
        let (model, _, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        let saved = try model.save(preset: customPreset(), editing: nil)
        model.select(profile: CoolingPreset.turbo.id)
        let notified = Locked(false)
        withObservationTracking { _ = model.presets } onChange: { notified.withLock { $0 = true } }
        try model.delete(preset: saved.id)
        #expect(model.selectedID == CoolingPreset.turbo.id && notified.value)
    }

    @MainActor @Test func savingAnEditedPresetSelectsIt() async throws {
        let (model, _, _, _, _) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        let old = try model.save(preset: customPreset(), editing: nil)
        model.select(profile: CoolingPreset.system.id)
        let edited = CoolingPreset(id: old.id, name: "Renamed", rules: old.rules, options: old.options)
        let saved = try model.save(preset: edited, editing: old.id)
        #expect(model.selectedID == saved.id && model.selected.name == "Renamed")
        #expect(model.presets.filter { !$0.isBuiltIn }.count == 1)
    }

    @MainActor @Test func helperRefusalLeavesFansWithMacOS() async {
        let (model, channel, _, _, _) = makeModel()
        await channel.rejectApplies()
        model.ingest(fans: twoFans)
        await connect(model)
        model.select(profile: CoolingPreset.turbo.id)
        await waitUntil { model.notice.contains("rejected the requested fan speed") }
        #expect(model.notice.contains("rejected the requested fan speed"))
        #expect(model.activeID == nil)
        #expect(await channel.applied.count == 1)
    }

    @MainActor @Test func setUpAsksBeforeQualifying() async {
        let (model, channel, _, _, _) = makeModel(qualified: [])
        model.ingest(fans: twoFans)
        model.cooling.refreshStatus()
        await waitUntil { model.cooling.needsQualification }
        #expect(!model.select(profile: CoolingPreset.turbo.id))
        model.setUp()
        #expect(model.qualifyPrompt == model.selected)
        model.confirmQualification(false)
        #expect(model.qualifyPrompt == nil)
        try? await Task.sleep(nanoseconds: 50_000_000) // a wrongly sent check would arrive by now
        #expect(await channel.qualifyCalls.isEmpty)

        model.setUp()
        model.confirmQualification(true)
        #expect(model.qualifyPrompt == nil)
        for _ in 0..<200 where await channel.qualifyCalls.isEmpty { try? await Task.sleep(nanoseconds: 5_000_000) }
        #expect(await channel.qualifyCalls.first == 0)
    }
}
