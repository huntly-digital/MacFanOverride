import Foundation
import Observation

public struct CurvePoint: Codable, Equatable, Sendable {
    public var celsius: Double
    public var rpm: Int

    public init(celsius: Double, rpm: Int) {
        self.celsius = celsius
        self.rpm = rpm
    }
}

public enum AdaptiveGoal: String, Codable, CaseIterable, Sendable {
    case quiet, balanced, cool

    /// Temperature the adaptive controller tries to hold.
    public var setpoint: Double {
        switch self {
        case .quiet: return 72
        case .balanced: return 65
        case .cool: return 56
        }
    }

    public var displayName: String {
        switch self {
        case .quiet: return L("Quiet")
        case .balanced: return L("Balanced")
        case .cool: return L("Cool")
        }
    }
}

/// Live inputs that are not part of a stored rule.
public struct CoolingContext: Sendable {
    public var trendPerMinute: Double = 0
    public var lookAheadMinutes: Double = 3
    public var setpointOffset: Double = 0
    public var ceiling: Int?
    /// Replaces the goal's setpoint, for Adaptive scenarios.
    public var setpoint: Double?
    /// RPM-per-degree multiplier (scenario response).
    public var gain: Double = 1

    public init(trendPerMinute: Double = 0, lookAheadMinutes: Double = 3, setpointOffset: Double = 0,
                ceiling: Int? = nil, setpoint: Double? = nil, gain: Double = 1) {
        (self.trendPerMinute, self.lookAheadMinutes, self.setpointOffset) = (trendPerMinute, lookAheadMinutes, setpointOffset)
        (self.ceiling, self.setpoint, self.gain) = (ceiling, setpoint, gain)
    }
}

public enum FanRule: Codable, Equatable, Sendable {
    case system
    case fixed(rpm: Int)
    case curve(sensorID: String, lowerTemperature: Double, upperTemperature: Double, minimumRPM: Int, maximumRPM: Int)
    case points(sensorID: String, points: [CurvePoint])
    case adaptive(sensorID: String, goal: AdaptiveGoal, ceiling: Int)

    fileprivate static func bounds(of fan: FanSample) -> ClosedRange<Int>? {
        guard let low = fan.minimum, let high = fan.maximum, low >= 0, low < high,
              high <= Int(UInt16.max) else { return nil }
        return low...high
    }

    public func validationError(fan: FanSample, sensorIDs: Set<String>) -> PresetError? {
        if self == .system { return nil }
        guard let limits = Self.bounds(of: fan) else { return .missingLimits }
        switch self {
        case .system:
            return nil
        case let .fixed(rpm):
            return limits.contains(rpm) ? nil : .rpm
        case let .curve(id, low, high, minRPM, maxRPM):
            guard sensorIDs.contains(id), !id.isEmpty else { return .sensor }
            guard low.isFinite, high.isFinite, low >= 0, high <= 125, low < high else { return .temperature }
            guard limits.contains(minRPM), limits.contains(maxRPM), minRPM < maxRPM else { return .rpm }
            return nil
        case let .points(id, points):
            guard sensorIDs.contains(id), !id.isEmpty else { return .sensor }
            guard (2...8).contains(points.count),
                  points.allSatisfy({ $0.celsius.isFinite && (0...125).contains($0.celsius) }),
                  zip(points, points.dropFirst()).allSatisfy({ $0.celsius < $1.celsius }) else { return .temperature }
            guard points.allSatisfy({ limits.contains($0.rpm) }),
                  zip(points, points.dropFirst()).allSatisfy({ $0.rpm <= $1.rpm }) else { return .rpm }
            return nil
        case let .adaptive(id, _, ceiling):
            guard sensorIDs.contains(id), !id.isEmpty else { return .sensor }
            return ceiling > limits.lowerBound ? nil : .rpm
        }
    }

    /// RPM for one fan at a temperature, or nil when the rule delegates to macOS.
    public func rpm(at value: Double, limits: ClosedRange<Int>, context: CoolingContext = .init()) -> Int? {
        switch self {
        case .system:
            return nil
        case let .fixed(rpm):
            return rpm
        case let .curve(_, low, high, minRPM, maxRPM):
            if value <= low { return minRPM }
            if value >= high { return maxRPM }
            return minRPM + Int((Double(maxRPM - minRPM) * (value - low) / (high - low)).rounded())
        case let .points(_, points):
            guard let first = points.first, let last = points.last else { return nil }
            if value <= first.celsius { return first.rpm }
            for (a, b) in zip(points, points.dropFirst()) where value <= b.celsius {
                return a.rpm + Int((Double(b.rpm - a.rpm) * (value - a.celsius) / (b.celsius - a.celsius)).rounded())
            }
            return last.rpm
        case let .adaptive(_, goal, ceiling):
            // Above 95 °C the noise ceiling no longer applies.
            if value >= 95 { return limits.upperBound }
            let ahead = max(-15, min(15, context.trendPerMinute * context.lookAheadMinutes))
            let span = Double(limits.upperBound - limits.lowerBound)
            let setpoint = context.setpoint ?? goal.setpoint
            let raw = Double(limits.lowerBound) + (value + ahead - setpoint - context.setpointOffset + 3) * span / 18 * context.gain
            let cap = max(limits.lowerBound, min(limits.upperBound, ceiling, context.ceiling ?? .max))
            return min(cap, max(limits.lowerBound, Int(raw.rounded())))
        }
    }

    public var sensorID: String? {
        switch self {
        case .system, .fixed: return nil
        case let .curve(id, _, _, _, _), let .points(id, _), let .adaptive(id, _, _): return id
        }
    }
}

public enum RampSpeed: String, Codable, CaseIterable, Sendable {
    case gentle, normal, quick

    /// Largest increase per two-second control tick.
    public var step: Int? {
        switch self {
        case .gentle: return 150
        case .normal: return 400
        case .quick: return nil
        }
    }

    public var displayName: String {
        switch self {
        case .gentle: return L("Gentle")
        case .normal: return L("Normal")
        case .quick: return L("Quick")
        }
    }
}

public enum PresetTrigger: String, Codable, CaseIterable, Sendable {
    case xcode, night, battery

    public var displayName: String {
        switch self {
        case .xcode: return L("When Xcode is open")
        case .night: return "22:00–08:00"
        case .battery: return L("On battery")
        }
    }
}

public struct PresetOptions: Codable, Equatable, Sendable {
    public var icon = "code"
    public var ramp = RampSpeed.normal
    public var hysteresis = 3
    public var slowSpinDown = true
    public var triggers: [PresetTrigger] = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "code"
        ramp = try c.decodeIfPresent(RampSpeed.self, forKey: .ramp) ?? .normal
        hysteresis = min(8, max(0, try c.decodeIfPresent(Int.self, forKey: .hysteresis) ?? 3))
        slowSpinDown = try c.decodeIfPresent(Bool.self, forKey: .slowSpinDown) ?? true
        triggers = try c.decodeIfPresent([PresetTrigger].self, forKey: .triggers) ?? []
    }

    /// Smooths raw targets: `hot` is the same rule evaluated `hysteresis` degrees warmer,
    /// so speeds fall only after the temperature has dropped by that margin.
    public func shaped(raw: [Int?], hot: [Int?], last: [Int?]) -> [Int?] {
        guard last.count == raw.count else { return raw }
        return raw.indices.map { i in
            guard let target = raw[i], let previous = last[i] else { return raw[i] }
            var next = target >= previous ? target : max(target, min(previous, hot[i] ?? target))
            if let step = ramp.step, next > previous { next = min(next, previous + step) }
            if slowSpinDown, next < previous { next = max(next, previous - 100) }
            // Ignore jitter below 50 RPM so the helper is not asked to re-ramp constantly.
            return abs(next - previous) < 50 && target != next ? previous : next
        }
    }
}

public struct CoolingPreset: Codable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let rules: [FanRule]
    public let linkedFans: Bool
    public var options: PresetOptions

    public init(id: String = UUID().uuidString, name: String, rules: [FanRule], linkedFans: Bool = false,
                options: PresetOptions = .init()) {
        self.id = id
        self.name = name
        self.rules = rules
        self.linkedFans = linkedFans && rules.count >= 2 && rules.dropFirst().allSatisfy { $0 == rules[0] }
        self.options = options
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try values.decode(String.self, forKey: .id),
                  name: try values.decode(String.self, forKey: .name),
                  rules: try values.decode([FanRule].self, forKey: .rules),
                  linkedFans: try values.decodeIfPresent(Bool.self, forKey: .linkedFans) ?? false,
                  options: try values.decodeIfPresent(PresetOptions.self, forKey: .options) ?? .init())
    }

    public static let system = Self(id: "system", name: "System Auto", rules: [])
    public static let turbo = Self(id: "turbo", name: "Turbo", rules: [])
    public static let adaptiveID = "adaptive", silentID = "silent"
    public static let reservedIDs: Set<String> = [system.id, turbo.id, adaptiveID, silentID]
    public var isBuiltIn: Bool { Self.reservedIDs.contains(id) }

    /// Built-ins that depend on the detected fans and the chosen adaptive goal.
    /// The control path supports one or two fans; two until they are known.
    public static func smartPresets(fans: [FanSample], goal: AdaptiveGoal) -> (adaptive: Self, silent: Self) {
        let ranges = fans.compactMap(FanRule.bounds(of:))
        let count = fans.count == 1 ? 1 : 2
        let low = ranges.map(\.lowerBound).max() ?? 1458
        let high = max(low + 1, ranges.map(\.upperBound).min() ?? 5349)
        let span = Double(high - low)
        let quietCap = min(high, max(low + 1, 2200))
        let silentPoints = [CurvePoint(celsius: 40, rpm: low), CurvePoint(celsius: 68, rpm: low),
                            CurvePoint(celsius: 80, rpm: min(quietCap, low + Int(span * 0.1))),
                            CurvePoint(celsius: 90, rpm: quietCap), CurvePoint(celsius: 100, rpm: quietCap)]
        let sensor = "cpu.average"
        let ceiling = goal == .quiet ? low + Int(span * 0.45) : high
        let adaptive = Self(id: adaptiveID, name: "Adaptive",
                            rules: Array(repeating: .adaptive(sensorID: sensor, goal: goal, ceiling: ceiling), count: count),
                            linkedFans: true, options: { var o = PresetOptions(); o.icon = "sparkle"; o.slowSpinDown = true; return o }())
        let silent = Self(id: silentID, name: "Silent",
                          rules: Array(repeating: .points(sensorID: sensor, points: silentPoints), count: count),
                          linkedFans: true, options: { var o = PresetOptions(); o.icon = "leaf"; o.ramp = .gentle; return o }())
        return (adaptive, silent)
    }

    public var displayName: String {
        switch id {
        case Self.system.id: return L("System Auto")
        case Self.turbo.id: return L("Turbo")
        case Self.adaptiveID: return "Adaptive"
        case Self.silentID: return L("Silent")
        default: return name
        }
    }

    public var icon: String {
        switch id {
        case Self.system.id: return "gauge"
        case Self.turbo.id: return "bolt"
        default: return options.icon
        }
    }

    public var isAdaptive: Bool {
        if case .adaptive = rules.first { return true }
        return false
    }

    /// nil delegates the fan to macOS. Supply the current poller snapshots;
    /// missing data, changed hardware or an invalid rule cannot produce a target.
    public func targets(fans: [FanSample], sensors: [SensorReading], context: CoolingContext = .init()) -> [Int?] {
        let sensorIDs = Set(sensors.map(\.id))
        return fans.enumerated().map { index, fan -> Int? in
            guard id != Self.system.id, let actual = fan.actual, actual >= 0,
                  let limits = FanRule.bounds(of: fan) else { return nil }
            if id == Self.turbo.id { return limits.upperBound }
            guard rules.count == fans.count else { return nil }
            let rule = rules[index]
            guard rule.validationError(fan: fan, sensorIDs: sensorIDs) == nil else { return nil }
            if case let .fixed(rpm) = rule { return rpm }
            guard let sensor = rule.sensorID,
                  let value = sensors.first(where: { $0.id == sensor })?.celsius,
                  value.isFinite, value > 0, value <= 125 else { return nil }
            return rule.rpm(at: value, limits: limits, context: context).map { min(limits.upperBound, max(limits.lowerBound, $0)) }
        }
    }
}

public enum PresetError: LocalizedError, Sendable {
    case name, duplicate, missingLimits, rpm, sensor, temperature, fans, readOnly, archive, deleted

    public var errorDescription: String? {
        switch self {
        case .name: return L("Enter a name on one line.")
        case .duplicate: return L("A preset already has this name.")
        case .missingLimits: return L("Hardware limits for this fan are unavailable.")
        case .rpm: return L("Enter whole RPM within the fan limits. Curve minimum must be below maximum.")
        case .sensor: return L("Choose an available temperature sensor.")
        case .temperature: return L("Enter two temperatures from 0 to 125 °C. The upper value must exceed the lower one.")
        case .fans: return L("Choose a mode for each detected fan.")
        case .readOnly: return L("Built-in presets are read-only.")
        case .archive: return L("The preset library has an unreadable format. Existing data was preserved.")
        case .deleted: return L("This preset has already been deleted.")
        }
    }
}

@MainActor
@Observable
public final class PresetStore {
    private struct Archive: Codable {
        let version: Int
        let presets: [CoolingPreset]
    }

    private let defaults: UserDefaults
    private let key = "coolingPresets"

    public init(defaults: UserDefaults) { self.defaults = defaults }

    public var presets: [CoolingPreset] {
        [.system, .turbo] + custom
    }

    public var custom: [CoolingPreset] {
        access(keyPath: \.custom)
        return (try? load()) ?? []
    }

    private func load() throws -> [CoolingPreset] {
        // Versions before 0.3 had no preset library.
        guard defaults.object(forKey: key) != nil else { return [] }
        guard let data = defaults.data(forKey: key) else { throw PresetError.archive }
        let decoder = JSONDecoder()
        let items: [CoolingPreset]
        if let archive = try? decoder.decode(Archive.self, from: data) {
            guard archive.version == 1 else { throw PresetError.archive }
            items = archive.presets
        } else {
            // An unversioned list is upgraded during the next successful edit.
            guard let legacy = try? decoder.decode([CoolingPreset].self, from: data) else { throw PresetError.archive }
            items = legacy
        }
        guard items.allSatisfy({ !$0.isBuiltIn && !$0.id.isEmpty }),
              Set(items.map(\.id)).count == items.count else { throw PresetError.archive }
        return items
    }

    private func write(_ items: [CoolingPreset]) throws {
        let data = try JSONEncoder().encode(Archive(version: 1, presets: items))
        withMutation(keyPath: \.custom) { defaults.set(data, forKey: key) }
    }

    @discardableResult
    public func save(_ preset: CoolingPreset, fans: [FanSample], sensors: [SensorReading]) throws -> CoolingPreset {
        guard !preset.isBuiltIn, !preset.id.isEmpty else { throw PresetError.readOnly }
        var items = try load()
        let name = preset.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !name.unicodeScalars.contains(where: CharacterSet.newlines.contains) else { throw PresetError.name }
        func normalized(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        }
        let names = ["Системный авто", "Авто", "System Auto", "Auto", "Турбо", "Turbo", "Adaptive", "Adaptive AI", "Тихий", "Silent"] +
            items.filter { $0.id != preset.id }.map(\.name)
        guard !names.contains(where: { normalized($0) == normalized(name) }) else { throw PresetError.duplicate }
        guard !fans.isEmpty, preset.rules.count == fans.count else { throw PresetError.fans }
        let ids = Set(sensors.map(\.id))
        for (fan, rule) in zip(fans, preset.rules) {
            if let error = rule.validationError(fan: fan, sensorIDs: ids) { throw error }
        }
        let saved = CoolingPreset(id: preset.id, name: name, rules: preset.rules, linkedFans: preset.linkedFans, options: preset.options)
        if let index = items.firstIndex(where: { $0.id == saved.id }) {
            items[index] = saved
        } else {
            items.append(saved)
        }
        try write(items)
        return saved
    }

    public func delete(_ preset: CoolingPreset) throws {
        guard !preset.isBuiltIn else { throw PresetError.readOnly }
        var items = try load()
        guard let index = items.firstIndex(where: { $0.id == preset.id }) else { throw PresetError.deleted }
        items.remove(at: index)
        try write(items)
    }
}
