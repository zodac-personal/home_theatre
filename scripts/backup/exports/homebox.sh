#!/usr/bin/env bash
# The 'homebox' container group's export, through Homebox's API: for each collection, the zip that Collection settings >
# Backups > Export makes, attachments included. Import on the same page loads it into an empty collection, also on a new
# instance. What it leaves out is in doc/apps/homebox.md.
#
# Run by backup.sh while Homebox is still up (see "Exports" in lib.sh). By hand, as root, from anywhere:
#   sudo scripts/backup/exports/homebox.sh main <output dir>
#
# BACKUP_HOMEBOX_API_KEY in env/backup.env is one user's API key, and covers every collection that user is in (one that
# only other users are in is left out). It calls Homebox's port on Main itself, not its public URL. The files are named
# homebox-export_<collection>_v<version>_<local time>.zip, e.g. homebox-export_Home_v0.27.1_2026-12-28T01:15.zip. Homebox
# keeps every export until it's deleted, so each is deleted from it once downloaded. If one collection's export fails, the
# others are still taken, and it exits non-zero at the end.

set -Eeuo pipefail
# shellcheck source=../lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib.sh"
# shellcheck source=lib/api.sh
source "${EXPORTS_DIR}/lib/api.sh"

[[ $# -eq 2 && -d "$2" ]] || die "Usage: $(basename "$0") <host> <output dir>"
out="$2"
umask 077
load_config
key="${BACKUP_HOMEBOX_API_KEY:-}"
[[ -n "${key}" ]] || die "BACKUP_HOMEBOX_API_KEY is empty in env/backup.env"
main_ip="$(base_env MAIN_HOST_IP)" || die "Homebox's export failed"
readonly URL="http://${main_ip}:4011/api/v1"  # The port published in compose/homebox.yml

version="$(curl --fail --silent --show-error --max-time 30 "${URL}/status" | jq -r '.build.version // empty' 2>/dev/null)" ||
  die "Homebox didn't answer (is it running?)"
version="${version#v}"
check_version Homebox "${version}"
collections="$(bearer "${key}" "${URL}/groups/all" | jq -r '.[] | [.id, .name] | @tsv')" ||
  die "Homebox didn't list its collections (is the API key still valid?)"
[[ -n "${collections}" ]] || die "The API key's user is in no Homebox collection"
end=$((SECONDS + API_TIMEOUT))  # For all of the collections

# 'export_collection <id> <name>'
export_collection() {
  local tenant="X-Tenant: $1" name id status="" reply file rc=0
  name="$(printf %s "$2" | tr -cs '0-9A-Za-z._-' '-')"
  file="${out}/homebox-export_${name}_v${version}_$(date +%Y-%m-%dT%H:%M).zip"
  # Two collections can have the same name
  [[ ! -e "${file}" ]] || file="${file/_v${version}_/-${1%%-*}_v${version}_}"
  if ! id="$(bearer "${key}" --header "${tenant}" --request POST "${URL}/group/exports" | jq -er '.id')"; then
    warn "Homebox didn't take the request to export '$2'"
    return 1
  fi
  while [[ ! "${status}" =~ ^(completed|failed)$ ]]; do
    if ((SECONDS >= end)); then
      warn "Homebox's export of '$2' wasn't done in time (${API_TIMEOUT} seconds for all of them): delete it under Collection settings > Backups"
      return 1
    fi
    sleep 1
    reply="$(bearer "${key}" --header "${tenant}" "${URL}/group/exports/${id}")" || continue
    status="$(jq -r '.status // empty' <<<"${reply}")"
  done
  if [[ "${status}" == failed ]]; then
    warn "Homebox's export of '$2' failed: $(jq -r '.error // "no reason given"' <<<"${reply}" | head -n 1 | cut -c 1-300)"
    rc=1
  elif ! bearer "${key}" --header "${tenant}" --output "${file}" "${URL}/group/exports/${id}/download"; then
    rm -f "${file}"
    warn "Homebox's export of '$2' couldn't be downloaded"
    rc=1
  else
    keep_zip "${file}" || rc=1
  fi
  bearer "${key}" --header "${tenant}" --request DELETE --output /dev/null "${URL}/group/exports/${id}" ||
    warn "Couldn't delete the export of '$2' from Homebox: delete it under Collection settings > Backups"
  return "${rc}"
}

failed=0
while IFS=$'\t' read -r id name <&3; do
  export_collection "${id}" "${name}" || failed=$((failed + 1))
done 3<<<"${collections}"
[[ "${failed}" -eq 0 ]] || die "${failed} of Homebox's $(wc -l <<<"${collections}") collections weren't exported"
