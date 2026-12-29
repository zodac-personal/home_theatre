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

Every book goes into the folder of the user it's for, named after their LLDAP username. LLDAP keeps usernames in lower case, and the
folder's name must match exactly:

```text
<BOOKS_DIRECTORY>/<username>/<author>/(<year>) <title>/<title>.epub
<BOOKS_DIRECTORY>/<username>/<author>/(<year>) <title>/<title>.m4b
```

- An audiobook in several files gets a number on each: `<title> - 01.mp3`. Pick an `m4b` release when there is one: sort the releases
  by format, and the browser remembers it.
- The year comes from the metadata source, and is left out when it has none. A source with another year or title makes a second folder.
- An admin can download for someone else, with **Download as** in the menu at the top right: the book then goes into that user's folder.
  Only people who have signed in at least once are listed. It stays set until it's changed back to **Myself** or the page is reloaded.
- The same release can't be queued again while it's still in the download list, so clear the first download before getting it for a
  second person.
- Audiobooks are hardlinked, so they take no extra space while qBittorrent seeds them. Removing the torrent and its files leaves the
  library's copy alone, but don't edit an audiobook's tags while it still seeds, as both are the same file. One that arrives in an archive
  isn't unpacked, and the archive itself goes into the library. [Unpackerr](unpackerr.md) can't help: it only unpacks what the *arr apps wait for.
- Ebooks are copied, as they're small.
- `SHELFMARK_BOOKS_DIRECTORY` in `env/shelfmark.env` is `BOOKS_DIRECTORY` as the container sees it, under `/data`: a hardlink needs the
  downloads and the books in one mount.
- Only `epub`, and `m4b` and `mp3` for audiobooks, are searched for (`SUPPORTED_FORMATS` and `SUPPORTED_AUDIOBOOK_FORMATS`).

### Metadata for AudioBookShelf

When a book has both an ebook and an audiobook, AudioBookShelf takes its details and cover from the audiobook. To use the book's instead,
Shelfmark runs [`write_metadata.py`](../../docker/shelfmark/scripts/write_metadata.py) after each download. It writes two files beside the
book, which AudioBookShelf ranks higher:

- `metadata.opf`: the title, author, year and series of the book picked in Shelfmark, and the rest (such as the description) from the EPUB.
- `cover.jpg` (or `.png`): the EPUB's cover.

If the audiobook arrives before the ebook, AudioBookShelf keeps the audiobook's cover. To change it, edit the book there, open **Cover**,
and pick the local image. The script never replaces files that it didn't write, and its errors are in Shelfmark's log.

**Series** are filled in only when the metadata source has them, so add any others by hand in AudioBookShelf. A series can have several
authors, so it doesn't need a folder of its own.

## Setup

Settings that are in the compose file can't be changed in the app. The API keys and passwords are entered in the app, and it keeps them
in `storage/shelfmark/`, so only its own user can read that folder.

1. In LLDAP, create the `shelfmark_admins` and `shelfmark_users` groups, and add each person to one of them.
2. Run the host setup commands above the `user:` line in the compose file, then start it.
3. Sign in as an admin, and open **Settings**:
    - **Prowlarr**: the API key, from Prowlarr's **Settings** > **General**. Then test the connection.
    - **Download Clients**: qBittorrent's API key, from its **Options** > **Web UI**, and the tag `shelfmark`. Then test the connection.
    - **Metadata Providers** > **Hardcover** and **Google Books**: an API key for each. They stay unavailable until then. Hardcover's
      key only needs to read. **Hardcover Sync** is another page, for downloading from a Hardcover wishlist, and isn't used.
    - **Search Mode**: Hardcover as the **Book Metadata Provider**, as it knows the series too.
    - **Notifications**: see below.

### qBittorrent

In qBittorrent, **Default Torrent Management Mode** must be **Automatic**, with a default save path under `/data`. Shelfmark opens each
download at the path qBittorrent gives, and sees the same `/data`. Its categories are `books` and `audiobooks`.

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

The messages give only the title and author, so an ebook and an audiobook of the same book send two identical ones.
