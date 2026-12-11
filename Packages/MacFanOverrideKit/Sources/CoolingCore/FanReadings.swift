import Foundation
import Synchronization

public struct FanSample: Sendable, Equatable {
    public let actual: Int?
    public let minimum: Int?
    public let maximum: Int?

    public init(actual: Int?, minimum: Int?, maximum: Int?) {
        self.actual = actual
        if let minimum, let maximum, minimum > maximum {
            self.minimum = nil
            self.maximum = nil
        } else {
            self.minimum = minimum
            self.maximum = maximum
        }
    }

    public static let missing = Self(actual: nil, minimum: nil, maximum: nil)

    private static let sided = Mutex(false)
    /// Whether F0 and F1 map to the left and right fan on this Mac. The app sets it once at launch from the hardware model.
    public static var hasSides: Bool {
        get { sided.withLock { $0 } }
        set { sided.withLock { $0 = newValue } }
    }

    public static func displayName(index: Int) -> String {
        guard hasSides, index < 2 else { return L("Fan ") + String(index + 1) }
        return index == 0 ? L("Left fan") : L("Right fan")
    }

    public func menuTitle(index: Int) -> String {
        let range = "\(minimum.map(String.init) ?? "—")–\(maximum.map(String.init) ?? "—")"
        let id = "F\(index)"
        let name = Self.displayName(index: index) + " · " + id
        return "\(name)    \(actual.map(String.init) ?? "—") RPM    ·    \(range) RPM"
    }
}

public enum FanReadings: Equatable, Sendable {
    case values([FanSample])
    case unavailable
    case waiting
    case stale

    public func valuesForDisplay(previousCount: Int) -> [FanSample] {
        if case .values(let values) = self { return values }
        return Array(repeating: .missing, count: previousCount)
    }

    public func title(previousCount: Int) -> String {
        let values = valuesForDisplay(previousCount: previousCount)
        guard !values.isEmpty else { return self == .waiting ? "… RPM" : "— RPM" }
        return values.map { $0.actual.map(String.init) ?? "—" }.joined(separator: " / ") + " RPM"
    }

    public var note: String? {
        switch self {
        case .waiting: return L("Reading fan speeds…")
        case .stale: return L("Fan readings are stale · waiting for the controller")
        case .unavailable: return L("Fan controller unavailable")
        case .values(let values):
            if values.isEmpty { return L("No fans detected") }
            if values.contains(where: { $0.actual == nil || $0.minimum == nil || $0.maximum == nil }) {
                return L("A dash indicates an unavailable reading")
            }
            return nil
        }
    }
}
