# Traefik

<img src="../../logos/traefik.png" alt="Traefik logo" width="64">

The reverse proxy. Every public hostname goes through Cloudflare to Traefik, which checks the sign-in and passes the request to the
app. SER's instance serves the apps on Main and SER; Oracle has its own, for the status page only.

| Item             | Details                                                                                                                                                                          |
|------------------|----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| **Host**         | SER and Oracle                                                                                                                                                                   |
| **Address**      | `traefik.<domain>` (SER); port `5555` (Oracle)                                                                                                                                   |
| **Compose file** | [`compose/traefik.yml`](../../compose/traefik.yml), [`compose/traefik-kop.yml`](../../compose/traefik-kop.yml), [`compose/traefik-oracle.yml`](../../compose/traefik-oracle.yml) |
| **Sign-in**      | Forward-auth, 2FA (`traefik_admins`) on SER; none on Oracle                                                                                                                      |
| **Data**         | `storage/traefik/`, `storage/traefik-provider/`, `storage/traefik-oracle/`                                                                                                       |
| **Backup**       | [Full backup](../backups.md#full-backups)                                                                                                                                        |
| **Upstream**     | [traefik/traefik](https://github.com/traefik/traefik), [jittering/traefik-kop](https://github.com/jittering/traefik-kop)                                                         |

## How it works

| Container          | Host   | Role                                                                                 |
|--------------------|--------|--------------------------------------------------------------------------------------|
| `traefik`          | SER    | The proxy for every app on Main and SER                                              |
| `traefik-provider` | SER    | A Valkey instance that holds the routes of Main's apps                               |
| `traefik-kop`      | Main   | Reads the labels of Main's containers, and writes their routes to `traefik-provider` |
| `traefik-oracle`   | Oracle | A separate proxy for [Uptime Kuma](uptime-kuma.md), with its routes in files         |

When an app is down, or a hostname doesn't exist, Traefik redirects to the status page.

[Reverse proxy security](../reverse-proxy.md) covers the certificates, Cloudflare and the link between `traefik-kop` and
`traefik-provider`.

## Maintenance

- **Access logs** are never rotated, and include full URLs with any API keys in them. Truncate them in place now and then: the command is
  above the `user:` line in each compose file.
- **A new app on Main doesn't appear:** check the log of `traefik-kop` on Main first. It should show `publishing ...` lines.
- **Oracle's routes** (`docker/traefik/config/dynamic_configs_oracle/`) are only read at start, so restart `traefik-oracle` after
  changing one.
