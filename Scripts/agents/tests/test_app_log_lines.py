"""Tests of app_log_lines.py: the lines of a log that the app's own log lines cut in two, put back together (TL48, TL71).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

The logs are excerpts of trains' logs (split_logs.py) and lines made in their forms. The readers of the logs (testkit.py,
merge_shards.py, run-ios-ui-tests.py, build-train.py, run_suite.py) are tested with the same excerpts beside their own
tests, in test_test_tries.py, test_merge_shards.py and test_run_ios_ui_tests.py.
"""
import sys
import unittest
from pathlib import Path
from unittest import mock

AGENTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(AGENTS))
import app_log_lines  # noqa: E402  (imported by path, after sys.path is set)
import split_logs  # noqa: E402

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


if __name__ == "__main__":
    unittest.main()
