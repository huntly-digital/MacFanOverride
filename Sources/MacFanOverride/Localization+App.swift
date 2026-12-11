import CoolingCore
import Foundation

/// Looks `text` up in the app's Localizable.xcstrings in the language chosen in Settings. Core strings use CoolingCore's own catalog.
func L(_ text: LocalizedStringResource) -> String {
    localizedString(text, bundle: .main, russian: AppPreferences.shared.usesRussian)
}
