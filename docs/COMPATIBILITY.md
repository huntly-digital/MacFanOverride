# Compatibility

MacFanOverride needs macOS 15 Sequoia or later on Apple Silicon.

- **Fan monitoring** (RPM and limits) and the SSD temperature work on any Mac whose hardware reports them.
- **Named temperature sensors** are mapped per model, so they appear only on tested models.
- **Fan control** is enabled only on models where the [cold-start test](cold-start-1.0.md) has passed. On other models fan writes stay disabled.

## Tested Macs

| Model | Identifier | macOS | Fans | Monitoring | Fan control | Reported by |
|---|---|---|---|---|---|---|
| MacBook Pro 14" M3 Pro, 2023 | `Mac15,7` | 27.2 | 2 | Yes | Yes | Maintainers |

## Add your Mac

Open a [Mac report](https://github.com/huntly-digital/MacFanOverride/issues/new?template=mac_report.yml), even if everything works. Each report is how a new model gets named sensors and, after testing, fan control.
