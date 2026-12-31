# shellcheck shell=bash
#
# The draw.io image that exports the architecture diagram, to the newest version of its major, with that version's digest.
set -euo pipefail
shopt -s inherit_errexit

add_update drawio "The draw.io image" .claude/skills/architecture-diagram/export_png.sh

update_drawio() {
    local script="${1}" pin image old tags new digest
    pin="$(grep -oP '^DRAWIO_IMAGE="\K[^"]+' "${script}")"
    image="${pin%%:*}"
    old="$(sed -E 's/^[^:]+:v?([^@]+)@.*$/\1/' <<< "${pin}")"
    tags="$(image_tags "${image}")"
    new="$(sed -nE "s/^v(${old%%.*}\.[0-9]+\.[0-9]+)$/\1/p" <<< "${tags}" | highest_version)"
    digest="$(image_digest "${image}" "v${new}")"
    [[ "${new}" =~ ^[0-9.]+$ && "${digest}" =~ ^sha256:[0-9a-f]{64}$ ]] || return 1
    sed -i "s|^DRAWIO_IMAGE=.*|DRAWIO_IMAGE=\"${image}:v${new}@${digest}\"|" "${script}"
    report "${image}" "${old}" "${new}"
}
