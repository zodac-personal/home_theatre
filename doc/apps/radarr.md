# Radarr

<img src="../../logos/radarr.png" alt="Radarr logo" width="64">

Finds, downloads and organises films, for [Emby](emby.md) to play. [Recyclarr](recyclarr.md) manages its quality settings.

| Item             | Details                                                                                                                                        |
|------------------|------------------------------------------------------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                                                                           |
| **Address**      | `radarr.<domain>`, LAN port `4000`                                                                                                             |
| **Compose file** | [`compose/servarr.yml`](../../compose/servarr.yml)                                                                                             |
| **Sign-in**      | OIDC, 2FA, one user only (`servarr_admins`); the API needs the API key                                                                         |
| **Data**         | `storage/radarr/`; media on the NAS                                                                                                            |
| **Backup**       | [Full backup](../backups.md#full-backups), with an [export](../backups.md#arr-exports); **System** > **Backup** > **Backup Now** (also weekly) |
| **Upstream**     | [Radarr/Radarr](https://github.com/Radarr/Radarr)                                                                                              |

Its settings and history are in SQLite databases in its `/config` directory. The database clean-up and the
app's own backups write a temporary copy there too (`SQLITE_TMPDIR`, `TMPDIR`), as it doesn't fit in the container's `/tmp` or `/run`.

## Sign-in

Radarr only supports a single user: the Authelia account whose verified email address, or `sub`, is `RADARR_OIDC_USER_IDENTIFIER` in
`env/servarr.env`. Everyone else is refused, even in `servarr_admins`.

Never set `RADARR__AUTH__REQUIRED` to `DisabledForLocalAddresses`: requests from Traefik come from a LAN address, so the login would be
off for everyone.

Anyone with the API key has full control of Radarr from the internet, so replace the key if it's ever exposed. [Doplarr](doplarr.md),
Recyclarr, Unpackerr, [Homarr](homarr.md), Prowlarr, Bazarr and [nzb360](nzb360.md) all hold a copy.

## Network settings

Radarr only answers to the host names in `RADARR__SERVER__ALLOWEDHOSTS`, which protects it from DNS rebinding (a malicious web page reaching it
through a browser on the LAN): `radarr.<domain>`, `radarr` (other containers) and Main's LAN IP ([Homarr](homarr.md#integrations) and the
backup's export). It always answers to `127.0.0.1` (the healthcheck). Anything else gets a `400` error. If something new can't connect, look
in the log for "does not match an allowed host".

`RADARR__SERVER__TRUSTEDNETWORKS` is SER's LAN IP, so that Radarr believes only Traefik about a request's original address and host name.
Never widen it to the LAN, as that would let a web page get past the allowed hosts.

Both are in the compose file, so change them there and not in the app. Leave **Bind Address** at `*`: with `127.0.0.1`, neither Traefik nor
the other apps could reach it.

## Files

Downloads and the library are on one mount (`/data`), so an import is a hardlink or an instant move, not a copy.
