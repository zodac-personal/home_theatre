# Doplarr

<img src="../../logos/doplarr.png" alt="Doplarr logo" width="64">

A Discord bot that lets people request films and series, which it adds to [Radarr](radarr.md) and [Sonarr](sonarr.md).

| Item             | Details                                                           |
|------------------|-------------------------------------------------------------------|
| **Host**         | Main                                                              |
| **Address**      | None: used from Discord                                           |
| **Compose file** | [`compose/doplarr.yml`](../../compose/doplarr.yml)                |
| **Sign-in**      | None                                                              |
| **Data**         | `storage/doplarr/config.toml`                                     |
| **Backup**       | [Full backup](../backups.md#full-backups)                         |
| **Upstream**     | [activexray/doplarr_rs](https://github.com/activexray/doplarr_rs) |

## Setup

All of its settings are in `storage/doplarr/config.toml`, which must exist before the first start. The file holds the Discord bot
token and the Radarr and Sonarr API keys, so keep it readable by its owner only, and update it when either API key changes:

```bash
sudo chown 2210:2210 storage/doplarr/config.toml
sudo chmod 600 storage/doplarr/config.toml
```
