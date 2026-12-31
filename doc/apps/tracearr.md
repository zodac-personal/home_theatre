# Tracearr

<img src="../../logos/tracearr.png" alt="Tracearr logo" width="64">

Statistics and stream monitoring for [Emby](emby.md): who watched what, when, and how it was played.

| Item             | Details                                                                      |
|------------------|------------------------------------------------------------------------------|
| **Host**         | Main                                                                         |
| **Address**      | `tracearr.<domain>`, LAN port `4023`                                         |
| **Compose file** | [`compose/tracearr.yml`](../../compose/tracearr.yml)                         |
| **Sign-in**      | OIDC, 2FA (`tracearr_admins`)                                                |
| **Data**         | `storage/tracearr/`, `storage/tracearr-db/`, `storage/tracearr-cache/`       |
| **Backup**       | [Full backup](../backups.md#full-backups); **Settings** > **Backup**, weekly |
| **Upstream**     | [connorgallopo/Tracearr](https://github.com/connorgallopo/Tracearr)          |

## Users

The owner account is matched to Authelia by email. The LLDAP group only decides who can reach Tracearr: it doesn't read groups, and
never creates people from OIDC. To let someone else in:

1. Add them to `tracearr_admins` in LLDAP.
2. Find their Emby user in Tracearr. It's matched by username, or set its email to their LLDAP email.
3. On their user page, set sign-in to **Allow**, and choose the role. A **Member** sees only their own activity, and an **Admin** sees
   everyone's.

## Setup

1. Create the `tracearr_admins` group in LLDAP, and add yourself to it. Your LLDAP email becomes the owner account's email.
2. The `Tracearr OIDC` client is in `docker/authelia/config/configuration.yml`, and `compose/tracearr.yml` already has its
   client ID. Put the secret that its digest was made from in `env/tracearr.env` (`TRACEARR_OIDC_CLIENT_SECRET`), then
   restart `authelia` on SER. To replace the secret, generate a new one on SER, put the **Digest** in the client and the
   **Random Password** in `env/tracearr.env`:

    ```bash
    docker compose -f docker-compose-ser.yml exec authelia authelia crypto hash generate pbkdf2 \
      --variant sha512 --random --random.length 72 --random.charset rfc3986
    ```

3. Fill in the other `TRACEARR_*` values in `env/tracearr.env` (see `env/tracearr.env.template`), and create the secret files
   `env/secrets/tracearr_*` from their `.template` files. The password in `tracearr_database_url` must match `tracearr_db_password`.
4. Create the storage directories, and set the secret files' owner, with the commands above the `user:` line in `compose/tracearr.yml`.
5. Start the app, then open `https://tracearr.<domain>` and do step 6 straight away:

    ```bash
    docker compose up -d tracearr --wait
    ```

6. Enter the claim code (`TRACEARR_CLAIM_CODE`, also printed in the logs), then follow the set-up steps:
    - **Media server**: Emby.
    - **Owner account**: a username and password, with **your LLDAP email**: OIDC matches the owner by email only.
    - **Connect server**: `http://<MAIN_HOST_IP>:8096` (Emby's published port), with an API key made in Emby's **Dashboard**>
      **Advanced** > **API Keys**. Set the public address to `https://emby.<domain>`.
    - **Import history**: skip it. Emby's Playback Reporting plugin is only an import source: Tracearr doesn't need it to
      track new plays.
7. Sign out, and sign back in with **Authelia** to check that it opens the owner account. Then turn on **Settings** > **Access**>
   **Sign-in** > **Single sign-on only**.
8. Under **Settings** > **Servers** > **Connections**, use **Link your account** on the Emby row to link your own Emby user to the
   owner (Emby sends no emails, so it otherwise shows as a separate member). For real-time sessions and CPU/memory charts,
   install **Tracearr SSE** from Emby's **Plugins** > **Catalog** (Notifications row) and restart Emby; without it, Tracearr polls.
9. Under **Settings** > **Backup**, schedule a weekly backup and keep 4.

## Backups

**Settings** > **Backup** > **Create Backup** writes to `storage/tracearr/backup/`. Anyone on the host can read those files, so keep that
directory on a local disk.

Each [full backup](../backups.md#export-keys) makes one too, puts it in the snapshot and deletes it from Tracearr.

Backups log a `pg_dump` warning about circular foreign-key constraints on `continuous_agg`. TimescaleDB says such warnings can be
[ignored](https://www.tigerdata.com/docs/deploy/self-hosted/troubleshooting): they only matter for data-only dumps, and these are full ones.

Tracearr downloads the full world map (540 MB) into `storage/tracearr/image-cache/`, so full backups hold it too. To do without it, choose
the standard map under **Settings** > **General** > **Behavior**, which deletes the download.

Tracearr's own restore, on the same page, can load a backup made on an older TimescaleDB version, which `restore.sh`
[can't](../backups.md#after-a-database-upgrade). It replaces everything in Tracearr's database, but only once the backup has loaded
completely: if it fails, the current data stays as it was. Both are on disk while it loads.

`tracearr-db` is TimescaleDB, so a [database upgrade](../database-upgrades.md#tracearr) needs extra steps.

## Locked out

If OIDC breaks, turn password sign-in back on and set a password for the owner, then sign in at
`https://tracearr.<domain>/login?all`. Turn **Single sign-on only** back on once OIDC is fixed:

```bash
docker compose exec tracearr sh -c 'DATABASE_URL="$(cat "$DATABASE_URL_FILE")" exec node apps/server/dist/scripts/cli.js enable-local-login'
docker compose exec -it tracearr sh -c 'DATABASE_URL="$(cat "$DATABASE_URL_FILE")" exec node apps/server/dist/scripts/cli.js reset-password'
```

## Jellystat

Tracearr replaced Jellystat, which was removed on 2026-12-26 once its history was imported. Jellystat's snapshots are kept in the
restic repository (host `main`, container group `jellystat`), which is why each backup flags that group.
