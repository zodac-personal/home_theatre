# Lidarr

<img src="../../logos/lidarr.png" alt="Lidarr logo" width="64">

Finds, downloads and organises music, for [Navidrome](navidrome.md) to play.

| Item             | Details                                                                                                                                        |
|------------------|------------------------------------------------------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                                                                           |
| **Address**      | `lidarr.<domain>`, LAN port `4002`                                                                                                             |
| **Compose file** | [`compose/servarr.yml`](../../compose/servarr.yml)                                                                                             |
| **Sign-in**      | Forward-auth, 2FA (`servarr_admins`); `/api` also takes the `nzb360` account                                                                   |
| **Data**         | `storage/lidarr/`; music on the NAS                                                                                                            |
| **Backup**       | [Full backup](../backups.md#full-backups), with an [export](../backups.md#arr-exports); **System** > **Backup** > **Backup Now** (also weekly) |
| **Upstream**     | [Lidarr/Lidarr](https://github.com/Lidarr/Lidarr)                                                                                              |

Its settings and history are in SQLite databases in its `/config` directory. The database clean-up and the
app's own backups write a temporary copy there too (`SQLITE_TMPDIR`, `TMPDIR`), as it doesn't fit in the container's `/tmp` or `/run`.

## Sign-in

Authelia is the only login: Lidarr's own is set to **External**. Its public API needs an Authelia login as well as the API key; see
[nzb360](nzb360.md). [Homarr](homarr.md#integrations) uses the LAN port instead.

## Network settings

Lidarr only answers to the host names in `LIDARR__SERVER__ALLOWEDHOSTS`, which protects it from DNS rebinding (a malicious web page reaching it
through a browser on the LAN): `lidarr.<domain>`, `lidarr` (other containers) and Main's LAN IP ([Homarr](homarr.md#integrations) and the
backup's export). It always answers to `127.0.0.1` (the healthcheck). Anything else gets a `400` error. If something new can't connect, look
in the log for "does not match an allowed host".

`LIDARR__SERVER__TRUSTEDNETWORKS` is SER's LAN IP, so that Lidarr believes only Traefik about a request's original address and host name.
Never widen it to the LAN, as that would let a web page get past the allowed hosts.

Both are in the compose file, so change them there and not in the app. Leave **Bind Address** at `*`: with `127.0.0.1`, neither Traefik nor
the other apps could reach it.
