import Foundation

/// Switches to a custom preset while its trigger matches and returns afterwards.
public struct ProfileTriggers: Sendable {
    public init() {}

    public enum Decision: Equatable, Sendable { case none, activate(String), restore(String) }

    private(set) var autoActivatedID: String?
    private var returnID: String?
    private var suppressedID: String?
    /// A match that could not be applied yet. A manual choice suppresses it like an active one.
    public var waitingID: String?

    /// A manual choice wins until the trigger stops matching.
    public mutating func manualChoice() {
        guard let auto = waitingID ?? autoActivatedID else { return }
        suppressedID = auto
        autoActivatedID = nil
        waitingID = nil
    }

    public mutating func evaluate(match: String?, selected: String, boosting: Bool) -> Decision {
        waitingID = nil
        if let match {
            guard match != suppressedID, match != autoActivatedID, !boosting else { return .none }
            if autoActivatedID == nil { returnID = selected }
            autoActivatedID = match
            return .activate(match)
        }
        suppressedID = nil
        guard let auto = autoActivatedID else { return .none }
        autoActivatedID = nil
        return selected == auto ? .restore(returnID ?? CoolingPreset.adaptiveID) : .none
    }
}

/// Warns once when a driven fan reads 0 or nothing for three polls in a row.
public struct FanWatchdog: Sendable {
    public init() {}

    private var silentReads = 0
    private var warned = false

    public mutating func observe(silent: Bool, watching: Bool) -> Bool {
        guard watching else { silentReads = 0; return false }
        silentReads = silent ? silentReads + 1 : 0
        if silentReads >= 3, !warned {
            warned = true
            return true
        }
        if silentReads == 0 { warned = false }
        return false
    }
}

/// Least-squares slope in degrees per minute, or nil with fewer than three samples.
public func temperatureSlopePerMinute(_ samples: [(time: Double, value: Double)]) -> Double? {
    guard samples.count >= 3 else { return nil }
    let count = Double(samples.count)
    let mt = samples.map(\.time).reduce(0, +) / count
    let mv = samples.map(\.value).reduce(0, +) / count
    let num = samples.reduce(0) { $0 + ($1.time - mt) * ($1.value - mv) }
    let den = samples.reduce(0) { $0 + ($1.time - mt) * ($1.time - mt) }
    return den > 0 ? num / den * 60 : 0
}
