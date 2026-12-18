# Security Review TODO

Findings from a review of the Traefik and Authelia configuration, and of Docker/self-hosting practice across the
compose stacks. Dated 2026-09-17, against commit `cacb514`. Partially updated 2026-11-20 (LLDAP, Uptime Kuma and
Traefik hardening): items touched since carry their own dates, and untouched items' line references may have drifted.

Baseline is good and is *not* repeated below: every image is pinned, essentially every service has `cap_drop: ALL`,
`no-new-privileges`, pids/memory/cpu limits, log rotation and a tmpfs `/tmp`; DB and cache tiers sit on
`internal: true` networks; TLS is 1.3-only with Cloudflare Authenticated Origin Pulls. What follows are the gaps in
that baseline.

Suggested order: items 1, 2 and 3 first — the first two are unauthenticated admin surfaces reachable from the
internet, and both are a few lines of config.

----

## Critical

### 0. Authelia forward-auth could be bypassed with a request header

**Closed (2026-12-18):** fixed, deployed, and every credential stored in the exposed apps rotated.

- [x] Fixed (2026-12-17): `middleware_authelia.yml` uses `/api/authz/forward-auth` with `trustForwardHeader: false`. The
  legacy `/api/verify` endpoint and `trustForwardHeader: true` let a client's `X-Original-URL` or `X-Forwarded-Uri` name
  a `bypass` path while Traefik served the protected one, with no login, on every `authelia-forward-auth@file` host.
  Confirmed on the live site through Cloudflare (2026-12-17, Traefik 3.7.22), and the fix tested locally on Traefik
  3.8.2 and Authelia 4.39.28. Neither setting may be reverted on its own.
- [x] Deployed to SER by hand (2026-12-17): both spoofed headers now get the Authelia redirect on the live site.
- [x] Rotated the API keys of Bazarr, Lidarr, Prowlarr, Radarr, Readarr, Sonarr and Sportarr (2026-12-17).
- [x] Rotated the qBittorrent password and Jellystat's Emby API key (2026-12-17).
- [x] Rotated the Discord webhooks and the credentials in Apprise and Dispatcharr (2026-12-18).
- [x] Rotated Bazarr's provider logins (2026-12-18).
- [x] Rotated every Prowlarr indexer login, enabled or disabled (2026-12-18). Prowlarr's own authentication is
  `External`, so the bypass gave full admin access: stored credentials could be sent to an attacker's host through an
  edited indexer's Test, or taken from a downloaded backup.
- [x] Reviewed past external requests to the exposed apps (2026-12-17), from SER's `access.log` for 2026-11-19 to
  2026-12-16: no sign of the bypass being used. The log doesn't go back to 2025-09, when the bypass was introduced.

### 1. Oracle Traefik exposes an unauthenticated API/dashboard to the internet

- [x] **Accepted risk (owner, 2026-11-19)** — the dashboard stays published on `5555` without auth. Traefik's API is
  read-only (GET endpoints only; `api.debug` is off), so the exposure is information disclosure (routing config,
  container IPs, version) and a direct-to-origin port, not control. Revisit if anything sensitive is routed via
  Oracle. Originally: set `api.insecure: false` and remove the `5555:8080` publish (or bind it to `127.0.0.1`).

`docker/traefik/config/traefik-oracle.yml:41` sets `api.insecure: true`, and `compose/traefik-oracle.yml:40`
publishes `"5555:8080"` on `0.0.0.0` — on a public cloud VM. Anyone who can reach port 5555 gets the dashboard and
`/api/rawdata`, i.e. the full routing config.

The main host already fixed exactly this: `insecure: false` plus an unpublished `traefik` entrypoint reachable only
from the Docker network. The Oracle copy never received the change.

### 2. LLDAP's admin UI is published with no middleware at all

- [x] **Rate limit and security headers added; public login accepted (owner, 2026-12-17)** — the `lldap` router uses
  `no-forward-auth@file`. It is deliberately not behind Authelia, which needs LLDAP to log anyone in. Originally: put it
  behind forward-auth, or delete the router and use the LAN address `${REVERSE_PROXY_HOST_IP}:17170`.

`compose/lldap.yml:50-54` creates a router for `lldap.${DOMAIN_NAME}` to port 17170 with **no `middlewares` label**.
That is the admin console for the user store backing every other service, reachable from the internet with only
LLDAP's own login — no Authelia, no rate limit, no security headers, and no `access_control` rule covering it.

### 3. Everything is single-factor

- [ ] Enable WebAuthn (`WEBAUTHN_DISABLE`) and move the administrative hostnames to `two_factor`: `traefik.`,
  `access.`, `ftp.` — plus the `filebrowser` and `dozzle` OIDC `authorization_policies` (`file.` and `log.` moved
  from forward-auth to app-native OIDC, so their factor is now set there, not in `access_control`)

`compose/authelia.yml:60-61` sets `TOTP_DISABLE: "true"` and `WEBAUTHN_DISABLE: "true"`, and every rule in
`access_control` is `one_factor`. One leaked LDAP password gives an attacker the Traefik dashboard, Dozzle (with
container actions enabled), FileBrowser and the *arr stack. `regulation` (3 tries / 120s, 5-minute ban) slows
guessing but does nothing against credential reuse or phishing.

This is the single highest-value change in the list.

### 4. Containers with direct Docker API access

- [ ] Put **every** remaining Docker API consumer behind a socket proxy — owner decision (2026-11-20): address all
  socket access together rather than per service. Prefer `linuxserver/socket-proxy` (maintained fork of
  `tecnativa/docker-socket-proxy`, same env-var model, supports `read_only`). Current direct consumers:
  - `traefik` (SER) — Docker provider; needs only `CONTAINERS=1` (+ the default `EVENTS`/`VERSION`/`PING`).
  - `traefik-kop` (Main) — same read-only needs as Traefik.
  - `autokuma` (Main) and `autokuma-ser` (SER) — read container labels only; same read-only needs.
  - `dozzle-agent-ser` (SER), `dozzle-agent` (Main and Oracle) — the Dozzle hub itself has no socket (2026-12-03).
    Logs need `CONTAINERS=1`; container actions additionally need `POST`/`ALLOW_START`/`ALLOW_STOP`/
    `ALLOW_RESTARTS` while `DOZZLE_ENABLE_ACTIONS` is on (item 7) — give each agent its own proxy instance so the
    others stay read-only.
- [x] `traefik` (SER, 2026-11-20): no longer root — runs as a dedicated `2000:2000` with `read_only: true`; socket
  access is via `group_add` only. Still root-equivalent through the socket until the proxy above is in place.
- [x] `traefik-oracle` (2026-11-19): socket removed entirely — Docker provider replaced by a file provider
  (`docker/traefik/config/dynamic_configs_oracle/`), and it now runs as a dedicated `2000:2000` instead of the
  host login user's ID.

Each consumer above mounts `${DOCKER_SOCKET}` read-write (a `:ro` bind mount does not restrict the API). Whatever
the container's UID, `cap_drop: ALL` and `no-new-privileges` buy very little next to socket access — anyone
controlling the container can start a privileged container with `/` mounted, i.e. host root.

----

## High

### 5. The Authelia router itself has no middleware chain

- [x] Done (2026-12-17): `rate-limit@file,secure-headers-app-policy@file`. Not `secure-headers@file`, which replaces
  Authelia's own strict CSP with a weaker one.

`compose/authelia.yml:73-75` defines the `auth.` router with no `middlewares`. The login page, the OIDC
authorize/token endpoints and the reset-password flow get no `rate-limit@file` and no `secure-headers@file` (no
HSTS, no nosniff, no frame options) — on the one hostname where those matter most. Authelia's `regulation` guards
only the login attempt itself, not the token or authorize endpoints.

### 6. qBittorrent is internet-facing on two hostnames with no forward auth

- [ ] Put both routers behind `authelia-forward-auth@file` and add the matching `access_control` rules.

`compose/qbittorrent.yml:44` and `docker/traefik/config/dynamic_configs/service_torrent.yml:11` both route to it via
`no-forward-auth@file`, and there is no `access_control` entry for either. It falls back to qBittorrent's own WebUI
login, which has had repeated auth bypass CVEs and, in the LinuxServer image, a generated default admin password.

The *arr stack already reaches qBittorrent over the Docker network, so neither public router needs to be
unauthenticated.

### 7. Dozzle container actions sit behind one factor

- [x] **Actions kept; admins only (owner, 2026-12-18)** — container actions are a requirement. The `dozzle` OIDC
  `authorization_policy` denies everyone outside `dozzle_admins`, and only that group gets the `all` role in the
  `dozzle_roles` claim. What remains is the single factor, tracked in item 3 (which already lists the `dozzle` policy).

`compose/dozzle.yml` sets `DOZZLE_ENABLE_ACTIONS: "true"`, so `log.${DOMAIN_NAME}` can start, stop and restart
containers on every host with a Dozzle agent (SER, Main and Oracle). Combined with item 3, that is one password away from a remote
kill switch.

### 8. The Oracle stack lacks some of the main stack's protections

- [ ] `dozzle-agent` (Oracle, 2026-12-03) publishes `7007` on `0.0.0.0` so the hub on SER can reach it. It relies on the
  Oracle security list allowing 7007 from the home IP only, plus the agent's shared custom certificate (README
  "Dozzle"); if the home IP stops being static (`.claude/ipv6.md`), that allowlist needs revisiting.
- [x] `config_tls.yml` shared with the Oracle deployment (2026-12-16): TLS 1.3 only, post-quantum key exchange and
  Authenticated Origin Pulls.
- [x] `secure-headers` and `rate-limit` ported to the Oracle deployment, and `Cf-Connecting-Ip` logged (2026-12-17).
- [x] `aliasHeadersStrategy: delete` and the encoded backslash/null denial ported to `traefik-oracle.yml` (2026-11-20).
- [x] Uptime Kuma is no longer published on `0.0.0.0` alongside 443 (2026-12-16).
- [x] Cloudflare origin certificate loaded on Oracle (2026-12-16), through SER's `config_certs.yml`. `monitor.` was served
  with Traefik's self-signed default before, so Cloudflare can't have been in Full (strict) mode for it.
- [x] Cloudflare's SSL mode is Full (strict) (confirmed by the owner, 2026-12-18).

Oracle's one public service, Uptime Kuma, gets no `strip-auth-headers`: it has no header-based login to protect.

### 9. Full unauthenticated API bypass on the *arr apps

- [ ] Narrow the bypasses to the specific paths external callers actually use, or drop them entirely.

`docker/authelia/config/configuration.yml:243-353` bypasses `^/api.*$` for GET/POST/PUT/DELETE on radarr, sonarr,
lidarr, readarr, bazarr and prowlarr. That is the entire management API — add/remove series, edit download clients,
read config — reduced to "whoever holds the API key". Doplarr, Bazarr, Prowlarr and Recyclarr all reach these over
Docker networks, so the bypass is only needed for genuinely external callers.

One such caller may be the nzb360 Android app, which uses the Bazarr, Lidarr, Prowlarr and Readarr APIs. Check how
it connects before narrowing anything: through the public hostnames it needs their `/api` bypass, over the LAN or a VPN
it doesn't. The access log has a few external API calls to Bazarr, Lidarr and Readarr through the public hostnames
(2026-11/12), which are probably nzb360.

Note also that `^/api.*$` is unanchored after `api` and so matches `/apifoo`.

*Update 2026-11-20:* radarr and sonarr no longer have Authelia rules at all — they moved to app-native OIDC
(Radarr 7 / Sonarr 5) behind `no-forward-auth@file`, so their API is gated by the app's API key and the UI by OIDC
(including the LAN port, which previously had no auth). The bypass remains on lidarr, readarr, bazarr, prowlarr and
sportarr.

### 10. Authelia's session store has no password

- [x] Done (2026-12-18): `--requirepass ${AUTHELIA_CACHE_PASSWORD}` on `authelia-cache`, passed to Authelia as
  `session.redis.password`. The `valkey-cli ping` healthcheck still passes without the password (it exits 0 on
  `NOAUTH`), as it does on `traefik-provider`.

`compose/authelia.yml:117` gives `authelia-cache` only `--save 60 1 --loglevel warning`, while `traefik-provider`
got `--requirepass`. It holds every live session token. It is on an `internal: true` network with no host port, so
this is defence-in-depth rather than an open door — but it is a one-line inconsistency.

### 11. Secrets are passed as environment variables

- [ ] Switch Authelia to the `AUTHELIA_*_FILE` variants, fed by `secrets:` or a read-only mount.

`SESSION_SECRET`, `STORAGE_ENCRYPTION_KEY`, `OIDC_HMAC_SECRET`, `BACKEND_PASSWORD`, `ADMIN_PASSWORD` and
`SMTP_APP_PASSWORD` all arrive via `environment:` (`compose/authelia.yml:36-68`), so they are readable from
`docker inspect`, `/proc/<pid>/environ` and any crash dump.

The Traefik redis-password indirection at `compose/traefik.yml:19-24` is the same idea; it just has not reached
Authelia.

### 12. Discord webhook baked into an image layer

- [x] Resolved (2026-12-17): NetAlertX was removed, and its Dockerfile with it.
- [x] Deleted the old webhook in Discord (2026-12-17), so the copy in any leftover NetAlertX image no longer works.

----

## Medium / best practice

- [ ] **Per-app container UIDs (owner decision 2026-11-20).** Most services share `PUID_NON_ROOT` — the host login
  user on Main/SER — so an escape lands as a sudo/docker-capable account and every app can read every other app's
  data. Migrate each service to its own ID per "Container user IDs" in `.claude/reference/compose-hardening.md`
  (convention + allocation table). Per service: stop it, re-own its `storage/` dirs, set the hard-coded `user:`,
  drop now-unneeded `PUID`/`PGID` env and `CHOWN`/`SETGID`/`SETUID` caps, start, verify — with the exact host
  commands written above its `user:` line. Phases, lowest risk first:
  - [x] Phase 0 — `traefik` (SER), `traefik-oracle` (2000).
  - [ ] Phase 1 — platform services already non-root: `authelia` stack, `lldap` stack, `traefik-provider`,
    `autokuma`/`autokuma-ser`, `traefik-kop`, `dozzle`, `apprise`; plus host-setup comments for
    `uptime-kuma` (already on its image-fixed ID).
  - [ ] Phase 2 — household/tools already non-root: `homebox`, `diurnal` stack, `sonarqube` stack, `whisper`,
    `flaresolverr`.
  - [ ] Phase 3 — media group: create GID `3000` on Main and make the shared media/download/document dirs
    group-writable + setgid (host commands above a new `.env.template` variable for it); then the media apps
    already non-root: `navidrome`, `audiobookshelf`, `jellystat` stack, `unpackerr`, `recyclarr`,
    `doplarr`, `filebrowser`, `ottrbox`. (`romm` stack done 2026-12-05 on `2215` without the media group: it
    only reads the ROM library and writes its own saves dir; revisit if anything else ever writes there.)
    (`unpackerr` creates extracted dirs/files as 755/644 by default, so it also needs group-writable modes,
    `UN_DIR_MODE`/`UN_FILE_MODE` (confirm names in its docs), for the *arrs to move/delete what it extracts.)
  - [ ] Phase 4 — images that start as root or take `PUID`/`PGID` env; each needs the same research done for
    `lldap`/`uptime-kuma` (rootless variant? honours `user:`?), and some may legitimately stay root with a
    documented reason: linuxserver images (`qbittorrent`, `radarr`, `sonarr`, `lidarr`, `readarr`, `bazarr`,
    `prowlarr`), `sportarr`, `emby`, `tunarr`, `linkwarden`, `reitti` stack, `homarr`.
    (`tandoor` done 2026-12-03: since 2.7 it honours `user:`, on `TANDOOR_PORT` 8080.)
  - [ ] Phase 5 — remove `PUID_NON_ROOT`/`PGID_NON_ROOT` from `.env.template` and the docs once nothing uses them.

- [x] **`diurnal-db` has no `cap_drop: ALL`.** Done (2026-12-18), along with the resource limits it also lacked. Every other Postgres/PostGIS sidecar in the repo
  (`tandoor-db`, `authelia-db`, `reitti-db`, `jellystat-db`, `linkwarden-db`, `lldap-db`, `romm-db`,
  `sonarqube-db`) drops all capabilities; `compose/diurnal.yml`'s `diurnal-db` is the one
  exception, with no comment explaining why. It's on the `internal: true` `diurnal-internal` network with no
  host port, so this is defence-in-depth rather than an open door — same category as item 10 — but looks like
  an oversight rather than a deliberate choice.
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
- [ ] **LDAP bind uses the admin account.** `configuration.yml:67` binds as `cn=admin,ou=people,...` with
  `LLDAP_ADMIN_PASSWORD` — full write access to the directory for something that only needs read. LLDAP supports a
  dedicated read-only service account.
- [x] **NetAlertX data is public.** Resolved (2026-12-17): NetAlertX was removed, along with its Authelia bypass.
- [x] **Two regexes do not say what they look like they say.** Done (2026-12-18): the first rule no longer exists,
  and Jellystat's bypass is now `^/assets/.*\.js$` (Vite's bundles) plus `^/env\.js$` (generated from `JS_*` variables,
  none of which are set). Originally: `configuration.yml:136` was `^/api/logs/status?$` —
  the `?` applies to the `s`, so it also matches `/api/logs/statu`; `^/api/logs/status$` is almost certainly
  intended. And `^/.*\.js$` on Jellystat (`:183`) will bypass any future route that happens to end in `.js`.
- [ ] **`jwks_uri` on every OIDC client points at Authelia's own JWKS.** In a client block that field declares the
  *client's* key set (for `private_key_jwt` or signed request objects), not the provider's. Pointing it at
  `https://auth.<domain>/jwks.json` on all eleven clients is copy-paste — harmless in practice, but it makes the
  config read as if something is configured that is not.
- [ ] **PKCE mostly unset**, and `configuration.yml:642-643` explicitly disables it for Tandoor. All of these are
  confidential clients so it is defence-in-depth, but Homarr already has `require_pkce: 'true'`; extend it to the
  clients whose software supports it.
- [ ] **`read_only: true` is missing from most services.** (Added to `lldap` (2026-11-19) and `traefik` on SER
  (2026-11-20).) The stateless services (traefik, traefik-kop, authelia, apprise, whisper,
  flaresolverr) are the easy wins. (`dozzle` and its agents added 2026-12-03; `romm-db` and `romm-cache` 2026-12-08,
  the first database and cache to go read-only, so the other `*-db`/`*-cache` services can follow the same pattern.)
- [ ] **Pre-release tags on internet-facing apps**: radarr `7.1.0-nightly`, sonarr `5.0.0-develop` (OIDC only exists
  in Sonarr v5, no stable v5 yet), prowlarr
  `2.6.4-nightly`, readarr `0.4.19-nightly`, lidarr `3.1.5-nightly`, sportarr `4.1.7.810-dev`. Pinned, so
  reproducible — but these are unreviewed builds sitting behind the API bypass in item 9.
- [x] **DailyTxT runs as root with year-long sessions.** Resolved (2026-12-04): DailyTxT was removed, replaced by
  Diurnal (OIDC through Authelia). `speedtest` and `emby` were noted as being in the same position (root, app-native
  auth alone). `speedtest` was resolved on 2026-12-17 (replaced by Speedtest Watcher: non-root, OIDC), `emby` still is.
- [x] **`deploy-docker-certs.sh:53` binds dockerd to `0.0.0.0:2376`.** Resolved (2026-12-03): Dozzle moved to agents
  and both cert scripts were deleted. On 2026-12-04 the dockerd override, the server certs and the CA/client certs
  were removed from every host, and Oracle's 2376 security-list rule was deleted, so nothing listens on 2376.
- [x] **SonarQube token passed on the command line in CI.** Resolved (2026-12-17): the `docker.yml` workflow was removed.
- [x] **`compose/lldap.yml` has no healthcheck** while `compose/authelia.yml:24-25` does
  `depends_on: lldap: condition: service_healthy`. Resolved (2026-11-19): the `-alpine-rootless` image ships a
  `HEALTHCHECK` (`/app/lldap healthcheck`, tests LDAP + GraphQL), which satisfies the `depends_on`
  condition — re-check it's still there on image bumps.
