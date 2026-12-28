#!/usr/bin/env bash
# The 'audiobookshelf' container group's export, through AudioBookShelf's API: its own backup, as Settings > Backups >
# Create Backup makes it. A zip of its SQLite database (users, progress, settings) and its items' and authors' metadata
# and covers, but no books. Upload Backup on the same page loads it, also on a new instance, then Restore applies it.
# https://www.audiobookshelf.org/guides/backups
#
# Run by backup.sh while AudioBookShelf is still up (see "Exports" in lib.sh). By hand, as root, from anywhere:
#   sudo scripts/backup/exports/audiobookshelf.sh main <output dir>
#
# It uses BACKUP_AUDIOBOOKSHELF_API_KEY from env/backup.env (one that acts for an admin), on AudioBookShelf's port on Main
# itself, not its public URL. The file keeps AudioBookShelf's own name, e.g. 2026-12-28T0115.audiobookshelf, as it only
# accepts that extension.
#
# It isn't deleted from AudioBookShelf: making a backup already makes it drop its oldest one, once it has more than its
# 'Number of backups to keep'. Deleting this one too would leave it with one fewer each time.

set -Eeuo pipefail
# shellcheck source=../lib.sh
source "$(dirname -- "${BASH_SOURCE[0]}")/../lib.sh"
# shellcheck source=lib/api.sh
source "${EXPORTS_DIR}/lib/api.sh"

[[ $# -eq 2 && -d "$2" ]] || die "Usage: $(basename "$0") <host> <output dir>"
umask 077
load_config
key="${BACKUP_AUDIOBOOKSHELF_API_KEY:-}"
[[ -n "${key}" ]] || die "BACKUP_AUDIOBOOKSHELF_API_KEY is empty in env/backup.env"
main_ip="$(base_env MAIN_HOST_IP)" || die "AudioBookShelf's export failed"
readonly URL="http://${main_ip}:4005/api/backups"  # The port published in compose/audiobookshelf.yml

# It answers once the backup is made, with the list of them all
id="$(bearer "${key}" --request POST "${URL}" | jq -r '.backups | max_by(.createdAt).id // empty')" ||
  die "AudioBookShelf's backup failed (is it running, and is the API key still valid, and for an admin?)"
[[ "${id}" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{4}$ ]] || die "Unexpected name for AudioBookShelf's backup: '${id}'"
file="$2/${id}.audiobookshelf"
bearer "${key}" --output "${file}" "${URL}/${id}/download" || { rm -f "${file}"; die "AudioBookShelf's backup couldn't be downloaded"; }
keep_zip "${file}" || die "AudioBookShelf's export failed"
