"""bundles_beside.py: runs one `xcodebuild test` command with the host-free tests beside the hosted ones (TL93).

`xcodebuild test` runs the scheme's test bundles one after another: the hosted bundle, whose tests run inside the app and
mostly wait for windows, sound, and files, and then the host-free TextMouthModuleTests, whose tests use one processor core.
This tool turns the command into three:

    xcodebuild build-for-testing ...                                               once
    xcodebuild test-without-building ... -skip-testing:TextMouthModuleTests        its output passes on as it comes
    xcodebuild test-without-building ... -only-testing:TextMouthModuleTests        beside it, its output printed at the end

The second run names the bundle it leaves out, not the one it runs, so that a test bundle added to the scheme later is run
without a word here. The module tests begin once AudioPitchPlaybackTests has ended (START_AFTER): that class judges the
pitch of live playback by the clock, so nothing of ours should work beside it. When its end never shows, they begin after
the hosted run, which costs time and loses no test.

The two runs' lines are never mixed, so whatever reads a test log (test_bundles.py, Scripts/check.sh) finds each bundle's
suites whole. The exit status is the build's when it fails; otherwise the first run's that failed; and 1 when either run
executed no test, which xcodebuild alone calls a success. A run that is told to stop stops both.

Usage: python3 -I -B Scripts/agents/bundles_beside.py xcodebuild test ARGUMENT...
Used by `make test BUNDLES_BESIDE=1` (TextMouthTests/ProductionTestRunner/main.swift), which `make check` runs. Python 3
standard library only.
"""
import re
import shutil
import signal
import subprocess
import sys
import tempfile
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository, and under -I it finds its siblings itself.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_bundles  # noqa: E402

# The bundle whose tests need no app around them, so they can run in a process of their own beside the hosted tests.
MODULE_BUNDLE = "TextMouthModuleTests"
# The hosted class after which the module tests begin.
START_AFTER = "AudioPitchPlaybackTests"
# xcodebuild's options that choose tests or name the one result bundle: a command with one cannot be made into two runs.
ONE_RUN_ONLY = ("-only-testing", "-skip-testing", "-resultBundlePath")


def three_commands(command):
    """(the build, the hosted run, the module tests' run) for the `xcodebuild test` argv `command`; exits with a reason
    when it is no such command or already chooses its tests."""
    if command.count("test") != 1:
        raise SystemExit(f"bundles_beside: not one `xcodebuild test` command: {' '.join(command)}")
    chosen = [argument for argument in command if argument.startswith(ONE_RUN_ONLY)]
    if chosen:
        raise SystemExit(f"bundles_beside: a command with {chosen[0]} cannot be made into two runs")

    def doing(action, *extra):
        """`command` with `action` for its `test`, and `extra` at its end."""
        return [action if argument == "test" else argument for argument in command] + list(extra)

    return (doing("build-for-testing"),
            doing("test-without-building", f"-skip-testing:{MODULE_BUNDLE}"),
            doing("test-without-building", f"-only-testing:{MODULE_BUNDLE}"))


def say(text):
    """Prints a line of the tool's own between the runs' lines."""
    sys.stdout.buffer.write(f"bundles_beside: {text}\n".encode())
    sys.stdout.buffer.flush()


def run_beside(hosted_command, module_command, module_log):
    """Runs both commands, the second from the end of START_AFTER on, with its output in the open file `module_log`.
    Passes the first one's output on line by line. Returns both exit statuses and the first one's suite lines."""
    ended = re.compile(rf"Test Suite '{START_AFTER}' (passed|failed) at ".encode())
    hosted = subprocess.Popen(hosted_command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    module = None

    def start_module():
        """Starts the module tests' run."""
        say(f"{MODULE_BUNDLE} begins; its lines follow the hosted run's")
        return subprocess.Popen(module_command, stdout=module_log, stderr=subprocess.STDOUT)

    suite_lines = []
    try:
        for line in hosted.stdout:
            sys.stdout.buffer.write(line)
            sys.stdout.buffer.flush()
            if b"Test Suite '" in line or b"Executed " in line:
                suite_lines.append(line.decode("utf-8", "replace"))
            if module is None and ended.search(line):
                module = start_module()
        hosted_status = hosted.wait()
        module = module or start_module()
        return hosted_status, module.wait(), suite_lines
    finally:
        # Only a run that was told to stop leaves a process here: both must end with it.
        for process in (hosted, module):
            if process is not None and process.poll() is None:
                process.terminate()
                process.wait()


def executed_none(name, lines):
    """Whether the run `name`, with the log `lines`, executed no test, which is said."""
    if sum(totals.tests for totals in test_bundles.bundle_totals(lines).values()):
        return False
    say(f"error: {name} executed no tests")
    return True


def main(command):
    """Runs the `xcodebuild test` argv `command` as three commands; returns the exit status."""
    build, hosted, module = three_commands(command)
    # A stopped run ends through `finally`, so it leaves no xcodebuild behind.
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(128 + signal.SIGTERM))
    status = subprocess.run(build, stderr=subprocess.STDOUT).returncode
    if status:
        return status
    with tempfile.TemporaryFile() as module_log:
        hosted_status, module_status, suite_lines = run_beside(hosted, module, module_log)
        module_log.seek(0)
        shutil.copyfileobj(module_log, sys.stdout.buffer)
        sys.stdout.buffer.flush()
        module_log.seek(0)
        module_lines = module_log.read().decode("utf-8", "replace").splitlines()
    # Both are asked, so that a run with two empty bundles names both.
    empty = [executed_none("the hosted run", suite_lines), executed_none(MODULE_BUNDLE, module_lines)]
    say(f"the hosted run ended with status {hosted_status}, {MODULE_BUNDLE} with {module_status}")
    return hosted_status or module_status or int(any(empty))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
