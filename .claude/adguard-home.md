# AdGuard Home plan

Load this when: working on AdGuard Home, DNS for the home network, or the router's DHCP and DNS settings.

**Status: phase 1 is done, and the trial is next (2027-01-02).** Tick the boxes as phases complete, and delete this file once it's done and
`doc/apps/adguard-home.md` covers it.

## Goal

Network-wide ad blocking, with DNS that keeps working while one host is down (a backup, an upgrade or a reboot).

## Design

```text
Devices -> SER:53 or Main:53 (AdGuard Home) -> Quad9 over HTTPS
Admin   -> Cloudflare -> Traefik -> Authelia (2FA) -> either admin page
```

| | SER | Main |
|---|---|---|
| **Role** | Primary: change settings here | Secondary: settings copied from SER |
| **Admin page** | `dns.<domain>` (`adguard.<domain>` redirects to it) | `dns2.<domain>`, for its own query log and statistics |
| **DNS port** | 53 TCP and UDP, on SER's LAN IP | 53 TCP and UDP, on Main's LAN IP |
| **Admin port** | None: Traefik uses the Docker network | On Main's LAN IP, for Traefik and the sync on SER |

- **Two independent servers, not a cluster.** `adguardhome-sync` on SER copies the settings one way, from SER to Main. A change made on Main is
  overwritten. Each has its own query log, with only the lookups it answered.
- **Sign-in:** `authelia-forward-auth@file`, 2FA for a new `adguard_admins` group. AdGuard's own password stays on, on both, so Main's LAN port is
  protected. A Traefik middleware after Authelia adds that password, so nobody types it. It is a file on SER, not a label: labels
  show in `docker inspect`, and traefik-kop copies Main's to Valkey.
- **Upstream:** Quad9 over HTTPS, with Cloudflare over HTTPS as the fallback (since 2027-01-03, in place of the router), so the ISP can't read the
  lookups. Both answered from in or near New Zealand, and HTTPS was at most 5 ms slower than plain DNS. The router is only asked for device names.
- **Query log:** 7 days, per device.
- **DHCP:** stays on the router, which can reserve only about 20 addresses. Reserve them for the hosts and for devices with rules of their own;
  everything else gets the default rules.
- **Blocklists:** AdGuard's default filter and HaGeZi's small DNS Rebind Protection, to start with. Add others once that has run without breaking anything.

## Verified (2026-12-31, in the sandbox, AdGuard Home 1.0.3)

- Runs as UID 2013, read-only, with only `NET_BIND_SERVICE`. It doesn't start without that capability, as the binary has it as a file capability.
- It refuses a first start as non-root unless `AdGuardHome.yaml` exists already.
- With a password set, the pages and API answer 200 through a Traefik that adds the `Authorization` header, and 302 or 401 without it.
- `/assets/favicon.svg` answers 200 with no login, so it suits the monitor. `/login.html` redirects when the header is added.
- `adguardhome-sync` 0.10.4 copies rules to an instance with a password, with its passwords in a config file.
- With half a CPU core and an 85,000-rule list, it answered 1,000 lookups a second (cached or blocked) in under 1 ms.
- Its default blocklist has 213,000 rules, and uses about 150 MB.
- The whole of phase 1 (2027-01-01): the setup steps, blocking over UDP and TCP, the sign-in through the real Traefik config (with a stand-in
  for Authelia), Authelia's rule, the redirect, and no answer to a public address.
- The router (2027-01-01, by the owner): both DHCP DNS boxes can be edited, IPv6 is on `RADVD` with RDNSS off, and **Service Filtering** can be
  turned on and takes entries. It has no button to check for firmware updates. The primary DNS box already has a value.
- Nothing uses port 53 on SER or Main (2027-01-01, by the owner).
- The image has `nslookup`, for a healthcheck that does a real lookup.

## Not verified

- That devices get no IPv6 DNS server from the router. Its settings say so (below), but no device has been checked.
- That `adguardhome-sync` 0.10.4 reads `_FILE` variables (its README describes a newer version), and what healthcheck it can have.

## Traps

- **Set `ratelimit: 0`.** The default is 20 lookups a second for each /24, so for the whole house together, and the rest are silently dropped: in
  the test, 90% of them at 200 a second. The setting is safe to turn off only because port 53 isn't open to the internet.
- **The hosts must not use AdGuard for their own DNS.** SER gets its address by DHCP, so it would be given AdGuard too, and couldn't pull an image
  while AdGuard is down. Set the router as DNS on both hosts before phase 4.
- **Never set the router's own (Internet) DNS to AdGuard.** The router's own lookups would then depend on SER, and lookups of device names
  that it passes on would loop.
- **Never give devices a public DNS server as the second address.** They may use either one, which skips the blocking.
- **Don't point `<domain>` at SER on the LAN.** Traefik only accepts Cloudflare's connections.
- **Never run two DHCP servers at once.** AdGuard's would also need the host's network, and leave new devices without an address while SER
  is down. The router's **DHCP Relay** can't point at it, as it only forwards to a server on the internet side.
- **Never forward port 53 on the router.** An open resolver is used in attacks.

## Phases

- [ ] **0. Prepare.** The router and port 53 are checked (above). Still to do: note the router's current primary DNS value, for undoing phase 4, and
  set the router as each host's own DNS.
- [x] **1. SER.** Running since 2027-01-02, set up as in [`doc/apps/adguard-home.md`](../doc/apps/adguard-home.md#setup). It blocks an ad domain,
  and the query log shows each device's own IP.
- [ ] **2. Trial.** Set SER as the DNS server by hand on one or two devices. *Gate:* a week or two with nothing broken.
- [ ] **3. Main.** `compose/adguard-home-main.yml`, the sync, `dns2.<domain>` and its monitor. *Gate:* a rule added on SER works on Main; with
  either one stopped, devices still resolve names; Main's admin port refuses a request without the password.
- [ ] **4. Everyone.** In the router's DHCP settings, SER as the primary DNS and Main as the secondary. *Gate:* a renewed device lists only those
  two, and no IPv6 DNS server.
- [ ] **5. No other DNS.** In the router's **Advanced** > **Security** > **Service Filtering**, block port 53 (TCP and UDP) to the internet for every
  device except SER and Main. Encrypted DNS and direct connections to an IP address still get past AdGuard. *Gate:* `nslookup example.com 9.9.9.9`
  fails on a laptop, over IPv6 too, and works on SER and Main.

To undo phase 4, put the router's primary DNS back to the value noted in phase 0, clear the secondary, and reconnect the devices.

## Repo changes

Left for phase 3 (phase 1's are done):

- **Backups:** `main/adguard-home-main` in `CRITICAL_GROUPS`, and a check in `backup.sh` that the other instance answers before one is stopped. The
  owner adds the new monitor to the Uptime Kuma maintenance window.
- **The capability exception** in `check_compose_baseline.py`, for Main's service.
- **Documentation:** the app's page, the README's tables and the architecture diagram, for the second instance.
- **Secrets:** the sync needs AdGuard's password too. `env/secrets/adguard_home_password` is readable only by Traefik's user (`2000`).

## Decided: AdGuard Home, not Technitium

Decided by the owner on 2027-01-02, after comparing both. **Don't raise it again unless something changes**, such as AdGuard dropping a feature
used here, its sync to Main not working out, or an integration that can't be given read-only access any other way.

- **Accepted in AdGuard:** no OIDC (Authelia's forward-auth protects it instead), one admin account with no read-only access, and a third-party
  sync instead of a cluster. For a read-only integration, such as LANCensus, a Traefik route that only allows `GET` on the statistics and query
  log could add the password itself (not tested).
- **Technitium's advantages** (15.6.2, tested in the sandbox): read-only API tokens, and a real cluster. It also has OIDC (not tested).
- **Its drawbacks:** per-device rules are an add-on set up as JSON, no safe search or one-click service blocking was found, its servers need direct HTTPS
  to each other on the LAN, and nearly all of its code is by one developer.
