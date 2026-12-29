# Home Theatre

A self-hosted homelab, run with Docker Compose across three hosts: media, downloads, household apps, and the sign-in, proxy and
monitoring that tie them together.

![Architecture diagram](./doc/home_theatre.png)

## Documentation

| Document                                       | What it covers                                                 |
|------------------------------------------------|----------------------------------------------------------------|
| [Apps](#apps)                                  | Every app, each with its own page: setup, sign-in, problems    |
| [Backups](doc/backups.md)                      | Backing up and restoring every host, and the apps' own exports |
| [Database upgrades](doc/database-upgrades.md)  | Moving a database to a new PostgreSQL major version            |
| [Reverse proxy security](doc/reverse-proxy.md) | Certificates, Cloudflare, and the link between the hosts       |
| [TODO list](doc/TODO.md)                       | Planned work, and what has been found out about it so far      |

In every document, `<domain>` is `DOMAIN_NAME` in `env/base.env`.

## Hosts

| Host                   | Compose file                | Role                                                                            |
|------------------------|-----------------------------|---------------------------------------------------------------------------------|
| **Main** (PC)          | `docker-compose.yml`        | Runs most of the apps, and mounts the NAS                                       |
| **SER** (SER Max 5)    | `docker-compose-ser.yml`    | Reverse proxy, sign-in and monitoring tools                                     |
| **Oracle** (cloud VPS) | `docker-compose-oracle.yml` | The status page, outside the home network                                       |
| **NAS** (Synology)     | None                        | Media and data storage, mounted on Main over NFS. DSM signs in through Authelia |

- **Main** has no Traefik of its own: `traefik-kop` publishes its containers' routes to the Traefik on SER.
- **Oracle** has its own Traefik, and doesn't use Authelia, so the status page still works when the home connection or SER is down.

## Apps

### Media

| Logo                                                                      | App                                          | What it does                      | Host | Address                |
|---------------------------------------------------------------------------|----------------------------------------------|-----------------------------------|------|------------------------|
| <img src="logos/audiobookshelf.png" alt="AudioBookShelf logo" width="24"> | [AudioBookShelf](doc/apps/audiobookshelf.md) | Ebooks and audiobooks             | Main | `book.<domain>`        |
| <img src="logos/dispatcharr.png" alt="Dispatcharr logo" width="24">       | [Dispatcharr](doc/apps/dispatcharr.md)       | IPTV channels and guide, for Emby | Main | `dispatcharr.<domain>` |
| <img src="logos/emby.png" alt="Emby logo" width="24">                     | [Emby](doc/apps/emby.md)                     | Films, series, live TV and sport  | Main | `emby.<domain>`        |
| <img src="logos/navidrome.png" alt="Navidrome logo" width="24">           | [Navidrome](doc/apps/navidrome.md)           | Music and podcasts                | Main | `music.<domain>`       |
| <img src="logos/romm.png" alt="RomM logo" width="24">                     | [RomM](doc/apps/romm.md)                     | Games, played in the browser      | Main | `game.<domain>`        |
| <img src="logos/tracearr.png" alt="Tracearr logo" width="24">             | [Tracearr](doc/apps/tracearr.md)             | Emby statistics                   | Main | `tracearr.<domain>`    |
| <img src="logos/tunarr.png" alt="Tunarr logo" width="24">                 | [Tunarr](doc/apps/tunarr.md)                 | Home-made TV channels, for Emby   | Main | LAN only               |

### Downloads

| Logo                                                                | App                                    | What it does                               | Host    | Address                                    |
|---------------------------------------------------------------------|----------------------------------------|--------------------------------------------|---------|--------------------------------------------|
| <img src="logos/bazarr.png" alt="Bazarr logo" width="24">           | [Bazarr](doc/apps/bazarr.md)           | Subtitles, with Whisper to generate them   | Main    | `bazarr.<domain>`                          |
| <img src="logos/doplarr.png" alt="Doplarr logo" width="24">         | [Doplarr](doc/apps/doplarr.md)         | Discord bot for requests                   | Main    | Discord                                    |
| <img src="logos/lidarr.png" alt="Lidarr logo" width="24">           | [Lidarr](doc/apps/lidarr.md)           | Music manager                              | Main    | `lidarr.<domain>`                          |
| <img src="logos/nzb360.png" alt="nzb360 logo" width="24">           | [nzb360](doc/apps/nzb360.md)           | Manages the downloads from a phone         | Android | -                                          |
| <img src="logos/prowlarr.png" alt="Prowlarr logo" width="24">       | [Prowlarr](doc/apps/prowlarr.md)       | Indexer manager                            | Main    | `prowlarr.<domain>`                        |
| <img src="logos/qbittorrent.png" alt="qBittorrent logo" width="24"> | [qBittorrent](doc/apps/qbittorrent.md) | Torrent client (one in Docker, one native) | Main    | `qbittorrent.<domain>`, `torrent.<domain>` |
| <img src="logos/radarr.png" alt="Radarr logo" width="24">           | [Radarr](doc/apps/radarr.md)           | Film manager                               | Main    | `radarr.<domain>`                          |
| <img src="logos/recyclarr.png" alt="Recyclarr logo" width="24">     | [Recyclarr](doc/apps/recyclarr.md)     | Quality settings for Radarr and Sonarr     | Main    | -                                          |
| <img src="logos/shelfmark.png" alt="Shelfmark logo" width="24">     | [Shelfmark](doc/apps/shelfmark.md)     | Ebook and audiobook downloads              | Main    | `shelfmark.<domain>`                       |
| <img src="logos/sonarr.png" alt="Sonarr logo" width="24">           | [Sonarr](doc/apps/sonarr.md)           | Series manager                             | Main    | `sonarr.<domain>`                          |
| <img src="logos/unpackerr.png" alt="Unpackerr logo" width="24">     | [Unpackerr](doc/apps/unpackerr.md)     | Extracts archived downloads                | Main    | -                                          |

### Household

| Logo                                                                | App                                    | What it does                 | Host | Address              |
|---------------------------------------------------------------------|----------------------------------------|------------------------------|------|----------------------|
| <img src="logos/diurnal.png" alt="Diurnal logo" width="24">         | [Diurnal](doc/apps/diurnal.md)         | Private journal              | Main | `diurnal.<domain>`   |
| <img src="logos/filebrowser.png" alt="FileBrowser logo" width="24"> | [FileBrowser](doc/apps/filebrowser.md) | Files on the NAS             | Main | `file.<domain>`      |
| <img src="logos/homarr.png" alt="Homarr logo" width="24">           | [Homarr](doc/apps/homarr.md)           | Home page                    | SER  | `<domain>`           |
| <img src="logos/homebox.png" alt="Homebox logo" width="24">         | [Homebox](doc/apps/homebox.md)         | Inventory of belongings      | Main | `inventory.<domain>` |
| <img src="logos/linkwarden.png" alt="Linkwarden logo" width="24">   | [Linkwarden](doc/apps/linkwarden.md)   | Bookmarks, with saved copies | Main | `bookmark.<domain>`  |
| <img src="logos/ottrbox.png" alt="Ottrbox logo" width="24">         | [Ottrbox](doc/apps/ottrbox.md)         | File sharing by link         | Main | `ftp.<domain>`       |
| <img src="logos/reitti.png" alt="Reitti logo" width="24">           | [Reitti](doc/apps/reitti.md)           | Location history             | Main | `map.<domain>`       |
| <img src="logos/tandoor.png" alt="Tandoor logo" width="24">         | [Tandoor](doc/apps/tandoor.md)         | Recipes and meal plans       | Main | `recipe.<domain>`    |

### Monitoring and tools

| Logo                                                                            | App                                                | What it does                           | Host               | Address              |
|---------------------------------------------------------------------------------|----------------------------------------------------|----------------------------------------|--------------------|----------------------|
| <img src="logos/apprise.png" alt="Apprise logo" width="24">                     | [Apprise](doc/apps/apprise.md)                     | Sends notifications to Discord         | SER                | `apprise.<domain>`   |
| <img src="logos/autokuma.png" alt="AutoKuma logo" width="24">                   | [AutoKuma](doc/apps/autokuma.md)                   | Creates Uptime Kuma's monitors         | Main, SER          | -                    |
| <img src="logos/beszel.png" alt="Beszel logo" width="24">                       | [Beszel](doc/apps/beszel.md)                       | Host status, history and alerts        | SER                | `beszel.<domain>`    |
| <img src="logos/dash.png" alt="Dash logo" width="24">                           | [Dash](doc/apps/dash.md)                           | Server usage                           | Main, SER          | `dash.<domain>`      |
| <img src="logos/dozzle.png" alt="Dozzle logo" width="24">                       | [Dozzle](doc/apps/dozzle.md)                       | Container logs                         | SER, agents on all | `log.<domain>`       |
| <img src="logos/grafana.png" alt="Grafana logo" width="24">                     | [Grafana](doc/apps/grafana.md)                     | Traffic dashboard, with Loki and Alloy | SER                | `access.<domain>`    |
| <img src="logos/lancensus.png" alt="LANCensus logo" width="24">                 | [LANCensus](doc/apps/lancensus.md)                 | Network scanner                        | SER                | `lancensus.<domain>` |
| <img src="logos/sonarqube.png" alt="SonarQube logo" width="24">                 | [SonarQube](doc/apps/sonarqube.md)                 | Code analysis                          | Main               | `sonarqube.<domain>` |
| <img src="logos/speedtest-watcher.png" alt="Speedtest Watcher logo" width="24"> | [Speedtest Watcher](doc/apps/speedtest-watcher.md) | Internet speed history                 | SER                | `speedtest.<domain>` |
| <img src="logos/uptime-kuma.png" alt="Uptime Kuma logo" width="24">             | [Uptime Kuma](doc/apps/uptime-kuma.md)             | Monitoring and status page             | Oracle             | `monitor.<domain>`   |

### Access

| Logo                                                          | App                              | What it does          | Host        | Address            |
|---------------------------------------------------------------|----------------------------------|-----------------------|-------------|--------------------|
| <img src="logos/authelia.png" alt="Authelia logo" width="24"> | [Authelia](doc/apps/authelia.md) | Sign-in for every app | SER         | `auth.<domain>`    |
| <img src="logos/lldap.png" alt="LLDAP logo" width="24">       | [LLDAP](doc/apps/lldap.md)       | Users and groups      | SER         | `lldap.<domain>`   |
| <img src="logos/traefik.png" alt="Traefik logo" width="24">   | [Traefik](doc/apps/traefik.md)   | Reverse proxy         | SER, Oracle | `traefik.<domain>` |

## Authentication

[Authelia](https://www.authelia.com/) is the IdP, with [LLDAP](https://github.com/lldap/lldap) as its user directory.
Each app is limited to its own LLDAP groups, and any hostname Authelia has no rule for is denied. Apps use Authelia in
one of three ways:

- **Forward-auth**: Traefik asks Authelia about every request, so you sign in on Authelia's page before the app loads.
  Most of these apps have no login of their own. *Basic auth* means Authelia also hands the signed-in user to the app.
- **OIDC**: the app signs you in through Authelia (a button, or a redirect straight there). Its own password login is
  turned off, so Authelia's factors can't be skipped.
- **None**: the app keeps its own login and isn't behind Authelia.

**1FA** is a password only. **2FA** also needs a passkey or a TOTP code, which each user registers in Authelia's portal
settings (after a one-time code sent by email). 2FA is for apps where a takeover would be costly (admin and
infrastructure tools); 1FA everywhere else, so family members only need a password.

### Second factor by app

- **2FA for everyone**: Apprise, Bazarr, Beszel, Dash, Dispatcharr, Dozzle, Grafana, Homebox, Radarr, Sonarr,
  Synology DSM, Tracearr, Traefik dashboard (SER)
- **2FA for everyone but the `nzb360` account**: Lidarr, Prowlarr, qBittorrent (both). nzb360 logs in with basic
  auth, which can't do 2FA, so that account alone stays on 1FA ([nzb360](doc/apps/nzb360.md))
- **2FA for admins, 1FA for users**: Diurnal, FileBrowser, Homarr, LANCensus, Ottrbox, Reitti, Shelfmark, SonarQube
- **1FA**: AudioBookShelf, Linkwarden, Navidrome, RomM, Speedtest Watcher, Tandoor
- **Not behind Authelia**: Emby, LLDAP, Uptime Kuma, Traefik dashboard (Oracle)

### Sign-in by app

| App                        | Host       | Authelia                 | Factor                | Notes                                                                                           |
|----------------------------|------------|--------------------------|-----------------------|-------------------------------------------------------------------------------------------------|
| Apprise                    | SER        | Forward-auth             | 2FA                   | `POST /notify/<key>` is open, for the apps that send notifications                              |
| AudioBookShelf             | Main       | OIDC                     | 1FA                   |                                                                                                 |
| Bazarr                     | Main       | Forward-auth             | 2FA                   | `/api` is open: only Bazarr's API key protects it                                               |
| Beszel                     | SER        | Forward-auth and OIDC    | 2FA                   | `/api/health` is open; see [Beszel](doc/apps/beszel.md)                                         |
| Dash                       | Main + SER | Forward-auth             | 2FA                   | `/main/info` and `/ser/info` are open                                                           |
| Dispatcharr                | Main       | Forward-auth, basic auth | 2FA                   | Once **Reverse Proxy Auth** is on; see [Dispatcharr](doc/apps/dispatcharr.md)                   |
| Diurnal                    | Main       | OIDC                     | Admins 2FA, users 1FA |                                                                                                 |
| Dozzle                     | SER        | OIDC                     | 2FA                   |                                                                                                 |
| Emby                       | Main       | None                     | -                     | Its own login only, checked against LLDAP by its LDAP plugin (LDAPS, SER `6360`)                |
| FileBrowser                | Main       | OIDC                     | Admins 2FA, users 1FA | Public shares don't go through Authelia                                                         |
| Grafana                    | SER        | OIDC                     | 2FA                   |                                                                                                 |
| Homarr                     | SER        | OIDC                     | Admins 2FA, users 1FA |                                                                                                 |
| Homebox                    | Main       | OIDC                     | 2FA                   |                                                                                                 |
| LANCensus                  | SER        | OIDC                     | Admins 2FA, users 1FA | Its password login is off; see [LANCensus](doc/apps/lancensus.md)                               |
| Lidarr, Prowlarr           | Main       | Forward-auth             | 2FA, `nzb360` 1FA     | `/api` also takes the `nzb360` account's basic auth; see [nzb360](doc/apps/nzb360.md)           |
| Linkwarden                 | Main       | OIDC                     | 1FA                   |                                                                                                 |
| LLDAP                      | SER        | None                     | -                     | Its own login only: Authelia needs LLDAP to sign anyone in                                      |
| Navidrome                  | Main       | Forward-auth, basic auth | 1FA                   | The Subsonic API (`/rest/*`) is open, for apps, which use Navidrome's login                     |
| Ottrbox                    | Main       | OIDC                     | Admins 2FA, users 1FA |                                                                                                 |
| qBittorrent (both)         | Main       | Forward-auth             | 2FA, `nzb360` 1FA     | nzb360 signs in with basic auth, which can't do 2FA; see [qBittorrent](doc/apps/qbittorrent.md) |
| Radarr, Sonarr             | Main       | OIDC (a single user)     | 2FA                   | The API is protected by the app's API key                                                       |
| Reitti                     | Main       | OIDC                     | Admins 2FA, users 1FA | Local login is off; API tokens (e.g. OwnTracks) still work                                      |
| RomM                       | Main       | OIDC                     | 1FA                   |                                                                                                 |
| Shelfmark                  | Main       | OIDC                     | Admins 2FA, users 1FA | Local login is off                                                                              |
| SonarQube                  | Main       | OIDC                     | Admins 2FA, users 1FA | Local login works on the LAN port only; see [SonarQube](doc/apps/sonarqube.md)                  |
| Speedtest Watcher          | SER        | OIDC                     | 1FA                   |                                                                                                 |
| Synology DSM               | NAS        | Forward-auth, then OIDC  | 2FA                   | By IP address, DSM's own login; see [Synology DSM](doc/reverse-proxy.md#synology-dsm)           |
| Tandoor                    | Main       | OIDC                     | 1FA                   |                                                                                                 |
| Tracearr                   | Main       | OIDC                     | 2FA                   | Set to single sign-on only in its settings                                                      |
| Traefik dashboard (SER)    | SER        | Forward-auth             | 2FA                   | `/ping` has its own router, without Authelia                                                    |
| Traefik dashboard (Oracle) | Oracle     | None                     | -                     | No login at all                                                                                 |
| Uptime Kuma                | Oracle     | None                     | -                     | Its own login only: it has to work when the SER Max 5 is down                                   |

## Setting up a host

1. Clone the repository, with Docker and its Compose plugin installed.
2. The host's root compose file lists the env files that it needs. Copy each one's template to the same name without `.template`, and
   fill it in:

    ```bash
    cp env/base.env.template env/base.env
    ```

    Don't keep a `.env` file in the root directory: it would override all of these.
3. Create the secrets that its apps need in `env/secrets/`. Each has a `.template` beside it.
4. Do the host setup of each app. It's in the comment above the `user:` line in its compose file, and gives the storage directories
   and secrets to the container's user. Without it, the container can't read them.
5. On SER and Oracle, fetch the certificates that Traefik needs ([Reverse proxy security](doc/reverse-proxy.md)). On Main, mount the
   NAS as described in `env/shared/media-paths.env.template`.
6. Start everything, with the host's compose file:

    ```bash
    docker compose -f docker-compose-ser.yml up -d --wait
    ```

To rebuild a host from a backup, restore its env files and secrets first ([Backups](doc/backups.md#restoring)).

## Repository layout

| Path              | Contents                                                                                                |
|-------------------|---------------------------------------------------------------------------------------------------------|
| `compose/`        | One file per app, or group of apps. Each is included by its host's root compose file                    |
| `docker/`         | Configuration files mounted into the containers                                                         |
| `env/`            | Templates for the settings and secrets. The real files are ignored by git                               |
| `storage/`        | The apps' data. Ignored by git                                                                          |
| `scripts/backup/` | The backup and restore scripts                                                                          |
| `doc/`            | These documents, and the diagram's source (`home_theatre.drawio`)                                       |
| `logos/`          | App logos, named after the app's page in `doc/apps/`, plus the site's branding (`site/`) and Emby icons |
| `.claude/`        | Notes and rules for working on the repository with Claude Code, and the security register               |
| `ai-sandbox/`     | The sandbox that Claude Code runs in (a submodule), with its settings in `ai-sandbox-configuration/`    |

Data is kept in bind mounts under `storage/`, not in Docker volumes, unless an image needs one. That keeps it visible on the host, and
lets the backup scripts find it from the compose files alone.
