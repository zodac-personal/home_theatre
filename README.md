# Architecture Diagram

![Architecture Diagram](./doc/home_theatre.png)

## Work In Progress

----

## Systems

### Main PC

Runs most of the apps (`docker-compose.yml`). It has no Traefik of its own: `traefik-kop` publishes its containers' routes
to the Traefik on the SER Max 5.

- Media: Emby (with Dispatcharr), Navidrome, AudioBookShelf, RomM, Tracearr
- Downloads: Sonarr, Radarr, Lidarr, Readarr, Prowlarr, Bazarr, qBittorrent (a container, plus one running natively),
  Doplarr
- Household: Tandoor, Homebox, Diurnal, Linkwarden, Reitti, FileBrowser, Ottrbox
- Other: SonarQube, Dash, AutoKuma, a Dozzle agent

### SER Max 5

The reverse proxy and identity host (`docker-compose-ser.yml`): Traefik and its Valkey provider, Authelia and LLDAP. It
also runs Grafana, Dozzle, Homarr, LANCensus, Speedtest Watcher, Apprise, Dash (SER), AutoKuma and a Dozzle agent.

### Oracle VPS

A cloud VM outside the home network (`docker-compose-oracle.yml`), with its own Traefik, Uptime Kuma and a Dozzle agent.
It hosts the status page, so that still works when the home connection or the SER Max 5 is down. For the same reason it
doesn't use Authelia.

### Raspberry Pi

### Synology NAS

Media and data storage, mounted on the Main PC over NFS. DSM signs in through Authelia (OIDC).

### Mobile Apps

- [nzb360](https://nzb360.com/) (Android): manages Bazarr, Lidarr, Prowlarr, Radarr, Readarr, Sonarr and both qBittorrent
  instances (the Docker container, and the one running natively on Main). It stores its own copy of each app's API key or
  login, so update it whenever one of those is changed. For qBittorrent, Lidarr, Prowlarr and Readarr it also holds the
  `nzb360` LDAP account's login, as a custom `Authorization` header (see [qBittorrent](#qbittorrent) and
  [nzb360 and Homarr with the *arr apps](#nzb360-and-homarr-with-the-arr-apps)), so update all of them when that password
  changes.

## Authentication

[Authelia](https://www.authelia.com/) is the IdP, with [LLDAP](https://github.com/lldap/lldap) as its user directory.
Each app is limited to its own LLDAP groups, and any hostname Authelia has no rule for is denied. Apps use Authelia in
one of three ways:

- **Forward-auth**: Traefik asks Authelia about every request, so you sign in on Authelia's page before the app loads.
  Most of these apps have no login of their own. *Basic auth* means Authelia also hands the signed-in user to the app.
- **OIDC**: the app signs you in through Authelia (a button, or a redirect straight there). Its own password login is
  turned off, so Authelia's factors can't be skipped.
- **None**: the app keeps its own login and isn't behind Authelia.

**1FA** is a password only. **2FA** also needs a passkey or a TOTP code, which each user registers in Authelia's portal
settings (after a one-time code sent by email). 2FA is for apps where a takeover would be costly (admin and
infrastructure tools); 1FA everywhere else, so family members only need a password.

### Second Factor by App

- **2FA for everyone**: Apprise, Bazarr, Dash, Dispatcharr, Dozzle, Grafana, Homebox, Radarr, Sonarr, Synology DSM,
  Tracearr, Traefik dashboard (SER)
- **2FA for everyone but the `nzb360` account**: Lidarr, Prowlarr, qBittorrent (both), Readarr. nzb360 logs in with basic
  auth, which can't do 2FA, so that account alone stays on 1FA ([qBittorrent](#qbittorrent))
- **2FA for admins, 1FA for users**: Diurnal, FileBrowser, Homarr, LANCensus, Ottrbox, Reitti
- **1FA**: AudioBookShelf, Linkwarden, Navidrome, RomM, SonarQube, Speedtest Watcher, Tandoor
- **Not behind Authelia**: Emby, LLDAP, Uptime Kuma, Traefik dashboard (Oracle)

### Authentication by App

| App                        | Host       | Authelia                 | Factor                | Notes                                                                                                   |
|----------------------------|------------|--------------------------|-----------------------|---------------------------------------------------------------------------------------------------------|
| Apprise                    | SER        | Forward-auth             | 2FA                   | `POST /notify/*` is open, for the apps that send notifications                                          |
| AudioBookShelf             | Main       | OIDC                     | 1FA                   |                                                                                                         |
| Bazarr                     | Main       | Forward-auth             | 2FA                   | `/api` is open: only Bazarr's API key protects it                                                       |
| Dash                       | Main + SER | Forward-auth             | 2FA                   | `/main/info` and `/ser/info` are open                                                                   |
| Dispatcharr                | Main       | Forward-auth, basic auth | 2FA                   | Once **Reverse Proxy Auth** is on; see [Dispatcharr](#dispatcharr)                                      |
| Diurnal                    | Main       | OIDC                     | Admins 2FA, users 1FA |                                                                                                         |
| Dozzle                     | SER        | OIDC                     | 2FA                   |                                                                                                         |
| Emby                       | Main       | None                     | -                     | Its own login only, checked against LLDAP by its LDAP plugin (LDAPS, SER `6360`)                        |
| FileBrowser                | Main       | OIDC                     | Admins 2FA, users 1FA | Public shares don't go through Authelia                                                                 |
| Grafana                    | SER        | OIDC                     | 2FA                   |                                                                                                         |
| Homarr                     | SER        | OIDC                     | Admins 2FA, users 1FA |                                                                                                         |
| Homebox                    | Main       | OIDC                     | 2FA                   |                                                                                                         |
| LANCensus                  | SER        | OIDC                     | Admins 2FA, users 1FA | Its password login is off; see [LANCensus](#lancensus)                                                  |
| Lidarr, Prowlarr, Readarr  | Main       | Forward-auth             | 2FA, `nzb360` 1FA     | `/api` also takes the `nzb360` account's basic auth; see [nzb360](#nzb360-and-homarr-with-the-arr-apps) |
| Linkwarden                 | Main       | OIDC                     | 1FA                   |                                                                                                         |
| LLDAP                      | SER        | None                     | -                     | Its own login only: Authelia needs LLDAP to sign anyone in                                              |
| Navidrome                  | Main       | Forward-auth, basic auth | 1FA                   | The Subsonic API (`/rest/*`) is open, for apps, which use Navidrome's login                             |
| Ottrbox                    | Main       | OIDC                     | Admins 2FA, users 1FA |                                                                                                         |
| qBittorrent (both)         | Main       | Forward-auth             | 2FA, `nzb360` 1FA     | nzb360 signs in with basic auth, which can't do 2FA; see [qBittorrent](#qbittorrent)                    |
| Radarr, Sonarr             | Main       | OIDC (a single user)     | 2FA                   | The API is protected by the app's API key                                                               |
| Reitti                     | Main       | OIDC                     | Admins 2FA, users 1FA | Local login is off; API tokens (e.g. OwnTracks) still work                                              |
| RomM                       | Main       | OIDC                     | 1FA                   |                                                                                                         |
| SonarQube                  | Main       | OIDC                     | 1FA                   |                                                                                                         |
| Speedtest Watcher          | SER        | OIDC                     | 1FA                   |                                                                                                         |
| Synology DSM               | NAS        | OIDC                     | 2FA                   |                                                                                                         |
| Tandoor                    | Main       | OIDC                     | 1FA                   |                                                                                                         |
| Tracearr                   | Main       | OIDC                     | 2FA                   | Set to single sign-on only in its settings                                                              |
| Traefik dashboard (SER)    | SER        | Forward-auth             | 2FA                   | `/ping` has its own router, without Authelia                                                            |
| Traefik dashboard (Oracle) | Oracle     | None                     | -                     | No login at all                                                                                         |
| Uptime Kuma                | Oracle     | None                     | -                     | Its own login only: it has to work when the SER Max 5 is down                                           |

TODO: Avatars set in LLDAP don't reach OIDC apps. Authelia's `picture` claim must be an image URL, but LLDAP (v0.6.4)
stores the avatar as JPEG bytes in `jpegPhoto` and serves it at no URL (requested upstream in
[lldap#1557](https://github.com/lldap/lldap/issues/1557)). Chosen fix (2026-12-26): a small service that reads `jpegPhoto`
over LDAP and serves each user's avatar at a URL. Authelia then needs that URL as a user attribute: check whether 4.39's
derived attributes (built from the username) can feed the standard `picture` claim, or else store it in a custom LLDAP
attribute mapped with `attributes.picture`. Then add `picture` to the clients' claims policies. It's bespoke, so drop it
once lldap#1557 ships; the avatars would be readable without a login. Linkwarden ignores `picture` (raised upstream in
[linkwarden#1972](https://github.com/linkwarden/linkwarden/issues/1972)), so its users still upload a photo there.

----

## Backups

TODO: Move all this info into the service-level documentation instead of making it common
TODO: Add description of how we use bind mounts rather than volumes (except for where required), and why
TODO: Add an off-site copy of the restic repository, plus some other files (1-2 TB at most). On hold (2026-12-27), after comparing
providers for an emergency copy, where cost matters more than speed. Check the prices again before starting:

- **Leading option: AWS S3 Glacier Deep Archive, US West (Oregon)**: about US$1 per TB a month, but a full restore costs about
  US$85 per TB (mostly download fees) and takes up to 48 hours to start, and files are billed for at least 180 days, so
  prune rarely. restic's [cold storage support](https://restic.readthedocs.io/en/stable/faq.html) is early alpha; the
  fallback is to thaw and download the whole repository, then use restic normally
- **Simpler option: Hetzner Storage Box**: €3.20 a month for 1 TB or €10.90 for 5 TB, over SFTP, with free restores
- Dearer: Backblaze B2 (US$6.95 per TB a month), IDrive e2 (US$6) and Wasabi (US$7.99), the last two with a 1 TB minimum
- Either way: [copy](https://restic.readthedocs.io/en/stable/045_working_with_repos.html#copying-snapshots-between-repositories)
  the snapshots to a second repository created with `--copy-chunker-params`, back the other files up straight to it (so they
  take no NAS space), and test a restore before relying on it

TODO: Add an [export script](#full-backups) for each other app with a backup or export in its API (e.g. the *arr apps'
**Backup Now**). LANCensus has one
TODO: Add `scripts/backup/exports/diurnal.sh` once a Diurnal release has per-user API keys (requested upstream, as
LANCensus has them; 2.0.3 takes only session tokens, from a password login or the browser): `GET /api/v1/export` with
one key per user in `env/backup.env`, saved as `diurnal-export_v<version>_<time>.zip`. The export holds notes and
attachments decrypted

### Full Backups

`scripts/backup/backup.sh` backs up all three hosts with [restic](https://restic.readthedocs.io/) into one encrypted
repository (on the NAS): each container's storage, a `pg_dump` of every `*-db` service, and the env files, secrets and
certificates. It runs on Main, the only host that can reach the others, and copies SER's and Oracle's files over SSH.

- **One snapshot per container group per run.** A container group is one `compose/<name>.yml` file and every service in
  it (e.g. `tandoor` is `tandoor` + `tandoor-db`). What goes in it comes from the host's own resolved compose config:
  every bind mount and Compose secret inside the checkout (`storage/`, `env/`, `docker/*/certs/`) and the container
  group's env files. Its apps' image versions are recorded with it, and shown by `restore.sh --list`. Two more have no
  compose file: `config` (all of a host's env files, secrets and certificates) and `extras` (any other files on Main,
  from `BACKUP_EXTRA_PATHS`).
- **Each container group is down only while it is copied.** Its apps are stopped, its databases dumped and stopped, the
  snapshot taken, then everything that was running is started again before the next one. Emby goes last, on its own. One
  that fails is started again and reported at the end; the rest carry on.
- **Exports:** a container group can also have the app's own export, taken through its API before anything is stopped,
  by a script at `scripts/backup/exports/<name>.sh` (how to write one is in `scripts/backup/lib.sh`, "Exports"). The file
  goes into the snapshot under `backup_work/<name>/`, beside the dumps, for the app's own import: `restore.sh` restores
  from the dumps and files, not from it. A failed export is only a warning, listed again at the end of the run; the
  container group is still backed up. Today only `lancensus` has one ([LANCensus](#lancensus)).
- **Not backed up:** the raw PostgreSQL directories (the dumps restore on any version), Valkey caches, logs, caches,
  `tmp`/`temp` folders, and Emby's live TV artwork, sync and dated database snapshots. These directories are kept,
  empty, so a restore recreates them with their owner.
- **Uptime Kuma:** a maintenance window covering every monitor is on while it runs. With a second, Emby-only window,
  the first one ends once everything else is back up. Both are made once in Uptime Kuma (strategy *Active/Inactive
  Manually*) and found by title, through AutoKuma's [`kuma` CLI](https://github.com/BigBoot/AutoKuma).
- **Retention:** after a full run (every host and container group), `restic forget` applies `BACKUP_RETENTION` to each
  host's container groups, then `restic prune` and `restic check` run. Only to those in the compose files: one with no
  `compose/<name>.yml` on its host any more (a removed, renamed or moved service) keeps all its snapshots, so it can
  still be restored. Nothing in the scripts deletes them; that is only ever done by hand.
- **Added, removed or changed services** need no change to the scripts, as long as their storage is in `storage/` and
  their database is a `*-db` service. A run of whole hosts (a full run, or `--host`, but not `--container-group`) flags,
  at the start and again at the end, what the scripts know by name that a compose file no longer has: a container group
  with snapshots but no `compose/<name>.yml` on that host (a removed, renamed or moved service, whose snapshots are all
  kept), `EMBY_GROUP`/`EMBY_EXCLUDES` in `lib.sh`, and an export script whose container group no compose file has (in a
  run of every host). Containers outside the compose files are never flagged.
  A new service's monitor also has to be added to the Uptime Kuma maintenance windows by hand.

Setup, once, on Main (`sudo apt install restic jq rsync`):

1. Copy `env/backup.env.template` to `env/backup.env` and fill it in (repository path, staging directory, SSH aliases
   and checkout paths for SER and Oracle, Uptime Kuma windows, optional names for the hosts). SER and Oracle need
   key-based SSH from Main and passwordless `sudo rsync`: the template has the details.
2. Create the restic password (`(umask 077; openssl rand -base64 32 > env/secrets/restic_password)`) and the repository
   (`sudo restic -r <path> init --password-file env/secrets/restic_password`). Keep the password and
   `env/backup.env` in a password manager as well: the backups can't be read without the password.
3. Check it with a dry run, which stops nothing: `scripts/backup/backup.sh --dry-run`.

Both scripts run themselves with `sudo` (root is needed to read every container's files), and keep a log of each run in
`backup_logs/` in the checkout (gitignored, readable only by you). The console shows the same output as it happens.
Closing the terminal doesn't stop a run: it carries on to the end, and the log has the rest.

```bash
scripts/backup/backup.sh                          # Everything (asks first; -y doesn't)
scripts/backup/backup.sh --container-group romm   # One container group, e.g. before upgrading it
scripts/backup/backup.sh --host ser               # One host
```

### Creating Backups

#### Scheduled Backups

The following containers have backup systems, which are configured to take weekly backups.
You can either retrieve the latest automated backup, or can export a fresh one.

For the following containers, a new backup can be generated by going to **System**> **Backup**> **Backup Now**.

- `bazarr`
- `lidarr`
- `prowlarr`
- `radarr`
- `readarr`
- `sonarr`

For `dispatcharr`, backups are scheduled by default and written to `./storage/dispatcharr/backups/`. The schedule and
retention are set, and a new backup can be taken, under **Settings**> **Backups**.

#### Built-In Backups

The following containers have no scheduled backup, but there is an option in the UI to export one:

- `diurnal`

For the `diurnal` container, the backup can be performed on the **Settings** page for any single user. For a full backup of all users,
see the DB option below.

- `homebox`

For the `homebox` container, use **Collection settings**> **Backups**> **Export**, then download the zip. It holds the
whole collection, attachments included, and can be restored with **Import** into a freshly registered, empty collection
on this or another server. The restore gives every item and location a new ID, so links to `/item/...` or
`/location/...` break, while asset IDs (and labels using `/a/<asset-id>`) survive. Users, the collection's name and
settings, and API keys aren't in the zip. For a full copy, take a database dump (see [Homebox DB](#homebox-db)) plus
`./storage/homebox/data/`.

- `tandoor`

For the `tandoor` container, the backup can be generated by clicking on the toolbox icon in the toolbar, selecting
**Export**, selecting the option
**All recipes**, then pressing the **Export** button.

- `speedtest`

For the `speedtest` container, use **Settings**> **Storage** to export the results (**Data**) and the settings (**Settings
Backup**). The settings export leaves out the OIDC settings. For a full copy that includes them, run from the repo root on SER:

```bash
docker compose -f docker-compose-ser.yml stop speedtest  # SQLite isn't safe to copy while it's being written to
sudo tar -czpf "backup_speedtest_$(date +%Y%m%d_%H%M).tar.gz" storage/speedtest-watcher/data
docker compose -f docker-compose-ser.yml start speedtest
```

The copy holds the OIDC client secret and the sign-in keys, so keep it off shared storage.

- `tracearr`

For the `tracearr` container, use **Settings**> **Backup**> **Create Backup**, or schedule them on the same page (see
[Tracearr](#tracearr)). Backups are written to `./storage/tracearr/backup/`, readable by anyone on the host, so keep that
directory on a local disk.

#### Manual Backups

The following containers have no built-in backup systems, and must have their content archived manually.

- `romm`

RomM has no built-in backup, so take a full one by hand before any upgrade (and before changing its storage, IDs or
emulator streaming). This covers the database dump, all RomM storage (app data, cache, the raw PostgreSQL cluster
and both webstations' emulator configs/firmware/keys), the saves directory, the config and RomM's env files. The ROM library
itself is mounted read-only into RomM, so it isn't touched and isn't included. Run from the repo root on Main:

```bash
for f in env/*.env env/shared/*.env; do source "${f}"; done  # this host's env files
BACKUP="backup_romm_$(date +%Y%m%d_%H%M)"  # 'backup_*' is gitignored
mkdir "${BACKUP}" && chmod 700 "${BACKUP}"

# Database dump, taken while running (fails loudly if the DB isn't up)
docker compose exec -T romm-db pg_dump -U ${ROMM_DB_USER} -d ${ROMM_DB_NAME} -cC > "${BACKUP}/romm.sql"

# Stop everything RomM-related so the file copies are consistent (services that don't exist yet are skipped)
docker compose stop romm romm-webstation romm-webstation-retro romm-cache romm-db

# Files (sudo, as they're owned by the container's user), keeping ownership and permissions
sudo tar -czpf "${BACKUP}/storage.tar.gz" --exclude=storage/romm/data/tmp storage/romm*  # tmp: RomM's rebuildable caches
sudo tar -czpf "${BACKUP}/saves.tar.gz" -C "$(dirname "${ROM_SAVES_DIRECTORY}")" "$(basename "${ROM_SAVES_DIRECTORY}")"
cp docker/romm/config/config.yml env/base.env env/shared/media-paths.env env/romm.env "${BACKUP}/"
sudo chown -R "$(id -u):$(id -g)" "${BACKUP}"

# Check the backup is complete and readable before going any further
ls -lh "${BACKUP}"
grep -c "CREATE TABLE" "${BACKUP}/romm.sql"
grep -c "PostgreSQL database dump complete" "${BACKUP}/romm.sql"  # 1 if pg_dump finished, 0 if the dump was cut short
tar -tzf "${BACKUP}/storage.tar.gz" | cut -d/ -f2 | sort -u
tar -tzf "${BACKUP}/saves.tar.gz" | wc -l

# Bring RomM back up (skip this if you're about to upgrade it)
docker compose start romm-db romm-cache romm
```

The backup holds RomM's env files, so it contains secrets: keep it off shared storage, and delete it once it's no longer needed.

To roll back to a backup, stop the stack, put the files back, check out the compose/config files from the commit that
matches the backup, then start it again:

```bash
for f in env/*.env env/shared/*.env; do source "${f}"; done  # this host's env files
BACKUP="backup_romm_YYYYMMDD_HHMM"
docker compose down romm romm-webstation romm-webstation-retro romm-cache romm-db
sudo rm -rf storage/romm storage/romm-cache storage/romm-db storage/romm-webstation storage/romm-webstation-retro
sudo tar -xzpf "${BACKUP}/storage.tar.gz"
sudo rm -rf "${ROM_SAVES_DIRECTORY}"
sudo tar -xzpf "${BACKUP}/saves.tar.gz" -C "$(dirname "${ROM_SAVES_DIRECTORY}")"
git checkout <commit-before-the-change> -- compose/romm.yml docker/romm/config/config.yml
docker compose up -d romm-db romm-cache romm --wait
```

#### No Backups

The following containers have no need for backups, or backups are not used:

- `doplarr`
- `flaresolverr`
- `navidrome`
- `qbittorrent`
- `unpackerr`

For `navidrome`, the music directory is read-only so on creating a new container, you simply need to re-create the admin
user. Custom playlists are
lost, but I don't use them, so I don't actually care. Might update this if I use more playlists in the future.

### Retrieving Backups

Once a backup has been created on the container, it should be copied to the host system. This can be done by copying the
file from the container.
If you are unsure of where the file is saved, you can connect to the container and search the file system by using the
command:

```bash
docker exec -it [CONTAINER_ID] bash
```

Once you know the filepath of the backup file, you can copy it to the host by executing this command from the host
itself:

```bash
docker cp [CONTAINER_ID]:/path/to/backup/file.tar.gz ./host/path/to/backup/file.tar.gz
```

### Restoring Backups

`scripts/backup/restore.sh` restores one container group from a [full backup](#full-backups), or only some of its
services, on any host, without touching anything else. It stops the container group, puts back the files, re-creates each database from its
dump, and starts it again. Nothing is lost: the files it replaces or deletes are moved to
`backup_pre-restore_<time>/` in that host's checkout, and each database is dumped before it is replaced, to
`BACKUP_STAGING_DIR` on Main. Both, and logs, are deleted by the first successful backup once they are older than
`BACKUP_CLEANUP_DAYS` (60), so a bad restore can be undone until then.

```bash
scripts/backup/restore.sh --list                             # Snapshots to choose from, latest first
scripts/backup/restore.sh --list --host main --container-group tandoor  # Only Tandoor's
scripts/backup/restore.sh main tandoor                        # Tandoor's storage, database and env files
scripts/backup/restore.sh main servarr sonarr                 # Only Sonarr, of the servarr container group
scripts/backup/restore.sh --snapshot 1a2b3c4d main tandoor    # An older snapshot
scripts/backup/restore.sh --no-db main romm                   # Files only (or --no-files, --no-env)
scripts/backup/restore.sh ser config                          # All of SER's env files, secrets and certificates
scripts/backup/restore.sh main extras                         # To a directory on Main, to copy from by hand
```

A host is `main`, `ser` or `oracle`, or the name set for it in `env/backup.env` (`BACKUP_<HOST>_NAME`), in any case.

Env files that other container groups use too (`env/base.env`, `env/shared/*`) are only restored with `--with-shared-env`. On a
new host, restore `config` first, then each container group: missing directories are created with the right owner, and a
database container starts empty and is filled from the dump.

For Emby, try a recovery point of Emby's own Backup & Restore plugin first (the `emby-recover` Claude skill walks
through it): a restore of the `emby` container group puts back the whole of Emby's storage as it was at the backup.

----

## Logos & Images

TODO: Describe the ./logos directory and where those icons are use. Re-organise the structure while you're at it

----

## Future Plans

New/replaced services
Further auth integrations
Better backup solutions

## Database Upgrades

When upgrading major versions of databases, the existing database needs to be backed up, the container updated, and the
backup restored on the new
container. For the following, load the env files into the terminal first, from the repo root:
`for f in env/*.env env/shared/*.env; do source "${f}"; done`.

### Authelia DB

Take backup of the current database, then shut the Authelia containers down:

```bash
docker compose -f docker-compose-ser.yml exec authelia-db pg_dump -U ${AUTHELIA_DB_USER} -d ${AUTHELIA_DB_NAME} -cC > backup_authelia.sql
docker compose -f docker-compose-ser.yml down authelia authelia-cache authelia-db
```

Upgrade the version of [PostgreSQL](https://registry.hub.docker.com/_/postgres) for `authelia-db`.
Next, delete the storage for `authelia-db` (make sure to copy this directory/volume first), and recreate it empty and owned by
the container's user (`999`), otherwise Docker creates it as `root` and PostgreSQL can't initialise it:

```bash
sudo install -d -o 999 -g 999 ./storage/authelia-db/
```

Finally, start up the new DB container, restore the backup, then start the remaining Authelia containers:

```bash
docker compose -f docker-compose-ser.yml up --build -d authelia-db --wait
cat backup_authelia.sql | docker compose -f docker-compose-ser.yml exec -T authelia-db psql -U ${AUTHELIA_DB_USER} -d ${AUTHELIA_DB_NAME}
docker compose -f docker-compose-ser.yml up --build -d authelia authelia-cache
```

### Diurnal DB

Take backup of the current database, then shut the Authelia containers down:

```bash
docker compose exec -T diurnal-db pg_dump -U ${DIURNAL_DB_USER} -d ${DIURNAL_DB_NAME} -Fc > backup_diurnal.dump
docker compose down diurnal diurnal-db
```

Upgrade the version of [PostgreSQL](https://registry.hub.docker.com/_/postgres) for `diurnal-db`.
Next, delete the storage for `diurnal-db` (make sure to copy this directory/volume first), and recreate it empty and owned by
the container's user (`2105`), otherwise Docker creates it as `root` and PostgreSQL can't initialise it:

```bash
sudo install -d -o 2105 -g 2105 ./storage/diurnal-db/
```

Finally, start up the new DB container, restore the backup, then start the remaining Authelia containers:

```bash
docker compose up --build -d diurnal-db --wait
docker compose exec -T diurnal-db pg_restore -U ${DIURNAL_DB_USER} -d ${DIURNAL_DB_NAME} --clean --if-exists --exit-on-error < backup_diurnal.dump
docker compose up --build -d diurnal
```

### Reitti DB

Take backup of the current database, then shut the Reitti containers down:

```bash
docker compose exec reitti-db pg_dump -U ${REITTI_DB_USER} -d ${REITTI_DB_NAME} -cC > backup_reitti.sql
docker compose down reitti reitti-db reitti-cache reitti-tile-cache
```

Upgrade the version of [PostGIS](https://hub.docker.com/r/postgis/) for `reitti-db`.
Next, delete the storage for `reitti-db` (make sure to copy this directory/volume first), and recreate it empty and owned by
the container's user (`2104`), otherwise Docker creates it as `root` and PostgreSQL can't initialise it:

```bash
sudo install -d -o 2104 -g 2104 ./storage/reitti-db/data/  # Reitti mounts the data/ subdirectory
```

Finally, start up the new DB container, restore the backup, then start the remaining Reitti containers:

```bash
docker compose up --build -d reitti-db --wait
cat backup_reitti.sql | docker compose exec -T reitti-db psql -U ${REITTI_DB_USER} -d ${REITTI_DB_NAME}
docker compose up --build -d reitti reitti-cache reitti-tile-cache
```

### Tracearr DB

TODO: No tested runbook yet. `tracearr-db` is TimescaleDB, whose dumps need extra restore steps, so the plain `pg_dump` runbook
used for the others doesn't apply. Before a PostgreSQL major upgrade, take a backup in **Settings**> **Backup** and download it.

### Linkwarden DB

Take backup of the current database, then shut the Linkwarden containers down:

```bash
docker compose exec linkwarden-db pg_dump -U ${LINKWARDEN_DB_USER} -d ${LINKWARDEN_DB_NAME} -cC > backup_linkwarden.sql
docker compose down linkwarden linkwarden-db
```

Upgrade the version of [PostgreSQL](https://registry.hub.docker.com/_/postgres) for `linkwarden-db`.
Next, delete the storage for `linkwarden-db` (make sure to copy this directory/volume first), and recreate it empty and owned by
the container's user (`2103`), otherwise Docker creates it as `root` and PostgreSQL can't initialise it:

```bash
sudo install -d -o 2103 -g 2103 ./storage/linkwarden-db/
```

Finally, start up the new DB container, restore the backup, then start the remaining Linkwarden containers:

```bash
docker compose up --build -d linkwarden-db --wait
cat backup_linkwarden.sql | docker compose exec -T linkwarden-db psql -U ${LINKWARDEN_DB_USER} -d ${LINKWARDEN_DB_NAME}
docker compose up --build -d linkwarden
```

### LLDAP DB

Take backup of the current database, then shut the LLDAP containers down:

```bash
docker compose -f docker-compose-ser.yml exec lldap-db pg_dump -U ${LLDAP_DB_USER} -d ${LLDAP_DB_NAME} -cC > backup_lldap.sql
docker compose -f docker-compose-ser.yml down lldap lldap-db
```

Upgrade the version of [PostgreSQL](https://registry.hub.docker.com/_/postgres) for `lldap-db`.
Next, delete the storage for `lldap-db` (make sure to copy this directory/volume first), and recreate it empty and owned by
the container's user (`2002`), otherwise Docker creates it as `root` and PostgreSQL can't initialise it:

```bash
sudo install -d -o 2002 -g 2002 ./storage/lldap-db/
```

Finally, start up the new DB container, restore the backup, then start the remaining LLDAP containers:

```bash
docker compose -f docker-compose-ser.yml up --build -d lldap-db --wait
cat backup_lldap.sql | docker compose -f docker-compose-ser.yml exec -T lldap-db psql -U ${LLDAP_DB_USER} -d ${LLDAP_DB_NAME}
docker compose -f docker-compose-ser.yml up --build -d lldap
```

### LANCensus DB

Take backup of the current database, then shut the LANCensus containers down:

```bash
docker compose -f docker-compose-ser.yml exec lancensus-db pg_dump -U lancensus -d lancensus -cC > backup_lancensus.sql
docker compose -f docker-compose-ser.yml down lancensus lancensus-db
```

Upgrade the version of [PostgreSQL](https://registry.hub.docker.com/_/postgres) for `lancensus-db`.
Next, delete the storage for `lancensus-db` (make sure to copy this directory first), and recreate it empty and owned by
the container's user (`2008`), otherwise Docker creates it as `root` and PostgreSQL can't initialise it:

```bash
sudo install -d -o 2008 -g 2008 -m 700 ./storage/lancensus-db/
```

Finally, start up the new DB container, restore the backup, then start LANCensus:

```bash
docker compose -f docker-compose-ser.yml up -d lancensus-db --wait
cat backup_lancensus.sql | docker compose -f docker-compose-ser.yml exec -T lancensus-db psql -U lancensus -d postgres
docker compose -f docker-compose-ser.yml up -d lancensus
```

### RomM DB

Take backup of the current database, then shut the RomM containers down:

```bash
docker compose exec romm-db pg_dump -U ${ROMM_DB_USER} -d ${ROMM_DB_NAME} -cC > backup_romm.sql
docker compose down romm romm-db romm-cache
```

Upgrade the version of [PostgreSQL](https://registry.hub.docker.com/_/postgres) for `romm-db`.
Next, delete the storage for `romm-db` (make sure to copy this directory/volume first), and recreate it empty and owned by
the container's user (`2215`), otherwise Docker creates it as `root` and PostgreSQL can't initialise it:

```bash
sudo install -d -o 2215 -g 2215 ./storage/romm-db/
```

Finally, start up the new DB container, restore the backup, then start the remaining RomM containers:

```bash
docker compose up --build -d romm-db --wait
cat backup_romm.sql | docker compose exec -T romm-db psql -U ${ROMM_DB_USER} -d ${ROMM_DB_NAME}
docker compose up --build -d romm romm-cache
```

### Dispatcharr DB

`dispatcharr-db` stays on the PostgreSQL major version bundled in Dispatcharr's image (its in-app backups use that
`pg_dump`, which refuses a newer server), so leave it out of the [Combined](#combined) upgrade. Only move it to a new
major once a Dispatcharr release bundles that version. Take a backup of the current database, then shut the
Dispatcharr containers down:

```bash
docker compose exec dispatcharr-db pg_dump -U dispatcharr -d dispatcharr -cC > backup_dispatcharr.sql
docker compose down dispatcharr dispatcharr-celery dispatcharr-db dispatcharr-cache
```

Upgrade the version of [PostgreSQL](https://registry.hub.docker.com/_/postgres) for `dispatcharr-db`.
Next, delete the storage for `dispatcharr-db` (make sure to copy this directory first), and recreate it empty and owned
by the container's user (`2217`):

```bash
sudo install -d -o 2217 -g 2217 ./storage/dispatcharr-db/
```

Finally, start up the new DB container, restore the backup, then start the remaining Dispatcharr containers:

```bash
docker compose up --build -d dispatcharr-db --wait
cat backup_dispatcharr.sql | docker compose exec -T dispatcharr-db psql -U dispatcharr -d dispatcharr
docker compose up --build -d dispatcharr dispatcharr-celery dispatcharr-cache
```

### SonarQube DB

Take backup of the current database, then shut the SonarQube containers down:

```bash
docker compose exec sonarqube-db pg_dump -U ${SONARQUBE_DB_USER} -d ${SONARQUBE_DB_NAME} -cC > backup_sonarqube.sql
docker compose down sonarqube sonarqube-db
```

Upgrade the version of [PostgreSQL](https://registry.hub.docker.com/_/postgres) for `sonarqube-db`.
Next, delete the storage for `sonarqube-db` (make sure to copy this directory/volume first), and recreate it empty and owned by
the container's user (`2108`), otherwise Docker creates it as `root` and PostgreSQL can't initialise it:

```bash
sudo install -d -o 2108 -g 2108 ./storage/sonarqube-db/
```

Finally, start up the new DB container, restore the backup, then start the remaining SonarQube containers:

```bash
docker compose up --build -d sonarqube-db --wait
cat backup_sonarqube.sql | docker compose exec -T sonarqube-db psql -U ${SONARQUBE_DB_USER} -d ${SONARQUBE_DB_NAME}
docker compose up --build -d sonarqube
```

### Homebox DB

Take backup of the current database, then shut the Homebox containers down:

```bash
docker compose exec homebox-db pg_dump -U ${HOMEBOX_DB_USER} -d ${HOMEBOX_DB_NAME} -cC > backup_homebox.sql
docker compose down homebox homebox-db
```

Upgrade the version of [PostgreSQL](https://registry.hub.docker.com/_/postgres) for `homebox-db`.
Next, delete the storage for `homebox-db` (make sure to copy this directory/volume first), and recreate it empty and owned by
the container's user (`2101`), otherwise Docker creates it as `root` and PostgreSQL can't initialise it:

```bash
sudo install -d -o 2101 -g 2101 ./storage/homebox-db/
```

Finally, start up the new DB container, restore the backup, then start Homebox:

```bash
docker compose up --build -d homebox-db --wait
cat backup_homebox.sql | docker compose exec -T homebox-db psql -U ${HOMEBOX_DB_USER} -d postgres
docker compose up --build -d homebox
```

### Tandoor DB

Take backup of the current database, then shut the Tandoor containers down:

```bash
docker compose exec tandoor-db pg_dump -U ${TANDOOR_DB_USER} -d ${TANDOOR_DB_NAME} -cC > backup_tandoor.sql
docker compose down tandoor tandoor-db
```

Upgrade the version of [PostgreSQL](https://registry.hub.docker.com/_/postgres) for `tandoor-db`.
Next, delete the storage for `tandoor-db` (make sure to copy this directory/volume first), and recreate it empty and owned by
the container's user (`2100`), otherwise Docker creates it as `root` and PostgreSQL can't initialise it:

```bash
sudo install -d -o 2100 -g 2100 ./storage/tandoor-db/
```

Finally, start up the new DB container, restore the backup, then start the remaining Tandoor containers:

```bash
docker compose up --build -d tandoor-db --wait
cat backup_tandoor.sql | docker compose exec -T tandoor-db psql -U ${TANDOOR_DB_USER} -d ${TANDOOR_DB_NAME}
docker compose up --build -d tandoor
```

### Combined

#### Host

```shell
# Take backups
docker compose exec -T diurnal-db pg_dump -U ${DIURNAL_DB_USER} -d ${DIURNAL_DB_NAME} -Fc > backup_diurnal.dump
docker compose exec homebox-db pg_dump -U ${HOMEBOX_DB_USER} -d ${HOMEBOX_DB_NAME} -cC > backup_homebox.sql
docker compose exec linkwarden-db pg_dump -U ${LINKWARDEN_DB_USER} -d ${LINKWARDEN_DB_NAME} -cC > backup_linkwarden.sql
docker compose exec reitti-db pg_dump -U ${REITTI_DB_USER} -d ${REITTI_DB_NAME} -cC > backup_reitti.sql
docker compose exec romm-db pg_dump -U ${ROMM_DB_USER} -d ${ROMM_DB_NAME} -cC > backup_romm.sql
docker compose exec sonarqube-db pg_dump -U ${SONARQUBE_DB_USER} -d ${SONARQUBE_DB_NAME} -cC > backup_sonarqube.sql
docker compose exec tandoor-db pg_dump -U ${TANDOOR_DB_USER} -d ${TANDOOR_DB_NAME} -cC > backup_tandoor.sql

# Shut down all containers
docker compose down diurnal diurnal-db homebox homebox-db linkwarden linkwarden-db \
  reitti reitti-db reitti-cache reitti-tile-cache romm romm-cache romm-db sonarqube sonarqube-db tandoor tandoor-db

# Update for new PostgreSQL version
sudo rm -rf ./storage/diurnal-db/ ./storage/homebox-db/ ./storage/linkwarden-db/ ./storage/reitti-db/ ./storage/romm-db/ ./storage/sonarqube-db/ ./storage/tandoor-db/
sudo install -d -o 2103 -g 2103 ./storage/linkwarden-db/
sudo install -d -o 2105 -g 2105 ./storage/diurnal-db/
sudo install -d -o 2108 -g 2108 ./storage/sonarqube-db/
sudo install -d -o 2100 -g 2100 ./storage/tandoor-db/
sudo install -d -o 2101 -g 2101 ./storage/homebox-db/
sudo install -d -o 2215 -g 2215 ./storage/romm-db/
sudo install -d -o 2104 -g 2104 ./storage/reitti-db/data/  # Reitti mounts the data/ subdirectory
docker compose pull

# Start DB containers
docker compose up --build -d diurnal-db homebox-db linkwarden-db reitti-db romm-db sonarqube-db tandoor-db --wait

# Restore backups
docker compose exec -T diurnal-db pg_restore -U ${DIURNAL_DB_USER} -d ${DIURNAL_DB_NAME} --clean --if-exists --exit-on-error < backup_diurnal.dump
cat backup_homebox.sql | docker compose exec -T homebox-db psql -U ${HOMEBOX_DB_USER} -d postgres
cat backup_linkwarden.sql | docker compose exec -T linkwarden-db psql -U ${LINKWARDEN_DB_USER} -d postgres
cat backup_reitti.sql | docker compose exec -T reitti-db psql -U ${REITTI_DB_USER} -d postgres
cat backup_romm.sql | docker compose exec -T romm-db psql -U ${ROMM_DB_USER} -d postgres
cat backup_sonarqube.sql | docker compose exec -T sonarqube-db psql -U ${SONARQUBE_DB_USER} -d postgres
cat backup_tandoor.sql | docker compose exec -T tandoor-db psql -U ${TANDOOR_DB_USER} -d postgres

# Start services
docker compose up --build -d diurnal homebox linkwarden reitti reitti-cache reitti-tile-cache romm romm-cache sonarqube tandoor
```

#### SER

```shell
# Take backups
docker compose -f docker-compose-ser.yml exec authelia-db pg_dump -U ${AUTHELIA_DB_USER} -d ${AUTHELIA_DB_NAME} -cC > backup_authelia.sql
docker compose -f docker-compose-ser.yml exec lldap-db pg_dump -U ${LLDAP_DB_USER} -d ${LLDAP_DB_NAME} -cC > backup_lldap.sql
docker compose -f docker-compose-ser.yml exec lancensus-db pg_dump -U lancensus -d lancensus -cC > backup_lancensus.sql

# Shut down all containers
docker compose -f docker-compose-ser.yml down authelia authelia-cache authelia-db lldap lldap-db lancensus lancensus-db

# Update for new PostgreSQL version
sudo rm -rf ./storage/authelia-db/ ./storage/lldap-db/ ./storage/lancensus-db/
sudo install -d -o 2001 -g 2001 ./storage/authelia-db/
sudo install -d -o 2002 -g 2002 ./storage/lldap-db/
sudo install -d -o 2008 -g 2008 -m 700 ./storage/lancensus-db/
docker compose -f docker-compose-ser.yml pull

# Start DB containers
docker compose -f docker-compose-ser.yml up --build -d authelia-db lldap-db lancensus-db --wait

# Restore backups
cat backup_authelia.sql | docker compose -f docker-compose-ser.yml exec -T authelia-db psql -U ${AUTHELIA_DB_USER} -d postgres
cat backup_lldap.sql | docker compose -f docker-compose-ser.yml exec -T lldap-db psql -U ${LLDAP_DB_USER} -d postgres
cat backup_lancensus.sql | docker compose -f docker-compose-ser.yml exec -T lancensus-db psql -U lancensus -d postgres

# Start services
docker compose -f docker-compose-ser.yml up --build -d authelia authelia-cache lldap lancensus

```

## Misc Info

### Dispatcharr

Dispatcharr sits between the IPTV sources and Emby. It imports the IPTV provider's M3U/EPG and Tunarr's, and lets us
filter, rename and renumber channels, so Emby only sees a curated subset. Its UI is at `dispatcharr.<domain>`, behind
Authelia (`dispatcharr_admins` LLDAP group).

#### Initial Setup

1. Do the host setup in the comment above `dispatcharr`'s `PUID`/`PGID` in `compose/emby.yml` (storage directories and
   the secret key file), then start the stack.
2. Create the admin account from the LAN at `http://<main host IP>:9191`. First-time setup is only accepted from a
   private network, and requests through Cloudflare/Traefik arrive from your public IP.
3. Optional, to skip Dispatcharr's own login: create a Dispatcharr user with the same username as your LLDAP account,
   then under **Settings**> **Reverse Proxy Auth** turn it on with the header `Remote-User`. Only Traefik (the
   `REVERSE_PROXY_HOST_IP` in `DISPATCHARR_TRUSTED_PROXIES`) is trusted to send it, and Authelia overwrites the header
   on every request. If it doesn't sign you in, the Dispatcharr logs name the peer IP it ignored.
4. Add the sources under **M3U & EPG Manager**:
    - The IPTV provider's M3U (or Xtream Codes login) and EPG. Set its maximum streams to the subscription's
      connection limit, and use the group filters to drop unwanted groups at import.
    - Tunarr's M3U and XMLTV, at `http://tunarr:8000/...` (copy the paths from Tunarr's web UI).
5. Under **Channels**, add the channels Emby should show (optionally in a channel profile, e.g. `emby`), then select
   them and use **Auto-Match EPG**. A channel only gets guide data automatically if its `tvg-id` exactly matches an
   entry from an EPG source that had already loaded; Dispatcharr ignores the guide URL embedded in an M3U, so each
   provider's XMLTV must be added as its own EPG source.
6. After matching, refresh each EPG source. Programme listings are only parsed for EPG entries mapped to a channel, so
   until a refresh the guide shows "no program data".
7. Turn off the daily refresh of Dispatcharr's built-in `custom` account. It holds manually added streams, so it has no
   M3U, but its refresh is on by default and logs "No M3U source available" every day. The UI can't edit this account
   (raised upstream in [Dispatcharr#2151](https://github.com/Dispatcharr/Dispatcharr/issues/2151); drop this step once fixed):

   ```bash
   docker exec --user 2217:2217 -w /app dispatcharr python manage.py shell -c 'from apps.m3u.models import M3UAccount; a = M3UAccount.get_custom_account(); a.refresh_interval = 0; a.save(); a.refresh_from_db(); print(a.name, "refresh enabled:", a.refresh_task.enabled)'
   ```

#### Emby

In Emby, under **Live TV**, replace the existing IPTV and Tunarr sources with:

- A **M3U Tuner** with the URL `http://dispatcharr:9191/output/m3u` (all channels) or `.../output/m3u/<profile>`, and
  its simultaneous stream limit set to `0` (Dispatcharr enforces the provider's limit itself).
- A **XmlTV** guide provider with the URL `http://dispatcharr:9191/output/epg` (or `.../output/epg/<profile>`).

Both are read over the Docker `emby` network. Dispatcharr only serves its M3U/EPG output to private networks by
default (**Settings**> **Network Access**), so keep that default. Switching sources rebuilds Emby's channel list,
so guide mappings, favourites and scheduled recordings tied to the old channels need redoing.

If Emby's guide refresh then fails with `OutOfMemoryException` (reading the old tuners' stored channels) or a
`NullReferenceException` in `LiveTvManager`, restart Emby. Emby 4.11 no longer keeps its tuners in
`./storage/emby/config/config/livetv.xml`, but still loads stale tuners from it: with Emby stopped, move that file aside.

Subtitles pass through when the source carries them (DVB subtitle tracks reach Emby with the default **Proxy** stream
profile). Most IPTV and web-restreamed channels carry none.

### Dozzle

Dozzle's UI (the hub, on SER) mounts no Docker socket. Every host runs a Dozzle agent instead (`dozzle-agent-ser` on SER,
`dozzle-agent` on Main and Oracle), which the hub connects to on port 7007. All three agents are in one host group, so the
UI can merge the logs of every host into a single view. Container actions (restart, etc.) are carried out by the agent on
the container's own host. Login is OIDC through Authelia, limited to the `dozzle_admins` LLDAP group.

No agent mounts the socket either: each one reaches Docker through its own socket proxy, which allows logs, stats and
start/stop/restart only. Dozzle's remove, update and disk "Clean up" actions therefore fail, the host cards show no
load, disk or reclaimable figures, volume sizes are missing (and container sizes on SER, whose `zfs` storage driver
Dozzle won't size), and image update checks are off (`DOZZLE_IMAGE_CHECK_MODE`). Dozzle doesn't support agents behind a
proxy, so check logs, stats and a restart after every Dozzle upgrade (`.claude/reference/compose-hardening.md`, "Docker
socket access").

The hub and agents only trust one shared certificate. Never rely on Dozzle's built-in one, which is the same in every
install. Generate it once, from the repo root on SER:

```shell
mkdir -p docker/dozzle/certs
docker run --rm -v "${PWD}/docker/dozzle/certs":/out amir20/dozzle:v11.6.0-alpine generate-certs \
  --cert-out /out/dozzle_cert.pem --key-out /out/dozzle_key.pem
```

- Copy both files to `docker/dozzle/certs/` in the repo on Main and Oracle (`certs/` is gitignored).
- On every host, run the key permission step documented above the `user:` line of its Dozzle compose file.
- In the Oracle Cloud console, add an ingress rule to the instance's security list allowing TCP 7007 **only** from the
  home network's public IP.
- Restart the hub and all agents together whenever the certificate changes.

### Grafana

The traffic dashboard at `access.<domain>`: Grafana, Loki, Alloy and MaxMind's GeoIP updater, all on SER
(`compose/grafana.yml`). Alloy tails Traefik's access log and Authelia's container logs, adds GeoIP fields, and sends
them to Loki, which keeps 13 months. The **Traefik traffic** dashboard is provisioned from
`docker/grafana/config/dashboards/` and is the home page. It shows requests per day and per service, a map and table by
country, active visitors (distinct IPs per service in the last 15 minutes), client IPs, and Authelia's failed logins.
Every panel follows the **Traffic**, **Service**, **Status** and **IP** filters at the top. **Traffic** hides your own
requests by default: client IPs starting with one of the `HOME_IP_PREFIXES` in `env/grafana.env` (e.g. your home IPv6 /64) are
tagged as home traffic, and switching to **Include home** shows them. Grafana's own API and asset requests (the
dashboard's refreshes, Uptime Kuma's health check) aren't stored at all.

Successful requests that apps make by themselves in bulk aren't stored either: OwnTracks locations sent to Reitti, Emby's
video segments, and Tandoor's static files. Emby's playback progress reports are thinned to one per client IP every 5
minutes, so someone watching still counts as an active visitor. Failed requests to these apps are still stored, and
Traefik's `access.log` has everything. The filters are the `stage.drop` blocks in `docker/grafana/config/config.alloy`.

Login is OIDC through Authelia: `grafana_admins` get Grafana's Admin role and `grafana_users` get Viewer. The
dashboard can't be saved from the UI. To change it, edit it in the UI, export it as JSON, and replace the file.

First-time setup, on SER:

- Create a free MaxMind GeoLite account and license key, and set `GEOIPUPDATE_ACCOUNT_ID`/`GEOIPUPDATE_LICENSE_KEY`
  in `env/grafana.env`.
- Create the `grafana_admins` and `grafana_users` groups in LLDAP.
- Run the one-off host setup at the top of `compose/grafana.yml`.

Alloy loads the GeoIP database only when it starts. The updater refreshes it every 72 hours, so restart
`grafana-alloy` now and then (any `docker compose up` that recreates it also does) to use the latest copy.

### Homarr

#### Initial Setup

On initial start, you'll be asked to create an admin user. You won't be able to log in with this user unless you change
the following environment
variable:

```yaml
AUTH_PROVIDERS: "oidc"
```

To:

```yaml
AUTH_PROVIDERS: "credentials,oidc"
```

You will be asked to define a group used by your IdP (like Authelia or Authentik). You can use **homarr_admins** (or
another value if wanted), and you
will need to ensure your user has the same role in the IdP.

### LANCensus

[LANCensus](https://github.com/zodac/LANCensus#readme) scans the home LAN with ARP every 5 minutes from SER
(`lancensus.<domain>`, `compose/lancensus.yml`), keeps one entry per device with its uptime, and sends notifications
through Apprise (new devices, devices offline for 24 hours and back, scan failures). It replaced NetAlertX.

- **Sign-in** is OIDC through Authelia only (its password login is off): `lancensus_admins` may do everything, port scans
  and Wake-on-LAN included, with 2FA; `lancensus_users` may only look, with 1FA. If Authelia is down, nobody can sign in,
  but the scans and notifications carry on.
- **Networking**: it runs on the host's network, as ARP needs the LAN interface. Its UI listens only on the gateway of the
  internal `lancensus` Docker network (`172.16.82.1:8282`), which Traefik joins, so it isn't on SER's LAN address. That
  hides it rather than closes it: any container on SER can reach it, as with any port on the host, and so could a LAN
  device that adds a route to `172.16.82.0/29` through SER. The sign-in protects it: every request except `/healthz`
  needs one.
  Its database is on the internal `lancensus-internal` network at a fixed address (`172.16.82.10`), with no published port.
- **Settings in the UI win**: the scan interval, notifications, device types, owners and rooms in `compose/lancensus.yml`
  and `env/lancensus.env` are only read when the database is first created. Change them in the UI after that.
- **Backups**: `scripts/backup/backup.sh` dumps `lancensus-db` with the rest of the `lancensus` container group, which
  holds everything (the app itself stores nothing else). It also saves LANCensus's own export (devices and labels, as
  **Settings**> **Backup** downloads) in the snapshot as `backup_work/lancensus/lancensus-export_v<version>_<time>.json`
  (e.g. `lancensus-export_v1.0.0_2026-12-27T01:05.json`, in Main's time zone), through the API from Main with
  `BACKUP_LANCENSUS_API_KEY` in `env/backup.env`: an admin's key from **Settings**> **API Key**. Load it with **Import**
  (also on a new instance). If the key is empty or revoked, the export fails with a warning and the rest is still backed
  up.

#### Initial Setup

On SER, from the repo root, after pulling this repo's changes (Authelia's new client included):

1. In LLDAP, create the groups `lancensus_admins` and `lancensus_users`, and add yourself to `lancensus_admins`.
2. Copy the OIDC client secret to SER. Its digest is already in the `LANCensus OIDC` client in
   `docker/authelia/config/configuration.yml`; the secret itself is the gitignored `env/secrets/lancensus_oidc_client_secret`
   on Main. From Main, with `<ser>` your SSH alias for SER and `<ser-repo>` its checkout:

    ```bash
    ssh <ser> "cd <ser-repo> && umask 077 && cat > env/secrets/lancensus_oidc_client_secret" < env/secrets/lancensus_oidc_client_secret
    ```

   To make a new one instead, run Authelia's `crypto hash generate` as in [Speedtest Watcher](#speedtest-watcher), put the
   **Digest** in the client and the **Random Password** in that file.
3. Create the env file, the database password and the storage, and give the secrets to the container's user (the commands
   are also above `lancensus`'s `user:` line):

    ```bash
    cp env/lancensus.env.template env/lancensus.env  # Then set the owners and rooms (or empty them), and see step 4
    (umask 077 && openssl rand -hex 32 > env/secrets/lancensus_db_password)
    sudo install -d -o 2008 -g 2008 -m 700 storage/lancensus-db
    for s in db_password oidc_client_secret; do sudo chown 2008:2008 "env/secrets/lancensus_${s}"; sudo chmod 400 "env/secrets/lancensus_${s}"; done
    ```

4. In Apprise, save a configuration under a random key (`openssl rand -hex 16`) that holds
   `discord://<webhook_id>/<webhook_token>?format=markdown` (a new Discord webhook for the channel you want).
   `?format=markdown` gives the coloured cards. Set `LANCENSUS_APPRISE_URL` in `env/lancensus.env` to
   `https://apprise.<domain>/notify/<key>`.
5. Restart Authelia for its new client, recreate Traefik for its new network, then start LANCensus:

    ```bash
    docker compose -f docker-compose-ser.yml up -d --force-recreate authelia --wait
    docker compose -f docker-compose-ser.yml up -d traefik --wait
    docker compose -f docker-compose-ser.yml up -d lancensus --wait
    docker compose -f docker-compose-ser.yml logs lancensus
    ```

    The log should show `oidc=true`, `The OIDC provider is ready`, `Listening address=172.16.82.1:8282`, the scan targets
    (SER's LAN interface and subnet) and `Finished a scan`.

### qBittorrent

Two instances: the Docker one at `qbittorrent.<domain>` (`compose/qbittorrent.yml`), and one running natively on Main at
`torrent.<domain>` (`TORRENT_URL`, routed by `docker/traefik/config/dynamic_configs/service_torrent.yml`). Authelia is
the only login through those hostnames, for the `qbittorrent_admins` group: both qBittorrents skip their own login for
requests from SER's IP, which is where Traefik connects from. Anything else still needs qBittorrent's password: LAN
access to the Web UI port, and the *arr apps, which reach qBittorrent directly over the Docker network or the LAN.

Two consequences. Anything else on SER that can reach Main's Web UI ports skips qBittorrent's login too. And both
routers must keep `authelia-forward-auth-basic@file`: without it, the public hostnames would have no login at all.

nzb360 can't use Authelia's login page, so it logs in to Authelia with basic auth instead: a custom
`Authorization: Basic ...` header holding the `nzb360` LDAP account's login, which Authelia checks before looking for a
session cookie. It's the LDAP account's login, not qBittorrent's: qBittorrent skips its own login for requests through
SER, so it doesn't need one. Only the routers nzb360 calls accept it (`authelia-forward-auth-basic@file`: both
qBittorrents, and Lidarr, Readarr and Prowlarr): every other forward-auth host takes only Authelia's session cookie, so a
password alone opens nothing there. The same chain removes the header before it reaches the app.
Failures count towards Authelia's failed-login ban, which is per user: with your own login in nzb360, its retries ban
your own account.

The header goes in nzb360's custom headers, not its username/password fields. From those fields nzb360 sends the login
only after a 401 challenge, so every API call (several every few seconds) first fails as `<anonymous>` and floods
Authelia's log. Filled-in fields also replace a custom `Authorization` header, so they must stay empty.

Setup:

- In LLDAP, create the `qbittorrent_admins` group and add yourself and anyone else who should have access. Create an
  `nzb360` user with a long random password, in that group only. Authelia also lets it call the `/api` of three *arr apps
  ([below](#nzb360-and-homarr-with-the-arr-apps)), and nothing else.
- In nzb360, for each qBittorrent server, leave the username and password empty and add a custom header `Authorization`
  with the value `Basic <base64>`. On Main, this prints the base64 without putting the password in shell history:
  `read -rs -p 'nzb360 password: ' P; echo; printf 'nzb360:%s' "$P" | base64 -w0; echo; unset P`
- In each qBittorrent's **Web UI** settings:
    - Turn on **Bypass authentication for clients in whitelisted IP subnets**, with SER's LAN IP as a `/32` (e.g.
      `192.168.1.10/32`) and nothing else.
    - Turn off **Bypass authentication for clients on localhost** (the Docker one's healthcheck uses a static file, so it
      doesn't need it), and leave **Enable reverse proxy support** off. With reverse proxy support on, qBittorrent would
      check the visitor's forwarded IP instead of SER's, and show its login page again.
    - Turn off **Use UPnP / NAT-PMP to forward the port from my router**: it would ask the router to publish the Web UI
      directly, skipping Cloudflare, Traefik and Authelia.

Uptime Kuma checks `/images/qbittorrent-tray.svg`, the one path Authelia lets through: qBittorrent has no unauthenticated
health endpoint, and serves no `favicon.ico`.

### nzb360 and Homarr with the *arr apps

The public `/api` of Lidarr, Readarr and Prowlarr needs an Authelia login **and** the app's API key. Their UIs have no login
of their own (Authelia is the only one), so the `nzb360` account must never be added to `servarr_admins`: its password alone
would then open them. Authelia allows it by name, on `/api` only.

- **nzb360:** for each of the three, set the API key, leave any username and password empty, and add the same custom
  `Authorization` header as for [qBittorrent](#qbittorrent). Its image loader doesn't send that header, so Authelia lets
  image files under `/api/v1/mediacover/` through without a login, and the app still checks the API key in their URL.
  If something still doesn't load after changing a header or key, clear the app's cache (not its data).
- **Homarr:** its integrations can send only an API key, so their URLs must be the LAN ones: `http://<MAIN_HOST_IP>:4002`
  (Lidarr), `:4004` (Readarr) and `:4016` (Prowlarr). The links you click can stay on the public hostnames.

Authelia's log shows refused URLs in full, including any API key in them. Radarr, Sonarr and Bazarr don't have this extra
login: their public API needs only the API key.

### Speedtest Watcher

Runs a scheduled Ookla speed test on SER (`speedtest.<domain>`, `compose/speedtest.yml`) and keeps the history, graphs and
alerts. Login is OIDC through Authelia, limited to the `speedtest_admins` LLDAP group: the app has no roles, so anyone who can
sign in can change everything. There is no database container. Its results **and all of its settings** are in the SQLite
database in `storage/speedtest-watcher/data/`, which must stay on a local disk (see [Built-In Backups](#built-in-backups)).

#### Initial Setup

1. Create the `speedtest_admins` group in LLDAP, and add yourself to it.
2. Generate the OIDC client secret on SER. Put the **Digest** in the `Speedtest Watcher OIDC` client in
   `docker/authelia/config/configuration.yml`, restart `authelia`, and keep the **Random Password** for step 6:

    ```bash
    docker compose -f docker-compose-ser.yml exec authelia authelia crypto hash generate pbkdf2 \
      --variant sha512 --random --random.length 72 --random.charset rfc3986
    ```

3. In Apprise, save a configuration with the key `speedtest` that holds
   `discord://<webhook_id>/<webhook_token>?format=markdown&fields=no`. The two options turn the alerts into Discord cards.
4. Create the storage directories with the command above the `user:` line in `compose/speedtest.yml`.
5. Start the app, then open `https://speedtest.<domain>`. **It is open to the internet until sign-in is turned on**, so do step 6
   straight away:

    ```bash
    docker compose -f docker-compose-ser.yml up -d speedtest --wait
    ```

6. Complete the welcome steps (Ookla, and the speeds that results are judged against), then go straight to **Settings**>
   **Security**. Turn on **Require sign-in**, with provider URL `https://auth.<domain>`, the client ID from Authelia's
   configuration, the secret from step 2, the default scopes, and **No access** for people who aren't signed in. Saving sends you
   to Authelia to sign in. Check that a private window can't see anything.
7. Set the rest under **Settings**:
    - **Schedule**: every hour. Ookla limits tests per home IP, and refuses them with "Limit reached" if they run too often. If
      that happens, pause the tests for a few hours, as every retry counts towards the limit.
    - **Provider**: **Random**, only these servers: `5749`, `25477`, `4953`, `11327`.
    - **Storage**: data retention of `30` days.
    - **Integrations**> **Apprise**: server URL `https://apprise.<domain>` (the public URL, so that Apprise can move to another host),
      key `speedtest`, no URLs and no title. Turn off the messages for finished and skipped tests, paste in the messages from
      [Alert Cards](#alert-cards), then use **Send test** (it sends the finished message, so it looks plainer than the others).

Upgrades and restarts keep these settings. If the data directory is ever lost, or **Factory reset** is used, the app has no login
again until step 6 is repeated (accepted risk). When moving it to another host, copy the directory before starting it there.

#### Alert Cards

The messages for the Apprise integration. Apprise colours the card by alert type: red for a failed test, yellow for missed
targets, green for meeting them again, and blue for the connection alerts. The `diff` block shows what went wrong in red. The
app can't change a message depending on the result, so it names the missed targets instead of highlighting their rows.

Test failed:

````text
### ❌ Speed test failed ❌
```diff
- %error%
```
**Time**
%year%-%month%-%day% %hour%:%minute%

[Open Speedtest Watcher](https://speedtest.<domain>)
````

Targets missed:

````text
### ⚠️ Speed test missed its targets ⚠️
```diff
- Missed: %missed%
```
**Download**
%download% Mbps (target: at least %threshold_download%)

**Upload**
%upload% Mbps (target: at least %threshold_upload%)

**Ping**
%ping% ms (target: at most %threshold_ping%)

**Packet Loss (%)**
%packet_loss%

**Server**
%server%

**Time**
%year%-%month%-%day% %hour%:%minute%

[Open Speedtest Watcher](https://speedtest.<domain>)
````

Targets met again:

````text
### ✅ Speed tests are meeting their targets again ✅
**Download**
%download% Mbps (target: at least %threshold_download%)

**Upload**
%upload% Mbps (target: at least %threshold_upload%)

**Ping**
%ping% ms (target: at most %threshold_ping%)

**Server**
%server%

**Time**
%year%-%month%-%day% %hour%:%minute%

[Open Speedtest Watcher](https://speedtest.<domain>)
````

Connection lost:

````text
### ❌ The internet connection is down ❌
```diff
- Down since %since%
```
````

Connection restored:

````text
### ✅ The internet connection is back ✅
**Went Offline**
%since%

**Downtime Duration**
%downtime%
````

#### Locked Out

If OIDC breaks, uncomment `DISABLE_AUTH` in `compose/speedtest.yml`, run step 5 again, and fix the settings under **Security**.
Then comment it out and run step 5 once more. The app is open to the internet while it is set.

### Tracearr

Emby statistics and stream monitoring on Main (`tracearr.<domain>`, `compose/tracearr.yml`). Login is OIDC through
Authelia, limited to the `tracearr_admins` LLDAP group. The owner account is matched to Authelia by email; anyone else must
also be linked to an Emby user in Tracearr. Until the owner exists, only the claim code guards the set-up page.

Tracearr replaced Jellystat, which was removed from the repo and every host on 2026-12-26, once its history was imported.
Jellystat's snapshots are kept in the restic repository (host `main`, group `jellystat`), which is why each backup flags
that group.

The LLDAP group only decides who can reach Tracearr: Tracearr doesn't read groups, and never creates people from OIDC. To let
someone else in, find their Emby user in Tracearr (matched by LLDAP username = Emby username, or set its email to their LLDAP
email), then on their user page set sign-in to **Allow** and the role (**Member** sees only their own activity, **Admin**
sees everyone's).

TODO: Manage roles through Authelia/LLDAP groups instead, once Tracearr supports it: requested upstream in
[discussion #1564](https://github.com/connorgallopo/Tracearr/discussions/1564). Check for it on every Tracearr upgrade; if it
ships, add the `groups` scope to the `Tracearr OIDC` client in Authelia, split `tracearr_admins` into admin and member groups,
and drop the per-person steps above.

#### Initial Setup

1. Create the `tracearr_admins` group in LLDAP, and add yourself to it. Your LLDAP email becomes the owner account's email.
2. The `Tracearr OIDC` client is in `docker/authelia/config/configuration.yml`, and `compose/tracearr.yml` already has its
   client ID. Put the secret that its digest was made from in `env/tracearr.env` (`TRACEARR_OIDC_CLIENT_SECRET`), then
   restart `authelia` on SER. To replace the secret, generate a new one on SER, put the **Digest** in the client and the
   **Random Password** in `env/tracearr.env`:

    ```bash
    docker compose -f docker-compose-ser.yml exec authelia authelia crypto hash generate pbkdf2 \
      --variant sha512 --random --random.length 72 --random.charset rfc3986
    ```

3. Fill in the other `TRACEARR_*` values in `env/tracearr.env` (see `env/tracearr.env.template`).
4. Create the storage directories with the command above the `user:` line in `compose/tracearr.yml`.
5. Start the app, then open `https://tracearr.<domain>` and do step 6 straight away:

    ```bash
    docker compose up -d tracearr --wait
    ```

6. Enter the claim code (`TRACEARR_CLAIM_CODE`, also printed in the logs), then follow the set-up steps:
    - **Media server**: Emby.
    - **Owner account**: a username and password, with **your LLDAP email**: OIDC matches the owner by email only.
    - **Connect server**: `http://<MAIN_HOST_IP>:8096` (Emby's published port), with an API key made in Emby's **Dashboard**>
      **Advanced**> **API Keys**. Set the public address to `https://emby.<domain>`.
    - **Import history**: skip it. Emby's Playback Reporting plugin is only an import source: Tracearr doesn't need it to
      track new plays.
7. Sign out, and sign back in with **Authelia** to check that it opens the owner account. Then turn on **Settings**> **Access**>
   **Sign-in**> **Single sign-on only**.
8. Under **Settings**> **Servers**> **Connections**, use **Link your account** on the Emby row to link your own Emby user to the
   owner (Emby sends no emails, so it otherwise shows as a separate member). For real-time sessions and CPU/memory charts,
   install **Tracearr SSE** from Emby's **Plugins**> **Catalog** (Notifications row) and restart Emby; without it, Tracearr polls.
9. Under **Settings**> **Backup**, schedule a weekly backup and keep 4.

#### Locked Out

If OIDC breaks, turn password sign-in back on and set a password for the owner, then sign in at
`https://tracearr.<domain>/login?all`. Turn **Single sign-on only** back on once OIDC is fixed:

```bash
docker compose exec tracearr node apps/server/dist/scripts/cli.js enable-local-login
docker compose exec -it tracearr node apps/server/dist/scripts/cli.js reset-password
```

## Reverse Proxy Security

### Valkey (traefik-provider) authentication

`traefik-kop` on the main host writes router definitions into the Valkey instance on the reverse proxy
host, so that port cannot be container-only and is bound to the LAN IP. Anything on the LAN that can reach
it could otherwise write a router for an existing hostname pointing at a backend of its choice - silent
interception on a legitimate TLS name. Two locks protect it:

- **Mutual TLS.** The published port (`6380`) only accepts TLS 1.3 connections that present a client certificate
  signed by the provider's own private CA, so a LAN client without `traefik-kop`'s certificate is dropped in the
  handshake, before it can try the password, and the password is encrypted on the wire. `traefik` itself uses the
  plain port `6379` over the `traefik` Docker network, which is not published.
- **A password**, checked after the handshake.

#### Certificates

A private CA signs one server certificate (`traefik-provider`, the name `traefik-kop` checks through
`REDIS_TLS_SERVER_NAME`, so no IP goes in it) and one client certificate (`traefik-kop`), all valid for 10 years.

**The current certificates expire on 2036-12-18.** Keep a calendar reminder for a month before that. Check the date
with:

```bash
openssl x509 -enddate -noout -in env/secrets/traefik_provider_client.crt
```

Nothing warns you when they expire. While `traefik-kop` keeps running, it only logs `"level":"error" ... failed to
store configuration` with the TLS reason. The container stays healthy, because its healthcheck only proves the binary
runs. Routes already in Valkey keep working, so the first sign is a new or changed app on Main not appearing in
Traefik. Once `traefik-kop` restarts, it exits with `fatal ... failed to connect to redis ... expired certificate` and
keeps restarting.

`docker/traefik/scripts/issue-provider-certs.sh` issues them. Run it on Main, from the repo root. Replace
`<ser-user>@<ser-host>` and `<repo-path-on-ser>`:

```bash
bash docker/traefik/scripts/issue-provider-certs.sh <ser-user>@<ser-host> <repo-path-on-ser>             # first time
bash docker/traefik/scripts/issue-provider-certs.sh <ser-user>@<ser-host> <repo-path-on-ser> --reissue   # replace them all
```

It generates the certificates into `env/secrets/`, which is gitignored. It streams the server's three files to SER
with `ssh` and `tar` (`scp` to SER fails) and removes them from Main. `traefik_provider_ca.key` stays on Main only: it
is needed only to issue new certificates, and no container mounts it. Without `--reissue`, the script refuses to run
if certificates already exist.

When the script ends, it prints the commands still to run:

1. On SER, give the files to the container's user (ID `2000`). These need `sudo`, the same commands as above
   `traefik-provider`'s `user:` in `compose/traefik.yml`. Then recreate `traefik-provider`.
2. On Main, recreate `traefik-kop`. It can't sync between the two steps. Its log should show `publishing ...` lines
   and no `fatal`.
3. Update the expiry date above, and the calendar reminder.

To confirm that a client without the certificate is refused, run this from Main. It should fail with `Server closed
the connection` or `I/O error`, never reaching the password:

```bash
docker run --rm --entrypoint valkey-cli valkey/valkey:9.2.2-alpine -h <ser-ip> -p 6380 --tls --insecure ping
```

#### Password

Generate one with
`openssl rand -hex 32`, and keep it alphanumeric - it is written into Valkey's config file and `sed`-substituted into
the Traefik config, so spaces, quotes and `| & \` would break one or the other.

The same value lives in two files, which must match (neither is committed; each `.template` carries only a
placeholder):

- On SER, `env/secrets/traefik_provider_password`, read as a Compose secret by `traefik-provider` (into a tmpfs config
  file) and by `traefik` (into its rendered static config). The host commands to create it are above
  `traefik-provider`'s `user:` in `compose/traefik.yml`.
- On Main, `TRAEFIK_PROVIDER_PASSWORD` in `env/shared/traefik-provider.env`, for `traefik-kop`'s `REDIS_PASS`. It has
  no file option, so `docker inspect traefik-kop` shows it.

Traefik ignores environment variables entirely when `--configFile` is used, and `providers.redis.password`
only exists in the static config, so `docker/traefik/config/traefik.yml` carries a `__REDIS_PASSWORD__`
placeholder that is substituted into a tmpfs copy at container start. The secret never touches disk and
never enters the repo.

### Authenticated Origin Pulls

Without it, everything Cloudflare provides - WAF, the rate limiting keyed on `Cf-Connecting-Ip`, DDoS
handling - is bypassed by anyone who learns the origin IP and connects directly with the right SNI.
`config_tls.yml` requires a client certificate signed by Cloudflare's origin-pull CA. Both Traefik instances use
it, so fetch the CA on the reverse proxy host and on Oracle (it is not in git, as `certs/` is gitignored):

```bash
curl -o docker/traefik/certs/cloudflare_origin_pull_ca.pem \
  https://developers.cloudflare.com/ssl/static/authenticated_origin_pull_ca.pem
```

**Order matters.** Turn Authenticated Origin Pulls on in the Cloudflare dashboard *first*
(SSL/TLS → Origin Server → Authenticated Origin Pulls), confirm it is active, and only then deploy this
config. The other way round, Cloudflare presents no client certificate, every handshake fails, and every
site behind the proxy goes down at once. To roll back, comment out the `clientAuth` block in
`config_tls.yml` and restart Traefik.

### Country Whitelist

Requests from countries outside a whitelist are blocked by Cloudflare, before they reach the home connection or
Oracle. It lives only in the Cloudflare dashboard, not in this repo: a WAF custom rule named `Country whitelist`
(Security → Security rules), with the action *Block* and this expression:

```text
(not ip.src.country in {"AA" "BB"})
```

The codes are the allowed countries ([ISO 3166-1 alpha-2](https://en.wikipedia.org/wiki/ISO_3166-1_alpha-2), e.g.
`GB`, not `UK`). The rule has no hostname, so it covers the root domain and every subdomain, but only for DNS
records that are proxied (orange cloud). It relies on Authenticated Origin Pulls above, without which anyone could
skip it by connecting to the origin directly.

- **Keep Oracle's country on the list.** Uptime Kuma checks each app through its public URL, so blocking it marks
  everything as down. Check Oracle's country as Cloudflare sees it, on Oracle:
  `curl -4 -s https://www.cloudflare.com/cdn-cgi/trace | grep loc=` (and again with `-6` if it has IPv6).
- **Before travelling**, add the destination's country, or use a VPN that exits at home. The rule doesn't apply
  to the Cloudflare dashboard, so it can be fixed from anywhere.
- **To allow one IP from a blocked country**, add `and not ip.src in {203.0.113.10}` to the expression.
- **Blocked requests don't reach Traefik**, so they're missing from the Grafana dashboard. They're in Cloudflare
  under Security → Analytics → Events.
- It doesn't cover anything that bypasses Cloudflare, such as torrent ports or other router port-forwards.
- Use *Block*, not *Managed Challenge*: native apps (Emby, Navidrome clients, OwnTracks, nzb360) can't complete a
  browser challenge.

----

### RomM

#### Logging

To reduce the amount of nginx logs printed in the docker console, the following update can be done (there is currently
no easy way to configure this).

```bash
docker exec -it romm bash
vi /etc/nginx/nginx.conf

# Find the line with 'access_log', and replace with the following:
map $status $loggable
{ 
  ~^[2] 0; 
  default 1; 
}
access_log /dev/stdout romm_log if=$loggable;

# Then exit and restart the container
exit
docker restart romm
```

#### Emulator Streaming

RomM streams real emulators into its player from two
[LinuxServer webstation](https://docs.linuxserver.io/images/docker-webstation/) containers (a Selkies desktop plus the
[romm-broker](https://romm-streaming.github.io/romm-broker/)), defined in `compose/romm.yml` and wired up in the
`streaming` block of `docker/romm/config/config.yml`. Each container streams one session at a time:

| Container               | Path                             | Platforms                                                                 |
|-------------------------|----------------------------------|---------------------------------------------------------------------------|
| `romm-webstation-retro` | `game.<domain>/streaming-retro/` | PS1, PSP, DS, N64                                                         |
| `romm-webstation`       | `game.<domain>/streaming/`       | PS2, GameCube, Wii, Xbox, PS3, Xbox 360, Switch, 3DS (and retro overflow) |

- Retro games use the retro container first, and fall back to the modern one only when it's busy (a pool). While a
  retro game is running there, a PS2-or-newer game can't start.
- Both share the host's AMD GPU through `/dev/dri` (Mesa rendering, VA-API H.264/H.265 encoding).
- The browser reaches them on RomM's own origin through Traefik, with the same middleware as RomM itself (rate-limit
  and secure headers, no forward-auth: RomM shows them in a frame, where Authelia's login page can't load). Access is
  gated by RomM: it signs users in, then hands the browser a per-session token, and only admins can open a desktop.
  RomM talks to them directly over the `romm` network with the shared `ROMM_STREAMING_BROKER_SECRET`, not through
  Traefik. Access logs are off for these paths, as the session tokens are in the URL.
- Sessions are solo: the room's **Player Invite Link** / **Viewer Invite Link** can't seat anyone
  (`BROKER_MAX_ROOM_VIEWERS: "0"`), and Selkies' own view-only sharing links are off. The room still shows the invite
  tile, as there's no setting to hide it. Remove those three settings from both webstations to allow guests.
- Each container has its own `/config` (`storage/romm-webstation*`), so per-container settings (controller mappings,
  emulator preferences) need setting in both for the pooled retro platforms. Saves live in RomM, not in the containers.

##### First-Time Setup

As a RomM admin, open RomM's **Administration > Streaming**, which lists both containers, and use **Open desktop** on
the one you want (opening `/streaming/` directly only shows "No Active Session"). A desktop takes the container's
single session like a game does, so use **End desktop session** when you're done. Your BIOS/firmware dumps are
visible read-only in the emulators' file dialogs under `/romm/library/<Console>/bios/`.

| Platform (emulator)    | Container | One-time setup                                                                                     |
|------------------------|-----------|----------------------------------------------------------------------------------------------------|
| PS2 (PCSX2)            | modern    | Run the first-run wizard and select the BIOS. Set memory card slot 1 to the **Folder** type        |
| GameCube/Wii (Dolphin) | modern    | GameCube: none. Wii: set Wii Remotes 1-4 to **Emulated**, with devices `SDL/0`-`SDL/3` (see below) |
| Xbox (xemu)            | modern    | Set the MCPX boot ROM, flash BIOS and HDD image (default `/config/xemu/xbox_hdd.qcow2`), relaunch  |
| PS3 (RPCS3)            | modern    | **File > Install Firmware** (`PS3UPDAT.PUP`); bind the Savestate shortcut to `ctrl+s`              |
| Xbox 360 (Xenia)       | modern    | Launch once from the desktop and **create a profile** (without one, launches stall and saves fail) |
| Switch (Eden)          | modern    | **Tools > Install decryption keys**, then **Install firmware**                                     |
| 3DS (Azahar)           | modern    | None                                                                                               |
| PS1 (DuckStation)      | both      | None: the BIOS is copied from RomM's firmware (`PS/bios`) at launch                                |
| PSP, N64 (RetroArch)   | both      | None                                                                                               |
| DS (RetroArch)         | both      | None (optional `bios7.bin`/`bios9.bin`/firmware in `DS/bios` are copied at launch)                 |

Controllers: every browser gamepad (DualSense, Xbox, Switch Pro, ...) reaches the emulators as the same virtual Xbox
360 pad, numbered by player, so each emulator's mapping is set once per container in the desktop and works for every
user and controller. Desktop sessions and game launches share it. The broker binds Dolphin's GameCube pads itself
(`SDL/<n>/Xbox 360 Controller`), but not its Wii Remotes: in **Controllers**, set each Wii Remote to **Emulated Wii
Remote**, then **Configure** it with that device, its buttons, the pointer (e.g. on the right stick) and the
**Extension** (Nunchuk or Classic Controller, depending on the game). A player who wants different buttons can remap
them in the room's **Controls** panel, which only affects their own controller and resets with each session.

Who can stream is set by RomM's own permissions (**Administration > Users**, the **Streaming** entity of each
permission group). Both webstations set `HARDEN_DESKTOP`, as anyone holding a session's mouse and keyboard could
otherwise switch it to the desktop and open a terminal. It disables terminals and `xdg-open`, turns off Selkies' file
transfers, and hides the right-click switch into desktop mode; RomM's **Open desktop** still works for admins. For
emulator maintenance that needs a terminal or file uploads, comment it out on that container and run
`docker compose up -d <container>`, then put it back. Files can also be placed from Main under
`storage/romm-webstation*/` (owned by `2215`).

RetroAchievements can't be earned per user while streaming yet. An account logged into an emulator inside a container
would be used by everyone who plays there, so leave the emulators logged out. Per-user logins are planned upstream:
RomM sends the signed-in user's login with each session ([romm#5049](https://github.com/rommapp/romm/pull/5049)), and
the broker passes it to the emulator ([romm-broker#173](https://github.com/romm-streaming/romm-broker/pull/173) for
RetroArch, [#116](https://github.com/romm-streaming/romm-broker/issues/116) for DuckStation). Each user's
RetroAchievements username in their RomM profile still syncs the progress they've made elsewhere.

##### Validation

GPU acceleration, from Main, once a game or the desktop has been opened on each container:

```bash
docker compose logs romm-webstation romm-webstation-retro | grep -E 'Render node|Renderer:|video group'
```

Expect `Render node 0 encodes H264, H265 on vaapi` (hardware encoding; the RX 6700 XT has no AV1 encoder) and
`Renderer: GL on /dev/dri/renderD128` (hardware rendering) from each container. `llvmpipe` anywhere means software
rendering (see below). In the Selkies sidebar, use the H.264 (VA-API) encoder, and avoid "FullColor 4:4:4", which AMD
can't hardware-encode.

Per platform: launch a game from its RomM page, play, make an in-game save, use **Save & exit**, check the save appears
in the game's save data, then relaunch and check it restores. **Save & exit** also leaves a save state under
**States**. On PS2 and GameCube (`memory_card_sync`), in-game saves live on the whole memory card instead, which RomM
keeps as its own library: it shows under **Memory card** / **Manage memory cards** on the game's streaming screen,
not under **Saves**. Then check the pool: with a PS1 game running, a second
PS1 game should land on the modern container, and a third concurrent launch should be refused.

##### Troubleshooting

- `vkcube` shows `llvmpipe`: the container can't open the render node. Check `ls -l /dev/dri` on Main, and that the
  log has `adding /dev/dri/renderD128 to video group ...` (LinuxServer's init grants the device's group to the
  emulator user itself, so `group_add` doesn't help here).
- `/streaming/` shows RomM's 404 page: the trailing `/` is missing (the router matches `/streaming/`). With it, and
  no session running, "No Active Session" is expected: sessions are only started from RomM.
- A session shows a white screen in your usual browser profile but works in a private window, with 404s for
  `/streaming/stream/assets/...` in the console: the browser is still using a cached copy of the Selkies page from
  before a webstation image upgrade, which points at asset files that no longer exist. In DevTools, go to
  **Application** and unregister the site's service workers and delete its **Cache storage**. If that isn't enough,
  tick **Disable cache** in **Network** and reload once.
- An emulator won't start: check `docker compose logs romm-webstation` (or `romm-webstation-retro`), then the
  emulator's own output, which the broker keeps in `/config/<emulator>.log` (e.g.
  `storage/romm-webstation-retro/duckstation.log`). Upstream warns that extra security settings
  can stop emulators from launching; if a hardening setting is the cause, relax only that one and comment why.

### SonarQube

#### Initial Setup

When first starting SonarQube, the container may fail to come up with the following error:

```shell
ERROR es[][o.e.b.Elasticsearch] fatal exception while booting Elasticsearch
java.lang.IllegalStateException: Unable to access 'path.data' (/opt/sonarqube/data/es8)
  at org.elasticsearch.bootstrap.FilePermissionUtils.addDirectoryPath(FilePermissionUtils.java:66) ~[elasticsearch-8.14.3.jar:?]
  at org.elasticsearch.bootstrap.Security.addFilePermissions(Security.java:236) ~[elasticsearch-8.14.3.jar:?]
  at org.elasticsearch.bootstrap.Security.createPermissions(Security.java:178) ~[elasticsearch-8.14.3.jar:?]
  at org.elasticsearch.bootstrap.Security.configure(Security.java:125) ~[elasticsearch-8.14.3.jar:?]
  at org.elasticsearch.bootstrap.Elasticsearch.initPhase2(Elasticsearch.java:202) ~[elasticsearch-8.14.3.jar:?]
  at org.elasticsearch.bootstrap.Elasticsearch.main(Elasticsearch.java:74) ~[elasticsearch-8.14.3.jar:?]
Caused by: java.nio.file.AccessDeniedException: /opt/sonarqube/data/es8
```

This can be resolved by stopping the container and running the following command on the mounted directory:

```shell
sudo chown -R 2108:0 ./storage/sonarqube
```

There may be a subsequent error on Linux:

```shell
max virtual memory areas vm.max_map_count [65530] is too low
```

This can be resolved by updating the setting on the host machine, by running the following commands:

```shell
sudo vi /etc/sysctl.conf
# Add the following line:
vm.max_map_count=262144
# Exit vi
sudo sysctl --system
```

##### OIDC Authentication

The [sonar-auth-oidc](https://github.com/sonar-auth-oidc/sonar-auth-oidc) plugin is used to enable OIDC support. To
install the plugin:

- Download the latest JAR file
- Copy the JAR to the container

```shell
docker cp sonar-auth-oidc-plugin-3.0.0.jar sonarqube:/opt/sonarqube/extensions/plugins
```

- Restart the container

```shell
docker restart sonarqube
```

By default, users logging in using OIDC will be assigned to the `sonar-users` group (built-in to SonarQube). In order to
create an administrator, ensure they are added to the `sonar_admins` group in your IdP (the name of the admin group can
be changed at <https://sonarqube.example.com/admin/groups>).

#### Admin Authentication

If OIDC authentication fails, you can force SonarQube to allow you to use admin credentials by going to this link:
**<https://sonarqube.example.com/?auto-login=false>**

If the admin password needs to be reset, the following commands can reset it to `admin`:

```shell
dockerexec sonarqube-db
psql

update users set crypted_password='100000$t2h8AtNs1AlCHuLobDjHQTn9XppwTIx88UjqUm4s8RsfTuXQHSd/fpFexAnewwPsO6jGFQUv/24DnO55hY6Xew==',
salt='k9x9eN127/3e/hf38iNiKwVfaVk=',
hash_method='PBKDF2',
reset_password='true',
user_local='true'
where login='admin';

exit
exit
```

#### Upgrade

When updating SonarQube, check the logs for a message like the following:

```log
The database must be manually upgraded. Please backup the database and browse /setup. For more information: https://docs.sonarsource.com/sonarqube/latest/setup/upgrading
```

Log in to the `/setup` link and follow the instructions.

### Tandoor

#### Initial Setup

Once installed, go to the Django admin console (**User**> **Admin**), then click on **Sites**. Manually update the
*Domain Name* and *Display Name* to
your own domain name. This cannot be configured through environment variables.
