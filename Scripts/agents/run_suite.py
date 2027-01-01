#!/usr/bin/env python3
"""Run a standalone full suite under the Mac's heavy lock, or join the shared push queue on GitHub.

Usage: run_suite.py [--remote COMMIT [--no-ios-size]] NAME LOG

Both paths print the Executed line and leave the Mac log at LOG. Locally a
watchdog ends an xcodebuild that outlives its tests. A remote run takes only the
push lock, in github_run.run_remotely. Exit 4 means there was no remote verdict.
"""
import fcntl
import os
import shutil
import signal
import stat
import subprocess
import sys
import threading
import time
from pathlib import Path

# Importing these must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True

# The folder this file is in, so the script works from any checkout or worktree.
AGENTS = Path(__file__).resolve().parent
sys.path.insert(0, str(AGENTS))
import app_log_lines  # noqa: E402
import github_run  # noqa: E402
import heavy_lock  # noqa: E402
import ios_ui_tests  # noqa: E402
import merge_ios_shards  # noqa: E402
import runner_module_cache  # noqa: E402
import shard  # noqa: E402
import swift_warnings  # noqa: E402
import test_bundles  # noqa: E402
import test_command  # noqa: E402
import test_results  # noqa: E402
import test_tries  # noqa: E402
sys.path.insert(0, str(AGENTS.parent / "test"))
import testkit  # noqa: E402

# How long a local suite can wait for the heavy lock.
WAIT_SECONDS = 3 * 60 * 60

# How often the watchdog looks at the log, in seconds.
WATCH_SECONDS = 30

# The runner and the local suite use the same command.
COMMAND = test_command.full_suite_command("build/DerivedData")

# The test bundles the scheme's whole test action goes through, each to its end, before the suite is over (TL146).
BUNDLES = testkit.MAC_TEST_FOLDERS

# The option that leaves the iPhone app's size out of a remote suite (run_remote's `ios_size`).
NO_IOS_SIZE = "--no-ios-size"


def stop_if_it_outlives_its_tests(process, log, finished):
    """Sends xcodebuild SIGTERM once the log shows its tests ended and has gone quiet."""
    while not finished.wait(WATCH_SECONDS):
        try:
            idle = time.time() - os.stat(log).st_mtime
            ended = test_results.tests_have_ended(log, BUNDLES)
        except OSError:
            continue  # The run has not written its log yet.
        if ended and idle >= test_results.HUNG_AFTER_TESTS_MINUTES * 60:
            print("run_suite: xcodebuild was silent after its tests ended, so it was stopped", flush=True)
            process.send_signal(signal.SIGTERM)
            return


def main():
    """Takes the lock, runs the suite, and exits by what the log says of the tests."""
    arguments = sys.argv[1:]
    # Only a remote run has a separate device build to leave out.
    ios_size = NO_IOS_SIZE not in arguments
    arguments = [argument for argument in arguments if argument != NO_IOS_SIZE]
    # Choose the mode by the flag. A missing or empty commit must never start tests on this Mac.
    remote = arguments[:1] == ["--remote"]
    if remote:
        valid = len(arguments) == 4 and all(arguments)
    else:
        valid = len(arguments) == 2 and ios_size
    if not valid:
        print(f"usage: run_suite.py [--remote COMMIT [{NO_IOS_SIZE}]] NAME LOG", file=sys.stderr)
        return 2
    if remote:
        _, commit, name, log = arguments
        return run_remote(name, log, commit, ios_size=ios_size)
    name, log = arguments
    with heavy_lock.held(name, WAIT_SECONDS, heavy_lock.say_wait) as taken:
        if not taken:
            print(f"run_suite: {name} did not get the lock in time", file=sys.stderr)
            return 3
        with open(log, "wb") as output:
            process = subprocess.Popen(COMMAND, stdout=output, stderr=subprocess.STDOUT)
            finished = threading.Event()
            threading.Thread(target=stop_if_it_outlives_its_tests, args=(process, log, finished),
                             daemon=True).start()
            process.wait()
            finished.set()
    return judge_log(log)


def judge_log(log):
    """Prints the log's Executed line and returns the exit status its verdict gives:
    0 when every test passed, 1 when not. Local and remote suites are judged alike.
    A run of several test bundles (TL43) prints one Executed line for each and none
    for the run, so there the line printed adds up the bundles' (test_bundles.py)."""
    _, tail = test_results.log_tail(log)
    executed = [line.strip() for line in tail.splitlines() if "Executed " in line]
    lines = Path(log).read_text(encoding="utf-8", errors="replace").splitlines()
    line = test_bundles.run_executed_line(lines, executed[-1] if executed else None)
    print(line or "no tests ran", flush=True)
    report_retried(log)
    # xcodebuild's own verdict is the last word when it printed one; the log's
    # reading (no host restarted, the last suite passed) must also hold, and
    # stands alone only when xcodebuild had to be stopped before its verdict.
    # Then each of the suite's bundles must be in the log as well.
    if "** TEST FAILED **" in tail:
        print("run_suite: xcodebuild says TEST FAILED", flush=True)
        return 1
    if test_results.tests_all_passed(log, BUNDLES):
        return 0
    missing = test_bundles.never_ended(lines, BUNDLES)
    if line and missing:
        print(f"run_suite: the log ends before {' and '.join(missing)} did", flush=True)
    return 1


def report_retried(log):
    """Prints a line for each test of a retrying run that passed on a later try, so that a test which fails
    now and then stays visible. The Executed line above counts each try as a test (xcodebuild's own count,
    see test_tries.py); these lines say which tests those extra tries were. The log is read once the lines the app's
    own log lines cut in two are put back together (app_log_lines.rejoin, TL71)."""
    text = app_log_lines.rejoin(Path(log).read_text(encoding="utf-8", errors="replace"))
    if not test_tries.has_retries(text):
        return
    for outcome in test_tries.retried(test_tries.outcomes(text)):
        print(f"run_suite: {test_tries.retried_line(outcome)}", flush=True)


def fresh_folder(stem):
    """Reserve a new download folder even when two suites queue for the same log at once."""
    number = 1
    while True:
        folder = Path(f"{stem}-{number}")
        try:
            folder.mkdir(parents=True)
            return folder
        except FileExistsError:
            number += 1


# How many files a remote suite names in its report of the iPhone build's errors.
IOS_FILES_NAMED = 30


def with_reasons(verdict, lines, errors=()):
    """Include the reasons and any retry, identifying failures limited to the runner's cache."""
    reasons = [line.removeprefix("Reason: ") for line in lines if line.startswith("Reason: ")]
    if runner_module_cache.stale_cache_only(errors):
        reasons.append(runner_module_cache.STALE_SENTENCE)
    reasons.extend(line.removeprefix("Retried: ") for line in lines if line.startswith("Retried: "))
    return f"{verdict} ({'; '.join(reasons)})" if reasons else verdict


def report_interface_tests(folder):
    """Print the iPhone tests' verdict, counts, failures and retries when asked for them."""
    lines = merge_ios_shards.read_lines(folder / "ios-ui-summary.txt")
    if lines is None:
        return
    verdict = merge_ios_shards.verdict_of(lines, "iOS UI tests: ") if lines else "unknown"
    if verdict == "NOT ASKED":
        return
    executed = ios_ui_tests.executed_with_counts(lines)
    if executed:
        verdict += f"; {executed}"
    print("run_suite: iPhone tests on GitHub (unit tests and interface tests, in the iOS Simulator; "
          f"the interface tests press Play and type there): {with_reasons(verdict, lines)}", flush=True)
    for prefix in ("FAILED ", "RETRIED "):
        for line in lines:
            if line.startswith(prefix):
                print(f"run_suite:   {line}", flush=True)


def report_ios_size(lines):
    """Print the size headlines before the list of the biggest files and libraries."""
    sizes = merge_ios_shards.size_lines(lines)
    for prefix, label in ((merge_ios_shards.SIZE_PREFIX, "iPhone app size: "), (merge_ios_shards.SIZE_DETAIL_PREFIX, "  ")):
        for line in sizes:
            if line.startswith(prefix):
                print(f"run_suite: {label}{line.removeprefix(prefix)}", flush=True)


def report_iphone_build(folder):
    """Report the iPhone build and its errors by file. Only the Mac tests decide this suite's exit status."""
    report_interface_tests(folder)
    lines = merge_ios_shards.read_lines(folder / "ios-summary.txt")
    if lines is None:
        return
    verdict = merge_ios_shards.verdict_of(lines, "iOS build: ") if lines else "unknown"
    counted = next((match for line in lines if (match := merge_ios_shards.BUILD_ERRORS.match(line))), None)
    if counted:
        verdict += f", {counted.group(1)} errors in {counted.group(2)} files"
    errors = merge_ios_shards.read_lines(folder / "ios-errors.txt") or []
    print("run_suite: iOS build of the merged tree on GitHub (the app and its UI tests, for the Simulator, "
          f"nothing run): {with_reasons(verdict, lines, errors)}", flush=True)
    report_ios_size(lines)
    per_file = {path or "(no file)": number for path, number in merge_ios_shards.errors_by_file(errors).items()}
    for path, number in sorted(per_file.items())[:IOS_FILES_NAMED]:
        print(f"run_suite:   {path}: {number} error{'s' if number != 1 else ''}", flush=True)
    if len(per_file) > IOS_FILES_NAMED:
        print(f"run_suite:   and {len(per_file) - IOS_FILES_NAMED} more files, in {folder / 'ios-errors.txt'}", flush=True)


def report_warnings(folder):
    """Show each Swift warning in the remote Mac build once, with a repository-relative path."""
    checkout = "/Users/runner/work/{0}/{0}".format(github_run.REPO.split("/")[-1])
    warnings = swift_warnings.in_log(swift_warnings.read_log(folder / "run.log"), (checkout,))
    if not warnings:
        return
    print(f"run_suite: Swift warnings in the build: {len(warnings)} (make check allows none)", flush=True)
    for warning in warnings:
        print(f"run_suite:   {warning}", flush=True)


def suite_request(name, commit, ios_size=True):
    """The request a remote full suite pushes with `commit`'s tree, for the agent `name` (see run_remote); `ios_size`
    False leaves out the iPhone app's size."""
    # "all" lets the runner split a full suite by class. Apply make check's warning rule (TL57).
    return {"areas": ["all"], "classes": [], "full": True, "shards": shard.MAX_SHARDS, "ios_size": ios_size,
            "no_warnings": True, "requests": [{"agent": name, "head": commit}]}


def publish_log(downloaded, log):
    """Write through links and keep the log's permissions, as the local suite does."""
    # Opening in append mode leaves the file intact until this writer holds the lock.
    with downloaded.open("rb") as source, open(log, "ab") as target:
        if os.path.sameopenfile(source.fileno(), target.fileno()):
            return  # LOG already points at this download.
        if stat.S_ISREG(os.fstat(target.fileno()).st_mode):
            fcntl.flock(target, fcntl.LOCK_EX)
            target.truncate(0)
        shutil.copyfileobj(source, target)


def run_remote(name, log, commit, cwd=None, ios_size=True):
    """Send the full suite in push order and judge only the log downloaded for this request."""
    try:
        folder = fresh_folder(f"{log}.remote")
        request = suite_request(name, commit, ios_size)
        result = github_run.run_remotely(cwd or os.getcwd(), commit, request, folder,
                                         f"Test build: full suite for {name}",
                                         progress=lambda text: print(f"run_suite: {text}", flush=True))
    except (github_run.RemoteFailure, OSError) as failure:
        print(f"run_suite: the run on GitHub failed: {failure}", file=sys.stderr)
        return 4
    print(f"run_suite: run {result['url']} {result['conclusion']} after {result['minutes']} minutes", flush=True)
    report_iphone_build(folder)
    downloaded = folder / "run.log"
    if (result["conclusion"] in github_run.UNFINISHED_RUNS or not result["downloaded"]
            or not downloaded.exists()):
        cancelled = github_run.cancelled_message(result)
        if cancelled:
            print(f"run_suite: {cancelled}, so the tests have no verdict", file=sys.stderr)
        else:
            print(f"run_suite: the run ended {result['conclusion']} without a log, so the tests have no verdict",
                  file=sys.stderr)
        return 4
    # Another suite can publish to the same name while we read. Judge the private download.
    try:
        publish_log(downloaded, log)
    except OSError as failure:
        print(f"run_suite: could not write {log}: {failure}. Log kept at {downloaded}", file=sys.stderr)
        return 4
    status = judge_log(downloaded)
    report_warnings(folder)
    return status


if __name__ == "__main__":
    sys.exit(main())
