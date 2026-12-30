# Beszel

<img src="../../logos/beszel.png" alt="Beszel logo" width="64">

Status of the hosts, their containers and the NAS, with history and alerts. The hub on SER has the website, and an agent on each host and on
the NAS sends it the figures.

| Item             | Details                                                                                                            |
|------------------|--------------------------------------------------------------------------------------------------------------------|
| **Host**         | SER (hub and agent), Main and NAS (agents)                                                                         |
| **Address**      | `dash.<domain>` (`beszel.<domain>` redirects)                                                                      |
| **Compose file** | [`compose/beszel.yml`](../../compose/beszel.yml), [`compose/beszel-agent.yml`](../../compose/beszel-agent.yml)     |
| **Sign-in**      | Forward-auth on the whole site, then OIDC, both 2FA (`beszel_admins`); `/api/health` and the agents' path are open |
| **Data**         | `storage/beszel/data/` (hub), `storage/beszel/agent/` (each host's agent)                                          |
| **Backup**       | [Full backup](../backups.md#full-backups)                                                                          |
| **Upstream**     | [henrygd/beszel](https://github.com/henrygd/beszel)                                                                |

## How it works

- **No access to the hosts:** an agent reads the host's CPU, memory, load and temperatures from `/proc` and `/sys`, which every container
  can see. It runs without root, capabilities, host files or host networking, so breaking into it doesn't give control of the host.
- **Connection:** the agents connect to the hub, never the other way round. SER's uses Docker's network. Main's and the NAS's use
  `dash.<domain>`, where Authelia lets only `/api/beszel/agent-connect` through without a login: the hub refuses it without a host's token, and the agent checks
  the hub's key before it sends anything.
- **Containers:** the agent gets the container list and their CPU, memory and network figures from Docker, through a socket proxy that
  refuses everything else, including settings and logs ([Dozzle](dozzle.md) has the logs). Clicking a container still opens a panel for
  them, which stays empty: Beszel has no setting to hide it.
- **Network traffic:** use the containers' graphs, such as Traefik's for SER's traffic (it counts proxied traffic twice: from the visitor,
  and to the app). The host's own network graph shows only the agent's traffic, as it isn't on the host's network.
- **Disks:** the agent finds the disk Docker is on, SER's ZFS pools through `/dev/zfs`, and Main's other disks through an empty folder on
  each ([Disks](#disks)). It can't tell which disk a pool is on, so
  `FILESYSTEM` names SER's for the read and write figures (without it, the agent guesses and logs a warning).
- **ZFS sizes:** a pool shows about 3% smaller than in `zpool list`, because ZFS keeps that space for itself. `zfs list` has the same
  figures as Beszel.
- **Users:** LLDAP's `beszel_admins` group decides who gets in. Beszel creates a new member on their first sign-in, with the `user` role: they
  see every host, and can add, change and remove hosts. To make someone an admin, change their role in the console's `users` collection.
- **Superuser:** Beszel has a second kind of account for its console (`/_/`), whose password login can't be turned off. That's why Authelia
  guards the whole site, and not only OIDC.

## Setup

On SER, from the repo root, after pulling this repo's changes. If Cloudflare has no wildcard DNS record, first add proxied ones for
`dash` and `beszel`, the same as the other apps'.

1. In LLDAP, create the group `beszel_admins` and add yourself to it.
2. Check that the agent may use ZFS: this should start with `crw-rw-rw-`.

    ```bash
    ls -l /dev/zfs
    ```

3. Create the storage, then start the hub. Authelia restarts for its new rules, and Traefik for its new network:

    ```bash
    sudo install -d -o 2012 -g 2012 -m 700 storage/beszel storage/beszel/data storage/beszel/agent
    docker compose -f docker-compose-ser.yml up -d --force-recreate authelia --wait
    docker compose -f docker-compose-ser.yml up -d beszel traefik --wait
    ```

4. Create the first account, with **the same email address as your LLDAP user**. Beszel's page has no form for it while passwords are off
   (`DISABLE_PASSWORD_AUTH`), so run this on SER:

    ```bash
    (
      read -rp 'LLDAP email address: ' email
      password=$(openssl rand -hex 24)
      hub=$(docker inspect -f '{{.NetworkSettings.Networks.beszel.IPAddress}}' beszel)
      curl -s "http://${hub}:8090/api/beszel/create-user" -H 'Content-Type: application/json' --data @- <<< "{\"email\":\"${email}\",\"password\":\"${password}\"}"
      printf '\nSuperuser password: %s\n' "${password}"
    )
    ```

   It should say `User created`. Save the password it prints: it's the superuser's, for the console. Your own user is made with it, and
   signs in with OIDC only. Everyone else is created by OIDC.
5. Open `https://dash.<domain>/_/`, sign in as the superuser with that password, and set up OIDC
   ([Authelia's guide](https://www.authelia.com/integration/openid-connect/clients/beszel/) has the same steps):
    1. Under **Settings**, turn off **Hide collection create and edit controls**
    2. Open the `users` collection's settings (the cog), then **Options** > **OAuth2**. Enable it, and add the provider **OpenID Connect**:

        | Field                    | Value                                                                            |
        |--------------------------|----------------------------------------------------------------------------------|
        | **Client ID**            | `Z9vmjVdHqoXhLlpBQqYSRo0rVSABign13D8c27oj`                                       |
        | **Client secret**        | The secret whose digest is in the `Beszel OIDC` client ([below](#client-secret)) |
        | **Display name**         | `Authelia`                                                                       |
        | **Auth URL**             | `https://auth.<domain>/api/oidc/authorization`                                   |
        | **Token URL**            | `https://auth.<domain>/api/oidc/token`                                           |
        | **Fetch user info from** | **User info URL**                                                                |
        | **User info URL**        | `https://auth.<domain>/api/oidc/userinfo`                                        |

    3. Save, and turn **Hide collection create and edit controls** back on
6. Go back to `https://dash.<domain>`. It signs in through Authelia by itself, and shows an empty dashboard.
7. Click **Add System**, with the name `SER` and the host `beszel-agent-ser`. Save its public key and token on SER (paste each one, then
   press Enter), and only then click **Add System** in the dialog:

    ```bash
    (umask 077 && read -rp 'Public key: ' v && printf '%s\n' "${v}" > env/secrets/beszel_hub_public_key)
    (umask 077 && read -rsp 'Token: ' v && printf '%s\n' "${v}" > env/secrets/beszel_agent_ser_token)
    sudo chown 2012:2012 env/secrets/beszel_hub_public_key env/secrets/beszel_agent_ser_token
    sudo chmod 400 env/secrets/beszel_hub_public_key env/secrets/beszel_agent_ser_token
    docker compose -f docker-compose-ser.yml up -d beszel-agent-ser --wait
    ```

SER should turn green within a minute. The agent's container is healthy even when the hub refuses it, so if SER stays red, look in its log:
`invalid signature` means the public key is wrong.

### Main's agent

1. On SER, restart Authelia for the rule that lets the agent through:

    ```bash
    docker compose -f docker-compose-ser.yml up -d --force-recreate authelia --wait
    ```

2. On Main, from the repo root, copy `env/beszel-agent.env.template` to `env/beszel-agent.env` and fill in the disks. Each needs its folder
   first ([Disks](#disks)).
3. In Beszel, click **Add System**, with the name `Main` and the host `beszel-agent`. Save its public key (the same as SER's) and token on
   Main, and only then click **Add System** in the dialog:

    ```bash
    (umask 077 && read -rp 'Public key: ' v && printf '%s\n' "${v}" > env/secrets/beszel_hub_public_key)
    (umask 077 && read -rsp 'Token: ' v && printf '%s\n' "${v}" > env/secrets/beszel_agent_token)
    sudo chown 2012:2012 env/secrets/beszel_hub_public_key env/secrets/beszel_agent_token
    sudo chmod 400 env/secrets/beszel_hub_public_key env/secrets/beszel_agent_token
    sudo install -d -o 2012 -g 2012 -m 700 storage/beszel storage/beszel/agent
    docker compose up -d beszel-agent --wait
    ```

4. Set Main's alerts with the bell beside it.

If Main stays red, its agent's log says why: `403` or `302` means that Authelia didn't let it through, and `401` that the token is wrong.

### The NAS's agent

The NAS runs no containers, so its agent is SynoCommunity's package
([Beszel's guide](https://www.beszel.dev/guide/third-party-integrations/synology-package)), on DSM 7. It runs as the package's own user, not
root. SMART is off, as it would need root. DSM's **Storage Manager** checks the disks' health instead.

1. In Beszel, click **Add System**, with the name `NAS` and the host `nas`. Keep the dialog open, for its public key and token.
2. In DSM, open **Package Center** > **Community**, and install **Beszel Agent**. If the tab doesn't list it, add the source
   `https://packages.synocommunity.com/` under **Settings** > **Package Sources**.
3. Fill in its settings:

    | Field                           | Value                                                                        |
    |---------------------------------|------------------------------------------------------------------------------|
    | **Public Key**                  | The public key from the dialog (the same as the other agents')               |
    | **Extra Filesystems**           | `/volume1`, and any other volumes, separated by commas                       |
    | **SMART Devices**               | Leave it empty                                                               |
    | **Extra Environment Variables** | The line below, with the domain and the token from the dialog                |

    ```text
    HUB_URL=https://dash.<domain>;TOKEN=<token>;DISABLE_SSH=true;SMART_DEVICES=;DOCKER_HOST=;DATA_DIR=/var/packages/beszel-agent/var
    ```

    `DISABLE_SSH` stops it from listening on a port, the empty `SMART_DEVICES` and `DOCKER_HOST` turn both off, and `DATA_DIR` is where it keeps
    the fingerprint that ties the NAS to its token.
4. Click **Add System** in Beszel's dialog. The NAS should turn green within a minute or so.
5. Set its alerts with the bell beside it.

The main disk figure is DSM's own small system partition: the volumes are the extra disks below it.

If the NAS stays red, look in `/var/packages/beszel-agent/var/beszel-agent.log` (over SSH, with `sudo`): the errors mean the same as for Main's
agent. The settings are in `environment.txt` in the same folder. To change one, edit it there, then stop and start the package. Updates keep
them.

### Client secret

Beszel keeps the OIDC client secret in its database, so there is no file for it on SER. To make a new one, run Authelia's
`crypto hash generate` as in [Authelia](authelia.md#adding-an-oidc-client), put the **Digest** in the `Beszel OIDC` client and the
**Random Password** in Beszel's console.

If OIDC stops working, sign in to the console with the superuser's password. If that is lost, set a new one on SER:

```bash
docker compose -f docker-compose-ser.yml exec beszel /beszel superuser upsert <email> <new password>
```

## Notifications

1. In Apprise, save a configuration under the key `beszel_<random>` ([how to make one](apprise.md#configurations)) that holds
   `discord://<webhook_id>/<webhook_token>?format=markdown`.
2. In Beszel, under **Settings** > **Notifications**, add this URL, and send a test. `messagekey=body` is needed, as Apprise expects the
   text under that name:

    ```text
    generic://apprise.<domain>/notify/beszel_<random>?template=json&messagekey=body
    ```

3. Set the alerts themselves with the bell beside each host: its status, CPU, memory, disk and temperature.

The URL applies to every host's alerts. If SER is down, so is the hub: [Uptime Kuma](uptime-kuma.md) on Oracle reports that.

## Upgrades

Keep the hub and the agents on the same version. The NAS's agent is the exception: it comes from Package Center, which can be a version
behind, so check that it still connects. After an upgrade, check that containers still have figures: if a new version asks Docker for
more, the socket proxy refuses it and logs `denied request`.

## Disks

An agent finds the disk Docker is on by itself, and ZFS pools if it has `/dev/zfs`. It sees every other disk through an empty `.beszel`
folder on it, the only part of the disk that's mounted into the agent: enough to read the disk's size, but none of its files.

New disks aren't found automatically. For each one, from the repo root on its host:

1. Create its folder with [`create-beszel-folders.sh`](../../scripts/create-beszel-folders.sh), which also checks that the agent's user can
   read the disk's size:

   ```bash
   sudo ./scripts/create-beszel-folders.sh /mnt/<disk>
   ```

2. Add the disk to `env/beszel-agent.env` and its template, and its folder to the volumes in `compose/beszel-agent.yml`, then recreate the
   agent

The agent doesn't start if one of its disks isn't mounted, so Main then shows as down. Once the disk is back, start the agent again with
`docker compose up -d beszel-agent`.

Leave network mounts out: the agent could hang while the NAS is off.

Main's data disks are NTFS, so they take one owner and mode for the whole disk, from `/etc/fstab`. They're closed to everyone but their
owner and root with `uid=1000,gid=1000,dmask=0066,fmask=0077`: give a new disk the same. Don't use `umask=0077`, which also stops others
from passing through the folders, as the script's check and Main's NFS shares need to.
