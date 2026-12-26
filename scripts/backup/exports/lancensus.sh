#!/usr/bin/env bash
# The 'lancensus' container group's export, through LANCensus's API (GET /api/backup, the file Settings > Backup
# downloads): its devices with their names, notes and last IP addresses, and the device types, owners and rooms. LANCensus's
# Import page loads it, also on a new instance that has scanned already. The pg_dump of lancensus-db holds all of this
# and more (uptime, settings changed in the UI): this is the smaller, portable copy.
# https://github.com/zodac/LANCensus#automated-export
#
# Run by backup.sh while LANCensus is still up (see "Exports" in lib.sh). By hand, as root, from anywhere:
#   sudo scripts/backup/exports/lancensus.sh ser <output dir>
#
# It calls LANCensus's public URL from Main with BACKUP_LANCENSUS_API_KEY from env/backup.env (an admin's API key, made
# under Settings > API Key in LANCensus), so the key stays on Main and SER needs nothing extra. The file is named
# lancensus-export_v<version>_<local time>.json, e.g. lancensus-export_v1.0.0_2026-12-27T01:05.json, with the version
# LANCensus itself reports (GET /api/status, not the export's own 'version', which is its file format's).

set -Eeuo pipefail
# shellcheck source=../lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib.sh"

[[ $# -eq 2 && -d "$2" ]] || die "Usage: $(basename "$0") <host> <output dir>"
out="$2"
load_config
[[ -n "${BACKUP_LANCENSUS_API_KEY:-}" ]] || die "BACKUP_LANCENSUS_API_KEY is empty in env/backup.env"
# shellcheck disable=SC2016  # Expanded by the inner bash
domain="$(bash -c 'source "$1" && printf %s "${DOMAIN_NAME:-}"' _ "${REPO_ROOT}/env/base.env")"
[[ -n "${domain}" ]] || die "DOMAIN_NAME isn't set in env/base.env"

# 'api <path> <curl args...>': an authenticated request. The key goes to curl on stdin (--header @-), never on its
# command line, where 'ps' would show it
api() {
  local path="$1"
  shift
  printf 'Authorization: Bearer %s\n' "${BACKUP_LANCENSUS_API_KEY}" |
    curl --fail --silent --show-error --max-time 120 --header @- "$@" "https://lancensus.${domain}${path}"
}

version="$(api /api/status | jq -r '.version // empty' 2>/dev/null)" ||
  die "LANCensus didn't answer (is it running, and is the API key still valid?)"
[[ "${version}" =~ ^[0-9A-Za-z][0-9A-Za-z.+-]*$ ]] || die "LANCensus reported no usable version ('${version}')"
file="${out}/lancensus-export_v${version}_$(date +%Y-%m-%dT%H:%M).json"
if ! api /api/backup --output "${file}"; then
  rm -f "${file}"
  die "LANCensus's export failed (is it running, and is the API key still valid?)"
fi
if ! jq -e 'type == "object"' "${file}" >/dev/null 2>&1; then
  rm -f "${file}"
  die "LANCensus's export isn't a JSON object"
fi
log "  $(du -h "${file}" | cut -f1) (${file##*/})"
