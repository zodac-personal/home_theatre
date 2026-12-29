#!/usr/bin/env bash
# Self-test for check-commit-scope.sh. Exits non-zero if any case fails.
set -uo pipefail
HOOK="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../check-commit-scope.sh"
fail=0
check() {  # <expected exit code> <command>
  local rc=0
  jq -n --arg c "$2" '{tool_input: {command: $c}}' | "${HOOK}" >/dev/null 2>&1 || rc=$?
  if [[ "${rc}" -eq "$1" ]]; then echo "  ok   - $1: ${2//$'\n'/ | }"; else echo "  FAIL - want $1, got ${rc}: $2"; fail=1; fi
}
check 2 'git commit -m "[Tracearr, Dispatcharr] Upgrading"'
check 2 $'git add . && git commit -q -F - <<\'E\'\n[Tracearr, Dispatcharr] Upgrading\n\nBody\nE'
check 2 "git commit -am '[Radarr/Sonarr] Upgrading'"
check 2 'git -C . commit -m "[Radarr & Sonarr] Upgrading"'
check 2 'git commit -m "[Radarr and Sonarr] Upgrading"'
check 2 'git commit -m "[Radarr][Sonarr] Upgrading"'
check 2 'git commit --amend -m "[Radarr] [Sonarr] Upgrading"'
check 0 'git commit -m "[Tracearr] Upgrading to 3.5.0"'
check 0 $'git commit -F - <<\'E\'\n[Speedtest Watcher] Upgrading, and fixing a, b\n\n- Uses [a link](x), and [b]\nE'
check 0 'git commit -m "[Android] Adding a widget"'
check 0 'git log --grep "[Tracearr, Dispatcharr]"'
check 0 'echo "[a, b]"'
exit "${fail}"
