# qBittorrent

<img src="../../logos/qbittorrent.png" alt="qBittorrent logo" width="64">

The torrent client. There are two: one in Docker, used by the *arr apps and [Shelfmark](shelfmark.md), and one running natively on Main.

| Item             | Details                                                                                      |
|------------------|----------------------------------------------------------------------------------------------|
| **Host**         | Main                                                                                         |
| **Address**      | `qbittorrent.<domain>` (Docker, LAN port `9000`), `torrent.<domain>` (native, `TORRENT_URL`) |
| **Compose file** | [`compose/qbittorrent.yml`](../../compose/qbittorrent.yml)                                   |
| **Sign-in**      | Forward-auth, 2FA (`qbittorrent_admins`), `nzb360` 1FA                                       |
| **Data**         | `storage/qbittorrent/` (Docker); downloads on the NAS                                        |
| **Backup**       | [Full backup](../backups.md#full-backups)                                                    |
| **Upstream**     | [qbittorrent/qBittorrent](https://github.com/qbittorrent/qBittorrent)                        |

## Sign-in

Authelia is the only login through the public hostnames. Both qBittorrents skip their own login for requests from SER's IP address,
which is where Traefik connects from. Everything else still needs qBittorrent's password or its API key: the Web UI port on the LAN, and
the apps that connect directly ([Integrations](#integrations)).

This has two consequences:

- Anything else on SER that can reach Main's Web UI ports skips qBittorrent's login too.
- Both routers must keep the `authelia-forward-auth-basic@file` middleware. Without it, the public hostnames would have no login at
  all. The native one's router is `docker/traefik/config/dynamic_configs/service_torrent.yml`.

That middleware also accepts basic auth, for [nzb360](nzb360.md), which can't use Authelia's login page. Authelia checks the login,
and Traefik removes the header before the request reaches qBittorrent. Only the routers that nzb360 calls use it; every other
forward-auth host takes nothing but Authelia's session cookie.

## Setup

1. In LLDAP, create the `qbittorrent_admins` group, and add yourself and anyone else who should have access.
2. In each qBittorrent's **Web UI** settings:
    - Turn on **Bypass authentication for clients in whitelisted IP subnets**, with SER's LAN IP as a `/32` (e.g.
      `192.168.1.10/32`) and nothing else.
    - Turn off **Bypass authentication for clients on localhost**.
    - Leave **Enable reverse proxy support** off. With it on, qBittorrent checks the visitor's IP instead of SER's, and shows its
      login page again.
    - Turn off **Use UPnP / NAT-PMP to forward the port from my router**. It would ask the router to publish the Web UI directly,
      skipping Cloudflare, Traefik and Authelia.
3. Set up [nzb360](nzb360.md), if it's used.

## Integrations

These use the Docker one, unless it says otherwise:

| App                       | Connects over                 | Signs in with                                 | Its downloads                                              |
|---------------------------|-------------------------------|-----------------------------------------------|------------------------------------------------------------|
| The *arr apps             | The Docker network or the LAN | qBittorrent's username and password           | A category for each app                                    |
| [Shelfmark](shelfmark.md) | The Docker network            | The API key                                   | Categories `books` and `audiobooks`, and tag `shelfmark`   |
| [nzb360](nzb360.md)       | The public hostnames (both)   | Authelia, with its own `nzb360` LLDAP account | None of its own: it's for managing the others from a phone |

The API key is under **Options** > **Web UI**. It gives full access without the password, so treat it as one. After making a new key, or
changing the password, update the apps that use it.

Shelfmark also needs [these download settings](shelfmark.md#qbittorrent).

## Monitoring

qBittorrent has no health endpoint without a login, so Uptime Kuma checks `/images/qbittorrent-tray.svg`, the one path that Authelia
lets through.
