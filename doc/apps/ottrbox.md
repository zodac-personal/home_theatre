# Ottrbox

<img src="../../logos/ottrbox.png" alt="Ottrbox logo" width="64">

Shares files through links, with optional passwords and expiry dates.

| Item             | Details                                                                       |
|------------------|-------------------------------------------------------------------------------|
| **Host**         | Main                                                                          |
| **Address**      | `ftp.<domain>`, LAN port `4020`                                               |
| **Compose file** | [`compose/ottrbox.yml`](../../compose/ottrbox.yml)                            |
| **Sign-in**      | OIDC, admins 2FA (`ftp_admins`), users 1FA (`ftp_users`)                      |
| **Data**         | Database and uploads in `FTP_DIRECTORY` on the NAS; `storage/ottrbox/images/` |
| **Backup**       | [Full backup](../backups.md#full-backups); not the shares (see below)         |
| **Upstream**     | [aottr/ottrbox](https://github.com/aottr/ottrbox)                             |

## Backups

Ottrbox keeps its data directory in `FTP_DIRECTORY` (`env/shared/media-paths.env`), on the NAS. The [full backup](../backups.md) only
covers files inside the repository's directory, so it holds the custom images but **not** the shares themselves.

[FileBrowser](filebrowser.md)'s `shared` source is the same directory.
