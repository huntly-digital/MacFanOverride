import CoolingCore
import Foundation

extension AppModel {
    /// Hands the fans to macOS before sleep. A running boost keeps its timer.
    public func willSleep() {
        asleep = true
        wakeTask?.cancel()
        cancelTune()
        cooling.stopForSleep()
    }

    /// The helper hands the fans to macOS before sleep. After wake, bring the chosen profile back
    /// once the sensors have fresh readings, so sleep doesn't silently switch the user to System Auto.
    public func didWake() {
        asleep = false
        // Forecasts and watts from before sleep say nothing about the Mac after it.
        forecast = ForecastTracker()
        wattSamples = []
        controller = AdaptiveController()
        wakeTask?.cancel()
        wakeTask = Task { [weak self, clock] in
            // Read here, not before the Task: the profile may be switched right after this call.
            guard let resume = self?.selectedID, resume != CoolingPreset.system.id else { return }
            // shortcut: fixed 5 s settle for fresh readings; switch to a "readings fresh" signal if wake reapply misfires.
            try? await clock.sleep(seconds: 5)
            guard !Task.isCancelled, let self, !self.asleep, self.selectedID == resume,
                  self.cooling.activeProfileID != resume, self.cooling.startingProfileID == nil else { return }
            self.select(profile: resume, automatic: true, keepBoost: true)
        }
    }

    /// Synchronous: the process is about to exit.
    public func willTerminate() { cooling.disconnect() }
}
