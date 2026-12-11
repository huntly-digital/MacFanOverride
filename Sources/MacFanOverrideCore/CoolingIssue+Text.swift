import Foundation
import CoolingContract

extension CoolingIssue {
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
