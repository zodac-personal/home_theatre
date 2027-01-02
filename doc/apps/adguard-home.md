# AdGuard Home

<img src="../../logos/adguard-home.png" alt="AdGuard Home logo" width="64">

The DNS server for the home network. It blocks ads and trackers by refusing to look up their names, and shows what each device looks up.

| Item             | Details                                                                                                   |
|------------------|-----------------------------------------------------------------------------------------------------------|
| **Host**         | SER                                                                                                       |
| **Address**      | `dns.<domain>` for the admin page (`adguard.<domain>` redirects to it); port `53` on SER's LAN IP for DNS |
| **Compose file** | [`compose/adguard-home.yml`](../../compose/adguard-home.yml)                                              |
| **Sign-in**      | Forward-auth, 2FA (`adguard_admins`)                                                                      |
| **Data**         | `storage/adguard-home/`                                                                                   |
| **Backup**       | [Full backup](../backups.md#full-backups), without the query log                                          |
| **Upstream**     | [AdguardTeam/AdGuardHome](https://github.com/AdguardTeam/AdGuardHome)                                     |

It is on trial: only devices set to use it by hand do. The plan for the rest is in [`.claude/adguard-home.md`](../../.claude/adguard-home.md).

## How it works

- **Lookups** go from the device to AdGuard, then to Quad9 over HTTPS, so the ISP can't read them. If Quad9 doesn't answer, AdGuard asks
  Cloudflare, also over HTTPS. The upstream timeout is 2 seconds: with the default of 10, devices give up first.
- **The router** is only asked for the names of devices on the home network (**Private reverse DNS resolvers**), to show them in the query log.
- **Encryption** shows as `None` in the query log, as that is only about the device's own connection to AdGuard.
- **Quad9 blocks malicious names** itself. Those show as `NXDOMAIN` in the query log, not as blocked.
- **DNSSEC** is off in AdGuard, as Quad9 checks the signatures itself.
- **Names looked up in the last 12 hours** are answered from the cache at once, even if they have expired, and refreshed afterwards (optimistic
  caching). A site that has just moved may get its old address once.
- **Sign-in** is Authelia only. AdGuard has one account of its own, `admin`, and Traefik signs in with it after Authelia, so nobody types that
  password. **Sign out** in AdGuard therefore does nothing.
- **What it can't see:** a device that uses another DNS server, encrypted DNS, or an IP address with no lookup.
- **Devices are known by IP address.** For a device with rules of its own, reserve its address in the router first.
- **Only private addresses are answered.** Even so, never forward port 53 on the router.
- **Names that point into the home network** are blocked (HaGeZi's DNS Rebind Protection), so that a website can't use one to reach a device here. If
  a service needs one, unblock it from the **Query Log**. AdGuard's own rewrites aren't affected.
- **iCloud Private Relay** is blocked by two custom filtering rules, as it goes around AdGuard. Apple devices may say that it's unavailable on this
  network.
- **The statistics** keep 7 days.
- **The query log** keeps 7 days too, and isn't backed up, as the backups would keep everyone's lookups for much longer.

## Setup

On SER, from the repo root, after pulling this repo's changes. If Cloudflare has no wildcard DNS record, first add proxied ones for `dns` and
`adguard`.

1. In LLDAP, create the group `adguard_admins`, and add yourself to it.
2. Check that the router answers lookups, as AdGuard asks it for the names of devices. This should show an address:

    ```bash
    router="$(ip -4 route show default | awk '{print $3; exit}')"
    nslookup example.org "${router}"
    ```

3. In the same terminal, run `sudo -v`, so that `sudo` doesn't ask for your password in the middle of the next block. Then create the password, the
   storage and the first configuration. This is only for a new instance, as it replaces the configuration. Carry on only if it prints `Setup OK`:

    ```bash
    {
      dir=storage/adguard-home
      out="$(docker compose -f docker-compose-ser.yml exec -T authelia authelia crypto hash generate bcrypt \
        --cost 10 --random --random.length 64 --random.charset alphanumeric < /dev/null)"
      password="$(sed -n 's/^Random Password: //p' <<<"${out}")"
      hash="$(sed -n 's/^Digest: //p' <<<"${out}")"
      [ -n "${router}" ] && [ -n "${password}" ] && [ -n "${hash}" ] &&
      sudo install -d -o 2013 -g 2013 -m 700 "${dir}" "${dir}/conf" "${dir}/work" "${dir}/work/logs" &&
      sed "s|<bcrypt hash>|${hash}|; s|<router IP>|${router}|" docker/adguard-home/AdGuardHome.yaml.template |
        sudo tee "${dir}/conf/AdGuardHome.yaml" > /dev/null &&
      sudo chown 2013:2013 "${dir}/conf/AdGuardHome.yaml" &&
      sudo chmod 600 "${dir}/conf/AdGuardHome.yaml" &&
      sudo rm -f env/secrets/adguard_home_password &&
      (umask 077 && printf '%s\n' "${password}" > env/secrets/adguard_home_password) &&
      sudo chown 2000:2000 env/secrets/adguard_home_password &&
      sudo chmod 400 env/secrets/adguard_home_password &&
      echo "Setup OK" || echo "Setup FAILED"
      unset password out
    }
    ```

4. Start it, then recreate Authelia for its new rule and Traefik for its new network and password. Every app's address is down for a few
   seconds:

    ```bash
    docker compose -f docker-compose-ser.yml up -d adguard-home --wait
    docker compose -f docker-compose-ser.yml up -d --force-recreate authelia --wait
    docker compose -f docker-compose-ser.yml up -d traefik --wait
    ```

5. From another device on the network, check that it blocks ads. The first should show `0.0.0.0`, and the second a real address:

    ```bash
    nslookup doubleclick.net <SER's LAN IP>
    nslookup example.org <SER's LAN IP>
    ```

6. Open `https://dns.<domain>`. It should ask only for Authelia's login. Under **Query Log**, step 5's lookups should show that device's own IP
   address, not one starting with `172.`.
7. In Uptime Kuma, add the new monitor to the [maintenance window](../backups.md#full-backups).

## Trying it on a device

Set the device's DNS server to SER's LAN IP, as the only one: with a second, it may use either, and skip the blocking. Turn off **Private DNS**
on Android, as it goes around it. If SER is down, that device can't open anything until its DNS setting is put back to automatic.

If a site or app breaks, look for its blocked names in the **Query Log**, and unblock them from there.

## Changing the password

On SER, from the repo root:

1. Run `sudo -v`, then create the new password. This prints its hash:

    ```bash
    {
      out="$(docker compose -f docker-compose-ser.yml exec -T authelia authelia crypto hash generate bcrypt \
        --cost 10 --random --random.length 64 --random.charset alphanumeric < /dev/null)"
      password="$(sed -n 's/^Random Password: //p' <<<"${out}")"
      [ -n "${password}" ] &&
      sudo rm -f env/secrets/adguard_home_password &&
      (umask 077 && printf '%s\n' "${password}" > env/secrets/adguard_home_password) &&
      sudo chown 2000:2000 env/secrets/adguard_home_password &&
      sudo chmod 400 env/secrets/adguard_home_password &&
      sed -n 's/^Digest: //p' <<<"${out}" || echo "FAILED"
      unset password out
    }
    ```

2. Stop `adguard-home`, set the hash as `password` under `users` in `storage/adguard-home/conf/AdGuardHome.yaml`, and start it again.
3. Recreate Traefik, which reads the password only when it starts:

    ```bash
    docker compose -f docker-compose-ser.yml up -d --force-recreate traefik --wait
    ```
