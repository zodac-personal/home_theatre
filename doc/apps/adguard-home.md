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

- **Lookups** go from the device to AdGuard, then to the router. If the router doesn't answer, AdGuard asks Quad9, over HTTPS.
- **Sign-in** is Authelia only. AdGuard has one account of its own, `admin`, and Traefik signs in with it after Authelia, so nobody types that
  password. **Sign out** in AdGuard therefore does nothing.
- **What it can't see:** a device that uses another DNS server, encrypted DNS, or an IP address with no lookup.
- **Devices are known by IP address.** For a device with rules of its own, reserve its address in the router first.
- **Only private addresses are answered.** Even so, never forward port 53 on the router.
- **The query log** keeps 7 days, and isn't backed up, as the backups would keep everyone's lookups for much longer.

## Setup

On SER, from the repo root, after pulling this repo's changes. If Cloudflare has no wildcard DNS record, first add proxied ones for `dns` and
`adguard`.

1. In LLDAP, create the group `adguard_admins`, and add yourself to it.
2. Check that the router answers lookups, as AdGuard sends them there. This should show an address:

    ```bash
    router="$(ip -4 route show default | awk '{print $3; exit}')"
    nslookup example.org "${router}"
    ```

3. In the same terminal, create the password, the storage and the first configuration:

    ```bash
    out="$(docker compose -f docker-compose-ser.yml exec -T authelia authelia crypto hash generate bcrypt \
      --cost 10 --random --random.length 64 --random.charset alphanumeric)"
    (umask 077 && sed -n 's/^Random Password: //p' <<<"${out}" > env/secrets/adguard_home_password)
    hash="$(sed -n 's/^Digest: //p' <<<"${out}")"
    dir=storage/adguard-home
    sudo install -d -o 2013 -g 2013 -m 700 "${dir}" "${dir}/conf" "${dir}/work" "${dir}/work/logs"
    sed "s|<bcrypt hash>|${hash}|; s|<router IP>|${router}|" docker/adguard-home/AdGuardHome.yaml.template |
      sudo tee "${dir}/conf/AdGuardHome.yaml" > /dev/null
    sudo chown 2013:2013 "${dir}/conf/AdGuardHome.yaml" && sudo chmod 600 "${dir}/conf/AdGuardHome.yaml"
    sudo chown 2000:2000 env/secrets/adguard_home_password && sudo chmod 400 env/secrets/adguard_home_password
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
on Android, and **iCloud Private Relay** on Apple devices, as both go around it. If SER is down, that device can't open anything until its
DNS setting is put back to automatic.

If a site or app breaks, look for its blocked names in the **Query Log**, and unblock them from there.

## Changing the password

On SER, from the repo root:

1. Delete the old password with `sudo rm env/secrets/adguard_home_password`, then run the first three commands of [setup](#setup) step 3, and its last
   one.
2. Print the new hash with `echo "${hash}"`.
3. Stop `adguard-home`, set the hash as `password` under `users` in `storage/adguard-home/conf/AdGuardHome.yaml`, and start it again.
4. Recreate Traefik, which reads the password only when it starts:

    ```bash
    docker compose -f docker-compose-ser.yml up -d --force-recreate traefik --wait
    ```
