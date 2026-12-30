# Bazarr

<img src="../../logos/bazarr.png" alt="Bazarr logo" width="64">

Finds and downloads subtitles for the films and series in [Radarr](radarr.md) and [Sonarr](sonarr.md). Whisper, a speech
recognition service in the same compose file, generates subtitles when none can be found.

| Item             | Details                                                                                                                                        |
|------------------|------------------------------------------------------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                                                                           |
| **Address**      | `bazarr.<domain>`, LAN port `4009`                                                                                                             |
| **Compose file** | [`compose/bazarr.yml`](../../compose/bazarr.yml)                                                                                               |
| **Sign-in**      | OIDC, 2FA, listed users only (`servarr_admins`); the API needs the API key                                                                     |
| **Data**         | `storage/bazarr/`, `storage/whisper/`; media on the NAS                                                                                        |
| **Backup**       | [Full backup](../backups.md#full-backups), with an [export](../backups.md#arr-exports); **System** > **Backup** > **Backup Now** (also weekly) |
| **Upstream**     | [morpheus65535/bazarr](https://github.com/morpheus65535/bazarr), [whisper-asr-webservice](https://github.com/ahmetoner/whisper-asr-webservice) |

## Sign-in

Bazarr signs you in through Authelia with OIDC, on the LAN port too. Its settings are in Bazarr itself, under **Settings** > **General** >
**Security**, not in the compose file:

| Setting            | Value                                                                                  |
|--------------------|----------------------------------------------------------------------------------------|
| Authentication     | OIDC                                                                                   |
| Issuer URL         | `https://auth.<domain>`                                                                |
| Client ID          | The `client_id` of `Bazarr OIDC` in `docker/authelia/config/configuration.yml`         |
| Client secret file | `/run/secrets/bazarr_oidc_client_secret`                                               |
| Redirect URI       | `https://bazarr.<domain>/auth/oidc/callback`                                           |
| Allowed subjects   | The `sub` of each user to let in. Everyone else is refused, even in `servarr_admins`   |
| Trusted Networks   | SER's LAN IP with `/32`, so that Bazarr believes only Traefik about who the visitor is |

To see each user's `sub` (the identifier with the service `openid`), on SER:

```bash
docker compose -f docker-compose-ser.yml exec authelia sh -c \
  'authelia storage user identifiers export --config /config/configuration.yml --file /tmp/ids.yml && cat /tmp/ids.yml; rm -f /tmp/ids.yml'
```

**If OIDC doesn't work,** go back to the password login, whose username and password were set before OIDC was turned on. On Main:

```bash
docker compose stop bazarr
sudo sed -i '/^auth:/,/^[a-z]/s/^  type: oidc$/  type: form/' storage/bazarr/config/config/config.yaml
docker compose up -d bazarr --wait
```

An invalid `type` there turns the login off altogether, and the page then gives the API key to anyone who opens it. To limit that, Traefik
checks every 10 seconds that a page which needs a login still refuses visitors, and closes the public address if it doesn't (the LAN port
stays open). So if `bazarr.<domain>` answers 503 while Bazarr is running, check `type` first, then that Main's LAN IP is still in
**Allowed hosts**. After an upgrade, a 503 could also mean that the page Traefik checks has changed (`compose/bazarr.yml`).

**Restoring a backup from before 2026-12-30** brings back a config with no login, so the public address stays closed until OIDC is set up
again. The LAN port is open to anyone until then.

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
- Anyone with the API key has full control of Bazarr from the internet, so replace the key if it's ever exposed. [nzb360](nzb360.md) holds
  a copy.
- Bazarr only answers to the host names in **Settings** > **Application** > **General** > **Allowed hosts**, which protects it from DNS
  rebinding (a malicious web page reaching it through a browser on the LAN). It needs three, without `https://` or a port:
  `bazarr.<domain>`, `127.0.0.1` (the healthcheck) and Main's LAN IP (the backup's export, and Traefik's login check). If something
  new can't connect, look in the log for "Refused request for host".
- Leave **Address**, on the same page, at `0.0.0.0`: with `127.0.0.1`, neither Traefik nor the LAN port would work.
