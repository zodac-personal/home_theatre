# Homebox

<img src="../../logos/homebox.png" alt="Homebox logo" width="64">

Inventory of household belongings: where they are, what they cost, and their receipts and manuals.

| Item             | Details                                                                                       |
|------------------|-----------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                          |
| **Address**      | `inventory.<domain>`, LAN port `4011`                                                         |
| **Compose file** | [`compose/homebox.yml`](../../compose/homebox.yml)                                            |
| **Sign-in**      | OIDC, 2FA (`homebox_admins`)                                                                  |
| **Data**         | `storage/homebox/data/` (attachments), `storage/homebox-db/`                                  |
| **Backup**       | [Full backup](../backups.md#full-backups); **Collection settings** > **Backups** > **Export** |
| **Upstream**     | [sysadminsmedia/homebox](https://github.com/sysadminsmedia/homebox)                           |

## Backups

**Collection settings** > **Backups** > **Export** makes a zip of the whole collection, attachments included. **Import** loads it
into a freshly registered, empty collection on this or another server. The zip has limits:

- Every item and location gets a new ID, so links to `/item/...` and `/location/...` break. Asset IDs, and labels that use
  `/a/<asset-id>`, survive.
- Users, API keys, and the collection's name and settings aren't in it.

A full backup has all of it. Each one also takes this export, for every collection that the user of `BACKUP_HOMEBOX_API_KEY` is in
([Export keys](../backups.md#export-keys)). Homebox's keys always expire, and once this one has, the export fails until it is replaced.
