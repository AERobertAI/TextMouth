"""Tests of test_bundles.py: each test bundle's own result in a log of one xcodebuild run of several bundles (TL43).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

xcodebuild closes each bundle with its own Executed line and prints none for the run, so a reader that takes the last
Executed line counts the last bundle alone. The logs are in bundle_logs.py.
"""
import io
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

import bundle_logs

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import test_bundles  # noqa: E402  (imported by path, after sys.path is set)
import test_command  # noqa: E402

Totals = test_bundles.Totals
# A test of the host-free bundle that failed on its first try and passed on its second, in a run that retries.
RETRIED_MODULE_TEST = ("Test Case '-[TextMouthModuleTests.ModuleTests testOne]' failed (0.002 seconds).\n"
                       "Test Case '-[TextMouthModuleTests.ModuleTests testOne]' started (Iteration 2 of 3).\n"
                       "Test Case '-[TextMouthModuleTests.ModuleTests testOne]' passed (0.001 seconds).")
FAILED_MODULE_TEST = "Test Case '-[TextMouthModuleTests.ModuleTests testOne]' failed (0.002 seconds)."


def retrying(text):
    """`text` as a run that retries prints it: each test starts its first try with an Iteration."""
    return text.replace("' started.", "' started (Iteration 1 of 3).")


def totals_of(text):
    """test_bundles.bundle_totals of a log's text."""
    return test_bundles.bundle_totals(text.splitlines())


class BundleTotalsTests(unittest.TestCase):
    """Each bundle's last suite line and the Executed line under it are its result."""

    def test_each_bundle_has_its_own_verdict_and_counts_in_the_order_they_ended(self):
        found = totals_of(bundle_logs.HOSTED_BUNDLE_FAILED)
        self.assertEqual(list(found), ["TextMouthModuleTests", "TextMouthProductionTests"])
        self.assertEqual(found["TextMouthModuleTests"], Totals("passed", 2, 0, 0, 0, 0.003, 0.003))
        self.assertEqual(found["TextMouthProductionTests"], Totals("failed", 3, 1, 1, 0, 0.477, 0.478))

    def test_singular_words_are_read(self):
        # "Executed 1 test, with 0 failures" and "with 1 test skipped and 1 failure".
        self.assertEqual(totals_of(bundle_logs.HOSTED_PASSED)["TextMouthProductionTests"].tests, 1)
        self.assertEqual(totals_of(bundle_logs.MODULE_FAILED)["TextMouthModuleTests"].failures, 1)

    def test_a_bundle_printed_again_counts_by_its_last_suite(self):
        # A test host that restarts prints its bundle's suite again; the last one stands, as the last Executed line does.
        again = bundle_logs.HOSTED_FAILED + bundle_logs.HOSTED_PASSED
        self.assertEqual(totals_of(again), {"TextMouthProductionTests": Totals("passed", 1, 0, 0, 0, 0.010, 0.011)})

    def test_a_suite_line_without_its_executed_line_counts_zeros(self):
        cut = "Test Suite 'TextMouthModuleTests.xctest' failed at 2026-12-04 20:15:41.621.\n"
        self.assertEqual(totals_of(cut), {"TextMouthModuleTests": Totals("failed", 0, 0, 0, 0, 0.0, 0.0)})
        # Another suite line before the Executed line ends the search: the bundle's numbers are not a later suite's.
        cut += "Test Suite 'Selected tests' failed at 2026-12-04 20:15:41.621.\n\t Executed 9 tests, with 0 failures\n"
        self.assertEqual(totals_of(cut)["TextMouthModuleTests"].tests, 0)

    def test_a_log_without_a_bundle_suite_has_no_bundles(self):
        self.assertEqual(totals_of("/r/TextMouth/A.swift:1:1: error: x\n** TEST FAILED **\n"), {})
        self.assertEqual(totals_of(""), {})

    def test_any_iterable_of_lines_is_read(self):
        self.assertEqual(test_bundles.bundle_totals(iter(bundle_logs.BOTH_PASSED.splitlines())),
                         totals_of(bundle_logs.BOTH_PASSED))


class RunLineTests(unittest.TestCase):
    """The run's Executed line adds up the bundles' counts and times."""

    def test_the_bundles_are_added_up_in_the_runs_words(self):
        self.assertEqual(test_bundles.run_line(totals_of(bundle_logs.HOSTED_BUNDLE_FAILED)),
                         "Executed 5 tests, with 1 tests skipped and 1 failures (0 unexpected) in 0.480 (0.481) seconds")

    def test_the_line_reads_back_as_an_executed_line(self):
        line = test_bundles.run_line(totals_of(bundle_logs.BOTH_PASSED))
        self.assertEqual(test_bundles.EXECUTED.search(line).groups(), ("3", "0", "0", "0", "0.013", "0.014"))

    def test_no_bundles_is_a_run_of_nothing(self):
        self.assertEqual(test_bundles.run_line({}),
                         "Executed 0 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.000 (0.000) seconds")


class WhenToAddUpTests(unittest.TestCase):
    """Only a log of several bundles of one run is added up; any other keeps its own last Executed line."""

    def test_several_bundles_are_added_up(self):
        lines = bundle_logs.HOSTED_BUNDLE_FAILED.splitlines()
        self.assertTrue(test_bundles.adds_up(test_bundles.bundle_totals(lines), "\n".join(lines[-20:])))
        self.assertEqual(test_bundles.run_executed_line(lines, "the last line"),
                         "Executed 5 tests, with 1 tests skipped and 1 failures (0 unexpected) in 0.480 (0.481) seconds")

    def test_one_bundle_keeps_its_last_line_as_its_reader_found_it(self):
        lines = (bundle_logs.HOSTED_FAILED + bundle_logs.CLOSING).splitlines()
        self.assertFalse(test_bundles.several(test_bundles.bundle_totals(lines)))
        self.assertEqual(test_bundles.run_executed_line(lines, "the last line"), "the last line")
        self.assertIsNone(test_bundles.run_executed_line([], None))

    def test_a_log_joined_from_shards_keeps_its_closing_line(self):
        # merge_shards.py ends a joined log with the run's own line, counted from every shard's Test Case lines.
        joined = (bundle_logs.BOTH_PASSED + "Test Suite 'All tests' passed at (merged from 2 shards).\n"
                  "\t Executed 3 tests, with 0 tests skipped and 0 failures (0 unexpected) in 1.000 (1.000) seconds\n"
                  "** TEST SUCCEEDED **\n").splitlines()
        self.assertFalse(test_bundles.adds_up(test_bundles.bundle_totals(joined), "\n".join(joined[-20:])))
        self.assertEqual(test_bundles.run_executed_line(joined, "the closing line"), "the closing line")


class AnyFailedTests(unittest.TestCase):
    """A bundle whose own last suite failed fails the run, whatever the last root suite says."""

    def test_a_first_bundle_that_failed_is_seen_behind_a_passing_last_one(self):
        self.assertTrue(test_bundles.any_failed(totals_of(bundle_logs.FIRST_FAILED_THEN_STOPPED)))

    def test_bundles_that_passed_did_not_fail(self):
        self.assertFalse(test_bundles.any_failed(totals_of(bundle_logs.BOTH_PASSED)))
        self.assertFalse(test_bundles.any_failed({}))


class UnfinishedTests(unittest.TestCase):
    """A bundle whose suite started more often than it ended is one the log ends inside: its run was stopped."""

    @staticmethod
    def unfinished(text):
        """test_bundles.unfinished of a log's text."""
        return test_bundles.unfinished(text.splitlines())

    def test_a_log_whose_bundles_all_ended_has_none(self):
        for text in (bundle_logs.BOTH_PASSED, bundle_logs.HOSTED_BUNDLE_FAILED, bundle_logs.FIRST_FAILED_THEN_STOPPED, ""):
            self.assertEqual(self.unfinished(text), [])

    def test_a_run_stopped_inside_its_last_bundle_names_it(self):
        self.assertEqual(self.unfinished(bundle_logs.HOSTED_PASSED_THEN_MODULE_STOPPED), ["TextMouthModuleTests"])

    def test_a_shard_stopped_inside_a_bundle_that_a_later_shard_ended_is_found(self):
        # A log joined from shards holds each shard's log in turn: the bundle started twice and ended once.
        self.assertEqual(self.unfinished(bundle_logs.MODULE_STOPPED + bundle_logs.MODULE_PASSED), ["TextMouthModuleTests"])

    def test_a_lost_start_line_hides_no_later_bundle(self):
        # The first launch's start line is lost; its end line must not cancel the second launch's start.
        lost = bundle_logs.MODULE_PASSED.replace("Test Suite 'TextMouthModuleTests.xctest' started", "Test Suite 'lost' started")
        self.assertEqual(self.unfinished(lost + bundle_logs.MODULE_STOPPED), ["TextMouthModuleTests"])

    def test_a_suite_line_after_the_apps_own_output_still_counts(self):
        # The app's log lines can end in the middle of a line, so a suite line may follow some of one.
        text = bundle_logs.BOTH_PASSED.replace("Test Suite 'TextMouthModuleTests.xctest' passed",
                                               "2026-12-04 05Test Suite 'TextMouthModuleTests.xctest' passed")
        self.assertEqual(self.unfinished(text), [])


class TheShardTimesTests(unittest.TestCase):
    """class_times.py, which balances the shards, times the classes of both bundles and never a bundle or a run."""

    def test_each_bundles_classes_are_timed(self):
        import class_times
        runs = class_times.class_runs(bundle_logs.HOSTED_BUNDLE_FAILED)
        self.assertEqual({name: run.seconds for name, run in runs.items()}, {"ModuleTests": 0.003, "HostedTests": 0.478})


class LogReaderTestCase(unittest.TestCase):
    """Writes a log into a temporary folder for a reader that takes a path."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def log(self, text):
        """The path of a run.log holding `text`."""
        path = self.folder / "run.log"
        path.write_text(text, encoding="utf-8")
        return path


class TheTrainsJudgeTests(LogReaderTestCase):
    """build-train.py's tests_all_passed, which judges a run whose xcodebuild was stopped (on this Mac and on the
    runner), sees a bundle that failed behind a last bundle that passed, and a bundle the run was stopped inside."""

    def setUp(self):
        super().setUp()
        self.train = test_command.load_build_train()

    def test_two_bundles_that_passed_pass(self):
        self.assertTrue(self.train.tests_all_passed(self.log(bundle_logs.BOTH_PASSED)))

    def test_a_last_bundle_that_failed_fails(self):
        self.assertFalse(self.train.tests_all_passed(self.log(bundle_logs.HOSTED_BUNDLE_FAILED)))

    def test_a_first_bundle_that_failed_fails_though_the_last_root_suite_passed(self):
        # The last root suite passed and xcodebuild printed no verdict: before TL43 this read as passed.
        self.assertFalse(self.train.tests_all_passed(self.log(bundle_logs.FIRST_FAILED_THEN_STOPPED)))

    def test_a_first_bundle_whose_test_passed_on_a_later_try_passes(self):
        # Its bundle's suite says failed, as a retry's suite always does; the tests' last results decide.
        text = retrying(bundle_logs.FIRST_FAILED_THEN_STOPPED).replace(FAILED_MODULE_TEST, RETRIED_MODULE_TEST)
        self.assertTrue(self.train.tests_all_passed(self.log(text)))

    def test_a_first_bundle_whose_test_failed_every_try_fails(self):
        text = retrying(bundle_logs.FIRST_FAILED_THEN_STOPPED)
        self.assertFalse(self.train.tests_all_passed(self.log(text)))

    def test_a_run_stopped_inside_its_last_bundle_fails_though_the_first_passed(self):
        # The last root suite verdict is the hosted bundle's pass: before, this read as passed.
        self.assertFalse(self.train.tests_all_passed(self.log(bundle_logs.HOSTED_PASSED_THEN_MODULE_STOPPED)))

    def test_xcodebuilds_success_means_every_bundle_ended(self):
        # A bundle's end line split by the app's own output leaves its suite open to the count, and xcodebuild's
        # TEST SUCCEEDED still stands, as it did before there were two bundles.
        split = bundle_logs.BOTH_PASSED.replace("Test Suite 'TextMouthModuleTests.xctest' passed",
                                                "Test Suite 'TextMouthModuleTests.xc2026-12-04 05\ntest' passed")
        self.assertEqual(test_bundles.unfinished(split.splitlines()), ["TextMouthModuleTests"])
        self.assertTrue(self.train.tests_all_passed(self.log(split)))


class TheWatchdogsReadingTests(LogReaderTestCase):
    """build-train.py's tests_have_ended, by which a watchdog (the train's, the runner's, run_suite's) stops an
    xcodebuild that outlives its tests, waits for the last bundle's summary, not the first's."""

    def setUp(self):
        super().setUp()
        self.train = test_command.load_build_train()

    def test_a_log_that_ends_with_a_root_suites_summary_has_ended(self):
        for text in (bundle_logs.HOSTED_PASSED, bundle_logs.BOTH_PASSED, bundle_logs.HOSTED_BUNDLE_FAILED):
            self.assertTrue(self.train.tests_have_ended(self.log(text)))

    def test_a_bundle_started_after_a_root_suites_summary_has_not_ended(self):
        # Before, the hosted bundle's summary in the tail read as the end of the run's tests, so a quiet test of the
        # host-free bundle could see xcodebuild stopped three minutes into it.
        self.assertFalse(self.train.tests_have_ended(self.log(bundle_logs.HOSTED_PASSED_THEN_MODULE_STOPPED)))

    def test_a_log_without_a_root_suites_summary_has_not_ended(self):
        self.assertFalse(self.train.tests_have_ended(self.log(bundle_logs.MODULE_STOPPED)))


class TheSuitesJudgeTests(LogReaderTestCase):
    """run_suite.py's judge_log prints the run's Executed line, the bundles' added up, and the right exit status."""

    def judged(self, text):
        """(exit status, printed lines) of judge_log on a log holding `text`."""
        import run_suite  # Loaded here: it loads build-train.py when imported.
        out = io.StringIO()
        with redirect_stdout(out):
            status = run_suite.judge_log(str(self.log(text)))
        return status, out.getvalue().splitlines()

    def test_two_bundles_that_passed_print_both_counted(self):
        status, printed = self.judged(bundle_logs.BOTH_PASSED)
        self.assertEqual((status, printed[0]), (0, "Executed 3 tests, with 0 tests skipped and 0 failures "
                                                   "(0 unexpected) in 0.013 (0.014) seconds"))

    def test_a_failed_bundle_prints_both_counted_and_fails(self):
        status, printed = self.judged(bundle_logs.HOSTED_BUNDLE_FAILED)
        self.assertEqual((status, printed[0]), (1, "Executed 5 tests, with 1 tests skipped and 1 failures "
                                                   "(0 unexpected) in 0.480 (0.481) seconds"))

    def test_a_stopped_run_whose_first_bundle_failed_fails(self):
        status, _printed = self.judged(bundle_logs.FIRST_FAILED_THEN_STOPPED)
        self.assertEqual(status, 1)

    def test_a_run_stopped_inside_its_last_bundle_fails(self):
        status, _printed = self.judged(bundle_logs.HOSTED_PASSED_THEN_MODULE_STOPPED)
        self.assertEqual(status, 1)

    def test_one_bundle_prints_its_last_executed_line_as_before(self):
        status, printed = self.judged(bundle_logs.HOSTED_PASSED + bundle_logs.CLOSING + "** TEST SUCCEEDED **\n")
        self.assertEqual((status, printed[0]), (0, "Executed 1 test, with 0 failures (0 unexpected) in 0.010 (0.012) seconds"))


if __name__ == "__main__":
    unittest.main()
