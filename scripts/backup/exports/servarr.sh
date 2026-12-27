#!/usr/bin/env bash
# The 'servarr' container group's export: Radarr's, Sonarr's, Lidarr's and Readarr's own backups, through their APIs
# (how, and what is in them, is in lib/arr.sh). The group's other services, Recyclarr and Unpackerr, have none.
#
# Run by backup.sh while the apps are still up (see "Exports" in lib.sh). By hand, as root, from anywhere:
#   sudo scripts/backup/exports/servarr.sh main <output dir>
#
# The files keep the apps' own names, e.g. radarr_backup_v7.1.2.11099_2026.12.27_22.11.08.zip. All four run at once. If
# one fails, the others are still taken, and it exits non-zero at the end.

set -Eeuo pipefail
# shellcheck source=../lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib.sh"
# shellcheck source=lib/arr.sh
source "${EXPORTS_DIR}/lib/arr.sh"

[[ $# -eq 2 && -d "$2" ]] || die "Usage: $(basename "$0") <host> <output dir>"
umask 077

# The ports published in compose/servarr.yml, and each app's API version
pids=()
arr_export radarr 4000 v3 "$2" & pids+=($!)
arr_export sonarr 4001 v3 "$2" & pids+=($!)
arr_export lidarr 4002 v1 "$2" & pids+=($!)
arr_export readarr 4004 v1 "$2" & pids+=($!)
failed=0
for pid in "${pids[@]}"; do wait "${pid}" || failed=$((failed + 1)); done
[[ "${failed}" -eq 0 ]] || die "${failed} of the ${#pids[@]} *arr exports failed"
