import CoolingApp
import CoolingCore
import Foundation
import Testing

struct AlertTests {
    private struct Boom: LocalizedError { var errorDescription: String? { "boom" } }

    @MainActor @Test func hotAlertFiresOnceAndRearmsFiveDegreesBelow() async {
        let (model, _, notifier, _, clock) = makeModel()
        model.prefs.warnAbove = 90
        for c in [91.0, 95, 86, 91] { model.ingest(thermals: cpu(c)); await clock.advance(by: 4) }
        // 86 is not below warnAbove - 5, so the alert stays armed-off and the last 91 is silent.
        #expect(notifier.posts.map(\.title) == ["High temperature"])
        for c in [84.0, 91] { model.ingest(thermals: cpu(c)); await clock.advance(by: 4) }
        #expect(notifier.posts.map(\.title) == ["High temperature", "High temperature"])
    }

    @MainActor @Test func silentDrivenFanAlertsAfterThreePolls() async throws {
        let (model, _, notifier, _, _) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        let preset = try model.save(preset: customPreset(), editing: nil).preset
        model.select(profile: preset.id)
        await waitUntil { model.cooling.activeProfileID == preset.id }
        model.tick(visible: false)
        for i in 0..<3 {
            model.ingest(fans: .values([FanSample(actual: 0, minimum: 1000, maximum: 5500 + i),
                                        FanSample(actual: 1500, minimum: 1000, maximum: 5500)]))
        }
        #expect(notifier.posts.map(\.title) == ["A fan stopped responding"])
    }

    @MainActor @Test func repeatedFanReadingDoesNotAdvanceTheWatchdog() async throws {
        let (model, _, notifier, _, _) = makeModel()
        model.ingest(fans: twoFans)
        await connect(model)
        let preset = try model.save(preset: customPreset(), editing: nil).preset
        model.select(profile: preset.id)
        await waitUntil { model.cooling.activeProfileID == preset.id }
        model.tick(visible: false)
        let silent = FanReadings.values([FanSample(actual: 0, minimum: 1000, maximum: 5500), FanSample(actual: 1500, minimum: 1000, maximum: 5500)])
        for _ in 0..<5 { model.ingest(fans: silent) }
        #expect(notifier.posts.isEmpty)
    }

    @MainActor @Test func launchAtLoginFailureShowsToastAndRereads() {
        let item = FakeLoginItem()
        let (model, _, _, _, _) = makeModel(loginItem: item)
        item.failNext = Boom()
        model.setLaunchAtLogin(true)
        #expect(model.toast == "boom" && !model.launchAtLogin)
        model.setLaunchAtLogin(true)
        #expect(model.launchAtLogin && item.isEnabled)
        item.isEnabled = false
        model.refreshLaunchAtLogin()
        #expect(!model.launchAtLogin)
    }

    @MainActor @Test func changingWarnThresholdRearmsTheAlert() async {
        let (model, _, notifier, _, clock) = makeModel()
        model.prefs.warnAbove = 90
        model.ingest(thermals: cpu(91))
        await clock.advance(by: 4)
        model.ingest(thermals: cpu(91))
        #expect(notifier.posts.count == 1)
        model.prefs.warnAbove = 85
        await clock.advance(by: 4)
        model.ingest(thermals: cpu(91))
        #expect(notifier.posts.count == 2)
    }

    @MainActor @Test func warnThresholdChangeAsksForPermission() async {
        let (model, _, notifier, _, _) = makeModel()
        notifier.blocked = true
        #expect(!model.notificationsBlocked)
        model.prefs.warnAbove = 80
        await waitUntil { model.notificationsBlocked }
        #expect(model.notificationsBlocked)
        notifier.blocked = false
        model.refreshNotificationPermission(ask: false)
        await waitUntil { !model.notificationsBlocked }
        #expect(!model.notificationsBlocked)
    }

    @MainActor @Test func cpuSamplesFeedHistoryAndTrend() async {
        let (model, _, _, _, clock) = makeModel()
        for c in [50.0, 52, 54, 56] { model.ingest(thermals: cpu(c)); await clock.advance(by: 4) }
        #expect(model.history == [50, 52, 54, 56])
        #expect(model.trend == 30) // 2° per 4 s
    }

    @MainActor @Test func historyKeepsTheLastThirtySamples() async {
        let (model, _, _, _, clock) = makeModel()
        for i in 0..<40 { model.ingest(thermals: cpu(40 + Double(i % 5))); await clock.advance(by: 4) }
        #expect(model.history.count == 30)
    }

    @MainActor @Test func learningCountsFourSecondsForTheFrontApp() {
        let (model, _, _, activity, _) = makeModel()
        model.setPref(\.learnPerApp, true)
        activity.frontmost = FrontApp(id: "com.x", name: "X")
        let before = model.revision
        model.ingest(thermals: cpu(60))
        model.ingest(thermals: cpu(70))
        model.ingest(thermals: cpu(65))
        #expect(model.prefs.appStats["com.x"] == AppStat(name: "X", peak: 70, seconds: 12))
        #expect(model.revision == before + 3) // appStats writes skip onChange, so each sample bumps once
    }

    @MainActor @Test func modelOwnsPreferenceChangeHook() {
        let (model, _, _, _, _) = makeModel()
        let before = model.revision
        model.prefs.unit = .fahrenheit
        #expect(model.revision > before)
    }
}
