#!/usr/bin/env bash
# The 'bazarr' container group's export: Bazarr's own backup, through its API (/api/system/backups). What is in it, and
# why it's copied from storage/ and then deleted from Bazarr, is in lib/arr.sh. Whisper, in the same group, has nothing
# to export.
#
# Run by backup.sh while Bazarr is still up (see "Exports" in lib.sh). By hand, as root, from anywhere:
#   sudo scripts/backup/exports/bazarr.sh main <output dir>
#
# The file keeps Bazarr's own name, e.g. bazarr_backup_v1.6.3_2026.12.27_22.11.52.zip: Bazarr refuses to restore a file
# with any other form of name.

set -Eeuo pipefail
# shellcheck source=../lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib.sh"
# shellcheck source=lib/arr.sh
source "${EXPORTS_DIR}/lib/arr.sh"

[[ $# -eq 2 && -d "$2" ]] || die "Usage: $(basename "$0") <host> <output dir>"
umask 077
readonly CONFIG_DIR="${REPO_ROOT}/storage/bazarr/config"
api="$(arr_url 4009)/api/system/backups" || die "Bazarr's export failed"  # The port published in compose/bazarr.yml
key="$(awk '/^[^ ]/ { auth = ($1 == "auth:") } auth && $1 == "apikey:" { gsub(/["\047]/, "", $2); print $2; exit }' "${CONFIG_DIR}/config/config.yaml")"
[[ -n "${key}" ]] || die "No API key in Bazarr's config.yaml"

list() { arr_api "${key}" "${api}" | jq -ce '.data | map(.filename)'; }
before="$(list)" || die "Bazarr didn't answer (is it running?)"
arr_api "${key}" --request POST --output /dev/null "${api}" || die "Bazarr didn't take the request for a backup"

# Bazarr only queues the backup, and lists the file as soon as it starts writing it: wait until the zip is complete
name=""
end=$((SECONDS + ARR_TIMEOUT))
until [[ -n "${name}" ]] && zip_complete "${CONFIG_DIR}/backup/${name}" config.yaml; do
  ((SECONDS < end)) || die "Bazarr's backup wasn't done within ${ARR_TIMEOUT} seconds"
  sleep 1
  name="$(list | jq -r --argjson before "${before}" '. - $before | first // empty')" || name=""
  [[ -z "${name}" || "${name}" =~ ^bazarr_backup_v[0-9A-Za-z._-]+\.zip$ ]] || die "Unexpected name for Bazarr's backup: '${name}'"
done
rc=0
arr_save bazarr "${CONFIG_DIR}/backup/${name}" "$2" || rc=1
arr_api "${key}" --request DELETE --output /dev/null --data-urlencode "filename=${name}" "${api}" ||
  warn "Couldn't delete ${name} from Bazarr: delete it under System > Backup"
[[ "${rc}" -eq 0 ]] || die "Bazarr's export failed"
