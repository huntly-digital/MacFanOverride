# Fan control on Macs we have not tested

Date: 2026-12-26 · Status: approach approved by the owner (opt-in check on the user's own Mac)

## Why

Fan writes are allowed only on `Mac15,7` with macOS 27. Everyone else gets monitoring. We own one Mac, so a list that
grows only by our own tests will stay short. The user's own Mac can prove what we cannot.

## What differs between Macs

Read on `Mac15,7`, or taken from public reports for the others. No code was copied from the projects that published them.

| | `Mac15,7` | Others |
|---|---|---|
| Fans (`FNum`) | 2 | 0 (Air), 1 (Mac mini, 13" MacBook Pro), 2 (14/16" MacBook Pro, Mac Studio); more is not supported |
| Limits | 1350–5349, 1458–5777 | per model, read from `F?Mn` and `F?Mx` |
| Mode key | `F0Md` | `F0Md`, or `F0md` on MacBook Pro M5 and Mac Studio M4 Max |
| `Ftst` unlock flag | present | absent on Mac mini M4, MacBook Pro M2 Pro and M5 |
| Die sensors | mapped | key names differ per chip |

Neither the mode key's case nor `Ftst` follows the chip generation, so both are read on the Mac. A missing key answers
`0x84`; any other failure is an error, never "absent". A mode write can take effect up to a second after it was accepted.

Firmware is no safety net: a Mac Studio M4 Max held at minimum speed under full load reached 108 °C without the SMC
taking the fans back (measured under Linux).

## Approaches

1. **Tested models only** (until now). Safest, but nobody else gets fan control until someone with that Mac helps.
2. **The list plus an opt-in check on the user's Mac.** *Chosen.* Covers one- and two-fan Macs. The first write on a new
   model happens on a user's machine, so it is asked for, short, and guarded by the same rules as a normal session.
3. **On for everyone with key probing**, as other apps do. Widest, but a wrong guess shows up during normal use.

## The check

1. The user presses **Check fans…** and confirms. Nothing starts by itself.
2. The helper reads first: one or two fans, every mode, speed, target and limit, at least three plausible CPU zones, all
   zones below 85 °C, no other fan app, fans not already above 40 % of their range. Anything missing: no write.
3. All fans go to 40 % and then to 70 % of their range. Every tachometer has to hold each speed for three readings, within
   120 RPM or 5 %, inside 30 seconds.
4. The fans go back to macOS. The usual proof applies: three clean readings over at least 8 seconds, all within 30 seconds.
5. Only then the helper records the model and the major macOS version in its root-only folder. A new major macOS version
   needs a new check. A failed check records nothing; the app says what failed and offers a text for a Mac report.

`Mac15,7` with macOS 27 skips the check and behaves as before. The same Mac with an older macOS can run it.

## Always on

The 8-second lease, the firmware limits, the thermal limit, the verified return to macOS and refusing on incomplete
readings hold for the check and for every session after it. On a Mac outside the tested list two rules are stricter:

- The thermal limit follows the hottest `Tp`, `Te` or `Tg` zone instead of three known ones (`Mac15,7` on another macOS keeps the three).
- Fans that are in manual mode under our journal always go back to macOS, even if the firmware changed the target we wrote.

## When another fan app starts

The same on every Mac. Fans that still have our target go back to macOS at once, and the `Ftst` flag we set is cleared. Once
all our commands have landed, one clean reading ends the handoff: a flag or a mode that changes later is the other app's.

If the app has already taken one of two fans, `Ftst` decides:

- Without the flag the fans are independent. Ours goes back, the other waits until the app quits.
- With the flag nothing is written until the app quits. Clearing it would return the other app's fan to macOS too. Returning
  only ours is no better: on an M4 Max such a fan ran near its minimum, and nobody has shown that it follows the heat
  (public measurements in `agoodkind/macos-smc-fan`; not measured on `Mac15,7`).

## Temperature on other Macs

Adaptive, Silent and curves need a CPU temperature. A Mac without a sensor map gets two readings, **CPU Average** and
**GPU Average**, over the zones its controller lists. Named cores still need a map.

## Not included

Fans controlled separately from each other, Macs with more than two fans, and sharing results automatically.

## Proof

- Helper: one fan, no fans, no `Ftst`, `F0md`, late writes, a fan that ignores its target, a target changed by the
  firmware, a slow return, a lost lease during the check, a restart during the check, a new macOS version.
- App: the offer, the confirmation, heartbeats during the check, both results, one-fan presets, no helper on a fanless Mac.
- `Mac15,7`: the existing checks pass unchanged.
