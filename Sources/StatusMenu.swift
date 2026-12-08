import AppKit

/// The menu bar item: its title and icon, the fan rows and the profile list.
/// Menu actions still target the app delegate.
@MainActor
final class StatusMenu {
    private(set) var item: NSStatusItem?
    let menu = NSMenu(title: "MacFanOverride")
    private let fanPlaceholder = NSMenuItem()
    private var fanItems: [NSMenuItem] = []
    private var spinTimer: Timer?
    private var spinAngle = 0.0
    private let leftRPM: () -> Int?

    init(leftRPM: @escaping () -> Int?) { self.leftRPM = leftRPM }

    func install() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            button.setAccessibilityLabel("MacFanOverride")
        }
        item.menu = menu
        self.item = item
    }

    func rebuild(presets: [CoolingPreset], target: Monitor) {
        menu.removeAllItems()
        fanItems.removeAll()
        menu.autoenablesItems = false
        menu.addItem(withTitle: L("Показать MacFanOverride", "Show MacFanOverride"), action: #selector(Monitor.showDetails), keyEquivalent: "").target = target
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: L("Доступные вентиляторы", "Available fans")))
        fanPlaceholder.isEnabled = false
        menu.addItem(fanPlaceholder)
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: L("Профили", "Profiles")))
        for preset in presets {
            let row = menu.addItem(withTitle: preset.displayName, action: #selector(Monitor.profileFromMenu(_:)), keyEquivalent: "")
            row.target = target
            row.representedObject = preset.id
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: L("Настройки…", "Settings…"), action: #selector(Monitor.openSettings), keyEquivalent: ",").target = target
        menu.addItem(withTitle: L("Выход", "Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q").target = NSApp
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
            let values = [(L("Сейчас", "Current"), fan.actual), (L("Минимум", "Minimum"), fan.minimum),
                          (L("Максимум", "Maximum"), fan.maximum)]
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
        syncSpinner(reading.icon == .spin)
        let image = reading.icon == .spin ? (button.image ?? reading.icon.image) : reading.icon.image
        if button.image !== image { button.image = image }
        button.imagePosition = image == nil ? .noImage : (reading.title.isEmpty ? .imageOnly : .imageLeft)
        if button.title != reading.title { button.title = reading.title }
        let tooltip = help.isEmpty ? "MacFanOverride" : "MacFanOverride · " + help
        if button.toolTip != tooltip { button.toolTip = tooltip }
        button.setAccessibilityValue(reading.title.isEmpty ? tooltip : reading.title)
    }

    func stop() {
        spinTimer?.invalidate()
        spinTimer = nil
    }

    /// Rotates the template rotor at a fraction of the left fan speed; 10 frames per second.
    private func syncSpinner(_ on: Bool) {
        guard on != (spinTimer != nil) else { return }
        stop()
        guard on else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.spinFrame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        spinTimer = timer
    }

    private func spinFrame() {
        guard let button = item?.button, let base = StatusIcon.templateImage else { return }
        let rpm = Double(leftRPM() ?? 0)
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
}
