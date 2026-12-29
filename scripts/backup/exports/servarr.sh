#!/usr/bin/env bash
# The 'servarr' container group's export: Radarr's, Sonarr's and Lidarr's own backups, through their APIs
# (how, and what is in them, is in lib/arr.sh). The group's other services, Recyclarr and Unpackerr, have none.
#
# Run by backup.sh while the apps are still up (see "Exports" in lib.sh). By hand, as root, from anywhere:
#   sudo scripts/backup/exports/servarr.sh main <output dir> [radarr|sonarr|lidarr]
#
# The files keep the apps' own names, e.g. radarr_backup_v7.1.2.11099_2026.12.27_22.11.08.zip. All three run at once, or only
# the one named. If one fails, the others are still taken, and it exits non-zero at the end.

set -Eeuo pipefail
# shellcheck source=../lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib.sh"
# shellcheck source=lib/arr.sh
source "${EXPORTS_DIR}/lib/arr.sh"

[[ ($# -eq 2 || $# -eq 3) && -d "$2" ]] || die "Usage: $(basename "$0") <host> <output dir> [radarr|sonarr|lidarr]"
[[ $# -eq 2 || " ${EXPORT_CONTAINERS[servarr]} " == *" $3 "* ]] || die "No export for '$3'"
umask 077

# The ports published in compose/servarr.yml, and each app's API version
pids=()
wanted() { [[ -z "${only}" || "${only}" == "$1" ]]; }
only="${3:-}"
if wanted radarr; then arr_export radarr 4000 v3 "$2" & pids+=($!); fi
if wanted sonarr; then arr_export sonarr 4001 v3 "$2" & pids+=($!); fi
if wanted lidarr; then arr_export lidarr 4002 v1 "$2" & pids+=($!); fi
failed=0
for pid in "${pids[@]}"; do wait "${pid}" || failed=$((failed + 1)); done
[[ "${failed}" -eq 0 ]] || die "${failed} of the ${#pids[@]} *arr exports failed"
