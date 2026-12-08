import Foundation
import Security

let coolingService = "digital.huntly.MacFanOverride.helper"
let coolingAppID = "digital.huntly.MacFanOverride"

struct CoolingFan: Codable, Equatable {
    let index, mode, target, actual, minimum, maximum: Int
}

struct CoolingReply: Codable {
    let state, message: String
    var lease: String? = nil
    var fans: [CoolingFan] = []
    var verified: [Int] = []
    var qualified: [Int] = []
    // nil when talking to a helper predating this per-process observation.
    var manualUnavailable: [Int]? = nil
    var helperBuild: String? = nil
    // Channels currently stopped by the system controller on this Mac model.
    var waitingForSystemFans: [Int]? = nil
    // A validated controller can apply both channels directly, including from standstill.
    var pairedControl: Bool? = nil
    var failedTargets: [Int?]? = nil
    var failedActual: [Int?]? = nil
    // Proof covers both fans and the shared control flag.
    var systemControlConfirmed: Bool? = nil
    var issue: CoolingIssue? = nil
}

struct CoolingRequest: Codable {
    let version: Int
    let targets: [Int?]
    let lease: String?
}

@objc protocol CoolingXPC {
    func status(withReply reply: @escaping @Sendable (Data) -> Void)
    func qualify(fan: Int, withReply reply: @escaping @Sendable (Data) -> Void)
    func apply(request: Data, withReply reply: @escaping @Sendable (Data) -> Void)
    func heartbeat(lease: String, withReply reply: @escaping @Sendable (Data) -> Void)
    func release(lease: String, withReply reply: @escaping @Sendable (Data) -> Void)
}

enum CoolingIssue: String, Codable {
    case rampTimeout, globalModeDenied, globalModeReadback, changedOwnership
    case invalidTemperature, targetRejected, leaseExpired, thermalLimit

    var explanation: (ru: String, en: String) {
        switch self {
        case .rampTimeout: return ("Вентиляторы не достигли цели за 30 секунд.", "Fan speeds did not reach the targets within 30 seconds.")
        case .globalModeDenied: return ("Контроллер отклонил включение общего ручного режима.", "The controller rejected the request for shared manual mode.")
        case .globalModeReadback: return ("Контроллер не подтвердил переключение общего режима.", "The controller did not confirm the shared mode change.")
        case .changedOwnership: return ("Владение вентиляторами изменилось во время управления.", "Fan ownership changed during control.")
        case .invalidTemperature: return ("Нет свежих показаний в допустимом диапазоне температур.", "Fresh temperatures within the allowed range are unavailable.")
        case .targetRejected: return ("Контроллер отклонил заданные обороты.", "The controller rejected the requested fan speed.")
        case .leaseExpired: return ("Хелпер потерял связь с приложением.", "The helper lost contact with the app.")
        case .thermalLimit: return ("Процессор горячее 85 °C: вручную можно только ускорять вентиляторы, выше 100 °C — только максимум. Управление вернулось macOS.",
                                    "The CPU is above 85 °C: manual control may only speed the fans up, and above 100 °C only to maximum. macOS is back in control.")
        }
    }
}

enum CoolingFailure: Error, LocalizedError {
    case reason(String)
    case control(CoolingIssue)

    var errorDescription: String? {
        switch self {
        case .reason(let text): return text
        case .control(let issue): return issue.explanation.ru // the app shows CoolingReply.issue, not this text
        }
    }
}

// Both ends derive the team from their own signature. Neither IPC messages
// nor an Info.plist field supplied by a caller can configure peer identity.
func coolingPeerRequirement(identifier: String) throws -> String {
    var code: SecCode?
    var staticCode: SecStaticCode?
    var information: CFDictionary?
    guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
          SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
          SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
          let dictionary = information as? [String: Any],
          let team = dictionary[kSecCodeInfoTeamIdentifier as String] as? String,
          team.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil
    else { throw CoolingFailure.reason("Требуется подпись Apple Development или Developer ID той же команды.") }
    let forbidden = [
        "com.apple.security.get-task-allow",
        "com.apple.security.cs.disable-library-validation",
        "com.apple.security.cs.allow-dyld-environment-variables",
        "com.apple.security.cs.allow-unsigned-executable-memory",
        "com.apple.security.cs.disable-executable-page-protection",
        "com.apple.security.cs.allow-jit"
    ]
    let constraints = forbidden.map { "!(entitlement[\"\($0)\"] exists)" }.joined(separator: " and ")
    let protocolMark = identifier == coolingAppID ? " and info[MacFanOverrideControlProtocol] = \"1\"" : ""
    let requirement = "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\" and \(constraints)\(protocolMark)"
    var compiled: SecRequirement?
    guard SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess else {
        throw CoolingFailure.reason("Не удалось проверить требование подписи.")
    }
    return requirement
}
