import CoolingApp
import AppKit
import SwiftUI
import ServiceManagement
import UserNotifications
import CoolingCore

@MainActor
final class Monitor: NSObject, NSApplicationDelegate {
    private let fanReader: @Sendable () -> FanReadings
    private let driveReader: @Sendable () -> InternalDriveReading
    private let thermalReader: @Sendable () -> ThermalReadings
    private lazy var fans = HardwarePoller("fans", interval: 2, maxAge: 4, stale: .stale,
                                           read: fanReader) { [weak self] in self?.showFans($0) }
    private lazy var thermals = HardwarePoller("thermals", interval: 4, maxAge: 6, stale: .stale,
                                              read: thermalReader) { [weak self] in self?.showThermals($0) }
    private lazy var drivePoller = HardwarePoller("internal-drive", interval: 30, maxAge: 45, stale: .stale,
                                                  read: driveReader) { [weak self] in self?.showDrive($0) }
    // Widget data, polled only while the window is open.
    private lazy var powerPoller = HardwarePoller("power", interval: 4, maxAge: 10, stale: PowerReading.none,
                                                  read: { PowerReading.readHardware() }) { [weak self] in self?.model.power = $0 }
    private let heatSampler = HeatSampler()
    private lazy var heatPoller = HardwarePoller("heat", interval: 4, maxAge: 10, stale: [HeatSource](),
                                                 read: { [heatSampler] in heatSampler.read() }) { [weak self] in self?.model.heat = $0 }
    /// The last app the user worked in other than this one, for Auto and learning.
    private var lastApp: NSRunningApplication?
    private var autoScenario = (id: "efficient", reason: "")
    private var tuneRPM: Int?
    private var tuneTask: Task<Void, Never>?
    private let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
    private let prefs: AppPreferences
    private let store: PresetStore
    private let cooling = CoolingCoordinator()
    private var selectedID = CoolingPreset.system.id
    private var selected: CoolingPreset { allPresets.first { $0.id == selectedID } ?? .system }
    private lazy var model: AppModel = makeModel()
    private var boostReturnID: String?
    private var boostEnds: Date?
    private var boostTask: Task<Void, Never>?
    private var triggers = ProfileTriggers()
    private var lastTriggerCheck = -Double.infinity
    private var shaped: (id: String, targets: [Int?])?
    private var cpuSamples: [(time: Double, value: Double)] = []
    private var trendPerMinute = 0.0
    private var hotWarned = false
    /// The threshold `hotWarned` refers to: a new one re-arms the alert.
    private lazy var armedWarnAbove = prefs.warnAbove
    private var fanWatchdog = FanWatchdog()

    /// Built-ins first, matching the sidebar; adaptive and silent follow the detected fans.
    private var allPresets: [CoolingPreset] {
        let smart = CoolingPreset.smartPresets(fans: fanSamples, goal: .balanced)
        return [smart.adaptive, .system, smart.silent, .turbo] + store.custom
    }
    private var trendSensorID: String?
    private var previousTemperature: Double?
    private var trend: String?
    private var renderedLanguage: AppLanguage?
    private var lastThermalReading = ThermalReadings.waiting
    private var timer: Timer?
    private var asleep = false
    private var wakeTask: Task<Void, Never>?
    private var detailsRefreshQueued = false
    private var fanReading: FanReadings?
    private var fanSamples: [FanSample] = []
    private var boardSensors: [SensorReading] = []
    private var driveSensor: SensorReading?
    private(set) var sensors: [SensorReading] = []
    private(set) var sampledAt: String?
    private var thermalNote: String?
    private var details: MonitorWindow?

    private lazy var status = StatusMenu { [unowned self] in self.fanSamples.first?.actual }
    var statusItem: NSStatusItem? { status.item }
    var menu: NSMenu { status.menu }

    init(reader: @escaping @Sendable () -> FanReadings = { FanReadings.readHardware() },
         thermalReader: @escaping @Sendable () -> ThermalReadings = { ThermalReadings.readHardware() },
         driveReader: @escaping @Sendable () -> InternalDriveReading = { InternalDriveReading.readHardware() },
         preferences: UserDefaults = .standard) {
        self.driveReader = driveReader
        self.fanReader = reader
        self.thermalReader = thermalReader
        self.prefs = AppPreferences(defaults: preferences)
        self.store = PresetStore(defaults: preferences)
        AppPreferences.shared = self.prefs
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ask at launch, not at the first alert: that alert would only show the permission prompt.
        UNUserNotificationCenter.current().delegate = self
        refreshNotificationPermission(ask: true)
        status.install()
        status.makePopoverContent = { [unowned self] in
            let host = NSHostingController(rootView: StatusPopover().environment(self.model))
            host.sizingOptions = .preferredContentSize
            return host
        }
        status.onPopoverShow = { [weak self] in
            self?.refreshDetails(force: true)
            self?.cooling.refreshStatus()
        }
        syncDockMode()
        configureStatusMenu()
        configureApplicationMenu()
        renderedLanguage = prefs.language
        prefs.onChange = { [weak self] in self?.preferencesChanged() }
        cooling.onChange = { [weak self] in
            self?.refreshDetails()
            self?.markActiveProfile()
            self?.updateIndicator()
        }
        cooling.onActivationFailure = { [weak self] in
            guard let self, self.details?.window?.isVisible != true else { return }
            self.showDetails()
        }
        showFans(.waiting)
        showThermals(.waiting)

        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        notifications.addObserver(self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        lastApp = NSWorkspace.shared.frontmostApplication.flatMap { $0.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : $0 }
        let timer = Timer(timeInterval: 2, target: self, selector: #selector(poll), userInfo: nil, repeats: true)
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll()
        cooling.connectAtLaunch()
        if prefs.showInDock { showDetails() }
    }

    private func configureStatusMenu() {
        status.rebuild(presets: allPresets, target: self)
        refreshFanMenu()
        markActiveProfile()
    }

    private func refreshFanMenu() {
        status.showFans(fanSamples, note: (fanReading ?? .waiting).note)
    }

    private func configureApplicationMenu() {
        let main = NSMenu()
        let appMenu = NSMenu(title: "MacFanOverride")
        main.addItem(withTitle: appMenu.title, action: nil, keyEquivalent: "").submenu = appMenu
        appMenu.addItem(withTitle: L("About MacFanOverride"), action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Settings…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Hide MacFanOverride"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h").target = NSApp
        appMenu.addItem(withTitle: L("Quit MacFanOverride"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp

        let edit = NSMenu(title: L("Edit"))
        main.addItem(withTitle: edit.title, action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: L("Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let windows = NSMenu(title: L("Window"))
        main.addItem(withTitle: windows.title, action: nil, keyEquivalent: "").submenu = windows
        windows.addItem(withTitle: L("Show MacFanOverride"), action: #selector(showDetails), keyEquivalent: "").target = self
        windows.addItem(withTitle: L("Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = main
        NSApp.windowsMenu = windows
    }

    private func syncDockMode() {
        let policy: NSApplication.ActivationPolicy = prefs.showInDock ? .regular : .accessory
        guard NSApp.activationPolicy() != policy else { return }
        let visibleWindow = NSApp.keyWindow
        NSApp.setActivationPolicy(policy)
        if let visibleWindow, visibleWindow.isVisible {
            activateApp()
            visibleWindow.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func showAbout() {
        activateApp()
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    private func makeModel() -> AppModel {
        let model = AppModel(prefs: prefs)
        model.onSelect = { [weak self] id in
            self?.model.screen = .dashboard
            self?.chooseProfile(id, fromMenu: false)
        }
        model.onBoost = { [weak self] in self?.toggleBoost() }
        model.onSetup = { [weak self] in self?.performProfileAction() }
        model.onAbout = { [weak self] in self?.showAbout() }
        model.onOpenWindow = { [weak self] in
            self?.status.closePopover()
            self?.showDetails()
        }
        model.onOpenSettings = { [weak self] in
            self?.status.closePopover()
            self?.openSettings()
        }
        model.onSave = { [weak self] preset, editing in
            guard let self else { return preset }
            let saved = try self.store.save(preset, fans: self.fanSamples, sensors: self.sensors)
            if let editing { self.cooling.retirePreset(editing) }
            self.configureStatusMenu()
            self.chooseProfile(saved.id, fromMenu: false)
            return saved
        }
        model.onDelete = { [weak self] id in
            guard let self, let preset = self.store.custom.first(where: { $0.id == id }) else { throw PresetError.deleted }
            try self.store.delete(preset)
            self.cooling.retirePreset(id)
            self.configureStatusMenu()
            if self.selectedID == id { self.chooseProfile(CoolingPreset.adaptiveID, fromMenu: false) } else { self.refreshDetails() }
        }
        model.onLaunchAtLogin = { [weak self] on in
            do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { self?.model.showToast(error.localizedDescription) }
            self?.model.launchAtLogin = SMAppService.mainApp.status == .enabled
        }
        model.onResetLearning = { [weak self] in
            self?.prefs.appStats = [:]
            self?.prefs.appScenarios = [:]
            self?.model.revision += 1
        }
        model.onScenario = { [weak self] id in self?.chooseScenario(id) }
        model.onRunTune = { [weak self] id in self?.runTune(id) }
        model.onCancelTune = { [weak self] in self?.stopTune() }
        return model
    }

    private func mainController() -> MonitorWindow {
        if let details { return details }
        let controller = MonitorWindow(model: model)
        controller.onClose = { [weak self] in self?.details = nil }
        details = controller
        return controller
    }

    @objc func showDetails() {
        let controller = mainController()
        if model.screen == .settings { model.screen = .dashboard }
        model.launchAtLogin = SMAppService.mainApp.status == .enabled
        refreshDetails()
        present(controller)
        cooling.refreshStatus()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let details, flag { present(details) } else { showDetails() }
        return true
    }

    private var menuBarReading: MenuBarReading {
        prefs.menuBarReading(fans: fanSamples, sensors: sensors, trend: trend, profile: selected.displayName)
    }

    /// One poll delivers fans, sensors and triggers separately; render the window once for all of them.
    private func refreshDetailsSoon() {
        guard !detailsRefreshQueued, details != nil || status.isPopoverShown else { return }
        detailsRefreshQueued = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            self?.detailsRefreshQueued = false
            self?.refreshDetails()
        }
    }

    private func refreshDetails(force: Bool = false) {
        guard force || details != nil || status.isPopoverShown else { return }
        let presets = allPresets
        let chosen = presets.first { $0.id == selectedID } ?? .system
        let action = cooling.action(for: chosen)
        let active = cooling.activeProfileID
        func assign<T: Equatable>(_ key: ReferenceWritableKeyPath<AppModel, T>, _ value: T) {
            if model[keyPath: key] != value { model[keyPath: key] = value }
        }
        assign(\.fans, fanSamples)
        assign(\.sensors, sensors)
        assign(\.presets, presets)
        assign(\.selectedID, selectedID)
        assign(\.activeID, active)
        assign(\.targets, liveTargets(for: chosen, commit: false))
        assign(\.history, cpuSamples.suffix(30).map(\.value))
        assign(\.trend, (trendPerMinute * 10).rounded() / 10)
        assign(\.boost, boostReturnID != nil)
        assign(\.boostEnds, boostEnds)
        assign(\.boostReturnName, boostReturnID.flatMap { id in presets.first { $0.id == id }?.displayName })
        assign(\.menuPreview, menuBarReading.title)
        assign(\.needsHelper, cooling.needsSetup)
        assign(\.autoScenarioID, autoScenario.id)
        assign(\.autoReason, autoScenario.reason)
        // The design has no helper panel; surface the helper only while the chosen profile is not in effect.
        let needsAttention = active != chosen.id || cooling.needsSetup
        assign(\.notice, needsAttention ? cooling.statusText(for: chosen) : "")
        let setup = action == .setup || action == .qualify || cooling.needsSetup
        assign(\.setupTitle, needsAttention && setup ? (action == .qualify ? cooling.actionTitle(for: chosen) : cooling.setupTitle) : nil)
    }

    private func preferencesChanged() {
        syncDockMode()
        let layout = prefs.statusLayout
        if !layout.showsTrend || layout.sensorID != trendSensorID {
            trendSensorID = layout.showsTrend ? layout.sensorID : nil
            previousTemperature = sensors.first { $0.id == trendSensorID }?.celsius
            trend = nil
        }
        if renderedLanguage != prefs.language {
            renderedLanguage = prefs.language
            configureStatusMenu()
            configureApplicationMenu()
        }
        if armedWarnAbove != prefs.warnAbove {
            armedWarnAbove = prefs.warnAbove
            hotWarned = false
            refreshNotificationPermission(ask: true)
        }
        showThermals(lastThermalReading, isSample: false)
        details?.applyTheme()
        status.applyTheme()
        model.revision += 1
    }

    @objc func openSettings() {
        let controller = mainController()
        model.draft = nil
        model.editingID = nil
        model.screen = .settings
        model.launchAtLogin = SMAppService.mainApp.status == .enabled
        refreshDetails()
        present(controller)
    }

    private func activateApp() {
        NSApp.activate()
    }

    private func present(_ controller: NSWindowController?) {
        activateApp()
        controller?.showWindow(nil)
        if controller?.window?.isMiniaturized == true { controller?.window?.deminiaturize(nil) }
        controller?.window?.makeKeyAndOrderFront(nil)
        // macOS may refuse activation for a launch it didn't attribute to the user; still bring the window up.
        controller?.window?.orderFrontRegardless()
    }

    /// Opens the classic menu; the popover takes a plain click.
    func showStatusMenu() { status.showMenu() }
    func showStatusPopover() { if !status.isPopoverShown { status.togglePopover() } }

    private func markActiveProfile() {
        status.markProfiles(active: cooling.activeProfileID, starting: cooling.startingProfileID, startingNote: cooling.statusText)
    }

    @objc func profileFromMenu(_ row: NSMenuItem) {
        guard let id = row.representedObject as? String else { return }
        chooseProfile(id, fromMenu: true)
    }

    private func chooseProfile(_ id: String, fromMenu: Bool, automatic: Bool = false, keepBoost: Bool = false) {
        guard let preset = allPresets.first(where: { $0.id == id }) else { return }
        if !keepBoost {
            boostReturnID = nil
            boostEnds = nil
            boostTask?.cancel()
        }
        if !automatic { triggers.manualChoice() }
        if tuneTask != nil, id != selectedID { stopTune() }
        selectedID = id
        shaped = nil
        let accepted = cooling.activate(preset) { [weak self] in
            self?.liveTargets(for: preset, commit: true) ?? []
        }
        markActiveProfile()
        updateIndicator()
        if fromMenu && !accepted { showDetails() } else { refreshDetails() }
    }

    private func toggleBoost() {
        if let back = boostReturnID {
            chooseProfile(back, fromMenu: false)
        } else {
            let back = selectedID
            chooseProfile(CoolingPreset.turbo.id, fromMenu: false, keepBoost: true)
            boostReturnID = back
            boostEnds = Date().addingTimeInterval(5 * 60)
            boostTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5 * 60))
                guard !Task.isCancelled, let self, let back = self.boostReturnID else { return }
                self.chooseProfile(back, fromMenu: false)
            }
            refreshDetails()
        }
    }

    /// Targets for the latest version of a preset, with live trend, the Adaptive AI scenario and smoothing.
    private func liveTargets(for preset: CoolingPreset, commit: Bool) -> [Int?] {
        let current = allPresets.first { $0.id == preset.id } ?? preset
        var context = CoolingContext(trendPerMinute: trendPerMinute, lookAheadMinutes: Double(prefs.lookAheadMinutes))
        if current.id == CoolingPreset.adaptiveID {
            if let rpm = tuneRPM {
                // A sweet-spot run holds every fan at one step speed.
                return fanSamples.map { fan in fan.actual == nil ? nil : min(fan.maximum ?? rpm, max(fan.minimum ?? rpm, rpm)) }
            }
            let limits = fanLimits(fanSamples)
            if let params = prefs.scenarios.first(where: { $0.id == resolvedScenarioID })?.params(limits: limits) {
                context.setpoint = Double(params.target)
                context.ceiling = params.ceiling
                context.gain = params.response.gain
                if !params.preCool { context.lookAheadMinutes = 0.5 }
            }
        }
        let raw = current.targets(fans: fanSamples, sensors: sensors, context: context)
        guard current.id != CoolingPreset.turbo.id else { return raw }
        let h = Double(current.options.hysteresis)
        let warmer = sensors.map { SensorReading(id: $0.id, label: $0.label, celsius: $0.celsius.map { $0 + h }) }
        let hot = current.targets(fans: fanSamples, sensors: warmer, context: context)
        let last = shaped?.id == current.id ? shaped?.targets ?? [] : []
        let result = current.options.shaped(raw: raw, hot: hot, last: last)
        if commit { shaped = (current.id, result) }
        return result
    }

    private var resolvedScenarioID: String {
        prefs.scenarioID == Scenario.autoID ? autoScenario.id : prefs.scenarioID
    }

    @objc private func appActivated(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        lastApp = app
    }

    /// A manual scenario pick; while Auto was on, Auto learns it for the app in use.
    private func chooseScenario(_ id: String) {
        let wasAuto = prefs.scenarioID == Scenario.autoID
        if wasAuto, id != Scenario.autoID, prefs.learnPerApp, let app = lastApp?.bundleIdentifier {
            var learned = prefs.appScenarios
            learned[app] = id
            prefs.appScenarios = learned
            if let name = lastApp?.localizedName {
                model.showToast(L("Auto will use \(model.scenarioName(id)) for \(name)"))
            }
        }
        prefs.scenarioID = id
        if boostReturnID != nil { chooseProfile(CoolingPreset.adaptiveID, fromMenu: false) }
        shaped = nil
        refreshDetails()
    }

    private func checkTriggers() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastTriggerCheck >= 10 else { return }
        lastTriggerCheck = now
        let activity = Activity.current(front: lastApp)
        autoScenario = activity.resolve(scenarios: prefs.scenarios, autoMap: prefs.autoMap,
                                        learned: prefs.learnPerApp ? prefs.appScenarios : nil)
        let match = store.custom.first { preset in
            preset.options.triggers.contains { trigger in
                switch trigger {
                case .xcode: return activity.matches(.xcode)
                case .night: return activity.night
                case .battery: return activity.onBattery
                }
            }
        }
        switch triggers.evaluate(match: match?.id, selected: selectedID, boosting: boostReturnID != nil || tuneTask != nil) {
        case .none: break
        case .activate(let id):
            chooseProfile(id, fromMenu: false, automatic: true)
            if prefs.alertAutoSwitch, let match {
                notify(L("Preset switched on"), match.displayName)
            }
        case .restore(let id):
            chooseProfile(id, fromMenu: false, automatic: true)
        }
        refreshDetailsSoon()
    }

    // MARK: Sweet spot

    /// Steps every fan from minimum to maximum and records the CPU temperature at each step.
    private func runTune(_ id: String) {
        guard tuneTask == nil, !cooling.needsSetup, prefs.scenarios.contains(where: { $0.id == id }) else { return }
        if selectedID != CoolingPreset.adaptiveID || boostReturnID != nil { chooseProfile(CoolingPreset.adaptiveID, fromMenu: false) }
        let speeds = TuneRun.speeds(fanLimits(fanSamples))
        model.tune = TuneRun(scenarioID: id)
        tuneTask = Task { [weak self] in
            var points: [TunePoint] = []
            for (step, rpm) in speeds.enumerated() {
                guard let self else { return }
                self.tuneRPM = rpm
                self.shaped = nil
                var readings: [Double] = []
                let ticks = Int(TuneRun.secondsPerStep)
                for tick in 0..<ticks {
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    let cpu = self.sensors.first { $0.id == "cpu.average" }?.celsius
                    if let cpu, cpu >= TuneRun.abortCelsius {
                        self.model.showToast(L("Tune stopped: CPU at \(Int(cpu))°"))
                        self.stopTune()
                        return
                    }
                    // The last third of each step is closest to the settled temperature.
                    if let cpu, tick >= ticks * 2 / 3 { readings.append(cpu) }
                    self.model.tune?.progress = (Double(step) + Double(tick + 1) / Double(ticks)) / Double(speeds.count)
                }
                if !readings.isEmpty {
                    points.append(TunePoint(rpm: rpm, celsius: readings.reduce(0, +) / Double(readings.count)))
                }
            }
            guard let self else { return }
            self.model.updateScenario(id) { $0.tune = points }
            if points.count < 2 { self.model.showToast(L("Temperature readings were unavailable")) }
            self.stopTune()
        }
    }

    private func stopTune() {
        tuneTask?.cancel()
        tuneTask = nil
        tuneRPM = nil
        shaped = nil
        model.tune = nil
    }

    /// Picks up a permission changed in System Settings when the user comes back.
    func applicationDidBecomeActive(_ notification: Notification) {
        refreshNotificationPermission(ask: false)
    }

    /// Keeps `model.notificationsBlocked` current so Settings can say why no alert arrives.
    private func refreshNotificationPermission(ask: Bool) {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let status = settings.authorizationStatus
            if ask, status == .notDetermined {
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    Task { @MainActor in self.model.notificationsBlocked = !granted }
                }
            } else {
                Task { @MainActor in self.model.notificationsBlocked = status == .denied }
            }
        }
    }

    private func notify(_ title: String, _ body: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    /// Trend over the last minute, learning per app and the temperature alert.
    private func recordCPU() {
        guard let value = sensors.first(where: { $0.id == "cpu.average" })?.celsius else { return }
        let now = ProcessInfo.processInfo.systemUptime
        cpuSamples.append((now, value))
        cpuSamples.removeAll { now - $0.time > 180 }
        if let slope = temperatureSlopePerMinute(cpuSamples.filter { now - $0.time <= 60 }) { trendPerMinute = slope }
        if prefs.learnPerApp, let app = NSWorkspace.shared.frontmostApplication,
           let id = app.bundleIdentifier, id != Bundle.main.bundleIdentifier {
            var stats = prefs.appStats
            var stat = stats[id] ?? AppStat(name: app.localizedName ?? id, peak: value, seconds: 0)
            stat.peak = max(stat.peak, value)
            stat.seconds += 4
            stats[id] = stat
            prefs.appStats = stats
            model.revision += 1 // appStats writes skip onChange; keep the settings list fresh
        }
        if value >= Double(prefs.warnAbove), !hotWarned {
            hotWarned = true
            notify(L("High temperature"),
                   L("CPU at \(prefs.temperature(value))"))
        } else if value < Double(prefs.warnAbove) - 5 {
            hotWarned = false
        }
    }

    /// A fan we drive that reads 0 or nothing for three polls in a row.
    private func checkFans() {
        let watching = prefs.alertFanFailure && cooling.activeProfileID.map { $0 != CoolingPreset.system.id } == true
        let wanted = shaped?.targets ?? []
        let silent = fanSamples.indices.contains { i in
            (wanted.indices.contains(i) ? wanted[i] : nil) != nil && (fanSamples[i].actual ?? 0) == 0
        }
        if fanWatchdog.observe(silent: silent, watching: watching) {
            notify(L("A fan stopped responding"),
                   L("Open MacFanOverride. You can hand control back to macOS."))
        }
    }

    private func performProfileAction() {
        switch cooling.action(for: selected) {
        case .activate: chooseProfile(selectedID, fromMenu: false)
        case .setup: cooling.setup()
        case .qualify: connectHelper()
        case .wait, .unavailable: break
        }
    }

    private func connectHelper() {
        guard cooling.needsQualification else { cooling.setup(); return }
        let requested = selected
        let prompt = NSAlert()
        prompt.messageText = L("Check fan response?")
        prompt.informativeText = L("The helper will briefly request a speed on one fan and verify return to its original mode. Each fan is checked separately.")
        prompt.addButton(withTitle: L("Check fan"))
        prompt.addButton(withTitle: L("Cancel"))
        if let w = details?.window ?? NSApp.keyWindow {
            prompt.beginSheetModal(for: w) { [weak self] response in
                if response == .alertFirstButtonReturn { self?.cooling.qualifyNext(for: requested) }
            }
        }
    }

    private func updateIndicator() {
        let reading = menuBarReading
        status.show(reading, help: cooling.startingProfileID != nil ? reading.help + " · " + cooling.statusText : reading.help)
    }

    private func recordTemperature(_ value: Double?, sensorID: String?) {
        guard prefs.statusLayout.showsTrend, let sensorID, sensorID == prefs.statusLayout.sensorID else { return }
        trend = nil
        if let value, let previousTemperature, trendSensorID == sensorID {
            let change = value - previousTemperature
            if abs(change) >= 2 { trend = change > 0 ? "↑" : "↓" }
        }
        self.previousTemperature = value
        trendSensorID = sensorID
    }

    private func showFans(_ reading: FanReadings) {
        guard fanReading != reading else { return }
        fanReading = reading
        fanSamples = reading.valuesForDisplay(previousCount: fanSamples.count)
        checkFans()
        refreshFanMenu()
        updateIndicator()
        refreshDetailsSoon()
    }

    private func showDrive(_ reading: InternalDriveReading) {
        switch reading {
        case .measured(let sensor): driveSensor = sensor
        case .absent: driveSensor = nil
        case .stale: driveSensor = driveSensor?.missing
        }
        recordTemperature(driveSensor?.celsius, sensorID: "ssd.internal")
        showThermals(lastThermalReading, isSample: false)
    }

    private func showThermals(_ reading: ThermalReadings, isSample: Bool = true) {
        lastThermalReading = reading
        sampledAt = nil
        switch reading {
        case let .values(samples, time):
            boardSensors = samples
            if samples.contains(where: { $0.celsius != nil }) { sampledAt = clock.string(from: time) }
            thermalNote = samples.contains(where: { $0.celsius == nil }) || (driveSensor != nil && driveSensor?.celsius == nil) ? L("A dash means the reading is unavailable") : nil
        case .waiting:
            thermalNote = L("Reading sensors…")
        case .unsupported:
            boardSensors = []
            thermalNote = driveSensor == nil ? L("No verified sensors for this model") : nil
        case .stale:
            boardSensors = boardSensors.map(\.missing)
            thermalNote = L("Temperature readings are stale · waiting for sensors")
        }
        sensors = boardSensors
        if let driveSensor { sensors.append(driveSensor) }
        if isSample { recordCPU() }
        if isSample, let id = prefs.statusLayout.sensorID, id != "ssd.internal" {
            recordTemperature(boardSensors.first { $0.id == id }?.celsius, sensorID: id)
        }
        updateIndicator()
        refreshDetailsSoon()
    }

    func applicationWillTerminate(_ notification: Notification) {
        cooling.disconnect()
        timer?.invalidate()
        status.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func willSleep() {
        asleep = true
        wakeTask?.cancel()
        stopTune()
        cooling.stopForSleep()
        fans.invalidate()
        thermals.invalidate()
        drivePoller.invalidate()
    }

    @objc private func didWake() {
        asleep = false
        fans.invalidate()
        thermals.invalidate()
        drivePoller.invalidate()
        poll()
        resumeProfileAfterWake()
    }

    /// The helper hands the fans to macOS before sleep. After wake, bring the chosen profile back
    /// once the sensors have fresh readings, so sleep doesn't silently switch the user to System Auto.
    private func resumeProfileAfterWake() {
        wakeTask?.cancel()
        let resume = selectedID
        guard resume != CoolingPreset.system.id else { return }
        wakeTask = Task { [weak self] in
            // shortcut: fixed 5 s settle for fresh readings; switch to a "readings fresh" signal if wake reapply misfires.
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let self, !self.asleep, self.selectedID == resume,
                  self.cooling.activeProfileID != resume, self.cooling.startingProfileID == nil else { return }
            self.chooseProfile(resume, fromMenu: false, automatic: true, keepBoost: true)
        }
    }

    @objc private func poll() {
        guard !asleep else { return }
        fans.poll()
        thermals.poll()
        drivePoller.poll()
        if details?.window?.isVisible == true {
            powerPoller.poll()
            heatPoller.poll()
        }
        checkTriggers()
        cooling.tick(presetTargets: { [unowned self] in self.liveTargets(for: $0, commit: true) },
                     visible: details != nil || status.isPopoverShown)
    }
}

extension Monitor: UNUserNotificationCenterDelegate {
    /// Without this macOS drops alerts while one of our windows is in front, e.g. Settings right after moving the slider.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}

#if DEBUG
extension Monitor {
    /// Writes the main window's content per theme and screen as PNGs, for visual checks; restores the theme after.
    func saveSnapshots(to dir: URL) async {
        showDetails()
        let original = prefs.theme
        for theme in AppTheme.allCases {
            prefs.theme = theme
            for screen in [AppModel.Screen.dashboard, .scenarios, .settings] {
                model.screen = screen
                try? await Task.sleep(for: .seconds(1.5))
                guard let view = details?.window?.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: dir.appending(path: "\(theme.rawValue)-\(screen).png"))
            }
        }
        prefs.theme = original
        model.screen = .dashboard
    }
}
#endif
