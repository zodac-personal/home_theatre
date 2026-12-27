# Reitti

<img src="../../logos/reitti.png" alt="Reitti logo" width="64">

Location history on a map, in place of Google Maps Timeline. Phones send their location with OwnTracks.

| Item             | Details                                                                                        |
|------------------|------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                           |
| **Address**      | `map.<domain>`, LAN port `4010`                                                                |
| **Compose file** | [`compose/reitti.yml`](../../compose/reitti.yml)                                               |
| **Sign-in**      | OIDC, admins 2FA (`reitti_admins`), users 1FA (`reitti_users`)                                 |
| **Data**         | `storage/reitti/`, `storage/reitti-db/`, `storage/reitti-cache/`, `storage/reitti-tile-cache/` |
| **Backup**       | [Full backup](../backups.md#full-backups)                                                      |
| **Upstream**     | [dedicatedcode/reitti](https://github.com/dedicatedcode/reitti)                                |

## Sign-in

Reitti's own password login is off (`DISABLE_LOCAL_LOGIN`), so its login page only shows the Authelia button. API tokens, which
OwnTracks uses, still work.

## Behaviour to know about

- The database is PostGIS, not plain PostgreSQL, and its directory is `storage/reitti-db/data/`. See
  [Database upgrades](../database-upgrades.md).
- `reitti-tile-cache` writes its nginx configuration to `storage/reitti-tile-cache/nginx.conf` at every start. The file must
  exist, and belong to ID `2104`: the comment above `reitti`'s `user:` line in the compose file has the command.
