# Reverse proxy security

How requests reach the apps, and what stops anyone from going around it:

1. **Cloudflare** receives every request, and blocks those from [countries that aren't allowed](#country-whitelist). It also
   [limits login attempts](#login-rate-limit) on LLDAP and Emby, and [challenges visitors to LLDAP](#lldap-challenge) from outside home.
2. **Traefik** only accepts connections from Cloudflare ([Authenticated Origin Pulls](#authenticated-origin-pulls)).
3. **Traefik's routes** for the apps on Main come from a Valkey instance that only Main can write to
   ([Valkey](#valkey-traefik-provider-authentication)).

What each Traefik container does is on [its own page](apps/traefik.md).

## Valkey (traefik-provider) authentication

`traefik-kop` on the main host writes router definitions into the Valkey instance on the reverse proxy
host, so that port cannot be container-only and is bound to the LAN IP. Anything on the LAN that can reach
it could otherwise write a router for an existing hostname pointing at a backend of its choice - silent
interception on a legitimate TLS name. Two locks protect it:

- **Mutual TLS.** The published port (`6380`) only accepts TLS 1.3 connections that present a client certificate
  signed by the provider's own private CA, so a LAN client without `traefik-kop`'s certificate is dropped in the
  handshake, before it can try the password, and the password is encrypted on the wire. `traefik` itself uses the
  plain port `6379` over the `traefik` Docker network, which is not published.
- **A password**, checked after the handshake.

### Certificates

A private CA signs one server certificate (`traefik-provider`, the name `traefik-kop` checks through
`REDIS_TLS_SERVER_NAME`, so no IP goes in it) and one client certificate (`traefik-kop`), all valid for 10 years.

**The current certificates expire on 2036-12-18.** Keep a calendar reminder for a month before that. Check the date
with:

```bash
openssl x509 -enddate -noout -in env/secrets/traefik_provider_client.crt
```

Nothing warns you when they expire. While `traefik-kop` keeps running, it only logs `"level":"error" ... failed to
store configuration` with the TLS reason. The container stays healthy, because its healthcheck only proves the binary
runs. Routes already in Valkey keep working, so the first sign is a new or changed app on Main not appearing in
Traefik. Once `traefik-kop` restarts, it exits with `fatal ... failed to connect to redis ... expired certificate` and
keeps restarting.

`docker/traefik/scripts/issue-provider-certs.sh` issues them. Run it on Main, from the repo root. Replace
`<ser-user>@<ser-host>` and `<repo-path-on-ser>`:

```bash
bash docker/traefik/scripts/issue-provider-certs.sh <ser-user>@<ser-host> <repo-path-on-ser>             # first time
bash docker/traefik/scripts/issue-provider-certs.sh <ser-user>@<ser-host> <repo-path-on-ser> --reissue   # replace them all
```

It generates the certificates into `env/secrets/`, which is gitignored. It streams the server's three files to SER
with `ssh` and `tar` (`scp` to SER fails) and removes them from Main. `traefik_provider_ca.key` stays on Main only: it
is needed only to issue new certificates, and no container mounts it. Without `--reissue`, the script refuses to run
if certificates already exist.

When the script ends, it prints the commands still to run:

1. On SER, give the files to the container's user (ID `2000`). These need `sudo`, the same commands as above
   `traefik-provider`'s `user:` in `compose/traefik.yml`. Then recreate `traefik-provider`.
2. On Main, recreate `traefik-kop`. It can't sync between the two steps. Its log should show `publishing ...` lines
   and no `fatal`.
3. Update the expiry date above, and the calendar reminder.

To confirm that a client without the certificate is refused, run this from Main. It should fail with `Server closed
the connection` or `I/O error`, never reaching the password:

```bash
docker run --rm --entrypoint valkey-cli valkey/valkey:9.2.2-alpine -h <ser-ip> -p 6380 --tls --insecure ping
```

### Password

Generate one with
`openssl rand -hex 32`, and keep it alphanumeric - it is written into Valkey's config file and `sed`-substituted into
the Traefik config, so spaces, quotes and `| & \` would break one or the other.

The same value lives in two files, which must match (neither is committed; each `.template` carries only a
placeholder):

- On SER, `env/secrets/traefik_provider_password`, read as a Compose secret by `traefik-provider` (into a tmpfs config
  file) and by `traefik` (into its rendered static config). The host commands to create it are above
  `traefik-provider`'s `user:` in `compose/traefik.yml`.
- On Main, `TRAEFIK_PROVIDER_PASSWORD` in `env/shared/traefik-provider.env`, for `traefik-kop`'s `REDIS_PASS`. It has
  no file option, so `docker inspect traefik-kop` shows it.

Traefik ignores environment variables entirely when `--configFile` is used, and `providers.redis.password`
only exists in the static config, so `docker/traefik/config/traefik.yml` carries a `__REDIS_PASSWORD__`
placeholder that is substituted into a tmpfs copy at container start. The secret never touches disk and
never enters the repo.

## Authenticated Origin Pulls

Without it, everything Cloudflare provides - WAF, the rate limiting keyed on `Cf-Connecting-Ip`, DDoS
handling - is bypassed by anyone who learns the origin IP and connects directly with the right SNI.
`config_tls.yml` requires a client certificate signed by Cloudflare's origin-pull CA. Both Traefik instances use
it, so fetch the CA on the reverse proxy host and on Oracle (it is not in git, as `certs/` is gitignored):

```bash
curl -o docker/traefik/certs/cloudflare_origin_pull_ca.pem \
  https://developers.cloudflare.com/ssl/static/authenticated_origin_pull_ca.pem
```

**Order matters.** Turn Authenticated Origin Pulls on in the Cloudflare dashboard *first*
(SSL/TLS → Origin Server → Authenticated Origin Pulls), confirm it is active, and only then deploy this
config. The other way round, Cloudflare presents no client certificate, every handshake fails, and every
site behind the proxy goes down at once. To roll back, comment out the `clientAuth` block in
`config_tls.yml` and restart Traefik.

**Don't upload a certificate of your own** on that dashboard page without a plan: Cloudflare has a
[known issue](https://developers.cloudflare.com/ssl/origin-configuration/authenticated-origin-pull/#known-issue-aop-levels-can-affect-each-other)
where that can stop it sending any certificate, which takes every site down. Why the shared one is kept is in the
[security register](../.claude/security-register.md) (accepted risk 33).

**The shared CA expires on 2029-11-01.** Keep a calendar reminder for a few months before that. Once Cloudflare publishes
its replacement, both hosts must trust it before Cloudflare starts using it: add it as a second file under `caFiles`,
next to the old one. Check the date of the copy on a host with:

```bash
openssl x509 -enddate -noout -in docker/traefik/certs/cloudflare_origin_pull_ca.pem
```

## Synology DSM

DSM (the NAS's admin page) is at `synology.<domain>`. Its route is a file,
`docker/traefik/config/dynamic_configs/service_synology.yml`, as the NAS runs no containers. There are two ways in:

- **`https://synology.<domain>`**: Authelia first, with 2FA (`synology_admins`), then DSM's own Authelia button and Authelia's
  consent page, which can be remembered for a month.
- **`https://<nas-ip>:5001`**, on the LAN only: DSM's password login, for when Authelia, SER or the internet is down. The browser
  warns about its self-signed certificate. DSM's Authelia button doesn't work from this address, as it returns to the hostname.

DSM's password login stays on for the second one, so the route must keep forward-auth: without it, that login would be open to the
internet. Synology's mobile and desktop apps can't sign in to Authelia, so they need the IP address. So do big uploads, as Cloudflare
limits the size of a request (100 MB on its free plan).

Setup:

1. In Cloudflare, add a proxied DNS record for `synology`, the same as the other apps' (not needed with a wildcard record).
2. On SER, set `SYNOLOGY_DSM_URL` in `env/traefik.env` to `https://<nas-ip>:5001`, then recreate `authelia` and `traefik`.
3. In DSM, **Control Panel** > **Domain/LDAP** > **SSO Client**: set the OIDC profile's redirect URI to `https://synology.<domain>`,
   with no `/` at the end. It must match the `Synology DSM OIDC` client in `docker/authelia/config/configuration.yml` exactly.
   Also tick **Select SSO by default on the login page**.
4. In DSM, **Control Panel** > **Security** > **Trusted Proxies**: add SER's LAN IP as `<ser-ip>/32`, and no wider range. DSM then
   sees each visitor's own address, and its Auto Block can't block SER, and so the whole hostname, after a few wrong passwords.

### Post-quantum warning

Traefik logs this at each start, and it's expected: `Servers transport "synology@file": the connections can use a key exchange that
is not post-quantum`. DSM doesn't support post-quantum key exchange (checked 2026-12-28), so Traefik can't require it as it does
elsewhere. The connection is still encrypted, and it only crosses the LAN, between SER and the NAS.

Check again after a major DSM update, from Main or SER (it needs OpenSSL 3.5 or newer):

```bash
openssl s_client -connect <nas-ip>:5001 -tls1_3 -groups X25519MLKEM768 </dev/null 2>&1 | grep -E 'Negotiated|alert'
```

- **`handshake failure` and `<NULL>`**: still not supported, so change nothing.
- **`Negotiated TLS1.3 group: X25519MLKEM768`**: supported. In `service_synology.yml`, set `minVersion: VersionTLS13` and add
  `curvePreferences` with `X25519MLKEM768`, as in `traefik.yml`. The warning then goes away.

## Country whitelist

Requests from countries outside a whitelist are blocked by Cloudflare, before they reach the home connection or
Oracle. It lives only in the Cloudflare dashboard, not in this repo: a WAF custom rule named `Country whitelist`
(Security → Security rules), with the action *Block* and this expression:

```text
(not ip.src.country in {"AA" "BB"}
 and not (http.host eq "sonarqube.<domain>"
          and (starts_with(http.request.uri.path, "/api/") or http.request.uri.path eq "/batch/project.protobuf")))
```

The codes are the allowed countries ([ISO 3166-1 alpha-2](https://en.wikipedia.org/wiki/ISO_3166-1_alpha-2), e.g.
`GB`, not `UK`). Apart from the SonarQube exception, the rule has no hostname, so it covers the
root domain and every subdomain, but only for DNS records that are proxied (orange cloud). It relies on Authenticated
Origin Pulls above, without which anyone could skip it by connecting to the origin directly.

- **Keep Oracle's country on the list.** Uptime Kuma checks each app through its public URL, so blocking it marks
  everything as down. Check Oracle's country as Cloudflare sees it, on Oracle:
  `curl -4 -s https://www.cloudflare.com/cdn-cgi/trace | grep loc=` (and again with `-6` if it has IPv6).
- **SonarQube's API is open to every country**, as the projects' releases send their analysis to it from GitHub's runners.
  Those are mostly in the US, and on more than one network (Microsoft's and Amazon's so far), so don't limit the exception
  to one. SonarQube's own login protects the API (accepted risk 37 in the
  [security register](../.claude/security-register.md)). When Cloudflare blocks the scanner, its errors wrongly blame the
  token:
    - `Failed to query server version: ... HTTP 403 Forbidden`: `/api/` is blocked.
    - `You're not authorized to analyze this project`: `/batch/project.protobuf` is blocked, the one path it needs outside `/api/`.
- **Before travelling**, add the destination's country, or use a VPN that exits at home. The rule doesn't apply
  to the Cloudflare dashboard, so it can be fixed from anywhere.
- **To allow one IP from a blocked country**, add `and not ip.src in {203.0.113.10}` to the expression.
- **Blocked requests don't reach Traefik**, so they're missing from the Grafana dashboard. They're in Cloudflare
  under Security → Analytics → Events.
- It doesn't cover anything that bypasses Cloudflare, such as torrent ports or other router port-forwards.
- Use *Block*, not *Managed Challenge*: native apps (Emby, Navidrome clients, OwnTracks, nzb360) can't complete a
  browser challenge.

## Login rate limit

LLDAP's and Emby's logins are public and outside Authelia, so its ban doesn't protect them. Cloudflare limits them instead: an IP that
makes more than 3 login attempts in 10 seconds is blocked from those paths for 10 seconds. Like the country whitelist, it lives only in
the Cloudflare dashboard: a rate limiting rule named `Login rate limit` (Security → Security rules), counted by IP, with the action
*Block* and this expression:

```text
(http.request.uri.path contains "/auth/simple/login")
or (http.request.uri.path contains "/auth/opaque/login/start")
or (lower(http.request.uri.path) contains "/users/" and lower(http.request.uri.path) contains "/authenticate")
```

The first two paths are LLDAP's, and the last line is Emby's.

- **It has no hostname**, as the Free plan can only match the path in these rules. It also allows only one rule, and fixes both times
  at 10 seconds.
- **It isn't a lockout.** It stops fast guessing, but an IP can still make about 26,000 attempts a day, and each IP is counted separately.
- **To test it**, send 15 wrong logins from Main. The `401`s should turn into `429`s after the first few:

  ```bash
  for i in $(seq 15); do
    curl -s -o /dev/null -w '%{http_code}\n' -X POST -H 'Content-Type: application/json' \
      -d '{"username":"ratelimit-test","password":"wrong"}' https://lldap.<domain>/auth/simple/login
    sleep 0.5
  done
  ```

- **After upgrading LLDAP or Emby**, check that the login paths haven't changed if the release notes mention sign-in.

## LLDAP challenge

Visitors to LLDAP from outside home must pass Cloudflare's browser check first, which stops most password-guessing scripts. It's a WAF custom
rule named `LLDAP challenge`, only in the Cloudflare dashboard (Security → Security rules), placed after `Country whitelist`, with the
action *Managed Challenge* and this expression:

```text
(http.host eq "lldap.<domain>" and not ip.src in {<home-public-ip> <home-ipv6-prefix>::/64 <oracle-public-ip>})
```

- **Oracle's IP is exempt for Uptime Kuma**, which checks LLDAP from there and can't pass a challenge. Without it, LLDAP shows as down.
- **If the home or Oracle IP changes**, update the rule. These are the public addresses, as Cloudflare never sees the LAN ones.
- **If the challenge appears at home**, the home IPv6 prefix has probably changed, as browsers prefer IPv6. The address Cloudflare saw is under
  Security → Analytics → Events: put its first four groups in the rule, followed by `::/64`. A single address isn't enough, as each device has
  its own and changes it regularly.
- **If saving fails while away from home**, reload the page: the check has probably expired, and LLDAP's background requests can't show a new one.
- **Scripts can't use LLDAP's public address** from anywhere else.
- **Don't add Emby to it**, as its TV and mobile apps can't complete a challenge.
