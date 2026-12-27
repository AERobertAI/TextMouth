"""app_log_lines.py: the app's own log lines in an xcodebuild log, and the test lines they cut in two.

The app under test prints its own log lines, such as "2026-12-05 20:12:24.782009+0000 TextMouth[17934:61462]
[VoiceDBClient] Error fetching voices: ...": a time stamp with its zone, the process, [pid:tid], and its words. They go
into the same output as XCTest's lines, and the two can meet in the middle of a line:

- train 1205-1453's iPhone log read "Tes", a whole [VoiceDBClient] line, and then "t Case '-[...]' passed (0.025
  seconds).", so a passed test was called unfinished and the train failed (TL48);
- train 1213-1651's Mac log read "Test Case '-[TextMouthPro", a whole FigAirPlay line, and then "ductionTests.
  WindowFocusPolicyTests testEmptyBookmarkControlHasInteractiveFocusMetadata]' passed", so a passed test went uncounted;
- train 1205-0306's Mac log had three app lines inside one test's name, one of them cut in two by the next;
- train 1213-0236's Mac log had app lines cut by other app lines inside their time stamp and inside their [pid:tid],
  each finished several lines later.

`rejoin` puts such lines back together. It moves each app line that begins in the middle of another line to the front
of that line, which then reads whole. It deletes nothing: an app line keeps its words, a test's line that landed inside
an app line is still there for a reader that searches for it, and a line nothing cut is left as it is. So every reader
that judges a run's tests reads the log through `rejoin` first: testkit.py (the Mac's summary), merge_shards.py (the
shards' counts), run-ios-ui-tests.py (the iPhone's summary), test_results.py and run_suite.py (a retried run's last
results), and test-logs.py (slowest and flaky reports, TL78).

It also mends lines cut by Xcode's Thread Performance Checker or Main Thread Checker warning and backtrace (which have
no time stamp, seen cutting an iPhone test's STARTED line in train 1213-0012, TL78) or by a message of the Objective-C
runtime ("objc[67028]: Class ... is implemented in both ...", no time stamp either, TL106), and emits whole XCTest lines
ahead of a held app-line start so anchored readers (_EXECUTED, _TEST_ERROR) never lose them (TL78). What it still cannot
mend: a line cut by arbitrary timestamp-less text with no recognizable prefix (such as the app's own `print` lines).

Python 3 standard library only; importing it leaves no __pycache__ folder.
"""
import re
import sys

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True

# One of the app's own log lines, whole: its time stamp with the zone, the process (whose name may hold spaces), and
# [pid:tid] with a space after it, then its words to its end of line. A line whose time stamp or [pid:tid] another line
# cut into does not match until a pass of `rejoin` has put it back together.
_APP_LOG_LINE_SRC = r"\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+[+-]\d{4} [^\[\n]+\[\d+:[0-9a-fx]+\] [^\n]*\n"
APP_LOG_LINE = re.compile(_APP_LOG_LINE_SRC)
# Thread Performance Checker or Main Thread Checker warning with its optional PID/TID and backtrace (no time stamp;
# seen cutting a STARTED line in train 1213-0012, TL78).
_CHECKER_BLOCK_SRC = (
    r"(?:Thread Performance Checker|Main Thread Checker): [^\n]*\n"
    r"(?:PID: \d+, TID: \d+\n)?"
    r"(?:Backtrace\n={3,}\n(?:\d+[ \t]+\S+[ \t]+0x[0-9a-fA-F]+[^\n]*\n)*)?"
)
# A message of the Objective-C runtime, whole: its name, the process's [pid], and its words to its end of line (TL106).
_RUNTIME_LINE_SRC = r"objc\[\d+\]: [^\n]*\n"
# An app log line, a runtime checker block, or a runtime's message, which can land mid-line and split a test line.
INTRUDING = re.compile(f"(?:{_APP_LOG_LINE_SRC}|{_CHECKER_BLOCK_SRC}|{_RUNTIME_LINE_SRC})")

# The most passes `rejoin` makes. One pass mends every line that whole app lines cut; a line cut by an app line that was
# itself cut needs a second, and a third finds nothing left to move: the 31 train logs kept from December 13 to 17, 2026
# needed 3 passes at most. The limit is a guess with room to spare, so that no log can keep the reader going.
MAX_PASSES = 10


# The beginning of an app log line (its date stamp, even if the time or [pid:tid] was cut off).
APP_LINE_START = re.compile(r"\d{4}-\d\d-\d\d(?: |$)")
# Prefixes of XCTest and compiler diagnostic lines that must stay at column 0 for anchored readers
# such as testkit.py's _EXECUTED, _TEST_ERROR, and _COMPILE_ERROR (TL78).
_XCTEST_PREFIX = (
    r"(?:[ \t]*Executed \d+ tests?,"
    r"|Test (?:Case|Suite) '"
    r"|/.+?:\d+(?::\d+)?: (?:fatal )?error: "
    r"|\*\* TEST (?:EXECUTE )?(?:SUCCEEDED|FAILED) \*\*"
    r"|Failing tests:)"
)
XCTEST_START = re.compile(_XCTEST_PREFIX)
XCTEST_LINE = re.compile(_XCTEST_PREFIX + r"[^\n]*\n")


def _skip_xctest_lines(pieces, held, following):
    """When `held` is an app line's start waiting for its end, move any whole XCTest lines at the front of
    `following` into `pieces` ahead of `held`, so `held` is never glued onto the front of an XCTest line.
    Returns the remaining tail of `following`."""
    if not held or not APP_LINE_START.match("".join(held)):
        return following
    pos = 0
    while match := XCTEST_LINE.match(following, pos):
        pieces.append(match.group())
        pos = match.end()
    return following[pos:]


def _moved_once(text):
    """One pass of `rejoin`: (the text with each app line that begins after the start of its line moved to the front of
    that line, whether any was moved). The text of the line it landed in waits until that line's end of line comes, so
    two app lines in one line both go to its front, in the order they came, and the line's own text follows them. An
    app line's start never lands in front of a whole XCTest line: those lines are emitted first so anchored readers
    still see them at column 0."""
    pieces, held, end, moved = [], [], 0, False
    for intruding in INTRUDING.finditer(text):
        # The text since the last intruding block: whole lines up to its last end of line, then the start of the line
        # this block landed in (empty when it begins its line).
        whole, newline, start = text[end:intruding.start()].rpartition("\n")
        if newline:
            tail = _skip_xctest_lines(pieces, held, whole + newline)
            if tail:
                pieces += held + [tail]
                held = []
            elif held and start and XCTEST_START.match(start):
                # Every line before `start` was a whole XCTest line and `start` begins another one, so `held` has
                # no continuation here; end it on its own line so it cannot glue onto `start`.
                pieces += held + ["\n"]
                held = []
        held.append(start)
        moved = moved or bool(start)
        pieces.append(intruding.group())
        end = intruding.end()
    tail = _skip_xctest_lines(pieces, held, text[end:])
    return "".join(pieces + held + [tail]), moved


def rejoin(text):
    """`text`, an xcodebuild log, with every line that the app's own log lines cut in two put back together (see the
    module's comment). A text no app line cut is returned as it is."""
    for _ in range(MAX_PASSES):
        text, moved = _moved_once(text)
        if not moved:
            break
    return text
