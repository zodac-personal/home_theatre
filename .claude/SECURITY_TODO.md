# Security Review TODO

Open findings from a review of the Traefik and Authelia configuration, and of Docker/self-hosting practice across the
compose stacks. The review was dated 2026-09-17, against commit `cacb514`; items touched since carry their own dates,
and untouched items' line references may have drifted. Items 15-25 come from a second review, of the whole repo
(2026-12-19, against commit `1239e5a`).

**Remove an item once it's finished**, rather than ticking it off: git history keeps the record. A lesson worth keeping
belongs in the relevant `.claude/reference/` doc or a comment beside the config. Numbers are kept stable (other docs
and notes refer to them), so gaps in the numbering are closed items. A risk the owner accepts moves to
[Accepted risks](#accepted-risks), so a later review doesn't raise it again.

Baseline is good and is *not* repeated below: every image is pinned, essentially every service has `cap_drop: ALL`,
`no-new-privileges`, pids/memory/cpu limits, log rotation and a tmpfs `/tmp`; DB and cache tiers sit on
`internal: true` networks; TLS is 1.3-only with Cloudflare Authenticated Origin Pulls. What follows are the gaps in
that baseline.

----

## Critical

### 4. Containers with direct Docker API access

- [ ] Put **every** remaining Docker API consumer behind a socket proxy — owner decision (2026-11-20): address all
  socket access together rather than per service. Prefer `linuxserver/socket-proxy` (maintained fork of
  `tecnativa/docker-socket-proxy`, same env-var model, supports `read_only`). Current direct consumers:
  - `traefik` (SER) — Docker provider; needs only `CONTAINERS=1` (+ the default `EVENTS`/`VERSION`/`PING`). Already
    non-root (`2000:2000`, socket via `group_add`), but root-equivalent through the socket until the proxy is in place.
  - `traefik-kop` (Main) — same read-only needs as Traefik.
  - `autokuma` (Main) and `autokuma-ser` (SER) — read container labels only; same read-only needs.
  - `dozzle-agent-ser` (SER), `dozzle-agent` (Main and Oracle) — the Dozzle hub itself has no socket.
    Logs need `CONTAINERS=1`; container actions additionally need `POST`/`ALLOW_START`/`ALLOW_STOP`/
    `ALLOW_RESTARTS` while `DOZZLE_ENABLE_ACTIONS` is on — give each agent its own proxy instance so the others stay
    read-only.
  - `grafana-alloy` (SER) — reads Authelia's container logs through the Docker API; needs `CONTAINERS=1` (log
    reads are under `/containers`). Already non-root (`2010:2010`, socket via `group_add`).

Each consumer above mounts `${DOCKER_SOCKET}` read-write (a `:ro` bind mount does not restrict the API). Whatever
the container's UID, `cap_drop: ALL` and `no-new-privileges` buy very little next to socket access — anyone
controlling the container can start a privileged container with `/` mounted, i.e. host root.

----

## High

### 8. Oracle's Dozzle agent is published on every interface

- [ ] `dozzle-agent` (Oracle, 2026-12-03) publishes `7007` on `0.0.0.0` so the hub on SER can reach it. It relies on the
  Oracle security list allowing 7007 from the home IP only, plus the agent's shared custom certificate (README
  "Dozzle"); if the home IP stops being static (`.claude/ipv6.md`), that allowlist needs revisiting.

### 9. Full unauthenticated API bypass on the *arr apps

- [ ] Narrow the bypasses to the specific paths external callers actually use, or drop them entirely.
- [ ] **Planned, not now (owner, 2026-12-18):** replace the `/api` bypass on Lidarr, Readarr, Prowlarr and Sportarr with
  basic auth through forward-auth, as for qBittorrent: nzb360 logs in to Authelia as the `nzb360` LDAP account (added to
  each app's group), and the app still checks the API key behind it. First check that nzb360's settings for these apps
  offer custom headers alongside the API key; if not, this approach is out. Use a custom `Authorization: Basic` header,
  as for qBittorrent, not username/password fields: from those fields nzb360 waits for a 401 challenge, which logs a
  failed `<anonymous>` request for every API call (README "qBittorrent"). Readarr may be retired first.
- **Bazarr is excluded (owner, 2026-12-18):** its bypass stays until it moves to app-native OIDC, which is on hold
  until a stable v1.6.4+ has the scope fix. Then it leaves this item like Radarr and Sonarr did.

`docker/authelia/config/configuration.yml` bypasses `^/api.*$` for GET/POST/PUT/DELETE on lidarr, readarr, bazarr,
prowlarr and sportarr. That is the entire management API — add/remove series, edit download clients, read config —
reduced to "whoever holds the API key". Doplarr, Bazarr, Prowlarr and Recyclarr all reach these over Docker
networks, so the bypass is only needed for genuinely external callers. (radarr and sonarr have no Authelia rules:
they use app-native OIDC behind `no-forward-auth@file`, with the API gated by the app's API key.)

One such caller is the nzb360 Android app, which uses the Bazarr, Lidarr, Prowlarr and Readarr APIs through the public
hostnames (owner, 2026-12-18). Sportarr isn't in nzb360, so its bypass may have no external caller at all: check its
access log before keeping it.

Note also that `^/api.*$` is unanchored after `api` and so matches `/apifoo`.

### 15. Dash runs privileged, as root, with the host's `/` mounted (2026-12-19)

- [ ] `dash` (Main) and `dash-ser` (SER) had `privileged: true` only so `dmidecode` could read the RAM's brand, type and
  speed from `/sys/firmware/dmi` (Docker masks it otherwise). Privileged overrides `cap_drop` and exposes every host
  device, so a break-in to an internet-reachable container (Authelia-gated, with `/main/info` and `/ser/info`
  bypassed, plus LAN ports `4012`/`5008` with no login) became host root.
- **In progress: done on Main (2026-12-20, `/info` identical apart from the RAM layout); SER not yet deployed.**
  `privileged` is removed. The RAM labels come from dashdot's `DASHDOT_OVERRIDE_RAM_*`
  ([docs](https://getdashdot.com/docs/configuration/ram)) and the interface from `DASHDOT_USE_NETWORK_INTERFACE`, as
  without `CAP_SYS_ADMIN` dashdot can't `nsenter` the host's network namespace to find it. Usage graph and total size
  come from `/proc/meminfo` and are unaffected. SER needs `env/dash-ser.env` before its next `docker compose`. Remove
  this item once SER runs it. `systempaths=unconfined` was rejected: with
  root it makes `/proc/sysrq-trigger` and `/proc/sys` writable.

### 16. The Traefik Valkey provider is a routing control plane (2026-12-19)

- [ ] Whoever can write to `traefik-provider` (SER, `${REVERSE_PROXY_HOST_IP}:6379`) can add a router for any public
  hostname, `auth.<domain>` included, and take it over or strip its auth. Today:
  - Its password is in `VALKEY_EXTRA_FLAGS` (`--requirepass`), so it shows in `docker inspect` and on Valkey's command
    line. `authelia-cache` already avoids this with a tmpfs config file (`.claude/reference/secrets-and-env.md`).
  - It crosses the LAN in plaintext, any LAN device can reach the port, and nothing limits password guessing.
  - The password holder can run every command, including `CONFIG SET` + `SAVE` (write files) and `MODULE LOAD`.
- Fix:
  - Move the password to the tmpfs config pattern.
  - Restrict the `default` user with an ACL, keeping the one shared password (Traefik and traefik-kop then need no
    username support). Commands each client sends, captured with `MONITOR` against Traefik v3.8.2 and traefik-kop
    0.22.0 (2026-12-19):
    - Traefik: `HELLO`, `CLIENT SETINFO`, `EXISTS`, `SCAN`, `MGET`, and `PSUBSCRIBE __keyspace*:traefik*`.
    - traefik-kop: `HELLO`, `CLIENT SETINFO`, `PING`, `EXISTS`, `KEYS`, `GET`, `SET`, `SADD`, `SDIFF`, `SMEMBERS`,
      `RENAME`, `UNLINK`, and `PEXPIRE` only when `REDIS_TTL` is set (from its source).
    - Keys: kop also writes `traefik_http_routers@<host>`, `traefik_kop_last_update@<host>` and so on, outside
      `traefik/`, so the key pattern is `~traefik*`. A `PSUBSCRIBE` pattern must match the ACL's channel pattern
      exactly: `&__keyspace*:traefik*`.
    - Re-run the full scenario (container start/stop, Traefik and kop restarts) with the ACL and check `ACL LOG` is
      empty before deploying.
  - Allow only Main's IP to `6379` with the `DOCKER-USER` rule from item 12.
- The ACL stops file writes and module loads, but not route hijacking: that needs the network restriction, and
  ultimately TLS or a separate address.

----

## Medium / best practice

- [ ] **Per-app container UIDs (owner decision 2026-11-20).** Most services share `PUID_NON_ROOT` — the host login
  user on Main/SER — so an escape lands as a sudo/docker-capable account and every app can read every other app's
  data. Migrate each service to its own ID per "Container user IDs" in `.claude/reference/compose-hardening.md`
  (convention + allocation table). Per service: stop it, re-own its `storage/` dirs, set the hard-coded `user:`,
  drop now-unneeded `PUID`/`PGID` env and `CHOWN`/`SETGID`/`SETUID` caps, start, verify — with the exact host
  commands written above its `user:` line. Remaining phases, lowest risk first:
  - [ ] Phase 1 — platform services already non-root: `authelia` stack, `lldap` stack, `traefik-provider`,
    `autokuma`/`autokuma-ser`, `traefik-kop`, `dozzle`, `apprise`; plus host-setup comments for
    `uptime-kuma` (already on its image-fixed ID).
  - [ ] Phase 2 — household/tools already non-root: `homebox`, `diurnal` stack, `sonarqube` stack, `whisper`,
    `flaresolverr`.
  - [ ] Phase 3 — media group: create GID `3000` on Main and make the shared media/download/document dirs
    group-writable + setgid (host commands above a new `env/base.env.template` variable for it); then the media apps
    already non-root: `navidrome`, `audiobookshelf`, `unpackerr`, `recyclarr`,
    `doplarr`, `filebrowser`, `ottrbox`. (`romm` is on `2215` without the media group: it only reads the ROM
    library and writes its own saves dir; revisit if anything else ever writes there. The `tracearr` stack took `2216` on
    2026-12-18, also without the media group: it only talks to Emby's API. `jellystat` runs alongside it on the shared
    ID until it's removed, so it isn't worth migrating.)
    (`unpackerr` creates extracted dirs/files as 755/644 by default, so it also needs group-writable modes,
    `UN_DIR_MODE`/`UN_FILE_MODE` (confirm names in its docs), for the *arrs to move/delete what it extracts.)
  - [ ] Phase 4 — images that start as root or take `PUID`/`PGID` env; each needs the same research done for
    `lldap`/`uptime-kuma` (rootless variant? honours `user:`?), and some may legitimately stay root with a
    documented reason: linuxserver images (`qbittorrent`, `radarr`, `sonarr`, `lidarr`, `readarr`, `bazarr`,
    `prowlarr`), `sportarr`, `emby` (root with only its own login), `tunarr`, `linkwarden`, `reitti` stack, `homarr`.
  - [ ] Phase 5 — remove `PUID_NON_ROOT`/`PGID_NON_ROOT` from `env/base.env.template` and the docs once nothing uses them.

- [ ] **Apprise configurations can be read without a login on the LAN.** Deferred by the owner (2026-12-17). Apprise has no
  authentication of its own, and `GET /cfg` lists every configuration key (as `APPRISE_ADMIN` is `y`), then `GET /cfg/<key>`,
  `GET /json/urls/<key>` and `POST /get/<key>` return the notification URLs, Discord webhook tokens included. Over
  `apprise.<domain>` Authelia already limits these to `apprise_admins` (checked with `authelia access-control check-policy`),
  but the port published on the SER host (`5007`) skips Authelia. Close it by removing that port from `compose/apprise.yml`
  (Traefik uses the Docker network, and Speedtest Watcher and Uptime Kuma the public URL), after checking that nothing on the
  LAN uses it.
- [ ] **Apprise configuration keys are guessable.** Deferred by the owner (2026-12-17). `POST /notify/<key>` bypasses Authelia,
  so the key is the only thing stopping a stranger from sending notifications to Discord. Rename the key of each integration
  to `<name>-<random characters>`: `speedtest` (in Speedtest Watcher's UI, and README "Speedtest Watcher"), and check the one
  in `UPTIME_KUMA_APPRISE_URL`. Both use the public URL, so the bypass itself has to stay.
- [ ] **LDAP bind uses the admin account.** `configuration.yml` binds as `cn=admin,ou=people,...` with
  `LLDAP_ADMIN_PASSWORD` — full write access to the directory for something that only needs read. LLDAP supports a
  dedicated read-only service account. Catch (2026-12-18): Authelia's password reset
  (`identity_validation.reset_password`) writes the new password through this bind, so a strictly read-only account
  breaks it. Put the service account in `lldap_password_manager` instead (it can reset non-admin passwords, nothing
  more), or turn password reset off.
- [ ] **`jwks_uri` on every OIDC client points at Authelia's own JWKS.** In a client block that field declares the
  *client's* key set (for `private_key_jwt` or signed request objects), not the provider's. Pointing it at
  `https://auth.<domain>/jwks.json` on every client is copy-paste — harmless in practice, but it makes the
  config read as if something is configured that is not.
- [ ] **PKCE mostly unset**, and it is explicitly disabled for Tandoor. All of these are confidential clients so it
  is defence-in-depth, but Homarr already has `require_pkce: 'true'`; extend it to the clients whose software
  supports it.
- [ ] **`read_only: true` is missing from most services.** The stateless services (traefik-kop, authelia, apprise,
  whisper, flaresolverr) are the easy wins. `romm-db` and `romm-cache` show the pattern for the other
  `*-db`/`*-cache` services (see "Read-only root filesystem" in `.claude/reference/compose-hardening.md`). Authelia,
  `authelia-db` and `authelia-cache` use `environment:` Compose secrets, which Compose refuses on a `read_only`
  service, so their secrets move to `file:` sources first (`.claude/reference/secrets-and-env.md`).
- [ ] **Pre-release tags on internet-facing apps**: radarr `7.1.0-nightly`, sonarr `5.0.0-develop` (OIDC only exists
  in Sonarr v5, no stable v5 yet), prowlarr `2.6.4-nightly`, readarr `0.4.19-nightly`, lidarr `3.1.5-nightly`,
  sportarr `4.1.7.810-dev`. Pinned, so reproducible — but these are unreviewed builds sitting behind the API bypass
  in item 9. (Readarr is retired upstream, and a candidate for removal.)
- [ ] **12. Forward-auth-only apps have no login on the LAN (2026-12-18; Medium, owner).** LAN-only: the router
  forwards none of these ports, so they aren't reachable from the internet. Lidarr, Readarr and Prowlarr have
  `AuthenticationMethod` `External`, Sportarr has authentication disabled (`disabledforlocaladdresses`), and Bazarr has
  `auth.type: null` (checked in their `storage/` configs). Each publishes its port on `${MAIN_HOST_IP}` so Traefik on SER
  can reach it through traefik-kop, so any LAN device (Wi-Fi guests, IoT, VPN clients), any container on Main or SER, or
  a malicious web page in a LAN browser (DNS rebinding) gets full control with no login. Fix: allow only SER's IP to
  these ports with a `DOCKER-USER` iptables/nftables rule on Main (Docker's documented way to filter published ports;
  `ufw` rules don't apply to them). Ports: Lidarr `4002`, Readarr `4004`, Bazarr `4009`, Prowlarr `4016`, Sportarr
  `4018`; also worth including Navidrome `4003`, Dispatcharr `9191` and qBittorrent `9000` (item 13). Unpublishing
  isn't an option while Traefik is on another host, and item 9 doesn't close this, as it covers only the public
  hostnames. The deferred Apprise LAN item above is the same gap on SER: worth fixing together.
- [ ] **13. Anything on SER can sign in as any user of three apps on Main (2026-12-18).** Navidrome
  (`ND_EXTAUTH_TRUSTEDSOURCES`) and Dispatcharr (`DISPATCHARR_TRUSTED_PROXIES`) accept a `Remote-User` header from
  `${REVERSE_PROXY_HOST_IP}`, and qBittorrent skips its own login for that IP (README "qBittorrent" already notes this
  one). Every container on SER reaches Main with SER's IP, not only Traefik, so one compromised internet-facing app there
  (Homarr, Apprise, ...) can send `Remote-User: <admin>` straight to `<main-ip>:4003` and be that user. The item 12
  firewall doesn't help, as the traffic does come from SER. A real fix gives Traefik a source IP of its own (a
  dedicated address on SER with an SNAT rule for Traefik's network, or macvlan) and trusts only that; otherwise move
  this to Accepted risks.
- [ ] **14. Basic auth is accepted on every forward-auth host (2026-12-18).** Authelia's default `forward-auth` endpoint
  takes `Authorization: Basic` for any LDAP user, so a leaked password works without a browser against the Traefik
  dashboard, Dispatcharr and every other gated host, not just qBittorrent. Authelia's documented fix
  (`server.endpoints.authz`): add a second endpoint (e.g. `forward-auth-basic`, `HeaderAuthorization` +
  `CookieSession`), give it its own Traefik middleware and chain, use that only on the `qbittorrent` and
  `torrent-router` routers (and the *arrs, if item 9's basic-auth plan goes ahead), and restrict the default
  `forward-auth` endpoint to `CookieSession`.
- [ ] **17. Admin panels behind forward-auth accept a password alone (2026-12-19).** Radarr, Sonarr and the OIDC
  `servarr` policy need a second factor, but these forward-auth hosts are `one_factor`: `traefik`, `qbittorrent`, `dash`,
  `apprise` (admins), the Lidarr, Readarr, Bazarr, Prowlarr and Sportarr UIs, `dispatcharr`, `music` (Navidrome admins)
  and `stat` (Jellystat). qBittorrent's "run external program on completion" is code execution in its container, and
  Prowlarr holds the indexer credentials. Move them to `two_factor`. `torrent` stays `one_factor`, as nzb360's basic auth
  can't do a second factor (see item 14).
- [ ] **18. Authelia has no `password_policy` (2026-12-19).** Password reset is on, so users can choose weak passwords.
  Add `password_policy.zxcvbn` with `min_score: 3`. Passwords changed in LLDAP's own UI skip it.
- [ ] **19. Emby can write to the whole media library (2026-12-19).** `compose/emby.yml` mounts every media directory
  read-write, and Emby is public with only its own login (no Authelia). A compromise could wipe or encrypt every
  library. Mount them `:ro` unless Emby is used to delete media or to save artwork/NFO files into media folders (the
  trash mount suggests deletion is used: owner's call, per library).
- [ ] **20. Traefik's `access.log` never rotates and keeps secrets (2026-12-19).** A full disk on SER takes down
  `authelia-db` and every login with it. The log also keeps full query strings, API keys and tokens included: only what
  goes to Loki is masked (`docker/grafana/config/config.alloy`). A fix within the "no host configuration" rule
  (`.claude/reference/compose-hardening.md`): log access to stdout, let the `json-file` driver rotate it, and have Alloy
  read it with `loki.source.docker`, as it already does for Authelia.
- [ ] **21. Check that Uptime Kuma has two-factor login on (2026-12-19).** `monitor.<domain>` on Oracle is public with
  only Uptime Kuma's own login, by design (no dependency on SER), and it holds the notification credentials and
  AutoKuma's login. Not checkable from the repo.

----

## Robustness and performance

Not security findings, but from the same review (2026-12-19, commit `1239e5a`).

- [ ] **22. CI doesn't check the compose files.** The only workflow lints `README.md`. Add a job that copies each
  `env/**/*.template` to its real name and runs `docker compose config -q` on the three root compose files, plus a
  script that checks every service against the baseline in `.claude/reference/compose-hardening.md` (pinned tag,
  `cap_drop: ALL`, `no-new-privileges`, limits, logging), allowing its documented exceptions. Optionally a scheduled
  Trivy scan and/or Renovate (runs on GitHub, nothing on the hosts) for CVEs and new versions across the ~70 hand-bumped
  images.
- [ ] **23. Backups: check the encryption key and secrets are covered.** Without Authelia's storage encryption key
  every user has to set up TOTP and WebAuthn again; `env/secrets/` and the gitignored `env/**/*.env` hold the rest. No
  restore has been tested. Fold into the README TODO about bringing the host backup script into this repo.
- [ ] **24. Smaller items.**
  - traefik-kop's healthcheck (`/traefik-kop -V`) only proves the binary runs, not that it's syncing.
  - The docker GIDs are hard-coded per host in `group_add` (`989` on SER, `994` on Main); item 4's socket proxy makes
    this moot.
  - Cloudflare's IP ranges are copied in both `traefik.yml` and `traefik-oracle.yml` and can drift apart.
  - GitHub Actions are pinned by tag, not commit SHA.
- [ ] **25. Emby transcodes on the CPU.** Main's AMD GPU is already passed (`/dev/dri`) to Tunarr and RomM for VA-API,
  but not to Emby (capped at 8 CPUs). With Emby Premiere, passing `/dev/dri` is the biggest performance win available.
  Also confirm where Emby's transcode temp lives (the compose comment says "I think"): the SSD is safe, and a tmpfs
  would count against its 4 GB memory limit.

----

## Accepted risks

Decided by the owner; revisit only if the stated condition changes.

- **1. Oracle Traefik's dashboard is published without auth (2026-11-19).** `api.insecure: true` with `5555:8080`
  published. Traefik's API is read-only (GET endpoints only; `api.debug` is off), so the exposure is information
  disclosure (routing config, container IPs, version) and a direct-to-origin port, not control. Revisit if anything
  sensitive is routed via Oracle.
- **2. LLDAP's admin UI has a public login (2026-12-17).** The `lldap` router uses `no-forward-auth@file` (rate limit
  and security headers, no Authelia), because Authelia needs LLDAP to log anyone in. The alternative is deleting the
  router and using the LAN address `${REVERSE_PROXY_HOST_IP}:17170`. Its login is limited only by the shared
  `rate-limit` (100 requests a second per IP); a stricter limit on its login and reset endpoints was offered and declined
  (2026-12-18).
- **11. LLDAP's DB password stays an environment variable (2026-12-19).** It's inside `LLDAP_DATABASE_URL` and in
  `lldap-db`'s `POSTGRES_PASSWORD`, so `docker inspect` shows it. The rest of the identity stack's secrets arrive as files
  (`.claude/reference/secrets-and-env.md`), but this one can't without a cost. LLDAP only takes the database as one
  URL, and moving it into a file would mean either dropping `read_only` on `lldap` (Compose refuses `environment:`
  secrets there) or a startup wrapper plus a sudo `chown 999` of the password file on the host. Low value, as only LLDAP
  reaches `lldap-internal`, and anyone able to read LLDAP's environment already controls LLDAP and its database. Other
  stacks' DB passwords are the same, and move to files as they're touched. Revisit if the database is ever reachable
  from anything else.
- **7. Dozzle's container actions stay on (2026-12-18).** They're a requirement. The `dozzle` OIDC
  `authorization_policy` denies everyone outside `dozzle_admins`, and only that group gets the `all` role. Dozzle
  also needs a second factor (2026-12-19).
