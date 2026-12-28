# Homarr

<img src="../../logos/homarr.png" alt="Homarr logo" width="64">

The home page: links to every app, with live information from some of them.

| Item             | Details                                                        |
|------------------|----------------------------------------------------------------|
| **Host**         | SER                                                            |
| **Address**      | `<domain>`, LAN port `5000`                                    |
| **Compose file** | [`compose/homarr.yml`](../../compose/homarr.yml)               |
| **Sign-in**      | OIDC, admins 2FA (`homarr_admins`), users 1FA (`homarr_users`) |
| **Data**         | `storage/homarr/`                                              |
| **Backup**       | [Full backup](../backups.md#full-backups)                      |
| **Upstream**     | [homarr-labs/homarr](https://github.com/homarr-labs/homarr)    |

## Setup

1. On the first start, Homarr asks you to create an admin user. That user can only sign in while password logins are on, so set
   these in `compose/homarr.yml` for now:

    ```yaml
    AUTH_PROVIDERS: "oidc,credentials"
    AUTH_OIDC_AUTO_LOGIN: "false"
    ```

2. When asked for the group used by the identity provider, enter `homarr_admins`, and add yourself to that group in LLDAP.
3. Sign in through Authelia, then put both settings back (`"oidc"` and `"true"`) and recreate the container.

The same two settings help if OIDC ever breaks.

## Integrations

Homarr reaches the *arr apps at their LAN addresses. Lidarr, Prowlarr and Readarr need this, as Homarr can only send an API key and
their public `/api` also needs an Authelia login. Radarr and Sonarr would work through their public hostnames, but the LAN address
keeps their keys away from Cloudflare, and works without the internet:

| App                     | Integration URL              |
|-------------------------|------------------------------|
| [Radarr](radarr.md)     | `http://<MAIN_HOST_IP>:4000` |
| [Sonarr](sonarr.md)     | `http://<MAIN_HOST_IP>:4001` |
| [Lidarr](lidarr.md)     | `http://<MAIN_HOST_IP>:4002` |
| [Readarr](readarr.md)   | `http://<MAIN_HOST_IP>:4004` |
| [Prowlarr](prowlarr.md) | `http://<MAIN_HOST_IP>:4016` |

Set each integration's external URL to the app's public hostname (`https://sonarr.<domain>`). Without it, Homarr builds its links from
the integration URL, so the public board would show visitors Main's LAN IP. Update an integration whenever its app's API key changes.
