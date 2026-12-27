# Emby

<img src="../../logos/emby.png" alt="Emby logo" width="64">

The media server for films, series, live TV, sport, music and books. Live TV comes from [Dispatcharr](dispatcharr.md), and
[Tracearr](tracearr.md) keeps its statistics.

| Item             | Details                                                                         |
|------------------|---------------------------------------------------------------------------------|
| **Host**         | Main                                                                            |
| **Address**      | `emby.<domain>`, LAN port `8096`                                                |
| **Compose file** | [`compose/emby.yml`](../../compose/emby.yml)                                    |
| **Sign-in**      | Its own login, checked against LLDAP by its LDAP plugin                         |
| **Data**         | `storage/emby/`; media on the NAS                                               |
| **Backup**       | [Full backup](../backups.md#full-backups); the Backup & Restore plugin, nightly |
| **Upstream**     | [emby.media](https://emby.media/)                                               |

## Sign-in

Emby isn't behind Authelia, as its TV and mobile apps couldn't sign in through it. Its LDAP plugin checks each login against
[LLDAP](lldap.md) on SER, over LDAPS on port `6360`:

- The plugin binds as `emby`, a read-only LLDAP account (`lldap_strict_readonly`).
- It only trusts the certificate whose thumbprint is saved in the plugin. After replacing LLDAP's certificate, save the new
  thumbprint, or every LDAP user is locked out.
- Restoring an Emby backup from before 2026-12-26 brings back the old plugin settings (port `3890`, user `admin`). Enter the
  current ones again.

If LLDAP is down, only Emby's local administrator can sign in.

## NAS

Emby removes from its library whatever it can't find on disk, watch history included. The container therefore refuses to start
when the NAS isn't mounted ("bind source path does not exist"). Mount the NAS, then start Emby again. The mount requirements are
in `env/shared/media-paths.env.template`.

## Transcoding

Emby transcodes on Main's AMD GPU (VA-API), which needs Emby Premiere. Turn it on in **Settings** > **Transcoding**, and leave the
VA-API H.265 encoder unticked: Chrome asks for H.265, then fails to play it.

## Backups

The Backup & Restore plugin runs every night into `storage/emby/backup/`, and keeps 14 dated copies of the databases. For lost
media or a damaged library, restore one of those first: the `emby-recover` Claude skill walks through it. A restore of the `emby`
container group from a [full backup](../backups.md#restoring) puts back all of Emby's storage as it was at that backup.

A full library scan takes days, so it's the last resort.
