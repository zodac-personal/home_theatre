#!/usr/bin/env bash
# The 'diurnal' container group's export, through Diurnal's API (GET /api/v1/data/export, the file each user's Settings
# downloads): for each user, a zip of CSV files with their actions, counts, notes and settings, plus the files attached to
# their notes. Diurnal's import loads it, also on a new instance, and it replaces everything in that account. The
# pg_dump of diurnal-db holds every user, but its notes can only be read with env/secrets/diurnal_note_encryption_key: these
# zips are NOT encrypted (only the restic repository they go into is).
# https://github.com/zodac/diurnal#api-keys
#
# Run by backup.sh while Diurnal is still up (see "Exports" in lib.sh). By hand, as root, from anywhere:
#   sudo scripts/backup/exports/diurnal.sh main <output dir>
#
# One API key per user, as a key only opens its owner's diary: BACKUP_DIURNAL_API_KEYS in env/backup.env. It calls
# Diurnal's port on Main itself, not its public URL, so the decrypted notes never leave this host or pass through
# Cloudflare. The files are named diurnal-export_<name>_v<version>_<local time>.zip, e.g.
# diurnal-export_alice_v2.1.0_2026-12-27T01:05.zip. If one user's export fails, the others are still taken, and it
# exits non-zero at the end.

set -Eeuo pipefail
# shellcheck source=../lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib.sh"

[[ $# -eq 2 && -d "$2" ]] || die "Usage: $(basename "$0") <host> <output dir>"
out="$2"
umask 077
load_config
if ! declare -p BACKUP_DIURNAL_API_KEYS &>/dev/null || [[ ${#BACKUP_DIURNAL_API_KEYS[@]} -eq 0 ]]; then
  die "BACKUP_DIURNAL_API_KEYS is empty in env/backup.env"
fi
# shellcheck disable=SC2016  # Expanded by the inner bash
main_ip="$(bash -c 'source "$1" && printf %s "${MAIN_HOST_IP:-}"' _ "${REPO_ROOT}/env/base.env")"
[[ -n "${main_ip}" ]] || die "MAIN_HOST_IP isn't set in env/base.env"
readonly URL="http://${main_ip}:4021"  # The port published in compose/diurnal.yml

version="$(curl --fail --silent --show-error --max-time 30 "${URL}/api/v1/status" | jq -r '.version // empty' 2>/dev/null)" ||
  die "Diurnal didn't answer (is it running?)"
[[ "${version}" =~ ^[0-9A-Za-z][0-9A-Za-z.+-]*$ ]] || die "Diurnal reported no usable version ('${version}')"

# 'export_user <name> <key>': one user's zip. The key goes to curl on stdin (--header @-), never on its command line,
# where 'ps' would show it
export_user() {
  local name="$1" key="$2" file
  file="${out}/diurnal-export_${name}_v${version}_$(date +%Y-%m-%dT%H:%M).zip"
  if ! printf 'Authorization: Bearer %s\n' "${key}" |
    curl --fail --silent --show-error --max-time 120 --header @- --output "${file}" "${URL}/api/v1/data/export"; then
    rm -f "${file}"
    warn "Diurnal's export for '${name}' failed (is their API key still valid?)"
    return 1
  fi
  if [[ "$(head -c 4 "${file}" | od -An -tx1 | tr -d ' \n')" != 504b0304 ]]; then
    rm -f "${file}"
    warn "Diurnal's export for '${name}' isn't a zip file"
    return 1
  fi
  log "  $(du -h "${file}" | cut -f1) (${file##*/})"
}

failed=0
declare -A seen=()
for entry in "${BACKUP_DIURNAL_API_KEYS[@]}"; do
  # Never print the entry itself: it may be a bare key
  if [[ ! "${entry}" =~ ^([0-9A-Za-z._-]+)=([^[:space:]]+)$ ]]; then
    warn "Skipped an entry of BACKUP_DIURNAL_API_KEYS that isn't \"<name>=<API key>\""
    failed=$((failed + 1))
    continue
  fi
  name="${BASH_REMATCH[1]}" key="${BASH_REMATCH[2]}"
  if [[ -n "${seen[${name}]:-}" ]]; then
    warn "Skipped a second entry for '${name}' in BACKUP_DIURNAL_API_KEYS"
    failed=$((failed + 1))
    continue
  fi
  seen["${name}"]=1
  export_user "${name}" "${key}" || failed=$((failed + 1))
done
[[ "${failed}" -eq 0 ]] || die "${failed} of Diurnal's ${#BACKUP_DIURNAL_API_KEYS[@]} exports failed"
