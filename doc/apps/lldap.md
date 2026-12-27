# LLDAP

<img src="../../logos/lldap.png" alt="LLDAP logo" width="64">

The user directory: every person, service account and group. [Authelia](authelia.md) and [Emby](emby.md) check logins against it.

| Item             | Details                                                     |
|------------------|-------------------------------------------------------------|
| **Host**         | SER                                                         |
| **Address**      | `lldap.<domain>`, LAN ports `17170` (UI) and `6360` (LDAPS) |
| **Compose file** | [`compose/lldap.yml`](../../compose/lldap.yml)              |
| **Sign-in**      | Its own login: Authelia needs LLDAP to sign anyone in       |
| **Data**         | `storage/lldap/`, `storage/lldap-db/`                       |
| **Backup**       | [Full backup](../backups.md#full-backups)                   |
| **Upstream**     | [lldap/lldap](https://github.com/lldap/lldap)               |

## Setup

Its secrets are files in `env/secrets/` (`lldap_*`). The comment above `lldap`'s `user:` line in the compose file has the host
setup, including the commands that make the LDAPS certificate for Emby.

## Users and groups

Each app has its own groups, named `<app>_admins` and `<app>_users`; the [README](../../README.md#authentication) links to each
app's page, which names them. To give someone access to an app, add them to its group.

These accounts belong to services, not people:

| Account    | Used by                  | Groups                             |
|------------|--------------------------|------------------------------------|
| `authelia` | Authelia, to check users | `lldap_password_manager` only      |
| `emby`     | Emby's LDAP plugin       | `lldap_strict_readonly` only       |
| `nzb360`   | [nzb360](nzb360.md)      | `qbittorrent_admins` only          |

Never add `nzb360` to `servarr_admins`: its password alone would then open Lidarr, Prowlarr and Readarr.
