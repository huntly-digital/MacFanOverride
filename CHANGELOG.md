# Changelog

All notable changes to MacFanOverride are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org).

## [Unreleased]

### Fixed
- A profile that the helper ended because the CPU was too hot could stay off until you chose it again: the app was not told why the session ended, and gave up after one refused retry. It now tries every 30 seconds until the profile is back, without opening its window each time.
- Full speed for a hot CPU waited until the fans had settled at the previous speed, and the helper could hand them to macOS in the meantime. It is now sent at once.
- Boost counted down on a Mac whose fans had not passed the check, although macOS still controlled them. It now starts only when full speed can be applied. Otherwise it opens the fan check or the helper setup, or says why it cannot start ([#2](https://github.com/huntly-digital/MacFanOverride/issues/2)).

### Changed
- While a profile waits for its next try, the dashboard says so with a countdown and shows that macOS is in control, instead of "Starting…".
- The helper writes to the system log why it ended or refused a session: the limit, the speeds, the hottest zone and the thermal state of macOS.

## [1.0.0] - 2026-12-27

First public release, for Macs with M-series chips and macOS 15 or later. It replaces the build of 26 December (33), which controlled the fans only on `Mac15,7` with macOS 27.

### Monitoring
- Up to 29 sensors: every CPU core, GPU clusters, battery, power, Wi-Fi, trackpad and the internal SSD through NVMe SMART. Fan speeds and limits on any Mac that reports them. Models without a sensor map show CPU and GPU averages, and Adaptive and curves work from those.
- A dashboard of widgets you can rearrange: forecast, sensors, this Mac, power, quick actions and heat sources.
- A menu bar readout you compose from an icon, any sensor, fan speed, percent, a trend arrow and the profile name, and a popover with profiles and Boost.
- Alerts for a high temperature, a fan that stops responding and a preset that switched on by itself.
- English and Russian, °C and °F, three themes.

### Fan control
- Works on Macs with one or two fans. On a Mac we have not tested, a fan check that you start yourself comes first: the fans have to hold two speeds and return to macOS, and until then nothing is written to them. A new major macOS version needs a new check. `Mac15,7` with macOS 27 needs none.
- Adaptive holds a target temperature from CPU temperature and trend, power draw, games, battery and a forecast weighted by its measured accuracy.
- Scenarios Gaming, Build, Efficient, Quiet and your own; Auto picks one by activity and learns your choice per app. A tuning run finds the quietest speed that still cools well.
- Silent, Turbo and Boost, which runs both fans at full speed for 5 minutes and returns to the previous profile.
- Presets with a curve of 2–8 points, a fixed speed or an adaptive goal, for both fans together or each on its own, with ramp speed, hysteresis and slow spin-down.
- Triggers that switch a preset on while Xcode is open, at night or on battery, and bring the previous profile back afterwards.
- The profile you chose returns after a restart, after sleep and 30 seconds after a short interruption.

### Safety
- A privileged helper with an 8-second control lease. Fans return to macOS on quit, crash, sleep, a failed sensor, the thermal limit or a failed write, and the helper verifies it.
- If Macs Fan Control or TG Pro starts while a profile is active, both fans go back to macOS at once. If that app has already set its own speed on one of two fans, nothing changes until it quits, because the two share one control flag.
- We have run the fan check only against a simulated controller, not on another model. [What is tested](https://github.com/huntly-digital/MacFanOverride/blob/main/docs/COMPATIBILITY.md), and [how to report your Mac](https://github.com/huntly-digital/MacFanOverride/issues/new?template=mac_report.yml).

### Tools
- Command-line diagnostics: `--telemetry`, `--sample`, `--helper-status`.
