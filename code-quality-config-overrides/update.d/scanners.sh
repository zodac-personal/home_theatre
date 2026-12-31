# shellcheck shell=bash
#
# The scanners that workflows download: Grype, Syft and Gitleaks, each with its checksum from the release's own list.
set -euo pipefail
shopt -s inherit_errexit

add_update scanners "The scanners of the workflows" .github/workflows/cve-scan.yml .github/workflows/secret-scan.yml

# Moves one: its repository, the end of its file's name, then the workflows
move_scanner() {
    local repository="${1}" platform="${2}" name="${1#*/}" old new checksums sha256
    shift 2
    old="$(grep -hoP "^  ${name^^}_VERSION: '\K[^']+" "${@}")"
    new="$(latest_release "${repository}")"
    new="${new#v}"
    checksums="$(curl_get "https://github.com/${repository}/releases/download/v${new}/${name}_${new}_checksums.txt")"
    sha256="$(sed -nE "s/^([0-9a-f]{64}) +${name}_${new}_${platform}\.tar\.gz$/\1/p" <<< "${checksums}")"
    [[ "${sha256}" =~ ^[0-9a-f]{64}$ ]] || return 1
    sed -i -E "s/^(  ${name^^}_VERSION: ')[^']+/\1${new}/; s/^(  ${name^^}_SHA256: ')[^']+/\1${sha256}/" "${@}"
    report "${name}" "${old}" "${new}"
}

update_scanners() {
    move_scanner anchore/grype linux_amd64 "${@}"
    move_scanner anchore/syft linux_amd64 "${@}"
    move_scanner gitleaks/gitleaks linux_x64 "${@}"
}
