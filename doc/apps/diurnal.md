# Diurnal

<img src="../../logos/diurnal.png" alt="Diurnal logo" width="64">

A private journal, with a separate diary for each user. Notes are encrypted with a key that is kept outside the database.

| Item             | Details                                                                             |
|------------------|-------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                |
| **Address**      | `diurnal.<domain>`, LAN port `4021`                                                 |
| **Compose file** | [`compose/diurnal.yml`](../../compose/diurnal.yml)                                  |
| **Sign-in**      | OIDC, admins 2FA (`diurnal_admins`), users 1FA (`diurnal_users`)                    |
| **Data**         | `storage/diurnal-db/`                                                               |
| **Backup**       | [Full backup](../backups.md#full-backups), with an [export](#backups) for each user |
| **Upstream**     | [zodac/diurnal](https://github.com/zodac/diurnal)                                   |

## Setup

Its secrets are files in `env/secrets/`, each with a `.template`: `diurnal_db_password`, `diurnal_note_encryption_key` and
`diurnal_oidc_client_secret`. Create them before the first start, then give them to the container's user with the command above
`diurnal`'s `user:` line in the compose file. Make the note encryption key with `openssl rand -base64 32`, and keep a copy in a password
manager: without it, the notes in a database backup can't be read.

Sign-in is OIDC only. Its password login and registration are both off, and opening the site goes straight to Authelia.

## Backups

The [full backup](../backups.md) dumps `diurnal-db`, which holds everything, but its notes can only be read with the key in
`env/secrets/diurnal_note_encryption_key`. It also saves each user's own export (the zip **Settings** downloads: actions, counts, notes,
attachments and settings) in the snapshot, as `backup_work/diurnal/diurnal-export_<name>_v<version>_<time>.zip`. These aren't encrypted,
other than by the backup repository itself.

Each user has to opt in, as an API key only opens its owner's diary:

1. The user signs in and creates a key under **Settings** > **Account** > **API key**.
2. Add it to `BACKUP_DIURNAL_API_KEYS` in `env/backup.env` on Main, as `"<name>=<API key>"`.

A key doesn't expire, and can change the diary as well as read it. Logging out everywhere, or removing the user from Authelia's groups,
doesn't stop it: delete it in **Settings**. If a key is missing or no longer works, that export fails: a
full backup carries on without it, but a backup of only `diurnal` stops.

To load an export, use the import in **Settings**. It replaces everything in that account.
