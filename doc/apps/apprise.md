# Apprise

<img src="../../logos/apprise.png" alt="Apprise logo" width="64">

Sends notifications on behalf of the other apps. Each app posts to one Apprise URL, and Apprise passes the message on to
Discord.

| Item             | Details                                                        |
|------------------|----------------------------------------------------------------|
| **Host**         | SER                                                            |
| **Address**      | `apprise.<domain>`                                             |
| **Compose file** | [`compose/apprise.yml`](../../compose/apprise.yml)             |
| **Sign-in**      | Forward-auth, 2FA (`apprise_admins`); `POST /notify/*` is open |
| **Data**         | `storage/apprise/`                                             |
| **Backup**       | [Full backup](../backups.md#full-backups)                      |
| **Upstream**     | [caronc/apprise-api](https://github.com/caronc/apprise-api)    |

## Configurations

Each app has its own configuration in Apprise's UI, saved under a key and holding a Discord webhook URL. The app then posts to
`https://apprise.<domain>/notify/<key>`.

Anyone who knows a key can send notifications with it, as Authelia lets `POST /notify/*` through without a login. So every key is
the app's name, an underscore and a random suffix, `<app>_<random>`: the name shows what it's for, and the suffix stops it being
guessed. Make one with:

```bash
echo "uptime-kuma_$(openssl rand -hex 16)"
```

Keys can hold letters, digits, `_` and `-`, up to 128 characters. Treat the whole key as a secret, and never write a real one in
this repo.

Apprise answers a key it doesn't know with `204` (no content), not an error, so an app with a mistyped key can look as if it
works. After changing a key, send a test and check that it arrives in Discord.

| Used by                                   | Key                    | Where the key is set                                                                                          | Options on the `discord://` URL |
|-------------------------------------------|------------------------|---------------------------------------------------------------------------------------------------------------|---------------------------------|
| [Uptime Kuma](uptime-kuma.md)             | `uptime-kuma_<random>` | `UPTIME_KUMA_APPRISE_URL` in `env/autokuma.env`                                                               | `format=markdown&fields=no`     |
| [Speedtest Watcher](speedtest-watcher.md) | `speedtest_<random>`   | Its **Settings** > **Integrations** > **Apprise**                                                             | `format=markdown&fields=no`     |
| [LANCensus](lancensus.md)                 | `lancensus_<random>`   | Its **Settings** > **Notifications** (`LANCENSUS_APPRISE_URL` in `env/lancensus.env` only for a new database) | `format=markdown`               |
| [Reitti](reitti.md)                       | `reitti_<random>`      | Its **Settings** > **Notifications** > **Apprise**, for each user                                             | `format=markdown`               |

Alerts about SER itself, Apprise included, skip Apprise and go straight to Discord (`UPTIME_KUMA_NOTIFICATION_CHANNEL` in
`env/autokuma-ser.env`).
