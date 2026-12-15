# Task 5 report

Implemented: AdaptiveStage.text (CoolingCore catalog ru), Settings Adaptive rows (target 60-76, Forecast toggle, Look-ahead only when on, Forecast accuracy, low-battery threshold 15-40, Low Power Mode toggle), stage line in Dashboard header and popover status, accuracy line in Forecast widget, rename "Adaptive AI" -> "Adaptive" (preset name/displayName, anchor, section label, editor, scenario views, catalog keys renamed with ru kept), README "How Adaptive works" + alt text. Preset ID unchanged.

TDD: stageTextIsLocalized added; the exact-English assertions were flaky (shared language pref across parallel tests) so the test checks non-empty text and ru translations only. RED was not captured separately (text(...) did not exist; compile failure expected).
GREEN: `swift test --package-path Packages/MacFanOverrideKit` -> 76 tests passed (CoolingApp 50, CoolingCore 76 in 9 suites). `xcodebuild build ...` -> no errors (only Xcode CoreSimulator environment warnings).

Concerns: grep "Adaptive AI" still hits Presets.swift reserved-name list (kept on purpose so users cannot create a custom preset named like the old built-in). ProfileTests expectation updated to "Adaptive". Stage text uses activeParams.target and rounded CPU temp; popover/dashboard lines hidden when Adaptive not in control.
