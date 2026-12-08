import Foundation
import ServiceManagement

private final class CoolingReplyGate: @unchecked Sendable {
    let lock = NSLock()
    private var continuation: CheckedContinuation<CoolingReply, Error>?
    private let invalidate: () -> Void
    init(_ value: CheckedContinuation<CoolingReply, Error>, invalidate: @escaping () -> Void) {
        self.continuation = value
        self.invalidate = invalidate
    }
    @discardableResult func finish(_ result: Result<CoolingReply, Error>) -> Bool {
        lock.lock()
        let saved = continuation
        continuation = nil
        lock.unlock()
        saved?.resume(with: result)
        return saved != nil
    }

    func failIfLate() {
        if finish(.failure(CoolingFailure.reason("Хелпер не ответил вовремя."))) { invalidate() }
    }
}

final class CoolingClient: @unchecked Sendable {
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
    private let lock = NSLock()
    private var current: NSXPCConnection?

    private func connection() throws -> NSXPCConnection {
        lock.lock(); defer { lock.unlock() }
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

    private func forget(_ c: NSXPCConnection) {
        lock.lock(); defer { lock.unlock() }
        if current === c { current = nil }
    }

    func disconnect() {
        lock.lock()
        let c = current
        current = nil
        lock.unlock()
        c?.invalidate()
    }

    private func send(_ action: @escaping (CoolingXPC, @escaping @Sendable (Data) -> Void) -> Void) async throws -> CoolingReply {
        let c = try connection()
        return try await withCheckedThrowingContinuation { continuation in
            let gate = CoolingReplyGate(continuation, invalidate: { c.invalidate() })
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
