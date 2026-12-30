# IPv6 migration plan

Load this when: working on IPv6 ingress, DDNS, CGNAT, dropping the static IPv4 address, or qBittorrent
connectability.

**Status: planned, nothing implemented.** Written 2026-11-26 from a read-only review. Re-check the "Verified"
section before relying on it, and tick the boxes below as phases complete.

Real addresses, prefixes, ISP and router details belong in the gitignored `env/` files or nowhere, never in this file
(see [`no-personal-info.md`](reference/no-personal-info.md)).

## Goal

Stop paying for a static IPv4 address. Without it the connection is expected to be behind CGNAT, which blocks
inbound IPv4. Family users who aren't technical must keep using Tandoor, Emby and other sites through apps or a
browser, with the same URLs and nothing to install.

## Design

```text
Client (IPv4 or IPv6) -> Cloudflare edge -> IPv6 -> router -> SER:443 Traefik -> LAN IPv4 -> containers
```

Only the Cloudflare-to-Traefik leg moves to IPv6. The LAN and the containers stay on IPv4, and outbound IPv4
(OIDC back-channels, updates) still works behind CGNAT.

**Each hostname uses one protocol.** With both A and AAAA on a name, Cloudflare reportedly prefers IPv4, so the
IPv6 path would never be tested. Create two proxied records, both leading to Traefik:

| Record    | Type | Points to                |
|-----------|------|--------------------------|
| `origin4` | A    | The static IPv4 address  |
| `origin6` | AAAA | SER's fixed IPv6 address |

Each app is a proxied CNAME to one of them. Migrating or rolling back an app means changing that target, and
DDNS has one record to maintain.

Rejected:

- **IPv6 to the containers.** It doesn't help with CGNAT. Bazarr, Tracearr, RomM, Tunarr and
  Whisper listen on IPv4 only, and Navidrome, Radarr and Sonarr trust SER's IPv4 `/32` as their proxy.
- **Unproxied AAAA records.** IPv4-only clients fail, and Traefik refuses clients without Cloudflare's certificate.

## Verified (2026-11-25, from Main)

- Main has working global IPv6: HTTPS to Cloudflare over IPv6, 1500 MTU, latency on par with IPv4.
- SER has a global IPv6 address.
- Traefik on SER answers 443 over IPv6 on the LAN and rejects clients with no certificate, so Authenticated Origin
  Pulls (AOP) applies to IPv6 too.
- `docker/traefik/config/traefik.yml` already trusts Cloudflare's IPv6 ranges.
- The delegated /56 was unchanged from January to November 2026, but the LAN's /64 changed once (July to August).
  A hard-coded AAAA would have broken, so DDNS is required.
- All Docker networks on Main are IPv4-only.
- Main has no active firewall service (nftables, ufw and firewalld are inactive), and several host services
  listen on every IPv6 address. The router may be its only IPv6 firewall. (The Docker API on 2376 was one of them
  until it was removed on 2026-12-04. The Dozzle agent that replaced it binds 7007 to Main's IPv4 LAN address only.)

## Not verified

- Inbound IPv6 from the internet: router capability and ISP filtering.
- Whether IPv6 or the prefix survives dropping the static IPv4.
- Cloudflare's IPv4 preference, and its current terms for video. Both come from community threads.
- Everything on SER beyond the probes above.
- That Docker's userland proxy hides IPv6 source addresses on SER. Inferred from the compose files.

## Phases

IPv4 stays as the rollback until phase 8: if an app fails, point its CNAME back at `origin4`.

- [ ] **0. Prepare.** Get the ISP answers below. List the router's port-forwards and the current DNS records. Give
  SER a fixed IPv6 suffix (not a rotating privacy address). Create `origin4` and point the apps at it.
  *Gate:* everything still works.
- [ ] **1. Open IPv6.** Allow inbound TCP 443 to SER only, limited to Cloudflare's IPv6 ranges if the router can.
  Never use "exposed host" or disable the IPv6 firewall. Create `origin6`.
  *Gate:* from outside over IPv6, SER:443 demands a client certificate, and no port on Main is reachable (everything
  `ss -ltn` shows on a wildcard address).
- [ ] **2. Canary.** Move `dash.` (Beszel). It is low-stakes, behind Authelia, and Main's agent keeps a connection open through it. Its
  backend is on SER, so phase 4 is the first with a cross-host one.
  *Gate:* one week with its monitor green and Main connected, and `sudo tcpdump -ni any 'ip6 and tcp port 443'` on SER shows traffic.
- [ ] **3. DDNS.** Add an updater for `origin6` on SER (see "Repo changes").
  *Gate:* it fixes a deliberately wrong record and survives a router reboot.
- [ ] **4. First app.** Move one low-risk app, such as Homebox.
  *Gate:* 3 to 4 days clean.
- [ ] **5. Family apps.** Move `auth.`, then `recipe.`, then `emby.`, 3 to 4 days apart. `auth.` is the riskiest
  move, because every OIDC and forward-auth login depends on it. Emby has its own login.
  *Gate:* works on mobile data, a TV and the native apps.
- [ ] **6. The rest.** Move the remaining apps in batches, any wildcard record last.
  *Gate:* nothing points at `origin4`.
- [ ] **7. Rehearse CGNAT.** Disable every IPv4 port-forward for a week.
  *Gate:* only qBittorrent's inbound IPv4 is affected.
- [ ] **8. Cancel the static IPv4.** Delete `origin4`. Check the prefix and DDNS the same day. Also revisit how the
  Dozzle hub reaches Oracle's agent: the Oracle security list allows 7007 only from the home IPv4, which stops being
  fixed (accepted risk 8 in `.claude/security-register.md`).

Uptime Kuma on Oracle is off the home connection and unaffected. Its monitors test the public path of each app.

## Repo changes

Neither is needed before phase 3.

1. **`compose/cloudflare-ddns.yml` on SER.** Follow [`compose-hardening.md`](reference/compose-hardening.md) and
   [`secrets-and-env.md`](reference/secrets-and-env.md). Use a Cloudflare token limited to DNS edits on the one zone.
   It must publish SER's *fixed* address: detecting the outbound address can pick up a privacy address. Seeing the
   host's IPv6 address may need host networking, an exception to the per-service network rule.
2. **`enable_ipv6: true` on the `traefik` network** (required before phase 5), so Traefik sees real IPv6 peers.
   Until then they probably appear as a `172.x` address, which Traefik no longer trusts for `X-Forwarded-*` (2026-12-17),
   so apps would lose the visitor's IP. Rate limiting uses `Cf-Connecting-Ip`, so it should be unaffected. The network must be recreated, which means a short outage.
   **Trap:** Docker turns on IPv6 forwarding, and a kernel that handles router advertisements itself then ignores
   them unless `accept_ra=2`, so SER can lose its IPv6 route. Check what manages SER's network first.

## Risks

- The router rule exposes all of Traefik over IPv6, not one app. AOP is the main gate, and it proves "via
  Cloudflare", not "via our zone" (see the limitation in `config_tls.yml`).
- **Emby.** Community threads say proxying your own video through Cloudflare isn't allowed below Enterprise. Emby
  already goes through Cloudflare, so this plan doesn't add the risk. The fallback is a relay on the Oracle VPS over
  an outbound WireGuard link, with its own certificate and hardening.

## qBittorrent

Separate track, so it can't hold up the family apps. It doesn't need a static address, only a reachable one.

- Behind CGNAT, inbound IPv4 peers and IPv4 tracker checks fail. Downloads mostly work and seeding drops, but
  not to zero.
- Today the container is bound to `0.0.0.0`, its network has no IPv6, and 9001 is published on Main's IPv4 for TCP
  only although uTP is enabled.
- IPv6 needs: listening on all addresses, `enable_ipv6` on its network, 9001 published on IPv6 (TCP and UDP), a router
  rule to Main, and a stable source address (disable privacy addresses on Main). It recovers IPv6 peers only.
- A tracker with no AAAA record will still report "not connectable". Check each tracker's rules before phase 8.
- A port-forwarding VPN (Gluetun, qBittorrent only, with a kill switch) is worth it only if a tracker requires
  connectability and it costs less than the static IPv4. Gluetun needs `NET_ADMIN` and the TUN device.
- A second, native qBittorrent on Main has the same limits.

## Stop and use another route

| If                                                            | Then                                              |
|---------------------------------------------------------------|---------------------------------------------------|
| ISP offers a dynamic public IPv4 (CGNAT opt-out)               | DDNS on `origin4`; skip most of this plan         |
| Inbound IPv6 is blocked, or the router can't hold a narrow rule | Cloudflare Tunnel                                 |
| DDNS can't keep up with prefix changes                         | Cloudflare Tunnel                                 |
| IPv6 goes away with the static IPv4                            | Cloudflare Tunnel                                 |

Tunnel only makes outbound connections and looks the same to users. It replaces the AOP gate, adds a container with
access to Traefik, can't carry ordinary BitTorrent peers, and probably doesn't avoid the Emby video terms.

## Information still needed

- ISP: is there a CGNAT opt-out? Does IPv6 stay without the static IPv4? Does the prefix change? Is inbound IPv6
  allowed?
- Router: model, whether IPv6 rules survive a prefix change, whether they can limit by source.
- Every current port-forward, especially any that bypass Cloudflare (torrents, Emby, NAS).
- Current Cloudflare records and types, including any wildcard.
- SER: `ip -6 addr`, `docker version`, `systemctl is-active NetworkManager systemd-networkd networking`.
- Other family sites, and whether any Emby device uses a raw IP address instead of `emby.`.
- Private trackers' VPN and connectability rules, and whether the native qBittorrent is still used.
