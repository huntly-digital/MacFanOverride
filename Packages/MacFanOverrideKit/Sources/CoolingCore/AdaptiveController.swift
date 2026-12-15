import Foundation

/// One control tick of inputs for the multi-signal Adaptive mode.
public struct AdaptiveInputs: Equatable, Sendable {
    public var now: Double
    public var celsius: Double
    /// Effective target; the controller applies the 76 °C cap.
    public var target: Double
    public var trendPerMinute: Double
    /// 0 when the forecast is off.
    public var lookAheadMinutes: Double
    public var forecastWeight: Double
    public var watts: Double?
    /// Minimum system watts of the last ~10 s.
    public var wattsBaseline: Double?
    public var game: Bool
    public var onBattery: Bool
    public var batteryPercent: Int?
    public var lowBatteryThreshold: Int
    public var lowPowerAllowed: Bool
    public var scenarioCeiling: Int
    public var gain: Double

    public init(now: Double, celsius: Double, target: Double, trendPerMinute: Double, lookAheadMinutes: Double,
                forecastWeight: Double, watts: Double?, wattsBaseline: Double?, game: Bool, onBattery: Bool,
                batteryPercent: Int?, lowBatteryThreshold: Int, lowPowerAllowed: Bool, scenarioCeiling: Int, gain: Double) {
        self.now = now; self.celsius = celsius; self.target = target
        self.trendPerMinute = trendPerMinute; self.lookAheadMinutes = lookAheadMinutes; self.forecastWeight = forecastWeight
        self.watts = watts; self.wattsBaseline = wattsBaseline; self.game = game
        self.onBattery = onBattery; self.batteryPercent = batteryPercent; self.lowBatteryThreshold = lowBatteryThreshold
        self.lowPowerAllowed = lowPowerAllowed; self.scenarioCeiling = scenarioCeiling; self.gain = gain
    }
}

public enum AdaptiveStage: String, Sendable {
    case hold, loadJump, game, push, critical, lowBattery

    /// The line shown under the scenario label.
    public func text(target: Int, celsius: Int) -> String {
        switch self {
        case .hold: return L("Holding \(target)°")
        case .loadJump: return L("Load jump: spinning up early")
        case .game: return L("Game: cooling hard")
        case .push: return L("Pushing harder to reach \(target)°")
        case .critical: return L("Critical \(celsius)°: maximum")
        case .lowBattery: return L("Low battery: fans capped")
        }
    }
}

public struct AdaptiveOutput: Equatable, Sendable {
    public var rpm: Int
    public var stage: AdaptiveStage
    public var quickRamp: Bool
    public var lowPower: Bool
}

public struct AdaptiveController: Equatable, Sendable {
    public static let critical = 80.0, targetCap = 76.0, releaseCap = 78.0

    private var inCritical = false
    private var inPush = false
    private var aboveSince: Double?
    private var floorRPM = 0
    private var floorAt = 0.0
    private var lowPower = false

    public init() {}

    /// Pure: returns the output and the next state; callers commit `next` only on a real tick.
    public func evaluate(_ i: AdaptiveInputs, limits: ClosedRange<Int>) -> (output: AdaptiveOutput, next: AdaptiveController) {
        var s = self
        let lo = limits.lowerBound, hi = limits.upperBound
        let span = Double(hi - lo)
        let target = min(i.target, Self.targetCap)
        func at(_ fraction: Double) -> Int { lo + Int(span * fraction) }

        // Critical: enter at 80, leave at min(target + 2, 78).
        if i.celsius >= Self.critical { s.inCritical = true }
        else if s.inCritical, i.celsius <= min(target + 2, Self.releaseCap) { s.inCritical = false }

        let lowBattery = i.onBattery && (i.batteryPercent.map { $0 <= i.lowBatteryThreshold } ?? false)
        let batteryCap = lowBattery ? at(0.6) : hi

        // Hold: today's adaptive formula.
        let ceiling = min(hi, max(lo, i.onBattery ? i.scenarioCeiling : i.scenarioCeiling + Int(span * 0.2)))
        let ahead = max(-15, min(15, i.trendPerMinute * i.lookAheadMinutes)) * i.forecastWeight
        let raw = Double(lo) + (i.celsius + ahead - target + 3) * span / 18 * i.gain
        let wanted = max(lo, Int(raw.rounded()))
        var rpm = min(ceiling, wanted)

        // Push: 60 s above target + 3 while pinned at the ceiling; ends at the target.
        if s.inPush {
            if i.celsius <= target { s.inPush = false; s.aboveSince = nil }
        } else if i.celsius > target + 3, wanted >= ceiling {
            let since = s.aboveSince ?? i.now
            s.aboveSince = since
            if i.now - since >= 60 { s.inPush = true }
        } else {
            s.aboveSince = nil
        }

        // Load jump: raise a floor ahead of the temperature, fading over 30 s.
        // None at or below target − 10, full at the target; a new jump never lowers a fading floor.
        let fade = max(0, 1 - (i.now - s.floorAt) / 30)
        var floor = lo + Int(Double(max(0, s.floorRPM - lo)) * fade)
        var jumped = false
        if let w = i.watts, let base = i.wattsBaseline {
            let jump = w / max(base, 8) - 1
            let closeness = max(0, min(1, (i.celsius - target + 10) / 10))
            let raised = at(min(1, jump) * 0.6 * closeness)
            if jump >= (i.game ? 0.15 : 0.3), w - base >= 8, raised > lo {
                floor = max(floor, raised); s.floorRPM = floor; s.floorAt = i.now; jumped = true
            }
        }
        let jumping = jumped || floor > lo
        if jumping { rpm = max(rpm, floor) }

        var stage = AdaptiveStage.hold
        if s.inCritical {
            return (AdaptiveOutput(rpm: hi, stage: .critical, quickRamp: true, lowPower: s.updateLowPower(i, target)), s)
        } else if s.inPush {
            rpm = i.onBattery ? at(0.85) : hi
            stage = .push
        } else if jumping { stage = .loadJump }
        else if i.game { stage = .game }
        else if lowBattery { stage = .lowBattery }
        rpm = min(rpm, batteryCap)
        let power = s.updateLowPower(i, target)
        return (AdaptiveOutput(rpm: rpm, stage: stage, quickRamp: i.game, lowPower: power), s)
    }

    /// Latches on at low battery above target; off when charging or above the threshold.
    private mutating func updateLowPower(_ i: AdaptiveInputs, _ target: Double) -> Bool {
        let low = i.lowPowerAllowed && i.onBattery && (i.batteryPercent.map { $0 <= i.lowBatteryThreshold } ?? false)
        lowPower = low && (lowPower || i.celsius > target)
        return lowPower
    }
}
