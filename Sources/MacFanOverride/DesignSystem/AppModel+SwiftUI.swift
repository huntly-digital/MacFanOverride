import CoolingApp
import CoolingCore
import SwiftUI

extension AppModel {
    var accent: Color { Color(hex: prefs.accentHex) }

    /// Binding into preferences that re-renders views after a write.
    func pref<T>(_ key: ReferenceWritableKeyPath<AppPreferences, T>) -> Binding<T> {
        Binding(get: { self.prefs[keyPath: key] }, set: { self.setPref(key, $0) })
    }
}
