import CoolingCore
import ServiceManagement
import Testing

/// The helper's registration state drives the setup button: "Allow in macOS…" or "Connect helper…".
struct HelperStatusMappingChecks {
    @Test func everyServiceStatusMapsToTheSameHelperState() {
        #expect(HelperStatus(.enabled) == .enabled)
        #expect(HelperStatus(.requiresApproval) == .requiresApproval)
        #expect(HelperStatus(.notRegistered) == .notRegistered)
        #expect(HelperStatus(.notFound) == .notFound)
    }
}
