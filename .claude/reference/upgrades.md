# Upgrade paths

Load this when: bumping an image version, or performing a DB major-version upgrade.

## Bumping a pinned image version

1. Check the release notes URL already in the image's comment (`image: foo:1.2.3  # https://.../releases`)
   for breaking changes.
2. Update the version pin and the comment stays pointed at the same releases page.
3. Keep each image on its current release channel. The *arr images run linuxserver `nightly`/`develop` tags on
   purpose (accepted risk 27 in `.claude/SECURITY_TODO.md`); elsewhere, prefer stable tags over pre-release ones.
4. Remove the old tag's entries from `.github/cve-ignore.yml` in the same commit (the daily CVE scan fails on a
   suppression for an image that's no longer deployed). If the new version still has the CVE, the scan reports it
   again, to suppress afresh or not. See `cve-scan.yml` in [`ci-and-linting.md`](ci-and-linting.md).
5. `docker compose up --build -d <service> --wait` to apply, then check the healthcheck goes green and check
   logs before considering it done.
6. Some release notes are worth watching for a specific feature:
   - **Tracearr**: mapping OIDC groups to roles, and creating people from OIDC (asked for in
     [discussion #1564](https://github.com/connorgallopo/Tracearr/discussions/1564)). If it ships, tell the owner: roles could
     then be managed in LLDAP (README "Tracearr" has the TODO with the steps).

## Database major-version upgrades

Several services run their own Postgres (or PostGIS) instance as a `-db` sidecar. README.md has a full,
copy-pasteable runbook per service (Authelia, Diurnal, Homebox, Reitti, Jellystat, Linkwarden, LLDAP, RomM, SonarQube, Tandoor) — read the relevant section there rather than reconstructing the steps here, since the exact
`pg_dump`/`pg_restore` flags and `docker compose down` service lists differ slightly per service (some use
`-cC` plain-SQL dumps, some use `-Fc` custom-format dumps with `pg_restore --clean --if-exists`).

`tracearr-db` is the exception: it is TimescaleDB, whose dumps need extra restore steps, and README "Tracearr DB" has no
tested runbook yet. Its image tag pins PostgreSQL and TimescaleDB together (`pg18.7-ts2.32.3`); a TimescaleDB-only bump
also needs `ALTER EXTENSION timescaledb UPDATE;` (see the comment above its `image:`).

The shared shape across all of them:

1. `for f in env/*.env env/shared/*.env; do source "${f}"; done` (from the repo root) so `${SERVICE_DB_USER}` etc. are available in the shell.
2. Dump the current database *before* touching anything else.
3. `docker compose down <service> <service>-db` (and any cache/tile-cache sidecars).
4. Bump the Postgres/PostGIS image version in `compose/<service>.yml`.
5. **Delete (after copying elsewhere) the storage directory** for `<service>-db` — Postgres major-version
   upgrades aren't in-place; the data directory format changes.
   Then recreate it empty, owned by the UID in the `-db` service's `user:` line
   (`sudo install -d -o <uid> -g <gid> ./storage/<service>-db/`): Docker creates a missing bind-mount directory as
   `root`, and a non-root Postgres then fails with `mkdir: can't create directory ... Permission denied`.
   If a `-db` service's `user:` changes, update its README
   runbook (its own section and "Combined") in the same change.
6. Bring up only the new `-db` container with `--wait`, restore the dump into it, then bring up the
   application container(s).

Don't skip step 2 or step 5's "copy elsewhere first" — there's no automated rollback if the restore fails
partway through.

## New service, not an upgrade

Adding a brand-new service isn't covered here — see `compose-hardening.md` for the baseline every service
needs and `reverse-proxy-and-auth.md` for exposing it through Traefik/Authelia.
