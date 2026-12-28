# shellcheck shell=bash
# Shared code for the exports that use an app's API with a key from env/backup.env: audiobookshelf.sh, homebox.sh,
# linkwarden.sh and speedtest.sh source it, after ../lib.sh.

readonly API_TIMEOUT=240  # Seconds an app may take over its export. Below EXPORT_TIMEOUT, so that it's this that reports it

# 'base_env <name>': a value from env/base.env
base_env() {
  local value
  # shellcheck disable=SC2016  # Expanded by the inner bash
  value="$(bash -c 'source "$1" && printf %s "${!2:-}"' _ "${REPO_ROOT}/env/base.env" "$1")"
  [[ -n "${value}" ]] || { warn "$1 isn't set in env/base.env"; return 1; }
  printf %s "${value}"
}

# 'bearer <key> <curl args...>': an authenticated request. The key goes to curl on stdin (--header @-), never on its
# command line, where 'ps' would show it
bearer() {
  local key="$1"
  shift
  printf 'Authorization: Bearer %s\n' "${key}" |
    curl --fail --silent --show-error --max-time "${API_TIMEOUT}" --header @- "$@"
}

# 'check_version <app> <version>': the version goes into file names, so it must be a plain one
check_version() {
  [[ "$2" =~ ^[0-9A-Za-z][0-9A-Za-z.+-]*$ ]] || die "$1 didn't report its version (is it running?)"
}

# 'keep_zip <file>' and 'keep_json <file> <jq test>': log the file if it's complete, or delete it and fail. A zip ends
# with its last record, so one cut short has none
keep_zip() {
  if [[ "$(tail -c 22 -- "$1" 2>/dev/null | head -c 4 | od -An -tx1 | tr -d ' \n')" != 504b0506 ]]; then
    rm -f -- "$1"
    warn "${1##*/} isn't a complete zip file"
    return 1
  fi
  log "  $(du -h "$1" | cut -f1) (${1##*/})"
}
keep_json() {
  if ! jq -e "$2" "$1" >/dev/null 2>&1; then
    rm -f -- "$1"
    warn "${1##*/} isn't the JSON expected"
    return 1
  fi
  log "  $(du -h "$1" | cut -f1) (${1##*/})"
}
