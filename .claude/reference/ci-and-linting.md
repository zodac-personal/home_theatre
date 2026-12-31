# CI & linting

Load this when: editing `README.md` or `doc/`, adding a custom Dockerfile, touching the CI workflows themselves, or a daily CVE
scan failed.

Six workflows in `.github/workflows/`. All but the monthly update run on pushes to `master`: the linters and the secret scan on every
one, the others when relevant files change. The CVE scan also runs daily, and the Cloudflare check weekly:

- **`lint.yml`**: runs on every push. `.github/scripts/lint_and_tests.sh` is the shared gate of the `code-quality-config` submodule
  (`code-quality-config/scripts/README.md`), and `code-quality-config-overrides/` holds what this repo changes about it. Run it locally the
  same way. It lints `README.md` and `doc/` with `doc/.markdownlint.json`, `docker/tandoor-recipe-book/Dockerfile` and the sandbox's
  Dockerfile with `doc/.hadolint.yaml`, and the workflows with actionlint. ShellCheck and Ruff are skipped until the older scripts follow
  the shared rules: `lint_and_tests.sh shell python` runs them anyway.
    - Notable Markdown rules: ATX-style headings, dash-style bullets, 150-char line length (120 for headings, 200 for code blocks, tables
      exempt), `----` as the thematic-break style, asterisk-style emphasis, `<details>`/`<img>`/`<summary>` allowed as raw HTML. Match them
      while writing, rather than fixing failures afterward.
    - `docker/tandoor-recipe-book/` is built on Main by `scripts/backup/exports/tandoor.sh`, not by a compose file: the CVE scan doesn't see
      it, and its pins (Python, WeasyPrint) are bumped by hand. It runs with no network.

- **`monthly_version_update.yml`**: runs on the 2nd of the month, and by hand. `.github/scripts/update_dependency_versions.sh` moves the
  submodules, the sandbox's packages, the GitHub Actions, the scanners and the draw.io image, then the gate and a build of the sandbox prove
  the result before it is pushed to `master`. **It never touches the deployed stack** (`compose/`, `docker/`, `docker-compose*.yml`): the
  updater leaves those out and fails if one changed, and the job that commits refuses such a patch. The owner wants it this way
  (2026-12-31): images are only bumped by hand.

- **`compose.yml`**: triggers on changes to `compose/**`, the root `docker-compose*.yml`, `env/**/*.template`,
  `.github/scripts/check_compose_baseline.py`, or itself. It copies each `env/**/*.template` to its real name, runs
  `docker compose config -q` on the three root compose files, then `.github/scripts/check_compose_baseline.py`, which
  checks every service against the checklist in [`compose-hardening.md`](compose-hardening.md) (pinned tag,
  `cap_drop: ALL`, `no-new-privileges`, cpu/memory/pids limits, rotated json-file logging, tmpfs `/tmp`, non-root user,
  healthcheck), and for anything that weakens a container's isolation: no `read_only`, `cap_add`, `privileged`, the host's
  namespaces, devices, an unconfined security profile, a port open on every interface, or the Docker socket outside a
  read-only socket proxy on an internal network. Each capability, port and device is a check of its own
  (`cap_add:NET_RAW`), so allowing one doesn't allow the next. A service that misses a check needs an entry in the script's `EXCEPTIONS`, with its reason; an
  exception that's no longer needed fails too. Run it locally the same way, in a scratch copy of the repo
  (`git archive HEAD | tar -x -C <dir>`), so the copied templates don't overwrite the real env files.

- **`cve-scan.yml`**: runs daily (05:23 UTC), by hand, and on pushes that change `compose/**`, the root
  `docker-compose*.yml`, `.github/cve-ignore.yml`, the script or itself. `.github/scripts/scan_image_cves.py` resolves
  the three root compose files the same way as the baseline check, then scans each deployed image (linux/amd64) with
  Grype, from an SBOM built by Syft (both release binaries pinned by version and SHA-256 in the workflow's `env:`). An
  image is downloaded only to build its SBOM, once per pin: the SBOMs live in the Actions cache (`.sboms/`, gitignored),
  so a daily run only matches them against the day's vulnerability database. The run fails on any CVE in CISA's Known
  Exploited Vulnerabilities catalogue (KEV), fixed or not and whatever its severity; on an image it can't scan; and on
  a stale suppression. Severity decides nothing, by the owner's choice (2026-12-25), after measuring the first run:
  NVD CVSS 9.0 or more gave 1,928 findings, Grype's `Critical` (the distro's or GitHub advisory's rating, which
  mostly tracks CVSS) 759 image/CVE pairs, KEV 19; nearly all the rest were OS packages. Don't widen it without asking.
  **The failure is the notification**: GitHub emails whoever last edited the workflow's `schedule` when a scheduled run
  fails, so no mail secrets are needed, and the run's job summary has the table (image, CVE, severity, CVSS, packages,
  fixed version). Once the owner has seen a finding and won't upgrade yet, it
  goes in `.github/cve-ignore.yml` with a reason, keyed by the image exactly as pinned: bumping the image ends
  its suppressions, so a CVE still in the new version is reported again. It only reports; images are still bumped by
  hand ([`upgrades.md`](upgrades.md)). Version-bump PRs (Renovate, Dependabot) were declined by the owner (2026-12-25)
  for that reason: don't suggest them again. GitHub disables scheduled workflows after 60 days without repository
  activity; re-enable it in the Actions tab if that happens. To run it locally, in a scratch copy (with Syft, Grype
  and PyYAML): `grype db update`, then `python3 .github/scripts/scan_image_cves.py --sbom-dir <dir>`.

- **`cloudflare-ips.yml`**: runs weekly (Mondays, 04:41 UTC), by hand, and on pushes that change either Traefik static
  config, the script or itself. `.github/scripts/check_cloudflare_ips.py` (standard library only) fails if any
  `trustedIPs` list in `docker/traefik/config/traefik.yml` or `traefik-oracle.yml` differs from Cloudflare's published
  [IPv4](https://www.cloudflare.com/ips-v4) and [IPv6](https://www.cloudflare.com/ips-v6) lists. Traefik's static config
  can't include a file, so each host keeps its own copy; this catches them drifting apart, or Cloudflare changing its
  ranges. Fix a failure by copying Cloudflare's lists into both files, then recreate `traefik` on SER and Oracle. Run it
  locally from the repo root: `python3 .github/scripts/check_cloudflare_ips.py`.

- **`secret-scan.yml`**: runs on every push, and by hand. Gitleaks (release binary, pinned by version and SHA-256 in the
  workflow's `env:`) scans every commit after `SCAN_AFTER`, then the files as they are now. Older commits are left out, as they
  hold replaced credentials from 2022 (accepted risk 35 in the security register). `.gitleaks.toml` allows OIDC client IDs, which
  aren't secret. It runs after the push, so a real finding is already public: replace the secret first. For a false positive, add
  a narrow allowlist to `.gitleaks.toml`. It doesn't look for the domain or IPs: only the guard in
  [`no-personal-info.md`](no-personal-info.md) does.

Every action is pinned by full commit SHA with its release tag as a comment (`uses: actions/checkout@<sha>  # v4.4.0`),
as GitHub's security hardening guide recommends: a tag can be moved to other code, a commit can't. Keep that form when
adding or bumping one, and take the SHA from the release's tag (`git ls-remote https://github.com/<owner>/<repo>
refs/tags/<tag>`, the peeled `^{}` line if there is one). The monthly update bumps them, in that form.
