# Reitti

<img src="../../logos/reitti.png" alt="Reitti logo" width="64">

Location history on a map, in place of Google Maps Timeline. Phones send their location with OwnTracks.

| Item             | Details                                                                                        |
|------------------|------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                           |
| **Address**      | `map.<domain>` (`reitti.<domain>` redirects), LAN port `4010`                                  |
| **Compose file** | [`compose/reitti.yml`](../../compose/reitti.yml)                                               |
| **Sign-in**      | OIDC, admins 2FA (`reitti_admins`), users 1FA (`reitti_users`)                                 |
| **Data**         | `storage/reitti/`, `storage/reitti-db/`, `storage/reitti-cache/`, `storage/reitti-tile-cache/` |
| **Backup**       | [Full backup](../backups.md#full-backups)                                                      |
| **Upstream**     | [dedicatedcode/reitti](https://github.com/dedicatedcode/reitti)                                |

## Sign-in

Reitti's own password login is off (`DISABLE_LOCAL_LOGIN`), so its login page only shows the Authelia button. API tokens, which
OwnTracks uses, still work.

## Phone apps

Reitti gets each phone's location from OwnTracks, a third-party app, which sends it with a `POST` and one of Reitti's API tokens:

- **Android:** [OwnTracks](https://play.google.com/store/apps/details?id=org.owntracks.android)
- **iOS:** [OwnTracks](https://apps.apple.com/app/owntracks/id692424691)

## Notifications

Sent to Discord through [Apprise](apprise.md), mainly to catch a phone that stops sending its location, as Uptime Kuma can't see
that. They're set for each user, under **Settings** > **Notifications**, and each card there has its own **Save**:

- **Notification Channels** > **Apprise**: enabled, with base URL `https://apprise.<domain>` and the key `reitti_<random>`
  ([how to make one](apprise.md#configurations)). Use **Send test notification**, and check that it arrives in Discord.
- **Notification Types**: only **Device inactivity** and **Failed jobs** are on. Inactivity is set for each device, at `168` hours
  (7 days). Turn on **Notify** for a new phone, and leave it off for retired devices, which would alert straight away.

It alerts once when a device goes quiet, and not when it's back.

## Behaviour to know about

- The database is PostGIS, not plain PostgreSQL, and its directory is `storage/reitti-db/data/`. See
  [Database upgrades](../database-upgrades.md).
- `reitti-tile-cache` writes its nginx configuration to `storage/reitti-tile-cache/nginx.conf` at every start. The file must
  exist, and belong to ID `2104`: the comment above `reitti`'s `user:` line in the compose file has the command.
