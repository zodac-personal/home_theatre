# Dash

<img src="../../logos/dash.png" alt="Dash logo" width="64">

Live CPU, memory, storage and network usage of a host. One runs on Main and one on SER, under the same hostname.

| Item             | Details                                                                                            |
|------------------|----------------------------------------------------------------------------------------------------|
| **Host**         | Main and SER                                                                                       |
| **Address**      | `dash.<domain>/main` and `dash.<domain>/ser`, LAN ports `4012` (Main) and `5008` (SER)             |
| **Compose file** | [`compose/dash.yml`](../../compose/dash.yml), [`compose/dash-ser.yml`](../../compose/dash-ser.yml) |
| **Sign-in**      | Forward-auth, 2FA (`dash_admins`); `/main/info` and `/ser/info` are open                           |
| **Data**         | None                                                                                               |
| **Backup**       | Nothing to back up                                                                                 |
| **Upstream**     | [MauriceNino/dashdot](https://github.com/MauriceNino/dashdot)                                      |

## Setup

Set the network interface in `env/dash.env` (Main) and `env/dash-ser.env` (SER). The containers aren't privileged, so they can't
read the RAM's brand, type and speed: those are set in the same files, with the command to find them in each template. Main's
drive names are set there too (`DASH_STORAGE_DEVICES`), and may need checking after a drive is added.

The settings both hosts share are in [`docker/dash/config/dashdot.yaml`](../../docker/dash/config/dashdot.yaml). `DASHDOT_CONFIG` in
each compose file has only what differs on that host, and wins over the shared file
([options](https://getdashdot.com/docs/configuration)). A mistake in either stops the container from starting, with the reason in its log.
After changing the shared file, run `docker compose restart dash` on Main and, once it's pulled there, `docker compose restart dash-ser` on SER.

At each start, the log warns that it "Could not write the config file". That's expected: the file is mounted read-only, so that
Dashdot doesn't fill it with every default and the drives it finds.

The built-in speed test is off, as [Speedtest Watcher](speedtest-watcher.md) does that.
