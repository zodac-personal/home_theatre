#!/usr/bin/env python3
"""Checks every service in the root compose files against the hardening baseline.

The baseline is the checklist in .claude/reference/compose-hardening.md: a pinned image tag, `cap_drop: ALL`,
`no-new-privileges`, cpu/memory/pids limits, json-file logging with rotation, a tmpfs /tmp, a non-root user and a
healthcheck, plus a read-only root filesystem and nothing that weakens the container's isolation: added capabilities,
`privileged`, the host's namespaces, devices, an unconfined security profile, a port open on every interface, or the
Docker socket outside a read-only socket proxy. A service that misses a check needs an entry in EXCEPTIONS below, with
the reason, so a new gap fails CI and a known one stays written down. An exception that's no longer needed fails too, so the list can't go stale.

Runs `docker compose config` on each root file, so includes, anchors and variables are resolved first. The env files
must exist: CI copies each env/**/*.template to its real name first (see .github/workflows/compose.yml).

Usage: check_compose_baseline.py [compose file ...]  (defaults to the three root compose files)
"""

import json
import posixpath
import subprocess
import sys

ROOT_COMPOSE_FILES = ["docker-compose.yml", "docker-compose-ser.yml", "docker-compose-oracle.yml"]

# Tags that move: a pinned image needs a version in its tag
FLOATING_TAGS = {"latest", "stable", "nightly", "develop", "dev", "edge", "main", "master", "rolling"}

# The only images that may mount the Docker socket (.claude/reference/compose-hardening.md, "Docker socket access")
SOCKET_PROXY_IMAGES = {"linuxserver/socket-proxy", "hectorm/cetusguard"}
SOCKET_PATHS = ("/run/docker.sock", "/var/run/docker.sock")

HOST_STEP = "read_only needs a config file created on the host, which the owner doesn't want"
ROOT_INIT = "its init starts as root, chowns its folders, then drops to its own user"
INIT_SIGNALS = "its init is root and its app isn't, so without it a stop never reaches the app"
GPU = "hardware transcoding or rendering"

# Service name -> {check: reason}. Keep the reasons in step with the comments beside each service's config. A capability,
# port, device or namespace is a check of its own ('cap_add:NET_RAW'), so allowing one doesn't allow another. For a
# service name that several hosts use, '<compose file>:<service>' is only for that host's.
EXCEPTIONS = {
    # Healthcheck: these rely on their image's own HEALTHCHECK, which `docker compose config` can't see
    # (list in .claude/reference/compose-hardening.md, "Healthcheck")
    **{
        name: {"healthcheck": "uses the image's own HEALTHCHECK"}
        for name in [
            "diurnal", "filebrowser", "grafana-geoip", "homebox", "linkwarden", "lldap",
            "reitti-tile-cache", "shelfmark", "uptime-kuma", "whisper",
        ]
    },
    "adguard-home": {"cap_add:NET_BIND_SERVICE": "its binary has the capability set, for port 53, and doesn't start without it"},
    # Read-only root filesystem
    "tandoor": {"read_only": HOST_STEP},
    "dispatcharr": {
        "read_only": "its entrypoint rewrites /etc/passwd and other files in /etc at every start",
        **{f"cap_add:{cap}": ROOT_INIT for cap in ["CHOWN", "DAC_OVERRIDE", "FOWNER", "SETGID", "SETUID"]},
    },
    "emby": {
        "cap_add:KILL": INIT_SIGNALS,
        "cap_add:SETGID": ROOT_INIT,
        "cap_add:SETUID": ROOT_INIT,
        "device:/dev/dri": GPU,
    },
    "homarr": {
        "read_only": HOST_STEP,
        **{f"cap_add:{cap}": ROOT_INIT for cap in ["CHOWN", "SETGID", "SETUID"]},
    },
    **{
        name: {
            "read_only": "its init applies HARDEN_DESKTOP by changing files in the image",
            "cap_add:KILL": INIT_SIGNALS,
            "device:/dev/dri": GPU,
            **{f"cap_add:{cap}": ROOT_INIT for cap in ["CHOWN", "DAC_OVERRIDE", "FOWNER", "SETGID", "SETUID"]},
        }
        for name in ["romm-webstation", "romm-webstation-retro"]
    },
    "tunarr": {"device:/dev/dri": GPU},
    "beszel-agent-ser": {"device:/dev/zfs": "reads the ZFS pool's figures"},
    "lancensus": {
        "healthcheck": "uses the image's own HEALTHCHECK",
        "cap_add:NET_RAW": "sends ARP scans",
        "network_mode:host": "its ARP scans need SER's LAN interface",
    },
    # Ports open on every interface
    "traefik": {"port:443": "the public entrypoint; needs Cloudflare's client certificate"},
    "docker-compose-oracle.yml:traefik-oracle": {
        "port:443": "the public entrypoint; needs Cloudflare's client certificate",
        "port:5555": "read-only dashboard (security register #1)",
    },
    "docker-compose-oracle.yml:dozzle-agent": {"port:7007": "limited by Oracle's security list and mutual TLS (security register #8)"},
}


def resolved_config(compose_file):
    result = subprocess.run(
        ["docker", "compose", "-f", compose_file, "config", "--format", "json"],
        capture_output=True, text=True, check=False,
    )
    if result.returncode != 0:
        sys.exit(f"{compose_file}: 'docker compose config' failed:\n{result.stderr}")
    return json.loads(result.stdout)


def image_tag(image):
    name = image.split("@", 1)[0]
    last = name.rsplit("/", 1)[-1]
    return last.rsplit(":", 1)[1] if ":" in last else ""


def runs_as_root(user):
    return user.split(":", 1)[0] in ("0", "root")


def mounts_docker_socket(volume):
    """Whether a bind mount is the Docker socket, or a host directory that holds it."""
    if volume.get("type") != "bind":
        return False
    source = "/" + posixpath.normpath(volume.get("source") or "").lstrip("/")
    return source.endswith("/docker.sock") or any(path.startswith(source.rstrip("/") + "/") for path in SOCKET_PATHS)


def check_isolation(service, internal_networks):
    """Returns {check: problem} for everything that weakens the container's isolation from its host."""
    problems = {}

    if not service.get("read_only"):
        problems["read_only"] = "no `read_only: true`"
    if service.get("privileged"):
        problems["privileged"] = "is `privileged`"
    for added in service.get("cap_add") or []:
        cap = added.upper().removeprefix("CAP_")
        problems[f"cap_add:{cap}"] = f"adds the {cap} capability"
    for key in ("network_mode", "pid", "ipc", "uts", "userns_mode", "cgroup"):
        value = str(service.get(key) or "")
        if value == "host" or value.startswith("container:"):
            problems[f"{key}:{value}"] = f"shares a namespace (`{key}: {value}`)"
    for option in service.get("security_opt") or []:
        if "unconfined" in option or option in ("label:disable", "label=disable"):
            problems[f"security_opt:{option}"] = f"turns a security profile off (`{option}`)"
    for device in service.get("devices") or []:
        source = device["source"] if isinstance(device, dict) else device.split(":", 1)[0]
        problems[f"device:{source}"] = f"uses the host's {source}"
    for rule in service.get("device_cgroup_rules") or []:
        problems[f"device_cgroup_rule:{rule}"] = f"has a device rule (`{rule}`)"
    for port in service.get("ports") or []:
        if port.get("host_ip", "") in ("", "0.0.0.0", "::"):  # ruff: ignore[hardcoded-bind-all-interfaces] looks for it, binds nothing
            published = port.get("published") or "random"
            problems[f"port:{published}"] = f"publishes port {published} on every interface, not on one host IP"

    socket_mounts = [v for v in service.get("volumes") or [] if mounts_docker_socket(v)]
    if socket_mounts:
        image = service.get("image", "").split("@", 1)[0].rsplit(":", 1)[0]
        environment = service.get("environment") or {}
        if image not in SOCKET_PROXY_IMAGES:
            problems["docker_socket"] = "mounts the Docker socket (or a folder holding it), and isn't a socket proxy"
        elif not all(v.get("read_only") for v in socket_mounts):
            problems["docker_socket"] = "mounts the Docker socket without `:ro`"
        elif str(environment.get("POST") or "0") != "0":
            problems["docker_socket"] = "is a socket proxy that allows changes (`POST`)"
        elif service.get("ports") or not service.get("networks") or set(service["networks"]) - internal_networks:
            problems["docker_socket"] = "is a socket proxy reachable from outside an `internal: true` network"

    return problems


def check_service(service, internal_networks):
    """Returns {check: problem} for every baseline check the service misses."""
    problems = check_isolation(service, internal_networks)

    tag = image_tag(service.get("image", ""))
    if not tag or tag in FLOATING_TAGS or not any(c.isdigit() for c in tag):
        problems["image"] = f"image '{service.get('image', '')}' isn't pinned to a version"

    if "ALL" not in (service.get("cap_drop") or []):
        problems["cap_drop"] = "no `cap_drop: [ALL]`"

    security_opt = service.get("security_opt") or []
    if not {"no-new-privileges=true", "no-new-privileges:true", "no-new-privileges"} & set(security_opt):
        problems["no-new-privileges"] = "no `security_opt: [no-new-privileges=true]`"

    limits = ((service.get("deploy") or {}).get("resources") or {}).get("limits") or {}
    missing_limits = [k for k in ("cpus", "memory", "pids") if not limits.get(k)]
    if missing_limits:
        problems["limits"] = f"no {'/'.join(missing_limits)} limit in deploy.resources.limits"

    logging = service.get("logging") or {}
    options = logging.get("options") or {}
    if logging.get("driver") != "json-file" or "max-size" not in options or "max-file" not in options:
        problems["logging"] = "no json-file logging with max-size and max-file"

    tmpfs = service.get("tmpfs") or []
    tmpfs_volumes = [v for v in service.get("volumes") or [] if v.get("type") == "tmpfs"]
    mounted = {t.split(":", 1)[0] for t in tmpfs} | {v.get("target") for v in tmpfs_volumes}
    if "/tmp" not in mounted:  # ruff: ignore[hardcoded-temp-file] the path in the container, nothing is written here
        problems["tmpfs"] = "no tmpfs on /tmp"

    user = str(service.get("user", ""))
    environment = service.get("environment") or {}
    env_user = environment.get("PUID") or environment.get("UID")
    if user:
        if runs_as_root(user):
            problems["user"] = f"runs as root (`user: {user}`)"
    elif env_user is None:
        problems["user"] = "no `user:` (nor PUID/UID env), so it runs as the image's default user"
    elif str(env_user) == "0":
        problems["user"] = "runs as root (PUID/UID 0)"

    healthcheck = service.get("healthcheck")
    if not healthcheck or healthcheck.get("disable"):
        problems["healthcheck"] = "no healthcheck in compose"

    return problems


def main():
    compose_files = sys.argv[1:] or ROOT_COMPOSE_FILES
    errors = []
    seen = set()

    for compose_file in compose_files:
        config = resolved_config(compose_file)
        internal_networks = {name for name, network in (config.get("networks") or {}).items() if (network or {}).get("internal")}
        for name, service in sorted(config["services"].items()):
            host_name = f"{posixpath.basename(compose_file)}:{name}"
            seen |= {name, host_name}
            problems = check_service(service, internal_networks)
            allowed = {**EXCEPTIONS.get(name, {}), **EXCEPTIONS.get(host_name, {})}
            errors += [f"{compose_file}: {name}: {problem}" for check, problem in problems.items() if check not in allowed]
            errors += [f"{compose_file}: {name}: passes '{check}' now, so remove its exception" for check in allowed if check not in problems]

    if compose_files == ROOT_COMPOSE_FILES:
        errors += [f"EXCEPTIONS lists '{name}', which isn't a service in {', '.join(compose_files)}" for name in sorted(set(EXCEPTIONS) - seen)]

    if errors:
        print("Compose baseline check failed (see .claude/reference/compose-hardening.md):")
        for error in errors:
            print(f"  - {error}")
        return 1
    print(f"All services in {', '.join(compose_files)} meet the baseline or have a listed exception")
    return 0


if __name__ == "__main__":
    sys.exit(main())
