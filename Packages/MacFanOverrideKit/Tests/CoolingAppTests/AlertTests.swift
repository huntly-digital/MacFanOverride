import CoolingApp
import CoolingCore
import Foundation
import Observation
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
        model.prefs.learnPerApp = true
        activity.frontmost = FrontApp(id: "com.x", name: "X")
        let notified = Locked(false)
        withObservationTracking { _ = model.prefs.appStats } onChange: { notified.withLock { $0 = true } }
        model.ingest(thermals: cpu(60))
        model.ingest(thermals: cpu(70))
        model.ingest(thermals: cpu(65))
        #expect(model.prefs.appStats["com.x"] == AppStat(name: "X", peak: 70, seconds: 12))
        #expect(notified.value)
    }

    @MainActor @Test func modelOwnsPreferenceChangeHook() {
        let (model, _, _, _, _) = makeModel()
        model.prefs.statusLayout = StatusLayout(icon: .color, fan: .none, sensorID: "cpu.average", showsTrend: true, showTenths: false)
        model.ingest(thermals: cpu(50))
        model.ingest(thermals: cpu(60))
        #expect(model.menuTrend == "↑")
        model.prefs.statusLayout.showsTrend = false
        #expect(model.menuTrend == nil)
    }
}
