import Testing
@testable import CoolingCore

/// Feeds `count` ticks 2 s apart from `start`; each forecasts 2 s ahead and is off by `error` °C.
private func feed(_ t: inout ForecastTracker, count: Int, start: Double = 0, error: Double) {
    for i in 0..<count {
        let now = start + Double(i) * 2
        t.tick(now: now, actual: 60, predicted: 60 + error, at: now + 2)
    }
}

@Test func weightIsHalfUntilTwentyComparisons() {
    var t = ForecastTracker()
    feed(&t, count: 20, error: 0)   // 19 scored: the first tick has nothing due yet
    #expect(t.weight == 0.5)
    #expect(t.meanError == nil)
}

@Test func perfectForecastWeighsOne() {
    var t = ForecastTracker()
    feed(&t, count: 26, error: 0)
    #expect(t.weight == 1)
    #expect(t.meanError == 0)
}

@Test func badForecastWeighsZero() {
    var t = ForecastTracker()
    feed(&t, count: 26, error: 10)
    #expect(t.weight == 0)
    var u = ForecastTracker()
    feed(&u, count: 26, error: 5)
    #expect(u.weight == 0.5)
}

@Test func oldComparisonsDropAfter30Minutes() {
    var t = ForecastTracker()
    feed(&t, count: 26, error: 10)
    #expect(t.weight == 0)
    feed(&t, count: 26, start: 31 * 60, error: 0)
    #expect(t.weight == 1)
}

@Test func nonFiniteInputsAreSkipped() {
    var t = ForecastTracker()
    t.tick(now: 0, actual: 60, predicted: .nan, at: 2)
    t.tick(now: 2, actual: .nan, predicted: 60, at: 4)
    #expect(t == ForecastTracker())
}
