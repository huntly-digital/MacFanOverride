import Foundation
import CoolingContract

extension CoolingIssue {
    public var explanation: LocalizedStringResource { coolingText(text) }
}

/// Helper messages and error descriptions are English keys of the core Localizable.xcstrings.
/// A helper older than build 13 sends Russian text, which has no key and is shown as is.
public func coolingText(_ message: String) -> LocalizedStringResource {
    LocalizedStringResource(String.LocalizationValue(message))
}
