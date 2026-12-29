#!/usr/bin/env python3
"""Runs the tools tests (Scripts/agents/tests), several test files at a time.

    python3 -I -B Scripts/agents/tools_tests.py [--jobs N] [--now] [--folder FOLDER]
    make tools-tests

They are the same tests as `python3 -I -B -m unittest discover -s Scripts/agents/tests`, which runs them one after
another: about six minutes, most of it waiting. Here every test file has a process of its own, five at a time unless
--jobs says otherwise, which took one and a half to three and a half minutes on the same Mac. A single file is still
quickest with unittest's own command and `-p test_NAME.py`.

`make check-selftest` runs the translation tools' tests by it too (--folder Scripts/l10n/tests).

Several agents work on one Mac, and its user works there too. So only one run goes on at a time: the next waits for it,
unless --now is given, as a merge does, which holds main meanwhile. And every run has a low priority, so that the
user's apps go first. (On December 19, 2026, four runs began together, twenty processes, and the load went to 43.)

It ends with status 0 only when
- every file ran at least one test and passed, and
- the files together ran as many tests as unittest finds in the folder, so none is left out unseen.

A file that fails is printed with the end of its output. The last lines are unittest's own ("Ran N tests in S", "OK"),
which the merge records read the count from; they are printed only when everything passed.
"""
import argparse
import concurrent.futures
import contextlib
import fcntl
import os
import re
import subprocess
import sys
import time
from pathlib import Path

# python3 -I leaves this script's folder out of the search path.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import time_limit  # noqa: E402

# The folder of the tools tests, beside this script.
TESTS = Path(__file__).resolve().parent / "tests"
# How many files run at once. Five kept an 8 GB Mac usable beside a type-check; more gained little.
JOBS = 5
# How far a run lowers its own priority, which its processes take over: 0 is an app's, 20 the lowest.
NICENESS = 10
# How long one file may take, in seconds. The slowest takes half a minute by itself, and a few minutes on a busy Mac.
FILE_SECONDS = 600
# How much of a failed file's output is printed: its end, where unittest puts the failures.
OUTPUT_CHARACTERS = 3000
# How many of the slowest files the summary names.
SLOWEST = 4


def lock_path():
    """The file whose lock is a run's turn, in the git folder that all worktrees of this repository share."""
    done = subprocess.run(["git", "-C", str(TESTS), "rev-parse", "--path-format=absolute", "--git-common-dir"],
                          capture_output=True, text=True, check=True)
    return Path(done.stdout.strip()) / "textmouth-tools-tests.lock"


def take_turn(path, announce=print):
    """Waits until no other run holds the lock on `path`, and returns the file that holds it now.

    The turn ends when the file is closed, or with the process, however it ends. `announce` is told once if it has to wait."""
    turn = open(path, "w")
    try:
        fcntl.flock(turn, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        announce("tools_tests: waiting for another run of the tools tests on this Mac to end")
        fcntl.flock(turn, fcntl.LOCK_EX)
    return turn


def run_file(path):
    """Runs the test file at `path` as unittest does, in a process of its own.

    Returns its name, its exit status, how many tests ran, how many seconds it took, and its output."""
    began = time.monotonic()
    try:
        done = subprocess.run(
            [sys.executable, "-I", "-B", "-m", "unittest", "discover", "-s", str(path.parent), "-p", path.name],
            capture_output=True, check=False, timeout=FILE_SECONDS)
        output, late = done.stdout + done.stderr, ""
    except subprocess.TimeoutExpired as stopped:
        # So also ends a file whose tests are done, when a program that one of them left behind holds its output (TL122).
        output = (stopped.stdout or b"") + (stopped.stderr or b"")
        late = f"\nStopped after {FILE_SECONDS} seconds: the file, or a program that it left behind, was still at work."
        done = subprocess.CompletedProcess(stopped.cmd, time_limit.TIMED_OUT)
    output = output.decode("utf-8", "replace") + late
    ran = re.search(r"^Ran (\d+) tests? in", output, re.MULTILINE)
    return path.name, done.returncode, int(ran.group(1)) if ran else 0, time.monotonic() - began, output


def count_tests(folder):
    """How many tests unittest finds in `folder`. It counts in a process of its own, since finding them imports them."""
    code = "import sys, unittest; print(unittest.defaultTestLoader.discover(sys.argv[1]).countTestCases())"
    done = subprocess.run([sys.executable, "-I", "-B", "-c", code, str(folder)], capture_output=True, text=True, check=True)
    # A test file may print while it is imported, so the count is the last word and not the whole output.
    return int(done.stdout.split()[-1])


def run_folder(folder, jobs=JOBS):
    """Runs every test file in `folder`, `jobs` at a time, and prints the result. Returns whether everything passed."""
    # The largest files first: size stands for time well enough, and a slow file started last would run on alone.
    files = sorted(folder.glob("test_*.py"), key=lambda path: -path.stat().st_size)
    if not files:
        print(f"tools_tests: no test files in {folder}")
        return False
    began = time.monotonic()
    with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
        expected = pool.submit(count_tests, folder)
        results = list(pool.map(run_file, files))
    seconds = time.monotonic() - began

    # A file without tests counts as failed: Python 3.11's unittest calls it a success.
    failed = [result for result in results if result[1] != 0 or result[2] == 0]
    for name, status, count, took, output in failed:
        print(f"FAILED {name}: status {status}, {count} tests, {took:.0f} s\n{output[-OUTPUT_CHARACTERS:]}\n")
    total = sum(result[2] for result in results)
    slowest = sorted(results, key=lambda result: -result[3])[:SLOWEST]
    print(f"{len(files)} files, {total} tests of {expected.result()}, {len(failed)} files failed; slowest: "
          + ", ".join(f"{name} {took:.0f} s" for name, _, _, took, _ in slowest))
    if failed or total != expected.result():
        return False
    print(f"Ran {total} tests in {seconds:.3f}s\n\nOK")
    return True


def main():
    """Reads the options, waits for its turn, and runs the folder; the exit status says whether everything passed."""
    parser = argparse.ArgumentParser(description="Runs the tools tests, several test files at a time.")
    parser.add_argument("--jobs", type=int, default=JOBS, help=f"how many test files run at once (default {JOBS})")
    parser.add_argument("--now", action="store_true", help="start at once, also beside another run on this Mac")
    parser.add_argument("--folder", type=Path, default=TESTS, help="the folder of the tests (default: this checkout's)")
    options = parser.parse_args()
    if options.jobs < 1:
        parser.error("--jobs must be at least 1")
    with contextlib.nullcontext() if options.now else take_turn(lock_path()):
        # Not with os.nice, which macOS refuses at 20, the lowest (TL116).
        os.setpriority(os.PRIO_PROCESS, 0, min(20, os.getpriority(os.PRIO_PROCESS, 0) + NICENESS))
        passed = run_folder(options.folder.resolve(), options.jobs)
    sys.exit(0 if passed else 1)


if __name__ == "__main__":
    main()
