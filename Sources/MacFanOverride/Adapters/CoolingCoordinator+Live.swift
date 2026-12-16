import CoolingCore
import Foundation
import ServiceManagement

extension CoolingClient: CoolingChannel {}

extension CoolingCoordinator {
    convenience init() {
        let service = CoolingClient.service
        let installedBuild = CoolingClient.installedHelperBuild
        // SMAppService.status is a synchronous call into backgroundtaskmanagementd (~17 ms of a blocked main
        // thread), and the UI reads it dozens of times per poll. While the helper is enabled it rarely changes:
        // ask every 30 s; while waiting for approval, every second. (Re)registering drops the cached answer.
        var cached: (status: HelperStatus, at: TimeInterval)?
        let status = {
            let now = ProcessInfo.processInfo.systemUptime
            if let cached, now - cached.at < (cached.status == .enabled ? 30 : 1) { return cached.status }
            let fresh = HelperStatus(service.status)
            cached = (fresh, now)
            return fresh
        }
        self.init(channel: CoolingClient(), controlAvailable: installedBuild != nil,
                  serviceStatus: status, register: { cached = nil; try service.register() },
                  expectedHelperBuild: installedBuild,
                  refreshRegistration: { cached = nil; try await CoolingClient.refreshRegistration(); cached = nil },
                  openSettings: { SMAppService.openSystemSettingsLoginItems() })
    }
}
