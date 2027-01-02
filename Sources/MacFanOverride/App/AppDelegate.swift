import CoolingApp
import AppKit
import SwiftUI
import CoolingCore
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let fanReader: @Sendable () -> FanReadings
    private let driveReader: @Sendable () -> InternalDriveReading
    private let thermalReader: @Sendable (Set<String>?) -> ThermalReadings
    /// Sensors to read on the next pass; nil reads all of them, for the open window.
    private let wantedSensors = OSAllocatedUnfairLock<Set<String>?>(initialState: nil)
    private var windowWasOpen = false
    private lazy var fans = HardwarePoller("fans", interval: 2, maxAge: 4, stale: .stale,
                                           read: fanReader) { [weak self] in self?.receive(fans: $0) }
    private lazy var thermals = HardwarePoller("thermals", interval: 4, maxAge: 6, stale: .stale,
                                              read: { [thermalReader, wantedSensors] in thermalReader(wantedSensors.withLock { $0 }) }) { [weak self] in
                                                  self?.model.ingest(thermals: $0)
                                              }
    private lazy var drivePoller = HardwarePoller("internal-drive", interval: 30, maxAge: 45, stale: .stale,
                                                  read: driveReader) { [weak self] in self?.model.ingest(drive: $0) }
    // Widget data, polled only while the window is open.
    private lazy var powerPoller = HardwarePoller("power", interval: 4, maxAge: 10, stale: PowerReading.none,
                                                  read: { PowerReading.readHardware() }) { [weak self] in self?.model.ingest(power: $0) }
    /// System watts only, for Adaptive's load-jump detection while the window is closed.
    private lazy var systemPowerPoller = HardwarePoller("systemPower", interval: 2, maxAge: 4, stale: PowerReading.none,
                                                        read: { PowerReading.readSystemOnly() }) { [weak self] in self?.model.ingest(power: $0) }
    private let heatSampler = HeatSampler()
    private lazy var heatPoller = HardwarePoller("heat", interval: 4, maxAge: 10, stale: [HeatSource](),
                                                 read: { [heatSampler] in heatSampler.read() }) { [weak self] in self?.model.ingest(heat: $0) }
    private let notifier = LiveNotifier()
    private let activity = LiveActivitySource()
    private let loginItem = LiveLoginItem()
    private let prefs: AppPreferences
    private let store: PresetStore
    private var cooling: CoolingCoordinator { model.cooling }
    private lazy var model: AppModel = makeModel()

    private var helperConnected = false
    private var timer: Timer?
    private var fanSamples: [FanSample] { model.fans }
    var sensors: [SensorReading] { model.sensors }
    var sampledAt: String? { model.sampledAt }
    private var details: MonitorWindow?

    private lazy var status = StatusMenu { [unowned self] in self.fanSamples.first?.actual }
    private lazy var binder = StatusMenuBinder(model: model, menu: status, target: self)
    var statusItem: NSStatusItem? { status.item }
    var menu: NSMenu { status.menu }

    init(reader: @escaping @Sendable () -> FanReadings = { FanReadings.readHardware() },
         thermalReader: @escaping @Sendable (Set<String>?) -> ThermalReadings = { ThermalReadings.readHardware(only: $0) },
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
        notifier.install()
        model.refreshNotificationPermission(ask: true)
        status.install()
        status.makePopoverContent = { [unowned self] in
            let host = NSHostingController(rootView: StatusPopover().environment(self.model).environment(\.shell, self.shell))
            host.sizingOptions = .preferredContentSize
            return host
        }
        status.onPopoverShow = { [weak self] in
            HelperStatusCache.invalidate()
            self?.cooling.refreshStatus()
        }
        syncDockMode()
        configureApplicationMenu()
        model.ingest(fans: .waiting)
        model.ingest(thermals: .waiting)
        binder.onLanguageChange = { [weak self] in self?.configureApplicationMenu() }
        binder.start()
        binder.observe({ $0.prefs.showInDock }) { [weak self] _ in self?.syncDockMode() }
        binder.observe({ $0.prefs.theme }) { [weak self] _ in
            self?.details?.applyTheme()
            self?.status.applyTheme()
        }
        cooling.onActivationFailure = { [weak self] in
            guard let self, self.details?.window?.isVisible != true else { return }
            self.showDetails()
        }
        binder.observe({ $0.qualifyPrompt }) { [weak self] in if $0 != nil { self?.askToQualify() } }
        binder.observe({ $0.checkResult }) { [weak self] in if let result = $0 { self?.show(result) } }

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

    private func receive(fans reading: FanReadings) {
        model.ingest(fans: reading)
        // The owner of a Mac without fans is never asked to allow a helper.
        guard !helperConnected, case .values(let fans) = reading, !fans.isEmpty else { return }
        helperConnected = true
        cooling.connectAtLaunch()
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
        AppModel(prefs: prefs, store: store, cooling: CoolingCoordinator(), notifier: notifier,
                 activity: activity, clock: LiveClock(), loginItem: loginItem)
    }

    private lazy var shell = ShellActions(
        about: { [weak self] in self?.showAbout() },
        openWindow: { [weak self] in
            self?.status.closePopover()
            self?.showDetails()
        },
        openSettings: { [weak self] in
            self?.status.closePopover()
            self?.openSettings()
        })

    private func mainController() -> MonitorWindow {
        if let details { return details }
        let controller = MonitorWindow(model: model, shell: shell)
        controller.onClose = { [weak self] in self?.details = nil }
        details = controller
        return controller
    }

    @objc func showDetails() {
        let controller = mainController()
        if model.screen == .settings { model.screen = .dashboard }
        model.refreshLaunchAtLogin()
        present(controller)
        HelperStatusCache.invalidate()
        cooling.refreshStatus()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if let details, flag { present(details) } else { showDetails() }
        return true
    }

    @objc func openSettings() {
        let controller = mainController()
        model.draft = nil
        model.editingID = nil
        model.screen = .settings
        model.refreshLaunchAtLogin()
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
        // The window shows every sensor: don't leave the ones skipped in the background as dashes until the next poll.
        wantedSensors.withLock { $0 = nil }
        thermals.pollNow()
        windowWasOpen = controller?.window?.isVisible == true
    }

    /// Opens the classic menu; the popover takes a plain click.
    func showStatusMenu() { status.showMenu() }
    func showStatusPopover() { if !status.isPopoverShown { status.togglePopover() } }

    @objc func profileFromMenu(_ row: NSMenuItem) {
        guard let id = row.representedObject as? String else { return }
        if !model.select(profile: id) { showDetails() }
    }

    /// Picks up a permission changed in System Settings when the user comes back.
    func applicationDidBecomeActive(_ notification: Notification) {
        HelperStatusCache.invalidate()
        model.refreshNotificationPermission(ask: false)
    }

    private func askToQualify() {
        if details?.window?.isVisible != true { showDetails() } // Boost in the popover can ask with the window closed
        // With no window to ask in, the check does not run.
        guard let window = details?.window ?? NSApp.keyWindow else { model.confirmQualification(false); return }
        let prompt = NSAlert()
        prompt.messageText = L("Check the fans of this Mac?")
        prompt.informativeText = L("MacFanOverride has not been tested on this model.") + "\n\n"
            + L("The helper runs the fans at about 40 % and 70 % of their range, then returns them to macOS. It takes 1–2 minutes and can be loud. If a fan does not follow or the Mac gets hot, macOS takes over. To stop early, choose System Auto.")
        prompt.addButton(withTitle: L("Check fans"))
        prompt.addButton(withTitle: L("Cancel"))
        prompt.beginSheetModal(for: window) { [weak self] response in
            self?.model.confirmQualification(response == .alertFirstButtonReturn)
        }
    }

    private func show(_ result: AppModel.CheckResult) {
        model.dismissCheckResult()
        if details?.window?.isVisible != true { showDetails() }
        guard let window = details?.window else { return }
        let alert = NSAlert()
        alert.messageText = result.failure == nil ? L("Fan control works on this Mac") : L("The fan check did not pass")
        alert.informativeText = result.failure.map { $0 + "\n\n" + L("Fan control stays off. A report helps us find the cause.") }
            ?? L("The fans held both speeds and returned to macOS. You can use every profile now. A report helps other owners of this model.")
        alert.addButton(withTitle: L("Done"))
        alert.addButton(withTitle: L("Copy report"))
        let report = checkReport(result)
        alert.beginSheetModal(for: window) { response in
            guard response == .alertSecondButtonReturn else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
        }
    }

    /// For a Mac report on GitHub: nothing that identifies the person, and English except for the reason the app shows.
    private func checkReport(_ result: AppModel.CheckResult) -> String {
        let machine = MachineInfo.current
        let app = Bundle.main.infoDictionary
        let limits = model.fans.enumerated().map { "F\($0) \($1.minimum.map(String.init) ?? "?")–\($1.maximum.map(String.init) ?? "?") RPM" }
        return """
            MacFanOverride fan check: \(result.failure == nil ? "passed" : "failed")
            Reason: \(result.failure ?? "-")
            Model: \(machine.identifier), \(machine.model)
            macOS: \(machine.macOS)
            App: \(app?["CFBundleShortVersionString"] as? String ?? "?") (\(app?["CFBundleVersion"] as? String ?? "?")), helper \(cooling.helperBuild ?? "?")
            Fans: \(limits.joined(separator: ", "))
            """
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.willTerminate()
        timer?.invalidate()
        status.stop()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func willSleep() {
        model.willSleep()
        fans.invalidate()
        thermals.invalidate()
        drivePoller.invalidate()
    }

    @objc private func didWake() {
        model.didWake()
        fans.invalidate()
        thermals.invalidate()
        drivePoller.invalidate()
        poll()
    }

    @objc private func poll() {
        guard !model.asleep else { return }
        let windowOpen = details?.window?.isVisible == true
        // The closed window shows nothing else: skip the sensors no rule, alert or menu bar reads.
        let wanted = windowOpen ? nil : model.backgroundSensorIDs
        wantedSensors.withLock { $0 = wanted }
        fans.poll()
        // However the window came back (Dock, Cmd-Tab after Cmd-H), read every sensor now.
        if windowOpen && !windowWasOpen { thermals.pollNow() } else { thermals.poll() }
        windowWasOpen = windowOpen
        drivePoller.poll()
        if windowOpen {
            powerPoller.poll()
            heatPoller.poll()
        } else if model.needsSystemWatts {
            systemPowerPoller.poll()
        }
        model.tick(visible: details != nil || status.isPopoverShown)
    }
}

#if DEBUG
extension AppDelegate {
    /// Writes the main window's content per theme and screen as PNGs, for visual checks; restores the theme after.
    func saveSnapshots(to dir: URL) async {
        showDetails()
        let original = prefs.theme
        for theme in AppTheme.allCases {
            prefs.theme = theme
            let shots: [(AppModel.Screen, SettingsTab?)] = [(.dashboard, nil), (.scenarios, nil)] + SettingsTab.allCases.map { (.settings, $0) }
            for (screen, tab) in shots {
                model.screen = screen
                if let tab { UserDefaults.standard.set(tab.rawValue, forKey: "settingsTab") }
                try? await Task.sleep(for: .seconds(1.5))
                guard let view = details?.window?.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { continue }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: dir.appending(path: "\(theme.rawValue)-\(screen)\(tab.map { "-\($0.rawValue)" } ?? "").png"))
            }
        }
        prefs.theme = original
        model.screen = .dashboard
    }
}
#endif
