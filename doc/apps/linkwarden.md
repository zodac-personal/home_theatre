# Linkwarden

<img src="../../logos/linkwarden.png" alt="Linkwarden logo" width="64">

Bookmark manager that also saves a screenshot, a PDF and a readable copy of each page.

| Item             | Details                                                                                        |
|------------------|------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                           |
| **Address**      | `bookmark.<domain>` (`bookmarks.<domain>` and `linkwarden.<domain>` redirect), LAN port `4017` |
| **Compose file** | [`compose/linkwarden.yml`](../../compose/linkwarden.yml)                                       |
| **Sign-in**      | OIDC, 1FA (`linkwarden_users`)                                                                 |
| **Data**         | `storage/linkwarden/` (saved pages), `storage/linkwarden-db/`                                  |
| **Backup**       | [Full backup](../backups.md#full-backups)                                                      |
| **Upstream**     | [linkwarden/linkwarden](https://github.com/linkwarden/linkwarden)                              |

## Behaviour to know about

- There is one administrator, the first user to sign in. Linkwarden can't take roles from OIDC groups.
- It ignores the avatar that Authelia sends, so users upload their own (raised upstream in
  [linkwarden#1972](https://github.com/linkwarden/linkwarden/issues/1972)).
- Saving pages runs Chromium inside the container. If pages show every format as unavailable, check that the container isn't
  at its memory limit.

## Phone apps

- **Android:** [Linkwarden](https://play.google.com/store/apps/details?id=app.linkwarden), the official app

## Backups

**Settings** > **Account** > **Export Data** downloads your collections, links and tags as JSON. **Import Links** > **From
Linkwarden** loads it, also on a new server. It has limits:

- The saved pages (screenshots, PDFs and readable copies) aren't in it. They are in a full backup.
- It only holds the collections of the user who exports it.
- Linkwarden refuses to import a file over 10 MB, unless `IMPORT_LIMIT` (in MB) is set in its compose file.

Each [full backup](../backups.md#export-keys) takes one too, for each user in `BACKUP_LINKWARDEN_TOKENS`.
