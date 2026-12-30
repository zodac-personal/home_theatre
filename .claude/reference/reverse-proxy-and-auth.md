# Reverse proxy & auth (Traefik + Authelia + LLDAP)

Load this when: exposing a new service through Traefik, changing an existing router/middleware, or editing
`docker/authelia/config/configuration.yml`.

Also read `deployment-topology.md` first if you're not already clear on why Traefik runs on the SER host while
most services run on Main — the label-based config below is attached to containers on Main/SER (Oracle uses
file-based routes instead; see `deployment-topology.md`), but
routing decisions and TLS termination happen only on whichever host runs the matching Traefik instance.

## Router labels

Standard shape, on the service's own compose entry:

```yaml
labels:
  traefik.enable: "true"
  traefik.http.routers.<service>.rule: "Host(`<subdomain>.${DOMAIN_NAME}`)"
  traefik.http.routers.<service>.entrypoints: "websecure"
  traefik.http.routers.<service>.tls: "true"
  traefik.http.routers.<service>.middlewares: "<middleware-chain>"
  traefik.http.services.<service>.loadbalancer.server.port: "<container-port>"
```

A container on the host's network has no address for the Docker provider to use: give
`traefik.http.services.<service>.loadbalancer.server.url` instead of `.port`, as `compose/lancensus.yml` does
("Networking" in `compose-hardening.md`).

## Choosing the auth middleware

This only applies on the Main/SER hosts. Oracle's Traefik (`traefik-oracle`) has no Authelia or LLDAP
reachable from it at all — different host, no forward-auth container on its network — so
`authelia-forward-auth@file` isn't an available option there, not merely an unused one. Anything routed
through `traefik-oracle` relies on its own login or is unauthenticated by design; treat adding a new
Oracle-routed service as a case to actually discuss, not to default into `no-forward-auth@file`.

For Main/SER, match README's "Authentication" tables (forward-auth / OIDC / none, and 1FA / 2FA, per app) for
the service in question, but cross-check against the actual compose file and `configuration.yml` rather than trusting
the README alone for a service you haven't touched before. Any change to an app's auth or factor updates both README
tables:

- **`authelia-forward-auth@file`** — the service has no login of its own (or none that should be trusted
  alone); Authelia is the only gate. Use for admin-only surfaces (Traefik dashboard, the *arr admin
  UIs where nothing else guards them).
- **`no-forward-auth@file`** — the service has its own credible login (OIDC via Authelia, or basic auth
  forwarded from the IdP) and doesn't need a second forward-auth hop in front of it.
- Known exception: the RomM webstation routers (`/streaming/` and `/streaming-retro/` on RomM's hostname,
  `compose/romm.yml`) use `no-forward-auth@file` with no login of their own. RomM shows them in a frame, where
  Authelia's login page can't load, so they follow upstream's model instead: RomM signs the user in and hands the
  browser a per-session token, the broker API needs the shared broker secret, and access logs are off as the
  tokens are in the URL. Don't "fix" this by adding forward-auth: it breaks every launch once Authelia's session
  lapses.
- An app whose own login can switch itself off needs a check that fails closed when it goes behind `no-forward-auth@file`. Bazarr has one
  (`compose/bazarr.yml`): a Traefik service healthcheck that expects 401 from a page which needs a login, and stops routing otherwise.
- Every router should have *one* of these. A router with neither is a gap, and so is one that picked
  `no-forward-auth@file` without actually having a login worth trusting (qBittorrent was, until 2026-12-18).
- A mobile app that can't use Authelia's login page can still go through forward-auth with basic auth: use
  **`authelia-forward-auth-basic@file`** on that router instead. It calls Authelia's `forward-auth-basic` endpoint, which
  checks an `Authorization: Basic` header before the session cookie, and strips the header afterwards. The default
  `forward-auth` endpoint (`authelia-forward-auth@file`) takes only the cookie (`server.endpoints.authz` in
  `configuration.yml`), so don't add basic auth to it, and don't use the basic chain on a router no such client calls:
  a leaked password would then work without a browser. Give the client a dedicated LDAP account in that service's group
  only. qBittorrent and nzb360 are the worked example (`doc/apps/qbittorrent.md` and `nzb360.md`). If the app has no login of its own, allow
  that account only on `/api`, by `user:` rather than by group, so its password can't open the UI (Lidarr and
  Prowlarr; `doc/apps/nzb360.md`).
  The `lldap` router is a deliberate, accepted exception: Authelia needs LLDAP to log anyone in.

Both chains already include the rate limit and security headers. A router that uses neither chain needs
`rate-limit@file,secure-headers@file` itself, or `secure-headers-app-policy@file` if the app sends its own CSP (as the
`authelia` router does).

An app whose own page calls its API can break when the Authelia session ends: Authelia redirects the call to its login page, so the
page gets HTML with a 200 instead of a 401 (Dispatcharr then retried forever, about 80 requests a second). If an app does, give its API
paths a router of their own with `script-request@file,authelia-forward-auth@file`, which makes Authelia answer 401 there
(`dispatcharr-api` in `compose/emby.yml`).

Never change `authelia@file` back to `/api/verify` or `trustForwardHeader: true`: either one lets a client skip the
login with a request header. That bypass was live on every forward-auth host until 2026-12-17, and every
credential stored in those apps had to be rotated.

## `access_control` rules

`docker/authelia/config/configuration.yml` has `default_policy: 'deny'` — an unlisted hostname is
unreachable, not merely unauthenticated. Adding a new Authelia-gated router means adding a matching rule
block, following the existing per-service pattern:

```yaml
- domain: '<subdomain>.{{ env "DOMAIN_NAME" }}'
  resources:
    - '^/favicon\.ico$'
    - '^/health'          # whatever unauthenticated paths the client/health-check genuinely needs
  policy: 'bypass'
  methods:
    - 'GET'
- domain: '<subdomain>.{{ env "DOMAIN_NAME" }}'
  policy: 'one_factor'    # or 'two_factor' for admin-sensitive hosts
  subject:
    - [ "group:<service>_admins" ]
```

Notes from past review findings, worth checking against when writing a new rule:

- Anchor regexes precisely. `^/api.*$` matches `/apifoo`, not just `/api/...` — prefer `^/api/(.*)$` or
  similar. `^/api/logs/status?$` makes the `?` apply to the `s`, matching `/api/logs/statu` too, when
  `^/api/logs/status$` was almost certainly intended.
- Authelia matches `resources` against the path **and the query string**. A suffix rule like `^/.*\.png$` therefore
  matches `/api/users?x=.png` and bypasses Authelia for any endpoint. Write `[^?]*` instead of `.*` before a suffix
  (`^/[^?]*\.png$`), and end exact paths with `$` (`^/status$`, not `^/status`). Check a rule with
  `authelia access-control check-policy` before relying on it.
- `bypass` should cover only paths a genuinely external, unauthenticated caller needs (health checks, public
  webhooks). Services reachable from other containers over the Docker network don't need their API
  bypassed for that. No app has a bypass on its whole API any more: Bazarr's `^/api.*$` was the last (removed 2026-12-30).
- Use `two_factor` only where a takeover is high-value, and `one_factor` elsewhere so family stay on a password.
  Agreed scope (owner, 2026-12-18): everyone in the `grafana`, `dozzle`, `homebox` and `synology` policies, plus
  `filebrowser_admins`, whose non-admin users and public shares are unaffected; and
  (2026-12-19) the `servarr` policy, i.e. Radarr, Sonarr and (2026-12-30) Bazarr, whose API sits behind the app's API key rather than an
  Authelia bypass; and (2026-12-24) the forward-auth `traefik` (SER's dashboard; Oracle's has no auth at all)
  and `apprise` hosts, everyone in the `tracearr` policy, and `diurnal_admins` and `reitti_admins`, whose `*_users`
  stay on `one_factor`. Reitti needed `DISABLE_LOCAL_LOGIN` for that to hold. Also (2026-12-24, security register #17) the
  forward-auth `qbittorrent`, `torrent`, `lidarr`, `prowlarr` and `dispatcharr` hosts;
  and (2026-12-25) `homarr_admins`, whose `homarr_users` stay on `one_factor` (Homarr's `AUTH_PROVIDERS` is `oidc` only);
  and (2026-12-26, when it was added) `lancensus_admins`, who can port-scan the LAN, whose `lancensus_users` stay on
  `one_factor` (LANCensus's `PASSWORD_AUTH_ENABLED` is off); and (2026-12-29, when it was added) `shelfmark_admins`, whose
  `shelfmark_users` stay on `one_factor` (Shelfmark's `DISABLE_LOCAL_AUTH` is on); and (2026-12-30, when it was added) `beszel`, with
  forward-auth over the whole host on top of OIDC. Its superuser password login can't be turned off, and blocking that path isn't enough:
  the same login also answers under the collection's fixed ID (`/api/collections/pbc_3142635823/auth-with-password`, tested on 0.21.2). Main's agent gets one exact `GET` bypass,
  `^/api/beszel/agent-connect$`, where the hub asks for a token;
  and (2026-12-30) `sonarqube_admins`, who can install plugins (code that runs on Main), whose `sonarqube_users` stay on `one_factor`.
  SonarQube can't turn its password login off, so its router's rule leaves out password requests, and only the LAN port takes them.
  Also (2026-12-30) `romm_admins`, who can open the emulator containers' desktops, whose `romm_users` stay on `one_factor` (RomM's
  `DISABLE_USERPASS_LOGIN` is on).
  Also (2026-12-30) `tandoor_admins`, whose `tandoor_users` stay on `one_factor` (Tandoor's `SOCIALACCOUNT_ONLY` is on). Tandoor doesn't
  read the groups, so its superusers (Django admin console) must be put in `tandoor_admins` by hand (`doc/apps/tandoor.md`).
  Also (2026-12-31) AudioBookShelf's `admin` group, whose `user` group stays on `one_factor` (its password login is off, in its own
  settings), and everyone in the `speedtest` policy, as the app has no roles.
  A basic-auth service account (`nzb360`) can never pass `two_factor`, so where one is allowed it gets its own
  `one_factor` rule by `user:`, placed *before* the group's `two_factor` rule (Authelia applies the first rule that
  matches): on the whole host for both qBittorrents, on `/api` only for Lidarr and Prowlarr. Kept by `user:`, not by an
  LDAP group such as `admin_service_accounts` (owner, 2026-12-24): with a group, anyone who can edit LLDAP groups could
  put an account on `one_factor` without a change in git, and one group would give every service account the same
  hosts. If more service accounts arrive, add a `user:` line per account to the rules it needs; switch to groups, one
  per app (e.g. `qbittorrent_service_accounts`), only once listing users gets unwieldy. Deliberately left at
  `one_factor`: Linkwarden (no admin role to protect) and Navidrome's `music` host (owner, 2026-12-24; security register
  accepted risk 28).
  For an OIDC app, MFA only holds if the app's own password login is off (checked for each of the above, except DSM).
  DSM's stays on, as the way in by IP address on the LAN if Authelia is down, so its public route also has forward-auth
  (`two_factor`) in front (owner, 2026-12-28; "Synology DSM" in `doc/reverse-proxy.md`).
- Known quirk, not a bug: since any policy is `two_factor`, a user who opens `auth.<domain>` directly (no app to return
  to) is shown "Register your first device" after their password, even if nothing they use needs MFA. Authelia decides
  this instance-wide, and `default_redirection_url` doesn't help, as it only applies after the second factor
  ([authelia#12853](https://github.com/authelia/authelia/issues/12853), "working as intended"; see also
  [#9664](https://github.com/authelia/authelia/issues/9664)). Their password session is already valid, so they can
  ignore it. Logins that start from an app never show it. Revisit if either issue changes this.
- Never set `consent_mode: 'implicit'` on an OIDC client (owner, 2026-12-28): Authelia
  [discourages it](https://www.authelia.com/configuration/identity-providers/openid-connect/clients/#consent_mode), as it can
  be misused if a client secret leaks. Every client gets `pre_configured_consent_duration: '1 month'` instead, which lets
  users have the consent page remembered; there's no global setting, so add it to each new client. Authelia still asks
  every time when an app requests `offline_access`
  ([FAQ](https://www.authelia.com/integration/openid-connect/frequently-asked-questions/)).
- Use a dedicated LDAP group per service (`<service>_admins`) rather than reusing an existing group, matching
  the existing one-group-per-service convention.

## Monitoring labels

Add Uptime Kuma labels so `autokuma` picks the service up automatically:

```yaml
kuma.<service>.http.name: "<Human Readable Name>"
kuma.<service>.http.url: "https://<subdomain>.${DOMAIN_NAME}/<health path>"
```

Write the URL inline, using the same subdomain as the service's router `Host(...)` rule and a health endpoint that
needs no login. Don't add a `<SERVICE>_MONITOR_URL` env var: the per-service URL variables were removed because each
one only repeated the router's subdomain.
