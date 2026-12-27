# Bazarr

<img src="../../logos/bazarr.png" alt="Bazarr logo" width="64">

Finds and downloads subtitles for the films and series in [Radarr](radarr.md) and [Sonarr](sonarr.md). Whisper, a speech
recognition service in the same compose file, generates subtitles when none can be found.

| Item             | Details                                                                                                                                        |
|------------------|------------------------------------------------------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                                                                           |
| **Address**      | `bazarr.<domain>`, LAN port `4009`                                                                                                             |
| **Compose file** | [`compose/bazarr.yml`](../../compose/bazarr.yml)                                                                                               |
| **Sign-in**      | Forward-auth, 2FA (`servarr_admins`); `/api` needs only the API key                                                                            |
| **Data**         | `storage/bazarr/`, `storage/whisper/`; media on the NAS                                                                                        |
| **Backup**       | [Full backup](../backups.md#full-backups), with an [export](../backups.md#arr-exports); **System** > **Backup** > **Backup Now** (also weekly) |
| **Upstream**     | [morpheus65535/bazarr](https://github.com/morpheus65535/bazarr), [whisper-asr-webservice](https://github.com/ahmetoner/whisper-asr-webservice) |

## Behaviour to know about

- Bazarr sees the media at the same paths as Radarr and Sonarr, so it needs no path mappings.
- Whisper has no published port. It uses the `small.en` model, so it only handles English audio.
- Bazarr has no login of its own turned on: Authelia is the only one. Its public API is protected by the API key alone.
