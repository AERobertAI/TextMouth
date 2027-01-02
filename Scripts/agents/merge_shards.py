#!/usr/bin/env python3
"""merge_shards.py: joins the results of the parallel shard jobs into the one result the Mac reads.

Each shard job of the workflow uploads an artifact `shard-results-N` holding run-on-runner.py's four
files. The workflow's last job downloads them all into one folder and runs this, which writes the same four
files a single job would have: run-summary.txt, run.log, summary.md, and request.json, so run_suite.py
never needs to know there were shards.

- run-summary.txt: one Executed line with the shards' counts added (and the longest shard's time),
  every FAILED, ERROR and CRASH line of every shard (each ERROR line once: every shard builds the same
  tree), and a last line of PASSED only if every expected shard reported and passed. A shard that
  reported nothing (its job failed before the tests, or was cancelled) fails the run and is named.
- run.log: the shard logs one after another, each under a heading, then a closing "Test Suite 'All tests'"
  verdict and TEST SUCCEEDED or TEST FAILED, so the reading of a log's tail (run_suite.py,
  tests_all_passed) judges the whole run and not only the last shard.
- request.json: the request that was split, which each shard's own request.json holds (shard.WHOLE_REQUEST).

Usage: python3 -I -B Scripts/agents/merge_shards.py [--size SIZE_DIR] SHARDS_DIR OUT_DIR EXPECTED [IOS_DIR [IOS_EXPECTED]]
  SHARDS_DIR holds one folder per shard; OUT_DIR is where the four files go; EXPECTED is the number of shards.
  IOS_DIR holds the iPhone job's five files, or one folder ios-results-N for each of IOS_EXPECTED iPhone jobs (merge_ios_shards.py).
  SIZE_DIR, when the workflow ran its size job, holds what that job uploaded: for the iPhone, ios-size-summary.txt and ios.log
  (merge_ios_shards.join_size, into the iPhone build's summary), and for the Mac, mac-size-summary.txt and mac-size.log
  (mac_size.join, into files of their own). Each joins only when the request asked for that size.
Python 3 standard library only.
"""
import json
import re
import sys
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import app_log_lines  # noqa: E402
import ios_ui_tests  # noqa: E402
import mac_size  # noqa: E402
import test_results  # noqa: E402
import test_tries  # noqa: E402
import merge_ios_shards  # noqa: E402
from shard import WHOLE_REQUEST  # noqa: E402

EXECUTED = re.compile(r"Executed (\d+) tests?, with (?:(\d+) tests? skipped and )?(\d+) failures?"
                      r"(?: \((\d+) unexpected\))?(?: in ([\d.]+) \(([\d.]+)\) seconds)?")


def is_kept(line):
    """Whether a summary line is a failed test (with or without a location), a compile error, a
    crash, a test that failed a try and then passed or skipped (RETRIED, kept so that it stays visible), or a shard's word that
    its run was a deliberate iteration run (ITERATIONS, test_tries.py). A closing "FAILED in 41 seconds" or
    "FAILED: reason" line is not: the merge writes its own."""
    if line.startswith("FAILED "):
        return test_tries.FAILED_TEST.fullmatch(line) is not None
    return line.startswith(("ERROR ", "CRASH", *NOT_FAILURES))


# The kept lines that are no failure, each listed apart from the failures and never counted among them.
NOT_FAILURES = ("RETRIED ", "ITERATIONS ")

# The count of entries a shard's summary.md says the runner left out of it.
LEFT_OUT = re.compile(r"Left out on the runner: (\d+)")
# One test's result in an xcodebuild log, wherever it starts on its line: the app's own log lines (os_log) sometimes land in
# the middle of a line, so a result can follow a time stamp ("2026-11-11 05Test Case '-[...]' passed"), and 3 to 10 of a
# shard's 3,000 results were lost to an anchored pattern (the review of ci/ios-ui-tests, finding 10). The name is the key.
TEST_CASE = re.compile(r"Test Case '(-\[[^'\]]*\])' (passed|failed|skipped) \(")


def case_counts(log):
    """(tests, skipped, failures) counted from the log's own Test Case result lines, or None when it has none.
    The log is the count to trust: after the test host restarts, xcodebuild's closing Executed line counts
    only the last launch (a shard that restarted 29 times said it ran 539 tests when its log held 562 results,
    and another said 967 of 2,882), and every retry of a test counts again there. Each test counts once, by its
    name, with its last result, read once the lines the app's log lines cut in two are put back together
    (app_log_lines.rejoin: train 1205-0306's run.log:74061 read "...' pass<log line>" with "ed (0.003 seconds)." on the
    next line, and 2 of its 15,868 results were lost before).

    A run that retries or repeats its tests is counted by the try reader (test_tries.py), as testkit.py counts the
    shard's own summary, so that the two agree: a last try whose result line was lost after its assertion failed is a
    failure there and here (TL71). So is a log in which a timeout may have replaced a result."""
    cleaned = app_log_lines.rejoin(log)
    found = test_tries.outcomes(cleaned)
    if test_tries.has_retries(cleaned) or test_tries.is_iteration_run(found) or test_tries.TIMED_OUT.search(cleaned):
        return test_tries.counts(found)
    results = dict(TEST_CASE.findall(cleaned))
    if not results:
        return None
    outcomes = list(results.values())
    return len(outcomes), outcomes.count("skipped"), outcomes.count("failed")


def read_shard(folder):
    """What one shard folder holds: {"summary": text or None, "log": text, "passed": bool,
    "counts": (tests, skipped, failures, seconds) or None}. A folder without a summary reported nothing."""
    folder = Path(folder)
    summary_path = folder / "run-summary.txt"
    summary = summary_path.read_text(encoding="utf-8", errors="replace") if summary_path.exists() else None
    log_path = folder / "run.log"
    log = log_path.read_text(encoding="utf-8", errors="replace") if log_path.exists() else ""
    counts = None
    passed = False
    if summary is not None:
        lines = [line.strip() for line in summary.splitlines() if line.strip()]
        passed = test_results.summarize(summary)[0] == "PASSED"
        for line in reversed(lines):
            match = EXECUTED.search(line)
            if match:
                counts = (int(match.group(1)), int(match.group(2) or 0), int(match.group(3)),
                          float(match.group(6) or 0))
                break
    by_log = case_counts(log)
    if by_log is not None:
        counts = (*by_log, counts[3] if counts else 0.0)
    summary_md = folder / "summary.md"
    left_out = 0
    if summary_md.exists():
        found = LEFT_OUT.search(summary_md.read_text(encoding="utf-8", errors="replace"))
        left_out = int(found.group(1)) if found else 0
    return {"summary": summary, "log": log, "passed": passed, "counts": counts, "left_out": left_out}


def shard_number(folder):
    """The number of the shard whose files are in `folder`: from the folder's name (shard-results-3), or, for
    files with no such folder, from the request.json inside ("shard": "3 of 4"), else 1."""
    named = re.search(r"(\d+)$", Path(folder).name)
    if named and Path(folder).name.startswith("shard-results-"):
        return int(named.group(1))
    try:
        request = json.loads((Path(folder) / "request.json").read_text(encoding="utf-8"))
        return int(str(request.get("shard", "1")).split()[0])
    except (OSError, ValueError, IndexError, AttributeError):
        return 1


# The files the iPhone job uploads (run-ios-build.py's three, then run-ios-ui-tests.py's two), which the join passes on
# beside the tests' own.
IOS_FILES = ("ios-summary.txt", "ios-errors.txt", "ios.log", "ios-ui-summary.txt", "ios-ui.log")
# How many failed iPhone tests (unit or interface) summary.md names.
IOS_UI_FAILURES_NAMED = 40


def merge_ios(ios_dir, out_dir):
    """Passes the iPhone build's results on into `out_dir`, and returns the line summary.md shows for them. With no
    summary in `ios_dir` (its job failed before the build, or was cancelled), writes one that says NOT RUN, so the Mac
    can tell a build that did not happen from one that passed. The iPhone build never decides whether the tests passed."""
    ios_dir, out_dir = Path(ios_dir), Path(out_dir)
    summary_path = ios_dir / "ios-summary.txt"
    if not summary_path.exists():
        (out_dir / "ios-summary.txt").write_text(
            "iOS build: NOT RUN\nReason: its job reported nothing (it failed before the build, or was cancelled)\n",
            encoding="utf-8")
        (out_dir / "ios-errors.txt").write_text("", encoding="utf-8")
        return "- iOS build: NOT RUN (its job reported nothing)"
    for name in IOS_FILES:
        if (ios_dir / name).exists():
            (out_dir / name).write_bytes((ios_dir / name).read_bytes())
    lines = summary_path.read_text(encoding="utf-8", errors="replace").splitlines()
    return f"- {lines[0]}; {lines[1].lower()}" if len(lines) > 1 else f"- {lines[0] if lines else 'iOS build: unknown'}"


def merge_ios_ui(ios_dir, out_dir):
    """Passes the iPhone tests' summary (the unit tests' and the interface tests') on into `out_dir` (merge_ios copies
    the files), and returns the lines summary.md shows for it: the verdict with the Executed line and the count of each
    bundle, then each failed test, then each test that passed on a second try (TL49's SpringBoard crash; listed, as the
    Mac's retries are, so that it stays visible), then the ITERATIONS line of a run that ran every test several times.
    With no summary in `ios_dir` (the step was cut off), writes one that says NOT RUN. The iPhone tests never decide
    whether the Mac tests passed: their verdict is shown beside it."""
    ios_dir, out_dir = Path(ios_dir), Path(out_dir)
    path = ios_dir / "ios-ui-summary.txt"
    if not path.exists():
        (out_dir / "ios-ui-summary.txt").write_text(
            "iOS UI tests: NOT RUN\nReason: the step reported nothing (it was cut off, or the job ended before it)\n",
            encoding="utf-8")
        return ["- iOS UI tests: NOT RUN (the step reported nothing)"]
    lines = [line.strip() for line in path.read_text(encoding="utf-8", errors="replace").splitlines() if line.strip()]
    verdict = lines[0] if lines else "iOS UI tests: unknown"
    # The Executed line with how many unit tests and how many interface tests ran.
    executed = ios_ui_tests.executed_with_counts(lines)
    failures = [line for line in lines if line.startswith("FAILED ")]
    retried = [line for line in lines if line.startswith("RETRIED ")]
    iterations = [line for line in lines if line.startswith("ITERATIONS ")]
    reasons = [line for line in lines if line.startswith("Reason: ")]
    shown = f"- {verdict}" + (f"; {executed[0].lower()}{executed[1:]}" if executed else "")
    passed_retry, skipped_retry = test_tries.split_retried(retried)
    skipped_lines = ([f"- iOS UI tests skipped on a later try: {len(skipped_retry)}", *[f"  - {line}" for line in skipped_retry]]
                     if skipped_retry else [])
    return [shown, *[f"- {reason}" for reason in reasons],
            f"- iOS UI test failures: {len(failures)}", *[f"  - {line}" for line in failures[:IOS_UI_FAILURES_NAMED]],
            f"- iOS UI tests passed on a later try: {len(passed_retry)}", *[f"  - {line}" for line in passed_retry],
            *skipped_lines,
            *[f"- iOS UI tests: {line}" for line in iterations]]


def join_sizes(size_dir, out_dir, request, iphone_built):
    """Joins the size job's results in `size_dir` into `out_dir`, each only when `request` asked for it, since a run that
    did not ask must never say "Size: not measured": the iPhone app's lines ("ios_size", and only when the iPhone build ran,
    `iphone_built`, whose summary they end) and the Mac app's ("mac_size", in mac-size-summary.txt). Either says "not
    measured" when the job uploaded nothing for it."""
    if iphone_built and request.get("ios_size") is True:
        merge_ios_shards.join_size(size_dir, out_dir)
    if request.get("mac_size") is True:
        mac_size.join(size_dir, out_dir)


def merge(shards_dir, out_dir, expected, ios_dir=None, ios_expected=1, size_dir=None):
    """Writes the merged four files into `out_dir` (and, with `ios_dir`, the iPhone build's too, see merge_ios; with
    `size_dir` also the size job's lines, see join_sizes); returns True when the whole run passed.

    The shards' folders are `shard-results-N` inside `shards_dir`. When only one shard's artifact matched
    the download, actions/download-artifact puts its files straight into `shards_dir` with no folder of its own
    (found by the first proof run of a train, which had one shard), so files there are one shard's too."""
    shards_dir, out_dir = Path(shards_dir), Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    folders = sorted(path for path in shards_dir.iterdir() if path.is_dir()) if shards_dir.exists() else []
    if (shards_dir / "run-summary.txt").exists() or (shards_dir / "request.json").exists():
        folders.append(shards_dir)
    by_number = {}
    folder_of = {}
    for path in folders:
        number = shard_number(path)
        if path != shards_dir and not path.name.startswith("shard-results-"):
            continue
        by_number[number] = read_shard(path)
        folder_of[number] = path
    tests = skipped = failures = left_out = 0
    seconds = 0.0
    lines, problems, logs = [], [], []
    for number in range(1, expected + 1):
        shard = by_number.get(number)
        if shard is None or shard["summary"] is None:
            problems.append(f"shard {number} of {expected} reported nothing (its job failed before the tests, or was cancelled)")
            logs.append(f"===== shard {number} of {expected}: no results =====\n")
            continue
        left_out += shard["left_out"]
        if shard["counts"]:
            tests += shard["counts"][0]
            skipped += shard["counts"][1]
            failures += shard["counts"][2]
            seconds = max(seconds, shard["counts"][3])
        else:
            problems.append(f"shard {number} of {expected} ran no tests")
        for line in (text.strip() for text in shard["summary"].splitlines()):
            # A compile error is the tree's, not the shard's, and every shard builds the same tree: a build that failed
            # gives each shard the same errors (train 1130-0109's two shards listed 4 errors as 8, and a branch the train
            # leaves out for its errors, TL40, was told each one twice). So each is kept once, as one job lists it; the
            # other lines are each shard's own results and all stay.
            if is_kept(line) and not (line.startswith("ERROR ") and line in lines):
                lines.append(line)
        if not shard["passed"]:
            reasons = [line.strip()[len("FAILED:"):].strip() for line in shard["summary"].splitlines()
                       if line.strip().startswith("FAILED:")]
            problems.append(f"shard {number} of {expected} did not pass" + (f" ({'; '.join(reasons)})" if reasons else ""))
        logs.append(f"===== shard {number} of {expected} =====\n{shard['log']}\n")
    # Tests that passed on a later try are listed apart: they are no failure, but must stay visible.
    retried = [line for line in lines if line.startswith("RETRIED ")]
    # A deliberate iteration run has no retries; each shard's ITERATIONS line says so, with its shard's own counts.
    iterations = [line for line in lines if line.startswith("ITERATIONS ")]
    lines = [line for line in lines if not line.startswith(NOT_FAILURES)]
    passed = not problems and failures == 0
    executed = (f"Executed {tests} tests, with {skipped} tests skipped and {failures} failures "
                f"(0 unexpected) in {seconds:.3f} ({seconds:.3f}) seconds")
    summary = [f"{executed}", f"shards: {expected}", *lines, *retried, *iterations]
    summary += [f"FAILED: {problem}" for problem in problems]
    summary += ["PASSED" if passed else "FAILED"]
    (out_dir / "run-summary.txt").write_text("\n".join(summary) + "\n", encoding="utf-8")
    closing = [f"Test Suite 'All tests' {'passed' if passed else 'failed'} at (merged from {expected} shards).",
               f"\t {executed}", "** TEST SUCCEEDED **" if passed else "** TEST FAILED **"]
    (out_dir / "run.log").write_text("".join(logs) + "\n".join(closing) + "\n", encoding="utf-8")
    request = {}
    for number in sorted(by_number):
        request_path = folder_of[number] / "request.json"
        if request_path.exists():
            request = json.loads(request_path.read_text(encoding="utf-8"))
            break
    # A shard's own request names its classes alone, and the joined results are of them all (TL138).
    request = request.get(WHOLE_REQUEST, request)
    (out_dir / "request.json").write_text(json.dumps(request, indent=2) + "\n", encoding="utf-8")
    if ios_dir is not None and merge_ios_shards.shard_folders(ios_dir, ios_expected):
        # The iPhone work was split over several jobs: join their files into the five one job would have written.
        joined = out_dir / ".ios-joined"
        merge_ios_shards.join(ios_dir, joined, ios_expected)
        ios_dir = joined
    ios_line = [merge_ios(ios_dir, out_dir), *merge_ios_ui(ios_dir, out_dir)] if ios_dir is not None else []
    if size_dir is not None:
        join_sizes(size_dir, out_dir, request, iphone_built=ios_dir is not None)
    passed_retry, skipped_retry = test_tries.split_retried(retried)
    skipped_md = ([f"- Skipped on a later try: {len(skipped_retry)}", *[f"  - {l}" for l in skipped_retry[:40]]]
                  if skipped_retry else [])
    # Count crashes apart from test failures and compile errors so a timed-out test with a CRASH line isn't counted twice (TL72).
    crashes = [line for line in lines if line.startswith("CRASH")]
    failure_lines = [line for line in lines if not line.startswith("CRASH")]
    crashes_md = ([f"- Crashes: {len(crashes)}", *[f"  - {l}" for l in crashes[:40]]] if crashes else [])
    (out_dir / "summary.md").write_text(
        "\n".join(["# Test build", "", f"- Verdict: {'PASSED' if passed else 'FAILED'}", f"- {executed}",
                   f"- Shards: {expected}", f"- Left out on the runner: {left_out} tests or classes (Scripts/agents/runner-skips.conf)",
                   *ios_line, f"- Failures and errors: {len(failure_lines)}", *[f"  - {l}" for l in failure_lines[:40]],
                   *crashes_md,
                   f"- Passed on a later try: {len(passed_retry)}", *[f"  - {l}" for l in passed_retry[:40]],
                   *skipped_md,
                   *[f"- {l}" for l in iterations], *[f"- Problem: {p}" for p in problems]]) + "\n", encoding="utf-8")
    return passed


USAGE = "usage: merge_shards.py [--size SIZE_DIR] SHARDS_DIR OUT_DIR EXPECTED [IOS_DIR [IOS_EXPECTED]]"


def main(argv):
    """Merges and says the verdict; exits 0 when the whole run passed. The size job's folder is given as an option, so
    that a run without the iPhone build (no IOS_DIR) can still join the Mac app's size."""
    arguments = list(argv)
    size_dir = None
    if "--size" in arguments:
        at = arguments.index("--size")
        if at + 1 == len(arguments):
            print(USAGE, file=sys.stderr)
            return 2
        size_dir = arguments[at + 1]
        del arguments[at:at + 2]
    if len(arguments) not in (3, 4, 5):
        print(USAGE, file=sys.stderr)
        return 2
    passed = merge(arguments[0], arguments[1], int(arguments[2]), arguments[3] if len(arguments) > 3 else None,
                   int(arguments[4]) if len(arguments) > 4 else 1, size_dir)
    print("PASSED" if passed else "FAILED")
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
