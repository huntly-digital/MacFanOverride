import Testing
@testable import CoolingCore

private let limits = 1458...5349
private let low = 1458, span = 3891

private func inputs(_ c: Double, now: Double = 0, target: Double = 70, trend: Double = 0, lookAhead: Double = 0,
                    weight: Double = 1, watts: Double? = nil, baseline: Double? = nil, game: Bool = false,
                    onBattery: Bool = false, battery: Int? = nil, threshold: Int = 25, lowPowerAllowed: Bool = false,
                    ceiling: Int = 3250, gain: Double = 1) -> AdaptiveInputs {
    AdaptiveInputs(now: now, celsius: c, target: target, trendPerMinute: trend, lookAheadMinutes: lookAhead,
                   forecastWeight: weight, watts: watts, wattsBaseline: baseline, game: game, onBattery: onBattery,
                   batteryPercent: battery, lowBatteryThreshold: threshold, lowPowerAllowed: lowPowerAllowed,
                   scenarioCeiling: ceiling, gain: gain)
}

private func eval(_ i: AdaptiveInputs, _ s: AdaptiveController = .init()) -> (output: AdaptiveOutput, next: AdaptiveController) {
    s.evaluate(i, limits: limits)
}

@Test func holdAtTargetIsNearMinimum() {
    let o = eval(inputs(67)).output
    #expect(o.rpm < low + span / 4)
    #expect(o.stage == .hold)
}

@Test func adapterRaisesHoldCeiling() {
    #expect(eval(inputs(79)).output.rpm == min(5349, 3250 + 778))
    #expect(eval(inputs(79, onBattery: true)).output.rpm == 3250)
}

@Test func targetIsCappedAt76() {
    #expect(eval(inputs(75, target: 90)).output.rpm == eval(inputs(75, target: 76)).output.rpm)
}

@Test func criticalGoesToMaxAndReleasesBelow78() {
    var s = AdaptiveController()
    var rpms: [Int] = [], stages: [AdaptiveStage] = []
    for c in [80.0, 79, 78.5, 77.9] {
        let r = eval(inputs(c, target: 76), s)
        s = r.next
        rpms.append(r.output.rpm); stages.append(r.output.stage)
    }
    #expect(rpms[0..<3].allSatisfy { $0 == 5349 } && rpms[3] < 5349)
    #expect(stages[0..<3].allSatisfy { $0 == .critical } && stages[3] != .critical)
}

@Test func criticalIgnoresLowBattery() {
    #expect(eval(inputs(81, onBattery: true, battery: 10)).output.rpm == 5349)
}

@Test func pushAfter60sAtCeiling() {
    var s = AdaptiveController()
    for t in [0.0, 59] {
        let r = eval(inputs(76, now: t, onBattery: true), s)
        s = r.next
        #expect(r.output.rpm <= 3250)
    }
    let p = eval(inputs(76, now: 60, onBattery: true), s)
    #expect(p.output.rpm == low + Int(Double(span) * 0.85))
    #expect(p.output.stage == .push)
    #expect(eval(inputs(70, now: 61, onBattery: true), p.next).output.stage != .push)
}

@Test func lowBatteryCapsAt60Percent() {
    var s = AdaptiveController()
    var last = eval(inputs(79, onBattery: true, battery: 20))
    for t in stride(from: 0.0, through: 120, by: 2) {
        last = eval(inputs(79, now: t, onBattery: true, battery: 20), s)
        s = last.next
    }
    #expect(last.output.rpm <= low + Int(Double(span) * 0.6))
    #expect([.lowBattery, .push].contains(last.output.stage))
}

@Test func loadJumpRaisesFloorBeforeTemperature() {
    let hold = eval(inputs(65, watts: 10, baseline: 10)).output
    let jump = eval(inputs(65, watts: 20, baseline: 10))
    #expect(jump.output.rpm > hold.rpm)
    #expect(jump.output.stage == .loadJump)
    let later = eval(inputs(65, now: 30, watts: 20, baseline: 20), jump.next).output
    #expect(later.rpm == hold.rpm)
}

@Test func coolMacIgnoresLoadJump() {
    let o = eval(inputs(45, watts: 18, baseline: 7)).output
    #expect(o.rpm == low)
    #expect(o.stage == .hold)
}

@Test func smallLoadJumpNeedsAbsoluteRise() {
    // +50 % but only 5 W: no floor.
    #expect(eval(inputs(69, watts: 15, baseline: 10)).output.stage != .loadJump)
}

@Test func smallerJumpDoesNotLowerFadingFloor() {
    let big = eval(inputs(69, watts: 40, baseline: 10))
    let quiet = eval(inputs(69, now: 3, watts: 20, baseline: 20), big.next).output.rpm
    let small = eval(inputs(69, now: 3, watts: 30, baseline: 20), big.next).output.rpm
    #expect(small >= quiet)
}

@Test func gameHalvesJumpThreshold() {
    #expect(eval(inputs(65, watts: 50, baseline: 40)).output.stage != .loadJump)
    let g = eval(inputs(65, watts: 50, baseline: 40, game: true)).output
    #expect(g.stage == .loadJump)
    #expect(g.quickRamp)
}

@Test func noBatteryMeansNoCap() {
    let o = eval(inputs(79, battery: nil, lowPowerAllowed: true)).output
    #expect(o.stage != .lowBattery)
    #expect(!o.lowPower)
}

@Test func lowPowerLatchesUntilChargingOrAboveThreshold() {
    var r = eval(inputs(72, onBattery: true, battery: 20, lowPowerAllowed: true))
    #expect(r.output.lowPower)
    r = eval(inputs(65, onBattery: true, battery: 20, lowPowerAllowed: true), r.next)
    #expect(r.output.lowPower)
    r = eval(inputs(65, onBattery: true, battery: 30, lowPowerAllowed: true), r.next)
    #expect(!r.output.lowPower)
    r = eval(inputs(65, onBattery: true, battery: 20, lowPowerAllowed: true), r.next)
    #expect(!r.output.lowPower)
    r = eval(inputs(72, onBattery: true, battery: 20, lowPowerAllowed: true), r.next)
    r = eval(inputs(72, onBattery: false, battery: 20, lowPowerAllowed: true), r.next)
    #expect(!r.output.lowPower)
}

@Test func forecastWeightScalesLookAhead() {
    let flat = eval(inputs(68, trend: 0)).output.rpm
    #expect(eval(inputs(68, trend: 3, lookAhead: 3, weight: 0)).output.rpm == flat)
    #expect(eval(inputs(68, trend: 3, lookAhead: 3, weight: 1)).output.rpm > flat)
}

@Test func stageTextIsLocalized() {
    // Text follows the app language (a shared setting), so only check it is produced.
    for stage in [AdaptiveStage.hold, .loadJump, .game, .push, .critical, .lowBattery] {
        #expect(!stage.text(target: 70, celsius: 81).isEmpty)
    }
    // The catalog translates each stage line (an untranslated key would come back unchanged).
    #expect(localizedString("Load jump: spinning up early", bundle: coreBundle, russian: true) != "Load jump: spinning up early")
    #expect(localizedString("Game: cooling hard", bundle: coreBundle, russian: true) != "Game: cooling hard")
    #expect(localizedString("Low battery: fans capped", bundle: coreBundle, russian: true) != "Low battery: fans capped")
    let n = 70
    #expect(localizedString("Pushing harder to reach \(n)°", bundle: coreBundle, russian: true) == "Нажимаем сильнее, чтобы дойти до 70°")
    #expect(localizedString("Critical \(n)°: maximum", bundle: coreBundle, russian: true) == "Критично, 70°: максимум")
}
