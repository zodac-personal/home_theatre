#!/usr/bin/env python3
"""Summarises what collect_access_logs.py saved in drafts/access-logs/.

Usage (run with python3 -I, from the repo root):
  review_access.py overview          What was collected, requests per service, countries, services with no external traffic
  review_access.py ips               External visitors: where from, how much succeeded, which services
  review_access.py api               Successful external requests to API-like paths, per service and visitor
  review_access.py logins            Login requests per service, visitor and result, and Authelia's failed logins
  review_access.py errors            401/403/404/429/5xx per service, 502-504 that Traefik turned into redirects included
  review_access.py probes            Attack-looking requests, in full where the answer was a success
  review_access.py secrets           Parameters that look secret but Alloy doesn't mask, and unmasked lines still in Loki
  review_access.py find <regex>      The requests whose 'ip method host+path status service' line matches

Options: -n N (rows per table), --host ser|oracle, --service NAME, --ip PREFIX, --all (home traffic too, where it's hidden),
  --since and --until (UTC, e.g. 2026-12-18 or 2026-12-18T01:00)
'Visitor' is an IPv4 address, or an IPv6 /64, as one device changes address within it. Times are UTC.
"""
import argparse
import collections
import gzip
import ipaddress
import json
import pathlib
import re

DIR = "drafts/access-logs"
# Where Traefik's redirect-on-gateway-error middleware sends a 502-504. It logs that service, and 307 as the origin's status
# too, so only the hostname still says which app was down
GATEWAY_ERROR = "status-redirect-loopback"
API = re.compile(r"(?i)/(api|apis|rest|graphql|rpc|jsonrpc|v\d)(/|\?|$)|^/(emby/)?(users|items|sessions|system|library|videos|audio)/"
                 r"|^/initialize\.js")
LOGIN = re.compile(r"(?i)log-?in|sign-?in|auth|firstfactor|secondfactor|token|password|reset")
PROBE = re.compile(r"(?i)/\.(env|git|aws|ssh|svn|ds_store|vscode|docker)|/wp-|wordpress|xmlrpc|\.php|phpmyadmin|cgi-bin|/actuator"
                   r"|/etc/passwd|\.\./|%2e%2e|%252e|\$\{|%24%7b|<script|%3cscript|union[ +%20]+select|/vendor/|/_ignition|/solr"
                   r"|/boaform|/hnap1|\.(sql|bak|old|swp|pem|key)(\?|$)|/server-status|/debug/pprof|/telescope|/owa/|/manager/html"
                   r"|/console(/|$)|/geoserver|/struts|sleep\(|/bin/(ba)?sh|wget[ +%]")


def load_meta():
    return json.loads(pathlib.Path(DIR, "meta.json").read_text(encoding="utf-8"))


META = load_meta()


def is_home(ip):
    return any(ip.startswith(prefix) for prefix in META["home_prefixes"])


CACHE = {}


def visitor(ip):
    """(visitor, is home) for an IP."""
    if ip not in CACHE:
        try:
            address = ipaddress.ip_address(ip)
            name = str(ipaddress.ip_network((address, 64), strict=False)) if address.version == 6 else ip
        except ValueError:
            name = ip or "(none)"
        CACHE[ip] = (name, is_home(ip))
        PLACES.setdefault(name, META["known_ips"].get(ip) or META.get("places", {}).get(ip) or "")
    return CACHE[ip]


PLACES = {}


def requests(args, hide_home=True):
    for path in sorted(pathlib.Path(DIR).glob("*.jsonl.gz")):
        host = path.name.split(".")[0]
        if args.host and host != args.host:
            continue
        with gzip.open(path, "rt") as file:
            for line in file:
                row = json.loads(line)
                if row["t"] < args.since or (args.until and row["t"] >= args.until):
                    continue
                row["down"] = row["svc"] == GATEWAY_ERROR
                if row["down"]:
                    row["svc"] = f"{str(row['h']).split('.')[0]} (host)"
                if (args.service and row["svc"] != args.service) or (args.ip and not row["ip"].startswith(args.ip)):
                    continue
                row["host"] = host
                row["who"], row["home"] = visitor(row["ip"])
                if hide_home and row["home"] and not args.all:
                    continue
                row["ok"] = 200 <= (row["s"] or 0) < 300 or row["s"] == 101
                yield row


def shape(path):
    """Groups paths that differ only in IDs and numbers, without the query string."""
    path = path.split("?")[0]
    return re.sub(r"\d+", "#", re.sub(r"~[0-9a-f]{6}|\b(?=[0-9a-f-]*\d)[0-9a-f-]{8,}\b", "<id>", path))[:90]


def top(counter, limit=3):
    return ", ".join(f"{key} ({count})" for key, count in counter.most_common(limit))


def show(text):
    # Requests are written by strangers: escape control characters, so they can't act on the terminal
    print("".join(c if c.isprintable() else ascii(c)[1:-1] for c in text))


def table(title, rows, limit, header):
    show(f"## {title}: {len(rows)}")
    if rows:
        show("  " + " | ".join(header))
    for row in rows[:limit]:
        show("  " + " | ".join(str(cell) for cell in row))
    if len(rows) > limit:
        show(f"  ... {len(rows) - limit} more")


class Group:
    def __init__(self):
        self.count = self.ok = 0
        self.first = self.last = None
        self.visitors, self.services, self.paths, self.days = (collections.Counter() for _ in range(4))
        self.statuses, self.homes = collections.Counter(), collections.Counter()

    def add(self, row):
        self.count += 1
        self.ok += row["ok"]
        self.first = min(self.first or row["t"], row["t"])
        self.last = max(self.last or row["t"], row["t"])
        self.visitors[row["who"]] += 1
        self.services[row["svc"]] += 1
        self.paths[f"{row['m']} {shape(row['p'])}"] += 1
        self.days[row["t"][:10]] += 1
        self.statuses[row["s"]] += 1
        self.homes[row["home"]] += 1

    def span(self):
        return f"{self.first[5:16]} to {self.last[5:16]}"


def grouped(rows, key):
    groups = collections.defaultdict(Group)
    for row in rows:
        groups[key(row)].add(row)
    return sorted(groups.items(), key=lambda item: -item[1].count)


def overview(args):
    for host, stats in META["hosts"].items():
        show(f"{host}: {stats['kept']} requests, {stats['first'][:16]} to {stats['last'][:16]}"
             f" (access.log starts {stats['log_starts'][:16]}, {stats['unreadable']} unreadable lines)")
    for problem in META["problems"] + META.get("notes", []):
        show(f"NOTE: {problem}")
    everything = grouped(requests(args, hide_home=False), lambda r: (r["host"], r["svc"], r["home"]))
    services = collections.defaultdict(lambda: [0, None])
    for (host, service, home), group in everything:
        if home:
            services[host, service][0] = group.count
        else:
            services[host, service][1] = group
    rows = []
    for (host, service), (home, group) in services.items():
        if group:
            failed = {c: sum(n for s, n in group.statuses.items() if s and s // 100 == c) for c in (4, 5)}
            rows.append((host, service, home, group.count, group.ok, len(group.visitors), failed[4], failed[5]))
        else:
            rows.append((host, service, home, 0, 0, 0, 0, 0))
    rows.sort(key=lambda row: -row[3])
    table("Services", rows, 200, ("host", "service", "home", "external", "ext. 2xx", "ext. visitors", "ext. 4xx", "ext. 5xx"))
    names = set()
    for path in pathlib.Path("compose").glob("*.yml"):
        names.update(re.findall(r"^\s+traefik\.http\.services\.([\w-]+)\.", path.read_text(encoding="utf-8"), re.MULTILINE))
    show("## In compose/ but with no request at all: " + (", ".join(sorted(names - {key[1] for key in services})) or "none"))
    # Uptime Kuma checks every service from outside, so a service only it uses would otherwise look used
    quiet = sorted(service for (_, service), (_, group) in services.items()
                   if not group or not any(who not in {visitor(ip)[0] for ip in META["known_ips"]} and n > 0
                                           for who, n in group.visitors.items()))
    show("## With requests, but none from an external visitor other than our own hosts: " + (", ".join(quiet) or "none"))
    countries = grouped(requests(args), lambda r: PLACES[r["who"]].split(", ")[-1] or "(unknown)")
    table("External requests by country", [(k, g.count, g.ok, len(g.visitors), top(g.services)) for k, g in countries],
          args.n, ("country", "requests", "2xx", "visitors", "services"))


def ips(args):
    groups = grouped(requests(args), lambda r: r["who"])
    groups.sort(key=lambda item: -item[1].ok)
    table("External visitors, most successful requests first",
          [(who, PLACES[who], g.count, g.ok, len(g.days), g.span(), top(g.services, 6)) for who, g in groups],
          args.n, ("visitor", "where", "requests", "2xx", "days", "seen", "services"))


def api(args):
    groups = grouped((r for r in requests(args) if r["ok"] and API.search(r["p"])), lambda r: (r["svc"], r["who"]))
    groups.sort(key=lambda item: (item[0][0], -item[1].count))
    table("Successful external API requests",
          [(service, who, PLACES[who], g.count, len(g.days), g.span(), top(g.paths)) for (service, who), g in groups],
          args.n, ("service", "visitor", "where", "2xx", "days", "seen", "paths"))


def logins(args):
    rows = (r for r in requests(args) if r["m"] == "POST" and LOGIN.search(r["p"].split("?")[0]))
    table("Login-like POST requests",
          [(service, who, PLACES[who], g.count, top(g.statuses, 5), g.span(), top(g.paths))
           for (service, who), g in grouped(rows, lambda r: (r["svc"], r["who"]))],
          args.n, ("service", "visitor", "where", "requests", "statuses", "seen", "paths"))
    attempts = collections.defaultdict(list)
    try:
        with pathlib.Path(DIR, "authelia.jsonl").open(encoding="utf-8") as file:
            for line in file:
                row = json.loads(line)
                if row["t"] < args.since or (args.until and row["t"] >= args.until):
                    continue
                who, home = visitor(row["ip"] or "")
                if args.all or not home:
                    attempts[row["user"], who].append(row["t"])
    except FileNotFoundError:
        show("## Authelia's failed logins weren't collected (see meta.json)")
        return
    table("Authelia: failed logins",
          [(user, who, PLACES[who], len(times), f"{min(times)[5:16]} to {max(times)[5:16]}")
           for (user, who), times in sorted(attempts.items(), key=lambda item: -len(item[1]))],
          args.n, ("user tried", "visitor", "where", "attempts", "seen"))


def outcome(row):
    if row["down"]:
        return "502-504, sent as 307"
    return str(row["s"]) if row["s"] in (401, 403, 404, 429) or (row["s"] or 0) >= 500 else None


def errors(args):
    groups = grouped((r for r in requests(args, hide_home=False) if outcome(r)), lambda r: (r["svc"], outcome(r)))
    table("Errors, home traffic included",
          [(service, status, g.count, g.homes[True], len(g.visitors), len(g.days), g.span(),
            top(g.days, 2), top(g.paths)) for (service, status), g in groups],
          args.n, ("service", "status", "requests", "from home", "visitors", "days", "seen", "worst days", "paths"))


def probes(args):
    rows = [r for r in requests(args) if PROBE.search(r["p"])]
    show(f"{len(rows)} attack-looking requests from {len({r['who'] for r in rows})} visitors, by status: "
         + top(collections.Counter(r["s"] for r in rows), 12))
    groups = collections.defaultdict(list)
    for row in rows:
        if row["ok"]:
            groups[row["svc"], row["m"], row["p"][:140], row["s"], row["b"]].append(row)
    table("Answered with a success (often the app's own page for any path: compare the sizes)",
          [(*key, len(found), top(collections.Counter(r["who"] for r in found)))
           for key, found in sorted(groups.items(), key=lambda item: -len(item[1]))],
          args.n, ("service", "method", "path", "status", "bytes", "requests", "visitors"))


def secrets(args):
    groups = collections.defaultdict(Group)
    for row in requests(args, hide_home=False):
        for name in re.findall(r"(?i)(?:[?&]|%3F|%26)([^=&%?]{1,60})(?:=|%3D)\*\*\*\?", row["p"]):
            groups[row["svc"], name].add(row)
    table("Parameters that look secret and that Alloy doesn't mask (many are only IDs)",
          [(service, name, g.count, g.span(), top(g.paths))
           for (service, name), g in sorted(groups.items(), key=lambda item: -item[1].count)],
          args.n, ("service", "parameter", "requests", "seen", "paths"))
    found = META.get("unmasked_in_loki")
    if found is None:
        show("## Loki wasn't checked for unmasked lines (see meta.json)")
        return
    table("Lines in Loki with an unmasked secret parameter",
          [(service, sum(days.values()), f"{min(days)} to {max(days)}") for service, days in sorted(found.items())],
          args.n, ("service", "lines", "24-hour periods ending"))


def find(args):
    pattern, matched = re.compile(args.pattern, re.IGNORECASE), 0
    for row in requests(args, hide_home=False):
        line = f"{row['ip']} {row['m']} {row['h']}{row['p']} {row['s']} {row['svc']}"
        if pattern.search(line):
            matched += 1
            if matched <= args.n:
                show(f"{row['t']} {line} origin={row['o']} {row['ms']}ms {row['b']}B")
    show(f"{matched} matched")


def main():
    modes = {f.__name__: f for f in (overview, ips, api, logins, errors, probes, secrets, find)}
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("mode", choices=modes)
    parser.add_argument("pattern", nargs="?")
    parser.add_argument("-n", type=int, default=40)
    parser.add_argument("--host")
    parser.add_argument("--service")
    parser.add_argument("--ip")
    parser.add_argument("--since", default="")
    parser.add_argument("--until", default="")
    parser.add_argument("--all", action="store_true")
    args = parser.parse_args()
    if (args.mode == "find") != bool(args.pattern):
        parser.error("'find' needs a regex, and no other mode takes one")
    modes[args.mode](args)


if __name__ == "__main__":
    main()
