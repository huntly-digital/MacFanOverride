/// The privileged helper's registration with macOS, independent of ServiceManagement.
public enum HelperStatus: Equatable, Sendable {
    case notRegistered, enabled, requiresApproval, notFound
    /// A state newer than this build; treated like no answer, never as a missing helper.
    case unknown
}
