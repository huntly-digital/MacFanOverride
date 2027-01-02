# How it works

<img src="assets/how-it-works.svg" alt="The app talks to a launchd helper over XPC with an 8-second lease; the helper writes to AppleSMC and returns control to macOS on any failure" width="100%">

The app reads sensors and draws the interface as your user. A separate helper, a launchd daemon registered with `SMAppService`, is the only part that writes to the fans. The app sends it target speeds over XPC and has to keep confirming them.

## Safety rules

- **Lease.** The helper holds the fans for 8 seconds at a time. If the app quits, crashes or stops answering, the fans go back to macOS.
- **Limits.** Targets never go below the firmware minimum or above the maximum.
- **Heat.** Above 85 °C a profile may only speed the fans up, and above 100 °C only to full speed. Otherwise macOS takes over.
- **Untested Macs.** Fan control has been tested on `Mac15,7` with macOS 27. On other Macs the helper refuses every speed until you run the [fan check](COMPATIBILITY.md#the-fan-check) and it passes. On models without a sensor map the heat limits follow the hottest CPU or GPU zone the controller lists.
- **Proof.** All fans must reach their targets within 30 seconds, to within 120 RPM or 5 %. A profile is shown as active only after that. If a fan stops following its target, you get a notification and the fans go back to macOS.
- **Recovery.** The helper records the original state before its first write. If it is restarted in the middle, it restores that state first.
- **Sleep.** The fans go back to macOS before sleep, and your profile returns after waking.
- **One owner.** The helper does not take the fans while Macs Fan Control or TG Pro is running. If one of them starts during a session, both fans go back to macOS at once. If it has already set its own speed on one of two fans, the helper changes nothing until that app quits: the fans share one control flag, and clearing it would take the other app's fan away. Our fan keeps its last speed until then. On Macs without that flag our fan goes back on its own.

After a short interruption, such as too much heat, a failed sensor read or a lost connection, the profile comes back by itself 30 seconds later. If the helper still refuses it, the app tries again every 30 seconds, and the dashboard counts down to the next try. A fan that failed stays with macOS until you choose a profile again.

The helper logs why it ended or refused a session:

```bash
log show --last 1h --predicate 'subsystem == "com.huntlydigital.mac-fan-override"'
```

What the helper accepts and writes is listed in [SECURITY.md](../SECURITY.md).

## Technical details

| | |
|---|---|
| App | Swift 6, SwiftUI on an AppKit status item, Core Animation fan rotors |
| Hardware access | C over IOKit: AppleSMC for fans and sensors, NVMe SMART for the SSD |
| Helper | `com.huntlydigital.mac-fan-override.helper`, launchd `KeepAlive` |
| Polling | Fans every 2 s, board sensors every 4 s, SSD every 30 s |
| In the background | Only the sensors your profile, alerts and menu bar use |
| Fan range on `Mac15,7` | Left 1350–5349 RPM, right 1458–5777 RPM |
| Dependencies | None: no third-party packages, analytics or network access |

How a stopped fan is started was tested on real hardware: [cold-start test](cold-start-1.0.md).
