import AppKit
import CoolingCore

/// The menu bar item. A click opens the popover; a right or Control-click opens the
/// classic menu with fan rows and profiles. Menu actions still target the app delegate.
@MainActor
final class StatusMenu: NSObject, NSPopoverDelegate {
    private(set) var item: NSStatusItem?
    let menu = NSMenu(title: "MacFanOverride")
    private let fanPlaceholder = NSMenuItem()
    private var fanItems: [NSMenuItem] = []
    private let popover = NSPopover()
    private let leftRPM: () -> Int?
    private var spinner: CALayer?
    private var spinSpeed: Float = 0
    private var appearanceWatch: NSKeyValueObservation?
    /// Clicks in other apps: `.transient` misses them when macOS declined to activate this app.
    private var outsideClicks: Any?
    /// Built on the first click so the SwiftUI model is created only when needed.
    var makePopoverContent: () -> NSViewController = { NSViewController() }
    var onPopoverShow: () -> Void = {}
    var isPopoverShown: Bool { popover.isShown }

    init(leftRPM: @escaping () -> Int?) {
        self.leftRPM = leftRPM
        super.init()
        popover.behavior = .transient
        applyTheme()
        popover.hasFullSizeContent = true
        popover.delegate = self
    }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            button.setAccessibilityLabel("MacFanOverride")
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        self.item = item
    }

    @objc private func clicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true { showMenu() } else { togglePopover() }
    }

    func showMenu() {
        popover.performClose(nil)
        item?.menu = menu
        item?.button?.performClick(nil)
        item?.menu = nil
    }

    func togglePopover() {
        guard let button = item?.button else { return }
        if popover.isShown { popover.performClose(nil); return }
        if popover.contentViewController == nil { popover.contentViewController = makePopoverContent() }
        onPopoverShow()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        button.highlight(true)
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePopover() }
        }
    }

    func closePopover() { popover.performClose(nil) }

    func applyTheme() { popover.appearance = NSAppearance(named: AppPreferences.shared.theme.isLight ? .aqua : .darkAqua) }

    nonisolated func popoverDidClose(_ notification: Notification) {
        MainActor.assumeIsolated {
            // A late close of a popover that was opened again keeps the new one working.
            guard !popover.isShown else { return }
            item?.button?.highlight(false)
            if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
            outsideClicks = nil
            // A kept view would re-render on every reading while nobody sees it.
            popover.contentViewController = nil
        }
    }

    func rebuild(presets: [CoolingPreset], target: AnyObject) {
        menu.removeAllItems()
        fanItems.removeAll()
        menu.autoenablesItems = false
        menu.addItem(withTitle: L("Show MacFanOverride"), action: #selector(AppDelegate.showDetails), keyEquivalent: "").target = target
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: L("Available fans")))
        fanPlaceholder.isEnabled = false
        menu.addItem(fanPlaceholder)
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: L("Profiles")))
        for preset in presets {
            let row = menu.addItem(withTitle: preset.displayName, action: #selector(AppDelegate.profileFromMenu(_:)), keyEquivalent: "")
            row.target = target
            row.representedObject = preset.id
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Settings…"), action: #selector(AppDelegate.openSettings), keyEquivalent: ",").target = target
        menu.addItem(withTitle: L("Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
    }

    func showFans(_ samples: [FanSample], note: String?) {
        fanPlaceholder.isHidden = !samples.isEmpty
        fanPlaceholder.title = samples.isEmpty ? (note ?? "") : ""
        while fanItems.count > samples.count { menu.removeItem(fanItems.removeLast()) }
        for (index, fan) in samples.enumerated() {
            let name = FanSample.displayName(index: index)
            if index == fanItems.count {
                let row = NSMenuItem()
                let details = NSMenu(title: name)
                details.autoenablesItems = false
                for _ in 0..<3 {
                    details.addItem(withTitle: "", action: nil, keyEquivalent: "").isEnabled = false
                }
                row.submenu = details
                menu.insertItem(row, at: menu.index(of: fanPlaceholder))
                fanItems.append(row)
            }
            let row = fanItems[index]
            let title = "\(name) — \(fan.actual.map(String.init) ?? "—") RPM"
            if row.title != title { row.title = title }
            row.toolTip = note
            let values = [(L("Current"), fan.actual), (L("Minimum"), fan.minimum),
                          (L("Maximum"), fan.maximum)]
            for (detail, value) in zip(row.submenu?.items ?? [], values) {
                let text = "\(value.0)    \(value.1.map(String.init) ?? "—") RPM"
                if detail.title != text { detail.title = text }
            }
        }
    }

    func markProfiles(active: String?, starting: String?, startingNote: String) {
        for row in menu.items {
            guard let id = row.representedObject as? String else { continue }
            if starting == id {
                row.state = .mixed
                row.toolTip = startingNote
            } else {
                row.state = active == id ? .on : .off
                row.toolTip = nil
            }
        }
    }

    func show(_ reading: MenuBarReading, help: String) {
        guard let button = item?.button else { return }
        let spin = reading.icon == .spin
        let image = spin ? Self.placeholder : reading.icon.image
        if button.image !== image { button.image = image }
        let position: NSControl.ImagePosition = image == nil ? .noImage : (reading.title.isEmpty ? .imageOnly : .imageLeft)
        // Any write, even of the same value, redraws the menu bar copies of the item.
        if button.imagePosition != position { button.imagePosition = position }
        if button.title != reading.title { button.title = reading.title }
        syncSpinner(spin)
        let tooltip = help.isEmpty ? "MacFanOverride" : "MacFanOverride · " + help
        if button.toolTip != tooltip { button.toolTip = tooltip }
        button.setAccessibilityValue(reading.title.isEmpty ? tooltip : reading.title)
    }

    func stop() {
        spinner?.removeFromSuperlayer()
        spinner = nil
        appearanceWatch = nil
    }

    /// Keeps the button's image slot while the rotor layer draws on top of it.
    private static let placeholder: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18))
        image.isTemplate = true
        return image
    }()

    /// Turns the template rotor at half the left fan's revolutions per second.
    /// Core Animation runs it, so the app is not woken for frames.
    private func syncSpinner(_ on: Bool) {
        guard on, let button = item?.button, let template = StatusIcon.templateImage,
              let cell = button.cell else { stop(); return }
        button.layoutSubtreeIfNeeded()
        let slot = cell.imageRect(forBounds: button.bounds)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if spinner == nil {
            button.wantsLayer = true
            let layer = CALayer()
            let mask = CALayer()
            mask.contents = template
            mask.contentsGravity = .resizeAspect
            layer.mask = mask
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = 1
            spin.repeatCount = .infinity
            spin.isRemovedOnCompletion = false
            layer.speed = 0
            spinSpeed = 0
            layer.add(spin, forKey: "spin")
            button.layer?.addSublayer(layer)
            spinner = layer
            appearanceWatch = button.observe(\.effectiveAppearance) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.tintSpinner() }
            }
            tintSpinner()
        }
        if let spinner {
            spinner.frame = slot
            spinner.mask?.frame = spinner.bounds
            spinner.contentsScale = button.window?.backingScaleFactor ?? 2
            spinner.mask?.contentsScale = spinner.contentsScale
        }
        CATransaction.commit()
        let target = spinRate(rpm: Double(leftRPM() ?? 0))
        guard let spinner, abs(target - spinSpeed) > 0.02 || (target == 0) != (spinSpeed == 0) else { return }
        let now = CACurrentMediaTime()
        let local = spinner.convertTime(now, from: nil)
        spinner.speed = target
        spinner.timeOffset = local
        spinner.beginTime = now
        spinSpeed = target
    }

    private func tintSpinner() {
        guard let button = item?.button, let spinner else { return }
        var color = NSColor.labelColor.cgColor
        button.effectiveAppearance.performAsCurrentDrawingAppearance { color = NSColor.labelColor.cgColor }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spinner.backgroundColor = color
        CATransaction.commit()
    }
}
