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

None open.

----

## High

### 9. Full unauthenticated API bypass on the *arr apps

- [ ] Narrow the bypasses to the specific paths external callers actually use, or drop them entirely.
- [ ] **In progress (owner chose this 2026-12-18, started 2026-12-22):** replace the `/api` bypass on Lidarr, Readarr
  (kept in scope, owner 2026-12-22) and Prowlarr with basic auth through forward-auth, as for qBittorrent: nzb360 logs in
  to Authelia as the same `nzb360` LDAP account (same header value), limited to `/api` rather than added to
  `servarr_admins`, and the app still checks the API key behind it. nzb360 offers custom headers alongside the API key
  (owner, 2026-12-22). Use a custom `Authorization: Basic` header, not username/password fields: from those fields
  nzb360 waits for a 401 challenge, which logs a failed `<anonymous>` request for every API call (README "qBittorrent").
- **Bazarr is excluded (owner, 2026-12-18):** its bypass stays until it moves to app-native OIDC, which is on hold
  until a stable v1.6.4+ has the scope fix. Then its API is in the same position as Radarr and Sonarr's (below).

- [ ] **Lidarr pilot (deployed 2026-12-22, being tested).** Lidarr's bypass is replaced by a `one_factor` rule on
  `^/api(/.*)?$` for `user:nzb360` or `group:servarr_admins` (the UI's own API calls), with `strip-authorization@file` on
  its router. The `nzb360` account gets no other path, as the UI has no login of its own (`External`). Readarr and Prowlarr
  follow once it passes, Prowlarr also losing its `^/[0-9]+/api(.*)$` indexer-feed bypass (the *arrs use
  `http://prowlarr:9696`, owner 2026-12-22). nzb360's image loader never sends
  its custom header, only `?apikey=`, so GETs for image files under `/api/v1/mediacover/` keep a narrow bypass; Lidarr
  4.0.0 checks the key there (tested: 401 without it). Test the same for Readarr. Authelia logs refused URLs in full,
  API key included (container log only: Loki drops these lines). Check in the pilot: an open UI tab after Authelia's session ends (defaults,
  none set: 1h, 5m idle, 1 month with "remember me") now gets 401s on its API calls until reloaded.
- [ ] **Radarr and Sonarr have the same exposure (2026-12-22, owner undecided).** They use app-native OIDC behind
  `no-forward-auth@file`, which protects only the UI: their whole API is public with the API key as the only gate (nzb360
  and Homarr use it). Possible fix: a second router on `PathPrefix(/api)` with forward-auth and `strip-authorization`, and
  the same Authelia rule as Lidarr. But the UI's own API calls would then also need an Authelia session, and when that
  ends a reload doesn't help (the page itself skips Authelia), breaking the owner's "Authelia is the only login"
  requirement. Options: longer Authelia sessions, forward-auth on the whole host in front of OIDC (whose login then
  completes silently), or accept the risk. Decide after the Lidarr pilot.

`docker/authelia/config/configuration.yml` bypasses `^/api.*$` for GET and POST on lidarr, readarr, bazarr and
prowlarr (Prowlarr also `^/[0-9]+/api(.*)$` for GET, its Torznab/Newznab feeds). That is the entire management API —
add/remove series, edit download clients, read config — reduced to "whoever holds the API key". Doplarr, Bazarr,
Prowlarr, Recyclarr and Unpackerr all reach these over Docker networks, so the bypass is only needed for genuinely
external callers.

These are the nzb360 Android app (Bazarr, Lidarr, Prowlarr and Readarr, through the public hostnames; owner, 2026-12-18),
which can send a custom `Authorization` header alongside the API key, and Homarr on SER, whose integrations for these
apps accept only an API key (`secretKinds: [["apiKey"]]` in Homarr's `packages/definitions/src/integration.ts`, checked
2026-12-22), so it moves to each app's LAN port (accepted risk 12).

Note also that `^/api.*$` is unanchored after `api` and so matches `/apifoo`.

----

## Medium / best practice

- [ ] **Per-app container UIDs (owner decision 2026-11-20).** Most services share `PUID_NON_ROOT` — the host login
  user on Main/SER — so an escape lands as a sudo/docker-capable account and every app can read every other app's
  data. Migrate each service to its own ID per "Container user IDs" in `.claude/reference/compose-hardening.md`
  (convention + allocation table). Per service: stop it, re-own its `storage/` dirs, set the hard-coded `user:`,
  drop now-unneeded `PUID`/`PGID` env and `CHOWN`/`SETGID`/`SETUID` caps, start, verify — with the exact host
  commands written above its `user:` line. Remaining phases, lowest risk first:
  - [ ] Phase 1 — platform services already non-root: `authelia` stack, `lldap` stack,
    `autokuma`/`autokuma-ser`, `traefik-kop`, `dozzle`, `apprise`; plus host-setup comments for
    `uptime-kuma` (already on its image-fixed ID).
  - [ ] Phase 2 — household/tools already non-root: `diurnal` stack, `sonarqube` stack, `whisper`,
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
    `prowlarr`), `emby` (root with only its own login), `tunarr`, `linkwarden`, `reitti` stack, `homarr`.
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
- [ ] **`read_only: true` is missing from most services.** The stateless services (traefik-kop, authelia, apprise,
  whisper, flaresolverr) are the easy wins. `romm-db` and `romm-cache` show the pattern for the other
  `*-db`/`*-cache` services (see "Read-only root filesystem" in `.claude/reference/compose-hardening.md`). Authelia,
  `authelia-db` and `authelia-cache` use `environment:` Compose secrets, which Compose refuses on a `read_only`
  service, so their secrets move to `file:` sources first (`.claude/reference/secrets-and-env.md`).
- [ ] **Pre-release tags on internet-facing apps**: radarr `7.1.0-nightly`, sonarr `5.0.0-develop` (OIDC only exists
  in Sonarr v5, no stable v5 yet), prowlarr `2.6.4-nightly`, readarr `0.4.19-nightly`, lidarr `3.1.5-nightly`.
  Pinned, so reproducible — but these are unreviewed builds sitting behind the API bypass
  in item 9. (Readarr is retired upstream, and a candidate for removal.)
- [ ] **13. Anything on SER can sign in as any user of three apps on Main (2026-12-18).** Navidrome
  (`ND_EXTAUTH_TRUSTEDSOURCES`) and Dispatcharr (`DISPATCHARR_TRUSTED_PROXIES`) accept a `Remote-User` header from
  `${REVERSE_PROXY_HOST_IP}`, and qBittorrent skips its own login for that IP (README "qBittorrent" already notes this
  one). Every container on SER reaches Main with SER's IP, not only Traefik, so one compromised internet-facing app there
  (Homarr, Apprise, ...) can send `Remote-User: <admin>` straight to `<main-ip>:4003` and be that user. A firewall
  allowing only SER's IP wouldn't help either (and is declined, item 12), as the traffic does come from SER. A real fix
  gives Traefik a source IP of its own (a dedicated address on SER with an SNAT rule for Traefik's network, or macvlan)
  and trusts only that; otherwise move this to Accepted risks.
- [ ] **14. Basic auth is accepted on every forward-auth host (2026-12-18).** Authelia's default `forward-auth` endpoint
  takes `Authorization: Basic` for any LDAP user, so a leaked password works without a browser against the Traefik
  dashboard, Dispatcharr and every other gated host, not just qBittorrent. Authelia's documented fix
  (`server.endpoints.authz`): add a second endpoint (e.g. `forward-auth-basic`, `HeaderAuthorization` +
  `CookieSession`), give it its own Traefik middleware and chain, use that only on the `qbittorrent` and
  `torrent-router` routers (and the *arrs, if item 9's basic-auth plan goes ahead), and restrict the default
  `forward-auth` endpoint to `CookieSession`.
- [ ] **17. Admin panels behind forward-auth accept a password alone (2026-12-19).** Radarr, Sonarr and the OIDC
  `servarr` policy need a second factor, but these forward-auth hosts are `one_factor`: `traefik`, `qbittorrent`, `dash`,
  `apprise` (admins), the Lidarr, Readarr, Bazarr, and Prowlarr UIs, `dispatcharr`, `music` (Navidrome admins)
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
  - traefik-kop's healthcheck (`/traefik-kop -V`) only proves the binary runs, not that it's syncing. That includes
    the Valkey provider's mTLS certificates expiring (2036-12-18) while it runs: only `failed to store configuration` errors in its log.
  - The docker GIDs are hard-coded per host in the socket proxies' `group_add` (`989` SER, `994` Main, `988` Oracle), so
    a Docker reinstall that changes one stops that host's proxies.
  - Cloudflare's IP ranges are copied in both `traefik.yml` and `traefik-oracle.yml` and can drift apart.
  - GitHub Actions are pinned by tag, not commit SHA.
  - Traefik on SER didn't pick up a changed label from Main (2026-12-22): Lidarr's router got a second middleware, and
    traefik-kop wrote `traefik/http/routers/lidarr/middlewares/1` to Valkey, but the dashboard kept the old list until
    `traefik` was force-recreated. Valkey runs without `notify-keyspace-events`, which Traefik's Redis provider may rely on
    to watch for changes (unverified). Until it's understood, recreate `traefik` on SER after any label change on Main
    and check the router in the dashboard.
- [ ] **25. Emby transcodes on the CPU.** Main's AMD GPU is already passed (`/dev/dri`) to Tunarr and RomM for VA-API,
  but not to Emby (capped at 8 CPUs). With Emby Premiere, passing `/dev/dri` is the biggest performance win available.
  Also confirm where Emby's transcode temp lives (the compose comment says "I think"): the SSD is safe, and a tmpfs
  would count against its 4 GB memory limit.
- [ ] **26. Review every container's logs for unhandled problems (added 2026-12-21).** Once the containers on all three
  hosts have been running for a few days, go through each container's logs in Dozzle (every container on all three
  hosts; Loki in Grafana only has Traefik's access log and Authelia's logs) for warnings, errors and anything odd, and
  fix or explain each one. Failures can hide behind a healthy container: Tunarr played its static error screen for
  weeks, and its bundled MeiliSearch failed every snapshot, with only warnings in its own log files to show for it. Also
  check app log files written outside `docker logs` (e.g. Tunarr's under `storage/tunarr/config/logs/`). Tunarr's DVB
  subtitle burn-in failure is known and on hold; skip it.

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
- **12. Forward-auth-only apps have no login on the LAN (2026-12-18; accepted 2026-12-20).** Lidarr, Readarr and
  Prowlarr have `AuthenticationMethod` `External` and Bazarr has `auth.type: null`. Each publishes its por
  on `${MAIN_HOST_IP}` (Lidarr `4002`, Readarr `4004`, Bazarr
  `4009`, Prowlarr `4016`; also Navidrome `4003`, Dispatcharr `9191`, qBittorrent `9000`) so Traefik on
  SER can reach it through traefik-kop, so any LAN device, any container on Main or SER, or a malicious web page in a
  LAN browser (DNS rebinding) gets full control with no login. The router forwards none of these ports. The only fix
  short of moving Traefik onto Main is a host firewall rule (`DOCKER-USER`), and the owner will not add host firewall
  rules for any item. Revisit if these apps get a login of their own, or Traefik
  moves to the same host.
- **7. Dozzle's container actions stay on (2026-12-18).** They're a requirement. The `dozzle` OIDC
  `authorization_policy` denies everyone outside `dozzle_admins`, and only that group gets the `all` role. Dozzle
  also needs a second factor (2026-12-19).
- **8. Oracle's Dozzle agent is published on every interface (2026-12-03; accepted 2026-12-21).** `dozzle-agent`
  (`compose/dozzle-agent-oracle.yml`) publishes `7007` on all interfaces so the hub on SER can reach it over the
  internet. Two layers close it: the Oracle Cloud security list allows TCP 7007 only from the home network's public IP
  (provider edge, not a host firewall), and the agent requires mutual TLS with the private certificate pair from README
  "Dozzle" (`tls.RequireAndVerifyClientCert`, checked in the v11.6.2 source), so a client without that key gets
  nothing. Alternatives declined: a WireGuard tunnel (a new component on two hosts) and dropping the agent (Oracle's
  logs aren't in Loki, so Dozzle is their only viewer). Revisit if the home IP stops being static (`.claude/ipv6.md`),
  the allowlist is widened, or an agent ever runs with Dozzle's built-in certificate.
- **16. Residual risks on the Traefik Valkey provider (2026-12-22).** Whoever can write to `traefik-provider` can add
  a router for any public hostname, `auth.<domain>` included. Its only published port, `6380`, needs a client certificate
  from the provider's private CA (mutual TLS, deployed 2026-12-22; README "Valkey (traefik-provider) authentication") as
  well as the password, so the LAN can no longer try the password or read it on the wire. Declined (owner, 2026-12-20):
  a host firewall rule limiting the port to Main (no host firewall rules for any item), server-only TLS (leaves the port
  open to password attempts), and a Valkey ACL (it would block `CONFIG SET`, `MODULE LOAD` and the like, but not route
  rewriting, which is what kop's own writes are). Still accepted: `docker inspect traefik-kop` on Main shows the
  password, as traefik-kop takes it only as `REDIS_PASS` (no file option in 0.22.0), and anything with kop's client key
  on Main can write routes. Revisit if traefik-kop gains a password file option.
