# Network scanner: investigate forking WatchYourLAN

Load this when: adding a network/new-device scanner, or working on the WatchYourLAN fork idea.

**Status: idea, nothing started.** NetAlertX was removed on 2026-12-17 (hard to configure, mostly unused plugins, no
way to merge duplicate devices, not working). The owner wants to investigate forking
[WatchYourLAN](https://github.com/aceberg/WatchYourLAN) in future instead of running the stock version now.

## What the owner wants

1. An alert when a new device joins the network, sent through Apprise (which publishes to Discord). Required.
2. A list of devices and when they were active. Lower priority.
3. Configuration entirely through environment variables.
4. One entry per device, even if it changes address. Scanners identify a device by MAC, so a changed IP alone is fine;
   duplicates come from randomised MACs, or separate Wi-Fi and Ethernet adapters.
5. OIDC login. Stock has no login at all.

## Findings (2026-12-17, version 2.1.4)

- MIT licence; about 1,500 lines of Go and 1,500 of frontend, with no automated tests.
- Last release and commit 2025-09-10, and few recent pull requests merged. Check for new activity first.
- Already meets 1 to 3 (from its source and README; the app itself was not run). It updates a device's IP by MAC.
- Alerts use Shoutrrr. Its v0.8.18 CLI was tested against Apprise 1.5.4, up to a dummy receiver (not Discord), with
  `generic://<apprise-host>:<port>/notify/<key>?template=json&messagekey=body&disabletls=yes&$title=<title>&$type=warning`.
  In a compose file, write each `$` as `$$`.
- A fork would add 4 (several MACs per device) and 5. For 4, look at the open upstream pull request "Improve LAN
  device identity detection" first (not reviewed).
- It needs host networking, so its port is open to the LAN without a login, whatever Authelia does for the domain.
  Untested idea: set `HOST` to the gateway address of Traefik's Docker network, with a fixed subnet.
