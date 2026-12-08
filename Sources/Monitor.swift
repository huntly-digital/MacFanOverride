import AppKit
import IOKit.ps
import ServiceManagement
import UserNotifications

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
    private var autoActivatedID: String?, autoReturnID: String?, suppressedTriggerID: String?
    private var lastTriggerCheck = -Double.infinity
    private var shaped: (id: String, targets: [Int?])?
    private var cpuSamples: [(time: Double, value: Double)] = []
    private var trendPerMinute = 0.0
    private var hotWarned = false
    private var silentFanReads = 0
    private var fanWarned = false
    private var spinTimer: Timer?
    private var spinAngle = 0.0

    /// Built-ins first, matching the sidebar; adaptive and silent follow the detected fans.
    private var allPresets: [CoolingPreset] {
        let smart = CoolingPreset.smartPresets(fans: fanSamples, goal: prefs.adaptiveGoal)
        return [smart.adaptive, .system, smart.silent, .turbo] + store.custom
    }
    private var trendSensorID: String?
    private var previousTemperature: Double?
    private var trend: String?
    private var renderedLanguage: AppLanguage?
    private var lastThermalReading = ThermalReadings.waiting
    private var timer: Timer?
    private var asleep = false
    private var fanReading: FanReadings?
    private var fanSamples: [FanSample] = []
    private var boardSensors: [SensorReading] = []
    private var driveSensor: SensorReading?
    private(set) var sensors: [SensorReading] = []
    private(set) var sampledAt: String?
    private var thermalNote: String?
    private var details: MonitorWindow?

    private(set) var statusItem: NSStatusItem?
    let menu = NSMenu(title: "MacFanOverride")
    private let fanPlaceholder = NSMenuItem()
    private var fanItems: [NSMenuItem] = []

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
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        if let button = item.button {
            button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            button.setAccessibilityLabel("MacFanOverride")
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
        item.menu = menu
        showFans(.waiting)
        showThermals(.waiting)

        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        let timer = Timer(timeInterval: 2, target: self, selector: #selector(poll), userInfo: nil, repeats: true)
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll()
        if prefs.showInDock { showDetails() }
    }

    private func configureStatusMenu() {
        menu.removeAllItems()
        fanItems.removeAll()
        menu.autoenablesItems = false
        menu.addItem(withTitle: L("Показать MacFanOverride", "Show MacFanOverride"), action: #selector(showDetails), keyEquivalent: "").target = self
        menu.addItem(.separator())
        addSection(L("Доступные вентиляторы", "Available fans"))
        fanPlaceholder.isEnabled = false
        menu.addItem(fanPlaceholder)
        refreshFanMenu()
        menu.addItem(.separator())
        addSection(L("Профили", "Profiles"))
        for preset in allPresets {
            let item = menu.addItem(withTitle: preset.displayName, action: #selector(profileFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = preset.id
        }
        markActiveProfile()
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Настройки…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: L("Выход", "Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
    }

    private func addSection(_ title: String) {
        menu.addItem(.sectionHeader(title: title))
    }

    private func refreshFanMenu() {
        let reading = fanReading ?? .waiting
        fanPlaceholder.isHidden = !fanSamples.isEmpty
        fanPlaceholder.title = fanSamples.isEmpty ? (reading.note ?? "") : ""
        while fanItems.count > fanSamples.count { menu.removeItem(fanItems.removeLast()) }
        for (index, fan) in fanSamples.enumerated() {
            let name = FanSample.displayName(index: index)
            if index == fanItems.count {
                let item = NSMenuItem()
                let details = NSMenu(title: name)
                details.autoenablesItems = false
                for _ in 0..<3 {
                    details.addItem(withTitle: "", action: nil, keyEquivalent: "").isEnabled = false
                }
                item.submenu = details
                menu.insertItem(item, at: menu.index(of: fanPlaceholder))
                fanItems.append(item)
            }
            let item = fanItems[index]
            let actual = fan.actual.map(String.init) ?? "—"
            let title = "\(name) — \(actual) RPM"
            if item.title != title { item.title = title }
            item.toolTip = reading.note
            let values = [(L("Сейчас", "Current"), fan.actual), (L("Минимум", "Minimum"), fan.minimum),
                          (L("Максимум", "Maximum"), fan.maximum)]
            for (row, value) in zip(item.submenu?.items ?? [], values) {
                let text = "\(value.0)    \(value.1.map(String.init) ?? "—") RPM"
                if row.title != text { row.title = text }
            }
        }
    }

    private func configureApplicationMenu() {
        let main = NSMenu()
        let appMenu = NSMenu(title: "MacFanOverride")
        main.addItem(withTitle: appMenu.title, action: nil, keyEquivalent: "").submenu = appMenu
        appMenu.addItem(withTitle: L("О приложении MacFanOverride", "About MacFanOverride"), action: #selector(showAbout), keyEquivalent: "").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Настройки…", "Settings…"), action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("Скрыть MacFanOverride", "Hide MacFanOverride"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h").target = NSApp
        appMenu.addItem(withTitle: L("Завершить MacFanOverride", "Quit MacFanOverride"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp

        let edit = NSMenu(title: L("Правка", "Edit"))
        main.addItem(withTitle: edit.title, action: nil, keyEquivalent: "").submenu = edit
        edit.addItem(withTitle: L("Отменить", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: L("Повторить", "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: L("Вырезать", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: L("Скопировать", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: L("Вставить", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: L("Выбрать всё", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let windows = NSMenu(title: L("Окно", "Window"))
        main.addItem(withTitle: windows.title, action: nil, keyEquivalent: "").submenu = windows
        windows.addItem(withTitle: L("Показать MacFanOverride", "Show MacFanOverride"), action: #selector(showDetails), keyEquivalent: "").target = self
        windows.addItem(withTitle: L("Закрыть окно", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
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
            self?.prefs.appRules = [:]
            self?.model.revision += 1
        }
        return model
    }

    private func mainController() -> MonitorWindow {
        if let details { return details }
        let controller = MonitorWindow(model: model)
        controller.onClose = { [weak self] in self?.details = nil }
        details = controller
        return controller
    }

    @objc private func showDetails() {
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

    private func refreshDetails() {
        guard details != nil else { return }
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
        assign(\.menuPreview, menuBarReading.title)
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
        showThermals(lastThermalReading, isSample: false)
        model.revision += 1
    }

    @objc private func openSettings() {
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
        controller?.window?.makeKeyAndOrderFront(nil)
    }

    private func markActiveProfile() {
        let active = cooling.activeProfileID
        for row in menu.items {
            guard let id = row.representedObject as? String else { continue }
            if cooling.startingProfileID == id {
                row.state = .mixed
                row.toolTip = cooling.statusText
            } else {
                row.state = active == id ? .on : .off
                row.toolTip = nil
            }
        }
    }

    @objc private func profileFromMenu(_ row: NSMenuItem) {
        guard let id = row.representedObject as? String else { return }
        chooseProfile(id, fromMenu: true)
    }

    private func chooseProfile(_ id: String, fromMenu: Bool, automatic: Bool = false, keepBoost: Bool = false) {
        guard let preset = allPresets.first(where: { $0.id == id }) else { return }
        if !keepBoost { boostReturnID = nil }
        if !automatic, let auto = autoActivatedID {
            // A manual choice wins until the trigger stops matching.
            suppressedTriggerID = auto
            autoActivatedID = nil
        }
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
            refreshDetails()
        }
    }

    /// Targets for the latest version of a preset, with live trend, per-app rule and smoothing.
    private func liveTargets(for preset: CoolingPreset, commit: Bool) -> [Int?] {
        let current = allPresets.first { $0.id == preset.id } ?? preset
        var context = CoolingContext(trendPerMinute: trendPerMinute, lookAheadMinutes: Double(prefs.lookAheadMinutes))
        if current.isAdaptive, prefs.learnPerApp, let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
            let span = Double((fanSamples.compactMap(\.maximum).min() ?? 5349) - (fanSamples.compactMap(\.minimum).max() ?? 1458))
            switch prefs.appRules[app] ?? .auto {
            case .precool: context.setpointOffset = 6
            case .quiet: context.ceiling = (fanSamples.compactMap(\.minimum).max() ?? 1458) + Int(span * 0.45)
            case .max: context.setpointOffset = 20
            case .auto: if (prefs.appStats[app]?.peak ?? 0) >= 85 { context.setpointOffset = 3 }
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

    private func checkTriggers() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastTriggerCheck >= 10 else { return }
        lastTriggerCheck = now
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let hour = Calendar.current.component(.hour, from: Date())
        let source = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let onBattery = source.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? } == kIOPSBatteryPowerValue
        func active(_ trigger: PresetTrigger) -> Bool {
            switch trigger {
            case .xcode: return running.contains("com.apple.dt.Xcode")
            case .night: return hour >= 22 || hour < 8
            case .battery: return onBattery
            }
        }
        let match = store.custom.first { $0.options.triggers.contains(where: active) }
        if let match {
            guard match.id != suppressedTriggerID, match.id != autoActivatedID, boostReturnID == nil else { return }
            if autoActivatedID == nil { autoReturnID = selectedID }
            autoActivatedID = match.id
            chooseProfile(match.id, fromMenu: false, automatic: true)
            if prefs.alertAutoSwitch {
                notify(L("Пресет включён автоматически", "Preset switched on"), match.displayName)
            }
        } else {
            suppressedTriggerID = nil
            if let auto = autoActivatedID {
                autoActivatedID = nil
                if selectedID == auto { chooseProfile(autoReturnID ?? CoolingPreset.adaptiveID, fromMenu: false, automatic: true) }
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
        let recent = cpuSamples.filter { now - $0.time <= 60 }
        if recent.count >= 3 {
            let mt = recent.map(\.time).reduce(0, +) / Double(recent.count)
            let mv = recent.map(\.value).reduce(0, +) / Double(recent.count)
            let num = recent.reduce(0) { $0 + ($1.time - mt) * ($1.value - mv) }
            let den = recent.reduce(0) { $0 + ($1.time - mt) * ($1.time - mt) }
            trendPerMinute = den > 0 ? num / den * 60 : 0
        }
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
            notify(L("Высокая температура", "High temperature"),
                   L("CPU ", "CPU at ") + prefs.temperature(value))
        } else if value < Double(prefs.warnAbove) - 5 {
            hotWarned = false
        }
    }

    /// A fan we drive that reads 0 or nothing for three polls in a row.
    private func checkFans() {
        guard prefs.alertFanFailure, let active = cooling.activeProfileID, active != CoolingPreset.system.id else {
            silentFanReads = 0
            return
        }
        let wanted = shaped?.targets ?? []
        let silent = fanSamples.indices.contains { i in
            (wanted.indices.contains(i) ? wanted[i] : nil) != nil && (fanSamples[i].actual ?? 0) == 0
        }
        silentFanReads = silent ? silentFanReads + 1 : 0
        if silentFanReads >= 3, !fanWarned {
            fanWarned = true
            notify(L("Вентилятор не отвечает", "A fan stopped responding"),
                   L("Проверьте MacFanOverride. Управление можно вернуть macOS.", "Open MacFanOverride. You can hand control back to macOS."))
        } else if silentFanReads == 0 {
            fanWarned = false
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
        prompt.messageText = L("Проверить вентилятор?", "Check fan response?")
        prompt.informativeText = L("Помощник кратко запросит обороты одного вентилятора и проверит возврат в исходный режим. Проверка второго вентилятора выполняется отдельно.", "The helper will briefly request a speed on one fan and verify return to its original mode. Each fan is checked separately.")
        prompt.addButton(withTitle: L("Проверить", "Check fan"))
        prompt.addButton(withTitle: L("Отмена", "Cancel"))
        if let w = details?.window ?? NSApp.keyWindow {
            prompt.beginSheetModal(for: w) { [weak self] response in
                if response == .alertFirstButtonReturn { self?.cooling.qualifyNext(for: requested) }
            }
        }
    }

    private func updateIndicator() {
        guard let button = statusItem?.button else { return }
        let reading = menuBarReading
        syncSpinner(reading.icon == .spin)
        let image = reading.icon == .spin ? (button.image ?? reading.icon.image) : reading.icon.image
        if button.image !== image { button.image = image }
        button.imagePosition = image == nil ? .noImage : (reading.title.isEmpty ? .imageOnly : .imageLeft)
        if button.title != reading.title { button.title = reading.title }
        let help = cooling.startingProfileID != nil ? reading.help + " · " + cooling.statusText : reading.help
        let tooltip = help.isEmpty ? "MacFanOverride" : "MacFanOverride · " + help
        if button.toolTip != tooltip { button.toolTip = tooltip }
        button.setAccessibilityValue(reading.title.isEmpty ? tooltip : reading.title)
    }

    /// Rotates the template rotor at a fraction of the left fan speed; 10 frames per second.
    private func syncSpinner(_ on: Bool) {
        guard on != (spinTimer != nil) else { return }
        spinTimer?.invalidate()
        spinTimer = nil
        guard on else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.spinFrame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        spinTimer = timer
    }

    private func spinFrame() {
        guard let button = statusItem?.button, let base = StatusIcon.templateImage else { return }
        let rpm = Double(fanSamples.first?.actual ?? 0)
        guard rpm > 0 || button.image == nil else { return }
        spinAngle = (spinAngle - rpm / 2000 * 36).truncatingRemainder(dividingBy: 360)
        let angle = spinAngle
        let image = NSImage(size: base.size, flipped: false) { rect in
            let t = NSAffineTransform()
            t.translateX(by: rect.midX, yBy: rect.midY)
            t.rotate(byDegrees: angle)
            t.translateX(by: -rect.midX, yBy: -rect.midY)
            t.concat()
            base.draw(in: rect)
            return true
        }
        image.isTemplate = true
        button.image = image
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
        refreshDetails()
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
            thermalNote = samples.contains(where: { $0.celsius == nil }) || (driveSensor != nil && driveSensor?.celsius == nil) ? L("Прочерк означает, что показание недоступно", "A dash means the reading is unavailable") : nil
        case .waiting:
            thermalNote = L("Чтение датчиков…", "Reading sensors…")
        case .unsupported:
            boardSensors = []
            thermalNote = driveSensor == nil ? L("Для этой модели пока нет проверенных датчиков", "No verified sensors for this model") : nil
        case .stale:
            boardSensors = boardSensors.map(\.missing)
            thermalNote = L("Температуры устарели · ожидание датчиков", "Temperature readings are stale · waiting for sensors")
        }
        sensors = boardSensors
        if let driveSensor { sensors.append(driveSensor) }
        if isSample { recordCPU() }
        if isSample, let id = prefs.statusLayout.sensorID, id != "ssd.internal" {
            recordTemperature(boardSensors.first { $0.id == id }?.celsius, sensorID: id)
        }
        updateIndicator()
        refreshDetails()
    }

    func applicationWillTerminate(_ notification: Notification) {
        cooling.disconnect()
        timer?.invalidate()
        spinTimer?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func willSleep() {
        asleep = true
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
    }

    @objc private func poll() {
        guard !asleep else { return }
        fans.poll()
        thermals.poll()
        drivePoller.poll()
        checkTriggers()
        cooling.tick(presetTargets: { [unowned self] in self.liveTargets(for: $0, commit: true) },
                     visible: details != nil)
    }
}
