# Reverse proxy security

How requests reach the apps, and what stops anyone from going around it:

1. **Cloudflare** receives every request, and blocks those from [countries that aren't allowed](#country-whitelist).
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

## Country whitelist

Requests from countries outside a whitelist are blocked by Cloudflare, before they reach the home connection or
Oracle. It lives only in the Cloudflare dashboard, not in this repo: a WAF custom rule named `Country whitelist`
(Security → Security rules), with the action *Block* and this expression:

```text
(not ip.src.country in {"AA" "BB"})
```

The codes are the allowed countries ([ISO 3166-1 alpha-2](https://en.wikipedia.org/wiki/ISO_3166-1_alpha-2), e.g.
`GB`, not `UK`). The rule has no hostname, so it covers the root domain and every subdomain, but only for DNS
records that are proxied (orange cloud). It relies on Authenticated Origin Pulls above, without which anyone could
skip it by connecting to the origin directly.

- **Keep Oracle's country on the list.** Uptime Kuma checks each app through its public URL, so blocking it marks
  everything as down. Check Oracle's country as Cloudflare sees it, on Oracle:
  `curl -4 -s https://www.cloudflare.com/cdn-cgi/trace | grep loc=` (and again with `-6` if it has IPv6).
- **Before travelling**, add the destination's country, or use a VPN that exits at home. The rule doesn't apply
  to the Cloudflare dashboard, so it can be fixed from anywhere.
- **To allow one IP from a blocked country**, add `and not ip.src in {203.0.113.10}` to the expression.
- **Blocked requests don't reach Traefik**, so they're missing from the Grafana dashboard. They're in Cloudflare
  under Security → Analytics → Events.
- It doesn't cover anything that bypasses Cloudflare, such as torrent ports or other router port-forwards.
- Use *Block*, not *Managed Challenge*: native apps (Emby, Navidrome clients, OwnTracks, nzb360) can't complete a
  browser challenge.
