#!/usr/bin/env bash
# Creates an empty '.beszel' folder on each disk given, for the Beszel agent to read the disk's size through. Only that
# folder is mounted into the agent, so it can't see the disk's files. Safe to run again.
#
#   sudo ./scripts/create-beszel-folders.sh /mnt/disk1 /mnt/disk2
#
# Run it for every new disk, then add the disk to the agent: "Disks" in doc/apps/beszel.md. Leave out the disk Docker is on
# (the agent finds it itself) and network mounts (the agent could hang while the NAS is off).
set -euo pipefail

AGENT_ID=2012  # The user the agent runs as
if [ $# -eq 0 ]; then
    echo "Usage: sudo $0 <mount point>..." >&2
    exit 2
fi

if [ "$(id -u)" -ne 0 ]; then
    echo "Run this with sudo" >&2
    exit 1
fi

failed=0
for disk in "$@"; do
    folder="${disk%/}/.beszel"
    if ! mountpoint -q "$disk"; then
        echo "SKIPPED  $disk: not mounted"
        failed=1
        continue
    fi
    mkdir -p "$folder"
    if [ -n "$(ls -A "$folder")" ]; then
        echo "WARNING  $folder isn't empty: the agent could read what's in it"
        failed=1
    fi
    # The same question the agent asks, as the agent's user
    if blocks=$(setpriv --reuid="$AGENT_ID" --regid="$AGENT_ID" --clear-groups stat -f -c '%b' "$folder") && [ "$blocks" -gt 0 ]; then
        echo "OK       $folder ($(df -h --output=size,pcent "$folder" | tail -n 1 | xargs))"
    else
        echo "FAILED   $folder: user $AGENT_ID can't read the disk's size"
        failed=1
    fi
done
exit "$failed"
