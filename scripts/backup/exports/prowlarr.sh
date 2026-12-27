#!/usr/bin/env bash
# The 'prowlarr' container group's export: Prowlarr's own backup, through its API (how, and what is in it, is in
# lib/arr.sh). FlareSolverr, in the same group, has nothing to export.
#
# Run by backup.sh while Prowlarr is still up (see "Exports" in lib.sh). By hand, as root, from anywhere:
#   sudo scripts/backup/exports/prowlarr.sh main <output dir>
#
# The file keeps Prowlarr's own name, e.g. prowlarr_backup_v3.2.1.5872_2026.12.27_22.11.08.zip.

set -Eeuo pipefail
# shellcheck source=../lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib.sh"
# shellcheck source=lib/arr.sh
source "${EXPORTS_DIR}/lib/arr.sh"

[[ $# -eq 2 && -d "$2" ]] || die "Usage: $(basename "$0") <host> <output dir>"
umask 077
arr_export prowlarr 4016 v1 "$2" || die "Prowlarr's export failed"  # The port published in compose/prowlarr.yml
