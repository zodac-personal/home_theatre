# Readarr

<img src="../../logos/readarr.png" alt="Readarr logo" width="64">

Finds, downloads and organises ebooks, for [AudioBookShelf](audiobookshelf.md).

**Readarr is retired upstream**, and its image gets no more updates. Its qBittorrent client is turned off, as Readarr can't sign in to
qBittorrent 5.3.1. Replacing it is in the [TODO list](../TODO.md).

| Item             | Details                                                                                                                                        |
|------------------|------------------------------------------------------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                                                                           |
| **Address**      | `readarr.<domain>`, LAN port `4004`                                                                                                            |
| **Compose file** | [`compose/servarr.yml`](../../compose/servarr.yml)                                                                                             |
| **Sign-in**      | Forward-auth, 2FA (`servarr_admins`); `/api` also takes the `nzb360` account                                                                   |
| **Data**         | `storage/readarr/`; books on the NAS                                                                                                           |
| **Backup**       | [Full backup](../backups.md#full-backups), with an [export](../backups.md#arr-exports); **System** > **Backup** > **Backup Now** (also weekly) |
| **Upstream**     | [Readarr/Readarr](https://github.com/Readarr/Readarr)                                                                                          |

## Sign-in

Authelia is the only login: Readarr's own is set to **External**. Its public API needs an Authelia login as well as the API key; see
[nzb360](nzb360.md). [Homarr](homarr.md#integrations) uses the LAN port instead.
