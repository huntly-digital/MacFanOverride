import CoolingCore
import Foundation
import ServiceManagement

extension CoolingClient: CoolingChannel {}

/// The last SMAppService.status answer. Coming back to the app or opening its UI drops it, so a helper
/// switched off in System Settings shows at once instead of after the 30 s the enabled answer is kept.
@MainActor enum HelperStatusCache {
    static var answer: (status: HelperStatus, at: TimeInterval)?
    static func invalidate() { answer = nil }
}

extension CoolingCoordinator {
    convenience init() {
        let service = CoolingClient.service
        let installedBuild = CoolingClient.installedHelperBuild
        // SMAppService.status is a synchronous call into backgroundtaskmanagementd (~17 ms of a blocked main
        // thread), and the UI reads it dozens of times per poll. While the helper is enabled it rarely changes:
        // ask every 30 s; while waiting for approval, every second. (Re)registering drops the cached answer.
        let status = {
            let now = ProcessInfo.processInfo.systemUptime
            if let cached = HelperStatusCache.answer, now - cached.at < (cached.status == .enabled ? 30 : 1) { return cached.status }
            let fresh = HelperStatus(service.status)
            HelperStatusCache.answer = (fresh, now)
            return fresh
        }
        self.init(channel: CoolingClient(), controlAvailable: installedBuild != nil,
                  serviceStatus: status, register: { HelperStatusCache.invalidate(); try service.register() },
                  expectedHelperBuild: installedBuild,
                  refreshRegistration: {
                      HelperStatusCache.invalidate()
                      try await CoolingClient.refreshRegistration()
                      HelperStatusCache.invalidate()
                  },
                  openSettings: { SMAppService.openSystemSettingsLoginItems() })
    }
}
