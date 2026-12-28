# RomM

<img src="../../logos/romm.png" alt="RomM logo" width="64">

Game library, with the ROMs, saves and artwork of every console. Games can be played in the browser, either emulated there or
streamed from Main.

| Item             | Details                                                                          |
|------------------|----------------------------------------------------------------------------------|
| **Host**         | Main                                                                             |
| **Address**      | `game.<domain>` (`games.<domain>` redirects), LAN port `4006`                    |
| **Compose file** | [`compose/romm.yml`](../../compose/romm.yml)                                     |
| **Sign-in**      | OIDC, 1FA (`romm_admins`, `romm_users`)                                          |
| **Data**         | `storage/romm*/`; ROMs and saves on the NAS                                      |
| **Backup**       | [Full backup](../backups.md#full-backups); by hand before an upgrade (see below) |
| **Upstream**     | [rommapp/romm](https://github.com/rommapp/romm)                                  |

The configuration is `docker/romm/config/config.yml`, mounted read-only: edit it there, not in RomM's UI. The library has one folder per
console, each with a `roms` and a `bios` folder. The metadata providers' API keys are in
`env/secrets/romm_*`.

## Emulator streaming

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
  RomM talks to them directly over the `romm` network with the shared `env/secrets/romm_streaming_broker_secret`, not through
  Traefik. Access logs are off for these paths, as the session tokens are in the URL.
- Sessions are solo: the room's **Player Invite Link** / **Viewer Invite Link** can't seat anyone
  (`BROKER_MAX_ROOM_VIEWERS: "0"`), and Selkies' own view-only sharing links are off. The room still shows the invite
  tile, as there's no setting to hide it. Remove those three settings from both webstations to allow guests.
- Each container has its own `/config` (`storage/romm-webstation*`), so per-container settings (controller mappings,
  emulator preferences) need setting in both for the pooled retro platforms. Saves live in RomM, not in the containers.

### First-time setup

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

### Validation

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

### Troubleshooting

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

## Backups

- `romm`

RomM has no built-in backup. A [full backup](../backups.md#full-backups) covers its database, storage and env files, but not the
saves directory (`ROM_SAVES_DIRECTORY`), which is outside the repository's directory. So take one by hand before any upgrade, and
before changing its storage, IDs or emulator streaming. It covers the database dump, all RomM storage (app data, cache, the raw PostgreSQL cluster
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
sudo cp env/secrets/romm_* "${BACKUP}/"  # Owned by the container's user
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

The backup holds RomM's env and secret files, so it contains secrets: keep it off shared storage, and delete it once it's no longer needed.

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

## Quieter logs

RomM's nginx logs every request. There is no setting for it yet, so this has to be repeated whenever the container is
recreated:

```bash
docker exec -it romm bash
vi /etc/nginx/nginx.conf
```

Replace the line with `access_log` with the following, then `exit` and run `docker restart romm`:

```nginx
map $status $loggable
{
  ~^[2] 0;
  default 1;
}
access_log /dev/stdout romm_log if=$loggable;
```
