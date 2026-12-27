# Unpackerr

<img src="../../logos/unpackerr.png" alt="Unpackerr logo" width="64">

Extracts downloads that arrive as archives, so that Lidarr, Radarr, Readarr and Sonarr can import them.

| Item             | Details                                                       |
|------------------|---------------------------------------------------------------|
| **Host**         | Main                                                          |
| **Address**      | None                                                          |
| **Compose file** | [`compose/servarr.yml`](../../compose/servarr.yml)            |
| **Sign-in**      | None                                                          |
| **Data**         | `storage/unpackerr/`                                          |
| **Backup**       | [Full backup](../backups.md#full-backups)                     |
| **Upstream**     | [Unpackerr/unpackerr](https://github.com/Unpackerr/unpackerr) |

All of its settings are environment variables in the compose file, and its web page is off. It holds the API key of each *arr app, from
`env/servarr.env`. Its log is `storage/unpackerr/config/unpackerr.log`.
