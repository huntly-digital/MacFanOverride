import Foundation
import Testing
@testable import CoolingCore

enum PresetLinkChecks {
    @Test("Linked and independent fan rules round-trip") @MainActor
    static func linkedAndIndependentRules() throws {
        let domain = "com.huntlydigital.mac-fan-override.PresetTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = PresetStore(defaults: defaults)
        let fans = [FanSample(actual: 0, minimum: 1350, maximum: 5349),
                    FanSample(actual: 0, minimum: 1458, maximum: 5777)]
        let sensors = [SensorReading(id: "Te05", label: "CPU", celsius: 60)]
        let old = #"{"version":1,"presets":[{"id":"old","name":"Separate","rules":[{"fixed":{"rpm":1900}},{"fixed":{"rpm":2800}}]}]}"#
        defaults.set(Data(old.utf8), forKey: "coolingPresets")
        let original = store.presets.last!
        precondition(!original.linkedFans && original.targets(fans: fans, sensors: sensors) == [1900, 2800])

        let shared = CoolingPreset(name: " Fixed ", rules: [.fixed(rpm: 3000), .fixed(rpm: 3000)], linkedFans: true)
        let saved = try store.save(shared, fans: fans, sensors: sensors)
        precondition(saved.name == "Fixed" && saved.linkedFans)
        let curve = FanRule.curve(sensorID: "Te05", lowerTemperature: 50, upperTemperature: 70,
                                  minimumRPM: 2000, maximumRPM: 4000)
        let linkedCurve = CoolingPreset(name: "Curve", rules: [curve, curve], linkedFans: true)
        try store.save(linkedCurve, fans: fans, sensors: sensors)
        let loaded = PresetStore(defaults: defaults).presets
        precondition(loaded.contains(original) && loaded.contains(saved) && loaded.contains(linkedCurve))
        precondition(saved.targets(fans: fans, sensors: sensors) == [3000, 3000])
        precondition(linkedCurve.targets(fans: fans, sensors: sensors) == [3000, 3000])
        let invalid = CoolingPreset(name: "Outside common range", rules: [.fixed(rpm: 1400), .fixed(rpm: 1400)], linkedFans: true)
        do {
            try store.save(invalid, fans: fans, sensors: sensors)
            preconditionFailure("Accepted RPM outside the second fan’s range")
        } catch PresetError.rpm {}
        precondition(PresetStore(defaults: defaults).presets == loaded)
        // V2: five-point curve, adaptive rule and target smoothing.
        let pts = [CurvePoint(celsius: 40, rpm: 1500), CurvePoint(celsius: 50, rpm: 2000), CurvePoint(celsius: 60, rpm: 3000),
                   CurvePoint(celsius: 70, rpm: 4000), CurvePoint(celsius: 90, rpm: 5000)]
        var options = PresetOptions()
        options.triggers = [.battery]
        let five = CoolingPreset(name: "Five", rules: [.points(sensorID: "Te05", points: pts), .points(sensorID: "Te05", points: pts)],
                                 linkedFans: true, options: options)
        let savedFive = try store.save(five, fans: fans, sensors: sensors)
        precondition(savedFive.targets(fans: fans, sensors: sensors) == [3000, 3000])
        precondition(PresetStore(defaults: defaults).custom.last?.options.triggers == [.battery])
        let unordered = CoolingPreset(name: "Bad", rules: Array(repeating: .points(sensorID: "Te05", points: pts.reversed()), count: 2))
        do { try store.save(unordered, fans: fans, sensors: sensors); preconditionFailure("Accepted unordered points") } catch PresetError.temperature {}
        let ai = FanRule.adaptive(sensorID: "Te05", goal: .balanced, ceiling: 4000)
        precondition(ai.rpm(at: 50, limits: 1458...5349) == 1458)
        precondition(ai.rpm(at: 96, limits: 1458...5349) == 5349)
        precondition(ai.rpm(at: 80, limits: 1458...5349) == 4000)
        let rising = ai.rpm(at: 64, limits: 1458...5349, context: CoolingContext(trendPerMinute: 2, lookAheadMinutes: 3))!
        precondition(rising > ai.rpm(at: 64, limits: 1458...5349)!)
        var smooth = PresetOptions()
        smooth.ramp = .gentle
        precondition(smooth.shaped(raw: [4000], hot: [4000], last: [2000]) == [2150])
        precondition(smooth.shaped(raw: [2000], hot: [3000], last: [3000]) == [3000] && smooth.shaped(raw: [2000], hot: [2600], last: [3000]) == [2900])
        smooth.slowSpinDown = false
        precondition(smooth.shaped(raw: [2000], hot: [2500], last: [3000]) == [2500])
        precondition(smooth.shaped(raw: [2000], hot: [2000], last: []) == [2000])
        let legacy = #"{"id":"x","name":"Legacy","rules":[{"fixed":{"rpm":1900}}]}"#
        let decoded = try JSONDecoder().decode(CoolingPreset.self, from: Data(legacy.utf8))
        precondition(decoded.options == PresetOptions())
    }
}

enum DashboardBoardChecks {
    @Test("A saved board keeps its widgets when one kind no longer exists")
    static func removedWidgetIsDropped() {
        let domain = "com.huntlydigital.mac-fan-override.BoardTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let saved = #"[{"kind":"sensors","span":2},{"kind":"history","span":1},{"kind":"power","span":1}]"#
        defaults.set(Data(saved.utf8), forKey: "dashboard")
        #expect(AppPreferences(defaults: defaults).dashboard == [WidgetSlot(kind: .sensors, span: 2), WidgetSlot(kind: .power, span: 1)])
        defaults.removeObject(forKey: "dashboard")
        #expect(AppPreferences(defaults: defaults).dashboard == WidgetSlot.defaultBoard)
    }
}
