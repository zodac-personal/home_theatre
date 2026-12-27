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
drive names are set there too, and may need checking after a drive is added.

The built-in speed test is off, as [Speedtest Watcher](speedtest-watcher.md) does that.
