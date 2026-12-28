# LANCensus

<img src="../../logos/lancensus.png" alt="LANCensus logo" width="64">

Scans the home network with ARP every 5 minutes, keeps one entry per device with its uptime, and sends notifications through
[Apprise](apprise.md): new devices, devices offline for 24 hours and back, and failed scans.

| Item             | Details                                                                                             |
|------------------|-----------------------------------------------------------------------------------------------------|
| **Host**         | SER                                                                                                 |
| **Address**      | `lancensus.<domain>`                                                                                |
| **Compose file** | [`compose/lancensus.yml`](../../compose/lancensus.yml)                                              |
| **Sign-in**      | OIDC, admins 2FA (`lancensus_admins`), users 1FA (`lancensus_users`)                                |
| **Data**         | `storage/lancensus-db/`                                                                             |
| **Backup**       | [Full backup](../backups.md#full-backups); **Settings** > **Backup**, also taken by the full backup |
| **Upstream**     | [zodac/LANCensus](https://github.com/zodac/LANCensus)                                               |

## How it works

- **Sign-in** is OIDC through Authelia only (its password login is off): `lancensus_admins` may do everything, port scans
  and Wake-on-LAN included, with 2FA; `lancensus_users` may only look, with 1FA. If Authelia is down, nobody can sign in,
  but the scans and notifications carry on.
- **Networking**: it runs on the host's network, as ARP needs the LAN interface. Its UI listens only on the gateway of the
  internal `lancensus` Docker network (`172.16.82.1:8282`), which Traefik joins, so it isn't on SER's LAN address. That
  hides it rather than closes it: any container on SER can reach it, as with any port on the host, and so could a LAN
  device that adds a route to `172.16.82.0/29` through SER. The sign-in protects it: every request except `/healthz`
  needs one.
  Its database is on the internal `lancensus-internal` network at a fixed address (`172.16.82.10`), with no published port.
- **Settings in the UI win**: the scan interval, notifications, device types, owners and rooms in `compose/lancensus.yml`
  and `env/lancensus.env` are only read when the database is first created. Change them in the UI after that.
- **Homebox**: a device can be linked to its item in [Homebox](homebox.md), which then shows the item's fields, photos and documents in
  place of the device's notes. Everyone who can sign in to LANCensus sees the chosen fields and the photos, `lancensus_users` included,
  without an account in Homebox. It keeps a copy of each linked item, and reads it again once that is over 7 days old. See
  [Linking to Homebox](#linking-to-homebox).
- **Backups**: the [full backup](../backups.md) dumps `lancensus-db` with the rest of the `lancensus` container group, which
  holds everything (the app itself stores nothing else). It also saves LANCensus's own export (devices and labels, as
  **Settings** > **Backup** downloads) in the snapshot as `backup_work/lancensus/lancensus-export_v<version>_<time>.json`
  (e.g. `lancensus-export_v1.0.0_2026-12-27T01:05.json`, in Main's time zone), through the API from Main with
  `BACKUP_LANCENSUS_API_KEY` in `env/backup.env`: an admin's key from **Settings** > **API Key**. Load it with **Import**
  (also on a new instance). If the key is empty or revoked, the export fails with a warning and the rest is still backed
  up.

## Setup

On SER, from the repo root, after pulling this repo's changes (Authelia's new client included):

1. In LLDAP, create the groups `lancensus_admins` and `lancensus_users`, and add yourself to `lancensus_admins`.
2. Copy the OIDC client secret to SER. Its digest is already in the `LANCensus OIDC` client in
   `docker/authelia/config/configuration.yml`; the secret itself is the gitignored `env/secrets/lancensus_oidc_client_secret`
   on Main. From Main, with `<ser>` your SSH alias for SER and `<ser-repo>` its checkout:

    ```bash
    ssh <ser> "cd <ser-repo> && umask 077 && cat > env/secrets/lancensus_oidc_client_secret" < env/secrets/lancensus_oidc_client_secret
    ```

   To make a new one instead, run Authelia's `crypto hash generate` as in [Speedtest Watcher](speedtest-watcher.md), put the
   **Digest** in the client and the **Random Password** in that file.
3. Make the Homebox key and save it ([Linking to Homebox](#linking-to-homebox), step 1 and the first command of step 2), as LANCensus
   doesn't start without its file. Then create the env file, the database password and the storage, and give the secrets to the
   container's user (the commands are also above `lancensus`'s `user:` line):

    ```bash
    cp env/lancensus.env.template env/lancensus.env  # Then set the owners and rooms (or empty them), and see step 4
    (umask 077 && openssl rand -hex 32 > env/secrets/lancensus_db_password)
    sudo install -d -o 2008 -g 2008 -m 700 storage/lancensus-db
    for s in db_password homebox_api_key oidc_client_secret; do sudo chown 2008:2008 "env/secrets/lancensus_${s}"; sudo chmod 400 "env/secrets/lancensus_${s}"; done
    ```

4. In Apprise, save a configuration under the key `lancensus_<random>` ([how to make one](apprise.md#configurations)) that holds
   `discord://<webhook_id>/<webhook_token>?format=markdown` (a new Discord webhook for the channel you want).
   `?format=markdown` gives the coloured cards. Set `LANCENSUS_APPRISE_URL` in `env/lancensus.env` to
   `https://apprise.<domain>/notify/<key>`.
5. Restart Authelia for its new client, recreate Traefik for its new network, then start LANCensus:

    ```bash
    docker compose -f docker-compose-ser.yml up -d --force-recreate authelia --wait
    docker compose -f docker-compose-ser.yml up -d traefik --wait
    docker compose -f docker-compose-ser.yml up -d lancensus --wait
    docker compose -f docker-compose-ser.yml logs lancensus
    ```

    The log should show `oidc=true`, `The OIDC provider is ready`, `"Started LANCensus" address=172.16.82.1:8282`, the scan targets
    (SER's LAN interface and subnet) and `Finished a scan`.

## Linking to Homebox

LANCensus reads Homebox through its public URL, with an API key in `env/secrets/lancensus_homebox_api_key` on SER. It only reads, but
Homebox has no read-only keys: this one can do everything its user can, so don't use it for anything else.

1. In Homebox, under **Profile** > **API Keys**, create a key called `LANCensus`. Tick **Set a custom expiration date** and pick one years
   away, as it otherwise stops working after 30 days. The key opens its user's default collection, so make it as the user whose
   default collection has the devices. A user made just for this wouldn't work, as signing in with OIDC gives them a default
   collection of their own.
2. On SER, from the repo root, save it (paste the key, then press Enter), and give it to the container's user:

    ```bash
    (umask 077 && read -rsp 'Homebox API key: ' key && printf '%s\n' "${key}" > env/secrets/lancensus_homebox_api_key)
    sudo chown 2008:2008 env/secrets/lancensus_homebox_api_key && sudo chmod 400 env/secrets/lancensus_homebox_api_key
    docker compose -f docker-compose-ser.yml up -d --force-recreate lancensus --wait
    ```

3. In LANCensus, choose the fields to show, and their order, under **Settings** > **Homebox**.
4. Open a device, click **Link to an item…** and search for it.

If the key expires or is deleted, the copies stay, but nothing can be linked or refreshed: replace it with the same steps.
