# CI & linting

Load this when: editing `README.md`, adding a custom Dockerfile, or touching the CI workflows themselves.

One workflow in `.github/workflows/`, path-triggered (only runs when relevant files change):

- **`doc.yml`** — triggers on changes to `README.md`, `doc/.markdownlint.json`, or itself. Runs
  `markdownlint-cli2` against `README.md` with `doc/.markdownlint.json`.
  - Notable non-default rules: ATX-style headings, dash-style bullets, 150-char line length (120 for
    headings, 200 for code blocks, tables exempt), `----` as the thematic-break style, asterisk-style
    emphasis, `<details>`/`<img>`/`<summary>` allowed as raw HTML.

If you're editing README.md by hand, match these rules rather than writing freely and fixing lint failures
afterward — the line-length and heading-style rules in particular are easy to violate accidentally in prose.

Nothing in CI lints `compose/` — compose file correctness is caught at `docker compose config`/`up` time.

The `docker.yml` workflow (Hadolint and a SonarQube scan of `docker/`) was removed on 2026-12-17, as the stack has no
custom Dockerfiles left. If one is added, restore the lint from git history.
