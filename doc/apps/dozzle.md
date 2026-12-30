# Dozzle

<img src="../../logos/dozzle.png" alt="Dozzle logo" width="64">

Shows the logs of every container on all three hosts, and can start, stop and restart them.

| Item             | Details                                                                                                                                                                                    |
|------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------|
| **Host**         | SER, with an agent on every host                                                                                                                                                           |
| **Address**      | `log.<domain>` (`logs.<domain>` and `dozzle.<domain>` redirect)                                                                                                                            |
| **Compose file** | [`compose/dozzle.yml`](../../compose/dozzle.yml), [`compose/dozzle-agent.yml`](../../compose/dozzle-agent.yml), [`compose/dozzle-agent-oracle.yml`](../../compose/dozzle-agent-oracle.yml) |
| **Sign-in**      | OIDC, 2FA (`dozzle_admins`)                                                                                                                                                                |
| **Data**         | `storage/dozzle/`                                                                                                                                                                          |
| **Backup**       | [Full backup](../backups.md#full-backups)                                                                                                                                                  |
| **Upstream**     | [amir20/dozzle](https://github.com/amir20/dozzle)                                                                                                                                          |

## How it works

Dozzle's UI (the hub, on SER) mounts no Docker socket. Every host runs a Dozzle agent instead (`dozzle-agent-ser` on SER,
`dozzle-agent` on Main and Oracle), which the hub connects to on port 7007. All three agents are in one host group, so the
UI can merge the logs of every host into a single view. Container actions (restart, etc.) are carried out by the agent on
the container's own host.

No agent mounts the socket either: each one reaches Docker through its own socket proxy, which allows logs, stats and
start/stop/restart only. Dozzle's remove, update and disk "Clean up" actions therefore fail, the host cards show no
load, disk or reclaimable figures, volume sizes are missing (and container sizes on SER, whose `zfs` storage driver
Dozzle won't size), and image update checks are off (`DOZZLE_IMAGE_CHECK_MODE`). Dozzle doesn't support agents behind a
proxy, so check logs, stats and a restart after every Dozzle upgrade (`.claude/reference/compose-hardening.md`, "Docker
socket access").

## Setup

The hub and agents only trust one shared certificate. Never rely on Dozzle's built-in one, which is the same in every
install. Generate it once, from the repo root on SER:

```shell
mkdir -p docker/dozzle/certs
docker run --rm -v "${PWD}/docker/dozzle/certs":/out amir20/dozzle:v11.6.2-alpine generate-certs \
  --cert-out /out/dozzle_cert.pem --key-out /out/dozzle_key.pem
```

- Copy both files to `docker/dozzle/certs/` in the repo on Main and Oracle (`certs/` is gitignored).
- On every host, run the key permission step documented above the `user:` line of its Dozzle compose file.
- In the Oracle Cloud console, add an ingress rule to the instance's security list allowing TCP 7007 **only** from the
  home network's public IP.
- Restart the hub and all agents together whenever the certificate changes.
