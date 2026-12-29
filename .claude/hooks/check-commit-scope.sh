#!/usr/bin/env bash
# PreToolUse guard (Bash): blocks a git commit whose message is for more than one service, such as '[Tracearr, Dispatcharr] ...'
# or '[Tracearr][Dispatcharr] ...'. Each service gets its own commit, with its own details (.claude/CLAUDE.md, "Commit
# messages"). It only sees the prefix: '[Upgrades] Upgrading Tracearr and Dispatcharr' gets past it, but not past the rule.
#
# Reads the hook payload on stdin. Exits 2 to block (stderr goes back to Claude), 0 to allow.
# Self-test: .claude/hooks/tests/run-commit-scope-tests.sh
set -euo pipefail

command_text="$(jq -r '.tool_input.command // ""')"
COMMIT='(^|[;&|({[:space:]])git([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*[[:space:]]+commit([[:space:]]|$)'
[[ "${command_text}" =~ ${COMMIT} ]] || exit 0
message="${command_text#*"${BASH_REMATCH[0]}"}"

# A prefix at the start of a line, or of a quoted message
TWO_IN_ONE="(^|[\"'])[[:space:]]*\[[^]\"']*([,&+/]|[[:space:]]and[[:space:]])[^]\"']*\]"
TWO_PREFIXES="(^|[\"'])[[:space:]]*\[[^]\"']+\][[:space:]]*\["
if bad="$(grep -m 1 -iE -e "${TWO_IN_ONE}" -e "${TWO_PREFIXES}" <<<"${message}")"; then
  cat >&2 <<MSG
BLOCKED: this commit is for more than one service: ${bad}

Make one commit per service, each with a single [Service] prefix and only that service's changes and details. If a file has
changes for several, stage them separately. See "Commit messages" in .claude/CLAUDE.md.
MSG
  exit 2
fi
