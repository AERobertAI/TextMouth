"""Tests of the probes' shared command runner, runner_audio_probe.run, which the accessibility and VoiceOver probes import.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

The children run here are this Python, for a moment; nothing else is started.
"""
import os
import subprocess
import sys
import unittest
from unittest import mock

from heavy_lock_case import HeavyLockTestCase  # noqa: F401  (puts the scripts' folder on the path)
import runner_audio_probe as common  # noqa: E402


class TheSharedRunTests(unittest.TestCase):
    """run() gives back a command's status and output, never raises, hands a command the environment asked for, and can
    leave a command's output in the job's log."""

    def test_it_returns_the_status_and_both_outputs(self):
        status, output = common.run([sys.executable, "-I", "-c", "import sys; print('out'); print('err', file=sys.stderr); sys.exit(3)"])
        self.assertEqual(status, 3)
        self.assertEqual(output, "out\nerr")

    def test_the_command_gets_the_environment_asked_for_and_this_processs_own_otherwise(self):
        program = [sys.executable, "-I", "-c", "import os; print(os.environ.get('PROBE_WORD', 'absent'))"]
        with mock.patch.dict(os.environ, {"PROBE_WORD": "inherited"}):
            self.assertEqual(common.run(program, environment={"PROBE_WORD": "given"}), (0, "given"))
            self.assertEqual(common.run(program, environment={}), (0, "absent"), "an environment asked for replaces this one")
            self.assertEqual(common.run(program), (0, "inherited"), "with none asked for the command gets this process's own")

    def test_with_capture_off_the_output_is_left_to_the_log_and_none_is_returned(self):
        # subprocess.run gives None for both outputs when it does not capture them.
        finished = subprocess.CompletedProcess(["probe"], 1, stdout=None, stderr=None)
        with mock.patch.object(common.subprocess, "run", return_value=finished) as ran:
            self.assertEqual(common.run(["probe"], seconds=9, environment={"A": "1"}, capture=False), (1, ""))
        ran.assert_called_once_with(["probe"], capture_output=False, text=True, timeout=9, env={"A": "1"})

    def test_a_command_past_its_limit_or_that_cannot_start_gives_none_and_says_why(self):
        status, output = common.run([sys.executable, "-I", "-c", "import time; time.sleep(30)"], seconds=0.5)
        self.assertEqual((status, output), (None, "(timed out)"))
        status, output = common.run(["/nonexistent-folder/no-such-program"])
        self.assertIsNone(status)
        self.assertTrue(output.startswith("(could not run: "), output)


if __name__ == "__main__":
    unittest.main()
