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

## Secrets

### More secrets from files

Move more secrets out of `environment:`, so that they don't show in `docker inspect`. The apps below still have some there; every other
app's come from files, apart from LLDAP's database password ([accepted risk 11](../.claude/security-register.md#accepted-risks)) and the
Discord webhook in `autokuma-ser`'s labels, which AutoKuma has no other place for. Checked in the source at the pinned versions (2026-12-28):

- **Possible, but not tested:** Reitti (Spring's `configtree:`, which its documentation doesn't mention) and SonarQube (its database password
  in a mounted `sonar.properties`)
- **Tracearr:** its OIDC and Better Auth secrets have no `_FILE` variable in 3.3.3, unlike its others
- **No file option:** Apprise, Dispatcharr, Homebox, Linkwarden and traefik-kop. FileBrowser's would mean making its whole `config.yaml`
  a secret, so it stays as it is

A database's password is only worth moving if its app reads it from a file too, or it still shows there.

[How secrets reach the containers](../.claude/reference/secrets-and-env.md) has the pattern, and what a `read_only` service needs.

## Apps

- **AutoKuma:** upgrade once a release has [PR #198](https://github.com/BigBoot/AutoKuma/pull/198) (the maintainer was asked to look
  at it on 2026-12-27). Until then, both AutoKumas log `Updating notification` on every sync. 2.0.0 takes the `applyExisting` key that
  Uptime Kuma adds to a notification for a change, and saves the same settings again. It's harmless.
- **Dispatcharr:** once a release stops its page from refreshing its token forever, remove the `dispatcharr-api` router from
  `compose/emby.yml`, and `middleware_script-request.yml` if nothing else uses it. Still in 0.35.1, and not reported
  upstream (owner, 2026-12-28), so check `logout()` in its `frontend/src/store/auth.jsx` on each upgrade.
- **Ottrbox:** look for an alternative, as it seems unmaintained (the last commit was in January 2026) and has a known-exploited CVE with no
  fix (below). It needs share links that work without an account, with optional passwords and expiry dates, and OIDC sign-in. Once it's
  replaced, remove `middleware_strip-content-encoding.yml` too, if nothing else uses it.
- **Readarr:** remove it once [Shelfmark](apps/shelfmark.md), its replacement, has worked for a while. It's retired upstream, and its
  qBittorrent client is turned off (2026-12-17): qBittorrent 5.3.1 sends an empty reply to a successful login, but Readarr only accepts
  `Ok.`. Unpackerr, Prowlarr, Authelia, Homarr, nzb360 and the backup export all have settings for it too.
- **Shelfmark:** look for a Discord bot that takes book requests, as Doplarr does for films. A quick search (2026-12-29) found none for
  Shelfmark, only for Chaptarr and Bookshelf, and Seerr itself doesn't do books. Shelfmark has requests of its own, on its site.
- **Shelfmark's metadata script:** remove `docker/shelfmark/scripts/write_metadata.py` once AudioBookShelf can prefer an ebook's metadata and
  cover over the audiobook's, and Shelfmark can write the series itself
  ([shelfmark#866](https://github.com/calibrain/shelfmark/issues/866)).
- **Send new ebooks to a Kindle (wanted):** when an ebook is added to a chosen person's AudioBookShelf library, send it to their Kindle by
  itself, as **Send to Kindle** does by hand. AudioBookShelf 3.0.1 can't: its notifications don't cover new books. Either:
    - Ask for it upstream, in AudioBookShelf (none found in a quick search, 2026-12-29). Shelfmark has an open request to email a book as
      well as saving it ([shelfmark#1406](https://github.com/calibrain/shelfmark/issues/1406)), which would cover its own downloads.
    - Build it: have Shelfmark's metadata script call AudioBookShelf's `POST /api/emails/send-ebook-to-device`, with an API key that acts
      as that person. This misses books copied in by hand, which would need a small service watching the library instead.
- **Audiobooks:** find a way to turn the MP3 ones into a single M4B, as Shelfmark also downloads MP3s. AudioBookShelf can make an M4B
  itself (a book's **Tools** tab), but its books folder is read-only.
- **SonarQube database:** move it to PostgreSQL 19 once SonarQube supports it.

## Known-exploited CVEs with no fix

The daily image scan found these on 2026-12-28. An attacker could reach them, and the latest release of each app still has them. They are
suppressed in [`.github/cve-ignore.yml`](../.github/cve-ignore.yml), so the scan stays quiet about them until the image is bumped:

- **Ottrbox:** CVE-2026-111497, a memory bug in brotli decompression. Its Node.js decompresses request bodies before anyone signs in, so
  anyone who can open the site could reach it. Traefik now removes the `Content-Encoding` request header
  (`middleware_strip-content-encoding.yml`), which stops it except on LAN port `4020`. See Ottrbox under "Apps".
- **Readarr:** CVE-2026-111497, in its bundled .NET 6, which decompresses replies from the sites it queries. See Readarr under "Apps".

## Maintenance

- **Logs of every container:** repeat the review with the `log-review` Claude skill once the containers have run for a week. The first
  pass was on 2026-12-27, but most of them had been recreated a day or two before, so their logs were short.
- **Access logs:** repeat the review with the `access-log-review` Claude skill in the week of 2027-01-04. Check that Dispatcharr's
  page no longer floods Authelia with token refreshes (fixed 2026-12-28), and that no new secrets reach Loki unmasked.
