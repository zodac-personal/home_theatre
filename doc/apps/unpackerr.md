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

All of its settings are environment variables in the compose file, and its web page is off. It reads the API key of each
*arr app from `env/secrets/unpackerr_<app>_api_key`: update the file, and restart it, whenever an app's key changes (Recyclarr's copies of
Radarr's and Sonarr's keys are in `env/secrets/recyclarr_secrets`). Its log is `storage/unpackerr/config/unpackerr.log`.
