# Dispatcharr

<img src="../../logos/dispatcharr.png" alt="Dispatcharr logo" width="64">

Dispatcharr sits between the IPTV sources and Emby. It imports the IPTV provider's M3U/EPG and [Tunarr](tunarr.md)'s, and lets us
filter, rename and renumber channels, so [Emby](emby.md) only sees a curated subset.

| Item             | Details                                                                                                                           |
|------------------|-----------------------------------------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                                                              |
| **Address**      | `dispatcharr.<domain>`, LAN port `9191`                                                                                           |
| **Compose file** | [`compose/emby.yml`](../../compose/emby.yml)                                                                                      |
| **Sign-in**      | Forward-auth, 2FA (`dispatcharr_admins`), then its own login or `Remote-User`                                                     |
| **Data**         | `storage/dispatcharr/`, `storage/dispatcharr-db/`, `storage/dispatcharr-media/`                                                   |
| **Backup**       | [Full backup](../backups.md#full-backups); **Settings** > **Backups** (also scheduled), written to `storage/dispatcharr/backups/` |
| **Upstream**     | [Dispatcharr/Dispatcharr](https://github.com/Dispatcharr/Dispatcharr)                                                             |

## Setup

1. Do the host setup in the comment above `dispatcharr`'s `PUID`/`PGID` in `compose/emby.yml` (storage directories and
   the secret key file), then start the stack.
2. Create the admin account from the LAN at `http://<main host IP>:9191`. First-time setup is only accepted from a
   private network, and requests through Cloudflare/Traefik arrive from your public IP.
3. Optional, to skip Dispatcharr's own login: create a Dispatcharr user with the same username as your LLDAP account,
   then under **Settings** > **Reverse Proxy Auth** turn it on with the header `Remote-User`. Only Traefik (the
   `REVERSE_PROXY_HOST_IP` in `DISPATCHARR_TRUSTED_PROXIES`) is trusted to send it, and Authelia overwrites the header
   on every request. If it doesn't sign you in, the Dispatcharr logs name the peer IP it ignored.
4. Add the sources under **M3U & EPG Manager**:
    - The IPTV provider's M3U (or Xtream Codes login) and EPG. Set its maximum streams to the subscription's
      connection limit, and use the group filters to drop unwanted groups at import.
    - Tunarr's M3U and XMLTV, at `http://tunarr:8000/...` (copy the paths from Tunarr's web UI).
5. Under **Channels**, add the channels Emby should show (optionally in a channel profile, e.g. `emby`), then select
   them and use **Auto-Match EPG**. A channel only gets guide data automatically if its `tvg-id` exactly matches an
   entry from an EPG source that had already loaded; Dispatcharr ignores the guide URL embedded in an M3U, so each
   provider's XMLTV must be added as its own EPG source.
6. After matching, refresh each EPG source. Programme listings are only parsed for EPG entries mapped to a channel, so
   until a refresh the guide shows "no program data".
7. Turn off the daily refresh of Dispatcharr's built-in `custom` account. It holds manually added streams, so it has no
   M3U, but its refresh is on by default and logs "No M3U source available" every day. The UI can't edit this account
   (raised upstream in [Dispatcharr#2151](https://github.com/Dispatcharr/Dispatcharr/issues/2151); drop this step once fixed):

   ```bash
   docker exec --user 2217:2217 -w /app dispatcharr python manage.py shell -c '
   from apps.m3u.models import M3UAccount
   a = M3UAccount.get_custom_account(); a.refresh_interval = 0; a.save(); a.refresh_from_db()
   print(a.name, "refresh enabled:", a.refresh_task.enabled)
   '
   ```

## Emby

In Emby, under **Live TV**, replace the existing IPTV and Tunarr sources with:

- A **M3U Tuner** with the URL `http://dispatcharr:9191/output/m3u` (all channels) or `.../output/m3u/<profile>`, and
  its simultaneous stream limit set to `0` (Dispatcharr enforces the provider's limit itself).
- A **XmlTV** guide provider with the URL `http://dispatcharr:9191/output/epg` (or `.../output/epg/<profile>`).

Both are read over the Docker `emby` network. Dispatcharr only serves its M3U/EPG output to private networks by
default (**Settings** > **Network Access**), so keep that default. Switching sources rebuilds Emby's channel list,
so guide mappings, favourites and scheduled recordings tied to the old channels need redoing.

If Emby's guide refresh then fails with `OutOfMemoryException` (reading the old tuners' stored channels) or a
`NullReferenceException` in `LiveTvManager`, restart Emby. Emby 4.11 no longer keeps its tuners in
`./storage/emby/config/config/livetv.xml`, but still loads stale tuners from it: with Emby stopped, move that file aside.

Subtitles pass through when the source carries them (DVB subtitle tracks reach Emby with the default **Proxy** stream
profile). Most IPTV and web-restreamed channels carry none.

## Database version

`dispatcharr-db` stays on the PostgreSQL major version bundled in Dispatcharr's image: its in-app backups use that `pg_dump`,
which refuses a newer server. See [Database upgrades](../database-upgrades.md).
