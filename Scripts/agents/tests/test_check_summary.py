"""Tests of Scripts/check.sh's test_summary: the run's Executed line, for one test bundle and for several (TL43).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

The gate's own self-test (make check-selftest) runs the whole gate in a sandbox with canned logs of one bundle. These
tests run the function alone: they read it out of check.sh and call it with bash on logs written to a temporary folder.
A run of one bundle must read as it always did (XCTest's last Executed line), and a run of several must read as the test
tools read it (test_bundles.run_executed_line), since the TextMouth scheme runs the hosted bundle and the host-free one.
"""
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

import bundle_logs
from heavy_lock_case import AGENTS  # noqa: F401  (puts the scripts' folder on the path)
import test_bundles  # noqa: E402

CHECK = AGENTS.parent / "check.sh"
# The function, from its first line to the closing brace at the start of a line.
FUNCTION = re.search(r"^test_summary\(\) \{\n.*?^\}\n", CHECK.read_text(encoding="utf-8"), re.M | re.S).group(0)
# What the gate's last-line reading took before there were two bundles: an Executed line at a line's start, after spaces.
LAST_LINE = re.compile(r"^[ \t]*(Executed [0-9]+ tests?, with .*)$", re.M)

# check-selftest.sh's log of a passing run: a class suite, then the root suite, whose line is the total.
ONE_BUNDLE = (
    "Test Suite 'StubTests' passed at 2026-01-01 00:00:00.000.\n"
    "\t Executed 2 tests, with 0 failures (0 unexpected) in 0.010 (0.011) seconds\n"
    "Test Suite 'All tests' passed at 2026-01-01 00:00:00.000.\n"
    "\t Executed 3 tests, with 1 test skipped and 0 failures (0 unexpected) in 0.020 (0.021) seconds\n"
    "** TEST SUCCEEDED **\n")


class TestSummaryTests(unittest.TestCase):
    """check.sh's test_summary, called with bash on a log."""

    def setUp(self):
        # The logs' folder, which tempfile removes after each test.
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.folder = Path(scratch.name)

    def summary(self, text=None, name="test.log"):
        """What test_summary prints for a log of `text` (no file at all when `text` is None), without its newline."""
        log = self.folder / name
        if text is not None:
            log.write_text(text, encoding="utf-8")
        # The gate runs with `set -u -o pipefail` and reads only what the function prints, never its status (the grep
        # pipeline it replaced failed for a log without totals too).
        done = subprocess.run(["bash", "-c", "set -u -o pipefail\n" + FUNCTION + 'test_summary "$1"', "bash", str(log)],
                              capture_output=True, text=True, timeout=60)
        self.assertEqual(done.stderr, "", "the function wrote an error")
        return done.stdout.rstrip("\n")

    @staticmethod
    def tools_line(text):
        """The run's line as the test tools read the log: run_executed_line over its last Executed line."""
        found = LAST_LINE.findall(text)
        return test_bundles.run_executed_line(text.splitlines(), found[-1] if found else None) or ""

    def test_one_bundles_run_reads_its_last_executed_line_as_before(self):
        self.assertEqual(self.summary(ONE_BUNDLE),
                         "Executed 3 tests, with 1 test skipped and 0 failures (0 unexpected) in 0.020 (0.021) seconds")

    def test_a_log_without_totals_or_without_a_file_reads_nothing(self):
        self.assertEqual(self.summary("** TEST SUCCEEDED **\n"), "")
        self.assertEqual(self.summary(None, "missing.log"), "")

    def test_two_bundles_are_added_up_as_the_test_tools_add_them(self):
        text = bundle_logs.HOSTED_PASSED + bundle_logs.MODULE_PASSED + "** TEST SUCCEEDED **\n"
        line = self.summary(text)
        self.assertTrue(line.startswith("Executed "), line)
        self.assertEqual(line, self.tools_line(text))
        # Neither bundle's own line is the run's.
        self.assertNotIn(line, LAST_LINE.findall(text))

    def test_every_two_bundle_log_of_the_tools_tests_reads_as_the_tools_read_it(self):
        logs = {name: value for name, value in vars(bundle_logs).items() if name.isupper() and isinstance(value, str)}
        self.assertGreater(len(logs), 5, "the fixtures were not found")
        for name, text in sorted(logs.items()):
            with self.subTest(name):
                self.assertEqual(self.summary(text), self.tools_line(text))

    def test_a_scheme_run_of_a_big_hosted_bundle_and_a_small_host_free_one(self):
        """The counts of the hand-sent run 47468554722 of December 4, 2026: 763 hosted tests and 1 host-free one."""
        text = ("Test Suite 'Selected tests' started at 2026-12-05 02:46:55.083.\n"
                "Test Suite 'TextMouthProductionTests.xctest' started at 2026-12-05 02:46:55.083.\n"
                "Test Suite 'TextMouthProductionTests.xctest' passed at 2026-12-05 02:51:18.628.\n"
                "\t Executed 763 tests, with 1 test skipped and 0 failures (0 unexpected) in 262.887 (263.543) seconds\n"
                "Test Suite 'Selected tests' passed at 2026-12-05 02:51:18.629.\n"
                "\t Executed 763 tests, with 1 test skipped and 0 failures (0 unexpected) in 262.887 (263.546) seconds\n"
                "Test Suite 'Selected tests' started at 2026-12-05 02:51:19.691.\n"
                "Test Suite 'TextMouthModuleTests.xctest' started at 2026-12-05 02:51:19.692.\n"
                "Test Suite 'TextMouthModuleTests.xctest' passed at 2026-12-05 02:51:19.697.\n"
                "\t Executed 1 test, with 0 failures (0 unexpected) in 0.004 (0.005) seconds\n"
                "Test Suite 'Selected tests' passed at 2026-12-05 02:51:19.697.\n"
                "\t Executed 1 test, with 0 failures (0 unexpected) in 0.004 (0.007) seconds\n"
                "** TEST SUCCEEDED **\n")
        self.assertEqual(self.summary(text),
                         "Executed 764 tests, with 1 tests skipped and 0 failures (0 unexpected) in 262.891 (263.548) seconds")
        self.assertEqual(self.summary(text), self.tools_line(text))

    def test_a_log_joined_from_shards_keeps_its_last_line(self):
        text = (bundle_logs.HOSTED_PASSED + bundle_logs.MODULE_PASSED
                + "Test Suite 'All tests' passed at (merged from 2 shards).\n"
                + "\t Executed 9 tests, with 0 failures (0 unexpected) in 1.000 (1.000) seconds\n")
        self.assertEqual(self.summary(text), "Executed 9 tests, with 0 failures (0 unexpected) in 1.000 (1.000) seconds")
        self.assertEqual(self.summary(text), self.tools_line(text))

    def test_a_bundle_that_ends_twice_counts_its_last_ending(self):
        """A run restarted after a crash runs a bundle again: its last suite line is the one that counts."""
        text = bundle_logs.HOSTED_FAILED + bundle_logs.HOSTED_PASSED + bundle_logs.MODULE_PASSED
        self.assertEqual(self.summary(text), self.tools_line(text))
        self.assertEqual(self.summary(text), self.summary(bundle_logs.HOSTED_PASSED + bundle_logs.MODULE_PASSED))

    def test_a_bundle_whose_executed_line_never_came_counts_zeros(self):
        """The root suite's line after it is not the bundle's: the search for a bundle's line stops at the next suite."""
        text = (bundle_logs.HOSTED_PASSED
                + "Test Suite 'TextMouthModuleTests.xctest' failed at 2026-12-04 20:15:43.020.\n"
                + "Test Suite 'Selected tests' failed at 2026-12-04 20:15:43.020.\n"
                + "\t Executed 5 tests, with 1 failure (0 unexpected) in 0.100 (0.100) seconds\n")
        # The hosted bundle's numbers plus the host-free bundle's zeros, in the run line's words.
        hosted_alone = test_bundles.run_line(test_bundles.bundle_totals(bundle_logs.HOSTED_PASSED.splitlines()))
        self.assertEqual(self.summary(text), hosted_alone)
        self.assertEqual(self.summary(text), self.tools_line(text))


if __name__ == "__main__":
    unittest.main()
