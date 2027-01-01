# Security register

The security of the setup as it is now: what is open, what is in place, and the risks the owner has accepted. Check it before raising a
finding, as it may already be accepted. Other planned work is in [`doc/TODO.md`](../doc/TODO.md).

- **A new finding** goes under [Open findings](#open-findings), with the next free number (38), most serious first.
- **A fixed finding** is removed. If it added a protection worth knowing about, add that to [In place](#in-place).
- **An accepted finding** moves to [Accepted risks](#accepted-risks): the risk, why it's accepted, and what would reopen it. Keep it short, as
  git has the history.
- **Numbers never change**, as other files refer to them. Gaps are closed items.

## Open findings

None.

## In place

Don't weaken any of these. Exceptions are in `EXCEPTIONS` in `.github/scripts/check_compose_baseline.py`, or under
[Accepted risks](#accepted-risks).

- **Containers** ([`compose-hardening.md`](reference/compose-hardening.md)): `cap_drop: ALL`, `no-new-privileges`, CPU, memory and process
  limits, log rotation, a tmpfs `/tmp`, and a user ID per app. Root filesystems are read-only, except for Dispatcharr, Homarr, Tandoor
  and the two RomM webstations.
- **Docker socket:** no app mounts it. Each one that needs it has a filtering proxy of its own.
- **Networks:** databases and caches are on internal networks. Ports are bound to one host address, not to every interface.
- **DNS:** AdGuard Home's port 53 is open to the whole LAN, but it only answers private addresses. It must never be forwarded on the router.
- **Images:** all pinned to a version, and Traefik, Authelia, LLDAP and the socket proxies to a digest too
  ([`upgrades.md`](reference/upgrades.md)).
- **Public access** ([`reverse-proxy.md`](../doc/reverse-proxy.md)): only through Cloudflare, with a country whitelist (except
  SonarQube's API: accepted risk 37), a rate limit on LLDAP's and Emby's logins, a browser challenge
  for LLDAP from outside home, Authenticated Origin Pulls and TLS 1.3. Traefik adds a rate limit and security headers, and removes forged
  identity headers.
- **Sign-in** ([`reverse-proxy-and-auth.md`](reference/reverse-proxy-and-auth.md)): Authelia denies by default, and bans after three failed
  logins. High-value apps and most apps' admins need a second factor. Basic auth works only on the routers nzb360 needs.
- **Secrets** ([`secrets-and-env.md`](reference/secrets-and-env.md)): never in git, and read from files wherever the app supports it.
- **CI** ([`ci-and-linting.md`](reference/ci-and-linting.md)): checks the container baseline, scans every push for secrets, scans the images
  daily for exploited CVEs, and checks Cloudflare's IP ranges weekly. Actions are pinned by commit.
- **Backups** ([`backups.md`](../doc/backups.md)): encrypted, on the NAS, which takes snapshots of them and of the media.

## Accepted risks

Decided by the owner. Raise one again only if its "Revisit if" has happened. The owner doesn't want host firewall rules for any of them.

- **1. Oracle's Traefik dashboard has no login.** Port `5555` is open to the internet, but the API is read-only, so it only discloses the
  routing, container IPs and version. Revisit if anything sensitive is routed through Oracle.
- **2. LLDAP's admin page has a public login.** Authelia can't protect it, as it needs LLDAP to log anyone in. Cloudflare's
  [login rate limit](../doc/reverse-proxy.md#login-rate-limit) (3 attempts in 10 seconds per IP) stops fast password guessing, and its
  [challenge](../doc/reverse-proxy.md#lldap-challenge) stops most scripts from outside home, but neither is a lockout. Blocking the page
  from outside was declined, as the owner needs it while away.
- **7. Dozzle can start, stop and restart containers.** This is a requirement. Only `dozzle_admins` can sign in, with a second factor.
- **8. Oracle's Dozzle agent is published on every interface.** The hub on SER reaches it over the internet. Oracle's security list allows
  only the home IP, and the agent requires our own client certificate. Revisit if the home IP stops being static, the list is
  widened, or an agent runs with Dozzle's built-in certificate.
- **9. Radarr's, Sonarr's and Bazarr's public APIs need only the API key.** Their OIDC login protects only the UI. Forward-auth in front would
  mean a second login screen, a UI that breaks when the session ends, or an open LAN port. Replace a key if it's ever exposed. Revisit if an
  app can require more than the key.
- **11. LLDAP's database password shows in `docker inspect`.** LLDAP takes it only inside a URL. Moving it to a file would mean a writable root
  filesystem, or a startup wrapper and a host step. Only LLDAP can reach that database. Revisit if anything else can.
- **12. Lidarr, Prowlarr and Bragibooks have no login on the LAN.** Any device there, or container on Main or SER, has full control of them, and
  Lidarr gives its API key to anyone. All three refuse unknown host names, which stops DNS rebinding. Bragibooks isn't public. The
  fix, if wanted, is [`main-gateway.md`](main-gateway.md). Revisit if they gain a login, or Traefik moves to the same host.
- **13. Any container on SER can sign in as any user of Navidrome, Dispatcharr and both qBittorrents.** They trust SER's IP, which all its
  containers share with Traefik. Same fix as #12. Revisit if Traefik moves to the same host, or a public app on SER is compromised.
- **15. LLDAP's LDAPS port is open on the LAN.** Emby on Main needs it: don't remove it, or LDAP users can't sign in. LLDAP has no lockout, so
  passwords can be guessed, as in #2. Emby binds with a read-only account. Revisit if LLDAP gains a lockout, or Emby stops using LDAP.
- **16. Whoever can write to Traefik's Valkey provider can route any public hostname.** Its port on SER needs a client certificate from our
  own CA and a password, so that means someone who controls `traefik-kop` or Main. `docker inspect traefik-kop` shows the
  password. Revisit if traefik-kop can read it from a file.
- **18. Authelia has no password policy.** Users struggle with one, and it can't apply to admins only. Every `one_factor` app and LLDAP's own
  login are exposed to weak passwords. Revisit if LLDAP gains a policy (preferred), Authelia gains one per group, or a
  `one_factor` app becomes high-value.
- **19. Emby can write to the whole media library.** It saves metadata beside the media, and the owner deletes media through it. The NAS's
  snapshots can undo a wipe that is noticed before they expire. Revisit if Emby no longer needs to write, or the snapshots stop.
- **20. Traefik's `access.log` never rotates, and holds API keys and tokens.** Only Loki's copy is masked. It's cleared by hand, as a full disk
  on SER would stop every login. Logging to stdout would only move the secrets to Docker's logs and Dozzle. Revisit if SER's disk fills, or
  Traefik can rotate or mask it.
- **21. Uptime Kuma is public with only its own login, and its 2FA isn't checked.** It must not depend on SER, and AutoKuma can recreate its
  monitors. Revisit if it holds anything that can't be recreated or rotated.
- **27. The \*arr apps run pre-release builds.** The owner chose these channels: Radarr, Lidarr and Prowlarr on `nightly`, Sonarr on `develop`.
  They're pinned, so keep each on its channel when upgrading it.
- **28. Navidrome's web page needs only a password.** The owner keeps it on `one_factor`. Its music apps skip Authelia either way.
- **29. Homarr's board is public.** It's the way in to the apps, and shows their addresses and the upcoming films and shows. Revisit if it shows
  anything more sensitive, or visitors can change something through it.
- **30. Containers can read the host's hardware details in `/sys`.** That's information only, serial numbers included. Docker has no setting for
  it, and hiding `/sys` breaks apps that read their limits there. Revisit if Docker gains one, or a container runs untrusted code.
- **33. Authenticated Origin Pulls accepts any Cloudflare customer.** The certificate is shared, so someone who knows an origin's IP might skip
  our Cloudflare rules, but not Traefik's rate limit or the logins. A certificate of our own could take every site down
  ([`reverse-proxy.md`](../doc/reverse-proxy.md#authenticated-origin-pulls)). Revisit if Cloudflare fixes that issue, the logs show requests that
  skipped the whitelist, an app relies on Cloudflare's rules alone, or the shared CA expires (2029-11-01).
- **35. The git history holds credentials from 2022.** All of them were replaced, and rewriting history can't take back what was copied.
  Revisit if one turns out to be in use.
- **36. Emby's login is public, and outside Authelia.** Its TV and mobile apps can't use Authelia. It checks passwords against LLDAP, so
  Authelia's ban doesn't apply to guesses there, and a guessed password also works on that user's `one_factor` apps. Cloudflare's
  login rate limit covers it, as in #2, but its apps can't complete a challenge.
- **37. SonarQube's API is open to every country.** GitHub's runners send analyses to it, from networks and addresses that change too often to
  list. Only `/api/` and `/batch/project.protobuf` skip the country whitelist. SonarQube's login protects it, and Traefik refuses passwords
  there and limits the request rate. Revisit if scans stop coming from GitHub's runners, or SonarQube has a flaw that can be used without
  logging in.
