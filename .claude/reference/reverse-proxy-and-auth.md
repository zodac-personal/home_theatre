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

The [traefik-oidc-auth](https://github.com/sevensolutions/traefik-oidc-auth) plugin was reviewed (2027-01-03) and declined: it adds too little over forward-auth.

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
- Use `two_factor` where a takeover would do real damage (admin rights, control of a host or the downloads, sensitive data), and
  `one_factor` for everyone else, so that family stay on a password. See [1FA and 2FA](#1fa-and-2fa) for each app.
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

## 1FA and 2FA

| Factor                            | Apps                                                                                                                                                                                |
|-----------------------------------|-------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| **2FA for everyone**              | AdGuard Home, Apprise, Bazarr, Beszel, Dispatcharr, Dozzle, Grafana, Homebox, Lidarr, Prowlarr, both qBittorrents, Radarr, Sonarr, Speedtest, Synology DSM, Tracearr, Traefik (SER) |
| **2FA for admins, 1FA for users** | AudioBookShelf, Diurnal, FileBrowser, Homarr, LANCensus, Reitti, RomM, Shelfmark, SonarQube, Tandoor                                                                                |
| **1FA for everyone**              | Linkwarden (it has no admin role to protect), Navidrome's web page (the owner's choice, accepted risk 28)                                                                           |

LLDAP, Emby, Uptime Kuma and Oracle's Traefik dashboard don't use Authelia, so neither applies.

For an OIDC app, 2FA only holds if the app's own password login is off. Check that for each new app. Exceptions and things to know:

- **AdGuard Home:** it can't take a user from Authelia, so `adguard-home-login@file` sends its own `admin` password after forward-auth. Never use
  that middleware without forward-auth in front of it.
- **nzb360:** this service account uses basic auth, which can't pass `two_factor`. It has its own `one_factor` rule by `user:`, placed before
  the group's rule, as the first match wins: the whole host for both qBittorrents, only `/api` for Lidarr and Prowlarr. Keep it by
  `user:`, not by group, or anyone who can edit LLDAP groups could give an account `one_factor`.
- **Radarr, Sonarr and Bazarr:** 2FA covers only the UI. Their APIs need only the API key (accepted risk 9).
- **Synology DSM:** its password login stays on, for the LAN if Authelia is down, so its public route has forward-auth in front.
- **Beszel:** its superuser password login can't be turned off, so forward-auth covers the whole host as well as OIDC. Blocking only the login's
  path isn't enough, as it also answers under the collection's fixed ID. The agents get one exact `GET` bypass, `^/api/beszel/agent-connect$`.
- **SonarQube:** its password login can't be turned off, so its router's rule leaves out password requests. Only the LAN port takes them.
  Scanners send their token as basic auth, so the rule lets that through if the user name starts like a token.
- **Tandoor:** it doesn't read groups, so put its superusers in `tandoor_admins` by hand (`doc/apps/tandoor.md`).

## Monitoring labels

Add Uptime Kuma labels so `autokuma` picks the service up automatically:

```yaml
kuma.<service>.http.name: "<Human Readable Name>"
kuma.<service>.http.url: "https://<subdomain>.${DOMAIN_NAME}/<health path>"
```

Write the URL inline, using the same subdomain as the service's router `Host(...)` rule and a health endpoint that
needs no login. Don't add a `<SERVICE>_MONITOR_URL` env var: the per-service URL variables were removed because each
one only repeated the router's subdomain.
