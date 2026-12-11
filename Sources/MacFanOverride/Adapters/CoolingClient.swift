import Foundation
import ServiceManagement
import Synchronization
import CoolingContract
import CoolingCore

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
        if finish(.failure(CoolingFailure.reason("The helper did not respond in time."))) { invalidate() }
    }
}

/// Helper messages and error descriptions are English keys of Localizable.xcstrings.
/// A helper older than build 13 sends Russian text, which has no key and is shown as is.
func coolingText(_ message: String) -> LocalizedStringResource {
    LocalizedStringResource(String.LocalizationValue(message))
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
            throw CoolingFailure.reason(L("Update the helper from the installed app."))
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
                gate.finish(.failure(CoolingFailure.reason("The service is unavailable.")))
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
