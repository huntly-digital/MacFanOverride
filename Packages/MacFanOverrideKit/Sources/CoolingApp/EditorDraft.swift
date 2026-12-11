import CoolingCore
import Foundation

public struct EditorDraft: Equatable {
    public enum Mode: Hashable { case curve, fixed, ai }
    public enum Shape: CaseIterable { case quiet, balanced, aggressive }

    public var name = ""
    public var icon = "code"
    public var mode = Mode.curve
    public var linked = true
    public var left: [CurvePoint]
    public var right: [CurvePoint]
    public var fixed: Int
    public var goal = AdaptiveGoal.balanced
    public var cap: Int
    public var options = PresetOptions()
    public let low: Int, high: Int

    /// Shapes are defined on the M3 Pro range and rescaled to the detected fans.
    public static func shape(_ kind: Shape, low: Int, high: Int) -> [CurvePoint] {
        let base: [(Double, Int)]
        switch kind {
        case .quiet: base = [(40, 1458), (60, 1458), (72, 2000), (85, 3200), (95, 4600)]
        case .balanced: base = [(35, 1458), (50, 1800), (65, 2700), (80, 4000), (92, 5349)]
        case .aggressive: base = [(30, 1700), (45, 2600), (60, 3600), (72, 4600), (85, 5349)]
        }
        return base.map { CurvePoint(celsius: $0.0, rpm: low + Int(Double($0.1 - 1458) / 3891 * Double(high - low))) }
    }

    public init(preset: CoolingPreset?, fans: [FanSample]) {
        let ranges = fans.compactMap { fan -> ClosedRange<Int>? in
            guard let a = fan.minimum, let b = fan.maximum, a >= 0, a < b else { return nil }
            return a...b
        }
        low = ranges.map(\.lowerBound).max() ?? 1458
        high = max(low + 100, ranges.map(\.upperBound).min() ?? 5349)
        left = Self.shape(.balanced, low: low, high: high)
        right = left
        fixed = min(high, max(low, low + (high - low) * 30 / 100))
        cap = min(high, max(low, low + (high - low) * 70 / 100))
        guard let preset else { return }
        name = preset.name
        options = preset.options
        icon = preset.options.icon
        linked = preset.linkedFans || preset.rules.count < 2
        func points(_ rule: FanRule) -> [CurvePoint]? {
            switch rule {
            case let .points(_, p): return p
            case let .curve(_, t0, t1, r0, r1):
                return (0..<5).map { i in
                    let f = Double(i) / 4
                    return CurvePoint(celsius: (t0 + (t1 - t0) * f).rounded(), rpm: r0 + Int(Double(r1 - r0) * f))
                }
            default: return nil
            }
        }
        switch preset.rules.first {
        case let .fixed(rpm)?: mode = .fixed; fixed = rpm
        case let .adaptive(_, g, c)?: mode = .ai; goal = g; cap = min(high, max(low, c))
        case let rule?:
            mode = .curve
            if let p = points(rule) { left = p }
            right = preset.rules.dropFirst().first.flatMap(points) ?? left
        case nil: break
        }
    }

    public func preset(id: String?, fanCount: Int, sensors: [SensorReading]) -> CoolingPreset {
        let sensor = sensors.contains { $0.id == "cpu.average" } ? "cpu.average" : (sensors.first?.id ?? "cpu.average")
        let rules: [FanRule] = (0..<max(1, fanCount)).map { index in
            switch mode {
            case .fixed: return .fixed(rpm: fixed)
            case .ai: return .adaptive(sensorID: sensor, goal: goal, ceiling: cap)
            case .curve: return .points(sensorID: sensor, points: linked || index == 0 ? left : right)
            }
        }
        var options = options
        options.icon = icon
        return CoolingPreset(id: id ?? UUID().uuidString, name: name, rules: rules, linkedFans: linked, options: options)
    }

    /// Preview speed for one side at a test temperature.
    public func rpm(side: Int, at temperature: Double) -> Int {
        let preview = preset(id: nil, fanCount: 2, sensors: [])
        return preview.rules[side].rpm(at: temperature, limits: low...high) ?? low
    }
}
