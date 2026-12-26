# How Adaptive works

Adaptive holds a target temperature, 70 °C by default. Change it in **Settings → Adaptive** (60–76 °C). It decides again every 2 seconds.

## What it looks at

- CPU core average and its slope over the last minute
- System power draw
- Whether a game is running, adapter or battery, and the battery level
- A temperature forecast 1–5 minutes ahead (3 by default). It counts only as much as it has been right over the last 30 minutes, and you can turn it off.

## What it does

| Stage | When | Fans |
|---|---|---|
| **Holding** | Normally | Follow the target up to the scenario's ceiling. On the adapter the ceiling is 20 % of the range higher. |
| **Load jump** | Power rises by at least 30 % and 8 W within 10 s (15 % in a game) | Spin up at once, to at most 60 % of the range, and ease off over 30 s |
| **Game** | A game is in front and the scenario is *Auto* | Respond faster |
| **Pushing harder** | More than 3 °C over the target for a minute with the fans at the ceiling | Full speed on the adapter, 85 % of the range on battery, until the target is reached |
| **Critical** | 80 °C | Full speed whatever the scenario says, until the Mac is within 2 °C of the target (78 °C at most) |
| **Low battery** | On battery at or below the threshold (25 % by default) | At most 60 % of the range, except in Critical |

With **Low Power Mode on low battery** turned on (off by default), Adaptive also turns on Low Power Mode while the Mac is above the target on a low battery. It turns it off again on the adapter or when the battery recovers. If you turn Low Power Mode off yourself, it stays off until the Mac has been on the adapter.

## Scenarios

A scenario shifts the target and sets the ceiling. The target never goes above 76 °C.

| Scenario | Target | At the default 70 °C |
|---|---|---|
| Gaming | 9 °C lower | 61 °C |
| Build | 3 °C lower | 67 °C |
| Efficient | unchanged | 70 °C |
| Quiet | 6 °C higher | 76 °C |
| Your own | up to 14 °C either way, by the slider | |

**Auto** picks a scenario in this order:

1. The scenario you last chose by hand while this app was in front. You can turn this learning off or reset it.
2. A scenario whose condition matches, such as *Build* while Xcode is open.
3. What is going on: a game, a developer app, a call or the night, or none of these.

**Find the sweet spot** steps the fans through six speeds in about 2 minutes, measures the temperature at each and picks the quietest speed that still cools well. Run it under your usual load. It stops at 92 °C.
