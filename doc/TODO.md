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
stores the avatar as JPEG bytes in `jpegPhoto` and serves it at no URL. Waiting for LLDAP to add one (owner, 2026-12-30), requested
upstream in [lldap#1557](https://github.com/lldap/lldap/issues/1557), rather than building a service of our own for it. Check for it on every
LLDAP upgrade. When it ships, give Authelia the URL as a user attribute (`attributes.picture`, or a derived attribute if it can be built from
the username), and add `picture` to the clients' claims policies. Linkwarden ignores `picture` (raised upstream in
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

- **Tracearr:** its OIDC and Better Auth secrets have no `_FILE` variable in 3.5.0, unlike its others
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
- **Bazarr's Whisper subtitles:** replace the old ones that only Whisper can make, once a release of
  [whisper-asr-webservice](https://github.com/ahmetoner/whisper-asr-webservice/releases) has `ASR_NO_REPEAT_NGRAM_SIZE`
  ([PR #402](https://github.com/ahmetoner/whisper-asr-webservice/pull/402), raised 2026-12-30). Without it, Whisper sometimes repeats one line
  over and over in place of the real dialogue. Still missing in 2.0.1. If the PR is closed, check whether the maintainer added
  the setting themselves, perhaps under another name. Then:
  1. Upgrade `whisper`, and set `ASR_NO_REPEAT_NGRAM_SIZE: "5"` in `compose/bazarr.yml` (in tests, it removed every loop)
  2. Put the Main language profile back on SpongeBob SquarePants and Sailor Moon in Bazarr. It was taken off them on 2026-12-30, as cartoons
     had the most repeated lines (182 episodes have no subtitles)
  3. Replace Judge Judy's first: run `~/whisper-subtitles/replace_subtitles.py --only "Judge Judy"` on Main, and answer `w`. On hold until
     then (owner, 2026-12-30). It has about 3,420 of the 4,332 subtitles left, so at about 8 minutes each it needs around 19 days. The old
     ones stay in place until their turn. **Download Only Monitored** must be off in Bazarr, or it won't replace those of unmonitored
     shows, such as this one, once they're deleted
  4. Then scan again for what is left: run the script without `--only`, which looks for the other shows' subtitles on every site before it
     asks about Whisper. Also look for those that Whisper made before the upgrade, which the script won't replace again, and redo
     them. Each ends with a "Generated by Whisper" line

  Before then, turn the Whisper provider back on in Bazarr once OpenSubtitles (about 20 downloads a day) has nothing more to give. The
  owner is turning it off for a few days, after 139 subtitles were deleted on 2026-12-30: those Whisper made on 2026-12-29, and 114 old
  ones that no site had. The copies are in `~/whisper-subtitles/backup-deleted-2026-12-30`
- **Shelfmark:** look for a Discord bot that takes book requests, as Doplarr does for films. A quick search (2026-12-29) found none for
  Shelfmark, only for Chaptarr and Bookshelf, and Seerr itself doesn't do books. Shelfmark has requests of its own, on its site.
- **Shelfmark's metadata script:** remove `docker/shelfmark/scripts/write_metadata.py` once AudioBookShelf can prefer an ebook's metadata and
  cover over the audiobook's, and Shelfmark can write the series itself
  ([shelfmark#866](https://github.com/calibrain/shelfmark/issues/866)).
- **SonarQube database:** move it to PostgreSQL 19 once SonarQube supports it.

## Hardening

### Read-only root filesystems

19 services still have a writable root filesystem. The owner wants dedicated time for this (2026-12-31), so don't start on it as part of
other work. For each one: test it as in [Read-only root filesystem](../.claude/reference/compose-hardening.md#read-only-root-filesystem),
then set `read_only: true`, or write the reason it can't be beside its config. Either way, update its entry in `EXCEPTIONS` in
`.github/scripts/check_compose_baseline.py`.

- **Probably simple:** AutoKuma (Main and SER), Recyclarr and `dispatcharr-celery`
- **linuxserver images, run with `user:`:** Bazarr, Lidarr, Prowlarr, qBittorrent, Radarr and Sonarr. One that works should settle the rest
- **Other apps:** Homarr, RomM, SonarQube, Tandoor and Tunarr
- **Probably not possible:** Dispatcharr, Emby and the two RomM webstations, whose init starts as root and changes files in the image

## Maintenance

- **Logs of every container:** repeat the review with the `log-review` Claude skill once the containers have run for a week. The first
  pass was on 2026-12-27, but most of them had been recreated a day or two before, so their logs were short.
- **Access logs:** repeat the review with the `access-log-review` Claude skill in the week of 2027-01-04. Check that Dispatcharr's
  page no longer floods Authelia with token refreshes (fixed 2026-12-28), and that no new secrets reach Loki unmasked.
- **\*arr allowed hosts:** on 2027-01-04, check on Main that no app was refused by the host names set on 2026-12-30. Only the `==` headings
  means nothing was. If a name that is needed shows up, add it to that app's `ALLOWEDHOSTS` line in `compose/`:

  ```bash
  for a in radarr sonarr lidarr prowlarr; do echo "== $a"; docker logs "$a" 2>&1 | grep 'does not match an allowed host' | sort | uniq -c; done
  ```
