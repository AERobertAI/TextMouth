#!/bin/bash
# Runs one command while holding one of a fixed number of machine-wide build
# slots, so several agents can work at once without more than SLOTS xcodebuild
# processes competing for this 8 GB Mac's memory. Slots are directories made
# atomically with mkdir; a slot is released on exit, including on signals. A
# slot another holder left behind is taken back: one whose holder has ended,
# one with no pid file that is older than five minutes (TL55), or one held for
# over 40 minutes. build-slot-rules.sh, beside this script, holds those rules,
# which Scripts/agents/hold-build-slots.sh follows too.
#
# It shares the slots with Scripts/agents/hold-build-slots.sh, which holds all
# three while the build train runs, so that no agent builds beside the train.
# It also hooks into the agent message board (bbs.py, beside this script).
# When BBS_AGENT names a registered board agent, the wrapper:
#   * prints that agent's unread board messages on stderr before it waits for
#     a slot, leaving them unread so `bbs.py inbox NAME --unread` still shows
#     them (build output usually goes to a log nobody reads in full);
#   * sets the agent's activity to "building", with the command as its note,
#     once it holds a slot, and back to "idle" when it exits.
# With BBS_AGENT unset the hooks are skipped silently. A board problem (an
# unregistered name, say) is reported once on stderr, switches the hooks off
# for the rest of the run, and never stops the build.
#
# Usage: [BBS_AGENT=<name>] build-slot-with-bbs.sh <command...>
# BUILD_SLOT_ROOT overrides the slot directory (build-slot-rules.sh), as the
# tests do; every script that takes slots reads the same default.
SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
# The slots' folder, their number, and how a slot is taken and taken back. A
# wrapper without them must not run the build unthrottled, so it stops.
. "$SCRIPT_DIR/build-slot-rules.sh" || { echo "[build-slot] cannot read $SCRIPT_DIR/build-slot-rules.sh" >&2; exit 2; }
BBS_PY="$SCRIPT_DIR/bbs.py"
mkdir -p "$SLOT_ROOT"
# The number of the slot this wrapper holds, once it holds one.
held=""
building=""

# board_failed <message>: report a board error once and switch the hooks off.
board_failed() {
  echo "[build-slot] board hooks off for this run: $1" >&2
  BBS_AGENT=""
}

# show_unread: print the agent's unread board messages, leaving them unread.
# `watch --once` exits with 0 when nothing is unread and 2 when it printed.
show_unread() {
  [ -n "$BBS_AGENT" ] || return 0
  local output
  output=$(python3 "$BBS_PY" watch "$BBS_AGENT" --once --peek 2>&1)
  case $? in
    0) ;;
    2) echo "[build-slot] unread board messages for $BBS_AGENT (still unread; read them with bbs.py inbox $BBS_AGENT --unread):" >&2
       printf '%s\n' "$output" >&2 ;;
    *) board_failed "$output" ;;
  esac
}

# set_activity <activity> [--note=TEXT]: set the agent's board activity.
# Returns non-zero when the hooks are off or the board refused.
set_activity() {
  [ -n "$BBS_AGENT" ] || return 1
  local output
  output=$(python3 "$BBS_PY" activity "$BBS_AGENT" "$@" 2>&1) || { board_failed "$output"; return 1; }
}

# release: frees the slot this wrapper holds, if any, and sets the agent idle.
# It removes the slot's folder only while the pid file there still names this
# wrapper (TL58): a build that ran past STALE_SECONDS may have had its slot
# taken back as hung, and another holder may have taken it since, whose folder
# it now is, with that holder's pid or, for a moment, none.
release() {
  [ -n "$held" ] && [ "$(slot_owner "$held")" = "$$" ] && remove_slot "$held"
  held=""
  if [ -n "$building" ]; then
    building=""
    set_activity idle
  fi
}
trap 'release; exit 130' INT TERM
trap 'release' EXIT

if [ -n "$BBS_AGENT" ] && ! command -v python3 > /dev/null 2>&1; then
  board_failed "python3 was not found"
fi
show_unread

while [ -z "$held" ]; do
  for i in $(seq 1 "$SLOTS"); do
    if take_slot "$i"; then
      held=$i
      break
    fi
    # Take back a slot left behind (see build-slot-rules.sh); a later pass takes it.
    if slot_is_abandoned "$i" || slot_is_hung "$i"; then
      remove_slot "$i"
    fi
  done
  [ -z "$held" ] && sleep 15
done
echo "[build-slot] acquired slot$held at $(date '+%H:%M:%S')" >&2

# The note is the command line, cut to stay within the board's one-line limit.
command_line="$*"
if set_activity building "--note=${command_line:0:180}"; then
  building=1
fi
"$@"
status=$?
release
exit $status
