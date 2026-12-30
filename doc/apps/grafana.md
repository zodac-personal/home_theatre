# Grafana

<img src="../../logos/grafana.png" alt="Grafana logo" width="64">

The traffic dashboard: who visits which app, from where, and Authelia's failed logins.

| Item             | Details                                                                                                                                                                                  |
|------------------|------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| **Host**         | SER                                                                                                                                                                                      |
| **Address**      | `access.<domain>` (`grafana.<domain>` redirects)                                                                                                                                         |
| **Compose file** | [`compose/grafana.yml`](../../compose/grafana.yml)                                                                                                                                       |
| **Sign-in**      | OIDC, 2FA (`grafana_admins` as Admin, `grafana_users` as Viewer)                                                                                                                         |
| **Data**         | `storage/grafana/`, `storage/grafana-loki/`, `storage/grafana-alloy/`, `storage/grafana-geoip/`                                                                                          |
| **Backup**       | [Full backup](../backups.md#full-backups)                                                                                                                                                |
| **Upstream**     | [grafana](https://github.com/grafana/grafana), [loki](https://github.com/grafana/loki), [alloy](https://github.com/grafana/alloy), [geoipupdate](https://github.com/maxmind/geoipupdate) |

## How it works

| Container       | Role                                                                                                       |
|-----------------|------------------------------------------------------------------------------------------------------------|
| `grafana`       | Shows the **Traefik traffic** dashboard, provisioned from `docker/grafana/config/dashboards/`              |
| `grafana-loki`  | Stores the logs for 13 months                                                                              |
| `grafana-alloy` | Reads Traefik's access log and Authelia's container logs, adds the location of each IP, and sends them on  |
| `grafana-geoip` | Downloads MaxMind's GeoIP database every 72 hours                                                          |

The dashboard shows requests per day and per service, a map and table by country, active visitors (distinct IPs per service in the
last 15 minutes), client IPs, and failed logins. Every panel follows the **Traffic**, **Service**, **Status** and **IP** filters
at the top.

**Traffic** hides your own requests by default: client IPs starting with one of the `HOME_IP_PREFIXES` in `env/grafana.env` (e.g.
your home IPv6 /64) are tagged as home traffic, and **Include home** shows them.

## What isn't stored

- Grafana's own API and asset requests (the dashboard's refreshes, Uptime Kuma's health check)
- Successful requests that apps make by themselves in bulk: OwnTracks locations sent to [Reitti](reitti.md), Emby's video segments
  and Tandoor's static files
- Most of Emby's playback progress reports: one per client IP every 5 minutes is kept, so someone watching still counts as active

Failed requests to these apps are stored, and Traefik's `access.log` has everything. The filters are the `stage.drop` blocks in
`docker/grafana/config/config.alloy`. Requests that Cloudflare blocks never reach Traefik, so they aren't here either.

## Setup

- Create a free MaxMind GeoLite account and license key. Set `GEOIPUPDATE_ACCOUNT_ID` in `env/grafana.env`, and put the key in
  `env/secrets/grafana_geoip_license_key`.
- Put the OIDC client secret in `env/secrets/grafana_oidc_client_secret`, and a password for Grafana's own `admin` account in
  `env/secrets/grafana_admin_password`. That account is only for emergencies, as the login form is turned off.
- Create the `grafana_admins` and `grafana_users` groups in LLDAP.
- Run the host setup at the top of `compose/grafana.yml`, which also makes the secret files readable by the containers.

## Maintenance

- **Changing the dashboard:** it can't be saved from the UI. Edit it there, export it as JSON, and replace the file in
  `docker/grafana/config/dashboards/`.
- **GeoIP database:** Alloy only loads it when it starts, so restart `grafana-alloy` now and then to use the latest copy.
