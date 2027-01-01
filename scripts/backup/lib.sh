# shellcheck shell=bash
# shellcheck disable=SC2034  # Constants used by the scripts that source this file
# Shared code for scripts/backup/backup.sh and scripts/backup/restore.sh. Not run directly.
#
# Terms used throughout:
# - host:  main, ser or oracle, one per root compose file (docker-compose.yml, docker-compose-ser.yml,
#          docker-compose-oracle.yml).
# - group: a container group (what the options, output and docs call it): one 'compose/<group>.yml' file and every
#          service in it (e.g. 'tandoor' is tandoor + tandoor-db). A group is the unit of backup and restore: one restic
#          snapshot per group per run, tagged 'group=<group>', and 'version=<service>:<image tag>' per app. Two more
#          groups have no compose file: 'config' (all of a host's env files, secrets and certificates) and 'extras'
#          (BACKUP_EXTRA_PATHS on Main).
# - container: one app of a container group, with its helpers: the services of the group named '<app>-...' (dispatcharr
#          is dispatcharr, dispatcharr-celery, dispatcharr-db and dispatcharr-cache). Backed up on its own ('backup.sh
#          --container'), it is a target called '<group>/<container>', with that as its 'group=' tag. So its snapshots
#          are a series of their own: never the 'latest' of the whole group, and never counted by its retention.
# - data root: where restic reads a host's files from. Main's is this checkout. SER's and Oracle's are mirrors on Main
#          (under BACKUP_STAGING_DIR) that rsync keeps in step with their checkouts, as only Main can reach the other
#          hosts and the restic repository.
#
# What a group's snapshot holds comes from the host's own resolved compose config, so nothing here lists services:
# every bind mount or Compose secret inside the checkout (storage/, env/, docker/*/certs/), the group's env files, and
# a pg_dump of every '*-db' service. The raw PostgreSQL directories are kept empty: a restore fills them from the dumps.

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"
readonly REPO_ROOT
readonly CONFIG_FILE="${REPO_ROOT}/env/backup.env"
readonly KUMA_LOGIN_FILE="${REPO_ROOT}/env/shared/uptime-kuma-login.env"
readonly ALL_HOSTS=(oracle ser main)  # Backup order: the status page's host first, Main (and Emby) last
readonly WORK_DIR_NAME="backup_work"  # Per group dumps and manifest, inside the data root ('backup_*' is gitignored)
readonly SAFETY_DIR_PREFIX="backup_pre-restore"  # What a restore replaced, inside the host's checkout (gitignored too)
readonly CONFIG_GROUP="config"
readonly EXTRAS_GROUP="extras"
readonly RESTIC_TAG="homelab"

# Emby's storage dwarfs everything else, so its group is backed up last, on its own, once the rest of Main is back up.
readonly EMBY_GROUP="emby"

# The container groups that matter most, as '<host>/<container group>'. If one can't be stopped, or isn't running and healthy
# again after its backup, backup.sh pauses before it does anything else, until it's fixed or told to carry on (-y doesn't
# skip that). Any other failure of one, such as its snapshot's, is only reported at the end, like any container group's.
readonly CRITICAL_GROUPS=(
  ser/adguard-home  # The home network's DNS
  ser/authelia  # Every forward-auth and OIDC login
  ser/lldap  # Authelia's and Emby's users
  ser/traefik  # Every app's public address
  main/emby  # Goes last, so this only holds back the end of the run
)
# 'is_critical <host> <target>': whether the group, or the group that the container is in, is one of them
is_critical() { [[ " ${CRITICAL_GROUPS[*]} " == *" $1/${2%%/*} "* ]]; }

# Exports: an app's own backup, made through its API while it's still running. A container group with one has a script
# at exports/<container-group>.sh, which backup.sh runs before it stops anything, as
#   bash exports/<container-group>.sh <host> <output dir>
# It writes its files into the output dir (the group's work dir, so they go into its snapshot beside the dumps), logs to
# stderr, and exits non-zero on failure. It can source this file and call load_config for env/backup.env. If it fails
# and its group is the only one in the run, that is an error and the group isn't backed up (nothing has been stopped yet).
# With more groups, it is backed up without the export: a warning, listed at the end, or an error if every one's failed. restore.sh doesn't use exports: they
# are in the snapshot, under backup_work/<container-group>/, for the app's own import. Code that several share is in
# exports/lib/.
readonly EXPORTS_DIR="${REPO_ROOT}/scripts/backup/exports"
readonly EXPORT_TIMEOUT=300  # Seconds an export may take
# Scripts that export several containers of their group: these take one of them as a third argument, to export only that.
# Any other script is for the container named like its group (bazarr.sh is for bazarr, not whisper).
declare -rA EXPORT_CONTAINERS=([servarr]="radarr sonarr lidarr")

# 'export_command <target>': the target's export script and, for one of several containers, its name, a line each.
# Nothing if it has no export.
export_command() {
  local group="${1%%/*}" container=""
  [[ "$1" != */* ]] || container="${1#*/}"
  [[ -f "${EXPORTS_DIR}/${group}.sh" ]] || return 0
  if [[ -z "${container}" || "${container}" == "${group}" ]]; then
    echo "${EXPORTS_DIR}/${group}.sh"
  elif [[ " ${EXPORT_CONTAINERS[${group}]:-} " == *" ${container} "* ]]; then
    printf '%s\n' "${EXPORTS_DIR}/${group}.sh" "${container}"
  fi
}

# Excluded everywhere, below each backed-up path (anchored to it, so a data root under e.g. /tmp is never excluded).
# Content that is regenerated or disposable. A directory pattern drops the directory's contents but keeps the
# directory itself, so a restore recreates it with its owner (Docker would otherwise create a missing bind mount
# source as root, which these non-root containers can't write to).
readonly EXCLUDE_FILE_NAMES=('*.log' '*.tmp' '*.pid' '*.lock')
readonly EXCLUDE_DIR_NAMES=(cache .cache log logs MediaCover transcoding-temp tmp temp run .XDG .git)

# Emby-only excludes, relative to the checkout. Only what is either redundant or cheap for Emby to rebuild: artwork
# and intro fingerprints in 'metadata/library' and 'metadata/people' are kept, as re-fetching and re-analysing those
# after a restore takes far longer than backing them up.
readonly EMBY_EXCLUDES=(
  storage/emby/config/sync
  # Live TV guide artwork: rewritten on every guide refresh, so it repopulates by itself (~85k files)
  storage/emby/config/metadata/livetv
  storage/emby/config/metadata/temp
  storage/tunarr/config/data.ms
  # Emby's own scheduled daily database snapshots: copies of 'config/data/*.db', which is backed up while Emby is
  # stopped. The single 'embyserver-backup-full' snapshot is kept as a fallback for Emby's own restore.
  "storage/emby/backup/Emby Server Databases - *"
)

# Run inside a '*-db' container (official postgres image conventions). Dumps in the custom format, which pg_restore
# can check and restore on a newer PostgreSQL major too. Every line ends in ';' (or 'then'), as each script is joined
# into one line: over SSH, bash quotes a newline as $'\n', which a remote 'sh' (dash) login shell can't read.
# shellcheck disable=SC2016  # Expanded by the container's shell
PG_DUMP_SCRIPT='
if [ -z "${POSTGRES_PASSWORD:-}" ] && [ -n "${POSTGRES_PASSWORD_FILE:-}" ]; then POSTGRES_PASSWORD="$(cat "$POSTGRES_PASSWORD_FILE")"; fi;
export PGPASSWORD="${POSTGRES_PASSWORD:-}";
exec pg_dump -U "$POSTGRES_USER" -d "${POSTGRES_DB:-$POSTGRES_USER}" -Fc'
PG_DUMP_SCRIPT="${PG_DUMP_SCRIPT//$'\n'/ }"
readonly PG_DUMP_SCRIPT

# Replaces the service's database with the dump on stdin: drops and re-creates it, then pg_restore. TimescaleDB
# (Tracearr) needs timescaledb_pre_restore()/post_restore() around the restore:
# https://docs.timescale.com/self-hosted/latest/backup-and-restore/logical-backup/
# shellcheck disable=SC2016  # Expanded by the container's shell
PG_RESTORE_SCRIPT='
set -eu;
if [ -z "${POSTGRES_PASSWORD:-}" ] && [ -n "${POSTGRES_PASSWORD_FILE:-}" ]; then POSTGRES_PASSWORD="$(cat "$POSTGRES_PASSWORD_FILE")"; fi;
export PGPASSWORD="${POSTGRES_PASSWORD:-}";
u="$POSTGRES_USER"; db="${POSTGRES_DB:-$POSTGRES_USER}";
[ "$db" != postgres ] || { echo "Refusing to replace the postgres database" >&2; exit 1; };
q() { psql -X -q -v ON_ERROR_STOP=1 -U "$u" "$@"; };
q -d postgres -c "DROP DATABASE IF EXISTS \"$db\" WITH (FORCE)" -c "CREATE DATABASE \"$db\" OWNER \"$u\"";
if [ "$(psql -X -tA -U "$u" -d "$db" -c "SELECT count(*) FROM pg_available_extensions WHERE name = '"'"'timescaledb'"'"'")" = 1 ]; then
  q -d "$db" -c "CREATE EXTENSION IF NOT EXISTS timescaledb" -c "SELECT timescaledb_pre_restore()" >/dev/null;
  rc=0; pg_restore -U "$u" -d "$db" || rc=$?;
  q -d "$db" -c "SELECT timescaledb_post_restore()" >/dev/null;
  exit "$rc";
fi;
exec pg_restore -U "$u" -d "$db" --exit-on-error'
PG_RESTORE_SCRIPT="${PG_RESTORE_SCRIPT//$'\n'/ }"
readonly PG_RESTORE_SCRIPT

# Run in a throwaway container of a database's image, with a dump on stdin: the PostgreSQL (and TimescaleDB) version of
# each, as 'image_pg 19.0', 'dump_pg 18.6', 'image_ts 2.32.3', 'dump_ts 2.31.2'. No '_ts' line without TimescaleDB, and
# no 'dump_pg' if this image can't read the dump. pg_restore only prints SQL here: '-f -' connects to no database.
# shellcheck disable=SC2016  # Expanded by the container's shell
DB_VERSIONS_SCRIPT='
echo "image_pg $(postgres --version | sed -E "s/^[^0-9]*([0-9.]+).*/\1/")";
control="$(pg_config --sharedir)/extension/timescaledb.control";
if [ -f "$control" ]; then echo "image_ts $(sed -nE "s/^default_version *= *.([0-9.]+).*/\1/p" "$control")"; fi;
pg_restore -f - --data-only -n _timescaledb_catalog -t metadata |
sed -nE -e "s/^-- Dumped from database version ([0-9.]+).*/dump_pg \1/p" -e "s/^timescaledb_version[[:space:]]+([0-9.]+).*/dump_ts \1/p"'
DB_VERSIONS_SCRIPT="${DB_VERSIONS_SCRIPT//$'\n'/ }"
readonly DB_VERSIONS_SCRIPT

# --- Logging -----------------------------------------------------------------------------------------------------

if [[ -t 2 ]]; then
  readonly C_DIM=$'\e[2m' C_BOLD=$'\e[1m' C_GREEN=$'\e[32m' C_YELLOW=$'\e[33m' C_RED=$'\e[31m' C_RESET=$'\e[0m'
else
  readonly C_DIM="" C_BOLD="" C_GREEN="" C_YELLOW="" C_RED="" C_RESET=""
fi
log() { printf '%s%s%s %s\n' "${C_DIM}" "$(date +%H:%M:%S)" "${C_RESET}" "$*" >&2; }
step() { printf '\n%s== %s%s\n' "${C_BOLD}" "$*" "${C_RESET}" >&2; }
success() { printf '%s%s%s\n' "${C_GREEN}" "$*" "${C_RESET}" >&2; }
warn() { printf '%sWARNING: %s%s\n' "${C_YELLOW}" "$*" "${C_RESET}" >&2; }
error() { printf '%sERROR: %s%s\n' "${C_RED}" "$*" "${C_RESET}" >&2; }
die() { error "$*"; exit 1; }

# 'confirm <question>': 'y' (the default) carries on, anything else exits. Skipped with -y (ASSUME_YES=true).
confirm() {
  [[ "${ASSUME_YES:-false}" == true ]] && return 0
  local response
  read -r -p "$1 [Y/n] " response
  progress answer "${response}"
  response="${response:-y}"
  [[ "${response,,}" == y || "${response,,}" == yes ]] || die "Cancelled"
}

# 'confirm_always <question>': for what -y mustn't skip. Only a typed 'y' carries on (the default is no), and without a
# terminal to ask on, it stops.
confirm_always() {
  local response=""
  [[ -t 0 ]] || die "Stopped: this needs an answer at a terminal, and -y doesn't skip it"
  read -r -p "$1 [y/N] " response || true
  progress answer "${response}"
  [[ "${response,,}" == y || "${response,,}" == yes ]] || die "Cancelled"
}

# 'elapsed <start epoch seconds>' -> '1h02m03s'
elapsed() { duration $(($(date +%s) - $1)); }
# 'duration <seconds>': only the units needed, e.g. 9s, 4m 9s, 1h 4m 9s
duration() {
  local h=$(($1 / 3600)) m=$(($1 % 3600 / 60)) s=$(($1 % 60))
  if ((h > 0)); then
    printf '%dh %dm %ds' "${h}" "${m}" "${s}"
  elif ((m > 0)); then
    printf '%dm %ds' "${m}" "${s}"
  else
    printf '%ds' "${s}"
  fi
}
# 'duration_column <seconds>': the same in fixed columns for a table, blank where a unit isn't needed, e.g.
# ' 1h 20m 45s', '     1m  2s', '         9s'
duration_column() {
  local h=$(($1 / 3600)) m=$(($1 % 3600 / 60)) s=$(($1 % 60))
  if ((h > 0)); then
    printf '%2dh %2dm %2ds' "${h}" "${m}" "${s}"
  elif ((m > 0)); then
    printf '    %2dm %2ds' "${m}" "${s}"
  else
    printf '        %2ds' "${s}"
  fi
}

# --- Config ------------------------------------------------------------------------------------------------------

# 'check_dir_var <name>': set, absolute, and not '/' once resolved.
check_dir_var() {
  local name="$1" value="${!1:-}"
  [[ -n "${value}" && "${value}" =~ [^[:space:]] ]] || die "${name} must be set in env/backup.env"
  [[ "${value}" == /* ]] || die "${name} must be an absolute path"
  [[ "$(realpath -m -- "${value}")" != / ]] || die "${name} can't be '/'"
}

load_config() {
  [[ -f "${CONFIG_FILE}" ]] || die "Missing env/backup.env: copy env/backup.env.template to it and fill it in"
  # shellcheck source=../../env/backup.env.template
  source "${CONFIG_FILE}"

  [[ -n "${RESTIC_REPOSITORY:-}" ]] || die "RESTIC_REPOSITORY must be set in env/backup.env"
  RESTIC_PASSWORD_FILE="${RESTIC_PASSWORD_FILE:-env/secrets/restic_password}"
  [[ "${RESTIC_PASSWORD_FILE}" == /* ]] || RESTIC_PASSWORD_FILE="${REPO_ROOT}/${RESTIC_PASSWORD_FILE}"
  [[ -s "${RESTIC_PASSWORD_FILE}" ]] || die "The restic password file (RESTIC_PASSWORD_FILE) is missing or empty"
  export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE

  check_dir_var BACKUP_STAGING_DIR
  if ! declare -p BACKUP_RETENTION &>/dev/null; then
    BACKUP_RETENTION=(--keep-last 3 --keep-monthly 12)
  fi
  if ! declare -p BACKUP_EXTRA_PATHS &>/dev/null; then
    BACKUP_EXTRA_PATHS=()
  fi
  BACKUP_CLEANUP_DAYS="${BACKUP_CLEANUP_DAYS:-60}"
  [[ "${BACKUP_CLEANUP_DAYS}" =~ ^[0-9]+$ ]] || die "BACKUP_CLEANUP_DAYS must be a number of days"
}

# --- Cleaning up after a successful backup ---------------------------------------------------------------------------
# What a restore keeps (backup_pre-restore_<time>: the files it replaced, in the host's checkout, and the databases it
# replaced, in BACKUP_STAGING_DIR on Main; restore_<time>: what a failed restore left in BACKUP_STAGING_DIR) and the
# logs go once they are older than BACKUP_CLEANUP_DAYS, and only after a backup has succeeded: a bad restore can be
# undone until a newer backup exists. The age is the time in each name, and only names of exactly that form go.

# 'is_expired <name>': true if the <prefix>_YYYYMMDD_HHMMSS time in the name is more than BACKUP_CLEANUP_DAYS ago
is_expired() {
  local when
  [[ "$1" =~ _([0-9]{8})_([0-9]{2})([0-9]{2})([0-9]{2})(\.[a-z.]+)?$ ]] || return 1
  when="$(date -d "${BASH_REMATCH[1]} ${BASH_REMATCH[2]}:${BASH_REMATCH[3]}:${BASH_REMATCH[4]}" +%s 2>/dev/null)" || return 1
  (($(date +%s) - when > BACKUP_CLEANUP_DAYS * 86400))
}

# 'cleanup_after_backup <hosts...>': deletes the expired logs and safety copies (on the given hosts and on Main).
cleanup_after_backup() {
  local path name host count=0
  local -a names
  local stamp='[0-9]{8}_[0-9]{6}'
  for path in "${BACKUP_LOG_DIR:-${REPO_ROOT}/backup_logs}"/*.log; do
    name="${path##*/}"
    if [[ -f "${path}" && "${name}" =~ ^(backup|backup-dry-run|restore)_${stamp}\.log$ ]] && is_expired "${name}"; then
      rm -f -- "${path}" && count=$((count + 1))
    fi
  done
  for path in "${BACKUP_STAGING_DIR}"/backup_pre-restore_* "${BACKUP_STAGING_DIR}"/restore_*; do
    name="${path##*/}"
    if [[ -e "${path}" && "${name}" =~ ^(backup_pre-restore|restore)_${stamp}(\.filter|\.rsync\.log)?$ ]] && is_expired "${name}"; then
      rm -rf -- "${path:?}" && count=$((count + 1))
    fi
  done
  for host in "$@"; do
    if ! mapfile -t names < <(host_run "${host}" find . -maxdepth 1 -type d -name "${SAFETY_DIR_PREFIX}_*" -printf '%f\n'); then
      warn "Couldn't list the safety copies on $(host_name "${host}")"
      continue
    fi
    for name in "${names[@]}"; do
      if ! [[ "${name}" =~ ^${SAFETY_DIR_PREFIX}_${stamp}$ ]] || ! is_expired "${name}"; then continue; fi
      if ! is_remote "${host}"; then
        rm -rf -- "${REPO_ROOT:?}/${name}" && count=$((count + 1))
      elif host_run "${host}" sudo -n rm -rf -- "${name}"; then
        count=$((count + 1))
      else
        warn "Couldn't delete ${name} on $(host_name "${host}"): there, run  sudo rm -rf '$(host_repo "${host}")/${name}'"
      fi
    done
  done
  if ((count > 0)); then log "Deleted ${count} logs and restore safety copies older than ${BACKUP_CLEANUP_DAYS} days"; fi
}

# Checks the tools Main needs, and that the restic repository can be opened (before anything is stopped).
# --- Running as root, with a log -----------------------------------------------------------------------------------

# 'require_root <the script's arguments>': the container storage and the restic repository belong to root, so a script
# started without root runs itself again with sudo (which asks for the password if it needs one). Called first, before
# the config is read or anything is touched. BACKUP_ALLOW_NON_ROOT=true runs it as it is (only for tests).
require_root() {
  [[ "${EUID}" -ne 0 && "${BACKUP_ALLOW_NON_ROOT:-false}" != true ]] || return 0
  command -v sudo >/dev/null || die "Run as root: the container storage and the restic repository belong to root"
  exec sudo -- "$(readlink -f -- "$0")" "$@"
}

LOG_FILE=""
LOG_PID=""
PROGRESS=false  # Set before start_log: the console shows progress.sh's live view instead of everything

# 'progress <event> <field>...': tells the live view and the log what is happening (the events are in progress.sh)
progress() {
  [[ -n "${LOG_PID}" ]] || return 0
  local IFS=$'\x1f'
  printf '\x1e%s\n' "$*" >&2
}

# 'write_log <name>': writes what the script prints (stdin) as a log, one line each:
#   2026-12-31 15:07:23 INFO  [SER/authelia] Stopping authelia
# In brackets is the container group being worked on (from the 'progress' events), or <name> when there is none. Blank
# lines, colours and the console's own times and '==' are left out. previous_durations in backup.sh reads these logs.
write_log() {
  set +e
  local name="$1" scope="$1" line event level fields
  while IFS= read -r line || [[ -n "${line}" ]]; do
    event=""
    if [[ "${line}" == *$'\x1e'* ]]; then  # It can follow a prompt, whose line is never ended
      event="${line#*$'\x1e'}"
      line="${line%%$'\x1e'*}"
    fi
    while [[ "${line}" =~ ^([^$'\e']*)$'\e'\[[0-9\;]*m(.*)$ ]]; do line="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"; done
    if [[ "${line}" =~ ^[0-9]{2}:[0-9]{2}:[0-9]{2}\ (.*)$ ]]; then line="${BASH_REMATCH[1]}"; fi
    line="${line#== }"
    line="${line%"${line##*[![:space:]]}"}"
    level=INFO
    case "${line}" in
      "WARNING: "*) level=WARN line="${line#WARNING: }" ;;
      "ERROR: "*) level=ERROR line="${line#ERROR: }" ;;
      "Fatal: "*) level=ERROR ;;
      *) ;;
    esac
    if [[ -n "${line}" ]]; then printf '%(%F %T)T %-5s [%s] %s\n' -1 "${level}" "${scope}" "${line}"; fi
    [[ -n "${event}" ]] || continue
    IFS=$'\x1f' read -r -a fields <<<"${event}"
    case "${fields[0]}" in
      task) scope="${fields[1]:+${fields[1]}/}${fields[2]}" ;;
      host_done | end) scope="${name}" ;;
      answer) printf '%(%F %T)T %-5s [%s] Answer: %s\n' -1 INFO "${scope}" "${fields[1]:-(none)}" ;;
      *) ;;
    esac
  done
}

# 'start_log <name>': from here on, everything the script prints also goes to <log dir>/<name>_<time>.log (see
# write_log), and to the console through progress.sh: as it is, or as the live view with PROGRESS=true. The log
# directory is BACKUP_LOG_DIR, or backup_logs/ in this checkout (gitignored), and belongs to the user who ran sudo: the
# logs hold paths, names and timings, never a secret's value. All of these processes ignore Ctrl-C and, like the script,
# the terminal closing, so whatever happens next (starting what was stopped) is still done and logged.
start_log() {
  local dir="${BACKUP_LOG_DIR:-${REPO_ROOT}/backup_logs}"
  mkdir -p "${dir}"
  chmod 700 "${dir}"
  LOG_FILE="${dir}/$1_$(date +%Y%m%d_%H%M%S).log"
  (umask 077 && : >"${LOG_FILE}")
  if [[ -n "${SUDO_USER:-}" && "${SUDO_USER}" != root ]]; then chown "${SUDO_USER}:" "${dir}" "${LOG_FILE}"; fi
  trap '' HUP
  exec > >(
    trap '' INT HUP
    exec {log_fd}> >(write_log "$1" >>"${LOG_FILE}")
    log_pid=$!
    # tee carries on writing the log if progress.sh fails
    tee --output-error=warn "/dev/fd/${log_fd}" |
      "${BASH}" "${REPO_ROOT}/scripts/backup/progress.sh" "${PROGRESS}" || true
    exec {log_fd}>&-
    wait "${log_pid}"
  ) 2>&1
  LOG_PID=$!
  log "Log: ${LOG_FILE}"
  # restic shows its progress only on a terminal, unless this is set: then a line every 10 seconds
  export RESTIC_PROGRESS_FPS="${RESTIC_PROGRESS_FPS:-0.1}"
}

# 'end_log': last thing at exit: says where the log is, and waits for the last lines to reach the console and the log.
end_log() {
  [[ -n "${LOG_PID}" ]] || return 0
  log "Log: ${LOG_FILE}"
  exec >&- 2>&-
  wait "${LOG_PID}" 2>/dev/null || true
  LOG_PID=""
}

preflight_main() {
  local tool
  for tool in docker jq restic rsync; do
    command -v "${tool}" >/dev/null || die "'${tool}' is not installed on this host"
  done
  docker compose version >/dev/null || die "'docker compose' is not available"
  docker compose start --help | grep -e --wait >/dev/null || die "'docker compose' is too old here ('start' has no --wait)"
  restic cat config >/dev/null || die "Can't open the restic repository (is the NAS mounted? has 'restic init' been run?)"
  mkdir -p "${BACKUP_STAGING_DIR}"
  chmod 700 "${BACKUP_STAGING_DIR}"
}

# --- Hosts -------------------------------------------------------------------------------------------------------

valid_host() { [[ " ${ALL_HOSTS[*]} " == *" $1 "* ]]; }

# 'host_title <host>': how the docs write each host: Main, SER (an acronym), Oracle
host_title() {
  case "$1" in
    main) echo Main ;;
    ser) echo SER ;;
    oracle) echo Oracle ;;
    *) echo "$1" ;;
  esac
}
# 'host_name <host>': the name shown for a host, BACKUP_<HOST>_NAME (what it's called at home), or its title.
# Snapshots and the compose files always use main/ser/oracle, so a name can change at any time.
host_name() {
  local var="BACKUP_${1^^}_NAME"
  if [[ -n "${!var:-}" ]]; then echo "${!var}"; else host_title "$1"; fi
}
# 'host_label <host>': the name and, when it differs, the title, e.g. 'myserver (SER)'
host_label() {
  local name title
  name="$(host_name "$1")"
  title="$(host_title "$1")"
  if [[ "${name,,}" == "${title,,}" ]]; then echo "${name}"; else echo "${name} (${title})"; fi
}
# 'resolve_host <main|ser|oracle, or a host's name>': main/ser/oracle (case ignored), or an error
resolve_host() {
  local host labels=()
  for host in "${ALL_HOSTS[@]}"; do
    if [[ "${1,,}" == "${host}" || "${1,,}" == "$(host_name "${host}" | tr '[:upper:]' '[:lower:]')" ]]; then
      echo "${host}"
      return 0
    fi
    labels+=("$(host_label "${host}")")
  done
  die "Unknown host '$1' (expected one of: $(printf '%s, ' "${labels[@]}" | sed 's/, $//'))"
}
is_remote() { [[ "$1" != main ]]; }

host_compose_file() {
  case "$1" in
    main) echo docker-compose.yml ;;
    ser) echo docker-compose-ser.yml ;;
    oracle) echo docker-compose-oracle.yml ;;
    *) die "Unknown host '$1' (expected one of: ${ALL_HOSTS[*]})" ;;
  esac
}

# The SSH destination for a remote host: a 'Host' alias from the invoking user's ~/.ssh/config.
host_ssh() {
  local var="BACKUP_${1^^}_SSH"
  [[ -n "${!var:-}" ]] || die "${var} must be set in env/backup.env"
  echo "${!var}"
}

# The host's checkout of this repo.
host_repo() {
  if ! is_remote "$1"; then echo "${REPO_ROOT}"; return; fi
  local var="BACKUP_${1^^}_REPO"
  [[ -n "${!var:-}" && "${!var}" == /* ]] || die "${var} must be set in env/backup.env, as an absolute path"
  echo "${!var}"
}

# Where restic reads the host's files from: Main's checkout, or the host's mirror on Main.
host_data_root() {
  if is_remote "$1"; then echo "${BACKUP_STAGING_DIR}/mirror/$1"; else echo "${REPO_ROOT}"; fi
}

# SSH runs as the user who ran sudo, with their keys and ~/.ssh/config, never as root.
as_user() {
  if [[ "${EUID}" -eq 0 && -n "${SUDO_USER:-}" ]]; then sudo -u "${SUDO_USER}" -- "$@"; else "$@"; fi
}
readonly SSH_OPTS=(-o BatchMode=yes -o ServerAliveInterval=30)

# 'host_run <host> <command...>': runs the command from the root of the host's checkout (over SSH if remote).
host_run() {
  local host="$1"
  shift
  if is_remote "${host}"; then
    local remote_cmd
    remote_cmd="cd $(printf '%q' "$(host_repo "${host}")") && $(printf '%q ' "$@")"
    as_user ssh "${SSH_OPTS[@]}" "$(host_ssh "${host}")" "${remote_cmd}"
  else
    (cd "${REPO_ROOT}" && "$@")
  fi
}

host_compose() {
  local host="$1"
  shift
  host_run "${host}" docker compose -f "$(host_compose_file "${host}")" "$@"
}

# 'host_rsync <rsync args...>' with the remote side run as root ('sudo rsync', which must not need a password).
host_rsync() {
  local rsh="ssh ${SSH_OPTS[*]}"
  if [[ "${EUID}" -eq 0 && -n "${SUDO_USER:-}" ]]; then rsh="sudo -u ${SUDO_USER} -- ${rsh}"; fi
  rsync -aHS --numeric-ids --protect-args --rsync-path="sudo rsync" -e "${rsh}" "$@"
}

# Checks a remote host can be used: SSH without a prompt, docker compose, and passwordless 'sudo rsync'.
preflight_remote() {
  local host="$1"
  host_run "${host}" test -f "$(host_compose_file "${host}")" ||
    die "Can't reach ${host}'s checkout over SSH (BACKUP_${host^^}_SSH / BACKUP_${host^^}_REPO)"
  host_run "${host}" docker compose version >/dev/null || die "'docker compose' doesn't work on ${host} for the SSH user"
  host_run "${host}" docker compose start --help | grep -e --wait >/dev/null ||
    die "'docker compose' is too old on ${host} ('start' has no --wait)"
  host_run "${host}" sudo -n rsync --version >/dev/null ||
    die "'sudo rsync' needs a password on ${host}: allow it with NOPASSWD in sudoers (see env/backup.env.template)"
}

# --- Plan: what each group holds, from the host's own compose files ----------------------------------------------

# 'parse_includes <root compose file>' -> 'compose/<file>.yml<TAB>env/a.env,env/b.env' per include.
parse_includes() {
  awk '
    /^[[:space:]]*-[[:space:]]*path:/ { if (path != "") print path "\t" envs; path = $NF; sub(/^\.\//, "", path); envs = "" }
    /^[[:space:]]*env_file:/ { s = $0; sub(/.*\[/, "", s); sub(/\].*/, "", s); gsub(/[[:space:]]/, "", s); gsub(/\.\//, "", s); envs = s }
    END { if (path != "") print path "\t" envs }
  ' "$1"
}

# 'list_services <compose file>': the keys under its top-level 'services:' (two-space indent, as in this repo).
list_services() {
  awk '
    /^[^[:space:]#]/ { top = $0 }
    top ~ /^services:/ && /^  [A-Za-z0-9._-]+:[[:space:]]*(#.*)?$/ { s = $1; sub(/:$/, "", s); print s }
  ' "$1"
}

# 'build_plan <host> <output.json>': every group of the host, with its services and paths (relative to the checkout).
build_plan() {
  local host="$1" out="$2" tmp compose_file
  tmp="$(mktemp -d -p "${BACKUP_STAGING_DIR}")"
  compose_file="$(host_compose_file "${host}")"

  # The host's own copies, as its checkout may be on a different commit to Main's
  host_run "${host}" tar -cf - "${compose_file}" compose | tar -xf - -C "${tmp}"
  host_compose "${host}" config --format json >"${tmp}/config.json" ||
    die "'docker compose config' failed on ${host} (a missing env file or variable?)"

  local path envs group service
  : >"${tmp}/groups.tsv"
  : >"${tmp}/services.tsv"
  while IFS=$'\t' read -r path envs; do
    group="$(basename "${path}" .yml)"
    printf '%s\t%s\t%s\n' "${group}" "${path}" "${envs}" >>"${tmp}/groups.tsv"
    [[ -f "${tmp}/${path}" ]] || continue
    while read -r service; do
      printf '%s\t%s\n' "${service}" "${group}" >>"${tmp}/services.tsv"
    done < <(list_services "${tmp}/${path}")
  done < <(parse_includes "${tmp}/${compose_file}")

  jq -n \
    --arg host "${host}" \
    --arg root "$(host_repo "${host}")" \
    --slurpfile cfg "${tmp}/config.json" \
    --rawfile groups "${tmp}/groups.tsv" \
    --rawfile services "${tmp}/services.tsv" '
    ($cfg[0]) as $cfg
    | ($groups | split("\n") | map(select(length > 0) | split("\t")
        | {key: .[0], value: {compose: .[1], env_files: (.[2] | split(",") | map(select(length > 0)))}}) | from_entries) as $groups
    | ($services | split("\n") | map(select(length > 0) | split("\t") | {key: .[0], value: .[1]}) | from_entries) as $svcmap
    # Relative to the checkout, if inside it and gitignored content (tracked config is in git already)
    | def rel: if startswith($root + "/") then .[($root | length) + 1:] | sub("/+$"; "") else null end;
      def ours: . != null and (startswith("storage/") or startswith("env/") or test("^docker/[^/]+/certs/"));
    [ $cfg.services | to_entries[] | .key as $s | .value as $v | {
        service: $s,
        group: ($svcmap[$s] // $s),
        db: ($s | endswith("-db")),
        cache: ($s | endswith("-cache")),
        mounts: [ ($v.volumes // [])[] | select(.type == "bind") | {path: (.source | rel), ro: (.read_only // false)} | select(.path | ours) ],
        secrets: [ ($v.secrets // [])[] | ($cfg.secrets[.source].file // empty) | rel | select(ours) ]
      } ] as $svcs
    # A read-only mount of a path another service writes (Alloy reading Traefik logs) belongs to the writer
    | ([ $svcs[].mounts[] | select(.ro | not) | .path ] | unique) as $rw
    | {
        host: $host,
        groups: ($svcs | group_by(.group) | map(.[0].group as $g | {key: $g, value: {
          compose: ($groups[$g].compose // null),
          env_files: ($groups[$g].env_files // []),
          services: (map({key: .service, value: (
            [ .mounts[] | select((.ro | not) or ((.path as $p | $rw | index($p)) | not)) | .path ] as $paths
            | {
                db: .db,
                data: [ $paths[] | select(startswith("storage/")) ],
                config: ([ $paths[] | select(startswith("storage/") | not) ] + .secrets | unique)
              })}) | from_entries)
        }}) | from_entries)
      }' >"${out}"
  rm -rf "${tmp:?}"
}

# Helpers over a plan file (or a group manifest, which holds one group of it). '<plan> <group>' unless noted.
plan_groups() { jq -r '.groups | keys[]' "$1"; }
plan_services() { jq -r --arg g "$2" '.groups[$g].services | keys[]' "$1"; }
# 'app_of <service> <the group's services...>': the app a service belongs to: itself, or the app it is a helper of
app_of() {
  local service="$1" other app="$1"
  shift
  for other in "$@"; do
    if [[ "${service}" == "${other}-"* && ${#other} -lt ${#app} ]]; then app="${other}"; fi
  done
  echo "${app}"
}
# 'plan_find_container <plan> <service>': the target '<group>/<app>' the service belongs to, or nothing.
# Only '<group>' if the app and its helpers are all there is in it (tracearr): then it's a backup of the whole group
plan_find_container() {
  local group services app service
  group="$(jq -r --arg s "$2" '[.groups | to_entries[] | select(.value.services | has($s)) | .key][0] // empty' "$1")"
  [[ -n "${group}" ]] || return 0
  mapfile -t services < <(plan_services "$1" "${group}")
  app="$(app_of "$2" "${services[@]}")"
  for service in "${services[@]}"; do
    if [[ "${service}" != "${app}" && "${service}" != "${app}-"* ]]; then echo "${group}/${app}"; return 0; fi
  done
  echo "${group}"
}
# 'plan_add_container <plan> <group>/<app>': adds the target to the plan as a group of its own: the group, with only the
# app and its helpers. Everything that takes a group then takes the target too.
plan_add_container() {
  local tmp
  tmp="$(jq --arg t "$2" --arg g "${2%%/*}" --arg a "${2#*/}" \
    '.groups[$t] = (.groups[$g] | .services |= with_entries(select(.key == $a or (.key | startswith($a + "-")))))' "$1")"
  printf '%s\n' "${tmp}" >"$1"
}
# 'plan_has <plan> <target>': whether the compose files still have the group, or the group's container
plan_has() {
  jq -e --arg g "${2%%/*}" --arg a "$([[ "$2" != */* ]] || echo "${2#*/}")" \
    '.groups[$g] | . != null and ($a == "" or (.services | has($a)))' "$1" >/dev/null
}
plan_db_services() { jq -r --arg g "$2" '.groups[$g].services | to_entries[] | select(.value.db) | .key' "$1"; }
# Paths whose contents are backed up (data of non-DB services, config files, env files)
# Data paths are of two kinds. Copied: the data of every other service. Kept empty (only the directory itself, with its
# owner and mode): the raw PostgreSQL directories (the dumps restore them), the data of Valkey '*-cache' services, and
# any mount with one of EXCLUDE_DIR_NAMES in its path below storage/ (whisper's 'cache', Traefik's 'logs/access'). A
# file in the second kind (reitti-tile-cache's nginx.conf) is copied: there is nothing to keep empty.
# 'plan_jq <plan> <group> <service or ""> <filter>': runs a jq filter with these definitions.
plan_jq() {
  local names
  names="$(printf '%s\n' "${EXCLUDE_DIR_NAMES[@]}" | jq -Rn '[inputs]')"
  jq -r --arg g "$2" --arg s "$3" --argjson names "${names}" '
    def services: .groups[$g].services | to_entries[] | select($s == "" or .key == $s);
    def disposable: .value.db or (.key | endswith("-cache"));
    def by_name: any(split("/")[1:][]; IN($names[]));
    '"$4" "$1"
}
# 'plan_data_paths <plan> <group> [service]': data to copy
plan_data_paths() { plan_jq "$1" "$2" "${3:-}" '[services | select(disposable | not) | .value.data[] | select(by_name | not)] | unique[]'; }
# 'plan_empty_paths <plan> <group> [service]': data to keep empty
plan_empty_paths() {
  plan_jq "$1" "$2" "${3:-}" '[services | if disposable then .value.data[] else (.value.data[] | select(by_name)) end] | unique[]'
}
# 'plan_paths <plan> <group>': everything copied: data, the services' config files and the group's env files
# shellcheck disable=SC2016  # jq variables
plan_paths() {
  { plan_data_paths "$1" "$2"; plan_jq "$1" "$2" "" '(.groups[$g] | [.services[].config[]] + .env_files)[]'; } | sort -u
}

# --- Drift: what the scripts know by name, against the compose files -------------------------------------------------
# A plan comes from the compose files, so an added or removed service needs no change to these scripts, except for what
# they know by name: the groups the repository has snapshots of (a group no longer in a compose file keeps all its
# snapshots, as backup.sh applies BACKUP_RETENTION only to current groups), EMBY_GROUP/EMBY_EXCLUDES and CRITICAL_GROUPS above, and the
# export scripts' names. check_drift (per host) and check_exports (across all hosts) flag any of those that the compose
# files no longer have. Only that way round: the hosts run other containers
# outside the compose files, which are none of the backup's business.

# 'snapshot_groups <host>': the groups the repository has snapshots of, for the host
snapshot_groups() {
  restic snapshots --json --tag "${RESTIC_TAG}" --host "$1" |
    jq -r '[.[].tags // [] | .[] | select(startswith("group=")) | ltrimstr("group=")] | unique[]'
}

# 'check_drift <host> <plan>': each thing to review on a line, with indented lines after it if it needs more; nothing
# if the scripts and the compose files agree
check_drift() {
  local host="$1" plan="$2" file group path groups
  file="$(host_compose_file "${host}")"
  if [[ "${host}" == main ]]; then
    if ! jq -e --arg g "${EMBY_GROUP}" '.groups | has($g)' "${plan}" >/dev/null; then
      echo "EMBY_GROUP in scripts/backup/lib.sh is '${EMBY_GROUP}', but ${file} has no compose/${EMBY_GROUP}.yml"
    else
      for path in "${EMBY_EXCLUDES[@]}"; do
        jq -e --arg g "${EMBY_GROUP}" --arg p "${path}" \
          'any(.groups[$g].services[].data[]; . as $d | $p == $d or ($p | startswith($d + "/")))' "${plan}" >/dev/null ||
          echo "EMBY_EXCLUDES in scripts/backup/lib.sh has '${path}', which no service in compose/${EMBY_GROUP}.yml stores"
      done
    fi
  fi
  for group in "${CRITICAL_GROUPS[@]}"; do
    [[ "${group}" == "${host}/"* ]] || continue
    plan_has "${plan}" "${group#*/}" ||
      echo "CRITICAL_GROUPS in scripts/backup/lib.sh has '${group}', but ${file} has no compose/${group#*/}.yml"
  done
  groups="$(snapshot_groups "${host}")" || { echo "Couldn't list the repository's snapshots of ${host}"; return 0; }
  while read -r group; do
    [[ -n "${group}" && "${group}" != "${CONFIG_GROUP}" && "${group}" != "${EXTRAS_GROUP}" ]] || continue
    if plan_has "${plan}" "${group}"; then continue; fi
    echo "The repository has snapshots of ${host}/${group}, which ${file} no longer has (removed, renamed or moved?)"
    echo "  They are all kept: retention never touches a container group that is no longer in a compose file. To"
    echo "  restore one:"
    echo "  scripts/backup/restore.sh --list --host ${host} --container-group ${group}"
  done <<<"${groups}"
}

# 'check_exports <plan...>': each export script whose container group is in none of the plans (a removed or renamed
# service), so it would never run again. Pass every host's plan: with only some, another host's group looks missing.
check_exports() {
  local script group plan
  for script in "${EXPORTS_DIR}"/*.sh; do
    [[ -f "${script}" ]] || continue
    group="$(basename "${script}" .sh)"
    for plan in "$@"; do
      if jq -e --arg g "${group}" '.groups | has($g)' "${plan}" >/dev/null; then continue 2; fi
    done
    echo "scripts/backup/exports/${group}.sh is for a container group that no compose file has (removed or renamed?)"
  done
}

# 'running_services <host>': services currently running on the host.
running_services() { host_compose "$1" ps --services --status running; }

# 'start_again <host> <service>...': starts containers the backup stopped, exactly as they were. Not with 'up', which first
# pulls the image the compose file has now, even with --no-recreate: if that pull fails, everything stays down. 'up' is
# only the fallback, for when 'start' refuses (e.g. the compose file has a new dependency with no container yet).
start_again() {
  local host="$1"
  shift
  host_compose "${host}" start "$@" || host_compose "${host}" up -d --no-recreate "$@"
}

# 'undeployed_changes <host> <service>...': a line for each of these services that is running with something other than
# what the compose and env files say now (edited or pulled, but not deployed). Compares the hash Compose labels each
# container with to the one it works out from the files, which is how 'up' decides what to recreate.
undeployed_changes() {
  local host="$1" config hashes containers
  shift
  config="$(host_compose "${host}" config --format json)" || return 1
  hashes="$(host_compose "${host}" config --hash '*')" || return 1
  containers="$(host_compose "${host}" ps --format json)" || return 1
  # The config goes in as a file: it's too long for an argument, and holds secrets, which 'ps' would show
  jq -rs --slurpfile config <(printf '%s' "${config}") --arg hashes "${hashes}" --args '
    ($hashes | split("\n") | map(select(length > 0) | split(" ") | {key: .[0], value: .[1]}) | from_entries) as $want
    | flatten | sort_by(.Service)[] | select(.Service | IN($ARGS.positional[]))
    | ((.Labels | capture("com\\.docker\\.compose\\.config-hash=(?<h>[0-9a-f]+)").h) // "") as $have
    | select($want[.Service] != null and $have != $want[.Service])
    | ($config[0].services[.Service].image // .Image) as $image
    | if $image != .Image then "\(.Service): running \(.Image), but the compose file has \($image)"
      else "\(.Service): its settings in the compose or env files have changed" end' "$@" <<<"${containers}"
}

# 'db_version_conflict <host> <service> <image> <dump>': a line describing the difference if the dump is from another
# PostgreSQL major version than the image, or any other TimescaleDB version (its dumps only load into the same one);
# nothing if they match. Starts and changes none of the host's own containers.
db_version_conflict() {
  local host="$1" service="$2" image="$3" dump="$4" versions key value
  local image_pg="" image_ts="" dump_pg="" dump_ts=""
  versions="$(host_run "${host}" docker run --rm -i --network none --entrypoint sh "${image}" -c "${DB_VERSIONS_SCRIPT}" <"${dump}")" ||
    return 1
  while read -r key value; do
    case "${key}" in
      image_pg) image_pg="${value}" ;;
      image_ts) image_ts="${value}" ;;
      dump_pg) dump_pg="${value}" ;;
      dump_ts) dump_ts="${value}" ;;
    esac
  done <<<"${versions}"
  [[ -n "${image_pg}" ]] || return 1
  if [[ "${dump_pg%%.*}" == "${image_pg%%.*}" && "${dump_ts}" == "${image_ts}" ]]; then return 0; fi
  echo "${service}: the backup is from PostgreSQL ${dump_pg:-(unknown version)}${dump_ts:+ with TimescaleDB ${dump_ts}}," \
    "but it now runs PostgreSQL ${image_pg}${image_ts:+ with TimescaleDB ${image_ts}} (${image})"
}

# --- restic ------------------------------------------------------------------------------------------------------

# 'write_excludes <data root> <group> <plan> <file>': the restic exclude file for one group.
write_excludes() {
  local root="$1" group="$2" plan="$3" file="$4" path name
  : >"${file}"
  for name in "${EXCLUDE_FILE_NAMES[@]}"; do echo "${name}" >>"${file}"; done
  while read -r path; do
    for name in "${EXCLUDE_DIR_NAMES[@]}"; do
      printf '%s/%s/**/%s/*\n' "${root}" "${path}" "${name}" >>"${file}"  # '**' also matches no directory
    done
  done < <(plan_paths "${plan}" "${group}")
  while read -r path; do
    printf '%s/%s/*\n' "${root}" "${path}" >>"${file}"  # Matches nothing when the path is a file, which is then copied
  done < <(plan_empty_paths "${plan}" "${group}")
  if [[ "${group%%/*}" == "${EMBY_GROUP}" ]]; then
    for path in "${EMBY_EXCLUDES[@]}"; do printf '%s/%s/*\n' "${root}" "${path}" >>"${file}"; done
  fi
}

# 'image_versions <host> <service>...': '<service>:<image tag>' for each app's container, as it is now rather than as the
# compose file says, which may have been pulled but not deployed yet. Not for the helpers (databases, caches, socket
# proxies), and only once for services that share an image (dispatcharr, not dispatcharr-celery too).
image_versions() {
  local host="$1"
  shift
  host_compose "${host}" ps -a --format json | jq -rs --args '
    flatten
    | map(select(.Service | IN($ARGS.positional[]) and (test("-(db|cache|socket-proxy)$") | not)))
    | map({service: .Service, image: (.Image | sub("@.*$"; ""))} | select(.image | test(":[^/:]+$") and (startswith("sha256:") | not)))
    | sort_by(.service) | group_by(.image) | map(.[0]) | sort_by(.service)[]
    | .service + ":" + (.image | sub("^.*:"; ""))' "$@"
}

VERSION_TAGS=()  # 'version=...' tags for the next restic_backup, from image_versions

# 'restic_backup <host> <group> <data root> <exclude file or ""> <paths...>' (paths relative to the data root, which
# is how they are stored, so a snapshot restores anywhere). Exit code 3 (some files unreadable) is a warning.
restic_backup() {
  local host="$1" group="$2" root="$3" excludes="$4"
  shift 4
  local args=(backup --host "${host}" --tag "${RESTIC_TAG}" --tag "group=${group}" --exclude-caches)
  local tag
  for tag in "${VERSION_TAGS[@]}"; do args+=(--tag "${tag}"); done
  if [[ -n "${excludes}" ]]; then args+=(--exclude-file "${excludes}"); fi
  local rc=0
  (cd "${root}" && restic "${args[@]}" -- "$@") || rc=$?
  if [[ "${rc}" -eq 3 ]]; then
    warn "Snapshot of ${host}/${group} created, but some files couldn't be read (see restic's output)"
    return 0
  fi
  return "${rc}"
}

# 'latest_snapshot <host> <group> [service...]' -> snapshot ID, or nothing. The latest of the whole group or, if every
# service is in one container's snapshots ('<group>/<container>'), the latest of those if it is newer.
latest_snapshot() {
  local host="$1" group="$2"
  shift 2
  restic snapshots --json --host "${host}" --tag "${RESTIC_TAG}" | jq -r --arg g "${group}" '
    def target: [(.tags // [])[] | select(startswith("group=")) | .[6:]][0] // "";
    def has_all($app): ($ARGS.positional | length) > 0 and all($ARGS.positional[]; . == $app or startswith($app + "-"));
    map(select(target | . == $g or (startswith($g + "/") and has_all(.[($g | length) + 1:]))))
    | max_by(.time) | .id // empty' --args "$@"
}

# 'print_snapshots': 'restic snapshots --json' (on stdin) as a table per group, under each host by display name. Restic's
# own table repeats the host and tags for every group. Latest first. The size is restic's: everything in the snapshot,
# before compression and deduplication ('-' if it was taken by a restic too old to record it). The version is empty for
# 'config', 'extras' and snapshots from before 2026-12-27, and has a line per app if the group has several.
print_snapshots() {
  local json host first=true bold="" reset=""
  if [[ -t 1 ]]; then bold="${C_BOLD}" reset="${C_RESET}"; fi
  json="$(cat)"
  if [[ "$(jq 'length' <<<"${json}")" -eq 0 ]]; then
    echo "No snapshots"
    return 0
  fi
  while IFS=$'\t' read -r _ host; do
    if [[ "${first}" == true ]]; then first=false; else printf '\n\n'; fi
    printf '%s== %s%s\n' "${bold}" "$(host_label "${host}")" "${reset}"
    jq -r --arg host "${host}" --arg bold "${bold}" --arg reset "${reset}" '
      def pad($n): . + (" " * ([$n - length, 0] | max));
      def lpad($n): (" " * ([$n - length, 0] | max)) + .;
      def fixed: (. * 100 | round | tostring | lpad(3) | gsub(" "; "0")) | .[:-2] + "." + .[-2:];
      def size:
        if . == null then "-" elif . < 1024 then "\(.) B" elif . < 1048576 then "\(. / 1024 | fixed) KiB"
        elif . < 1073741824 then "\(. / 1048576 | fixed) MiB" else "\(. / 1073741824 | fixed) GiB" end;
      def versions:
        [(.tags // [])[] | select(startswith("version=")) | .[8:] | capture("^(?<app>[^:]*):(?<tag>.*)$")]
        | if length == 1 then [.[0].tag] else map("\(.app) \(.tag)") end;
      map(select(.hostname == $host)
          | . + {group: ([(.tags // [])[] | select(startswith("group="))][0] // "group=(none)" | .[6:]), versions: versions})
      | group_by(.group)[]
      | (sort_by(.time) | reverse) as $rows
      | ("-" * (45 + ([7, ($rows[].versions[] | length)] | max))) as $line
      | "\n\($bold)\($rows[0].group)\($reset)",
        ("ID" | pad(10)) + ("Time" | pad(21)) + ("Size" | lpad(12)) + "  Version",
        $line,
        ($rows[]
          | (.short_id | pad(10)) + (.time[:19] | sub("T"; " ") | pad(21)) + (.summary.total_bytes_processed | size | lpad(12))
            + (.versions[0] // "" | if . == "" then "" else "  " + . end),
            (.versions[1:][] | (" " * 45) + .)),
        $line,
        "\(length) snapshot\(if length == 1 then "" else "s" end)"
    ' <<<"${json}"
  done < <(jq -r '[.[].hostname] | unique[]' <<<"${json}" |
    while read -r host; do printf '%s\t%s\n' "$(host_name "${host}")" "${host}"; done | sort -f)
}

# --- rsync between a host's checkout and a local copy --------------------------------------------------------------

# 'write_rsync_filter <file> <group> <dirs-only file> <paths...>': rules that copy only the given paths (and the
# directories leading to them), and of each path in the dirs-only file only the directory itself. The same content
# restic leaves out is left out here too, so a pull copies less, and a restore (with --delete) leaves it alone rather
# than deleting it. Paths are relative to the transfer's root.
write_rsync_filter() {
  local file="$1" group="$2" dirs_only="$3" path parent name
  shift 3
  declare -A parents=()
  : >"${file}"
  echo '- *.template' >>"${file}"  # Tracked in git, never in a snapshot: a restore must not delete them
  for name in "${EXCLUDE_FILE_NAMES[@]}"; do printf -- '- %s\n' "${name}" >>"${file}"; done
  # Kept-empty paths come before the name rules, which would drop a mount such as 'logs/access' itself. No trailing
  # '/': a file there (reitti-tile-cache's nginx.conf) is copied, a directory keeps only itself.
  while read -r path; do
    [[ -n "${path}" ]] || continue
    printf -- '+ /%s\n- /%s/*\n' "${path}" "${path}" >>"${file}"
    parent="$(dirname "${path}")"
    while [[ "${parent}" != . ]]; do parents["${parent}"]=1; parent="$(dirname "${parent}")"; done
  done <"${dirs_only}"
  for name in "${EXCLUDE_DIR_NAMES[@]}"; do printf -- '- %s/*\n' "${name}" >>"${file}"; done
  if [[ "${group%%/*}" == "${EMBY_GROUP}" ]]; then
    for path in "${EMBY_EXCLUDES[@]}"; do printf -- '- /%s/*\n' "${path}" >>"${file}"; done
  fi
  for path in "$@"; do
    printf -- '+ /%s\n+ /%s/***\n' "${path}" "${path}" >>"${file}"
    parent="$(dirname "${path}")"
    while [[ "${parent}" != . ]]; do parents["${parent}"]=1; parent="$(dirname "${parent}")"; done
  done
  for parent in "${!parents[@]}"; do printf -- '+ /%s/\n' "${parent}" >>"${file}"; done
  echo '- *' >>"${file}"
}

# --- Uptime Kuma maintenance windows ---------------------------------------------------------------------------------
# With AutoKuma's 'kuma' CLI (https://github.com/BigBoot/AutoKuma, release binary 'kuma-linux'), which logs in to Uptime
# Kuma with the same account as AutoKuma. The windows are made once in Uptime Kuma (strategy 'Active/Inactive Manually')
# and found by title. preflight_kuma checks all of that before anything is stopped, and stops the run with what to fix;
# once the backup has started, a window that can't be started or ended is only a warning.

declare -A KUMA_IDS=()  # Maintenance title -> ID, filled in by preflight_kuma
readonly KUMA_RELEASES="https://github.com/BigBoot/AutoKuma/releases"
readonly KUMA_SKIP_HINT='To back up without maintenance windows: pass --no-maintenance, or set BACKUP_KUMA_CLI="" in env/backup.env.'

kuma_enabled() { [[ -n "${BACKUP_KUMA_CLI:-}" && -n "${BACKUP_KUMA_MAINTENANCE:-}" ]]; }

kuma() {
  (
    # shellcheck source=../../env/shared/uptime-kuma-login.env.template
    source "${KUMA_LOGIN_FILE}"
    export KUMA__URL="${UPTIME_KUMA_URL}" KUMA__USERNAME="${UPTIME_KUMA_USERNAME}" KUMA__PASSWORD="${UPTIME_KUMA_PASSWORD}"
    "${BACKUP_KUMA_CLI}" "$@"
  )
}

# 'kuma_die <problem> <fix...>': one error, then each fix line, then how to skip the windows instead.
kuma_die() {
  local line
  error "Uptime Kuma maintenance: $1"
  shift
  for line in "$@"; do printf '  %s\n' "${line}" >&2; done
  printf '  %s\n' "${KUMA_SKIP_HINT}" >&2
  exit 1
}

# Called only when BACKUP_KUMA_CLI is set (and --no-maintenance wasn't given). One login: Uptime Kuma allows 20 a minute.
preflight_kuma() {
  local cli="${BACKUP_KUMA_CLI}" resolved url missing list err_file title covers count strategy titles
  local -a windows=("${BACKUP_KUMA_MAINTENANCE:-}" "every monitor") err

  [[ -n "${BACKUP_KUMA_MAINTENANCE:-}" ]] || kuma_die "BACKUP_KUMA_CLI is set, but BACKUP_KUMA_MAINTENANCE is empty" \
    "Set BACKUP_KUMA_MAINTENANCE in env/backup.env to the title of the window that covers every monitor."
  if [[ -n "${BACKUP_KUMA_MAINTENANCE_EMBY:-}" ]]; then
    [[ "${BACKUP_KUMA_MAINTENANCE_EMBY}" != "${BACKUP_KUMA_MAINTENANCE}" ]] \
      || kuma_die "BACKUP_KUMA_MAINTENANCE and BACKUP_KUMA_MAINTENANCE_EMBY are the same window" \
        "The Emby window must be a second one covering only Emby's monitors, or set BACKUP_KUMA_MAINTENANCE_EMBY=\"\"."
    windows+=("${BACKUP_KUMA_MAINTENANCE_EMBY}" "only Emby's, Dispatcharr's and Tunarr's monitors")
  fi

  # The CLI itself
  if [[ "${cli}" == */* ]]; then
    resolved="${cli}"
    [[ -f "${resolved}" ]] || resolved=""
  else
    resolved="$(type -P -- "${cli}")" || resolved=""  # PATH only: the kuma() function below has the same name
  fi
  if [[ -z "${resolved}" || -d "${resolved}" ]]; then
    kuma_die "BACKUP_KUMA_CLI is '${cli}', but there is no such program on this host" \
      "Install AutoKuma's kuma CLI: download 'kuma-linux' from a release at ${KUMA_RELEASES}," \
      "check it against the release's checksum, then:  sudo install -m 755 kuma-linux /usr/local/bin/kuma" \
      "and set BACKUP_KUMA_CLI=\"/usr/local/bin/kuma\" in env/backup.env."
  fi
  [[ -x "${resolved}" ]] || kuma_die "'${resolved}' isn't executable" "Make it so:  sudo chmod 755 '${resolved}'"
  "${resolved}" --help >/dev/null 2>&1 || kuma_die "'${resolved}' doesn't run on this host" \
    "It should be the 'kuma-linux' file of an AutoKuma release (${KUMA_RELEASES}), for this CPU ($(uname -m))." \
    "Run '${resolved} --help' to see the error; download it again if the file is damaged."
  BACKUP_KUMA_CLI="${resolved}"

  # The login (AutoKuma's account)
  [[ -f "${KUMA_LOGIN_FILE}" ]] || kuma_die "there is no env/shared/uptime-kuma-login.env, the login the CLI uses" \
    "Copy env/shared/uptime-kuma-login.env.template to it and fill in UPTIME_KUMA_URL, UPTIME_KUMA_USERNAME and" \
    "UPTIME_KUMA_PASSWORD with AutoKuma's account (the account must not have 2FA: the CLI can't enter a code)."
  missing="$(
    # shellcheck source=../../env/shared/uptime-kuma-login.env.template
    source "${KUMA_LOGIN_FILE}" >/dev/null 2>&1 || echo "(the file has an error)"
    for var in UPTIME_KUMA_URL UPTIME_KUMA_USERNAME UPTIME_KUMA_PASSWORD; do [[ -n "${!var:-}" ]] || printf ' %s' "${var}"; done
  )"
  missing="${missing# }"
  [[ -z "${missing}" ]] || kuma_die "env/shared/uptime-kuma-login.env is missing: ${missing}" \
    "Fill them in (see env/shared/uptime-kuma-login.env.template), with AutoKuma's Uptime Kuma account."
  # shellcheck source=../../env/shared/uptime-kuma-login.env.template
  url="$(source "${KUMA_LOGIN_FILE}" && echo "${UPTIME_KUMA_URL}")"
  [[ "${url}" =~ ^https?:// ]] || kuma_die "UPTIME_KUMA_URL in env/shared/uptime-kuma-login.env isn't a URL" \
    "It should be Uptime Kuma's address, starting with https:// (or http://)."

  # Logging in and finding the windows
  err_file="$(mktemp -p "${BACKUP_STAGING_DIR}")"
  if ! list="$(kuma maintenance list 2>"${err_file}")"; then
    mapfile -t err < <(tail -n 5 "${err_file}")
    rm -f "${err_file:?}"
    [[ ${#err[@]} -gt 0 ]] || err=("(no error message)")
    kuma_die "the CLI couldn't list the maintenance windows at ${url}:" "${err[@]/#/  }" \
      "Check that the URL opens from this host (curl -sI ${url}), that the username and password in" \
      "env/shared/uptime-kuma-login.env are right and the account has no 2FA. Uptime Kuma allows 20 logins a minute:" \
      "after several tries, wait a minute."
  fi
  rm -f "${err_file:?}"
  # An array of windows, or an object of them keyed by ID: made an array, each with its ID
  local raw="${list}"
  if ! list="$(jq -ce '
      if type == "object" then [to_entries[] | .value + {id: (.value.id // (.key | tonumber? // .key))}]
      elif type == "array" then . else error("not a list") end
      | if all(.[]; type == "object" and has("title")) then . else error("no titles") end' <<<"${raw}" 2>/dev/null)"; then
    kuma_die "unexpected answer from '${BACKUP_KUMA_CLI} maintenance list' (not a list of maintenance windows):" \
      "  $(head -c 300 <<<"${raw}" | tr '\n' ' ')" \
      "Is it AutoKuma's kuma CLI (v2)? Run it by hand to see its full output:" \
      "  (source env/shared/uptime-kuma-login.env && KUMA__URL=\"\${UPTIME_KUMA_URL}\" KUMA__USERNAME=\"\${UPTIME_KUMA_USERNAME}\" \\" \
      "    KUMA__PASSWORD=\"\${UPTIME_KUMA_PASSWORD}\" ${BACKUP_KUMA_CLI} maintenance list)"
  fi
  titles="$(jq -r '[.[].title | "'"'"'\(.)'"'"'"] | if length == 0 then "(none)" else join(", ") end' <<<"${list}")"

  set -- "${windows[@]}"
  while [[ $# -gt 0 ]]; do
    title="$1" covers="$2"
    shift 2
    count="$(jq --arg t "${title}" '[.[] | select(.title == $t)] | length' <<<"${list}")"
    if [[ "${count}" -eq 0 ]]; then
      kuma_die "Uptime Kuma has no maintenance window titled '${title}' (it has: ${titles})" \
        "Create it once in Uptime Kuma: Maintenance > Schedule Maintenance, title '${title}', strategy" \
        "'Active/Inactive Manually', covering ${covers}. If it's active once saved, pause it." \
        "Or set the title in env/backup.env to an existing window's (exact match, case included)."
    fi
    [[ "${count}" -eq 1 ]] || kuma_die "Uptime Kuma has ${count} maintenance windows titled '${title}'" \
      "Rename or delete the extra ones, so the script knows which to start."
    strategy="$(jq -r --arg t "${title}" '.[] | select(.title == $t) | .strategy // "manual"' <<<"${list}")"
    [[ "${strategy}" == manual ]] || kuma_die "the window '${title}' uses the '${strategy}' strategy" \
      "Edit it in Uptime Kuma and set the strategy to 'Active/Inactive Manually': the script starts and ends it."
    KUMA_IDS["${title}"]="$(jq -r --arg t "${title}" '.[] | select(.title == $t) | .id' <<<"${list}")"
    if [[ "$(jq -r --arg t "${title}" '.[] | select(.title == $t) | .active // false' <<<"${list}")" == true ]]; then
      warn "The Uptime Kuma window '${title}' is already on; the backup will end it when it's done with it"
    fi
    log "Uptime Kuma window '${title}' found"
  done
}

# 'kuma_maintenance <title> <resume|pause>': starts or ends a window that preflight_kuma found.
kuma_maintenance() {
  local title="$1" action="$2" id
  kuma_enabled || return 0
  id="${KUMA_IDS[${title}]:-}"
  if [[ -n "${id}" ]] && kuma maintenance "${action}" "${id}" >/dev/null; then
    log "Uptime Kuma maintenance '${title}': $([[ "${action}" == resume ]] && echo started || echo ended)"
  else
    warn "Couldn't ${action} the Uptime Kuma maintenance '${title}'; carrying on"
  fi
}
