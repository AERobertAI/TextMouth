"""Tests of class_times.py: per-class times from an xcodebuild log, for shard.py.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests
"""
import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path

from remote_case import RemoteTestCase  # noqa: F401  (puts the scripts' folder on the path)
import class_times  # noqa: E402

LOG = """Test Suite 'All tests' started at 2026-11-10 01:41:53.927.
Test Suite 'TextMouthProductionTests.xctest' started at 2026-11-10 01:41:53.929.
Test Suite 'FooTests' started at 2026-11-10 01:41:53.929.
Test Suite 'FooTests' passed at 2026-11-10 01:41:59.037.
\t Executed 12 tests, with 1 tests skipped and 0 failures (0 unexpected) in 5.100 (5.108) seconds
Test Suite 'TinyTests' passed at 2026-11-10 01:41:59.100.
\t Executed 3 tests, with 0 failures (0 unexpected) in 0.020 (0.021) seconds
Test Suite 'BarTests' failed at 2026-11-10 01:42:09.100.
\t Executed 4 tests, with 1 failures (1 unexpected) in 9.500 (9.600) seconds
Test Suite 'TextMouthProductionTests.xctest' passed at 2026-11-10 01:42:10.000.
\t Executed 19 tests, with 1 tests skipped and 1 failures (1 unexpected) in 14.620 (14.700) seconds
Test Suite 'All tests' passed at 2026-11-10 01:42:10.001.
\t Executed 19 tests, with 1 tests skipped and 1 failures (1 unexpected) in 14.620 (14.700) seconds
"""


class ClassTimesTests(unittest.TestCase):
    """Reading a log."""

    def test_each_class_gets_its_own_time_and_the_run_and_bundle_are_left_out(self):
        self.assertEqual(class_times.class_runs(LOG),
                         {"FooTests": (12, 5.108, False), "TinyTests": (3, 0.021, False), "BarTests": (4, 9.6, False)})

    def test_a_class_run_twice_keeps_its_longest_time(self):
        twice = LOG + LOG.replace("5.100 (5.108)", "7.000 (7.100)")
        self.assertEqual(class_times.class_runs(twice)["FooTests"].seconds, 7.1)

    def test_the_second_try_of_one_test_does_not_stand_for_its_class(self):
        # The one test takes longer than the class did (a second try begins with the app's launch), and still isn't the class.
        second = LOG + LOG.replace("Executed 12 tests, with 1 tests skipped and 0 failures (0 unexpected) in 5.100 (5.108)",
                                   "Executed 1 test, with 0 failures (0 unexpected) in 30.000 (30.100)")
        self.assertEqual(class_times.class_runs(second)["FooTests"], (12, 5.108, False))

    def test_a_log_with_no_suites_has_no_times(self):
        self.assertEqual(class_times.class_runs("Compiling Foo.swift\n"), {})

    def test_the_file_leaves_out_classes_under_half_a_second_and_rounds(self):
        with tempfile.TemporaryDirectory() as folder:
            log, out = Path(folder) / "run.log", Path(folder) / "times.json"
            log.write_text(LOG)
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(class_times.main([str(log), str(out)]), 0)
            self.assertEqual(json.loads(out.read_text()), {"BarTests": 9.6, "FooTests": 5.1})

    def test_an_interface_class_is_kept_however_short(self):
        ui = LOG.replace("TextMouthProductionTests", "TextMouthiOSUITests")
        self.assertEqual({name for name, run in class_times.class_runs(ui).items() if run.interface},
                         {"FooTests", "TinyTests", "BarTests"})
        self.assertEqual(self.printed(ui), {"BarTests": 9.6, "FooTests": 5.1, "TinyTests": 0.0})
        # The unit tests' bundle that follows in the same log is not the interface tests'.
        self.assertFalse(class_times.class_runs(ui + LOG.replace("TinyTests", "SmallTests"))["SmallTests"].interface)

    def test_several_logs_give_the_mean_of_those_that_hold_a_class_whole(self):
        slower = LOG.replace("5.100 (5.108)", "7.100 (7.108)")
        part = LOG.replace("Executed 12 tests, with 1 tests", "Executed 2 tests, with 1 tests").replace("5.100 (5.108)", "0.800 (0.808)")
        other = LOG.replace("BarTests", "OtherTests")
        self.assertEqual(self.printed(LOG, slower, part, other), {
            "BarTests": 9.6, "FooTests": round((5.108 + 7.108 + 5.108) / 3, 1), "OtherTests": 9.6})

    def test_a_class_that_has_grown_counts_by_its_newer_runs_alone(self):
        grown = LOG.replace("Executed 4 tests, with 1 failures (1 unexpected) in 9.500 (9.600)",
                            "Executed 6 tests, with 0 failures (0 unexpected) in 14.900 (15.000)")
        self.assertEqual(self.printed(LOG, grown)["BarTests"], 15.0)

    def printed(self, *logs):
        """What the script prints for `logs`, the texts of several logs, read as JSON."""
        with tempfile.TemporaryDirectory() as folder:
            paths = []
            for number, text in enumerate(logs):
                paths.append(Path(folder) / f"run{number}.log")
                paths[-1].write_text(text)
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                self.assertEqual(class_times.main([str(path) for path in paths]), 0)
            return json.loads(out.getvalue())

    def test_without_an_out_file_the_times_are_printed_as_json(self):
        self.assertEqual(self.printed(LOG), {"BarTests": 9.6, "FooTests": 5.1})

    def test_a_missing_log_is_an_error(self):
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(class_times.main(["/nonexistent/run.log"]), 2)

    def test_an_output_file_with_no_log_is_a_usage_error_and_writes_nothing(self):
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stderr(io.StringIO()) as said:
            out = Path(folder) / "times.json"
            self.assertEqual(class_times.main([str(out)]), 2)
            self.assertEqual(class_times.main([]), 2)
            self.assertFalse(out.exists())
        self.assertIn("usage: ", said.getvalue())

    def test_the_times_file_in_the_repository_is_what_shard_py_reads(self):
        import shard
        times = shard.load_times()
        self.assertGreater(len(times), 100)
        self.assertTrue(all(isinstance(seconds, float) and seconds > 0 for seconds in times.values()))


if __name__ == "__main__":
    unittest.main()
