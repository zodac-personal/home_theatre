#!/usr/bin/env bash
# Restores one container group (one compose/<container-group>.yml), or some of its services, from a snapshot taken by
# backup.sh (of the whole container group, or of the one container): storage, databases, env files, secrets and certificates. Nothing outside it is touched. Run on Main:
#
#   scripts/backup/restore.sh --list [--host <host>] [--container-group <name>]
#   scripts/backup/restore.sh [options] <host> <container-group> [<service>...]
#
# It runs itself with sudo, and keeps a log of each restore in backup_logs/.
#
# e.g. 'restore.sh main tandoor' (Tandoor's files and database), 'restore.sh main servarr sonarr' (only Sonarr's
# storage), 'restore.sh main emby dispatcharr' (Dispatcharr with its helpers and database, while Emby keeps running), 'restore.sh ser config' (all of SER's env files, secrets and certificates). Nothing is deleted: files it
# replaces are moved to backup_pre-restore_<time>/ in the host's checkout, and each database it replaces is dumped
# first, to BACKUP_STAGING_DIR on Main.
#
# If a database has had a major upgrade since the snapshot, it pauses before stopping anything and asks what to do
# (check_db_versions). It never changes a database's version itself: rolling one back is only ever done by hand.
set -Eeuo pipefail

# shellcheck source=lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"
SCRIPT_ARGS=("$@")  # For require_root, which may run the script again with sudo

usage() {
  cat >&2 <<EOF
Usage: $(basename "$0") --list [--host <host>] [--container-group <name>]
       $(basename "$0") [options] <host> <container-group> [<service>...]

  <host>              ${ALL_HOSTS[*]}, or its BACKUP_<HOST>_NAME
  <container-group>   A compose/<name>.yml name, '${CONFIG_GROUP}' (all env files, secrets and certificates) or
                      '${EXTRAS_GROUP}' (BACKUP_EXTRA_PATHS: restored to a directory on Main, not in place)
  <service>...        Only these services of the container group (default: all of them). An app brings its helpers along:
                      'emby dispatcharr' is dispatcharr, dispatcharr-celery, dispatcharr-db and dispatcharr-cache. Name a
                      helper to restore only that. Only the apps named are stopped, with their helpers

  --snapshot <id>     Restore this snapshot (default: the latest that has what you name; see --list)
  --no-files          Don't restore storage
  --no-db             Don't restore databases
  --no-env            Don't restore env files, secrets or certificates
  --with-shared-env   Also restore the env files other container groups use too (env/base.env, env/shared/*)
  --no-start          Leave the services stopped afterwards
  -y, --yes           Don't ask before starting (still asks if a database was upgraded since the snapshot)
  -h, --help          Show this help
EOF
  exit "${1:-1}"
}

ASSUME_YES=false  # -y; read by confirm() in lib.sh
LIST=false
SNAPSHOT=""
FILES=true
DB=true
ENV=true
SHARED_ENV=false
START_AFTER=true
LIST_HOST=""
LIST_GROUP=""
ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --list) LIST=true ;;
    --host) [[ $# -ge 2 ]] || usage; LIST_HOST="$2"; shift ;;
    --container-group) [[ $# -ge 2 ]] || usage; LIST_GROUP="$2"; shift ;;
    --snapshot) [[ $# -ge 2 ]] || usage; SNAPSHOT="$2"; shift ;;
    --no-files) FILES=false ;;
    --no-db) DB=false ;;
    --no-env) ENV=false ;;
    --with-shared-env) SHARED_ENV=true ;;
    --no-start) START_AFTER=false ;;
    -y | --yes)
      # shellcheck disable=SC2034  # Read by confirm() in lib.sh, which shellcheck sees only with -x
      ASSUME_YES=true
      ;;
    -h | --help) usage 0 ;;
    -*) error "Unknown option '$1'"; usage ;;
    *) ARGS+=("$1") ;;
  esac
  shift
done

require_root "${SCRIPT_ARGS[@]}"
load_config
preflight_main

if [[ "${LIST}" == true ]]; then
  filter=(--tag "${RESTIC_TAG}")
  if [[ -n "${LIST_HOST}" ]]; then
    LIST_HOST="$(resolve_host "${LIST_HOST}")" || exit 1
    filter+=(--host "${LIST_HOST}")
  fi
  # A container group's list has its single containers' snapshots ('<group>/<container>') too
  restic snapshots --json "${filter[@]}" |
    jq --arg g "${LIST_GROUP}" 'map(select($g == "" or any((.tags // [])[]; . == "group=" + $g or startswith("group=" + $g + "/"))))' |
    print_snapshots
  exit 0
fi

[[ ${#ARGS[@]} -ge 2 ]] || usage
start_log restore
trap end_log EXIT
HOST="$(resolve_host "${ARGS[0]}")" || exit 1
NAME="$(host_name "${HOST}")"
GROUP="${ARGS[1]}"
SERVICES=("${ARGS[@]:2}")
if [[ "${GROUP}" == */* ]]; then  # '<group>/<container>', as --list shows it
  SERVICES=("${GROUP#*/}" "${SERVICES[@]}")
  GROUP="${GROUP%%/*}"
fi
if is_remote "${HOST}"; then preflight_remote "${HOST}"; fi

if [[ -z "${SNAPSHOT}" ]]; then
  # Of the whole container group or, for one app, of only that app if it's newer
  SNAPSHOT="$(latest_snapshot "${HOST}" "${GROUP}" "${SERVICES[@]}")"
  [[ -n "${SNAPSHOT}" ]] || die "No snapshot of ${NAME}/${GROUP} (see --list)"
fi
SNAPSHOT_JSON="$(restic snapshots --json "${SNAPSHOT}")"
# What the snapshot is of: GROUP, or '<GROUP>/<container>'. Its manifest and dumps are under that name
TARGET="$(jq -r --arg h "${HOST}" '.[0] | select(.hostname == $h) | [(.tags // [])[] | select(startswith("group=")) | .[6:]][0] // empty' <<<"${SNAPSHOT_JSON}")"
[[ -n "${TARGET}" && "${TARGET%%/*}" == "${GROUP}" ]] || die "Snapshot ${SNAPSHOT} isn't one of ${NAME}/${GROUP}"
[[ "${TARGET}" == "${GROUP}" || ${#SERVICES[@]} -gt 0 ]] ||
  die "Snapshot ${SNAPSHOT} has only ${TARGET#*/}, not all of ${GROUP}. To restore that: $(basename "$0") --snapshot ${SNAPSHOT} ${HOST} ${GROUP} ${TARGET#*/}"
SNAPSHOT_TIME="$(jq -r '.[0].time | sub("\\..*"; "")' <<<"${SNAPSHOT_JSON}")"

STAMP="$(date +%Y%m%d_%H%M%S)"
TMP="${BACKUP_STAGING_DIR}/restore_${STAMP}"
SAFETY_HOST_DIR="$(host_repo "${HOST}")/${SAFETY_DIR_PREFIX}_${STAMP}"  # On the host: replaced files
SAFETY_DB_DIR="${BACKUP_STAGING_DIR}/${SAFETY_DIR_PREFIX}_${STAMP}"     # On Main: dumps of replaced databases
mkdir -p "${TMP}"
chmod 700 "${TMP}"

# --- extras: never restored in place ----------------------------------------------------------------------------

if [[ "${GROUP}" == "${EXTRAS_GROUP}" ]]; then
  restic restore "${SNAPSHOT}" --target "${TMP}"
  success "Restored to ${TMP} (paths as under '/'): copy back what you need, then delete it"
  exit 0
fi

# --- Databases upgraded since the snapshot ------------------------------------------------------------------------

# 'manual_rollback_help': what to do by hand before the restore can carry on
manual_rollback_help() {
  cat >&2 <<EOF

On ${NAME}, for each database listed:
  1. Set its storage aside and give it an empty directory: doc/database-upgrades.md, steps 1, 2 and 4. Don't delete
     the old storage: it's the database as it is now, and only the newer version can read it.
  2. In compose/${GROUP}.yml, set its image to one with the versions that the backup is from.
Don't start anything: the restore does that. More in doc/backups.md, "After a database upgrade".
EOF
}

# 'ai_help <conflict>...': a request to paste into an AI assistant. No host names or secrets.
ai_help() {
  cat >&2 <<EOF

Paste this into an AI assistant that can read this repo (e.g. Claude Code):

----
I'm restoring the '${GROUP}' container group on the '${HOST}' host with scripts/backup/restore.sh, from restic snapshot
${SNAPSHOT:0:8} (${SNAPSHOT_TIME}), and it has paused: a database was upgraded after the backup was made.
$(printf -- '- %s\n' "$@")
The restore hasn't stopped or changed anything yet. Read "After a database upgrade" in doc/backups.md, and
doc/database-upgrades.md. Then explain my options, with what each would lose, and give me the exact commands for the
one I choose. Keep the current database's storage until I confirm that the restore worked, and don't change the
backup scripts.
----
EOF
}

# Compares each database's dump with the image that its compose file has now. Until they match, the restore stays paused
# here; the only ways on are to skip it, or to roll the version back by hand, after which it checks again.
check_db_versions() {
  local db config image conflict choice
  local -a conflicts
  while true; do
    conflicts=()
    log "Checking the database versions"
    config="$(host_compose "${HOST}" config --format json)" || die "'docker compose config' failed on ${NAME}"
    for db in "${DBS[@]}"; do
      [[ -s "${TMP}/${WORK}/${db}.dump" ]] || die "The snapshot has no dump of ${db}"
      image="$(jq -r --arg s "${db}" '.services[$s].image // empty' <<<"${config}")"
      [[ -n "${image}" ]] || die "$(host_compose_file "${HOST}") no longer has ${db}"
      conflict="$(db_version_conflict "${HOST}" "${db}" "${image}" "${TMP}/${WORK}/${db}.dump")" ||
        die "Couldn't check the version of ${db} (${image})"
      if [[ -n "${conflict}" ]]; then conflicts+=("${conflict}"); fi
    done
    if [[ ${#conflicts[@]} -eq 0 ]]; then return 0; fi

    step "Paused: a database was upgraded since this snapshot"
    printf '  %s\n' "${conflicts[@]}" >&2
    echo "This restore hasn't stopped or changed anything." >&2
    if [[ ! -t 0 ]]; then
      rm -rf "${TMP:?}"
      die "Stopped: this needs an answer at a terminal, and -y doesn't skip it"
    fi
    while true; do
      cat >&2 <<EOF

  s) Skip this restore
  m) Roll the database's version back by hand, then carry on
  a) Ask an AI assistant for help
EOF
      choice=s  # What the end of the input (Ctrl-D) means
      read -r -p "What next? [s/m/a] " choice || choice=s
      progress answer "${choice}"
      case "${choice,,}" in
        s)
          rm -rf "${TMP:?}"  # The snapshot's dumps
          warn "Skipped: nothing was restored. To restore only its files, add --no-db"
          exit 1
          ;;
        m)
          manual_rollback_help
          read -r -p "Press Enter once that's done, to check again " || true
          break
          ;;
        a) ai_help "${conflicts[@]}" ;;
        *) echo "Type s, m or a" >&2 ;;
      esac
    done
  done
}

# --- What to restore ----------------------------------------------------------------------------------------------

DIRS_ONLY=()  # Kept empty: only the directory, with its owner and mode (databases, caches, logs); a file is restored
PATHS=()      # Restored with their contents
DBS=()
STOP=()

if [[ "${GROUP}" == "${CONFIG_GROUP}" ]]; then
  [[ ${#SERVICES[@]} -eq 0 ]] || die "The ${CONFIG_GROUP} container group has no services"
  restic restore "${SNAPSHOT}" --target "${TMP}"
  PATHS=(env 'docker/*/certs')
  START_AFTER=false
  NAMED_ONLY=""
else
  WORK="${WORK_DIR_NAME}/${TARGET}"
  restic restore -q "${SNAPSHOT}" --target "${TMP}" --include "/${WORK}"
  MANIFEST="${TMP}/${WORK}/manifest.json"
  [[ -f "${MANIFEST}" ]] || die "Snapshot ${SNAPSHOT} has no manifest"

  mapfile -t ALL_SERVICES < <(plan_services "${MANIFEST}" "${TARGET}")
  NAMED_ONLY=""
  AFFECTED=("${ALL_SERVICES[@]}")  # Stopped for the restore, if running
  if [[ ${#SERVICES[@]} -eq 0 ]]; then
    SERVICES=("${ALL_SERVICES[@]}")
  else
    for service in "${SERVICES[@]}"; do
      [[ " ${ALL_SERVICES[*]} " == *" ${service} "* ]] ||
        die "Snapshot ${SNAPSHOT} of ${TARGET} has no service '${service}' (it has: ${ALL_SERVICES[*]})"
    done
    # An app is restored with its helpers, a helper on its own. Either way the whole app is stopped, and nothing else
    NAMED_ONLY=true
    named=("${SERVICES[@]}")
    SERVICES=()
    AFFECTED=()
    for service in "${ALL_SERVICES[@]}"; do
      app="$(app_of "${service}" "${ALL_SERVICES[@]}")"
      if [[ " ${named[*]} " == *" ${service} "* || " ${named[*]} " == *" ${app} "* ]]; then SERVICES+=("${service}"); fi
      for name in "${named[@]}"; do
        if [[ "$(app_of "${name}" "${ALL_SERVICES[@]}")" == "${app}" ]]; then AFFECTED+=("${service}"); break; fi
      done
    done
  fi

  for service in "${SERVICES[@]}"; do
    is_db="$(jq -r --arg g "${TARGET}" --arg s "${service}" '.groups[$g].services[$s].db' "${MANIFEST}")"
    if [[ "${is_db}" == true ]]; then
      mapfile -t -O "${#DIRS_ONLY[@]}" DIRS_ONLY < <(plan_empty_paths "${MANIFEST}" "${TARGET}" "${service}")
      if [[ "${DB}" == true ]]; then DBS+=("${service}"); fi
    elif [[ "${FILES}" == true ]]; then
      mapfile -t -O "${#PATHS[@]}" PATHS < <(plan_data_paths "${MANIFEST}" "${TARGET}" "${service}")
      mapfile -t -O "${#DIRS_ONLY[@]}" DIRS_ONLY < <(plan_empty_paths "${MANIFEST}" "${TARGET}" "${service}")
    fi
    if [[ "${ENV}" == true ]]; then
      mapfile -t -O "${#PATHS[@]}" PATHS < <(jq -r --arg g "${TARGET}" --arg s "${service}" '.groups[$g].services[$s].config[]' "${MANIFEST}")
    fi
  done
  if [[ "${ENV}" == true ]]; then
    while read -r env_file; do
      if [[ "${SHARED_ENV}" == true || ( "${env_file}" != env/base.env && "${env_file}" != env/shared/* ) ]]; then
        PATHS+=("${env_file}")
      fi
    done < <(jq -r --arg g "${TARGET}" '.groups[$g].env_files[]' "${MANIFEST}")
  fi
  # Whatever of the apps being restored is running now is stopped, as an app and its helpers depend on each other
  mapfile -t STOP < <(running_services "${HOST}" | grep -Fx -f <(printf '%s\n' "${AFFECTED[@]}") || true)

  # After STOP, so that whatever is stopped by hand to roll a version back is still started at the end
  if [[ ${#DBS[@]} -gt 0 ]]; then check_db_versions; fi

  INCLUDES=()
  for path in "${PATHS[@]}" "${DIRS_ONLY[@]}"; do INCLUDES+=(--include "/${path}"); done
  if [[ ${#INCLUDES[@]} -gt 0 ]]; then
    log "Fetching the snapshot's files"
    restic restore "${SNAPSHOT}" --target "${TMP}" "${INCLUDES[@]}"
  fi
fi

# Only what the snapshot has: a service added since then has nothing to restore
EXISTING=()
for path in "${PATHS[@]}"; do
  if compgen -G "${TMP}/${path}" >/dev/null; then EXISTING+=("${path}"); else warn "Not in the snapshot, skipped: ${path}"; fi
done
PATHS=("${EXISTING[@]}")

progress task "${NAME}" "${GROUP}"
step "Restore ${NAME}/${GROUP}${NAMED_ONLY:+ (${SERVICES[*]})} from snapshot ${SNAPSHOT} (${SNAPSHOT_TIME})"
[[ ${#STOP[@]} -eq 0 ]] || echo "  Stop:          ${STOP[*]}" >&2
[[ ${#PATHS[@]} -eq 0 ]] || printf '  Replace:       %s\n' "${PATHS[@]}" >&2
for path in "${DIRS_ONLY[@]}"; do
  if [[ -f "${TMP}/${path}" ]]; then echo "  Replace:       ${path}"; else echo "  Create if missing: ${path}"; fi
done >&2
[[ ${#DBS[@]} -eq 0 ]] || echo "  Databases:     ${DBS[*]}" >&2
echo "  Replaced files go to ${SAFETY_HOST_DIR} on ${NAME}" >&2
[[ ${#DBS[@]} -eq 0 ]] || echo "  Replaced databases are dumped to ${SAFETY_DB_DIR} on $(host_name main)" >&2
[[ ${#PATHS[@]} -gt 0 || ${#DIRS_ONLY[@]} -gt 0 || ${#DBS[@]} -gt 0 ]] || die "Nothing to restore"
confirm "Go ahead?"
START="$(date +%s)"

on_failure() {
  error "Restore failed. Left stopped: ${STOP[*]:-nothing}. Already replaced files are in ${SAFETY_HOST_DIR} on ${NAME};" \
    "the snapshot's files are in ${TMP}"
}
trap on_failure ERR
trap 'exit 130' INT TERM

if [[ ${#STOP[@]} -gt 0 ]]; then
  log "Stopping ${STOP[*]}"
  host_compose "${HOST}" stop "${STOP[@]}"
fi

if [[ ${#PATHS[@]} -gt 0 || ${#DIRS_ONLY[@]} -gt 0 ]]; then
  log "Copying files"
  FILTER="${TMP}.filter"
  write_rsync_filter "${FILTER}" "${GROUP}" <(printf '%s\n' "${DIRS_ONLY[@]}") "${PATHS[@]}"
  RSYNC_ARGS=(--delete --backup --backup-dir="${SAFETY_HOST_DIR}" --filter="merge ${FILTER}" --itemize-changes)
  # rsync -a gives the destination folder itself (the checkout) the owner and mode of the source folder (TMP, root's
  # 0700), which locked the owner out of Main's checkout on 2026-12-26. So TMP takes the checkout's first; it stays
  # private, inside the root-only staging directory.
  CHECKOUT_ATTRS="$(host_run "${HOST}" stat -c '%u:%g %a' .)"
  chown "${CHECKOUT_ATTRS% *}" "${TMP}"
  chmod "${CHECKOUT_ATTRS#* }" "${TMP}"
  if is_remote "${HOST}"; then
    host_rsync "${RSYNC_ARGS[@]}" "${TMP}/" "$(host_ssh "${HOST}"):$(host_repo "${HOST}")/" >"${TMP}.rsync.log"
  else
    rsync -aHS --numeric-ids "${RSYNC_ARGS[@]}" "${TMP}/" "${REPO_ROOT}/" >"${TMP}.rsync.log"
  fi
  log "$(grep -c '^[<>c*]' "${TMP}.rsync.log" || true) files and directories changed or deleted"
  if [[ "$(host_run "${HOST}" stat -c '%u:%g %a' .)" != "${CHECKOUT_ATTRS}" ]]; then
    error "The checkout's own owner or mode changed (was ${CHECKOUT_ATTRS}): on ${NAME}, run" \
      "sudo chown ${CHECKOUT_ATTRS% *} '$(host_repo "${HOST}")' && sudo chmod ${CHECKOUT_ATTRS#* } '$(host_repo "${HOST}")'"
  fi
  rm -f "${FILTER}" "${TMP}.rsync.log"
fi

for db in "${DBS[@]}"; do
  dump="${TMP}/${WORK}/${db}.dump"
  log "Starting ${db}"
  host_compose "${HOST}" up -d --no-deps --wait "${db}"
  mkdir -p "${SAFETY_DB_DIR}/${HOST}"
  log "Dumping the current ${db} to ${SAFETY_DB_DIR}/${HOST}/${db}.dump"
  host_compose "${HOST}" exec -T "${db}" sh -c "${PG_DUMP_SCRIPT}" >"${SAFETY_DB_DIR}/${HOST}/${db}.dump" ||
    { warn "Couldn't dump the current ${db}"; confirm "Replace it anyway?"; }
  log "Restoring ${db}"
  host_compose "${HOST}" exec -T "${db}" sh -c "${PG_RESTORE_SCRIPT}" <"${dump}"
done

if [[ "${START_AFTER}" == true ]]; then
  # What was running before the restore, or (on a host where nothing was) what was running at backup time
  START_SERVICES=("${STOP[@]}")
  if [[ ${#START_SERVICES[@]} -eq 0 ]]; then
    mapfile -t START_SERVICES < <(jq -r '.running[]' "${MANIFEST}" | grep -Fx -f <(printf '%s\n' "${AFFECTED[@]}") || true)
  fi
  if [[ ${#START_SERVICES[@]} -gt 0 ]]; then
    log "Starting ${START_SERVICES[*]}"
    host_compose "${HOST}" up -d --wait --wait-timeout 600 "${START_SERVICES[@]}"
  fi
elif [[ ${#STOP[@]} -gt 0 ]]; then
  warn "Left stopped: ${STOP[*]}"
fi

trap - ERR
rm -rf "${TMP:?}"  # The snapshot's files, secrets included
step "Restored ${NAME}/${GROUP} in $(elapsed "${START}")"
# Only the safety copies that exist: rsync makes SAFETY_HOST_DIR only when it replaced or deleted something
SAFETY_LINES=()
if host_run "${HOST}" test -d "${SAFETY_HOST_DIR}"; then
  SAFETY_LINES+=("on ${NAME}: sudo rm -rf '${SAFETY_HOST_DIR}'  (the files it replaced or deleted)")
fi
if [[ -d "${SAFETY_DB_DIR}" ]]; then
  SAFETY_LINES+=("on $(host_name main): sudo rm -rf '${SAFETY_DB_DIR}'  (the databases as they were)")
fi
if [[ ${#SAFETY_LINES[@]} -gt 0 ]]; then
  echo "Safety copies: the first successful backup after ${BACKUP_CLEANUP_DAYS} days deletes them. To delete them sooner:" >&2
  printf '  %s\n' "${SAFETY_LINES[@]}" >&2
else
  echo "Nothing was replaced, so there are no safety copies to delete" >&2
fi
