"""Tests of process_groups.py: a signal to a command and all that it started.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests
"""
import signal
import subprocess
import sys
import time
import unittest
from pathlib import Path
from unittest import mock

from remote_case import RemoteTestCase  # noqa: F401  (puts the scripts' folder on the path)
import process_groups  # noqa: E402

AGENTS = Path(process_groups.__file__).resolve().parent

# A command that only a signal ends in time.
LONG = ["sleep", "60"]
# A script that runs a shell by process_groups.run. The shell prints its process number once it is at work, and has a child of its own
# that takes no Ctrl-C, as whatever a shell starts with "&".
RUNNING_SCRIPT = ("import sys; sys.path.insert(0, sys.argv[1]); import process_groups; "
                  "sys.exit(process_groups.run(['sh', '-c', 'sleep 60 & echo $$; wait']))")


class ProcessGroupTests(unittest.TestCase):
    """Real processes, each in a group of its own."""

    def started(self, command):
        """`command` at work in a group of its own; it is ended and collected after the test."""
        child = subprocess.Popen(command, start_new_session=True, stdout=subprocess.DEVNULL)
        self.addCleanup(child.wait)
        self.addCleanup(child.kill)
        return child

    def wait_until_gone(self, child, seconds=10):
        """Whether nothing of the child's group takes a signal any more, within `seconds`: a killed process ends a moment later."""
        return self.wait_until_group_gone(child.pid, seconds)

    def wait_until_group_gone(self, leader, seconds=10):
        """wait_until_gone for the group that the process number `leader` led."""
        until = time.monotonic() + seconds
        while time.monotonic() < until:
            if not process_groups.signal_group(leader, 0):
                return True
            time.sleep(0.02)
        return False

    def test_a_signal_reaches_the_whole_group(self):
        child = self.started(["sh", "-c", "sleep 60 & wait"])
        self.assertTrue(process_groups.signal_group(child.pid, 0), "nothing is sent by 0, but both are there")
        self.assertTrue(process_groups.signal_group(child.pid, signal.SIGKILL))
        self.assertEqual(child.wait(timeout=10), -signal.SIGKILL)
        self.assertTrue(self.wait_until_gone(child), "the shell's own child was left running")

    @unittest.skipUnless(sys.platform == "darwin", "Linux takes a signal for a process that has ended and waits to be collected")
    def test_a_group_that_has_ended_is_gone_before_anybody_collected_it(self):
        child = self.started(LONG)
        process_groups.signal_group(child.pid, signal.SIGKILL)
        self.assertTrue(self.wait_until_gone(child))
        self.assertIsNone(child.returncode, "something collected the child, so the question wasn't asked")
        # What macOS says to it, and what made a stopped job fail with an error of its own.
        with self.assertRaises(PermissionError):
            process_groups.os.killpg(child.pid, signal.SIGTERM)

    def test_a_group_that_was_collected_is_gone(self):
        child = self.started(["true"])
        child.wait(timeout=10)
        self.assertTrue(self.wait_until_gone(child))

    def test_the_next_signal_goes_out_only_when_the_child_outlives_the_one_before(self):
        polite = self.started(LONG)
        process_groups.end_group(polite, ((signal.SIGTERM, 10), (signal.SIGKILL, 10)))
        self.assertEqual(polite.returncode, -signal.SIGTERM)
        # It says on its output that it ignores the first signal, which must not come before that.
        stubborn = subprocess.Popen(["sh", "-c", "trap '' TERM; echo ready; sleep 60 & wait"], start_new_session=True,
                                    stdout=subprocess.PIPE, text=True)
        self.addCleanup(stubborn.stdout.close)
        self.addCleanup(stubborn.wait)
        self.addCleanup(stubborn.kill)
        self.assertEqual(stubborn.stdout.readline(), "ready\n")
        process_groups.end_group(stubborn, ((signal.SIGTERM, 0.2), (signal.SIGKILL, 10)))
        self.assertEqual(stubborn.returncode, -signal.SIGKILL)
        self.assertTrue(self.wait_until_gone(stubborn), "the grandchild was left running")

    def test_a_child_is_collected_though_an_interrupted_wait_kept_its_lock(self):
        child = self.started(["sh", "-c", "exit 7"])
        # What an exception leaves behind that came right after Popen took its lock (TL122): poll() says "at work" for good, and
        # wait() would never return.
        child._waitpid_lock.acquire()
        self.addCleanup(child._waitpid_lock.release)
        process_groups.collect(child)
        self.assertEqual(child.returncode, 7)
        process_groups.collect(child)
        self.assertEqual(child.returncode, 7, "a second time asks nobody")

    def test_a_child_that_was_collected_elsewhere_is_not_waited_for(self):
        child = self.started(["true"])
        process_groups.os.waitpid(child.pid, 0)
        process_groups.collect(child)

    def test_nothing_is_sent_to_a_group_that_is_gone(self):
        child = self.started(["true"])
        child.wait(timeout=10)
        self.assertTrue(self.wait_until_gone(child))
        process_groups.end_group(child, ((signal.SIGTERM, 10), (signal.SIGKILL, 10)))
        self.assertEqual(child.returncode, 0)

    def test_run_returns_the_commands_status_and_gives_the_signals_back(self):
        before = [signal.getsignal(number) for number in (signal.SIGINT, signal.SIGTERM)]
        self.assertEqual(process_groups.run(["sh", "-c", "exit 7"]), 7)
        self.assertEqual(process_groups.run(["sh", "-c", "kill -KILL $$"]), -signal.SIGKILL)
        self.assertEqual([signal.getsignal(number) for number in (signal.SIGINT, signal.SIGTERM)], before)

    def test_a_script_told_to_end_or_interrupted_ends_the_whole_group_it_runs(self):
        """Each signal goes to the script alone, as from the GitHub runner's time limit (TL136)."""
        for sent, status in ((signal.SIGTERM, 128 + signal.SIGTERM), (signal.SIGINT, -signal.SIGINT)):
            with self.subTest(sent=sent.name):
                script = subprocess.Popen([sys.executable, "-I", "-B", "-c", RUNNING_SCRIPT, str(AGENTS)], stdout=subprocess.PIPE,
                                          stderr=subprocess.DEVNULL, text=True)
                self.addCleanup(script.stdout.close)
                shell = int(script.stdout.readline())
                self.addCleanup(process_groups.signal_group, shell, signal.SIGKILL)
                script.send_signal(sent)
                self.assertEqual(script.wait(timeout=60), status)
                self.assertTrue(self.wait_until_group_gone(shell), "the command was left at work")

    def test_a_signal_while_the_command_is_starting_is_kept_until_it_can_end_it(self):
        """The command is at work before Popen has returned, and would be left alone by an exception out of Popen itself."""
        started = []

        class SignalledPopen(subprocess.Popen):
            """A command whose start is interrupted by a SIGTERM to this process, after the command has begun."""

            def __init__(self, *args, **options):
                super().__init__(*args, **options)
                started.append(self.pid)
                process_groups.os.kill(process_groups.os.getpid(), signal.SIGTERM)

        # A stand-in for the default, which would end the tests if `run` didn't take the signal.
        self.addCleanup(signal.signal, signal.SIGTERM, signal.signal(signal.SIGTERM, lambda *_: None))
        with mock.patch.object(process_groups.subprocess, "Popen", SignalledPopen), self.assertRaises(SystemExit) as ended:
            process_groups.run(LONG)
        self.assertEqual(ended.exception.code, 128 + signal.SIGTERM)
        self.assertTrue(self.wait_until_group_gone(started[0]), "the command was left at work")


if __name__ == "__main__":
    unittest.main()
