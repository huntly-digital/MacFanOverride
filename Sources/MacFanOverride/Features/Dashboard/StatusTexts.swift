import CoolingApp
import CoolingCore
import SwiftUI

/// Texts the dashboard shares with the popover.
extension AppModel {
    var statusPill: (text: String, color: Color) {
        if fanless { return (L("No fans"), Tone.text3) }
        if needsCheck { return (L("Check needed"), Tone.warn) }
        if needsHelper { return (L("Helper needed"), Tone.warn) }
        if boost { return ("Boost", Color(hex: "#FF9F0A")) }
        if selectedID == CoolingPreset.system.id { return (L("macOS in control"), Tone.text3) }
        if activeID == selectedID { return (L("Controlling"), Tone.green) }
        if observedCooling.helperEnded != nil {
            return (activeID == CoolingPreset.system.id ? L("macOS in control") : L("Returning to macOS…"), Tone.warn)
        }
        return (L("Starting…"), Tone.text3)
    }

    var profileSubtitle: String {
        let preset = selected
        let params = activeParams
        if fanless { return L("This Mac has no fans, so profiles have nothing to control") }
        if needsHelper {
            return isAdaptive && params != nil
                ? L("Advising only · \(scenarioLabel) would hold \(params!.target)°")
                : needsCheck ? L("\(preset.displayName) starts once the fans are checked")
                : L("\(preset.displayName) starts once the helper is installed")
        }
        if boost { return L("All fans at full speed") }
        switch preset.id {
        case CoolingPreset.adaptiveID:
            guard let params else { return scenarioLabel }
            return L("\(scenarioLabel) · holds \(params.target)° · up to \(groupedRPM(params.ceiling)) rpm")
        case CoolingPreset.system.id: return L("Fans follow the default Apple curve")
        case CoolingPreset.silentID:
            let cap = preset.rules.first.flatMap { rule -> Int? in if case let .points(_, pts) = rule { return pts.last?.rpm }; return nil }
            return L("Fans stay under ") + groupedRPM(cap ?? 2200) + " RPM"
        case CoolingPreset.turbo.id: return L("All fans at full speed")
        default:
            switch preset.rules.first {
            case let .fixed(rpm)?: return L("Fixed ") + groupedRPM(rpm) + " RPM"
            case let .adaptive(_, goal, cap)?: return "Adaptive · " + goal.displayName + L(" · ceiling ") + groupedRPM(cap)
            default: return L("Custom curve") + (preset.linkedFans || preset.rules.count < 2 ? "" : L(" · fans separate"))
            }
        }
    }

    func scenarioSummary(_ id: String) -> String {
        if id == Scenario.autoID { return L("Now ") + scenarioName(autoScenarioID) }
        guard let p = scenario(id)?.params(limits: limits, base: Double(prefs.adaptiveTarget)) else { return "" }
        return L("holds \(p.target)° · ≤ \(groupedRPM(p.ceiling)) rpm")
    }

    /// Current Adaptive stage, e.g. "Holding 70°"; nil when Adaptive is not in control.
    var stageText: String? {
        adaptiveStage.map { $0.text(target: activeParams?.target ?? prefs.adaptiveTarget, celsius: Int((cpu ?? 0).rounded())) }
    }

    var forecastAccuracyText: String {
        forecastError.map { L("±\(Int($0.rounded()))° over the last 30 min") } ?? L("Learning…")
    }

    var forecast: Forecast {
        let setpoint = isAdaptive && !boost && !needsHelper ? activeParams.map { Double($0.target) } : nil
        return Forecast(history: history, now: cpu, trend: trend, minutes: Double(prefs.lookAheadMinutes), setpoint: setpoint)
    }

    /// Forecast widget and popover status, as in the design.
    var forecastText: (title: String, subtitle: String) {
        let peak = Int(forecast.peak.rounded())
        let target = targets.first.flatMap { $0 } ?? fans.first?.actual ?? 0
        let rpm = groupedRPM(target)
        let minutes = prefs.lookAheadMinutes
        if fanless { return (L("No fans"), profileSubtitle) }
        if needsHelper {
            return (L("Would ramp to \(rpm) RPM now"),
                    needsCheck ? L("Predicted \(peak)° in ~\(minutes) min. Check the fans to let it act.")
                        : L("Predicted \(peak)° in ~\(minutes) min. Install the helper to let it act."))
        }
        if boost {
            let back = boostReturnName ?? CoolingPreset.system.displayName
            return (L("Boost — full speed"), L("Then back to \(back)"))
        }
        guard isAdaptive, let setpoint = activeParams?.target else {
            return (L("\(selected.displayName) is in control"),
                    L("Forecast keeps running so you can compare"))
        }
        let why = prefs.scenarioID == Scenario.autoID && !autoReason.isEmpty
            ? L("Auto chose \(scenarioName(autoScenarioID)): \(autoReason). ") : ""
        if Double(peak) > Double(setpoint) + 1.5 {
            return (L("Predicted \(peak)° in ~\(minutes) min"),
                    why + L("Ramping to \(rpm) rpm early."))
        }
        if let now = cpu, now < Double(setpoint) - 6 {
            return (L("Running cool"), why + L("Easing to \(rpm) rpm."))
        }
        return (L("Holding \(setpoint)°"), why + L("Steady at \(rpm) rpm."))
    }

    /// Six headline sensors: P- and E-core averages, GPU, SSD, battery, then whatever else is read.
    var sensorSummary: [(String, Double?)] {
        let s = sensors
        func average(_ prefix: String) -> Double? {
            let values = s.filter { $0.label.hasPrefix(prefix) }.compactMap(\.celsius)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        func value(_ id: String) -> Double? { s.first { $0.id == id }?.celsius }
        var out: [(String, Double?)] = [
            (L("CPU P-cores"), average("CPU Performance Core")),
            (L("CPU E-cores"), average("CPU Efficiency Core")),
            ("GPU", value("gpu.average")),
            ("SSD", value("ssd.internal")),
            (L("Battery"), value("TB0T")),
            (L("Power"), value("pmu.average"))
        ].filter { $0.1 != nil }
        for sensor in s where out.count < 6 && sensor.celsius != nil && !out.contains(where: { $0.0 == sensor.displayName }) {
            out.append((sensor.displayName, sensor.celsius))
        }
        return out
    }
}
