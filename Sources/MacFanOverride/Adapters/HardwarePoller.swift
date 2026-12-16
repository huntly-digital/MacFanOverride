import Foundation
import CoolingCore

/// One outstanding driver call per source, even across sleep/wake.
@MainActor
final class HardwarePoller<Value: Sendable> {
    private let queue: DispatchQueue
    private let interval: TimeInterval
    private let maxAge: TimeInterval
    private let read: @Sendable () -> Value
    private let update: (Value) -> Void
    private let stale: Value
    private var inFlight = false
    private var generation = 0
    private var lastStart: TimeInterval?
    private var freshSince: TimeInterval?

    init(_ name: String, interval: TimeInterval, maxAge: TimeInterval, stale: Value,
         read: @escaping @Sendable () -> Value, update: @escaping (Value) -> Void) {
        queue = DispatchQueue(label: "MacFanOverride." + name, qos: .utility)
        self.interval = interval
        self.maxAge = maxAge
        self.stale = stale
        self.read = read
        self.update = update
    }

    func invalidate() {
        generation += 1
        lastStart = nil
        freshSince = nil
        update(stale)
    }

    /// Reads now instead of waiting out the interval, unless a read is already running.
    func pollNow() {
        lastStart = nil
        poll()
    }

    func poll() {
        let now = ProcessInfo.processInfo.systemUptime
        if let since = freshSince, now - since >= maxAge {
            freshSince = nil
            update(stale)
        }
        guard !inFlight, lastStart.map({ now - $0 >= interval - 0.25 }) ?? true else { return }
        inFlight = true
        lastStart = now
        if freshSince == nil { freshSince = now }
        let requestGeneration = generation
        queue.async { [weak self, read] in
            let value = read()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.inFlight = false
                guard requestGeneration == self.generation else { return }
                if ProcessInfo.processInfo.systemUptime - now < self.maxAge {
                    self.freshSince = now
                    self.update(value)
                } else {
                    self.freshSince = nil
                    self.update(self.stale)
                }
            }
        }
    }
}
