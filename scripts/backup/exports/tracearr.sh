#!/usr/bin/env bash
# The 'tracearr' container group's export: Tracearr's own backup, as Settings > Backup > Create Backup makes it. A zip of
# a pg_dump of its database and the versions it was made with. Tracearr's API only gives backups to a signed-in owner, so
# this runs the script the image has for it, inside the container, which needs no key.
# https://github.com/connorgallopo/Tracearr/blob/main/apps/server/scripts/backup.ts
#
# What it adds to the dump of tracearr-db: Tracearr's own restore (Settings > Backup) can load a backup made on an older
# TimescaleDB version, which restore.sh can't.
#
# Run by backup.sh while Tracearr is still up (see "Exports" in lib.sh). By hand, as root, from anywhere:
#   sudo scripts/backup/exports/tracearr.sh main <output dir>
#
# The file keeps Tracearr's own name, e.g. tracearr-backup-20261228-011500.zip. It is then deleted from Tracearr, so that
# only its scheduled backups, and those made by hand, stay in storage/tracearr/backup/.

set -Eeuo pipefail
# shellcheck source=../lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib.sh"
# shellcheck source=lib/api.sh
source "${EXPORTS_DIR}/lib/api.sh"

[[ $# -eq 2 && -d "$2" ]] || die "Usage: $(basename "$0") <host> <output dir>"
host="$1"
umask 077
load_config

in_tracearr() { host_compose "${host}" exec -T tracearr "$@" </dev/null; }

# Only the image's entrypoint reads DATABASE_URL_FILE, and 'exec' doesn't go through it
# shellcheck disable=SC2016  # Expanded by the container's shell
reply="$(in_tracearr sh -c 'DATABASE_URL="$(cat "${DATABASE_URL_FILE}")" exec node apps/server/scripts/backup.ts --json')" || die "Tracearr's backup failed (is it running?)"
path="$(tail -n 1 <<<"${reply}" | jq -r '.filePath // empty' 2>/dev/null)" || path=""
[[ "${path}" =~ ^/[0-9A-Za-z/_-]+/tracearr-backup-[0-9]+-[0-9]+\.zip$ ]] || die "Unexpected path for Tracearr's backup: '${path}'"

file="$2/${path##*/}"
rc=0
in_tracearr cat "${path}" >"${file}" || { rm -f "${file}"; rc=1; }
[[ "${rc}" -ne 0 ]] || keep_zip "${file}" || rc=1
in_tracearr rm -f "${path}" "${path%.zip}.meta.json" ||
  warn "Couldn't delete ${path##*/} from Tracearr: delete it under Settings > Backup"
[[ "${rc}" -eq 0 ]] || die "Tracearr's export failed"
