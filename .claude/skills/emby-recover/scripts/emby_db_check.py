"""Read-only health check of Emby's library.db: live server vs the Backup & Restore plugin's dated sets.

Usage (from the repo root, on the host or in the sandbox):

    python3 -I .claude/skills/emby-recover/scripts/emby_db_check.py            # live + every recovery point
    python3 -I .claude/skills/emby-recover/scripts/emby_db_check.py --quick    # skip the slow integrity check
    python3 -I .claude/skills/emby-recover/scripts/emby_db_check.py A.db B.db  # specific files only

Diagnostics only: every DB is opened read-only (safe while Emby is running) and nothing is ever written.
The restore itself is done with the plugin's own "Restore from Backup" page, not by this script.
"""
import json
import sqlite3
import sys
from datetime import UTC, datetime
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[4]
EMBY_DIR = REPO_ROOT / "storage" / "emby"
LIVE_DB = EMBY_DIR / "config" / "data" / "library.db"
BACKUP_GLOB = "Emby Server Databases - *"

# A recovery point whose count of file-backed items is below this fraction of the highest count seen is flagged:
# that is what a NAS dropout looks like (Emby removed the items it could no longer see).
DROPOUT_RATIO = 0.95

QUERIES = {
    "files": "SELECT count(*) FROM MediaItems WHERE Path IS NOT NULL",
    "movies": "SELECT count(*) FROM MediaItems WHERE IsMovie = 1",
    "played": "SELECT count(*) FROM UserDatas WHERE played = 1",
    "resume": "SELECT count(*) FROM UserDatas WHERE playbackPositionTicks > 0",
    "last_play": "SELECT max(LastPlayedDateInt) FROM UserDatas",
}


def created(db_path: Path) -> str:
    info = db_path.parent / "backupinfo.json"
    if not info.is_file():
        return "live" if db_path == LIVE_DB else "-"
    stamp = json.loads(info.read_text(encoding="utf-8-sig")).get("DateCreated", "")
    return stamp[:16].replace("T", " ") + " UTC" if stamp else "?"


def check(db_path: Path, quick: bool) -> dict:
    conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
    try:
        stats = {name: conn.execute(sql).fetchone()[0] for name, sql in QUERIES.items()}
        stats["integrity"] = "skipped" if quick else conn.execute("PRAGMA integrity_check").fetchone()[0]
    finally:
        conn.close()
    last = stats["last_play"]
    stats["last_play"] = datetime.fromtimestamp(last, UTC).strftime("%Y-%m-%d %H:%M UTC") if last else "-"
    return stats


def discover() -> list[Path]:
    backups = (EMBY_DIR / "backup").glob(BACKUP_GLOB)
    points = sorted(p / "library.db" for p in backups if (p / "library.db").is_file())
    return points + ([LIVE_DB] if LIVE_DB.is_file() else [])


def main() -> None:
    args = sys.argv[1:]
    quick = "--quick" in args
    paths = [Path(a).resolve() for a in args if a != "--quick"] or discover()
    if not paths:
        sys.exit(f"No library.db found under {EMBY_DIR}")

    rows = []
    for path in paths:
        label = "LIVE (config/data)" if path == LIVE_DB else path.parent.name
        rows.append((label, created(path), check(path, quick)))

    most_files = max(stats["files"] for _, _, stats in rows)
    header = (f"{'recovery point':<42} {'created':<21} {'integrity':<9} {'files':>7} {'movies':>6} "
              f"{'played':>7} {'resume':>6}  {'latest play':<21} flag")
    print(header)
    print("-" * len(header))
    for label, when, s in rows:
        flag = "POSSIBLE DROPOUT: far fewer files" if s["files"] < most_files * DROPOUT_RATIO else ""
        print(f"{label:<42} {when:<21} {s['integrity']:<9} {s['files']:>7} {s['movies']:>6} "
              f"{s['played']:>7} {s['resume']:>6}  {s['last_play']:<21} {flag}")


if __name__ == "__main__":
    main()
