# Compatibility

MacFanOverride needs macOS 15 Sequoia or later on Apple Silicon.

- **Fan monitoring** (RPM and limits) and the SSD temperature work on any Mac whose hardware reports them.
- **Named temperature sensors** are mapped per model, so they appear only on tested models.
- **Fan control** is enabled only for a model and a major macOS version on which the [cold-start test](cold-start-1.0.md) has passed: today `Mac15,7` with macOS 27. Everywhere else fan writes stay disabled.

## Tested Macs

| Model | Identifier | macOS | Fans | Monitoring | Fan control | Reported by |
|---|---|---|---|---|---|---|
| MacBook Pro 16" M3 Pro, 2023 | `Mac15,7` | 27.2, 27.3 | 2 | Yes | Yes | Maintainers |

## Add your Mac

Open a [Mac report](https://github.com/huntly-digital/MacFanOverride/issues/new?template=mac_report.yml), even if everything works. Each report is how a new model gets named sensors and, after testing, fan control.
