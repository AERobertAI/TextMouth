"""Tests of app_log_lines.py: the lines of a log that the app's own log lines cut in two, put back together (TL48, TL71).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

The logs are excerpts of trains' logs (split_logs.py) and lines made in their forms. The readers of the logs (testkit.py,
merge_shards.py, run-ios-ui-tests.py, test_results.py, run_suite.py) are tested with the same excerpts beside their own
tests, in test_test_tries.py, test_merge_shards.py and test_run_ios_ui_tests.py.
"""
import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

AGENTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(AGENTS))
import app_log_lines  # noqa: E402  (imported by path, after sys.path is set)
import split_logs  # noqa: E402
import testkit_path  # noqa: F401,E402  (puts Scripts/test on the path)
import testkit  # noqa: E402

# A whole app line in the form of train 1125-1123's, which cut an iPhone test's class name (TL17).
APP = "2026-11-25 17:06:45.859092+0000 TextMouth[65200:169312] [Client] XPC connection interrupted\n"
RESULT = "Test Case '-[TextMouthProductionTests.PitchTests testPitch]' passed (0.003 seconds).\n"


def cut(line, before, *app_lines):
    """`line` with the app lines put into it just before the first `before` in it."""
    at = line.index(before)
    return line[:at] + "".join(app_lines) + line[at:]


class RejoinTests(unittest.TestCase):
    """rejoin moves each app line that begins inside another line to the front of that line, and deletes nothing."""

    def test_tl48s_lines_read_whole_with_the_app_line_kept_in_front(self):
        self.assertEqual(app_log_lines.rejoin(split_logs.TL48), split_logs.TL48_REJOINED)

    def test_a_cut_in_the_module_name_of_train_1213_1651_is_mended(self):
        joined = app_log_lines.rejoin(split_logs.WINDOW_FOCUS)
        self.assertIn("\nTest Case '-[TextMouthProductionTests.WindowFocusPolicyTests "
                      "testEmptyBookmarkControlHasInteractiveFocusMetadata]' passed (0.001 seconds).\n", joined)
        self.assertTrue(joined.endswith("passed (0.001 seconds).\n"), "the FigAirPlay line went to the front of the line")

    def test_a_cut_anywhere_in_a_line_is_mended(self):
        for before in ("Test Case", "est Case", "t Case", "TextMouthProductionTests", ".PitchTests", " testPitch", "]'",
                       "passed", "sed (", "(0.003", "seconds).", ".\n"):
            with self.subTest(cut_before=before):
                self.assertEqual(app_log_lines.rejoin(cut(RESULT, before, APP)), APP + RESULT)

    def test_several_app_lines_in_one_line_go_in_front_in_the_order_they_came(self):
        other = APP.replace("XPC connection interrupted", "Another line")
        self.assertEqual(app_log_lines.rejoin(cut(cut(RESULT, "passed", APP), "Pitch", other)), other + APP + RESULT)
        self.assertEqual(app_log_lines.rejoin(cut(RESULT, "Pitch", APP, other, APP)), APP + other + APP + RESULT)

    def test_app_lines_cut_inside_their_stamp_and_their_id_are_mended_too(self):
        # Train 1213-0236: the line cut inside its [pid:tid] is whole after the first pass, and its own end lets the second
        # pass mend the line cut inside its time stamp.
        joined = app_log_lines.rejoin(split_logs.CUT_INSIDE_STAMP_AND_ID)
        self.assertIn(split_logs.ID_LINE, joined)
        self.assertIn(split_logs.STAMP_LINE, joined)
        self.assertEqual(sorted(joined), sorted(split_logs.CUT_INSIDE_STAMP_AND_ID), "every character is kept")

    def test_a_test_line_cut_by_an_app_line_that_was_itself_cut_is_mended(self):
        # The app line between the test line's halves is whole only once the line cut into its [pid:tid] is moved out.
        inner = "2026-11-25 17:06:45.900000+0000 TextMouth[65200:1] [] inner\n"
        outer_start, outer_end = "2026-11-25 17:06:45.859092+0000 TextMouth[65200:16", "9312] [Client] outer\n"
        log = cut(RESULT, "passed", outer_start, inner, outer_end)
        self.assertEqual(app_log_lines.rejoin(log), inner + outer_start + outer_end + RESULT)

    def test_lines_nothing_cut_are_left_as_they_are(self):
        whole = (RESULT + APP + "Test Suite 'Selected tests' passed at 2026-12-17 20:00:00.000.\n"
                 "\t Executed 1 test, with 0 failures (0 unexpected) in 0.003 (0.003) seconds\n** TEST SUCCEEDED **\n")
        for text in (whole, "", "no tests here\n", APP, APP.rstrip("\n"), split_logs.INSIDE_AN_APP_LINE):
            with self.subTest(text=text[:60]):
                self.assertEqual(app_log_lines.rejoin(text), text)

    def test_an_app_line_with_no_end_of_line_stays_where_it_is(self):
        # The log ends inside the app's line: there is no telling where the line it landed in goes on.
        text = "Test Case '-[M.PitchTests testPitch]' pa" + APP.rstrip("\n")
        self.assertEqual(app_log_lines.rejoin(text), text)

    def test_the_passes_stop_at_the_limit(self):
        # A stand-in pass that always says it moved a line: only the limit ends the passes.
        with mock.patch.object(app_log_lines, "_moved_once", side_effect=lambda text: (text + "x", True)) as moved_once:
            self.assertEqual(app_log_lines.rejoin("a"), "a" + "x" * app_log_lines.MAX_PASSES)
        self.assertEqual(moved_once.call_count, app_log_lines.MAX_PASSES)

    def test_app_line_start_whose_end_follows_an_xctest_line_does_not_shift_the_xctest_line(self):
        # TL78: an app line cut by another app line whose own end comes after an XCTest line must not be
        # glued onto the front of that XCTest line, or anchored readers (_EXECUTED, _TEST_ERROR) miss it.
        executed = "\t Executed 10 tests, with 0 tests skipped and 1 failure (0 unexpected) in 0.500 (0.500) seconds\n"
        test_err = "/Users/reader/TextMouthTests/PitchTests.swift:42: error: -[TextMouthProductionTests.PitchTests testPitch] : expected 1\n"
        app_start = "2026-12-13 07:47:42.477"
        app_end = "500+0000 TextMouth[25648:91245] [] <<< FigReportingAgentRef >>> signalled err=-12005 at <>:1602\n"
        log = (
            "Test Case '-[TextMouthProductionTests.PitchTests testPitch]' started.\n"
            + app_start + APP
            + test_err
            + "Test Case '-[TextMouthProductionTests.PitchTests testPitch]' failed (0.003 seconds).\n"
            + app_end
            + "Test Suite 'All tests' failed at 2026-12-17 20:00:00.000.\n"
            + app_start + APP
            + executed
            + app_end
            + "** TEST FAILED **\n"
        )
        joined = app_log_lines.rejoin(log)
        self.assertIn("\n" + test_err, joined)
        self.assertIn("\n" + executed, joined)
        self.assertIn(app_start + app_end, joined)
        summary = testkit.summarize_log(log, Path("/Users/reader"))
        self.assertEqual(summary.executed, 10)
        self.assertEqual(summary.failures, 1)
        self.assertEqual(summary.failed_tests, (("PitchTests.testPitch", "PitchTests.swift", "42", "expected 1"),))

    def test_app_line_start_before_xctest_line_and_split_test_line_keeps_both_at_column_zero(self):
        # An app line start with no tail before a whole XCTest line and then a split Test Case line must not glue
        # onto either XCTest line.
        app_start = "2026-12-13 07:47:42.477"
        started = "Test Case '-[TextMouthProductionTests.PitchTests testPitch]' started.\n"
        log = app_start + APP + started + cut(RESULT, "passed", APP)
        joined = app_log_lines.rejoin(log)
        self.assertIn("\n" + started, joined)
        self.assertIn("\n" + RESULT, joined)

    def test_a_test_line_cut_by_thread_performance_checker_backtrace_is_mended(self):
        # TL78: Thread Performance Checker's warning and backtrace have no timestamp (seen cutting a STARTED line
        # in train 1213-0012's iPhone log). Moving the checker block ahead of the cut line rejoins both started
        # and result lines without losing the warning or backtrace.
        tpc = (
            "Thread Performance Checker: Thread running at User-interactive quality-of-service class waiting on a "
            "lower QoS thread running at Default quality-of-service class. Investigate ways to avoid priority inversions\n"
            "PID: 12345, TID: 67890\n"
            "Backtrace\n"
            "=================================================================\n"
            "3   libdispatch.dylib                   0x0000000180123456 _dispatch_sync_f_slow + 123\n"
            "4   TextMouth                           0x0000000102345678 $s9TextMouth10AsyncBridgeV + 456\n"
        )
        started = "Test Case '-[TextMouthiOSTests.PitchTests testPitch]' started.\n"
        log = cut(started, "rted.", tpc) + cut(RESULT, "passed", tpc)
        joined = app_log_lines.rejoin(log)
        self.assertEqual(joined, tpc + started + tpc + RESULT)
        # A checker block already at column 0 stays where it is.
        whole = tpc + started + RESULT
        self.assertEqual(app_log_lines.rejoin(whole), whole)

    def test_a_test_line_cut_by_a_message_of_the_objective_c_runtime_is_mended(self):
        # TL106: the runtime's message has no time stamp. The iPhone's log of December 26 read "Test Case '-[TextMo", the
        # message, and then the rest of the line, so a passed test was called unfinished. (The paths are cut short here.)
        message = ("objc[67028]: Class UIAccessibilityLoaderWebShared is implemented in both /System/Library/"
                   "AccessibilityBundles/WebCore.axbundle/WebCore (0x141a68310) and /System/Library/AccessibilityBundles/"
                   "WebKit.axbundle/WebKit (0x1418e4398). This may cause spurious casting failures and mysterious crashes. "
                   "One of the duplicates must be removed or renamed.\n")
        self.assertEqual(app_log_lines.rejoin(cut(RESULT, "uthProductionTests", message)), message + RESULT)
        # One that begins its line stays where it is.
        self.assertEqual(app_log_lines.rejoin(message + RESULT), message + RESULT)


class TestLogsRejoinTests(unittest.TestCase):
    """Scripts/test/test-logs.py rejoins lines split by app log lines before counting tries (TL78)."""

    def test_parse_log_counts_a_try_whose_result_line_was_cut_by_an_app_line(self):
        spec = importlib.util.spec_from_file_location(
            "test_logs_tl78", AGENTS.parent / "test" / "test-logs.py")
        test_logs = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(test_logs)
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "run.log"
            path.write_text(split_logs.WINDOW_FOCUS + split_logs.TL48, encoding="utf-8")
            parsed = test_logs.parse_log(str(path))
        self.assertIn(split_logs.WINDOW_FOCUS_NAME, parsed.results)
        self.assertEqual(parsed.results[split_logs.WINDOW_FOCUS_NAME].outcome, "passed")
        self.assertIn(split_logs.TL48_NAME, parsed.results)
        self.assertEqual(parsed.results[split_logs.TL48_NAME].outcome, "passed")


if __name__ == "__main__":
    unittest.main()
