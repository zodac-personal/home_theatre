# shellcheck shell=bash
# Shared code for the *arr apps' and Bazarr's exports: servarr.sh, prowlarr.sh and bazarr.sh source it, after ../lib.sh.
# In its own directory, as backup.sh takes every exports/*.sh for a container group's export.
#
# Each app makes its own backup ('Backup Now' under System > Backup): a zip of its SQLite database and its config file,
# which holds its API key, as storage/ does. Load it with Restore on the same page, also on a new instance.
#
# - The API key is read from the app's own config file in storage/, so there is nothing to set in env/backup.env, or to
#   update when a key is replaced. It goes to curl on stdin (--header @-), never on its command line, where 'ps' would
#   show it.
# - The zip is copied from storage/, not downloaded: with an app's own login on, its download link takes only a signed-in
#   browser, not the API key (checked on Sonarr 5.0.0).
# - It is then deleted from the app: the *arr apps never clean up manual backups, only their weekly ones.

readonly ARR_TIMEOUT=240  # Seconds one app may take. Below EXPORT_TIMEOUT, so that it's this that reports it

# 'arr_url <port>': the app's port on Main, as published in its compose file (never its public URL)
arr_url() {
  local ip
  # shellcheck disable=SC2016  # Expanded by the inner bash
  ip="$(bash -c 'source "$1" && printf %s "${MAIN_HOST_IP:-}"' _ "${REPO_ROOT}/env/base.env")"
  [[ -n "${ip}" ]] || { warn "MAIN_HOST_IP isn't set in env/base.env"; return 1; }
  printf 'http://%s:%s' "${ip}" "$1"
}

# 'arr_api <key> <curl args...>'. curl prints its errors a character at a time: sed passes them on by the line, so that
# apps failing at once don't mix theirs
arr_api() {
  local key="$1"
  shift
  printf 'X-Api-Key: %s\n' "${key}" | curl --fail --silent --show-error --max-time 30 --header @- "$@" 2> >(exec sed -u '/^$/d' >&2)
}

# 'zip_complete <file> <name>': the zip is written to its end (its last record is there) and lists <name>. Both are at
# the end of the file, so a half-written zip fails, and nothing has to be unpacked
zip_complete() {
  [[ "$(tail -c 22 -- "$1" 2>/dev/null | head -c 4 | od -An -tx1 | tr -d ' \n')" == 504b0506 ]] &&
    tail -c 4096 -- "$1" | LC_ALL=C grep -aF -- "$2" >/dev/null
}

# 'arr_save <app> <zip> <output dir>': copies the app's zip into the output dir, and checks the copy
arr_save() {
  local app="$1" zip="$2" file="$3/${2##*/}"
  if ! cp -- "${zip}" "${file}"; then
    warn "Couldn't copy ${app}'s backup from storage/ (has its backup folder been changed?)"
    return 1
  fi
  if ! zip_complete "${file}" "${app}.db"; then
    rm -f -- "${file}"
    warn "${app}'s backup isn't a complete zip with ${app}.db in it"
    return 1
  fi
  log "  $(du -h "${file}" | cut -f1) (${file##*/})"
}

# 'arr_export <app> <port> <API version> <output dir>': for Radarr, Sonarr, Lidarr, Readarr and Prowlarr
arr_export() {
  local app="$1" api key before id reply status="" backup name rc=0
  api="$(arr_url "$2")/api/$3" || return 1
  key="$(sed -n 's:.*<ApiKey>\([0-9A-Za-z]*\)</ApiKey>.*:\1:p' "${REPO_ROOT}/storage/${app}/config/config.xml")"
  [[ -n "${key}" ]] || { warn "No API key in ${app}'s config.xml"; return 1; }

  if ! before="$(arr_api "${key}" "${api}/system/backup" | jq -ce 'map(.id)')" ||
    ! id="$(arr_api "${key}" --json '{"name": "Backup"}' "${api}/command" | jq -e '.id')"; then
    warn "${app} didn't take the request for a backup (is it running?)"
    return 1
  fi
  local end=$((SECONDS + ARR_TIMEOUT))
  while [[ ! "${status}" =~ ^(completed|failed|aborted|cancelled|orphaned)$ ]]; do
    ((SECONDS < end)) || { warn "${app}'s backup wasn't done within ${ARR_TIMEOUT} seconds"; return 1; }
    sleep 1
    reply="$(arr_api "${key}" "${api}/command/${id}")" || continue
    status="$(jq -r '.status // empty' <<<"${reply}")"
  done
  if [[ "${status}" != completed ]]; then
    warn "${app}'s backup ${status}: $(jq -r '.exception // .message // "no reason given"' <<<"${reply}" | head -n 1 | cut -c 1-300)"
    return 1
  fi

  # The new one, by comparing with the list from before
  if ! backup="$(arr_api "${key}" "${api}/system/backup" | jq -ce --argjson before "${before}" \
    'map(select(.type == "manual" and (.id | IN($before[]) | not))) | max_by(.time) // empty')"; then
    warn "${app} finished its backup, but doesn't list it"
    return 1
  fi
  name="$(jq -r '.name' <<<"${backup}")"
  [[ "${name}" =~ ^${app}_backup_[0-9A-Za-z._-]+\.zip$ ]] || { warn "Unexpected name for ${app}'s backup: '${name}'"; return 1; }
  arr_save "${app}" "${REPO_ROOT}/storage/${app}/config/Backups/manual/${name}" "$4" || rc=1
  arr_api "${key}" --request DELETE --output /dev/null "${api}/system/backup/$(jq -r '.id' <<<"${backup}")" ||
    warn "Couldn't delete ${name} from ${app}: delete it under System > Backup"
  return "${rc}"
}
