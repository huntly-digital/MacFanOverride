import Testing
@testable import CoolingCore

struct ProfileAutomationTests {
    @Test func triggerSwitchesOnAndBack() {
        var triggers = ProfileTriggers()
        let decisions = [
            triggers.evaluate(match: "night", selected: "quiet", boosting: false),
            triggers.evaluate(match: "night", selected: "night", boosting: false),
            triggers.evaluate(match: nil, selected: "night", boosting: false),
        ]
        #expect(decisions == [.activate("night"), .none, .restore("quiet")])
        #expect(triggers.autoActivatedID == nil)
    }

    @Test func manualChoiceSuppressesUntilTriggerEnds() {
        var triggers = ProfileTriggers()
        _ = triggers.evaluate(match: "night", selected: "quiet", boosting: false)
        triggers.manualChoice()
        let decisions = [
            triggers.evaluate(match: "night", selected: "turbo", boosting: false),
            triggers.evaluate(match: nil, selected: "turbo", boosting: false),
            triggers.evaluate(match: "night", selected: "turbo", boosting: false),
        ]
        #expect(decisions == [.none, .none, .activate("night")])
    }

    @Test func boostBlocksTriggersAndUserChangeKeepsChoice() {
        var triggers = ProfileTriggers()
        let decisions = [
            triggers.evaluate(match: "night", selected: "quiet", boosting: true),
            triggers.evaluate(match: "night", selected: "quiet", boosting: false),
            // The user picked another profile while the trigger held: leave it.
            triggers.evaluate(match: nil, selected: "turbo", boosting: false),
        ]
        #expect(decisions == [.none, .activate("night"), .none])
    }

    @Test func watchdogWarnsOnceAfterThreeSilentReads() {
        var watchdog = FanWatchdog()
        let silent = [true, true, true, true, false, true, true, true]
        let warnings = silent.map { watchdog.observe(silent: $0, watching: true) }
        #expect(warnings == [false, false, true, false, false, false, false, true])
        let paused = watchdog.observe(silent: true, watching: false)
        #expect(!paused)
    }

    @Test func slopeNeedsThreeSamples() {
        #expect(temperatureSlopePerMinute([(0, 50), (2, 51)]) == nil)
        #expect(abs((temperatureSlopePerMinute([(0, 50), (30, 55), (60, 60)]) ?? 0) - 10) < 1e-9)
        #expect(temperatureSlopePerMinute([(5, 50), (5, 52), (5, 54)]) == 0)
    }
}

struct ScenarioTests {
    let limits = 1458...5349

    @Test func sliderEndsMatchTheDesign() {
        let silent = Scenario.fromPriority(0, limits: limits), cool = Scenario.fromPriority(100, limits: limits)
        #expect(silent.target == 88 && silent.ceiling == 1900 && silent.response == .calm)
        #expect(cool.target == 56 && cool.ceiling == 5349 && cool.response == .fast)
    }

    @Test func manualValuesStartFromTheSlider() {
        var s = Scenario.defaults[2]
        let before = s.params(limits: limits)
        s.makeManual(limits: limits)
        #expect(s.manual && s.params(limits: limits) == before)
        s.ceiling = 9999
        #expect(s.params(limits: limits).ceiling == 5349)
    }

    @Test func sweetSpotIsTheQuietestSpeedNearTheCoolest() {
        let points = [TunePoint(rpm: 1458, celsius: 88), TunePoint(rpm: 2236, celsius: 76), TunePoint(rpm: 3014, celsius: 70),
                      TunePoint(rpm: 3792, celsius: 68), TunePoint(rpm: 5349, celsius: 67)]
        #expect(Scenario.sweetSpot(points, priority: 100)?.rpm == 3792) // within 1.5°
        #expect(Scenario.sweetSpot(points, priority: 0)?.rpm == 3014)   // within 6.5°
        #expect(Scenario.sweetSpot(Array(points.prefix(1)), priority: 50) == nil)
    }

    @Test func autoPrefersLearnedAppThenTriggersThenRules() {
        var a = Activity(appID: "com.example.editor", appName: "Editor", running: ["com.apple.dt.Xcode"])
        let list = Scenario.defaults
        #expect(a.resolve(scenarios: list, autoMap: AutoCategory.defaultMap, learned: ["com.example.editor": "silent"]).id == "silent")
        #expect(a.resolve(scenarios: list, autoMap: AutoCategory.defaultMap, learned: nil).id == "build") // Xcode trigger
        a.running = []
        #expect(a.resolve(scenarios: list, autoMap: ["other": "gaming"], learned: nil).id == "gaming")
        a.night = true
        #expect(a.resolve(scenarios: list, autoMap: AutoCategory.defaultMap, learned: nil).id == "silent")
    }

    @Test func scenarioSetpointAndGainDriveTheController() {
        let ai = FanRule.adaptive(sensorID: "cpu", goal: .balanced, ceiling: 5349)
        let warm = ai.rpm(at: 70, limits: limits, context: CoolingContext(setpoint: 75))!
        let cool = ai.rpm(at: 70, limits: limits, context: CoolingContext(setpoint: 61))!
        let fast = ai.rpm(at: 70, limits: limits, context: CoolingContext(setpoint: 61, gain: 1.43))!
        #expect(warm < cool && cool < fast)
    }
}
