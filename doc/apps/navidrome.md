# Navidrome

<img src="../../logos/navidrome.png" alt="Navidrome logo" width="64">

Streams the music and podcast library, to a browser or to any Subsonic app.

| Item             | Details                                                                                         |
|------------------|-------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                            |
| **Address**      | `music.<domain>` (`navidrome.<domain>` redirects), LAN port `4003`                              |
| **Compose file** | [`compose/navidrome.yml`](../../compose/navidrome.yml)                                          |
| **Sign-in**      | Forward-auth with `Remote-User`, 1FA (`navidrome_admins`); `/rest/*` uses Navidrome's own login |
| **Data**         | `storage/navidrome/`; music on the NAS                                                          |
| **Backup**       | [Full backup](../backups.md#full-backups)                                                       |
| **Upstream**     | [navidrome/navidrome](https://github.com/navidrome/navidrome)                                   |

## Sign-in

- **In a browser**, Authelia signs you in, and passes your username to Navidrome in the `Remote-User` header. Navidrome only trusts
  that header from SER's IP address.
- **In a Subsonic app**, use your Navidrome username and password. Those apps call `/rest/*`, which Authelia lets through.

## Phone apps

- **Android:** [Symfonium](https://play.google.com/store/apps/details?id=app.symfonik.music.player), a third-party
  app. It's a Subsonic app, so it signs in [as above](#sign-in)

## Data

The music directories are mounted from the NAS, and the library is scanned every 24 hours. Navidrome's database holds the users,
playlists, ratings and play counts. If it's lost without a backup, creating the admin user again and rescanning brings back
everything but those.

`env/secrets/navidrome_config` holds the Last.fm API key and secret, for artist information and scrobbling.
