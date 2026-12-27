# Linkwarden

<img src="../../logos/linkwarden.png" alt="Linkwarden logo" width="64">

Bookmark manager that also saves a screenshot, a PDF and a readable copy of each page.

| Item             | Details                                                               |
|------------------|-----------------------------------------------------------------------|
| **Host**         | Main                                                                  |
| **Address**      | `bookmark.<domain>` (`bookmarks.<domain>` redirects), LAN port `4017` |
| **Compose file** | [`compose/linkwarden.yml`](../../compose/linkwarden.yml)              |
| **Sign-in**      | OIDC, 1FA (`linkwarden_users`)                                        |
| **Data**         | `storage/linkwarden/` (saved pages), `storage/linkwarden-db/`         |
| **Backup**       | [Full backup](../backups.md#full-backups)                             |
| **Upstream**     | [linkwarden/linkwarden](https://github.com/linkwarden/linkwarden)     |

## Behaviour to know about

- There is one administrator, the first user to sign in. Linkwarden can't take roles from OIDC groups.
- It ignores the avatar that Authelia sends, so users upload their own (raised upstream in
  [linkwarden#1972](https://github.com/linkwarden/linkwarden/issues/1972)).
- Saving pages runs Chromium inside the container. If pages show every format as unavailable, check that the container isn't
  at its memory limit.
