# Uptime Kuma

<img src="../../logos/uptime-kuma.png" alt="Uptime Kuma logo" width="64">

Checks every app through its public URL, sends an alert when one is down, and hosts the status page. It runs on Oracle, outside the home
network, so it still works when the home connection or SER is down.

| Item             | Details                                                                                         |
|------------------|-------------------------------------------------------------------------------------------------|
| **Host**         | Oracle                                                                                          |
| **Address**      | `monitor.<domain>` (`uptime-kuma.<domain>` redirects, and `status.<domain>` to the status page) |
| **Compose file** | [`compose/uptime-kuma.yml`](../../compose/uptime-kuma.yml)                                      |
| **Sign-in**      | Its own login: it has to work when SER is down                                                  |
| **Data**         | `storage/uptime-kuma/`                                                                          |
| **Backup**       | [Full backup](../backups.md#full-backups)                                                       |
| **Upstream**     | [louislam/uptime-kuma](https://github.com/louislam/uptime-kuma)                                 |

## Monitors

[AutoKuma](autokuma.md) creates the monitors from the `kuma.*` labels in the compose files, so change them there and not in the UI.
Some things are only set in the UI:

- The status page
- The two maintenance windows that the [backup](../backups.md) turns on. Add each new service's monitor to them.
- Removing the monitor of a retired service

## Routes

Oracle's Traefik doesn't read container labels. The route is `docker/traefik/config/dynamic_configs_oracle/service_uptime-kuma.yml`.
