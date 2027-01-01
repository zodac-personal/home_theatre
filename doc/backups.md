# Backups

`scripts/backup/` backs up and restores all three hosts. Some apps also have an export of their own, which is smaller and easier to move
to another server.

## Full backups

`scripts/backup/backup.sh` backs up all three hosts with [restic](https://restic.readthedocs.io/) into one encrypted
repository (on the NAS): each container's storage, a `pg_dump` of every `*-db` service, and the env files, secrets and
certificates. It runs on Main, the only host that can reach the others, and copies SER's and Oracle's files over SSH.

- **One snapshot per container group per run.** A container group is one `compose/<name>.yml` file and every service in
  it (e.g. `tandoor` is `tandoor` + `tandoor-db`). What goes in it comes from the host's own resolved compose config:
  every bind mount and Compose secret inside the checkout (`storage/`, `env/`, `docker/*/certs/`) and the container
  group's env files. Its apps' image versions are recorded with it, and shown by `restore.sh --list`. Two more have no
  compose file: `config` (all of a host's env files, secrets and certificates) and `extras` (any other files on Main,
  from `BACKUP_EXTRA_PATHS`).
- **A single container** can be backed up too, with `--container`, e.g. Dispatcharr out of the `emby` container group. An app brings its
  helpers along, which are the services named after it (`dispatcharr-celery`, `dispatcharr-db`, `dispatcharr-cache`), and the rest of its
  container group keeps running. Its snapshots are a series of their own, `emby/dispatcharr`, so they never replace or push out those of
  the whole container group. An app that is all there is in its container group (Tracearr) gets an ordinary one.
- **Each container group is down only while it is copied.** Its apps are stopped, its databases dumped and stopped, the
  snapshot taken, then everything that was running is started again before the next one. Emby goes last, on its own. One
  that fails is started again and reported at the end; the rest carry on.
- **Critical container groups:** AdGuard Home, Authelia, LLDAP and Traefik on SER, and Emby on Main, listed in `CRITICAL_GROUPS` in
  `scripts/backup/lib.sh`. If one can't be stopped, or isn't running and healthy again after its backup, the script
  pauses before it does anything else, even with `-y`. It ends the Uptime Kuma maintenance window while it waits, so
  alerts work, and asks whether to check again (`r`), carry on anyway (`c`) or stop (`s`). With no terminal to ask on,
  it stops.
- **Exports:** a container group can also have the app's own export, taken through its API before anything is stopped,
  by a script at `scripts/backup/exports/<name>.sh` (how to write one is in `scripts/backup/lib.sh`, "Exports"). The
  file goes into the snapshot under `backup_work/<name>/`, beside the dumps, for the app's own import: `restore.sh`
  restores from the dumps and files, not from it. (Tandoor's is a PDF to read, not to import.)
  If an export fails and its container group is the only one in the
  run, that is an error: nothing is stopped or backed up. With more than one, the container group is still backed up
  without it, with a warning that is listed again at the end (or an error, if every one of them had its export fail).
  The container groups that have one are listed under [Export keys](#export-keys) and [*arr exports](#arr-exports).
- **Changes not deployed yet:** if a running container doesn't match its compose or env files (edited or pulled, but no
  `docker compose up` since), the script lists it and asks whether to carry on, even with `-y`. The backup is of what is
  running, and starts the same containers again: it never deploys a change. Back up before changing the image version.
- **Not backed up:** the raw PostgreSQL directories (a restore fills them from the dumps), Valkey caches, logs, caches,
  `tmp`/`temp` folders, and Emby's live TV artwork, sync and dated database snapshots. These directories are kept,
  empty, so a restore recreates them with their owner.
- **Uptime Kuma:** a maintenance window covering every monitor is on while it runs. With a second, Emby-only window,
  the first one ends once everything else is back up. Both are made once in Uptime Kuma (strategy *Active/Inactive
  Manually*) and found by title, through AutoKuma's [`kuma` CLI](https://github.com/BigBoot/AutoKuma).
- **Retention:** after a full run (every host and container group), `restic forget` applies `BACKUP_RETENTION` to each
  host's container groups, and to each single container's series, then `restic prune` and `restic check` run.
  Only to those in the compose files: one with no
  `compose/<name>.yml` on its host any more (a removed, renamed or moved service) keeps all its snapshots, so it can
  still be restored. Nothing in the scripts deletes them; that is only ever done by hand.
- **Added, removed or changed services** need no change to the scripts, as long as their storage is in `storage/` and
  their database is a `*-db` service. A run of whole hosts (a full run, or `--host`, but not `--container-group` or
  `--container`) flags,
  at the start and again at the end, what the scripts know by name that a compose file no longer has: a container group
  with snapshots but no `compose/<name>.yml` on that host (a removed, renamed or moved service, whose snapshots are all
  kept), `EMBY_GROUP`/`EMBY_EXCLUDES`/`CRITICAL_GROUPS` in `lib.sh`, and an export script whose container group no compose file has (in a
  run of every host). Containers outside the compose files are never flagged.
  A new service's monitor also has to be added to the Uptime Kuma maintenance windows by hand.

Setup, once, on Main (`sudo apt install restic jq rsync`):

1. Copy `env/backup.env.template` to `env/backup.env`, run `chmod 600 env/backup.env` (it holds API keys), and
   fill it in (repository path, staging directory, SSH aliases
   and checkout paths for SER and Oracle, Uptime Kuma windows, optional names for the hosts). SER and Oracle need
   key-based SSH from Main and passwordless `sudo rsync`: the template has the details.
2. Create the restic password (`(umask 077; openssl rand -base64 32 > env/secrets/restic_password)`) and the repository
   (`sudo restic -r <path> init --password-file env/secrets/restic_password`). Keep the password and
   `env/backup.env` in a password manager as well: the backups can't be read without the password.
3. Check it with a dry run, which stops nothing: `scripts/backup/backup.sh --dry-run`.

Both scripts run themselves with `sudo` (root is needed to read every container's files), and keep a log of each run in
`backup_logs/` in the checkout (gitignored, readable only by you). Closing the terminal doesn't stop a run: it carries on to the end, and
the log has the rest.

The console shows a backup's progress: a line for each finished host, one for each container group of the current host, and a bar with the
time elapsed and about how long is left: the median of the last five times in the logs for each container group still to do. A container
group's output is hidden unless it has a warning or an error, or the backup stops to ask something: then all of it is printed. `--verbose`
prints everything as it happens instead, as does a run without a terminal. To follow the details during a run, use `tail -f` on its log,
whose path is printed at the start.

The log has everything, whatever the console shows, with the time, level (`INFO`, `WARN` or `ERROR`) and container group on each line, so
`grep -E ' (WARN|ERROR) '` finds the problems, and `grep '/authelia\]'` what happened to one container group:

```text
2026-12-31 15:07:23 INFO  [SER/authelia] Stopping authelia
```

```bash
scripts/backup/backup.sh                          # Everything (asks first; -y mostly doesn't)
scripts/backup/backup.sh --container-group romm   # One container group, e.g. before upgrading it
scripts/backup/backup.sh --container dispatcharr  # One app with its helpers, e.g. while Emby keeps running
scripts/backup/backup.sh --host ser               # One host
scripts/backup/backup.sh --verbose                # Print everything, instead of the progress view
```

### Browsing the backup share

The share's folder on Main may say "Permission denied" to your own user, even if your NAS account can write to it: NFS sends the NAS
your numeric user ID, not a login, and only Main's root is let in. Open it as root instead:

- **GNOME Files:** press `Ctrl+L` and enter `admin://<path of the share on Main>`
- **Terminal:** `sudo ls -l <path of the share on Main>`

Don't `chmod` the folder or change the NFS rule's squash setting (on a Synology NAS, "No mapping") to get in: either could stop the
backups working. As root nothing stops a mistake, so never delete, move or rename anything inside the restic repository by hand:
snapshots share its files. The [recipe book](apps/tandoor.md#recipe-book) beside it is safe to delete: the next full backup makes a new one.

## Restoring

`scripts/backup/restore.sh` restores one container group from a [full backup](#full-backups), or only some of its
services, on any host, without touching anything else. It stops the container group (or only the apps you name, with their
helpers), puts back the files, re-creates each database from its
dump, and starts it again. Nothing is lost: the files it replaces or deletes are moved to
`backup_pre-restore_<time>/` in that host's checkout, and each database is dumped before it is replaced, to
`BACKUP_STAGING_DIR` on Main. Both, and logs, are deleted by the first successful backup once they are older than
`BACKUP_CLEANUP_DAYS` (60), so a bad restore can be undone until then.

```bash
scripts/backup/restore.sh --list                             # Snapshots to choose from, latest first
scripts/backup/restore.sh --list --host main --container-group tandoor  # Only Tandoor's
scripts/backup/restore.sh main tandoor                        # Tandoor's storage, database and env files
scripts/backup/restore.sh main servarr sonarr                 # Only Sonarr, of the servarr container group
scripts/backup/restore.sh main emby dispatcharr               # Dispatcharr with its database, while Emby keeps running
scripts/backup/restore.sh --snapshot 1a2b3c4d main tandoor    # An older snapshot
scripts/backup/restore.sh --no-db main romm                   # Files only (or --no-files, --no-env)
scripts/backup/restore.sh ser config                          # All of SER's env files, secrets and certificates
scripts/backup/restore.sh main extras                         # To a directory on Main, to copy from by hand
```

A host is `main`, `ser` or `oracle`, or the name set for it in `env/backup.env` (`BACKUP_<HOST>_NAME`), in any case.

Naming an app restores its helpers too, database included. Name a helper (`main emby dispatcharr-db`) to restore only that. Without
`--snapshot`, it uses the latest snapshot that has the app, whether of the whole container group or of only that app. The container group's
own env file is put back as well, and its other apps use it too (`env/emby.env`), so add `--no-env` if it has changed since for them.

Env files that other container groups use too (`env/base.env`, `env/shared/*`) are only restored with `--with-shared-env`. On a
new host, restore `config` first, then each container group: missing directories are created with the right owner, and a
database container starts empty and is filled from the dump.

A snapshot from before an app's secrets moved from its env file to `env/secrets/` (Diurnal's moved on 2026-12-28) has them only in that env
file. Restoring it leaves the current secret files alone, and puts the old variables back in the env file, where nothing uses them: delete
them again. On a new host there are no secret files yet, so create them from those variables before starting the app.

For Emby, try a recovery point of Emby's own Backup & Restore plugin first (the `emby-recover` Claude skill walks
through it): a restore of the `emby` container group puts back the whole of Emby's storage as it was at the backup.

### After a database upgrade

If a database has had a [major upgrade](database-upgrades.md) since the snapshot, the restore pauses before it stops or changes anything,
even with `-y`. For Tracearr, any change of TimescaleDB version counts, as its dumps only load into the version they came from. It
shows both versions, and asks what to do:

- **Skip:** nothing is restored. To restore only the files, run it again with `--no-db`.
- **Roll back by hand:** the restore waits while you put the old version back, then checks again and carries on. The script never changes a
  version itself.
- **Ask an AI assistant:** it prints a request to paste, with the versions and the snapshot, and stays paused.

For Tracearr there is another way, which works across TimescaleDB versions: choose **Skip**, take [its export](#export-keys) out of the
snapshot, and load it in Tracearr under **Settings** > **Backup**.

To roll back by hand, follow [the upgrade's](database-upgrades.md#steps) steps 1, 2 and 4, which stop the app, dump the current database
and set its storage aside. Then put the old image version in the compose file, and press Enter in the restore. Don't delete the
`.old` storage until you're sure, as it's the database from before the restore. The restored database is then on the old version, so
upgrade it again when you're ready.

## App exports

A full backup covers all of these apps too. Use an export to move an app's data elsewhere, or for a quick copy before a change.

| App                                                    | How                                                                                                       |
|--------------------------------------------------------|-----------------------------------------------------------------------------------------------------------|
| Bazarr, Lidarr, Prowlarr, Radarr, Sonarr               | **System** > **Backup** > **Backup Now**. Also weekly, and by [each full backup](#arr-exports)            |
| [AudioBookShelf](apps/audiobookshelf.md#backups)       | **Settings** > **Backups** > **Create Backup**. Also taken by each full backup                            |
| [Dispatcharr](apps/dispatcharr.md)                     | **Settings** > **Backups**. Also scheduled, and written to `storage/dispatcharr/backups/`                 |
| [Diurnal](apps/diurnal.md#backups)                     | **Settings**, for one user at a time. Also taken by each full backup                                      |
| [Emby](apps/emby.md#backups)                           | The Backup & Restore plugin, every night                                                                  |
| [Homebox](apps/homebox.md#backups)                     | **Collection settings** > **Backups** > **Export**. Also taken by each full backup                        |
| [LANCensus](apps/lancensus.md)                         | **Settings** > **Backup**. Also taken by each full backup                                                 |
| [Linkwarden](apps/linkwarden.md#backups)               | **Settings** > **Account** > **Export Data**, for one user. Also taken by each full backup                |
| [Speedtest Watcher](apps/speedtest-watcher.md#backups) | **Settings** > **Storage**, without the OIDC settings. Also taken by each full backup                     |
| [Tandoor](apps/tandoor.md#backups)                     | **Export** > **All recipes**. Each full backup makes a [PDF of them](apps/tandoor.md#recipe-book) instead |
| [Tracearr](apps/tracearr.md#backups)                   | **Settings** > **Backup** > **Create Backup**. Also weekly, and by each full backup                       |

If an export stays inside the container, copy it out from the host:

```bash
docker cp <container>:/path/to/backup.zip .
```

### Export keys

Most of these exports need a key made in the app, in `env/backup.env` on Main (`env/backup.env.template` says how to make each one).
Until its key is there, an app's export fails: a full backup warns and carries on without it, but **a backup of only that container
group stops**.

| Container group  | Key in `env/backup.env`         | File in the snapshot, under `backup_work/<container group>/`            |
|------------------|---------------------------------|-------------------------------------------------------------------------|
| `audiobookshelf` | `BACKUP_AUDIOBOOKSHELF_API_KEY` | `<time>.audiobookshelf`                                                 |
| `diurnal`        | `BACKUP_DIURNAL_API_KEYS`       | `diurnal-export_<name>_v<version>_<time>.zip`, one per user             |
| `homebox`        | `BACKUP_HOMEBOX_API_KEY`        | `homebox-export_<collection>_v<version>_<time>.zip`, one per collection |
| `lancensus`      | `BACKUP_LANCENSUS_API_KEY`      | `lancensus-export_v<version>_<time>.json`                               |
| `linkwarden`     | `BACKUP_LINKWARDEN_TOKENS`      | `linkwarden-export_<name>_v<version>_<time>.json`, one per user         |
| `speedtest`      | `BACKUP_SPEEDTEST_API_TOKEN`    | `speedtest-watcher-<data or settings>_v<version>_<time>.json`           |
| `tandoor`        | `BACKUP_TANDOOR_API_TOKEN`      | `tandoor-recipes_v<version>_<time>.pdf`, for reading only               |
| `tracearr`       | None needed                     | `tracearr-backup-<time>.zip`                                            |

They are in the snapshot beside the database dumps. `restore.sh` doesn't take them out, so use restic, from the repo root on Main:

```bash
sudo bash -c 'source env/backup.env && restic -r "$RESTIC_REPOSITORY" --password-file env/secrets/restic_password \
  restore <snapshot> --include "/backup_work/<container group>" --target backup_export'
```

### *arr exports

Each full backup asks Radarr, Sonarr, Lidarr, Prowlarr and Bazarr for a backup of their own, as **Backup Now** does. The
zips go into the snapshot under the app's own file name, e.g. `backup_work/servarr/radarr_backup_v<version>_<time>.zip`. Each holds
the app's database and its config file, API key included.

- **What stays in the app:** only the zip made for the full backup is deleted from it. The weekly backups stay under **System** >
  **Backup** for a quick rollback (for 28 days by default, except in Bazarr, which has its own setting), and so do any made with
  **Backup Now**. Only Bazarr ever cleans those up, so delete old ones by hand in the others.
- **Loading one:** **System** > **Backup** > **Restore**, also on a new instance. Keep the file's name: Bazarr refuses any other.
- **Setup:** none. The scripts read each app's API key from its config file in `storage/`.
- **An app that is stopped** makes its container group's export fail. For `servarr`, the other apps' zips are still taken, but a backup
  of only that container group then stops.

## What isn't covered

A full backup only holds files inside the repository's directory, and those in `BACKUP_EXTRA_PATHS`. It leaves out everything on the
NAS: the media, the downloads, [RomM](apps/romm.md#backups)'s saves directory, and the files shared with [FileBrowser](apps/filebrowser.md).

The repository itself is on the NAS as well, and there is no off-site copy yet ([TODO list](TODO.md)). The NAS takes snapshots of
it and of the media with Synology's Snapshot Replication, in case files are deleted or damaged from Main. They are on the same NAS, so
they don't help if the NAS itself is lost. A deleted file's space is only freed once the last snapshot holding it expires.
