#!/usr/bin/env python3
"""Checks every service in the root compose files against the hardening baseline.

The baseline is the checklist in .claude/reference/compose-hardening.md: a pinned image tag, `cap_drop: ALL`,
`no-new-privileges`, cpu/memory/pids limits, json-file logging with rotation, a tmpfs /tmp, a non-root user and a
healthcheck. A service that misses a check needs an entry in EXCEPTIONS below, with the reason, so a new gap fails CI
and a known one stays written down. An exception that's no longer needed fails too, so the list can't go stale.

Runs `docker compose config` on each root file, so includes, anchors and variables are resolved first. The env files
must exist: CI copies each env/**/*.template to its real name first (see .github/workflows/compose.yml).

Usage: check_compose_baseline.py [compose file ...]  (defaults to the three root compose files)
"""

import json
import subprocess
import sys

ROOT_COMPOSE_FILES = ["docker-compose.yml", "docker-compose-ser.yml", "docker-compose-oracle.yml"]

# Tags that move: a pinned image needs a version in its tag
FLOATING_TAGS = {"latest", "stable", "nightly", "develop", "dev", "edge", "main", "master", "rolling"}

# Service name -> {check: reason}. Keep the reasons in step with the comments beside each service's config.
EXCEPTIONS = {
    # Healthcheck: these rely on their image's own HEALTHCHECK, which `docker compose config` can't see
    # (list in .claude/reference/compose-hardening.md, "Healthcheck")
    **{
        name: {"healthcheck": "uses the image's own HEALTHCHECK"}
        for name in [
            "filebrowser", "grafana-geoip", "homebox", "jellystat", "lldap", "ottrbox", "reitti-tile-cache",
            "uptime-kuma",
        ]
    },
    "diurnal": {
        "healthcheck": "uses the image's own HEALTHCHECK",
        "limits": "no cpus limit set (gap, not a decision)",
    },
    # tmpfs /tmp
    "emby": {"tmpfs": "/tmp may be its transcode dir (SECURITY_TODO #25), and a tmpfs counts against its memory limit"},
    "linkwarden": {
        "tmpfs": "writes its dotenv to /tmp",
        "healthcheck": "uses the image's own HEALTHCHECK",
        "user": "root, needed for Playwright",
    },
    "reitti": {
        "tmpfs": "Spring Boot unpacks into /tmp at startup",
        "user": "runs as the image's default user (SECURITY_TODO per-app UIDs, phase 4)",
    },
    # Root. Not every one has its reason beside its `user:` line yet (compose-hardening.md, "Explicit non-root user")
    "dash": {"user": "root, to read host metrics"},
    "dash-ser": {"user": "root, to read host metrics"},
    "reitti-db": {"user": "root, needs research (SECURITY_TODO per-app UIDs, phase 4)"},
    "reitti-tile-cache": {
        "healthcheck": "uses the image's own HEALTHCHECK",
        "user": "root, needs research (SECURITY_TODO per-app UIDs, phase 4)",
    },
    "tunarr": {"user": "root, needed for its MeiliSearch DB"},
    "homarr": {"user": "PUID/PGID 0: `user:` breaks its startup (SECURITY_TODO per-app UIDs, phase 4)"},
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


def check_service(service):
    """Returns {check: problem} for every baseline check the service misses."""
    problems = {}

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
    if not any(t.split(":", 1)[0] == "/tmp" for t in tmpfs) and not any(v.get("target") == "/tmp" for v in tmpfs_volumes):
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
        for name, service in sorted(resolved_config(compose_file)["services"].items()):
            seen.add(name)
            problems = check_service(service)
            allowed = EXCEPTIONS.get(name, {})
            for check, problem in problems.items():
                if check not in allowed:
                    errors.append(f"{compose_file}: {name}: {problem}")
            for check in allowed:
                if check not in problems:
                    errors.append(f"{compose_file}: {name}: passes '{check}' now, so remove its exception")

    for name in sorted(set(EXCEPTIONS) - seen) if compose_files == ROOT_COMPOSE_FILES else []:
        errors.append(f"EXCEPTIONS lists '{name}', which isn't a service in {', '.join(compose_files)}")

    if errors:
        print("Compose baseline check failed (see .claude/reference/compose-hardening.md):")
        for error in errors:
            print(f"  - {error}")
        return 1
    print(f"All services in {', '.join(compose_files)} meet the baseline or have a listed exception")
    return 0


if __name__ == "__main__":
    sys.exit(main())
