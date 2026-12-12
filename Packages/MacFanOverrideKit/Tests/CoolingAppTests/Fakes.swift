import CoolingApp
import CoolingContract
import CoolingCore
import Foundation
import Testing

/// The build the fake helper reports and the app expects, as in an installed copy.
private let helperBuild = "1"

/// Answers every call at once: status automatic, apply manual with lease "L", release automatic.
actor ScriptedChannel: CoolingChannel {
    private let fanCount: Int
    private let qualified: [Int]
    private(set) var qualifyCalls: [Int] = []
    private var rejecting = false
    private var settling = false
    private(set) var applied: [[Int?]] = []
    private(set) var releases = 0
    private let disconnectCount = Locked(0)
    nonisolated var disconnects: Int { disconnectCount.value }

    init(fans: Int = 2, qualified: [Int]? = nil) {
        fanCount = fans
        self.qualified = qualified ?? Array(0..<fans)
    }

    func rejectApplies() { rejecting = true }
    /// From now on the fans never reach their targets, so every live session stays "starting".
    func holdStarting() { settling = true }

    /// The helper ends the session when the connection drops, so `disconnect` clears it too.
    private let live = Locked<(targets: [Int?], lease: String)?>(nil)

    private func reply(_ state: String, targets: [Int?]? = nil, lease: String? = nil, issue: CoolingIssue? = nil) -> CoolingReply {
        let wanted = targets ?? Array(repeating: nil, count: fanCount)
        let fans = wanted.enumerated().map { i, rpm in
            CoolingFan(index: i, mode: rpm == nil ? 0 : 1, target: rpm ?? 0, actual: 1500, minimum: 1000, maximum: 5500)
        }
        return CoolingReply(state: state, message: state, lease: lease, fans: fans,
                            verified: wanted.indices.filter { wanted[$0] != nil }, qualified: qualified,
                            helperBuild: helperBuild, issue: issue)
    }

    /// Echoes the live session (as the helper does), or automatic when there is none.
    private func current() -> CoolingReply {
        guard let live = live.value else { return reply("automatic") }
        return reply(settling ? "starting" : "confirmed", targets: live.targets, lease: live.lease)
    }

    func status() async throws -> CoolingReply { current() }
    func qualify(fan: Int) async throws -> CoolingReply {
        qualifyCalls.append(fan)
        return reply("automatic")
    }
    func apply(_ targets: [Int?], lease: String?) async throws -> CoolingReply {
        applied.append(targets)
        if rejecting { return reply("rejected", issue: .targetRejected) }
        live.withLock { $0 = (targets, "L") }
        return current()
    }
    func heartbeat(lease: String) async throws -> CoolingReply { current() }
    func release(lease: String) async throws -> CoolingReply {
        releases += 1
        live.withLock { $0 = nil }
        return reply("automatic")
    }
    nonisolated func disconnect() {
        disconnectCount.withLock { $0 += 1 }
        live.withLock { $0 = nil }
    }
}

/// Minimal lock box; the test target avoids `Synchronization` availability fuss.
final class Locked<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value { lock.withLock { stored } }
    func withLock<R>(_ body: (inout Value) -> R) -> R { lock.withLock { body(&stored) } }
}

final class ManualClock: AppClock, @unchecked Sendable {
    private struct Sleeper { let deadline: Double; let continuation: CheckedContinuation<Void, Error> }
    private struct State {
        var time = 1000.0
        var nextID = 0
        var sleepers: [Int: Sleeper] = [:]
        var cancelled: Set<Int> = []
    }
    private let state = Locked(State())
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    var uptime: Double { state.value.time }
    var now: Date { base.addingTimeInterval(uptime - 1000) }

    var pendingSleepers: Int { state.value.sleepers.count }

    func sleep(seconds: Double) async throws {
        // The deadline counts from the call, so an `advance` racing the registration cannot lose it.
        let (id, deadline) = state.withLock { s -> (Int, Double) in s.nextID += 1; return (s.nextID, s.time + seconds) }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                var due = false
                let early = state.withLock { s -> Bool in
                    if s.cancelled.remove(id) != nil || Task.isCancelled { return true }
                    if deadline <= s.time { due = true; return false }
                    s.sleepers[id] = Sleeper(deadline: deadline, continuation: continuation)
                    return false
                }
                if early { continuation.resume(throwing: CancellationError()) } else if due { continuation.resume() }
            }
        } onCancel: {
            let sleeper = state.withLock { s -> Sleeper? in
                if let sleeper = s.sleepers.removeValue(forKey: id) { return sleeper }
                s.cancelled.insert(id)
                return nil
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves time forward, wakes every sleeper whose deadline passed, then lets the woken tasks run.
    @MainActor func advance(by seconds: Double) async {
        let due = state.withLock { s -> [Sleeper] in
            s.time += seconds
            let ids = s.sleepers.filter { $0.value.deadline <= s.time }.map(\.key)
            return ids.compactMap { s.sleepers.removeValue(forKey: $0) }
        }
        due.forEach { $0.continuation.resume() }
        for _ in 0..<10 { await Task.yield() }
    }
}

final class FakeNotifier: Notifier, @unchecked Sendable {
    private let box = Locked<[(title: String, body: String)]>([])
    var posts: [(title: String, body: String)] { box.value }
    var blocked = false
    func post(title: String, body: String) { box.withLock { $0.append((title, body)) } }
    func isBlocked(asking: Bool) async -> Bool { blocked }
}

@MainActor final class FakeActivity: ActivitySource {
    var lastApp: FrontApp?
    var frontmost: FrontApp?
    var current = Activity()
    private(set) var activityCalls = 0
    func activity() -> Activity { activityCalls += 1; return current }
}

@MainActor final class FakeLoginItem: LoginItem {
    var isEnabled: Bool
    var failNext: Error?
    init(isEnabled: Bool = false) { self.isEnabled = isEnabled }
    func set(_ on: Bool) throws {
        if let error = failNext { failNext = nil; throw error }
        isEnabled = on
    }
}

@MainActor func makeModel(fans: Int = 2, qualified: [Int]? = nil, loginItem: FakeLoginItem = FakeLoginItem()) -> (AppModel, ScriptedChannel, FakeNotifier, FakeActivity, ManualClock) {
    let channel = ScriptedChannel(fans: fans, qualified: qualified)
    let notifier = FakeNotifier()
    let activity = FakeActivity()
    let clock = ManualClock()
    let cooling = CoolingCoordinator(channel: channel, controlAvailable: true, serviceStatus: { .enabled },
                                     register: {}, expectedHelperBuild: helperBuild, now: { clock.uptime })
    let defaults = UserDefaults(suiteName: "test-" + UUID().uuidString)!
    let model = AppModel(prefs: AppPreferences(defaults: defaults), store: PresetStore(defaults: defaults), cooling: cooling,
                         notifier: notifier, activity: activity, clock: clock, loginItem: loginItem)
    return (model, channel, notifier, activity, clock)
}

@MainActor func waitUntil(_ condition: () -> Bool) async {
    for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 5_000_000) }
}

/// Delivers the helper's status reply: until it arrives, no profile is accepted.
@MainActor func connect(_ model: AppModel) async {
    model.cooling.refreshStatus()
    await waitUntil { model.activeID == CoolingPreset.system.id }
    #expect(model.activeID == CoolingPreset.system.id)
}

/// Waits until the helper's latest command carries `targets`.
@MainActor func waitForApply(_ targets: [Int?], on channel: ScriptedChannel) async {
    for _ in 0..<200 where await channel.applied.last != targets { try? await Task.sleep(nanoseconds: 5_000_000) }
    #expect(await channel.applied.last == targets)
}

let twoFans = FanReadings.values([FanSample(actual: 1500, minimum: 1000, maximum: 5500),
                                  FanSample(actual: 1500, minimum: 1000, maximum: 5500)])

func cpu(_ celsius: Double) -> ThermalReadings {
    .values([SensorReading(id: "cpu.average", label: "CPU", celsius: celsius)], Date())
}

func customPreset(name: String = "Custom", triggers: [PresetTrigger] = []) -> CoolingPreset {
    var options = PresetOptions()
    options.triggers = triggers
    return CoolingPreset(name: name, rules: [.fixed(rpm: 2900), .fixed(rpm: 2900)], options: options)
}
