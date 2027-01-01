#!/usr/bin/env bash
# Backs up the whole stack to the restic repository set in env/backup.env: each host's container storage, a dump of
# every database, and its env files, secrets and certificates. Run on Main (the only host that reaches the others):
#
#   scripts/backup/backup.sh [options]
#
# It runs itself with sudo, and keeps a log of each run in backup_logs/. Closing the terminal
# doesn't stop it. The console shows a live view of the run (progress.sh), and the full output only of a container group
# that has a problem; the log always has everything.
#
# Each container group (one compose/<container-group>.yml: its services, storage, databases and env files) is stopped
# only while it is copied, and started again before the next one. So the stack is never all down at once, and Emby, whose storage
# dwarfs the rest, goes last, on its own. If a critical one (CRITICAL_GROUPS in lib.sh) doesn't come back up, the run
# pauses. While it runs, an Uptime Kuma maintenance window is on.
#
# Setup (once): env/backup.env.template, then doc/backups.md. Restore with scripts/backup/restore.sh.
set -Eeuo pipefail

# shellcheck source=lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
SCRIPT_ARGS=("$@")  # For require_root, which may run the script again with sudo

usage() {
  cat >&2 <<EOF
Usage: $(basename "$0") [options]

  -y, --yes            Don't ask before starting (still asks if a compose or env file has changes not deployed yet, or if
                       a critical container group doesn't come back up)
  -v, --verbose        Print everything as it happens, instead of the live progress view (also without a terminal). The log in
                       backup_logs/ always has everything
  -n, --dry-run        Show what would be backed up (and check SSH, restic and Uptime Kuma), change nothing
  --host <host>        Only this host: ${ALL_HOSTS[*]}, or its BACKUP_<HOST>_NAME (repeatable; default all)
  --container-group <name>
                       Only this container group: a compose/<name>.yml name, '${CONFIG_GROUP}' or '${EXTRAS_GROUP}' (repeatable)
  --container <name>   Only this container, with its helpers (its database, cache, ...): e.g. 'dispatcharr', which is in the
                       '${EMBY_GROUP}' container group. The rest of its container group keeps running (repeatable)
  --no-maintenance     Don't start an Uptime Kuma maintenance window
  --no-forget          Don't apply BACKUP_RETENTION (only applied after a full backup of every host and container
                       group, and never to a container group no longer in a compose file)
  -h, --help           Show this help
EOF
  exit "${1:-1}"
}

ASSUME_YES=false  # -y; read by confirm() in lib.sh
DRY_RUN=false
VERBOSE=false
MAINTENANCE=true
FORGET=true
SELECTED_HOSTS=()
SELECTED_GROUPS=()
SELECTED_CONTAINERS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -y | --yes)
      # shellcheck disable=SC2034  # Read by confirm() in lib.sh, which shellcheck sees only with -x
      ASSUME_YES=true
      ;;
    -v | --verbose) VERBOSE=true ;;
    -n | --dry-run) DRY_RUN=true ;;
    --host) [[ $# -ge 2 ]] || usage; SELECTED_HOSTS+=("$2"); shift ;;  # Checked once the names are loaded
    --container-group) [[ $# -ge 2 ]] || usage; SELECTED_GROUPS+=("$2"); shift ;;
    --container) [[ $# -ge 2 ]] || usage; SELECTED_CONTAINERS+=("$2"); shift ;;
    --no-maintenance) MAINTENANCE=false ;;
    --no-forget) FORGET=false ;;
    -h | --help) usage 0 ;;
    *) error "Unknown option '$1'"; usage ;;
  esac
  shift
done

FULL_RUN=true
WHOLE_HOSTS=true  # No --container-group or --container
[[ ${#SELECTED_GROUPS[@]} -eq 0 && ${#SELECTED_CONTAINERS[@]} -eq 0 ]] || WHOLE_HOSTS=false
[[ ${#SELECTED_HOSTS[@]} -eq 0 && "${WHOLE_HOSTS}" == true ]] || FULL_RUN=false

selected_group() {
  [[ "${WHOLE_HOSTS}" == true || " ${SELECTED_GROUPS[*]} " == *" $1 "* ]]
}

# A 'group' from here on is a target: a container group, or '<container group>/<container>' (--container; see lib.sh)

# --- One group ---------------------------------------------------------------------------------------------------

STOPPED=()  # Services this group's backup stopped, so a failure can start them again

CURRENT_WORK=""  # The group's dumps, deleted however it ends

group_cleanup() {
  if [[ -n "${CURRENT_WORK}" ]]; then rm -rf "${CURRENT_WORK:?}"; fi
  [[ ${#STOPPED[@]} -gt 0 ]] || return 0
  warn "Starting the services stopped for this backup again: ${STOPPED[*]}"
  start_again "${CURRENT_HOST}" "${STOPPED[@]}" || error "Couldn't start them: check by hand"
}

readonly STOP_FAILED=3  # backup_group's exit code when a service couldn't be stopped

# 'stop_services <host> <service>...': only in backup_group
stop_services() {
  local host="$1"
  shift
  host_compose "${host}" stop "$@" || { error "Couldn't stop: $*"; exit "${STOP_FAILED}"; }
}

# Only in a subshell (run_isolated): its EXIT trap starts anything it stopped if it fails.
backup_group() {
  local host="$1" group="$2" plan="$3" start root work
  start="$(date +%s)"
  root="$(host_data_root "${host}")"
  work="${root}/${WORK_DIR_NAME}/${group}"
  CURRENT_HOST="${host}"
  CURRENT_WORK="${work}"
  trap group_cleanup EXIT
  step "$(host_name "${host}"): ${group}"

  local services dbs paths dirs_only running
  mapfile -t services < <(plan_services "${plan}" "${group}")
  mapfile -t dbs < <(plan_db_services "${plan}" "${group}")
  mapfile -t paths < <(plan_paths "${plan}" "${group}")
  mapfile -t dirs_only < <(plan_empty_paths "${plan}" "${group}")
  mapfile -t running < <(running_services "${host}" | grep -Fx -f <(printf '%s\n' "${services[@]}") || true)
  printf '%s\n' "${running[@]}" >"${RUN_DIR}/running"  # For critical_check, if this fails

  # Only storage and databases need the services stopped; env files, secrets and certificates don't change
  local needs_stop=false
  if [[ ${#dbs[@]} -gt 0 ]] || jq -e --arg g "${group}" '[.groups[$g].services[].data[]] | length > 0' "${plan}" >/dev/null; then
    needs_stop=true
  fi

  local version
  while read -r version; do VERSION_TAGS+=("version=${version}"); done < <(image_versions "${host}" "${services[@]}")
  [[ ${#VERSION_TAGS[@]} -gt 0 ]] || warn "No image versions found for ${group}: its snapshot won't show any"

  rm -rf "${work:?}"
  mkdir -p "${work}"
  chmod 700 "${root}/${WORK_DIR_NAME}"

  # The app's own export, while it's still running. Nothing has been stopped yet, so giving up here leaves everything as it
  # was: starting the containers that were running only matters if one went down during the export.
  if ! run_export "${host}" "${group}" "${work}"; then
    if [[ ${#running[@]} -gt 0 ]]; then
      log "Making sure these are still running: ${running[*]}"
      start_again "${host}" "${running[@]}" || error "Couldn't start them: check by hand"
    fi
    die "$(host_name "${host}")/${group} was not backed up, as its export failed"
  fi

  # Stop the apps first, keeping their databases up for the dumps
  local apps=() service
  for service in "${running[@]}"; do
    if [[ " ${dbs[*]} " != *" ${service} "* ]]; then apps+=("${service}"); fi
  done
  if [[ "${needs_stop}" == true && ${#apps[@]} -gt 0 ]]; then
    log "Stopping ${apps[*]}"
    STOPPED+=("${apps[@]}")
    stop_services "${host}" "${apps[@]}"
  fi

  local db
  for db in "${dbs[@]}"; do
    if [[ " ${running[*]} " != *" ${db} "* ]]; then
      log "Starting ${db} (was stopped) just for its dump"
      host_compose "${host}" up -d --no-recreate --no-deps --wait "${db}"
    fi
    log "Dumping ${db}"
    host_compose "${host}" exec -T "${db}" sh -c "${PG_DUMP_SCRIPT}" >"${work}/${db}.dump"
    host_compose "${host}" exec -T "${db}" pg_restore -l <"${work}/${db}.dump" >/dev/null ||
      die "The dump of ${db} can't be read back"
    log "  $(du -h "${work}/${db}.dump" | cut -f1)"
    if [[ " ${running[*]} " == *" ${db} "* ]]; then STOPPED+=("${db}"); fi
    stop_services "${host}" "${db}"
  done

  # Anything else still running (caches)
  local rest=()
  for service in "${running[@]}"; do
    if [[ " ${STOPPED[*]} " != *" ${service} "* ]]; then rest+=("${service}"); fi
  done
  if [[ "${needs_stop}" == true && ${#rest[@]} -gt 0 ]]; then
    STOPPED+=("${rest[@]}")
    stop_services "${host}" "${rest[@]}"
  fi

  jq --arg g "${group}" --arg created "$(date -Iseconds)" --argjson running "$(printf '%s\n' "${running[@]}" | jq -R . | jq -s 'map(select(length > 0))')" \
    '{host, group: $g, created: $created, running: $running, groups: {($g): .groups[$g]}}' "${plan}" >"${work}/manifest.json"

  if is_remote "${host}"; then
    log "Copying from $(host_name "${host}")"
    local filter
    filter="$(mktemp -p "${RUN_DIR}")"
    write_rsync_filter "${filter}" "${group}" <(printf '%s\n' "${dirs_only[@]}") "${paths[@]}"
    mkdir -p "${root}"
    host_rsync --delete --filter="merge ${filter}" "$(host_ssh "${host}"):$(host_repo "${host}")/" "${root}/"
    rm -f "${filter}"
  fi

  local existing=() path
  for path in "${paths[@]}" "${dirs_only[@]}"; do
    if [[ -n "${path}" && -e "${root}/${path}" ]]; then existing+=("${path}"); elif [[ -n "${path}" ]]; then warn "Not found, skipped: ${path}"; fi
  done
  local excludes
  excludes="$(mktemp -p "${RUN_DIR}")"
  write_excludes "${root}" "${group}" "${plan}" "${excludes}"
  log "Snapshot"
  restic_backup "${host}" "${group}" "${root}" "${excludes}" "${existing[@]}" "${WORK_DIR_NAME}/${group}"
  rm -f "${excludes}"
  rm -rf "${work:?}"  # The dumps: they hold the databases' contents
  (cd "${root:?}" && rmdir --parents --ignore-fail-on-non-empty "$(dirname "${WORK_DIR_NAME}/${group}")")

  if [[ ${#STOPPED[@]} -gt 0 ]]; then
    log "Starting ${STOPPED[*]}"
    local started=("${STOPPED[@]}")
    STOPPED=()
    start_again "${host}" "${started[@]}" || { error "Backed up, but couldn't start again: ${started[*]}"; exit 2; }
    host_compose "${host}" start --wait --wait-timeout 600 "${started[@]}" ||
      { error "Backed up, but not healthy again within 10 minutes: ${started[*]}"; exit 2; }
  fi
  success "$(host_name "${host}")/${group} backed up in $(elapsed "${start}")"
}

# 'run_export <host> <group> <work dir>': the group's export script (EXPORTS_DIR in lib.sh), if it has one. If this
# is the only container group in the run, a failure is an error, returned so that it isn't backed up. Otherwise it's a
# warning, kept in RUN_DIR for the end of the run, and the backup goes on without the export.
run_export() {
  local host="$1" group="$2" work="$3" command
  mapfile -t command < <(export_command "${group}")
  [[ ${#command[@]} -gt 0 ]] || return 0
  log "Exporting through the app's API (${command[0]#"${REPO_ROOT}/"})"
  if ! timeout "${EXPORT_TIMEOUT}" bash "${command[0]}" "${host}" "${work}" "${command[@]:1}"; then
    if [[ "${TARGETS}" -eq 1 ]]; then
      error "The export of $(host_name "${host}")/${group} failed"
      return 1
    fi
    warn "The export of $(host_name "${host}")/${group} failed: backing it up without it (its dumps and files still are)"
    echo "$(host_name "${host}")/${group}" >>"${RUN_DIR}/exports_failed"
  fi
}

# The host's env files, secrets and certificates, without stopping anything.
backup_config() {
  local host="$1" root start
  start="$(date +%s)"
  root="$(host_data_root "${host}")"
  step "$(host_name "${host}"): ${CONFIG_GROUP} (env files, secrets, certificates)"
  if is_remote "${host}"; then
    local filter
    filter="$(mktemp -p "${RUN_DIR}")"
    write_rsync_filter "${filter}" "${CONFIG_GROUP}" /dev/null env 'docker/*/certs'
    mkdir -p "${root}"
    host_rsync --delete --filter="merge ${filter}" "$(host_ssh "${host}"):$(host_repo "${host}")/" "${root}/"
    rm -f "${filter}"
  fi
  local excludes paths=(env)
  excludes="$(mktemp -p "${RUN_DIR}")"
  echo '*.template' >"${excludes}"
  shopt -s nullglob
  for path in "${root}"/docker/*/certs; do paths+=("${path#"${root}/"}"); done
  shopt -u nullglob
  restic_backup "${host}" "${CONFIG_GROUP}" "${root}" "${excludes}" "${paths[@]}"
  rm -f "${excludes}"
  success "$(host_name "${host}")/${CONFIG_GROUP} backed up in $(elapsed "${start}")"
}

# BACKUP_EXTRA_PATHS: files on Main outside this repo, stored relative to '/'.
backup_extras() {
  step "main: ${EXTRAS_GROUP} (BACKUP_EXTRA_PATHS)"
  local paths=() path
  for path in "${BACKUP_EXTRA_PATHS[@]}"; do
    if [[ -e "${path}" ]]; then paths+=("${path#/}"); else warn "Not found, skipped: ${path}"; fi
  done
  [[ ${#paths[@]} -gt 0 ]] || { warn "Nothing to back up"; return 0; }
  restic_backup main "${EXTRAS_GROUP}" / "" "${paths[@]}"
  success "main/${EXTRAS_GROUP} backed up"
}

# 'run_isolated <function> <args...>': runs it in a subshell, so a failure ends only that group. Sets LAST_RC.
# Never call it inside 'if', '&&' or '||': bash would ignore 'set -e' in the subshell.
run_isolated() {
  set +e
  (
    set -Eeuo pipefail
    trap 'exit 130' INT TERM
    "$@"
  )
  LAST_RC=$?
  set -e
}

# --- Critical container groups (CRITICAL_GROUPS in lib.sh) ---------------------------------------------------------------

# 'critical_check <host>': whether everything that was running in the group just backed up is running and healthy, after
# trying to start whatever isn't
critical_check() {
  local host="$1" services
  mapfile -t services < <(grep . "${RUN_DIR}/running" 2>/dev/null || true)
  [[ ${#services[@]} -gt 0 ]] || return 0  # It failed before it stopped anything, or nothing was running
  log "Checking that these are running and healthy: ${services[*]}"
  host_compose "${host}" start --wait --wait-timeout "600" "${services[@]}"
}

# 'critical_pause <host> <group> <exit code>': after a critical group's backup failed. Returns at once if it's back up (and
# could be stopped), otherwise once it is, or once told to carry on. With no terminal to ask on, or if it's closed, the run
# ends here.
critical_pause() {
  local host="$1" group="$2" rc="$3" name problem choice title
  name="$(host_name "${host}")/${group}"
  if critical_check "${host}"; then
    [[ "${rc}" -eq "${STOP_FAILED}" ]] || { log "${name} is up: carrying on"; return 0; }
    problem="couldn't be stopped (it is running)"
  else
    problem="isn't running and healthy"
  fi

  progress pause
  step "Paused: ${name} is critical, and ${problem}"
  # Its monitors are under maintenance: end that, so that Uptime Kuma can report it while this waits
  local windows=("${ACTIVE_WINDOWS[@]}")
  ACTIVE_WINDOWS=()
  for title in "${windows[@]}"; do kuma_maintenance "${title}" pause; done
  [[ -t 0 ]] || die "Stopped, as there is no terminal to ask on. Nothing after ${name} was backed up"
  cat >&2 <<EOF
Nothing else is stopped while this waits. In another terminal, on $(host_name "${host}"), from the repo root:
  docker compose -f $(host_compose_file "${host}") ps -a
  docker compose -f $(host_compose_file "${host}") logs --tail 50 <container>
Then choose:
  r  Check it again, and carry on if it's running and healthy
  c  Carry on anyway, with whatever is left to back up
  s  Stop here (anything left isn't backed up)
EOF
  while true; do
    read -r -p "What next? [r/c/s] " choice || choice=s
    progress answer "${choice}"
    case "${choice,,}" in
      r)
        if critical_check "${host}"; then success "${name} is running and healthy"; break; fi
        warn "${name} still isn't running and healthy"
        ;;
      c) warn "Carrying on without ${name}"; break ;;
      s) die "Stopped at ${name}. Nothing after it was backed up" ;;
      *) ;;
    esac
  done
  for title in "${windows[@]}"; do kuma_maintenance "${title}" resume; done
  ACTIVE_WINDOWS=("${windows[@]}")
  progress resume
}

# --- Live view (progress.sh) ---------------------------------------------------------------------------------------------

# '<name>/<group><TAB><seconds>' for every container group in the logs, and 'retention' for the retention and check: the
# median of the last 5 times each was backed up, so that one unusual run doesn't matter. A failed backup has no time.
# Logs from before write_log have the same text, without what it puts before each line.
previous_durations() {
  local logs=() newest_first=() i
  shopt -s nullglob
  logs=("$(dirname -- "${LOG_FILE}")"/backup_[0-9]*.log)
  shopt -u nullglob
  for ((i = ${#logs[@]} - 1; i >= 0 && ${#newest_first[@]} < 50; i--)); do
    if [[ "${logs[i]}" != "${LOG_FILE}" ]]; then newest_first+=("${logs[i]}"); fi
  done
  [[ ${#newest_first[@]} -gt 0 ]] || return 0
  awk '
    function report(name, time,   parts, n, i, seconds) {
      if (count[name] >= 5) return
      n = split(time, parts, " ")
      for (i = 1; i <= n; i++) seconds += parts[i] * (parts[i] ~ /h$/ ? 3600 : parts[i] ~ /m$/ ? 60 : 1)
      for (i = ++count[name]; i > 1 && times[name, i - 1] > seconds; i--) times[name, i] = times[name, i - 1]
      times[name, i] = seconds
    }
    { sub(/^[0-9-]+ [0-9:]+ [A-Z]+ +\[[^]]*\] /, "") }
    / backed up in ([0-9]+[hms] ?)+$/ { time = $0; sub(/.* backed up in /, "", time); sub(/ backed up in .*/, ""); report($0, time) }
    /^  Retention and check  / { sub(/^  Retention and check +/, ""); report("retention", $0) }
    END {
      for (name in count) {
        n = count[name]
        printf "%s\t%d\n", name, (times[name, int((n + 1) / 2)] + times[name, int((n + 2) / 2)]) / 2
      }
    }
  ' "${newest_first[@]}"
}

# Tells the live view what this run will do, and starts it
start_progress() {
  [[ "${PROGRESS}" == true ]] || return 0
  local -A seconds=()
  local name value host group
  while IFS=$'\t' read -r name value; do seconds["${name}"]="${value}"; done < <(previous_durations || true)
  for host in "${HOSTS[@]}"; do
    name="$(host_name "${host}")"
    for group in ${HOST_GROUPS[${host}]}; do progress target "${name}" "${group}" "${seconds["${name}/${group}"]:-}"; done
  done
  if [[ "${FULL_RUN}" == true && "${FORGET}" == true ]]; then progress tail "${seconds[retention]:-0}"; fi
  progress start
}

# --- Main --------------------------------------------------------------------------------------------------------

require_root "${SCRIPT_ARGS[@]}"
load_config
selected=()
for host in "${SELECTED_HOSTS[@]}"; do
  host="$(resolve_host "${host}")" || exit 1
  selected+=("${host}")
done
HOSTS=()
for host in "${ALL_HOSTS[@]}"; do
  if [[ ${#selected[@]} -eq 0 || " ${selected[*]} " == *" ${host} "* ]]; then HOSTS+=("${host}"); fi
done
[[ "${MAINTENANCE}" == true ]] || BACKUP_KUMA_CLI=""
preflight_main
if [[ "${VERBOSE}" == false && "${DRY_RUN}" == false && -t 1 && -t 2 && "${TERM:-dumb}" != dumb ]]; then
  # shellcheck disable=SC2034  # Read by start_log and progress in lib.sh, which shellcheck sees only with -x
  PROGRESS=true
fi
if [[ "${DRY_RUN}" == true ]]; then start_log backup-dry-run; else start_log backup; fi
if [[ -n "${BACKUP_KUMA_CLI:-}" ]]; then
  step "Checking Uptime Kuma"
  preflight_kuma
fi
RUN_DIR="$(mktemp -d "${BACKUP_STAGING_DIR}/run.XXXXXX")"
ACTIVE_WINDOWS=()

on_exit() {
  local rc=$?
  local title
  progress end "${rc}"
  for title in "${ACTIVE_WINDOWS[@]}"; do kuma_maintenance "${title}" pause; done
  rm -rf "${RUN_DIR:?}"
  end_log
  exit "${rc}"
}
trap on_exit EXIT
trap 'error "Cancelled"; exit 130' INT TERM

step "Checking the hosts"
for host in "${HOSTS[@]}"; do
  if is_remote "${host}"; then preflight_remote "${host}"; fi
  build_plan "${host}" "${RUN_DIR}/${host}.json"
done

# Groups to back up per host, in order: config first, Emby last
declare -A HOST_GROUPS=()
found_groups=()
found_containers=()
for host in "${HOSTS[@]}"; do
  list=()
  if selected_group "${CONFIG_GROUP}"; then list+=("${CONFIG_GROUP}"); found_groups+=("${CONFIG_GROUP}"); fi
  if [[ "${host}" == main && ${#BACKUP_EXTRA_PATHS[@]} -gt 0 ]] && selected_group "${EXTRAS_GROUP}"; then
    list+=("${EXTRAS_GROUP}")
    found_groups+=("${EXTRAS_GROUP}")
  fi
  emby=()
  while read -r group; do
    selected_group "${group}" || continue
    found_groups+=("${group}")
    if [[ "${host}" == main && "${group}" == "${EMBY_GROUP}" ]]; then emby+=("${group}"); else list+=("${group}"); fi
  done < <(plan_groups "${RUN_DIR}/${host}.json")
  for container in "${SELECTED_CONTAINERS[@]}"; do
    target="$(plan_find_container "${RUN_DIR}/${host}.json" "${container}")"
    [[ -n "${target}" ]] || continue
    found_containers+=("${container}")
    # Already in the run: its whole container group, or a helper of the same app
    if [[ " ${list[*]} ${emby[*]} " == *" ${target%%/*} "* || " ${list[*]} ${emby[*]} " == *" ${target} "* ]]; then continue; fi
    if [[ "${target}" == */* ]]; then plan_add_container "${RUN_DIR}/${host}.json" "${target}"; fi
    if [[ "${host}" == main && "${target%%/*}" == "${EMBY_GROUP}" ]]; then emby+=("${target}"); else list+=("${target}"); fi
  done
  list+=("${emby[@]}")
  HOST_GROUPS["${host}"]="${list[*]}"
done
host_names="$(for host in "${HOSTS[@]}"; do host_name "${host}"; done | paste -sd' ')"
for group in "${SELECTED_GROUPS[@]}"; do
  [[ " ${found_groups[*]} " != *" ${group} "* ]] || continue
  for host in "${HOSTS[@]}"; do
    target="$(plan_find_container "${RUN_DIR}/${host}.json" "${group}")"
    [[ -z "${target}" ]] || die "'${group}' is a container of the '${target%%/*}' container group: use --container ${group}"
  done
  die "No container group '${group}' on: ${host_names}"
done
for container in "${SELECTED_CONTAINERS[@]}"; do
  [[ " ${found_containers[*]} " == *" ${container} "* ]] || die "No container '${container}' in the compose files of: ${host_names}"
done
# With --container-group or --container, only the hosts that have one of them: the others have nothing to back up, plan or report
if [[ "${WHOLE_HOSTS}" == false ]]; then
  hosts=()
  for host in "${HOSTS[@]}"; do
    if [[ -n "${HOST_GROUPS[${host}]}" ]]; then hosts+=("${host}"); fi
  done
  HOSTS=("${hosts[@]}")
fi

step "Plan"
for host in "${HOSTS[@]}"; do
  plan="${RUN_DIR}/${host}.json"
  echo "${C_BOLD}$(host_label "${host}")${C_RESET}" >&2
  root="$(host_data_root "${host}")"
  for group in ${HOST_GROUPS[${host}]}; do
    case "${group}" in
      "${CONFIG_GROUP}") echo "  ${group}: env files, secrets and certificates" >&2 ;;
      "${EXTRAS_GROUP}") echo "  ${group}: ${BACKUP_EXTRA_PATHS[*]}" >&2 ;;
      *)
        critical=""
        if is_critical "${host}" "${group}"; then critical=" (critical)"; fi
        echo "  ${group}: $(plan_services "${plan}" "${group}" | paste -sd' ')${critical}" >&2
        if [[ "${DRY_RUN}" == true ]]; then
          export_command "${group}" | sed "1s|^${REPO_ROOT}/|      export: |; 2s/^/        only: /" >&2
          plan_db_services "${plan}" "${group}" | sed 's/^/      dump: /' >&2
          plan_paths "${plan}" "${group}" | sed 's/^/      copy: /' >&2
          while read -r path; do
            # A file is copied (on SER and Oracle this is known once a backup has made the mirror)
            if [[ -f "${root}/${path}" ]]; then echo "      copy: ${path}"; else echo "      keep empty: ${path}"; fi
          done < <(plan_empty_paths "${plan}" "${group}") >&2
        fi
        ;;
    esac
  done
done
echo "Repository: ${RESTIC_REPOSITORY}" >&2
TARGETS=0  # Container groups in this run, across the hosts
for host in "${HOSTS[@]}"; do
  read -ra list <<<"${HOST_GROUPS[${host}]}"
  TARGETS=$((TARGETS + ${#list[@]}))
done

# Changes to the compose or env files that aren't deployed yet, for what is about to be backed up
UNDEPLOYED=()
for host in "${HOSTS[@]}"; do
  services=()
  for group in ${HOST_GROUPS[${host}]}; do
    [[ "${group}" != "${CONFIG_GROUP}" && "${group}" != "${EXTRAS_GROUP}" ]] || continue
    mapfile -t -O "${#services[@]}" services < <(plan_services "${RUN_DIR}/${host}.json" "${group}")
  done
  [[ ${#services[@]} -gt 0 ]] || continue
  changes="$(undeployed_changes "${host}" "${services[@]}")" || die "Couldn't compare $(host_name "${host}")'s containers with its compose files"
  while read -r line; do
    [[ -z "${line}" ]] || UNDEPLOYED+=("$(host_name "${host}")/${line}")
  done <<<"${changes}"
done

# What the scripts know by name that a compose file no longer has (see check_drift): flagged, never a reason to stop.
# Only in a run of whole hosts (a full run, or --host): a run with --container-group or --container backs up only what it names, so
# another container group's leftovers are noise there.
REVIEW=()
show_review() {
  local line
  for line in "${REVIEW[@]}"; do
    if [[ "${line}" == "  "* ]]; then echo "${line}" >&2; else warn "${line}"; fi
  done
}
if [[ "${WHOLE_HOSTS}" == true ]]; then
  step "Checking the scripts and snapshots against the compose files"
  for host in "${HOSTS[@]}"; do
    mapfile -t -O "${#REVIEW[@]}" REVIEW < <(check_drift "${host}" "${RUN_DIR}/${host}.json")
  done
  # Across every host only: with some hosts, another host's container group would look missing
  if [[ ${#SELECTED_HOSTS[@]} -eq 0 ]]; then
    mapfile -t -O "${#REVIEW[@]}" REVIEW < <(check_exports "${RUN_DIR}"/*.json)
  fi
  if [[ ${#REVIEW[@]} -eq 0 ]]; then log "Nothing to review"; else show_review; fi
fi

if kuma_enabled; then
  emby_window=""
  if [[ -n "${BACKUP_KUMA_MAINTENANCE_EMBY:-}" && " ${HOST_GROUPS[main]:-} " == *" ${EMBY_GROUP}"[\ /]* ]]; then
    emby_window=", then '${BACKUP_KUMA_MAINTENANCE_EMBY}' for Emby"
  fi
  echo "Uptime Kuma: '${BACKUP_KUMA_MAINTENANCE}' on for the run${emby_window}" >&2
elif [[ "${MAINTENANCE}" == false ]]; then
  echo "Uptime Kuma: no maintenance window (--no-maintenance)" >&2
else
  echo "Uptime Kuma: no maintenance window (BACKUP_KUMA_CLI is empty in env/backup.env)" >&2
fi

if [[ ${#UNDEPLOYED[@]} -gt 0 ]]; then
  step "Changes not deployed yet"
  printf '  %s\n' "${UNDEPLOYED[@]}" >&2
  warn "These containers don't match the compose files. The backup is of what is running now, and starts the same containers" \
    "again afterwards: it doesn't deploy the changes. Rolling back later also means undoing them in the compose files."
fi

if [[ "${DRY_RUN}" == true ]]; then
  success "Dry run: nothing was changed"
  exit 0
fi

# One question only: with changes not deployed yet, the one that -y doesn't skip
if [[ ${#UNDEPLOYED[@]} -gt 0 ]]; then
  confirm_always "Back up the above anyway, with changes not deployed yet? Each is stopped only while it is copied."
else
  confirm "Back up the above? Each is stopped only while it is copied."
fi
START="$(date +%s)"
start_progress

if kuma_enabled; then
  kuma_maintenance "${BACKUP_KUMA_MAINTENANCE}" resume
  ACTIVE_WINDOWS=("${BACKUP_KUMA_MAINTENANCE}")
fi

FAILED=()
declare -A HOST_SECONDS=()
for host in "${HOSTS[@]}"; do
  host_start="$(date +%s)"
  for group in ${HOST_GROUPS[${host}]}; do
    if [[ "${host}" == main && "${group%%/*}" == "${EMBY_GROUP}" && -n "${BACKUP_KUMA_MAINTENANCE_EMBY:-}" ]] && kuma_enabled &&
      [[ "${ACTIVE_WINDOWS[0]}" != "${BACKUP_KUMA_MAINTENANCE_EMBY}" ]]; then
      # Everything else is back up: only Emby's monitors stay under maintenance
      kuma_maintenance "${BACKUP_KUMA_MAINTENANCE_EMBY}" resume
      kuma_maintenance "${BACKUP_KUMA_MAINTENANCE}" pause
      ACTIVE_WINDOWS=("${BACKUP_KUMA_MAINTENANCE_EMBY}")
    fi
    rm -f "${RUN_DIR}/running"
    progress task "$(host_name "${host}")" "${group}"
    case "${group}" in
      "${CONFIG_GROUP}") run_isolated backup_config "${host}" ;;
      "${EXTRAS_GROUP}") run_isolated backup_extras ;;
      *) run_isolated backup_group "${host}" "${group}" "${RUN_DIR}/${host}.json" ;;
    esac
    progress finished "${LAST_RC}"
    if [[ "${LAST_RC}" -eq 130 ]]; then die "Cancelled during $(host_name "${host}")/${group}"; fi
    if [[ "${LAST_RC}" -ne 0 ]]; then
      FAILED+=("${host}/${group}")
      critical=false
      if is_critical "${host}" "${group}"; then critical=true; fi
      suffix=""
      if [[ "${TARGETS}" -gt 1 && "${critical}" == false ]]; then suffix="; carrying on with the rest"; fi
      error "$(host_name "${host}")/${group} failed (exit code ${LAST_RC})${suffix}"
      if [[ "${critical}" == true ]]; then critical_pause "${host}" "${group}" "${LAST_RC}"; fi
    fi
  done
  HOST_SECONDS["${host}"]=$(($(date +%s) - host_start))
  progress host_done "$(host_name "${host}")"
  success "$(host_name "${host}") done in $(duration "${HOST_SECONDS[${host}]}")"
done

for title in "${ACTIVE_WINDOWS[@]}"; do kuma_maintenance "${title}" pause; done
ACTIVE_WINDOWS=()

RETENTION_SECONDS=""
if [[ "${FULL_RUN}" == true && "${FORGET}" == true && ${#FAILED[@]} -eq 0 ]]; then
  retention_start="$(date +%s)"
  progress task "" "Retention and check"
  step "Retention: ${BACKUP_RETENTION[*]}"
  # Only the groups this run backed up (each host's compose groups, config, extras): a group no longer in a compose file
  # (a removed, renamed or moved service) is never passed to forget, so all its snapshots are kept, whatever
  # BACKUP_RETENTION says. One forget per group, by host only: the version tags change with every upgrade, so grouping by
  # tags too would apply the policy to each version separately, and never delete an old version's last snapshots.
  # The snapshots of single containers (--container) are series of their own, with the same rules: the policy applies to
  # each separately, and only while the compose files have the container.
  for host in "${HOSTS[@]}"; do
    containers="$(snapshot_groups "${host}" | grep / || true)"
    for group in ${HOST_GROUPS[${host}]} ${containers}; do
      if [[ "${group}" == */* ]] && ! plan_has "${RUN_DIR}/${host}.json" "${group}"; then continue; fi
      log "$(host_name "${host}")/${group}"
      restic forget --host "${host}" --tag "${RESTIC_TAG},group=${group}" --group-by host "${BACKUP_RETENTION[@]}"
    done
  done
  progress step "Deleting unused data"
  restic prune
  progress step "Checking the repository"
  restic check
  progress finished 0
  RETENTION_SECONDS=$(($(date +%s) - retention_start))
fi

progress end 0
step "Done"
summary=()
for host in "${HOSTS[@]}"; do
  failed_here=()
  for entry in "${FAILED[@]}"; do [[ "${entry}" != "${host}/"* ]] || failed_here+=("${entry#*/}"); done
  summary+=("$(host_label "${host}")" "$(duration_column "${HOST_SECONDS[${host}]:-0}")${failed_here[*]:+  (failed: ${failed_here[*]})}")
done
if [[ -n "${RETENTION_SECONDS}" ]]; then summary+=("Retention and check" "$(duration_column "${RETENTION_SECONDS}")"); fi
summary+=("Total" "$(duration_column $(($(date +%s) - START)))")
width=0
for ((i = 0; i < ${#summary[@]}; i += 2)); do ((${#summary[i]} <= width)) || width=${#summary[i]}; done
for ((i = 0; i < ${#summary[@]}; i += 2)); do printf '  %-*s  %s\n' "${width}" "${summary[i]}" "${summary[i + 1]}" >&2; done
if [[ ${#REVIEW[@]} -gt 0 ]]; then
  step "To review (from the start of the run)"
  show_review
fi
if [[ -s "${RUN_DIR}/exports_failed" ]]; then
  step "Exports that failed (backed up without them: see the log)"
  sed 's/^/  /' "${RUN_DIR}/exports_failed" >&2
fi
if [[ ${#FAILED[@]} -gt 0 ]]; then
  if [[ ${#FAILED[@]} -eq "${TARGETS}" ]]; then die "Failed: ${FAILED[*]} (see the errors above)"; fi
  die "Failed: ${FAILED[*]} (the rest were backed up)"
fi
if [[ -s "${RUN_DIR}/exports_failed" && "$(wc -l <"${RUN_DIR}/exports_failed")" -eq "${TARGETS}" ]]; then
  die "Every export in this run failed. The snapshots were still saved, with the dumps and files, and can be restored"
fi
success "Everything above was backed up"
cleanup_after_backup "${HOSTS[@]}"
