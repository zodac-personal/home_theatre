# Recyclarr

<img src="../../logos/recyclarr.png" alt="Recyclarr logo" width="64">

Keeps the custom formats and quality sizes in [Radarr](radarr.md) and [Sonarr](sonarr.md) in line with the
[TRaSH Guides](https://trash-guides.info/).

| Item             | Details                                                       |
|------------------|---------------------------------------------------------------|
| **Host**         | Main                                                          |
| **Address**      | None                                                          |
| **Compose file** | [`compose/servarr.yml`](../../compose/servarr.yml)            |
| **Sign-in**      | None                                                          |
| **Data**         | `storage/recyclarr/`                                          |
| **Backup**       | [Full backup](../backups.md#full-backups)                     |
| **Upstream**     | [recyclarr/recyclarr](https://github.com/recyclarr/recyclarr) |

## Configuration

The configuration is `docker/recyclarr/config/recyclarr.yml`, with our own formats in `custom-formats/` beside it. It syncs every day at
midnight.

Sonarr stores size limits per quality profile, and Recyclarr only sets them for the profiles listed under `quality_profiles`. Add a
new Sonarr profile there, or its sizes won't sync.
