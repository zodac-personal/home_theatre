# AudioBookShelf

<img src="../../logos/audiobookshelf.png" alt="AudioBookShelf logo" width="64">

Library, reader and player for ebooks and audiobooks.

| Item             | Details                                                             |
|------------------|---------------------------------------------------------------------|
| **Host**         | Main                                                                |
| **Address**      | `book.<domain>` (`books.<domain>` redirects), LAN port `4005`       |
| **Compose file** | [`compose/audiobookshelf.yml`](../../compose/audiobookshelf.yml)    |
| **Sign-in**      | OIDC, 1FA (`admin` and `user`)                                      |
| **Data**         | `storage/audiobookshelf/`; books on the NAS                         |
| **Backup**       | [Full backup](../backups.md#full-backups)                           |
| **Upstream**     | [advplyr/audiobookshelf](https://github.com/advplyr/audiobookshelf) |

## Setup

- Books must be stored as `<BOOKS_DIRECTORY>/<author>/<book>.epub` (`env/shared/media-paths.env`).
- OIDC is set up in AudioBookShelf's own settings, not in the compose file. The `AudioBookShelf OIDC` client is in
  `docker/authelia/config/configuration.yml`.

### Email

To send books to an e-reader, set up a mail server under **Settings** > **Email**. For Gmail, the password is an app password:

![AudioBookShelf email settings, for Gmail](../abs_email_config.png)
