#!/usr/bin/env python3
"""Collects Traefik's access logs from SER and Oracle, for the access-log-review skill (../SKILL.md).

Usage, on Main, as your normal user:
  .claude/skills/access-log-review/scripts/collect_access_logs.py [days]      (default: 30)

Read-only on both hosts, over the SSH aliases in env/backup.env, whose users are in the 'docker' group (no sudo needed).
Saves to drafts/access-logs/ (gitignored):
  ser.jsonl.gz, oracle.jsonl.gz   one line per request, straight from access.log, so with everything Alloy drops
  authelia.jsonl                  failed Authelia logins, from Loki (they outlive the container's own logs)
  meta.json                       what was collected, IP locations, home IP prefixes, unmasked lines still in Loki
Secrets in URLs are masked on Main, in memory, before anything is saved:
  ***    also masked by Alloy (the names are read from docker/grafana/config/config.alloy)
  ***?   looks like a secret, but Alloy doesn't mask it
  ~1a2b  a long random part of the path, replaced by a hash of it
That is best effort, and the files still hold IPs, usernames and the domain: delete drafts/access-logs/ after the review.
"""
import collections
import datetime as dt
import functools
import gzip
import hashlib
import json
import os
import pathlib
import re
import shlex
import shutil
import subprocess
import sys
import urllib.parse

ROOT = pathlib.Path(__file__).resolve().parents[4]
OUT = ROOT / "drafts/access-logs"
ACCESS_LOG = "/var/log/traefik/access/access.log"
LOKI = "http://grafana-loki:3100/loki/api/v1/"
LOKI_LIMIT = 5000  # Loki's own default maximum per query

START = re.compile(rb'"StartUTC":"([^"]+)"')
SEPARATOR = r"(?:[?&]|%3F|%26)"
PARAMETER = re.compile(rf"(?i)({SEPARATOR}[^=&%?]{{1,60}}(?:=|%3D))([^&]+)")
PATH_SECRET = re.compile(r"(?i)^(/notify/|/(?:live|movie|series|timeshift)/[^/]+/)([^/?]+)")
RANDOM = re.compile(r"[A-Za-z0-9_\-+=.~]{16,}")


def fail(message):
    sys.exit(f"ERROR: {message}")


def secret_names():
    """The parameter names Alloy masks, so that '***?' always means 'Alloy misses this one'."""
    config = (ROOT / "docker/grafana/config/config.alloy").read_text()
    match = re.search(r"\|%3F\|%26\)\(\?:(.+?)\)\(\?:=\|%3D\)", config)
    if not match:
        fail("can't find the masked parameter names in config.alloy: has its stage.replace changed?")
    return match[1]


def looks_random(text):
    return bool(RANDOM.fullmatch(text)) and bool(re.search(r"\d", text)) and bool(re.search(r"[A-Za-z]", text))


def digest(text):
    return "~" + hashlib.sha256(text.encode()).hexdigest()[:6]


class Masker:
    def __init__(self, names):
        self.known = re.compile(rf"(?i)({SEPARATOR}(?:{names})(?:=|%3D))[^&]+")
        self.navidrome = re.compile(r"([?&][tsp]=)[^&]+")

    def __call__(self, url, service):
        path, mark, query = url.partition("?")
        path = PATH_SECRET.sub(lambda m: m[1] + digest(m[2]), path)
        path = "/".join(digest(part) if len(part) >= 20 and looks_random(part) else part for part in path.split("/"))
        if not mark:
            return path
        query = self.known.sub(r"\1***", mark + query)
        if service.startswith("navidrome"):
            query = self.navidrome.sub(r"\1***", query)
        query = PARAMETER.sub(self.unknown, query)
        return path + query

    @staticmethod
    def unknown(match):
        value = urllib.parse.unquote(match[2])
        if value.startswith("***"):
            return match[0]
        parts = re.split(r"[/&=?,:\s]", value)
        return match[1] + "***?" if any(looks_random(part) for part in parts) else match[0]


def settings():
    """Reads env/backup.env as backup.sh does (bash), and the hosts' IPs from env/base.env."""
    if not (ROOT / "env/backup.env").is_file():
        fail("env/backup.env not found: run this on Main, in the deployed checkout")
    script = ('source env/backup.env; [[ ! -f env/base.env ]] || source env/base.env; '
              'printf "%s\\0" "${BACKUP_SER_SSH:-}" "${BACKUP_ORACLE_SSH:-}"; '
              'for name in $(compgen -v); do [[ "${name}" != *HOST_IP ]] || printf "%s\\0" "${name}=${!name}"; done')
    values = subprocess.run(["bash", "-c", script], cwd=ROOT, check=True, capture_output=True, text=True).stdout
    ser, oracle, *addresses = values.rstrip("\0").split("\0")
    known = {}
    for entry in addresses:
        name, _, address = entry.partition("=")
        if address:
            known[address] = name
    return ser, oracle, known


def ssh(alias, *command):
    # Everything after the alias is one string for the remote shell, so each argument is quoted
    return ["ssh", "-C", "-o", "BatchMode=yes", "-o", "ConnectTimeout=15", alias, shlex.join(command)]


def visitor(entry):
    """As in config.alloy: Cloudflare's header, else the entry the closest proxy added to X-Forwarded-For."""
    return entry.get("request_Cf-Connecting-Ip") or str(entry.get("ClientHost", "")).split(",")[-1].strip()


def service_name(entry):
    name = str(entry.get("ServiceName") or "")
    return re.sub(r"(-homelab-(main|ser|oracle))?@.*$", "", name) or "unmatched"


def collect_requests(host, alias, container, cutoff, masker, target):
    stats = {"kept": 0, "older": 0, "unreadable": 0, "log_starts": None, "first": None, "last": None}
    process = subprocess.Popen(ssh(alias, "docker", "exec", container, "cat", ACCESS_LOG), stdin=subprocess.DEVNULL,
                               stdout=subprocess.PIPE)
    with gzip.open(target / f"{host}.jsonl.gz", "wt", encoding="ascii", compresslevel=5) as output:
        for line in process.stdout:
            start = START.search(line)
            if start:
                time = start[1].decode("ascii", "replace")
                stats["log_starts"] = min(stats["log_starts"] or time, time)
                if time < cutoff:
                    stats["older"] += 1
                    continue
            try:
                entry = json.loads(line)
                time = entry["StartUTC"]
                service = service_name(entry)
                record = {
                    "t": time[:19], "ip": visitor(entry), "m": entry.get("RequestMethod"),
                    "h": entry.get("RequestHost"), "p": masker(str(entry.get("RequestPath", "")), service)[:600],
                    "s": entry.get("DownstreamStatus"), "o": entry.get("OriginStatus"), "svc": service,
                    "ms": entry.get("Duration", 0) // 1_000_000, "b": entry.get("DownstreamContentSize"),
                }
            except (ValueError, KeyError, TypeError):
                stats["unreadable"] += 1
                continue
            if entry.get("ClientUsername", "-") != "-":
                record["u"] = entry["ClientUsername"]
            output.write(json.dumps(record, separators=(",", ":")) + "\n")
            stats["kept"] += 1
            stats["first"] = min(stats["first"] or time, time)
            stats["last"] = max(stats["last"] or time, time)
    if process.wait() != 0:
        raise RuntimeError(f"reading {container}'s access log failed (exit code {process.returncode})")
    return stats


def loki(alias, endpoint, **parameters):
    # Loki is only on an internal Docker network, so it's asked from inside the Grafana container
    url = f"{LOKI}{endpoint}?{urllib.parse.urlencode(parameters)}"
    answer = subprocess.run(ssh(alias, "docker", "exec", "grafana", "wget", "-qO-", url), stdin=subprocess.DEVNULL,
                            capture_output=True, text=True, check=False)
    if answer.returncode != 0:
        raise RuntimeError(f"Loki query failed: {answer.stderr.strip()[:300]}")
    return json.loads(answer.stdout)["data"]["result"]


def collect_loki(alias, now, days, names, target):
    """Asks one day at a time, which keeps each query small and under Loki's limits."""
    places, unmasked, notes, failed_logins = {}, collections.defaultdict(dict), [], 0
    pattern = rf'(?i)(?:[?&]|\\u0026)(?:{names})=[^*"&\\]'
    with pathlib.Path(target / "authelia.jsonl").open("w", encoding="ascii") as output:
        for back in range(days):
            end = now - dt.timedelta(days=back)
            stamp = int(end.timestamp())
            day = f"{end:%Y-%m-%d}"
            for series in loki(alias, "query", time=stamp, query=(
                    'sum by (client_ip, geoip_country_name, geoip_city_name) '
                    '(count_over_time({job=~"traefik|authelia"}[1d]))')):
                labels = series["metric"]
                place = ", ".join(filter(None, [labels.get("geoip_city_name"), labels.get("geoip_country_name")]))
                if place:
                    places.setdefault(labels.get("client_ip"), place)
            for series in loki(alias, "query", time=stamp, query=(
                    f'sum by (service) (count_over_time({{job="traefik"}} |~ `{pattern}` [1d]))')):
                unmasked[series["metric"].get("service", "?")][day] = int(series["value"][1])
            streams = loki(alias, "query_range", query='{job="authelia"}', limit=LOKI_LIMIT,
                           start=(stamp - 86400) * 10**9, end=stamp * 10**9)
            lines = 0
            for stream in streams:
                labels = stream["stream"]
                for time, line in stream["values"]:
                    lines += 1
                    when = dt.datetime.fromtimestamp(int(time) // 10**9, dt.UTC)
                    output.write(json.dumps({"t": f"{when:%Y-%m-%dT%H:%M:%S}", "ip": labels.get("client_ip"),
                                             "user": labels.get("user"), "line": line[:600]}) + "\n")
            failed_logins += lines
            if lines >= LOKI_LIMIT:
                notes.append(f"the 24 hours to {end:%Y-%m-%d %H:%M} have more failed logins than the {LOKI_LIMIT} saved")
    return {"places": places, "unmasked_in_loki": unmasked, "failed_logins": failed_logins, "notes": notes}


def main():
    arguments = sys.argv[1:] or ["30"]
    if len(arguments) != 1 or not re.fullmatch(r"[1-9]\d{0,2}", arguments[0]):
        sys.exit(__doc__)
    if os.geteuid() == 0:
        fail("run it as your normal user, without sudo")
    days = int(arguments[0])
    os.umask(0o077)
    ser, oracle, known = settings()
    names = secret_names()
    masker = Masker(names)
    now = dt.datetime.now(dt.UTC)
    cutoff = f"{now - dt.timedelta(days=days):%Y-%m-%dT%H:%M:%S}"

    target = OUT.with_name(OUT.name + ".new")
    shutil.rmtree(target, ignore_errors=True)
    target.mkdir(parents=True)
    meta = {"collected": f"{now:%Y-%m-%dT%H:%M:%S}", "days": days, "hosts": {}, "known_ips": known,
            "home_prefixes": [], "problems": []}

    def attempt(what, action):
        print(f"== {what}...", flush=True)
        try:
            return action()
        except (RuntimeError, OSError, ValueError, KeyError) as error:
            print(f"   FAILED: {error}", file=sys.stderr)
            meta["problems"].append(f"{what}: {error}")
            return None

    for host, alias, container in (("ser", ser, "traefik"), ("oracle", oracle, "traefik-oracle")):
        if not alias:
            meta["problems"].append(f"{host}: skipped, no SSH alias in env/backup.env")
            print(f"== {host}: skipped, no SSH alias in env/backup.env", file=sys.stderr)
            continue
        stats = attempt(f"{host}: requests of the last {days} days",
                        functools.partial(collect_requests, host, alias, container, cutoff, masker, target))
        if stats:
            meta["hosts"][host] = stats
            print(f"   {stats['kept']} requests, {stats['first']} to {stats['last']}"
                  f" ({stats['older']} older skipped, {stats['unreadable']} unreadable)")
        else:
            (target / f"{host}.jsonl.gz").unlink(missing_ok=True)  # Never leave part of a log looking complete

    if ser:
        found = attempt("ser: failed logins and IP locations from Loki",
                        lambda: collect_loki(ser, now, days, names, target))
        if found:
            meta.update(found)
            print(f"   {found['failed_logins']} failed logins, {len(found['places'])} IPs located")
            for note in found["notes"]:
                print(f"   NOTE: {note}")
        else:
            (target / "authelia.jsonl").unlink(missing_ok=True)
        prefixes = subprocess.run(ssh(ser, "docker", "exec", "grafana-alloy", "printenv", "HOME_IP_PREFIXES"),
                                  stdin=subprocess.DEVNULL, capture_output=True, text=True, check=False).stdout
        meta["home_prefixes"] = [prefix.strip() for prefix in prefixes.split(",") if prefix.strip()]
        if not meta["home_prefixes"]:
            meta["problems"].append("no HOME_IP_PREFIXES, so home traffic counts as external")

    if not meta["hosts"]:
        shutil.rmtree(target)
        fail("nothing collected; any earlier collection is untouched")
    (target / "meta.json").write_text(json.dumps(meta, indent=1))
    shutil.rmtree(OUT, ignore_errors=True)
    target.rename(OUT)
    print(f"\nSaved to {OUT.relative_to(ROOT)}/")
    if meta["problems"]:
        print("Finished with problems:\n  " + "\n  ".join(meta["problems"]), file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
