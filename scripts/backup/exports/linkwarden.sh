#!/usr/bin/env bash
# The 'linkwarden' container group's export, through Linkwarden's API (GET /api/v1/migration, the file that Settings >
# Account > Export Data downloads): for each user, a JSON file of their collections, links, tags and RSS subscriptions. It
# has no saved pages (screenshots, PDFs), which are only in storage/linkwarden/. Import Links > From Linkwarden, on the same
# page, loads it, also on a new instance.
#
# Run by backup.sh while Linkwarden is still up (see "Exports" in lib.sh). By hand, as root, from anywhere:
#   sudo scripts/backup/exports/linkwarden.sh main <output dir>
#
# One access token per user, as a token only opens its owner's links: BACKUP_LINKWARDEN_TOKENS in env/backup.env. It calls
# Linkwarden's port on Main itself, not its public URL. The files are named
# linkwarden-export_<name>_v<version>_<local time>.json, e.g. linkwarden-export_alice_v2.18.0_2026-12-28T01:15.json. If one
# user's export fails, the others are still taken, and it exits non-zero at the end.

set -Eeuo pipefail
# shellcheck source=../lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib.sh"
# shellcheck source=lib/api.sh
source "${EXPORTS_DIR}/lib/api.sh"

[[ $# -eq 2 && -d "$2" ]] || die "Usage: $(basename "$0") <host> <output dir>"
out="$2"
umask 077
load_config
if ! declare -p BACKUP_LINKWARDEN_TOKENS &>/dev/null || [[ ${#BACKUP_LINKWARDEN_TOKENS[@]} -eq 0 ]]; then
  die "BACKUP_LINKWARDEN_TOKENS is empty in env/backup.env"
fi
main_ip="$(base_env MAIN_HOST_IP)" || die "Linkwarden's export failed"
readonly URL="http://${main_ip}:4017/api/v1"  # The port published in compose/linkwarden.yml

version="$(curl --fail --silent --show-error --max-time 30 "${URL}/config" | jq -r '.response.INSTANCE_VERSION // empty' 2>/dev/null)" ||
  die "Linkwarden didn't answer (is it running?)"
version="${version#v}"
check_version Linkwarden "${version}"

failed=0
for entry in "${BACKUP_LINKWARDEN_TOKENS[@]}"; do
  # Never print the entry itself: it may be a bare token
  if [[ ! "${entry}" =~ ^([0-9A-Za-z._-]+)=([^[:space:]]+)$ ]]; then
    warn "Skipped an entry of BACKUP_LINKWARDEN_TOKENS that isn't \"<name>=<access token>\""
    failed=$((failed + 1))
    continue
  fi
  name="${BASH_REMATCH[1]}" key="${BASH_REMATCH[2]}"
  file="${out}/linkwarden-export_${name}_v${version}_$(date +%Y-%m-%dT%H:%M).json"
  if [[ -e "${file}" ]]; then
    warn "Skipped a second entry for '${name}' in BACKUP_LINKWARDEN_TOKENS"
    failed=$((failed + 1))
  elif ! bearer "${key}" --output "${file}" "${URL}/migration"; then
    rm -f "${file}"
    warn "Linkwarden's export for '${name}' failed (is their access token still valid?)"
    failed=$((failed + 1))
  else
    keep_json "${file}" '.collections | type == "array"' || failed=$((failed + 1))
  fi
done
[[ "${failed}" -eq 0 ]] || die "${failed} of Linkwarden's ${#BACKUP_LINKWARDEN_TOKENS[@]} exports failed"
