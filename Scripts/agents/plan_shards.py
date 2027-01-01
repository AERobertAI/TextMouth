#!/usr/bin/env python3
"""plan_shards.py: tells the workflow how many parallel test jobs a request wants, and what else it asks.

The workflow's first job runs this on the request file (pushed to TestBuild, or written from the input of a caller such
as check.yml) and writes its lines to $GITHUB_OUTPUT:
  shards=N                          and
  matrix={"shard":[1,...,N]}        which the test job's matrix expands;
  request=<the request, one line>   which every later job writes back to .github/test-request.json, so that a request
                                    given as an input reaches them as a pushed one does;
  ios=true|false                    whether the iPhone app is built too (a request says "ios": false to leave it out);
  cold=true|false                   whether the build starts from nothing, with no cached build products ("cold": true);
  ios_shards=N                      and
  ios_matrix={"shard":[1,...,N]}    how many jobs the iPhone app's build and tests are split into (ios_shard_total): the
                                    request's "ios_shards" when it has one, else one for each ios_ui_tests.TARGET_SHARD_SECONDS
                                    of the iPhone tests it asks for, at most ios_ui_tests.MAX_SHARDS (3); with one Mac shard and
                                    no size job (has_room), or interface tests to run (asks_interface_tests), one for each
                                    TARGET_SHARD_SECONDS_WITH_ROOM, at most MAX_SHARDS_WITH_ROOM (4), but for interface tests up to MAX_SHARDS_INTERFACE (5),
                                    and up to MAX_SHARDS_ASKED (11) when the request says how many;
  ios_size=true|false               whether the size job measures the iPhone app (the request says "ios_size": true, and
                                    builds the iPhone app at all);
  mac_size=true|false               whether the size job measures the Mac app ("mac_size": true);
  size=true|false                   whether the size job runs at all: either of the two. It takes one of the macOS jobs.
  list=true|false                   whether the request holds a list of parts (shared_list.py). Then its own jobs do everything, and
                                    none of the others runs:
  list_jobs=N                       and
  list_matrix={"shard":[1,...,N]}   how many jobs share the list;
  list_runner=xcode-27|ubuntu-24.04 the runner they ask for: Linux only for a list that tries nothing but the list itself.
The Mac chose N when it made the request (the "shards" key, from shard.shard_count); this clamps
it to 1..shard.MAX_SHARDS so that a request cannot ask for more jobs than the workflow allows, to what the iPhone jobs and the
size job leave of the 5 macOS jobs a free account runs at once, and treats a missing or odd value as 1. Two plans pass the 5,
and their jobs past it wait for a free slot (see main): interface tests in 4 iPhone jobs beside a size job, and interface tests
that need 5 iPhone jobs or more, which leave the Mac every shard it asked for.

It also says, in one sentence, how many of the iPhone's test classes the request runs ("4 of the iPhone's 419 test classes"; see
iphone_sentence): on the job's log, by way of stderr, and in the job's summary, the file $GITHUB_STEP_SUMMARY names. A request that
names one class runs that class alone, even beside "ios_ui": true, which is easily taken for the whole suite (TL93).

Usage: python3 -I -B Scripts/agents/plan_shards.py REQUEST_FILE >> "$GITHUB_OUTPUT"
"""
import json
import os
import sys
from pathlib import Path

# Importing these must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import ios_ui_tests  # noqa: E402
import shard  # noqa: E402
import shared_list  # noqa: E402


# How many macOS jobs a free account runs at once (GitHub's limit for a public repository). A job past it waits for a free one,
# so the Mac tests' shards and the iPhone jobs together stay within it: the jobs that wait start late and end last.
MACOS_JOBS_AT_ONCE = 5


def shard_total(request):
    """The request's shard count, clamped to 1..MAX_SHARDS; 1 when it is missing or not a whole number."""
    try:
        wanted = int(request.get("shards", 1))
    except (TypeError, ValueError):
        wanted = 1
    return max(1, min(shard.MAX_SHARDS, wanted))


def has_room(mac_wanted, size=False):
    """Whether macOS slots stand idle for the iPhone jobs: the Mac wants one shard (`mac_wanted`) and no size job runs
    (`size` false), so 4 iPhone jobs and the Mac's one make the 5 macOS jobs at once."""
    return mac_wanted == 1 and not size


def sizes_asked(request, ios_on):
    """(ios_size, mac_size): whether the size job measures the iPhone app, which `request` asks with "ios_size": true and
    which needs the iPhone app built at all (`ios_on`: the join adds its lines to the iPhone build's summary), and whether
    it measures the Mac app ("mac_size": true). Only a real true asks, as flag reads it."""
    return ios_on and flag(request, "ios_size", False) == "true", flag(request, "mac_size", False) == "true"


def asks_interface_tests(request, asked=None, *, counts=None):
    """Whether `request` runs any of the iPhone's interface tests (`asked`: the iPhone classes it asks for, and `counts`:
    ios_ui_tests.bundle_counts' reading, each when the caller has it already). Those begin only after the simulator's first
    minutes (SETTLE_MINUTES in run-ios-ui-tests.py) and must fit in what their job's step leaves after that, so their jobs
    are split as finely as when the Mac leaves room, and the Mac's shards take the slots that are left: a full suite's
    interface tests in three jobs needed 26 to 28 minutes each of the 28 the step leaves after the wait, and in four need
    19 to 22."""
    counts = ios_ui_tests.bundle_counts() if counts is None else counts
    asked = ios_ui_tests.wanted(request, counts=counts) if asked is None else asked
    interface = counts[ios_ui_tests.UI_BUNDLE]
    return any(shard.class_of(name) in interface for name in asked)


def ios_shard_total(request, room=False, asked=None, *, counts=None):
    """How many jobs the iPhone work is split into: the request's "ios_shards" when it holds a whole number; else what
    ios_ui_tests.shard_count says the iPhone tests it asks for need (1 when it asks for none, since the build alone is one
    job's work), one for each TARGET_SHARD_SECONDS, or the finer TARGET_SHARD_SECONDS_WITH_ROOM with room. There is room
    when `room` says the Mac leaves slots idle (has_room) or the request runs interface tests (asks_interface_tests).
    Either count is at most ios_ui_tests.MAX_SHARDS, or MAX_SHARDS_WITH_ROOM with room; for interface tests the planned one is
    at most MAX_SHARDS_INTERFACE, and the request's own MAX_SHARDS_ASKED. `asked` and `counts` are as asks_interface_tests
    takes them. Tests that the request repeats on purpose ("test_iterations") take their time once for each repeat, in no more
    jobs than there are classes, since the repeats of a class stay in one."""
    # One reading of the two bundles serves the choice of classes, the check for interface tests, and the estimate (Q67).
    counts = ios_ui_tests.bundle_counts() if counts is None else counts
    asked = ios_ui_tests.wanted(request, counts=counts) if asked is None else asked
    interface = asks_interface_tests(request, asked, counts=counts)
    room = room or interface
    most = ios_ui_tests.MAX_SHARDS_WITH_ROOM if room else ios_ui_tests.MAX_SHARDS
    wanted = request.get("ios_shards")
    asked_for = isinstance(wanted, int) and not isinstance(wanted, bool)
    # B70: with interface tests the jobs may leave the Mac none of the macOS slots, and those past the 5 a free account runs at
    # once wait for a free one, which is accepted: a job short of room is cut off at its step's limit.
    if interface:
        most = ios_ui_tests.MAX_SHARDS_ASKED if asked_for else ios_ui_tests.MAX_SHARDS_INTERFACE
    if asked_for:
        return max(1, min(most, wanted))
    target = ios_ui_tests.TARGET_SHARD_SECONDS_WITH_ROOM if room else ios_ui_tests.TARGET_SHARD_SECONDS
    repeats = ios_ui_tests.iterations_of(request)
    if repeats > 1:
        most, target = min(most, len(asked)), target / repeats
    return ios_ui_tests.shard_count(asked, most=most, target=target, counts=counts)


def flag(request, key, default):
    """The request's `key` as the word "true" or "false" that a workflow condition reads; `default` (a bool) when the
    key is missing. Only a real true or false counts: any other value (a string, a number) means `default`."""
    value = request.get(key, default)
    return "true" if (value if isinstance(value, bool) else default) else "false"


def iphone_sentence(asked, counts, jobs):
    """Says how many of the iPhone's test classes run: "This request runs 4 of the iPhone's 419 test classes, 1 of them only in
    part (2 interface, 2 unit), in 1 job." `asked` holds the classes and methods the request runs (ios_ui_tests.wanted), `counts`
    every class of the two bundles (ios_ui_tests.bundle_counts), and `jobs` how many jobs share them, 0 when the iPhone app is
    not built."""
    every = sum(len(classes) for classes in counts.values())
    if not jobs:
        return f"This request builds no iPhone app and runs none of the iPhone's {every} test classes."
    run = {shard.class_of(name) for name in asked}
    if not run:
        return f"This request builds the iPhone app and runs none of the iPhone's {every} test classes."
    # A class of which the request names methods only.
    partly = len(run - set(asked))
    interface = len(run & set(counts[ios_ui_tests.UI_BUNDLE]))
    amount = f"all {every} of the iPhone's test classes" if len(run) == every else f"{len(run)} of the iPhone's {every} test classes"
    return (f"This request runs {amount}{f', {partly} of them only in part' if partly else ''} ({interface} interface, "
            f"{len(run) - interface} unit), in {jobs} job{'' if jobs == 1 else 's'}.")


def say(sentence):
    """Writes `sentence` to stderr, since stdout is the step's outputs, and adds it to the job's summary on GitHub."""
    print(sentence, file=sys.stderr)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as file:
            file.write(sentence + "\n")


def main(argv):
    """Prints the output lines (see the module's docstring) for the request file named."""
    if len(argv) != 1:
        print("usage: plan_shards.py REQUEST_FILE", file=sys.stderr)
        return 2
    try:
        request = json.loads(Path(argv[0]).read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        print(f"plan_shards: cannot read the request {argv[0]}: {error}", file=sys.stderr)
        return 2
    request = request if isinstance(request, dict) else {}
    try:
        listed = shared_list.parts(request)
        list_jobs = shared_list.job_count(request, listed)
        # A part with a version of its own has that version's bench, which the sender has asked (github_run.check_bench).
        shared_list.check_voiceover([part for part in listed if not part.version])
    except ValueError as error:
        print(f"plan_shards: {error}", file=sys.stderr)
        return 2
    ios_on = flag(request, "ios", True) == "true" and not listed
    ios_size, mac_size = sizes_asked(request, ios_on)
    size = ios_size or mac_size
    mac_wanted = shard_total(request)
    counts = ios_ui_tests.bundle_counts()
    asked = ios_ui_tests.wanted(request, counts=counts)
    ios_count = ios_shard_total(request, has_room(mac_wanted, size), asked, counts=counts)
    # The iPhone jobs (when the request builds the iPhone app at all) and the size job take their share of the macOS jobs;
    # the Mac tests' shards take what is left, and at least one. Beside a size job the iPhone jobs get no fourth for room
    # alone (has_room), but interface tests keep theirs: in three jobs a full suite's interface runs did not fit their step
    # (see asks_interface_tests). Such a request with a size job is 6 macOS jobs, and one waits for the first to end.
    ios_jobs = ios_count if ios_on else 0
    taken = ios_jobs + (1 if size else 0)
    count = max(1, min(mac_wanted, MACOS_JOBS_AT_ONCE - taken))
    # Once the iPhone jobs alone fill the slots, jobs wait in line whatever the Mac does. Its whole suite in one shard
    # doesn't fit the 80 minutes its runner gives the tests, and that machine was lost with every result (train 1220-0559).
    if ios_jobs >= MACOS_JOBS_AT_ONCE:
        count = mac_wanted
    print(f"shards={count}")
    print("matrix=" + json.dumps({"shard": list(range(1, count + 1))}, separators=(",", ":")))
    # One line, with no raw newline (ASCII escapes), since $GITHUB_OUTPUT reads a line as one value.
    print("request=" + json.dumps(request, separators=(",", ":")))
    print(f"ios={'true' if ios_on else 'false'}")
    print(f"cold={flag(request, 'cold', False)}")
    print(f"ios_shards={ios_count}")
    print("ios_matrix=" + json.dumps({"shard": list(range(1, ios_count + 1))}, separators=(",", ":")))
    print(f"ios_size={'true' if ios_size else 'false'}")
    print(f"mac_size={'true' if mac_size else 'false'}")
    print(f"size={'true' if size else 'false'}")
    print(f"list={'true' if listed else 'false'}")
    print(f"list_jobs={list_jobs}")
    print("list_matrix=" + json.dumps({"shard": list(range(1, list_jobs + 1))}, separators=(",", ":")))
    print(f"list_runner={shared_list.runner_for(listed)}")
    say(shared_list.sentence(listed, list_jobs) if listed else iphone_sentence(asked, counts, ios_jobs))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
