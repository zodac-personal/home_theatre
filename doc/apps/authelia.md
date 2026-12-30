# Authelia

<img src="../../logos/authelia.png" alt="Authelia logo" width="64">

The identity provider: every sign-in that isn't an app's own goes through it, as forward-auth or OIDC. Users and groups come from
[LLDAP](lldap.md). Which app uses which method and factor is in the [README](../../README.md#authentication).

| Item             | Details                                                                |
|------------------|------------------------------------------------------------------------|
| **Host**         | SER                                                                    |
| **Address**      | `auth.<domain>` (`authelia.<domain>` redirects)                        |
| **Compose file** | [`compose/authelia.yml`](../../compose/authelia.yml)                   |
| **Sign-in**      | Its own portal                                                         |
| **Data**         | `storage/authelia/`, `storage/authelia-db/`, `storage/authelia-cache/` |
| **Backup**       | [Full backup](../backups.md#full-backups)                              |
| **Upstream**     | [authelia/authelia](https://github.com/authelia/authelia)              |

## Setup

The configuration is `docker/authelia/config/configuration.yml`. Its secrets are files in `env/secrets/` (`authelia_*`), one value
each. The comment above `authelia`'s `user:` line in the compose file has the host setup: the owner of each secret, and the LLDAP
account that Authelia binds with.

## Adding an OIDC client

1. Generate the client secret on SER:

    ```bash
    docker compose -f docker-compose-ser.yml exec authelia authelia crypto hash generate pbkdf2 \
      --variant sha512 --random --random.length 72 --random.charset rfc3986
    ```

2. Put the **Digest** in the app's client in `configuration.yml`, and the **Random Password** in the app's own settings.
3. Add an authorisation policy limited to the app's LLDAP groups, and create those groups in LLDAP.
4. Restart Authelia: `docker compose -f docker-compose-ser.yml restart authelia`.

## Behaviour to know about

- **Failed logins** ban the user, not the IP address. An app that retries a wrong password bans the account it uses.
- **Password reset** doesn't work for members of `lldap_admin` ("Unable to reset your password"). They change theirs in LLDAP.
- **"Register your first device"** is shown to anyone who opens `auth.<domain>` directly, even if nothing they use needs 2FA. They
  are already signed in, so they can ignore it. Signing in from an app never shows it.
- **When Authelia is down**, nobody can sign in to any app behind it, but sessions inside OIDC apps carry on.
