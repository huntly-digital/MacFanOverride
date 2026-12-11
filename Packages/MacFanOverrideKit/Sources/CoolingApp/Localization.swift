import CoolingCore
import Foundation

/// A CoolingApp string in the language chosen in Settings, from this target's own catalog.
func L(_ text: LocalizedStringResource) -> String {
    localizedString(text, bundle: .module, russian: AppPreferences.shared.usesRussian)
}
