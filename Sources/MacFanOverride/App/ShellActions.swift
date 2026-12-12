import SwiftUI

/// Window operations the views ask the app for. The default does nothing, so every hosting root must set it.
struct ShellActions {
    var about: @MainActor () -> Void = {}
    var openWindow: @MainActor () -> Void = {}
    var openSettings: @MainActor () -> Void = {}
}

extension EnvironmentValues {
    @Entry var shell = ShellActions()
}
