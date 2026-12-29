"""Tests of process_groups.py: a signal to a command and all that it started.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests
"""
import signal
import subprocess
import sys
import time
import unittest

from remote_case import RemoteTestCase  # noqa: F401  (puts the scripts' folder on the path)
import process_groups  # noqa: E402

# A command that only a signal ends in time.
LONG = ["sleep", "60"]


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
        until = time.monotonic() + seconds
        while time.monotonic() < until:
            if not process_groups.signal_group(child.pid, 0):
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


if __name__ == "__main__":
    unittest.main()
