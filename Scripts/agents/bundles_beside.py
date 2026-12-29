"""bundles_beside.py: runs one `xcodebuild test` command with the host-free tests beside the hosted ones (TL93).

`xcodebuild test` runs the scheme's test bundles one after another: the hosted bundle, whose tests run inside the app and
mostly wait for windows, sound, and files, and then the host-free TextMouthModuleTests, whose tests use one processor core.
This tool turns the command into three:

    xcodebuild build-for-testing ...                                               once
    xcodebuild test-without-building ... -skip-testing:TextMouthModuleTests        its output passes on as it comes
    xcodebuild test-without-building ... -only-testing:TextMouthModuleTests        beside it, its output passes on after that

The second run names the bundle it leaves out, not the one it runs, so that a test bundle added to the scheme later is run
without a word here. A command that names its tests (-only-testing) gives each run its own names instead, and one that names
tests of one side alone runs as it is. The module tests begin once AudioPitchPlaybackTests has ended (START_AFTER): that class
judges the pitch of live playback by the clock, so nothing of ours should work beside it. When its end never shows, they begin
after the hosted run, which costs time and loses no test; a command that names its tests and not that class starts both at once.

The two runs' lines are never mixed, so whatever reads a test log (test_bundles.py, Scripts/check.sh) finds each bundle's
suites whole. The exit status is the build's when it fails; otherwise the first run's that failed; and 1 when either run
of a whole bundle executed no test, or a class that the command names never ran (unless a test of it was left out by name,
-skip-testing), both of which xcodebuild alone calls a success. A run that is told to stop stops both. A result bundle
(-resultBundlePath) is the hosted run's; the module tests' is moved into it, as TextMouthModuleTests.xcresult.

Usage: python3 -I -B Scripts/agents/bundles_beside.py xcodebuild test ARGUMENT...
Used by `make test BUNDLES_BESIDE=1` (TextMouthTests/ProductionTestRunner/main.swift), which `make check` runs, and by
`Scripts/test/run-area.py --bundles-beside`, which run-on-runner.py runs on GitHub. Python 3 standard library only.
"""
import os
import re
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import NamedTuple, Optional

# Importing this module must leave no __pycache__ folder in the repository, and under -I it finds its siblings itself.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import process_groups  # noqa: E402
import test_bundles  # noqa: E402

# The bundle whose tests need no app around them, so they can run in a process of their own beside the hosted tests.
MODULE_BUNDLE = "TextMouthModuleTests"
# The hosted class after which the module tests begin.
START_AFTER = "AudioPitchPlaybackTests"
# xcodebuild's options that name one test or class to run or to leave out ("Bundle/Class" or "Bundle/Class/test" follows),
# and the result bundle.
ONLY = "-only-testing:"
SKIP = "-skip-testing:"
RESULT_BUNDLE = "-resultBundlePath"
# xcodebuild's options about how tests run, with the number of values each takes. The build gets none of them: xcodebuild's
# manual doesn't say that build-for-testing takes them, and they have no meaning there.
RUN_OPTIONS = {"-retry-tests-on-failure": 0, "-test-iterations": 1, "-test-timeouts-enabled": 1,
               "-default-test-execution-time-allowance": 1, "-maximum-test-execution-time-allowance": 1,
               "-parallel-testing-enabled": 1, "-parallel-testing-worker-count": 1, "-maximum-parallel-testing-workers": 1}
# How often the module tests' output is looked at once the hosted run has ended, in seconds.
FOLLOW_SECONDS = 0.5


class Plan(NamedTuple):
    """An `xcodebuild test` command made into three (see the module's comment)."""

    build: list
    hosted: list
    module: list
    # Whether the module tests wait for START_AFTER to end.
    waits: bool
    # The classes the command names, but for those with a test left out by name, which may rightly run none; None when the
    # command names no test at all.
    must_run: Optional[list]
    # Where the command wants its result bundle, and where the module tests' run writes its own, or None.
    result: Optional[Path]
    module_result: Optional[Path]


def class_of(argument):
    """The class in an -only-testing or -skip-testing argument, or None when it names a whole bundle."""
    return (argument.split(":", 1)[1].split("/") + [None])[1]


def without(command, options):
    """The argv `command` without the `options` ({option: how many values it takes}) and their values."""
    kept, left = [], 0
    for argument in command:
        if left:
            left -= 1
        elif argument in options:
            left = options[argument]
        else:
            kept.append(argument)
    return kept


def plan(command):
    """The Plan of the `xcodebuild test` argv `command`, or None when the tests it names are all on one side; exits with a
    reason when it is no such command."""
    if command.count("test") != 1:
        raise SystemExit(f"bundles_beside: not one `xcodebuild test` command: {' '.join(command)}")
    result = Path(command[command.index(RESULT_BUNDLE) + 1]) if RESULT_BUNDLE in command else None
    shared = without(command, {RESULT_BUNDLE: 1})
    names = [argument for argument in shared if argument.startswith(ONLY)]
    module_names = [name for name in names if name[len(ONLY):].split("/")[0] == MODULE_BUNDLE]
    hosted_names = [name for name in names if name not in module_names]
    if names and not (module_names and hosted_names):
        return None
    left_out = {class_of(argument) for argument in shared if argument.startswith(SKIP)}
    must_run = [name for name in dict.fromkeys(map(class_of, names)) if name and name not in left_out] if names else None
    module_result = result and result.with_name(f"{result.stem}-{MODULE_BUNDLE}.xcresult")
    unnamed = [argument for argument in shared if argument not in names]

    def running(tests, bundle):
        """The command that runs `tests` without building, with its result bundle at `bundle` when there is one."""
        without_building = ["test-without-building" if argument == "test" else argument for argument in unnamed]
        return without_building + ([RESULT_BUNDLE, str(bundle)] if bundle else []) + tests

    building = [argument for argument in without(shared, RUN_OPTIONS) if not argument.startswith((ONLY, SKIP))]
    return Plan(["build-for-testing" if argument == "test" else argument for argument in building],
                running(hosted_names or [f"{SKIP}{MODULE_BUNDLE}"], result),
                running(module_names or [f"{ONLY}{MODULE_BUNDLE}"], module_result),
                not names or START_AFTER in map(class_of, hosted_names), must_run, result, module_result)


def say(text):
    """Prints a line of the tool's own between the runs' lines."""
    sys.stdout.buffer.write(f"bundles_beside: {text}\n".encode())
    sys.stdout.buffer.flush()


def pass_on(process, log):
    """Passes on what `process` writes into the open file `log`, from its first line, as it comes, until it has ended: a log that
    stood still meanwhile would look like a hung run to the runner's watchdog. Returns its exit status."""
    log.seek(0)
    while True:
        status = process.poll()  # Asked before the reading, so that nothing written before the end is left.
        sys.stdout.buffer.write(log.read())
        sys.stdout.buffer.flush()
        if status is not None:
            return status
        time.sleep(FOLLOW_SECONDS)


def run_beside(hosted_command, module_command, module_log, waits=True):
    """Runs both commands, the second from the end of START_AFTER on, or at once when it `waits` for nothing, with its output
    in the file `module_log` (a path). Passes the first one's output on line by line, and then the second one's.
    Returns both exit statuses and the first one's suite lines."""
    ended = re.compile(rf"Test Suite '{START_AFTER}' (passed|failed) at ".encode())
    hosted = subprocess.Popen(hosted_command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    module = None

    def start_module():
        """Starts the module tests' run."""
        say(f"{MODULE_BUNDLE} begins; its lines follow the hosted run's")
        with open(module_log, "wb") as log:
            return subprocess.Popen(module_command, stdout=log, stderr=subprocess.STDOUT)

    suite_lines = []
    try:
        if not waits:
            module = start_module()
        for line in hosted.stdout:
            sys.stdout.buffer.write(line)
            sys.stdout.buffer.flush()
            if b"Test Suite '" in line or b"Executed " in line:
                suite_lines.append(line.decode("utf-8", "replace"))
            if module is None and ended.search(line):
                module = start_module()
        hosted_status = hosted.wait()
        module = module or start_module()
        with open(module_log, "rb") as log:
            return hosted_status, pass_on(module, log), suite_lines
    finally:
        # Only a run that was told to stop leaves a process here: both must end with it.
        for process in (hosted, module):
            if process is not None and process.poll() is None:
                process.terminate()
                process_groups.collect(process)


def never_ran(classes, lines):
    """Those of `classes` whose suite never started in the log `lines`, each of which is said."""
    started = {match[1] for match in map(re.compile(r"Test Suite '(\w+)' ").search, lines) if match}
    missing = [name for name in classes if name not in started]
    for name in missing:
        say(f"error: {name} never ran")
    return missing


def executed_none(name, lines):
    """Whether the run `name`, with the log `lines`, executed no test, which is said."""
    if sum(totals.tests for totals in test_bundles.bundle_totals(lines).values()):
        return False
    say(f"error: {name} executed no tests")
    return True


def main(command):
    """Runs the `xcodebuild test` argv `command` as three commands and returns the exit status, or becomes the command itself
    when its tests are all on one side."""
    planned = plan(command)
    if planned is None:
        os.execvp(command[0], command)
    # A stopped run ends through `finally`, so it leaves no xcodebuild behind.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(128 + signal.SIGTERM))
    status = subprocess.run(planned.build, stderr=subprocess.STDOUT).returncode
    if status:
        return status
    with tempfile.TemporaryDirectory() as folder:
        module_log = Path(folder) / "module.log"
        hosted_status, module_status, suite_lines = run_beside(planned.hosted, planned.module, module_log, planned.waits)
        module_lines = module_log.read_text(encoding="utf-8", errors="replace").splitlines()
    if planned.result and planned.result.is_dir() and planned.module_result.is_dir():
        # Into the bundle that is uploaded; Xcode's tools read a bundle with one folder more in it as before.
        planned.module_result.rename(planned.result / f"{MODULE_BUNDLE}.xcresult")
    if planned.must_run is None:
        # Both are asked, so that a run with two empty bundles names both.
        lost = any([executed_none("the hosted run", suite_lines), executed_none(MODULE_BUNDLE, module_lines)])
    else:
        lost = bool(never_ran(planned.must_run, suite_lines + module_lines))
    say(f"the hosted run ended with status {hosted_status}, {MODULE_BUNDLE} with {module_status}")
    return hosted_status or module_status or int(lost)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
