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
- Whisper has no published port. It uses the `small` model, which handles other languages as well as English. Don't change it to an
  English-only one (`small.en`): Bazarr asks Whisper for the language of any file whose audio has no language tag, and since Whisper
  2.0.0 those models answer with an error, so such files would get no subtitles.
- Whisper runs the `whisperx` engine, which lines each word up with the audio, as subtitles from `faster_whisper` drifted out of
  sync around music and silence. It needs an alignment model for the language spoken, and downloads it the first time (360 MB for
  English). It has one for 41 languages: for audio in any other, Whisper answers with an error and there are no subtitles.
- Whisper's subtitles can still appear a few seconds early after loud music, which it can mistake for speech. `ASR_VAD_THRESHOLD` in the
  compose file makes that rarer: lower it if quiet speech gets no subtitles. Bazarr doesn't correct the timing of an episode's
  subtitles from Whisper, as their score (61%) is just over its limit for syncing (60%).
- Whisper unloads its model after 5 minutes without a request, to free memory. The next request takes a few seconds longer.
- Bazarr has no login of its own turned on: Authelia is the only one. Its public API is protected by the API key alone.
- Bazarr only answers to the host names in **Settings** > **Application** > **General** > **Allowed hosts**, which protects it from DNS
  rebinding (a malicious web page reaching it through a browser on the LAN). It needs three, without `https://` or a port:
  `bazarr.<domain>`, `127.0.0.1` (the healthcheck) and Main's LAN IP (the backup's export). If something new can't connect, look in the
  log for "Refused request for host".
