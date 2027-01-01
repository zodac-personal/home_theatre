#!/usr/bin/env bash
# What backup.sh and restore.sh show on the console. Not for running by hand: start_log (lib.sh) pipes everything they
# print into 'progress.sh <live view: true or false>', after it has gone to the log. It only draws: if it fails or is
# killed, the script and its log carry on. Without the live view, it prints everything as it is.
#
# In the live view, normal output is hidden, and shown as one line per container group. A group that prints a WARNING or ERROR, or fails, is
# expanded: everything it has printed so far is shown, and the rest of it as it comes. Before the first event and after
# 'end', and while the backup is paused for an answer, everything is printed as it is.
#
# backup.sh controls it with events in the same stream, so they are always in step with the output. Each is one line, an
# RS character (\x1e) then fields separated by US characters (\x1f). The log uses some of them too. See 'progress' in lib.sh.
#   target <host> <group> <seconds>  One thing that will be backed up, and how long it took last time (empty: unknown)
#   tail <seconds>                   How long the work after the last group took last time
#   start                            The live view starts
#   task <host> <group>              A group starts (host empty: work that isn't a group, such as retention)
#   step <text>                      What it is doing, where no log line says so
#   finished <exit code>             It ended
#   host_done <host>                 The host's groups have all ended
#   pause, resume                    The backup waits for an answer
#   answer <text>                    What was typed at a prompt (only for the log)
#   end <exit code>                  The live view ends
set -uo pipefail
exec 2>/dev/null  # The terminal may have been closed: failing to draw is no problem, and nothing else may be printed
exec 3>&1       # The terminal, for its size

readonly RS=$'\x1e' US=$'\x1f' ESC=$'\e'
readonly DIM=$'\e[2m' BOLD=$'\e[1m' GREEN=$'\e[32m' YELLOW=$'\e[33m' RED=$'\e[31m' RESET=$'\e[0m'
readonly SPINNER=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
readonly BAR_WIDTH=24
readonly DRAW_EVERY=200000  # Microseconds

readonly LIVE="${1:-false}"
MODE=raw            # raw: print everything; live: the view
DRAWN=0             # Lines of the live view now on the screen
LAST_DRAW=0
SPIN=0
ROWS=24 COLS=80 SIZE_CHECKED=0
START=${EPOCHSECONDS}

HIDDEN=()           # Output since the last event, not shown
EXPANDED=false      # Show the output as it comes
MESSAGE=""          # The last warning or error

declare -A ESTIMATE=() HOST_TOTAL=() HOST_OK=()
TOTAL=0 FINISHED=0
REMAINING=0         # Estimated seconds for everything that hasn't started
KNOWN=0             # Targets with an estimate

HOST="" HOST_START=0 HOST_ROWS=() HOST_FAILED="" HOST_WARNED=""
TASK="" TASK_START=0 TASK_ESTIMATE=0 STEP=""

# 'format_duration <variable> <seconds>': like 'duration' in lib.sh, without starting a process for each redraw
format_duration() {
  local h=$(($2 / 3600)) m=$(($2 % 3600 / 60)) s=$(($2 % 60))
  if ((h > 0)); then
    printf -v "$1" '%dh %dm %ds' "${h}" "${m}" "${s}"
  elif ((m > 0)); then
    printf -v "$1" '%dm %ds' "${m}" "${s}"
  else
    printf -v "$1" '%ds' "${s}"
  fi
}

# 'clip <variable> <text> <columns already used>': a line that wraps would break the redraw
clip() {
  local room=$((COLS - $3 - 1))
  ((room > 0)) || room=0
  if ((${#2} > room)); then printf -v "$1" '%s' "${2:0:room}"; else printf -v "$1" '%s' "$2"; fi
}

check_size() {
  ((EPOCHSECONDS != SIZE_CHECKED)) || return 0
  SIZE_CHECKED=${EPOCHSECONDS}
  local rows cols
  if read -r rows cols < <(stty size <&3) && ((rows > 0 && cols > 0)); then ROWS=${rows} COLS=${cols}; fi
}

# --- Drawing -----------------------------------------------------------------------------------------------------

clear_view() {
  if ((DRAWN > 0)); then printf '\r%s[%dA%s[J' "${ESC}" "${DRAWN}" "${ESC}"; fi
  DRAWN=0
}

draw() {
  [[ "${MODE}" == live ]] || return 0
  check_size
  LAST_DRAW=${EPOCHREALTIME/[.,]/}
  local lines=() text time now=${EPOCHSECONDS}
  if [[ -n "${HOST}" ]]; then lines+=("${BOLD}${HOST}${RESET}"); fi
  lines+=("${HOST_ROWS[@]}")
  if [[ -n "${TASK}" ]]; then
    format_duration time $((now - TASK_START))
    clip text "${STEP}" 42
    SPIN=$(((SPIN + 1) % ${#SPINNER[@]}))
    printf -v text '  %s %-24s %10s  %s' "${SPINNER[SPIN]}" "${TASK}" "${time}" "${DIM}${text}${RESET}"
    lines+=("${text}")
  fi

  local filled=$((TOTAL > 0 ? FINISHED * BAR_WIDTH / TOTAL : 0)) bar="" i left left_text=""
  for ((i = 0; i < BAR_WIDTH; i++)); do if ((i < filled)); then bar+="█"; else bar+="░"; fi; done
  format_duration time $((now - START))
  # Worth showing only if nearly every group has a time from an earlier run
  if ((KNOWN > 0 && KNOWN * 10 >= TOTAL * 9)); then
    left=0
    if [[ -n "${TASK}" ]]; then left=$((TASK_ESTIMATE - (now - TASK_START))); fi
    left=$((REMAINING + (left > 0 ? left : 0)))
    if ((left >= 90)); then left_text=" · about $(((left + 30) / 60))m left"; elif ((left > 0)); then left_text=" · about 1m left"; fi
  fi
  clip text " ${FINISHED}/${TOTAL} · ${time} elapsed${left_text}" $((BAR_WIDTH + 2))
  lines+=("[${bar}]${text}")

  # Only what fits on the screen can be redrawn: leave out the oldest groups
  local room=$((ROWS - 2)) hidden
  ((room >= 3)) || room=3
  if ((${#lines[@]} > room)); then
    hidden=$((${#lines[@]} - room + 1))
    lines=("${lines[0]}" "  ${DIM}… ${hidden} more above${RESET}" "${lines[@]:hidden+1}")
  fi

  local out=$'\r'
  if ((DRAWN > 0)); then out+="${ESC}[${DRAWN}A"; fi
  for text in "${lines[@]}"; do out+="${text}${ESC}[K"$'\n'; done
  # Without line wrapping, in case the window has just got narrower
  printf '%s' "${ESC}[?7l${out}${ESC}[J${ESC}[?7h"
  DRAWN=${#lines[@]}
}

draw_if_due() {
  ((${EPOCHREALTIME/[.,]/} - LAST_DRAW < DRAW_EVERY)) || draw
}

# 'print_above <line>...': for good, above the live view
print_above() {
  clear_view
  printf '%s\n' "$@"
}

# Shows what was hidden, and from here on everything until the next event that starts something
expand() {
  [[ "${EXPANDED}" == false ]] || return 0
  EXPANDED=true
  if ((${#HIDDEN[@]} > 0)); then print_above "${HIDDEN[@]}"; fi
  HIDDEN=()
}

collapse() {
  EXPANDED=false
  HIDDEN=()
  MESSAGE=""
}

# --- Input -------------------------------------------------------------------------------------------------------

on_line() {
  if [[ "${MODE}" == raw ]]; then printf '%s\n' "$1"; return; fi
  local plain="$1"
  while [[ "${plain}" =~ ^([^${ESC}]*)${ESC}\[[0-9\;]*m(.*)$ ]]; do plain="${BASH_REMATCH[1]}${BASH_REMATCH[2]}"; done

  if [[ "${EXPANDED}" == true ]]; then print_above "$1"; else HIDDEN+=("$1"); fi
  if [[ "${plain}" =~ ^(WARNING|ERROR|Fatal):\ (.*)$ ]]; then
    MESSAGE="${BASH_REMATCH[2]}"
    expand
  elif [[ "${plain}" =~ ^[0-9]{2}:[0-9]{2}:[0-9]{2}\ ([^ ].*)$ ]]; then
    STEP="${BASH_REMATCH[1]}"  # A 'log' line (an indented one only adds to the last)
  elif [[ "${plain}" =~ ^\[[0-9:]+\]\ +([0-9]+)\.[0-9]+% ]]; then
    STEP="${STEP%% [0-9]*%} ${BASH_REMATCH[1]}%"  # restic's progress
  elif [[ "${plain}" =~ ^\ Container\ (.*)\ Waiting\ *$ ]]; then
    STEP="Waiting until healthy"
  fi
}

on_finished() {
  local rc="$1" time mark row text
  [[ "${rc}" -eq 0 ]] || expand
  format_duration time $((EPOCHSECONDS - TASK_START))
  mark="${GREEN}✓${RESET}"
  if [[ "${rc}" -ne 0 ]]; then
    mark="${RED}✗${RESET}"
  elif [[ -n "${MESSAGE}" ]]; then
    mark="${YELLOW}!${RESET}"
  fi
  clip text "${MESSAGE}" 42
  printf -v row '  %s %-24s %10s  %s' "${mark}" "${TASK}" "${time}" "${text}"
  if [[ -z "${HOST}" ]]; then
    print_above "${row}"
  else
    HOST_ROWS+=("${row}")
    FINISHED=$((FINISHED + 1))
    if [[ "${rc}" -ne 0 ]]; then
      HOST_FAILED+=" ${TASK}"
    else
      HOST_OK["${HOST}"]=$((${HOST_OK["${HOST}"]:-0} + 1))
      if [[ -n "${MESSAGE}" ]]; then HOST_WARNED+=" ${TASK}"; fi
    fi
  fi
  TASK=""
  # What follows a failure explains it, so it stays expanded until the next task
  if [[ "${rc}" -eq 0 ]]; then collapse; fi
}

on_host_done() {
  local time count row
  format_duration time $((EPOCHSECONDS - HOST_START))
  count="${HOST_OK["$1"]:-0}/${HOST_TOTAL["$1"]:-0}"
  printf -v row '%s%-16s%s %7s  %10s ' "${BOLD}" "$1" "${RESET}" "${count}" "${time}"
  if [[ -z "${HOST_FAILED}${HOST_WARNED}" ]]; then row+=" ${GREEN}✓${RESET}"; fi
  if [[ -n "${HOST_FAILED}" ]]; then row+=" ${RED}✗ failed:${HOST_FAILED}${RESET}"; fi
  if [[ -n "${HOST_WARNED}" ]]; then row+=" ${YELLOW}! warnings:${HOST_WARNED}${RESET}"; fi
  print_above "${row}"
  HOST="" HOST_ROWS=() HOST_FAILED="" HOST_WARNED=""
  collapse
}

on_event() {
  [[ "${LIVE}" == true ]] || return 0
  local fields
  IFS="${US}" read -r -a fields <<<"$1"
  set -- "${fields[@]}"
  case "${1:-}" in
    target)
      TOTAL=$((TOTAL + 1))
      HOST_TOTAL["$2"]=$((${HOST_TOTAL["$2"]:-0} + 1))
      if [[ -n "${4:-}" ]]; then
        ESTIMATE["$2/$3"]="$4"
        REMAINING=$((REMAINING + $4))
        KNOWN=$((KNOWN + 1))
      fi
      ;;
    tail) REMAINING=$((REMAINING + ${2:-0})); ESTIMATE["/"]="${2:-0}" ;;
    start) MODE=live; START=${EPOCHSECONDS}; collapse ;;
    task)
      collapse
      if [[ -n "${2:-}" && "$2" != "${HOST}" ]]; then HOST="$2" HOST_START=${EPOCHSECONDS}; fi
      TASK="$3" TASK_START=${EPOCHSECONDS} STEP=""
      if [[ -n "${2:-}" ]]; then TASK_ESTIMATE="${ESTIMATE["$2/$3"]:-0}"; else TASK_ESTIMATE="${ESTIMATE["/"]:-0}"; fi
      REMAINING=$((REMAINING - TASK_ESTIMATE))
      ;;
    step) STEP="$2" ;;
    finished) on_finished "$2" ;;
    host_done) on_host_done "$2" ;;
    pause) expand; clear_view; MODE=raw ;;
    resume) MODE=live; collapse ;;
    end)
      [[ "${MODE}" == live ]] || return 0
      if [[ "${2:-0}" -ne 0 ]]; then
        # Stopped in the middle (Ctrl-C, or an error): say where
        if [[ -n "${TASK}" ]]; then on_finished "$2"; else expand; fi
        if [[ -n "${HOST}" ]]; then on_host_done "${HOST}"; fi
      fi
      clear_view
      MODE=raw
      ;;
    *) ;;
  esac
  draw
}

on_input() {
  local line="$1"
  # An event can follow a prompt, whose line is never ended
  if [[ "${line}" == *"${RS}"* ]]; then
    if [[ "${line}" != "${RS}"* ]]; then on_line "${line%%"${RS}"*}"; fi
    on_event "${line#*"${RS}"}"
  else
    on_line "${line}"
  fi
}

PARTIAL=""
while true; do
  IFS= read -r -t 0.2 chunk
  rc=$?
  if ((rc == 0)); then
    on_input "${PARTIAL}${chunk}"
    PARTIAL=""
  elif ((rc > 128)); then  # Timed out: 'chunk' has the start of a line, if there is one, such as a prompt
    PARTIAL+="${chunk}"
    if [[ "${MODE}" == raw && -n "${PARTIAL}" && "${PARTIAL}" != *"${RS}"* ]]; then
      printf '%s' "${PARTIAL}"
      PARTIAL=""
    fi
  else
    if [[ -n "${PARTIAL}${chunk}" ]]; then on_input "${PARTIAL}${chunk}"; fi
    break
  fi
  draw_if_due
done
# Without an 'end', the backup was killed: show whatever it printed last
if [[ "${MODE}" == live ]]; then expand; clear_view; fi
