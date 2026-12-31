# Deployment topology

Load this when: adding/moving a service between hosts, touching `traefik-kop`/`traefik.yml`'s Redis
provider, or orienting yourself in the repo layout for the first time.

## Three hosts, three compose files

Each root compose file is just an `include:` list of per-service files from `compose/`:

- **`docker-compose.yml`** — the main host (`MAIN_HOST_IP`). Runs most media/app services (the `*arr` suite,
  Emby, Navidrome, AudiobookShelf, RomM, Tandoor, Homebox, ...) plus `traefik-kop`, which registers this
  host's containers into Traefik *without running Traefik itself*.
- **`docker-compose-ser.yml`** — the reverse-proxy host (`REVERSE_PROXY_HOST_IP`). Runs `traefik` and its
  Redis (Valkey) provider, `authelia` + `lldap` (SSO/identity), and LAN-only tooling (Dozzle, Homarr,
  Speedtest Watcher, Apprise, and the LANCensus network scanner, which must be on the LAN it scans). Dozzle's
  hub lives here but reads no socket: a Dozzle agent runs on every host (`dozzle-agent-ser` here,
  `compose/dozzle-agent.yml` on Main, `compose/dozzle-agent-oracle.yml` on Oracle) and the hub connects to each
  on 7007. Beszel's hub is here too, but its agents connect to it, so they publish no port
  (`beszel-agent-ser` here, over Docker's network; `compose/beszel-agent.yml` on Main and a DSM package on the NAS,
  through `dash.<domain>`).
- **`docker-compose-oracle.yml`** — a separate, minimal Traefik instance plus Uptime Kuma (and a Dozzle agent) on
  an Oracle Cloud VPS, deliberately outside the home network. Its purpose: serve `monitor.${DOMAIN_NAME}` as a status page
  that's still reachable if the home internet connection (or the SER host itself) goes down — monitoring
  that lives on the thing being monitored is useless exactly when you need it. It shares
  SER's `config_tls.yml`, `config_certs.yml` and its `rate-limit`/`secure-headers` middlewares, but nothing else —
  don't assume config parity
  between `docker/traefik/config/traefik.yml` and `docker/traefik/config/traefik-oracle.yml`. Unlike Main/SER,
  Oracle's Traefik has **no Docker socket and no Docker provider**: routes for Oracle services are written as
  files in `docker/traefik/config/dynamic_configs_oracle/`, and Traefik labels on Oracle containers are ignored.

`docker-compose-test.yml` is a deliberate staging area: a place to try out a new service before it earns a
real `compose/*.yml` entry and gets folded into version control. Gitignored, not part of the deployed
topology — if you find something there, it's an in-progress experiment, not dead code.

## Which checkout this is

This repo is always worked on in Main's own checkout, the one its containers run from (the ai-sandbox mounts it). So:

- **Main never needs a push or `git pull`.** An edit is there as soon as it's saved, committed or not, and the next
  `docker compose up -d <service>` deploys it. Leave both out of any steps for Main.
- **Don't leave a half-finished edit** to a compose or config file: a restart or `up` on Main could pick it up. If a backup has to come
  before a change, ask for it before editing.
- **SER and Oracle have checkouts of their own**, so a change for them still has to be pushed, then pulled there.

## How cross-host routing works

One Traefik instance (on the SER host) serves routes for containers running on a *different* host (Main).
The mechanism:

1. `traefik-kop` runs on the Main host, reads that host's container labels locally (through its read-only socket proxy),
   and writes routing config to Redis.
2. `traefik`'s Redis (Valkey) provider, on the SER host, reads that config and merges it with the routes from
   containers on its own host.

`compose/traefik.yml`'s `traefik-provider` service is that Redis instance. `traefik` reads it on the plain port
`6379` over the `traefik` Docker network, and only its mutual TLS port `6380` is published, bound to
`REVERSE_PROXY_HOST_IP` (not `0.0.0.0`), because `traefik-kop` on Main needs to reach it over the LAN. That port needs
a client certificate from the provider's private CA as well as the `requirepass` password ("Valkey
(traefik-provider) authentication" in `doc/reverse-proxy.md`). `compose/traefik-kop.yml` is the client side: `BIND_IP` is the Main host's own
IP, `REDIS_ADDR` points back at SER's `6380`.

Practical implication: when adding a labelled service to `docker-compose.yml` (Main host), nothing extra is
needed for Traefik to pick it up — but the routing decision, TLS termination, and Authelia forward-auth all
happen on a host the container itself never runs on. If a router isn't showing up, check `traefik-kop`'s
health/logs on Main before assuming the label is wrong.

## Repo layout

- `compose/<service>.yml` — one file per service (or tightly-coupled group, e.g. `servarr.yml` bundles the
  `*arr` apps). Included by exactly one of the three root compose files.
- `docker/<service>/config/` — static config mounted read-only into containers (Traefik dynamic configs,
  Authelia's `configuration.yml`, etc).
- `storage/` — bind-mounted, per-service persistent data (`../storage/<service>/...` from each compose file).
  Gitignored; never commit it or treat it as source. `-db`/`-cache` suffixed dirs back internal-network-only
  services.
- `env/` — per-include env files: gitignored `*.env` beside each tracked `*.env.template`, plus `env/secrets/` (one
  secret per file, beside its `.template`); see `secrets-and-env.md`.
- `doc/` — the documentation: a page per app in `doc/apps/`, `backups.md`, `database-upgrades.md`, `reverse-proxy.md` and
  `TODO.md`; also the architecture diagram (`homelab.drawio`/`.png`) and the markdownlint config.
- `.claude/` — AI-facing material: `CLAUDE.md` (index), `reference/` (this directory), `security-register.md`
  (live security backlog).
- `ai-sandbox/` (git submodule) + `ai-sandbox-configuration/` (repo root, not under `.claude/`) — a disposable
  Docker sandbox for running Claude Code itself against this repo with `--dangerously-skip-permissions`. It's
  tooling for working on the repo, not part of the deployed stack; see `ai-sandbox/README.md`.
- `code-quality-config/` (git submodule) + `code-quality-config-overrides/` — the shared linters and version updater, and this repo's settings
  for them. `.github/scripts/update_dependency_versions.sh` bumps the tooling only — never `compose/`, `docker/` or `docker-compose*.yml`.

For the actual service catalogue, auth-integration tables (forward-auth / OIDC / none, and 1FA vs
2FA, per app), and backup/DB-upgrade runbooks, see `README.md` and `doc/` — this doc is about structure, not the
service list.
