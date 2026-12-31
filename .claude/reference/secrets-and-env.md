# Secrets & environment variables

Load this when: adding a new configurable value, adding a new service that needs credentials, or touching any
`env/*.env.template`.

## Layout: `env/`

Values come from small env files under `env/`, one set per included compose file, not from a single `.env`:

- `env/base.env`: values every compose file on every host may use (user/group IDs, `DOMAIN_NAME`, `TIMEZONE`, the
  three host IPs, `DOCKER_SOCKET`, `DOCKER_GID`, plus `HOST_USERNAME`, which only the personal-info guard reads).
- `env/<name>.env`: values used by exactly one `compose/<name>.yml` (e.g. `env/tandoor.env`). A compose file
  that needs nothing beyond base and shared values has no file of its own.
- `env/shared/<topic>.env`: values needed by more than one compose file, named for what they hold
  (`traefik-provider`, `lldap-admin`, `uptime-kuma-login`, `uptime-kuma-port`, `media-paths`). Each user lists
  the shared file, so a value lives in one place and no compose file sees another app's unrelated secrets.
- `env/secrets/<name>`: one secret value per file, for a Compose `file:` secret (see "Keeping secrets out of
  `docker inspect`" below). For `read_only` services, which can't take an `environment:` secret: today LLDAP's admin
  password, JWT secret and key seed, Authelia's own secrets (`authelia_*`, its LDAP bind account's password included), and the Traefik
  provider password (read by `traefik` and `traefik-provider` on SER), and LANCensus's DB password, Homebox API key and OIDC client
  secret (`lancensus_*`, read by `lancensus` and `lancensus-db` on SER), and Grafana's admin password, OIDC client secret and
  MaxMind license key (`grafana_*`, read by `grafana` and `grafana-geoip` on SER). Other services use them too, by the rule below: AutoKuma, Beszel's agent,
  Dozzle and Homarr on SER, and AutoKuma, Bazarr, Beszel's agent, Diurnal, Navidrome, Radarr, Recyclarr, Reitti, RomM, Shelfmark, SonarQube, Sonarr, Tandoor, Tracearr and Unpackerr on Main (`<app>_*`). Each real file is gitignored beside its
  `<name>.template`; create it owner-only (`umask 077`), then give it to the container's user with the commands above
  that service's `user:` line, and a trailing newline is fine (Authelia, LLDAP, Postgres's `_FILE` and the Valkey
  `$(cat ...)` wrappers all drop it). The exception is linuxserver's `FILE__*`, which keeps it: write `romm_streaming_broker_secret`,
  `radarr_oidc_client_secret` and `sonarr_oidc_client_secret` without one (`openssl rand -hex 32 | tr -d '\n'`).
  It also holds the Traefik provider's mutual TLS files (`traefik_provider_{ca,server,client}.{crt,key}`), which are
  bind-mounted rather than used as secrets and have no `.template`: they are
  generated (and re-issued with `--reissue`) by `docker/traefik/scripts/issue-provider-certs.sh` on Main; "Valkey
  (traefik-provider) authentication" in `doc/reverse-proxy.md` has the steps and the expiry date (2036-12-18).
  LLDAP's LDAPS certificate and key (`lldap_ldaps.{crt,key}`, on SER, for Emby) have no `.template` either: the
  commands above `lldap`'s `user:` line generate them.

One file belongs to no compose file: `env/backup.env` (with `env/secrets/restic_password`), read only by
`scripts/backup/` on Main (`doc/backups.md`). It is sourced as bash, so it can hold arrays.

Each root compose file wires them up per include, with Compose's own `include:` → `env_file:`
([docs](https://docs.docker.com/reference/compose-file/include/)):

```yaml
include:
  - path: ./compose/tandoor.yml
    env_file: [ ./env/base.env, ./env/tandoor.env ]
```

A compose file is interpolated only from the files listed with it, so `${ROMM_DB_PASSWORD}` in
`compose/tandoor.yml` is simply unset. A listed file that doesn't exist makes `docker compose` fail at once,
naming the file. Each host only needs `base.env` plus the files its own root compose file lists; Oracle, for
example, holds no home-network secrets.

Rules:

- **Never keep a root `.env` as well.** Compose applies it to *every* include, and its values override the
  `env_file:` ones, which silently undoes the isolation.
- Each real `env/**/*.env` file is gitignored. Its tracked `<file>.env.template` sits beside it and is the source of
  truth for which variables exist, with placeholder values and comments on format or where to get a real value. Set
  up a host by copying each template its root compose file lists to the same name without `.template`.
- A new variable goes in the file for the one compose file that uses it. If a second compose file starts using
  it, move it to an `env/shared/` file and list that file for both includes. Don't list another app's own file.
- A new compose file needs its include entry with an `env_file:` list (at least `./env/base.env`).
- Load a host's values into a shell (for runbooks that use `${...}`) with
  `for f in env/*.env env/shared/*.env; do source "${f}"; done` from the repo root.
- OIDC client IDs are written inline in each compose file, not as variables: they aren't secret, as Authelia's
  `configuration.yml` has them too. Each must match its client there. Client secrets still go in env or secret files.
- AutoKuma monitor URLs are written inline in each compose file (`https://<sub>.${DOMAIN_NAME}/...`), not as
  variables: see "Monitoring labels" in `reverse-proxy-and-auth.md`.

## Required-variable guard pattern

Compose files use `${VAR:?[service] message}` (not a plain `${VAR}`) for anything that must be set:

```yaml
POSTGRES_DB: "${TANDOOR_DB_NAME:?[tandoor-db] Database name missing}"
```

This fails `docker compose up` fast with a clear error instead of starting the container misconfigured
(e.g. Postgres with the wrong database name). Follow this pattern for any new required variable — the `[service]`
prefix matters when several services fail at once. Secrets go in files instead, where the app allows it (next
section). Variables with a sensible default use `${VAR:-default}` instead (e.g. `AUTHELIA_INTERNAL_PORT:-9091`).

## Keeping secrets out of `docker inspect` / process listings

**The rule (owner, 2026-12-28): every secret of a new or updated service goes through the app's `*_FILE` variable wherever it has one.**
A secret is any password, key, token, client secret, or URL containing one. Use another option only if no `*_FILE` variable exists.
"Updated" includes an image bump: check then whether the new version has gained one, and move the secrets it covers.

1. **Check for one** in the docs and the source at the pinned version, the image's entrypoint script included: some images take the
   suffix on any variable without documenting it well. Names vary: `*_FILE`, Grafana's `GF_*__FILE`, linuxserver's `FILE__*`.
2. **If it exists**, use it with a Compose `file:` secret from `env/secrets/<name>` (below), mounted only into the containers that need it.
   For a database, move the app's copy of the password and the `-db` service's `POSTGRES_PASSWORD_FILE` together.
3. **If it doesn't**, use another documented way to read the secret from a file (such as Unpackerr's `filepath:` values, or a config
   file holding only the secrets, mounted with the secret's `target:`, as for AutoKuma, Navidrome, Recyclarr and SonarQube), and only then a plain `environment:` value with the `:?` guard above. Say in a comment beside it that the app has no file
   option, and in which version that was checked.

An existing service that doesn't follow this yet is in `doc/TODO.md` ("Secrets from files"), with what each app supports: update that
list when one moves.

`environment:` values are visible via `docker inspect`, `/proc/<pid>/environ`, and crash dumps. The patterns in this repo that
avoid that:

- **Redis/Valkey password indirection** (`compose/traefik.yml`): the static Traefik config file carries a
  `__REDIS_PASSWORD__` placeholder; at container start, a shell command substitutes the real value from a
  secret file into a copy of the config written to tmpfs (`/tmp`, never disk), using `$$` so the substitution
  happens in the *container's* shell rather than being expanded by Compose (which would put the secret in the
  command string itself, visible via `docker inspect`).
- **Compose secrets with an `environment:` source** (no service uses it today; Authelia did until 2026-12-23): a
  top-level `secrets:` entry names the variable (`environment: "SOME_SECRET"`), and the service lists it with
  `uid`/`gid`/`mode: 0o400` matching its `user:`. Compose copies the value into the container as
  `/run/secrets/<name>` during `docker compose up`, and the app reads it through its documented `*_FILE` variable. The
  value still lives only in the include's `env_file:` files, so there is no extra secret file to manage, and an unset
  variable stops `docker compose up` with an error naming it
  ([docs](https://docs.docker.com/reference/compose-file/container-spec/)). Fine for a service that isn't `read_only`;
  otherwise use a `file:` source.
- **Compose secrets with a `file:` source, for `read_only` services** (`compose/lldap.yml`, `compose/authelia.yml`):
  Compose refuses `environment:` secrets on a `read_only: true` service ("`file` is the sole supported option"), as it
  can't copy into a read-only filesystem. A `file:` secret is a bind mount of `env/secrets/<name>` instead, which
  ignores `uid`/`gid`/`mode`: the host file's own owner and mode apply, so it must be readable by the container's user.
  A secret read by several containers is simplest when they share one UID, as a stack does (one ID per stack,
  `compose-hardening.md`): Authelia, its DB and its cache all run as `2001`. One read by containers on different UIDs
  needs a group (owned by one container's user, group of the other, mode `440`), but first ask whether the second
  container should hold that secret at all: Authelia read LLDAP's admin password this way until it got a bind account of
  its own (2026-12-23). The app
  reads each through its `*_FILE` variable (Authelia's `AUTHELIA_*_FILE`, Postgres's `POSTGRES_PASSWORD_FILE`, Grafana's
  `GF_*__FILE` with two underscores).
  Authelia refuses to start if a secret is set in `configuration.yml` as well as through its `_FILE` variable, so its
  config leaves those keys out.
- **Config file written to tmpfs, for apps with no `*_FILE` option** (`authelia-cache`, `traefik-provider`): Valkey
  can only take its password from its command line or a config file, so its `command:` writes `/tmp/valkey.conf` from
  the secret (`umask 077`) and then runs the image's own `docker-entrypoint.sh` with it. The same idea as the Traefik
  indirection above, but reading a secret file rather than an environment variable.
- **Secret file read by the container's shell, for apps that only take environment variables** (`shelfmark`): `command:` sets the
  variable from the file (`$$(cat ...)`) and then `exec`s the image's own command. The value is in the process's environment, but not in
  `docker inspect`.
- **Secret in a Traefik dynamic config** (`adguard_home_password`): those files can read environment variables but not other files, so
  Traefik's `command:` exports the value from the secret file before it `exec`s Traefik. Its dashboard shows the value, to `traefik_admins`.
- **Directory of secret files, for Spring Boot apps with no `*_FILE` option** (`reitti`): `SPRING_CONFIG_IMPORT: "configtree:/run/secrets/"`
  makes Spring read each file there as a setting named after the file, so each secret's `target:` is the name of the variable it replaces.
  A trailing newline is dropped. The variable itself must not be set too, as it wins over the file.
- **What's not done, on purpose**: LLDAP's DB password stays inside `LLDAP_DATABASE_URL`, an accepted risk
  (`.claude/security-register.md`, accepted risk 11). Other stacks still pass DB
  passwords as plain `environment:` values: the rule above applies when one is next updated.

## User/group IDs

Each app has its own hard-coded UID (same on every host), not an env variable — see "Container user IDs" in
`compose-hardening.md` for the convention and ID list. A container that genuinely needs root gets `user: "0:0"`, with the reason
in a comment next to it. Docker API access is not a reason: use a socket proxy ("Docker socket access" in `compose-hardening.md`).

## Directory mount variables

Host media/data directories (`MOVIE_DIRECTORY`, `MUSIC_DIRECTORY`, `TV_SHOWS_DIRECTORY`, etc.) are defined
once in `env/shared/media-paths.env` and referenced from whichever compose file needs them, rather than hardcoding
paths per service; list that file for any include that uses one. When adding a service that needs a new category
of host directory, add the variable to `env/shared/media-paths.env.template` with a comment describing the expected
structure (see `ROM_GAMES_AND_BIOS_PARENT_DIRECTORY` for an example of documenting an expected sub-layout).
