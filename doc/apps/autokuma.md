# AutoKuma

<img src="../../logos/autokuma.png" alt="AutoKuma logo" width="64">

Creates and updates [Uptime Kuma](uptime-kuma.md)'s monitors from the `kuma.*` labels on the containers. One runs on Main
(`autokuma`) and one on SER (`autokuma-ser`), each for its own host's containers.

| Item             | Details                                                                                                            |
|------------------|--------------------------------------------------------------------------------------------------------------------|
| **Host**         | Main and SER                                                                                                       |
| **Address**      | None                                                                                                               |
| **Compose file** | [`compose/autokuma.yml`](../../compose/autokuma.yml), [`compose/autokuma-ser.yml`](../../compose/autokuma-ser.yml) |
| **Sign-in**      | None                                                                                                               |
| **Data**         | `storage/autokuma/`, `storage/autokuma-ser/`                                                                       |
| **Backup**       | [Full backup](../backups.md#full-backups)                                                                          |
| **Upstream**     | [BigBoot/AutoKuma](https://github.com/BigBoot/AutoKuma)                                                            |

## Behaviour to know about

- It syncs once an hour. A new or changed label doesn't reach Uptime Kuma while it's stopped.
- It never deletes a monitor (`AUTOKUMA__ON_DELETE` is `keep`), so remove a retired service's monitor in Uptime Kuma by hand.
- Each app is checked every 5 minutes, as most log every check. Emby, Navidrome, AudioBookShelf, Tandoor, Authelia and Traefik are checked
  every minute, through their own `kuma.<app>.http.interval` label. After a failed check, it retries 5 times, a minute apart, before
  it alerts. Emby retries 3 times, and Apprise's retries are 6 minutes apart, so it alerts after 30 to 35 minutes.
- Monitors don't follow redirects, as Traefik redirects to the status page when a service is down. A monitored URL must
  return a 200 directly.
- Main's monitors notify through [Apprise](apprise.md). SER's go straight to Discord, as they report that Apprise, SER or the home
  connection is down.
- A new service's monitor must be added by hand to the maintenance windows that the [backup](../backups.md) turns on.
