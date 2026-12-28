# Shelfmark

<img src="../../logos/shelfmark.png" alt="Shelfmark logo" width="64">

Finds and downloads single ebooks and audiobooks, and files them in the reader's own folder, for [AudioBookShelf](audiobookshelf.md).

| Item             | Details                                                         |
|------------------|-----------------------------------------------------------------|
| **Host**         | Main                                                            |
| **Address**      | `shelfmark.<domain>`, LAN port `4008`                           |
| **Compose file** | [`compose/shelfmark.yml`](../../compose/shelfmark.yml)          |
| **Sign-in**      | OIDC, 2FA for `shelfmark_admins`, 1FA for `shelfmark_users`     |
| **Data**         | `storage/shelfmark/`; books on the NAS                          |
| **Backup**       | [Full backup](../backups.md#full-backups)                       |
| **Upstream**     | [calibrain/shelfmark](https://github.com/calibrain/shelfmark)   |

## Library

Every book goes into the folder of the user it's for, named after their username in Shelfmark:

```text
<BOOKS_DIRECTORY>/<username>/<author>/<title>/<title>.epub
<BOOKS_DIRECTORY>/<username>/<author>/<title>/<title>.m4b
```

- An audiobook in several files gets a number on each: `<title> - 01.mp3`. Pick an `m4b` release when there is one: sort the releases
  by format, and the browser remembers it.
- An admin can download for someone else: the book then goes into that user's folder. The same release can't be queued again while it's
  still in the download list, so clear the first download before getting it for a second person.
- Books are copied, so qBittorrent keeps seeding its own copy.
- Only `epub`, and `m4b` and `mp3` for audiobooks, are searched for (`SUPPORTED_FORMATS` and `SUPPORTED_AUDIOBOOK_FORMATS`).
- Shelfmark doesn't save covers or author pictures. AudioBookShelf has its own.

## Setup

Settings that are in the compose file can't be changed in the app. The API keys and passwords are entered in the app, and it keeps them
in `storage/shelfmark/`, so only its own user can read that folder.

1. In LLDAP, create the `shelfmark_admins` and `shelfmark_users` groups, and add each person to one of them.
2. Run the host setup commands above the `user:` line in the compose file, then start it.
3. Sign in as an admin, and open **Settings**:
    - **Prowlarr**: the API key, from Prowlarr's **Settings** > **General**. Then test the connection.
    - **Download Clients**: qBittorrent's username and password. Then test the connection.
    - **Hardcover** and **Google Books**: an API key for each. They stay unavailable until then.
    - **Notifications**: see below.

### Folder names

A user's name in Shelfmark is their LLDAP username, until it's changed. Shelfmark's settings can't change it, and ignore a folder set for
one user that is outside their default one. To choose the name, wait until the person has signed in once, then run this on Main, from the
repo root:

```bash
docker compose exec shelfmark /app/.venv/bin/python -c '
import sys
from shelfmark.core.user_db import UserDB
db = UserDB("/config/users.db")
db.update_user(db.get_user(username=sys.argv[1])["id"], username=sys.argv[2])
' <LLDAP username> "<new name>"
```

They then need to sign out and in again. The name stays, as Shelfmark recognises them by their Authelia ID. This calls Shelfmark's own code,
not a documented command, so test it again after an upgrade (checked in v1.9.1). Books already downloaded stay in the old folder.

### qBittorrent

In qBittorrent, **Default Torrent Management Mode** must be **Automatic**, with a default save path under `/data`. Shelfmark opens each
download at the path qBittorrent gives, and sees the same `/data`, read-only. Its categories are `books` and `audiobooks`.

## Metadata

All of its sources are turned on: Hardcover, Open Library, Google Books, DNB (German), Databáze knih (Czech and Slovak) and Moly.hu
(Hungarian). It searches one at a time, and doesn't switch by itself: if one is down, pick another in the search options. **Manual
search** needs none of them, and sends the text straight to Prowlarr.

Results are kept for 30 minutes. That can include "no results" from a source that was down.

## Notifications

They go through [Apprise](apprise.md#configurations). Under **Settings** > **Notifications**, add a route with this address:

```text
apprises://apprise.<domain>/<key>/?version=1
```

Without `version=1`, the key is sent in a header instead of the path, and Authelia blocks the request.
