# TODO list

Planned work. Security findings and accepted risks are in the [security register](../.claude/security-register.md). Remove an item once it's done.

## Checks to do

- **2027-01-01, read-only file systems:** once the nightly jobs have run, check on Main that no container failed to write a file. Only the
  `==` headings means none did. Otherwise, remove that container's `read_only: true`, or give it a mount for the path:

  ```bash
  for c in autokuma recyclarr dispatcharr-celery sonarqube tunarr romm emby bazarr lidarr prowlarr qbittorrent radarr sonarr; do
    echo "== $c"
    docker logs "$c" 2>&1 | grep -iE 'read-only file system|EROFS|no space left'
  done
  ```

- **2027-01-04, \*arr allowed hosts:** check on Main that no app refused a host name it needs. Only the `==` headings means none did.
  Otherwise, add the name to that app's `ALLOWEDHOSTS` line in `compose/`:

  ```bash
  for a in radarr sonarr lidarr prowlarr; do echo "== $a"; docker logs "$a" 2>&1 | grep 'does not match an allowed host' | sort | uniq -c; done
  ```

- **Week of 2027-01-04, access logs:** repeat the review with the `access-log-review` Claude skill. Check that Dispatcharr's page no longer
  floods Authelia with token refreshes, and that no new secrets reach Loki unmasked.
- **Container logs:** repeat the review with the `log-review` Claude skill once the containers have run for a week.

## Off-site backup

On hold. Copy the restic repository off-site, plus some other files (1-2 TB at most). Cost matters more than speed. Check the prices again
first (these are from 2026-12-27):

- **AWS S3 Glacier Deep Archive, US West (Oregon), the leading option:** about US$1 per TB a month. A full restore costs about US$85 per TB and
  takes up to 48 hours to start. Files are billed for at least 180 days, so prune rarely. restic's
  [cold storage support](https://restic.readthedocs.io/en/stable/faq.html) is early alpha: without it, download the whole repository first
- **Hetzner Storage Box, the simpler option:** €3.20 a month for 1 TB or €10.90 for 5 TB, over SFTP, with free restores

[Copy](https://restic.readthedocs.io/en/stable/045_working_with_repos.html#copying-snapshots-between-repositories) the snapshots to a second
repository created with `--copy-chunker-params`, back the other files up straight to it, and test a restore.

## IoT network

Put the smart home devices on a VLAN of their own, so that one that is hacked can't reach the other devices or the hosts. No VLANs are set up yet.

- Find out whether the router (TP-Link HB410) can do it: its guest network may be enough, if it separates devices from the main one. Otherwise it
  needs a router or firewall that supports VLANs, and a switch and access points that do too.
- Decide what the VLAN may still reach, such as [AdGuard Home](apps/adguard-home.md) for DNS, and whether LANCensus should scan it.
- Until then, the router's **Condition Pool** can give a type of device its own range of addresses, which AdGuard can apply rules to. That only
  groups them: it doesn't separate them.

## Direct access to Main's apps at home

**Not confirmed:** to investigate once all the other [AdGuard Home](apps/adguard-home.md) work is done ([its plan](../.claude/adguard-home.md)).

At home, the public names of Main's apps would go straight to Main, not out through Cloudflare and SER. Each app keeps one address everywhere, and
streaming no longer depends on SER, which is on Wi-Fi. AdGuard would answer those names with Main's LAN IP, where a second Traefik listens on port
443, as DNS can't give a port. Away from home, nothing changes.

- **Traefik on Main:** on the LAN IP only, and never forwarded on the router. Test whether it can use the apps' existing labels, which
  `traefik-kop` reads. It needs LAN versions of the settings that rely on Cloudflare: the client certificate and the rate limit. TVs may need
  looser TLS settings.
- **Certificate:** a wildcard one from Let's Encrypt, through a DNS challenge. Its Cloudflare API token can edit the domain's DNS.
- **AdGuard:** one rewrite per app, and its redirect names. Tested on 1.0.3: a rewritten name gets no `AAAA` or `HTTPS` answer, so devices don't
  find Cloudflare that way.
- **Leave on the public route:** SER's and Oracle's apps, and the five that ask Authelia about every request (Dispatcharr, Lidarr, Navidrome,
  Prowlarr and qBittorrent).
- **Still needs SER:** new sign-ins through Authelia or LLDAP, Emby's LDAP users included.
- **Check** that the apps see each device's real IP. Start with Emby and Sonarr, on one device.

## Waiting for a release

Check these when upgrading the app.

- **AutoKuma:** upgrade once a release has [PR #198](https://github.com/BigBoot/AutoKuma/pull/198). Until then, both AutoKumas log
  `Updating notification` on every sync, which is harmless.
- **Dispatcharr:** once its page stops refreshing its token forever (`logout()` in its `frontend/src/store/auth.jsx`; still in 0.35.1, and not
  reported upstream), remove the `dispatcharr-api` router from `compose/emby.yml`, and `middleware_script-request.yml` if nothing else uses it.
- **Dispatcharr's Celery container:** each stop takes 10s and ends in a kill, as its start script ignores the stop signal (still in 0.35.1,
  reported in [Dispatcharr#2163](https://github.com/Dispatcharr/Dispatcharr/issues/2163)). Once it's fixed, remove the comment in `compose/emby.yml`.
- **LLDAP avatars:** OIDC apps need an image URL, which LLDAP doesn't have yet ([lldap#1557](https://github.com/lldap/lldap/issues/1557)). Once it
  does, set it in Authelia as `attributes.picture`, or as a derived attribute, and add `picture` to the clients' claims policies. Linkwarden
  ignores it ([linkwarden#1972](https://github.com/linkwarden/linkwarden/issues/1972)).
- **Secrets from files:** these still have secrets in `environment:`, with no file option: Tracearr (OIDC and Better Auth only), Apprise,
  Dispatcharr, Homebox, Linkwarden and traefik-kop. FileBrowser would need its whole `config.yaml` as a secret, so it stays as it is. So do
  AutoKuma's Discord webhook on SER, which can only be a label, and LLDAP's database password (accepted risk 11). Move a
  database's password only if its app can read it from a file too. The pattern is in
  [`secrets-and-env.md`](../.claude/reference/secrets-and-env.md).
- **Shelfmark:** remove `docker/shelfmark/scripts/write_metadata.py` once AudioBookShelf can prefer an ebook's metadata and cover over the
  audiobook's, and Shelfmark can write the series itself ([shelfmark#866](https://github.com/calibrain/shelfmark/issues/866)).
- **Python types:** nothing checks yet that the types in `docker/` are right, only that they are there. Add a type checker once
  `code-quality-config` has one (it is in its `TODO.md`).
- **SonarQube:** move its database to PostgreSQL 19 once SonarQube supports it.
- **Tracearr:** manage its roles through LLDAP groups once it can
  ([discussion #1564](https://github.com/connorgallopo/Tracearr/discussions/1564)). Add the `groups` scope to its Authelia client, split
  `tracearr_admins` into admin and member groups, and drop the steps for each person from [its page](apps/tracearr.md#users).
- **Whisper:** see below.

## Whisper subtitles

Whisper sometimes repeats one line over and over. In tests, `ASR_NO_REPEAT_NGRAM_SIZE` fixed that, but it needs a release with
[PR #402](https://github.com/ahmetoner/whisper-asr-webservice/pull/402) (not in 2.0.1). If the PR is closed, check whether the maintainer added the
setting under another name.

**Before then:** turn the Whisper provider back on in Bazarr once OpenSubtitles (about 20 downloads a day) has nothing more to give. The
subtitles deleted on 2026-12-30 are in `~/whisper-subtitles/backup-deleted-2026-12-30` on Main.

**Once it's released:**

1. Upgrade `whisper`, and set `ASR_NO_REPEAT_NGRAM_SIZE: "5"` in `compose/bazarr.yml`
2. In Bazarr, put the Main language profile back on SpongeBob SquarePants and Sailor Moon, and check that **Download Only Monitored** is off, or
   it won't replace the subtitles of unmonitored shows
3. On Main, run `~/whisper-subtitles/replace_subtitles.py --only "Judge Judy"`, and answer `w`. About 3,420 are left, which takes around 19 days
4. Run the script again without `--only`, for the other shows
5. Redo the subtitles that Whisper made before the upgrade, which the script skips. Each ends with a "Generated by Whisper" line

## Ideas

- **Discord bot for book requests**, as Doplarr is for films. None was found for Shelfmark (2026-12-29), which takes requests on its own site.
