#!/bin/bash
# hold-build-slots.sh: hold every build slot, so the build train is the only builder.
#
# On October 31, 2026 the Mac (8 GB of memory) froze under the agents' builds
# and had to be restarted, and the user asked for one build at a time on a
# schedule. Scripts/agents/build-train.py builds outside the slots, so while
# it runs, this script holds all three slots of the board's wrapper
# (.claude/skills/agent-bbs/scripts/build-slot-with-bbs.sh): an agent that
# tries to build on its own waits for a slot instead of starting a second
# build beside the train's.
#
# Each slot is taken with the wrapper's own mkdir lock as soon as it is free
# (a build already running keeps its slot until it ends), and kept every
# minute (keep_slot, below) so that no rule takes it back while this script
# runs. A slot that another holder left behind is taken back by the wrapper's
# rule (its holder has ended, or it has no pid file and is older than five
# minutes, TL55), and then held: the wrapper's rules (build-slot-rules.sh,
# beside the wrapper) are this script's too.
#
# Usage: hold-build-slots.sh RELEASE_FLAG
#   Run it as a background task. It ends, removing the slots it holds, once
#   the file RELEASE_FLAG exists (create it with `touch`), so the flag should
#   live in the orchestrator's scratch folder and not exist beforehand. It looks
#   at the slots and the flag every HOLD_SLOTS_POLL_SECONDS (60 unless set; the
#   tests set less).

# The release flag is required: without one the slots could never be freed.
if [ $# -ne 1 ]; then
  echo "usage: hold-build-slots.sh RELEASE_FLAG" >&2
  exit 2
fi
RELEASE_FLAG=$1
if [ -e "$RELEASE_FLAG" ]; then
  echo "hold-build-slots: $RELEASE_FLAG exists already; remove it first" >&2
  exit 2
fi

# The wrapper's rules: the same slot folder (honouring its override), and how a
# slot is taken, taken back, and removed (by its literal name: the user's rule
# for every rm). This script is in Scripts/agents; the rules are in the board's
# skill of the same checkout.
RULES="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/.claude/skills/agent-bbs/scripts/build-slot-rules.sh"
. "$RULES" || { echo "hold-build-slots: cannot read $RULES" >&2; exit 2; }
mkdir -p "$SLOT_ROOT"
POLL_SECONDS=${HOLD_SLOTS_POLL_SECONDS:-60}

# keep_slot <n>: keeps slot n, which this script took, and says whether it
# still holds it. It touches the slot's folder, so the wrapper never finds it
# hung, and its pid file, which macOS's daily /tmp cleaner deletes once it is
# three days old (build-slot-rules.sh): a slot with no pid is taken back after
# five minutes, as one would be after the Mac slept. A pid file found missing
# or empty is written again. A slot whose folder is gone, or whose pid file
# names another holder, is no longer this script's (removed by hand, or taken
# back after a long sleep), so it is left alone. touch -c makes nothing in a
# gone folder's place: a plain touch would make a file there, which no rule
# takes back.
keep_slot() {
  local owner
  [ -d "$SLOT_ROOT/slot$1" ] || return 1
  owner=$(slot_owner "$1")
  if [ -z "$owner" ]; then
    echo $$ > "$SLOT_ROOT/slot$1/pid" || return 1
  elif [ "$owner" != "$$" ]; then
    return 1
  fi
  # The answer is the ownership above: a touch that fails leaves the slot this
  # script's, and the next pass looks again.
  touch -c "$SLOT_ROOT/slot$1/pid" "$SLOT_ROOT/slot$1" || true
}

# without <n> <numbers...>: prints <numbers> less <n>, each after a space, the
# form `held` keeps them in.
without() {
  local drop=$1 number kept=""
  shift
  for number in "$@"; do
    [ "$number" = "$drop" ] || kept="$kept $number"
  done
  echo "$kept"
}

# The numbers of the slots this script holds, each after a space.
held=""
while [ ! -e "$RELEASE_FLAG" ]; do
  for i in $(seq 1 "$SLOTS"); do
    # A slot already held is kept; one this script lost is taken again below,
    # once it is free, like any other.
    case " $held " in
      *" $i "*)
        keep_slot "$i" && continue
        held=$(without "$i" $held)
        echo "lost slot$i at $(date '+%H:%M:%S')"
        ;;
    esac
    # A slot left behind is taken back; one a build holds is never, though the
    # build has run for longer than the wrapper's hung rule allows.
    if slot_is_abandoned "$i"; then
      remove_slot "$i"
    fi
    if take_slot "$i"; then
      held="$held $i"
      echo "holding slot$i from $(date '+%H:%M:%S')"
    fi
  done
  sleep "$POLL_SECONDS"
done

# Free only the slots this script still holds, never a build's. `held` is as old
# as the last pass, up to POLL_SECONDS, so each slot's pid file is read again
# (release_slot): one taken since, after a long sleep or by hand, is left. A
# removal that fails says why itself, on standard error.
released=""
for i in $held; do
  release_slot "$i"
  case $? in
    0) released="$released $i" ;;
    2) echo "left slot$i to the holder that took it, at $(date '+%H:%M:%S')" ;;
  esac
done
echo "released slots$released at $(date '+%H:%M:%S')"
