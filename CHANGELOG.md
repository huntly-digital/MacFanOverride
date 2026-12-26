# Changelog

All notable changes to MacFanOverride are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org).

## [Unreleased]

## [1.0.0] - unreleased

First public release. Fan control works on the 16-inch MacBook Pro with M3 Pro (`Mac15,7`) and macOS 27. On other Apple Silicon Macs with macOS 15 or later the app shows fan speeds and the SSD temperature; send a [Mac report](https://github.com/huntly-digital/MacFanOverride/issues/new?template=mac_report.yml) to get yours added.

### Monitoring
- 29 sensors on `Mac15,7`: every CPU core, GPU clusters, battery, power, Wi-Fi, trackpad and the internal SSD through NVMe SMART. Fan speeds and limits on any Mac that reports them.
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
- Fan control is enabled only on `Mac15,7` with macOS 27.

### Tools
- Command-line diagnostics: `--telemetry`, `--sample`, `--helper-status`.
