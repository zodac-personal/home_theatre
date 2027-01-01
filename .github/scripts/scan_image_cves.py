#!/usr/bin/env python3
"""Scans every deployed image for known CVEs with Grype, and fails on any that's known to be exploited.

Run daily by .github/workflows/cve-scan.yml: a failed run is what emails the owner (GitHub emails whoever last edited a
scheduled workflow when a run fails). Images are upgraded by hand, so this only reports; nothing is bumped.

- Images: every `image:` of the services in the three root compose files, resolved by `docker compose config` (as in
  check_compose_baseline.py), so the env files must exist (CI copies each env/**/*.template to its real name first).
  Each is scanned once, as linux/amd64, from its SBOM (Syft's package list of the image, `grype sbom:<file>`). A
  pinned tag doesn't change, so an image's SBOM is built (the only step that downloads it) only when it isn't in the
  SBOM directory yet; the workflow keeps that directory in the Actions cache, and SBOMs of images no longer deployed
  are deleted from it. Each run still matches every SBOM against the day's vulnerability database.
- Fails on: any CVE in CISA's Known Exploited Vulnerabilities catalogue (KEV), whatever its severity, as Grype flags
  them. Severity and CVSS decide nothing (owner's choice, 2026-12-25): on the first run, Grype's 'Critical' alone gave
  759 image/CVE pairs across 35 images, mostly OS packages, against 19 for KEV. The severity and highest CVSS v3 score
  are shown for context.
- Fixed or not, such a CVE fails the run until it's suppressed in .github/cve-ignore.yml (by image, exactly as pinned,
  so bumping the image ends its suppressions). A suppression that no longer matches anything (image no longer
  deployed, or the CVE no longer found in it) fails too, so the list can't go stale.
- An image that can't be scanned (registry error, rate limit, tag gone) fails the run: a gap mustn't be silent.

Other findings are ignored. The report goes to stdout, and to the job summary in GitHub Actions.

Usage: scan_image_cves.py [--sbom-dir .sboms]
  (needs `syft` and `grype` on the PATH, with Grype's database already updated)
"""

import argparse
import json
import os
import pathlib
import re
import subprocess
import sys

import yaml
from check_compose_baseline import ROOT_COMPOSE_FILES, resolved_config

IGNORE_FILE = ".github/cve-ignore.yml"
DEFAULT_SBOM_DIR = ".sboms"


def deployed_images():
    images = set()
    for compose_file in ROOT_COMPOSE_FILES:
        for service in resolved_config(compose_file).get("services", {}).values():
            if service.get("image"):
                images.add(service["image"])
    return sorted(images)


def load_suppressions():
    if not pathlib.Path(IGNORE_FILE).exists():
        return {}
    with pathlib.Path(IGNORE_FILE).open(encoding="utf-8") as file:
        data = yaml.safe_load(file) or {}
    for image, entries in data.items():
        for cve_id, reason in (entries or {}).items():
            if not isinstance(reason, str) or not reason.strip():
                sys.exit(f"{IGNORE_FILE}: '{image}' -> '{cve_id}' needs a reason")
    return {image: dict(entries or {}) for image, entries in data.items()}


def sbom_path(sbom_dir, image):
    return pathlib.Path(sbom_dir) / (re.sub(r"[^A-Za-z0-9._-]", "_", image) + ".syft.json")


def last_error_line(result):
    return (result.stderr.strip().splitlines() or ["no error output"])[-1]


def build_sbom(image, path):
    # The only step that downloads the image: a pinned tag doesn't change, so its SBOM is built once and cached
    partial = pathlib.Path(f"{path}.partial")
    result = subprocess.run(
        ["syft", f"registry:{image}", "--platform", "linux/amd64", "--output", f"syft-json={partial}", "--quiet"],
        capture_output=True, text=True, check=False,
    )
    if result.returncode != 0:
        partial.unlink(missing_ok=True)
        return f"SBOM: {last_error_line(result)}"
    partial.replace(path)
    return None


def scan(image, sbom_dir):
    path = sbom_path(sbom_dir, image)
    if not path.exists():
        print("  Building its SBOM (not cached)", flush=True)
        error = build_sbom(image, path)
        if error:
            return None, error
    result = subprocess.run(
        ["grype", f"sbom:{path}", "--output", "json", "--quiet"], capture_output=True, text=True, check=False,
    )
    if result.returncode != 0:
        return None, last_error_line(result)
    return json.loads(result.stdout).get("matches", []), None


def prune_sboms(sbom_dir, images):
    wanted = {sbom_path(sbom_dir, image) for image in images}
    for path in pathlib.Path(sbom_dir).iterdir():
        if path not in wanted:
            path.unlink()


def finding(match):
    vulnerability = match["vulnerability"]
    records = [vulnerability, *match.get("relatedVulnerabilities", [])]
    cve_ids = [record["id"] for record in records if record["id"].startswith("CVE-")]
    scores = [
        cvss["metrics"]["baseScore"]
        for record in records
        for cvss in record.get("cvss") or []
        if str(cvss.get("version", "")).startswith("3")
    ]
    fix = vulnerability.get("fix") or {}
    return {
        "id": cve_ids[0] if cve_ids else vulnerability["id"],
        "score": max(scores) if scores else None,
        "severity": vulnerability.get("severity") or "Unknown",
        "kev": any(record.get("knownExploited") for record in records),
        "package": f"{match['artifact']['name']} {match['artifact']['version']} ({match['artifact']['type']})",
        "fixed_in": ", ".join(fix.get("versions") or []) if fix.get("state") == "fixed" else "no fix yet",
    }


def report(lines):
    text = "\n".join(lines) + "\n"
    print(text)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with pathlib.Path(summary).open("a", encoding="utf-8") as file:
            file.write(text)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n", 1)[0])
    parser.add_argument("--sbom-dir", default=DEFAULT_SBOM_DIR, help=f"SBOM cache (default {DEFAULT_SBOM_DIR})")
    args = parser.parse_args()

    suppressions = load_suppressions()
    images = deployed_images()
    pathlib.Path(args.sbom_dir).mkdir(exist_ok=True, parents=True)
    prune_sboms(args.sbom_dir, images)
    failures, suppressed, scan_errors, stale = [], [], [], []

    for image in images:
        print(f"Scanning {image}", flush=True)
        matches, error = scan(image, args.sbom_dir)
        if matches is None:
            scan_errors.append((image, error))
            continue
        ignored = suppressions.get(image, {})
        found_ids = set()
        alerts = {}  # CVE -> the finding, with every affected package of the image
        for found in map(finding, matches):
            found_ids.add(found["id"])
            if not found["kev"]:
                continue
            entry = alerts.setdefault(found["id"], {**found, "packages": [], "fixes": []})
            entry["packages"].append(found["package"])
            entry["fixes"].append(found["fixed_in"])
        for found in alerts.values():
            found["package"] = "<br>".join(dict.fromkeys(found["packages"]))
            found["fixed_in"] = "<br>".join(dict.fromkeys(found["fixes"]))
            (suppressed if found["id"] in ignored else failures).append((image, found))
        stale += [(image, cve_id, "not found in the image any more") for cve_id in sorted(set(ignored) - found_ids)]

    stale += [
        (image, cve_id, "image is no longer deployed")
        for image in sorted(set(suppressions) - set(images))
        for cve_id in suppressions[image]
    ]

    lines = [
        f"## Image CVE scan: {len(images)} images",
        "",
        "Alerts on CVEs known to be exploited (CISA KEV), whatever their severity.",
        "",
    ]
    if failures:
        lines += [
            f"### {len(failures)} finding(s) to act on",
            "",
            "Upgrade the image, or suppress the CVE for this pinned image in `.github/cve-ignore.yml`, with a reason.",
            "",
            "| Image | CVE | Severity | CVSS (highest v3) | Package | Fixed in |",
            "|---|---|---|---|---|---|",
        ]
        lines += [
            f"| `{image}` | {f['id']} | {f['severity']} | {f['score'] if f['score'] is not None else 'n/a'} | "
            f"{f['package']} | {f['fixed_in']} |"
            for image, f in sorted(failures, key=lambda item: (item[0], item[1]["id"]))
        ]
        lines.append("")
    if scan_errors:
        lines += [f"### {len(scan_errors)} image(s) could not be scanned", ""]
        lines += [f"- `{image}`: {error}" for image, error in scan_errors]
        lines.append("")
    if stale:
        lines += [f"### {len(stale)} stale suppression(s) in `.github/cve-ignore.yml`: remove them", ""]
        lines += [f"- `{image}` {cve_id}: {why}" for image, cve_id, why in stale]
        lines.append("")
    if suppressed:
        lines += [f"### {len(suppressed)} suppressed finding(s)", ""]
        lines += [
            f"- `{image}` {f['id']}: {suppressions[image][f['id']]}"
            for image, f in sorted(suppressed, key=lambda item: (item[0], item[1]["id"]))
        ]
        lines.append("")
    if not (failures or scan_errors or stale):
        lines.append("Nothing to act on.")
    report(lines)

    sys.exit(1 if failures or scan_errors or stale else 0)


if __name__ == "__main__":
    main()
