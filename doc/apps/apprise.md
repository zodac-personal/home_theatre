# Apprise

<img src="../../logos/apprise.png" alt="Apprise logo" width="64">

Sends notifications on behalf of the other apps. Each app posts to one Apprise URL, and Apprise passes the message on to
Discord.

| Item             | Details                                                        |
|------------------|----------------------------------------------------------------|
| **Host**         | SER                                                            |
| **Address**      | `apprise.<domain>`, LAN port `5007`                            |
| **Compose file** | [`compose/apprise.yml`](../../compose/apprise.yml)             |
| **Sign-in**      | Forward-auth, 2FA (`apprise_admins`); `POST /notify/*` is open |
| **Data**         | `storage/apprise/`                                             |
| **Backup**       | [Full backup](../backups.md#full-backups)                      |
| **Upstream**     | [caronc/apprise-api](https://github.com/caronc/apprise-api)    |

## Configurations

Each app has its own configuration in Apprise's UI, saved under a key and holding a Discord webhook URL. The app then posts to
`https://apprise.<domain>/notify/<key>`.

Anyone who knows a key can send notifications with it, as Authelia lets `POST /notify/*` through without a login. Use a random
key (`openssl rand -hex 16`) for every new configuration.

| Used by                                   | Where the key is set                                  | Options on the `discord://` URL |
|-------------------------------------------|-------------------------------------------------------|---------------------------------|
| [Uptime Kuma](uptime-kuma.md)             | `UPTIME_KUMA_APPRISE_URL` in `env/autokuma.env`       | `format=markdown&fields=no`     |
| [Speedtest Watcher](speedtest-watcher.md) | Its **Settings** > **Integrations** > **Apprise**     | `format=markdown&fields=no`     |
| [LANCensus](lancensus.md)                 | `LANCENSUS_APPRISE_URL` in `env/lancensus.env`, once  | `format=markdown`               |

Alerts about SER itself, Apprise included, skip Apprise and go straight to Discord (`UPTIME_KUMA_NOTIFICATION_CHANNEL` in
`env/autokuma-ser.env`).
