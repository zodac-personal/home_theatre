# CI & linting

Load this when: editing `README.md`, adding a custom Dockerfile, or touching the CI workflows themselves.

Two workflows in `.github/workflows/`, both path-triggered (only run when relevant files change) on pushes to `master`:

- **`doc.yml`** — triggers on changes to `README.md`, `doc/.markdownlint.json`, or itself. Runs
  `markdownlint-cli2` against `README.md` with `doc/.markdownlint.json`.
  - Notable non-default rules: ATX-style headings, dash-style bullets, 150-char line length (120 for
    headings, 200 for code blocks, tables exempt), `----` as the thematic-break style, asterisk-style
    emphasis, `<details>`/`<img>`/`<summary>` allowed as raw HTML.

If you're editing README.md by hand, match these rules rather than writing freely and fixing lint failures
afterward — the line-length and heading-style rules in particular are easy to violate accidentally in prose.

- **`compose.yml`**: triggers on changes to `compose/**`, the root `docker-compose*.yml`, `env/**/*.template`,
  `.github/scripts/check_compose_baseline.py`, or itself. It copies each `env/**/*.template` to its real name, runs
  `docker compose config -q` on the three root compose files, then `.github/scripts/check_compose_baseline.py`, which
  checks every service against the checklist in [`compose-hardening.md`](compose-hardening.md) (pinned tag,
  `cap_drop: ALL`, `no-new-privileges`, cpu/memory/pids limits, rotated json-file logging, tmpfs `/tmp`, non-root user,
  healthcheck). A service that misses a check needs an entry in the script's `EXCEPTIONS`, with its reason; an
  exception that's no longer needed fails too. Run it locally the same way, in a scratch copy of the repo
  (`git archive HEAD | tar -x -C <dir>`), so the copied templates don't overwrite the real env files.

The `docker.yml` workflow (Hadolint and a SonarQube scan of `docker/`) was removed on 2026-12-17, as the stack has no
custom Dockerfiles left. If one is added, restore the lint from git history.
