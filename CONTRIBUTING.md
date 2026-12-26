# Contributing to MacFanOverride

Thanks for helping. Bug reports, hardware reports from Mac models we have not tested, translations and pull requests are all welcome. Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## The most useful thing you can do: report your Mac

Fan control is verified only on a MacBook Pro 16" M3 Pro (`Mac15,7`) with macOS 27. On every other model fan writes stay disabled until the [fan check](docs/COMPATIBILITY.md#the-fan-check) has passed on that Mac. To get your Mac supported, open a [Mac report](https://github.com/huntly-digital/MacFanOverride/issues/new?template=mac_report.yml) with:

```bash
sysctl -n hw.model
```

```bash
sw_vers -productVersion
```

```bash
/Applications/MacFanOverride.app/Contents/MacOS/MacFanOverride --telemetry
```

The telemetry dump lists every fan with its limits, the SSD and, on tested models, every named sensor. It contains no serial number, user name or list of apps. Supported models are listed in [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md).

## Building

See [Building](docs/building.md). In short: Xcode 26+, macOS 15+, Apple Silicon, and the same signing team on the app and the `MacFanOverrideHelper` target.

## Tests and lint

CI runs the package tests, the helper tests, the C checks and SwiftLint, and fails on any lint warning. The commands to run them yourself are in [Building](docs/building.md#tests). `brew install swiftlint` installs the linter, and `swiftlint --fix` corrects what it can.

## Adding a Mac model

1. Sensor names live in the channel table in `Sources/SMCKit/Thermals.c`. Keep the SMC key as the ID, because saved presets refer to it. Finding the keys of a new model needs that hardware, so we work them out together in its Mac report issue.
2. Grouping (CPU, GPU, battery and so on) is in `Packages/MacFanOverrideKit/Sources/CoolingCore/ThermalReadings.swift`.
3. Fan writes are gated by model in `Sources/SMCKit/ReadFans.c` and `Sources/MacFanOverrideHelper/CoolingHardware.swift`. Enable a model there **only** after the cold-start protocol in [docs/cold-start-1.0.md](docs/cold-start-1.0.md) passed on that hardware, and attach the results to the pull request.

## Pull requests

- One change per pull request. Open an issue first for anything larger than a fix.
- Swift 6 with strict concurrency; the build must have no warnings.
- No third-party dependencies, analytics or network access. The app is meant to stay small and auditable.
- Anything that touches the helper, XPC protocol or SMC writes needs a note on how it was tested on real hardware, and the safety rules must hold: the helper returns fans to macOS on lease expiry, sleep, thermal limit and any write failure.
- User-facing strings are English in code, wrapped in `L("…")`, and translated in a string catalog. There are three, and each module's `L()` reads only its own, so a string goes into the catalog of the module that shows it: `Sources/MacFanOverride/Resources/Localizable.xcstrings` for the app, and `Resources/Localizable.xcstrings` inside `Packages/MacFanOverrideKit/Sources/CoolingCore` and `CoolingApp`. Xcode adds new app strings to the app catalog when you build; add the Russian translation there. `swift test --package-path Packages/MacFanOverrideKit` fails when a `CoolingCore` or `CoolingApp` string has no Russian translation. Helper messages, XPC failures and the app's `Adapters` texts reach the coordinator as text and are translated by the core, so their English keys live in the `CoolingCore` catalog.
- Add a line to [CHANGELOG.md](CHANGELOG.md) under **Unreleased**.

## Security issues

Do not open a public issue. See [SECURITY.md](SECURITY.md).
