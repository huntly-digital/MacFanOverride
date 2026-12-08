import Testing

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
