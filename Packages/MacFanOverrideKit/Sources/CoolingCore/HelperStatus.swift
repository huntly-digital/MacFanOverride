/// The privileged helper's registration with macOS, independent of ServiceManagement.
public enum HelperStatus: Equatable, Sendable {
    case notRegistered, enabled, requiresApproval, notFound
}
