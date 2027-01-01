"""Tests of run-on-runner.py: what the GitHub workflow runs once the project is generated.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

No test builds or runs the app. Each replaces the test command with a small Python child that
prints what a test run prints, and gives the script a request and an output folder in a
temporary directory. The one real command run is run-area.py reading a canned log.
"""
import contextlib
import importlib.util
import io
import json
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

import bundle_logs
from heavy_lock_case import HeavyLockTestCase  # noqa: F401  (puts the scripts' folder on the path)
from iphone_sources import read_checkout_once
import merge_shards  # noqa: E402
import process_groups  # noqa: E402
import repo_paths  # noqa: E402
import test_command  # noqa: E402
import test_results  # noqa: E402
import swift_warnings  # noqa: E402

AGENTS = Path(test_command.AGENTS)
# The script's name has hyphens, so it is loaded by path.
_spec = importlib.util.spec_from_file_location("run_on_runner", AGENTS / "run-on-runner.py")
runner = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(runner)

# What a finished suite's log ends with, and the summary run-area.py prints for it.
LOG_PASSED = ("Test Suite 'Selected tests' passed at 2026-11-09 10:00:00.000.\n"
              "\t Executed 3 tests, with 0 failures (0 unexpected) in 1.0 (1.1) seconds\n** TEST SUCCEEDED **\n")
SUMMARY_PASSED = "Executed 3 tests, with 0 failures\nPASSED in 5 seconds\n"
SUMMARY_FAILED = ("Executed 3 tests, with 1 failures\nFAILED FooTests.testBar at Foo.swift:9: wrong\n"
                  "FAILED in 5 seconds\n")


def setUpModule():
    """Read the checkout once for the runner's requests, leaving edited fixtures live."""
    read_checkout_once(runner.ios_ui_tests)


class RunnerTestCase(unittest.TestCase):
    """A request file and an output folder in a temporary directory."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.out = self.folder / "out"
        self.request = self.folder / "request.json"
        self.write_request({"areas": ["stats"], "classes": ["FooTests"]})
        # The stamp check touches a derived-data folder; on a GitHub runner (where check.yml runs these tests) it would be
        # the checkout's own, so it is replaced by one that records its call. Its own tests are in test_runner_module_cache.py.
        self.prepared = []
        patcher = mock.patch.object(runner.runner_module_cache, "prepare", lambda derived, root: self.prepared.append(Path(derived)))
        patcher.start()
        self.addCleanup(patcher.stop)

    def write_request(self, request):
        """Writes the request file the runner will read."""
        self.request.write_text(json.dumps(request))

    def child(self, printed, log_text=None, sleep=0, status=0):
        """A command for the runner to run: a Python child that writes `log_text` to the log
        path it is given (as run-area.py does), prints `printed`, sleeps, and exits with `status`."""
        program = ("import sys, time\n"
                   "log = sys.argv[1]\n"
                   f"text = {log_text!r}\n"
                   "if text is not None:\n"
                   "    open(log, 'w').write(text)\n"
                   f"sys.stdout.write({printed!r}); sys.stdout.flush()\n"
                   f"time.sleep({sleep})\n"
                   f"sys.exit({status})\n")
        return lambda areas, classes, derived, log, jobs=3, extra=(), **_: [sys.executable, "-I", "-B", "-c", program, str(log)]

    @staticmethod
    def bundle_in(extra):
        """The path after -resultBundlePath in the runner's extra arguments ("" when there is none)."""
        return extra[list(extra).index("-resultBundlePath") + 1] if "-resultBundlePath" in extra else ""

    def run_main(self, limit_minutes=5, extra=()):
        """Runs the script's main() on the request; returns (status, stdout)."""
        out = io.StringIO()
        argv = ["--request", str(self.request), "--out", str(self.out), "--limit-minutes", str(limit_minutes), *extra]
        with contextlib.redirect_stdout(out):
            status = runner.main(argv)
        return status, out.getvalue()

    def files(self):
        """The names of the files the runner wrote."""
        return sorted(path.name for path in self.out.iterdir())


class AreaRunTests(RunnerTestCase):
    """A request for areas and classes."""

    def test_a_passing_run_writes_its_four_files_and_exits_zero(self):
        """A list part reads its own request and log without looking for a local coordinator's checkout."""
        with mock.patch.object(repo_paths, "main_checkout", side_effect=AssertionError("a Mac part opened the local checkout")), \
                mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, LOG_PASSED)):
            status, out = self.run_main()
        self.assertEqual(status, 0, out)
        self.assertEqual(self.files(), ["request.json", "run-summary.txt", "run.log", "summary.md"])
        self.assertEqual((self.out / "run.log").read_text(), LOG_PASSED)
        self.assertEqual((self.out / "run-summary.txt").read_text(), SUMMARY_PASSED)
        summary = (self.out / "summary.md").read_text()
        self.assertIn("- Verdict: PASSED", summary)
        self.assertIn("Executed 3 tests, with 0 failures", summary)
        self.assertIn("areas stats; classes FooTests", summary)

    def test_the_summary_reports_the_count_and_no_failures(self):
        with mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, LOG_PASSED)):
            self.run_main()
        verdict, executed, failures, errors, _ = test_results.summarize((self.out / "run-summary.txt").read_text())
        self.assertEqual((verdict, executed, failures, errors), ("PASSED", "Executed 3 tests, with 0 failures", [], []))

    def test_a_failing_run_exits_one_and_lists_the_failure(self):
        with mock.patch.object(test_command, "area_command", self.child(SUMMARY_FAILED, None, status=1)):
            status, _ = self.run_main()
        self.assertEqual(status, 1)
        summary = (self.out / "summary.md").read_text()
        self.assertIn("- Verdict: FAILED", summary)
        self.assertIn("FAILED FooTests.testBar at Foo.swift:9: wrong", summary)
        verdict, _, failures, _, _ = test_results.summarize((self.out / "run-summary.txt").read_text())
        self.assertEqual((verdict, len(failures)), ("FAILED", 1))

    def test_a_run_of_iterations_says_so_on_its_page(self):
        # TL71: a shard's own summary.md showed no ITERATIONS line, though the merged page does.
        line = "ITERATIONS 1 tests ran up to 3 times each (3 tries, 1 failed); not retries"
        printed = f"Executed 3 tests, with 1 failures\nFAILED FooTests.testBar at Foo.swift:9: wrong\n{line}\nFAILED in 5 seconds\n"
        with mock.patch.object(test_command, "area_command", self.child(printed, None, status=1)):
            self.run_main()
        self.assertIn(f"- Passed on a later try: 0\n- {line}\n", (self.out / "summary.md").read_text())

    def test_a_timeout_without_a_location_counts_once_on_the_page(self):
        """The closing elapsed time must neither add a failure nor stand in for the missing name."""
        printed = "Executed 1 test, with 1 failure\nFAILED ReaderTests.testWait\nFAILED in 2 minutes 1 seconds\n"
        with mock.patch.object(test_command, "area_command", self.child(printed, None, status=1)):
            self.run_main()
        page = (self.out / "summary.md").read_text()
        self.assertIn("- Failures and errors: 1\n  - FAILED ReaderTests.testWait\n", page)
        self.assertNotIn("FAILED in ", page)
        self.assertNotIn("no test failed", page)

    def test_the_page_ignores_executed_in_a_failing_tests_name(self):
        """Only a line starting with Executed gives the count."""
        printed = ("Executed 3 tests, with 1 failures\nFAILED WatchedProcessSafetyTests.testAToolThatCannotBeExecutedCouldNotStart "
                   "at WatchedProcessSafetyTests.swift:212: wrong\nFAILED in 5 seconds\n")
        with mock.patch.object(test_command, "area_command", self.child(printed, None, status=1)):
            self.run_main()
        self.assertIn("- Executed 3 tests, with 1 failures\n", (self.out / "summary.md").read_text())

    def test_a_host_that_restarted_fails_though_the_summary_says_passed(self):
        restarted = "Restarting after unexpected exit, crash, or test timeout\n" + LOG_PASSED
        with mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, restarted)):
            status, _ = self.run_main()
        self.assertEqual(status, 1)
        summary = (self.out / "run-summary.txt").read_text()
        self.assertTrue(summary.rstrip().splitlines()[-1].startswith("FAILED: the log shows the test host restarted"),
                        summary)

    def test_a_build_that_prints_nothing_is_a_failure_that_says_so(self):
        with mock.patch.object(test_command, "area_command", self.child("", None, status=1)):
            status, _ = self.run_main()
        self.assertEqual(status, 1)
        self.assertTrue((self.out / "run-summary.txt").read_text().rstrip().endswith("FAILED: the tests did not pass"))

    def test_a_run_past_its_time_limit_is_stopped_and_fails_with_the_reason(self):
        with mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, LOG_PASSED, sleep=60)):
            status, _ = self.run_main(limit_minutes=0.02)
        self.assertEqual(status, 1)
        self.assertIn("the run was stopped after 0.02 minutes", (self.out / "run-summary.txt").read_text())

    def test_a_request_may_shorten_the_time_limit_but_not_lengthen_it(self):
        for asked, expected in ((0.02, 0.02), (500, 5)):
            with self.subTest(asked=asked):
                self.write_request({"areas": ["stats"], "classes": [], "limit_minutes": asked})
                limits = []
                real_judge = runner.judge

                def spy(output, log, timed_out, limit):
                    """Record the effective time limit and keep the verdict reader in the test."""
                    limits.append(limit)
                    return real_judge(output, log, timed_out, limit)

                with mock.patch.object(runner, "judge", spy), \
                        mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, LOG_PASSED)):
                    self.run_main(limit_minutes=5)
                self.assertEqual(limits, [expected])

    def test_the_command_gets_the_requests_areas_classes_and_the_runners_jobs(self):
        seen = {}

        def spy(areas, classes, derived, log, jobs=3, extra=(), beside=False, needed_files=False):
            seen.update(areas=areas, classes=classes, derived=derived, log=log, jobs=jobs, extra=extra, beside=beside, needed=needed_files)
            return self.child(SUMMARY_PASSED, LOG_PASSED)(areas, classes, derived, log)

        with mock.patch.object(test_command, "area_command", spy):
            self.run_main()
        self.assertEqual((seen["areas"], seen["classes"], seen["jobs"]), (["stats"], ["FooTests"], runner.RUNNER_JOBS))
        self.assertEqual(Path(seen["log"]).resolve(), (self.out / "run.log").resolve())
        self.assertTrue(seen["beside"], "the host-free bundle runs beside the hosted one (TL93)")
        # The same request compiles less only as a part of a shared list, and only when it names classes alone.
        for listed, request, needed in ((False, {"classes": ["FooTests"]}, False), (True, {"classes": ["FooTests"]}, True),
                                        (True, {"areas": ["stats"], "classes": ["FooTests"]}, False)):
            with self.subTest(listed=listed, request=request), mock.patch.object(test_command, "area_command", spy), \
                    mock.patch.dict(runner.os.environ, {"LIST_JOB": "1"} if listed else {}):
                if not listed:
                    runner.os.environ.pop("LIST_JOB", None)
                self.write_request(request)
                self.run_main()
                self.assertIs(seen["needed"], needed)

    def test_only_a_lists_part_that_names_classes_alone_compiles_only_the_needed_test_files(self):
        few, listed = {"classes": ["FooTests"]}, {"LIST_JOB": "2"}
        self.assertTrue(runner.compiles_only_needed(few, listed))
        for request, environment in ((few, {}), ({"classes": [], "areas": ["all"]}, listed), ({**few, "areas": ["stats"]}, listed),
                                     ({**few, "full": True}, listed), ({**few, "shard": "1 of 2"}, listed),
                                     ({**few, "every_test_file": True}, listed)):
            with self.subTest(request=request, environment=environment):
                self.assertFalse(runner.compiles_only_needed(request, environment))


class GateRulesTests(RunnerTestCase):
    """What the reproducibility gate asks of a run: strict baselines and no Swift warning."""

    WARNING_LOG = (f"{runner.ROOT}/TextMouth/Foo.swift:12:9: warning: variable 'x' was never mutated\n"
                   f"{runner.ROOT}/TextMouth/Foo.swift:12:9: warning: variable 'x' was never mutated\n"
                   "<unknown>:0: warning: argument unused\n"
                   "ld: warning: the linker's warning is not a Swift warning\n"
                   "<unknown>:0: warning: -[TextMouthProductionTests.A testB] : Thread running at User-initiated "
                   "quality-of-service class waiting on a lower QoS thread running at Utility quality-of-service class.\n"
                   "Test Case '-[A b]' passed (0.1 seconds).\n") + LOG_PASSED

    def test_strict_baselines_reach_the_test_host_through_the_environment_xcodebuild_hands_on(self):
        self.assertEqual(runner.runner_environment({"strict_performance": True})["TEST_RUNNER_TEXTMOUTH_PERFORMANCE_STRICT"], "1")
        for request in ({}, {"strict_performance": False}):
            with self.subTest(request=request):
                self.assertNotIn("TEST_RUNNER_TEXTMOUTH_PERFORMANCE_STRICT", runner.runner_environment(request))

    def test_the_type_select_probe_reaches_the_test_host_only_when_the_request_asks_for_it(self):
        name = "TEST_RUNNER_TEXTMOUTH_TYPE_SELECT_PROBE"
        self.assertEqual(runner.runner_environment({"type_select_probe": True})[name], "1")
        for request in ({}, {"type_select_probe": False}):
            with self.subTest(request=request):
                self.assertNotIn(name, runner.runner_environment(request))

    def test_the_speech_stop_probes_run_only_when_the_request_asks_for_them(self):
        name = "TEST_RUNNER_TEXTMOUTH_SPEECH_STOP_PROBES"
        self.assertEqual(runner.runner_environment({"speech_stop_probes": True})[name], "1")
        for request in ({}, {"speech_stop_probes": False}):
            with self.subTest(request=request):
                self.assertNotIn(name, runner.runner_environment(request))

    def test_the_flac_block_size_probe_runs_only_when_the_request_asks_for_it(self):
        name = "TEST_RUNNER_TEXTMOUTH_FLAC_BLOCK_SIZE_PROBE"
        self.assertEqual(runner.runner_environment({"flac_block_size_probe": True})[name], "1")
        for request in ({}, {"flac_block_size_probe": False}):
            with self.subTest(request=request):
                self.assertNotIn(name, runner.runner_environment(request))

    def test_the_alert_sound_probe_runs_only_when_the_request_asks_for_it(self):
        name = "TEST_RUNNER_TEXTMOUTH_ALERT_SOUND_PROBE"
        self.assertEqual(runner.runner_environment({"alert_sound_probe": True})[name], "1")
        for request in ({}, {"alert_sound_probe": False}):
            with self.subTest(request=request):
                self.assertNotIn(name, runner.runner_environment(request))

    def test_alert_sound_from_test_host_fails_run_and_unreadable_log_keeps_verdict(self):
        log = self.folder / "run.log"
        log.write_text(
            "2026-12-26 15:00:00.100000-0500 TextMouth[10639:55] BUILD_IDENTITY version=0.6.15\n"
            "Test Suite 'Selected tests' started at 2026-12-26 15:00:00.500.\n"
            "Test Suite 'HostedTestIsolationTests' started at 2026-12-26 15:00:00.500.\n"
            "Test Case '-[TextMouthProductionTests.HostedTestIsolationTests testAlertSoundProbePlaysOneBeepOnRequest]' started.\n"
            "Test Case '-[TextMouthProductionTests.HostedTestIsolationTests testAlertSoundProbePlaysOneBeepOnRequest]' passed (0.300 seconds).\n"
            "Test Case '-[TextMouthProductionTests.HostedTestIsolationTests testNext]' started.\n"
            "Test Case '-[TextMouthProductionTests.HostedTestIsolationTests testNext]' passed (0.300 seconds).\n",
            encoding="utf-8",
        )
        t_inside = runner.alert_sounds._timestamp("2026-12-26 15:00:00.600")
        t_boundary = runner.alert_sounds._timestamp("2026-12-26 15:00:00.790")

        # 1. Sound from another PID is ignored and passing verdict stays True.
        out, ok = runner.check_alert_sounds("PASSED\n", True, log, t_inside - 1, t_inside + 2,
                                            query=lambda **kw: ([(t_inside, 99999)], 0.12))
        self.assertTrue(ok)
        self.assertNotIn("Alert sounds:", out)

        # 2. Sound from test host PID names the test and fails the run.
        out, ok = runner.check_alert_sounds("PASSED\n", True, log, t_inside - 1, t_inside + 2,
                                            query=lambda **kw: ([(t_inside, 10639)], 0.12))
        self.assertFalse(ok)
        self.assertIn("Alert sounds: 1 from test host (HostedTestIsolationTests.testAlertSoundProbePlaysOneBeepOnRequest)", out)
        self.assertIn("FAILED: alert sound played: HostedTestIsolationTests.testAlertSoundProbePlaysOneBeepOnRequest", out)

        # 3. Sound near a boundary names both tests with "about".
        out, ok = runner.check_alert_sounds("PASSED\n", True, log, t_inside - 1, t_inside + 2,
                                            query=lambda **kw: ([(t_boundary, 10639)], 0.12))
        self.assertFalse(ok)
        self.assertIn("about HostedTestIsolationTests.testAlertSoundProbePlaysOneBeepOnRequest or HostedTestIsolationTests.testNext", out)

        # 4. A sound in a test that runs on GitHub's Macs only is meant, also where it may be the next test's: up to two seconds
        # after such a test, since the sound service may be slow to log it.
        text = log.read_text(encoding="utf-8")
        log.write_text(text.replace("OnRequest]' started.\n", "OnRequest]' started.\nGITHUB_ONLY_TEST\n"), encoding="utf-8")
        t_next = runner.alert_sounds._timestamp("2026-12-26 15:00:01.000")
        t_late = runner.alert_sounds._timestamp("2026-12-26 15:00:03.000")
        for sounds, passes, said in [
            ([t_inside, t_boundary, t_next], True, "Alert sounds: 3 in tests that run on GitHub's Macs only, where they are meant"),
            ([t_inside, t_late], False, "FAILED: alert sound played: soon after HostedTestIsolationTests.testNext"),
        ]:
            out, ok = runner.check_alert_sounds("PASSED\n", True, log, t_inside - 1, t_inside + 2,
                                                query=lambda **kw: ([(when, 10639) for when in sounds], 0.12))
            self.assertEqual(ok, passes, out)
            self.assertIn(said, out)
            # The verdict stays the last line, where merge_shards.py and run_suite.py look for it (TL113).
            self.assertEqual(test_results.summarize(out)[0], "PASSED" if passes else "FAILED", out)
        self.assertNotIn("FAILED", runner.check_alert_sounds("", True, log, 0, 1, query=lambda **kw: ([(t_inside, 10639)], 0.1))[0])
        # Just before such a test it may be that test's as well: the two logs' clocks differ by a fraction of a second.
        for early, passes in [(0.4, True), (0.8, False)]:
            sound = runner.alert_sounds._timestamp("2026-12-26 15:00:00.500") - early
            out, ok = runner.check_alert_sounds("PASSED\n", True, log, t_inside - 2, t_inside + 2,
                                                query=lambda **kw: ([(sound, 10639)], 0.12))
            self.assertEqual(ok, passes, out)
        log.write_text(text, encoding="utf-8")

        # 5. Unreadable log is noted in the summary without changing the verdict.
        def broken(**kw):
            raise RuntimeError("log show exited 1: permission denied")
        out, ok = runner.check_alert_sounds("PASSED\n", True, log, t_inside - 1, t_inside + 2, query=broken)
        self.assertTrue(ok)
        self.assertIn("Alert sounds: log could not be read (log show exited 1: permission denied)", out)
        self.assertEqual(test_results.summarize(out)[0], "PASSED", out)

    def test_the_large_benchmarks_run_only_when_the_request_asks_for_them(self):
        name = "TEST_RUNNER_TEXTMOUTH_LARGE_BENCHMARKS"
        self.assertEqual(runner.runner_environment({"large_benchmarks": True})[name], "1")
        for request in ({}, {"large_benchmarks": False}):
            with self.subTest(request=request):
                self.assertNotIn(name, runner.runner_environment(request))

    def test_the_goldens_are_recorded_only_when_the_request_asks_for_it(self):
        name = "TEST_RUNNER_TEXTMOUTH_UPDATE_GOLDENS"
        self.assertEqual(runner.runner_environment({"update_goldens": True})[name], "1")
        # Only a real true asks: a word or a number (or nothing) leaves DocumentGoldenTests comparing.
        for request in ({}, {"update_goldens": False}, {"update_goldens": "true"}, {"update_goldens": 1}):
            with self.subTest(request=request):
                self.assertNotIn(name, runner.runner_environment(request))

    def test_the_runner_hands_the_test_host_its_time_scale_and_a_request_may_change_it(self):
        name = "TEST_RUNNER_TEXTMOUTH_TEST_TIME_SCALE"
        self.assertEqual(runner.runner_environment({})[name], str(runner.RUNNER_TIME_SCALE))
        self.assertEqual(runner.runner_environment({"time_scale": 4})[name], "4.0")
        self.assertGreater(runner.RUNNER_TIME_SCALE, 1)

    def test_the_iphones_tests_take_the_same_time_scale_by_themselves(self):
        # Their script hands over no scale: the Swift file names it, once more (TestMachine.timeScale).
        swift = Path(__file__).resolve().parents[3] / "TextMouthProductionTests/HostedTestIsolationSupport.swift"
        self.assertIn(f'scale(from: given ?? "{runner.RUNNER_TIME_SCALE}")', swift.read_text(encoding="utf-8"))

    def test_a_time_scale_must_be_a_number_from_one_to_the_most(self):
        for good in ({}, {"time_scale": 1}, {"time_scale": 2.5}, {"time_scale": runner.MAX_TIME_SCALE}):
            with self.subTest(good=good):
                self.assertIsNone(runner.time_scale_problem(good))
        for bad in (0.5, 0, -2, runner.MAX_TIME_SCALE + 0.1, 1e9, "2.5", "many", None, True, [3], float("nan"), float("inf")):
            with self.subTest(bad=bad):
                self.assertIsNotNone(runner.time_scale_problem({"time_scale": bad}))

    def test_a_request_with_a_bad_time_scale_is_an_error_with_results_written_and_no_test_run(self):
        ran = []
        for bad in ("many", 1000):
            with self.subTest(bad=bad):
                self.write_request({"areas": ["stats"], "classes": [], "time_scale": bad})
                with mock.patch.object(test_command, "area_command",
                                       lambda *args, **options: ran.append(args) or self.child("", None)(*args)):
                    status, out = self.run_main()
                self.assertEqual(status, 1)
                self.assertEqual(ran, [], "no test may run under a scale nobody meant")
                summary = (self.out / "run-summary.txt").read_text()
                self.assertTrue(summary.rstrip().splitlines()[-1].startswith("FAILED: the request's time_scale"), summary)
                self.assertIn("- Verdict: FAILED", (self.out / "summary.md").read_text())
                self.assertIn("- Reason: the request's time_scale", (self.out / "summary.md").read_text())
                self.assertTrue((self.out / "request.json").exists())

    def test_the_command_runs_in_that_environment(self):
        seen = {}
        real_popen = runner.subprocess.Popen

        def spy(command, **options):
            seen["env"] = options.get("env")
            return real_popen(command, **options)

        self.write_request({"areas": ["stats"], "classes": [], "strict_performance": True})
        with mock.patch.object(runner.subprocess, "Popen", spy), \
                mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, LOG_PASSED)):
            self.run_main()
        self.assertEqual(seen["env"]["TEST_RUNNER_TEXTMOUTH_PERFORMANCE_STRICT"], "1")

    def test_the_run_reads_swift_warnings_by_make_checks_shared_rule(self):
        # TL56: one module holds the rule for make check and this runner; test_swift_warnings.py tests
        # it. The tests below see it at work: WARNING_LOG's warning twice, the linker's warning, and a test's runtime
        # issue (which XCTest prints as an <unknown> warning naming the test) make 2 Swift warnings, not 5.
        self.assertIs(runner.swift_warnings, swift_warnings)

    def test_a_request_with_no_warnings_fails_a_passing_run_whose_log_has_one_and_names_the_first(self):
        self.write_request({"areas": ["stats"], "classes": [], "no_warnings": True})
        with mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, self.WARNING_LOG)):
            status, _ = self.run_main()
        self.assertEqual(status, 1)
        summary = (self.out / "run-summary.txt").read_text()
        self.assertIn("FAILED: 2 Swift warnings in the build (the gate allows none), the first 2: "
                      "TextMouth/Foo.swift:12:9: warning: variable 'x' was never mutated", summary)

    def test_the_reason_a_run_failed_is_in_its_summary_page_and_so_in_the_jobs_log(self):
        self.write_request({"areas": ["stats"], "classes": [], "no_warnings": True})
        with mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, self.WARNING_LOG)):
            self.run_main()
        self.assertIn("- Reason: 2 Swift warnings in the build (the gate allows none)", (self.out / "summary.md").read_text())

    def test_a_run_with_no_failed_test_names_the_error_line_that_failed_it(self):
        # Run 42911613586: 11,849 tests, 0 failures, and an ERROR line of the log; its page said "the tests did not pass".
        error_summary = SUMMARY_PASSED.replace("PASSED in 5 seconds", "") + "ERROR Error Domain=NSCocoaErrorDomain Code=4099 x\nFAILED in 5 seconds\n"
        with mock.patch.object(test_command, "area_command", self.child(error_summary, LOG_PASSED)):
            self.run_main()
        summary = (self.out / "run-summary.txt").read_text()
        self.assertIn("FAILED: no test failed, but the log holds an error: ERROR Error Domain=NSCocoaErrorDomain Code=4099 x", summary)
        self.assertIn("- Reason: no test failed, but the log holds an error: ERROR Error Domain", (self.out / "summary.md").read_text())

    def test_a_run_with_no_failed_test_names_a_crash_line_when_that_is_all_there_is(self):
        crash = "Executed 3 tests, with 0 failures\nCRASH the test host crashed or restarted: Restarting after unexpected exit\nFAILED in 5 seconds\n"
        with mock.patch.object(test_command, "area_command", self.child(crash, LOG_PASSED)):
            self.run_main()
        self.assertIn("FAILED: no test failed, but CRASH the test host crashed or restarted", (self.out / "run-summary.txt").read_text())

    def test_a_log_without_test_succeeded_says_so_when_nothing_else_explains_the_failure(self):
        no_verdict = "Executed 3 tests, with 0 failures\nFAILED in 5 seconds\n"
        with mock.patch.object(test_command, "area_command", self.child(no_verdict, "Test Suite 'Selected tests' passed at x\n")):
            self.run_main()
        self.assertIn("FAILED: no test failed, but xcodebuild never printed ** TEST SUCCEEDED ** in the log",
                      (self.out / "run-summary.txt").read_text())

    def test_one_of_two_runs_side_by_side_that_failed_without_a_test_is_the_reason(self):
        log = "** TEST EXECUTE FAILED **\nTest Suite 'Selected tests' passed at x\n** TEST EXECUTE SUCCEEDED **\n"
        with mock.patch.object(test_command, "area_command", self.child("Executed 3 tests, with 0 failures\nFAILED in 5 seconds\n", log)):
            self.run_main()
        self.assertIn("FAILED: no test failed, but xcodebuild printed ** TEST EXECUTE FAILED ** in the log",
                      (self.out / "run-summary.txt").read_text())

    def test_a_failed_test_keeps_the_plain_reason_since_the_summary_names_it(self):
        with mock.patch.object(test_command, "area_command", self.child(SUMMARY_FAILED, LOG_PASSED, status=1)):
            self.run_main()
        self.assertTrue((self.out / "run-summary.txt").read_text().rstrip().endswith("FAILED: the tests did not pass"))

    def test_a_request_with_no_warnings_passes_a_clean_log(self):
        self.write_request({"areas": ["stats"], "classes": [], "no_warnings": True})
        with mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, LOG_PASSED)):
            status, _ = self.run_main()
        self.assertEqual(status, 0)

    def test_without_the_rule_a_warning_is_no_failure(self):
        with mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, self.WARNING_LOG)):
            status, _ = self.run_main()
        self.assertEqual(status, 0)


# The error of train 1116-1349 as a Mac shard's log holds it: the build stopped before any test suite started.
STALE_LOG = ("CompileC ...\nerror: Clang dependency scanner failure: fatal error: file '/Applications/Xcode_26.0.1.app/"
             "Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/clang/include/module.modulemap' has been "
             "modified since the module file '.../ModuleCache.noindex/1TV4X376J16CB/_Builtin_stdbool-FTUUUU4ZHFEK.pcm' was "
             "built: mtime changed (was 1793595417, now 1794497068)\n** TEST FAILED **\n")
SCAN_LOG = ("error: Failed to query serialized dependencies at 'ExplicitPrecompiledModules/example.scan' "
            "with timestamp <unknown>; No such file or directory (2)\n")


class StaleCacheTests(RunnerTestCase):
    """The stamp is checked before the build, and a build that fails for a stale module cache runs once more."""

    def setUp(self):
        super().setUp()
        # The derived-data folder is the one under the runner's root, which these tests point at a temporary folder.
        self.derived = self.folder / "build" / "remote-DerivedData"
        (self.derived / "ModuleCache.noindex").mkdir(parents=True)
        (self.derived / "ModuleCache.noindex" / "old.pcm").write_text("x")
        (self.derived / "Build").mkdir()
        (self.derived / "Build" / "kept.o").write_text("x")
        # The tests' limit is 5 minutes, so the least time that makes a retry worth starting is made small.
        for name, value in (("ROOT", self.folder), ("MINIMUM_RETRY_MINUTES", 0.01)):
            patcher = mock.patch.object(runner, name, value)
            patcher.start()
            self.addCleanup(patcher.stop)
        # Exercise the off-runner path even on CI. Only the tests below that fake the runner may discard a build.
        environment = mock.patch.dict(runner.os.environ, {"GITHUB_ACTIONS": "false"})
        environment.start()
        self.addCleanup(environment.stop)

    def build_summary(self, text):
        """Read the failure as run-area.py would, including errors that name no source file."""
        return "\n".join(runner.testkit.format_summary(runner.testkit.summarize_log(text, self.folder))) + "\n"

    def run_as_runner(self, build):
        """Test the runner path without invoking settings, the sound log, or a real build."""
        with mock.patch.dict(runner.os.environ, {"GITHUB_ACTIONS": "true"}), \
                mock.patch.object(runner.runner_settings, "apply"), \
                mock.patch.object(runner, "check_alert_sounds", lambda text, passed, *args: (text, passed)), \
                mock.patch.object(runner, "execute", side_effect=build) as execute:
            status, printed = self.run_main()
        return status, printed, execute.call_count

    def run_with_restored_build(self, *, missing_scan):
        """Model Xcode 27's database. It skips an already recorded scan, even if the cache no longer holds it."""
        intermediates = self.derived / "Build" / "Intermediates.noindex"
        database = intermediates / "XCBuildData" / "build.db"
        scan = intermediates / "ExplicitPrecompiledModules" / "example.scan"
        database.parent.mkdir(parents=True)
        database.write_text("scan complete")
        if not missing_scan:
            scan.parent.mkdir()
            scan.write_text("dependencies")

        def build(derived, command, full, request, log, minutes):
            """The first build trips over a stale module or an absent scan. Only a clean database can recover."""
            if database.exists():
                text = STALE_LOG if scan.exists() else SCAN_LOG
                log.write_text(text)
                return self.build_summary(text), False
            log.write_text(LOG_PASSED)
            return SUMMARY_PASSED, False

        status, _, calls = self.run_as_runner(build)
        self.assertEqual(status, 0, (self.out / "run.log").read_text())
        self.assertEqual(calls, 2)
        self.assertEqual(self.prepared, [self.derived.resolve()] * 2, "stamp the new folder again")
        self.assertFalse(scan.exists() or database.exists() or (self.derived / "Build" / "kept.o").exists())
        return (self.out / "summary.md").read_text()

    def test_a_stale_mac_module_starts_over_without_leaving_a_database_that_claims_the_scan(self):
        """Deleting the scans alone would make the retry fail with a missing dependency."""
        summary = self.run_with_restored_build(missing_scan=False)
        self.assertIn(runner.runner_module_cache.STALE_MARKER, summary)
        self.assertIn("empty derived-data folder", summary)

    def test_a_missing_scan_in_the_restored_mac_build_is_named_and_retried(self):
        """A cache saved after a failed build can already have the mismatch on the first try."""
        summary = self.run_with_restored_build(missing_scan=True)
        self.assertIn(runner.runner_module_cache.MISSING_SCAN_MARKER, summary)
        self.assertIn("empty derived-data folder", summary)

    def test_a_retry_cannot_erase_the_folder_of_results(self):
        """Refuse an output folder inside the disposable build before the first command."""
        self.out = self.derived / "reports"
        errors = io.StringIO()
        with mock.patch.object(runner, "execute", return_value=(SUMMARY_PASSED, False)) as execute, \
                contextlib.redirect_stderr(errors):
            status, _ = self.run_main()
        self.assertEqual(status, 2)
        self.assertIn("--out", errors.getvalue())
        execute.assert_not_called()

    def test_a_scan_missing_on_the_second_try_is_named_instead_of_a_third_try(self):
        """Off a runner the database survives. Report the failed retry even when no Swift file was named."""
        with mock.patch.object(test_command, "area_command", self.stale_then(SCAN_LOG, self.build_summary(SCAN_LOG))):
            status, _ = self.run_main()
        self.assertEqual(status, 1)
        self.assertEqual(self.run_count(), 2)
        summary = (self.out / "summary.md").read_text()
        self.assertIn("- Reason: the module cache", summary)
        self.assertIn(runner.runner_module_cache.MISSING_SCAN_MARKER, summary)

    def test_a_missing_scan_cannot_hide_a_compile_error_in_the_branch(self):
        """A source error survives even when the log also names a lost scan."""
        text = "/src/Reader.swift:3:1: error: expected declaration\n" + SCAN_LOG
        with mock.patch.object(test_command, "area_command", self.child(self.build_summary(text), text, status=1)):
            status, _ = self.run_main()
        self.assertEqual(status, 1)
        summary = (self.out / "summary.md").read_text()
        self.assertIn("Reader.swift:3: expected declaration", summary)
        self.assertNotIn("Module caches:", summary)

    def test_a_source_error_past_the_summary_limit_still_rules_out_a_retry(self):
        """A screenful of missing scans must not hide the next compiler diagnostic."""
        scans = "".join(SCAN_LOG.replace("example.scan", f"module{n}.scan") for n in range(runner.testkit.MAX_ERRORS_SHOWN))
        # More scans alone still qualify for a clean build.
        only_scans = scans + SCAN_LOG
        _, _, _, errors, _ = test_results.summarize(self.build_summary(only_scans))
        self.assertEqual(runner.build_failure(only_scans, errors), (runner.runner_module_cache.MISSING_SCAN_MARKER, None))
        text = scans + "/src/Reader.swift:4:1: error: expected declaration\n"
        with mock.patch.object(test_command, "area_command", self.child(self.build_summary(text), text, status=1)):
            status, _ = self.run_main()
        self.assertEqual(status, 1)
        summary = (self.out / "summary.md").read_text()
        self.assertNotIn("Module caches:", summary)
        self.assertIn("Reader.swift:4: expected declaration", summary)

    def test_a_test_started_on_a_joined_line_still_rules_out_a_retry(self):
        """The app's output can run into the line that starts a test."""
        started = "Test Case '-[Module.ReaderTests testRead]' started (Iteration 1 of 3).\n"
        app = "2026-11-25 17:06:45.859092+0000 TextMouth[65200:169312] [Client] interrupted\n"
        for line in ("app output " + started, started.replace("Test", "Te" + app + "st", 1)):
            with self.subTest(line=line):
                self.assertEqual(runner.build_failure(line + SCAN_LOG, []), (None, None))

    def stale_then(self, second_log, second_printed):
        """A command whose first run fails with the stale-module error (and prints a failed summary) and whose later runs
        write `second_log` and print `second_printed`; each run notes whether the module cache was there when it began.
        It stands in for xcodebuild in one more way: given -resultBundlePath it refuses a bundle that exists already
        (as xcodebuild does: "Existing file at -resultBundlePath", status 70, nothing run), and otherwise writes a bundle
        whose Info.plist says which try made it."""
        marker = self.folder / "tried"
        program = ("import os, sys\n"
                   "log, bundle = sys.argv[1], sys.argv[2]\n"
                   "if bundle and os.path.exists(bundle):\n"
                   "    sys.stdout.write('xcodebuild: error: Existing file at -resultBundlePath \"' + bundle + '\"\\n')\n"
                   "    sys.exit(70)\n"
                   f"cache = {str(self.derived / 'ModuleCache.noindex')!r}\n"
                   f"marker = {str(marker)!r}\n"
                   "again = os.path.exists(marker)\n"
                   "open(marker, 'a').write('x')\n"
                   "if bundle:\n"
                   "    os.makedirs(bundle)\n"
                   "    open(os.path.join(bundle, 'Info.plist'), 'w').write('retry' if again else 'first')\n"
                   f"open(log, 'w').write(({second_log!r} if again else {STALE_LOG!r}) + "
                   "('CACHE ' + ('present' if os.path.exists(cache) else 'gone') + '\\n'))\n"
                   f"sys.stdout.write({second_printed!r} if again else {self.build_summary(STALE_LOG)!r})\n"
                   "sys.exit(0 if again else 1)\n")

        return lambda areas, classes, derived, log, jobs=3, extra=(), **_: [
            sys.executable, "-I", "-B", "-c", program, str(log), self.bundle_in(extra)]

    def run_count(self):
        """How many times the stale_then command ran (each run adds a character to its marker file)."""
        return len((self.folder / "tried").read_text())

    def test_the_stamp_is_checked_before_the_build_in_the_shards_derived_data_folder(self):
        with mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, LOG_PASSED)):
            self.run_main()
        self.assertEqual(self.prepared, [self.derived.resolve()])

    def test_a_build_that_failed_for_the_stale_cache_runs_again_with_the_caches_emptied_and_passes(self):
        with mock.patch.object(test_command, "area_command", self.stale_then(LOG_PASSED, SUMMARY_PASSED)):
            status, _ = self.run_main()
        self.assertEqual(status, 0)
        self.assertEqual(self.run_count(), 2)
        log = (self.out / "run.log").read_text()
        self.assertIn("CACHE gone", log, "the retry began with the module cache emptied")
        self.assertNotIn("has been modified", log, "the log is the retry's")
        self.assertTrue((self.derived / "Build" / "kept.o").exists(), "everything but the module caches is kept")

    def test_the_retry_gets_its_own_result_bundle_and_the_first_tries_is_kept_beside_it(self):
        # TL01: the first try's bundle made xcodebuild refuse the retry's identical -resultBundlePath (train 1116-2122).
        with mock.patch.object(test_command, "area_command", self.stale_then(LOG_PASSED, SUMMARY_PASSED)):
            status, _ = self.run_main()
        self.assertEqual(status, 0, "the retry ran: xcodebuild's stand-in did not refuse its bundle")
        self.assertEqual((self.out / "result.xcresult" / "Info.plist").read_text(), "retry",
                         "result.xcresult, the bundle the workflow uploads, is the retry's")
        self.assertEqual((self.out / runner.FIRST_TRY_BUNDLE / "Info.plist").read_text(), "first",
                         "the first try's bundle is kept for diagnosis")

    def test_a_run_that_needed_no_retry_leaves_one_bundle_and_no_first_try_bundle(self):
        with mock.patch.object(test_command, "area_command", self.stale_then(LOG_PASSED, SUMMARY_PASSED)), \
                mock.patch.object(runner, "build_failure", return_value=(None, None)):
            self.run_main()
        self.assertEqual((self.out / "result.xcresult" / "Info.plist").read_text(), "first")
        self.assertFalse((self.out / runner.FIRST_TRY_BUNDLE).exists())

    def test_failed_cleanup_keeps_the_first_error_and_bundle(self):
        """A failed folder reset or bundle move cannot start a usable second build."""
        def build(derived, command, full, request, log, minutes):
            """Leave one failed build's log and result bundle."""
            log.write_text(SCAN_LOG)
            (log.parent / "result.xcresult").mkdir(exist_ok=True)
            return self.build_summary(SCAN_LOG), False

        for target, name in ((runner.runner_module_cache.shutil, "rmtree"), (Path, "rename")):
            with self.subTest(name=name), mock.patch.object(target, name, side_effect=PermissionError("access denied")):
                self.out = self.folder / name
                self.derived.mkdir(parents=True, exist_ok=True)
                status, printed, calls = self.run_as_runner(build)
                self.assertEqual((status, calls), (1, 1))
                self.assertIn("access denied", printed)
                self.assertTrue((self.out / "result.xcresult").is_dir())
                summary = (self.out / "summary.md").read_text()
                self.assertIn(runner.runner_module_cache.MISSING_SCAN_MARKER, summary)
                self.assertNotIn("Module caches:", summary)

    def test_the_bundle_set_aside_takes_a_free_name_and_a_missing_bundle_is_no_problem(self):
        bundle = self.out / "result.xcresult"
        self.assertIsNone(runner.set_first_try_bundle_aside(bundle), "no bundle, nothing moved")
        for expected in (runner.FIRST_TRY_BUNDLE, "result.first-try-2.xcresult", "result.first-try-3.xcresult"):
            bundle.mkdir(parents=True)
            self.assertEqual(runner.set_first_try_bundle_aside(bundle), self.out / expected)
            self.assertFalse(bundle.exists())

    def test_a_broken_link_already_occupies_a_bundle_name(self):
        """Never replace a dangling link or lose the first result when the name is taken."""
        bundle = self.out / "result.xcresult"
        bundle.mkdir(parents=True)
        link = self.out / runner.FIRST_TRY_BUNDLE
        link.symlink_to("absent")
        self.assertEqual(runner.set_first_try_bundle_aside(bundle), self.out / "result.first-try-2.xcresult")
        self.assertTrue(link.is_symlink())

    def test_the_summary_says_why_the_run_went_twice_and_keeps_the_final_verdict(self):
        with mock.patch.object(test_command, "area_command", self.stale_then(LOG_PASSED, SUMMARY_PASSED)):
            self.run_main()
        summary = (self.out / "summary.md").read_text()
        notes = [line for line in summary.splitlines() if line.startswith("- Module caches: ")]
        self.assertEqual(len(notes), 1, summary)
        self.assertIn("has been modified since the module file", notes[0])
        self.assertIn("emptied", notes[0])
        self.assertIn("- Verdict: PASSED", summary)
        verdict, executed, failures, errors, _ = test_results.summarize((self.out / "run-summary.txt").read_text())
        self.assertEqual((verdict, executed, failures, errors), ("PASSED", "Executed 3 tests, with 0 failures", [], []))

    def test_a_retry_that_fails_again_is_the_last_and_its_failure_is_the_result(self):
        with mock.patch.object(test_command, "area_command", self.stale_then(LOG_PASSED, SUMMARY_FAILED)):
            status, _ = self.run_main()
        self.assertEqual(status, 1)
        self.assertEqual(self.run_count(), 2, "one retry, never more")

    def test_a_failure_with_tests_started_is_not_the_caches_and_is_not_retried(self):
        """Even without a test result yet, a suite start rules out a build retry."""
        started = "Test Suite 'Selected tests' started at 2026-11-16 10:00:00.000\n" + STALE_LOG
        with mock.patch.object(test_command, "area_command", self.child(self.build_summary(started), started, status=1)):
            status, _ = self.run_main()
        self.assertEqual(status, 1)
        self.assertNotIn("Module caches:", (self.out / "summary.md").read_text())
        self.assertTrue((self.derived / "ModuleCache.noindex" / "old.pcm").exists())

    def test_any_other_build_failure_is_not_retried(self):
        with mock.patch.object(test_command, "area_command",
                               self.child(SUMMARY_FAILED, "error: something else broke\n** TEST FAILED **\n", status=1)):
            self.run_main()
        self.assertNotIn("Module caches:", (self.out / "summary.md").read_text())
        self.assertTrue((self.derived / "ModuleCache.noindex" / "old.pcm").exists())

    def test_a_retry_has_only_the_time_left_after_the_folder_reset(self):
        """A five-minute part can run out of time while a restored build is being cleared."""
        def build(derived, command, full, request, log, minutes):
            """Report a missing scan and record the time allowed for each attempt."""
            limits.append(minutes)
            log.write_text(SCAN_LOG)
            return self.build_summary(SCAN_LOG), False

        def reset(derived, root):
            """Spend the given time on the folder and its new stamp."""
            clock.return_value = seconds
            return True

        for seconds, expected in ((60, [5, 4]), (300, [5])):
            limits = []
            with self.subTest(seconds=seconds), mock.patch.object(runner.time, "monotonic", return_value=0) as clock, \
                    mock.patch.object(runner.runner_module_cache, "reset_for_retry", side_effect=reset):
                self.run_as_runner(build)
                self.assertEqual(limits, expected)

    def test_with_too_little_of_the_limit_left_there_is_no_retry(self):
        with mock.patch.object(runner, "MINIMUM_RETRY_MINUTES", 100), \
                mock.patch.object(test_command, "area_command", self.stale_then(LOG_PASSED, SUMMARY_PASSED)):
            status, _ = self.run_main(limit_minutes=5)
        self.assertEqual(status, 1)
        self.assertIn("has been modified", (self.out / "run.log").read_text())

    def test_the_retry_of_a_full_suite_reads_its_log_again(self):
        self.write_request({"full": True, "areas": [], "classes": []})
        marker = self.folder / "full-tried"
        program = ("import os, sys\n"
                   f"marker = {str(marker)!r}\n"
                   "again = os.path.exists(marker)\n"
                   "open(marker, 'w').write('x')\n"
                   f"sys.stdout.write({LOG_PASSED!r} if again else {STALE_LOG!r})\n"
                   "sys.exit(0 if again else 1)\n")
        summaries = []
        real_run = runner.subprocess.run

        def fake_run(command, **keywords):
            """run-area.py --summarize, read by this stand-in from the log it is given; any other call is real."""
            if "--summarize" not in command:
                return real_run(command, **keywords)
            text = Path(command[-1]).read_text()
            summaries.append(text)
            return mock.Mock(stdout=SUMMARY_PASSED if "TEST SUCCEEDED" in text else self.build_summary(text), stderr="")

        with mock.patch.object(test_command, "full_suite_command",
                               lambda *a, **k: [sys.executable, "-I", "-B", "-c", program]), \
                mock.patch.object(runner.subprocess, "run", fake_run):
            status, _ = self.run_main()
        self.assertEqual(status, 0)
        self.assertEqual(len(summaries), 2)
        self.assertIn("Module caches:", (self.out / "summary.md").read_text())


class WatchdogTests(RunnerTestCase):
    """Exercise one watchdog tick with a fixed log age and no real process signals."""

    def test_the_candidate_watchdog_targets_only_the_release_host(self):
        """A stalled candidate must leave a Debug host from another part alone."""
        log = self.folder / "run.log"
        log.write_text("Test Suite 'A' started at x")
        finished = mock.Mock()
        finished.wait.side_effect = [False, True]
        with mock.patch.object(runner.time, "time", return_value=log.stat().st_mtime + 900), \
                mock.patch.object(runner.subprocess, "run") as stop:
            runner.watch_for_a_hung_run(log, finished, self.folder, "Release")
        pattern = stop.call_args.args[0][-1]
        host = str(self.folder / "Build/Products/Release/TextMouth.app/Contents/MacOS/TextMouth")
        self.assertRegex(host, pattern)
        self.assertNotRegex(host.replace("/Release/", "/Debug/"), pattern)

    def test_silence_only_stops_the_current_host_or_an_already_finished_build(self):
        """Wait through a compile, a stalled test, and a build that lingered past its last test."""
        log = self.folder / "run.log"
        derived = self.folder / "build" / "remote-DerivedData"
        for text, minutes, expected in (("Compiling", 4, None), ("Test Suite 'A' started at x", 15, "host"),
                                        (LOG_PASSED, 2, None), (LOG_PASSED, 3, "build")):
            with self.subTest(log=text, minutes=minutes):
                log.write_text(text)
                finished = mock.Mock()
                finished.wait.side_effect = [False, True]
                with mock.patch.object(runner.time, "time", return_value=log.stat().st_mtime + minutes * 60), \
                        mock.patch.object(runner.subprocess, "run") as stop:
                    runner.watch_for_a_hung_run(log, finished, derived)
                if expected is None:
                    stop.assert_not_called()
                    continue
                stop.assert_called_once()
                command, = stop.call_args.args
                pattern = command[-1]
                if expected == "host":
                    self.assertEqual(command[:-1], ["pkill", "-9", "-f"])
                    host = str(derived / "Build/Products/Debug/TextMouth.app/Contents/MacOS/TextMouth")
                    self.assertRegex(host, pattern)
                    self.assertRegex(f"{host} -argument", pattern)
                    self.assertNotRegex(f"{host}Helper", pattern)
                    self.assertNotRegex(f"inspect {host}", pattern)
                else:
                    self.assertEqual(command[:-1], ["pkill", "-f"])
                    self.assertRegex(f"xcodebuild test -derivedDataPath {derived}", pattern)
                    self.assertNotRegex(f"xcodebuild test -derivedDataPath {derived}-other", pattern)
                    suite = " ".join(test_command.full_suite_command(derived))
                    self.assertRegex(f"/usr/bin/{suite}", pattern)
                    # The wrapper can still be running the other bundle when one summary appears.
                    self.assertNotRegex(f"/usr/bin/python3 -I -B Scripts/agents/bundles_beside.py {suite}", pattern)
                self.assertNotRegex("xcodebuild test -derivedDataPath /other/build", pattern)


    def test_a_full_suite_quiet_between_its_bundles_is_left_alone(self):
        """TL146: the first bundle's summary ends the log until the second begins, and both are the suite's."""
        log = self.folder / "run.log"
        for text, stopped in ((bundle_logs.HOSTED_PASSED, False), (bundle_logs.HOSTED_PASSED + bundle_logs.MODULE_PASSED, True)):
            log.write_text(text)
            finished = mock.Mock()
            finished.wait.side_effect = [False, True]
            with self.subTest(both_ended=stopped), \
                    mock.patch.object(runner.time, "time", return_value=log.stat().st_mtime + 180), \
                    mock.patch.object(runner.subprocess, "run") as stop:
                runner.watch_for_a_hung_run(log, finished, self.folder, bundles=runner.testkit.MAC_TEST_FOLDERS)
                self.assertEqual(stop.called, stopped)

    def test_only_a_full_suite_waits_for_both_bundles(self):
        """A request of named classes may run one bundle alone, so its watchdog asks for none."""
        for full, bundles in ((True, runner.testkit.MAC_TEST_FOLDERS), (False, ())):
            with self.subTest(full=full), mock.patch.object(runner, "watch_for_a_hung_run") as watch:
                runner.execute(self.folder, [sys.executable, "-I", "-c", ""], False, {"full": full}, self.folder / "run.log", 1)
                self.assertEqual(watch.call_args.args[-1], bundles)


class ProgressTests(RunnerTestCase):
    """The runner says where a long run has got to, since a step's log is empty until it ends."""

    def test_a_slow_run_prints_the_last_line_of_its_log(self):
        log = self.folder / "live.log"
        log.write_text("Compiling Foo.swift\nCompiling Bar.swift\n")
        out = io.StringIO()
        with mock.patch.object(runner, "PROGRESS_SECONDS", 0.05), contextlib.redirect_stdout(out):
            finished = runner.threading.Event()
            thread = runner.threading.Thread(target=runner.print_progress, args=(log, finished))
            thread.start()
            runner.time.sleep(0.3)
            finished.set()
            thread.join(5)
        self.assertIn("last: Compiling Bar.swift", out.getvalue())
        self.assertIn("log 40 bytes", out.getvalue())

    def test_a_log_not_written_yet_is_said_so(self):
        out = io.StringIO()
        with mock.patch.object(runner, "PROGRESS_SECONDS", 0.05), contextlib.redirect_stdout(out):
            finished = runner.threading.Event()
            thread = runner.threading.Thread(target=runner.print_progress, args=(self.folder / "none.log", finished))
            thread.start()
            runner.time.sleep(0.2)
            finished.set()
            thread.join(5)
        self.assertIn("(nothing yet)", out.getvalue())


class TimeLimitTests(RunnerTestCase):
    """A test that waits for something the runner lacks fails after a short limit, not its own long one."""

    def test_the_default_limit_is_two_minutes_and_a_request_may_change_it(self):
        self.assertEqual(runner.time_limit_arguments({}),
                         ["-test-timeouts-enabled", "YES", "-default-test-execution-time-allowance", "120",
                          "-maximum-test-execution-time-allowance", "120"])
        self.assertIn("30", runner.time_limit_arguments({"test_seconds": 30}))

    def test_both_commands_get_the_limit(self):
        seen = {}

        def spy_area(areas, classes, derived, log, jobs=3, extra=(), **_):
            seen["area"] = list(extra)
            return self.child(SUMMARY_PASSED, LOG_PASSED)(areas, classes, derived, log)

        with mock.patch.object(test_command, "area_command", spy_area):
            self.run_main()
        self.write_request({"areas": [], "classes": [], "full": True})

        def spy_full(derived, result_bundle=None, extra=()):
            seen["full"] = list(extra)
            return [sys.executable, "-I", "-B", "-c", f"import sys; sys.stdout.write({LOG_PASSED!r})"]

        with mock.patch.object(test_command, "full_suite_command", spy_full):
            self.run_main()
        limit = runner.time_limit_arguments({})
        self.assertEqual(seen["area"][:len(limit)], limit)
        self.assertEqual(seen["full"][:len(limit)], limit)

    def test_an_area_run_keeps_its_result_bundle_where_the_workflow_uploads_it_from(self):
        seen = {}

        def spy(areas, classes, derived, log, jobs=3, extra=(), **_):
            seen["extra"] = list(extra)
            return self.child(SUMMARY_PASSED, LOG_PASSED)(areas, classes, derived, log)

        with mock.patch.object(test_command, "area_command", spy):
            self.run_main()
        extra = seen["extra"]
        self.assertEqual(Path(extra[extra.index("-resultBundlePath") + 1]).resolve(), (self.out / "result.xcresult").resolve())

    def test_the_limit_is_far_above_the_slowest_test_on_the_development_mac(self):
        self.assertGreaterEqual(runner.TEST_SECONDS, 4 * 21, "the slowest local test took 21 seconds on November 6, 2026")


class StoppedRunTests(RunnerTestCase):
    """The real run-area.py in the runner's hands, with a stand-in for xcodebuild."""

    # Says that it is at work by writing its process number beside itself, waits for a signal, and writes down which one came.
    WAITING = """#!/bin/sh
trap 'echo INT > "$0.ended"; exit 130' INT
trap 'echo TERM > "$0.ended"; exit 143' TERM
sleep 60 &
echo $$ > "$0.new"
mv "$0.new" "$0.at-work"
wait
"""

    def setUp(self):
        """Puts the stand-in first on the search path, and makes the command that the runner uses for one class."""
        super().setUp()
        self.tool = self.folder / "bin" / "xcodebuild"
        self.tool.parent.mkdir()
        self.write_tool(self.WAITING)
        patcher = mock.patch.dict(os.environ, {"PATH": f"{self.tool.parent}:{os.environ['PATH']}"})
        patcher.start()
        self.addCleanup(patcher.stop)
        self.log = self.folder / "run.log"
        self.command = test_command.area_command([], ["ConfigSyncTests"], self.folder / "derived", self.log, beside=True)

    def write_tool(self, text):
        """Makes `text` the stand-in."""
        self.tool.write_text(text)
        self.tool.chmod(0o755)

    def when_at_work(self):
        """Waits until the stand-in is at work; returns its process number, which its group has too. It is ended after the test."""
        said = Path(f"{self.tool}.at-work")
        until = time.monotonic() + 60
        while not said.exists():
            self.assertLess(time.monotonic(), until, "run-area.py never started xcodebuild")
            time.sleep(0.02)
        group = int(said.read_text())
        self.addCleanup(process_groups.signal_group, group, signal.SIGKILL)
        return group

    def check_it_was_ended(self, group):
        """Checks that the stand-in got an interrupt and that nothing of its group is left."""
        until = time.monotonic() + 10
        while process_groups.signal_group(group, 0):
            self.assertLess(time.monotonic(), until, "xcodebuild was left at work")
            time.sleep(0.02)
        self.assertEqual(Path(f"{self.tool}.ended").read_text(), "INT\n")

    def test_the_time_limit_ends_the_xcodebuild_of_an_area_run(self):
        """The limit's SIGTERM goes to run-area.py alone, whose xcodebuild has a process group of its own (TL136)."""
        groups = []

        class OverOnceAtWork(subprocess.Popen):
            """A command whose time is over as soon as the stand-in is at work, however busy the Mac is."""

            def communicate(command, input=None, timeout=None):  # noqa: N805  (`self` is the test's)
                if not groups:
                    groups.append(self.when_at_work())
                    raise subprocess.TimeoutExpired(command.args, timeout)
                return super().communicate(input, timeout)

        with mock.patch.object(runner.subprocess, "Popen", OverOnceAtWork), contextlib.redirect_stdout(io.StringIO()):
            output, timed_out = runner.execute(self.folder, self.command, False, {"full": False}, self.log, 1)
        self.assertTrue(timed_out, output)
        self.check_it_was_ended(groups[0])

    def test_an_interrupt_by_hand_ends_it_too_and_says_so(self):
        run = subprocess.Popen(self.command, cwd=runner.ROOT, stdout=subprocess.PIPE, text=True)
        group = self.when_at_work()
        run.send_signal(signal.SIGINT)
        output, _ = run.communicate(timeout=60)
        self.assertEqual(run.returncode, 130, output)
        self.assertIn("interrupted; the log so far is at", output)
        self.check_it_was_ended(group)

    def test_a_run_that_ends_by_itself_is_read_as_before(self):
        passed = self.folder / "passed.txt"
        passed.write_text(LOG_PASSED)
        self.write_tool(f"#!/bin/sh\ncat '{passed}'\n")
        with contextlib.redirect_stdout(io.StringIO()):
            output, timed_out = runner.execute(self.folder, self.command, False, {"full": False}, self.log, 1)
        self.assertFalse(timed_out)
        self.assertRegex(output, r"PASSED in \d")


def runner_skips_read(path):
    """runner_skips.read_skips on `path` (the module the runner takes its skips from)."""
    import runner_skips
    return runner_skips.read_skips(path)


class SkipTests(RunnerTestCase):
    """Tests the runner leaves out, because the runner lacks what they need."""

    def skips_file(self, text):
        """Writes a skips file and returns its path."""
        path = self.folder / "skips.txt"
        path.write_text(text)
        return path

    def test_a_skips_file_is_read_as_class_test_and_reason(self):
        path = self.skips_file("# a comment\n\nFooTests.testBar  # hangs on the runner\nBazTests.testQux  # x\nWholeTests  # the class\n")
        self.assertEqual(runner.read_skips(path), [("FooTests", "testBar", "hangs on the runner"),
                                                   ("BazTests", "testQux", "x"), ("WholeTests", None, "the class")])

    def test_a_line_that_does_not_parse_raises_naming_it(self):
        # The review's probe: a stray comma made a whole entry vanish and the test still pass.
        for bad in ("PublishedFileProgressTests,  # reason", "Foo Tests.testBar  # reason", "FooTests.testBar", "FooTests.testBar  #",
                    "FooTests.test-bar  # reason", "Foo.Bar.baz  # reason", "not-a-test-name  # reason"):
            with self.subTest(line=bad):
                path = self.skips_file(f"GoodTests  # fine\n{bad}\n")
                with self.assertRaises(runner.BadSkipLine) as caught:
                    runner.read_skips(path)
                self.assertIn(":2:", str(caught.exception), "the message names the line")

    def test_a_bad_skips_file_stops_the_job_before_the_build(self):
        path = self.skips_file("FooTests,  # stray\n")
        with mock.patch.object(runner, "read_skips", side_effect=lambda: runner_skips_read(path)), \
                contextlib.redirect_stderr(io.StringIO()) as err, \
                mock.patch.object(test_command, "area_command", side_effect=AssertionError("must not build")):
            status, _ = self.run_main()
        self.assertEqual(status, 2)
        self.assertIn("FooTests,", err.getvalue())

    def test_a_whole_class_becomes_a_skip_testing_argument_of_the_class(self):
        self.assertEqual(runner.skip_arguments([("WholeTests", None, "x")]),
                         ["-skip-testing:TextMouthProductionTests/WholeTests"])

    def test_a_missing_skips_file_skips_nothing(self):
        self.assertEqual(runner.read_skips(self.folder / "none.txt"), [])

    def test_each_skip_becomes_a_skip_testing_argument(self):
        self.assertEqual(runner.skip_arguments([("FooTests", "testBar", "")]),
                         ["-skip-testing:TextMouthProductionTests/FooTests/testBar"])

    def test_a_skip_is_named_under_its_classs_bundle(self):
        # xcodebuild ignores a -skip-testing under the wrong bundle without a word (Xcode 27.2, TL43).
        inventory = {"ModTests": runner.testkit.HostedClass("ModTests", "TextMouthModuleTests/ModTests.swift", 1, 2),
                     "FooTests": runner.testkit.HostedClass("FooTests", "TextMouthProductionTests/FooTests.swift", 1, 1)}
        self.assertEqual(runner.skip_arguments([("ModTests", None, ""), ("FooTests", "testBar", ""), ("Gone", None, "")],
                                               inventory),
                         ["-skip-testing:TextMouthModuleTests/ModTests", "-skip-testing:TextMouthProductionTests/FooTests/testBar",
                          "-skip-testing:TextMouthProductionTests/Gone"])

    def test_the_runner_reads_the_trees_classes_only_when_something_is_skipped(self):
        request = {"full": True, "areas": [], "classes": []}
        with mock.patch.object(runner.testkit, "mac_test_classes", side_effect=AssertionError("must not read")):
            self.assertFalse(any(a.startswith("-skip-testing") for a in runner.runner_arguments(request, [])))
        found = {"FooTests": runner.testkit.HostedClass("FooTests", "TextMouthModuleTests/FooTests.swift", 1, 1)}
        with mock.patch.object(runner.testkit, "mac_test_classes", return_value=found):
            self.assertEqual(runner.runner_arguments(request, [("FooTests", "testBar", "")])[-1],
                             "-skip-testing:TextMouthModuleTests/FooTests/testBar")

    def test_a_full_run_and_an_area_run_leave_out_every_skip(self):
        skips = [("FooTests", "testBar", ""), ("BazTests", "testQux", "")]
        for request in ({"full": True, "areas": [], "classes": []}, {"full": False, "areas": ["stats"], "classes": []}):
            with self.subTest(request=request):
                self.assertEqual(len(runner.selected_skips(request, skips)), 2)

    def test_a_run_of_named_classes_leaves_out_only_the_skips_of_those_classes(self):
        skips = [("FooTests", "testBar", ""), ("BazTests", "testQux", "")]
        chosen = runner.selected_skips({"full": False, "areas": [], "classes": ["FooTests"]}, skips)
        self.assertEqual(chosen, [("FooTests", "testBar", "")])

    def test_a_run_of_one_method_keeps_the_skips_of_its_class(self):
        skips = [("FooTests", "testBar", ""), ("BazTests", "testQux", "")]
        chosen = runner.selected_skips({"full": False, "areas": [], "classes": ["FooTests/testOther"]}, skips)
        self.assertEqual(chosen, [("FooTests", "testBar", "")])

    def test_a_probe_request_leaves_nothing_out_however_much_it_asks_for(self):
        skips = [("FooTests", "testBar", ""), ("BazTests", "testQux", "")]
        for request in ({"full": True, "areas": [], "classes": []}, {"full": False, "areas": ["stats"], "classes": []},
                        {"full": False, "areas": [], "classes": ["FooTests"]}):
            with self.subTest(request=request):
                self.assertEqual(runner.selected_skips({**request, "no_skips": True}, skips), [])
                self.assertNotEqual(runner.selected_skips({**request, "no_skips": False}, skips), [])

    def test_the_arguments_hold_the_time_limit_and_the_skips(self):
        arguments = runner.runner_arguments({"full": True, "areas": [], "classes": []}, [("FooTests", "testBar", "")])
        self.assertEqual(arguments[:2], ["-test-timeouts-enabled", "YES"])
        self.assertEqual(arguments[-1], "-skip-testing:TextMouthProductionTests/FooTests/testBar")

    def test_parallel_workers_are_asked_for_only_by_a_request_that_says_so_with_a_sensible_number(self):
        self.assertEqual(runner.parallel_arguments({}), [])
        for odd in (True, 1, 0, 4, "2", 2.0, None):
            with self.subTest(odd=odd):
                self.assertEqual(runner.parallel_arguments({"parallel_workers": odd}), [])
        self.assertEqual(runner.parallel_arguments({"parallel_workers": 2}),
                         ["-parallel-testing-enabled", "YES", "-parallel-testing-worker-count", "2",
                          "-maximum-parallel-testing-workers", "2"])
        request = {"full": True, "areas": [], "classes": [], "parallel_workers": 3}
        self.assertIn("-parallel-testing-worker-count", runner.runner_arguments(request, []))

    def test_a_request_repeats_every_test_only_with_a_sensible_number_and_then_takes_no_retry(self):
        self.assertEqual(runner.iteration_arguments({}), [])
        for odd in (True, 1, 0, 101, "50", 50.0, None):
            with self.subTest(odd=odd):
                self.assertEqual(runner.iteration_arguments({"test_iterations": odd}), [])
        self.assertEqual(runner.iteration_arguments({"test_iterations": 50}), ["-test-iterations", "50"])
        request = {"full": False, "areas": [], "classes": ["FooTests"], "test_iterations": 50}
        extra = runner.runner_arguments(request, [])
        # The repeats are the only -test-iterations, and the Xcode retry (which counts tries, not repeats) is gone.
        for command in (test_command.area_command([], ["FooTests"], "/d", "/l", extra=extra),
                        test_command.full_suite_command("/d", extra=extra)):
            joined = " ".join(command)
            self.assertEqual(joined.count("-test-iterations"), 1, joined)
            self.assertIn("-test-iterations 50", joined.replace("--xcodebuild-arg=", ""))
            self.assertNotIn("-retry-tests-on-failure", joined)
        # Without the key the retry stays as it was.
        plain = " ".join(test_command.full_suite_command("/d", extra=runner.runner_arguments({"full": True, "areas": [], "classes": []}, [])))
        self.assertIn("-retry-tests-on-failure -test-iterations 3", plain)

    @staticmethod
    def declared_tests():
        """{class name: {test names}} read from the sources of every Mac test bundle (testkit.MAC_TEST_FOLDERS, as the
        runner names a skip under its class's bundle): a test is a `func test...()` indented one level inside a class
        or an extension of it (a line scanner, as testkit's)."""
        import re
        root = Path(test_command.AGENTS).parents[1]
        declared = {}
        sources = [source for folder in runner.testkit.MAC_TEST_FOLDERS for source in (root / folder).glob("*.swift")]
        for source in sources:
            current = None
            for text in source.read_text(encoding="utf-8", errors="replace").splitlines():
                if text.startswith("}"):
                    current = None
                    continue
                match = re.match(r"^(?:(?:private|fileprivate|internal|public|open|final)\s+)*(class|extension|struct|enum)\s+([A-Za-z_][\w.]*)", text)
                if match:
                    current = match.group(2) if match.group(1) in ("class", "extension") else None
                    if current:
                        declared.setdefault(current, set())
                    continue
                match = re.match(r"^    (?:@\w+\s+)*(?:(?:private|fileprivate|override)\s+)*func\s+(test\w*)\s*\(\s*\)", text)
                if current and match:
                    declared[current].add(match.group(1))
        return declared

    def test_the_real_skips_file_names_only_tests_that_exist_each_in_its_own_class(self):
        # A skip of a test that was renamed or removed would silently skip nothing, and its reason would lie. A test is
        # looked for in its own class, not anywhere in the sources (the review's probe found the substring check too loose).
        declared = self.declared_tests()
        for owner, test, reason in runner.read_skips():
            with self.subTest(skip=f"{owner}.{test}"):
                self.assertIn(owner, declared, f"{owner} is not a test class")
                if test:
                    self.assertIn(test, declared[owner], f"{owner} has no test {test}")
                self.assertTrue(reason, "every skip says why")
                self.assertIn("still runs on the development Mac", reason, "every skip says the Mac still runs it")
                self.assertNotIn("timing", reason.lower().split(";")[0], "a timing failure is flaky, not a reason to skip")

    def test_a_test_named_under_another_class_is_not_found_in_its_own(self):
        declared = self.declared_tests()
        self.assertIn("testARefusedRenderIsReportedAtOnce", declared["AudioEngineBehaviorTests"])
        self.assertNotIn("testARefusedRenderIsReportedAtOnce", declared["PlaylistImportTests"])

    def test_the_real_skips_file_exists_is_not_empty_and_is_not_ignored_by_version_control(self):
        # The first sharded run on GitHub left out no test at all because "*.txt" is ignored, so the file
        # named runner-skips.txt was never committed or pushed.
        import subprocess
        root = Path(test_command.AGENTS).parents[1]
        self.assertTrue(runner.SKIPS_FILE.exists(), "the skips file is missing")
        self.assertGreater(len(runner.read_skips()), 0)
        for name in ("class-times.json", "runner-skips.conf"):
            ignored = subprocess.run(["git", "check-ignore", "-q", str(runner.AGENTS / name)], cwd=root).returncode
            self.assertEqual(ignored, 1, f"{name} is ignored, so the runner would never have it")

    def test_the_summary_says_how_many_tests_were_left_out(self):
        with mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, LOG_PASSED)), \
                mock.patch.object(runner, "read_skips", return_value=[("FooTests", "testBar", "x")]):
            self.run_main()
        self.assertIn("Left out on the runner: 1 tests or classes", (self.out / "summary.md").read_text())


class VoiceOverProbeHookTests(RunnerTestCase):
    """A request sent by hand that asks for the VoiceOver probe (TL50, runner_voiceover_probe.py) runs the Mac's probe once,
    on the first shard, before the tests, whatever classes it names; no other request runs it."""

    # The request key, from the module that defines it (only the probe's own files spell it out).
    KEY = runner.runner_voiceover_probe.REQUEST_KEY

    def run_with_probe(self, request, extra=()):
        """Runs main() on `request` with the probe and the test command replaced by recorders; returns what ran, in order:
        ("probe", its folder) and "tests"."""
        self.write_request(request)
        happened = []

        def tests(areas, classes, derived, log, jobs=3, extra=(), **_):
            happened.append("tests")
            return self.child(SUMMARY_PASSED, LOG_PASSED)(areas, classes, derived, log)

        with mock.patch.object(runner.runner_voiceover_probe, "probe", lambda folder: happened.append(("probe", folder))), \
                mock.patch.object(runner, "classes_of", return_value=list(request.get("classes", []))), \
                mock.patch.object(test_command, "area_command", tests):
            self.run_main(extra=extra)
        return happened

    def test_a_request_that_asks_runs_the_probe_once_before_the_tests(self):
        happened = self.run_with_probe({"classes": ["FooTests"], self.KEY: True})
        self.assertEqual(happened, [("probe", self.out.resolve() / "voiceover-probe"), "tests"])

    def test_a_request_naming_only_the_iphones_probe_class_still_runs_the_macs_probe(self):
        # The iPhone's class leaves the Mac's shard nothing to test (read_request moves it to the iPhone's classes).
        happened = self.run_with_probe({"classes": ["VoiceOverProbeUITests"], self.KEY: True})
        self.assertEqual(happened, [("probe", self.out.resolve() / "voiceover-probe")])
        self.assertIn("dealt no test classes", (self.out / "run.log").read_text())

    def test_only_the_first_shard_runs_it(self):
        happened = self.run_with_probe({"classes": ["FooTests", "BarTests"], self.KEY: True},
                                       extra=["--shard", "2", "--of", "2"])
        self.assertNotIn("probe", [entry[0] for entry in happened if isinstance(entry, tuple)])

    def test_no_other_request_runs_it(self):
        for request in ({"classes": ["FooTests"]}, {"classes": ["FooTests"], self.KEY: "true"},
                        {"classes": ["FooTests"], self.KEY: 1}):
            with self.subTest(request=request):
                self.assertEqual(self.run_with_probe(request), ["tests"])


class SizeTrialHookTests(RunnerTestCase):
    """A request sent by hand that asks for a size trial (runner_size_trial.py) builds and measures apps in place of the
    tests, in every shard; no other request does."""

    def run_with_trial(self, request, extra=()):
        """Runs main() on `request` with the trial and the test command replaced by recorders; returns (main's exit status,
        what ran, in order: ("trial", its shard, the shard count, its folder, its minutes) and "tests")."""
        self.write_request(request)
        happened = []

        def tests(areas, classes, derived, log, jobs=3, extra=(), **_):
            happened.append("tests")
            return self.child(SUMMARY_PASSED, LOG_PASSED)(areas, classes, derived, log)

        def trial(request, number, count, out, limit_minutes):
            happened.append(("trial", number, count, out, limit_minutes))
            return 1

        with mock.patch.object(runner.runner_size_trial, "run", trial), \
                mock.patch.object(runner, "classes_of", return_value=list(request.get("classes", []))), \
                mock.patch.object(test_command, "area_command", tests):
            return self.run_main(extra=extra)[0], happened

    def test_a_request_that_asks_runs_the_trial_and_no_test(self):
        status, happened = self.run_with_trial({"classes": ["FooTests"], runner.runner_size_trial.REQUEST_KEY: {}},
                                               extra=["--shard", "2", "--of", "4"])
        self.assertEqual(happened, [("trial", 2, 4, self.out.resolve(), 5)])
        self.assertEqual(status, 1, "the trial's own status")

    def test_no_other_request_runs_it(self):
        status, happened = self.run_with_trial({"classes": ["FooTests"]})
        self.assertEqual((status, happened), (0, ["tests"]))


class ShardTests(RunnerTestCase):
    """A job that runs its share of a request."""

    CLASSES = ["AlphaTests", "BetaTests", "GammaTests", "DeltaTests", "EpsilonTests"]

    def test_the_slices_of_all_shards_together_are_the_request_exactly_once(self):
        request = {"areas": ["stats"], "classes": ["ExtraTests"], "full": True}
        with mock.patch.object(runner, "classes_of", return_value=self.CLASSES + ["ExtraTests"]):
            slices = [runner.sliced(request, number, 3) for number in (1, 2, 3)]
        every = [name for one in slices for name in one["classes"]]
        self.assertEqual(sorted(every), sorted(self.CLASSES + ["ExtraTests"]))
        for one in slices:
            self.assertEqual((one["areas"], one["full"]), ([], False), "a slice names classes and is never the full suite")
        self.assertEqual([one["shard"] for one in slices], ["1 of 3", "2 of 3", "3 of 3"])

    def test_the_slices_of_a_request_for_the_full_suite_are_every_class_once_dealt_as_the_merge_gates_are(self):
        # Two parts of a list asked for the whole suite in two pieces by "full" alone, and ran nothing (December 24, 2026).
        self.write_request({"full": True, "no_warnings": True})
        part, gate = runner.read_request(self.request), {"areas": ["all"], "classes": [], "full": True}
        slices, gates = ([runner.sliced(request, number, 2)["classes"] for number in (1, 2)] for request in (part, gate))
        every = [name for name, found in runner.testkit.mac_test_classes(runner.ROOT).items() if found.runnable]
        self.assertEqual(sorted(slices[0] + slices[1]), sorted(every))
        self.assertEqual(slices, gates)

    def test_the_hosted_and_the_host_free_classes_are_each_dealt_evenly(self):
        # A job runs the two beside each other, so it lasts as long as its hosted classes. One deal by the sum would give the
        # job without LongModuleTests all the hosted classes but one.
        folders = {**dict.fromkeys(["OneTests", "TwoTests", "ThreeTests", "FourTests"], "TextMouthProductionTests"),
                   "LongModuleTests": "TextMouthModuleTests", "ShortModuleTests": "TextMouthModuleTests"}
        known = {name: runner.testkit.HostedClass(name, f"{folder}/{name}.swift", 1, 1) for name, folder in folders.items()}
        times = {**dict.fromkeys(["OneTests", "TwoTests", "ThreeTests", "FourTests"], 100.0), "LongModuleTests": 200.0}
        with mock.patch.object(runner.testkit, "mac_test_classes", return_value=known), \
                mock.patch.object(runner.shard, "load_times", return_value=times):
            slices = runner.dealt(list(folders), 2)
            pair = runner.dealt(["OneTests", "ShortModuleTests"], 2)
        self.assertEqual(sorted(sum(slices, [])), sorted(folders), "every class once")
        self.assertEqual([len([name for name in one if "Module" not in name]) for one in slices], [2, 2])
        self.assertEqual([len([name for name in one if "Module" in name]) for one in slices], [1, 1])
        self.assertEqual(pair, [["OneTests"], ["ShortModuleTests"]], "no job is left without a class")

    def test_the_joined_results_name_the_whole_request_whichever_shard_came_back(self):
        """They held the request of the first shard, as if its classes were all that ran (TL138)."""
        request = {"areas": ["stats"], "classes": self.CLASSES, "full": False, "shards": 2, "no_warnings": True}
        for missing in (None, 1, 2):
            with self.subTest(missing=missing), mock.patch.object(runner, "classes_of", return_value=self.CLASSES):
                shards, joined = self.folder / f"shards-{missing}", self.folder / f"joined-{missing}"
                for number in {1, 2} - {missing}:
                    out = shards / f"shard-results-{number}"
                    out.mkdir(parents=True)
                    part = runner.sliced(request, number, 2)
                    self.assertLess(len(part["classes"]), len(self.CLASSES))
                    runner.write_results(part, out, SUMMARY_PASSED, True, 1.0, 0)
                    (out / "run.log").write_text(LOG_PASSED)
                self.assertEqual(merge_shards.merge(shards, joined, 2), missing is None)
                self.assertEqual(json.loads((joined / "request.json").read_text()), request)

    def test_a_method_named_beside_its_class_is_dealt_with_it(self):
        """Dealt apart, the method ran in one slice and again with its class in the other (TL132)."""
        request = {"areas": [], "classes": ["ConfigSyncTests/testIt", "ConfigSyncTests", "LoneTests/testOne", "LoneTests/testTwo"],
                   "full": False}
        slices = [runner.sliced(request, number, 2)["classes"] for number in (1, 2)]
        self.assertEqual(sorted(slices[0] + slices[1]), ["ConfigSyncTests", "LoneTests/testOne", "LoneTests/testTwo"])

    def test_one_shard_leaves_the_request_alone(self):
        request = {"areas": ["stats"], "classes": [], "full": True}
        self.assertIs(runner.sliced(request, 1, 1), request)

    def test_a_slice_keeps_every_rule_of_the_request(self):
        # TL57: the merge gate's full suite runs as shards, and each shard applies the request's rules to its own build
        # and tests ("no_warnings", "strict_performance", "limit_minutes"), so a slice narrows only what it runs. A rule
        # it dropped would let every shard of the gate pass a Swift warning, and the gate with them.
        request = {"areas": ["all"], "classes": [], "full": True, "shards": 2, "ios_size": False, "no_warnings": True,
                   "strict_performance": True, "limit_minutes": 90, "requests": [{"agent": "gate", "head": "abc1234"}]}
        narrowed = ("areas", "classes", "full", "shard", merge_shards.WHOLE_REQUEST)
        with mock.patch.object(runner, "classes_of", return_value=self.CLASSES):
            for number in (1, 2):
                rules = {key: value for key, value in runner.sliced(request, number, 2).items() if key not in narrowed}
                self.assertEqual(rules, {key: value for key, value in request.items() if key not in narrowed}, number)

    def test_a_shard_runs_only_its_classes(self):
        self.write_request({"areas": ["stats"], "classes": []})
        seen = []

        def spy(areas, classes, derived, log, jobs=3, extra=(), **_):
            seen.append((areas, classes))
            return self.child(SUMMARY_PASSED, LOG_PASSED)(areas, classes, derived, log)

        with mock.patch.object(runner, "classes_of", return_value=self.CLASSES), \
                mock.patch.object(test_command, "area_command", spy):
            status, _ = self.run_main(extra=["--shard", "2", "--of", "2"])
        self.assertEqual(status, 0)
        self.assertEqual(seen[0][0], [])
        expected = runner.shard.split(self.CLASSES, runner.shard.load_times(), 2)[1]
        self.assertEqual(seen[0][1], expected)
        self.assertIn("(shard 2 of 2)", (self.out / "summary.md").read_text())

    def test_a_shard_dealt_no_classes_passes_having_run_nothing(self):
        self.write_request({"areas": ["stats"], "classes": []})
        with mock.patch.object(runner, "classes_of", return_value=["OnlyTests"]):
            status, _ = self.run_main(extra=["--shard", "2", "--of", "2"])
        self.assertEqual(status, 0)
        self.assertIn("Executed 0 tests", (self.out / "run-summary.txt").read_text())

    def test_a_shard_number_outside_the_count_is_refused(self):
        with contextlib.redirect_stderr(io.StringIO()):
            status, _ = self.run_main(extra=["--shard", "3", "--of", "2"])
        self.assertEqual(status, 2)

    def test_classes_of_expands_areas_with_run_area_and_keeps_the_requests_own(self):
        class Done:
            stdout = "AlphaTests\nBetaTests\n"

        calls = []
        with mock.patch.object(runner.subprocess, "run", lambda command, **more: calls.append(command) or Done()):
            names = runner.classes_of({"areas": ["stats", "logs"], "classes": ["BetaTests", "ZetaTests"]})
        self.assertEqual(names, ["AlphaTests", "BetaTests", "ZetaTests"])
        self.assertEqual(calls[0][-3:], ["--list", "stats", "logs"])

    def test_all_in_the_areas_lists_every_class(self):
        calls = []

        class Done:
            stdout = "A\n"

        with mock.patch.object(runner.subprocess, "run", lambda command, **more: calls.append(command) or Done()):
            runner.classes_of({"areas": ["stats", "all"], "classes": []})
        self.assertEqual(calls[0][-2:], ["--list", "all"])


class FullSuiteTests(RunnerTestCase):
    """A request for the full suite, whose output is its log."""

    def test_the_candidate_runs_the_whole_mac_suite_with_the_testable_full_profile(self):
        """The list asks for the whole optimized suite. An ordinary run keeps Debug."""
        self.write_request({"candidate": "mac"})
        request = runner.read_request(self.request)
        self.assertTrue(request["full"])
        self.assertTrue(request["no_warnings"])
        settings = runner.runner_arguments(request, [])
        self.assertIn("SWIFT_LTO=" + runner.size_settings.LTO_BUT_IN_TESTS, settings)
        self.assertIn("ENABLE_TESTABILITY=YES", settings)
        self.assertEqual(settings[settings.index("-configuration") + 1], "Release")
        self.assertNotIn("-internalize-at-link", " ".join(settings))
        self.assertNotIn("-configuration", runner.runner_arguments({"areas": [], "classes": [], "full": True}, []))

    def test_the_mac_candidate_can_count_redraws_without_enabling_debug(self):
        """ReadingListViewTests and the other window tests require positive draw counts even in Release."""
        flag = "SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) TEXTMOUTH_COUNT_VIEW_BODIES"
        self.write_request({"candidate": "mac"})
        self.assertIn(flag, runner.runner_arguments(runner.read_request(self.request), []))
        self.assertNotIn(flag, runner.runner_arguments({"full": True}, []))
        self.assertNotIn(flag, runner.size_settings.testable())

    def test_only_the_mac_candidate_adds_the_ffmpeg_helpers_test_modes_to_release(self):
        """Four Mac tests need confinement, formcheck and signalcheck. Leave the shipped helper and iPhone alone."""
        flag = "OTHER_CFLAGS=$(inherited) -DTMFF_TEST_MODES=1"
        self.write_request({"candidate": "mac"})
        self.assertIn(flag, runner.runner_arguments(runner.read_request(self.request), []))
        self.assertNotIn(flag, runner.runner_arguments({"full": True}, []))
        self.assertNotIn(flag, runner.size_settings.testable(runner.size_settings.FULL))
        self.assertNotIn(flag, runner.size_settings.settings(profile=runner.size_settings.FULL))

    def test_the_candidate_cannot_start_a_full_link_on_a_development_mac(self):
        """Fail before any build or system settings. No test ever runs the command."""
        self.write_request({"candidate": "mac"})
        with mock.patch.dict(runner.os.environ, {"GITHUB_ACTIONS": "false"}), \
                mock.patch.object(runner, "run_tests", side_effect=AssertionError("started a candidate")), \
                contextlib.redirect_stderr(io.StringIO()) as error:
            status, _ = self.run_main()
        self.assertEqual(status, 2)
        self.assertIn("GitHub", error.getvalue())

    def test_the_full_suite_is_run_with_the_shared_command_and_its_log_is_summarised(self):
        self.write_request({"areas": [], "classes": [], "full": True})
        seen = {}

        def fake_full(derived, result_bundle=None, extra=()):
            seen.update(derived=derived, bundle=result_bundle)
            program = f"import sys; sys.stdout.write({LOG_PASSED!r})"
            return [sys.executable, "-I", "-B", "-c", program]

        with mock.patch.object(test_command, "full_suite_command", fake_full):
            status, out = self.run_main()
        self.assertEqual(status, 0, out)
        self.assertEqual((self.out / "run.log").read_text(), LOG_PASSED)
        self.assertEqual(Path(seen["bundle"]).resolve(), (self.out / "result.xcresult").resolve())
        # The summary is run-area.py's own reading of that log.
        self.assertIn("Executed 3 tests", (self.out / "run-summary.txt").read_text())
        self.assertIn("the full suite", (self.out / "summary.md").read_text())


class RequestTests(RunnerTestCase):
    """Reading the request."""

    def test_missing_lists_and_flag_are_filled_in(self):
        self.write_request({})
        self.assertEqual(runner.read_request(self.request), {"areas": [], "classes": [], "full": False})

    def test_interface_test_classes_move_out_of_the_mac_classes(self):
        # run-area.py would refuse them as unknown classes; the iPhone job runs them (run-ios-ui-tests.py).
        self.write_request({"areas": ["stats"], "classes": ["FooTests", "SearchUITests", "ReaderUITests"]})
        request = runner.read_request(self.request)
        self.assertEqual(request["classes"], ["FooTests"])
        self.assertEqual(request["ios_ui_classes"], ["SearchUITests", "ReaderUITests"])

    def test_a_request_naming_only_interface_test_classes_runs_no_mac_test_and_passes(self):
        self.write_request({"areas": [], "classes": ["SearchUITests"], "full": False})
        started = []
        with mock.patch.object(test_command, "area_command", lambda *a, **k: started.append(a) or ["false"]):
            status, _ = self.run_main()
        self.assertEqual((status, started), (0, []), "no Mac test command may start for the iPhone's classes")
        self.assertIn("Executed 0 tests", (self.out / "run-summary.txt").read_text())
        self.assertIn("PASSED", (self.out / "run-summary.txt").read_text())

    def test_a_request_that_asks_for_a_mac_area_still_runs_it_beside_interface_classes(self):
        self.write_request({"areas": ["stats"], "classes": ["SearchUITests"], "full": False})
        with mock.patch.object(test_command, "area_command", self.child(SUMMARY_PASSED, LOG_PASSED)):
            status, _ = self.run_main()
        self.assertEqual(status, 0)
        self.assertIn("Executed 3 tests", (self.out / "run-summary.txt").read_text())

    def test_a_request_that_cannot_be_read_exits_two_and_says_so(self):
        self.request.write_text("{not json")
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            status, _ = self.run_main()
        self.assertEqual(status, 2)
        self.assertIn("cannot read the request", err.getvalue())

    def test_a_missing_request_exits_two(self):
        self.request = self.folder / "nothing.json"
        with contextlib.redirect_stderr(io.StringIO()):
            status, _ = self.run_main()
        self.assertEqual(status, 2)


if __name__ == "__main__":
    unittest.main()
