#!/usr/bin/env python3
"""class_times.py: writes the file of test times that the shards are balanced by, from xcodebuild logs.

class-times.json is the Mac tests' (shard.py) and ios-class-times.json the iPhone's (ios_ui_tests.py). Each test class's own
suite line in a log ("Test Suite 'FooTests' passed at ...", then "Executed N tests ... in S (T) seconds") gives its time. Pass
logs of runs on the runner, since the shards should be balanced by what the runner takes, not what this Mac takes: the merged
`run.log` of a `test-build-results` artifact, or the `ios-ui.log` of an iPhone job's artifact.

With several logs (the jobs of one run, or several runs) a class's time is the mean of the logs that hold it whole: a log in
which it ran fewer tests than in another, because the request named some of its tests or because it has grown since, does not
count. The same class can take twice as long in one run as in another on the runner, so more runs make a fairer division.

A unit test class under half a second is left out of the file (the readers count a class they do not know by a small default).
An interface test class is always kept: an unknown one counts as 25 seconds a test, and one whose tests are all skipped on the
simulator takes none.

Usage: python3 -I -B Scripts/agents/class_times.py LOG [LOG ...] [OUT_FILE.json]
Without a last argument that ends in .json the times are printed as JSON. Python 3 standard library only.
"""
import json
import re
import sys
from pathlib import Path
from statistics import fmean
from typing import NamedTuple

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True

# A class's suite line, and the Executed line that follows it.
SUITE = re.compile(r"^Test Suite '([A-Za-z0-9_]+)' (?:passed|failed) at ")
EXECUTED = re.compile(r"Executed (\d+) tests?, with (?:(\d+) tests? skipped and )?(\d+) failures? .* in ([\d.]+) \(([\d.]+)\) seconds")
# The start of a test bundle's suite, which says whose classes follow, and the bundle of the iPhone's interface tests.
BUNDLE = re.compile(r"^Test Suite '([A-Za-z0-9_]+)\.xctest' started at ")
INTERFACE_BUNDLE = "TextMouthiOSUITests"
# The suites of the run and of the test bundles (the hosted one and, since TL43, the host-free one) are not classes.
NOT_CLASSES = {"All", "Selected", "TextMouthProductionTests", "TextMouthModuleTests"}
# A unit test class faster than this is left out of the file.
MINIMUM_SECONDS = 0.5


class ClassRun(NamedTuple):
    """One run of a test class: how many tests it held, how long it took, and whether it is an interface test class. Ordered by
    the first two, so that the greatest of several runs is the most complete, and of those the longest."""
    tests: int
    seconds: float
    interface: bool


def class_runs(log_text):
    """{class name: ClassRun} from the text of a log: each class's suite line followed by its Executed line. Of a class that
    appears twice (the host restarted and ran it again, or one test had its second try) the most complete run counts."""
    runs = {}
    pending, interface = None, False
    for line in log_text.splitlines():
        bundle = BUNDLE.match(line)
        if bundle:
            interface = bundle.group(1) == INTERFACE_BUNDLE
        match = SUITE.match(line)
        if match:
            pending = match.group(1)
            continue
        if pending:
            executed = EXECUTED.search(line)
            if executed and pending not in NOT_CLASSES:
                run = ClassRun(int(executed.group(1)), float(executed.group(5)), interface)
                runs[pending] = max(run, runs.get(pending, run))
            pending = None
    return runs


def joined_runs(logs):
    """{class name: ClassRun} from the class_runs of several logs: each class's mean time over the logs in which it ran the most
    tests."""
    found = {}
    for runs in logs:
        for name, run in runs.items():
            found.setdefault(name, []).append(run)
    joined = {}
    for name, runs in found.items():
        most = max(run.tests for run in runs)
        whole = [run for run in runs if run.tests == most]
        joined[name] = ClassRun(most, fmean(run.seconds for run in whole), whole[0].interface)
    return joined


def main(argv):
    """Reads the logs, and writes or prints the times."""
    out = argv[-1] if argv and argv[-1].endswith(".json") else None
    logs = argv[:-1] if out else argv
    if not logs:
        print("usage: class_times.py LOG [LOG ...] [OUT_FILE.json]", file=sys.stderr)
        return 2
    try:
        runs = joined_runs(class_runs(Path(log).read_text(encoding="utf-8", errors="replace")) for log in logs)
    except OSError as error:
        print(f"class_times: cannot read a log: {error}", file=sys.stderr)
        return 2
    kept = {name: round(run.seconds, 1) for name, run in sorted(runs.items())
            if run.interface or run.seconds >= MINIMUM_SECONDS}
    text = json.dumps(kept, indent=0) + "\n"
    if out:
        Path(out).write_text(text, encoding="utf-8")
        print(f"class_times: {len(kept)} classes of {len(runs)} in the logs, {sum(kept.values()):.0f} seconds, written to {out}")
    else:
        print(text, end="")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
