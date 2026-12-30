# Prowlarr

<img src="../../logos/prowlarr.png" alt="Prowlarr logo" width="64">

Manages the torrent indexers in one place, and passes them on to Lidarr, Radarr and Sonarr. [Shelfmark](shelfmark.md) searches through it too.

| Item             | Details                                                                                                                                        |
|------------------|------------------------------------------------------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                                                                           |
| **Address**      | `prowlarr.<domain>`, LAN port `4016`                                                                                                           |
| **Compose file** | [`compose/prowlarr.yml`](../../compose/prowlarr.yml)                                                                                           |
| **Sign-in**      | Forward-auth, 2FA (`servarr_admins`); `/api` also takes the `nzb360` account                                                                   |
| **Data**         | `storage/prowlarr/`                                                                                                                            |
| **Backup**       | [Full backup](../backups.md#full-backups), with an [export](../backups.md#arr-exports); **System** > **Backup** > **Backup Now** (also weekly) |
| **Upstream**     | [Prowlarr/Prowlarr](https://github.com/Prowlarr/Prowlarr)                                                                                      |

Its settings and history are in SQLite databases in its `/config` directory. The database clean-up and the
app's own backups write a temporary copy there too (`SQLITE_TMPDIR`, `TMPDIR`), as it doesn't fit in the container's `/tmp` or `/run`.

## Sign-in

Authelia is the only login: Prowlarr's own is set to **External**. Its public API needs an Authelia login as well as the API key; see
[nzb360](nzb360.md). [Homarr](homarr.md#integrations) uses the LAN port instead, and the other *arr apps use `http://prowlarr:9696`
over the Docker network.

## Network settings

Prowlarr only answers to the host names in `PROWLARR__SERVER__ALLOWEDHOSTS`, which protects it from DNS rebinding (a malicious web page reaching it
through a browser on the LAN): `prowlarr.<domain>`, `prowlarr` (other containers) and Main's LAN IP ([Homarr](homarr.md#integrations) and the
backup's export). It always answers to `127.0.0.1` (the healthcheck). Anything else gets a `400` error. If something new can't connect, look
in the log for "does not match an allowed host".

`PROWLARR__SERVER__TRUSTEDNETWORKS` is SER's LAN IP, so that Prowlarr believes only Traefik about a request's original address and host name.
Never widen it to the LAN, as that would let a web page get past the allowed hosts.

Both are in the compose file, so change them there and not in the app. Leave **Bind Address** at `*`: with `127.0.0.1`, neither Traefik nor
the other apps could reach it.
