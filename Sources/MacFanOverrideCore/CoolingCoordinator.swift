import AppKit
import ServiceManagement

protocol CoolingChannel: AnyObject, Sendable {
    func status() async throws -> CoolingReply
    func qualify(fan: Int) async throws -> CoolingReply
    func apply(_ targets: [Int?], lease: String?) async throws -> CoolingReply
    func heartbeat(lease: String) async throws -> CoolingReply
    func release(lease: String) async throws -> CoolingReply
    func disconnect()
}

extension CoolingClient: CoolingChannel {}

enum CoolingAction { case activate, setup, qualify, wait, unavailable }

@MainActor
final class CoolingCoordinator {
    private struct Session {
        let preset: CoolingPreset
        let targets: [Int?]
        let lease: String
    }

    private enum Intent {
        case activate(CoolingPreset, () -> [Int?])
        case qualify([Int])
    }

    private enum Request {
        case status
        case apply(CoolingPreset, [Int?], String?)
        case heartbeat(Session)
        case release(String)
        case qualify(Int)
    }

    private enum HelperVersion { case current, checking, older, incompatible }

    private let channel: CoolingChannel
    private let serviceStatus: () -> SMAppService.Status
    private let register: () throws -> Void
    private let expectedHelperBuild: String?
    private let refreshRegistration: () async throws -> Void
    private let openSettings: () -> Void
    private let now: () -> Double
    private let controlAvailable: Bool
    private var session: Session?
    private var reply: CoolingReply?
    private var running: Request?
    private var pending: Intent?
    private var probe: (fan: Int, started: Double)?
    private var generation = 0
    private var lastPoll = -Double.infinity
    private var lastReadback = -Double.infinity
    private var notice: (String, String)?
    private var failure: (ru: String, en: String, readings: String)?
    private var blockedPreset: CoolingPreset?
    private var unavailableFans = Set<Int>()
    private var updatingHelper = false
    private var attemptedUpdate = false
    private var updateError: (ru: String, en: String)?
    var onChange: (() -> Void)?
    var onActivationFailure: (() -> Void)?

    convenience init() {
        let service = CoolingClient.service
        let installedBuild = CoolingClient.installedHelperBuild
        self.init(channel: CoolingClient(), controlAvailable: installedBuild != nil,
                  serviceStatus: { service.status }, register: { try service.register() },
                  expectedHelperBuild: installedBuild)
    }

    init(channel: CoolingChannel, controlAvailable: Bool, serviceStatus: @escaping () -> SMAppService.Status,
         register: @escaping () throws -> Void, expectedHelperBuild: String? = nil,
         refreshRegistration: @escaping () async throws -> Void = { try await CoolingClient.refreshRegistration() },
         openSettings: @escaping () -> Void = { SMAppService.openSystemSettingsLoginItems() },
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
    private var waitingFans: [Int] { reply?.waitingForSystemFans ?? [] }
    private var pairedControl: Bool { reply?.pairedControl == true }
    var startingProfileID: String? {
        guard reply?.state == "starting", now() - lastReadback < 8 else { return nil }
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
        ["automatic", "qualified", "unverifiedHardware"].contains(result.state) &&
        result.lease == nil && result.verified.isEmpty && result.fans.count == 2 &&
        Set(result.fans.map(\.index)) == [0, 1] && result.fans.allSatisfy { [0, 3].contains($0.mode) && $0.actual >= 0 }
    }

    var activeProfileID: String? {
        guard enabled, let reply, now() - lastReadback < (session == nil ? 21 : 8),
              reply.fans.count == 2, reply.fans.allSatisfy({ $0.actual >= 0 }) else { return nil }
        if let session { return reply.state == "confirmed" ? session.preset.id : nil }
        if reply.pairedControl != nil && reply.systemControlConfirmed != true { return nil }
        let returnedFromRefusal = reply.state == "rejected" &&
            (pairedControl ? reply.systemControlConfirmed == true : !unavailableFans.isDisjoint(with: reply.verified))
        guard ["automatic", "qualified", "unverifiedHardware"].contains(reply.state) || returnedFromRefusal, Set(reply.fans.map(\.index)) == [0, 1],
              reply.fans.allSatisfy({ [0, 3].contains($0.mode) }) else { return nil }
        return CoolingPreset.system.id
    }

    var needsSetup: Bool { !updatingHelper && (!enabled || (unavailableFans.isEmpty && waitingFans.isEmpty && needsQualification)) }
    var needsQualification: Bool {
        guard enabled, !updatingHelper, version(of: reply) == .current, let reply, reply.pairedControl == nil else { return false }
        return [0, 1].contains { !unavailableFans.contains($0) && !waitingFans.contains($0) && !reply.qualified.contains($0) }
    }
    var setupTitle: String {
        guard controlAvailable else { return L("Помощник недоступен", "Helper unavailable") }
        if enabled && version(of: reply) == .older { return L("Обновить помощника", "Update helper") }
        switch serviceStatus() {
        case .enabled: return L("Проверить вентиляторы…", "Check fans…")
        case .requiresApproval: return L("Разрешить в macOS…", "Allow in macOS…")
        default: return L("Подключить помощник…", "Connect helper…")
        }
    }
    private var qualifying: Bool {
        if case .qualify = running { return true }
        return probe != nil || reply?.state == "qualifying"
    }

    private func manualFans(_ preset: CoolingPreset) -> [Int] {
        if preset.id == CoolingPreset.system.id { return [] }
        if preset.id == CoolingPreset.turbo.id { return [0, 1] }
        return preset.rules.indices.filter { preset.rules[$0] != .system }
    }

    func action(for preset: CoolingPreset) -> CoolingAction {
        if updatingHelper { return .wait }
        guard enabled else { return .setup }
        switch version(of: reply) {
        case .checking, .incompatible: return .wait
        case .older: return reply.map(canReplace) == true ? .setup : .wait
        case .current: break
        }
        let required = manualFans(preset)
        if reply?.pairedControl != nil {
            if required.isEmpty && session != nil { return .activate }
            if let state = reply?.state, ["conflict", "recovery", "unavailable"].contains(state) { return .unavailable }
            if let state = reply?.state, ["automatic", "rejected"].contains(state), reply?.systemControlConfirmed != true { return .wait }
            guard pairedControl else { return .unavailable }
            if required.count == 1 { return .unavailable }
            if reply?.state == "starting" { return .wait }
            return .activate
        }
        if required.contains(where: { unavailableFans.contains($0) && !waitingFans.contains($0) }) { return .unavailable }
        guard !qualifying else { return .wait }
        if required.contains(where: waitingFans.contains) { return .wait }
        if let reply, canInspectQualification(reply), !required.allSatisfy(reply.qualified.contains) { return .qualify }
        return .activate
    }

    func actionTitle(for preset: CoolingPreset) -> String {
        if updatingHelper { return L("Обновляем помощника…", "Updating helper…") }
        if enabled && action(for: preset) == .wait && version(of: reply) != .current {
            return L("Ожидаем ответа службы…", "Waiting for helper…")
        }
        switch action(for: preset) {
        case .unavailable:
            if pairedControl && manualFans(preset).count == 1 { return L("Смешанный режим недоступен", "Mixed mode unavailable") }
            return L("Ручной режим недоступен", "Manual control unavailable")
        case .setup: return setupTitle
        case .qualify: return L("Проверить вентилятор…", "Check fan…")
        case .wait:
            if pairedControl, session == nil, reply?.systemControlConfirmed == false {
                return L("Ожидаем авто…", "Waiting for Auto…")
            }
            if reply?.state == "starting" { return L("Разгон…", "Spinning up…") }
            if !qualifying && manualFans(preset).contains(where: waitingFans.contains) {
                return L("Ожидание запуска", "Waiting for spin-up")
            }
            return L("Проверяем вентилятор…", "Checking fan…")
        case .activate:
            return preset.id == CoolingPreset.system.id ? L("Включить авто", "Use System Auto") : L("Применить профиль", "Apply profile")
        }
    }

    private func canInspectQualification(_ result: CoolingReply) -> Bool {
        if result.state == "rejected" && result.pairedControl == true {
            return result.lease == nil && activeProfileID == CoolingPreset.system.id
        }
        return ["automatic", "qualified", "unverifiedHardware"].contains(result.state) ||
            (result.state == "confirmed" && session != nil)
    }

    func statusText(for preset: CoolingPreset) -> String {
        let action = action(for: preset)
        if let state = reply?.state, ["conflict", "recovery"].contains(state) { return statusText }
        if reply?.pairedControl == false && action == .unavailable {
            return L("Ручное управление недоступно для текущего состояния контроллера.", "Manual control is unavailable for the current controller state.")
        }
        if pairedControl && action == .unavailable && manualFans(preset).count == 1 {
            return L("Для этой модели выберите скорость или кривую для обоих вентиляторов. Управление одним при втором в авто пока не подтверждено.",
                     "Choose a speed or curve for both fans on this model. Independent control while the other fan stays in Auto is unverified.")
        }
        if action == .wait && !updatingHelper && !qualifying && version(of: reply) == .current {
            let stopped = manualFans(preset).filter(waitingFans.contains)
            if !stopped.isEmpty {
                let fans = stopped.map { "F" + String($0) }.joined(separator: ", ")
                return L("macOS остановила \(fans). Попробуйте снова после запуска вентиляторов.",
                         "macOS has stopped \(fans). Try again after the fans spin up.")
            }
        }
        guard action == .unavailable, !pairedControl else { return statusText }
        let rejected = manualFans(preset).filter { unavailableFans.contains($0) && !waitingFans.contains($0) }
            .map { "F" + String($0) }.joined(separator: ", ")
        let name = preset.displayName
        var text = L("Профиль «\(name)» недоступен. Контроллер отклонил ручной режим (\(rejected)).",
                     "“\(name)” is unavailable. The controller rejected manual control (\(rejected)).")
        if activeProfileID == CoolingPreset.system.id { text += L(" Охлаждением управляет macOS.", " macOS controls cooling.") }
        return text
    }

    var statusText: String {
        if !controlAvailable { return L("Управление вентиляторами доступно в установленном MacFanOverride.", "Fan control is available in the installed MacFanOverride app.") }
        if updatingHelper { return L("macOS обновляет фоновую службу MacFanOverride.", "macOS is updating the MacFanOverride background service.") }
        if let updateError, serviceStatus() != .requiresApproval {
            return L("Не удалось обновить помощника. ", "Could not update the helper. ") + L(updateError.ru, updateError.en)
        }
        if let notice { return L(notice.0, notice.1) }
        if let failure {
            let handoff = activeProfileID == CoolingPreset.system.id ? L("Управление у macOS.", "macOS is in control.") :
                L("Ожидаем подтверждения авто.", "Waiting for confirmation of Auto.")
            return [L(failure.ru, failure.en), failure.readings, handoff].filter { !$0.isEmpty }.joined(separator: " ")
        }
        switch serviceStatus() {
        case .requiresApproval:
            if let blockedPreset {
                let name = blockedPreset.displayName
                return L("Профиль «\(name)» не применён. Разрешите MacFanOverride.app в фоновой активности macOS.",
                         "“\(name)” was not applied. Allow MacFanOverride.app in Background App Activity in System Settings.")
            }
            return L("Разрешите MacFanOverride.app в фоновой активности macOS.", "Allow MacFanOverride.app in Background App Activity in System Settings.")
        case .notRegistered, .notFound:
            return L("Подключите помощник, чтобы применять профили.", "Connect the helper to apply profiles.")
        default: break
        }
        switch version(of: reply) {
        case .incompatible: return L("Версия помощника несовместима. Откройте последнюю версию MacFanOverride.", "The helper version is incompatible. Open the latest MacFanOverride.")
        case .older:
            if reply.map(canReplace) == true { return L("Запущена предыдущая версия помощника. Обновите его, чтобы применять профили.", "An older helper is running. Update it to apply profiles.") }
            return L("Помощник обновится после подтверждения системного управления обоими вентиляторами.", "The helper can update once macOS control of both fans is confirmed.")
        default: break
        }
        if pending != nil { return L("Ожидаем ответ помощника…", "Waiting for the helper…") }
        switch running {
        case .apply(let preset, _, _): return L("Применяем профиль · ", "Applying profile · ") + preset.displayName
        case .release: return L("Возвращаем управление macOS…", "Returning control to macOS…")
        default: break
        }
        if qualifying { return L("Проверяем отклик вентилятора и возврат в авто…", "Checking fan response and return to Auto…") }
        guard let reply else { return L("Соединение с помощником…", "Connecting to the helper…") }
        switch reply.state {
        case "starting":
            guard let session, startingProfileID != nil else { return L("Ожидаем свежие обороты.", "Waiting for fresh fan speeds.") }
            let readings = reply.fans.sorted { $0.index < $1.index }.compactMap { fan -> String? in
                guard session.targets.indices.contains(fan.index), let target = session.targets[fan.index] else { return nil }
                return "F\(fan.index) \(fan.actual) → \(target)"
            }
            guard !readings.isEmpty else { return L("Разгон · ожидаем показания RPM.", "Spinning up · waiting for RPM readings.") }
            return L("Разгон · ", "Spinning up · ") + readings.joined(separator: " · ") + " RPM"
        case "confirmed":
            if let session {
                guard activeProfileID != nil else { return L("Ожидаем свежие RPM от контроллера.", "Waiting for fresh RPM readings.") }
                return L("Действует профиль · ", "Active profile · ") + session.preset.displayName
            }
            return L("Ручной режим принадлежит другому сеансу.", "Manual control belongs to another session.")
        case "automatic", "qualified":
            return activeProfileID == CoolingPreset.system.id ? L("Охлаждением управляет macOS.", "macOS controls cooling.") :
                L("Ожидается подтверждение режима macOS.", "Waiting for confirmation of macOS control.")
        case "unverifiedHardware":
            if !unavailableFans.isEmpty || !waitingFans.isEmpty {
                return activeProfileID == CoolingPreset.system.id ? L("Охлаждением управляет macOS.", "macOS controls cooling.") :
                    L("Контроллер не подтвердил текущий режим охлаждения.", "The controller did not confirm the current cooling mode.")
            }
            return L("Для ручного режима требуется проверка вентилятора.", "Check the fan before applying a manual profile.")
        case "conflict": return L("Вентиляторами управляет другая программа.", "Another application controls the fans.")
        case "recovery": return L("Помощник проверяет возврат управления macOS.", "The helper is verifying handoff to macOS.")
        default: return L("Контроллер не подтвердил режим вентиляторов.", "The controller did not confirm the fan mode.")
        }
    }

    func setup() { setup(askApproval: true) }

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
    func activate(_ preset: CoolingPreset, targets: @escaping () -> [Int?]) -> Bool {
        // Never retain a hardware command across approval or a qualification probe.
        pending = nil
        notice = nil
        failure = nil
        blockedPreset = nil
        switch action(for: preset) {
        case .setup: blockedPreset = preset; onChange?(); return false
        case .wait, .unavailable: onChange?(); return false
        case .qualify: qualificationNotice(); onChange?(); return false
        case .activate: break
        }
        pending = .activate(preset, targets)
        let accepted = drain()
        onChange?()
        return accepted
    }

    func qualifyNext(for preset: CoolingPreset? = nil) {
        pending = nil
        notice = nil
        failure = nil
        guard enabled, !updatingHelper, version(of: reply) == .current, !qualifying else { onChange?(); return }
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
            notice = ("Перед проверкой вентилятора включите системный авто.", "Switch to System Auto before checking a fan.")
        } else {
            notice = ("Проверьте вентилятор, затем снова выберите профиль.", "Check the fan, then select the profile again.")
        }
    }

    /// Registers or refreshes the helper on launch; approval in System Settings stays the user's step.
    func connectAtLaunch() {
        if serviceStatus() != .requiresApproval { setup(askApproval: false) }
    }

    func refreshStatus() {
        guard !updatingHelper else { return }
        guard enabled else {
            discardDisabledSession()
            return
        }
        if running == nil { start(.status) }
    }

    private func permitted(_ preset: CoolingPreset, _ targets: [Int?]) -> Bool {
        guard targets.count == 2 else { return false }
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
        guard enabled, !qualifying else { pending = nil; return false }
        if case .activate(let preset, _) = intent, manualFans(preset).isEmpty, let session {
            pending = nil
            start(.release(session.lease), forUser: true)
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
            guard permitted(preset, targets) else {
                if let session { start(.release(session.lease)) }
                notice = ("Нет свежих показаний или допустимых границ для профиля.", "Fresh readings or valid fan limits are missing for this profile.")
                return false
            }
            if targets.allSatisfy({ $0 == nil }) {
                if let session { start(.release(session.lease), forUser: true) }
                else if !afterStatus { start(.status, forUser: true) }
                else { return activeProfileID == CoolingPreset.system.id }
                return true
            }
            guard pairedControl || required.allSatisfy(reply.qualified.contains) else { qualificationNotice(); return false }
            start(.apply(preset, targets, session?.lease), forUser: true)
        }
        return true
    }

    func tick(presetTargets: (CoolingPreset) -> [Int?], visible: Bool) {
        guard !updatingHelper else { return }
        guard enabled else {
            discardDisabledSession()
            return
        }
        guard running == nil else { return }
        if let probe, now() - probe.started > 16 {
            disconnect()
            notice = ("Проверка вентилятора не завершилась. Уточните состояние помощника.", "The fan check did not finish. Check the helper status.")
            onChange?()
        } else if let session {
            let targets = presetTargets(session.preset)
            if !permitted(session.preset, targets) {
                start(.release(session.lease))
                notice = ("Показания устарели. Запрошен возврат управления macOS.", "Readings are stale. Handoff to macOS was requested.")
            } else if targets != session.targets && reply?.state != "starting" {
                start(.apply(session.preset, targets, session.lease))
            } else {
                start(.heartbeat(session))
            }
        } else if now() - lastPoll >= (qualifying || reply?.state == "recovery" ? 1 : (visible ? 5 : 15)) {
            refreshStatus()
        }
    }

    func retirePreset(_ id: String) {
        if case .activate(let preset, _) = pending, preset.id == id { pending = nil }
        if case .apply(let preset, _, _) = running, preset.id == id { disconnect(); return }
        if session?.preset.id == id { disconnect() }
    }

    private func start(_ operation: Request, forUser: Bool = false) {
        guard enabled, running == nil else { return }
        running = operation
        lastPoll = now()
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
                case .apply(_, let targets, let lease): result = try await channel.apply(targets, lease: lease)
                case .heartbeat(let s): result = try await channel.heartbeat(lease: s.lease)
                case .release(let token): result = try await channel.release(lease: token)
                }
                guard ticket == generation else { return }
                running = nil
                guard enabled else {
                    let alert = forUser || pendingActivation
                    disconnect()
                    if alert { onActivationFailure?() }
                    return
                }
                if handleVersionMismatch(result, operation: operation) {
                    onChange?()
                    return
                }
                updateError = nil
                let failedSession = session != nil && result.failedTargets != nil
                receive(result, for: operation)
                let hadWaitingActivation = pendingActivation
                var failed = false
                if forUser && pending == nil {
                    switch operation {
                    case .apply(let preset, _, _): failed = activeProfileID != preset.id && startingProfileID != preset.id
                    case .release: failed = activeProfileID != CoolingPreset.system.id && result.state != "recovery"
                    case .status: failed = activeProfileID != CoolingPreset.system.id
                    default: break
                    }
                }
                let isStatus: Bool
                if case .status = operation { isStatus = true } else { isStatus = false }
                let accepted = drain(afterStatus: isStatus)
                if failed || failedSession || (hadWaitingActivation && !accepted) { onActivationFailure?() }
            } catch {
                guard ticket == generation else { return }
                let alert = forUser || pendingActivation
                disconnect()
                notice = ("Помощник не подтвердил команду. Проверьте разрешение macOS и повторите запрос.", "The helper did not confirm the request. Check macOS approval and try again.")
                if alert { onActivationFailure?() }
            }
            onChange?()
        }
    }

    private func handleVersionMismatch(_ result: CoolingReply, operation: Request) -> Bool {
        let helperVersion = version(of: result)
        guard helperVersion != .current else { return false }
        let wasBusy = pending != nil || probe != nil || session != nil
        if session != nil || probe != nil { channel.disconnect() }
        pending = nil
        session = nil
        probe = nil
        blockedPreset = nil
        notice = nil
        reply = result
        lastReadback = now()
        guard case .status = operation, helperVersion == .older, !wasBusy,
              !attemptedUpdate, canReplace(result) else { return true }
        attemptedUpdate = true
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
        return true
    }

    private func confirmed(_ candidate: Session, by result: CoolingReply) -> Bool {
        guard result.lease == candidate.lease, result.fans.count == candidate.targets.count,
              Set(result.fans.map(\.index)) == Set(candidate.targets.indices) else { return false }
        return result.fans.allSatisfy { fan in
            if let rpm = candidate.targets[fan.index] {
                guard result.verified.contains(fan.index), fan.mode == 1, fan.target == rpm else { return false }
                return result.pairedControl != true || (fan.actual > 0 && abs(fan.actual - rpm) <= max(120, rpm / 20))
            }
            return [0, 3].contains(fan.mode)
        }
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
                          result.qualified.isEmpty, unavailableFans.isEmpty, result.fans.count == 2,
                          Set(result.fans.map(\.index)) == [0, 1], result.fans.allSatisfy({ [0, 3].contains($0.mode) }) {
                    unavailableFans.insert(0)
                }
            }
            unavailableFans.subtract(result.qualified)
        }
    }

    private func receive(_ result: CoolingReply, for operation: Request) {
        updateUnavailableFans(result, for: operation)
        let previous = session
        blockedPreset = nil
        reply = result
        lastReadback = now()
        if result.state == "confirmed" || result.state == "starting" {
            let candidate: Session?
            if case let .apply(preset, targets, oldToken) = operation {
                if let token = result.lease, !token.isEmpty, oldToken == nil || oldToken == token {
                    candidate = Session(preset: preset, targets: targets, lease: token)
                } else { candidate = nil }
            } else { candidate = previous }
            if case .release = operation {
                session = nil
                channel.disconnect()
                notice = ("Контроллер не подтвердил возврат управления macOS.", "The controller did not confirm handoff to macOS.")
                return
            }
            if let candidate {
                // The lease already belongs to this request while the tachometers are settling.
                // Fresh evidence is required before marking it confirmed.
                if result.state == "starting" && result.lease == candidate.lease {
                    session = candidate
                    return
                }
                if result.state == "confirmed" && confirmed(candidate, by: result) { session = candidate; return }
            }
            if case .apply(let requested, _, _) = operation, let previous,
               manualFans(requested).contains(where: waitingFans.contains), confirmed(previous, by: result) {
                // The new profile could not start. The helper still confirms our existing lease and targets.
                session = previous
                return
            }
            session = nil
            if previous != nil || result.lease != nil {
                channel.disconnect()
                notice = ("Контроллер не подтвердил ожидаемые обороты. Сеанс завершён.", "The controller did not confirm the requested speeds. The session was closed.")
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
                    notice = ("\(fan): отклик и возврат в авто подтверждены.", "\(fan): response and return to Auto confirmed.")
                } else if waitingFans.contains(endedProbe.fan) {
                    notice = nil
                } else {
                    notice = ("\(fan): проверка не подтвердила отклик. Ручной режим недоступен.", "\(fan): the check did not confirm a response. Manual control is unavailable.")
                }
            } else if case .apply = operation {
                notice = ("Контроллер не подтвердил применение профиля.", "The controller did not confirm application of the profile.")
            } else if case .heartbeat = operation {
                notice = ("Сеанс ручного управления завершён.", "The manual control session ended.")
            }
            return
        }
        if result.failedTargets != nil || result.issue != nil ||
            (result.state == "rejected" && result.pairedControl != nil && !result.message.isEmpty) {
            let targets = result.failedTargets ?? []
            let readings = targets.indices.compactMap { index -> String? in
                guard let target = targets[index] else { return nil }
                let actual = result.failedActual.flatMap { $0.indices.contains(index) ? $0[index] : nil }
                return "F\(index) \(actual.map(String.init) ?? "—") → \(target)"
            }.joined(separator: " · ")
            let detail = result.issue?.explanation ?? coolingText(result.message)
            failure = (detail.0, detail.1, readings.isEmpty ? "" : readings + " RPM.")
            notice = nil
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
            notice = ("Контроллер отклонил команду. Профиль не применён.", "The controller rejected the command. The profile was not applied.")
        case "conflict":
            notice = ("Вентиляторами управляет другой процесс.", "Another process controls the fans.")
        case "expired":
            notice = ("Сеанс истёк. Чтобы применить профиль, выберите его снова.", "The session expired. Select the profile again to apply it.")
        default:
            notice = ("Помощник не подтвердил состояние контроллера.", "The helper did not confirm the controller state.")
        }
    }

    func stopForSleep() { disconnect() }
    private func discardDisabledSession() {
        guard session != nil || running != nil || reply != nil else { return }
        let blocked = blockedPreset
        disconnect()
        blockedPreset = blocked
        onChange?()
    }

    func disconnect() {
        generation += 1
        channel.disconnect()
        session = nil
        reply = nil
        running = nil
        pending = nil
        blockedPreset = nil
        probe = nil
        notice = nil
        failure = nil
        lastPoll = -Double.infinity
        onChange?()
    }
}
