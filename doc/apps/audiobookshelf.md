# AudioBookShelf

<img src="../../logos/audiobookshelf.png" alt="AudioBookShelf logo" width="64">

Library, reader and player for ebooks and audiobooks.

| Item             | Details                                                                                    |
|------------------|--------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                       |
| **Address**      | `book.<domain>` (`books.<domain>` and `audiobookshelf.<domain>` redirect), LAN port `4005` |
| **Compose file** | [`compose/audiobookshelf.yml`](../../compose/audiobookshelf.yml)                           |
| **Sign-in**      | OIDC, admins 2FA (`admin`), users 1FA (`user`)                                             |
| **Data**         | `storage/audiobookshelf/`; books on the NAS                                                |
| **Backup**       | [Full backup](../backups.md#full-backups); **Settings** > **Backups**                      |
| **Upstream**     | [advplyr/audiobookshelf](https://github.com/advplyr/audiobookshelf)                        |

## Setup

- [Shelfmark](shelfmark.md#library) stores books as `<BOOKS_DIRECTORY>/<username>/<author>/(<year>) <title>/<title>.epub` (or
  `.m4b`), so an ebook and its audiobook are one item here.
- Make one library per person, with any name and the folder `/ebooks/<username>`, and choose who can open it under **Settings** >
  **Users**. `/ebooks` is where `BOOKS_DIRECTORY` is mounted in the container, not a folder on the NAS.
- [Bragibooks](bragibooks.md) turns an audiobook in several files, or one without chapters or details, into a single M4B. If the book still shows its
  old chapters afterwards, [clear its saved details](bragibooks.md#audiobookshelf-still-shows-the-old-chapters).
- It uses the `metadata.opf` and cover that [Shelfmark's script](shelfmark.md#metadata-for-audiobookshelf) puts beside each book, and keeps
  author pictures itself. The books are mounted read-only.
- If books show **Invalid Cover**, use **Settings** > **Purge All Cache**, then reload the page without the browser's cache (Ctrl+Shift+R).
- OIDC is set up in AudioBookShelf's own settings, not in the compose file. Keep **Password Authentication** off there, or admins can skip
  the second factor. The `AudioBookShelf OIDC` client is in
  `docker/authelia/config/configuration.yml`.

### Email

To send books to an e-reader, set up a mail server under **Settings** > **Email**. For Gmail, the password is an app password:

![AudioBookShelf email settings, for Gmail](../abs_email_config.png)

## Phone apps

- **Android:** [Audiobookshelf](https://play.google.com/store/apps/details?id=com.audiobookshelf.app), the official app
- **iOS:** [Still](https://apps.apple.com/app/still-for-audiobookshelf/id6754208326), a third-party app

## Backups

**Settings** > **Backups** > **Create Backup** makes a file with the database (users, progress and settings), and the items' and
authors' metadata and covers, but not the books. To load one, also on a new server, use **Upload Backup** and then restore it. It
replaces everything there.

Each [full backup](../backups.md#export-keys) makes one too, with `BACKUP_AUDIOBOOKSHELF_API_KEY`. It stays in AudioBookShelf and
counts towards **Number of backups to keep** (2 by default), so AudioBookShelf deletes its oldest one to make room.
