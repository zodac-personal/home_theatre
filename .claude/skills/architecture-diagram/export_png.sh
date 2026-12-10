#!/usr/bin/env bash
# Exports a draw.io diagram to PNG headlessly, with the diagram embedded (so the PNG reopens in draw.io).
#
# Usage:  .claude/skills/architecture-diagram/export_png.sh [<diagram.drawio> [<output.png>]]
#         Defaults: doc/home_theatre.drawio -> doc/home_theatre.png (the README's architecture diagram).
#         Paths are relative to the repository root and must be inside it.
#
# Runs draw.io desktop from a pinned image (pulled on first use, ~2 GB): no draw.io install needed, in the
# sandbox (nested Docker) or on the host. The pin below is bumped by .github/scripts/update_dependency_versions.sh
# (keep it on one `DRAWIO_IMAGE="image:vX.Y.Z@sha256:..."` line).
#   --shm-size: Docker's default 64M /dev/shm crashes Electron's renderer on a diagram this size
#   --ulimit core=0: a crash would otherwise leave a ~850M core file in the mounted repo
#   DRAWIO_DESKTOP_COMMAND_TIMEOUT: the image's default 10s is too tight on a cold start
set -euo pipefail

DRAWIO_IMAGE="rlespinasse/drawio-desktop-headless:v1.80.0@sha256:f651eedf650c1a54703c0a6e4f6135c133a0b90213e0560913fd0bc823e2d733"

cd "$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel)"
input="${1:-doc/home_theatre.drawio}"
output="${2:-${input%.drawio}.png}"

[[ -f "${input}" ]] || { echo "❌ No such diagram: ${input}" >&2; exit 1; }
command -v docker >/dev/null 2>&1 || { echo "❌ Docker is needed to run draw.io" >&2; exit 1; }

# Electron logs harmless D-Bus/GPU errors on every run: show its output only on failure
log=$(mktemp)
trap 'rm -f "${log}"' EXIT
rm -f "${output}"
if ! docker run --rm --shm-size=512m --ulimit core=0 --user "$(id -u):$(id -g)" \
        -e HOME=/tmp -e DRAWIO_DESKTOP_COMMAND_TIMEOUT=120s \
        -v "${PWD}:/data" -w /data "${DRAWIO_IMAGE}" \
        -x -f png --embed-diagram --border 10 -o "/data/${output}" "/data/${input}" >"${log}" 2>&1 \
        || [[ ! -s "${output}" ]]; then
    cat "${log}" >&2
    echo "❌ Export failed" >&2
    exit 1
fi

size=$(python3 -c 'import struct,sys; d=open(sys.argv[1],"rb").read(24); print("%dx%d" % struct.unpack(">II", d[16:24]))' "${output}")
echo "✅ ${input} -> ${output} (${size}, $(du -h "${output}" | cut -f1))"
