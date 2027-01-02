import CoolingApp
import CoolingContract
import CoolingCore
import Foundation
import Testing

/// The build the fake helper reports and the app expects, as in an installed copy.
private let helperBuild = "1"

/// Answers every call at once and behaves like the helper: a session is "starting" while a driven fan misses its
/// target, and after 30 s of that it ends with `rampTimeout` and the fans go back to macOS.
actor ScriptedChannel: CoolingChannel {
    private struct State {
        var live: (targets: [Int?], lease: String, startingSince: Double?)?
        var failure: (issue: CoolingIssue, targets: [Int?], actual: [Int?], at: Double)?
    }
    private let fanCount: Int
    private let qualified: [Int]
    private let now: @Sendable () -> Double
    private(set) var qualifyCalls: [Int] = []
    /// As on a Mac outside the tested list: no profile before the fans pass their check.
    private var check: FanCheck?
    private var rejecting = false
    private var overheated = false
    private var held: [Int: Int] = [:]
    private(set) var applied: [[Int?]] = []
    private(set) var lowPowers: [Bool] = []
    private(set) var releases = 0
    private let disconnectCount = Locked(0)
    nonisolated var disconnects: Int { disconnectCount.value }
    /// The helper ends the session when the connection drops, so `disconnect` clears it too.
    private let state = Locked(State())

    init(fans: Int = 2, qualified: [Int]? = nil, untested: Bool = false, now: @escaping @Sendable () -> Double) {
        fanCount = fans
        self.untested = untested
        check = untested ? .needed : nil
        self.qualified = qualified ?? (untested ? [] : Array(0..<fans))
        self.now = now
    }

    private let untested: Bool
    func endCheck(passed: Bool) { check = passed ? nil : .needed }
    func rejectApplies() { rejecting = true }
    /// Fans that keep this RPM whatever their target; the others follow it at once.
    func hold(_ speeds: [Int: Int]) { held = speeds }
    /// The helper ends a live session over the thermal limit and refuses a new one until the heat passes.
    func overheat(_ on: Bool = true) { overheated = on }
    /// The helper's own die reads fail once and it ends the live session.
    func glitchSensors() { glitch = true }
    private var glitch = false
    /// The next applies and heartbeats get no answer in time, as from a helper starved of CPU.
    func dropReplies(_ count: Int) { dropped = count }
    private var dropped = 0
    private func answer() throws {
        guard dropped > 0 else { return }
        dropped -= 1
        throw CoolingFailure.reason("The helper did not respond in time.")
    }

    private func reply(_ state: String, targets: [Int?]? = nil, lease: String? = nil, issue: CoolingIssue? = nil) -> CoolingReply {
        let wanted = targets ?? Array(repeating: nil, count: fanCount)
        let fans = wanted.enumerated().map { i, rpm in
            CoolingFan(index: i, mode: rpm == nil ? 0 : 1, target: rpm ?? 0, actual: held[i] ?? rpm ?? 1500, minimum: 1000, maximum: 5500)
        }
        var result = CoolingReply(state: state, message: state, lease: lease, fans: fans,
                                  verified: wanted.indices.filter { wanted[$0] != nil }, qualified: qualified,
                                  helperBuild: helperBuild, issue: issue)
        guard untested else { return result }
        (result.fanCheck, result.pairedControl) = (check, check == nil)
        result.systemControlConfirmed = state == "automatic"
        return result
    }

    /// The live session, the failure that ended it, or automatic when there is neither.
    private func current() -> CoolingReply {
        let time = now()
        state.withLock { s in
            guard let live = s.live else { return }
            let actual = live.targets.indices.map { held[$0] ?? live.targets[$0] }
            let since = actual == live.targets ? nil : live.startingSince ?? time
            s.live?.startingSince = since
            let timedOut = since.map { time - $0 >= 30 } ?? false
            guard timedOut || overheated || glitch else { return }
            s.live = nil
            s.failure = (overheated ? .thermalLimit : glitch ? .invalidTemperature : .rampTimeout, live.targets, actual, time)
        }
        glitch = false
        let now = state.value
        if let failure = now.failure {
            // macOS control is confirmed about 8 s after the failure; the helper repeats the failure all along.
            var result = reply(time - failure.at >= 8 ? "rejected" : "recovery", issue: failure.issue)
            (result.failedTargets, result.failedActual) = (failure.targets, failure.actual)
            // As the real helper: the evidence carries the controller kind, and the rejection that macOS took over.
            result.pairedControl = true
            result.systemControlConfirmed = result.state == "rejected"
            return result
        }
        if check == .running { return reply("starting", targets: Array(repeating: 2200, count: fanCount), lease: "check") }
        guard let live = now.live else { return reply("automatic") }
        return reply(live.startingSince == nil ? "confirmed" : "starting", targets: live.targets, lease: live.lease)
    }

    func status() async throws -> CoolingReply { current() }
    func qualify(fan: Int) async throws -> CoolingReply {
        qualifyCalls.append(fan)
        guard untested else { return reply("automatic") }
        check = .running
        return current()
    }
    func apply(_ targets: [Int?], lease: String?, lowPower: Bool) async throws -> CoolingReply {
        try answer()
        applied.append(targets)
        lowPowers.append(lowPower)
        if rejecting { return reply("rejected", issue: .targetRejected) }
        state.withLock { $0 = State(live: (targets, lease ?? UUID().uuidString, $0.live?.startingSince)) }
        return current()
    }
    func heartbeat(lease: String) async throws -> CoolingReply {
        try answer()
        return current()
    }
    func release(lease: String) async throws -> CoolingReply {
        releases += 1
        state.withLock { $0 = State() }
        return reply("automatic")
    }
    nonisolated func disconnect() {
        disconnectCount.withLock { $0 += 1 }
        state.withLock { $0 = State() }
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

@MainActor func makeModel(fans: Int = 2, qualified: [Int]? = nil, untested: Bool = false, loginItem: FakeLoginItem = FakeLoginItem(), defaults saved: UserDefaults? = nil) -> (AppModel, ScriptedChannel, FakeNotifier, FakeActivity, ManualClock) {
    let clock = ManualClock()
    let channel = ScriptedChannel(fans: fans, qualified: qualified, untested: untested, now: { clock.uptime })
    let notifier = FakeNotifier()
    let activity = FakeActivity()
    let cooling = CoolingCoordinator(channel: channel, controlAvailable: true, serviceStatus: { .enabled },
                                     register: {}, expectedHelperBuild: helperBuild, now: { clock.uptime })
    let defaults = saved ?? UserDefaults(suiteName: "test-" + UUID().uuidString)!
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
