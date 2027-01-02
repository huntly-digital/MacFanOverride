import CoolingApp
import CoolingCore
import Foundation
import Testing

struct StallAlertTests {
    private let title = "A fan stopped responding"

    @MainActor private struct Rig {
        let model: AppModel
        let channel: ScriptedChannel
        let notifier: FakeNotifier
        let clock: ManualClock

        /// Every 2 s, as in the app: the fan readings arrive, then the cooling logic runs.
        func poll(seconds: Int, rpm: [Int]) async {
            for _ in 0..<seconds / 2 {
                await clock.advance(by: 2)
                model.ingest(fans: .values(rpm.map { FanSample(actual: $0, minimum: 1000, maximum: 5500) }))
                model.tick(visible: true)
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
        }
    }

    /// A connected helper; "custom" saves and selects a 2900 RPM preset.
    @MainActor private func select(_ id: String, holding held: [Int: Int] = [:]) async throws -> Rig {
        let (model, channel, notifier, _, clock) = makeModel()
        model.ingest(fans: twoFans)
        model.ingest(thermals: cpu(60))
        await connect(model)
        await channel.hold(held)
        if id == "custom" { _ = try model.save(preset: customPreset(), editing: nil) } else { model.select(profile: id) }
        return Rig(model: model, channel: channel, notifier: notifier, clock: clock)
    }

    @MainActor private func driving(_ id: String) async throws -> Rig {
        let rig = try await select(id)
        await waitUntil { rig.model.activeID == rig.model.selectedID }
        #expect(rig.model.activeID == rig.model.selectedID && rig.model.selectedID != CoolingPreset.system.id)
        return rig
    }

    @MainActor @Test(arguments: ["custom", CoolingPreset.adaptiveID, CoolingPreset.turbo.id])
    func stalledFanAlertsOnce(profile: String) async throws {
        let rig = try await driving(profile)
        await rig.poll(seconds: 10, rpm: [2900, 2900])
        await rig.channel.hold([1: 0])
        await rig.poll(seconds: 24, rpm: [2900, 0])
        #expect(rig.notifier.posts.isEmpty)
        await rig.poll(seconds: 60, rpm: [2900, 0])
        #expect(rig.notifier.posts.map(\.title) == [title])
        #expect(rig.notifier.posts.first?.body.hasPrefix("F1 0 → ") == true)
    }

    @MainActor @Test func fanStuckBelowItsTargetAlertsWithTheNumbers() async throws {
        let rig = try await driving("custom")
        await rig.channel.hold([0: 1200])
        await rig.poll(seconds: 60, rpm: [1200, 2900])
        #expect(rig.notifier.posts.map(\.title) == [title])
        #expect(rig.notifier.posts.first?.body == "F0 1200 → 2900 RPM. Control is returning to macOS.")
    }

    /// Turbo reuses the live session, so a fan that followed the old profile is known to work.
    @MainActor @Test func stallWhileSwitchingProfilesAlerts() async throws {
        let rig = try await driving("custom")
        await rig.channel.hold([1: 0])
        rig.model.select(profile: CoolingPreset.turbo.id)
        await rig.poll(seconds: 60, rpm: [5500, 0])
        #expect(rig.notifier.posts.map(\.body) == ["F1 0 → 5500 RPM. Control is returning to macOS."])
    }

    /// Under load the CPU can overheat before the 30 s are up.
    @MainActor @Test(arguments: [true, false]) func overheatingAlertsOnlyForAStoppedFan(stopped: Bool) async throws {
        let rig = try await driving("custom")
        if stopped { await rig.channel.hold([1: 0]) }
        await rig.poll(seconds: 10, rpm: [2900, stopped ? 0 : 2900])
        await rig.channel.overheat()
        await rig.poll(seconds: 20, rpm: [2900, stopped ? 0 : 2900])
        #expect(rig.model.activeID != rig.model.selectedID)
        #expect(rig.notifier.posts.map(\.title) == (stopped ? [title] : []))
    }

    /// A one-off sensor glitch in the helper must not leave the chosen profile off for good.
    @MainActor @Test func profileReturnsAfterHelperSensorGlitch() async throws {
        let rig = try await driving(CoolingPreset.adaptiveID)
        await rig.channel.glitchSensors()
        await rig.poll(seconds: 20, rpm: [1500, 1500])
        #expect(rig.model.activeID != rig.model.selectedID)
        await rig.poll(seconds: 30, rpm: [1500, 1500])
        #expect(rig.model.activeID == rig.model.selectedID)
    }

    /// Under a long load the retry is refused too. It goes on quietly: each refusal would open the window over the person's work.
    @MainActor @Test func profileReturnsOnceTheHeatPasses() async throws {
        let rig = try await driving(CoolingPreset.adaptiveID)
        var windows = 0
        rig.model.cooling.onActivationFailure = { windows += 1 }
        await rig.channel.overheat()
        await rig.poll(seconds: 100, rpm: [1500, 1500])
        #expect(rig.model.activeID != rig.model.selectedID)
        #expect(await rig.channel.applied.count >= 3)
        await rig.channel.overheat(false)
        await rig.poll(seconds: 40, rpm: [1500, 1500])
        #expect(rig.model.activeID == rig.model.selectedID)
        #expect(windows == 0)
    }

    /// The dashboard says when the profile is tried again; choosing macOS calls that off.
    @MainActor @Test func plannedRetryIsShownUntilMacOSIsChosen() async throws {
        let rig = try await driving(CoolingPreset.adaptiveID)
        #expect(rig.model.retryIn == nil)
        await rig.channel.overheat()
        await rig.poll(seconds: 4, rpm: [1500, 1500])
        let first = try #require(rig.model.retryIn)
        await rig.poll(seconds: 10, rpm: [1500, 1500])
        #expect(first <= 30 && rig.model.retryIn == first - 10)
        rig.model.select(profile: CoolingPreset.system.id)
        #expect(rig.model.retryIn == nil)
        let applied = await rig.channel.applied.count
        await rig.poll(seconds: 60, rpm: [1500, 1500])
        #expect(await rig.channel.applied.count == applied)
    }

    /// A choice the person makes on a hot Mac still opens the window with the reason.
    @MainActor @Test func refusedChoiceOpensTheWindow() async throws {
        let rig = try await select(CoolingPreset.system.id)
        var windows = 0
        rig.model.cooling.onActivationFailure = { windows += 1 }
        await rig.channel.overheat()
        rig.model.select(profile: CoolingPreset.adaptiveID)
        await rig.poll(seconds: 10, rpm: [1500, 1500])
        #expect(windows == 1)
    }

    /// A helper too busy to answer in time, once or again when the profile is retried, must not leave it off for good.
    @MainActor @Test(arguments: [1, 2]) func profileReturnsAfterUnansweredRequests(count: Int) async throws {
        let rig = try await driving(CoolingPreset.adaptiveID)
        await rig.channel.dropReplies(count)
        await rig.poll(seconds: 20, rpm: [1500, 1500])
        #expect(rig.model.activeID != rig.model.selectedID)
        await rig.poll(seconds: 30 * count + 10, rpm: [1500, 1500])
        #expect(rig.model.activeID == rig.model.selectedID)
    }

    @MainActor @Test func turnedOffAlertStaysSilent() async throws {
        let rig = try await driving("custom")
        rig.model.prefs.alertFanFailure = false
        await rig.channel.hold([1: 0])
        await rig.poll(seconds: 60, rpm: [2900, 0])
        #expect(rig.model.activeID != rig.model.selectedID)
        #expect(rig.notifier.posts.isEmpty)
    }

    @MainActor @Test func normalSpinUpStaysSilent() async throws {
        let rig = try await select("custom", holding: [0: 0, 1: 0])
        await rig.poll(seconds: 20, rpm: [0, 0])
        #expect(rig.model.cooling.startingProfileID == rig.model.selectedID)
        await rig.channel.hold([:])
        await rig.poll(seconds: 40, rpm: [2900, 2900])
        #expect(rig.model.activeID == rig.model.selectedID)
        #expect(rig.notifier.posts.isEmpty)
    }

    /// Without a confirmed session nothing has stopped: the window already explains the refusal.
    @MainActor @Test func spinUpThatNeverFinishesStaysSilent() async throws {
        let rig = try await select("custom", holding: [0: 0, 1: 0])
        await rig.poll(seconds: 60, rpm: [0, 0])
        #expect(rig.model.notice.contains("30 seconds"))
        #expect(rig.notifier.posts.isEmpty)
    }

    @MainActor @Test func sleepAndWakeStaySilent() async throws {
        let rig = try await driving("custom")
        // macOS parks the fans for sleep, and they spin up again after the wake.
        await rig.channel.hold([0: 0, 1: 0])
        await rig.poll(seconds: 4, rpm: [0, 0])
        rig.model.willSleep()
        await rig.clock.advance(by: 600)
        rig.model.didWake()
        await rig.poll(seconds: 20, rpm: [0, 0])
        #expect(rig.model.cooling.startingProfileID == rig.model.selectedID)
        await rig.channel.hold([:])
        await rig.poll(seconds: 40, rpm: [2900, 2900])
        #expect(rig.model.activeID == rig.model.selectedID)
        #expect(rig.notifier.posts.isEmpty)
    }
}
