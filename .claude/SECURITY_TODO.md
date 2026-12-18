# Security Review TODO

Open findings from a review of the Traefik and Authelia configuration, and of Docker/self-hosting practice across the
compose stacks. The review was dated 2026-09-17, against commit `cacb514`; items touched since carry their own dates,
and untouched items' line references may have drifted.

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

### 3. Everything is single-factor

- [ ] Enable WebAuthn (`WEBAUTHN_DISABLE`) and move the administrative hostnames to `two_factor`: `traefik.` in
  `access_control`, plus the `grafana` (`access.`), `ottrbox` (`ftp.`), `filebrowser` (`file.`) and `dozzle` (`log.`)
  OIDC `authorization_policies`. Those four use app-native OIDC behind `no-forward-auth@file`, so their factor is set
  there, not in `access_control`

`compose/authelia.yml` sets `TOTP_DISABLE: "true"` and `WEBAUTHN_DISABLE: "true"`, and every rule in
`access_control` is `one_factor`. One leaked LDAP password gives an attacker the Traefik dashboard, Dozzle (with
container actions on every host), FileBrowser and the *arr stack. `regulation` (3 tries / 120s, 5-minute ban) slows
guessing but does nothing against credential reuse or phishing.

This is the single highest-value change in the list.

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
  take a username and password alongside the API key; if not, this approach is out. Readarr may be retired first.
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

### 11. Secrets are passed as environment variables

- [ ] Switch Authelia to the `AUTHELIA_*_FILE` variants, fed by `secrets:` or a read-only mount.

`SESSION_SECRET`, `STORAGE_ENCRYPTION_KEY`, `OIDC_HMAC_SECRET`, `BACKEND_PASSWORD`, `ADMIN_PASSWORD`,
`SMTP_APP_PASSWORD` and `REDIS_PASSWORD` all arrive via `environment:` (`compose/authelia.yml`), so they are readable
from `docker inspect`, `/proc/<pid>/environ` and any crash dump.

The Traefik redis-password indirection in `compose/traefik.yml` is the same idea; it just has not reached Authelia.
Worth doing alongside the `.env` split (`.claude/reference/secrets-and-env.md`), as both change how secrets reach
containers.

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
    group-writable + setgid (host commands above a new `.env.template` variable for it); then the media apps
    already non-root: `navidrome`, `audiobookshelf`, `jellystat` stack, `unpackerr`, `recyclarr`,
    `doplarr`, `filebrowser`, `ottrbox`. (`romm` is on `2215` without the media group: it only reads the ROM
    library and writes its own saves dir; revisit if anything else ever writes there.)
    (`unpackerr` creates extracted dirs/files as 755/644 by default, so it also needs group-writable modes,
    `UN_DIR_MODE`/`UN_FILE_MODE` (confirm names in its docs), for the *arrs to move/delete what it extracts.)
  - [ ] Phase 4 — images that start as root or take `PUID`/`PGID` env; each needs the same research done for
    `lldap`/`uptime-kuma` (rootless variant? honours `user:`?), and some may legitimately stay root with a
    documented reason: linuxserver images (`qbittorrent`, `radarr`, `sonarr`, `lidarr`, `readarr`, `bazarr`,
    `prowlarr`), `sportarr`, `emby` (root with only its own login), `tunarr`, `linkwarden`, `reitti` stack, `homarr`.
  - [ ] Phase 5 — remove `PUID_NON_ROOT`/`PGID_NON_ROOT` from `.env.template` and the docs once nothing uses them.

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
  in `UPTIME_KUMA_APPRISE_URL`. Both use the public URL, so the bypass itself has to stay. (Apprise's `^/status` bypass
  is also unanchored at the end, so it matches any path starting with `/status`.)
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
  `*-db`/`*-cache` services (see "Read-only root filesystem" in `.claude/reference/compose-hardening.md`).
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
- [ ] **15. LLDAP's LDAP port is published on the LAN (2026-12-18).** `compose/lldap.yml` publishes `3890` (plaintext
  LDAP) on `${REVERSE_PROXY_HOST_IP}`. LLDAP has no lockout and Authelia's `regulation` doesn't apply, so anyone on the
  LAN can guess passwords against it without limit. Authelia uses the `lldap` Docker network, and the owner confirmed
  (2026-12-18) that nothing outside the repo binds to it, so remove that port mapping (`17170` is item 2's LAN fallback,
  so keep that one).
- [ ] **16. Authelia `resources` regexes match the query string too (2026-12-18).** Authelia matches each rule against
  the path *and* query, so Jellystat's `'^/.*\.png$'` bypass (and its `.css`, `.jpg`, `.svg` siblings) matches
  `/api/getUsers?x=.png`, removing Authelia from any Jellystat API call (its own JWT login still applies). Use
  `'^/[^?]*\.png$'` and so on. While there: Apprise's `'^/status'`, Bazarr's `'^/system/ping'` and Dash's
  `'^/(main|ser)/info'` aren't anchored at the end, so they match any longer path (check each with
  `authelia access-control check-policy`). Once fixed, add the query-string point to the
  `access_control` notes in `.claude/reference/reverse-proxy-and-auth.md`.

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
- **7. Dozzle's container actions stay on (2026-12-18).** They're a requirement. The `dozzle` OIDC
  `authorization_policy` denies everyone outside `dozzle_admins`, and only that group gets the `all` role. The single
  factor in front of them is item 3.
