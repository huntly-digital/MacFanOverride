# Adaptive Mode Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the temperature-only "Adaptive AI" with a multi-signal Adaptive controller that holds a user target (default 70 °C), reacts to load jumps, games, power source and battery, goes to maximum at 80 °C, and can turn on Low Power Mode on low battery.

**Architecture:** A pure, stateful `AdaptiveController` in `CoolingCore` turns one tick of inputs into a fan speed, a stage and a Low Power Mode wish. `AppModel.liveTargets` feeds it for the built-in Adaptive preset only. A `ForecastTracker` measures forecast error and yields the forecast weight. Low Power Mode travels as an optional field of the existing lease-bound `apply` request; the helper owns turning it on and back off.

**Tech Stack:** Swift 6, SwiftUI/AppKit, Swift Testing, XPC privileged helper, IOKit power sources.

**Spec:** `docs/superpowers/specs/2026-12-15-adaptive-mode-design.md`

## Global Constraints

- macOS 15+. No new dependencies.
- Critical temperature fixed at **80 °C**; release at `min(effective target + 2, 78)`.
- Effective target capped at **76 °C**. Settings target range **60–76 °C**, default **70** (spec said 60–78; 76 is the cap, so the slider stops there).
- Scenario offsets: Gaming **−5**, Build **−3**, Efficient **0**, Silent **+6**; custom `(50 − priority) / 50 × 8`. Fine-tuned (`manual`) scenarios keep their absolute target, clamped to 76.
- Adapter: Hold ceiling = scenario ceiling + **20 %** of fan range (≤ max). Push: max on adapter, **85 %** of range on battery. Low battery (≤ threshold, default **25 %**, range **15–40**): Hold and Push capped at **60 %** of range; Critical still max.
- Push after **60 s** with temperature > target + **3** while at the ceiling; leaves Push when temperature ≤ target.
- Load jump: system watts ≥ **30 %** above the 10-second minimum (**15 %** in a game), baseline floored at **8 W**; floor = `low + span × min(1, jump) × 0.6`, decays linearly to zero over **30 s** without a new jump.
- Forecast weight: 1 at mean error ≤ **2 °C**, 0 at ≥ **8 °C**, linear between; **0.5** until **20** comparisons; window **30 min**; in memory only.
- New logic drives only `CoolingPreset.adaptiveID`; custom adaptive presets and stored data unchanged.
- Low Power Mode setting off by default; helper never fights a manual change.
- User strings in English wrapped in `L("…")`, Russian added to the catalog of the module that shows them (`swift test` fails otherwise).
- Helper safety rules hold: fans return to macOS on lease expiry, sleep, thermal limit and write failure.

## Review Focus

- **CPU sensor missing or stale** (no `cpu` value): controller must not be called; Adaptive yields `nil` targets so the coordinator hands back to macOS, as today. Test in Task 4.
- **Fans with no limits** (`fanLimits` fallback 1458…5349): controller gets the common range; per-fan clamp keeps each fan inside its own `minimum…maximum`. Test in Task 4.
- **Desktop Mac / no battery** (`batteryPercent == nil`, `onBattery == false`): no low-battery cap, Low Power Mode never wanted. Test in Task 1.
- **Old helper that ignores `lowPower`**: request still decodes; app keeps working, Low Power Mode simply never turns on. Test in Task 6 (wire format).
- **Critical flicker** at the boundary (79.9 ↔ 80.0, target at cap 76): enter at 80, stay at max until ≤ 78, no re-entry pumping. Test in Task 1.

---

### Task 1: AdaptiveController (pure logic)

**Files:**
- Create: `Packages/MacFanOverrideKit/Sources/CoolingCore/AdaptiveController.swift`
- Test: `Packages/MacFanOverrideKit/Tests/CoolingCoreTests/AdaptiveControllerTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public struct AdaptiveInputs: Equatable, Sendable {
      public var now: Double                 // uptime seconds
      public var celsius: Double
      public var target: Double              // effective, controller applies the 76 cap
      public var trendPerMinute: Double
      public var lookAheadMinutes: Double    // 0 when the forecast is off
      public var forecastWeight: Double
      public var watts: Double?              // latest system watts
      public var wattsBaseline: Double?      // min of the last ~10 s
      public var game: Bool                  // game boost already filtered by AppModel
      public var onBattery: Bool
      public var batteryPercent: Int?
      public var lowBatteryThreshold: Int
      public var lowPowerAllowed: Bool       // the setting
      public var scenarioCeiling: Int
      public var gain: Double
  }
  public enum AdaptiveStage: String, Sendable { case hold, loadJump, game, push, critical, lowBattery }
  public struct AdaptiveOutput: Equatable, Sendable { public var rpm: Int; public var stage: AdaptiveStage; public var quickRamp: Bool; public var lowPower: Bool }
  public struct AdaptiveController: Equatable, Sendable {
      public static let critical = 80.0, targetCap = 76.0, releaseCap = 78.0
      public init()
      /// Pure: returns the output and the next state; callers commit `next` only on a real tick.
      public func evaluate(_ i: AdaptiveInputs, limits: ClosedRange<Int>) -> (output: AdaptiveOutput, next: AdaptiveController)
  }
  ```

- [ ] **Step 1: Write the failing tests** (Swift Testing, `@testable import CoolingCore`; helper `func inputs(_ c: Double, …) -> AdaptiveInputs` with defaults: target 70, adapter, ceiling 3250, gain 1, limits `1458...5349`)

  - `holdAtTargetIsNearMinimum`: 67 °C, flat trend → `rpm < 1458 + 3891 / 4`, stage `.hold`.
  - `adapterRaisesHoldCeiling`: 79 °C with ceiling 3250 on adapter → `rpm == min(5349, 3250 + 778)`; same on battery → `rpm == 3250`.
  - `targetIsCappedAt76`: target 90, 75 °C → rpm equals the result for target 76.
  - `criticalGoesToMaxAndReleasesBelow78`: sequence 80 → 79 → 78.5 → 77.9 with target 76: rpm `5349, 5349, 5349, < 5349`; stages `.critical ×3, then not .critical`.
  - `criticalIgnoresLowBattery`: 81 °C, battery 10 %, threshold 25 → rpm 5349.
  - `pushAfter60sAtCeiling`: 76 °C target 70 on battery, ceiling 3250: at t=0 and t=59 rpm ≤ 3250; at t=60 rpm `== 1458 + Int(3891 * 0.85)` and stage `.push`; then 70 °C → stage leaves `.push`.
  - `lowBatteryCapsAt60Percent`: battery 20 %, 79 °C, held 120 s → rpm ≤ `1458 + Int(3891 * 0.6)`, stage `.lowBattery` or `.push` capped.
  - `loadJumpRaisesFloorBeforeTemperature`: 65 °C, baseline 10 W, watts 20 W → rpm > rpm with watts 10 W; stage `.loadJump`; 30 s later with watts 20 W baseline 20 W → floor gone (rpm equals hold).
  - `gameHalvesJumpThreshold`: baseline 10 W, watts 12 W (20 %) → no `.loadJump` without game, `.loadJump` with `game: true`; `quickRamp == true` when game.
  - `noBatteryMeansNoCap`: `batteryPercent: nil, onBattery: false` → no `.lowBattery`, `lowPower == false`.
  - `lowPowerLatchesUntilChargingOrAboveThreshold`: allowed, battery 20 %, 72 °C target 70 → `lowPower`; then 65 °C still `lowPower`; then battery 30 % → false; again 20 % at 65 °C → false (needs above target to start); charging (`onBattery: false`) → false.
  - `forecastWeightScalesLookAhead`: trend +3/min, look-ahead 3, weight 0 → same rpm as trend 0; weight 1 → higher.

- [ ] **Step 2: Run to see them fail**
  Run: `swift test --package-path Packages/MacFanOverrideKit --filter AdaptiveControllerTests`
  Expected: build failure, `AdaptiveController` not found.

- [ ] **Step 3: Implement `AdaptiveController.evaluate`** with the constants in Global Constraints. Hold uses today's formula from `FanRule.adaptive`: `low + (celsius + clamp(trend × lookAhead, ±15) × weight − target + 3) × span / 18 × gain`, clamped to `[low, ceiling]`. State fields: `critical: Bool`, `aboveSince: Double?`, `floor: (rpm: Int, at: Double)?`, `lowPower: Bool`. Stage priority for the output: critical > push > loadJump > game > lowBattery > hold. `quickRamp` is true in critical or game.

- [ ] **Step 4: Run the tests**
  Run: `swift test --package-path Packages/MacFanOverrideKit --filter AdaptiveControllerTests`
  Expected: all pass.

- [ ] **Step 5: Commit**
  `git add Packages/MacFanOverrideKit/Sources/CoolingCore/AdaptiveController.swift Packages/MacFanOverrideKit/Tests/CoolingCoreTests/AdaptiveControllerTests.swift && git commit -m "Adaptive controller: hold, load jump, push, critical, battery"`

### Task 2: ForecastTracker

**Files:**
- Create: `Packages/MacFanOverrideKit/Sources/CoolingCore/ForecastTracker.swift`
- Test: `Packages/MacFanOverrideKit/Tests/CoolingCoreTests/ForecastTrackerTests.swift`

**Interfaces:**
- Produces:
  ```swift
  public struct ForecastTracker: Equatable, Sendable {
      public init()
      /// Stores `predicted` for time `at`, and scores any stored forecasts whose time has come against `actual`.
      public mutating func tick(now: Double, actual: Double, predicted: Double, at: Double)
      public var meanError: Double? { get }   // nil until 20 comparisons
      public var weight: Double { get }       // 0.5 until 20 comparisons
  }
  ```

- [ ] **Step 1: Write the failing tests**
  - `weightIsHalfUntilTwentyComparisons`: 19 scored ticks → `weight == 0.5`, `meanError == nil`.
  - `perfectForecastWeighsOne`: 25 ticks where predicted equals the later actual → `weight == 1`.
  - `badForecastWeighsZero`: error 10 °C → `weight == 0`; error 5 °C → `weight == 0.5`.
  - `oldComparisonsDropAfter30Minutes`: 25 bad comparisons, then 25 perfect ones 31 min later → `weight == 1`.
- [ ] **Step 2: Run** `swift test --package-path Packages/MacFanOverrideKit --filter ForecastTrackerTests` → fails to build.
- [ ] **Step 3: Implement** with pending `(at, predicted)` and scored `(time, error)` arrays; score a pending forecast on the first tick with `now >= at`.
- [ ] **Step 4: Run the same command** → pass.
- [ ] **Step 5: Commit** `"Forecast tracker measures forecast error"`.

### Task 3: Scenario offsets, game detection, battery, preferences

**Files:**
- Modify: `Packages/MacFanOverrideKit/Sources/CoolingCore/Scenarios.swift`
- Modify: `Packages/MacFanOverrideKit/Sources/CoolingCore/AppPreferences.swift`
- Modify: `Sources/MacFanOverride/Adapters/ActivityProbe.swift`
- Modify callers of `params(limits:)`: `AppModel.swift:104`, `ScenariosView.swift:221,270`, `Dashboard.swift:764`, `Scenarios.swift:197`
- Test: `Packages/MacFanOverrideKit/Tests/CoolingCoreTests/ScenarioOffsetTests.swift`

**Interfaces:**
- Produces:
  - `Scenario.targetOffset: Double` (built-ins fixed, custom from priority).
  - `Scenario.params(limits: ClosedRange<Int>, base: Double) -> ScenarioParams` replaces `params(limits:)`; `target` = `manual ? min(76, target) : min(76, base + targetOffset)` rounded to Int.
  - `Activity.batteryPercent: Int?`, `Activity.isGame: Bool` (`gameInFront || appID == Activity.steam`).
  - `ScenarioTrigger.steam` matches only Steam **in front** (`appID == Activity.steam`).
  - `AppPreferences.adaptiveTarget: Int` (60…76, default 70, key `"adaptiveTarget"`), `forecastEnabled: Bool` (default true), `lowBatteryThreshold: Int` (15…40, default 25), `lowPowerOnLowBattery: Bool` (default false); same `tracked`/`set` pattern as `learnPerApp`.

- [ ] **Step 1: Write the failing tests**
  - `builtInOffsets`: gaming/build/efficient/silent with base 70 → targets 65, 67, 70, 76.
  - `customOffsetFromPriority`: priority 100 → 62; 0 → 76 (capped); 50 → 70.
  - `manualTargetKeptAndCapped`: manual target 84 → 76; manual 60 → 60.
  - `steamInBackgroundIsNotAGame`: `running: [steam]`, front Safari → `resolve` does not return "gaming"; front Steam → `isGame`.
  - `preferencesClampAndDefault`: adaptiveTarget default 70, set 90 → 76, set 50 → 60; threshold set 5 → 15.
- [ ] **Step 2: Run** `swift test --package-path Packages/MacFanOverrideKit --filter "ScenarioOffsetTests"` → fails.
- [ ] **Step 3: Implement**; update every `params(limits:)` caller to pass `Double(prefs.adaptiveTarget)` (views: `model.prefs.adaptiveTarget`). In `ActivityProbe`, read `kIOPSCurrentCapacityKey` / `kIOPSMaxCapacityKey` from the internal battery's description (`IOPSCopyPowerSourcesList` + `IOPSGetPowerSourceDescription`); `nil` when there is no battery.
- [ ] **Step 4: Run** `swift test --package-path Packages/MacFanOverrideKit` → all pass (existing scenario tests updated only where they asserted the old absolute targets).
- [ ] **Step 5: Commit** `"Scenarios shift the Adaptive target; battery level and Adaptive settings"`.

### Task 4: Wire the controller into AppModel

**Files:**
- Modify: `Packages/MacFanOverrideKit/Sources/CoolingApp/AppModel.swift`, `AppModel+Profiles.swift`, `AppModel+Automation.swift`, `AppModel+Readings.swift`
- Modify: `Sources/MacFanOverride/App/AppDelegate.swift`, `Sources/MacFanOverride/Adapters/HardwareReaders.swift`
- Test: `Packages/MacFanOverrideKit/Tests/CoolingAppTests/AdaptiveModelTests.swift`

**Interfaces:**
- Consumes: Task 1 `AdaptiveController.evaluate`, Task 2 `ForecastTracker`, Task 3 `params(limits:base:)`, `Activity.isGame`, `batteryPercent`, preferences.
- Produces:
  - `AppModel.adaptiveStage: AdaptiveStage?` (observed; nil when Adaptive is not in control).
  - `AppModel.forecastError: Double?` (from the tracker).
  - `AppModel.wantsLowPower: Bool` (last committed `AdaptiveOutput.lowPower`; read by Task 6).
  - `AppModel.needsSystemWatts: Bool` (`isAdaptive`), read by `AppDelegate.poll`.
  - `PowerReading.readSystemOnly() -> PowerReading` (system watts, `gpu: nil`).
  - `AppModel` keeps `lastActivity: Activity` and `gameBoost: Bool`, set in `checkTriggers` (`current.isGame && learned[appID] == nil`); the boost applies only while `prefs.scenarioID == Scenario.autoID`.
  - `AppModel` keeps system-watt samples of the last 10 s (`ingest(power:)` appends).

- [ ] **Step 1: Write the failing tests** (use `makeModel`, `FakeActivity.current`, `ManualClock`)
  - `adaptiveHoldsSeventyNotSeventyFive`: Adaptive selected, Auto → Efficient, CPU 72 °C → targets above the fans' minimum (today they stay near minimum).
  - `criticalTargetsMaximumWithQuickRamp`: CPU 81 °C → every fan target equals its own maximum on the first tick (no 400 RPM step).
  - `gameBoostOnlyUnderAuto`: game in front + Auto → `adaptiveStage == .game`; same with `choose(scenario: "silent")` → not `.game`.
  - `missingCPUSensorYieldsNoTargets`: no `cpu.average` and no other sensor → `liveTargets` returns all nil.
  - `perFanClampKeepsOwnLimits`: fans 1200…6000 and 1500…5000 at 81 °C → targets 6000 and 5000.
  - `customAdaptivePresetUnchanged`: a custom preset with `.adaptive(goal: .quiet)` gives the same targets as before this change at 75 °C.
  - `lowPowerWishFollowsBattery`: setting on, battery 20 %, CPU 72 °C → `wantsLowPower`; setting off → false.
- [ ] **Step 2: Run** `swift test --package-path Packages/MacFanOverrideKit --filter AdaptiveModelTests` → fail.
- [ ] **Step 3: Implement** in `liveTargets(for:commit:)`: for `adaptiveID` without `tuneRPM`, build `AdaptiveInputs` (target from `activeParams?.target` or `prefs.adaptiveTarget`, ceiling/gain from `activeParams` or `limits.upperBound`/1, look-ahead 0 when `!prefs.forecastEnabled`, weight from the tracker); evaluate once for `raw` and once at `celsius + hysteresis` for `hot` (discard that state); clamp per fan; pass a copy of `options` with `ramp = .quick` when `quickRamp`; on `commit` store the next controller state, stage, low-power wish, and tick the tracker with `predicted = cpu + clamp(trend × lookAhead, ±15)`, `at = now + lookAhead × 60`. `AppDelegate.poll`: when the window is hidden and `model.needsSystemWatts`, poll a second `HardwarePoller("systemPower", interval: 2, …)` that uses `PowerReading.readSystemOnly`.
- [ ] **Step 4: Run** `swift test --package-path Packages/MacFanOverrideKit` → all pass.
- [ ] **Step 5: Build the app** `xcodebuild build -project MacFanOverride.xcodeproj -scheme MacFanOverride -destination 'platform=macOS,arch=arm64' -quiet` → succeeds.
- [ ] **Step 6: Commit** `"Adaptive uses the multi-signal controller"`.

### Task 5: UI, rename and README

**Files:**
- Modify: `Sources/MacFanOverride/Features/Settings/SettingsWindow.swift`, `Features/Dashboard/Dashboard.swift`, `MenuBar/StatusPopover.swift`, every file with `"Adaptive AI"` (`grep -rn "Adaptive AI" Sources Packages/MacFanOverrideKit/Sources`)
- Modify: `Packages/MacFanOverrideKit/Sources/CoolingCore/AdaptiveController.swift` (stage text), the three `Localizable.xcstrings`
- Modify: `README.md`
- Test: `Packages/MacFanOverrideKit/Tests/CoolingCoreTests/AdaptiveControllerTests.swift`

**Interfaces:**
- Produces: `AdaptiveStage.text(target: Int, celsius: Int) -> String` with exact copy: `"Holding \(target)°"`, `"Load jump: spinning up early"`, `"Game: cooling hard"`, `"Pushing harder to reach \(target)°"`, `"Critical \(celsius)°: maximum"`, `"Low battery: fans capped"`.

- [ ] **Step 1: Write the failing test** `stageTextIsLocalized`: each stage's text is non-empty and the Russian catalog has a translation (the existing `LocalizationTests` covers catalogs once the keys exist).
- [ ] **Step 2: Run** `swift test --package-path Packages/MacFanOverrideKit` → fails.
- [ ] **Step 3: Implement**
  - Settings → Adaptive: rows Target temperature (slider 60–76, "\(n)°"), Forecast (toggle) + existing Look-ahead slider shown only when on, Forecast accuracy (read-only: `"±\(n)° over the last 30 min"` or `"Learning…"`), Low battery threshold (slider 15–40, "\(n) %"), Low Power Mode on low battery (toggle). Keep Tune scenarios… and Learn rows.
  - Popover and Dashboard: show `adaptiveStage.text` under the scenario label while Adaptive is in control.
  - Forecast widget: accuracy line as in Settings.
  - Rename "Adaptive AI" → "Adaptive" (preset name, settings anchor, section label `"Adaptive · " + L("on-device")`, strings); preset ID stays `adaptive`.
  - README: replace the Adaptive bullet with a "How Adaptive works" section: target (default 70 °C, settings), signals it watches, the three stages, 80 °C means maximum, adapter vs battery, low battery and Low Power Mode, games under Auto. Update the dashboard screenshot alt text.
- [ ] **Step 4: Run** `swift test --package-path Packages/MacFanOverrideKit` and the `xcodebuild build` command from Task 4 → pass; `grep -rn "Adaptive AI" Sources Packages/MacFanOverrideKit/Sources README.md` → no hits.
- [ ] **Step 5: Commit** `"Adaptive settings, stage line, rename and README"`.

### Task 6: Low Power Mode through the helper

**Files:**
- Modify: `Packages/MacFanOverrideKit/Sources/CoolingContract/CoolingXPC.swift` (`CoolingRequest.lowPower: Bool?`)
- Modify: `Packages/MacFanOverrideKit/Sources/CoolingCore/CoolingCoordinator.swift`, `Sources/MacFanOverride/Adapters/CoolingClient.swift`, `Packages/MacFanOverrideKit/Sources/CoolingApp/AppModel+Automation.swift`
- Modify: `Sources/MacFanOverrideHelper/CoolingEngine.swift`, `CoolingHardware.swift`, `CoolingDaemon.swift`
- Test: `Packages/MacFanOverrideKit/Tests/CoolingContractTests/WireFormatTests.swift`, `Tests/CoolingEngineChecks.swift`, `Packages/MacFanOverrideKit/Tests/CoolingAppTests/` (ScriptedChannel in `Fakes.swift`)

**Interfaces:**
- Consumes: `AppModel.wantsLowPower` (Task 4).
- Produces:
  - `CoolingRequest(version:targets:lease:lowPower:)`, `lowPower` optional, default nil.
  - `CoolingChannel.apply(_ targets: [Int?], lease: String?, lowPower: Bool) async throws -> CoolingReply`.
  - `CoolingCoordinator.lowPower: Bool` (set by `AppModel.tick` from `wantsLowPower`); `tick` re-applies when it differs from what the session last sent.
  - Helper: `protocol LowPowerSwitch { var isOn: Bool { get }; func set(_ on: Bool) -> Bool }`, live version runs `/usr/bin/pmset -b lowpowermode 1|0` and reads `ProcessInfo.processInfo.isLowPowerModeEnabled`.
  - Helper journal: `loadLowPowerOwned() -> Bool`, `saveLowPowerOwned(_ owned: Bool) throws` next to the claim records.

- [ ] **Step 1: Write the failing tests**
  - Wire: `requestWithoutLowPowerDecodes`: JSON without the key decodes with `lowPower == nil`; round trip with `true`.
  - Engine `lowPowerTurnsOnAndIsOwned`: apply with `lowPower: true`, switch off → switch on, owned saved true.
  - Engine `leaseExpiryRevertsOwnedLowPower`: then let the lease expire → switch off, owned false.
  - Engine `notOwnedIsNeverReverted`: switch already on by the user, apply `true` → not owned; release → still on.
  - Engine `manualOffIsNotFought`: owned and on, user turns it off, apply `true` again → stays off, owned false; apply `false` then `true` → turns on again.
  - Engine `startupCleansUpAfterCrash`: owned true on disk at start with no session → switch off, owned false.
  - Coordinator/app `lowPowerChangeReapplies`: `wantsLowPower` flips → ScriptedChannel sees an `apply` with the new value without a target change.
- [ ] **Step 2: Run** `swift test --package-path Packages/MacFanOverrideKit` and `xcodebuild test -project MacFanOverride.xcodeproj -scheme MacFanOverride -destination 'platform=macOS,arch=arm64'` → new tests fail.
- [ ] **Step 3: Implement.** Revert in the one place the engine ends a session (wherever `client`/`token` are cleared: release, abandon, fail, lease expiry, sleep). Keep the "user turned it off" suppression in helper memory: `// shortcut: suppression is forgotten on helper restart, upgrade to the journal if users report it`.
- [ ] **Step 4: Run** both commands from Step 2 → pass.
- [ ] **Step 5: Manual check on real hardware** (CONTRIBUTING requires it for helper changes): on battery below the threshold with the setting on, warm the CPU above target → `pmset -g | grep lowpowermode` shows 1; quit the app → shows 0. Note the result in the commit body.
- [ ] **Step 6: Commit** `"Helper turns Low Power Mode on for low battery and back off with the session"`.

### Task 7: Real-Mac verification

- [ ] **Step 1:** Install the build, choose Adaptive + Auto, run a sustained CPU load (`yes > /dev/null` × core count) for 5 min on the adapter: temperature settles near 70 °C or the stage shows Push/Critical; no fan hunting faster than every ~10 s.
- [ ] **Step 2:** Start a game: stage line shows "Game: cooling hard" within 10 s.
- [ ] **Step 3:** Idle 5 min: fans return to near minimum.
- [ ] **Step 4:** Record results in the Plandillo task and `CHANGELOG.md` ("Adaptive" entry), commit.
