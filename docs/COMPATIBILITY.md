# Compatibility

MacFanOverride needs macOS 15 Sequoia or later on Apple Silicon.

- **Fan monitoring** (RPM and limits) and the SSD temperature work on any Mac whose hardware reports them.
- **Named temperature sensors** are mapped per model, so they appear only on tested models. Other Macs show a CPU and a GPU average over the zones their controller lists.
- **Fan control** is on for a model and a major macOS version on which our [cold-start test](cold-start-1.0.md) has passed: today `Mac15,7` with macOS 27. On other Macs with one or two fans it stays off until the fan check has passed on that Mac.
- **Not supported:** fan control on Macs without fans or with more than two, and on Intel Macs.

The fan check and the averages are not in version 1.0.0; they come with the next release.

## Tested Macs

| Model | Identifier | macOS | Fans | Monitoring | Fan control | Reported by |
|---|---|---|---|---|---|---|
| MacBook Pro 16" M3 Pro, 2023 | `Mac15,7` | 27.2, 27.3 | 2 | Yes | Yes | Maintainers |

A Mac is listed here only after a test on real hardware that we or a report can show. A passed fan check turns control on for that one Mac; it does not make the model tested.

## The fan check

Choose a profile and press **Check fans…**. The app asks first, then the helper:

1. reads everything and writes nothing if a reading is missing, a CPU or GPU zone is at 85 °C or more, another fan app is running or macOS already runs the fans above 40 % of their range;
2. runs all fans at 40 % and then at 70 % of their range; each has to hold its speed within 120 RPM or 5 %, and gets 30 seconds to reach it;
3. returns the fans to macOS and verifies that, again within 30 seconds.

After a pass the helper remembers the model and the major macOS version, and a new major version needs a new check. A failed or interrupted check changes nothing: the fans go back to macOS, control stays off and you can repeat it. Choose System Auto to stop a running check.

The helper reads how the fans are controlled instead of assuming it from the model, because the details differ: some Macs have no `Ftst` flag, and some spell the mode key `F0md` instead of `F0Md`. **We have tried these variants only against a simulated controller**, built from public reports about a Mac mini M4, MacBook Pro M2 Pro and M5 and a Mac Studio M4 Max. None of those models has been tested with MacFanOverride.

## Add your Mac

Open a [Mac report](https://github.com/huntly-digital/MacFanOverride/issues/new?template=mac_report.yml), even if everything works. After a fan check, press **Copy report** and paste the text there, passed or not. Reports are how a new model gets named sensors and a line in the table.
