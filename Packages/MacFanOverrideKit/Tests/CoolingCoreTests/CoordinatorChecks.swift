import Foundation
import Testing
import CoolingContract
@testable import CoolingCore

private actor FakeChannel: CoolingChannel {
    enum Call: Equatable {
        case status, qualify(Int), apply([Int?], String?), heartbeat(String), release(String)
    }
    private var calls: [(Call, CheckedContinuation<CoolingReply, Error>)] = []
    nonisolated func disconnect() {}
    private func submit(_ call: Call) async throws -> CoolingReply {
        try await withCheckedThrowingContinuation { calls.append((call, $0)) }
    }
    func status() async throws -> CoolingReply { try await submit(.status) }
    func qualify(fan: Int) async throws -> CoolingReply { try await submit(.qualify(fan)) }
    func apply(_ targets: [Int?], lease: String?, lowPower: Bool) async throws -> CoolingReply { try await submit(.apply(targets, lease)) }
    func heartbeat(lease: String) async throws -> CoolingReply { try await submit(.heartbeat(lease)) }
    func release(lease: String) async throws -> CoolingReply { try await submit(.release(lease)) }
    func expect(_ call: Call) async throws {
        for _ in 0..<200 {
            if let first = calls.first { precondition(first.0 == call, "expected \(call), got \(first.0)"); return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        fatalError("Missing \(call)")
    }
    func respond(_ call: Call, _ reply: CoolingReply) async throws {
        try await expect(call)
        calls.removeFirst().1.resume(returning: reply)
    }
    func hasNoCall() -> Bool { calls.isEmpty }
}

@Suite(.serialized) struct CoordinatorChecks {
    static func sample(_ state: String = "automatic", targets: [Int?] = [nil, nil], token: String? = nil,
                       qualified: [Int] = [0, 1]) -> CoolingReply {
        let fans = targets.enumerated().map { i, rpm in
            CoolingFan(index: i, mode: rpm == nil ? 0 : 1, target: rpm ?? 0, actual: 1500, minimum: 1000, maximum: 5500)
        }
        return CoolingReply(state: state, message: state, lease: token, fans: fans,
                            verified: targets.indices.filter { targets[$0] != nil }, qualified: qualified)
    }
    @MainActor static func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<200 {
            if predicate() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        fatalError("State transition timed out")
    }

    @Test @MainActor static func checkManualRefusal() async throws {
        let fake = FakeChannel()
        var time = 0.0, failures = 0, updates = 0
        let coordinator = CoolingCoordinator(channel: fake, controlAvailable: true, serviceStatus: { .enabled },
                                              register: { fatalError("Unexpected registration") }, now: { time })
        coordinator.onActivationFailure = { failures += 1 }
        coordinator.onChange = { updates += 1 }
        let left = CoolingPreset(name: "Left", rules: [.fixed(rpm: 2900), .system])
        let right = CoolingPreset(name: "Right", rules: [.system, .fixed(rpm: 2900)])
        // Recorded diagnostic and ownership modes; sample RPM values are test fixtures.
        let data = Data("""
        {"state":"unverifiedHardware","message":"Контроллер отклонил обычный переход в ручной режим. Исходное владение подтверждено.",
         "qualified":[],"verified":[],"fans":[
            {"index":0,"mode":3,"target":0,"actual":0,"minimum":1350,"maximum":5349},
            {"index":1,"mode":3,"target":0,"actual":0,"minimum":1350,"maximum":5500}]}
        """.utf8)
        let legacy = try JSONDecoder().decode(CoolingReply.self, from: data)
        precondition(legacy.manualUnavailable == nil)
        precondition(coordinator.activate(.turbo) { fatalError("Read manual targets before checking eligibility") })
        try await fake.respond(.status, legacy)
        try await wait { failures == 1 && coordinator.action(for: .turbo) == .unavailable }
        precondition(coordinator.activeProfileID == CoolingPreset.system.id)
        precondition(coordinator.statusText(for: .turbo).contains(CoolingPreset.turbo.displayName))
        precondition(coordinator.statusText(for: .turbo).contains("F0") && coordinator.statusText(for: .turbo).contains("macOS"))
        precondition(coordinator.action(for: left) == .unavailable && coordinator.action(for: right) == .qualify)
        precondition(!coordinator.needsSetup && coordinator.action(for: .system) == .activate)
        precondition(!coordinator.activate(.turbo) { fatalError("Read targets for unavailable Turbo") })
        coordinator.qualifyNext(for: .turbo)
        coordinator.qualifyNext(for: left)
        coordinator.qualifyNext()
        var empty = await fake.hasNoCall()
        precondition(empty)

        precondition(coordinator.activate(.system) { [] })
        let beforeRefresh = updates
        try await fake.respond(.status, sample("unverifiedHardware", qualified: []))
        try await wait { updates > beforeRefresh && coordinator.activeProfileID == CoolingPreset.system.id }
        precondition(coordinator.action(for: left) == .unavailable)
        time += 22
        precondition(coordinator.activeProfileID == nil && !coordinator.statusText(for: .turbo).contains("macOS"))
        // A modern helper explicitly identifies which fan is unavailable. Hardware with other
        // capabilities can still use the qualified side. A missing snapshot cannot confirm Auto.
        var modern = sample("automatic", qualified: [0])
        modern.manualUnavailable = [1]
        modern.fans = []
        coordinator.refreshStatus()
        try await fake.respond(.status, modern)
        try await wait { coordinator.action(for: right) == .unavailable }
        precondition(coordinator.action(for: left) == .activate && coordinator.activeProfileID == nil)
        precondition(!coordinator.activate(right) { fatalError("Manual route for rejected F1") })
        var healthy = sample()
        healthy.manualUnavailable = []
        coordinator.refreshStatus()
        try await fake.respond(.status, healthy)
        try await wait { coordinator.action(for: .turbo) == .activate && coordinator.activeProfileID == CoolingPreset.system.id }

        coordinator.refreshStatus()
        try await fake.respond(.status, sample("unverifiedHardware", qualified: []))
        try await wait { coordinator.action(for: right) == .qualify }
        coordinator.qualifyNext(for: right)
        let refusedRight = CoolingReply(state: "rejected", message: legacy.message, fans: legacy.fans,
                                       verified: [1], qualified: [])
        try await fake.respond(.qualify(1), refusedRight)
        try await wait { coordinator.action(for: right) == .unavailable && coordinator.activeProfileID == CoolingPreset.system.id }
        let beforeLegacyStatus = updates
        coordinator.refreshStatus()
        try await fake.respond(.status, legacy)
        try await wait { updates > beforeLegacyStatus && coordinator.action(for: left) == .qualify }
        precondition(coordinator.action(for: right) == .unavailable)
        coordinator.qualifyNext(for: right)
        empty = await fake.hasNoCall()
        precondition(empty)
    }

    @Test @MainActor static func checkStoppedFans() async throws {
        let fake = FakeChannel()
        let coordinator = CoolingCoordinator(channel: fake, controlAvailable: true, serviceStatus: { .enabled },
                                              register: { fatalError("Unexpected registration") })
        let left = CoolingPreset(name: "Left", rules: [.fixed(rpm: 2900), .system])
        let right = CoolingPreset(name: "Right", rules: [.system, .fixed(rpm: 2900)])
        var stopped = sample("unverifiedHardware", qualified: [])
        stopped.waitingForSystemFans = [0, 1]
        stopped.manualUnavailable = [0] // A past refusal is secondary while macOS has the fan parked.
        stopped.fans = stopped.fans.map {
            CoolingFan(index: $0.index, mode: 3, target: 0, actual: 0, minimum: $0.minimum, maximum: $0.maximum)
        }
        coordinator.refreshStatus()
        try await fake.respond(.status, stopped)
        try await wait { coordinator.action(for: .turbo) == .wait }
        precondition(coordinator.activeProfileID == CoolingPreset.system.id && coordinator.action(for: .system) == .activate)
        precondition(!coordinator.needsSetup && !coordinator.needsQualification)
        precondition(coordinator.statusText(for: .turbo).contains("F0, F1") && coordinator.statusText(for: left).contains("F0"))
        precondition(!coordinator.statusText(for: .system).contains("F0"))
        precondition(!coordinator.activate(.turbo) { fatalError("Requested targets for stopped fans") })
        coordinator.qualifyNext(for: .turbo)
        coordinator.qualifyNext()
        var empty = await fake.hasNoCall()
        precondition(empty)

        var leftStopped = sample("unverifiedHardware", qualified: [])
        leftStopped.waitingForSystemFans = [0]
        coordinator.refreshStatus()
        try await fake.respond(.status, leftStopped)
        try await wait { coordinator.action(for: right) == .qualify }
        precondition(coordinator.action(for: left) == .wait && coordinator.action(for: .turbo) == .wait)
        coordinator.qualifyNext(for: .turbo)
        empty = await fake.hasNoCall()
        precondition(empty)
        var rightReady = sample(qualified: [1])
        rightReady.waitingForSystemFans = [0]
        // The unaffected channel can be checked independently.
        coordinator.qualifyNext(for: right)
        try await fake.respond(.qualify(1), rightReady)
        try await wait { coordinator.action(for: right) == .activate }
        var ready = sample()
        ready.waitingForSystemFans = []
        coordinator.refreshStatus()
        try await fake.respond(.status, ready)
        try await wait { coordinator.action(for: .turbo) == .activate }

        // A queued click must be dropped if a newer status marks a required fan as stopped.
        coordinator.refreshStatus()
        precondition(coordinator.activate(.turbo) { fatalError("Replayed Turbo while a fan was stopped") })
        try await fake.respond(.status, rightReady)
        try await wait { coordinator.action(for: .turbo) == .wait }
        var untested = sample("unverifiedHardware", qualified: [])
        untested.waitingForSystemFans = []
        coordinator.refreshStatus()
        try await fake.respond(.status, untested)
        try await wait { coordinator.action(for: .turbo) == .qualify }
        empty = await fake.hasNoCall()
        precondition(empty, "Spin-up must never automatically apply or qualify Turbo")

        // F1 can park between the user's click and the helper's preflight. F0 retains its confirmed lease.
        coordinator.refreshStatus()
        try await fake.respond(.status, ready)
        try await wait { coordinator.action(for: .turbo) == .activate }
        precondition(coordinator.activate(left) { [2900, nil] })
        var activeLeft = sample("confirmed", targets: [2900, nil], token: "one")
        activeLeft.waitingForSystemFans = []
        try await fake.respond(.apply([2900, nil], nil), activeLeft)
        try await wait { coordinator.activeProfileID == left.id }
        precondition(coordinator.activate(.turbo) { [5500, 5500] })
        activeLeft.waitingForSystemFans = [1]
        try await fake.respond(.apply([5500, 5500], "one"), activeLeft)
        try await wait { coordinator.activeProfileID == left.id && coordinator.action(for: .turbo) == .wait }
        precondition(coordinator.statusText(for: .turbo).contains("F1") && coordinator.statusText(for: left).contains(left.displayName))
        coordinator.tick(presetTargets: { preset in
            precondition(preset.id == left.id)
            return [2900, nil]
        }, visible: true)
        try await fake.respond(.heartbeat("one"), activeLeft)
        precondition(coordinator.activate(.system) { [] })
        try await fake.respond(.release("one"), ready)
        try await wait { coordinator.activeProfileID == CoolingPreset.system.id }
    }

    @Test @MainActor static func checkHelperUpdate() async throws {
        let channel = FakeChannel()
        var registrations = 0, openedSettings = 0, observations = 0
        var service = HelperStatus.enabled
        var completion: CheckedContinuation<Void, Error>?
        let coordinator = CoolingCoordinator(channel: channel, controlAvailable: true, serviceStatus: { service },
            register: { fatalError("Unexpected new registration") }, expectedHelperBuild: "7", refreshRegistration: {
                registrations += 1
                try await withCheckedThrowingContinuation { completion = $0 }
            }, openSettings: { openedSettings += 1 })
        coordinator.onChange = { observations += 1 }
        var current = sample()
        current.helperBuild = "7"
        let legacy = sample("unverifiedHardware", qualified: [])
        let turbo = CoolingPreset.turbo
        coordinator.refreshStatus()
        precondition(!coordinator.activate(turbo) { fatalError("Evaluated targets before reading the helper version") })
        try await channel.respond(.status, legacy)
        try await wait { completion != nil }
        precondition(coordinator.action(for: turbo) == .wait && !coordinator.needsQualification)
        coordinator.setup()
        coordinator.qualifyNext()
        coordinator.tick(presetTargets: { _ in fatalError("Replayed a profile during update") }, visible: true)
        var empty = await channel.hasNoCall()
        precondition(empty && registrations == 1)

        // A failed update polls the still-running helper once, and waits for an explicit retry.
        completion?.resume(throwing: CoolingFailure.reason("Test failure"))
        completion = nil
        try await channel.respond(.status, legacy)
        try await wait { coordinator.action(for: turbo) == .setup }
        precondition(coordinator.statusText.contains("Test failure") && registrations == 1)
        let beforePoll = observations
        coordinator.refreshStatus()
        try await channel.respond(.status, legacy)
        try await wait { observations > beforePoll }
        coordinator.setup()
        try await channel.respond(.status, legacy)
        try await wait { completion != nil }
        precondition(registrations == 2)
        service = .requiresApproval
        completion?.resume()
        completion = nil
        try await wait { coordinator.action(for: turbo) == .setup }
        coordinator.setup()
        precondition(openedSettings == 1 && registrations == 2)
        empty = await channel.hasNoCall()
        precondition(empty)

        service = .enabled
        coordinator.refreshStatus()
        try await channel.respond(.status, current)
        try await wait { coordinator.action(for: turbo) == .activate }
        precondition(coordinator.activeProfileID == CoolingPreset.system.id && registrations == 2)
        var newer = current
        newer.helperBuild = "10"
        coordinator.refreshStatus()
        try await channel.respond(.status, newer)
        try await wait { coordinator.action(for: turbo) == .wait }
        precondition(!coordinator.activate(turbo) { fatalError("Enabled an incompatible helper") })
        empty = await channel.hasNoCall()
        precondition(empty && registrations == 2)

        let otherChannel = FakeChannel()
        var refreshed = 0, changes = 0
        let other = CoolingCoordinator(channel: otherChannel, controlAvailable: true, serviceStatus: { .enabled },
            register: { fatalError("Unexpected registration") }, expectedHelperBuild: "7",
            refreshRegistration: { refreshed += 1 })
        other.onChange = { changes += 1 }
        var incomplete = legacy
        incomplete.fans.removeLast()
        var old = legacy
        old.helperBuild = "6"
        for unsafe in [sample("conflict"), sample("recovery"), sample("qualifying"), sample("confirmed", token: "other"),
                       sample("automatic", targets: [2000, nil]), incomplete] {
            let before = changes
            other.refreshStatus()
            try await otherChannel.respond(.status, unsafe)
            try await wait { changes > before }
            precondition(refreshed == 0 && other.action(for: turbo) == .wait && !other.needsQualification)
        }
        other.refreshStatus()
        try await otherChannel.expect(.status)
        other.stopForSleep()
        try await otherChannel.respond(.status, old)
        await Task.yield()
        precondition(refreshed == 0)
        other.refreshStatus()
        try await otherChannel.respond(.status, old)
        try await otherChannel.respond(.status, current)
        try await wait { other.activeProfileID == CoolingPreset.system.id && other.action(for: turbo) == .activate }
        empty = await otherChannel.hasNoCall()
        precondition(refreshed == 1 && empty)
    }

    @Test @MainActor static func checkPairedSpinUp() async throws {
        let fake = FakeChannel()
        var failures = 0, time = 0.0
        let coordinator = CoolingCoordinator(channel: fake, controlAvailable: true, serviceStatus: { .enabled },
                                             register: { fatalError("Unexpected registration") }, expectedHelperBuild: "11", now: { time })
        coordinator.onActivationFailure = { failures += 1 }
        let fixed = CoolingPreset(name: "Desk", rules: [.fixed(rpm: 2600), .fixed(rpm: 3200)])
        let mixed = CoolingPreset(name: "Mixed", rules: [.fixed(rpm: 2600), .system])
        let goals: [Int?] = [2600, 3200]
        func response(_ state: String, rpm: [Int], targets: [Int?], lease: String? = nil) -> CoolingReply {
            let fans = rpm.indices.map { i in
                CoolingFan(index: i, mode: targets[i] == nil ? 3 : 1, target: targets[i] ?? 0,
                           actual: rpm[i], minimum: 1400, maximum: 5500)
            }
            return CoolingReply(state: state, message: "", lease: lease, fans: fans,
                                verified: state == "confirmed" ? [0, 1] : [], helperBuild: "11", pairedControl: true,
                                systemControlConfirmed: state == "automatic")
        }

        let auto = response("automatic", rpm: [0, 0], targets: [nil, nil])
        let starting = response("starting", rpm: [0, 300], targets: goals, lease: "R")
        let atSpeed = response("confirmed", rpm: [2580, 3202], targets: goals, lease: "R")
        coordinator.refreshStatus()
        var uncertain = auto
        uncertain.systemControlConfirmed = false
        var updated = false
        coordinator.onChange = { updated = true }
        try await fake.respond(.status, uncertain)
        try await wait { updated }
        precondition(coordinator.activeProfileID == nil && coordinator.action(for: fixed) == .wait)
        coordinator.refreshStatus()
        try await fake.respond(.status, auto)
        try await wait { coordinator.activeProfileID == "system" }
        precondition(coordinator.action(for: fixed) == .activate && !coordinator.needsQualification)
        precondition(coordinator.action(for: mixed) == .unavailable)
        precondition(!coordinator.activate(mixed) { fatalError("Mixed-mode controller mutation") })
        precondition(coordinator.activate(fixed) { goals })
        try await fake.respond(.apply(goals, nil), starting)
        try await wait { coordinator.startingProfileID == fixed.id }
        precondition(coordinator.activeProfileID == nil && failures == 0)
        precondition(coordinator.statusText.contains("F0 0 → 2600") && coordinator.statusText.contains("F1 300 → 3200"))
        precondition(coordinator.action(for: .system) == .activate && coordinator.action(for: fixed) == .wait)
        // Changing curve input during spin-up must keep the original proof deadline.
        coordinator.tick(presetTargets: { _ in [2650, 3250] }, visible: false)
        try await fake.respond(.heartbeat("R"), atSpeed)
        try await wait { coordinator.activeProfileID == fixed.id && coordinator.startingProfileID == nil }

        precondition(coordinator.activate(.system) { fatalError("Release evaluated manual targets") })
        let recovering = response("recovery", rpm: [0, 0], targets: [nil, nil])
        try await fake.respond(.release("R"), recovering)
        try await wait { coordinator.action(for: fixed) == .unavailable }
        precondition(coordinator.activeProfileID == nil && failures == 0)
        time += 2
        coordinator.tick(presetTargets: { _ in goals }, visible: false)
        try await fake.respond(.status, auto)
        try await wait { coordinator.activeProfileID == "system" }
        // Auto may be selected before the apply response delivers the lease.
        precondition(coordinator.activate(fixed) { goals })
        try await fake.expect(.apply(goals, nil))
        precondition(coordinator.activate(.system) { fatalError("Release evaluated manual targets") })
        var awaitingSensors = starting
        awaitingSensors.fans = []
        try await fake.respond(.apply(goals, nil), awaitingSensors)
        try await fake.respond(.release("R"), auto)
        try await wait { coordinator.activeProfileID == "system" }

        precondition(coordinator.activate(fixed) { goals })
        try await fake.respond(.apply(goals, nil), starting)
        try await wait { coordinator.startingProfileID != nil }
        var rejected = response("rejected", rpm: [0, 3100], targets: [nil, nil])
        rejected.verified = [0, 1]
        rejected.failedTargets = goals
        rejected.failedActual = [0, 3100]
        rejected.issue = .globalModeReadback
        var late = recovering
        late.verified = [0, 1]
        late.failedTargets = goals
        late.failedActual = rejected.failedActual
        late.issue = .globalModeReadback
        coordinator.tick(presetTargets: { _ in goals }, visible: true)
        try await fake.respond(.heartbeat("R"), late)
        try await wait { failures == 1 && coordinator.action(for: fixed) == .unavailable }
        precondition(coordinator.activeProfileID == nil)
        let reason = CoolingIssue.globalModeReadback.explanation
        precondition(coordinator.statusText.contains(L(reason)))
        time += 2
        coordinator.tick(presetTargets: { _ in goals }, visible: false)
        rejected.systemControlConfirmed = true
        try await fake.respond(.status, rejected)
        try await wait { coordinator.activeProfileID == "system" }
        precondition(coordinator.statusText.contains("F0 0 → 2600") && coordinator.statusText.contains("macOS"))
        precondition(coordinator.startingProfileID == nil)
        // A verified handoff after timeout allows a new explicit request.
        precondition(coordinator.activate(fixed) { goals })
        try await fake.respond(.apply(goals, nil), starting)
        try await wait { coordinator.startingProfileID == fixed.id }
        precondition(coordinator.activate(.system) { [] })
        try await fake.respond(.release("R"), auto)
        try await wait { coordinator.activeProfileID == "system" }
    }

    @Test @MainActor static func approvalQualificationAndSleep() async throws {
        let fake = FakeChannel()
        var time = 0.0
        var service = HelperStatus.requiresApproval
        var settings = 0, failures = 0
        let coordinator = CoolingCoordinator(channel: fake, controlAvailable: true, serviceStatus: { service },
                                              register: { fatalError("Unexpected registration") },
                                              openSettings: { settings += 1 }, now: { time })
        coordinator.onActivationFailure = { failures += 1 }
        let turbo: [Int?] = [5500, 5500]
        let manual = sample("confirmed", targets: turbo, token: "A")
        let sparse = CoolingPreset(name: "Single", rules: [.fixed(rpm: 2900), .system])
        precondition(!coordinator.activate(.turbo) { turbo } && coordinator.action(for: .turbo) == .setup)
        precondition(coordinator.statusText.contains(CoolingPreset.turbo.displayName) && coordinator.statusText.contains("MacFanOverride.app"))
        coordinator.setup()
        precondition(settings == 1)
        service = .enabled
        precondition(!coordinator.statusText.contains("MacFanOverride.app"))
        coordinator.tick(presetTargets: { _ in turbo }, visible: false)
        try await fake.respond(.status, sample())
        try await wait { coordinator.activeProfileID == "system" }
        var empty = await fake.hasNoCall()
        precondition(empty, "Approval must never implicitly apply Turbo")

        coordinator.refreshStatus()
        precondition(coordinator.activate(sparse) { [2900, nil] })
        precondition(coordinator.activate(.turbo) { turbo })
        try await fake.respond(.status, sample())
        try await fake.respond(.apply(turbo, nil), manual)
        try await wait { coordinator.activeProfileID == "turbo" }
        coordinator.refreshStatus()
        try await fake.respond(.status, manual)
        coordinator.tick(presetTargets: { _ in turbo }, visible: false)
        // A status refresh can still be in flight on the main actor.
        try await Task.sleep(nanoseconds: 15_000_000)
        coordinator.tick(presetTargets: { _ in turbo }, visible: false)
        try await fake.expect(.heartbeat("A"))
        precondition(coordinator.activate(.system) { [] })
        try await fake.respond(.heartbeat("A"), manual)
        try await fake.respond(.release("A"), sample())
        try await wait { coordinator.activeProfileID == "system" }
        precondition(failures == 0)

        // Applying, then clicking Auto before the helper issues a token, must release that token.
        precondition(coordinator.activate(.turbo) { turbo })
        try await fake.expect(.apply(turbo, nil))
        precondition(coordinator.activate(.system) { [] })
        try await fake.respond(.apply(turbo, nil), manual)
        try await fake.respond(.release("A"), sample())
        try await wait { coordinator.activeProfileID == "system" }

        precondition(coordinator.activate(.turbo) { turbo })
        try await fake.respond(.apply(turbo, nil), sample("rejected"))
        try await wait { failures == 1 }
        precondition(coordinator.activeProfileID == nil)
        precondition(coordinator.activate(.turbo) { turbo })
        try await fake.respond(.status, sample("unverifiedHardware", qualified: []))
        try await wait { failures == 2 }
        precondition(coordinator.action(for: .turbo) == .qualify)
        coordinator.qualifyNext()
        try await fake.respond(.qualify(0), sample("qualifying", targets: [1500, nil], token: "Q", qualified: []))
        try await wait { coordinator.action(for: .turbo) == .wait }
        precondition(!coordinator.activate(.turbo) { turbo })
        time += 6.5
        try await Task.sleep(nanoseconds: 15_000_000)
        coordinator.tick(presetTargets: { _ in turbo }, visible: false)
        try await fake.respond(.status, sample(qualified: [0]))
        try await wait { coordinator.action(for: sparse) == .activate && coordinator.activeProfileID == "system" }
        empty = await fake.hasNoCall()
        precondition(empty, "Qualification must never implicitly apply a profile")

        precondition(coordinator.activate(sparse) { [2900, nil] })
        try await fake.expect(.apply([2900, nil], nil))
        coordinator.stopForSleep()
        try await fake.respond(.apply([2900, nil], nil), sample("confirmed", targets: [2900, nil], token: "old"))
        try await Task.sleep(nanoseconds: 15_000_000)
        precondition(coordinator.activeProfileID == nil)
        coordinator.tick(presetTargets: { _ in turbo }, visible: false)
        try await fake.respond(.status, sample())
        try await wait { coordinator.activeProfileID == "system" }
        time += 22
        precondition(coordinator.activeProfileID == nil)
        empty = await fake.hasNoCall()
        precondition(empty)
        let clone = CoolingCoordinator(channel: fake, controlAvailable: false, serviceStatus: { fatalError("Accessed real service") },
                                       register: { fatalError("Registered a service from clone") })
        precondition(!clone.activate(.turbo) { turbo })
        clone.refreshStatus()
        clone.setup()
        clone.qualifyNext()
        empty = await fake.hasNoCall()
        precondition(empty)
    }

    @Test @MainActor static func launchRegistersHelperOnce() {
        var service = HelperStatus.notRegistered
        var registrations = 0
        let coordinator = CoolingCoordinator(channel: FakeChannel(), controlAvailable: true, serviceStatus: { service },
                                              register: {
                                                  registrations += 1
                                                  service = .requiresApproval
                                                  throw NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
                                              }, openSettings: { fatalError("Launch must not open System Settings") })
        coordinator.connectAtLaunch()
        precondition(registrations == 1)
        precondition(!coordinator.statusText.contains("Operation not permitted"), coordinator.statusText)
        coordinator.connectAtLaunch()
        precondition(registrations == 1)
    }

    @Test @MainActor static func setupOpensApprovalRightAway() {
        var service = HelperStatus.notRegistered
        var settings = 0
        let coordinator = CoolingCoordinator(channel: FakeChannel(), controlAvailable: true, serviceStatus: { service },
                                              register: {
                                                  service = .requiresApproval
                                                  throw NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
                                              }, openSettings: { settings += 1 })
        coordinator.setup()
        precondition(settings == 1, "One click registers the helper and opens System Settings")
        precondition(!coordinator.statusText.contains("Operation not permitted"), coordinator.statusText)
    }

    /// A registration state newer than this build must not claim the helper is missing.
    @Test @MainActor static func unknownHelperStateKeepsTheHelperText() {
        let coordinator = CoolingCoordinator(channel: FakeChannel(), controlAvailable: true, serviceStatus: { .unknown },
                                             register: {})
        #expect(coordinator.setupTitle == "Connect helper…")
        #expect(coordinator.statusText != "Connect the helper to apply profiles.")
    }

    @Test static func helperMessagesInEnglish() {
        #expect(coolingText("The session expired.").key == "The session expired.")
        #expect(String(localized: coolingText("A message from an older helper")) == "A message from an older helper")
    }
}

/// A helper the app cannot talk to: an app update replaced the binary it was started from.
private final class UnreachableChannel: CoolingChannel, @unchecked Sendable {
    private let error: Error
    init(_ error: Error) { self.error = error }
    private func fail() throws -> CoolingReply { throw error }
    func status() async throws -> CoolingReply { try fail() }
    func qualify(fan: Int) async throws -> CoolingReply { try fail() }
    func apply(_ targets: [Int?], lease: String?, lowPower: Bool) async throws -> CoolingReply { try fail() }
    func heartbeat(lease: String) async throws -> CoolingReply { try fail() }
    func release(lease: String) async throws -> CoolingReply { try fail() }
    func disconnect() {}
}

struct UnreachableHelperChecks {
    /// A rejected signature cannot mend itself, so it needs no second try; a missing answer may be only a busy Mac.
    @Test(arguments: [(signatureRejected: true, tries: 1), (signatureRejected: false, tries: 3)])
    @MainActor static func unreachableHelperIsRegisteredAgainOnce(signatureRejected: Bool, tries: Int) async throws {
        var refreshed = 0, changes = 0
        let error: Error = signatureRejected
            ? NSError(domain: NSCocoaErrorDomain, code: NSXPCConnectionCodeSigningRequirementFailure)
            : CoolingFailure.reason("The helper did not respond in time.")
        let coordinator = CoolingCoordinator(channel: UnreachableChannel(error), controlAvailable: true, serviceStatus: { .enabled },
            register: {}, expectedHelperBuild: "7", refreshRegistration: { refreshed += 1 })
        coordinator.onChange = { changes += 1 }
        for round in 1...6 {
            let before = changes
            coordinator.refreshStatus()
            try await CoordinatorChecks.wait { changes > before }
            for _ in 0..<5 { await Task.yield() }
            #expect(refreshed == (round < tries ? 0 : 1))
        }
    }
}

struct UnverifiedSystemChecks {
    @Test @MainActor static func unverifiedMacOSIsNamed() async throws {
        let fake = FakeChannel(), coordinator = CoolingCoordinator(channel: fake, controlAvailable: true,
            serviceStatus: { .enabled }, register: { fatalError("Unexpected registration") })
        var changes = 0
        coordinator.onChange = { changes += 1 }
        var reply = CoolingReply(state: "automatic", message: "", lease: nil,
                                 fans: CoordinatorChecks.sample().fans, verified: [], qualified: [])
        reply.pairedControl = false
        reply.systemControlConfirmed = true
        coordinator.refreshStatus()
        try await fake.respond(.status, reply)
        try await CoordinatorChecks.wait { changes > 0 && coordinator.action(for: .turbo) == .unavailable }
        let os = ProcessInfo.processInfo.operatingSystemVersion
        #expect(coordinator.statusText(for: .turbo).contains("\(os.majorVersion).\(os.minorVersion)"))
    }
}

struct RetargetChecks {
    static func response(_ state: String, rpm: [Int], targets: [Int?], lease: String? = nil) -> CoolingReply {
        let fans = rpm.indices.map { i in
            CoolingFan(index: i, mode: targets[i] == nil ? 3 : 1, target: targets[i] ?? 0,
                       actual: rpm[i], minimum: 1400, maximum: 5500 + i)
        }
        return CoolingReply(state: state, message: "", lease: lease, fans: fans,
                            verified: state == "confirmed" ? [0, 1] : [], helperBuild: "11", pairedControl: true,
                            systemControlConfirmed: state == "automatic")
    }

    /// A hot CPU needs full speed at once: the helper hands the fans to macOS if the maximum waits for the spin-up to end.
    @Test @MainActor static func maximumDoesNotWaitForTheSpinUp() async throws {
        let fake = FakeChannel()
        let coordinator = CoolingCoordinator(channel: fake, controlAvailable: true, serviceStatus: { .enabled },
                                             register: { fatalError("Unexpected registration") }, expectedHelperBuild: "11")
        let fixed = CoolingPreset(name: "Desk", rules: [.fixed(rpm: 2600), .fixed(rpm: 3200)])
        let goals: [Int?] = [2600, 3200], faster: [Int?] = [2700, 3300], full: [Int?] = [5500, 5501]
        coordinator.refreshStatus()
        try await fake.respond(.status, response("automatic", rpm: [0, 0], targets: [nil, nil]))
        try await CoordinatorChecks.wait { coordinator.activeProfileID == "system" }
        #expect(coordinator.activate(fixed) { goals })
        try await fake.respond(.apply(goals, nil), response("starting", rpm: [0, 300], targets: goals, lease: "R"))
        try await CoordinatorChecks.wait { coordinator.startingProfileID == fixed.id }
        var answered = false
        coordinator.onChange = { answered = true }

        // Any other change waits: the helper gives one spin-up 30 s in all.
        coordinator.tick(presetTargets: { _ in faster }, visible: false)
        answered = false
        try await fake.respond(.heartbeat("R"), response("starting", rpm: [900, 900], targets: goals, lease: "R"))
        try await CoordinatorChecks.wait { answered }
        coordinator.tick(presetTargets: { _ in full }, visible: false)
        answered = false
        try await fake.respond(.apply(full, "R"), response("starting", rpm: [1500, 1500], targets: full, lease: "R"))
        try await CoordinatorChecks.wait { answered }
        coordinator.tick(presetTargets: { _ in full }, visible: false)
        try await fake.expect(.heartbeat("R"))
    }

    @Test @MainActor static func confirmedSessionStaysActiveWhileNewTargetSettles() async throws {
        let fake = FakeChannel()
        let coordinator = CoolingCoordinator(channel: fake, controlAvailable: true, serviceStatus: { .enabled },
                                             register: { fatalError("Unexpected registration") }, expectedHelperBuild: "11")
        let fixed = CoolingPreset(name: "Desk", rules: [.fixed(rpm: 2600), .fixed(rpm: 3200)])
        let goals: [Int?] = [2600, 3200], next: [Int?] = [2700, 3300]
        coordinator.refreshStatus()
        try await fake.respond(.status, response("automatic", rpm: [0, 0], targets: [nil, nil]))
        try await CoordinatorChecks.wait { coordinator.activeProfileID == "system" }
        #expect(coordinator.activate(fixed) { goals })
        try await fake.respond(.apply(goals, nil), response("starting", rpm: [0, 300], targets: goals, lease: "R"))
        try await CoordinatorChecks.wait { coordinator.startingProfileID == fixed.id }
        coordinator.tick(presetTargets: { _ in goals }, visible: false)
        try await fake.respond(.heartbeat("R"), response("confirmed", rpm: [2580, 3202], targets: goals, lease: "R"))
        try await CoordinatorChecks.wait { coordinator.activeProfileID == fixed.id }

        // A proven session retargets: the helper settles the new speed under the same lease.
        var changed = false
        coordinator.onChange = { changed = true }
        coordinator.tick(presetTargets: { _ in next }, visible: false)
        try await fake.expect(.apply(next, "R"))
        changed = false
        try await fake.respond(.apply(next, "R"), response("starting", rpm: [2600, 3210], targets: next, lease: "R"))
        try await CoordinatorChecks.wait { changed }
        #expect(coordinator.activeProfileID == fixed.id)
        #expect(coordinator.startingProfileID == nil)
        #expect(coordinator.helperInControl)
    }
}

/// The fan check of an untested Mac, here with one fan.
@Suite(.serialized) struct FanCheckChecks {
    private static func reply(_ state: String, _ check: FanCheck?, token: String? = nil, build: String = "25") -> CoolingReply {
        var result = CoordinatorChecks.sample(state, targets: [token == nil ? nil : 2200], token: token, qualified: [])
        (result.fanCheck, result.pairedControl, result.helperBuild) = (check, check == nil, build)
        result.systemControlConfirmed = ["automatic", "rejected"].contains(state)
        return result
    }

    @MainActor private final class Rig {
        let channel = FakeChannel()
        var time = 0.0, results: [String?] = [], refreshed = 0
        lazy var coordinator = CoolingCoordinator(channel: channel, controlAvailable: true, serviceStatus: { .enabled },
            register: { fatalError("Unexpected registration") }, expectedHelperBuild: "25",
            refreshRegistration: { [unowned self] in refreshed += 1 }, now: { [unowned self] in time })

        func connect() async throws {
            coordinator.onCheckFinished = { [unowned self] in results.append($0) }
            coordinator.refreshStatus()
            try await channel.respond(.status, reply("automatic", .needed))
            try await CoordinatorChecks.wait { coordinator.needsCheck }
        }
        func begin() async throws {
            coordinator.qualifyNext(for: .turbo)
            try await channel.respond(.qualify(0), reply("starting", .running, token: "C"))
            try await CoordinatorChecks.wait { !coordinator.needsCheck }
            #expect(coordinator.action(for: .turbo) == .wait && coordinator.activeProfileID == nil)
        }
        func tick(_ call: FakeChannel.Call, _ answer: CoolingReply) async throws {
            coordinator.tick(presetTargets: { _ in fatalError("No profile drives the check") }, visible: false)
            var changed = false
            coordinator.onChange = { changed = true }
            try await channel.respond(call, answer)
            try await CoordinatorChecks.wait { changed }
        }
    }

    @Test @MainActor static func offeredThenPassed() async throws {
        let rig = Rig(), coordinator = rig.coordinator
        try await rig.connect()
        #expect(!coordinator.needsSetup && !coordinator.needsQualification)
        #expect(coordinator.action(for: .turbo) == .qualify && coordinator.action(for: .system) == .activate)
        #expect(coordinator.activeProfileID == CoolingPreset.system.id)
        #expect(!coordinator.activate(.turbo) { fatalError("Targets before the check") })
        let offer = coordinator.statusText(for: .turbo)
        #expect(offer.contains("1–2") && rig.results.isEmpty)
        #expect(await rig.channel.hasNoCall())

        try await rig.begin()
        try await rig.tick(.heartbeat("C"), reply("confirmed", .running, token: "C"))
        try await rig.tick(.heartbeat("C"), reply("recovery", .running)) // both speeds held, the fans return
        #expect(rig.results.isEmpty && coordinator.action(for: .turbo) == .wait)
        try await rig.tick(.status, reply("automatic", nil))
        #expect(rig.results == [nil] && coordinator.action(for: .turbo) == .activate)
        #expect(coordinator.activate(.turbo) { [5500] })
        try await rig.channel.expect(.apply([5500], nil))
    }

    @Test @MainActor static func failureIsExplainedAndCanBeRepeated() async throws {
        let rig = Rig(), coordinator = rig.coordinator
        try await rig.connect()
        try await rig.begin()
        var recovery = reply("recovery", .needed), rejected = reply("rejected", .needed)
        (recovery.issue, recovery.failedTargets, recovery.failedActual) = (.rampTimeout, [2200], [0])
        (rejected.issue, rejected.failedTargets, rejected.failedActual) = (.rampTimeout, [2200], [0])
        try await rig.tick(.heartbeat("C"), recovery)
        #expect(rig.results.isEmpty) // macOS has not taken over yet
        try await rig.tick(.status, rejected)
        #expect(rig.results.count == 1 && rig.results[0]?.contains("F0 0 → 2200") == true)
        #expect(coordinator.needsCheck && coordinator.action(for: .turbo) == .qualify)
        #expect(coordinator.statusText(for: .turbo).contains("F0 0 → 2200"))
        try await rig.begin()
    }

    @Test @MainActor static func systemAutoEndsTheCheckQuietly() async throws {
        let rig = Rig(), coordinator = rig.coordinator
        try await rig.connect()
        try await rig.begin()
        #expect(coordinator.activate(.system) { [] })
        var answered = false
        coordinator.onChange = { answered = true }
        try await rig.channel.respond(.release("C"), reply("recovery", .needed))
        try await CoordinatorChecks.wait { answered }
        #expect(coordinator.action(for: .turbo) == .unavailable && !coordinator.needsCheck && coordinator.uncheckedFans) // no second check before macOS has the fans
        rig.time += 1
        try await rig.tick(.status, reply("automatic", .needed))
        #expect(rig.results.isEmpty && coordinator.needsCheck && coordinator.activeProfileID == CoolingPreset.system.id)
    }

    @Test @MainActor static func systemAutoDuringTheReturnWaitsForTheResult() async throws {
        let rig = Rig(), coordinator = rig.coordinator
        try await rig.connect()
        try await rig.begin()
        try await rig.tick(.heartbeat("C"), reply("recovery", .running))
        #expect(coordinator.activate(.system) { [] })
        #expect(await rig.channel.hasNoCall())
        try await rig.tick(.status, reply("automatic", nil))
        #expect(rig.results == [nil] && coordinator.activeProfileID == CoolingPreset.system.id)
    }

    @Test @MainActor static func noCheckIsOfferedWhileAnotherAppHoldsTheFans() async throws {
        let rig = Rig(), coordinator = rig.coordinator
        try await rig.connect()
        coordinator.refreshStatus()
        try await rig.channel.respond(.status, reply("conflict", .needed))
        try await CoordinatorChecks.wait { !coordinator.needsCheck }
        #expect(coordinator.action(for: .turbo) == .unavailable && coordinator.uncheckedFans)
    }

    @Test @MainActor static func endlessCheckIsAFailure() async throws {
        let rig = Rig()
        try await rig.connect()
        try await rig.begin()
        rig.time += 121
        try await rig.tick(.heartbeat("C"), reply("starting", .running, token: "C"))
        #expect(rig.results.count == 1 && rig.results[0] != nil)
    }

    /// Helpers up to build 24 answer every other model with this refusal and no fans.
    @Test @MainActor static func helperThatRefusedTheModelIsReplaced() async throws {
        let rig = Rig()
        var old = CoolingReply(state: "unavailable", message: "This Mac model is not verified.", helperBuild: "24")
        old.pairedControl = false
        rig.coordinator.refreshStatus()
        try await rig.channel.respond(.status, old)
        try await rig.channel.expect(.status)
        #expect(rig.refreshed == 1)
    }
}
