import Foundation
import Testing
@testable import CoolingCore

@Suite(.serialized) struct LanguagePreferenceTests {
    /// Settings → Language applies to core strings on the next call, without a restart.
    @Test func coreStringsFollowLanguagePreference() {
        let previous = AppPreferences.shared
        defer { AppPreferences.shared = previous }
        let prefs = AppPreferences(defaults: UserDefaults(suiteName: "core-l10n-\(UUID())")!)
        AppPreferences.shared = prefs
        prefs.language = .russian
        #expect(AdaptiveGoal.quiet.displayName == "Тихо")
        prefs.language = .english
        #expect(AdaptiveGoal.quiet.displayName == "Quiet")
    }
}
