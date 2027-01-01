"""Tests of how the readers of a test log treat a test that is tried again (-retry-tests-on-failure).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

The logs are in retry_logs.py, trimmed from real runs. Every reader must count a test that passed on a
later try as passed, list it apart (RETRIED), and still fail a test that failed on every try, with its message.
"""
import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

import retry_logs
import split_logs
from remote_case import RemoteTestCase  # noqa: F401  (puts the scripts' folder on the path)
import merge_shards  # noqa: E402
import run_suite  # noqa: E402
import test_command  # noqa: E402
import test_results  # noqa: E402
import test_tries  # noqa: E402
import testkit_path  # noqa: F401,E402  (puts Scripts/test on the path)
import testkit  # noqa: E402

ROOT = Path("/not/a/checkout")

# A final try's line, to turn a log's pass on try two into a failure on every try.
PASS_LINE = "Test Case '-[TextMouthProductionTests.CountWordingTests testFlaky]' passed (0.001 seconds)."
FAIL_LINE = PASS_LINE.replace("passed", "failed")


def summary_of(text):
    """The run-area.py summary lines of a log."""
    return testkit.format_summary(testkit.summarize_log(text, ROOT))


class TriesTests(unittest.TestCase):
    """test_tries.py reads each test's last result as its outcome."""

    def test_a_test_that_passed_on_try_two_is_retried_and_passed(self):
        found = test_tries.outcomes(retry_logs.PASSED_ON_TRY_TWO)
        flaky = found["CountWordingTests.testFlaky"]
        self.assertEqual((flaky.result, flaky.tries, flaky.allowed), ("passed", 2, 3))
        self.assertEqual([test_tries.retried_line(o) for o in test_tries.retried(found)],
                         ["RETRIED CountWordingTests.testFlaky passed on try 2 of 3"])

    def test_a_test_that_failed_every_try_is_failed_with_three_tries(self):
        always = test_tries.outcomes(retry_logs.FAILED_ALL_TRIES_AND_A_CRASH)["CountWordingTests.testAlways"]
        self.assertEqual((always.result, always.tries), ("failed", 3))

    def test_counts_are_of_final_outcomes(self):
        self.assertEqual(test_tries.counts(test_tries.outcomes(retry_logs.PASSED_ON_TRY_TWO)), (2, 0, 0))

    def test_a_log_that_never_retried_has_no_iterations(self):
        self.assertFalse(test_tries.has_retries("Test Case '-[M.C t]' started.\nTest Case '-[M.C t]' passed (1 seconds).\n"))
        self.assertTrue(test_tries.has_retries(retry_logs.PASSED_ON_TRY_TWO))


class RunAreaSummaryTests(unittest.TestCase):
    """testkit's summary, which each Mac result is made from."""

    def test_a_pass_on_try_two_passes_and_is_listed_apart(self):
        summary = testkit.summarize_log(retry_logs.PASSED_ON_TRY_TWO, ROOT)
        self.assertTrue(summary.passed)
        lines = testkit.format_summary(summary)
        self.assertEqual(lines[0], "Executed 2 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.170 (0.172) seconds")
        self.assertIn("RETRIED CountWordingTests.testFlaky passed on try 2 of 3", lines)
        self.assertFalse(any(line.startswith("FAILED ") and "testFlaky" in line for line in lines))
        self.assertEqual(lines[-1], "PASSED")

    def test_a_test_that_failed_all_three_tries_still_fails_with_its_message(self):
        lines = summary_of(retry_logs.FAILED_ALL_TRIES_AND_A_CRASH)
        failed = [line for line in lines if line.startswith("FAILED ")]
        self.assertEqual(len(failed), 1)
        self.assertIn("CountWordingTests.testAlways at CountWordingTests.swift:126", failed[0])
        self.assertIn("fails on every try", failed[0])
        self.assertIn("RETRIED CountWordingTests.testFlaky passed on try 2 of 3", lines)
        self.assertEqual(lines[-1], "FAILED")

    def test_a_failed_result_with_text_in_front_of_it_still_names_the_test(self):
        """Another process's log text before a result line (no error line printed) must not hide which test failed."""
        lines = summary_of(
            "Test Case '-[TextMouthProductionTests.AUITests testX]' started.\n"
            "2026-11-22 09:10:26.3+0000 TextMouth[1:2] [AMCP] skippingTest Case "
            "'-[TextMouthProductionTests.AUITests testX]' failed (0.161 seconds).\n"
            "Executed 1 test, with 1 failure (0 unexpected) in 0.2 (0.2) seconds\n")
        self.assertIn("FAILED AUITests.testX", lines)

    def test_a_crash_is_still_a_crash_and_a_failure(self):
        lines = summary_of(retry_logs.FAILED_ALL_TRIES_AND_A_CRASH)
        self.assertTrue(any(line.startswith("CRASH") for line in lines))

    def test_a_crash_during_a_retry_fails_the_run(self):
        summary = testkit.summarize_log(retry_logs.CRASH_DURING_A_RETRY, ROOT)
        self.assertFalse(summary.passed)
        self.assertIsNotNone(summary.crash)

    def test_the_executed_line_counts_tests_not_tries(self):
        summary = testkit.summarize_log(retry_logs.FAILED_ALL_TRIES_AND_A_CRASH, ROOT)
        # testBooks, testAlways and testFlaky have results: 3 tests (xcodebuild says 8), 1 final failure (it says 4).
        self.assertEqual((summary.executed, summary.failures), (3, 1))

    def test_a_log_without_retries_is_read_as_before(self):
        log = ("Test Case '-[M.C testOne]' passed (0.1 seconds).\n\t Executed 13 tests, with 1 test skipped and 0 failures"
               " (0 unexpected) in 0.5 (0.6) seconds\n** TEST SUCCEEDED **\n")
        lines = summary_of(log)
        self.assertEqual(lines[0], "Executed 13 tests, with 1 test skipped and 0 failures (0 unexpected) in 0.5 (0.6) seconds")
        self.assertFalse(any(line.startswith("RETRIED") for line in lines))


class RunnerAndSuiteReadingTests(unittest.TestCase):
    """The runner's and the standalone suite's reading of a log."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def log(self, text):
        path = self.folder / "run.log"
        path.write_text(text)
        return path

    def test_a_pass_on_a_later_try_passes_though_its_suite_line_says_failed(self):
        self.assertTrue(test_results.tests_all_passed(self.log(retry_logs.PASSED_ON_TRY_TWO)))

    def test_a_test_that_failed_every_try_does_not_pass(self):
        # The same log with the second try failing too: its last result is a failure.
        self.assertFalse(test_results.tests_all_passed(self.log(retry_logs.PASSED_ON_TRY_TWO.replace(PASS_LINE, FAIL_LINE))))

    def test_a_restart_during_a_retry_does_not_pass(self):
        self.assertFalse(test_results.tests_all_passed(self.log(retry_logs.CRASH_DURING_A_RETRY)))

    def test_the_suite_judge_passes_a_pass_on_a_later_try_and_names_it(self):
        out = io.StringIO()
        # The suite's command is `xcodebuild test`, whose own verdict has no EXECUTE in it.
        passed = retry_logs.PASSED_ON_TRY_TWO.replace("TEST EXECUTE SUCCEEDED", "TEST SUCCEEDED")
        with redirect_stdout(out):
            self.assertEqual(run_suite.judge_log(str(self.log(passed))), 0)
        self.assertIn("RETRIED CountWordingTests.testFlaky passed on try 2 of 3", out.getvalue())

    def test_the_suite_judge_fails_a_test_that_failed_every_try(self):
        with redirect_stdout(io.StringIO()):
            self.assertEqual(run_suite.judge_log(str(self.log(retry_logs.FAILED_ALL_TRIES_AND_A_CRASH))), 1)

    def test_the_summary_keeps_the_retried_tests_apart(self):
        output = "\n".join(summary_of(retry_logs.PASSED_ON_TRY_TWO))
        verdict, executed, failures, _, _ = test_results.summarize(output)
        self.assertEqual((verdict, failures), ("PASSED", []))
        self.assertTrue(executed.startswith("Executed 2 tests"))
        self.assertIn("RETRIED CountWordingTests.testFlaky passed on try 2 of 3", output.splitlines())


class TimeAllowanceTests(unittest.TestCase):
    """The Mac timeout quoted on the board (#6291, runs 43764147812 and 43771704246), with the bundle restored: run
    43764147812's job log, whose artifacts have expired, shows the line's start with that bundle."""

    NAME = "PersistenceFailureCenterTests.testAnOperationThatTakesTheWorkBeforeTheKeptRetrysTurnIsWaitedForToo"
    CASE = f"Test Case '-[TextMouthProductionTests.{NAME.replace('.', ' ')}]'"
    TIMEOUT = f"{CASE} exceeded execution time allowance of 2 minutes. The test may have hung.\n"
    # What the summary says of a test stopped at its allowance, in the iPhone summary's words (run-ios-ui-tests.py).
    WHY = "at (no location): exceeded execution time allowance of 2 minutes"
    # An assertion of the same test, in a made-up checkout.
    ERROR = (f"/Users/reader/TextMouth/TextMouthProductionTests/PersistenceFailureCenterTests.swift:88: error: "
             f"-[TextMouthProductionTests.{NAME.replace('.', ' ')}] : XCTAssertTrue failed - the kept retry never ran\n")

    def test_a_timeout_without_a_location_reaches_the_summary_once(self):
        """A test may never finish or may print a late result after XCTest has failed that try."""
        for start in ("started.", "started (Iteration 1 of 3)."):
            for late in ("", "failed", "passed"):
                with self.subTest(start=start, late=late):
                    log = f"{self.CASE} {start}\n" + self.TIMEOUT
                    if late:
                        log += f"{self.CASE} {late} (121.000 seconds).\n"
                    log += ("Test Case '-[M.ReaderTests testRead]' passed (0.001 seconds).\n"
                            "Executed 2 tests, with 1 failure (0 unexpected) in 121.0 (121.0) seconds\n")
                    self.assertEqual(test_results.summarize("\n".join(summary_of(log)))[2], [f"FAILED {self.NAME} {self.WHY}"])
                    self.assertEqual(merge_shards.case_counts(log), (2, 0, 1))
                    self.assertEqual(test_tries.outcomes(log)[self.NAME].results, ("failed",))

    def test_the_line_says_the_allowance_unless_an_error_came_first(self):
        """The first message is the cause, as on the iPhone (TL38): an assertion made before the allowance ran out keeps
        its place and words, and an error that the allowance's end caused afterwards does not replace the allowance."""
        for start in ("started.", "started (Iteration 1 of 3)."):
            with self.subTest(start=start):
                head = f"{self.CASE} {start}\n"
                before = [line for line in summary_of(head + self.ERROR + self.TIMEOUT) if line.startswith("FAILED ")]
                self.assertEqual(before, [f"FAILED {self.NAME} at PersistenceFailureCenterTests.swift:88: "
                                          "XCTAssertTrue failed - the kept retry never ran"])
                after = [line for line in summary_of(head + self.TIMEOUT + self.ERROR) if line.startswith("FAILED ")]
                self.assertEqual(after, [f"FAILED {self.NAME} {self.WHY}"])

    def test_the_allowance_words_go_only_to_the_test_they_name(self):
        """A last line cut after "allowance of" still names its test, and a failed result glued in front of another
        test's allowance (two processes' output on one line) does not take that allowance's words."""
        cut = f"{self.CASE} started.\n{self.CASE} exceeded execution time allowance of "
        self.assertEqual([line for line in summary_of(cut) if line.startswith("FAILED ")],
                         [f"FAILED {self.NAME} at (no location): exceeded execution time allowance of"])
        glued = "Test Case '-[M.ReaderTests testRead]' failed (0.001 seconds)." + self.TIMEOUT
        self.assertNotIn("allowance", "\n".join(line for line in summary_of(glued) if "ReaderTests" in line))

    def test_a_new_try_after_a_timeout_can_pass(self):
        """Only a new try can replace the timeout with a pass."""
        log = (f"{self.CASE} started (Iteration 1 of 3).\n{self.TIMEOUT}"
               f"{self.CASE} started (Iteration 2 of 3).\n{self.CASE} passed (0.001 seconds).\n")
        outcome = test_tries.outcomes(log)[self.NAME]
        self.assertEqual((outcome.results, outcome.unread, outcome.result), (("failed", "passed"), 0, "passed"))
        self.assertEqual(merge_shards.case_counts(log), (1, 0, 0))


class PitchTryLines:
    """The lines of one made-up test's tries, in the forms of the trains' logs, for the test classes below."""

    PREFIX = "Test Case '-[TextMouthProductionTests.PitchTests testPitch]'"
    ERROR = ("/Users/reader/TextMouth/TextMouthProductionTests/PitchTests.swift:12: error: "
             "-[TextMouthProductionTests.PitchTests testPitch] : XCTAssertTrue failed - the pitch is wrong\n")
    # The line a summary gives the test when ERROR is its first failure.
    FAILED_LINE = "FAILED PitchTests.testPitch at PitchTests.swift:12: XCTAssertTrue failed - the pitch is wrong"
    # The command a log begins with, the Mac's as train 1217-1621's log shows it, with the arguments that do not matter
    # here left out. Every Mac run retries a failed test; a request's "test_iterations" runs every test that many times.
    COMMAND = ("Command line invocation:\n    /Applications/Xcode_27.2.app/Contents/Developer/usr/bin/xcodebuild test "
               "-project TextMouth.xcodeproj -scheme TextMouth -destination platform=macOS {settings} "
               "-test-timeouts-enabled YES \"-only-testing:TextMouthProductionTests/PitchTests\"\n\n")
    RETRIES = COMMAND.format(settings="-retry-tests-on-failure -test-iterations 3")

    def hunt(self, count):
        """The command of a run that asked for every test `count` times."""
        return self.COMMAND.format(settings=f"-test-iterations {count}")

    def started(self, number, of=3):
        """The line that starts try `number` of `of`."""
        return f"{self.PREFIX} started (Iteration {number} of {of}).\n"

    def result(self, word):
        """A try's result line: `word` is passed, failed or skipped."""
        return f"{self.PREFIX} {word} (0.5 seconds).\n"

    def tries(self, count, *words):
        """The lines of tries of `count`, try n ending with words[n - 1], each failure with its assertion line first."""
        return "".join(self.started(n, count) + (self.ERROR if word == "failed" else "") + self.result(word)
                       for n, word in enumerate(words, 1))


class CutLinesAndIterationRunsTests(PitchTryLines, unittest.TestCase):
    """TL66: a cut result line hides no try, and a deliberate iteration run is no retry. The excerpts are made here,
    in the form of train 1212-0856's log (a failed try whose line lost its start to a log splice)."""

    # The failed result as the splice left it: only the end of the line survives, and app log lines surround it.
    SPLICED = ("2026-12-12 14:23:25.9+0000 TextMouth[1:2] [] noise\n"
               "itchTests testPitch]' failed (23.342 seconds).\n")

    def test_a_spliced_failure_line_does_not_hide_the_retry(self):
        log = self.started(1) + self.SPLICED + self.started(2) + self.result("passed")
        found = test_tries.outcomes(log)["PitchTests.testPitch"]
        self.assertEqual((found.result, found.tries, found.unread, found.results), ("passed", 2, 1, ("failed", "passed")))
        self.assertEqual([test_tries.retried_line(o) for o in test_tries.retried(test_tries.outcomes(log))],
                         ["RETRIED PitchTests.testPitch passed on try 2 of 3 (1 failed try's result line unreadable, counted as failed)"])
        lines = summary_of(log + "\t Executed 2 tests, with 1 failure (0 unexpected) in 1.0 (1.0) seconds\n")
        self.assertTrue(any(line.startswith("RETRIED PitchTests.testPitch") for line in lines))

    def test_a_retry_seen_only_through_started_lines_counts_each_unread_try(self):
        # Tries 1 and 2 have no readable result; try 3 passed.
        log = self.started(1) + self.started(2) + self.started(3) + self.result("passed")
        found = test_tries.outcomes(log)["PitchTests.testPitch"]
        self.assertEqual((found.result, found.tries, found.unread), ("passed", 3, 2))

    def test_a_first_try_lost_whole_still_counts_by_the_iteration_number(self):
        # TL66's check, finding 1: try 1's STARTED line and its result line are both gone; "Iteration 2" remains.
        log = self.started(2) + self.result("passed")
        found = test_tries.outcomes(log)["PitchTests.testPitch"]
        self.assertEqual((found.result, found.tries, found.unread, found.results), ("passed", 2, 1, ("failed", "passed")))
        self.assertEqual(len(test_tries.retried(test_tries.outcomes(log))), 1)
        # Tries 1 and 2 lost whole, try 3 failed: three tries, and no retry to report.
        lost_two = test_tries.outcomes(self.started(3) + self.result("failed"))["PitchTests.testPitch"]
        self.assertEqual((lost_two.result, lost_two.tries, lost_two.unread), ("failed", 3, 2))

    def test_a_crashed_first_try_followed_by_a_fresh_first_try_is_no_retry(self):
        # A start with no result (a crash), then the same name starting at Iteration 1 again: nothing was retried, and the
        # crashed try is the one unfinished.
        found = test_tries.outcomes(self.started(1) + self.started(1) + self.result("passed"))
        self.assertEqual(tuple(found["PitchTests.testPitch"])[1:], ("passed", 1, 3, ("passed",), 0, False, 1))
        self.assertEqual(test_tries.retried(found), [])

    def test_a_name_seen_twice_with_a_cut_line_does_not_turn_a_retry_run_into_an_iteration_run(self):
        # TL66's check, finding 2: the test passed once, then the log holds it again (another shard's log joined
        # on) with its first try's result cut. The earlier pass is not the try before Iteration 2.
        other = self.PREFIX.replace("PitchTests testPitch", "OtherTests testOther")
        log = (self.started(1) + self.result("passed") + self.started(1) + self.SPLICED + self.started(2)
               + self.result("passed") + f"{other} started (Iteration 1 of 3).\n{other} failed (0.5 seconds).\n"
               + f"{other} started (Iteration 2 of 3).\n{other} passed (0.5 seconds).\n")
        found = test_tries.outcomes(log)
        self.assertFalse(test_tries.is_iteration_run(found))
        self.assertEqual((found["PitchTests.testPitch"].results, found["PitchTests.testPitch"].unread),
                         (("passed", "failed", "passed"), 1))
        self.assertEqual([o.name for o in test_tries.retried(found)], ["PitchTests.testPitch", "OtherTests.testOther"])
        # The second appearance's first try lost whole, STARTED line and all, is still counted from its own start.
        whole = test_tries.outcomes(self.started(1) + self.result("passed") + self.started(1) + self.started(3)
                                    + self.result("passed"))["PitchTests.testPitch"]
        self.assertEqual((whole.results, whole.unread, whole.iterated),
                         (("passed", "failed", "failed", "passed"), 2, False))

    def test_a_last_try_with_no_result_is_not_invented(self):
        # A crash on the only try: the host restarts and the test has no result, as before.
        self.assertEqual(test_tries.outcomes(self.started(1)), {})

    def test_every_try_passing_in_an_iteration_run_is_no_retry(self):
        log = "".join(self.started(n, 4) + self.result("passed") for n in range(1, 5))
        found = test_tries.outcomes(log)
        self.assertTrue(test_tries.is_iteration_run(found))
        self.assertEqual(test_tries.retried(found), [])
        self.assertEqual(test_tries.counts(found), (4, 0, 0))
        lines = summary_of(log + "\t Executed 4 tests, with 0 failures (0 unexpected) in 1.0 (1.0) seconds\n")
        self.assertFalse(any(line.startswith("RETRIED") for line in lines))
        self.assertIn("ITERATIONS 1 tests ran up to 4 times each (4 tries, 0 failed); not retries", lines)
        self.assertEqual(lines[0], "Executed 4 tests, with 0 tests skipped and 0 failures (0 unexpected) in 1.0 (1.0) seconds")

    def test_a_failed_iteration_fails_the_test_though_a_later_one_passed(self):
        log = (self.started(1, 3) + self.result("passed") + self.started(2, 3) + self.result("failed")
               + self.started(3, 3) + self.result("passed"))
        found = test_tries.outcomes(log)
        self.assertEqual(found["PitchTests.testPitch"].result, "failed")
        self.assertEqual(test_tries.counts(found), (3, 0, 1))
        self.assertIn("FAILED PitchTests.testPitch", summary_of(log + "\t Executed 3 tests, with 1 failure (0 unexpected) in 1.0 (1.0) seconds\n"))

    def test_the_merged_shards_count_every_iteration(self):
        log = (self.started(1, 3) + self.result("passed") + self.started(2, 3) + self.result("failed")
               + self.started(3, 3) + self.result("passed"))
        self.assertEqual(merge_shards.case_counts(log), (3, 0, 1))

    def test_plain_pass_and_plain_fail_are_unchanged(self):
        passed = test_tries.outcomes(self.started(1) + self.result("passed"))["PitchTests.testPitch"]
        self.assertEqual((passed.result, passed.tries, passed.unread, passed.iterated), ("passed", 1, 0, False))
        failed = test_tries.outcomes("".join(self.started(n) + self.result("failed") for n in (1, 2, 3)))
        self.assertEqual((failed["PitchTests.testPitch"].result, failed["PitchTests.testPitch"].tries), ("failed", 3))
        self.assertIsNone(test_tries.iterated_line(failed))


class IterationSettingTests(PitchTryLines, unittest.TestCase):
    """TL71's first item: whether a run repeated every test on purpose is the run's own setting, read from the command
    its log begins with (or given by the caller), and the order of the tries is only the fallback."""

    def test_a_hunt_of_2_whose_first_try_failed_is_a_failure_and_no_retry(self):
        log = self.hunt(2) + self.tries(2, "failed", "passed")
        found = test_tries.outcomes(log)
        self.assertEqual(found["PitchTests.testPitch"].result, "failed")
        self.assertEqual(test_tries.retried(found), [])
        self.assertEqual(test_tries.counts(found), (2, 0, 1))
        lines = summary_of(log + "\t Executed 2 tests, with 1 failure (0 unexpected) in 1.0 (1.0) seconds\n"
                           "** TEST FAILED **\n")
        self.assertEqual(lines[0], "Executed 2 tests, with 0 tests skipped and 1 failures (0 unexpected) in 1.0 (1.0) seconds")
        self.assertIn(self.FAILED_LINE, lines)
        self.assertIn("ITERATIONS 1 tests ran up to 2 times each (2 tries, 1 failed); not retries", lines)
        self.assertFalse(any(line.startswith("RETRIED") for line in lines), lines)
        self.assertEqual(merge_shards.case_counts(log), (2, 0, 1))

    def test_two_failures_then_a_pass_are_two_failures(self):
        found = test_tries.outcomes(self.hunt(3) + self.tries(3, "failed", "failed", "passed"))
        self.assertEqual((found["PitchTests.testPitch"].result, test_tries.counts(found)), ("failed", (3, 0, 2)))

    def test_20_failed_iterations_are_20_tries_and_20_failures(self):
        log = self.hunt(20) + self.tries(20, *["failed"] * 20)
        self.assertEqual(test_tries.counts(test_tries.outcomes(log)), (20, 0, 20))
        self.assertEqual(merge_shards.case_counts(log), (20, 0, 20))
        lines = summary_of(log + "\t Executed 20 tests, with 20 failures (0 unexpected) in 1.0 (1.0) seconds\n")
        self.assertIn("ITERATIONS 1 tests ran up to 20 times each (20 tries, 20 failed); not retries", lines)

    def test_a_retry_runs_command_outweighs_the_order_of_its_tries(self):
        # A try 2 straight after a pass, which the order rule reads as an iteration run: the command says retries.
        found = test_tries.outcomes(self.RETRIES + self.tries(3, "passed", "passed"))
        self.assertFalse(test_tries.is_iteration_run(found))
        self.assertTrue(test_tries.is_iteration_run(test_tries.outcomes(self.tries(3, "passed", "passed"))))
        # And a retry run's pass on try 2 stays a retry.
        retry = test_tries.outcomes(self.RETRIES + self.tries(3, "failed", "passed"))
        self.assertEqual([test_tries.retried_line(o) for o in test_tries.retried(retry)],
                         ["RETRIED PitchTests.testPitch passed on try 2 of 3"])

    def test_the_caller_can_give_the_setting(self):
        # The iPhone's runner knows it from the request, and its log's many commands say nothing of it.
        found = test_tries.outcomes(self.tries(2, "failed", "passed"), iterations=True)
        self.assertEqual((found["PitchTests.testPitch"].result, found["PitchTests.testPitch"].iterated), ("failed", True))
        found = test_tries.outcomes(self.tries(3, "passed", "passed"), iterations=False)
        self.assertFalse(test_tries.is_iteration_run(found))

    def test_each_command_is_read_for_its_setting(self):
        iphone = ("Command line invocation:\n    /Applications/Xcode_27.2.app/Contents/Developer/usr/bin/xcodebuild "
                  "test-without-building -project TextMouth.xcodeproj -scheme TextMouthiOS -parallel-testing-enabled NO "
                  "-test-timeouts-enabled YES CODE_SIGNING_ALLOWED=NO\n")
        # The Mac's interface tests build the app first, by a command that runs no test (TL143).
        build = "Command line invocation:\n    /usr/bin/xcodebuild build -scheme TextMouth -derivedDataPath build/test/app\n\n"
        cases = {build: None, build + self.hunt(3): True, build + self.RETRIES: False,
                 self.RETRIES: False, self.hunt(3): True, self.hunt(1): False, iphone: False, iphone * 2: False,
                 self.hunt(2) + self.hunt(2): True, self.RETRIES + self.hunt(3): None, "": None,
                 "Command line invocation: nothing on the next line\n\n": None}
        for text, asked in cases.items():
            with self.subTest(text=text[-90:]):
                self.assertIs(test_tries.iterations_asked(text), asked)


class CutLastTryTests(PitchTryLines, unittest.TestCase):
    """TL71's third item: a test's last try whose result line is lost counts as failed when an assertion failed in it,
    and testkit names the test with the assertion's words. The cut is train 1212-0856's: the result line lost its start."""

    CUT_FAILURE = "itchTests testPitch]' failed (0.5 seconds).\n"

    def test_an_iteration_runs_cut_last_try_with_its_assertion_is_a_failure(self):
        log = self.hunt(3) + self.tries(3, "passed", "passed") + self.started(3, 3) + self.ERROR + self.CUT_FAILURE
        found = test_tries.outcomes(log)
        pitch = found["PitchTests.testPitch"]
        self.assertEqual((pitch.result, pitch.results, pitch.unread), ("failed", ("passed", "passed", "failed"), 1))
        self.assertEqual(test_tries.counts(found), (3, 0, 1))
        self.assertEqual(merge_shards.case_counts(log), (3, 0, 1))
        lines = summary_of(log + "\t Executed 3 tests, with 1 failure (0 unexpected) in 1.5 (1.5) seconds\n"
                           "** TEST FAILED **\n")
        self.assertEqual(lines[0], "Executed 3 tests, with 0 tests skipped and 1 failures (0 unexpected) in 1.5 (1.5) seconds")
        self.assertIn(self.FAILED_LINE, lines)
        self.assertIn("ITERATIONS 1 tests ran up to 3 times each (3 tries, 1 failed; 1 failed try's result line unreadable, "
                      "counted as failed); not retries", lines)

    def test_a_retry_runs_cut_last_try_with_its_assertion_is_a_try(self):
        found = test_tries.outcomes(self.RETRIES + self.tries(3, "failed") + self.started(2) + self.ERROR + self.CUT_FAILURE)
        pitch = found["PitchTests.testPitch"]
        self.assertEqual((pitch.result, pitch.results, pitch.unread), ("failed", ("failed", "failed"), 1))

    def test_the_shards_summary_and_the_merge_count_a_retry_runs_cut_try_alike(self):
        # The test's only try lost its result line after its assertion failed, beside a test that passed. testkit names it
        # and counts it, and the shard merge, whose count replaces the shard summary's on the merged page, must too: it
        # counted only the result lines the log kept, so the merged page said 0 failures under the shard's FAILED line.
        other = "Test Case '-[TextMouthProductionTests.OtherTests testOther]' "
        log = (self.RETRIES + f"{other}started (Iteration 1 of 3).\n{other}passed (0.1 seconds).\n" + self.started(1)
               + self.ERROR + self.CUT_FAILURE + "Test Suite 'Selected tests' failed at 2026-12-17 20:00:00.000.\n"
               + "\t Executed 2 tests, with 1 failure (0 unexpected) in 0.6 (0.6) seconds\n** TEST FAILED **\n")
        lines = summary_of(log)
        self.assertEqual(lines[0], "Executed 2 tests, with 0 tests skipped and 1 failures (0 unexpected) in 0.6 (0.6) seconds")
        self.assertIn(self.FAILED_LINE, lines)
        self.assertEqual(merge_shards.case_counts(log), (2, 0, 1))

    def test_a_cut_last_try_with_no_assertion_stays_out(self):
        # Nothing says how it ended: a crash, which a summary names on its own line, or a pass whose line was cut.
        found = test_tries.outcomes(self.hunt(3) + self.tries(3, "passed", "passed") + self.started(3, 3) + self.CUT_FAILURE)
        self.assertEqual(found["PitchTests.testPitch"].results, ("passed", "passed"))
        # An assertion of another test, or of this one before its try began, is no sign of how it ended.
        other = self.ERROR.replace("PitchTests testPitch", "OtherTests testOther")
        found = test_tries.outcomes(self.hunt(3) + self.ERROR + self.tries(3, "passed") + self.started(2, 3) + other)
        self.assertEqual(found["PitchTests.testPitch"].results, ("passed",))

    def test_a_try_that_never_ended_is_unfinished_and_a_failure_only_when_the_caller_asks(self):
        # The Mac's summary leaves it out (a crash has its own line); the iPhone's runner fails a test that never ended.
        log = self.hunt(3) + self.tries(3, "passed", "passed") + self.started(3, 3)
        mac = test_tries.outcomes(log)["PitchTests.testPitch"]
        self.assertEqual((mac.result, mac.results, mac.unfinished), ("passed", ("passed", "passed"), 1))
        iphone = test_tries.outcomes(log, unfinished_failed=True)["PitchTests.testPitch"]
        self.assertEqual((iphone.result, iphone.results, iphone.unfinished, iphone.unread),
                         ("failed", ("passed", "passed", "failed"), 1, 0))
        # A test whose only try never ended has an outcome only when it fails.
        only = self.hunt(3) + self.started(1, 3)
        self.assertEqual(test_tries.outcomes(only), {})
        self.assertEqual(test_tries.outcomes(only, unfinished_failed=True)["PitchTests.testPitch"].results, ("failed",))


class FailureThenSkipTests(PitchTryLines, unittest.TestCase):
    """TL71's fifth item: a test that failed a try and skipped the next is named on a RETRIED line, as a later pass is,
    though xcodebuild calls the run a success; so is one whose try ran out of time before the skip."""

    TIMEOUT = ("Test Case '-[TextMouthProductionTests.PitchTests testPitch]' exceeded execution time allowance of 2 minutes. "
               "The test may have hung; try to restructure it so that it is quicker.\n")
    SUCCEEDED = "\t Executed 2 tests, with 1 failure (0 unexpected) in 1.0 (1.0) seconds\n** TEST SUCCEEDED **\n"

    def test_a_failure_then_a_skip_is_named(self):
        lines = summary_of(self.RETRIES + self.tries(3, "failed", "skipped") + self.SUCCEEDED)
        self.assertIn("RETRIED PitchTests.testPitch skipped on try 2 of 3", lines)
        self.assertEqual(lines[0], "Executed 1 tests, with 1 tests skipped and 0 failures (0 unexpected) in 1.0 (1.0) seconds")
        self.assertEqual(lines[-1], "PASSED", "xcodebuild's verdict stands")

    def test_a_timeout_then_a_skip_is_named(self):
        log = self.RETRIES + self.started(1) + self.TIMEOUT + self.started(2) + self.result("skipped")
        self.assertIn("RETRIED PitchTests.testPitch skipped on try 2 of 3", summary_of(log + self.SUCCEEDED))

    def test_a_test_that_never_failed_was_not_retried(self):
        # The same test twice in one log (a bundle run again), each time passing or skipping at once.
        for word in ("passed", "skipped"):
            twice = self.RETRIES + self.tries(3, word) + self.tries(3, word)
            self.assertEqual(test_tries.retried(test_tries.outcomes(twice)), [], word)


class SharedLineTests(PitchTryLines, unittest.TestCase):
    """TL71's sixth item and its last comment: two lines the reader reads, printed on one line, are both read, in order."""

    TIMEOUT = ("Test Case '-[TextMouthProductionTests.PitchTests testPitch]' exceeded execution time allowance of 2 minutes. "
               "The test may have hung; try to restructure it so that it is quicker.")

    @staticmethod
    def glued(*lines):
        """The lines with no end of line between them, as one line."""
        return "".join(line.rstrip("\n") for line in lines) + "\n"

    def test_a_result_glued_to_the_next_tries_start_is_read(self):
        log = self.RETRIES + self.started(1) + self.ERROR + self.glued(self.result("failed"), self.started(2)) + self.result("passed")
        pitch = test_tries.outcomes(log)["PitchTests.testPitch"]
        self.assertEqual((pitch.result, pitch.results, pitch.unread), ("passed", ("failed", "passed"), 0))
        self.assertIn("RETRIED PitchTests.testPitch passed on try 2 of 3", summary_of(log + "** TEST SUCCEEDED **\n"))
        # In a hunt, the glued pass is a try like any other.
        hunt = self.hunt(2) + self.glued(self.started(1, 2), self.result("passed"), self.started(2, 2)) + self.result("passed")
        self.assertEqual(test_tries.counts(test_tries.outcomes(hunt)), (2, 0, 0))

    def test_a_time_allowance_glued_to_its_own_late_pass_is_a_failure(self):
        log = self.RETRIES + self.started(1) + self.glued(self.TIMEOUT, self.result("passed"))
        pitch = test_tries.outcomes(log)["PitchTests.testPitch"]
        self.assertEqual((pitch.result, pitch.results), ("failed", ("failed",)))
        self.assertEqual(merge_shards.case_counts(log), (1, 0, 1))
        lines = summary_of(log + "\t Executed 1 test, with 1 failure (0 unexpected) in 120.5 (120.5) seconds\n"
                           "** TEST FAILED **\n")
        self.assertIn("FAILED PitchTests.testPitch at (no location): exceeded execution time allowance of 2 minutes", lines)


class UnreadTriesTests(PitchTryLines, unittest.TestCase):
    """TL71's last item: the note on tries whose result line was lost has its plural, and an iteration run gives it too."""

    def test_two_unread_tries_are_counted_in_the_plural(self):
        found = test_tries.outcomes(self.RETRIES + self.started(3) + self.result("passed"))
        self.assertEqual([test_tries.retried_line(o) for o in test_tries.retried(found)],
                         ["RETRIED PitchTests.testPitch passed on try 3 of 3 (2 failed tries' result lines unreadable, "
                          "counted as failed)"])

    def test_an_iteration_run_says_how_many_failed_tries_were_unreadable(self):
        log = self.hunt(3) + self.tries(3, "passed") + self.started(2, 3) + self.started(3, 3) + self.result("passed")
        lines = summary_of(log + "\t Executed 2 tests, with 0 failures (0 unexpected) in 1.0 (1.0) seconds\n")
        self.assertIn("ITERATIONS 1 tests ran up to 3 times each (3 tries, 1 failed; 1 failed try's result line unreadable, "
                      "counted as failed); not retries", lines)


class SplitLinesTests(PitchTryLines, unittest.TestCase):
    """TL71's second item and TL48: every reader of a log's tries puts back the lines the app's own log lines cut in two
    (app_log_lines.rejoin) before it reads them. The cut is TL48's: "Tes", the app's whole line, then "t Case ...". The
    iPhone runner's reading of TL48's own lines is in test_run_ios_ui_tests.py."""

    # A pass cut in two by the app's line, as train 1205-1453's was.
    CUT_PASS = "Tes" + split_logs.VOICES + "t Case '-[TextMouthProductionTests.PitchTests testPitch]' passed (0.5 seconds).\n"

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def iterations_with_a_cut_middle_pass(self):
        """Three iterations that all passed, the second's result cut in two."""
        return (self.started(1) + self.result("passed") + self.started(2) + self.CUT_PASS + self.started(3)
                + self.result("passed"))

    def retry_with_a_cut_last_pass(self):
        """A test that failed its first try and passed its second, the pass cut in two, its suite line saying failed."""
        return (self.started(1) + self.ERROR + self.result("failed") + self.started(2) + self.CUT_PASS
                + "Test Suite 'Selected tests' failed at 2026-12-17 20:00:00.000.\n"
                + "\t Executed 2 tests, with 1 failure (0 unexpected) in 1.0 (1.0) seconds\n")

    def test_an_iteration_run_whose_middle_pass_is_cut_reads_0_failures_and_passes(self):
        log = self.iterations_with_a_cut_middle_pass() + "\t Executed 3 tests, with 0 failures (0 unexpected) in 1.5 (1.5) seconds\n"
        lines = summary_of(log + "** TEST SUCCEEDED **\n")
        self.assertEqual(lines[0], "Executed 3 tests, with 0 tests skipped and 0 failures (0 unexpected) in 1.5 (1.5) seconds")
        self.assertIn("ITERATIONS 1 tests ran up to 3 times each (3 tries, 0 failed); not retries", lines)
        self.assertFalse(any(line.startswith("FAILED ") for line in lines), lines)
        self.assertEqual(lines[-1], "PASSED")
        self.assertEqual(merge_shards.case_counts(log), (3, 0, 0))

    def test_a_retry_whose_last_pass_is_cut_passes_and_is_listed_as_retried(self):
        lines = summary_of(self.retry_with_a_cut_last_pass() + "** TEST SUCCEEDED **\n")
        self.assertIn("RETRIED PitchTests.testPitch passed on try 2 of 3", lines)
        self.assertFalse(any(line.startswith("FAILED ") for line in lines), "no FAILED line under TEST SUCCEEDED")
        self.assertEqual(lines[-1], "PASSED")

    def test_the_runner_and_the_suite_read_a_cut_last_pass_as_a_pass(self):
        # A run stopped before xcodebuild's verdict: the runner judges it by the tests' last results.
        path = self.folder / "run.log"
        path.write_text(self.retry_with_a_cut_last_pass())
        self.assertTrue(test_results.tests_all_passed(path))
        printed = io.StringIO()
        with redirect_stdout(printed):
            run_suite.report_retried(path)
        self.assertEqual(printed.getvalue(), "run_suite: RETRIED PitchTests.testPitch passed on try 2 of 3\n")


class MergedShardsTests(unittest.TestCase):
    """merge_shards.py joins shards that retried."""

    def test_the_merge_counts_final_outcomes_and_lists_the_retried_apart(self):
        with tempfile.TemporaryDirectory() as folder:
            shards, out = Path(folder) / "shards", Path(folder) / "out"
            for number in (1, 2):
                shard = shards / f"shard-results-{number}"
                shard.mkdir(parents=True)
                (shard / "run-summary.txt").write_text("\n".join(summary_of(retry_logs.PASSED_ON_TRY_TWO)) + "\n")
                (shard / "run.log").write_text(retry_logs.PASSED_ON_TRY_TWO)
                (shard / "request.json").write_text(json.dumps({"areas": ["all"], "shards": 2}))
            self.assertTrue(merge_shards.merge(shards, out, 2))
            summary = (out / "run-summary.txt").read_text()
            self.assertIn("Executed 4 tests, with 0 tests skipped and 0 failures", summary)
            self.assertEqual(summary.count("RETRIED CountWordingTests.testFlaky passed on try 2 of 3"), 2)
            text = (out / "summary.md").read_text()
            self.assertIn("- Failures and errors: 0", text)
            self.assertIn("- Passed on a later try: 2", text)
            self.assertTrue(test_results.tests_all_passed(out / "run.log"))

    def test_the_merge_keeps_each_shards_iterations_line_apart_from_the_failures(self):
        # TL66's check, finding 3: a sharded iteration run's merged summaries say what the run was.
        prefix = "Test Case '-[TextMouthProductionTests.PitchTests testPitch]'"
        log = "".join(f"{prefix} started (Iteration {n} of 2).\n{prefix} passed (0.5 seconds).\n" for n in (1, 2))
        log += "\t Executed 2 tests, with 0 failures (0 unexpected) in 1.0 (1.0) seconds\n"
        line = "ITERATIONS 1 tests ran up to 2 times each (2 tries, 0 failed); not retries"
        with tempfile.TemporaryDirectory() as folder:
            shards, out = Path(folder) / "shards", Path(folder) / "out"
            shard = shards / "shard-results-1"
            shard.mkdir(parents=True)
            (shard / "run-summary.txt").write_text("\n".join([*summary_of(log), "PASSED"]) + "\n")
            (shard / "run.log").write_text(log)
            (shard / "request.json").write_text(json.dumps({"areas": ["all"], "shards": 1}))
            self.assertTrue(merge_shards.merge(shards, out, 1))
            self.assertIn(line, (out / "run-summary.txt").read_text().splitlines())
            text = (out / "summary.md").read_text()
            self.assertIn(f"- {line}", text.splitlines())
            self.assertIn("- Failures and errors: 0", text)
            self.assertIn("- Passed on a later try: 0", text)

    def test_a_retried_skip_gets_its_own_heading_in_the_merge_and_runner(self):
        # TL78: a test that failed on try 1 and skipped on try 2 must not sit under "Passed on a later try".
        skipped_log = retry_logs.PASSED_ON_TRY_TWO.replace(PASS_LINE, PASS_LINE.replace("passed", "skipped"))
        skipped_line = "RETRIED CountWordingTests.testFlaky skipped on try 2 of 3"
        runner_summary = "\n".join(summary_of(skipped_log)) + "\n"
        self.assertIn(skipped_line, runner_summary)
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            shards, out, runner_out = root / "shards", root / "out", root / "runner"
            shard = shards / "shard-results-1"
            shard.mkdir(parents=True)
            (shard / "run-summary.txt").write_text(runner_summary)
            (shard / "run.log").write_text(skipped_log)
            (shard / "request.json").write_text(json.dumps({"areas": ["all"], "shards": 1}))
            self.assertTrue(merge_shards.merge(shards, out, 1))
            merged_md = (out / "summary.md").read_text()
            self.assertIn("- Passed on a later try: 0\n", merged_md)
            self.assertIn(f"- Skipped on a later try: 1\n  - {skipped_line}\n", merged_md)

            runner_out.mkdir()
            import importlib.util
            spec = importlib.util.spec_from_file_location("run_on_runner_tl78", Path(test_command.AGENTS) / "run-on-runner.py")
            runner = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(runner)
            runner.write_results({"areas": ["all"], "classes": [], "full": False},
                                 runner_out, runner_summary, True, 5.0, left_out=0)
            runner_md = (runner_out / "summary.md").read_text()
            self.assertIn("- Passed on a later try: 0\n", runner_md)
            self.assertIn(f"- Skipped on a later try: 1\n  - {skipped_line}\n", runner_md)


if __name__ == "__main__":
    unittest.main()
