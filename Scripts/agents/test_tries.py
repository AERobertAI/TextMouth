"""test_tries.py: a test's tries, read from an xcodebuild log run with `-retry-tests-on-failure`.

With retries, xcodebuild runs a failing test again (up to the -test-iterations count) and the run
passes when a later try passes. A log from a real run (November 15, 2026) holds:

- each try as `Test Case '-[Module.Class test]' started (Iteration 2 of 3).` and then its own
  `passed|failed|skipped (0.001 seconds).` line, a failed try with its `error:` line before it;
- Suite lines `Test Suite 'Selected tests' failed at ...` even when every test finally passed,
  though the run's verdict, `** TEST SUCCEEDED **` (or `TEST EXECUTE SUCCEEDED`), is right;
- an `Executed N tests, with F failures (0 unexpected)` line that counts every try (a test that
  failed once and passed on try 2 adds one test and one failure) and so cannot be believed;
- a crashed test is not tried again: the host restarts and goes on with the next test.

So the Test Case lines are the count to trust: a test's last result is its outcome. A run given
`-test-iterations N` with no retry (a request's "test_iterations") runs every test N times instead, and
there every try counts (see outcomes). Python 3 standard library only, and importing it leaves no
__pycache__ folder.
"""
import re
import sys
from collections import namedtuple

sys.dont_write_bytecode = True

# One result line, wherever it starts on its line (the app's own log lines can land before it).
CASE = r"Test Case '-\[(?:[\w.]+\.)?(\w+) (\w+)\]' "
RESULT = re.compile(CASE + r"(passed|failed|skipped) \(")
# XCTest can stop a try without printing any ordinary result (TL41). The third group is the allowance ("2 minutes"),
# which xcodebuild gives in whole minutes; the line goes on with ". The test may have hung; ...". It may be empty, in a
# last line the log's end cut short, which still names the test.
TIMED_OUT = re.compile(CASE + r"exceeded execution time allowance of ([^.\n]*)")
# A skip: "<path>:<line>: -[Module.Class test] : Test skipped - <why>", with the class, the test and why.
SKIP_LINE = re.compile(r"^(?:\S.*?):\d+: -\[(?:[A-Za-z0-9_]+\.)?([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\] : Test skipped - (.*)$", re.M)
# The line that starts a try, with the try's number and the most tries a retrying run allows.
STARTED = re.compile(CASE + r"started \(Iteration (\d+) of (\d+)\)")
# A failed assertion, printed while its try runs, before the try's result: "<path>:<line>: error: -[Module.Class test] :
# <message>". It shows that a try whose result line is lost had failed.
ASSERTION = re.compile(r"error: -\[(?:[\w.]+\.)?(\w+) (\w+)\] : ")
# The lines the try reader reads. Each is found wherever it stands, not once a line: two can share a line (TL71: a
# result glued to the next try's STARTED line, a time allowance glued to its own late "passed").
_READ = (STARTED, RESULT, TIMED_OUT, ASSERTION)

# The command each xcodebuild run was given, which it prints as its run begins: "Command line invocation:" and, on the
# next line, indented, the command (every train's log, December 2026). Two of its settings say how the tries are read:
# how many times a test may run, and whether only a failed test runs again (a retry run, the Mac's every run) rather
# than every test, every time (an iteration run, a request's "test_iterations", to hunt a flaky test).
INVOCATION = re.compile(r"^Command line invocation:\n[ \t]+(\S[^\n]*)", re.M)
# The actions that run tests. A command that only builds says nothing of how they run (runner_mac_ui.py builds the app first).
TEST_ACTION = re.compile(r"(?<!\S)test(-without-building)?(?!\S)")
ITERATIONS_SETTING = re.compile(r"(?<!\S)-test-iterations\s+(\d+)")
RETRY_SETTING = re.compile(r"(?<!\S)-retry-tests-on-failure(?!\S)")
# The fewest and the most times a request may ask for every test to run.
FEWEST_ITERATIONS, MOST_ITERATIONS = 2, 100


def iterations_of(request):
    """How many times `request`'s "test_iterations" asks each test to run: FEWEST_ITERATIONS to MOST_ITERATIONS, or 1 for none and
    for any other value. A shared list refuses a part with such a value (`shared_list.read_part`, TL149)."""
    count = request.get("test_iterations") if isinstance(request, dict) else None
    if isinstance(count, bool) or not isinstance(count, int) or not FEWEST_ITERATIONS <= count <= MOST_ITERATIONS:
        return 1
    return count


# A summary names a failed test even when XCTest gave no source location (a timeout, TL41).
# The iPhone can add its bundle. Requiring Class.test excludes the closing "FAILED in 5 seconds".
FAILED_TEST = re.compile(r"FAILED (\w+)\.(\w+)(?: \(\w+\))?(?: at .*)?")

# A test's outcome: its name as Class.test, its outcome, how many tries it had, the most tries allowed (0 when
# the log never said), every try's result in order (a try whose result line is unreadable is "failed"), how many
# of those were unreadable, whether the run was a deliberate iteration run (`-test-iterations N` with no retry), and
# how many of its tries started and never ended (no result, no failed assertion, no later try after them: see outcomes).
Outcome = namedtuple("Outcome", "name result tries allowed results unread iterated unfinished",
                     defaults=((), 0, False, 0))


class _Try:
    """One try of a test while the log is read: its result ("passed", "failed" or "skipped"; None while it runs), and
    whether an assertion failed in it."""

    __slots__ = ("result", "asserted")

    def __init__(self, result=None):
        self.result, self.asserted = result, False


def iterations_asked(text):
    """Whether the log's xcodebuild runs of tests repeated every test on purpose, as their own commands say (INVOCATION):
    True when each was given `-test-iterations N` (N above 1) with no `-retry-tests-on-failure`, False when each retries a
    failed test or repeats nothing, and None when the log holds no such command, or commands that disagree."""
    asked = {_iterates(command) for command in INVOCATION.findall(text) if TEST_ACTION.search(command)}
    return asked.pop() if len(asked) == 1 else None


def _iterates(command):
    """Whether one xcodebuild command runs every test more than once (see iterations_asked)."""
    count = ITERATIONS_SETTING.search(command)
    return bool(count) and int(count.group(1)) > 1 and not RETRY_SETTING.search(command)


def _events(text):
    """Every start, result, time allowance and assertion in the log (_READ), as matches in the order they stand."""
    return sorted((match for pattern in _READ for match in pattern.finditer(text)), key=lambda match: match.start())


def outcomes(text, iterations=None, unfinished_failed=False):
    """{Class.test: Outcome} from a log's text, in the order each test first appeared. Every caller passes the text
    through app_log_lines.rejoin first, so that a line the app's own log lines cut in two still counts (TL71).

    Tries are counted by the STARTED lines' Iteration numbers as well as the result lines, because a log splice can
    cut lines out (train 1212-0856 lost the front of a failed try's result line but kept `started (Iteration 2 of
    3)`). A STARTED line numbered k says the test had k - 1 tries before it, so each of those the log shows no
    result for counts as failed, and as unread, which the summary's line says: a retry run only goes on to another
    try after a failure, and an iteration run's unread try is not taken for a pass. That holds when the earlier
    try's STARTED line is lost as well as its result. A test's last try, which no later try follows, counts as failed
    when its result is lost and an assertion failed in it. With no assertion it is unfinished (the Outcome counts it):
    nothing says how it ended, a crash, which is not tried again, or a pass whose line was cut. It stays out of the
    tries, as the Mac's summary has it, which names a crash on its own line; with `unfinished_failed` it is a failed try,
    as the iPhone's runner has it, which names a test that started and never ended as failed in every run.

    In a deliberate iteration run, every test runs N times and none is retried: a test's outcome is failed if any try
    failed, so a later pass hides nothing. Whether the run was one is its own setting: `iterations` (True or False)
    when the caller knows it (the iPhone's runner, from its request), else the commands the log holds
    (iterations_asked). Only a log with neither falls back on the order of its tries, and calls the run an iteration
    run when some test started try 2 or later straight after a pass (a retry never does). The pass must be the try
    before, in the same run of that test: a pass from an earlier appearance of the name, before a try whose result was
    cut, would turn a retry run into an iteration run and hide every retry. The order cannot tell an iteration run
    whose every try after the first followed a failure: [failed, passed] of 2 read as a retry (TL71).
    """
    if iterations is None:
        iterations = iterations_asked(text)
    by_order = iterations is None
    # Each test's tries (_Try), in the order the tests first appeared. `fresh` is how many tries a test had when its
    # newest Iteration 1 started: a log can hold a test twice (two shards' logs joined, a bundle run again), and a
    # try's number counts from that start.
    tries, allowed, unread, fresh, iterated = {}, {}, {}, {}, False
    # How many of each test's tries started and never ended (see above).
    cut = {}
    timed_out = set()

    def lost(attempt, name):
        """Ends a try whose result line the log lost: it counts as failed, and as unread."""
        attempt.result = "failed"
        unread[name] = unread.get(name, 0) + 1

    def unfinished(runs, name):
        """Ends the last try of `runs`, which started and has no result, with no later try after it (see above)."""
        if runs[-1].asserted:
            lost(runs[-1], name)
            return
        cut[name] = cut.get(name, 0) + 1
        if unfinished_failed:
            runs[-1].result = "failed"
        else:
            runs.pop()

    for found in _events(text):
        name = f"{found.group(1)}.{found.group(2)}"
        runs = tries.setdefault(name, [])
        running = runs[-1] if runs and runs[-1].result is None else None
        if found.re is STARTED:
            number = int(found.group(3))
            timed_out.discard(name)
            allowed[name] = int(found.group(4))
            if number == 1:
                # A try numbered 1 follows nothing: a start before it that showed no result was a crash, which is not
                # tried again (or it is the same test in another shard's log, joined on).
                if running:
                    unfinished(runs, name)
                fresh[name] = len(runs)
            else:
                # The try before this one ended, since this one began: with no result, its line was lost.
                if running:
                    lost(running, name)
                missing = fresh.get(name, 0) + number - 1 - len(runs)
                for _ in range(missing):  # earlier tries the log shows nothing of: both their lines were lost
                    runs.append(_Try())
                    lost(runs[-1], name)
                if missing <= 0 and by_order and runs[-1].result == "passed":
                    # Every earlier try is read and the last one passed: xcodebuild retries only after a failure.
                    iterated = True
            runs.append(_Try())
        elif found.re is ASSERTION:
            if running:
                running.asserted = True
        elif name not in timed_out:
            # The timeout decides this try even if the test eventually prints "passed" (as on the iPhone, TL38). A late
            # result is neither another try nor a reason to undo the failure.
            result = found.group(3) if found.re is RESULT else "failed"
            if found.re is TIMED_OUT:
                timed_out.add(name)
            if running:
                running.result = result
            else:
                runs.append(_Try(result))
    for name, runs in tries.items():
        if runs and runs[-1].result is None:
            unfinished(runs, name)
    # A test whose only evidence is one STARTED line (a crash: it is not tried again) has no result and stays out, unless
    # `unfinished_failed` made that try a failure.
    read = {name: tuple(attempt.result for attempt in runs) for name, runs in tries.items() if runs}
    iterated = iterated if by_order else iterations
    return {name: Outcome(name, _outcome_of(results, iterated), len(results), allowed.get(name, 0), results,
                          unread.get(name, 0), iterated, cut.get(name, 0))
            for name, results in read.items()}


def _outcome_of(tries, iterated):
    """A retried test's outcome is its last result; an iterated test's is failed if any try failed."""
    return "failed" if iterated and "failed" in tries else tries[-1]


def is_iteration_run(found):
    """Whether the Outcomes (from `outcomes`) come from a deliberate iteration run."""
    return any(o.iterated for o in found.values())


def retried(found):
    """The Outcomes (from `outcomes`) of tests that failed a try and did not fail in the end, in order: a pass on a
    later try, or a skip (TL71: [failed, skipped] under TEST SUCCEEDED named no test). A test that passed each time
    the log holds it was never retried. An iteration run has none."""
    return [o for o in found.values() if not o.iterated and o.result != "failed" and "failed" in o.results[:-1]]


def _unread_words(count):
    """How a summary line says that `count` tries (one or more) had no readable result line, so were counted as failed."""
    tries = "1 failed try's result line" if count == 1 else f"{count} failed tries' result lines"
    return f"{tries} unreadable, counted as failed"


def retried_line(outcome):
    """The line a summary gives a test that failed a try and then passed or skipped (`retried`); it says when a try's
    result was unreadable."""
    of = f" of {outcome.allowed}" if outcome.allowed else ""
    note = f" ({_unread_words(outcome.unread)})" if outcome.unread else ""
    return f"RETRIED {outcome.name} {outcome.result} on try {outcome.tries}{of}{note}"


def split_retried(lines):
    """Splits RETRIED summary lines into (passed_on_retry, skipped_on_retry) so each gets its own heading (TL78)."""
    passed, skipped = [], []
    for line in lines:
        (skipped if " skipped on try " in line else passed).append(line)
    return passed, skipped


def iterated_line(found):
    """The one line that tells a summary's reader the run was a deliberate iteration run, not a retry run, or
    None when it was not: how many tests, the most iterations asked (or, where no STARTED line said, the most tries
    a test had), how many tries failed, and how many of those had no readable result line."""
    if not is_iteration_run(found):
        return None
    tries = sum(o.tries for o in found.values())
    failed = sum(o.results.count("failed") for o in found.values())
    most = max(o.allowed or o.tries for o in found.values())
    unread = sum(o.unread for o in found.values())
    note = f"; {_unread_words(unread)}" if unread else ""
    return f"ITERATIONS {len(found)} tests ran up to {most} times each ({tries} tries, {failed} failed{note}); not retries"


def counts(found):
    """(tests, skipped, failures) of the final outcomes, or None when the log has no results. An iteration run
    counts every try, as xcodebuild's own Executed line does, so a failed iteration is a failure."""
    if not found:
        return None
    if is_iteration_run(found):
        results = [r for o in found.values() for r in o.results]
    else:
        results = [o.result for o in found.values()]
    return len(results), results.count("skipped"), results.count("failed")


def has_retries(text):
    """Whether the log was made by a run that retries (its tests start with an Iteration)."""
    return STARTED.search(text) is not None


def last_suite_verdict(text):
    """'passed' or 'failed' from the last `Test Suite 'Selected tests'|'All tests'` line, or None."""
    verdicts = re.findall(r"Test Suite '(?:Selected tests|All tests)' (passed|failed) at", text)
    return verdicts[-1] if verdicts else None
