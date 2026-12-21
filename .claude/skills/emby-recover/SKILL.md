---
name: emby-recover
description: Recover a damaged Emby server (typically after a NAS dropout made Emby drop media from its library) from the Backup & Restore plugin's nightly recovery points. Use when the owner asks to recover/restore Emby, roll Emby back to a previous day, or list Emby's recovery points. Lists and validates recovery points, takes a full safety copy of ./storage/emby, then guides the owner through the plugin's own restore.
---

# Emby recovery

Emby runs on **Main** (`compose/emby.yml`, included by `docker-compose.yml`). The **Backup & Restore** plugin
(`MBBackup`) runs nightly at 00:10 (local time) into `storage/emby/backup/`:

- `Emby Server Databases - <date> 00.10.0/`: dated database sets (`library.db` holds the library *and* every
  user's watch history). These are the **recovery points**. The last **14** are kept (the plugin's retention setting,
  `BackupRetention` in `storage/emby/config/plugins/configurations/MBBackup.xml`; raised from 5 on 2026-12-04 so a
  dropout noticed late still has a good point). From 2026-12-13 (once the new
  retention has filled up), fewer than 14 sets means the backups have stopped or the setting has changed: say so.
- `embyserver-backup-full/`: config, users and plugin settings, **overwritten every night**. Since 2026-12-21 it also
  holds the library metadata (`BackupMetadataLibrary` in `MBBackup.xml`, about 13 GB): artwork and intro-detection
  fingerprints. When Emby drops a series it also deletes the series' `/config/metadata/library/` folders, so without
  this a restore brings back the database but Emby spends many hours re-fingerprinting and re-downloading artwork
  (the 2026-12-21 recovery: 20k folders deleted). Being one copy overwritten nightly, it may not survive a dropout
  that isn't restored before the next 00:10 run. Check `BackupMetadataLibrary` is still `true` and say so if not.

## Ground rules

- **Restore only with the plugin's own Restore page** (upstream:
  <https://emby.media/support/articles/Backup-Restore-Earlier-Backup.html>). Never copy database files into
  `storage/emby/config/` yourself, and never merge or edit DBs: the owner wants nothing beyond what Emby supports.
- **Always take the full safety copy (step 3) first**, and delete it **only after the owner explicitly confirms**
  the recovery worked.
- **A full library rescan is a last resort.** The library takes days to scan. Don't offer it as the fix unless
  no usable recovery point exists, and say how long it takes.
- **What you can't do from the sandbox:** run Docker against the hosts (the sandbox's Docker is separate), reach
  Emby's web UI or API, or see the NAS media paths. The owner runs those steps **in a terminal on Main, from the
  repo root**. A `!` command in this session runs in the sandbox, not on Main, so don't suggest one for them.
- Before checking each step, wait for the owner to say it's done. Ask questions with `AskUserQuestion`.

## Steps

### 1. Triage and list the recovery points

Ask what happened and roughly when, unless they've already said. Then run the read-only check (about 30 s; safe
while Emby runs):

```bash
python3 -I .claude/skills/emby-recover/scripts/emby_db_check.py
```

It prints one row per recovery point plus the live DB:
- **files**: library items backed by a media file.
- **played** and **resume**: watch-history rows.
- **latest play**: the newest watch recorded in that point.
- **integrity**: SQLite's built-in corruption check.
- **flag**: `POSSIBLE DROPOUT` when the files count is well below the highest seen, meaning Emby had dropped media
  by then.

Show the owner the table and recommend **the newest point that is not flagged and was created before the incident**.
"Recover from yesterday" means the newest such point; if that's flagged, step back further and say so. Tell them
what they'll lose: anything watched after that point's *latest play*. Confirm the chosen point with
`AskUserQuestion`. If every point is flagged or fails integrity, stop and discuss: that's the rescan / older-copy
conversation.

**Timing:** the next 00:10 run rotates out the oldest point and overwrites the full backup. If it's close to
midnight, say so. Step 3's copy also preserves `storage/emby/backup/`, so the chosen point is safe once it's done.

### 2. Make sure the NAS is back, then stop Emby

Restoring while the media is still missing just makes Emby drop it again. Ask the owner to confirm the NAS media
is mounted and visible on Main. Then ask them to run, on Main:

```bash
docker compose stop emby
docker compose ps emby   # should show nothing running
```

When they confirm, check that SQLite has closed the databases cleanly: no `*-wal` files should be left. If any
remain, ask them to double-check that Emby is stopped before going on.

```bash
ls storage/emby/config/data/*-wal 2>/dev/null || echo "no WAL files: databases closed"
```

### 3. Take the full safety copy (always)

Upstream's manual backup is "stop Emby, copy everything". Run it in the background: it's about 15 GB and 250k
files.

```bash
TS=$(date +%Y%m%d-%H%M); cp -a storage/emby "storage/emby-pre-recovery-$TS" && echo "copied to storage/emby-pre-recovery-$TS"
```

Shell variables don't carry over between commands, so note the printed folder name (`emby-pre-recovery-<timestamp>`)
and write it out in full from now on. Then verify the copy matches. Both lines must agree. If they don't, or `cp`
printed any error, stop and tell the owner; don't continue.

```bash
for d in storage/emby storage/emby-pre-recovery-<timestamp>; do echo "$(find "$d" | wc -l) files, $(du -sb "$d" | cut -f1) bytes  $d"; done
```

`storage/` is gitignored, so the copy never reaches git. There's plenty of disk space, but check `df -h storage`
if earlier copies are still around.

### 4. Start Emby

Ask the owner to run `docker compose start emby` on Main and wait until `docker compose ps emby` shows
`healthy`.

### 5. Owner restores through the plugin (upstream steps)

Walk them through Emby's documented "restore an earlier backup":

1. **Dashboard → Advanced → Backup & Restore**, then **Restore from Backup**.
2. Under **Restore Options**, choose the agreed recovery point from the drop-down.
3. Leave **Restore Server ID** ticked (same server).
4. Click **Restore from Backup** and confirm. Emby restarts by itself when it finishes.
5. Close the old browser tabs and log in again in a fresh one.

Upstream caveat: the restore uses "the last full backup data but the databases will be from the backup date you
select". So config, users, plugin settings and library metadata come from the latest full backup; library and watch
history come from the chosen date. If the 00:10 run has happened since the dropout, that full backup's metadata may
be from after the deletion: warn that artwork and intro markers for the dropped series will be regenerated (hours of
background work, artwork chosen by hand is lost), and that this is expected, not a failed restore.

### 6. Validate

Once they say it's back up, re-run the step 1 check. The **LIVE** row's files, played and resume counts should
match the chosen point (a few extra played rows is fine if someone has already watched something). Then have the
owner check in the UI:
- they can log in;
- the libraries show their usual contents;
- **Continue Watching** looks right for a couple of users;
- something watched before the chosen point shows as played.

### 7. Finish: only on the owner's confirmation

Ask with `AskUserQuestion` whether the recovery is confirmed good:

- **Confirmed:** delete the safety copy (`rm -rf storage/emby-pre-recovery-<timestamp>`, after showing the exact path).
- **Not good:** roll back to the safety copy, again upstream's manual restore:
  1. The owner stops Emby.
  2. You move the current `storage/emby` aside to `storage/emby-failed-<timestamp>`.
  3. You run `cp -a` to copy the safety copy back to `storage/emby`.
  4. The owner starts Emby.

  Then look at other recovery points together. Keep every copy until the owner says otherwise.

Finish with a short summary: the chosen point, the watch-history gap, the result of validation, and what was
deleted or kept.
