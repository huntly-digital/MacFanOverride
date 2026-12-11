import AppKit
import CoolingApp
import CoolingCore
import ServiceManagement

struct LiveClock: AppClock {
    var uptime: Double { ProcessInfo.processInfo.systemUptime }
    var now: Date { Date() }
    func sleep(seconds: Double) async throws { try await Task.sleep(for: .seconds(seconds)) }
}

/// Tracks the last app the user worked in other than this one, for Auto and learning.
@MainActor
final class LiveActivitySource: NSObject, ActivitySource {
    private var last: NSRunningApplication?

    override init() {
        super.init()
        last = Self.other(NSWorkspace.shared.frontmostApplication)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(appActivated), name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    private static func other(_ app: NSRunningApplication?) -> NSRunningApplication? {
        app.flatMap { $0.bundleIdentifier == Bundle.main.bundleIdentifier ? nil : $0 }
    }

    private static func front(_ app: NSRunningApplication?) -> FrontApp? {
        guard let app, let id = app.bundleIdentifier else { return nil }
        return FrontApp(id: id, name: app.localizedName ?? id)
    }

    @objc private func appActivated(_ note: Notification) {
        guard let app = Self.other(note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication) else { return }
        last = app
    }

    var lastApp: FrontApp? { Self.front(last) }
    var frontmost: FrontApp? { Self.front(Self.other(NSWorkspace.shared.frontmostApplication)) }
    func activity() -> Activity { Activity.current(front: last) }
}

@MainActor
final class LiveLoginItem: LoginItem {
    var isEnabled: Bool { SMAppService.mainApp.status == .enabled }
    func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
