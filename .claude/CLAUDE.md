# homelab

@../ai-sandbox/rules/CLAUDE.md

A self-hosted homelab: Docker Compose stacks for media (`*arr` suite, Emby, Navidrome, AudiobookShelf, RomM,
...), household apps (Tandoor recipes, Homebox, Diurnal, Linkwarden, ...), and the platform services that
tie them together (Traefik, Authelia, LLDAP, monitoring), spread across three hosts. `README.md` has the full
service catalogue and auth-integration matrix, and `doc/apps/<app>.md` has a page per app — start there for "what does this
app do / how do I use it".

This file is deliberately just an index. Don't read every file below speculatively — load only the one(s)
relevant to the task in front of you; each is written to stand alone once loaded.

## KEY INVARIANT: no personal information in git

This is the one rule that applies to every single edit, unconditionally, regardless of what task you're
doing: **no personal information — real domain name, real host IPs, real host usernames/paths, secrets of
any kind — ever gets committed to this repo.** Outside the gitignored `env/**/*.env` files, only
placeholder/example values belong in tracked files (docs included — `.claude/` itself is not exempt).

This is enforced by a live `PreToolUse` hook, not just a written rule — see
[`no-personal-info.md`](reference/no-personal-info.md) before assuming a blocked Write/Edit/Bash call is a
bug. The hook is a backstop with known blind spots (it only catches values it's told to look for), so it does
not replace thinking about this on every edit.

## Commit messages

Keep the first line short (aim for 72 characters or fewer), with the usual `[Area]` prefix, e.g.
`[Authelia] Requiring 2FA on admin dashboards`. The full description (what changed, how it was tested, host setup)
goes in the body, after a blank line. Older commits put everything in one long first line: don't copy that style.

**One service per commit**, apart from the exception below. Each service gets its own commit, with a single `[Service]` prefix and only its own changes and
details, even when several were upgraded, tested and deployed together. Never `[Tracearr, Dispatcharr] ...`. If one file has changes for
several services, stage them separately. Changes that aren't part of that service's work (a TODO item, a security register entry) get
their own commit too. Older commits that combine services are not a precedent.

**Exception: the same change made to many services** (such as a hardening setting) is one commit. Its first line has the area as its prefix, and
its body has one line per service, each `[Service] description`:

```text
[Hardening] Making 14 root filesystems read-only

[AutoKuma] Read-only root filesystem, on Main and SER
[Emby] Read-only root filesystem, with tmpfs mounts for /run and /tmp
```

Version upgrades and changes that differ per service still get a commit each. Don't write a script to split a commit: stage the parts directly.

## Upstream issue and PR drafts

Write every draft of an issue, pull request or comment for another project as a Markdown file in `drafts/` (gitignored),
named `<project>-<topic>.md`, for the owner to post: never post it yourself, and don't leave it only in the chat. Start
with the link to post it at, follow the project's own issue template, check its policy on AI-written contributions, and
search for an existing report first. It will be public, so the no-personal-information rule applies here too.

## Adding, removing or substantially changing a service

Review the backup and restore scripts (`scripts/backup/`) in the same piece of work, and tell the owner what it means
for their backups, even when no script changes. The scripts build each group's plan from the host's resolved compose
config, so most changes need no edit, but check:

- **Removed, renamed or moved between hosts:** all its snapshots stay in the restic repository, as `backup.sh` applies
  retention only to groups still in a compose file, and `backup.sh` flags the group at the start and end of each run of
  whole hosts (not with `--container-group` or `--container`).
  The owner keeps them on purpose, to be able to roll back: never forget, prune away or otherwise delete an obsolete
  group's snapshots, and don't suggest it.
- **Names the scripts hard-code:** `EMBY_GROUP`, `EMBY_EXCLUDES` and `CRITICAL_GROUPS` (what the backup pauses for if it doesn't come back
  up: add a service that others depend on) in `scripts/backup/lib.sh`, and the export scripts
  `scripts/backup/exports/<container-group>.sh` (all also flagged by `backup.sh`), the "App exports"
  table in `doc/backups.md`, and the Uptime Kuma maintenance windows (`env/backup.env.template`): those list monitors by hand in Uptime Kuma, so a
  new service's monitor must be added to them by the owner.
- **Storage or databases that change shape:** data outside `storage/`, a database that isn't a `*-db` service, or one
  that needs special restore steps (as TimescaleDB does in `PG_RESTORE_SCRIPT`). Check `--dry-run`'s plan for it.

Its secrets go through the app's `*_FILE` variables wherever they exist, and another way only if there is none. This covers version bumps
too: [`secrets-and-env.md`](reference/secrets-and-env.md) has the rule and the pattern.

The documentation changes in the same piece of work too: the app's page in `doc/apps/` (same layout as the others; `logos/<page
name>.png` as its logo, which the owner reviews before it's committed), its rows in the README's app and sign-in tables, and, for a new `-db`
service, the table in `doc/database-upgrades.md`. A page's facts table says where its data is and how it signs in, so keep it true.
Open work goes in `doc/TODO.md`, never as a `TODO` in the documents themselves.

## Reference docs (`.claude/reference/`)

| Load this file... | ...when you're about to |
|---|---|
| [`no-personal-info.md`](reference/no-personal-info.md) | A Write/Edit/Bash call gets blocked unexpectedly, or you're adjusting the guard itself |
| [`deployment-topology.md`](reference/deployment-topology.md) | Add/move a service between hosts, touch `traefik-kop`/the Redis provider, or need repo-layout orientation |
| [`secrets-and-env.md`](reference/secrets-and-env.md) | Add a new env var, add a service needing credentials, or edit an `env/*.env.template` |
| [`compose-hardening.md`](reference/compose-hardening.md) | Add a new service to any `compose/*.yml`, or touch an existing service's security settings (caps, user, networks, volumes, limits) |
| [`reverse-proxy-and-auth.md`](reference/reverse-proxy-and-auth.md) | Expose a service through Traefik, or edit `docker/authelia/config/configuration.yml` |
| [`upgrades.md`](reference/upgrades.md) | Bump a pinned image version, or do a DB major-version upgrade |
| [`ci-and-linting.md`](reference/ci-and-linting.md) | Edit `README.md` or `doc/`, add a custom Dockerfile, or touch the GitHub workflows |

## Security register

[`security-register.md`](security-register.md) holds the open security findings, the protections in place, and the risks the owner has
accepted, each with its reason and what would reopen it. Check it whenever a change touches Traefik, Authelia, LLDAP, or any
internet-facing router, and before raising a security finding: it may already be accepted. Don't regress anything under its "In place"
heading. Several of the reference docs above point at its numbered items.

Keep both the register and `doc/TODO.md` short: the current state and what is left to do, not the history of each decision.

## IPv6 migration plan

[`ipv6.md`](ipv6.md) is the (not yet started) phased plan for moving public ingress to IPv6 so the static IPv4
can be dropped. Load it for anything touching IPv6 ingress, DDNS, CGNAT or qBittorrent connectability.

## Main gateway plan

[`main-gateway.md`](main-gateway.md) is a shelved plan for the security register's accepted risks 12 and 13: an mTLS gateway on
Main in place of the ports published for Traefik on SER. Load it before touching those ports, traefik-kop's backend URLs
or the apps' trusted-proxy IPs.

## AdGuard Home plan

[`adguard-home.md`](adguard-home.md) is the plan for network-wide ad blocking, with AdGuard Home on SER (written) and Main (not started). Load it for
anything touching DNS on the home network, or the router's DHCP and DNS settings.

## Current priorities

In this order, per the owner (2026-09-17; the README reorganisation, once third, was done on 2026-12-27) — if asked what to work on,
or whether something is worth doing now, weigh it against this list rather than treating every open item as equally urgent:

1. **The open findings in `.claude/security-register.md`**, once whatever each one waits for has happened.
2. **Further hardening best-practices** beyond what's already in the register. Don't assume that file is exhaustive; if you spot
   something while working on something else, it's worth a mention, but not worth stopping to fix unprompted.
3. **`doc/TODO.md`**: everything else that is planned.

## Not covered here

- `ai-sandbox/` (a git submodule, never edited here) + `ai-sandbox-configuration/` (this repo's settings for
  it) are a disposable Docker sandbox for running Claude Code itself against this repo — tooling for working
  on the repo, not part of the deployed stack. See `ai-sandbox/README.md`. Its pins (and the submodule tag)
  are bumped monthly by `.github/scripts/update_dependency_versions.sh`, which never touches the deployed stack.
- `code-quality-config/` (a git submodule, never edited here) holds the shared linters and updater, and
  `code-quality-config-overrides/` this repo's settings for them. See `.claude/reference/ci-and-linting.md`.
- Backup and DB upgrade procedures live in `doc/backups.md` and `doc/database-upgrades.md`, not here.
