#!/usr/bin/env bash
# The 'speedtest' container group's export, through Speedtest Watcher's API: the two files that Settings > Storage
# downloads. The data is every result and the connection monitoring history, and the settings are everything but sign-in.
# The same page imports both, also on a new instance. The settings hold the integrations' secrets, such as Apprise's key.
# https://github.com/remotesojourner/speedtest-watcher/blob/main/docs/api.md#storage-and-backups
#
# Run by backup.sh while Speedtest Watcher is still up (see "Exports" in lib.sh). By hand, as root, from anywhere:
#   sudo scripts/backup/exports/speedtest.sh ser <output dir>
#
# It calls the public URL from Main, as SER publishes no port for it, with BACKUP_SPEEDTEST_API_TOKEN from env/backup.env.
# The files are named speedtest-watcher-<data|settings>_v<version>_<local time>.json, e.g.
# speedtest-watcher-data_v0.11.1_2026-12-28T01:15.json.

set -Eeuo pipefail
# shellcheck source=../lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib.sh"
# shellcheck source=lib/api.sh
source "${EXPORTS_DIR}/lib/api.sh"

[[ $# -eq 2 && -d "$2" ]] || die "Usage: $(basename "$0") <host> <output dir>"
umask 077
load_config
key="${BACKUP_SPEEDTEST_API_TOKEN:-}"
[[ -n "${key}" ]] || die "BACKUP_SPEEDTEST_API_TOKEN is empty in env/backup.env"
domain="$(base_env DOMAIN_NAME)" || die "Speedtest Watcher's export failed"
readonly URL="https://speedtest.${domain}/api"

version="$(bearer "${key}" "${URL}/info/version" | jq -r '.local // empty' 2>/dev/null)" ||
  die "Speedtest Watcher didn't answer (is it running, and is the API token still valid?)"
check_version "Speedtest Watcher" "${version}"
suffix="v${version}_$(date +%Y-%m-%dT%H:%M).json"

# 'export_file <data|settings> <path> <jq test>'
export_file() {
  local file="${out}/speedtest-watcher-$1_${suffix}"
  bearer "${key}" --output "${file}" "${URL}/storage/$2" || { rm -f "${file}"; return 1; }
  keep_json "${file}" "$3"
}
out="$2"
export_file data data '.speedtests | type == "array"' || die "Speedtest Watcher's data export failed"
export_file settings config '.config | type == "array"' || die "Speedtest Watcher's settings export failed"
