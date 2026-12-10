#!/usr/bin/env python3
"""swift_warnings.py: the one rule for reading the Swift warnings in a build's log (TL56).

A Swift warning is a line in which the Swift compiler reports one: "<file>.swift:<line>:<column>: warning: ..." or,
about its own settings, "<unknown>:0: warning: ...", whatever it is about. These are not Swift warnings:
- a warning XCTest reports while a test runs, which names the test after "warning: ", as in "<unknown>:0: warning:
  -[Module.Class testMethod] : Thread running at User-interactive quality-of-service class waiting on a lower QoS
  thread" (the Thread Performance Checker's and XCTest's other runtime issues);
- another tool's warning, such as the linker's ("ld: warning: ...");
- anything a test prints.
Each warning counts once, in the order the build first reported it: a Release build compiles every file once for each
architecture, and a train's log joins one build for each shard of its run.

Who reads logs with it: make check's gate (Scripts/check.sh) runs this file as a command; build-train.py and
run-on-runner.py import it. On December 10, 2026 make check refused two warnings that two trains had built and passed,
since the train counted no warnings. One Python module is the plainest way to keep every reader on one rule: the gate
already runs Python, and a file of patterns would share only the two patterns, leaving the rest of the rule (which
lines are left out, each warning once, the root left off) written twice, in shell and in Python, with grep and
Python's re each reading the patterns its own way.

A log is split at its newlines only, as grep splits it, so every reader sees the lines grep would: a Unicode line
separator that a test prints inside a line does not end that line, and what follows it is no line of its own.

xcodebuild prints a file's warnings only when it compiles that file, so a log names only the warnings of the files its
build compiled. make check builds from nothing, and so sees every warning; a train's build is incremental.

Usage: python3 -I -B Scripts/agents/swift_warnings.py [--root DIR] [--runtime] LOG
  Prints each Swift warning in LOG once, one a line, with DIR/ left off its path; with --runtime, each of XCTest's
  runtime warnings once instead, as the log has it. Exits 0 (whatever it found), or 2 when LOG cannot be read.
"""
import argparse
import re
import sys

sys.dont_write_bytecode = True

# A line in which the Swift compiler reports a warning, from its start.
SWIFT_WARNING = re.compile(r"^(.+\.swift:[0-9]+:[0-9]+|<unknown>:0): warning: ")
# A warning XCTest reports while a test runs, found anywhere in the line: after "warning: " it names the test,
# "-[Module.Class testMethod] : ". It may begin "<unknown>:0:", as the compiler's own warnings do, or with a file and a
# line (sometimes a column too), so the Swift warnings are the lines above with these left out.
XCTEST_RUNTIME_WARNING = re.compile(r": warning: -\[[^] ]+ [^]]+\] : ")


def is_swift_warning(line):
    """Whether `line` (one line of a build's log) is a Swift warning."""
    return bool(SWIFT_WARNING.match(line)) and not XCTEST_RUNTIME_WARNING.search(line)


def without_root(line, roots):
    """`line` with the first of `roots` (folders, as strings or paths) that begins it, and the slash after, left off."""
    for root in roots:
        prefix = str(root).rstrip("/") + "/"
        if line.startswith(prefix):
            return line[len(prefix):]
    return line


def in_log(text, roots=()):
    """The Swift warnings in the log `text`, each once, in the order the build first reported them, with the first of
    `roots` that begins a warning's path left off it (a checkout's root, to show the path from the repository's top)."""
    return list(dict.fromkeys(without_root(line, roots) for line in text.split("\n") if is_swift_warning(line)))


def runtime_in_log(text):
    """The warnings XCTest reported while the tests in the log `text` ran, each once, in the order first reported."""
    return list(dict.fromkeys(line for line in text.split("\n") if XCTEST_RUNTIME_WARNING.search(line)))


def read_log(path):
    """The text of the log at `path`, as grep reads it. A byte that is not UTF-8 reads as U+FFFD: a log is xcodebuild's
    output, with whatever the tests printed in it, and no byte of it may stop the reading. A carriage return stays where
    it is (newline="\\n"): Python's default reading would end a line at it, and drop the one before a newline."""
    with open(path, encoding="utf-8", errors="replace", newline="\n") as log:
        return log.read()


def main(argv):
    """Prints the warnings of the log the command line names (see the usage above); returns the exit status."""
    parser = argparse.ArgumentParser(prog="swift_warnings.py", description=__doc__.splitlines()[0])
    parser.add_argument("log", help="the build's log")
    parser.add_argument("--root", action="append", default=[],
                        help="a folder to leave off the start of each warning's path (may be given more than once)")
    parser.add_argument("--runtime", action="store_true",
                        help="print XCTest's runtime warnings instead of the Swift warnings")
    args = parser.parse_args(argv)
    try:
        text = read_log(args.log)
    except OSError as error:
        print(f"swift_warnings: cannot read {args.log}: {error.strerror or error}", file=sys.stderr)
        return 2
    found = runtime_in_log(text) if args.runtime else in_log(text, args.root)
    # A warning may quote any character, and the gate must still print it (escaped) if its output is not UTF-8.
    sys.stdout.reconfigure(errors="backslashreplace")
    for line in found:
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
