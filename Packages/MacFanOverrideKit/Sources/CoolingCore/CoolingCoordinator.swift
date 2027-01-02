import CoolingContract
import Foundation
import os

/// Session changes and failures, for `log stream --predicate 'subsystem == "com.huntlydigital.mac-fan-override"'`.
private let sessionLog = Logger(subsystem: "com.huntlydigital.mac-fan-override", category: "cooling")

public protocol CoolingChannel: AnyObject, Sendable {
    func status() async throws -> CoolingReply
    func qualify(fan: Int) async throws -> CoolingReply
    func apply(_ targets: [Int?], lease: String?, lowPower: Bool) async throws -> CoolingReply
    func heartbeat(lease: String) async throws -> CoolingReply
    func release(lease: String) async throws -> CoolingReply
    func disconnect()
}

public enum CoolingAction: Sendable { case activate, setup, qualify, wait, unavailable }

@MainActor
public final class CoolingCoordinator {
    private struct Session {
        let preset: CoolingPreset
        let targets: [Int?]
        let lease: String
        let lowPower: Bool
    }

    private enum Intent {
        case activate(CoolingPreset, () -> [Int?])
        case qualify([Int])
    }

    private enum Request {
        case status
        case apply(CoolingPreset, [Int?], String?, Bool)
        case heartbeat(String)
        case release(String)
        case qualify(Int)
    }

    private enum HelperVersion { case current, checking, older, incompatible }

    private let channel: CoolingChannel
    private let serviceStatus: () -> HelperStatus
    private let register: () throws -> Void
    private let expectedHelperBuild: String?
    private let refreshRegistration: () async throws -> Void
    private let openSettings: () -> Void
    private let now: () -> Double
    private let controlAvailable: Bool
    private var session: Session?
    /// The last lease under which the fans reached their targets: only then can they stop following.
    private var provenLease: String?
    private var reply: CoolingReply?
    private var running: Request?
    private var pending: Intent?
    private var probe: (fan: Int, started: Double)?
    /// When the running fan check of an untested Mac began.
    private var checkStarted: Double?
    private var generation = 0
    private var lastPoll = -Double.infinity
    private var lastReadback = -Double.infinity
    private var notice: LocalizedStringResource?
    private var failure: (text: LocalizedStringResource, readings: String)?
    /// Why and when the helper ended a live session or refused a new one; a new activation clears it.
    public private(set) var helperEnded: (issue: CoolingIssue, at: TimeInterval)?
    /// The latest activation is a retry nobody asked for: its refusal must not open the window.
    private var retrying = false
    private var blockedPreset: CoolingPreset?
    private var unavailableFans = Set<Int>()
    private var updatingHelper = false
    private var attemptedUpdate = false
    /// Status requests the helper did not answer in a row.
    private var unanswered = 0
    private var updateError: LocalizedStringResource?
    public var onChange: (() -> Void)?
    /// Low Power Mode wish sent with each apply; a change re-applies the live session.
    public var lowPower = false
    public var onActivationFailure: (() -> Void)?
    /// The fan check is over: nil when it passed, or why it did not.
    public var onCheckFinished: ((String?) -> Void)?
    /// Fans that had followed their targets stopped doing so and the helper ended the session, e.g. "F1 0 → 2900".
    public var onFanStall: ((String) -> Void)?

    /// `serviceStatus` is the helper's registration state; the app maps it from SMAppService.Status.
    public init(channel: CoolingChannel, controlAvailable: Bool, serviceStatus: @escaping () -> HelperStatus,
                register: @escaping () throws -> Void, expectedHelperBuild: String? = nil,
                refreshRegistration: @escaping () async throws -> Void = {},
                openSettings: @escaping () -> Void = {},
                now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.channel = channel
        self.controlAvailable = controlAvailable
        self.serviceStatus = serviceStatus
        self.register = register
        self.expectedHelperBuild = expectedHelperBuild
        self.refreshRegistration = refreshRegistration
        self.openSettings = openSettings
        self.now = now
    }

    private var enabled: Bool { controlAvailable && serviceStatus() == .enabled }
    /// Fans the helper controls; two until it has listed them.
    private var fanCount: Int { reply.flatMap { $0.fans.isEmpty ? nil : $0.fans.count } ?? 2 }
    private func complete(_ fans: [CoolingFan]) -> Bool { !fans.isEmpty && Set(fans.map(\.index)) == Set(fans.indices) }
    private var waitingFans: [Int] { reply?.waitingForSystemFans ?? [] }
    private var pairedControl: Bool { reply?.pairedControl == true }
    /// A lease proven once stays in effect while the helper settles a new target under it.
    private var settling: Bool { reply?.state == "starting" && session != nil && session?.lease == provenLease }
    public var startingProfileID: String? {
        guard reply?.state == "starting", !settling, now() - lastReadback < 8 else { return nil }
        return session?.preset.id
    }

    private func version(of reply: CoolingReply?) -> HelperVersion {
        guard let expectedHelperBuild else { return .current }
        guard let reply else { return .checking }
        guard let build = reply.helperBuild else { return .older } // Builds 5 and 6 did not report a version.
        if build == expectedHelperBuild { return .current }
        guard build.range(of: #"^[0-9]+(\.[0-9]+){0,2}$"#, options: .regularExpression) != nil,
              build.compare(expectedHelperBuild, options: .numeric) == .orderedAscending else { return .incompatible }
        return .older
    }

    private func canReplace(_ result: CoolingReply) -> Bool {
        // Helpers up to build 24 refused every other model outright, so they never held its fans.
        if result.message == "This Mac model is not verified." { return true }
        return ["automatic", "qualified", "unverifiedHardware"].contains(result.state) &&
            result.lease == nil && result.verified.isEmpty && complete(result.fans) &&
            // Per-channel helpers ran only on two-fan Macs, so one fan from them is an incomplete reading.
            (result.pairedControl != nil || result.fans.count == 2) &&
            result.fans.allSatisfy { [0, 3].contains($0.mode) && $0.actual >= 0 }
    }

    public var activeProfileID: String? {
        guard enabled, let reply, now() - lastReadback < (session == nil ? 21 : 8),
              complete(reply.fans), reply.fans.allSatisfy({ $0.actual >= 0 }) else { return nil }
        if let session { return reply.state == "confirmed" || settling ? session.preset.id : nil }
        if reply.pairedControl != nil && reply.systemControlConfirmed != true { return nil }
        let returnedFromRefusal = reply.state == "rejected" &&
            (reply.pairedControl != nil ? reply.systemControlConfirmed == true : !unavailableFans.isDisjoint(with: reply.verified))
        guard ["automatic", "qualified", "unverifiedHardware"].contains(reply.state) || returnedFromRefusal,
              reply.fans.allSatisfy({ [0, 3].contains($0.mode) }) else { return nil }
        return CoolingPreset.system.id
    }

    /// The running helper's build, once it has answered.
    public var helperBuild: String? { reply?.helperBuild }
    /// The helper holds the fans under a lease from this app.
    public var helperInControl: Bool { session != nil && activeProfileID == session?.preset.id }

    public var needsSetup: Bool { !updatingHelper && (!enabled || (unavailableFans.isEmpty && waitingFans.isEmpty && needsQualification)) }
    public var needsQualification: Bool {
        guard enabled, !updatingHelper, version(of: reply) == .current, let reply, reply.pairedControl == nil else { return false }
        return [0, 1].contains { !unavailableFans.contains($0) && !waitingFans.contains($0) && !reply.qualified.contains($0) }
    }
    /// The helper can control this Mac's fans once they pass a check here, and it can start one now.
    public var needsCheck: Bool {
        enabled && !updatingHelper && version(of: reply) == .current && checkStarted == nil && reply?.fanCheck == .needed
            && !["conflict", "recovery", "unavailable"].contains(reply?.state)
    }
    /// No profile can drive the fans yet: their check is still to be passed, or it is running.
    public var uncheckedFans: Bool { reply?.fanCheck != nil }
    public var setupTitle: String {
        guard controlAvailable else { return L("Helper unavailable") }
        if enabled && version(of: reply) == .older { return L("Update helper") }
        switch serviceStatus() {
        case .enabled: return L("Check fans…")
        case .requiresApproval: return L("Allow in macOS…")
        default: return L("Connect helper…")
        }
    }
    private var qualifying: Bool {
        if case .qualify = running { return true }
        return probe != nil || checkStarted != nil || reply?.state == "qualifying"
    }

    private func manualFans(_ preset: CoolingPreset) -> [Int] {
        if preset.id == CoolingPreset.system.id { return [] }
        if preset.id == CoolingPreset.turbo.id { return Array(0..<fanCount) }
        return preset.rules.indices.filter { preset.rules[$0] != .system }
    }

    /// A profile that leaves only some of the fans to macOS.
    private func mixed(_ preset: CoolingPreset) -> Bool { (1..<fanCount).contains(manualFans(preset).count) }

    public func action(for preset: CoolingPreset) -> CoolingAction {
        if updatingHelper { return .wait }
        guard enabled else { return .setup }
        switch version(of: reply) {
        case .checking, .incompatible: return .wait
        case .older: return reply.map(canReplace) == true ? .setup : .wait
        case .current: break
        }
        let required = manualFans(preset)
        if reply?.pairedControl != nil {
            if required.isEmpty && (session != nil || checkStarted != nil) { return .activate }
            if checkStarted != nil { return .wait }
            if let state = reply?.state, ["conflict", "recovery", "unavailable"].contains(state) { return .unavailable }
            if let state = reply?.state, ["automatic", "rejected"].contains(state), reply?.systemControlConfirmed != true { return .wait }
            guard pairedControl else { return !needsCheck ? .unavailable : required.isEmpty ? .activate : .qualify }
            if mixed(preset) { return .unavailable }
            if reply?.state == "starting" { return .wait }
            return .activate
        }
        if required.contains(where: { unavailableFans.contains($0) && !waitingFans.contains($0) }) { return .unavailable }
        guard !qualifying else { return .wait }
        if required.contains(where: waitingFans.contains) { return .wait }
        if let reply, canInspectQualification(reply), !required.allSatisfy(reply.qualified.contains) { return .qualify }
        return .activate
    }

    public func actionTitle(for preset: CoolingPreset) -> String {
        if updatingHelper { return L("Updating helper…") }
        if enabled && action(for: preset) == .wait && version(of: reply) != .current {
            return L("Waiting for helper…")
        }
        switch action(for: preset) {
        case .unavailable:
            if pairedControl && mixed(preset) { return L("Mixed mode unavailable") }
            return L("Manual control unavailable")
        case .setup: return setupTitle
        case .qualify: return needsCheck ? L("Check fans…") : L("Check fan…")
        case .wait:
            if pairedControl, session == nil, reply?.systemControlConfirmed == false {
                return L("Waiting for Auto…")
            }
            if reply?.state == "starting" { return L("Spinning up…") }
            if !qualifying && manualFans(preset).contains(where: waitingFans.contains) {
                return L("Waiting for spin-up")
            }
            return L("Checking fan…")
        case .activate:
            return preset.id == CoolingPreset.system.id ? L("Use System Auto") : L("Apply profile")
        }
    }

    private func canInspectQualification(_ result: CoolingReply) -> Bool {
        if result.state == "rejected" && (result.pairedControl == true || result.fanCheck == .needed) {
            return result.lease == nil && activeProfileID == CoolingPreset.system.id
        }
        return ["automatic", "qualified", "unverifiedHardware"].contains(result.state) ||
            (result.state == "confirmed" && session != nil)
    }

    public func statusText(for preset: CoolingPreset) -> String {
        let action = action(for: preset)
        if let state = reply?.state, ["conflict", "recovery"].contains(state) { return statusText }
        if reply?.pairedControl == false && action == .unavailable {
            if let message = reply?.message, !message.isEmpty { return L(coolingText(message)) }
            let os = ProcessInfo.processInfo.operatingSystemVersion
            return L("Fan control is not verified on macOS \(os.majorVersion).\(os.minorVersion).")
        }
        if pairedControl && action == .unavailable && mixed(preset) {
            return L("Choose a speed or curve for both fans on this model. Independent control while the other fan stays in Auto is unverified.")
        }
        if action == .qualify && needsCheck && failure == nil && notice == nil {
            return L("This Mac has not been tested. A check of 1–2 minutes shows whether its fans follow and return to macOS.")
        }
        if action == .wait && !updatingHelper && !qualifying && version(of: reply) == .current {
            let stopped = manualFans(preset).filter(waitingFans.contains)
            if !stopped.isEmpty {
                let fans = stopped.map { "F" + String($0) }.joined(separator: ", ")
                return L("macOS has stopped \(fans). Try again after the fans spin up.")
            }
        }
        guard action == .unavailable, !pairedControl else { return statusText }
        let rejected = manualFans(preset).filter { unavailableFans.contains($0) && !waitingFans.contains($0) }
            .map { "F" + String($0) }.joined(separator: ", ")
        let name = preset.displayName
        var text = L("“\(name)” is unavailable. The controller rejected manual control (\(rejected)).")
        if activeProfileID == CoolingPreset.system.id { text += L(" macOS controls cooling.") }
        return text
    }

    public var statusText: String {
        if !controlAvailable { return L("Fan control is available in the installed MacFanOverride app.") }
        if updatingHelper { return L("macOS is updating the MacFanOverride background service.") }
        if let updateError, serviceStatus() != .requiresApproval {
            return L("Could not update the helper. ") + L(updateError)
        }
        if let notice { return L(notice) }
        if let failure {
            let handoff = activeProfileID == CoolingPreset.system.id ? L("macOS is in control.") :
                L("Waiting for confirmation of Auto.")
            return [L(failure.text), failure.readings, handoff].filter { !$0.isEmpty }.joined(separator: " ")
        }
        switch serviceStatus() {
        case .requiresApproval:
            if let blockedPreset {
                let name = blockedPreset.displayName
                return L("“\(name)” was not applied. Allow MacFanOverride.app in Background App Activity in System Settings.")
            }
            return L("Allow MacFanOverride.app in Background App Activity in System Settings.")
        case .notRegistered, .notFound:
            return L("Connect the helper to apply profiles.")
        default: break
        }
        switch version(of: reply) {
        case .incompatible: return L("The helper version is incompatible. Open the latest MacFanOverride.")
        case .older:
            if reply.map(canReplace) == true { return L("An older helper is running. Update it to apply profiles.") }
            return L("The helper can update once macOS control of both fans is confirmed.")
        default: break
        }
        if pending != nil { return L("Waiting for the helper…") }
        switch running {
        case .apply(let preset, _, _, _): return L("Applying profile · ") + preset.displayName
        case .release: return L("Returning control to macOS…")
        default: break
        }
        if qualifying { return L("Checking fan response and return to Auto…") }
        guard let reply else { return L("Connecting to the helper…") }
        switch reply.state {
        case "starting":
            guard let session, startingProfileID != nil else { return L("Waiting for fresh fan speeds.") }
            let readings = reply.fans.sorted { $0.index < $1.index }.compactMap { fan -> String? in
                guard session.targets.indices.contains(fan.index), let target = session.targets[fan.index] else { return nil }
                return "F\(fan.index) \(fan.actual) → \(target)"
            }
            guard !readings.isEmpty else { return L("Spinning up · waiting for RPM readings.") }
            return L("Spinning up · ") + readings.joined(separator: " · ") + " RPM"
        case "confirmed":
            if let session {
                guard activeProfileID != nil else { return L("Waiting for fresh RPM readings.") }
                return L("Active profile · ") + session.preset.displayName
            }
            return L("Manual control belongs to another session.")
        case "automatic", "qualified":
            return activeProfileID == CoolingPreset.system.id ? L("macOS controls cooling.") :
                L("Waiting for confirmation of macOS control.")
        case "unverifiedHardware":
            if !unavailableFans.isEmpty || !waitingFans.isEmpty {
                return activeProfileID == CoolingPreset.system.id ? L("macOS controls cooling.") :
                    L("The controller did not confirm the current cooling mode.")
            }
            return L("Check the fan before applying a manual profile.")
        case "conflict": return L("Another application controls the fans.")
        case "recovery": return L("The helper is verifying handoff to macOS.")
        default: return L("The controller did not confirm the fan mode.")
        }
    }

    public func setup() { setup(askApproval: true) }

    private func setup(askApproval: Bool) {
        guard !updatingHelper else { return }
        pending = nil
        notice = nil
        failure = nil
        guard controlAvailable else { onChange?(); return }
        switch serviceStatus() {
        case .requiresApproval: openSettings()
        case .enabled:
            if version(of: reply) == .older {
                attemptedUpdate = false
                updateError = nil
            }
        default:
            do { try register() }
            // register() throws EPERM while macOS waits for approval; that is the expected path, not an error.
            catch where serviceStatus() == .requiresApproval {}
            catch { notice = coolingText(error.localizedDescription) }
            // A new daemon waits for the user's approval: take them straight to it instead of a second click.
            if askApproval && serviceStatus() == .requiresApproval { openSettings() }
        }
        refreshStatus()
        onChange?()
    }

    @discardableResult
    public func activate(_ preset: CoolingPreset, automatic: Bool = false, targets: @escaping () -> [Int?]) -> Bool {
        // Never retain a hardware command across approval or a qualification probe.
        pending = nil
        notice = nil
        failure = nil
        retrying = automatic && helperEnded != nil
        helperEnded = nil
        blockedPreset = nil
        let decided = action(for: preset)
        sessionLog.notice("""
            activate \(preset.id, privacy: .public): \(String(describing: decided), privacy: .public); \
            helper \(self.reply?.state ?? "-", privacy: .public) \
            systemConfirmed \(String(describing: self.reply?.systemControlConfirmed), privacy: .public) \
            session \(self.session != nil) running \(self.running != nil)
            """)
        switch decided {
        case .setup: blockedPreset = preset; onChange?(); return false
        case .wait, .unavailable: onChange?(); return false
        case .qualify:
            if !needsCheck { qualificationNotice() } // `statusText(for:)` explains the check of an untested Mac
            onChange?()
            return false
        case .activate: break
        }
        pending = .activate(preset, targets)
        let accepted = drain()
        onChange?()
        return accepted
    }

    public func qualifyNext(for preset: CoolingPreset? = nil) {
        pending = nil
        notice = nil
        failure = nil
        guard enabled, !updatingHelper, version(of: reply) == .current, !qualifying else { onChange?(); return }
        if needsCheck {
            pending = .qualify([0]) // the helper always checks all fans together
            drain()
            onChange?()
            return
        }
        guard reply?.pairedControl == nil else { onChange?(); return }
        guard session == nil else { qualificationNotice(); onChange?(); return }
        let manual = preset.map(manualFans) ?? []
        let required = manual.isEmpty ? [0, 1].filter { !waitingFans.contains($0) } : manual
        guard !required.isEmpty, unavailableFans.isDisjoint(with: required),
              !required.contains(where: waitingFans.contains) else { onChange?(); return }
        pending = .qualify(required)
        drain()
        onChange?()
    }

    private func qualificationNotice() {
        if session != nil {
            notice = "Switch to System Auto before checking a fan."
        } else {
            notice = "Check the fan, then select the profile again."
        }
    }

    /// Registers or refreshes the helper on launch; approval in System Settings stays the user's step.
    public func connectAtLaunch() {
        if serviceStatus() != .requiresApproval { setup(askApproval: false) }
    }

    public func refreshStatus() {
        guard !updatingHelper else { return }
        guard enabled else {
            discardDisabledSession()
            return
        }
        if running == nil { start(.status) }
    }

    private func permitted(_ preset: CoolingPreset, _ targets: [Int?]) -> Bool {
        guard targets.count == fanCount else { return false }
        if preset.id == CoolingPreset.turbo.id { return targets.allSatisfy { $0 != nil } }
        return preset.rules.count == targets.count && zip(preset.rules, targets).allSatisfy { rule, value in
            rule == .system ? value == nil : value != nil
        }
    }

    private var pendingActivation: Bool {
        if case .activate = pending { return true }
        return false
    }

    @discardableResult
    private func drain(afterStatus: Bool = false) -> Bool {
        guard running == nil, let intent = pending else { return true }
        if checkStarted != nil, case .activate(let preset, _) = intent, manualFans(preset).isEmpty {
            pending = nil
            // Without a lease the fans are already on their way back to macOS.
            guard let lease = reply?.lease else { return true }
            checkStarted = nil
            start(.release(lease), forUser: true, caller: "fan check cancelled")
            return true
        }
        guard enabled, !qualifying else { pending = nil; return false }
        if case .activate(let preset, _) = intent, manualFans(preset).isEmpty, let session {
            pending = nil
            start(.release(session.lease), forUser: true, caller: "profile without manual fans")
            return true
        }
        guard let reply, canInspectQualification(reply) else {
            if afterStatus { pending = nil; return false }
            start(.status)
            return true
        }
        pending = nil
        switch intent {
        case .qualify(let required):
            guard session == nil, unavailableFans.isDisjoint(with: required), !required.contains(where: waitingFans.contains),
                  let fan = required.first(where: { !reply.qualified.contains($0) }) else { return false }
            start(.qualify(fan))
        case .activate(let preset, let readTargets):
            let required = manualFans(preset)
            if reply.pairedControl != nil {
                guard action(for: preset) == .activate else { return false }
            } else {
                guard unavailableFans.isDisjoint(with: required), !required.contains(where: waitingFans.contains) else { return false }
            }
            if preset.id == CoolingPreset.system.id {
                if !afterStatus { start(.status, forUser: true); return true }
                return activeProfileID == CoolingPreset.system.id
            }
            let targets = readTargets()
            sessionLog.notice("drain \(preset.id, privacy: .public): targets \(String(describing: targets), privacy: .public)")
            guard permitted(preset, targets) else {
                if let session { start(.release(session.lease), caller: "activate: readings or limits missing") }
                notice = "Fresh readings or valid fan limits are missing for this profile."
                return false
            }
            if targets.allSatisfy({ $0 == nil }) {
                if let session { start(.release(session.lease), forUser: true, caller: "activate: all targets system") }
                else if !afterStatus { start(.status, forUser: true) }
                else { return activeProfileID == CoolingPreset.system.id }
                return true
            }
            guard pairedControl || required.allSatisfy(reply.qualified.contains) else { qualificationNotice(); return false }
            start(.apply(preset, targets, session?.lease, lowPower), forUser: true)
        }
        return true
    }

    public func tick(presetTargets: (CoolingPreset) -> [Int?], visible: Bool) {
        guard !updatingHelper else { return }
        guard enabled else {
            discardDisabledSession()
            return
        }
        guard running == nil else { return }
        if let probe, now() - probe.started > 16 {
            disconnect()
            notice = "The fan check did not finish. Check the helper status."
            onChange?()
        } else if checkStarted != nil {
            start(reply?.lease.map(Request.heartbeat) ?? .status)
        } else if let session {
            let targets = presetTargets(session.preset)
            if !permitted(session.preset, targets) {
                start(.release(session.lease), caller: "tick: targets \(targets)")
                notice = "Readings are stale. Handoff to macOS was requested."
            } else if (targets != session.targets || lowPower != session.lowPower) && (reply?.state != "starting" || isMaximum(targets)) {
                start(.apply(session.preset, targets, session.lease, lowPower))
            } else {
                start(.heartbeat(session.lease))
            }
        } else if now() - lastPoll >= (qualifying || reply?.state == "recovery" ? 1 : (visible ? 5 : 15)) {
            refreshStatus()
        }
    }

    /// Full speed answers heat and cannot wait for a spin-up to end. Other changes do: the helper gives a spin-up 30 s in all.
    private func isMaximum(_ targets: [Int?]) -> Bool { !targets.isEmpty && targets == reply?.fans.map(\.maximum) }

    public func retirePreset(_ id: String) {
        if case .activate(let preset, _) = pending, preset.id == id { pending = nil }
        if case .apply(let preset, _, _, _) = running, preset.id == id { disconnect(); return }
        if session?.preset.id == id { disconnect() }
    }

    private func start(_ operation: Request, forUser: Bool = false, caller: String = #function) {
        guard enabled, running == nil else { return }
        running = operation
        lastPoll = now()
        if case .release = operation { sessionLog.notice("release requested by \(caller, privacy: .public)") }
        let ticket = generation
        Task {
            guard ticket == generation, enabled else {
                if ticket == generation { disconnect() }
                return
            }
            do {
                let result: CoolingReply
                switch operation {
                case .status: result = try await channel.status()
                case .qualify(let index): result = try await channel.qualify(fan: index)
                case .apply(_, let targets, let lease, let lowPower):
                    result = try await channel.apply(targets, lease: lease, lowPower: lowPower)
                case .heartbeat(let token): result = try await channel.heartbeat(lease: token)
                case .release(let token): result = try await channel.release(lease: token)
                }
                guard ticket == generation else { return }
                running = nil
                guard enabled else {
                    let alert = (forUser || pendingActivation) && !retrying
                    disconnect()
                    if alert { onActivationFailure?() }
                    return
                }
                if handleVersionMismatch(result, operation: operation) {
                    onChange?()
                    return
                }
                updateError = nil
                unanswered = 0
                let failedSession = session != nil && result.failedTargets != nil && result.issue?.passes != true
                // Every target change flips starting/confirmed; only other changes and failures are worth a line.
                let routine = ["starting", "confirmed"].contains(result.state) && ["starting", "confirmed"].contains(reply?.state ?? "")
                if (result.state != reply?.state && !routine) || result.issue != nil || result.failedTargets != nil {
                    sessionLog.notice("""
                        \(String(describing: operation).prefix(12), privacy: .public) -> \(result.state, privacy: .public) \
                        issue: \(result.issue.map { "\($0)" } ?? "-", privacy: .public) \
                        message: \(result.message, privacy: .public) \
                        targets: \(String(describing: result.failedTargets), privacy: .public) \
                        actual: \(String(describing: result.failedActual), privacy: .public)
                        """)
                }
                receive(result, for: operation)
                let hadWaitingActivation = pendingActivation
                var failed = false
                if forUser && pending == nil {
                    switch operation {
                    case .apply(let preset, _, _, _): failed = activeProfileID != preset.id && startingProfileID != preset.id
                    case .release: failed = activeProfileID != CoolingPreset.system.id && result.state != "recovery"
                    case .status: failed = activeProfileID != CoolingPreset.system.id
                    default: break
                    }
                }
                let isStatus: Bool
                if case .status = operation { isStatus = true } else { isStatus = false }
                let accepted = drain(afterStatus: isStatus)
                if failedSession || (!retrying && (failed || (hadWaitingActivation && !accepted))) { onActivationFailure?() }
            } catch {
                guard ticket == generation else { return }
                let alert = (forUser || pendingActivation) && !retrying
                let idle = session == nil && probe == nil && checkStarted == nil
                var checking = checkStarted != nil
                if case .qualify = operation { checking = true }
                var lost = session != nil
                if case .apply = operation { lost = true }
                disconnect()
                if lost {
                    // Dropping the connection makes the helper return the fans: same as a lost heartbeat, so the profile resumes.
                    helperEnded = (.leaseExpired, now())
                    sessionLog.notice("\(String(describing: operation).prefix(12), privacy: .public) got no answer, session dropped: \(error.localizedDescription, privacy: .public)")
                }
                notice = "The helper did not confirm the request. Check macOS approval and try again."
                if checking { onCheckFinished?(statusText) }
                if alert { onActivationFailure?() }
                // An app update can replace the helper's binary under a running helper, whose signature then
                // no longer checks out: it never answers, so it is never seen as older. Restart it once; a rejected
                // signature stays rejected until then, so it does not wait for the third try.
                let rejected = (error as? CocoaError)?.code.rawValue == NSXPCConnectionCodeSigningRequirementFailure
                if case .status = operation { unanswered += rejected ? 3 : 1 }
                if unanswered >= 3, idle, !attemptedUpdate, serviceStatus() == .enabled {
                    sessionLog.notice("helper unreachable (\(error.localizedDescription, privacy: .public)): registering it again")
                    attemptedUpdate = true
                    unanswered = 0
                    registerHelperAgain()
                }
            }
            onChange?()
        }
    }

    private func confirmed(_ candidate: Session, by result: CoolingReply) -> Bool {
        guard result.lease == candidate.lease, result.fans.count == candidate.targets.count,
              Set(result.fans.map(\.index)) == Set(candidate.targets.indices) else { return false }
        return result.fans.allSatisfy { fan in
            if let rpm = candidate.targets[fan.index] {
                guard result.verified.contains(fan.index), fan.mode == 1, fan.target == rpm else { return false }
                return result.pairedControl != true || follows(fan.actual, rpm)
            }
            return [0, 3].contains(fan.mode)
        }
    }

    private func receive(_ result: CoolingReply, for operation: Request) {
        updateUnavailableFans(result, for: operation)
        let previous = session
        blockedPreset = nil
        reply = result
        lastReadback = now()
        let checked = endsCheck(result, after: operation)
        guard checkStarted == nil else { return }
        defer { if checked { onCheckFinished?(result.pairedControl == true ? nil : statusText) } }
        if result.state == "confirmed" || result.state == "starting" {
            let candidate: Session?
            if case .apply(_, _, nil, _) = operation { provenLease = nil } // A new session proves itself again.
            if case let .apply(preset, targets, oldToken, lowPower) = operation {
                if let token = result.lease, !token.isEmpty, oldToken == nil || oldToken == token {
                    candidate = Session(preset: preset, targets: targets, lease: token, lowPower: lowPower)
                } else { candidate = nil }
            } else { candidate = previous }
            if case .release = operation {
                session = nil
                channel.disconnect()
                notice = "The controller did not confirm handoff to macOS."
                return
            }
            if let candidate {
                // The lease already belongs to this request while the tachometers are settling.
                // Fresh evidence is required before marking it confirmed.
                if result.state == "starting" && result.lease == candidate.lease {
                    session = candidate
                    return
                }
                if result.state == "confirmed" && confirmed(candidate, by: result) {
                    session = candidate
                    provenLease = candidate.lease
                    return
                }
            }
            if case .apply(let requested, _, _, _) = operation, let previous,
               manualFans(requested).contains(where: waitingFans.contains), confirmed(previous, by: result) {
                // The new profile could not start. The helper still confirms our existing lease and targets.
                session = previous
                return
            }
            session = nil
            if previous != nil || result.lease != nil {
                channel.disconnect()
                notice = "The controller did not confirm the requested speeds. The session was closed."
            }
            return
        }
        session = nil
        if result.state == "qualifying" {
            if case .qualify(let index) = operation, result.lease != nil { probe = (index, now()) }
            return
        }
        let endedProbe = probe
        probe = nil
        if ["automatic", "qualified", "unverifiedHardware"].contains(result.state) {
            if let endedProbe {
                let fan = "F\(endedProbe.fan)"
                if result.qualified.contains(endedProbe.fan) {
                    notice = "\(fan): response and return to Auto confirmed."
                } else if waitingFans.contains(endedProbe.fan) {
                    notice = nil
                } else {
                    notice = "\(fan): the check did not confirm a response. Manual control is unavailable."
                }
            } else if case .apply = operation {
                notice = "The controller did not confirm application of the profile."
            } else if case .heartbeat = operation {
                notice = "The manual control session ended."
            }
            return
        }
        if result.failedTargets != nil || result.issue != nil ||
            (result.state == "rejected" && result.pairedControl != nil && !result.message.isEmpty) {
            let readings = failedReadings(result)
            let detail = result.issue?.explanation ?? coolingText(result.message)
            failure = (detail, readings.isEmpty ? "" : readings + " RPM.")
            // Later status replies repeat the failure and must not restart the wait.
            var refused = false
            if case .apply = operation { refused = true }
            if previous != nil || refused, let issue = result.issue { helperEnded = (issue, now()) }
            notice = nil
            reportStall(result, in: previous)
            return
        }
        if result.state == "recovery" {
            // Keep the same connection so the helper can publish final handoff or failure evidence.
            notice = nil
            return
        }
        if previous != nil || endedProbe != nil { channel.disconnect() }
        if case .status = operation, previous == nil, endedProbe == nil { return }
        switch result.state {
        case "rejected", "invalid":
            notice = "The controller rejected the command. The profile was not applied."
        case "conflict":
            notice = "Another process controls the fans."
        case "expired":
            notice = "The session expired. Select the profile again to apply it."
        default:
            notice = "The helper did not confirm the controller state."
        }
    }

    public func stopForSleep() { disconnect() }
    private func discardDisabledSession() {
        guard session != nil || running != nil || reply != nil else { return }
        let blocked = blockedPreset
        disconnect()
        blockedPreset = blocked
        onChange?()
    }

    public func disconnect() {
        generation += 1
        channel.disconnect()
        session = nil
        reply = nil
        running = nil
        pending = nil
        blockedPreset = nil
        probe = nil
        checkStarted = nil
        notice = nil
        failure = nil
        lastPoll = -Double.infinity
        onChange?()
    }
}

// MARK: - Helper version

extension CoolingCoordinator {
    private func handleVersionMismatch(_ result: CoolingReply, operation: Request) -> Bool {
        let helperVersion = version(of: result)
        guard helperVersion != .current else { return false }
        let wasBusy = pending != nil || probe != nil || session != nil || checkStarted != nil
        if session != nil || probe != nil { channel.disconnect() }
        pending = nil
        session = nil
        probe = nil
        checkStarted = nil
        blockedPreset = nil
        notice = nil
        reply = result
        lastReadback = now()
        guard case .status = operation, helperVersion == .older, !wasBusy,
              !attemptedUpdate, canReplace(result) else { return true }
        attemptedUpdate = true
        registerHelperAgain()
        return true
    }

    /// Restarts the helper from the installed app, which also replaces an older one.
    private func registerHelperAgain() {
        updatingHelper = true
        updateError = nil
        unavailableFans.removeAll()
        channel.disconnect()
        reply = nil
        let ticket = generation
        Task {
            defer { updatingHelper = false; onChange?() }
            guard ticket == generation, enabled else { return }
            do {
                try await refreshRegistration()
            } catch {
                if ticket == generation { updateError = coolingText(error.localizedDescription) }
            }
            if ticket == generation && enabled {
                start(.status)
            }
        }
    }
}

// MARK: - Fan check of an untested Mac

extension CoolingCoordinator {
    /// Whether `result` ends the check; while it goes on, `checkStarted` stays set.
    private func endsCheck(_ result: CoolingReply, after operation: Request) -> Bool {
        var checking = checkStarted != nil
        if case .qualify = operation, result.pairedControl != nil { checking = true }
        guard checking else { return false }
        let started = checkStarted ?? now()
        // The helper bounds every step; the limit here only covers one that never settles.
        let goesOn = (result.fanCheck == .running || result.state == "recovery") && now() - started < 120
        checkStarted = goesOn ? started : nil
        return !goesOn
    }
}

// MARK: - Fans that fail or refuse manual control

extension CoolingCoordinator {
    /// The helper's own tolerance.
    private func follows(_ actual: Int, _ target: Int) -> Bool {
        actual > 0 && abs(actual - target) <= max(120, target / 20)
    }

    /// "F0 2900 → 2900 · F1 0 → 2900" from the readings the helper took when it gave up.
    private func failedReadings(_ result: CoolingReply, where include: (_ actual: Int?, _ target: Int) -> Bool = { _, _ in true }) -> String {
        let targets = result.failedTargets ?? []
        return targets.indices.compactMap { index -> String? in
            guard let target = targets[index] else { return nil }
            let actual = result.failedActual.flatMap { $0.indices.contains(index) ? $0[index] : nil }
            return include(actual, target) ? "F\(index) \(actual.map(String.init) ?? "—") → \(target)" : nil
        }.joined(separator: " · ")
    }

    private func reportStall(_ result: CoolingReply, in ended: Session?) {
        guard let ended, ended.lease == provenLease else { return }
        let stalled: String
        switch result.issue {
        case .rampTimeout: stalled = failedReadings(result) { actual, target in actual.map { !follows($0, target) } ?? true }
        // A stopped fan can overheat the CPU before the ramp times out; a spinning one is not to blame.
        case .thermalLimit: stalled = failedReadings(result) { actual, _ in actual == 0 }
        default: return
        }
        if !stalled.isEmpty { onFanStall?(stalled) }
    }

    private func updateUnavailableFans(_ result: CoolingReply, for operation: Request) {
        if let reported = result.manualUnavailable {
            unavailableFans = Set(reported.filter { (0...1).contains($0) })
        } else {
            // Build 5 only returned text. Its original qualifier always started at the first missing fan.
            let ordinaryRefusal = "Контроллер отклонил обычный переход в ручной режим. Исходное владение подтверждено."
            if result.message == ordinaryRefusal {
                if case .qualify(let index) = operation {
                    unavailableFans.insert(index)
                } else if case .status = operation, result.state == "unverifiedHardware",
                          result.qualified.isEmpty, unavailableFans.isEmpty, complete(result.fans), result.fans.allSatisfy({ [0, 3].contains($0.mode) }) {
                    unavailableFans.insert(0)
                }
            }
            unavailableFans.subtract(result.qualified)
        }
    }
}
