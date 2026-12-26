<div align="center">

<img src="docs/assets/logo.svg" alt="" width="112">

# MacFanOverride

**Fan control for Apple Silicon Macs that reacts before the heat does.**<br>
A native menu bar app. Free, open source, nothing behind a paywall.

[![CI](https://github.com/huntly-digital/MacFanOverride/actions/workflows/ci.yml/badge.svg)](https://github.com/huntly-digital/MacFanOverride/actions/workflows/ci.yml)
![macOS 15+](https://img.shields.io/badge/macOS-15%2B-0A84FF)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138)
[![MIT license](https://img.shields.io/badge/license-MIT-30D158)](LICENSE)

[Features](#features) · [Supported Macs](#supported-macs) · [Install](#install) · [Documentation](#documentation) · [Contributing](CONTRIBUTING.md)

<img src="docs/assets/demo.webp" alt="A build starts: Adaptive sees the power jump, spins the fans up before the temperature climbs, then a five-minute boost runs both fans at full speed" width="880">

</div>

## Features

### Adaptive cooling

Set a target temperature and Adaptive holds it. It watches the CPU temperature and where it is heading, power draw, games and the battery, so the fans speed up when a build starts, not after the Mac is hot. Scenarios decide how much noise that may cost, and *Auto* picks one by what you are doing. [How it works](docs/adaptive.md)

<img src="docs/assets/screens/scenarios.webp" alt="Adaptive scenarios: Auto, Gaming, Build, Efficient and Quiet, each with a target temperature and a speed ceiling" width="880">

### Profiles and your own presets

| Profile | What it does |
|---|---|
| **Adaptive** | Holds a target temperature and reacts ahead of it |
| **System Auto** | macOS runs the fans; one click away from any profile |
| **Silent** | Keeps the fans under 2200 RPM |
| **Turbo** | Both fans at full speed; **Boost** does it for 5 minutes and then goes back |
| **Your presets** | A curve with 2–8 points, a fixed speed or an adaptive goal; both fans together or each on its own |

Presets can switch on by themselves while Xcode is open, at night or on battery. A profile is shown as active only after both fans have reached their targets.

<img src="docs/assets/screens/preset-editor.webp" alt="Preset editor: a temperature curve with five points, a preview for both fans, ramp speed, hysteresis and triggers" width="880">

### Monitoring

<img src="docs/assets/screens/popover.webp" alt="Menu bar popover: CPU temperature, both fans, the Adaptive status, profiles and Boost" width="300" align="right">

- 29 sensors on a tested Mac: every CPU core, GPU, battery, power, Wi-Fi and the SSD
- Fan speeds with their hardware limits, system and GPU power, a temperature forecast
- A menu bar readout you compose: icon, any sensor, fan speed, trend arrow, profile
- Alerts for a hot CPU or a fan that stops responding
- A dashboard of widgets you can rearrange, three themes, °C or °F, English and Russian
- No admin rights, no network access, no analytics

<br clear="right">

<table>
<tr>
<td width="50%"><img src="docs/assets/screens/dashboard-light.webp" alt="Dashboard in the light theme while Adaptive reacts to a load jump"></td>
<td width="50%"><img src="docs/assets/screens/settings.webp" alt="Adaptive settings: target temperature, forecast, battery and learning per app"></td>
</tr>
</table>

## Supported Macs

MacFanOverride runs on Macs with M-series chips and macOS 15 or later. What works on which model:

| | Fan control | Temperatures | Fan speeds and SSD |
|---|:---:|:---:|:---:|
| **MacBook Pro 16" M3 Pro** (`Mac15,7`), macOS 27 | ✅ tested | ✅ every core | ✅ |
| Same Mac, macOS 15–26 | after a fan check | ✅ every core | ✅ |
| Other Apple Silicon Macs with one or two fans | after a fan check | CPU and GPU average | ✅ |
| Macs without fans | – | CPU and GPU average | SSD only |

**Fan check.** We have tested fan control on one Mac, the first in the table. On any other, fan writes stay off until you press **Check fans…** and the fans of your own Mac pass: they hold two speeds and return to macOS. It takes 1–2 minutes.

> [!IMPORTANT]
> The fan check and the averages come with the next release; version 1.0.0 controls the fans only on the first Mac. We could run the check only against a simulated controller so far, not on another model. Tried it? Please send a [Mac report](https://github.com/huntly-digital/MacFanOverride/issues/new?template=mac_report.yml), passed or not. [Details](docs/COMPATIBILITY.md)

## Install

### Homebrew

```bash
brew install --cask huntly-digital/tap/macfanoverride
```

> [!NOTE]
> The cask is added to the [tap](https://github.com/huntly-digital/homebrew-tap) with the first signed release. Until then, [build from source](#from-source).

Update with `brew upgrade --cask macfanoverride`. Remove with `brew uninstall --cask --zap macfanoverride`; `--zap` also deletes your settings and presets.

### From source

```bash
git clone https://github.com/huntly-digital/MacFanOverride.git
open MacFanOverride/MacFanOverride.xcodeproj
```

Choose your team for both targets, build the Release configuration and move the app to `/Applications`. The [build guide](docs/building.md) has the exact steps and the command-line version.

### First launch

Monitoring works right away. For fan control, click **Connect helper…** and allow the background item in **System Settings → General → Login Items & Extensions**.

## Is it safe?

A small helper is the only part that writes to the fans, and it holds them on an 8-second lease. If the app quits or crashes, the Mac sleeps, a sensor fails or a write goes wrong, the fans go back to macOS and the helper verifies it. Speeds never leave the hardware limits, and above 85 °C a profile can only speed the fans up. On a Mac we have not tested, nothing is written to the fans until you start the fan check yourself. [How the helper works](docs/how-it-works.md)

Running fans outside the system's own policy is still at your own risk.

## Documentation

| | |
|---|---|
| [How Adaptive works](docs/adaptive.md) | Signals, stages, scenarios and the exact numbers |
| [How it works](docs/how-it-works.md) | App and helper, safety rules, polling, technical details |
| [Building](docs/building.md) | Xcode and command-line builds, tests, diagnostics, project layout |
| [Compatibility](docs/COMPATIBILITY.md) | Tested Macs and what works on the others |
| [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Changelog](CHANGELOG.md) | |

## License

[MIT](LICENSE) © 2026 Huntly Digital. Not affiliated with Apple.
