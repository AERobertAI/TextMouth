"""Read the Mac runner's summary and the underlying xcodebuild log without a checkout or a build."""
import os
import re
import sys
from pathlib import Path

# These siblings also run in an unpacked copy of a part's version.
sys.dont_write_bytecode = True
import app_log_lines  # noqa: E402
import test_bundles  # noqa: E402
import test_tries  # noqa: E402

# Minutes of silence after the final suite before the watchdog may stop xcodebuild.
HUNG_AFTER_TESTS_MINUTES = 3


def log_tail(log):
    """Return the byte count and the last 4 KiB without reading a growing log in full."""
    with open(log, "rb") as handle:
        size = handle.seek(0, os.SEEK_END)
        handle.seek(max(0, size - 4096))
        return size, handle.read().decode("utf-8", "replace")


def tests_have_ended(log):
    """Whether a run's log ends with its last test suite's summary, so that all
    its results are already written and only xcodebuild's own wrapping up is left.

    A run of several test bundles (TL43) starts the next bundle's root suite after
    one bundle's summary, and the bundle after it may be quiet in a long test: the
    summary must be the tail's last suite line, with no suite started after it."""
    _, tail = log_tail(log)
    summaries = list(re.finditer(r"Test Suite '(Selected tests|All tests)' (passed|failed) at", tail))
    return bool(summaries) and re.search(r"Test Suite '[^']*' started at", tail[summaries[-1].end():]) is None


def tests_all_passed(log):
    """Check all bundles and the last try of each test, even if xcodebuild stopped before its verdict.

    A restarted host or an incomplete bundle can hide behind a passing last suite. A retry can do the
    opposite, leaving a failed suite line despite a later pass. Rejoin lines split by the app's log
    before reading the results, since even the last pass can be split (TL71)."""
    text = app_log_lines.rejoin(Path(log).read_text(encoding="utf-8", errors="replace"))
    if "Restarting after unexpected exit, crash, or test timeout" in text:
        return False
    lines = text.splitlines()
    if "** TEST SUCCEEDED **" not in text[-4096:] and test_bundles.unfinished(lines):
        return False
    bundle_failed = test_bundles.any_failed(test_bundles.bundle_totals(lines))
    if not bundle_failed and re.search(r"Test Suite '(Selected tests|All tests)' passed at", text[-4096:]) is not None:
        return True
    if not test_tries.has_retries(text) or (test_tries.last_suite_verdict(text) != "failed" and not bundle_failed):
        return False
    found = test_tries.outcomes(text)
    return bool(found) and all(outcome.result != "failed" for outcome in found.values())


def summarize(output):
    """Verdict, Executed line, failures, compile errors and crash flag. The Executed line is the last line
    that begins with "Executed ", as run-area.py and merge_shards.py print it, or "no tests ran" when there is none."""
    lines = [line.strip() for line in output.splitlines()]
    # A failing test's name may itself contain "Executed". Only the leading word counts (TL40).
    executed = next((line for line in reversed(lines) if line.startswith("Executed ")), "no tests ran")
    failures = [line for line in lines if test_tries.FAILED_TEST.fullmatch(line)]
    errors = [line for line in lines if line.startswith("ERROR ")]
    crashed = any(line.startswith("CRASH") for line in lines)
    verdict = "PASSED" if lines and lines[-1].startswith("PASSED") else "FAILED"
    return verdict, executed, failures, errors, crashed
