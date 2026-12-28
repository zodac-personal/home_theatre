#!/usr/bin/env bash
# The 'tandoor' container group's export: a recipe book, for reading the recipes while Tandoor is down. One PDF with a
# title page, the contents and every recipe with its photo. Tandoor can't import it: a restore uses the pg_dump.
#
# Run by backup.sh while Tandoor is still up (see "Exports" in lib.sh). By hand, as root, from anywhere:
#   sudo scripts/backup/exports/tandoor.sh main <output dir>
#
# The recipes come from Tandoor's API, on its port on Main, with BACKUP_TANDOOR_API_TOKEN from env/backup.env. The PDF is
# made by a container with no network (docker/tandoor-recipe-book/), whose image is built here if it isn't already.
#
# The file is named tandoor-recipes_v<version>_<local time>.pdf in the snapshot. A copy that needs no restic to read goes
# beside the restic repository, as tandoor-recipes.pdf, and replaces the one from the last run.

set -Eeuo pipefail
# shellcheck source=../lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib.sh"
# shellcheck source=lib/api.sh
source "${EXPORTS_DIR}/lib/api.sh"

[[ $# -eq 2 && -d "$2" ]] || die "Usage: $(basename "$0") <host> <output dir>"
umask 077
load_config
key="${BACKUP_TANDOOR_API_TOKEN:-}"
[[ -n "${key}" ]] || die "BACKUP_TANDOOR_API_TOKEN is empty in env/backup.env"
main_ip="$(base_env MAIN_HOST_IP)" || die "Tandoor's export failed"
readonly URL="http://${main_ip}:4014"  # The port published in compose/tandoor.yml
readonly IMAGE="home-theatre/tandoor-recipe-book"
work="$(mktemp -d)"
trap 'rm -rf "${work}"' EXIT

# Tandoor only answers to the names in its ALLOWED_HOSTS (compose/tandoor.yml), and Main's IP address isn't one
tandoor() { bearer "${key}" --header "Host: 127.0.0.1" "$@"; }

docker build --quiet --tag "${IMAGE}" "${REPO_ROOT}/docker/tandoor-recipe-book" >/dev/null || die "The recipe book's image couldn't be built"

# Every recipe the token's user can see, 100 to a page
count=1
for ((page = 1; (page - 1) * 100 < count; page++)); do
  reply="$(tandoor "${URL}/api/recipe/?page_size=100&page=${page}")" ||
    die "Tandoor didn't list its recipes (is it running, and is the API token still valid?)"
  count="$(jq -er '.count' <<<"${reply}")" || die "Tandoor's list of recipes isn't the JSON expected"
  jq -r '.results[].id | numbers' <<<"${reply}" >>"${work}/ids"
done
sort -nu -o "${work}/ids" "${work}/ids"
[[ "${count}" -gt 0 ]] || die "Tandoor has no recipes that the API token's user can see"
[[ "$(wc -l <"${work}/ids")" -eq "${count}" ]] || die "Tandoor listed $(wc -l <"${work}/ids") recipes, but says it has ${count}"

# 'fetch <list>': downloads each '<file> <path>' of the list into the book's directory, over a few connections
mkdir "${work}/book"
fetch() {
  local file path
  while read -r file path; do
    printf 'url = %s\noutput = %s\n' "$(jq -Rn --arg v "${URL}${path}" '$v')" "$(jq -Rn --arg v "${work}/book/${file}" '$v')"
  done <"$1" >"${work}/curl"
  tandoor --parallel --parallel-max 4 --globoff --config "${work}/curl"
}
sed 's:.*:recipe-&.json /api/recipe/&/:' "${work}/ids" >"${work}/recipes"
fetch "${work}/recipes" || die "Tandoor's recipes couldn't all be downloaded"
while read -r file _; do
  jq -e '.steps | type == "array"' "${work}/book/${file}" >/dev/null 2>&1 || die "Tandoor's ${file} isn't the JSON expected"
done <"${work}/recipes"

# Their photos, and the pictures attached to steps. A missing one is only left out of the book, and counted below
find "${work}/book" -name 'recipe-*.json' -exec jq -r '
  (select(.image) | "image-\(.id) \(.image)"),
  (.steps[] | ., (.step_recipe_data // null | .steps[]?) | .file // empty | select(.preview != "") | "file-\(.id) \(.preview)")
  | sub(" https?://[^/]+"; " ") | select(test("^[a-z]+-[0-9]+ /media/[^ ]+$"))' {} + | sort -u >"${work}/images"
if [[ -s "${work}/images" ]]; then fetch "${work}/images" 2>/dev/null || true; fi
missing=0
while read -r file _; do [[ -s "${work}/book/${file}" ]] || missing=$((missing + 1)); done <"${work}/images"
[[ "${missing}" -eq 0 ]] || warn "${missing} of the recipes' $(wc -l <"${work}/images") pictures couldn't be downloaded: the book is made without them"

version="$(curl --fail --silent --show-error --max-time 30 --header "Host: 127.0.0.1" "${URL}/api/server-settings/current/" |
  jq -r '.version // empty' 2>/dev/null)" || version=""
check_version Tandoor "${version}"
file="$2/tandoor-recipes_v${version}_$(date +%Y-%m-%dT%H:%M).pdf"
tar -C "${work}/book" -c . | docker run --rm --interactive --network none --read-only --tmpfs /tmp:size=1g,mode=1777 \
  --cap-drop ALL --security-opt no-new-privileges=true --memory 2g --pids-limit 128 --env XDG_CACHE_HOME=/tmp "${IMAGE}" >"${file}" ||
  { rm -f "${file}"; die "The recipe book couldn't be made"; }
if [[ "$(head -c 5 "${file}")" != "%PDF-" || "$(tail -c 6 "${file}" | tr -d '\r\n')" != "%%EOF" ]]; then
  rm -f "${file}"
  die "The recipe book isn't a complete PDF"
fi
chmod 644 "${file}"  # To be read by anyone, unlike the other exports: it holds no secrets, and root made it
log "  $(du -h "${file}" | cut -f1), ${count} recipes (${file##*/})"

# The copy beside the repository, if that is a directory on the same disk or share: when the repository is the root of a
# mount, beside it is Main's own disk
beside="$(dirname -- "${RESTIC_REPOSITORY}")"
if [[ "${RESTIC_REPOSITORY}" != /* || "$(stat -c %d -- "${RESTIC_REPOSITORY}")" != "$(stat -c %d -- "${beside}")" ]]; then
  warn "The recipe book is only in the snapshot: there is no directory beside the restic repository on the same share"
else
  copy="${beside}/tandoor-recipes.pdf"
  if ! install -m 644 -- "${file}" "${copy}.new" || ! mv -f -- "${copy}.new" "${copy}"; then
    rm -f -- "${copy}.new"
    die "The recipe book couldn't be copied to ${copy}"
  fi
  log "  Copied to ${copy}"
fi
