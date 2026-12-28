# AudioBookShelf

<img src="../../logos/audiobookshelf.png" alt="AudioBookShelf logo" width="64">

Library, reader and player for ebooks and audiobooks.

| Item             | Details                                                               |
|------------------|-----------------------------------------------------------------------|
| **Host**         | Main                                                                  |
| **Address**      | `book.<domain>` (`books.<domain>` redirects), LAN port `4005`         |
| **Compose file** | [`compose/audiobookshelf.yml`](../../compose/audiobookshelf.yml)      |
| **Sign-in**      | OIDC, 1FA (`admin` and `user`)                                        |
| **Data**         | `storage/audiobookshelf/`; books on the NAS                           |
| **Backup**       | [Full backup](../backups.md#full-backups); **Settings** > **Backups** |
| **Upstream**     | [advplyr/audiobookshelf](https://github.com/advplyr/audiobookshelf)   |

## Setup

- [Shelfmark](shelfmark.md#library) stores books as `<BOOKS_DIRECTORY>/<person>/<author>/<title>/<title>.epub` (or `.m4b`), so an
  ebook and its audiobook are one item here. Make one library per person, with the folder `/ebooks/<person>`, and choose who can open it
  under **Settings** > **Users**.
- It reads the covers in the books, and keeps author pictures itself. The books are mounted read-only.
- OIDC is set up in AudioBookShelf's own settings, not in the compose file. The `AudioBookShelf OIDC` client is in
  `docker/authelia/config/configuration.yml`.

### Email

To send books to an e-reader, set up a mail server under **Settings** > **Email**. For Gmail, the password is an app password:

![AudioBookShelf email settings, for Gmail](../abs_email_config.png)

## Backups

**Settings** > **Backups** > **Create Backup** makes a file with the database (users, progress and settings), and the items' and
authors' metadata and covers, but not the books. To load one, also on a new server, use **Upload Backup** and then restore it. It
replaces everything there.

Each [full backup](../backups.md#export-keys) makes one too, with `BACKUP_AUDIOBOOKSHELF_API_KEY`. It stays in AudioBookShelf and
counts towards **Number of backups to keep** (2 by default), so AudioBookShelf deletes its oldest one to make room.
