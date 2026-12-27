# Tunarr

<img src="../../logos/tunarr.png" alt="Tunarr logo" width="64">

Makes TV channels out of the series on the NAS. They reach [Emby](emby.md) through [Dispatcharr](dispatcharr.md).

| Item             | Details                                                           |
|------------------|-------------------------------------------------------------------|
| **Host**         | Main                                                              |
| **Address**      | LAN port `4019` only                                              |
| **Compose file** | [`compose/emby.yml`](../../compose/emby.yml)                      |
| **Sign-in**      | None: it isn't public                                             |
| **Data**         | `storage/tunarr/`; series on the NAS                              |
| **Backup**       | [Full backup](../backups.md#full-backups)                         |
| **Upstream**     | [chrisbenincasa/tunarr](https://github.com/chrisbenincasa/tunarr) |

## Behaviour to know about

- It transcodes on Main's AMD GPU (VA-API).
- Its search index is left out of the backups, as Tunarr can rebuild it.
- **Static when an episode starts** means that it has DVB (image) subtitles, which Tunarr fails to burn in (a bug upstream, still in
  2026.12.1).
