import CoolingApp
import CoolingCore
import Observation

/// Keeps the status menu and the menu-bar item in step with the model.
@MainActor
final class StatusMenuBinder {
    private let model: AppModel
    private let menu: StatusMenu
    private unowned let target: AnyObject
    var onLanguageChange: () -> Void = {}

    /// `target` receives the menu actions.
    init(model: AppModel, menu: StatusMenu, target: AnyObject) {
        (self.model, self.menu, self.target) = (model, menu, target)
    }

    /// Fills the menu right away, then follows the model.
    func start() {
        rebuild()
        // A rebuild replaces the rows of an open menu, so it waits for a new language or a saved, renamed or deleted preset.
        observe({ [[$0.prefs.language.rawValue]] + $0.presets.map { [$0.id, $0.displayName] } }) { [weak self] _ in self?.rebuild() }
        observe({ $0.prefs.language }) { [weak self] _ in self?.onLanguageChange() }
        track { [weak self] in self?.showFans() }
        track { [weak self] in self?.markProfiles() }
        track { [weak self] in self?.showIndicator() }
    }

    /// Calls `apply` whenever a value read from the model changes. A change is one-shot, so it re-arms itself.
    func observe<T: Equatable & Sendable>(_ read: @escaping @MainActor (AppModel) -> T,
                                          _ apply: @escaping @MainActor (T) -> Void) {
        let last = read(model)
        withObservationTracking { _ = read(model) } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                let value = read(self.model)
                if value != last { apply(value) }
                self.observe(read, apply)
            }
        }
    }

    /// Runs `apply` now and after every change of what it read, even to an equal value: only for cheap, idempotent updates.
    private func track(_ apply: @escaping @MainActor () -> Void) {
        withObservationTracking(apply) { [weak self] in
            Task { @MainActor in self?.track(apply) }
        }
    }

    private func rebuild() {
        menu.rebuild(presets: model.presets, target: target)
        showFans()
        markProfiles()
    }

    private func showFans() {
        menu.showFans(model.fans, note: model.fanNote)
    }

    private func markProfiles() {
        let cooling = model.observedCooling
        menu.markProfiles(active: cooling.activeProfileID, starting: cooling.startingProfileID, startingNote: cooling.statusText)
    }

    /// The tachometer icon reads the first fan's speed inside `show`, so a new speed lands here too.
    private func showIndicator() {
        let reading = model.menuBarReading
        let cooling = model.observedCooling
        menu.show(reading, help: cooling.startingProfileID != nil ? reading.help + " · " + cooling.statusText : reading.help)
    }
}
