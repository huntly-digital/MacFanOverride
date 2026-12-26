# Security policy

MacFanOverride installs a helper that runs as root and writes to the System Management Controller, so we treat security reports as the highest priority.

## Supported versions

| Version | Supported |
|---|---|
| 1.0.x | Yes |

## Reporting a vulnerability

Report privately through GitHub: **Security → Report a vulnerability** on this repository. Please do not open a public issue or pull request for a vulnerability.

Include the macOS version, Mac model (`sysctl -n hw.model`), the app version and steps to reproduce. We aim to reply within 7 days and to ship a fix or a mitigation within 30 days, and we will credit you in the release notes unless you prefer otherwise.

## What the helper can do

The privileged surface is intentionally small and is all in [`Sources/MacFanOverrideHelper/`](Sources/MacFanOverrideHelper):

- The helper is a launchd daemon registered with `SMAppService`. It exposes five XPC calls: `status`, `qualify`, `apply`, `heartbeat` and `release`.
- It accepts connections only from a client signed with the same Apple team ID and the app's bundle identifier (`setCodeSigningRequirement` with an `anchor apple generic` requirement), and only from the user who is logged in at the screen.
- To the SMC it writes only the mode and target of each fan and, on Macs that have it, `Ftst`, the flag that lets the fans be controlled. Targets are never below the firmware minimum or above the maximum.
- On a model and major macOS version we have not tested, `apply` is refused until the fan check has passed on that Mac. `qualify` runs the check: all fans at 40 % and then 70 % of their range, then back to macOS. The app calls it only after the user confirms. The lease, the limits and the verified return below hold for the check too, and a CPU or GPU zone at 85 °C ends it. (Version 1.0.0 has no check and refuses these Macs altogether.)
- If you turn on **Low Power Mode on low battery**, it also switches Low Power Mode for battery use with `pmset`, and switches it back afterwards. It runs no other command.
- It keeps a journal in `/var/db/com.huntlydigital.mac-fan-override`, a folder only root can open, so that it can restore the fans after a crash. The model and major macOS version that passed the fan check are recorded there as well, in `fan-check.json`.
- Control is held on an 8-second lease. If the app quits, crashes or stops sending heartbeats, if the Mac sleeps, if a sensor goes over the thermal limit or if any SMC write fails, the helper hands every fan back to macOS and verifies it. The same happens when Macs Fan Control or TG Pro starts, with one exception: if that app has already set its own speed on one of two fans that share `Ftst`, the helper writes nothing until the app quits, and our fan keeps its last speed.

## In scope

- Anything that lets a process other than the signed app talk to the helper.
- Anything that makes the helper write keys or values outside the rules above, or keep control after the lease expires.
- Anything that turns fan control on for an untested Mac without a passed fan check.
- Privilege escalation through the helper, its plist or its install path.

## Out of scope

- Running fans at a fixed speed the user chose. That is the product, not a vulnerability.
- Issues that require the attacker to already have root.
