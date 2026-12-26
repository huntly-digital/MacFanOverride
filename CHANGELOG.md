# Changelog

All notable changes to MacFanOverride are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org).

## [Unreleased]

### Added
- Fan control on Apple Silicon Macs we have not tested, after a fan check that you start yourself. The fans have to hold two speeds and return to macOS; until then nothing is written to them. A new major macOS version needs a new check. We have tested the check only against a simulated controller; [reports from other Macs](https://github.com/huntly-digital/MacFanOverride/issues/new?template=mac_report.yml) are welcome.
- Macs with one fan, and controllers without the `Ftst` flag or with the `F0md` mode key.
- CPU and GPU average temperatures on Macs without a sensor map, so Adaptive and curves can work there.
- A result text to copy into a Mac report.

### Changed
- On models without a sensor map the thermal limit follows the hottest CPU or GPU zone. On untested Macs a fan the helper holds goes back to macOS even if the firmware changed its target.
- A Mac without fans no longer asks for the helper.

### Fixed
- If Macs Fan Control or TG Pro started while a profile was active, the fans stayed at the profile's last speed until that app quit. Now both go back to macOS at once. If that app has already set its own speed on one of two fans, nothing changes until it quits, because the two share one control flag.

`Mac15,7` with macOS 27 needs no check and, apart from this fix, is controlled as before.

## [1.0.0] - 2026-12-26

First public release, for Macs with M-series chips and macOS 15 or later.

### Monitoring
- Up to 29 sensors: every CPU core, GPU clusters, battery, power, Wi-Fi, trackpad and the internal SSD through NVMe SMART. Fan speeds and limits on any Mac that reports them.
- A dashboard of widgets you can rearrange: forecast, sensors, this Mac, power, quick actions and heat sources.
- A menu bar readout you compose from an icon, any sensor, fan speed, percent, a trend arrow and the profile name, and a popover with profiles and Boost.
- Alerts for a high temperature, a fan that stops responding and a preset that switched on by itself.
- English and Russian, °C and °F, three themes.

### Fan control
- Adaptive holds a target temperature from CPU temperature and trend, power draw, games, battery and a forecast weighted by its measured accuracy.
- Scenarios Gaming, Build, Efficient, Quiet and your own; Auto picks one by activity and learns your choice per app. A tuning run finds the quietest speed that still cools well.
- Silent, Turbo and Boost, which runs both fans at full speed for 5 minutes and returns to the previous profile.
- Presets with a curve of 2–8 points, a fixed speed or an adaptive goal, for both fans together or each on its own, with ramp speed, hysteresis and slow spin-down.
- Triggers that switch a preset on while Xcode is open, at night or on battery, and bring the previous profile back afterwards.
- The profile you chose returns after a restart, after sleep and 30 seconds after a short interruption.

### Safety
- A privileged helper with an 8-second control lease. Fans return to macOS on quit, crash, sleep, a failed sensor, the thermal limit or a failed write, and the helper verifies it.
- Fan control turns on only on Mac models it has been tested on. [See the list](https://github.com/huntly-digital/MacFanOverride/blob/main/docs/COMPATIBILITY.md).

### Tools
- Command-line diagnostics: `--telemetry`, `--sample`, `--helper-status`.
