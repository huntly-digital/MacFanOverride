# Adaptive mode: multi-signal cooling

Date: 2026-12-15 · Status: draft for approval

## Why

Adaptive is meant to be the mode you never think about: it keeps the MacBook cool enough to use on the lap
without a stand. Today it does not. In Auto with no heavy app it picks the *Efficient* scenario, whose
target is 75 °C and whose speed ceiling is about 60 % of the fan range, so the fans barely move until ~72 °C
and never go fast (`Scenario.fromPriority`, `FanRule.adaptive` in `Presets.swift`). It reacts to one signal,
temperature, so it is always late. The "AI" in the name promises more than it does.

## Goals

- Hold the user's **target temperature, default 70 °C**, set in Adaptive settings.
- **80 °C is critical**: go to maximum speed until the heat is shed, then step down gently.
- Decide from **several signals**, not temperature alone: temperature vs target, forecast, power draw
  (watts rise before temperature does), game in front, power source and battery level.
- **On the adapter** cool harder (higher speed ceiling). **On battery** stay a bit gentler; **at low charge**
  (default ≤ 25 %) cap the fans and optionally cool at the source with macOS Low Power Mode.
- **Games** (game in front, or game full-screen, the same condition macOS uses for Game Mode) get an
  earlier and stronger response automatically, without manual Turbo.
- The **forecast must earn its weight**: its accuracy is measured and shown, and an inaccurate forecast
  counts for less.
- Rename **"Adaptive AI" → "Adaptive"** everywhere; the README explains plainly what it does and why.

## Non-goals

- A self-learning thermal model (option C). Can be layered on later.
- Changing the helper's safety limits (above 85 °C manual control may only speed fans up, above 100 °C only to
  maximum: `CoolingIssue.thermalLimit`). Adaptive works inside them.
- Fixed, Curve and Points modes, Turbo, preset triggers: unchanged.
- Menu bar popover auto-close and the app/helper CPU-usage audit: separate tasks, done after this one.

## Anti-goals (failure even if it "works")

- Fans hunting up and down every few seconds (noise pumping).
- Fans high at idle with the Mac cool.
- Reacting slower than today in any situation.
- Noticeably shorter battery life on battery.

## Approaches considered

- **A. Retune today's numbers** (target 70 from settings, max at 80, higher ceiling on adapter). Smallest, but
  still temperature-only and still late. Rejected: it is what the user is unhappy with.
- **B. New multi-signal controller on top of today's rules (chosen).** Each 2-second tick combines temperature,
  forecast weighted by its measured accuracy, power draw, game state and power source, with escalation stages.
  Predictable, testable as a pure function, reuses scenarios, sensors and the helper as they are.
- **C. Self-learning model** that measures how this Mac heats per watt and cools per RPM. Most "AI", much more
  work, harder to test, odd behaviour while it learns. Deferred.

The user picked **B**.

## How it behaves

Every control tick (2 s) Adaptive computes a fan target from these inputs.

### Inputs

| Signal | Source today | New |
|---|---|---|
| CPU temperature (`cpu.average`) | sensors | — |
| Trend °C/min over last 60 s | `AppModel+Alerts` | — |
| System watts | `PowerReading`, polled only while the main window is open (`AppDelegate.poll`) | read every tick while Adaptive is in control (cheap SMC read); GPU watts stay window-only; short history to detect jumps |
| Game in front / full-screen | `Activity.gameInFront`, `fullScreen` | used by the controller, not only by Auto |
| On battery | `Activity.onBattery` | — |
| Battery percent | — | read with IOPS (`kIOPSCurrentCapacityKey`) in `ActivityProbe` |

### Effective target

`target = settings target (default 70) + scenario offset`

- Scenarios stop carrying their own absolute target; they shift the base:
  Gaming −9, Build −3, Efficient 0, Quiet +6 (so Quiet still stays under the critical 80).
  Custom scenarios map their priority slider to an offset the same way (priority 50 → 0, 100 → −14, 0 → +14,
  so at the default 70: 100 → 56, 0 → 84 capped to 76).
  *Builder's call:* exact mapping, as long as built-ins land on the values above.
- A scenario the user fine-tuned by hand (`manual == true`) keeps its absolute target.
- The effective target is **capped at 76 °C** (whatever the setting, offset or fine-tuned value), so it always
  stays clear of the critical 80. *(Designer's call.)*
- Scenario ceiling and response (`gain`) keep working as today. **On the adapter the Hold ceiling is raised by
  20 % of the fan range** (capped at maximum); on battery it is the scenario's own. This is what fixes the
  "Efficient never gets past ~60 %" complaint without waiting for Push. *(Designer's call.)*

### Scope: which presets

The new controller drives **only the built-in Adaptive preset** (`id == "adaptive"`), which is the one Auto and
the scenarios already feed in `liveTargets`. Custom presets that use the adaptive rule keep their own
`AdaptiveGoal` and today's behaviour; their stored data and the editor's goal picker are untouched, so saved
presets decode exactly as before. *(Designer's call.)*

### Stages

1. **Hold.** Today's adaptive formula, with `setpoint = effective target`, plus the forecast term
   `trend × look-ahead × forecastWeight` (see Forecast) and a **load term**: when system watts rise sharply
   (default: +30 % or more over ~10 s, above an idle floor, and at least 8 W) the fan floor jumps up at once,
   proportional to the jump and scaled by closeness to target (none at or below target − 10 °C, full at the
   target), before temperature follows. A new jump never lowers a fading floor. The floor decays over ~30 s once
   watts settle.
2. **Push.** If temperature stays more than 3 °C above target for 60 s while the fans sit at the scenario
   ceiling, the ceiling lifts to the fans' maximum (on the adapter) or to 85 % of range (on battery).
3. **Critical.** At **≥ 80 °C**, maximum speed immediately, regardless of ceiling, scenario or battery.
   Hold maximum until temperature is back to **effective target + 2 °C** (at most 78 °C, so release is always
   below re-entry), then hand back to Hold with the existing slow
   spin-down (`slowSpinDown`, −100 RPM per tick).

Hysteresis and ramp smoothing (`PresetOptions.shaped`) stay as they are for Hold and Push; Critical bypasses
the up-ramp limit.

### Games

"Game in front (or full-screen)" is its own controller input. While it is true **and the scenario came from
Auto**, the controller applies the game boost: response *fast*, up-ramp *quick* (a per-tick override of the
preset's stored ramp), load-term threshold halved so spikes are caught sooner; the Gaming scenario's −9 °C
offset applies as usual. A scenario the user picked by hand, or one Auto learned for this app, wins and gets no
boost, consistent with "a manual choice wins" elsewhere in the app. *(Designer's call.)* Steam merely running in the background no longer counts as a game by itself; Steam in front
still does. *Builder's call:* whether to keep Steam as a scenario trigger at all, as long as a background
Steam does not force Gaming.

### Power source and battery

- **Adapter:** Push may reach full speed.
- **Battery, charge above threshold:** Push stops at 85 % of range.
- **Battery, charge at or below threshold (default 25 %, setting 15–40 %):** Hold and Push are capped at 60 %
  of range. Critical still goes to maximum (fans cost a watt or two; throttling at 80 °C+ costs more and is the
  thing the user wants avoided).
- **Low Power Mode on low battery** (setting, **off by default**): while on battery at or below the threshold
  and above target, the helper turns on macOS Low Power Mode (`pmset -b lowpowermode 1`); it turns it off
  again only if it was the one that turned it on, when the Mac is charging or above the threshold.
  This needs one new helper command in `CoolingXPC`, restricted to that single setting. *(Designer's calls:)*
  - The helper records "we turned it on" on disk, so a helper restart still knows.
  - It is **tied to the control lease**: when the lease ends (app quits or crashes, lease expires, the user
    leaves Adaptive, control goes back to macOS) the helper turns Low Power Mode off if it was the one that
    turned it on.
  - If the user turns Low Power Mode off by hand while ours is on, the helper clears its flag and does not turn
    it on again until the next time the Mac has been charging. Never fight the user.

### Forecast

- Every tick, store the forecast made for *look-ahead* minutes ahead. When that moment arrives, compare it
  with the real temperature. Keep the mean absolute error over the last ~30 minutes of comparisons.
- `forecastWeight` = 1 when the error is ≤ 2 °C, 0 when ≥ 8 °C, linear in between; 0.5 until there are
  enough comparisons (≥ 20).
- The Forecast widget shows the accuracy ("±3° over the last 30 min"), so the user can see whether it helps.
- Forecast data lives in memory only.

### Explaining itself

The popover and Dashboard already show Auto's reason (`autoReason`). Add the controller's stage in one short
line, for example "Holding 70°", "Load jump: spinning up early", "Game: cooling hard",
"Critical 81°: maximum", "Low battery: capped". Localised like the rest.

## Settings (Settings → Adaptive)

- Target temperature: 60–78 °C, default 70.
- Forecast: on/off (default on), look-ahead 1–5 min (exists), accuracy shown read-only.
- Low battery threshold: 15–40 %, default 25.
- Low Power Mode on low battery: off by default.
- Existing rows stay: Tune scenarios…, Learn from my overrides.

The critical temperature (80 °C) is fixed, not a setting.

## Rename and docs

- "Adaptive AI" → "Adaptive" in UI strings, the built-in preset name, settings anchor, localisations,
  README text and screenshot alt text (19 occurrences in code today). Preset ID `adaptive` stays, so saved
  choices survive.
- README: a short "How Adaptive works" section in plain words: target, what it watches, the three stages,
  battery behaviour, games, and that 80 °C means maximum.
- The built-in Adaptive preset stops using `AdaptiveGoal` (it always passed `.balanced`); the target setting
  replaces it there. `AdaptiveGoal` stays for custom presets. No data migration.
- Built-in scenarios lose their absolute target in favour of the offsets above; a built-in the user
  fine-tuned keeps its values, clamped to the 76 °C cap.

## Constraints

- macOS 15+, existing package layout (`CoolingCore` pure logic, `CoolingApp` model, app adapters, helper).
- The controller math lives in `CoolingCore` as a pure function so it is unit-tested without hardware.
- No new dependencies. The only extra reading is system watts each tick while Adaptive controls the fans;
  battery percent is read alongside the existing power-source check.

## Testing

- Unit tests in `CoolingCoreTests` for each stage: hold at target, load jump raises floor before temperature,
  push after 60 s at ceiling, critical at 80 and release at target + 2, battery caps, game offsets,
  forecast weight from error.
- Model tests in `CoolingAppTests` for battery percent and game state flowing into the controller.
- Manual check on the real Mac: a sustained CPU load and a game, watching temperature stay near target.

## Left to the builder

Exact constants marked "default" above, the load-jump detector details, the custom-scenario offset mapping,
naming of new types, and how the stage line is laid out in the UI.
