import Foundation
import Security

let coolingService = "com.huntlydigital.mac-fan-override.helper"
let coolingAppID = "com.huntlydigital.mac-fan-override"

struct CoolingFan: Codable, Equatable {
    let index, mode, target, actual, minimum, maximum: Int
}

struct CoolingReply: Codable {
    let state, message: String
    var lease: String?
    var fans: [CoolingFan] = []
    var verified: [Int] = []
    var qualified: [Int] = []
    // nil when talking to a helper predating this per-process observation.
    var manualUnavailable: [Int]?
    var helperBuild: String?
    // Channels currently stopped by the system controller on this Mac model.
    var waitingForSystemFans: [Int]?
    // A validated controller can apply both channels directly, including from standstill.
    var pairedControl: Bool?
    var failedTargets: [Int?]?
    var failedActual: [Int?]?
    // Proof covers both fans and the shared control flag.
    var systemControlConfirmed: Bool?
    var issue: CoolingIssue?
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

    var explanation: LocalizedStringResource {
        switch self {
        case .rampTimeout: return "Fan speeds did not reach the targets within 30 seconds."
        case .globalModeDenied: return "The controller rejected the request for shared manual mode."
        case .globalModeReadback: return "The controller did not confirm the shared mode change."
        case .changedOwnership: return "Fan ownership changed during control."
        case .invalidTemperature: return "Fresh temperatures within the allowed range are unavailable."
        case .targetRejected: return "The controller rejected the requested fan speed."
        case .leaseExpired: return "The helper lost contact with the app."
        case .thermalLimit: return "The CPU is above 85 °C: manual control may only speed the fans up, and above 100 °C only to maximum. macOS is back in control."
        }
    }
}

enum CoolingFailure: Error, LocalizedError {
    case reason(String)
    case control(CoolingIssue)

    var errorDescription: String? {
        switch self {
        case .reason(let text): return text
        case .control(let issue): return String(localized: issue.explanation) // the app shows CoolingReply.issue, not this text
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
    else { throw CoolingFailure.reason("An Apple Development or Developer ID signature from the same team is required.") }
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
        throw CoolingFailure.reason("Could not check the code signing requirement.")
    }
    return requirement
}
