# Core Package Implementation Plan (spec steps 0–3)

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move the app's core (models, decisions, coordinator, XPC contract) into a local SwiftPM package with its own string catalog, so it is Foundation-only and tested by `swift test`.

**Architecture:** `Packages/MacFanOverrideKit` gets two library targets. `CoolingContract` is the app ↔ helper XPC contract. `CoolingCore` holds models, decisions, `CoolingCoordinator`, `L()` and a `Localizable.xcstrings`. The xcodeproj keeps the app, helper and Xcode test target and links the package products. Platform code (IOKit/C readers, NSImage, NSWorkspace/CoreAudio/IOPS probes, SMAppService) stays in the app as extensions ("adapters").

**Tech Stack:** Swift 6 (toolchain 6.4, Xcode 27.2), SwiftPM tools 6.2, Swift Testing, String Catalogs, SwiftLint.

**Spec:** `docs/superpowers/specs/2026-12-11-architecture-design.md`

**Scope:** This plan covers spec migration steps 0–3. Steps 4–7 (`CoolingApp`/`AppModel`, ports, the `Monitor` breakup, `StatusMenu` observing the model) get their own plan once this lands, because their interfaces depend on what this plan makes public.

**Deviations from the spec, kept small on purpose:**
- **The spec's `HelperRegistration` port is realised as `HelperStatus` plus the closures `CoolingCoordinator.init` already takes** (`register`, `refreshRegistration`, `openSettings`). That is the same boundary without a new protocol.
- **The coordinator's enum state is deferred to the next plan.**
- **`AppTheme` stays in the core.** It is a plain enum; only its colours (`DesignKit.swift`) are UI.

## Global Constraints

- macOS 15+ (`MACOSX_DEPLOYMENT_TARGET = 15.0`), Swift 6 language mode, Swift Testing.
- No new external dependencies.
- No user-visible behaviour change, and no change to the XPC wire format.
- Core targets import only Foundation, Security, Synchronization and Observation. Never AppKit, SwiftUI, IOKit, CoreAudio or ServiceManagement.
- Work happens on `main`; each task is one commit; app build, helper build, Xcode tests and `swift test` are green after every task.
- Inside the Claude sandbox `swift test`/`xcodebuild` need to run outside it (SwiftPM's build service cannot write `.build` otherwise).

## Review Focus

1. **Russian UI shows English after the split** (a core key left only in the app catalog, or the reverse). Expect every literal core string translated. → Task 5, `coreCatalogCoversEveryLiteral`.
2. **Switching language in Settings at runtime** must change core strings on the next call, with no restart. → Task 3, `coreStringsFollowLanguagePreference`.
3. **Interpolated strings** ("Fan \(n)", "CPU Efficiency Core \(number)") translate in Russian and keep their value in English, where SwiftPM generates no `en.lproj`. → Task 1, `interpolationTranslatesAndFallsBack`.
4. **An installed older helper talking to the new app.** The JSON of `CoolingRequest`/`CoolingReply` must stay byte-identical. → Task 2, `wireFormatIsUnchanged`.
5. **Helper registration states** (`requiresApproval`, `notFound`, unknown future cases) must keep the same buttons ("Allow in macOS…", "Connect helper…"). → Task 4, `HelperStatusMappingChecks`.

---

### Task 0: Baseline

**Files:** none (owner action + verification).

- [ ] **Step 1: Owner finishes and commits the in-progress localization work.** 26 modified files plus the untracked `Sources/MacFanOverride/Resources/Localizable.xcstrings`. The executor does not commit it on the owner's behalf; ask and wait.
- [ ] **Step 2: Record the baseline.**
  Run: `xcodebuild test -project MacFanOverride.xcodeproj -scheme MacFanOverride -destination 'platform=macOS,arch=arm64'` and `xcodebuild build -project MacFanOverride.xcodeproj -scheme MacFanOverrideHelper -destination 'platform=macOS,arch=arm64'`
  Expected: `** TEST SUCCEEDED **`, `** BUILD SUCCEEDED **`. Note the test count; it must not drop across tasks except for tests that move into the package.

---

### Task 1: Package skeleton, localized-string lookup, lint guard

**Files:**
- Create: `Packages/MacFanOverrideKit/Package.swift`
- Create: `Packages/MacFanOverrideKit/Sources/CoolingCore/Localization.swift`
- Create: `Packages/MacFanOverrideKit/Sources/CoolingCore/Resources/Localizable.xcstrings` (seed: `"Quiet"` → ru `"Тихо"`, `"Fan %lld"` → ru `"Вентилятор %lld"`; Task 5 replaces it)
- Create: `Packages/MacFanOverrideKit/Sources/CoolingContract/` (empty placeholder file `Contract.swift` with a comment, filled in Task 2)
- Create: `Packages/MacFanOverrideKit/Tests/CoolingCoreTests/LocalizationTests.swift`
- Modify: `.swiftlint.yml` (include `Packages`, add custom rule)
- Modify: `CONTRIBUTING.md` "Running the tests" (add the `swift test` command)

**Interfaces:**
- Produces: `public func localizedString(_ text: LocalizedStringResource, bundle: Bundle, russian: Bool) -> String` and internal `let coreBundle: Bundle` in `CoolingCore`.
- Produces: library products `CoolingCore` (depends on `CoolingContract`) and `CoolingContract`.

`Package.swift`: tools 6.2, `name: "MacFanOverrideKit"`, `defaultLocalization: "en"`, `platforms: [.macOS(.v15)]`. Target `CoolingCore` has `resources: [.process("Resources")]` and depends on `CoolingContract`. Test targets are `CoolingCoreTests` and `CoolingContractTests` (the latter gets its first test in Task 2).

- [ ] **Step 1: Write the failing test**

```swift
import Foundation
import Testing
@testable import CoolingCore

@Test func russianComesFromThePackageCatalog() {
    #expect(localizedString("Quiet", bundle: coreBundle, russian: true) == "Тихо")
    #expect(localizedString("Quiet", bundle: coreBundle, russian: false) == "Quiet")
}

@Test func interpolationTranslatesAndFallsBack() {
    let n = 3
    #expect(localizedString("Fan \(n)", bundle: coreBundle, russian: true) == "Вентилятор 3")
    #expect(localizedString("Fan \(n)", bundle: coreBundle, russian: false) == "Fan 3")
}
```
`coreBundle` is `let coreBundle = Bundle.module`, internal in `Localization.swift`. In the test target `.module` would be the test bundle. The seed translations match today's app catalog, so the tests stay green after Task 5.

- [ ] **Step 2: Run it and confirm it fails**
  Run: `swift test --package-path Packages/MacFanOverrideKit`
  Expected: FAIL. Compile error: `localizedString` not found.

- [ ] **Step 3: Implement `localizedString` in `Localization.swift`**
  Keep today's fast path from `AppPreferences.swift:356-361`: build a `LocalizedStringResource(text.defaultValue, table: text.table, bundle: .atURL(lproj))`, never override `locale`. The comment there explains why (about 40× faster). The lproj URL is `bundle.url(forResource: russian ? "ru" : "en", withExtension: "lproj")`. If it is missing, fall back to `bundle.bundleURL.appending(path: "en.lproj")`. A non-existent `.lproj` yields the English default value with interpolation applied; this was verified in a spike, and SwiftPM emits no `en.lproj` for the source language. Cache the resolved URL per (bundle path, language), because `L()` runs dozens of times per poll.

- [ ] **Step 4: Run tests and confirm they pass**
  Run: `swift test --package-path Packages/MacFanOverrideKit`
  Expected: PASS, 2 tests.

- [ ] **Step 5: Lint guard.** In `.swiftlint.yml`, add `Packages` to `included`, plus:

```yaml
custom_rules:
  core_platform_import:
    included: "Packages/MacFanOverrideKit/Sources/.*\\.swift"
    regex: "^import (AppKit|SwiftUI|IOKit|CoreAudio|ServiceManagement)"
    message: "Core stays Foundation-only: put platform code in an app adapter."
    severity: error
```
  Run: `swiftlint lint --strict Packages` → no violations. Add a temporary `import AppKit` to `Localization.swift` and confirm the error appears, then remove it.

- [ ] **Step 6: Commit**

```bash
git add Packages .swiftlint.yml CONTRIBUTING.md
git commit -m "Add MacFanOverrideKit package with core string lookup"
```

---

### Task 2: XPC contract moves into `CoolingContract`; project links the package

**Files:**
- Move: `Sources/MacFanOverrideXPC/CoolingXPC.swift` → `Packages/MacFanOverrideKit/Sources/CoolingContract/CoolingXPC.swift` (delete the placeholder)
- Move: `Sources/MacFanOverrideXPC/CoolingClient.swift` → `Sources/MacFanOverride/Adapters/CoolingClient.swift` (app target; it uses SMAppService)
- Create: `Sources/MacFanOverrideCore/CoolingIssue+Text.swift` (temporary home for `explanation`, still in the app target; moves into the package in Task 4)
- Create: `Packages/MacFanOverrideKit/Tests/CoolingContractTests/WireFormatTests.swift`
- Modify: `MacFanOverride.xcodeproj/project.pbxproj`
- Modify: helper and app files that use contract types: add `import CoolingContract`

**Interfaces:**
- Consumes: package from Task 1.
- Produces: module `CoolingContract` with `public` `CoolingXPC` (the @objc protocol), `CoolingFan`, `CoolingReply`, `CoolingRequest`, `CoolingIssue`, `CoolingFailure`, `coolingService` and the code-signing helpers, each with `public` members and public memberwise inits where the app or helper constructs them.
- Produces: `CoolingIssue.explanation: LocalizedStringResource` (app target for now).
- The module is named `CoolingContract`, not `CoolingXPC`. A module named like its own protocol makes `CoolingXPC.CoolingFan` ambiguous.

- [ ] **Step 1: Capture the current wire format.** Before moving anything, temporarily add a test to the Xcode test target. It encodes one `CoolingRequest` and one `CoolingReply` with every optional field set, using `JSONEncoder` with `.sortedKeys`, and prints them. Copy the two strings; delete the temporary test.
- [ ] **Step 2: Write the failing test** `wireFormatIsUnchanged` in `WireFormatTests.swift`. It encodes the same two values with `.sortedKeys` and asserts each equals the captured literal. Add `failureTextForControlIssueIsItsRawValue`: `#expect(CoolingFailure.control(.thermalLimit).errorDescription == "thermalLimit")`.
- [ ] **Step 3: Run and confirm it fails.** `swift test --package-path Packages/MacFanOverrideKit` → FAIL: `CoolingRequest` not found.
- [ ] **Step 4: Move `CoolingXPC.swift`, add `public`.** Remove `CoolingIssue.explanation` from it and put that switch, unchanged, in `CoolingIssue+Text.swift` as an extension. `CoolingFailure.errorDescription` for `.control(issue)` returns `issue.rawValue`. Its own comment says the app shows `CoolingReply.issue` (resolved through `explanation`), not this text; only helper logs see it.
- [ ] **Step 5: Wire the xcodeproj.** It is hand-maintained with fixed IDs; follow the existing ID style.
  - Add an `XCLocalSwiftPackageReference` (`relativePath = Packages/MacFanOverrideKit`) and list it in `PBXProject.packageReferences`.
  - Add one `XCSwiftPackageProductDependency` per target per product. App: `CoolingCore` and `CoolingContract`. Helper: `CoolingContract`. `MacFanOverrideTests`: `CoolingContract`.
  - Add each to the target's `packageProductDependencies` and as a `PBXBuildFile` (`productRef`) in that target's Frameworks phase.
  - Remove `CoolingXPC.swift` from all three Sources phases and the file group. Re-point `CoolingClient.swift` to its new path.
- [ ] **Step 6: Verify.** `swift test --package-path Packages/MacFanOverrideKit` → PASS. App and helper `xcodebuild build` → `** BUILD SUCCEEDED **`. `xcodebuild test -scheme MacFanOverride` → `** TEST SUCCEEDED **`, same count as the baseline.
- [ ] **Step 7: Commit** `git commit -m "Move XPC contract into CoolingContract package target"`

---

### Task 3: Value types move into `CoolingCore`

**Files:**
- Move to `Packages/MacFanOverrideKit/Sources/CoolingCore/`: `ProfileAutomation.swift`, `Presets.swift`, `FanReadings.swift`, `ThermalReadings.swift`, `Scenarios.swift`, `AppPreferences.swift` (from `Sources/MacFanOverrideCore/`)
- Move to `Packages/MacFanOverrideKit/Tests/CoolingCoreTests/`: `Tests/ProfileAutomationTests.swift`, `Tests/PresetLinkChecks.swift`
- Create: `Sources/MacFanOverride/Adapters/HardwareReaders.swift`. It holds `FanReadings.readHardware()` (FanReadings.swift:43), `ThermalReadings.readHardware()` (:97) and `InternalDriveReading.readHardware()` (:116) as app extensions; they call C through `TelemetryBridge.h`.
- Create: `Sources/MacFanOverride/Adapters/ActivityProbe.swift`. It holds `Activity.current(front:)`, `coversScreen(pid:)` and `microphoneInUse()` (Scenarios.swift:272-312), with the `IOKit.ps`/`CoreAudio`/`AppKit` imports.
- Create: `Sources/MacFanOverride/DesignSystem/StatusIcon+Image.swift`. It holds `StatusIcon.image`, `templateImage` and `colorImage` (AppPreferences.swift:15-40).
- Create: `Sources/MacFanOverride/Localization+App.swift`. It holds the app's `L()`.
- Modify: `CoolingCore/Localization.swift` to add the core `L()`.
- Modify: every app file using these types: add `import CoolingCore`.
- Modify: `project.pbxproj` to drop the moved files and tests from all Sources phases.

**Interfaces:**
- Consumes: `localizedString(_:bundle:russian:)` (Task 1).
- Produces (app relies on them): the moved types become `public`, along with the members and inits the app uses. That includes `AppPreferences.shared`, `AppLanguage`, `TemperatureUnit`, `StatusIcon`, `StatusLayout`, `AppTheme`, `CoolingPreset`, `PresetStore`, `FanSample`, `FanReadings`, `SensorReading`, `ThermalReadings`, `InternalDriveReading`, `Scenario`, `ProfileTriggers`, `FanWatchdog` and `fanLimits(_:)`. `Activity` gets `public` stored properties and `public init()`. Readings get public inits that take the raw values the readers produce.
- Produces: internal `func L(_ text: LocalizedStringResource) -> String` in CoolingCore = `localizedString(text, bundle: coreBundle, russian: AppPreferences.shared.usesRussian)`.
- Produces: app `func L(_ text: LocalizedStringResource) -> String` = `localizedString(text, bundle: .main, russian: AppPreferences.shared.usesRussian)`.
- `AppPreferences.stringsURL` and the two static lproj URLs are deleted. The language stays where it is today: read live from `AppPreferences.shared`, which is already the single lock-guarded value the spec calls for. Nothing new has to be synced on a language change.

- [ ] **Step 1: Move the two test files and add a new test.** `coreStringsFollowLanguagePreference` creates `AppPreferences(defaults:)` on a fresh suite (`UserDefaults(suiteName: "core-l10n-\(UUID())")!`) and assigns it to `AppPreferences.shared`. It sets `.language = .russian`, expects `AdaptiveGoal.quiet.displayName == "Тихо"`, then sets `.english` and expects `"Quiet"`. Restore the previous `shared` at the end. Mark the suite `.serialized`.
- [ ] **Step 2: Run and confirm failure.** `swift test --package-path Packages/MacFanOverrideKit` → FAIL: `AppPreferences`/`AdaptiveGoal` not found.
- [ ] **Step 3: Move the files and split out the platform parts** listed under Files. Add `public` where the compiler asks: first for the package build, then for the app build. Don't make anything public that only the package uses.
- [ ] **Step 4: Package tests.** `swift test --package-path Packages/MacFanOverrideKit` → PASS, including the moved `ProfileAutomationTests`/`PresetLinkChecks` and the new test. The seed catalog has `"Quiet"`; the full catalog comes in Task 5.
- [ ] **Step 5: Lint.** `swiftlint lint --strict` → no `core_platform_import` violations.
- [ ] **Step 6: App + helper build, Xcode tests.** Same commands as Task 2 Step 6 → all succeed. The Xcode test count drops by exactly the moved tests.
- [ ] **Step 7: Commit** `git commit -m "Move core value types into CoolingCore; platform reads become app adapters"`

---

### Task 4: `CoolingCoordinator` moves into `CoolingCore` behind `HelperStatus`

**Files:**
- Move: `Sources/MacFanOverrideCore/CoolingCoordinator.swift` → `Packages/MacFanOverrideKit/Sources/CoolingCore/CoolingCoordinator.swift`
- Move: `Sources/MacFanOverrideCore/CoolingIssue+Text.swift` → `Packages/MacFanOverrideKit/Sources/CoolingCore/CoolingIssue+Text.swift`
- Move: `Tests/CoordinatorChecks.swift` → `Packages/MacFanOverrideKit/Tests/CoolingCoreTests/CoordinatorChecks.swift`
- Create: `Packages/MacFanOverrideKit/Sources/CoolingCore/HelperStatus.swift`
- Create: `Sources/MacFanOverride/Adapters/CoolingCoordinator+Live.swift`. It holds today's `convenience init()` (CoolingCoordinator.swift:66-83) and `extension CoolingClient: CoolingChannel {}`.
- Create: `Sources/MacFanOverride/Adapters/HelperStatus+SMAppService.swift`
- Create: `Tests/HelperStatusMappingChecks.swift` (Xcode test target; it compiles `HelperStatus+SMAppService.swift` and links `CoolingCore`)
- Delete: the now-empty `Sources/MacFanOverrideCore/` and `Sources/MacFanOverrideXPC/` groups
- Modify: `project.pbxproj`: drop the moved files, add the new app/test files, and give `MacFanOverrideTests` the `CoolingCore` product.

**Interfaces:**
- Produces: `public enum HelperStatus: Equatable, Sendable { case notRegistered, enabled, requiresApproval, notFound }`
- Produces: `public init(channel: CoolingChannel, controlAvailable: Bool, serviceStatus: @escaping () -> HelperStatus, register: @escaping () throws -> Void, expectedHelperBuild: String? = nil, refreshRegistration: @escaping () async throws -> Void = {}, openSettings: @escaping () -> Void = {}, now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime })`. The live convenience init passes `CoolingClient.refreshRegistration` and `SMAppService.openSystemSettingsLoginItems` explicitly.
- Produces: `public protocol CoolingChannel: AnyObject, Sendable` (unchanged requirements), and `public` on everything `Monitor` calls: `action(for:)`, `actionTitle(for:)`, `statusText(for:)`, `statusText`, `setupTitle`, `needsSetup`, `activeProfileID`, `startingProfileID`, `onChange`, `onActivationFailure`, and the apply/release/setup entry points.
- Produces (app): `extension HelperStatus { init(_ status: SMAppService.Status) }`. The mapping is `.enabled→.enabled`, `.requiresApproval→.requiresApproval`, `.notRegistered→.notRegistered`, `.notFound→.notFound`, `@unknown default→.notFound`.
- The spec's enum *state* for the coordinator is deferred to the Steps 4–7 plan, where `AppModel` is its first consumer (YAGNI until then).

- [ ] **Step 1: Write the failing tests.** Move `CoordinatorChecks.swift` and replace `SMAppService.Status` with `HelperStatus` (`var service = HelperStatus.enabled`, `.requiresApproval`); drop `import ServiceManagement`. Add `HelperStatusMappingChecks`: `#expect(HelperStatus(.requiresApproval) == .requiresApproval)`, `#expect(HelperStatus(.notFound) == .notFound)`, `#expect(HelperStatus(.notRegistered) == .notRegistered)`, `#expect(HelperStatus(.enabled) == .enabled)`.
- [ ] **Step 2: Run and confirm failure.** `swift test --package-path Packages/MacFanOverrideKit` → FAIL: `HelperStatus`/`CoolingCoordinator` not found.
- [ ] **Step 3: Move the coordinator.** Swap `SMAppService.Status` for `HelperStatus`. The switch at CoolingCoordinator.swift:263 keeps `case .notRegistered, .notFound:`. Remove `import AppKit`/`ServiceManagement`. Move the live init and the `CoolingClient` conformance into the app adapter file, wrapping the cached status closure with `HelperStatus(service.status)`.
- [ ] **Step 4: Verify.** `swift test` → PASS: all `CoordinatorChecks`, including `checkHelperUpdate`, the one that flips to `requiresApproval`. `swiftlint lint --strict` → clean. App + helper builds and `xcodebuild test` → succeed, with `HelperStatusMappingChecks` passing.
- [ ] **Step 5: Commit** `git commit -m "Move CoolingCoordinator into CoolingCore behind HelperStatus"`

---

### Task 5: Split the string catalog

**Files:**
- Modify: `Packages/MacFanOverrideKit/Sources/CoolingCore/Resources/Localizable.xcstrings` (full core catalog)
- Modify: `Sources/MacFanOverride/Resources/Localizable.xcstrings` (UI keys only)
- Create: `Packages/MacFanOverrideKit/Tests/CoolingCoreTests/CatalogCoverageTests.swift`
- Modify: `docs/superpowers/specs/2026-12-11-architecture-design.md` (status: steps 0–3 done)

**Interfaces:**
- Consumes: core `L()` (Task 3), all core files in place (Task 4).

- [ ] **Step 1: Write the failing test** `coreCatalogCoversEveryLiteral`. It reads every `.swift` file under `#filePath`'s `../../Sources/CoolingCore` and collects the string literals passed to `L("…")`. It skips literals containing `\(`, whose keys are format strings, and also collects the literal `return "…"` lines inside `CoolingIssue+Text.swift`. It decodes the package `Localizable.xcstrings` JSON and asserts, for each literal, that `strings[key].localizations.ru.stringUnit.value` exists and is non-empty. On failure it prints the missing keys.
- [ ] **Step 2: Run and confirm failure.** `swift test` → FAIL listing the missing keys; the seed catalog only has "Quiet"/"Fan %lld".
- [ ] **Step 3: Copy, then prune.** Copy the whole app catalog over the package catalog. Build the app in Xcode once so both catalogs re-extract. In each catalog, delete entries whose `extractionState` became `"stale"`: those keys belong to the other target. If Xcode does not re-extract the package catalog (unverified behaviour), prune it to the keys the coverage test lists instead, and keep in the app catalog every key still used by app sources.
- [ ] **Step 4: Verify.** `swift test` → PASS. Run the app with Settings → Language = Russian and check the dashboard, menu-bar menu, scenario list, preset editor errors and a helper-state notice (for example "Allow in macOS…"). All must be Russian. Switch to English without restarting, and the same places must be English.
- [ ] **Step 5: Commit** `git commit -m "Split string catalog: core strings live in CoolingCore"`
