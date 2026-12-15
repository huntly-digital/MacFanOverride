/// Measures how far past forecasts were from what the temperature really did, and turns
/// the recent mean error into a weight for trusting the next forecast. Times are uptime seconds.
public struct ForecastTracker: Equatable, Sendable {
    private static let window = 30.0 * 60
    private static let minimumComparisons = 20

    private struct Pending: Equatable, Sendable { var at: Double, predicted: Double }
    private struct Scored: Equatable, Sendable { var time: Double, error: Double }
    private var pending: [Pending] = []
    private var scored: [Scored] = []

    public init() {}

    /// Stores `predicted` for time `at`, and scores any stored forecasts whose time has come against `actual`.
    public mutating func tick(now: Double, actual: Double, predicted: Double, at: Double) {
        guard now.isFinite, actual.isFinite, predicted.isFinite, at.isFinite else { return }
        scored.removeAll { $0.time < now - Self.window }
        for p in pending where now >= p.at { scored.append(Scored(time: now, error: abs(p.predicted - actual))) }
        pending.removeAll { now >= $0.at }
        pending.append(Pending(at: at, predicted: predicted))
    }

    public var meanError: Double? {
        scored.count >= Self.minimumComparisons ? scored.reduce(0) { $0 + $1.error } / Double(scored.count) : nil
    }

    public var weight: Double {
        guard let e = meanError else { return 0.5 }
        return min(1, max(0, (8 - e) / 6))
    }
}
