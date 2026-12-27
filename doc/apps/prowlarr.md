# Prowlarr

<img src="../../logos/prowlarr.png" alt="Prowlarr logo" width="64">

Manages the torrent indexers in one place, and passes them on to Lidarr, Radarr, Readarr and Sonarr. FlareSolverr, in the same
compose file, gets it past Cloudflare's browser checks.

| Item             | Details                                                                                                                                        |
|------------------|------------------------------------------------------------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                                                                           |
| **Address**      | `prowlarr.<domain>`, LAN port `4016`                                                                                                           |
| **Compose file** | [`compose/prowlarr.yml`](../../compose/prowlarr.yml)                                                                                           |
| **Sign-in**      | Forward-auth, 2FA (`servarr_admins`); `/api` also takes the `nzb360` account                                                                   |
| **Data**         | `storage/prowlarr/`, `storage/flaresolverr/`                                                                                                   |
| **Backup**       | [Full backup](../backups.md#full-backups), with an [export](../backups.md#arr-exports); **System** > **Backup** > **Backup Now** (also weekly) |
| **Upstream**     | [Prowlarr/Prowlarr](https://github.com/Prowlarr/Prowlarr), [FlareSolverr](https://github.com/FlareSolverr/FlareSolverr)                        |

Its settings and history are in SQLite databases in its `/config` directory. The database clean-up and the
app's own backups write a temporary copy there too (`SQLITE_TMPDIR`, `TMPDIR`), as it doesn't fit in the container's `/tmp` or `/run`.

## Sign-in

Authelia is the only login: Prowlarr's own is set to **External**. Its public API needs an Authelia login as well as the API key; see
[nzb360](nzb360.md). [Homarr](homarr.md#integrations) uses the LAN port instead, and the other *arr apps use `http://prowlarr:9696`
over the Docker network.

## FlareSolverr

It has no address of its own: Prowlarr reaches it over the Docker network. It runs as user ID `1000`, and not one of its own,
because it rewrites a file owned by that ID at every start.
