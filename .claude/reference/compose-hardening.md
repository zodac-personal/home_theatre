# Compose service hardening baseline

Load this when: adding a new service to any `compose/*.yml`, or modifying an existing service's security-
relevant settings (`cap_add`/`cap_drop`, `user`, networks, `volumes`, resource limits).

This is the **target baseline** — the large majority of services meet it, but it is not a guarantee every
service does today; known exceptions are called out per-bullet below rather than glossed over. Match the
baseline for anything new regardless — a new service that's missing several of these is the fastest way to
add a fresh finding to `.claude/security-register.md`, not just reopen an old one.

CI checks the checklist below on every push (`.github/scripts/check_compose_baseline.py`, see
[`ci-and-linting.md`](ci-and-linting.md)), and that nothing weakens a container's isolation: a writable root filesystem, added
capabilities, `privileged`, the host's namespaces, devices, ports open on every interface, or the Docker socket outside a socket
proxy. A service that genuinely can't meet a check goes in that script's
`EXCEPTIONS` with its reason, matching the comment beside its config.

## The checklist

- **Pin the image** to an exact version (never `latest`), with a comment linking to its release notes:
  `image: vabene1111/recipes:2.7.9  # https://github.com/TandoorRecipes/recipes/releases`. Traefik, Authelia, LLDAP and every Docker
  socket proxy also have a digest (`upgrades.md`).
- **`cap_drop: [ALL]`** on every service. Add back only the specific capabilities actually needed via
  `cap_add` (e.g. the RomM webstations' `CHOWN`/`SETGID`/`SETUID` for their root init's startup chown, in
  `compose/romm.yml`), never drop the blanket `cap_drop`. An image whose root init runs its app as another user (s6-overlay: Emby, the
  webstations) also needs `KILL`: without it a stop never reaches the app, and Docker kills it after the timeout. Linuxserver
  images whose docs list non-root operation need none: run them with `user:` and a `/run` tmpfs (below), as `compose/servarr.yml` does.
- **`security_opt: [no-new-privileges=true]`** on every service.
- **`tmpfs: ["/tmp:size=64m,noexec,nosuid,nodev"]`** — containers get a `/tmp` that's memory-backed and can't
  execute or hold setuid binaries. Add extra tmpfs mounts the same way if a service needs another
  ephemeral/writable path (e.g. Postgres containers also tmpfs `/var/run/postgresql`). Known exception: the
  two RomM webstations (`compose/romm.yml`) mount it with an explicit `exec` (leaving `noexec` out isn't
  enough: Docker's tmpfs default is `noexec`), because their AppImage emulators unpack and run from `/tmp`, and so does
  `reitti`, whose zstd-jni loads a native library it unpacks there;
  they also take `PUID`/`PGID` instead of `user:` (LinuxServer's non-root mode isn't supported for the image).
  Images built on s6-overlay and run with `user:` under `no-new-privileges` need a `/run` they can write, or they
  refuse to start with "/run belongs to uid 0". RomM 5.5.1+ ships one (world-writable, so s6 runs in single-uid
  mode), and only needs the mount because it's `read_only`; for an image that doesn't, mount a `/run` tmpfs owned by that UID (`uid=`/`gid=`,
  `mode=755`, explicit `exec`: s6 runs its init from there). A `/tmp` tmpfs is too small for apps that cache large
  files there: RomM's `ROMM_TMP_PATH` points its download/conversion caches at a volume instead.
  Check the image's own `TMPDIR` too (`docker image inspect`): linuxserver's *arr images set it to `/run/<app>-temp`, and the apps
  copy their whole database there for each backup, which fills a small `/run`, so `TMPDIR` points at `/config/tmp` on disk.
- **Secrets from files**: every password, key, token and client secret goes through the app's `*_FILE` variable wherever it has one,
  and another way only if there is none. The CI script doesn't check this. The rule and the pattern are in
  [`secrets-and-env.md`](secrets-and-env.md).
- **`deploy.resources.limits`** — set `cpus`, `memory`, and `pids` sized to what the service actually needs;
  copy from a comparable existing service rather than guessing generously.
- **`logging: {driver: json-file, options: {max-size, max-file}}`** — no unbounded log growth. `10m`/`3` for
  quiet services, `50m`/`5` for chatty ones like Traefik/Authelia.
- **Explicit non-root `user:`, one ID per app** — see "Container user IDs" below for the convention and the
  ID list. Docker API access never needs root, and never means mounting the socket into the app: see "Docker socket
  access" below. Only use
  `user: "0:0"` when the image genuinely needs root, and say why in a comment. No service does today.
  Don't treat "this existing service runs as root" as proof it's necessary: Tunarr's "root needed for MeiliSearch DB"
  turned out to be two unwritable default paths, each fixed with an env var, Linkwarden's "root needed for
  Playwright" was never true (its Chromium archives fine as `2103`), and `reitti-db`/`reitti-tile-cache` ran
  as root with no reason given at all. Run the image with `user:` and read the failure: a path under `/root` (`HOME`)
  or the image's working directory usually has an env var or flag to move it.
  If a `user:` override causes startup failures, check whether the image expects `PUID`/`PGID` env vars instead
  (`homarr`, with `PUID`/`PGID` set to its own ID: a value of `0` there means root), and check for a `-rootless`
  image variant, which
  usually removes the problem entirely (`lldap`, `uptime-kuma`: no chown step, so a plain `user:` works and the
  `CHOWN`/`SETGID`/`SETUID` caps can go). Images that hard-code their own user (embedded DBs especially) keep
  that ID — `uptime-kuma`'s embedded MariaDB only runs as the image's `node` user (`1000`).
- **Healthcheck** — every service has one: the image's own `HEALTHCHECK` where it has a suitable one, otherwise a
  `CMD`/`CMD-SHELL` check in Compose with `interval`/`retries`/`start_period`/`timeout`. Don't repeat an image's
  check in Compose; override it only when it doesn't fit the service as deployed here (a changed port, no egress,
  a missing tool). Check a new image with `docker image inspect --format '{{json .Config.Healthcheck}}' <image>`,
  and recheck on version bumps for services relying on the image's check, as images can drop or change it. As of
  2026-12-28 these rely on their image's check (the `healthcheck` entries in the CI script's `EXCEPTIONS`):
  `diurnal`, `filebrowser`, `grafana-geoip`, `homebox`, `lancensus`, `linkwarden`, `lldap`,
  `reitti-tile-cache`, `shelfmark`, `uptime-kuma`, `whisper`. `lldap`'s
  matters most: `authelia`'s `service_healthy` dependency waits on it (a service with no healthcheck at all never
  becomes "healthy", so its dependants never start).

## Container user IDs

Owner decision (2026-11-20): every app gets its **own** UID, the **same on every host**, hard-coded in its
compose file (not an env file), with no host account behind it. Never share the host login
user's ID (`1000` on Main/SER) between apps, as they once did: any container escape landed as an account with
sudo/docker access, and every app could read every other app's files.

Rules:

- **One ID per stack**: an app and its own DB/cache share it (they're one trust unit; the app holds the DB
  credentials anyway). Postgres and Valkey accept any UID that owns their data, so they follow their app
  (the Alpine postgres images' own user is `70`, not the Debian images' `999`).
- **Image-fixed IDs win** where the image genuinely requires one — document why above `user:`.
- **Shared data** (media libraries, downloads, documents, ROMs) is all on the NAS, and reached only through the DSM
  group **`media`** — never by sharing a UID. DSM assigns its GID, so it's `MEDIA_GID` in
  `env/shared/media-paths.env`, with the DSM setup and NFS rule beside it in the template. Every container with a NAS
  mount runs with it: `group_add` alongside `user:` (linuxserver images under `user:` included: it's only their
  root-mode init that drops supplementary groups, so the RomM webstations take it as `PGID`), `GIDLIST` for Emby. Over NFS `sec=sys` the NAS checks the numeric IDs Main sends against the share's ACL, so
  the apps' UIDs need no DSM account, and a UID outside `media` gets nothing (checked 2026-12-25, as was root on Main
  mapping to the DSM admin). `media` has Read/Write only on the folders mounted read-write and Read on the read-only
  ones, so `Backups` and the rest of the share stay admin-only. Inside those folders every NAS app can still change
  what the others can: the bind mounts (and `:ro`) remain the boundary between apps. New files created over NFS
  inherit the ACL. An entry in Synology's "Linux mode" (`synoacltool -get` says so, e.g. after a `chmod`) follows its
  mode bits instead: turn it back with File Station's "Apply to this folder, sub-folders and files". Only Main's NFS
  rule is this repo's concern; other clients' rules on the share are managed outside it.
- **Host commands live above the service's `user:` line** (or above the `env/*.env.template` variable they relate
  to, for host-wide setup like the media group) — never in a separate doc. Each block says which host, that it
  runs from the repo root, and when it must be re-run.
- New service: take the next free ID in its range and add it to the list below.
- **No host configuration beyond users/ownership** (owner decision, 2026-11-20): no logrotate, cron or systemd
  units on the hosts for a service's sake, and no custom sidecars to replace them either. Traefik's access logs
  are therefore not rotated; they're cleared by hand (command above Traefik's `user:` line) when they get large.

| Range / ID    | Assigned to                                                                       | Status                                       |
|---------------|-----------------------------------------------------------------------------------|----------------------------------------------|
| `0`           | Only where the image needs root, with a reason (no service today)                 | —                                            |
| `1000`        | `uptime-kuma` (Oracle) — image-fixed, embedded MariaDB requires it                | done                                         |
| **2000–2099** | **Platform**                                                                      |                                              |
| `2000`        | `traefik` + `traefik-provider` (SER), `traefik-oracle` (Oracle)                   | done                                         |
| `2001`        | `authelia`, `authelia-db`, `authelia-cache`                                       | done                                         |
| `2002`        | `lldap`, `lldap-db`                                                               | done                                         |
| `2003`        | `autokuma` (Main), `autokuma-ser` (SER)                                           | done                                         |
| `2004`        | `traefik-kop`                                                                     | done                                         |
| `2005`        | `dozzle` (SER) + `dozzle-agent-ser` (SER), `dozzle-agent` (Main, Oracle)          | done                                         |
| `2006`        | `homarr` (as `PUID`/`PGID`)                                                       | done                                         |
| `2007`        | `apprise`                                                                         | done                                         |
| `2008`        | `lancensus`, `lancensus-db` (was `netalert`, removed)                             | done                                         |
| `2009`        | `speedtest`                                                                       | done                                         |
| `2010`        | `grafana`, `grafana-loki`, `grafana-alloy`, `grafana-geoip` (SER)                 | done                                         |
| `2011`        | Every `*-socket-proxy` (all hosts)                                                | done                                         |
| `2012`        | `beszel`, `beszel-agent-ser` (SER), `beszel-agent` (Main)                         | done                                         |
| `2013`        | `adguard-home`                                                                    | done                                         |
| **2100–2199** | **Household / tools**                                                             |                                              |
| `2100`        | `tandoor`, `tandoor-db`                                                           | done                                         |
| `2101`        | `homebox`, `homebox-db`                                                           | done                                         |
| `2102`        | *(free: was `dailytxt`, removed)*                                                 | -                                            |
| `2103`        | `linkwarden`, `linkwarden-db`                                                     | done                                         |
| `2104`        | `reitti`, `reitti-db`, `reitti-cache`, `reitti-tile-cache`                        | done                                         |
| `2105`        | `diurnal`, `diurnal-db`                                                           | done                                         |
| `2106`        | `filebrowser`                                                                     | done                                         |
| `2107`        | *(free: was `ottrbox`, removed)*                                                  | -                                            |
| `2108`        | `sonarqube`, `sonarqube-db` — app keeps GID `0` (image requirement)               | done                                         |
| `2109`        | `whisper`                                                                         | done                                         |
| `2110`        | *(free: was `flaresolverr`, removed)*                                             | -                                            |
| **2200–2299** | **Media** (plus the DSM group `media` for the NAS, `MEDIA_GID`)                   |                                              |
| `2200`        | `qbittorrent`                                                                     | done                                         |
| `2201`–`2203` | `radarr`, `sonarr`, `lidarr`                                                      | done                                         |
| `2204`        | *(free: was `readarr`, removed)*                                                  | -                                            |
| `2205`        | `bazarr`                                                                          | done                                         |
| `2206`        | *(free: was `sportarr`, removed)*                                                 | -                                            |
| `2207`        | `prowlarr`                                                                        | done                                         |
| `2208`        | `unpackerr`                                                                       | done                                         |
| `2209`        | `recyclarr`                                                                       | done                                         |
| `2210`        | `doplarr`                                                                         | done                                         |
| `2211`        | `emby` (as `UID`/`GID`)                                                           | done                                         |
| `2212`        | `navidrome`                                                                       | done                                         |
| `2213`        | `audiobookshelf`                                                                  | done                                         |
| `2214`        | `tunarr`                                                                          | done                                         |
| `2215`        | `romm`, `romm-db`, `romm-cache`, `romm-webstation`(`-retro`) (as `PUID`/`PGID`)   | done                                         |
| `2216`        | `tracearr`, `tracearr-db`, `tracearr-cache`                                       | done                                         |
| `2217`        | `dispatcharr` (as `PUID`/`PGID`), `dispatcharr-celery`, `-db`, `-cache`           | done                                         |
| `2218`        | `shelfmark`                                                                       | done                                         |
| `2219`        | `bragibooks`                                                                      | done                                         |
| `MEDIA_GID`   | DSM group **`media`** (GID assigned by DSM, in `env/shared/media-paths.env`)      | done                                         |

## Networking

- Give the service its own bridge network in `networks:` at the top of the file, named to match
  (`name: <service>`).
- If the service has a DB or cache tier, put it on a **second, `internal: true`** network
  (`<service>-internal`) with no egress — the app container joins both networks, the DB/cache only joins the
  internal one. This is why a compromised DB container can't reach the internet or unrelated services.
- Only publish a `ports:` mapping if the service must be reached from outside Docker (e.g. by Traefik running
  on a different host, or a LAN client). Bind to a specific host IP (`${REVERSE_PROXY_HOST_IP}:6380:6380`)
  rather than leaving it on `0.0.0.0` unless it genuinely needs to be reachable from every interface — Oracle's
  Dozzle agent is the one exception, relying on the cloud security list and the agent's mutual TLS instead
  (accepted risk 8 in `.claude/security-register.md`).
- Services that don't need to be reached from outside their own network use `expose:` instead of `ports:`.
- **Host networking is for `lancensus` only** (`compose/lancensus.yml`): its ARP scans need SER's LAN interface. Its
  networks are the only ones with fixed subnets (`172.16.82.0/29` and `172.16.82.8/29`, outside Docker's default
  pools), so it can reach them by address. It listens on the `lancensus` bridge's gateway, which Traefik joins, so the
  UI isn't on SER's LAN address, and its database has a fixed address on `lancensus-internal`, so it needs no published port.
  Traefik routes to it with a `loadbalancer.server.url` label, as the Docker provider has no container address for a
  host-network container (checked on Traefik v3.8.2). Any container on SER can still reach the UI (as any host port),
  and so can a LAN device that routes `172.16.82.0/29` through SER (Linux accepts packets for any of the host's
  addresses on any interface; seen from another bridge by the LANCensus session, 2026-12-27), so this only suits an app
  with a login of its own. Copy the pattern if another app ever needs the host's network.

## Docker socket access

No app mounts the Docker socket. Anything that needs the Docker API gets its **own** `<service>-socket-proxy` in its own
compose file: `linuxserver/socket-proxy` (HAProxy in front of the socket,
https://github.com/linuxserver/docker-socket-proxy), on an `internal: true` network shared only with that service,
reached at `tcp://<service>-socket-proxy:2375`. The app depends on it being healthy. Copy an existing one
(`compose/traefik-kop.yml` is the simplest).

Why: socket access is root on the host, whatever the container's UID or caps, because whoever holds it can start a
privileged container with `/` mounted. The proxy refuses everything that isn't GET (`POST` stays `0`), plus every API
section that isn't switched on, so a compromised consumer can read but not create, exec or delete.

- **Switch on only what the consumer is seen to call.** Start it with the proxy's defaults (`EVENTS`, `PING`,
  `VERSION`), watch the proxy's log for `403`s and add flags one at a time. `CONTAINERS=1` alone does **not** cover
  logs: those need `ALLOW_LOGS=1` (likewise `ALLOW_TOP`, `EXEC`, ...: read the image's `/templates/haproxy.cfg`).
- **Container actions** (`ALLOW_START`, `ALLOW_STOP`, `ALLOW_RESTARTS`) work with `POST=0`. Only the Dozzle agents have
  them.
- The proxy runs as `2011` with the host's docker GID in `group_add` (`${DOCKER_GID}`, set per host in `env/base.env`),
  `read_only`, no caps, a `/run` tmpfs owned by `2011` for its rendered config, and the socket mounted `:ro` (which
  doesn't limit the API; the rules do). No host setup beyond `DOCKER_GID`. If a Docker reinstall changes the host's
  group, the proxies fail to start (permission denied on the socket): update `DOCKER_GID` and recreate them.
- Not proxy problems (seen 2026-12-21): Dozzle's "container sizes are off for this host" comes from the storage driver:
  Dozzle sizes containers only on `overlayfs` (containerd image store) or `overlay2` with native diff on, and not on
  `overlay2` with "Native Overlay Diff: false" or any other driver (`layerSizesCheap` in its source; no setting).
  Its hidden environment values are Dozzle's own rule too (values only with `DOZZLE_ENABLE_SHELL` and the shell role,
  never enabled here).
- **Exception: Beszel's agents use CetusGuard** (`hectorm/cetusguard`, owner, 2026-12-30; `compose/beszel.yml` and
  `compose/beszel-agent.yml`). They only need the container list and stats, and linuxserver's proxy can't allow those without
  `inspect` (it declined finer filtering and
  [recommends CetusGuard](https://github.com/linuxserver/docker-socket-proxy/issues/12) for it). Each allowed request is a rule in
  `CETUSGUARD_RULES`. Its image has only the binary, so its healthcheck runs `/cetusguard -version`, which only shows that
  the process is alive. No tool is mounted or built into the image for a better one (owner, 2026-12-30). The other consumers
  need `inspect` or haven't been checked, so they stay on linuxserver's.
- Still exposed: `CONTAINERS=1` lets the consumer `inspect` every container on the host, environment variables included,
  so secrets passed as `environment:` are readable by it. Another reason to prefer `file:` secrets.

| Consumer (host)                                         | Flags                                                                                      | Client setting                               |
|---------------------------------------------------------|--------------------------------------------------------------------------------------------|----------------------------------------------|
| `traefik` (SER)                                         | `CONTAINERS`                                                                               | `providers.docker.endpoint` in `traefik.yml` |
| `traefik-kop` (Main)                                    | `CONTAINERS`                                                                               | `DOCKER_ADDR`                                |
| `autokuma` (Main), `autokuma-ser` (SER)                 | `CONTAINERS`, `INFO`                                                                       | `DOCKER_HOST`                                |
| `grafana-alloy` (SER)                                   | `CONTAINERS`, `NETWORKS`, `ALLOW_LOGS`                                                     | `host` in `config.alloy` (both components)   |
| `beszel-agent-ser` (SER), `beszel-agent` (Main)         | CetusGuard rules: container list, container stats                                          | `DOCKER_HOST`                                |
| `dozzle-agent-ser` (SER), `dozzle-agent` (Main, Oracle) | `CONTAINERS`, `INFO`, `NETWORKS`, `VOLUMES`, `ALLOW_LOGS`, `ALLOW_START`/`STOP`/`RESTARTS` | `DOCKER_HOST`                                |

The Dozzle agents behind a proxy are **not supported by Dozzle** (its docs: an agent "CANNOT" sit behind a socket
proxy), but the agent builds its Docker client from the environment and works (tested on v11.6.2, 2026-12-20): logs,
per-container CPU/memory, network and volume details, start/stop/restart. Refused, by design: remove, update, rollback
and the disk "Clean up" prunes (they need create/delete). Lost: the host load/disk figures, which Dozzle only reads over
a local socket; volume sizes and the host's Reclaimable figure, which need `GET /system/df` (`SYSTEM`, kept refused by
the owner, 2026-12-21); container sizes on SER, whose `zfs` driver Dozzle won't size (the owner decided against moving
SER to `overlay2`); and image update checks, which read images: the hub has `DOZZLE_IMAGE_CHECK_MODE: "off"` so they
don't fill the proxy logs with 403s. Recheck logs, stats and a restart after every Dozzle upgrade.

## Storage

- Persistent data goes under `../storage/<service>/...` as a **bind mount**, not a named volume, unless the
  image specifically requires a volume. This keeps all state visible and directly backup-able from the host
  filesystem (see `doc/backups.md`) rather than hidden inside Docker's volume store.
- Mount read-only config (`:ro`) wherever the container doesn't need to write to it.

## Read-only root filesystem

`read_only: true` is used on LLDAP, Traefik (SER and Oracle), traefik-kop, Dozzle (hub + agents), Beszel (hub + agents), every socket proxy, Speedtest
Watcher, AdGuard Home, Apprise, Whisper, `traefik-provider`, the whole Reitti stack, the whole Tracearr stack (`tracearr` only writes
its backup and poster-cache volumes), Navidrome, AudioBookShelf, Homebox, Uptime Kuma, FileBrowser, Unpackerr, Doplarr, Shelfmark, Bragibooks, the whole Authelia stack, the whole LANCensus stack (`lancensus` writes no files
at all), the whole Linkwarden stack (`linkwarden` only writes its data volume and `/tmp`), AutoKuma (Main
and SER), Recyclarr, SonarQube, Tunarr, RomM, Emby, `dispatcharr-celery`, Bazarr, Lidarr, Prowlarr, qBittorrent, Radarr, Sonarr, and every
`*-db`/`*-cache` service (PostgreSQL and Valkey only write
their data volume, the socket tmpfs and `/tmp`). A PostgreSQL service needs a tmpfs on `/var/run/postgresql` for its
socket and lock file, with `uid=`/`gid=` set to its `user:` (as `romm-db`). A `read_only` service takes its secrets as `file:` sources only (`secrets-and-env.md`).

It works well for any stateless service: if you're adding one, set it there rather than waiting for a follow-up pass.
Test it first: run the image with `--read-only` and the service's tmpfs mounts in the sandbox, exercise its real
workload (for a database: a fresh init, a write, a restart), and check `docker diff` shows nothing outside its mounts.
Not every image can take it, and those keep a comment with the reason beside their config: `dispatcharr`, `homarr`, `tandoor` and the two RomM webstations
(all tested 2026-12-31). A single file the entrypoint rewrites can be mounted on its own instead:
`reitti-tile-cache` renders `/etc/nginx/nginx.conf` at every start, so that file is a host bind mount owned by its UID. That needs a host
step, which the owner no longer wants for this (2026-12-31), so Homarr and Tandoor stay writable. A
failed startup may not name the path: Authelia only logged "Errors occurred performing startup checks" when it couldn't
write `/app/.healthcheck.env` (fixed with its documented `server.disable_healthcheck` and a compose healthcheck), so
run the image writable once and read `docker diff`. A container that starts isn't proof either: the webstations
do, but without their desktop lockdown, so read the log for "Read-only file system" too.

**linuxserver images** (Bazarr, Lidarr, Prowlarr, qBittorrent, Radarr, Sonarr) support
[read-only](https://docs.linuxserver.io/misc/read-only/) and [non-root](https://docs.linuxserver.io/misc/non-root/) each on their own, not
together: every start logs "This combination of settings is not supported and may result in unwanted behaviour". The owner chose both
anyway (2026-12-31), as read-only alone runs the app as linuxserver's own ID, 911. Ignore that message in log reviews, retest on image
bumps, and drop `read_only` before reporting a problem to linuxserver.
