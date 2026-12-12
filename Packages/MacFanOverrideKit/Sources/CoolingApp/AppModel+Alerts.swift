import CoolingCore
import Foundation

extension AppModel {
    public func setLaunchAtLogin(_ on: Bool) {
        do { try loginItem.set(on) }
        catch { showToast(error.localizedDescription) }
        launchAtLogin = loginItem.isEnabled
    }

    public func refreshLaunchAtLogin() { launchAtLogin = loginItem.isEnabled }

    /// Keeps `notificationsBlocked` current so Settings can say why no alert arrives.
    public func refreshNotificationPermission(ask: Bool) {
        Task { notificationsBlocked = await notifier.isBlocked(asking: ask) }
    }

    /// Trend over the last minute, learning per app and the temperature alert.
    func recordCPU() {
        guard let value = sensors.first(where: { $0.id == "cpu.average" })?.celsius else { return }
        let now = clock.uptime
        var samples = cpuSamples
        samples.append((now, value))
        samples.removeAll { now - $0.time > 180 }
        cpuSamples = samples
        if let slope = temperatureSlopePerMinute(samples.filter { now - $0.time <= 60 }) { trendPerMinute = slope }
        if store.learnPerApp, let app = activity.frontmost {
            let id = app.id
            var stats = store.appStats
            var stat = stats[id] ?? AppStat(name: app.name, peak: value, seconds: 0)
            stat.peak = max(stat.peak, value)
            stat.seconds += 4
            stats[id] = stat
            store.appStats = stats
            revision += 1 // appStats writes skip onChange; keep the settings list fresh
        }
        if value >= Double(store.warnAbove), !hotWarned {
            hotWarned = true
            notifier.post(title: L("High temperature"), body: L("CPU at \(store.temperature(value))"))
        } else if value < Double(store.warnAbove) - 5 {
            hotWarned = false
        }
    }

    /// `readings` names each stalled fan with its speed and target.
    func warnAboutStall(_ readings: String) {
        guard store.alertFanFailure else { return }
        notifier.post(title: L("A fan stopped responding"), body: L("\(readings) RPM. Control is returning to macOS."))
    }
}
