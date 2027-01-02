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

    @MainActor @Test func boostWaitsUntilTheFansHaveSettled() async {
        let (model, channel, _, _, _) = makeModel(untested: true)
        await channel.endCheck(passed: true)
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(60))
        await connect(model)
        await channel.hold([0: 1500])
        model.select(profile: CoolingPreset.adaptiveID)
        await waitUntil { model.cooling.startingProfileID != nil }
        model.toggleBoost()
        #expect(!model.boost && model.selectedID == CoolingPreset.adaptiveID && model.toast?.isEmpty == false)
    }

    @MainActor @Test func boostConnectsTheHelperFirst() {
        let registered = Locked(0)
        let clock = ManualClock()
        let cooling = CoolingCoordinator(channel: ScriptedChannel(now: { clock.uptime }), controlAvailable: true,
                                         serviceStatus: { .notRegistered }, register: { registered.withLock { $0 += 1 } })
        let defaults = UserDefaults(suiteName: "test-" + UUID().uuidString)!
        let model = AppModel(prefs: AppPreferences(defaults: defaults), store: PresetStore(defaults: defaults), cooling: cooling,
                             notifier: FakeNotifier(), activity: FakeActivity(), clock: clock, loginItem: FakeLoginItem())
        model.ingest(fans: .values([]))
        model.toggleBoost()
        #expect(registered.value == 0 && !model.boost) // no fans, nothing to connect
        model.ingest(fans: twoFans)
        model.toggleBoost()
        #expect(registered.value == 1 && !model.boost && model.selectedID == CoolingPreset.system.id)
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
        let saved = try model.save(preset: customPreset(), editing: nil).preset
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
        let saved = try model.save(preset: customPreset(), editing: nil).preset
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
        let old = try model.save(preset: customPreset(), editing: nil).preset
        model.select(profile: CoolingPreset.system.id)
        let edited = CoolingPreset(id: old.id, name: "Renamed", rules: old.rules, options: old.options)
        let saved = try model.save(preset: edited, editing: old.id).preset
        #expect(model.selectedID == saved.id && model.selected.name == "Renamed")
        #expect(model.presets.filter { !$0.isBuiltIn }.count == 1)
    }

    /// A model whose helper has confirmed a custom preset at 2900 RPM.
    @MainActor private func drivingCustom() async throws -> (AppModel, ScriptedChannel, ManualClock, CoolingPreset) {
        let (model, channel, _, _, clock) = makeModel()
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(60))
        await connect(model)
        let saved = try model.save(preset: customPreset(), editing: nil).preset
        await waitForApply([2900, 2900], on: channel)
        await waitUntil { model.activeID == saved.id }
        #expect(model.activeID == saved.id)
        return (model, channel, clock, saved)
    }

    @MainActor @Test func editingTheRunningPresetAppliesItWithoutLosingControl() async throws {
        let (model, channel, _, old) = try await drivingCustom()
        let edited = CoolingPreset(id: old.id, name: "Faster", rules: [.fixed(rpm: 3900), .fixed(rpm: 3900)])
        let (saved, accepted) = try model.save(preset: edited, editing: old.id)
        #expect(accepted)
        await waitForApply([3900, 3900], on: channel)
        await waitUntil { model.notice.isEmpty }
        #expect(model.activeID == saved.id && model.selectedID == saved.id && model.notice.isEmpty)
        #expect(channel.disconnects == 0)
    }

    @MainActor @Test func editRefusedForTheRunningPresetEndsItsSession() async throws {
        let (model, channel, _, old) = try await drivingCustom()
        model.ingest(thermals: .stale) // a curve has no target without a temperature
        let curve = FanRule.points(sensorID: "cpu.average", points: [CurvePoint(celsius: 40, rpm: 2000), CurvePoint(celsius: 80, rpm: 4000)])
        let saved = try model.save(preset: CoolingPreset(id: old.id, name: "Curve", rules: [curve, curve]), editing: old.id)
        #expect(!saved.accepted)
        #expect(channel.disconnects == 1 && model.activeID == nil && model.selectedID == saved.preset.id)
        await connect(model)
        #expect(!model.notice.isEmpty)
        #expect(await channel.applied == [[2900, 2900]])
    }

    @MainActor @Test func deletingTheRunningPresetHandsTheSessionToAdaptive() async throws {
        let (model, channel, _, old) = try await drivingCustom()
        try model.delete(preset: old.id)
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        #expect(model.activeID == CoolingPreset.adaptiveID && model.selectedID == CoolingPreset.adaptiveID && model.notice.isEmpty)
        #expect(await channel.applied.last == model.targets)
        #expect(channel.disconnects == 0)
    }

    @MainActor @Test func adaptiveRefusedAfterDeletingTheRunningPresetEndsItsSession() async throws {
        let (model, channel, _, old) = try await drivingCustom()
        model.ingest(thermals: .stale)
        try model.delete(preset: old.id)
        #expect(channel.disconnects == 1 && model.activeID == nil && model.selectedID == CoolingPreset.adaptiveID)
        await connect(model)
        #expect(!model.notice.isEmpty)
        #expect(await channel.applied == [[2900, 2900]])
    }

    /// Adaptive is accepted behind a running command, then dropped because the fans are still spinning up.
    @MainActor @Test func deletedPresetStopsDrivingWhenAdaptiveIsDroppedLater() async throws {
        let (model, channel, _, old) = try await drivingCustom()
        await channel.hold([0: 0, 1: 0])
        let edited = CoolingPreset(id: old.id, name: "Faster", rules: [.fixed(rpm: 3900), .fixed(rpm: 3900)])
        _ = try model.save(preset: edited, editing: old.id)
        try model.delete(preset: old.id)
        for _ in 0..<200 where model.activeID != CoolingPreset.system.id {
            model.tick(visible: false)
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        #expect(model.activeID == CoolingPreset.system.id && !model.notice.isEmpty)
    }

    @MainActor @Test(arguments: [false, true]) func boostReturnsToAdaptiveWhenItsPresetIsDeleted(stopped: Bool) async throws {
        let (model, channel, clock, old) = try await drivingCustom()
        model.toggleBoost()
        await waitForApply([5500, 5500], on: channel)
        await waitUntil { model.activeID == CoolingPreset.turbo.id && clock.pendingSleepers == 1 }
        try model.delete(preset: old.id)
        #expect(model.boost && model.activeID == CoolingPreset.turbo.id)
        #expect(model.boostReturnName == "Adaptive")
        if stopped { model.toggleBoost() } else { await clock.advance(by: 5 * 60) }
        await waitUntil { model.activeID == CoolingPreset.adaptiveID }
        #expect(model.activeID == CoolingPreset.adaptiveID && model.selectedID == CoolingPreset.adaptiveID && !model.boost)
        #expect(channel.disconnects == 0)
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

/// Macs outside the tested list, and Macs without fans.
struct OtherMacTests {
    private static let oneFan = FanReadings.values([FanSample(actual: 1500, minimum: 1000, maximum: 5500)])

    @MainActor private static func start() async -> (AppModel, ScriptedChannel) {
        let (model, channel, _, _, _) = makeModel(fans: 1, untested: true)
        model.ingest(fans: oneFan)
        await connect(model)
        #expect(!model.needsHelper && model.notice.isEmpty) // System Auto needs no check
        #expect(!model.select(profile: CoolingPreset.turbo.id))
        return (model, channel)
    }

    @MainActor @Test func profileWaitsForTheCheckAndStartsAfterAPass() async {
        let (model, channel) = await Self.start()
        #expect(model.needsCheck && model.needsHelper && model.setupTitle != nil && !model.notice.isEmpty)
        model.setUp()
        #expect(model.qualifyPrompt?.id == CoolingPreset.turbo.id)
        #expect(await channel.qualifyCalls.isEmpty) // the fans move only after a yes
        model.confirmQualification(true)
        await waitUntil { !model.cooling.needsCheck }
        #expect(await channel.qualifyCalls == [0])
        #expect(model.setupTitle == nil && model.checkResult == nil)
        await channel.endCheck(passed: true)
        model.tick(visible: true)
        await waitUntil { model.checkResult != nil }
        #expect(model.checkResult != nil && model.checkResult?.failure == nil)
        model.dismissCheckResult()
        model.tick(visible: true)
        await waitForApply([5500], on: channel)
        await waitUntil { model.activeID == CoolingPreset.turbo.id }
        #expect(model.activeID == CoolingPreset.turbo.id && !model.needsHelper && model.checkResult == nil)
    }

    @MainActor @Test func failedCheckKeepsControlOffAndCanBeRepeated() async {
        let (model, channel) = await Self.start()
        model.setUp()
        model.confirmQualification(true)
        await waitUntil { !model.cooling.needsCheck }
        await channel.endCheck(passed: false)
        model.tick(visible: true)
        await waitUntil { model.checkResult != nil }
        #expect(model.checkResult?.failure?.isEmpty == false && model.needsCheck)
        model.tick(visible: true)
        #expect(await channel.applied.isEmpty)
        model.setUp()
        #expect(model.qualifyPrompt != nil)
    }

    @MainActor @Test func boostAsksForTheCheckAndStartsOnlyAfterAPass() async {
        let (model, channel) = await Self.start()
        model.select(profile: CoolingPreset.system.id)
        model.toggleBoost()
        #expect(!model.boost && model.boostEnds == nil && model.selectedID == CoolingPreset.system.id)
        #expect(model.qualifyPrompt?.id == CoolingPreset.turbo.id)
        model.confirmQualification(true)
        await waitUntil { !model.cooling.needsCheck }
        model.toggleBoost()
        #expect(!model.boost && model.toast?.isEmpty == false) // the check is running
        await channel.endCheck(passed: true)
        model.tick(visible: true)
        await waitUntil { model.checkResult != nil }
        #expect(await channel.applied.isEmpty)
        model.toggleBoost()
        #expect(model.boost && model.boostEnds != nil)
        await waitForApply([5500], on: channel)
    }

    @MainActor @Test func tuneWaitsForTheCheck() async {
        let (model, _) = await Self.start()
        model.select(profile: CoolingPreset.system.id)
        #expect(!model.needsHelper && model.tuneBlocked)
        model.runTune("efficient")
        #expect(model.tune == nil)
        model.select(profile: CoolingPreset.turbo.id)
        model.setUp()
        model.confirmQualification(true)
        await waitUntil { !model.cooling.needsCheck }
        model.runTune("efficient")
        #expect(model.tuneBlocked && model.tune == nil)
    }

    @MainActor @Test func builtInProfilesMatchASingleFan() {
        let (model, _, _, _, _) = makeModel(fans: 1)
        model.ingest(fans: Self.oneFan)
        #expect(model.presets.filter { !$0.rules.isEmpty }.map(\.rules.count).allSatisfy { $0 == 1 })
        #expect(model.presets.first { $0.id == CoolingPreset.adaptiveID }?.rules.count == 1)
    }

    @MainActor @Test func aMacWithoutFansAsksForNoHelper() {
        let (model, _, _, _, _) = makeModel(fans: 0)
        #expect(!model.fanless) // not read yet
        model.ingest(fans: .values([]))
        model.select(profile: CoolingPreset.turbo.id)
        #expect(model.fanless && !model.needsHelper && model.notice.isEmpty && model.setupTitle == nil)
    }
}
