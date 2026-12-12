# build-slot-rules.sh: the rules of the machine-wide build slots, in one place for
# the two scripts that take slots: the board's wrapper (build-slot-with-bbs.sh,
# beside this file) and Scripts/agents/hold-build-slots.sh. Source it with `.`;
# it sets variables and defines functions, and runs nothing. Bash 3.2, as macOS
# ships it.
#
# A slot is the folder SLOT_ROOT/slotN, made atomically with mkdir: whoever made
# it holds it, and writes its process ID into the folder's pid file at once. A
# holder removes its folder when it is done, if the folder is still its own
# (release_slot); one that is killed may leave it behind, and that folder is
# taken back when it is:
#   * abandoned: its pid file names a process that has ended, or it has no pid
#     yet (no file, or an empty one) and is older than PIDLESS_SECONDS;
#   * hung, which only the wrapper takes back: its holder is alive but has held
#     it for longer than STALE_SECONDS. hold-build-slots.sh touches the slots it
#     holds every minute, so they never look hung.
# A folder's age is the time since it last changed: since its mkdir, or since a
# file in it was made or removed.
#
# PIDLESS_SECONDS (TL55). Three slot folders with no pid file, last changed at
# 00:00:00 on December 8, 2026, blocked every wrapped build until they were
# removed by hand on December 10: the wrapper took a slot back only by its pid
# file. macOS's daily /tmp cleaner (/usr/libexec/tmp_cleaner, which launchd
# runs at hour 0) deletes each file in /tmp not read, written or changed for
# three days, then each empty folder not changed for three days. Deleting a
# slot's old pid file changes the folder, so the folder stays, empty: a dead
# holder's slots go pid-less that way. hold-build-slots.sh touches its slots'
# pid files, so the cleaner never takes them while it runs; a wrapper's slot
# may be taken back as hung once it is STALE_SECONDS old, long before the
# cleaner's three days. A folder is pid-less, rightly, only between
# its holder's mkdir and its write: on December 10, 500 such pairs on this Mac
# (the wrapper's own two commands, in bash 3.2) took 0.14 ms at the median and
# 0.19 ms at the most, from the folder's birth time to the pid file's. Five
# minutes is more than a million times that, so a Mac too busy to write a few
# bytes in that time still keeps a holder's slot; and a folder left without a
# pid blocks one slot of three for about five minutes, where those of December
# 8 blocked all three for two days.

# The slots' folder (BUILD_SLOT_ROOT overrides it, for tests), how many slots
# there are, and the ages past which a slot is taken back (see above).
SLOT_ROOT=${BUILD_SLOT_ROOT:-/tmp/textmouth-build-slots}
SLOTS=3
STALE_SECONDS=2400
PIDLESS_SECONDS=300

# take_slot <n>: takes slot n for this script's process if no one holds it: makes
# its folder (atomic: only one of several takers can succeed) and writes the pid
# file at once. Fails, changing nothing, when the slot is held.
take_slot() {
  mkdir "$SLOT_ROOT/slot$1" 2>/dev/null || return 1
  echo $$ > "$SLOT_ROOT/slot$1/pid"
}

# slot_owner <n>: prints the process ID in slot n's pid file: nothing when the
# file is missing or empty (its holder has not written it yet, or never will).
slot_owner() {
  cat "$SLOT_ROOT/slot$1/pid" 2>/dev/null
}

# slot_age <n>: prints how many seconds ago slot n's folder last changed. Fails
# when the folder cannot be read (another taker removed it), so that no caller
# reads a missing folder as an old one. Reads the time with macOS's own stat,
# by its full path: GNU's, if it came first on PATH, reads -f as "the file
# system" and fails, and then no slot would ever be taken back for its age.
slot_age() {
  local changed
  changed=$(/usr/bin/stat -f %m "$SLOT_ROOT/slot$1" 2>/dev/null) || return 1
  echo $(( $(date +%s) - changed ))
}

# slot_is_abandoned <n>: whether slot n's folder was left by a holder that is
# gone (see above). A slot whose holder has not written its pid yet is not, until
# it is older than PIDLESS_SECONDS.
slot_is_abandoned() {
  local owner age
  [ -d "$SLOT_ROOT/slot$1" ] || return 1
  owner=$(slot_owner "$1")
  if [ -n "$owner" ]; then
    ! kill -0 "$owner" 2>/dev/null
    return
  fi
  age=$(slot_age "$1") || return 1
  [ "$age" -gt "$PIDLESS_SECONDS" ]
}

# slot_is_hung <n>: whether slot n's holder is alive but has held it for longer
# than STALE_SECONDS: a build that hung.
slot_is_hung() {
  local owner age
  owner=$(slot_owner "$1")
  [ -n "$owner" ] && kill -0 "$owner" 2>/dev/null || return 1
  age=$(slot_age "$1") || return 1
  [ "$age" -gt "$STALE_SECONDS" ]
}

# remove_slot <n>: removes slot n's folder. The rm names the folder literally,
# relative to SLOT_ROOT (the user's rule for every rm), so each slot has a line
# of its own here: a fourth slot needs a fourth line.
remove_slot() {
  (
    cd "$SLOT_ROOT" || exit 1
    case $1 in
      1) rm -rf slot1 ;;
      2) rm -rf slot2 ;;
      3) rm -rf slot3 ;;
      *) echo "build-slot-rules: no line removes slot $1" >&2; exit 1 ;;
    esac
  )
}

# release_slot <n>: removes slot n's folder, as its holder does when it is done,
# but only while the folder's pid file names this script's process (TL58). A
# slot taken back from a holder that still runs (the wrapper's, held longer than
# STALE_SECONDS; hold-build-slots.sh's, after the Mac slept past the limits) may
# be another holder's by the time it lets go, with that holder's pid or, for a
# moment after its mkdir, none: it is left to that holder, and the status is 2.
# Otherwise the status is remove_slot's. The pid is read, then the folder
# removed, so a take-back and a new take in the milliseconds between the two
# could still be lost.
release_slot() {
  [ "$(slot_owner "$1")" = "$$" ] || return 2
  remove_slot "$1"
}
