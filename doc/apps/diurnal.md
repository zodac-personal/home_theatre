# Diurnal

<img src="../../logos/diurnal.png" alt="Diurnal logo" width="64">

A private journal, with a separate diary for each user. Notes are encrypted with a key from its env file.

| Item             | Details                                                                          |
|------------------|----------------------------------------------------------------------------------|
| **Host**         | Main                                                                             |
| **Address**      | `diurnal.<domain>`, LAN port `4021`                                              |
| **Compose file** | [`compose/diurnal.yml`](../../compose/diurnal.yml)                               |
| **Sign-in**      | OIDC, admins 2FA (`diurnal_admins`), users 1FA (`diurnal_users`)                 |
| **Data**         | `storage/diurnal-db/`                                                            |
| **Backup**       | [Full backup](../backups.md#full-backups); **Settings** exports one user's diary |
| **Upstream**     | [zodac/diurnal](https://github.com/zodac/diurnal)                                |

## Setup

Set `DIURNAL_NOTE_ENCRYPTION_KEY` in `env/diurnal.env` before the first start, and keep a copy in a password manager: without it,
the notes in a database backup can't be read.

Sign-in is OIDC only. Its password login and registration are both off, and opening the site goes straight to Authelia.
