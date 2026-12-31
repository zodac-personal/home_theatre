# SonarQube

<img src="../../logos/sonarqube.png" alt="SonarQube logo" width="64">

Static analysis of source code: bugs, vulnerabilities and code smells.

| Item             | Details                                                           |
|------------------|-------------------------------------------------------------------|
| **Host**         | Main                                                              |
| **Address**      | `sonarqube.<domain>`, LAN port `4013`                             |
| **Compose file** | [`compose/sonarqube.yml`](../../compose/sonarqube.yml)            |
| **Sign-in**      | OIDC (`sonarqube_admins` 2FA, `sonarqube_users` 1FA)              |
| **Data**         | `storage/sonarqube/`, `storage/sonarqube-db/`                     |
| **Backup**       | [Full backup](../backups.md#full-backups)                         |
| **Upstream**     | [SonarSource/sonarqube](https://github.com/SonarSource/sonarqube) |

## Setup

1. Give the storage to the container's user:

    ```bash
    sudo chown -R 2108:0 storage/sonarqube
    sudo chown -R 2108:2108 storage/sonarqube-db
    ```

2. Raise the limit on memory maps, which Elasticsearch needs. Add `vm.max_map_count=262144` to `/etc/sysctl.conf`, then run
   `sudo sysctl --system`.
3. Start SonarQube, then install the [sonar-auth-oidc](https://github.com/sonar-auth-oidc/sonar-auth-oidc) plugin. Download its latest
   JAR, then:

    ```bash
    docker cp sonar-auth-oidc-plugin-<version>.jar sonarqube:/opt/sonarqube/extensions/plugins
    docker restart sonarqube
    ```

Everyone who signs in through OIDC joins SonarQube's built-in `sonar-users` group. Members of the LLDAP group `sonarqube_admins` also join
the SonarQube group of the same name, which makes them administrators. What each group may do is set under **Administration** >
**Security** > **Global Permissions**: only `sonarqube_admins` and the built-in `sonar-administrators` should have **Administer
System**, as `sonar-users` is everyone.

## Scans from GitHub Actions

GitHub's runners are outside the allowed countries, so Cloudflare's [country whitelist](../reverse-proxy.md#country-whitelist) has an
exception for them, for the scanner's paths only. If a scan fails with `403 Forbidden` or `You're not authorized to analyze this project`,
look for the request in Cloudflare under **Security** > **Analytics** > **Events** before changing the token.

If the scan fails with `Failed to load global settings: HTTP code 403`, and the blocked request is for the status page's address instead of
SonarQube's, Traefik's router has refused the token and redirected the scanner there. The scanner sends its token as `Bearer` at first, then
as basic auth. Check the router's rule in [`compose/sonarqube.yml`](../../compose/sonarqube.yml), and that the token starts with `squ_`,
`sqp_` or `sqa_`: older ones have no prefix, so they are refused.

## Upgrades

SonarQube must be upgraded one step at a time: check its release notes for the versions that can't be skipped. Its database stays on
PostgreSQL 18, as SonarQube doesn't support 19 yet.

After an upgrade, the log may say:

```log
The database must be manually upgraded. Please backup the database and browse /setup.
```

If so, take a [backup](../backups.md), then open `https://sonarqube.<domain>/setup` and follow the instructions.

## Locked out

If OIDC fails, sign in with the admin password at `http://<main-lan-ip>:4013/?auto-login=false`, from the LAN. The public address sends
password logins to the status page instead, as SonarQube can't turn its own login off and never locks an account. That includes basic auth,
unless the user name starts like a token (`squ_`, `sqp_` or `sqa_`), as scanners send their token that way. So never give a user a name
that starts like one: their password would work on the public address.

To reset that password to `admin`, open the database:

```bash
docker compose exec sonarqube-db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"'
```

Then run this, sign in, and change the password at once:

```sql
update users set crypted_password='100000$t2h8AtNs1AlCHuLobDjHQTn9XppwTIx88UjqUm4s8RsfTuXQHSd/fpFexAnewwPsO6jGFQUv/24DnO55hY6Xew==',
salt='k9x9eN127/3e/hf38iNiKwVfaVk=',
hash_method='PBKDF2',
reset_password='true',
user_local='true'
where login='admin';
```

## Troubleshooting

- `Unable to access 'path.data' (/opt/sonarqube/data/es8)`: the storage has the wrong owner. Repeat step 1 of the setup.
- `max virtual memory areas vm.max_map_count [65530] is too low`: repeat step 2.
