#!/usr/bin/env python3
"""alert_sounds.py: find which macOS test played a system alert sound (TL105).

Reads `systemsoundserverd`'s unified log lines into (timestamp, pid) pairs, and estimates which test was running at a
given time from xcodebuild's `Test Suite` timestamps and `Test Case` durations.

Usage:
  python3 -I -B Scripts/agents/alert_sounds.py [--last 20s | --start STAMP [--end STAMP]] [--pid PID ...] [--log FILE]
"""
import argparse
import datetime
import re
import subprocess
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True

# Same predicate as the Mac watchdog (`sound_clients` in make-check-night3.sh): every sound request and new peer.
PREDICATE = (
    'process == "systemsoundserverd" AND '
    '(eventMessage CONTAINS "Incoming Request" OR eventMessage CONTAINS "SystemSoundServer-OSX.peer[")'
)
LOG_TIMEOUT_SECONDS = 60
BOUNDARY_MARGIN_SECONDS = 0.15
# How long after its test a sound may still be logged. The sound service is started for a run's first sound: on GitHub's Mac that
# one came more than 0.4 seconds after the beep, when the run's only test had ended.
LATE_SECONDS = 2.0
# How long before its test a sound may be logged. The sound service's log and the test log take their times from two clocks: on
# GitHub's Macs the first sound of one and the same test stood from 0.37 seconds after the test's start to 0.34 before it.
EARLY_SECONDS = 0.6

_SOUND_LINE = re.compile(
    r"^(\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(?:\.\d+)?)\b.*?"
    r"(?:inClientPID (\d+)|SystemSoundServer-OSX\.peer\[(\d+)\])"
)
_SUITE_LINE = re.compile(r"Test Suite '[^']+' (?:started|passed|failed) at (\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(?:\.\d+)?)\.")
_CASE_START = re.compile(r"Test Case '-\[(?:[\w.]+\.)?(\w+) (\w+)\]' started\b")
_CASE_END = re.compile(r"Test Case '-\[(?:[\w.]+\.)?(\w+) (\w+)\]' (?:passed|failed|skipped) \(([0-9.]+) seconds\)")
# What `TestMachine.skipUnlessGitHubRunner` writes into the log of a test that runs on GitHub's Macs only.
GITHUB_ONLY = "GITHUB_ONLY_TEST"
_HOST_PID = re.compile(r"\bTextMouth\[(\d+):|\bTextMouthTests-(\d+)\b")


def _timestamp(stamp):
    """Local epoch seconds for a `YYYY-MM-DD HH:MM:SS[.fff]` string from `log show` or xcodebuild."""
    return datetime.datetime.fromisoformat(stamp).timestamp()


def _format_stamp(seconds):
    """`YYYY-MM-DD HH:MM:SS` in local time, as `/usr/bin/log show --start/--end` expects."""
    return datetime.datetime.fromtimestamp(seconds).strftime("%Y-%m-%d %H:%M:%S")


def parse_sound_log(text):
    """Pure: reads `log show --style compact` lines from `systemsoundserverd` into [(epoch_seconds, pid)]."""
    events = []
    for line in text.splitlines():
        if match := _SOUND_LINE.search(line):
            events.append((_timestamp(match[1]), int(match[2] or match[3])))
    return events


def host_pids(log_text):
    """Process IDs of the hosted TextMouth app seen in xcodebuild's `log_text`."""
    return {int(match[1] or match[2]) for match in _HOST_PID.finditer(log_text)}


def _test_intervals(log_text):
    """Estimated (start, end, 'Class.method') intervals from Test Suite timestamps and Test Case durations."""
    intervals, cursor, current = [], None, None
    for line in log_text.splitlines():
        if match := _SUITE_LINE.search(line):
            stamp = _timestamp(match[1])
            if current is not None:
                intervals.append((current[0], max(current[0], stamp), current[1]))
                current = None
            cursor = stamp
        elif cursor is not None and (match := _CASE_START.search(line)):
            if current is not None:
                intervals.append((current[0], cursor, current[1]))
            current = (cursor, f"{match[1]}.{match[2]}")
        elif cursor is not None and (match := _CASE_END.search(line)):
            name = f"{match[1]}.{match[2]}"
            start = current[0] if current is not None and current[1] == name else cursor
            cursor = start + float(match[3])
            intervals.append((start, cursor, name))
            current = None
    if current is not None:
        intervals.append((current[0], float("inf"), current[1]))
    return intervals


def test_at(log_text, when, *, margin=BOUNDARY_MARGIN_SECONDS):
    """Pure: which test ran at `when` (local epoch seconds) in xcodebuild's `log_text`: () when none is near,
    (name,) when one clearly matches, or (first, second) when `when` is within `margin` seconds of a boundary."""
    near = []
    for start, end, name in _test_intervals(log_text):
        if start - margin <= when <= end + margin:
            distance = 0.0 if start <= when <= end else min(abs(when - start), abs(when - end))
            near.append((distance, start, name))
    if not near:
        return ()
    near.sort(key=lambda item: (item[0], item[1]))
    picked = []
    for _, start, name in near:
        if all(existing != name for _, existing in picked):
            picked.append((start, name))
        if len(picked) == 2:
            break
    return tuple(name for _, name in sorted(picked))


def tests_before(log_text, when, *, early=BOUNDARY_MARGIN_SECONDS, late=LATE_SECONDS):
    """Pure: the tests, in order, that ran at `when` or in the `late` seconds before it: one of them made a sound logged then.
    With `early` = `EARLY_SECONDS` also those that the two logs' clocks may have set after it."""
    return tuple(dict.fromkeys(name for start, end, name in _test_intervals(log_text)
                               if start - early <= when <= end + late))


def github_only_tests(log_text):
    """Pure: the tests in xcodebuild's `log_text`, as 'Class.method', that run on GitHub's Macs only. An alert sound in one of
    them is meant (Escape at an alert that must not close), and never sounds on the user's Mac."""
    found, current = set(), None
    for line in log_text.splitlines():
        if match := _CASE_START.search(line):
            current = f"{match[1]}.{match[2]}"
        elif _CASE_END.search(line):
            current = None
        elif current and GITHUB_ONLY in line:
            found.add(current)
    return found


def describe_tests(names):
    """Human-readable test attribution: 'Class.test', 'about A or B', or 'unknown test'."""
    if not names:
        return "unknown test"
    return names[0] if len(names) == 1 else f"about {names[0]} or {names[1]}"


def describe_time(log_text, when):
    """What ran at `when`, in words: `describe_tests` of the test then, or 'soon after Class.test' once that one had ended."""
    before = tests_before(log_text, when)
    names = test_at(log_text, when)
    return f"soon after {before[-1]}" if before and not names else describe_tests(names)


def clock(when):
    """`when` (local epoch seconds) as `HH:MM:SS.mmm`."""
    return datetime.datetime.fromtimestamp(when).strftime("%H:%M:%S.%f")[:-3]


def query_sound_log(*, last=None, start=None, end=None, timeout=LOG_TIMEOUT_SECONDS):
    """Reads `systemsoundserverd`'s unified log once via `/usr/bin/log show`. Returns ([(epoch_seconds, pid)], elapsed_s)."""
    command = ["/usr/bin/log", "show", "--style", "compact", "--predicate", PREDICATE]
    if start is not None:
        command += ["--start", start if isinstance(start, str) else _format_stamp(start)]
        if end is not None:
            command += ["--end", end if isinstance(end, str) else _format_stamp(end)]
    else:
        command += ["--last", last or "20s"]
    began = time.monotonic()
    result = subprocess.run(command, capture_output=True, text=True, timeout=timeout, check=False)
    elapsed = time.monotonic() - began
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip().splitlines()[:1]
        raise RuntimeError(f"log show exited {result.returncode}: {detail[0] if detail else 'no detail'}")
    return parse_sound_log(result.stdout), elapsed


def main(argv):
    """Prints each matching alert sound as `HH:MM:SS.mmm PID TEST` for the given span, process, and test log."""
    parser = argparse.ArgumentParser(prog="alert_sounds.py", description=__doc__.splitlines()[0])
    parser.add_argument("--last", help="span for `log show --last` (default 20s when --start is omitted)")
    parser.add_argument("--start", help="local start timestamp (`YYYY-MM-DD HH:MM:SS`) for `log show --start`")
    parser.add_argument("--end", help="local end timestamp (`YYYY-MM-DD HH:MM:SS`) for `log show --end`")
    parser.add_argument("--pid", type=int, action="append", default=[], help="filter to these PIDs (repeatable)")
    parser.add_argument("--log", help="xcodebuild test log to map timestamps to test names")
    parser.add_argument("--sound-log", help="read a captured `log show` file instead of running `/usr/bin/log show`")
    args = parser.parse_args(argv)
    log_text = Path(args.log).read_text(encoding="utf-8", errors="replace") if args.log else ""
    pids = set(args.pid) or (host_pids(log_text) if args.log else set())
    if args.sound_log:
        events = parse_sound_log(Path(args.sound_log).read_text(encoding="utf-8", errors="replace"))
    else:
        try:
            events, _ = query_sound_log(last=args.last, start=args.start, end=args.end)
        except (OSError, subprocess.SubprocessError, RuntimeError) as error:
            print(f"alert_sounds: {error}", file=sys.stderr)
            return 1
    for when, pid in events:
        if pids and pid not in pids:
            continue
        who = f" {describe_time(log_text, when)}" if args.log else ""
        print(f"{clock(when)} {pid}{who}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
