<p align="center"><img src="docs/assets/banner.svg" alt="MacFanOverride: free, open-source fan control for Apple Silicon Macs" width="100%"></p>

# MacFanOverride

**Free, open-source fan control for Apple Silicon Macs. No subscription, no "Pro" tier, no locked features.**

MacFanOverride is a native macOS menu bar app that shows every temperature sensor and fan speed on your Mac and lets you take full control of the fans: fixed RPM, temperature curves, adaptive cooling and automatic profile switching. One click hands control back to macOS.

[Install with Homebrew](#install-with-homebrew) · [Build from source](#build-from-source) · [Features](#features) · [Tech specs](#tech-specs) · [Contributing](#contributing) · [License](#license)

<p align="center"><img src="docs/assets/screens/dashboard.png" alt="MacFanOverride dashboard: Turbo profile with both fans at full speed, CPU core average, Adaptive forecast and sensor readings" width="760"></p>

---

## Why this project exists

Most fan utilities for macOS are either paid apps or free apps with the useful parts cut out: manual curves, per-fan control, sensor choice or automation sit behind a paywall or a subscription. Controlling a fan in your own computer should not need a license key.

MacFanOverride has three goals:

- **No paywall.** Every feature is in the free build. Nothing is reserved for a paid tier, and there never will be one.
- **Your rules.** Pick the sensor, the curve, the RPM range and when a profile turns on. The app does not hide settings to keep things "simple".
- **Full control and transparency.** The source is open. You can read exactly what the privileged helper writes to the SMC, build it yourself and sign it with your own Apple Developer account.

<p align="center"><img src="docs/assets/free-vs-paid.svg" alt="Feature comparison: typical freemium fan apps lock manual RPM, curves, per-fan control and triggers behind a paid tier; MacFanOverride includes all of them for free under MIT" width="100%"></p>

## Features

**Monitoring** (no admin rights needed)
- Live RPM, target and hardware min/max for every fan.
- 29 sensors on a MacBook Pro M3 Pro: each P-core and E-core, GPU clusters, CPU and GPU averages, battery, power, Wi-Fi, trackpad and the internal SSD (read through NVMe SMART).
- Menu bar readout you configure: icon style, any sensor, one fan or all fans, tenths of a degree, a trend arrow.
- °C or °F, English or Russian, with or without a Dock icon.

<p align="center"><img src="docs/assets/modes.svg" alt="Cooling modes: Auto, Turbo, Fixed RPM, Curve, Adaptive, plus automatic triggers" width="100%"></p>

<p align="center"><img src="docs/assets/demo.gif" alt="Switching from System Auto to Turbo: both fans spin up to full speed and the helper confirms each target, then control goes back to macOS" width="760"></p>

**Control** (through a signed helper)
- **Auto (macOS)** – hand control back to the system at any time.
- **Turbo** – both fans at maximum.
- **Fixed RPM** – one speed for all fans (*Together*) or a different speed per fan (*Separate*).
- **Temperature curve** – choose a sensor and two points (°C → RPM), drawn live in the editor.
- **Adaptive** – holds a temperature target and reacts before the temperature does. See [How Adaptive works](#how-adaptive-works).
- **Triggers** – switch a preset on automatically while Xcode is open, at night (22:00–08:00) or on battery, and return to the previous profile afterwards. A manual choice always wins.
- A profile is marked active only after the controller confirms the target RPM on every fan.

### How Adaptive works

Adaptive holds a target temperature, 70 °C by default (change it in Settings, 60–76 °C). It does more than follow the temperature:

- **Signals.** CPU temperature and its trend, system power draw, whether a game is running, adapter or battery, and the battery level. The temperature forecast counts only as much as it has been right lately.
- **Hold.** Fans follow the target at the speed the chosen scenario allows. On the adapter that ceiling is a little higher than on battery.
- **Load jump.** When power draw jumps, such as a build or a game starting, fans spin up before the temperature climbs and ease off over about 30 seconds.
- **Push.** If the Mac stays more than 3 °C over the target for a minute with fans already at the ceiling, Adaptive pushes harder: maximum on the adapter, 85 % of the range on battery. It stops once the temperature is back at the target.
- **80 °C means maximum.** At 80 °C the fans go to full speed whatever the scenario says, and stay there until the Mac cools to within 2 °C of the target (78 °C at most).
- **Low battery.** At or below the threshold (25 % by default) on battery, fans are capped at 60 % of their range, except at 80 °C. Optionally (off by default) Adaptive also turns on Low Power Mode while the Mac is above target, and turns it off again when you plug in or the battery recovers. If you turn it off yourself, Adaptive leaves it off until the Mac has been on the adapter.
- **Scenarios.** Each scenario shifts the target: Gaming 9 °C lower, Build 3 °C lower, Efficient unchanged, Quiet 6 °C higher. A custom scenario's priority slider shifts it by up to 14 °C either way. The target never goes above 76 °C.
- **Games.** Under *Auto*, a game switches Adaptive to Gaming (61 °C at the default target) and responds faster, so the fans work harder before the Mac gets hot.

**Safety**

<p align="center"><img src="docs/assets/how-it-works.svg" alt="How it works: the app talks to a launchd helper over XPC with an 8-second lease; the helper writes to AppleSMC and returns control to macOS on any failure" width="100%"></p>

- The helper holds control on an 8-second lease. If the app quits, crashes or stops answering, the fans go back to macOS.
- Over the thermal limit, after sleep, or on any write failure the helper restores system control and verifies it.
- A notification warns when a fan that was following its target stops or stays off it for 30 seconds. The fans then go back to macOS.

## Screenshots

<table>
<tr>
<td width="50%"><img src="docs/assets/screens/preset-editor.png" alt="Preset editor: a temperature curve with several points, per-fan preview and trigger options"></td>
<td width="50%"><img src="docs/assets/screens/settings.png" alt="Settings: language, units, accent colour and alerts"></td>
</tr>
<tr>
<td align="center">Preset editor: draw your own curve, pick the sensor and triggers</td>
<td align="center">Settings: language, units, accent colour, alerts</td>
</tr>
</table>

## Install with Homebrew

Homebrew is the recommended way to install and update MacFanOverride. The cask installs a signed and notarized build into `/Applications`:

```bash
brew install --cask huntly-digital/tap/macfanoverride
```

Update with the rest of your Homebrew packages:

```bash
brew upgrade --cask macfanoverride
```

Remove the app. `--zap` also deletes preferences and saved presets:

```bash
brew uninstall --cask --zap macfanoverride
```

> **Status:** the tap [`huntly-digital/homebrew-tap`](https://github.com/huntly-digital/homebrew-tap) is live; the `macfanoverride` cask is added there with the first public release. Until then, [build from source](#build-from-source).

After installing, open MacFanOverride from `/Applications`, click **Connect helper…** and allow the background item when macOS asks (**System Settings → General → Login Items & Extensions**). Monitoring works without this step; fan control needs it.

## Build from source

### Requirements

- macOS 15 Sequoia or later on Apple Silicon
- Xcode 16 or later (Swift 6)
- An Apple Development certificate for fan control. A free Apple ID works for local builds. Monitoring alone runs with ad-hoc signing.

If you don't have Xcode yet, Homebrew can fetch it through `xcodes`:

```bash
brew install xcodes
```

```bash
xcodes install --latest --select
```

### Build in Xcode

1. Clone the repository:

   ```bash
   git clone https://github.com/huntly-digital/MacFanOverride.git
   ```

2. Open `MacFanOverride.xcodeproj`, select the **MacFanOverride** scheme and **My Mac**.
3. Under **Signing & Capabilities**, choose your team for **both** targets: the app and `MacFanOverrideHelper`. They must be signed by the same team, or the app will refuse to talk to the helper.
4. Build with ⌘B or run with ⌘R.

### Build from the command line

```bash
xcodebuild -project MacFanOverride.xcodeproj -scheme MacFanOverride -configuration Release -destination 'generic/platform=macOS' -derivedDataPath build build
```

```bash
cp -R build/Build/Products/Release/MacFanOverride.app /Applications/
```

```bash
open /Applications/MacFanOverride.app
```

macOS only registers the helper for an app launched from `/Applications`. Debug builds are signed ad hoc by default and are meant for UI work.

### Command-line diagnostics

The app binary doubles as a diagnostic tool:

```bash
app=/Applications/MacFanOverride.app/Contents/MacOS/MacFanOverride
"$app" --telemetry       # one snapshot of all sensors and fans
"$app" --sample          # current RPM of each fan
"$app" --helper-status   # running helper version (helperBuild) and state
```

## Tech specs

| | |
|---|---|
| Version | 1.0 |
| Platform | macOS 15 Sequoia or later, Apple Silicon |
| Tested hardware | MacBook Pro 14" M3 Pro (`Mac15,7`), 2 fans: F0 1350–5349 RPM, F1 1458–5777 RPM |
| Language | Swift 6 (strict concurrency), C for the IOKit/SMC layer |
| UI | SwiftUI popover and windows on an AppKit status item, Core Animation fan rotors |
| Hardware access | IOKit: AppleSMC for fans and sensors, NVMe SMART for the SSD |
| Privilege model | Unprivileged app plus a launchd helper registered with `SMAppService`, talking over XPC |
| Helper | `com.huntlydigital.mac-fan-override.helper`, `KeepAlive`, 8 s control lease |
| Polling | Fans every 2 s, board sensors every 4 s, SSD every 30 s; one background queue per source |
| Memory | ~13 MiB physical footprint with the menu closed |
| CPU | ~0.1 % of one core while idle in the menu bar |
| Tests | Swift Testing (`MacFanOverrideTests`) plus a C harness for SMC writes |
| Dependencies | None. No third-party packages, no analytics, no network access |

### Hardware support

Monitoring of fan RPM and fan limits works on any Mac whose SMC exposes them. Named sensors and **fan control are verified only on `Mac15,7`**. On other models the app reads what the controller reports and keeps writes disabled until that model is tested. Tested models are listed in [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md). If you own a different Mac, a [Mac report](https://github.com/huntly-digital/MacFanOverride/issues/new?template=mac_report.yml) helps add it.

## Project structure

```
Sources/
  MacFanOverride/         Menu bar app
    App/                  AppDelegate, entry point, window actions, smoke checks
    Adapters/             Live hardware, XPC client, notifications and polling behind the model's ports
    DesignSystem/         Shared SwiftUI components, colors and the fan rotor
    Features/             Dashboard, scenarios, preset editor, settings and the main window
    MenuBar/              Status item, menu and popover
    Resources/            Icon, glyph and the app string catalog
  MacFanOverrideHelper/   Privileged helper: cooling engine, SMC writes, launchd plist
  SMCKit/                 C readers for SMC fans, temperatures, power and drive thermals
Packages/MacFanOverrideKit/   Swift package, no platform imports
  Sources/CoolingContract/    App ↔ helper protocol and wire types
  Sources/CoolingCore/        Presets, scenarios, automation, coordinator, fan and sensor models
  Sources/CoolingApp/         Observable AppModel and its ports
  Tests/                      Package tests, including string catalog coverage
Tests/       Swift Testing suites and the C actuator harness
docs/        Hardware test protocol, compatibility list, README graphics (assets/)
```

## Running tests

The package tests cover the models, decisions, `AppModel` and string catalogs, with no hardware or windows:

```bash
swift test --package-path Packages/MacFanOverrideKit
```

The Xcode tests cover the helper's cooling engine and the helper status mapping:

```bash
xcodebuild test -project MacFanOverride.xcodeproj -scheme MacFanOverride -destination 'platform=macOS,arch=arm64'
```

The SMC write code is tested with stubbed SMC calls and builds on its own:

```bash
xcrun clang -ISources/SMCKit -ISources/MacFanOverrideHelper Tests/FanActuatorChecks.c -framework IOKit -framework CoreFoundation -o /tmp/mfo-actuator-checks && /tmp/mfo-actuator-checks
```

Debug builds also include two smoke scenarios that stall a hardware read and simulate sleep and wake. Each opens the menu, checks the result and exits with code 0 on success:

```bash
debug_app=build/Build/Products/Debug/MacFanOverride.app/Contents/MacOS/MacFanOverride
"$debug_app" --smoke-stall
"$debug_app" --smoke-thermal
```

The hardware test of release 1.0 on `Mac15,7` (cold start from 0 RPM, Turbo, fixed and curve profiles) is in [`docs/cold-start-1.0.md`](docs/cold-start-1.0.md).

## Contributing

Bug reports, reports from Mac models we have not tested, translations and pull requests are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md) and the [Code of Conduct](CODE_OF_CONDUCT.md); the easiest help is a [Mac report](https://github.com/huntly-digital/MacFanOverride/issues/new?template=mac_report.yml) from your Mac.

Changes are listed in [CHANGELOG.md](CHANGELOG.md). Report vulnerabilities privately as described in [SECURITY.md](SECURITY.md).

## Disclaimer

MacFanOverride writes to the System Management Controller of your Mac. The helper always tries to return control to macOS on failure, but running fans outside the system's own policy is at your own risk. This project is not affiliated with Apple.

## License

[MIT](LICENSE) © 2026 Huntly Digital. Use it, fork it, ship it.
