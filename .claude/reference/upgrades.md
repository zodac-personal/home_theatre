# Upgrade paths

Load this when: bumping an image version, or performing a DB major-version upgrade.

## Bumping a pinned image version

1. Check the release notes URL already in the image's comment (`image: foo:1.2.3  # https://.../releases`)
   for breaking changes.
2. Update the version pin and the comment stays pointed at the same releases page.
   Traefik, Authelia, LLDAP and the Docker socket proxies (linuxserver's and CetusGuard) are also pinned by digest (owner, 2026-12-30), as a
   tag can be replaced on the registry and these would do the most damage. Change the digest with the tag: **Docker ignores the tag when
   there's a digest**, so bumping only the tag silently keeps the old version. To get it:
   `docker buildx imagetools inspect <image>:<new tag> --format '{{.Manifest.Digest}}'`. The other images are pinned by tag only, on purpose.
3. Keep each image on its current release channel. The *arr images run linuxserver `nightly`/`develop` tags on
   purpose (accepted risk 27 in `.claude/security-register.md`); elsewhere, prefer stable tags over pre-release ones.
4. Remove the old tag's entries from `.github/cve-ignore.yml` in the same commit (the daily CVE scan fails on a
   suppression for an image that's no longer deployed). If the new version still has the CVE, the scan reports it
   again, to suppress afresh or not. See `cve-scan.yml` in [`ci-and-linting.md`](ci-and-linting.md).
5. If the service still has secrets in `environment:`, check whether the new version can read them from a `*_FILE` variable, and move
   them if so: the rule is in [`secrets-and-env.md`](secrets-and-env.md).
6. `docker compose up --build -d <service> --wait` to apply, then check the healthcheck goes green and check
   logs before considering it done.
7. **Beszel**: bump the hub and both agents together (`compose/beszel.yml`, `compose/beszel-agent.yml`), and redeploy SER, then Main.
   Then check that containers still have figures: if the agent asks Docker for more, CetusGuard refuses it and logs `denied request`.
   Also retest what its forward-auth relies on: only `/api/health` and `/api/beszel/agent-connect` may answer without a login.
8. Some release notes are worth watching for a specific feature:
   - **Tracearr**: mapping OIDC groups to roles, and creating people from OIDC (asked for in
     [discussion #1564](https://github.com/connorgallopo/Tracearr/discussions/1564)). If it ships, tell the owner: roles could
     then be managed in LLDAP (`doc/TODO.md` has the steps).

## Database major-version upgrades

Several services run their own Postgres (or PostGIS) instance as a `-db` sidecar. `doc/database-upgrades.md` has one runbook for
all of them, with a table of each database's host, user ID, storage and app services: follow it rather than reconstructing the
steps here. Its dump and restore steps were tested on PostgreSQL 18 to 19, and on PostGIS, in the sandbox (2026-12-27). Add a new `-db`
service to its table.

`tracearr-db` is the exception: it is TimescaleDB, so the runbook has a section of its own for it, with checks to do first and a
different restore step. It was tested in the sandbox on PostgreSQL 17 to 18 (TimescaleDB 2.32.3, Tracearr 3.3.3, 2026-12-28), as
TimescaleDB has no PostgreSQL 19 image yet. A dump from another TimescaleDB version seems to restore, then fails in
`timescaledb_post_restore()`, so `restore.sh` pauses on one (`check_db_versions`), as it does after any major upgrade. Its image tag pins PostgreSQL and TimescaleDB together
(`pg18.7-ts2.32.3`); a TimescaleDB-only bump also needs `ALTER EXTENSION timescaledb UPDATE;` (see the comment above its `image:`).

Two things that are easy to get wrong:

- The new storage directory must be created empty and owned by the UID in the `-db` service's `user:` line: Docker creates a missing
  bind-mount directory as `root`, and a non-root Postgres then fails with `mkdir: can't create directory ... Permission denied`. If a
  `-db` service's `user:` changes, update the table in `doc/database-upgrades.md` in the same change.
- Keep the old storage until the app is confirmed working: there's no other rollback if the restore fails partway through.

## New service, not an upgrade

Adding a brand-new service isn't covered here — see `compose-hardening.md` for the baseline every service
needs and `reverse-proxy-and-auth.md` for exposing it through Traefik/Authelia.
