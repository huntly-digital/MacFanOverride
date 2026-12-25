# Changelog

All notable changes to MacFanOverride are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses [Semantic Versioning](https://semver.org).

## [Unreleased]

### Added
- Contributor docs: CONTRIBUTING, SECURITY, CHANGELOG, compatibility list, issue and pull request templates.
- The app brings back the profile you last chose when it starts, once the helper and the sensors are ready. Turbo boost and presets switched on by a trigger are not remembered.

### Fixed
- Fan control survives a fully loaded Mac: the helper no longer runs at background priority, and the profile returns by itself 30 s after an unanswered request.
- After an update that deleted the old app, the first connection restarts the helper. It used to take three failed tries, about 30 s with the fans left to macOS.
- Editing the running preset applies the new version at once, and deleting it switches to Adaptive. Both used to leave the fans with macOS.
- The editor says a preset is active only when it was accepted; otherwise it says only that the preset was saved.
- A trigger that matches before the helper and sensors are ready, for example at launch, switches its preset on as soon as they are. The notification arrives only after the switch.
- Deleting the preset that Turbo boost or a trigger should return to brings Adaptive back instead of leaving Turbo or the trigger's preset running.
- "A fan stopped responding" now arrives when a fan stalls under a custom preset, Adaptive or Turbo, and names the fan with its speed and target. Before, a real stall practically never raised it.

## [1.0.0] - unreleased

First public release.

### Added
- Menu bar app with a configurable readout: icon style, any sensor, one fan or all fans, tenths of a degree, trend arrow.
- Monitoring of every fan (RPM, target, hardware min/max) and 29 sensors on `Mac15,7`, including each CPU core, GPU clusters, battery, power, Wi-Fi, trackpad and the internal SSD through NVMe SMART.
- Cooling modes: Auto (macOS), Turbo, Fixed RPM (together or per fan), Temperature curve and Adaptive with Quiet, Balanced and Cool goals.
- Triggers that switch a preset on while Xcode is open, at night or on battery, and restore the previous profile afterwards.
- Privileged helper over XPC with an 8-second control lease; fans return to macOS on quit, crash, sleep, thermal limit or write failure.
- Zero-RPM watchdog for driven fans.
- English and Russian, °C and °F.
- Command-line diagnostics: `--telemetry`, `--sample`, `--helper-status`.
