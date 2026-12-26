# Building

You need an Apple Silicon Mac with macOS 15 or later and Xcode 26 or later. For fan control you also need an Apple Development certificate; the one Xcode creates for a free Apple ID works. Monitoring runs without it.

## In Xcode

1. Open `MacFanOverride.xcodeproj` and select the **MacFanOverride** scheme and **My Mac**.
2. Under **Signing & Capabilities**, choose the same team for the app and for `MacFanOverrideHelper`. The app refuses to talk to a helper signed by another team.
3. Build with ⌘B.

Debug builds are signed ad hoc and are meant for work on the interface.

## From the command line

Use your own team ID:

```bash
xcodebuild -project MacFanOverride.xcodeproj -scheme MacFanOverride -configuration Release -destination 'generic/platform=macOS' -derivedDataPath build DEVELOPMENT_TEAM=YOUR_TEAM_ID build
```

```bash
ditto build/Build/Products/Release/MacFanOverride.app /Applications/MacFanOverride.app
```

macOS registers the helper only for an app in `/Applications`.

## Tests

The package holds the models, decisions and app state. Its tests need no hardware:

```bash
cd Packages/MacFanOverrideKit && xcodebuild test -scheme MacFanOverrideKit-Package -destination 'platform=macOS,arch=arm64'
```

With Xcode 27, `swift test` works there too and is faster.

The helper's cooling engine:

```bash
xcodebuild test -project MacFanOverride.xcodeproj -scheme MacFanOverride -destination 'platform=macOS,arch=arm64'
```

The code that writes to the SMC and the list of temperature zones, with the SMC stubbed:

```bash
xcrun clang -ISources/SMCKit -ISources/MacFanOverrideHelper Tests/FanActuatorChecks.c -framework IOKit -framework CoreFoundation -o /tmp/mfo-actuator-checks && /tmp/mfo-actuator-checks
```

```bash
xcrun clang -ISources/SMCKit Tests/DieKeysChecks.c -framework IOKit -framework CoreFoundation -o /tmp/mfo-die-keys-checks && /tmp/mfo-die-keys-checks
```

Lint, with the rules in `.swiftlint.yml`:

```bash
swiftlint lint --strict
```

CI runs all four on every code change.

A Debug build also has two smoke checks that open the real menu, `--smoke-stall` (a hardware read that hangs) and `--smoke-thermal` (sleep and wake). They exit with code 0 on success.

## Diagnostics

The app binary also works as a command-line tool:

```bash
app=/Applications/MacFanOverride.app/Contents/MacOS/MacFanOverride
"$app" --telemetry       # one reading of every sensor and fan
"$app" --sample          # the current speed of each fan
"$app" --helper-status   # the running helper's version and state
```

The app's decisions about the helper are in the system log:

```bash
log stream --predicate 'subsystem == "com.huntlydigital.mac-fan-override"'
```

## Project layout

```
Sources/
  MacFanOverride/           The menu bar app
    App/                    Entry point and app delegate
    Adapters/               Hardware readers, XPC client, notifications
    DesignSystem/           Shared SwiftUI components and the fan rotor
    Features/               Dashboard, scenarios, preset editor, settings
    MenuBar/                Status item, menu and popover
  MacFanOverrideHelper/     The privileged helper
  SMCKit/                   C readers for fans, temperatures, power and the SSD
Packages/MacFanOverrideKit/ Foundation-only Swift package
  Sources/CoolingContract/  Messages between the app and the helper
  Sources/CoolingCore/      Presets, scenarios, Adaptive, coordinator
  Sources/CoolingApp/       Observable app model
Tests/                      Helper tests and the C checks
```
