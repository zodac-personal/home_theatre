#!/usr/bin/env python3
"""Checks that Traefik's trusted Cloudflare ranges match Cloudflare's published lists.

Each Traefik static config (SER's traefik.yml and Oracle's traefik-oracle.yml) has its own copy of Cloudflare's ranges in
the websecure entrypoint's forwardedHeaders.trustedIPs, as a static config can't include another file. This fails if any
trustedIPs list in either file differs from https://www.cloudflare.com/ips-v4 plus https://www.cloudflare.com/ips-v6, so
it catches the two copies drifting apart and Cloudflare changing its ranges. Fix a failure by copying Cloudflare's
current lists into both files.

Standard library only. Run from the repo root: check_cloudflare_ips.py [config file ...]  (defaults to both configs)
"""

import ipaddress
import pathlib
import re
import sys
import urllib.request

CONFIG_FILES = ["docker/traefik/config/traefik.yml", "docker/traefik/config/traefik-oracle.yml"]
CLOUDFLARE_LISTS = ["https://www.cloudflare.com/ips-v4", "https://www.cloudflare.com/ips-v6"]

# A `trustedIPs:` key, then its list items: quoted CIDRs, with comment lines allowed between them
LIST_ITEM = re.compile(r'^\s*-\s*"([^"]+)"\s*(#.*)?$')
COMMENT = re.compile(r"^\s*#")


def cloudflare_ranges():
    ranges = set()
    for url in CLOUDFLARE_LISTS:
        # Both are always CLOUDFLARE_LISTS' own https addresses
        request = urllib.request.Request(url, headers={"User-Agent": "traefik-trusted-ips-check"})  # ruff: ignore[suspicious-url-open-usage]
        with urllib.request.urlopen(request, timeout=30) as response:  # ruff: ignore[suspicious-url-open-usage]
            for line in response.read().decode().splitlines():
                if line.strip():
                    ranges.add(ipaddress.ip_network(line.strip()))
    if not ranges:
        sys.exit("Cloudflare's lists came back empty")
    return ranges


def trusted_ip_lists(path):
    """Every trustedIPs list in the file, as (line number, set of networks)."""
    lines = pathlib.Path(path).read_text(encoding="utf-8").splitlines()
    found = []
    for number, line in enumerate(lines, start=1):
        if line.strip() != "trustedIPs:":
            continue
        networks = set()
        for item in lines[number:]:
            if COMMENT.match(item):
                continue
            match = LIST_ITEM.match(item)
            if not match:
                break
            networks.add(ipaddress.ip_network(match.group(1)))
        found.append((number, networks))
    return found


def main():
    expected = cloudflare_ranges()
    failed = False
    for path in sys.argv[1:] or CONFIG_FILES:
        lists = trusted_ip_lists(path)
        if not lists:
            print(f"{path}: no trustedIPs list found")
            failed = True
        for number, networks in lists:
            missing = sorted(map(str, expected - networks))
            extra = sorted(map(str, networks - expected))
            if missing or extra:
                failed = True
                print(f"{path}:{number}: trustedIPs differs from Cloudflare's published ranges")
                for network in missing:
                    print(f"  missing: {network}")
                for network in extra:
                    print(f"  not Cloudflare's: {network}")
            else:
                print(f"{path}:{number}: matches Cloudflare's {len(expected)} ranges")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
