import CoolingCore
import Foundation

/// An app in the foreground, by bundle identifier.
public struct FrontApp: Equatable, Sendable {
    public let id: String
    public let name: String
    public init(id: String, name: String) { (self.id, self.name) = (id, name) }
}

@MainActor public protocol ActivitySource: AnyObject {
    /// Last app other than this one (Auto, learning toast).
    var lastApp: FrontApp? { get }
    /// nil while this app is in front (per-app stats).
    var frontmost: FrontApp? { get }
    func activity() -> Activity
}

public protocol Notifier: Sendable {
    func post(title: String, body: String)
    func isBlocked(asking: Bool) async -> Bool
}

public protocol AppClock: Sendable {
    /// Monotonic seconds.
    var uptime: Double { get }
    var now: Date { get }
    /// Throws on cancellation.
    func sleep(seconds: Double) async throws
}

@MainActor public protocol LoginItem: AnyObject {
    var isEnabled: Bool { get }
    func set(_ on: Bool) throws
}
