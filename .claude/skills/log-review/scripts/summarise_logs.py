#!/usr/bin/env python3
"""Summarises the logs saved by collect_logs.sh, by grouping lines that differ only in numbers, IDs and times.

Usage (run with python3 -I, from the repo root):
  summarise_logs.py state                     One row per container: state, restarts, OOM, failed health checks, log span
  summarise_logs.py problems [-n N] <file>... The problem-looking messages of each file, most frequent first
  summarise_logs.py all [-n N] <file>...      Every distinct message, whatever its level
"""
import argparse
import collections
import concurrent.futures
import gzip
import json
import os
import pathlib
import re

LOGS = "drafts/logs"
ANSI = re.compile(r"\x1b\[[0-9;]*m")
DOCKER_TIME = re.compile(r"\d{4}-(\d\d-\d\dT\d\d:\d\d):[\d.]+Z ?")
ANY_TIME = re.compile(r"\d{4}-(\d\d-\d\d[ T]\d\d:\d\d)")
STACK_FRAME = re.compile(r'\s+at |\s+File "')
PROBLEM = re.compile(
    r"\bwarn(ing)?\b|\berr(or)?s?\b|fail|exception|denied|time(d)? ?out|unable|cannot|can't|refused|missing|invalid"
    r"|unreachable|corrupt|expired|fatal|critical|panic|is full|locked|read-only"
    r"|\"level\":(40|50)", re.IGNORECASE)
# Matches PROBLEM but isn't one: '0 failed', 'failed=0', 'level=info ... error'-free settings and the like
HARMLESS = re.compile(r"\b0 (failed|errors?)\b|(failed|errors?)[\"']?[=:] ?0\b", re.IGNORECASE)


def normalise(line):
    line = re.sub(r"\b(?=[0-9a-fA-F-]*\d)[0-9a-fA-F-]{8,}\b", "<id>", line)
    return re.sub(r"\d+", "#", line)[:120]


def summarise(path, problems_only):
    counts, first, last, total = collections.Counter(), {}, {}, 0
    with gzip.open(path, "rt", errors="replace") as log:
        for raw in log:
            total += 1
            line = ANSI.sub("", raw.rstrip("\n"))
            match = DOCKER_TIME.match(line)
            if match:
                line = line[match.end():]
            else:
                match = ANY_TIME.search(line)
            if not line.strip():
                continue
            if problems_only and (STACK_FRAME.match(line) or not PROBLEM.search(HARMLESS.sub("", line))):
                continue
            key = normalise(line)
            counts[key] += 1
            when = match[1] if match else "?"
            first.setdefault(key, (when, line))
            last[key] = when
    return path, total, counts, first, last


def report(paths, problems_only, limit, width):
    with concurrent.futures.ProcessPoolExecutor(max_workers=min(4, os.cpu_count() or 1)) as pool:
        for path, total, counts, first, last in pool.map(summarise, paths, [problems_only] * len(paths)):
            print(f"## {path}: {total} lines, {sum(counts.values())} matched, {len(counts)} distinct")
            for key, count in counts.most_common(limit):
                print(f"  {count}x {first[key][0]} to {last[key]} | {first[key][1][:width]}")
            if len(counts) > limit:
                print(f"  ... {len(counts) - limit} more distinct")


def state():
    for listing in sorted(pathlib.Path(LOGS).glob("*/containers.jsonl")):
        host = listing.parent.name
        print(f"## {host}")
        for container in sorted(map(json.loads, listing.read_text(encoding="utf-8").splitlines()), key=lambda c: c["name"]):
            name, now = container["name"].lstrip("/"), container["state"]
            health = now.get("Health") or {}
            failed = sum(check["ExitCode"] != 0 for check in health.get("Log") or [])
            times, lines = [], 0
            with gzip.open(f"{LOGS}/{host}/docker/{name}.log.gz", "rt", errors="replace") as log:
                for line in log:
                    lines += 1
                    match = DOCKER_TIME.match(line)
                    if match:
                        times = [times[0] if times else match[1], match[1]]
            print(f"  {name}: {now['Status']}/{health.get('Status', '-')} restarts={container['restarts']}"
                  f" oom={now['OOMKilled']} failed_checks={failed} exit={now['ExitCode']} lines={lines}"
                  f" logs={' to '.join(times) or 'none'} image={container['image']}")


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("mode", choices=["state", "problems", "all"])
    parser.add_argument("files", nargs="*")
    parser.add_argument("-n", type=int, default=15, help="messages shown per file")
    parser.add_argument("-w", type=int, default=240, help="characters shown per message")
    args = parser.parse_args()
    if args.mode == "state":
        state()
    elif not args.files:
        parser.error("name at least one file")
    else:
        report(args.files, args.mode == "problems", args.n, args.w)


if __name__ == "__main__":
    main()
