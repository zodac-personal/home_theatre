# Sonarr

<img src="../../logos/sonarr.png" alt="Sonarr logo" width="64">

Finds, downloads and organises TV series, for [Emby](emby.md) to play. [Recyclarr](recyclarr.md) manages its quality settings.

| Item             | Details                                                                                                                                        |
|------------------|------------------------------------------------------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                                                                           |
| **Address**      | `sonarr.<domain>`, LAN port `4001`                                                                                                             |
| **Compose file** | [`compose/servarr.yml`](../../compose/servarr.yml)                                                                                             |
| **Sign-in**      | OIDC, 2FA, one user only (`servarr_admins`); the API needs the API key                                                                         |
| **Data**         | `storage/sonarr/`; media on the NAS                                                                                                            |
| **Backup**       | [Full backup](../backups.md#full-backups), with an [export](../backups.md#arr-exports); **System** > **Backup** > **Backup Now** (also weekly) |
| **Upstream**     | [Sonarr/Sonarr](https://github.com/Sonarr/Sonarr)                                                                                              |

Its settings and history are in SQLite databases in its `/config` directory. The database clean-up and the
app's own backups write a temporary copy there too (`SQLITE_TMPDIR`, `TMPDIR`), as it doesn't fit in the container's `/tmp` or `/run`.

## Sign-in

Sonarr only supports a single user: the Authelia account whose verified email address, or `sub`, is `SONARR_OIDC_USER_IDENTIFIER` in
`env/servarr.env`. Everyone else is refused, even in `servarr_admins`.

Never set `SONARR__AUTH__REQUIRED` to `DisabledForLocalAddresses`: requests from Traefik come from a LAN address, so the login would be
off for everyone.

Anyone with the API key has full control of Sonarr from the internet, so replace the key if it's ever exposed. [Doplarr](doplarr.md),
Recyclarr, Unpackerr, [Homarr](homarr.md), Prowlarr, Bazarr and [nzb360](nzb360.md) all hold a copy.

## Files

Downloads and the library are on one mount (`/data`), so an import is a hardlink or an instant move, not a copy.
