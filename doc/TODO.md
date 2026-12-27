# TODO list

Planned work, with what is already known about each item. Security findings are kept apart, in the
[security register](../.claude/security-register.md).

Remove an item once it's done.

## Backups

### Off-site copy

Add an off-site copy of the restic repository, plus some other files (1-2 TB at most). On hold (2026-12-27), after comparing providers
for an emergency copy, where cost matters more than speed. Check the prices again before starting:

- **Leading option: AWS S3 Glacier Deep Archive, US West (Oregon)**: about US$1 per TB a month, but a full restore costs about
  US$85 per TB (mostly download fees) and takes up to 48 hours to start, and files are billed for at least 180 days, so
  prune rarely. restic's [cold storage support](https://restic.readthedocs.io/en/stable/faq.html) is early alpha; the
  fallback is to thaw and download the whole repository, then use restic normally
- **Simpler option: Hetzner Storage Box**: €3.20 a month for 1 TB or €10.90 for 5 TB, over SFTP, with free restores
- Dearer: Backblaze B2 (US$6.95 per TB a month), IDrive e2 (US$6) and Wasabi (US$7.99), the last two with a 1 TB minimum
- Either way: [copy](https://restic.readthedocs.io/en/stable/045_working_with_repos.html#copying-snapshots-between-repositories)
  the snapshots to a second repository created with `--copy-chunker-params`, back the other files up straight to it (so they
  take no NAS space), and test a restore before relying on it

### More app exports

- Add an [export script](backups.md#full-backups) for each other app with a backup or export in its API (e.g. the *arr apps'
  **Backup Now**). Diurnal and LANCensus have one.

### Tracearr database upgrades

Write and test a runbook for a major upgrade of `tracearr-db`. It's TimescaleDB, whose dumps need extra steps, which
`PG_RESTORE_SCRIPT` in `scripts/backup/lib.sh` already does when restoring a backup. The [usual steps](database-upgrades.md) don't apply.

## Sign-in

### Avatars from LLDAP

Avatars set in LLDAP don't reach OIDC apps. Authelia's `picture` claim must be an image URL, but LLDAP (v0.6.4)
stores the avatar as JPEG bytes in `jpegPhoto` and serves it at no URL (requested upstream in
[lldap#1557](https://github.com/lldap/lldap/issues/1557)). Chosen fix (2026-12-26): a small service that reads `jpegPhoto`
over LDAP and serves each user's avatar at a URL. Authelia then needs that URL as a user attribute: check whether 4.39's
derived attributes (built from the username) can feed the standard `picture` claim, or else store it in a custom LLDAP
attribute mapped with `attributes.picture`. Then add `picture` to the clients' claims policies. It's bespoke, so drop it
once lldap#1557 ships; the avatars would be readable without a login. Linkwarden ignores `picture` (raised upstream in
[linkwarden#1972](https://github.com/linkwarden/linkwarden/issues/1972)), so its users still upload a photo there.

### Tracearr roles from groups

Manage Tracearr's roles through LLDAP groups, once it supports that: requested upstream in
[discussion #1564](https://github.com/connorgallopo/Tracearr/discussions/1564). Check for it on every Tracearr upgrade. When it ships, add
the `groups` scope to the `Tracearr OIDC` client in Authelia, split `tracearr_admins` into admin and member groups, and drop the steps for
each person from [Tracearr's page](apps/tracearr.md#users).

## Apps

- **AutoKuma:** upgrade once a release has [PR #198](https://github.com/BigBoot/AutoKuma/pull/198) (the maintainer was asked to look
  at it on 2026-12-27). Until then, both AutoKumas log `Updating notification` on every sync. 2.0.0 takes the `applyExisting` key that
  Uptime Kuma adds to a notification for a change, and saves the same settings again. It's harmless.
- **Readarr:** replace it or rework it, as it's retired upstream. Its qBittorrent client is turned off (2026-12-17): qBittorrent 5.3.1
  sends an empty reply to a successful login, but Readarr only accepts `Ok.`.
- **Reitti:** send its notifications through Apprise.
- **SonarQube:** move its database to PostgreSQL 19 once SonarQube supports it.

## Maintenance

- **Logs of every container:** repeat the review with the `log-review` Claude skill once the containers have run for a week. The first
  pass was on 2026-12-27, but most of them had been recreated a day or two before, so their logs were short.
