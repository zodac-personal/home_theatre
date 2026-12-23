# Main gateway plan (accepted risks 12 and 13)

Load this when: revisiting accepted risk 12 or 13, changing how Traefik on SER reaches services on Main, or touching
the published ports, `ND_EXTAUTH_TRUSTEDSOURCES`, `DISPATCHARR_TRUSTED_PROXIES` or qBittorrent's whitelist.

**Status: shelved, nothing implemented.** The owner accepted both #12 and #13 on 2026-12-24 (risk judged low), so this
is kept only as the worked-out fix if either is revisited. Re-check "Verified" before relying on it.

Real addresses belong in the gitignored `env/` files, never here (see
[`no-personal-info.md`](reference/no-personal-info.md)).

## Problem

Traefik on SER reaches the apps on Main through ports published on `${MAIN_HOST_IP}` (traefik-kop writes
`http://<main-ip>:<port>` into the Valkey provider). Anything else that can reach those ports gets the same access.

**#13** (accepted 2026-12-24), the plan's main scope: Navidrome (`4003`), Dispatcharr (`9191`) and both qBittorrents (Docker `9000`, native) trust SER's
IP (`Remote-User` header, or qBittorrent's whitelist). Every container on SER leaves with SER's IP, so any of them can
sign in as any user.

**#12** (accepted 2026-12-24), optional scope: Lidarr (`4002`), Readarr
(`4004`), Bazarr (`4009`) and Prowlarr (`4016`) have no login of their own, and the API key is no barrier (see
"Verified"). The same gateway would close it if those apps were moved behind it later: "Optional: the #12 apps" below.

The owner rules out host firewall rules, so the fix has to come from Docker and Traefik configuration.

## Design

```text
Traefik (SER) --HTTPS + client cert--> <main-ip>:<gw-port> gateway (Main) --Docker network--> navidrome:4533, ...
```

- **Gateway:** a second Traefik (same pinned image) on Main, with one published port on `${MAIN_HOST_IP}`. Its only
  entrypoint requires a client certificate from a new private CA, using Traefik's documented `tls.options.default`
  setting `clientAuth: RequireAndVerifyClientCert`. Putting it on the `default` option (no per-router TLS options)
  avoids Traefik's SNI/Host mismatch check, as SNI will be the gateway's name, not the app's hostname. It routes by
  `Host` header using its **file provider**, not Docker labels, so it never reads the apps' `traefik.*` labels (which
  name SER-only middlewares). That means one short, explicit route per app and no Docker socket. It adds no auth of its own:
  forward-auth still happens on SER. Its `forwardedHeaders.trustedIPs` is SER's IP, so the apps keep the real client
  IP in `X-Forwarded-For`.
- **Traefik on SER:** proves itself to the gateway with a client certificate, set in a dynamic `serversTransport`
  (`main-gateway@file`: `certificates`, `rootCAs` for the gateway's server cert, `serverName` matching that cert). The
  TLS 1.3 + `X25519MLKEM768` global defaults stay, and Traefik on both ends supports them.
- **traefik-kop:** each app moved behind the gateway stops publishing its port. Its labels gain
  `loadbalancer.server.port: <gw-port>` (kop uses an unpublished labelled port unchanged, with `BIND_IP`),
  `loadbalancer.server.scheme: https` and `loadbalancer.serverstransport: main-gateway@file`.
- **Apps:** each sits on its own small network with the gateway (`gateway-navidrome`, ...), so apps can't reach each
  other through it, with the gateway on a fixed `ipv4_address` there. Navidrome, Dispatcharr and the Docker
  qBittorrent then trust that one address (`/32`) instead of SER's. Containers can't forge a source IP (`cap_drop:
  ALL`, so no `NET_RAW`).
- **Certificates:** a new CA (`env/secrets/main_gateway_*`), separate from the Valkey provider's. Traefik's `clientAuth`
  only checks the chain, not the name, so sharing a CA would let traefik-kop's client cert into the gateway too.
  Generate it with a `--gateway` mode in `docker/traefik/scripts/issue-provider-certs.sh`, with the same 10-year
  lifetime and README section style as the provider's.

What this closes: the apps' ports are gone from the LAN, so DNS rebinding, LAN devices and SER containers all lose direct
access. Only a holder of the client key, which only Traefik on SER mounts, can reach the apps at all. What stays: anything
that controls Traefik on SER, or root on Main or SER. That's the same as today and as accepted risk 16.

## Open questions (decide before implementing)

1. **Native qBittorrent** (`torrent` router, `TORRENT_URL`). It isn't a container, so it can't join a gateway network.
   Options:
   - (a) Bind its Web UI to the host-side address of a dedicated Docker bridge that only the gateway joins, and
     whitelist the gateway's fixed IP on it. Needs testing: other containers could still reach that bridge address
     only if they joined that network.
   - (b) Leave it on SER's IP and accept that one.
   - (c) Retire it.
2. **Scope.** Should the other Main services that publish ports for Traefik (Radarr, Sonarr, Emby, Tandoor, ...) move
   behind the gateway later too? They have logins of their own, so it's hardening, not a fix. Suggested: a later phase,
   once the first three are stable.
3. **First-time setup from the LAN.** Dispatcharr only accepts its first-time setup from the LAN at
   `http://<main-ip>:9191` (README "Dispatcharr"). After the change, a fresh install needs a temporary port, or setup
   through the public URL if Dispatcharr accepts that.

## Phases

- [ ] **0. Spike in the sandbox** (named volumes or scratch copies, not repo bind mounts). Run Valkey, Traefik
  "SER", traefik-kop, a gateway, Navidrome and the Docker qBittorrent, and confirm:
  - kop passes `loadbalancer.serverstransport` and `scheme: https` through to Valkey, and the `@file` reference
    resolves on SER's Traefik (not in kop's README). Fallback: define these services in SER's file provider.
  - kop writes `https://<bind-ip>:<gw-port>` for an unpublished labelled port.
  - The gateway accepts SNI `main-gateway` with `Host: music.<domain>` (no 421), and refuses a client without the
    certificate during the TLS handshake.
  - Navidrome and the Docker qBittorrent honour the gateway's IP, and nzb360-style basic auth to qBittorrent works end
    to end.
- [ ] **1. Certificates and gateway:** the script mode, `compose/main-gateway.yml` with the full hardening baseline,
  the `main-gateway@file` transport on SER, host setup above the relevant lines, and README sections.
- [ ] **2. Move the #13 apps** (Navidrome, Dispatcharr, Docker qBittorrent) one at a time and switch their trusted IP to the
  gateway's. Native qBittorrent follows open question 1. Recreate `traefik` on SER after
  label changes (SECURITY_TODO #24). Update README "qBittorrent" (whitelist), "Dispatcharr" and the
  Authentication table.
- [ ] **3. Close out:** remove #13 from SECURITY_TODO's Accepted risks, update
  `deployment-topology.md` (Main's apps are no longer all reached on published ports), and the architecture diagram.

## Optional: the #12 apps

Only if accepted risk 12 is ever revisited: move Lidarr, Readarr, Bazarr and Prowlarr behind the gateway the same way,
and check nzb360. Homarr reaches those three *arr apps on the LAN ports with only an API key (README "nzb360 and Homarr
with the *arr apps"), so it would need either:
- (a) An internal-only router on SER (an entrypoint not published, reached from Homarr's Docker network), matching only
  `PathPrefix(/api)` and with no forward-auth, forwarding through the gateway. The API key is then a real barrier, as
  `/initialize.json` and Bazarr's page don't match.
- (b) Dropping those Homarr integrations.

## Verified (2026-12-24, sandbox)

- Lidarr `4.0.0-nightly`, `AuthenticationMethod` External: `/api/v1/system/status` without a key gives `401`, but
  `GET /initialize.json` without a key returns `apiKey`, and the API then gives `200`. Readarr and Prowlarr share the
  Servarr code (not tested).
- Bazarr `1.6.3-development`, `auth.type: null`: the home page's HTML contains
  `window.Bazarr = JSON.parse({"apiKey": ...})`, and that key gives `200` on `/api/system/status`.
- traefik-kop's README: the IP order is `kop.<svc>.bind.ip` > `kop.bind.ip` > container network IP (with
  `traefik.docker.network`) > `BIND_IP`. A labelled `loadbalancer.server.port` with no matching published port "is used
  unchanged". It says nothing about `serverstransport` or `https` passthrough, which is why phase 0 tests them.
