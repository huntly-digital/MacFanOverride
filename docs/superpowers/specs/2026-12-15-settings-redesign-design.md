# Settings screen redesign

## Why
The owner finds the Settings screen ugly: one long flat list, anchor chips that look
detached, sliders with tick marks and values far from their labels, the per-app learning
list mixed into Adaptive, "Reset learning…" and the version footer floating, uneven spacing.

## Approaches
- **Tabs** (picked by the owner): a segmented control in the header replaces the
  chips; one section on screen at a time, built from small titled cards.
- One scroll with section cards and a sticky nav: less work, but the screen stays long.
- Two-column card grid: everything at once, but segmented rows get cramped at ~730 pt.

## Design
- Header: "Settings" title, then the existing `Segmented` control with
  Menu bar · Adaptive · General · Alerts. The last tab is remembered
  (`@AppStorage("settingsTab")`, UI state only, no `AppPreferences` change).
- Body: scrollable column, max width 640 pt, centred. Each group is a
  `SectionLabel` plus a card; 18 pt between groups, 6 pt label to card, rows 38 pt with
  separators, 14 pt row padding.
- Slider rows: label and value on one line, the slider full width below with min/max
  captions, no tick marks (no `step:`, the binding rounds to an integer).
- Footer pinned to the bottom of the screen, outside the scroll: version ·
  "Settings save instantly" · About….

Groups:
- **Menu bar**: Appearance (preview, Icon, Show), Temperature (sensor, trend arrow, tenths).
- **Adaptive**: Cooling (target 60–76 °C, Scenarios), Forecast (toggle, Look-ahead 1–5 min
  only when on, accuracy), Battery (threshold 15–40 %, Low Power Mode), Apps: its own
  card, "Reset learning…" in the group header on the right, a "Nothing leaves this Mac"
  caption under the card; the learn toggle and up to 6 app rows inside.
- **General**: Language and units, Appearance (theme, accent, tenths in the sensor
  table), System (launch at login, Dock).
- **Alerts**: Temperature (warn above 70–100°), Notifications (auto-switch, fan failure,
  the blocked-notifications notice).

## Constraints
Every setting, binding, `L()` string and accessibility label stays; new group titles
get Russian translations in the app catalog. No changes to Dashboard, popover or
menu-bar code. DEBUG `saveSnapshots` also captures each Settings tab.

## Left to the builder
Exact paddings and colours within the existing `Tone` tokens.
