#!/usr/bin/env bash
# Collects every container's complete logs from Main, SER and Oracle, for the log-review skill (../SKILL.md).
#
# Usage, on Main, as your normal user (not with sudo; it asks for your sudo password once):
#   .claude/skills/log-review/scripts/collect_logs.sh [days]      (default: 7)
#
# Read-only on every host: changes no container and no app file. For Main, SER and Oracle it saves to drafts/logs/<host>/
# (gitignored):
#   containers.jsonl       each container's state, restarts, OOM kills, health checks and image
#   docker/<name>.log.gz   its COMPLETE 'docker logs' for the period, not only warnings
#   files/...              the log files apps write under storage/, changed within the period
#   notes.txt              anything cut short or unreadable
# Common secret shapes (API keys, tokens, passwords, webhook URLs) are masked on each host first. That is best effort.
# The logs still hold IPs, usernames and the domain: delete drafts/logs/ after the review.
# SSH aliases and paths come from env/backup.env, as for scripts/backup/backup.sh.

set -euo pipefail
umask 077

cd "$(dirname "${BASH_SOURCE[0]}")/../../../.."  # The repo root
DAYS="${1:-7}"
[[ "${DAYS}" =~ ^[1-9][0-9]*$ ]] || { echo "Usage: $0 [days]" >&2; exit 1; }
[[ "${EUID}" -ne 0 ]] || { echo "Run it as your normal user, without sudo" >&2; exit 1; }
[[ -f env/backup.env ]] || { echo "env/backup.env not found" >&2; exit 1; }
# shellcheck source=/dev/null
source env/backup.env

OUT="drafts/logs"

# Runs on each host as 'bash -s <repo> <days>', and writes a tar to stdout.
payload() {
  cat <<'PAYLOAD'
set -uo pipefail
umask 077
repo="$1"; days="$2"
max_bytes=$((60 * 1024 * 1024))
work="$(mktemp -d)" || exit 1
trap 'rm -rf "${work}"' EXIT
mkdir -p "${work}/docker" "${work}/files"
: > "${work}/notes.txt"

mask() {
  LC_ALL=C sed -E \
    -e 's#(https?://[^/[:space:]]*discord(app)?\.com/api/webhooks/)[^[:space:]"]+#\1***#gI' \
    -e 's#(://[^:/@[:space:]]+:)[^@/[:space:]]+@#\1***@#g' \
    -e 's#(bearer|basic) +[A-Za-z0-9._~+/=-]{8,}#\1 ***#gI' \
    -e 's#((api[_-]?key|x-api-key|[a-z_-]*token|password|passwd|secret|client_secret)["'\'']?[[:space:]]*[=:][[:space:]]*["'\'']?)[^[:space:]"'\''&,;}]{6,}#\1***#gI'
}

# 'save <destination> <name for notes>': masks stdin, keeps the newest max_bytes, compresses.
save() {
  local raw="${work}/raw" size
  mask > "${raw}"
  size="$(stat -c %s "${raw}")"
  if (( size > max_bytes )); then
    echo "CUT: $2 was ${size} bytes, kept the newest ${max_bytes}" >> "${work}/notes.txt"
  fi
  tail -c "${max_bytes}" "${raw}" | gzip > "$1"
  rm -f "${raw}"
}

docker ps -aq > "${work}/ids" || { echo "'docker ps' failed" >&2; exit 1; }
while read -r id; do
  name="$(docker inspect -f '{{.Name}}' "${id}")" || continue
  name="${name#/}"
  # Only the fields needed: a full inspect holds every environment variable, secrets included
  docker inspect -f '{"name":{{json .Name}},"image":{{json .Config.Image}},"created":{{json .Created}},"restarts":{{json .RestartCount}},"log_driver":{{json .HostConfig.LogConfig.Type}},"state":{{json .State}}}' \
    "${id}" | mask >> "${work}/containers.jsonl"
  docker logs --timestamps --since "$((days * 24))h" "${id}" 2>&1 < /dev/null | save "${work}/docker/${name}.log.gz" "container ${name}" \
    || echo "FAILED: docker logs ${name}" >> "${work}/notes.txt"
done < "${work}/ids"
rm -f "${work}/ids"

# App log files: *.log, *.log.N, *.log-*, and *.txt in a logs directory (Emby, the *arr apps). Not Traefik's access log
# (one line per request: the access-log-review skill collects it), nor databases' own directories.
if sudo -n true 2>/dev/null; then
  if cd "${repo}"; then
    sudo -n find storage -xdev \( -path '*/access/access.log*' -o -path 'storage/*-db/*' \) -prune -o \
      -type f -mtime "-${days}" -size +0 \
      \( -iname '*.log' -o -iname '*.log.[0-9]*' -o -iname '*.log-*' -o -ipath '*/logs/*.txt' \) \
      ! -iname '*.gz' ! -iname '*.zip' -print0 2>> "${work}/notes.txt" > "${work}/list"
    while IFS= read -r -d '' file; do
      dest="${work}/files/${file#storage/}.gz"
      mkdir -p "$(dirname "${dest}")"
      sudo -n cat -- "${file}" 2>> "${work}/notes.txt" < /dev/null | save "${dest}" "file ${file}" \
        || echo "FAILED: ${file}" >> "${work}/notes.txt"
    done < "${work}/list"
    rm -f "${work}/list"
  else
    echo "FAILED: no repo directory, so no app log files" >> "${work}/notes.txt"
  fi
else
  echo "FAILED: no passwordless sudo, so no app log files" >> "${work}/notes.txt"
fi

tar -C "${work}" -cf - .
PAYLOAD
}

# 'collect <host> <command...>': the command reads the payload on stdin and writes the tar to stdout.
collect() {
  local host="$1" dir="${OUT}/$1"
  shift
  echo "== ${host}: collecting ${DAYS} days of logs..."
  rm -rf "${dir:?}.new"
  mkdir -p "${dir}.new"
  if payload | "$@" | tar -C "${dir}.new" -xf -; then
    rm -rf "${dir:?}"
    mv "${dir}.new" "${dir}"
    echo "   $(find "${dir}/docker" -type f | wc -l) containers, $(find "${dir}/files" -type f | wc -l) app log files, $(du -sh "${dir}" | cut -f1)"
    if [[ -s "${dir}/notes.txt" ]]; then sed 's/^/   /' "${dir}/notes.txt"; fi
  else
    rm -rf "${dir:?}.new"
    echo "   FAILED: nothing saved for ${host}" >&2
    failed=1
  fi
}

# 'remote <host> <ssh alias> <repo>'
remote() {
  if [[ -z "$2" || -z "$3" ]]; then
    echo "== $1: skipped, not set in env/backup.env" >&2
    failed=1
    return
  fi
  collect "$1" ssh -o BatchMode=yes -o ConnectTimeout=15 "$2" "bash -s -- $(printf '%q' "$3") ${DAYS}"
}

failed=0
sudo -v
collect main bash -s -- "${PWD}" "${DAYS}"
remote ser "${BACKUP_SER_SSH:-}" "${BACKUP_SER_REPO:-}"
remote oracle "${BACKUP_ORACLE_SSH:-}" "${BACKUP_ORACLE_REPO:-}"

echo
if (( failed )); then
  echo "Finished with problems (see above). What was collected is in ${OUT}/"
  exit 1
fi
echo "Done: ${OUT}/"
