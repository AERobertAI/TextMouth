"""Tests of download-ios-platform.sh and time_limit.py (TL118): no step of the iOS platform's download can hang a Mac.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_download_ios_platform.py

The script runs for real, with stand-ins for `xcrun`, `xcodebuild` and `sudo` first on the PATH, and with a limit of a few
seconds for one that hangs. A stand-in writes what it was asked to a file, and hangs, fails or ends well as the test says.
"""
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

AGENTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(AGENTS))
import runner_list  # noqa: E402
import time_limit  # noqa: E402

SCRIPT, TIME_LIMIT = AGENTS / "download-ios-platform.sh", AGENTS / "time_limit.py"
# A stand-in's words for a command that never ends. It leaves a program of its own behind, whose number it notes.
HANG = 'sleep 30 & echo $! >> "$CALLS.left"; wait'
SERVICE = "com.apple.CoreSimulator.CoreSimulatorService"


class DownloadTests(unittest.TestCase):
    """The script with stand-ins for Xcode's tools."""

    def setUp(self):
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.folder = Path(scratch.name)
        self.calls = self.folder / "calls"

    def stand_in(self, name, body):
        """A program called `name` that notes its arguments and then does `body`."""
        path = self.folder / name
        path.write_text(f'#!/bin/sh\necho "{name} $*" >> "$CALLS"\n{body}\n', encoding="utf-8")
        path.chmod(0o755)

    @staticmethod
    def limit(body):
        """The seconds a stand-in gets: many if it has to answer. One that hangs at every call still has to start and note
        what it was asked, which took longer than 0.4 seconds beside a compile."""
        return "3" if body.endswith(HANG) else "4" if HANG in body else "20"

    def run_script(self, xcrun="exit 0", xcodebuild="exit 0"):
        """Runs the script with these stand-ins; returns the finished process and the commands the stand-ins were asked."""
        self.stand_in("xcrun", xcrun)
        self.stand_in("xcodebuild", xcodebuild)
        self.stand_in("sudo", "exit 0")
        environment = {"PATH": f"{self.folder}:{Path(sys.executable).parent}:/usr/bin:/bin", "CALLS": str(self.calls),
                       "TEXTMOUTH_SIMCTL_SECONDS": self.limit(xcrun), "TEXTMOUTH_DOWNLOAD_SECONDS": self.limit(xcodebuild),
                       "TEXTMOUTH_RETRY_SECONDS": "0"}
        done = subprocess.run(["bash", str(SCRIPT)], env=environment, capture_output=True, text=True, timeout=120)
        return done, self.calls.read_text(encoding="utf-8").splitlines()

    def assert_nothing_left(self):
        """Every program that a hanging stand-in started is gone."""
        for number in (self.folder / "calls.left").read_text().split():
            for _ in range(100):
                try:
                    os.kill(int(number), 0)
                except ProcessLookupError:
                    break
                time.sleep(0.02)
            else:
                os.kill(int(number), signal.SIGKILL)
                self.fail(f"process {number} was left running")

    def test_a_healthy_mac_downloads_once_and_leaves_the_service_alone(self):
        done, calls = self.run_script()
        self.assertEqual(done.returncode, 0, done.stdout)
        self.assertEqual(calls, ["xcrun simctl list", "xcodebuild -downloadPlatform iOS", "xcodebuild -showsdks"])

    def test_a_simulator_that_never_answers_ends_the_script_with_the_reason(self):
        done, calls = self.run_script(xcrun=HANG)
        self.assertEqual(done.returncode, runner_list.NO_ANSWER_STATUS)
        self.assertIn(runner_list.NO_SIMULATOR_WORDS, done.stdout)
        self.assertIn("this Mac's", done.stdout)
        self.assertEqual(calls, ["xcrun simctl list", f"sudo -n killall -9 {SERVICE}", "xcrun simctl list"])
        self.assert_nothing_left()

    def test_a_service_that_answers_after_a_new_start_goes_on(self):
        done, calls = self.run_script(xcrun=f'if [ ! -f "$CALLS.once" ]; then touch "$CALLS.once"; {HANG}; fi')
        self.assertEqual(done.returncode, 0, done.stdout)
        self.assertEqual(calls[:4], ["xcrun simctl list", f"sudo -n killall -9 {SERVICE}", "xcrun simctl list",
                                     "xcodebuild -downloadPlatform iOS"])
        self.assert_nothing_left()

    def test_a_download_that_hangs_twice_is_given_up_and_the_build_may_go_on(self):
        done, calls = self.run_script(xcodebuild=f'[ "$1" = -showsdks ] && exit 0\n{HANG}')
        self.assertEqual(done.returncode, 0, done.stdout)
        self.assertEqual(calls.count("xcodebuild -downloadPlatform iOS"), 2)
        self.assertIn("isn't tried again", done.stdout)
        self.assert_nothing_left()

    def test_a_download_that_fails_is_tried_three_times_and_fails_nothing(self):
        done, calls = self.run_script(xcodebuild='[ "$1" = -showsdks ] && exit 0\nexit 70')
        self.assertEqual(done.returncode, 0, done.stdout)
        self.assertEqual(calls.count("xcodebuild -downloadPlatform iOS"), 3)


class TimeLimitTests(unittest.TestCase):
    """The limit by itself."""

    def limited(self, seconds, *command):
        """The exit status of time_limit.py around `command`."""
        return subprocess.run([sys.executable, "-I", "-B", str(TIME_LIMIT), str(seconds), *command], capture_output=True,
                              timeout=30).returncode

    def test_the_commands_own_status_comes_through(self):
        self.assertEqual(self.limited(10, "sh", "-c", "exit 7"), 7)
        self.assertEqual(self.limited(10, "sh", "-c", "kill -TERM $$"), 128 + signal.SIGTERM)
        self.assertEqual(self.limited(10, "/no/such/program"), 127)

    def test_a_command_past_its_limit_is_killed_with_its_group(self):
        self.assertEqual(self.limited(0.2, "sh", "-c", "sleep 30 & wait"), 124)

    def test_an_interrupt_ends_the_command_too(self):
        """runner_list.py stops a part's command by the signal of Control-C, which the command's own group does not get."""
        with tempfile.TemporaryDirectory() as folder:
            note = Path(folder) / "pid"
            limit = subprocess.Popen([sys.executable, "-I", "-B", str(TIME_LIMIT), "30", "sh", "-c",
                                      f'echo $$ > "{note}.new"; mv "{note}.new" "{note}"; exec sleep 30'],
                                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            # Were it to outlive a failure, it would hold what reads this test's output.
            self.addCleanup(limit.kill)
            for _ in range(500):
                if note.exists():
                    break
                time.sleep(0.02)
            limit.send_signal(signal.SIGINT)
            limit.wait(timeout=10)
            with self.assertRaises(ProcessLookupError):
                os.kill(int(note.read_text()), 0)

    def test_an_interrupt_right_after_the_lock_was_taken_ends_the_script(self):
        """That instant is a few steps of Python long. It came once in hundreds of runs, and the script never ended (TL122)."""
        class Interrupted(subprocess.Popen):
            """A command whose first wait takes Popen's lock, and is cut short by Control-C before it can give it back."""

            def wait(self, timeout=None):
                if timeout is None:
                    return super().wait()
                self._waitpid_lock.acquire()
                raise KeyboardInterrupt

        def give_up(_number, _frame):
            raise TimeoutError("the script still waited after ten seconds")

        # The wait that never ended can be cut short by a signal alone.
        self.addCleanup(signal.signal, signal.SIGALRM, signal.signal(signal.SIGALRM, give_up))
        self.addCleanup(signal.alarm, 0)
        signal.alarm(10)
        with mock.patch.object(time_limit.subprocess, "Popen", Interrupted), self.assertRaises(KeyboardInterrupt):
            time_limit.run(30, ["sleep", "30"])


if __name__ == "__main__":
    unittest.main()
