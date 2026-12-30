# Security register

What is known about the security of the setup, and what was decided about it: the findings still open, and the risks the owner
has accepted. It started as the to-do list of two reviews: one of the Traefik and Authelia configuration and of Docker practice
(2026-09-17, against commit `cacb514`), and one of the whole repo (2026-12-19, against commit `1239e5a`, items 15-28). A second
review of the whole repo (2026-12-29, against commit `63b789a`) added items 31-34. Items touched since carry their own dates, and line references may have drifted.

- **A new finding** goes under [Open findings](#open-findings), with the next free number (36).
- **A finding that is fixed** is removed: git history keeps the record. A lesson worth keeping belongs in the relevant
  `.claude/reference/` doc or a comment beside the config.
- **A risk the owner accepts** moves to [Accepted risks](#accepted-risks), with its reasons and what would reopen it, so a later
  review doesn't raise it again.
- **Numbers never change** (other docs and comments refer to them), so gaps are closed items.

Work that isn't about security is in [`doc/TODO.md`](../doc/TODO.md).

Baseline is good and is *not* repeated below: every image is pinned, essentially every service has `cap_drop: ALL`,
`no-new-privileges`, pids/memory/cpu limits, log rotation and a tmpfs `/tmp`; DB and cache tiers sit on
`internal: true` networks; TLS is 1.3-only with Cloudflare Authenticated Origin Pulls. What follows are the gaps in
that baseline.

----

## Open findings

None at the moment (2026-12-30). List the most serious first.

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
- **15. LLDAP's LDAPS port is published on the LAN (2026-12-18; accepted 2026-12-26).** Emby's LDAP plugin (Main) logs
  its users in against LLDAP on `${REVERSE_PROXY_HOST_IP}:6360`. LLDAP has no lockout and Authelia's `regulation` doesn't
  apply, so anyone on the LAN can guess passwords against it; the owner accepts it as the same risk as `17170` (#2).
  Don't remove the port while Emby uses LDAP: removing `3890` on 2026-12-18 locked out every Emby user but the local
  admin. Already limited: LDAPS only, pinned in Emby to the certificate's thumbprint, and Emby binds as `emby`, a
  read-only account (`lldap_strict_readonly`), no longer as LLDAP's `admin`, whose password was changed. An Emby backup
  from before 2026-12-26 brings back the old plugin settings (`3890`, `admin`), so re-enter them after restoring one.
  Revisit if LLDAP gains a lockout, or Emby stops using LDAP.
- **11. LLDAP's DB password stays an environment variable (2026-12-19).** It's inside `LLDAP_DATABASE_URL` and in
  `lldap-db`'s `POSTGRES_PASSWORD`, so `docker inspect` shows it. The rest of the identity stack's secrets arrive as files
  (`.claude/reference/secrets-and-env.md`), but this one can't without a cost. LLDAP only takes the database as one
  URL, and moving it into a file would mean either dropping `read_only` on `lldap` (Compose refuses `environment:`
  secrets there) or a startup wrapper plus a sudo `chown 999` of the password file on the host. Low value, as only LLDAP
  reaches `lldap-internal`, and anyone able to read LLDAP's environment already controls LLDAP and its database. Other
  stacks' DB passwords are the same, and move to files as they're touched. Revisit if the database is ever reachable
  from anything else.
- **12. Forward-auth-only apps have no login on the LAN (2026-12-18; accepted 2026-12-20, again 2026-12-24).** Lidarr
  and Prowlarr have `AuthenticationMethod` `External`, and each publishes its
  port on `${MAIN_HOST_IP}` (Lidarr `4002`, Prowlarr `4016`) so Traefik on SER can reach
  it through traefik-kop. So any LAN device, or any container on Main or SER, gets full control with no login. A malicious web page in a
  LAN browser can no longer do so through DNS rebinding: since 2026-12-30 both apps refuse host names they don't know, and
  believe `X-Forwarded-Host` only from SER (`*__SERVER__ALLOWEDHOSTS` and `*__SERVER__TRUSTEDNETWORKS`; checked in the sandbox). The API key
  is no barrier: Lidarr's `/initialize.json` hands it out to anyone (checked in the sandbox, 2026-12-24). Bazarr was the third such app until 2026-12-30, when it got an OIDC login,
  which covers its LAN port too. Bragibooks (`4020`, no login and no public address; opened to the LAN by the owner, 2026-12-30) is the same,
  but reaches less: it reads the whole book library, and writes only to its own output folder. It refuses unknown host names too.
  The router forwards none of these ports. The owner
  judges the risk low and won't add host firewall rules for any item. The shelved gateway plan
  ([`main-gateway.md`](main-gateway.md)) is the fix if this is ever revisited. Revisit if these apps get a login of their
  own, or Traefik moves to the same host.
- **13. Anything on SER can sign in as any user of three apps on Main (2026-12-18; accepted 2026-12-24).** Navidrome
  (`ND_EXTAUTH_TRUSTEDSOURCES`) and Dispatcharr (`DISPATCHARR_TRUSTED_PROXIES`) accept a `Remote-User` header from
  `${REVERSE_PROXY_HOST_IP}`, and both qBittorrents skip their own login for that IP (`doc/apps/qbittorrent.md`). Every
  container on SER reaches Main with SER's IP, not only Traefik, so one compromised internet-facing app there (Homarr,
  Apprise, ...) can send `Remote-User: <admin>` straight to `<main-ip>:4003` and be that user. Accepted by the owner, as
  for #12 (same cause, no host firewall rules). The fix, if wanted later, is the shelved plan in
  [`main-gateway.md`](main-gateway.md): an mTLS gateway on Main that only Traefik on SER can reach. Revisit if Traefik
  moves to the same host, or an internet-facing app on SER is ever found compromised.
- **9. Radarr's, Sonarr's and Bazarr's public APIs need only the API key (2026-12-23; Bazarr 2026-12-30).** They use app-native OIDC behind
  `no-forward-auth@file`, which protects only the UI, so anyone holding an app's API key has full control of it from the
  internet. Without the key, API, artwork and calendar requests are refused (checked on Radarr 7.1.2 and Sonarr 5.0.0, in
  test containers without OIDC on, and API requests on Bazarr v1.6.4-beta.14 with it on). The owner wants a single login screen and no change here. Not taken: forward-auth in front of OIDC (tried on Radarr and rolled
  back: Radarr's own login page and an OIDC confirmation still followed Authelia's login); forward-auth with the app's
  OIDC off, as Lidarr (the LAN ports would open without a login, and all of `servarr_admins` could log in, not one named
  user); and forward-auth on `/api` only (the UI breaks when the Authelia session ends). Replace a key if it's ever
  exposed. Revisit if any of them can require more than the key on its API.
- **7. Dozzle's container actions stay on (2026-12-18).** They're a requirement. The `dozzle` OIDC
  `authorization_policy` denies everyone outside `dozzle_admins`, and only that group gets the `all` role. Dozzle
  also needs a second factor (2026-12-19).
- **8. Oracle's Dozzle agent is published on every interface (2026-12-03; accepted 2026-12-21).** `dozzle-agent`
  (`compose/dozzle-agent-oracle.yml`) publishes `7007` on all interfaces so the hub on SER can reach it over the
  internet. Two layers close it: the Oracle Cloud security list allows TCP 7007 only from the home network's public IP
  (provider edge, not a host firewall), and the agent requires mutual TLS with the private certificate pair from `doc/apps/dozzle.md` (`tls.RequireAndVerifyClientCert`, checked in the v11.6.2 source), so a client without that key gets
  nothing. Alternatives declined: a WireGuard tunnel (a new component on two hosts) and dropping the agent (Oracle's
  logs aren't in Loki, so Dozzle is their only viewer). Revisit if the home IP stops being static (`.claude/ipv6.md`),
  the allowlist is widened, or an agent ever runs with Dozzle's built-in certificate.
- **16. Residual risks on the Traefik Valkey provider (2026-12-22).** Whoever can write to `traefik-provider` can add
  a router for any public hostname, `auth.<domain>` included. Its only published port, `6380`, needs a client certificate
  from the provider's private CA (mutual TLS, deployed 2026-12-22; `doc/reverse-proxy.md`) as
  well as the password, so the LAN can no longer try the password or read it on the wire. Declined (owner, 2026-12-20):
  a host firewall rule limiting the port to Main (no host firewall rules for any item), server-only TLS (leaves the port
  open to password attempts), and a Valkey ACL (it would block `CONFIG SET`, `MODULE LOAD` and the like, but not route
  rewriting, which is what kop's own writes are). Still accepted: `docker inspect traefik-kop` on Main shows the
  password, as traefik-kop takes it only as `REDIS_PASS` (no file option in 0.22.0), and anything with kop's client key
  on Main can write routes. Revisit if traefik-kop gains a password file option.
- **27. The *arr apps run pre-release builds (2026-12-24).** Radarr, Lidarr and Prowlarr use the linuxserver
  `nightly` tags and Sonarr `develop`, all internet-facing. The owner chose these channels on purpose (Sonarr's OIDC,
  for one, exists only in v5). They're pinned, so a bump is still a deliberate, reviewable change. Keep each app on its
  channel when bumping it.
- **28. Navidrome's web UI needs only a password (2026-12-24).** The rest of item 17 moved its forward-auth admin panels to
  `two_factor`, but the owner kept `music.<domain>` (`navidrome_admins`) on `one_factor`. Its music apps use `/rest/*`,
  which skips Authelia for Navidrome's own login, so they were never affected either way.
- **18. Authelia has no `password_policy` (2026-12-19; accepted 2026-12-24).** Password reset is on, so users can
  choose weak passwords. The owner declined a policy because users struggle with one. A stricter policy for admins only
  isn't possible: Authelia's `password_policy` applies to everyone, with no setting per user or group, and LLDAP has no
  policy of its own (passwords changed in its UI would skip Authelia's anyway). High-value hosts rely on `two_factor`
  instead (`.claude/reference/reverse-proxy-and-auth.md`). Still exposed: every `one_factor` host and policy, and
  LLDAP's own public login (accepted risk 2), where a weak password on an `lldap_admin` account is a takeover of every
  identity. The owner would rather rely on a password policy in LLDAP, which would also cover its own UI, but LLDAP has
  none yet. Revisit if LLDAP gains a password policy (the preferred fix), Authelia gains a policy per group, or a
  `one_factor` host becomes high-value.
- **19. Emby can write to the whole media library (2026-12-19; accepted 2026-12-24).** `compose/emby.yml` mounts every
  media directory read-write, and Emby is public with only its own login (no Authelia), so a compromise could wipe or
  encrypt every library. Read-only mounts aren't an option: Emby saves its metadata (NFO files, artwork) alongside the
  media, and the owner uses it to delete media. The NAS takes snapshots of the
  media (owner, 2026-12-31), so a wipe can be undone if it's noticed before they expire. Revisit if Emby stops saving
  metadata into media folders and deletion moves elsewhere, or if the snapshots stop.
- **21. Uptime Kuma's 2FA isn't checked (2026-12-19; accepted 2026-12-24).** `monitor.<domain>` on Oracle is public with
  only Uptime Kuma's own login, by design (no dependency on SER), and it holds the notification credentials and AutoKuma's
  login. The owner judges it low risk: it's only a monitor, and AutoKuma recreates its monitors from the container labels.
  Revisit if Uptime Kuma ever holds anything that can't be recreated or rotated.
- **20. Traefik's `access.log` never rotates and keeps secrets (2026-12-19; accepted 2026-12-24).** On SER and Oracle it
  grows until truncated by hand (host setup comment above `user:` in `compose/traefik.yml`), and on SER a full disk takes
  down `authelia-db` and every login with it. It keeps full query strings, API keys and tokens included: only what goes to
  Loki is masked (`docker/grafana/config/config.alloy`). Declined: logging access to stdout for the `json-file` driver to
  rotate, read by Alloy with `loki.source.docker`. It would mix one line per request into `docker logs` and Dozzle,
  keep only the last 250 MB of unfiltered history, and move the secrets into Docker's own log files and Dozzle rather
  than remove them. Revisit if SER's disk ever fills, or Traefik gains rotation or query-string redaction of its own.
- **29. Homarr's board is public (2026-12-28).** Anyone can open it without logging in, and see the apps' addresses and the upcoming
  shows and films in its calendar, which comes from the Radarr and Sonarr integrations. The owner wants it as the public way in to
  the apps. Crawlers do find it and follow its links (2026-12-22 and 26), but reach only the apps' login pages. Revisit if the board
  shows anything more sensitive, or an integration lets visitors who aren't signed in change something.
- **30. Containers can read the host's hardware details in `/sys` (2026-12-29).** Docker mounts the kernel's `/sys` read-only in every
  container, so a compromised app can list the host's disks (serial numbers included), PCI and USB devices and kernel modules, and,
  if it runs as root, the motherboard's serial number and UUID (checked in the sandbox). It's information only, not control. Docker and
  Compose have no setting to deny it by default. Not taken: a tmpfs over all of `/sys` (apps lose their memory and CPU limits, which they
  read from `/sys/fs/cgroup`: Node.js saw 16 CPUs instead of 1), a tmpfs over each hardware directory (about eight mounts per container,
  and `/sys/devices` still shows the same devices), and gVisor (slower, and not every app works on it). `dispatcharr` hides its PCI list,
  but only to stop a warning about the GPU. Revisit if Docker gains a setting for it, or a container that runs untrusted code is added.
- **33. Authenticated Origin Pulls accepts any Cloudflare customer (2026-12-29; accepted 2026-12-30).** `config_tls.yml` trusts the
  certificate Cloudflare shares between all its customers, which proves that a request came through Cloudflare, not through this
  domain's own settings. Someone who knows an origin's IP, and can make Cloudflare send this domain's hostnames to it from their own
  account, would skip the country whitelist and the other WAF rules. Cloudflare's
  [Origin Rules](https://developers.cloudflare.com/rules/origin-rules/#availability) allow that `Host` override only on Enterprise plans
  (its other products weren't checked). Traefik's rate limit, Authelia and the apps' own logins would still apply. Declined: uploading
  a certificate of our own for the whole zone. Renewing it is little work, but if it expires every site goes down, and so may the
  switch itself: Cloudflare has a
  [known issue](https://developers.cloudflare.com/ssl/origin-configuration/authenticated-origin-pull/#known-issue-aop-levels-can-affect-each-other)
  where uploading one can stop it sending any certificate, which deleting the upload doesn't undo. Revisit if that issue is fixed, if
  the logs show requests that skipped the whitelist, if an app comes to rely on Cloudflare's rules as its only protection, or when the
  shared CA expires (2029-11-01; `doc/reverse-proxy.md`).
- **35. The git history holds app data from 2022 (2026-12-31).** Files from `storage/` were committed then and removed later, with
  passwords, API keys and tokens in them. The owner has replaced all of those credentials since. The history isn't rewritten: that needs a
  force-push and a fresh clone on every host, and can't take back what was already copied. The secret scan in CI
  (`.github/workflows/secret-scan.yml`) starts after these commits. Revisit if a credential from then turns out to be in use still.
