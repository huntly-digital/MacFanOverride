# Starting from 0 RPM in MacFanOverride 1.0 (11)

December 7, 2026. MacBook Pro M3 Pro, Mac15,7, macOS 27.2.1 (26B131). Tested the app installed in /Applications together with the running helper of the same build. Both Apple Development signatures were verified. The hash of the running helper matched the helper embedded in the app.

## Hardware results

Speeds are in RPM, in "left / right" order. Both tachometers, the hardware targets, the fan modes and the Ftst flag were read by a separate process. Commands were issued through the app's UI. Before each row of the table both fans were stopped.

| App and profile | Targets | Actual RPM at the check sample | First sample with both fans moving |
| --- | ---: | ---: | ---: |
| Macs Fan Control 1.5.21 (82), maximum speed | 5349 / 5777 | 5352 / 5772 | 6.1 s |
| MacFanOverride, Turbo | 5349 / 5777 | 5352 / 5731 | 5.8 s |
| MacFanOverride, Together | 3000 / 3000 | 2980 / 3005 | 6.8 s |
| MacFanOverride, Separate | 2600 / 3200 | 2597 / 3201 | 5.8 s |
| MacFanOverride, curve on Te05 | 2976 / 2976 at first confirmation | 2980 / 2993 | 6.9 s |

Time is counted from the first hardware snapshot after the profile was selected. Acceptance criterion for fixed modes: three consecutive readings of both tachometers within the larger of 120 RPM or 5% of the target, within 30 seconds. For MacFanOverride the active-profile checkmark in the window was checked as well. The curve mapped 35 °C to 2200 RPM and 75 °C to 4200 RPM. After each run the system profile was activated, and both channels and Ftst were checked.

In a second run of the same curve, as the temperature changed, the target moved through 2816, 2752, 2924 and 2858 RPM. At targets 2752 and 2924 the two tachometers read 2753 / 2739 and 2910 / 2927 RPM. The targets spanned 172 RPM. Within the allotted time, an extra seven-second load did not move the speed 120 RPM away from the very first target of 2816. Return to Auto was confirmed in this run too.

At the end, the three temporary presets were deleted and the original library was compared against the saved one. The last hardware snapshot and the helper's reply confirmed system control of both fans.

## What changed after testing build 10

On a cold start the controller accepts a command before its result becomes visible on read. In build 10 the helper declared a failure too early and handed control back to macOS. The stock profile was then restored through the original app. In build 11 the helper saves the original state of both fans before writing, waits for the mode to actually change and tracks the spin-up through the tachometers. On cancel or failure it sends the shared-mode-off command even while a zero is still being read. The recovery record is kept until the return is confirmed.

## Software checks and limits

A simulator reproduces late switching of the shared flag on and off, failure of the first channel, one fan stopping, session expiry, loss of a sensor, sleep, a dropped connection and a helper restart between saving the journal and executing a command. Separately verified: reading presets from earlier versions, saving two different rules, cancelling in the window during spin-up, and showing the result of a recovery.

The hardware results apply to the stated model and macOS build. For a preset with one manual channel and one system channel, it is not established that the second channel keeps regulating itself while the shared Ftst flag is set. Such a request is rejected before the first write.
