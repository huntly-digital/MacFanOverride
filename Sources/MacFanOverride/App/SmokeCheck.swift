#if DEBUG
import AppKit
import CoolingCore

// The reference-Mac fan test starts with real RPM. The temperature test uses
// two artificial channels so a missing value and a late result are repeatable.
final class SmokeCheck: @unchecked Sendable {
    let preferences: UserDefaults
    private let suiteName: String
    private let thermal: Bool
    private let lock = NSLock()
    private var fanReads = 0
    private var thermalReads = 0
    private let delayed = DispatchSemaphore(value: 0)
    private let recovery = DispatchSemaphore(value: 0)
    private let customProfile = CoolingPreset(id: "smoke.custom", name: "Тестовый профиль", rules: [.system, .system])
    @MainActor private var phase = 0
    @MainActor private var menuOpened = false
    @MainActor private var initialTitle = ""
    @MainActor private var beforeWakeTitle = ""
    @MainActor private var menuObserver: NSObjectProtocol?
    /// What the deadline reports while a title or a row is awaited.
    @MainActor private var awaited: String?

    init(thermal: Bool) {
        self.thermal = thermal
        let name = "com.huntlydigital.mac-fan-override.smoke." + UUID().uuidString
        suiteName = name
        preferences = UserDefaults(suiteName: name)!
        preferences.set("ru", forKey: "appLanguage")
        preferences.set(false, forKey: "preciseTemperatures")
        // Exercise the migration of the previous release's RPM choice.
        preferences.set("rpm", forKey: "statusIndicator")
    }

    func read() -> FanReadings {
        lock.lock()
        fanReads += 1
        let attempt = fanReads
        lock.unlock()
        if !thermal {
            if attempt == 2 { _ = delayed.wait(timeout: .now() + 50) }
            return FanReadings.readHardware()
        }
        return .values([FanSample(actual: 0, minimum: 1100, maximum: 5000),
                        FanSample(actual: 1800 + attempt, minimum: 1300, maximum: 5500)])
    }

    func readThermals() -> ThermalReadings {
        lock.lock()
        thermalReads += 1
        let attempt = thermalReads
        lock.unlock()
        let a: Double?
        let b: Double
        if !thermal {
            a = 40 + Double(attempt)
            b = 50
        } else {
            switch attempt {
            case 1: (a, b) = (40.6, 49)
            case 2: (a, b) = (nil, 51)
            case 3:
                _ = delayed.wait(timeout: .now() + 50)
                (a, b) = (91, 92) // Completed after wake; must never restore old rows.
            default:
                if attempt == 4 { _ = recovery.wait(timeout: .now() + 50) }
                (a, b) = (43, 52)
            }
        }
        return .values([SensorReading(id: "QA01", label: "Датчик A", celsius: a),
                        SensorReading(id: "QB02", label: "Датчик B", celsius: b)], Date())
    }

    @MainActor func schedule(for monitor: AppDelegate) {
        let stopped = FanSample(actual: 0, minimum: 1100, maximum: 5000)
        let missing = FanSample(actual: nil, minimum: nil, maximum: nil)
        precondition(FanReadings.values([stopped, missing]).title(previousCount: 0) == "0 / — RPM")
        precondition(FanReadings.values([missing, stopped]).title(previousCount: 0) == "— / 0 RPM")
        precondition(FanReadings.unavailable.title(previousCount: 2) == "— / — RPM")
        do {
            try PresetStore(defaults: preferences).save(customProfile, fans: [stopped, stopped], sensors: [])
        } catch { fail("could not seed isolated custom profile: \(error)") }
        let start = ProcessInfo.processInfo.systemUptime
        let timer = Timer(timeInterval: 0.15, repeats: true) { _ in
            MainActor.assumeIsolated {
                let title = monitor.statusItem?.button?.title ?? ""
                if ProcessInfo.processInfo.systemUptime - start > 42 {
                    self.fail("\(self.awaited.map { $0 + "; " } ?? "")deadline; status=\(title); menu=\(monitor.menu.items.map(\.title)); sensors=\(monitor.sensors)")
                }
                if self.thermal {
                    self.checkThermal(monitor, title: title)
                } else {
                    self.checkFan(monitor, title: title)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .default)
    }

    private func counts() -> (fans: Int, thermals: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (fanReads, thermalReads)
    }

    @MainActor private func openMenu(_ monitor: AppDelegate) {
        menuObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: monitor.menu, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuOpened = true }
        }
        let close = Timer(fire: Date(timeIntervalSinceNow: 0.4), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { monitor.menu.cancelTracking() }
        }
        RunLoop.main.add(close, forMode: .common)
        monitor.showStatusMenu()
    }

    @MainActor private func rootFailure(_ monitor: AppDelegate) -> String? {
        let items = monitor.menu.items.filter { !$0.isHidden }
        let smart = CoolingPreset.smartPresets(fans: [], goal: .balanced)
        let presets: [CoolingPreset] = [smart.adaptive, .system, smart.silent, .turbo, customProfile]
        // Show, separator, fan heading, two fans, separator, profile heading, profiles, separator, settings, quit.
        guard items.count == presets.count + 10,
              items[0].target === monitor, items[0].action == NSSelectorFromString("showDetails"),
              items[1].isSeparatorItem, items[2].title == "Доступные вентиляторы",
              items[5].isSeparatorItem, items[6].title == "Профили",
              items[7 + presets.count].isSeparatorItem,
              items.filter({ $0.submenu != nil }).count == 2 else {
            return "unexpected menu: \(items.map(\.title))"
        }
        for (row, profile) in zip(items.dropFirst(7), presets) {
            guard row.representedObject as? String == profile.id, row.title == profile.displayName,
                  row.target === monitor, row.isEnabled, row.action == NSSelectorFromString("profileFromMenu:"),
                  monitor.responds(to: row.action) else { return "inaccessible profile: \(profile.id)" }
        }
        let settings = items[8 + presets.count]
        let quit = items[9 + presets.count]
        guard settings.keyEquivalent == ",", settings.target === monitor, settings.action == NSSelectorFromString("openSettings"),
              quit.keyEquivalent == "q", quit.target === NSApp, quit.action == #selector(NSApplication.terminate(_:))
        else { return "missing settings or quit" }
        return nil
    }

    @MainActor private func fanRowsFailure(_ monitor: AppDelegate, rpmTitle: String, stale: Bool = false) -> String? {
        let rows = monitor.menu.items.filter { $0.submenu != nil && !$0.isHidden }
        let speeds = rpmTitle.components(separatedBy: " RPM")[0].components(separatedBy: " / ")
        guard speeds.count == 2, rows.count == speeds.count else { return "expected both fans: \(rpmTitle)" }
        for (index, row) in rows.enumerated() {
            guard row.title.hasPrefix(FanSample.displayName(index: index)), row.title.hasSuffix(speeds[index] + " RPM"),
                  let details = row.submenu?.items, details.count == 3,
                  details.allSatisfy({ !$0.isEnabled && $0.action == nil }),
                  details[0].title.hasPrefix("Сейчас"), details[0].title.hasSuffix(speeds[index] + " RPM"),
                  details[1].title.hasPrefix("Минимум"), details[2].title.hasPrefix("Максимум")
            else { return "invalid fan menu: \(row.title)" }
            if stale {
                guard details.allSatisfy({ $0.title.hasSuffix("— RPM") }) else { return "stale fan details" }
            } else if thermal {
                let minimum = index == 0 ? 1100 : 1300
                let maximum = index == 0 ? 5000 : 5500
                guard details[1].title.hasSuffix("\(minimum) RPM"), details[2].title.hasSuffix("\(maximum) RPM")
                else { return "unexpected fan bounds: \(row.title)" }
            }
        }
        return nil
    }

    /// The title and the menu rows each follow a change in their own main-actor turn, so later ticks
    /// check again until `failure` is nil; the deadline reports it.
    @MainActor private func arrived(_ failure: String?) -> Bool {
        awaited = failure
        return failure == nil
    }

    @MainActor private func select(_ id: String, in monitor: AppDelegate) {
        var layout = AppPreferences.shared.statusLayout
        layout.fan = id == "rpm" ? .all : .none
        layout.sensorID = id == "rpm" ? nil : id
        AppPreferences.shared.statusLayout = layout
        guard AppPreferences(defaults: preferences).statusLayout == layout else {
            fail("status layout did not persist in isolated preferences")
        }
    }

    private func temperatureTitle(_ title: String) -> String {
        title.filter { !$0.isWhitespace }
    }

    @MainActor private func checkFan(_ monitor: AppDelegate, title: String) {
        let reads = counts()
        switch phase {
        case 0:
            guard title.range(of: #"^\d+ / \d+ RPM$"#, options: .regularExpression) != nil else { return }
            guard arrived(rootFailure(monitor) ?? fanRowsFailure(monitor, rpmTitle: title)) else { return }
            initialTitle = title
            phase = 1
        case 1:
            let liveTemperature = monitor.sensors.first { $0.id == "QA01" }?.celsius
            guard title == "— / — RPM", reads.thermals >= 2, let liveTemperature, liveTemperature >= 42 else { return }
            guard reads.fans == 2 else { fail("overlapping fan reads: \(reads.fans)") }
            guard arrived(fanRowsFailure(monitor, rpmTitle: title, stale: true)) else { return }
            phase = 2
            openMenu(monitor)
        default:
            guard menuOpened else { return }
            finish("first_title=\(initialTitle) delayed_title=\(title) reads_started=\(reads.fans) thermal_reads=\(reads.thermals)")
        }
    }

    @MainActor private func checkThermal(_ monitor: AppDelegate, title: String) {
        let a = monitor.sensors.first { $0.id == "QA01" }?.celsius
        let b = monitor.sensors.first { $0.id == "QB02" }?.celsius
        if a == 91 || b == 92 { fail("pre-wake result displayed") }
        switch phase {
        case 0:
            guard title.hasPrefix("0 / "), a == 40.6, b == 49, monitor.sampledAt != nil else { return }
            guard arrived(rootFailure(monitor) ?? fanRowsFailure(monitor, rpmTitle: title)) else { return }
            initialTitle = title
            select("QA01", in: monitor)
            phase = 1
        case 1:
            guard arrived(temperatureTitle(title) == "41°C" ? nil : "40.6 °C did not round to 41 °C") else { return }
            phase = 2
        case 2:
            guard a == nil, b == 51, monitor.sampledAt != nil else { return }
            guard arrived(["—°C", "—"].contains(temperatureTitle(title)) ? nil : "missing channel indicator: \(title)") else { return }
            select("QB02", in: monitor)
            phase = 3
        case 3:
            guard arrived(temperatureTitle(title) == "51°C" ? nil : "second channel selection") else { return }
            select("rpm", in: monitor)
            phase = 4
        case 4:
            guard arrived(title.hasPrefix("0 / ") ? nil : "fan did not update during temperature mode") else { return }
            guard title != initialTitle else { fail("fan did not update during temperature mode") }
            beforeWakeTitle = title
            phase = 5
        case 5:
            guard counts().thermals >= 3, a == nil, b == nil, monitor.sampledAt == nil,
                  title.hasPrefix("0 / "), title != beforeWakeTitle else { return }
            guard counts().thermals == 3 else { fail("overlapping thermal reads") }
            select("QB02", in: monitor)
            phase = 6
        case 6:
            guard arrived(["—°C", "—"].contains(temperatureTitle(title)) ? nil : "stale indicator: \(title)") else { return }
            phase = 7
            openMenu(monitor)
        case 7:
            guard menuOpened else { return }
            phase = 8
            let workspace = NSWorkspace.shared
            workspace.notificationCenter.post(name: NSWorkspace.willSleepNotification, object: workspace)
            workspace.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: workspace)
            delayed.signal()
        case 8:
            guard counts().thermals >= 4 else { return }
            guard a == nil, b == nil, monitor.sampledAt == nil else { fail("late result restored during wake") }
            phase = 9
            recovery.signal()
        case 9:
            guard a == 43, b == 52, temperatureTitle(title) == "52°C", monitor.sampledAt != nil else { return }
            select("rpm", in: monitor)
            phase = 10
        default:
            guard arrived(title.hasPrefix("0 / ") ? nil : "RPM restoration") else { return }
            finish("profiles=system,turbo,custom settings_indicator=ok rounded_temperature=ok preferences=ok partial_channel=ok zero_rpm=ok stale=ok fan_progress=ok wake_generation=ok recovered=43/52")
        }
    }

    @MainActor private func finish(_ details: String) {
        if let menuObserver { NotificationCenter.default.removeObserver(menuObserver) }
        preferences.removePersistentDomain(forName: suiteName)
        print("menu_opened=\(menuOpened) \(details)")
        NSApp.terminate(nil)
    }

    @MainActor private func fail(_ details: String) -> Never {
        preferences.removePersistentDomain(forName: suiteName)
        print("smoke_failed phase=\(phase) reads=\(counts()) \(details)")
        exit(1)
    }
}
#endif
