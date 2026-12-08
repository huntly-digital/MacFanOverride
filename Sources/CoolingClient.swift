import Foundation
import ServiceManagement
import Synchronization

private final class CoolingReplyGate: Sendable {
    private let continuation: Mutex<CheckedContinuation<CoolingReply, Error>?>
    private let invalidate: @Sendable () -> Void
    init(_ value: CheckedContinuation<CoolingReply, Error>, invalidate: @escaping @Sendable () -> Void) {
        continuation = Mutex(value)
        self.invalidate = invalidate
    }
    @discardableResult func finish(_ result: Result<CoolingReply, Error>) -> Bool {
        let saved = continuation.withLock { $0.take() }
        saved?.resume(with: result)
        return saved != nil
    }

    func failIfLate() {
        if finish(.failure(CoolingFailure.reason("Хелпер не ответил вовремя."))) { invalidate() }
    }
}

/// Helper and XPC failures arrive as Russian text; English UI looks them up here.
// shortcut: keyed by the exact Russian string, a new helper message falls back to Russian until it is added here.
private let coolingEnglish: [String: String] = [
    "Mac засыпает.": "The Mac is going to sleep.",
    "Активен другой сеанс или идёт восстановление.": "Another session is active or recovery is in progress.",
    "Активен другой сеанс управления.": "Another control session is active.",
    "Владение изменилось при возврате управления.": "Ownership changed while handing control back.",
    "Возврат ожидает освобождения контроллера.": "The handoff is waiting for the controller to be released.",
    "Для этой версии примените профиль обоих вентиляторов.": "On this version, apply a profile to both fans.",
    "Изменился пользователь активного сеанса.": "The active session user changed.",
    "Контроллер сообщает неизвестное состояние вентиляторов.": "The controller reports an unknown fan state.",
    "Контроллер уже занят.": "The controller is already busy.",
    "Не подтверждён владелец общего режима.": "The owner of the shared mode is not confirmed.",
    "Не подтверждён владелец ранее начатого перехода.": "The owner of an earlier transition is not confirmed.",
    "Не удалось проверить требование подписи.": "Could not check the code signing requirement.",
    "Не удалось прочитать запрос.": "Could not read the request.",
    "Не удалось считать полный профиль AppleSMC.": "Could not read the full AppleSMC profile.",
    "Некорректный запрос.": "Invalid request.",
    "Нет записи о владении каналом.": "No ownership record for the channel.",
    "Обнаружен внешний общий режим контроллера.": "An external shared controller mode was detected.",
    "Ожидается исходный режим контроллера.": "Waiting for the original controller mode.",
    "Ожидается подтверждение возврата управления macOS.": "Waiting for confirmation that macOS has control.",
    "Ожидается подтверждение системного управления.": "Waiting for system control to be confirmed.",
    "Ожидается устойчивое подтверждение возврата macOS.": "Waiting for a stable confirmation that macOS has control.",
    "Повреждён журнал восстановления.": "The recovery journal is damaged.",
    "Повторное чтение не подтвердило возврат macOS.": "A second reading did not confirm that macOS has control.",
    "Ручная цель изменилась извне.": "The manual target was changed externally.",
    "Сеанс истёк.": "The session expired.",
    "Сеанс управления истёк.": "The control session expired.",
    "Служба недоступна.": "The service is unavailable.",
    "Совместимость ручного режима одного вентилятора с системным режимом второго не подтверждена.":
        "Manual mode on one fan alongside system mode on the other is not verified.",
    "Требуется подпись Apple Development или Developer ID той же команды.":
        "An Apple Development or Developer ID signature from the same team is required.",
    "Управление macOS подтверждено.": "macOS control is confirmed.",
    "Управление занято другой программой.": "Another app is controlling the fans.",
    "Хелпер не ответил вовремя.": "The helper did not respond in time.",
    "Цель выходит за аппаратные пределы.": "The target is outside the hardware limits.",
    "Чужой сеанс управления.": "This control session belongs to someone else.",
    "Эта версия системы не проверена.": "This macOS version is not verified.",
    "Эта модель Mac не проверена.": "This Mac model is not verified.",
]

/// Russian and English text for a helper message or error description.
func coolingText(_ russian: String) -> (ru: String, en: String) {
    (russian, coolingEnglish[russian] ?? russian)
}

final class CoolingClient: Sendable {
    static var service: SMAppService { .daemon(plistName: coolingService + ".plist") }
    static var installedHelperBuild: String? {
        let app = Bundle.main
        guard app.bundleIdentifier == coolingAppID,
              app.bundleURL.resolvingSymlinksInPath().path == "/Applications/MacFanOverride.app" else { return nil }
        let helper = app.bundleURL.appendingPathComponent("Contents/Library/LaunchServices/MacFanOverrideHelper")
        return (CFBundleCopyInfoDictionaryForURL(helper as CFURL) as? [String: Any])?["CFBundleVersion"] as? String
    }

    static func refreshRegistration() async throws {
        guard installedHelperBuild != nil, service.status == .enabled else {
            throw CoolingFailure.reason(L("Обновите помощник из установленного приложения.", "Update the helper from the installed app."))
        }
        let daemon = service
        try await daemon.unregister()
        do {
            try daemon.register()
        } catch {
            if daemon.status == .requiresApproval { return }
            // ServiceManagement may still be clearing the old registration.
            let failure = error as NSError
            guard daemon.status == .notRegistered, failure.code == Int(EPERM),
                  ["SMAppServiceErrorDomain", NSPOSIXErrorDomain].contains(failure.domain) else { throw error }
            try await Task.sleep(for: .seconds(1))
            guard daemon.status == .notRegistered else {
                if daemon.status == .enabled || daemon.status == .requiresApproval { return }
                throw error
            }
            try daemon.register()
        }
    }
    private let current = Mutex<NSXPCConnection?>(nil)

    private func connection() throws -> NSXPCConnection {
        try current.withLock { current in
            if let current { return current }
            let requirement = try coolingPeerRequirement(identifier: coolingService)
            let c = NSXPCConnection(machServiceName: coolingService, options: .privileged)
            c.setCodeSigningRequirement(requirement)
            c.remoteObjectInterface = NSXPCInterface(with: CoolingXPC.self)
            c.invalidationHandler = { [weak self, weak c] in
                guard let self, let c else { return }
                self.forget(c)
            }
            c.interruptionHandler = { [weak c] in c?.invalidate() }
            c.resume()
            current = c
            return c
        }
    }

    private func forget(_ c: NSXPCConnection) {
        let id = ObjectIdentifier(c)
        current.withLock { if let open = $0, ObjectIdentifier(open) == id { $0 = nil } }
    }

    func disconnect() {
        current.withLock { $0.take() }?.invalidate()
    }

    private func send(_ action: @escaping (CoolingXPC, @escaping @Sendable (Data) -> Void) -> Void) async throws -> CoolingReply {
        let c = try connection()
        return try await withCheckedThrowingContinuation { continuation in
            nonisolated(unsafe) let late = c // NSXPCConnection is thread-safe but not annotated Sendable
            let gate = CoolingReplyGate(continuation, invalidate: { late.invalidate() })
            DispatchQueue.global().asyncAfter(deadline: .now() + 5) { gate.failIfLate() }
            guard let peer = c.remoteObjectProxyWithErrorHandler({ error in gate.finish(.failure(error)) }) as? CoolingXPC else {
                gate.finish(.failure(CoolingFailure.reason("Служба недоступна.")))
                return
            }
            action(peer) { data in
                gate.finish(Result { try JSONDecoder().decode(CoolingReply.self, from: data) })
            }
        }
    }
    func status() async throws -> CoolingReply { try await send { $0.status(withReply: $1) } }
    func qualify(fan: Int) async throws -> CoolingReply { try await send { $0.qualify(fan: fan, withReply: $1) } }
    func apply(_ targets: [Int?], lease: String? = nil) async throws -> CoolingReply {
        let request = try JSONEncoder().encode(CoolingRequest(version: 1, targets: targets, lease: lease))
        return try await send { $0.apply(request: request, withReply: $1) }
    }
    func heartbeat(lease: String) async throws -> CoolingReply { try await send { $0.heartbeat(lease: lease, withReply: $1) } }
    func release(lease: String) async throws -> CoolingReply { try await send { $0.release(lease: lease, withReply: $1) } }
}
