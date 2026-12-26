import CoolingCore
import Foundation

extension AppModel {
    /// A tune drives the fans, so it needs them under control first.
    public var tuneBlocked: Bool { fanless || needsHelper || observedCooling.uncheckedFans }

    /// Steps every fan from minimum to maximum and records the CPU temperature at each step.
    public func runTune(_ id: String) {
        guard tuneTask == nil, !tuneBlocked, prefs.scenarios.contains(where: { $0.id == id }) else { return }
        if !isAdaptive || boost { select(profile: CoolingPreset.adaptiveID) }
        let speeds = TuneRun.speeds(limits)
        tune = TuneRun(scenarioID: id)
        tuneTask = Task { [weak self, clock] in
            var points: [TunePoint] = []
            for (step, rpm) in speeds.enumerated() {
                guard let self else { return }
                self.tuneRPM = rpm
                self.shaped = nil
                var readings: [Double] = []
                let ticks = Int(TuneRun.secondsPerStep)
                for tick in 0..<ticks {
                    try? await clock.sleep(seconds: 1)
                    guard !Task.isCancelled else { return }
                    let cpu = self.sensors.first { $0.id == "cpu.average" }?.celsius
                    if let cpu, cpu >= TuneRun.abortCelsius {
                        self.showToast(L("Tune stopped: CPU at \(Int(cpu))°"))
                        self.cancelTune()
                        return
                    }
                    // The last third of each step is closest to the settled temperature.
                    if let cpu, tick >= ticks * 2 / 3 { readings.append(cpu) }
                    self.tune?.progress = (Double(step) + Double(tick + 1) / Double(ticks)) / Double(speeds.count)
                }
                if !readings.isEmpty {
                    points.append(TunePoint(rpm: rpm, celsius: readings.reduce(0, +) / Double(readings.count)))
                }
            }
            guard let self else { return }
            self.updateScenario(id) { $0.tune = points }
            if points.count < 2 { self.showToast(L("Temperature readings were unavailable")) }
            self.cancelTune()
        }
    }

    public func cancelTune() {
        tuneTask?.cancel()
        tuneTask = nil
        tuneRPM = nil
        shaped = nil
        tune = nil
    }
}
