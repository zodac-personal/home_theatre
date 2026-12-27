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

Homarr can only send an API key, and the public `/api` of Lidarr, Prowlarr and Readarr also needs an Authelia login. Their
integration URLs must therefore be the LAN ones:

| App                     | Integration URL              |
|-------------------------|------------------------------|
| [Lidarr](lidarr.md)     | `http://<MAIN_HOST_IP>:4002` |
| [Readarr](readarr.md)   | `http://<MAIN_HOST_IP>:4004` |
| [Prowlarr](prowlarr.md) | `http://<MAIN_HOST_IP>:4016` |

The links that you click can stay on the public hostnames. Update an integration whenever its app's API key changes.
