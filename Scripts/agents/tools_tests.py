#!/usr/bin/env python3
"""Runs the tools tests (Scripts/agents/tests), several test files at a time.

    python3 -I -B Scripts/agents/tools_tests.py [--jobs N] [--folder FOLDER]
    make tools-tests

They are the same tests as `python3 -I -B -m unittest discover -s Scripts/agents/tests`, which runs them one after
another: about six minutes, most of it waiting. Here every test file has a process of its own, five at a time unless
--jobs says otherwise, which took one and a half to three and a half minutes on the same Mac. A single file is still
quickest with unittest's own command and `-p test_NAME.py`.

It ends with status 0 only when
- every file ran at least one test and passed, and
- the files together ran as many tests as unittest finds in the folder, so none is left out unseen.

A file that fails is printed with the end of its output. The last lines are unittest's own ("Ran N tests in S", "OK"),
which the merge records read the count from; they are printed only when everything passed.
"""
import argparse
import concurrent.futures
import re
import subprocess
import sys
import time
from pathlib import Path

# The folder of the tools tests, beside this script.
TESTS = Path(__file__).resolve().parent / "tests"
# How many files run at once. Five kept an 8 GB Mac usable beside a type-check; more gained little.
JOBS = 5
# How much of a failed file's output is printed: its end, where unittest puts the failures.
OUTPUT_CHARACTERS = 3000
# How many of the slowest files the summary names.
SLOWEST = 4


def run_file(path):
    """Runs the test file at `path` as unittest does, in a process of its own.

    Returns its name, its exit status, how many tests ran, how many seconds it took, and its output."""
    began = time.monotonic()
    done = subprocess.run(
        [sys.executable, "-I", "-B", "-m", "unittest", "discover", "-s", str(path.parent), "-p", path.name],
        capture_output=True, text=True, check=False)
    output = done.stdout + done.stderr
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
    """Reads the options and runs the folder; the exit status says whether everything passed."""
    parser = argparse.ArgumentParser(description="Runs the tools tests, several test files at a time.")
    parser.add_argument("--jobs", type=int, default=JOBS, help=f"how many test files run at once (default {JOBS})")
    parser.add_argument("--folder", type=Path, default=TESTS, help="the folder of the tests (default: this checkout's)")
    options = parser.parse_args()
    if options.jobs < 1:
        parser.error("--jobs must be at least 1")
    sys.exit(0 if run_folder(options.folder.resolve(), options.jobs) else 1)


if __name__ == "__main__":
    main()
