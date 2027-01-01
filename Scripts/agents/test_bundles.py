"""test_bundles.py: each test bundle's own result in an xcodebuild log, for a run of more than one bundle (TL43).

The Mac has two test bundles: the hosted one, TextMouthProductionTests, whose tests run inside the app, and the
host-free one of the modules' tests, TextMouthModuleTests. xcodebuild runs each bundle in a process of its own, under
a root suite of its own ("Selected tests", or "All tests" for a scheme's whole test action), and closes each with that
bundle's Executed line; it prints no Executed line for the run as a whole. Measured with Xcode 27.2 on
December 4, 2026, on a scratch package of two test bundles:

    Test Suite 'Selected tests' started at ...
    Test Suite 'ModuleTests.xctest' started at ...
    ...
    Test Suite 'ModuleTests.xctest' passed at ...
         Executed 2 tests, with 0 failures (0 unexpected) in 0.003 (0.003) seconds
    Test Suite 'Selected tests' passed at ...
         Executed 2 tests, with 0 failures (0 unexpected) in 0.003 (0.004) seconds
    Test Suite 'Selected tests' started at ...
    Test Suite 'HostedTests.xctest' started at ...
    ...
    Test Suite 'Selected tests' failed at ...
         Executed 5 tests, with 1 test skipped and 3 failures (0 unexpected) in 0.420 (0.422) seconds
    ** TEST FAILED **

So in a log of two bundles the last Executed line counts the last bundle alone, and the last suite's verdict says
nothing of the first bundle. This module reads each bundle's own suite line instead. A test host that restarts prints
its bundle's suite again, and the last one of each bundle counts, as the last Executed line counts in a log of one
bundle. Python 3 standard library only; importing it leaves no __pycache__ folder.
"""
import re
import sys
from collections import namedtuple

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True

# A bundle's own suite line ("Test Suite 'TextMouthModuleTests.xctest' passed at ..."): the bundle and its verdict.
BUNDLE_SUITE = re.compile(r"Test Suite '(\w+)\.xctest' (passed|failed) at ")
# A bundle's own suite starting ("Test Suite 'TextMouthModuleTests.xctest' started at ..."): the bundle.
BUNDLE_STARTED = re.compile(r"Test Suite '(\w+)\.xctest' started at ")
# Any suite line: the end of the search for the Executed line that belongs to a bundle's suite line.
ANY_SUITE = re.compile(r"Test Suite '")
# An Executed line's numbers, in xcodebuild's words (a single test or failure is singular, and "skipped" only when some were).
EXECUTED = re.compile(r"Executed (\d+) tests?, with (?:(\d+) tests? skipped and )?(\d+) failures?"
                      r"(?: \((\d+) unexpected\))?(?: in ([\d.]+) \(([\d.]+)\) seconds)?")
# What merge_shards.py writes on the closing suite line of a log joined from shards: that log's last Executed line is
# already the run's whole count, taken from every shard's Test Case lines.
MERGED_FROM_SHARDS = "(merged from "

# One bundle's result: its last suite verdict ("passed" or "failed") and the numbers of the Executed line under it.
Totals = namedtuple("Totals", "verdict tests skipped failures unexpected seconds wall")


def bundle_totals(lines):
    """{bundle: Totals} for each bundle whose suite ended in a log's `lines` (any iterable of its lines, such as
    `text.splitlines()`), in the order the bundles first ended. A bundle's last suite line counts. A suite line with no
    Executed line before the next suite line counts zeros."""
    found = {}
    pending = None  # (bundle, verdict) of a suite line still waiting for its Executed line
    for line in lines:
        suite = BUNDLE_SUITE.search(line)
        if suite:
            if pending:
                found[pending[0]] = Totals(pending[1], 0, 0, 0, 0, 0.0, 0.0)
            pending = suite.groups()
            continue
        if not pending:
            continue
        executed = EXECUTED.search(line)
        if executed:
            tests, skipped, failures, unexpected, seconds, wall = executed.groups()
            found[pending[0]] = Totals(pending[1], int(tests), int(skipped or 0), int(failures), int(unexpected or 0),
                                       float(seconds or 0), float(wall or 0))
            pending = None
        elif ANY_SUITE.search(line):
            found[pending[0]] = Totals(pending[1], 0, 0, 0, 0, 0.0, 0.0)
            pending = None
    if pending:
        found[pending[0]] = Totals(pending[1], 0, 0, 0, 0, 0.0, 0.0)
    return found


def unfinished(lines):
    """The bundles, sorted, whose suite started in a log's `lines` more often than it ended: the log ends inside them,
    as the log of a run stopped while their tests ran does. A log joined from shards holds each shard's suites one after
    another, so a count, not the last suite line, finds a shard stopped inside a bundle that a later shard ended. A test
    host that restarted leaves its first launch's suite unended too (tests_all_passed fails such a log before it asks)."""
    left = {}
    for line in lines:
        started = BUNDLE_STARTED.search(line)
        if started:
            left[started.group(1)] = left.get(started.group(1), 0) + 1
            continue
        ended = BUNDLE_SUITE.search(line)
        if ended:
            # Never below zero, so that a start line lost in the app's own output cannot hide a later bundle's.
            left[ended.group(1)] = max(0, left.get(ended.group(1), 0) - 1)
    return sorted(bundle for bundle, count in left.items() if count)


def never_ended(lines, bundles):
    """Those of `bundles`, the names a run has to go through, with no suite that ended in a log's `lines`. `unfinished` can't
    see a bundle that the run was stopped before: it has left no line at all (TL146)."""
    ended = {suite.group(1) for suite in map(BUNDLE_SUITE.search, lines) if suite}
    return [bundle for bundle in bundles if bundle not in ended]


def run_line(totals):
    """The Executed line of a run of the bundles in `totals` (from bundle_totals): their counts and times added up, in
    the words testkit.py and merge_shards.py write a run's line in."""
    tests = sum(t.tests for t in totals.values())
    skipped = sum(t.skipped for t in totals.values())
    failures = sum(t.failures for t in totals.values())
    unexpected = sum(t.unexpected for t in totals.values())
    seconds = sum(t.seconds for t in totals.values())
    wall = sum(t.wall for t in totals.values())
    return (f"Executed {tests} tests, with {skipped} tests skipped and {failures} failures ({unexpected} unexpected) "
            f"in {seconds:.3f} ({wall:.3f}) seconds")


def several(totals):
    """Whether `totals` (from bundle_totals) holds more than one bundle, so that no single Executed line is the run's."""
    return len(totals) > 1


def any_failed(totals):
    """Whether a bundle's last suite in `totals` (from bundle_totals) failed."""
    return any(t.verdict == "failed" for t in totals.values())


def adds_up(totals, tail):
    """Whether a log's run line must add up its bundles' lines: it holds several bundles (`totals`, from bundle_totals)
    and is not joined from shards, whose closing line, at the end of its `tail`, is already the run's whole count."""
    return several(totals) and MERGED_FROM_SHARDS not in tail


def run_executed_line(lines, last_line):
    """The run's Executed line in a log: the bundles' lines added up when the log's `lines` hold several bundles of one
    xcodebuild run, and otherwise `last_line`, the log's last Executed line as its reader found it (None when there is
    none), so that a log of one bundle reads exactly as it did before there were two."""
    lines = list(lines)
    totals = bundle_totals(lines)
    tail = "\n".join(lines[-20:])
    return run_line(totals) if adds_up(totals, tail) else last_line
