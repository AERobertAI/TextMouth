"""Tests of run-ios-ui-tests.py: the iPhone interface tests the GitHub workflow runs in the iOS Simulator.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

No test boots a simulator or runs xcodebuild. The parts that read `simctl`'s answers and xcodebuild's log are pure
functions, tested with the text those tools print; the whole script is run with a stand-in for each tool.
"""
import contextlib
import importlib.util
import io
import json
import os
import re
import sys
import tempfile
import time
import types
import unittest
from pathlib import Path
from unittest import mock

from heavy_lock_case import HeavyLockTestCase  # noqa: F401  (puts the scripts' folder on the path)
from iphone_sources import read_checkout_once
import split_logs  # noqa: E402
import test_command  # noqa: E402

AGENTS = Path(test_command.AGENTS)
ROOT = AGENTS.parents[1]
# The script's name has hyphens, so it is loaded by path.
_spec = importlib.util.spec_from_file_location("run_ios_ui_tests", AGENTS / "run-ios-ui-tests.py")
uitests = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(uitests)
# The real handoff, which setUpModule replaces for every test but the ones that test it.
REAL_HAND_OFF = uitests.hand_off
# The real wait for a calm simulator, which setUpModule replaces for the same reason.
REAL_WAIT = uitests.wait_until_calm
# The real simulator-service restart and boot diagnostics, replaced in setUpModule so no test touches this Mac (TL103).
REAL_END_SIMULATOR_SERVICE = uitests.end_simulator_service
REAL_LOG_BOOT_DIAGNOSTICS = uitests.log_boot_diagnostics


def wait_to_the_limit(note=lambda seconds: None):
    """A stand-in for wait_until_calm that waits for nothing, says it went on to its limit with a busy simulator, and hands
    that limit, in seconds, to `note`, so that a test can record it or move its own clock by it."""
    def wait(limit_seconds, floor_seconds=0.0):
        note(limit_seconds)
        return uitests.Settled(limit_seconds, False, 80.0)
    return wait


def setUpModule():
    """No test waits for the simulator to be calm: main() would sleep up to SETTLE_MINUTES before an interface run, so every
    test runs with a wait that returns at once, unless it puts a recording one in its place (wait_to_the_limit). Nor does any test
    wait for a crash report, or read this Mac's own: the runner's crash folder is an empty throwaway one, unless a test
    puts its own in its place (TheSecondTryTests)."""
    read_checkout_once(uitests.ios_ui_tests)
    patcher = mock.patch.object(uitests, "wait_until_calm", lambda limit, floor=0.0: uitests.Settled(0.0, True, 5.0))
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)
    patcher = mock.patch.object(uitests, "wait_for_report", lambda seconds: None)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)
    patcher = mock.patch.object(uitests, "wait_for_boot_retry", lambda seconds: None)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)
    patcher = mock.patch.object(uitests, "end_simulator_service", lambda log: None)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)
    patcher = mock.patch.object(uitests, "log_boot_diagnostics", lambda log: None)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)
    # Nor does any test ask a simulator, which this Mac has none of, to end the voice tests' host app (TL51).
    patcher = mock.patch.object(uitests, "hand_off", lambda udid, log: True)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)
    # Nor does any test ask that simulator which services run, read this Mac's own programs, or write into the folder where the
    # Mac keeps its simulators' switched-off services (test_quiet_simulator.py tests all three).
    overrides = tempfile.TemporaryDirectory()
    unittest.addModuleCleanup(overrides.cleanup)
    for name, stand_in in (("check", lambda udid, simctl, quiet: f"asked, quiet {quiet}"), ("busiest", lambda: "nothing 0 %"),
                           ("OVERRIDES_ROOT", Path(overrides.name))):
        patcher = mock.patch.object(uitests.quiet_simulator, name, stand_in)
        patcher.start()
        unittest.addModuleCleanup(patcher.stop)
    crashes = tempfile.TemporaryDirectory()
    unittest.addModuleCleanup(crashes.cleanup)
    patcher = mock.patch.object(uitests, "CRASH_REPORTS", Path(crashes.name))
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)

RUNNER_ROOT = Path("/Users/runner/work/TextMouth/TextMouth")
# A log as xcodebuild prints it for two classes: one pass, one failure with its message, one skip with its reason.
LOG = f"""\
Test Suite 'Selected tests' started at 2026-11-10 10:00:00.000.
Test Case '-[TextMouthiOSUITests.ReaderUITests testTheReaderHasTheSpecsOrder]' started.
Test Case '-[TextMouthiOSUITests.ReaderUITests testTheReaderHasTheSpecsOrder]' passed (3.2 seconds).
Test Case '-[TextMouthiOSUITests.PlaybackUITests testPlayBecomesPauseAndPauseBecomesPlay]' started.
{RUNNER_ROOT}/TextMouthiOSUITests/PlaybackUITests.swift:60: error: -[TextMouthiOSUITests.PlaybackUITests testPlayBecomesPauseAndPauseBecomesPlay] : XCTAssertTrue failed - Play was pressed and the control never read Pause
{RUNNER_ROOT}/TextMouthiOSUITests/PlaybackUITests.swift:61: error: -[TextMouthiOSUITests.PlaybackUITests testPlayBecomesPauseAndPauseBecomesPlay] : a second message
Test Case '-[TextMouthiOSUITests.PlaybackUITests testPlayBecomesPauseAndPauseBecomesPlay]' failed (61.0 seconds).
Test Case '-[TextMouthiOSUITests.SearchUITests testWithNothingSearchedTheSheetSaysSo]' started.
{RUNNER_ROOT}/TextMouthiOSUITests/TextMouthUITestCase.swift:40: -[TextMouthiOSUITests.SearchUITests testATermTypedWhole] : Test skipped - Typing makes sound
Test Case '-[TextMouthiOSUITests.SearchUITests testATermTypedWhole]' skipped (0.0 seconds).
Test Case '-[TextMouthiOSUITests.SearchUITests testWithNothingSearchedTheSheetSaysSo]' passed (4.1 seconds).
Test case 'ReaderUITests.testTheReaderHasTheSpecsOrder()' passed on 'iPhone 17 - TextMouthiOS (4242)' (3.3 seconds)
** TEST FAILED **
"""
PASSED_LOG = ("Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' passed (1.0 seconds).\n"
              "Test case 'ReaderUITests.testB()' passed on 'iPhone 17 - TextMouthiOS (1)' (1.0 seconds)\n"
              "** TEST SUCCEEDED **\n")

RUNTIMES = [
    {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-2", "version": "27.2.1", "isAvailable": True},
    {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-4", "version": "27.4", "isAvailable": True},
    {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-18-6", "version": "18.6", "isAvailable": True},
    {"identifier": "com.apple.CoreSimulator.SimRuntime.tvOS-27-2", "version": "27.2", "isAvailable": True},
]


class ChoosingTheSimulatorTests(unittest.TestCase):
    """The runtime is the iOS 27.2 the image has; the device an iPhone 17 on it."""

    def test_the_wanted_runtime_is_chosen_over_a_newer_one(self):
        self.assertEqual(uitests.choose_runtime(RUNTIMES)["identifier"], "com.apple.CoreSimulator.SimRuntime.iOS-27-2")

    def test_without_it_the_newest_ios_runtime_is_used_and_never_another_platforms(self):
        newer = [RUNTIMES[1], RUNTIMES[2], RUNTIMES[3]]
        self.assertEqual(uitests.choose_runtime(newer)["version"], "27.4")

    def test_an_unavailable_runtime_is_not_chosen(self):
        broken = [{**RUNTIMES[0], "isAvailable": False}, RUNTIMES[2]]
        self.assertEqual(uitests.choose_runtime(broken)["version"], "18.6")

    def test_no_ios_runtime_is_none(self):
        self.assertIsNone(uitests.choose_runtime([RUNTIMES[3]]))
        self.assertIsNone(uitests.choose_runtime([]))

    def test_versions_order_by_number_and_not_by_text(self):
        self.assertGreater(uitests.version_key("27.10"), uitests.version_key("27.9"))
        self.assertEqual(uitests.version_key("27.x"), (27, 0))

    def test_an_existing_iphone_17_on_the_runtime_is_used(self):
        devices = {"com.apple.CoreSimulator.SimRuntime.iOS-27-2": [
            {"name": "iPhone 16", "udid": "A", "isAvailable": True}, {"name": "iPhone 17", "udid": "B", "isAvailable": True}]}
        self.assertEqual(uitests.choose_device(devices, "com.apple.CoreSimulator.SimRuntime.iOS-27-2"), "B")

    def test_no_device_on_the_runtime_is_none_and_so_is_an_unavailable_one(self):
        runtime = "com.apple.CoreSimulator.SimRuntime.iOS-27-2"
        self.assertIsNone(uitests.choose_device({}, runtime))
        self.assertIsNone(uitests.choose_device({runtime: [{"name": "iPhone 17", "udid": "B", "isAvailable": False}]}, runtime))
        self.assertIsNone(uitests.choose_device({"other": [{"name": "iPhone 17", "udid": "B"}]}, runtime))

    # The xcode-27 image's two iOS 27.2 runtimes, of one version (its README lists both): the one with the iPhone 17, and
    # one that holds only an iPhone Duo. The Duo's identifier is made up here, since the README does not print identifiers.
    MAIN_27_2 = {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-2", "version": "27.2", "isAvailable": True,
                 "supportedDeviceTypes": [{"identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-17e"},
                                          {"identifier": uitests.DEVICE_TYPE}]}
    DUO_27_2 = {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-2-Duo", "version": "27.2", "isAvailable": True,
                "supportedDeviceTypes": [{"identifier": "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo"}]}

    def test_of_two_runtimes_of_the_wanted_version_the_one_that_runs_an_iphone_17_is_chosen_in_either_order(self):
        # Equal versions used to be decided by simctl's order, so the Duo's runtime listed first won.
        for runtimes in ([self.DUO_27_2, self.MAIN_27_2], [self.MAIN_27_2, self.DUO_27_2]):
            with self.subTest(first=runtimes[0]["identifier"]):
                self.assertEqual(uitests.choose_runtime(runtimes)["identifier"], self.MAIN_27_2["identifier"])

    def test_when_only_a_runtime_that_cannot_run_an_iphone_17_has_the_wanted_version_the_newest_that_can_is_used(self):
        older = {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-0", "version": "27.0", "isAvailable": True,
                 "supportedDeviceTypes": [{"identifier": uitests.DEVICE_TYPE}]}
        self.assertEqual(uitests.choose_runtime([self.DUO_27_2, older])["identifier"], older["identifier"])

    def test_a_runtime_that_lists_no_device_types_counts_as_able_and_with_none_able_the_choice_is_as_before(self):
        # A listing without "supportedDeviceTypes" is read as it was; with no runtime able, simctl's create says why.
        self.assertTrue(uitests.runs_device(RUNTIMES[0]))
        self.assertTrue(uitests.runs_device({**RUNTIMES[0], "supportedDeviceTypes": []}))
        self.assertTrue(uitests.runs_device(self.MAIN_27_2))
        self.assertFalse(uitests.runs_device(self.DUO_27_2))
        self.assertEqual(uitests.choose_runtime([self.DUO_27_2])["identifier"], self.DUO_27_2["identifier"])


# A log of one run of both bundles (its paths under this checkout, whose sources say which bundle a class is in): three unit tests (one failed), two interface tests (one passed in xcodebuild's form).
UNIT_LOG = f"""\
Test Case '-[TextMouthiOSTests.IOSRuntimeTests testThisHostingProcessRunsInASandbox]' passed (0.1 seconds).
Test Case '-[TextMouthiOSTests.PhoneValueRowTests testAtEveryOrdinarySizeTheValueStaysBesideTheName]' started.
{ROOT}/TextMouthiOSTests/PhoneValueRowTests.swift:90: error: -[TextMouthiOSTests.PhoneValueRowTests testAtEveryOrdinarySizeTheValueStaysBesideTheName] : XCTAssertTrue failed - beside
Test Case '-[TextMouthiOSTests.PhoneValueRowTests testAtEveryOrdinarySizeTheValueStaysBesideTheName]' failed (0.2 seconds).
Test Case '-[TextMouthiOSTests.PhoneControlButtonTests testTheButtonIsOneElement]' passed (0.1 seconds).
Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' passed (3.0 seconds).
Test case 'SearchUITests.testB()' passed on 'iPhone 17 - TextMouthiOS (1)' (1.0 seconds)
** TEST FAILED **
"""


class ReadingTheLogTests(unittest.TestCase):
    """Each test's outcome, its first failure message with where it was, and a skip's reason, come from the log."""

    def parsed(self, text=LOG):
        """The log read as the script reads it."""
        return uitests.parse_results(text, RUNNER_ROOT)

    def test_each_test_has_the_outcome_the_log_gives_it_in_either_form(self):
        self.assertEqual(self.parsed()["cases"], {
            "ReaderUITests.testTheReaderHasTheSpecsOrder": "passed",
            "PlaybackUITests.testPlayBecomesPauseAndPauseBecomesPlay": "failed",
            "SearchUITests.testATermTypedWhole": "skipped",
            "SearchUITests.testWithNothingSearchedTheSheetSaysSo": "passed"})

    def test_a_failed_test_is_named_with_its_file_line_and_first_message_as_the_macs_are(self):
        self.assertEqual(self.parsed()["failures"], [
            "FAILED PlaybackUITests.testPlayBecomesPauseAndPauseBecomesPlay (TextMouthiOSUITests) at "
            "TextMouthiOSUITests/PlaybackUITests.swift:60: XCTAssertTrue failed - Play was pressed and the control never read Pause"])

    def test_a_skipped_test_says_why(self):
        self.assertEqual(self.parsed()["skips"], ["SearchUITests.testATermTypedWhole: Typing makes sound"])

    def test_a_failure_with_no_message_line_still_names_the_test(self):
        parsed = self.parsed("Test Case '-[TextMouthiOSUITests.AUITests testX]' failed (1.0 seconds).\n")
        self.assertEqual(parsed["failures"], ["FAILED AUITests.testX (TextMouthiOSUITests) at (no location): failed"])

    def test_a_long_message_is_cut(self):
        long = "x" * 1000
        parsed = self.parsed(
            f"{RUNNER_ROOT}/A.swift:1: error: -[M.AUITests testX] : {long}\n"
            "Test Case '-[M.AUITests testX]' failed (1.0 seconds).\n")
        self.assertLessEqual(len(parsed["failures"][0]), len("FAILED AUITests.testX at A.swift:1: ") + uitests.MESSAGE_LIMIT)

    def test_a_test_that_started_and_never_finished_is_named_as_failed(self):
        """The host app crashed in the middle of a test, or the time limit stopped the run there: no outcome line follows its
        start, and the summary must still name it (with the bundle) and count it."""
        parsed = self.parsed("Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' started.\n"
                             "Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' passed (1.0 seconds).\n"
                             "Test Case '-[TextMouthiOSTests.IOSRuntimeTests testB]' started.\n")
        self.assertEqual(parsed["cases"], {"ReaderUITests.testA": "passed", "IOSRuntimeTests.testB": "failed"})
        self.assertEqual(parsed["failures"], [
            f"FAILED IOSRuntimeTests.testB (TextMouthiOSTests) at (no location): {uitests.UNFINISHED}"])

    def test_a_started_test_that_printed_an_error_keeps_the_errors_message(self):
        parsed = self.parsed(f"Test Case '-[TextMouthiOSUITests.AUITests testX]' started.\n"
                             f"{RUNNER_ROOT}/A.swift:7: error: -[TextMouthiOSUITests.AUITests testX] : it broke\n")
        self.assertEqual(parsed["failures"], ["FAILED AUITests.testX (TextMouthiOSUITests) at A.swift:7: it broke"])

    def test_a_test_that_started_twice_and_finished_once_is_not_unfinished(self):
        parsed = self.parsed("Test Case '-[M.AUITests testX]' started.\nTest Case '-[M.AUITests testX]' started.\n"
                             "Test Case '-[M.AUITests testX]' passed (1.0 seconds).\n")
        self.assertEqual(parsed["cases"], {"AUITests.testX": "passed"})
        self.assertEqual(parsed["failures"], [])

    def test_a_result_with_another_process_text_in_front_of_it_is_found(self):
        """Train 1122-0353: CoreAudio's log line was cut in two by the test's result line, which printed after its text on the
        same line. The test passed; it must not be called unfinished."""
        parsed = self.parsed(
            "Test Case '-[TextMouthiOSTests.KF8ReviewFixTests testABookOfOneDocumentWhoseGuideNamesItIsNotRefused]' started.\n"
            "2026-11-22 09:10:26.302366+0000 TextMouth[43561:114022] [AMCP]          HALC_ProxyIOContext.cpp:1623  "
            "HALC_ProxyIOContext::IOWorkLoop: skippingTest Case '-[TextMouthiOSTests.KF8ReviewFixTests "
            "testABookOfOneDocumentWhoseGuideNamesItIsNotRefused]' passed (0.161 seconds).\n"
            " cycle due to overload\n")
        self.assertEqual(parsed["cases"], {"KF8ReviewFixTests.testABookOfOneDocumentWhoseGuideNamesItIsNotRefused": "passed"})
        self.assertEqual(parsed["failures"], [])

    def test_a_start_with_log_text_in_front_of_it_still_counts_as_started(self):
        parsed = self.parsed("2026-11-22 09:10:26.1+0000 TextMouth[1:2] [AMCP] noiseTest Case "
                             "'-[TextMouthiOSTests.IOSRuntimeTests testB]' started.\n")
        self.assertEqual(parsed["failures"], [
            f"FAILED IOSRuntimeTests.testB (TextMouthiOSTests) at (no location): {uitests.UNFINISHED}"])

    def test_a_started_test_with_no_result_anywhere_is_still_unfinished(self):
        parsed = self.parsed("Test Case '-[TextMouthiOSTests.IOSRuntimeTests testB]' started.\n"
                             "some noise from another process\nTest Case '-[TextMouthiOSTests.IOSRuntimeTests testC]' started.\n"
                             "noiseTest Case '-[TextMouthiOSTests.IOSRuntimeTests testC]' passed (0.1 seconds).\n")
        self.assertEqual(parsed["cases"], {"IOSRuntimeTests.testB": "failed", "IOSRuntimeTests.testC": "passed"})
        self.assertEqual(len(parsed["failures"]), 1)

    def test_an_xcodebuild_result_with_text_in_front_of_it_is_found(self):
        parsed = self.parsed("noiseTest case 'AUITests.testX()' failed on 'iPhone 17 - X (1)' (1.0 seconds)\n")
        self.assertEqual(parsed["cases"], {"AUITests.testX": "failed"})

    def test_a_test_printed_twice_counts_once(self):
        parsed = self.parsed("Test Case '-[M.AUITests testX]' passed (1.0 seconds).\n"
                             "Test case 'AUITests.testX()' passed on 'iPhone 17 - X (1)' (1.0 seconds)\n")
        self.assertEqual(parsed["cases"], {"AUITests.testX": "passed"})

    # The first attempt of job 2 of 4 of the merge suite of December 1, 2026 (run 46696909334), as xcodebuild printed it: the
    # voice lookup answered after 6.6 minutes, so the test went on to print "passed" after XCTest had found it past its
    # allowance, and xcodebuild listed it among the failing tests (TL38).
    TIMED_OUT_THEN_PASSED = (
        "Test Case '-[TextMouthiOSTests.SpeechRenderCompletenessTests testTheEnginesRenderKeepsEverySegmentAndEndsAtTheFinish]' "
        "started.\n"
        "Test Case '-[TextMouthiOSTests.SpeechRenderCompletenessTests testTheEnginesRenderKeepsEverySegmentAndEndsAtTheFinish]' "
        "exceeded execution time allowance of 5 minutes. The test may have hung; check Xcode's test report for additional "
        "diagnostics. If the test requires additional time, use -[XCTestCase executionTimeAllowance] or one of xcodebuild's "
        "command-line overrides.\n"
        "Test Case '-[TextMouthiOSTests.SpeechRenderCompletenessTests testTheEnginesRenderKeepsEverySegmentAndEndsAtTheFinish]' "
        "passed (397.988 seconds).\n"
        "Test Case '-[TextMouthiOSTests.SpeechRenderCompletenessTests testTheTextSpansSeveralSegments]' passed (0.006 seconds).\n"
        "Restarting after unexpected exit, crash, or test timeout; summary will include totals from previous launches.\n"
        "\nFailing tests:\n"
        "\tSpeechRenderCompletenessTests.testTheEnginesRenderKeepsEverySegmentAndEndsAtTheFinish()\n"
        "\n** TEST EXECUTE FAILED **\n")

    def test_a_test_past_its_time_allowance_failed_though_it_printed_passed_after(self):
        parsed = self.parsed(self.TIMED_OUT_THEN_PASSED)
        self.assertEqual(parsed["cases"], {
            "SpeechRenderCompletenessTests.testTheEnginesRenderKeepsEverySegmentAndEndsAtTheFinish": "failed",
            "SpeechRenderCompletenessTests.testTheTextSpansSeveralSegments": "passed"})
        self.assertEqual(parsed["failures"], [
            "FAILED SpeechRenderCompletenessTests.testTheEnginesRenderKeepsEverySegmentAndEndsAtTheFinish (TextMouthiOSTests) "
            "at (no location): exceeded execution time allowance of 5 minutes"])

    def test_a_test_past_its_time_allowance_keeps_that_message_over_an_error_its_end_caused(self):
        """Train 1201-0330: the allowance's end of the test cut short an accessibility query, which then printed an error. The
        allowance is the cause, and is the message."""
        parsed = self.parsed(
            "Test Case '-[TextMouthiOSUITests.ExportUITests testX]' started.\n"
            "Test Case '-[TextMouthiOSUITests.ExportUITests testX]' exceeded execution time allowance of 5 minutes. The test "
            "may have hung.\n"
            f"{RUNNER_ROOT}/TextMouthiOSUITests/TextMouthUITestCase.swift:1009: error: -[TextMouthiOSUITests.ExportUITests "
            "testX] : Failed to get matching snapshots: Timed out\n")
        self.assertEqual(parsed["failures"], [
            "FAILED ExportUITests.testX (TextMouthiOSUITests) at (no location): exceeded execution time allowance of 5 minutes"])

    def test_a_failure_the_test_printed_before_its_allowance_ran_out_stays_its_message(self):
        """Train 1130-2350: four tests failed their own checks, then hung in their teardowns past the allowance. Each
        failure came first and is the cause, so it stays the message, with where it was; the allowance came after it."""
        parsed = self.parsed(
            "Test Case '-[TextMouthiOSUITests.BrailleUITests testX]' started.\n"
            f"{RUNNER_ROOT}/TextMouthiOSUITests/TextMouthUITestCase.swift:158: error: -[TextMouthiOSUITests.BrailleUITests "
            "testX] : XCTAssertTrue failed - The reader never opened:\n"
            "    t =   135.92s Checking for reports corresponding to termination of 1 app(s).\n"
            "Test Case '-[TextMouthiOSUITests.BrailleUITests testX]' exceeded execution time allowance of 5 minutes. The test "
            "may have hung.\n"
            f"{RUNNER_ROOT}/TextMouthiOSUITests/TextMouthUITestCase.swift:1009: error: -[TextMouthiOSUITests.BrailleUITests "
            "testX] : Failed to get matching snapshots: Timed out while evaluating UI query.\n")
        self.assertEqual(parsed["cases"], {"BrailleUITests.testX": "failed"})
        self.assertEqual(parsed["failures"], [
            "FAILED BrailleUITests.testX (TextMouthiOSUITests) at TextMouthiOSUITests/TextMouthUITestCase.swift:158: "
            "XCTAssertTrue failed - The reader never opened:"])

    def test_a_test_xcodebuild_lists_as_failing_failed_though_it_printed_passed(self):
        parsed = self.parsed("Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' passed (1.0 seconds).\n"
                             "Test Case '-[TextMouthiOSUITests.ReaderUITests testB]' passed (1.0 seconds).\n"
                             "\nFailing tests:\n\tReaderUITests.testA()\n\n** TEST EXECUTE FAILED **\n")
        self.assertEqual(parsed["cases"], {"ReaderUITests.testA": "failed", "ReaderUITests.testB": "passed"})
        self.assertEqual(parsed["failures"], [
            f"FAILED ReaderUITests.testA (TextMouthiOSUITests) at (no location): {uitests.LISTED_FAILING}"])

    def test_the_failing_list_passes_over_a_bundles_name_and_ends_at_the_first_line_not_indented(self):
        parsed = self.parsed("Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' passed (1.0 seconds).\n"
                             "Failing tests:\n\tTextMouthiOSUITests:\n\t\tReaderUITests.testA()\n"
                             "Unindented.testAfter()\n")
        self.assertEqual(parsed["cases"], {"ReaderUITests.testA": "failed"})

    def test_a_failed_test_in_the_failing_list_keeps_its_own_message(self):
        parsed = self.parsed(f"{RUNNER_ROOT}/A.swift:7: error: -[TextMouthiOSUITests.AUITests testX] : it broke\n"
                             "Test Case '-[TextMouthiOSUITests.AUITests testX]' failed (1.0 seconds).\n"
                             "Failing tests:\n\tAUITests.testX()\n")
        self.assertEqual(parsed["failures"], ["FAILED AUITests.testX (TextMouthiOSUITests) at A.swift:7: it broke"])


class SplitResultLineTests(unittest.TestCase):
    """TL17 and TL48: an app log line that lands in the middle of a start or result line must not make a passed test 'never
    finished'. The script puts such lines back together with app_log_lines.rejoin, which test_app_log_lines.py tests."""

    APP = "2026-11-25 17:06:45.859092+0000 TextMouth[65200:169312] [Client] XPC connection interrupted\n"
    START = "Test Case '-[TextMouthiOSTests.BrailleFileReaderTests testUnseenCharactersAreNamedByTheirCode]' started.\n"
    RESULT = "Test Case '-[TextMouthiOSTests.BrailleFileReaderTests testUnseenCharactersAreNamedByTheirCode]' passed (0.003 seconds).\n"
    NAME = "BrailleFileReaderTests.testUnseenCharactersAreNamedByTheirCode"

    def parsed(self, text):
        """The log read as the script reads it."""
        return uitests.parse_results(text, ROOT)

    def split_at(self, text, where, count=1):
        """`text` with the app's line put in the middle of its result line, just before the first `where` in it."""
        at = text.index(where)
        return text[:at] + self.APP * count + text[at:]

    def test_the_exact_fragment_of_train_1125_1123_reads_as_a_pass(self):
        log = (self.START + "Test Case '-[TextMouthiOSTests" + self.APP
               + ".BrailleFileReaderTests testUnseenCharactersAreNamedByTheirCode]' passed (0.003 seconds).\n")
        parsed = self.parsed(log)
        self.assertEqual(parsed["cases"], {self.NAME: "passed"})
        self.assertEqual(parsed["failures"], [])
        self.assertIn(self.APP, uitests.app_log_lines.rejoin(log), "the app's line is kept, not dropped")

    def test_tl48s_lines_read_as_a_pass(self):
        # Train 1205-1453: "Tes", the app's whole line, then "t Case ... passed"; the runner called the test unfinished.
        parsed = self.parsed(split_logs.TL48)
        self.assertEqual(parsed["cases"], {split_logs.TL48_NAME: "passed"})
        self.assertEqual(parsed["failures"], [], "not called unfinished")

    def test_a_cut_anywhere_in_the_words_test_case_is_read(self):
        for where in ("Test Case", "est Case", "st Case", "t Case", " Case", "Case", "ase '", " '-["):
            with self.subTest(split_before=where):
                parsed = self.parsed(self.START + self.split_at(self.RESULT, where))
                self.assertEqual(parsed["cases"], {self.NAME: "passed"})
                self.assertEqual(parsed["failures"], [])

    def test_a_split_in_the_class_the_method_or_the_status_is_read(self):
        for where in (".BrailleFileReaderTests", " testUnseen", "passed", "(0.003", "seconds)."):
            with self.subTest(split_before=where):
                parsed = self.parsed(self.START + self.split_at(self.RESULT, where))
                self.assertEqual(parsed["cases"], {self.NAME: "passed"})
                self.assertEqual(parsed["failures"], [])

    def test_a_split_in_the_middle_of_a_word_is_read(self):
        for where in ("sed (", "ssed (", "Reader"):
            with self.subTest(split_before=where):
                self.assertEqual(self.parsed(self.START + self.split_at(self.RESULT, where))["cases"], {self.NAME: "passed"})

    def test_a_failed_and_a_skipped_result_line_split_are_read_too(self):
        for outcome in ("failed", "skipped"):
            result = self.RESULT.replace("passed", outcome)
            self.assertEqual(self.parsed(self.START + self.split_at(result, "BrailleFileReaderTests"))["cases"], {self.NAME: outcome})

    def test_the_swift_form_split_is_read(self):
        result = "Test case 'ReaderUITests.testA()' passed on 'iPhone 17 - xctest (123)' (1.234 seconds)\n"
        self.assertEqual(self.parsed(self.split_at(result, "testA"))["cases"], {"ReaderUITests.testA": "passed"})

    def test_two_splits_in_one_line_are_both_rejoined(self):
        line = self.split_at(self.split_at(self.RESULT, "BrailleFileReaderTests"), "passed")
        self.assertEqual(line.count(self.APP), 2)
        parsed = self.parsed(self.START + line)
        self.assertEqual(parsed["cases"], {self.NAME: "passed"})
        self.assertEqual(parsed["failures"], [])
        self.assertEqual(self.parsed(self.START + self.split_at(self.RESULT, "BrailleFileReaderTests", count=3))["cases"],
                         {self.NAME: "passed"}, "three app lines in a row")

    def test_a_split_start_line_still_starts_the_test(self):
        # The start is cut and the result never comes: the test is named as unfinished, as a whole start line's is.
        parsed = self.parsed(self.split_at(self.START, "BrailleFileReaderTests"))
        self.assertEqual(parsed["cases"], {self.NAME: "failed"})
        self.assertEqual(parsed["failures"], [f"FAILED {self.NAME} (TextMouthiOSTests) at (no location): {uitests.UNFINISHED}"])

    def test_a_real_crash_a_started_test_with_no_result_line_is_still_reported(self):
        # The app's lines follow the start line (whole) and no result ever comes.
        parsed = self.parsed(self.START + self.APP + self.APP)
        self.assertEqual(parsed["failures"], [f"FAILED {self.NAME} (TextMouthiOSTests) at (no location): {uitests.UNFINISHED}"])
        # An app line after the start line on the same line, with nothing of the test's after it.
        parsed = self.parsed(self.START.rstrip("\n") + self.APP)
        self.assertEqual(parsed["cases"], {self.NAME: "failed"})
        # A crash in a test whose neighbour's result line was split: only the neighbour is rescued.
        other = self.START.replace("BrailleFileReaderTests", "OtherTests").replace("testUnseenCharactersAreNamedByTheirCode", "testB")
        parsed = self.parsed(self.START + self.split_at(self.RESULT, "BrailleFileReaderTests") + other + self.APP)
        self.assertEqual(parsed["cases"], {self.NAME: "passed", "OtherTests.testB": "failed"})

    def test_a_whole_line_and_text_that_only_looks_like_one_are_left_alone(self):
        whole = self.START + self.APP + self.RESULT + self.APP
        self.assertEqual(uitests.app_log_lines.rejoin(whole), whole)
        self.assertEqual(uitests.app_log_lines.rejoin("no tests here\n" + self.APP), "no tests here\n" + self.APP)
        self.assertEqual(uitests.app_log_lines.rejoin(""), "")


class IterationRunTests(unittest.TestCase):
    """TL71's fourth item: a run of iterations (a request's "test_iterations") is counted try by try, as the Mac's is: a
    test that failed any try is FAILED, the Executed and bundle lines count tries, and an ITERATIONS line says so."""

    UNIT = "Test Case '-[TextMouthiOSTests.BrailleCellsTests testDots]' "
    UI = "Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' "
    ERROR = (f"{RUNNER_ROOT}/TextMouthiOSTests/BrailleCellsTests.swift:21: error: -[TextMouthiOSTests.BrailleCellsTests "
             "testDots] : XCTAssertEqual failed: (\"3\") is not equal to (\"4\")\n")

    def tries(self, prefix, *words):
        """The lines of a test's tries of 3, try n ending with words[n - 1]; a failure has its assertion first."""
        return "".join(f"{prefix}started (Iteration {n} of 3).\n" + (self.ERROR if word == "failed" else "")
                       + f"{prefix}{word} (0.010 seconds).\n" for n, word in enumerate(words, 1))

    def parsed(self, iterations=3):
        """A run of 3 in which the unit test failed its second try and the interface test passed all three."""
        log = self.tries(self.UNIT, "passed", "failed", "passed") + self.tries(self.UI, "passed", "passed", "passed")
        return uitests.parse_results(log + "** TEST FAILED **\n", RUNNER_ROOT, iterations=iterations)

    def test_a_test_that_failed_any_try_fails_and_every_try_is_kept(self):
        parsed = self.parsed()
        self.assertEqual(parsed["cases"], {"BrailleCellsTests.testDots": "failed", "ReaderUITests.testA": "passed"})
        self.assertEqual(parsed["tries"]["BrailleCellsTests.testDots"], ("passed", "failed", "passed"))
        self.assertEqual(parsed["failures"], ["FAILED BrailleCellsTests.testDots (TextMouthiOSTests) at "
                                              "TextMouthiOSTests/BrailleCellsTests.swift:21: XCTAssertEqual failed: (\"3\") is "
                                              "not equal to (\"4\")"])
        self.assertEqual(parsed["iterations"], "ITERATIONS 2 tests ran up to 3 times each (6 tries, 1 failed); not retries")

    def test_the_summary_counts_tries_and_says_the_run_was_of_iterations(self):
        lines = uitests.summary_lines("FAILED", self.parsed(), 10.0, 60.0, "iPhone 17", ["BrailleCellsTests"], [])
        self.assertEqual(lines[1], "Executed 6 tests, with 0 tests skipped and 1 failures (0 unexpected) in 10.000 (10.000) seconds")
        self.assertIn("Unit tests (TextMouthiOSTests): 3 ran, 0 skipped, 1 failed", lines)
        self.assertIn("Interface tests (TextMouthiOSUITests): 3 ran, 0 skipped, 0 failed", lines)
        self.assertIn("ITERATIONS 2 tests ran up to 3 times each (6 tries, 1 failed); not retries", lines)

    def test_the_tests_asked_for_are_still_counted_once_each(self):
        passed, reasons = uitests.judge(65, False, "", self.parsed(), expected_by_bundle={"TextMouthiOSTests": 1,
                                                                                            "TextMouthiOSUITests": 1})
        self.assertFalse(passed)
        self.assertEqual(reasons, ["1 test(s) failed"])

    def test_a_run_that_is_not_of_iterations_reads_as_before(self):
        parsed = self.parsed(iterations=1)
        self.assertEqual(parsed["cases"]["BrailleCellsTests.testDots"], "passed", "a test printed twice keeps the last")
        self.assertEqual((parsed["tries"], parsed["iterations"]), ({}, None))

    def test_a_log_that_never_says_how_many_iterations_counts_the_tries_it_shows(self):
        # The iPhone's runner knows the run is of iterations from its request, whatever the log's start lines say.
        log = f"{self.UNIT}passed (0.010 seconds).\n{self.UNIT}passed (0.010 seconds).\n"
        self.assertEqual(uitests.parse_results(log, RUNNER_ROOT, iterations=2)["iterations"],
                         "ITERATIONS 1 tests ran up to 2 times each (2 tries, 0 failed); not retries")

    def test_a_try_that_started_and_never_ended_is_named(self):
        parsed = uitests.parse_results(f"{self.UNIT}started (Iteration 1 of 3).\n", RUNNER_ROOT, iterations=3)
        self.assertEqual(parsed["failures"], [f"FAILED BrailleCellsTests.testDots (TextMouthiOSTests) at (no location): "
                                              f"{uitests.UNFINISHED}"])

    def test_a_later_try_that_started_and_never_ended_fails_its_test_and_counts(self):
        # The host app crashed in the third try of a test whose first two passed, or the run was stopped there: the test
        # had a result, so only the try reader knows of the cut try. It is a failed try, counted and named, as a plain
        # run's test that never ended is; it was neither, and under a failed run the summary named no test and said
        # "2 tries, 0 failed" and "Executed 2 tests, with 0 tests skipped and 0 failures".
        log = self.tries(self.UNIT, "passed", "passed") + f"{self.UNIT}started (Iteration 3 of 3).\n** TEST FAILED **\n"
        parsed = uitests.parse_results(log, RUNNER_ROOT, iterations=3)
        self.assertEqual(parsed["cases"], {"BrailleCellsTests.testDots": "failed"})
        self.assertEqual(parsed["tries"]["BrailleCellsTests.testDots"], ("passed", "passed", "failed"))
        self.assertEqual(parsed["failures"], [f"FAILED BrailleCellsTests.testDots (TextMouthiOSTests) at (no location): "
                                              f"{uitests.UNFINISHED}"])
        self.assertEqual(parsed["iterations"], "ITERATIONS 1 tests ran up to 3 times each (3 tries, 1 failed); not retries")
        lines = uitests.summary_lines("FAILED", parsed, 10.0, 60.0, "iPhone 17", ["BrailleCellsTests"], [])
        self.assertEqual(lines[1], "Executed 3 tests, with 0 tests skipped and 1 failures (0 unexpected) in 10.000 (10.000) seconds")

    def test_a_test_listed_under_failing_tests_whose_tries_all_passed_counts_a_failure(self):
        # TL78: in an iteration run, a test failed only by xcodebuild's "Failing tests:" list whose every try printed
        # passed must not show 0 failures beside its FAILED line.
        log = (self.tries(self.UNIT, "passed", "passed", "passed")
               + "\nFailing tests:\n\tBrailleCellsTests.testDots()\n\n** TEST FAILED **\n")
        parsed = uitests.parse_results(log, RUNNER_ROOT, iterations=3)
        self.assertEqual(parsed["cases"], {"BrailleCellsTests.testDots": "failed"})
        self.assertEqual(parsed["failures"], [f"FAILED BrailleCellsTests.testDots (TextMouthiOSTests) at (no location): "
                                              f"{uitests.LISTED_FAILING}"])
        lines = uitests.summary_lines("FAILED", parsed, 10.0, 60.0, "iPhone 17", ["BrailleCellsTests"], [])
        self.assertEqual(lines[1], "Executed 3 tests, with 0 tests skipped and 1 failures (0 unexpected) in 10.000 (10.000) seconds")
        self.assertIn("Unit tests (TextMouthiOSTests): 3 ran, 0 skipped, 1 failed", lines)


class TheTwoBundlesTests(unittest.TestCase):
    """One run holds the unit tests and the interface tests; the results name each test's bundle and count each apart."""

    def parsed(self, text=UNIT_LOG):
        """The log read as the script reads it (the real sources tell xcodebuild's form which bundle a class is in)."""
        return uitests.parse_results(text, ROOT)

    def test_each_test_is_put_in_the_bundle_its_class_is_in_whichever_form_the_log_gives(self):
        bundles = self.parsed()["bundles"]
        self.assertEqual(bundles["IOSRuntimeTests.testThisHostingProcessRunsInASandbox"], "TextMouthiOSTests")
        self.assertEqual(bundles["ReaderUITests.testA"], "TextMouthiOSUITests")
        # xcodebuild's own form names no module: the sources of the class say which bundle it is in.
        self.assertEqual(bundles["SearchUITests.testB"], "TextMouthiOSUITests")
        self.assertEqual(self.parsed("Test case 'PhoneValueRowTests.testX()' passed on 'iPhone 17 - X (1)' (1.0 seconds)\n")
                         ["bundles"]["PhoneValueRowTests.testX"], "TextMouthiOSTests")

    def test_a_failed_unit_test_is_named_with_its_bundle_and_its_class_first(self):
        failures = self.parsed()["failures"]
        self.assertEqual(failures, [
            "FAILED PhoneValueRowTests.testAtEveryOrdinarySizeTheValueStaysBesideTheName (TextMouthiOSTests) at "
            "TextMouthiOSTests/PhoneValueRowTests.swift:90: XCTAssertTrue failed - beside"])
        self.assertRegex(failures[0], r"^FAILED\s+PhoneValueRowTests\.")

    def test_a_class_in_neither_bundle_has_no_bundle_in_its_failure(self):
        parsed = self.parsed("Test Case '-[M.NobodysTests testX]' failed (1.0 seconds).\n")
        self.assertEqual(parsed["bundles"], {"NobodysTests.testX": ""})
        self.assertEqual(parsed["failures"], ["FAILED NobodysTests.testX at (no location): failed"])

    def test_the_summary_counts_each_bundle_apart(self):
        lines = uitests.summary_lines("FAILED", self.parsed(), 120.0, 60.0, "iPhone 17", [], ["1 test(s) failed"])
        self.assertEqual(lines[1], "Executed 5 tests, with 0 tests skipped and 1 failures (0 unexpected) in 120.000 (120.000) seconds")
        self.assertIn("Unit tests (TextMouthiOSTests): 3 ran, 0 skipped, 1 failed", lines)
        self.assertIn("Interface tests (TextMouthiOSUITests): 2 ran, 0 skipped, 0 failed", lines)

    def test_a_bundle_no_asked_class_is_in_says_not_asked_and_not_zero(self):
        lines = uitests.summary_lines("PASSED", self.parsed(PASSED_LOG), 1.0, 1.0, "iPhone 17", ["ReaderUITests"], [],
                                      asked=("TextMouthiOSUITests",))
        self.assertIn("Unit tests (TextMouthiOSTests): not asked", lines)
        self.assertIn("Interface tests (TextMouthiOSUITests): 2 ran, 0 skipped, 0 failed", lines)

    def test_the_counts_reach_the_places_that_show_one_line(self):
        lines = uitests.summary_lines("PASSED", self.parsed(), 1.0, 1.0, "iPhone 17", [], [])
        shown = uitests.ios_ui_tests.executed_with_counts(lines)
        self.assertIn("unit tests (TextMouthiOSTests): 3 ran", shown)
        self.assertIn("interface tests (TextMouthiOSUITests): 2 ran", shown)


class TheVerdictTests(unittest.TestCase):
    """A run passes only when xcodebuild says so, nothing failed, and something ran."""

    def judge(self, log, status=0, timed_out=False, expected=0):
        """The verdict for a log."""
        return uitests.judge(status, timed_out, log, uitests.parse_results(log, RUNNER_ROOT), expected=expected)

    # What the review of 1f5f5f4a fed the old verdict: every sound test skipped (the variable never reached the runner),
    # and one passing test out of 34 asked. Both were judged passed.
    SKIPPED_FOR_SOUND = "".join(
        f"{RUNNER_ROOT}/TextMouthiOSUITests/TextMouthUITestCase.swift:44: -[TextMouthiOSUITests.PlaybackUITests testPlay{n}] : "
        f"Test skipped - Pressing Play makes sound, so it {uitests.SOUND_SKIP_MARKER}, where TEXTMOUTH_UI_SOUND is 1 "
        f"(Scripts/agents/run-ios-ui-tests.py sets it); on this Mac it is skipped.\n"
        f"Test Case '-[TextMouthiOSUITests.PlaybackUITests testPlay{n}]' skipped (0.0 seconds).\n" for n in range(12)
    ) + "Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' passed (1.0 seconds).\n** TEST EXECUTE SUCCEEDED **\n"

    def test_a_run_whose_sound_tests_all_skipped_for_sound_is_not_a_pass(self):
        passed, reasons = self.judge(self.SKIPPED_FOR_SOUND)
        self.assertFalse(passed)
        self.assertIn("12 test(s) skipped because they make sound", reasons[0])
        self.assertIn("TEXTMOUTH_UI_SOUND did not reach the test runner", reasons[0])

    def test_a_skip_for_another_reason_is_not_judged_as_a_sound_skip(self):
        log = ("/x/A.swift:3: -[M.AUITests testX] : Test skipped - not on this device\n"
               "Test Case '-[M.AUITests testX]' skipped (0.0 seconds).\n"
               "Test Case '-[M.AUITests testY]' passed (0.0 seconds).\n** TEST EXECUTE SUCCEEDED **\n")
        self.assertEqual(self.judge(log), (True, []))

    def test_fewer_results_than_the_asked_classes_hold_is_not_a_pass(self):
        log = "Test Case '-[M.ReaderUITests testA]' passed (1.0 seconds).\n** TEST EXECUTE SUCCEEDED **\n"
        passed, reasons = self.judge(log, expected=34)
        self.assertFalse(passed)
        self.assertEqual(reasons, ["1 test results came back, and the classes asked for hold 34"])
        self.assertEqual(self.judge(log, expected=1), (True, []), "as many results as tests is a pass")

    def test_the_skip_marker_is_the_text_the_swift_helper_writes(self):
        swift = (ROOT / "TextMouthiOSUITests" / "TextMouthUITestCase.swift").read_text()
        self.assertIn(f'static let soundSkipMarker = "{uitests.SOUND_SKIP_MARKER}"', swift)
        self.assertIn("so it \\(Self.soundSkipMarker)", swift, "requireSound writes the marker in its reason")

    def test_the_counts_of_tests_are_read_from_the_swift_files_of_each_class(self):
        # A tree whose answer is known, so the test does not break when a real class gains a test: two test methods in a
        # test class, a helper there that is not a test, and a class that is no test class (its "test" method counts nowhere).
        with tempfile.TemporaryDirectory() as folder:
            ui = Path(folder) / uitests.ios_ui_tests.UI_FOLDER
            ui.mkdir()
            (ui / "ReaderUITests.swift").write_text(
                "final class ReaderUITests: TextMouthUITestCase {\n"
                "    func testOne() throws {}\n"
                "    func testTwo() throws {}\n"
                "    func helper() {}\n"
                "}\n"
                "final class Helper: NSObject {\n"
                "    func testNotATest() {}\n"
                "}\n")
            self.assertEqual(uitests.ios_ui_tests.test_counts(folder), {"ReaderUITests": 2})
        # The real tree: every interface test class has a count, and together they hold the many interface tests.
        counts = uitests.ios_ui_tests.test_counts(ROOT)
        self.assertEqual(set(counts), set(uitests.ios_ui_tests.ui_classes(ROOT)))
        self.assertGreaterEqual(sum(counts.values()), 30)

    def test_a_log_of_passing_tests_with_the_success_line_passes(self):
        self.assertEqual(self.judge(PASSED_LOG), (True, []))

    def test_a_failed_test_fails_the_run_and_is_counted_in_the_reason(self):
        passed, reasons = self.judge(LOG, status=65)
        self.assertFalse(passed)
        self.assertEqual(reasons, ["1 test(s) failed"])

    def test_test_without_building_ends_with_execute_succeeded_and_that_is_a_pass(self):
        # Run 42957244945: 34 tests passed and the run was judged FAILED for want of "** TEST SUCCEEDED **".
        log = PASSED_LOG.replace("** TEST SUCCEEDED **", "** TEST EXECUTE SUCCEEDED **")
        self.assertEqual(self.judge(log), (True, []))

    def test_a_run_that_ran_nothing_is_not_a_pass(self):
        passed, reasons = self.judge("** TEST SUCCEEDED **\n")
        self.assertFalse(passed)
        self.assertIn("no test result was found in the log", reasons)

    def test_a_zero_exit_without_the_success_line_is_not_a_pass(self):
        passed, reasons = self.judge("Test Case '-[M.AUITests testX]' passed (1.0 seconds).\n")
        self.assertFalse(passed)
        self.assertTrue(reasons[0].startswith("xcodebuild ended with status 0 and did not print TEST SUCCEEDED"))

    def test_a_run_stopped_at_its_limit_fails(self):
        passed, reasons = self.judge(PASSED_LOG, status=-15, timed_out=True)
        self.assertFalse(passed)
        self.assertEqual(reasons, ["the run was cut off at its time limit"])


class TheVerdictOfTwoBundlesTests(unittest.TestCase):
    """A unit test that failed or is missing turns the iPhone job red; each bundle must give back what its classes hold."""

    BOTH = {"TextMouthiOSTests": 3, "TextMouthiOSUITests": 2}
    # Three unit tests and two interface tests, all passing.
    PASSING = ("".join(f"Test Case '-[TextMouthiOSTests.IOSRuntimeTests testU{n}]' passed (0.1 seconds).\n" for n in range(3))
               + "".join(f"Test Case '-[TextMouthiOSUITests.ReaderUITests testI{n}]' passed (0.1 seconds).\n" for n in range(2))
               + "** TEST EXECUTE SUCCEEDED **\n")

    def judge(self, log, expected_by_bundle=None, status=0):
        """The verdict for a log, with the per-bundle counts asked for."""
        return uitests.judge(status, False, log, uitests.parse_results(log, ROOT),
                             expected_by_bundle=self.BOTH if expected_by_bundle is None else expected_by_bundle)

    def test_all_of_both_bundles_passes(self):
        self.assertEqual(self.judge(self.PASSING), (True, []))

    def test_a_failed_unit_test_fails_the_run_though_every_interface_test_passed(self):
        log = self.PASSING.replace("testU1]' passed", "testU1]' failed").replace("SUCCEEDED", "FAILED")
        passed, reasons = self.judge(log, status=65)
        self.assertFalse(passed)
        self.assertEqual(reasons, ["1 test(s) failed"])

    def test_a_missing_unit_test_fails_the_run_and_the_reason_names_the_bundle(self):
        # The interface tests are all there and xcodebuild says it succeeded: only the count of the unit bundle is short.
        log = self.PASSING.replace("Test Case '-[TextMouthiOSTests.IOSRuntimeTests testU2]' passed (0.1 seconds).\n", "")
        passed, reasons = self.judge(log)
        self.assertFalse(passed)
        self.assertEqual(reasons, ["2 unit tests (TextMouthiOSTests) results came back, and the classes asked for hold 3"])

    def test_a_missing_interface_test_fails_the_run_and_the_reason_names_the_bundle(self):
        log = self.PASSING.replace("Test Case '-[TextMouthiOSUITests.ReaderUITests testI1]' passed (0.1 seconds).\n", "")
        passed, reasons = self.judge(log)
        self.assertFalse(passed)
        self.assertEqual(reasons, ["1 interface tests (TextMouthiOSUITests) results came back, and the classes asked for hold 2"])

    def test_the_unit_bundle_that_never_ran_is_a_failure_though_the_others_are_all_there(self):
        log = "".join(line for line in self.PASSING.splitlines(True) if "TextMouthiOSTests" not in line)
        passed, reasons = self.judge(log)
        self.assertFalse(passed)
        self.assertIn("0 unit tests (TextMouthiOSTests) results came back, and the classes asked for hold 3", reasons)
        self.assertIn("runner failure: all 3 unit tests (TextMouthiOSTests) went unrun", reasons)

    def test_unrun_unit_tests_with_coresimulator_exception_report_runner_failure_and_exception_line(self):
        # TL68 (run 49049002238): xcodebuild died in CoreSimulator before any unit test ran, while interface tests passed.
        exc_line = "Uncaught Exception: Invalid parameter not satisfying: devicePair"
        log = exc_line + "\n" + "".join(line for line in self.PASSING.splitlines(True) if "TextMouthiOSTests" not in line)
        passed, reasons = self.judge(log, status=-6)
        self.assertFalse(passed)
        self.assertIn(f"runner failure: all 3 unit tests (TextMouthiOSTests) went unrun: {exc_line}", reasons)

    def test_a_bundle_that_was_not_asked_for_is_not_missed(self):
        only_ui = "".join(line for line in self.PASSING.splitlines(True) if "TextMouthiOSTests" not in line)
        self.assertEqual(self.judge(only_ui, {"TextMouthiOSUITests": 2}), (True, []))


class TheSummaryTests(unittest.TestCase):
    """The summary has the verdict, the Executed line the Mac's tools read, and every failure."""

    def lines(self, verdict="FAILED", reasons=("1 test(s) failed",), classes=()):
        """The summary lines for the sample log."""
        return uitests.summary_lines(verdict, uitests.parse_results(LOG, RUNNER_ROOT), 120.0, 60.0,
                                     "iPhone 17, iOS 27.2.1 (ABC)", list(classes), list(reasons))

    def test_the_first_line_is_the_verdict_and_the_second_the_executed_line_with_the_counts(self):
        lines = self.lines()
        self.assertEqual(lines[0], "iOS UI tests: FAILED")
        self.assertEqual(lines[1], "Executed 4 tests, with 1 tests skipped and 1 failures (0 unexpected) in 120.000 (120.000) seconds")

    def test_failures_skips_and_reasons_each_have_a_line_of_their_own(self):
        lines = self.lines()
        self.assertEqual(sum(line.startswith("FAILED ") for line in lines), 1)
        self.assertIn("Skipped SearchUITests.testATermTypedWhole: Typing makes sound", lines)
        self.assertIn("Reason: 1 test(s) failed", lines)

    def test_the_minutes_include_the_simulators_set_up_and_say_how_long_that_took(self):
        self.assertIn("Minutes: 3.0 (the simulator's set-up took 1.0)", self.lines())

    def test_the_classes_are_named_or_every_class_is_said(self):
        self.assertIn("Classes: every class", self.lines())
        self.assertIn("Classes: ReaderUITests, SearchUITests", self.lines(classes=("ReaderUITests", "SearchUITests")))

    def test_it_says_the_sound_was_allowed_and_by_whom(self):
        self.assertTrue(any(line.startswith("Sound: allowed (TEXTMOUTH_UI_SOUND=1, set by this script alone") for line in self.lines()))


class TheCommandTests(unittest.TestCase):
    """The run is the committed scheme's test bundle, in the simulator by its id, with a limit on any one test."""

    def command(self, classes=()):
        """The command for a simulator and the given classes."""
        return uitests.test_command("UDID-1", "build/dd", "build/out/result.xcresult", list(classes))

    def test_a_request_repeats_each_test_only_with_a_sensible_number(self):
        self.assertNotIn("-test-iterations", self.command())
        for odd in (None, True, 1, 0, 101, "50", 50.0):
            with self.subTest(odd=odd):
                self.assertEqual(uitests.ios_ui_tests.iterations_of({"test_iterations": odd}), 1)
        self.assertEqual(uitests.ios_ui_tests.iterations_of({}), 1)
        self.assertEqual(uitests.ios_ui_tests.iterations_of({"test_iterations": 50}), 50)
        command = uitests.test_command("UDID-1", "build/dd", "build/out/result.xcresult", ["A"], iterations=50)
        self.assertEqual(command[command.index("-test-iterations") + 1], "50")
        self.assertNotIn("-retry-tests-on-failure", command)

    def test_the_run_names_the_builds_signing_which_only_a_runner_has(self):
        arguments = ("UDID-1", "build/dd", "build/out/result.xcresult", ["A"])
        here = uitests.test_command(*arguments, environment={})
        there = uitests.test_command(*arguments, environment={"GITHUB_ACTIONS": "true"})
        self.assertIn("CODE_SIGNING_ALLOWED=NO", here)
        self.assertNotIn("CODE_SIGNING_ALLOWED=NO", there)
        self.assertIn("CODE_SIGN_IDENTITY=-", there)
        self.assertEqual([word for word in there if word not in here],
                         ["CODE_SIGN_STYLE=Manual", "CODE_SIGN_IDENTITY=-", "CODE_SIGNING_REQUIRED=NO"])

    def test_it_tests_without_building_in_the_simulator_by_id(self):
        command = self.command()
        self.assertEqual(command[:2], ["xcodebuild", "test-without-building"])
        self.assertEqual(command[command.index("-destination") + 1], "id=UDID-1")
        self.assertEqual(command[command.index("-scheme") + 1], "TextMouthiOS")
        self.assertEqual(command[command.index("-derivedDataPath") + 1], "build/dd")

    def test_it_runs_both_whole_bundles_or_only_the_classes_named_each_in_its_own_bundle(self):
        # One xcodebuild run takes the unit tests and the interface tests, so its start-up is paid once.
        self.assertEqual([a for a in self.command() if a.startswith("-only-testing")],
                         ["-only-testing:TextMouthiOSTests", "-only-testing:TextMouthiOSUITests"])
        self.assertEqual([a for a in self.command(["ReaderUITests", "SearchUITests"]) if a.startswith("-only-testing")],
                         ["-only-testing:TextMouthiOSUITests/ReaderUITests", "-only-testing:TextMouthiOSUITests/SearchUITests"])
        self.assertEqual([a for a in self.command(["IOSRuntimeTests", "ReaderUITests"]) if a.startswith("-only-testing")],
                         ["-only-testing:TextMouthiOSTests/IOSRuntimeTests", "-only-testing:TextMouthiOSUITests/ReaderUITests"])

    def test_a_method_is_named_under_its_class_in_its_bundle(self):
        self.assertEqual([a for a in self.command(["ReaderUITests/testPlay", "IOSRuntimeTests/testA"]) if a.startswith("-only-testing")],
                         ["-only-testing:TextMouthiOSUITests/ReaderUITests/testPlay",
                          "-only-testing:TextMouthiOSTests/IOSRuntimeTests/testA"])

    def test_one_test_has_a_time_limit(self):
        command = self.command()
        self.assertEqual(command[command.index("-test-timeouts-enabled") + 1], "YES")
        self.assertEqual(command[command.index("-maximum-test-execution-time-allowance") + 1], str(uitests.TEST_SECONDS))

    def test_the_tests_run_in_one_simulator_and_clones_only_when_more_workers_are_asked_for(self):
        single = self.command()
        self.assertEqual(single[single.index("-parallel-testing-enabled") + 1], "NO")
        self.assertNotIn("-parallel-testing-worker-count", single)
        with mock.patch.object(uitests, "PARALLEL_WORKERS", 2):
            clones = self.command()
        self.assertEqual(clones[clones.index("-parallel-testing-enabled") + 1], "YES")
        self.assertEqual(clones[clones.index("-parallel-testing-worker-count") + 1], "2")

    def test_the_tests_are_handed_the_sound_variable_without_its_prefix_by_xcodebuild(self):
        self.assertEqual(uitests.RUNNER_SOUND_VARIABLE, "TEST_RUNNER_TEXTMOUTH_UI_SOUND")
        self.assertEqual(uitests.test_environment()["TEST_RUNNER_TEXTMOUTH_UI_SOUND"], "1")

    def test_the_scheme_the_command_names_is_committed_and_holds_the_interface_bundle(self):
        scheme = ROOT / "TextMouth.xcodeproj" / "xcshareddata" / "xcschemes" / "TextMouthiOS.xcscheme"
        self.assertIn("TextMouthiOSUITests", scheme.read_text())

    def test_the_scheme_holds_both_bundles_and_tests_in_debug_which_holds_the_if_debug_unit_tests(self):
        scheme = (ROOT / "TextMouth.xcodeproj" / "xcshareddata" / "xcschemes" / "TextMouthiOS.xcscheme").read_text()
        self.assertIn('BuildableName = "TextMouthiOSTests.xctest"', scheme)
        # The count of unit tests (ios_ui_tests.unit_counts) includes the ones inside `#if DEBUG`, which only a Debug
        # build holds: the scheme's test action builds Debug.
        test_action = scheme[scheme.index("<TestAction"):scheme.index("</TestAction>")]
        self.assertIn('buildConfiguration = "Debug"', test_action)


def tracked_texts(*words):
    """The text of every file git tracks that holds any of `words`, {path: text}, found by `git grep -a` over every tracked
    file (so a scheme, a test plan, a project file, a Makefile, the workflows, and the test data are all looked in)."""
    import subprocess
    patterns = [argument for word in words for argument in ("-e", word)]
    found = subprocess.run(["git", "grep", "-l", "-a", "-F", *patterns], cwd=ROOT, capture_output=True, text=True)
    names = [name for name in found.stdout.splitlines() if name]
    return {name: (ROOT / name).read_text(encoding="utf-8", errors="replace") for name in names if (ROOT / name).is_file()}


class TheSoundRuleTests(unittest.TestCase):
    """Only the runner's script lets a test make sound, and every test that does skips without it."""

    # The exact files that may use the variable's name in code: the script that sets it, its tests (which assert about it), and
    # the one Swift file that reads it.
    CODE_FILES = frozenset({
        "Scripts/agents/run-ios-ui-tests.py", "Scripts/agents/tests/test_run_ios_ui_tests.py",
        "Scripts/agents/tests/test_workflow.py", "TextMouthiOSUITests/TextMouthUITestCase.swift",
    })
    # The exact files that may name it in comments only: the shared workflow and the project file.
    COMMENT_ONLY_FILES = frozenset({".github/workflows/tests.yml", "project.yml"})
    # Where prose may name it: the documents, the issues and the research notes among them (Markdown, which sets nothing).
    DOCUMENT_PREFIXES = ("docs/", "Scripts/agents/briefs/", "Issues/", "research/")
    DOCUMENT_FILES = frozenset({"AGENTS.md", "README.md", "ARCHITECTURE.md", "CLAUDE.md"})
    # What a setter looks like in any file: the name (with or without the runner's prefix) followed by ":" or "=" (a YAML or
    # scheme key, an environment assignment), or `setenv`/`export` beside it.
    SETTER = re.compile(r"(?:TEST_RUNNER_)?TEXTMOUTH_UI_SOUND[\"']?\s*(?:[:=]|</key>|value=)|(?:setenv|export)\b[^\n]*TEXTMOUTH_UI_SOUND")

    def offenders(self, files):
        """The problems with `files` ({path: text}) for the rule that only the runner's script sets the variable: a file that
        names it where it may not, a comment-only file that names it in code, and, in any file but the script's own and
        the documents, a setter. Returns a list of sentences."""
        problems = []
        for name, content in sorted(files.items()):
            if "TEXTMOUTH_UI_SOUND" not in content:
                continue
            if name == "Scripts/agents/run-ios-ui-tests.py":
                continue
            if name in self.DOCUMENT_FILES or name.startswith(self.DOCUMENT_PREFIXES):
                continue
            if self.SETTER.search(content) and name not in self.CODE_FILES:
                problems.append(f"{name} sets the variable")
            if name in self.COMMENT_ONLY_FILES:
                code = [line for line in content.splitlines() if "TEXTMOUTH_UI_SOUND" in line and not line.lstrip().startswith("#")]
                if code:
                    problems.append(f"{name} names the variable outside a comment: {code[0].strip()}")
            elif name not in self.CODE_FILES:
                problems.append(f"{name} names the variable")
        return problems

    def test_no_tracked_file_names_or_sets_the_sound_variable_but_the_ones_allowed(self):
        self.assertEqual(self.offenders(tracked_texts("TEXTMOUTH_UI_SOUND")), [])

    def test_the_guard_catches_a_setter_wherever_one_would_go(self):
        setters = {
            "Makefile": "test:\n\tTEST_RUNNER_TEXTMOUTH_UI_SOUND=1 xcodebuild test\n",
            "TextMouth.xcodeproj/xcshareddata/xcschemes/TextMouthiOS.xcscheme":
                '<EnvironmentVariable key = "TEXTMOUTH_UI_SOUND" value = "1" isEnabled = "YES">\n',
            "TextMouth.xcodeproj/project.pbxproj": "GCC_PREPROCESSOR_DEFINITIONS = TEXTMOUTH_UI_SOUND;\n",
            "TextMouthiOS.xctestplan": '{"environmentVariableEntries": [{"key": "TEXTMOUTH_UI_SOUND", "value": "1"}]}\n',
            "TestData/odd.txt": "export TEXTMOUTH_UI_SOUND=1\n",
            ".github/workflows/check.yml": "    env:\n      TEXTMOUTH_UI_SOUND: 1\n",
            "Scripts/agents/run-on-runner.py": 'environment["TEXTMOUTH_UI_SOUND"] = "1"\n',
            "TextMouthiOSUITests/PlaybackUITests.swift": 'setenv("TEXTMOUTH_UI_SOUND", "1", 1)\n',
        }
        for name, content in setters.items():
            with self.subTest(name=name):
                self.assertTrue(self.offenders({name: content}), f"{name}: a setter went unnoticed")

    def test_the_guard_lets_the_comments_and_documents_name_it_and_the_script_set_it(self):
        allowed = {
            "project.yml": "  # TEXTMOUTH_UI_SOUND is 1 on the runner\n",
            ".github/workflows/tests.yml": "      # alone lets a test press Play (it sets TEXTMOUTH_UI_SOUND)\n",
            "docs/developer/testing.md": "run only where `TEXTMOUTH_UI_SOUND=1`\n",
            "AGENTS.md": "TEXTMOUTH_UI_SOUND=1 on the runner\n",
            "Scripts/agents/run-ios-ui-tests.py": 'environment = {**os.environ, "TEST_RUNNER_TEXTMOUTH_UI_SOUND": "1"}\n',
        }
        self.assertEqual(self.offenders(allowed), [])

    def test_the_guard_catches_the_name_in_code_of_a_comment_only_file(self):
        self.assertTrue(self.offenders({"project.yml": "      TEXTMOUTH_UI_SOUND: \"1\"\n"}))
        self.assertTrue(self.offenders({".github/workflows/tests.yml": "        run: echo TEXTMOUTH_UI_SOUND\n"}))

    def test_the_workflow_never_sets_the_variable_and_runs_the_scripts_step(self):
        workflow = (ROOT / ".github" / "workflows" / "tests.yml").read_text()
        self.assertNotRegex(workflow, r"(?m)^\s*(TEST_RUNNER_)?TEXTMOUTH_UI_SOUND\s*:", "the workflow sets the variable itself")
        self.assertNotRegex(workflow, r"export\s+(TEST_RUNNER_)?TEXTMOUTH_UI_SOUND")
        self.assertIn("run-ios-ui-tests.py", workflow)

    def test_the_script_sets_the_variable_only_for_the_test_command(self):
        # Importing the script or building its command leaves this process's environment alone.
        self.assertNotIn("TEST_RUNNER_TEXTMOUTH_UI_SOUND", os.environ)
        self.assertNotIn("TEXTMOUTH_UI_SOUND", os.environ)
        uitests.test_environment()
        self.assertNotIn("TEST_RUNNER_TEXTMOUTH_UI_SOUND", os.environ)

    def test_every_helper_that_makes_sound_asks_first_and_no_test_file_makes_sound_by_hand(self):
        folder = ROOT / "TextMouthiOSUITests"
        base = (folder / "TextMouthUITestCase.swift").read_text()
        for helper in ("pressPlay", "pressPause", "startSleepTimer", "type", "replaceText", "emptyText"):
            body = re.search(rf"func {helper}\([^{{]*\{{(.*?)\n    \}}\n", base, re.S)
            self.assertIsNotNone(body, f"the helper {helper} is not in TextMouthUITestCase")
            self.assertIn("try requireSound(", body.group(1).split("\n", 3)[1] + body.group(1).split("\n", 3)[2],
                          f"{helper} does not ask requireSound first")
        # No other file types or presses Play and Pause itself, or sets a timer: they go through the helpers.
        for path in folder.glob("*UITests.swift"):
            self.assertEqual(self.sound_by_hand(path.read_text()), [], f"{path.name} makes sound by hand")

    def sound_by_hand(self, source):
        """The places in a Swift test file's `source` that make sound without the helpers: a typeText, a tap of the Play or
        Pause button (direct, or through a variable the button was put in), and a Sleep Timer choice outside startSleepTimer."""
        lines = source.splitlines()
        found = []
        held = set()
        for number, line in enumerate(lines, start=1):
            stripped = line.strip()
            if stripped.startswith("//"):
                continue
            assignment = re.search(r'(?:let|var)\s+(\w+)\s*=\s*[\w.]*buttons\[\s*"(?:Play|Pause)"\s*\]', line)
            if assignment:
                held.add(assignment.group(1))
            if re.search(r"\.typeText\(", line):
                found.append(f"{number}: typeText")
            if re.search(r'buttons\[\s*"(?:Play|Pause)"\s*\]\s*(?:\.firstMatch)?\s*\.tap\(', line):
                found.append(f"{number}: taps Play or Pause")
            for name in held:
                if re.search(rf"\b{name}\.tap\(", line):
                    found.append(f"{number}: taps {name}, which holds the Play or Pause button")
            if re.search(r'buttons\[\s*"(?:Set timer for|Stop at the end of)', line) and "startSleepTimer(" not in line:
                found.append(f"{number}: presses a timer choice by hand")
        return found

    def test_the_by_hand_check_catches_a_button_held_in_a_variable_and_tapped(self):
        cases = {
            "held and tapped": 'let play = app.buttons["Play"]\n        XCTAssertTrue(play.exists)\n        play.tap()\n',
            "direct": 'app.buttons["Pause"].tap()\n',
            "first match": 'app.buttons["Play"].firstMatch.tap()\n',
            "typing": 'field.typeText("x")\n',
            "timer": 'app.buttons["Set timer for 10 minutes and start playing"].tap()\n',
        }
        for name, source in cases.items():
            with self.subTest(name=name):
                self.assertTrue(self.sound_by_hand(source), f"{name} went unnoticed")
        # Looking at a button is not pressing it.
        self.assertEqual(self.sound_by_hand('let play = app.buttons["Play"]\nXCTAssertEqual(play.label, "Play")\n'), [])


class TheVoiceOverProbeRuleTests(unittest.TestCase):
    """The VoiceOver probe (TL50, runner_voiceover_probe.py) turns VoiceOver on, so its variable reaches a test run only for a
    request sent by hand that asks for it, no tracked file but the probe's own names its request key or its variable (no
    list, suite, scheme, or Makefile can set either), and its skip never reads as a skip for sound."""

    # The names the rule is about: the request key, and the variable (found inside TEST_RUNNER_TEXTMOUTH_VOICEOVER_PROBE too).
    NAMES = ("voiceover_probe", "TEXTMOUTH_VOICEOVER_PROBE")
    # The module's name holds the key's letters but names no key, so it is no mention of it.
    MODULE = "runner_voiceover_probe"
    # The files that may name the request key or the variable in code: the module that defines both, the three Swift probes
    # that read the variable, and the tests that assert about them. Prose may name them where it may name the sound variable.
    CODE_FILES = frozenset({
        "Scripts/agents/runner_voiceover_probe.py", "Scripts/agents/probes/voiceover-service-probe.swift",
        "TextMouthiOSUITests/VoiceOverProbeUITests.swift", "Scripts/agents/probes/VoiceOverMacProbeUITests.swift",
        "Scripts/agents/tests/test_runner_voiceover_probe.py", "Scripts/agents/tests/test_run_ios_ui_tests.py",
    })
    # The probe's variable as xcodebuild takes it for the test runner.
    RUNNER_VARIABLE = "TEST_RUNNER_TEXTMOUTH_VOICEOVER_PROBE"

    def offenders(self, files):
        """The files of `files` ({path: text}) that name the request key or the variable where they may not (anywhere but
        CODE_FILES and the documents), as sentences."""
        problems = []
        for name, content in sorted(files.items()):
            if name in self.CODE_FILES or name in TheSoundRuleTests.DOCUMENT_FILES \
                    or name.startswith(TheSoundRuleTests.DOCUMENT_PREFIXES):
                continue
            named = [word for word in self.NAMES if word in content.replace(self.MODULE, "")]
            if named:
                problems.append(f"{name} names {' and '.join(named)}")
        return problems

    def test_the_test_run_gets_the_probes_variable_only_when_the_request_asks(self):
        asked = uitests.test_environment({"voiceover_probe": True})
        self.assertEqual(asked[self.RUNNER_VARIABLE], "1")
        self.assertEqual(asked[uitests.RUNNER_SOUND_VARIABLE], "1", "the sound variable is set beside it, as in every run")
        for request in (None, {}, {"full": True}, {"voiceover_probe": "true"}, {"voiceover_probe": 1}):
            with self.subTest(request=request):
                self.assertNotIn(self.RUNNER_VARIABLE, uitests.test_environment(request))
        self.assertNotIn(self.RUNNER_VARIABLE, os.environ, "building the environment leaves this process's alone")

    def test_no_tracked_file_but_the_probes_own_names_its_request_key_or_variable(self):
        files = tracked_texts(*self.NAMES)
        self.assertIn("Scripts/agents/runner_voiceover_probe.py", sorted(files), "the search finds the files it is for")
        self.assertEqual(self.offenders(files), [])

    def test_the_guard_catches_the_key_or_the_variable_wherever_one_would_go(self):
        setters = {
            "Makefile": "test:\n\tTEST_RUNNER_TEXTMOUTH_VOICEOVER_PROBE=1 xcodebuild test\n",
            "TextMouth.xcodeproj/xcshareddata/xcschemes/TextMouthiOS.xcscheme":
                '<EnvironmentVariable key = "TEXTMOUTH_VOICEOVER_PROBE" value = "1" isEnabled = "YES">\n',
            "TextMouthiOS.xctestplan": '{"environmentVariableEntries": [{"key": "TEXTMOUTH_VOICEOVER_PROBE", "value": "1"}]}\n',
            ".github/workflows/tests.yml": "    env:\n      TEXTMOUTH_VOICEOVER_PROBE: 1\n",
            "Scripts/agents/mac-list.py": 'request["voiceover_probe"] = True\n',
            "Scripts/agents/run_suite.py": "    request = {'full': True, 'voiceover_probe': True}\n",
            "TextMouthiOSUITests/PlaybackUITests.swift": 'setenv("TEXTMOUTH_VOICEOVER_PROBE", "1", 1)\n',
        }
        for name, content in setters.items():
            with self.subTest(name=name):
                self.assertTrue(self.offenders({name: content}), f"{name}: the key or the variable went unnoticed")

    def test_the_guard_lets_the_modules_name_the_documents_and_the_probes_own_files_be(self):
        allowed = {
            "Scripts/agents/run-on-runner.py": "import runner_voiceover_probe\nif runner_voiceover_probe.asked(request):\n",
            "Scripts/agents/run-ios-ui-tests.py": "**runner_voiceover_probe.runner_variables(request)}\n",
            "docs/developer/testing-github.md": "`voiceover_probe` asks whether VoiceOver speaks (`TEXTMOUTH_VOICEOVER_PROBE`)\n",
            "Issues/TL50.md": '"voiceover_probe": true\n',
            "TextMouthiOSUITests/VoiceOverProbeUITests.swift": 'static let probeVariable = "TEXTMOUTH_VOICEOVER_PROBE"\n',
        }
        self.assertEqual(self.offenders(allowed), [])

    def test_the_probes_skip_never_reads_as_a_skip_for_sound(self):
        # The runner fails a run in which a test skipped with the sound rule's words (judge), and every run sets that variable.
        source = ROOT / "TextMouthiOSUITests" / "VoiceOverProbeUITests.swift"
        code = "\n".join(line for line in source.read_text().splitlines() if not line.strip().startswith("//"))
        self.assertIn("static let skipReason", code)
        self.assertNotIn(uitests.SOUND_SKIP_MARKER, code)


class TheKeyboardProbeRuleTests(unittest.TestCase):
    """The keyboard probe (B145) may freeze the test host and takes minutes, so its variable reaches a run only for a request
    sent by hand that asks for it: no other script names the key, so no ordinary suite asks."""

    # The probe's Swift tests.
    PROBE = ROOT / "TextMouthiOSTests" / "KeyboardFreezeProbeTests.swift"
    # The probe's variable without the prefix xcodebuild takes off.
    VARIABLE = uitests.RUNNER_KEYBOARD_PROBE_VARIABLE.removeprefix("TEST_RUNNER_")

    def test_the_test_run_gets_the_probes_variable_only_when_the_request_asks(self):
        asked = uitests.test_environment({"keyboard_probe": 90})
        self.assertEqual(asked[uitests.RUNNER_KEYBOARD_PROBE_VARIABLE], "90")
        self.assertEqual(asked[uitests.RUNNER_SOUND_VARIABLE], "1", "the sound variable is set beside it, as in every run")
        self.assertLess(max(uitests.KEYBOARD_PROBE_SECONDS) + 60, uitests.TEST_SECONDS, "a test must end before its time limit")
        for request in (None, {}, {"full": True}, {"keyboard_probe": "90"}, {"keyboard_probe": True}, {"keyboard_probe": 5},
                        {"keyboard_probe": 400}, {"voiceover_probe": True}):
            with self.subTest(request=request):
                self.assertNotIn(uitests.RUNNER_KEYBOARD_PROBE_VARIABLE, uitests.test_environment(request))

    def test_the_swift_probe_looks_for_the_same_variable(self):
        self.assertIn(f'static let variable = "{self.VARIABLE}"', self.PROBE.read_text(encoding="utf-8"))

    def test_only_the_runner_and_the_probe_name_the_key_or_the_variable(self):
        named = tracked_texts(uitests.KEYBOARD_PROBE_KEY, self.VARIABLE)
        code = sorted(name for name in named if name not in TheSoundRuleTests.DOCUMENT_FILES
                      and not name.startswith(TheSoundRuleTests.DOCUMENT_PREFIXES))
        self.assertEqual(code, ["Scripts/agents/run-ios-ui-tests.py", "Scripts/agents/tests/test_run_ios_ui_tests.py",
                                "TextMouthiOSTests/KeyboardFreezeProbeTests.swift"])


class TheLargeBenchmarksTests(unittest.TestCase):
    """The measurements that judge nothing run only for a request that asks for them, by the Mac's key."""

    def test_the_test_run_gets_the_variable_only_when_the_request_asks(self):
        name = uitests.RUNNER_LARGE_BENCHMARKS_VARIABLE
        self.assertEqual(uitests.test_environment({"large_benchmarks": True})[name], "1")
        for request in (None, {}, {"full": True}, {"large_benchmarks": False}, {"keyboard_probe": 90}):
            with self.subTest(request=request):
                self.assertNotIn(name, uitests.test_environment(request))

    def test_the_macs_runner_and_the_swift_test_name_the_same_key_and_variable(self):
        variable = uitests.RUNNER_LARGE_BENCHMARKS_VARIABLE.removeprefix("TEST_RUNNER_")
        swift = (ROOT / "TextMouthiOSTests" / "PhoneFileEditorMemoryTests.swift").read_text(encoding="utf-8")
        self.assertIn(f'static let figuresVariable = "{variable}"', swift)
        self.assertIn(f'\\"{uitests.LARGE_BENCHMARKS_KEY}\\": true', swift, "the skip says how to ask")
        mac = (ROOT / "Scripts" / "agents" / "run-on-runner.py").read_text(encoding="utf-8")
        self.assertIn(f'request.get("{uitests.LARGE_BENCHMARKS_KEY}")', mac)
        self.assertIn(f'environment["{uitests.RUNNER_LARGE_BENCHMARKS_VARIABLE}"]', mac)


class TheUnitTestsMakeNoSoundTests(unittest.TestCase):
    """The unit tests run in the same simulator as the interface tests, with no sound variable of their own: they must
    not play, speak, or record anything (the iPhone tests may make sound only where TEXTMOUTH_UI_SOUND allows it). The
    rule covers every file the unit bundle compiles, wherever it lives: its own folder, and the Mac test files that
    project.yml lists for it by path."""

    # What would make sound or use a microphone: the one pattern the tests census reads as well (ios_ui_tests.SOUND_PATTERN;
    # its comment says what it holds). None of the 19 unit tests of November 11, 2026 named any of them. A false red is
    # the safe side.
    SOUNDS = uitests.ios_ui_tests.SOUND_PATTERN

    def sound_in(self, folder):
        """The Swift files under `folder` (subfolders included) whose code names something in SOUNDS, as {file name: first
        match}. Comments say "plays" in prose, so only code counts."""
        return uitests.ios_ui_tests.sound_in_files(uitests.ios_ui_tests.swift_files(folder))

    def test_no_unit_test_names_an_audio_framework_a_player_or_a_recorder(self):
        """Every file the bundle compiles: its own folder's and the shared Mac files', named in project.yml."""
        files = uitests.ios_ui_tests.unit_source_files(ROOT)
        self.assertTrue(uitests.ios_ui_tests.swift_files(ROOT / "TextMouthiOSTests"), "the unit tests are not where the test looks")
        self.assertEqual(uitests.ios_ui_tests.sound_in_files(files), {}, "a unit test names something that makes sound")

    def test_a_file_that_may_name_a_player_still_may_not_play(self):
        """Each entry of the names-only list is needed (the file uses each of its words, and the rule refuses the file under
        another name), its file passes, and a call that plays is refused in that file too."""
        files = {path.name: path for path in uitests.ios_ui_tests.unit_source_files(ROOT)}
        for name, words in uitests.ios_ui_tests.NAMES_ONLY.items():
            with self.subTest(name):
                text = files[name].read_text(encoding="utf-8")
                self.assertIsInstance(words, tuple, "a lone string would be read letter by letter")
                for word in words:
                    self.assertRegex(text, rf"\b{word}\b", "the file no longer uses the word: take it out")
                self.assertEqual(uitests.ios_ui_tests.sound_in_source(text, name), "")
                self.assertNotEqual(uitests.ios_ui_tests.sound_in_source(text, "OtherTests.swift"), "")
                loud = text + "\nfunc loud() { player.play() }\n"
                self.assertNotEqual(uitests.ios_ui_tests.sound_in_source(loud, name), "")

    def test_every_file_the_unit_target_lists_by_path_is_a_file_that_exists_and_is_read(self):
        """A path in project.yml that names no file is a mistake the check would otherwise not see. The list is read by
        the one reader every tool reads it with (project_sources, TL61)."""
        reader = uitests.ios_ui_tests.project_sources
        sources = reader.target_sources((ROOT / "project.yml").read_text(encoding="utf-8"), "TextMouthiOSTests")
        listed = [path for path in reader.compiled_swift_files(sources, reader.files_on_disk(ROOT))
                  if not path.startswith("TextMouthiOSTests/")]
        read = {str(path.relative_to(ROOT)) for path in uitests.ios_ui_tests.shared_files(ROOT)}
        self.assertGreater(len(listed), 100, "the shared files are not where the test looks")
        self.assertEqual(sorted(read), sorted(listed), "a listed file is missing from the tree")

    def test_the_check_catches_what_it_is_for(self):
        for source in ("import AVFoundation", "let p = AVAudioPlayer()", "reader.play()", "synth.speak(utterance)",
                       "recorder.startRecording()", "model.togglePlay()", "model.playOrResume()", "model.playSelection()",
                       "model.playAudioChapter(3)", "model.startPunchIn()", "let s = PhoneAudioSession()",
                       "import Speech", "node.play(at: nil)", "player.play(at: time + 1)", "let m = ReaderViewModel()"):
            self.assertIsNotNone(self.SOUNDS.search(source), source)
        self.assertIsNone(self.SOUNDS.search("XCTAssertEqual(button.accessibilityLabel, \"Play\")"))

    def test_a_wording_types_text_and_a_named_continuation_are_not_sound(self):
        """The two allowances: a `…Wording` type's play… text and `continuation.resume()`; the same calls on anything else still count."""
        for quiet in ("XCTAssertEqual(PhoneReaderWording.playHint(movingBy: .sentence), \"Moves back.\")",
                      "let hint = ReaderWording.speakHint(for: unit)", "DispatchQueue.main.async { continuation.resume() }"):
            self.assertIsNone(self.SOUNDS.search(quiet), quiet)
        for loud in ("reader.playHint(movingBy: .sentence)", "playHint(movingBy: .sentence)", "Wordings.play(book)",
                     "DispatchQueue.main.async { turn.resume() }"):
            self.assertIsNotNone(self.SOUNDS.search(loud), loud)

    # The sound effects player that plays nothing (FU41), as SoundEffectTestSupport.swift declares it for both bundles.
    SILENT_PLAYER = (
        "actor SilentSoundEffectPlayer: SoundEffectPlaying {\n"
        "    /// Plays nothing.\n"
        "    func play(contentsOf url: URL, volume: Float) {}\n"
        "}\n"
    )

    def test_a_methods_own_declaration_is_not_a_call(self):
        """The third allowance: `func play…(`, `func speak…(` and `func resume(` declare a method, as the silent player does;
        its body is read with the rest of the file, a call of it still counts, and only `func` and one space mark one."""
        self.assertEqual(self.sound(self.SILENT_PLAYER), "")
        for quiet in ("    @MainActor override func playChime() { chimes += 1 }", "    func speak(_ text: String) {}",
                      "    private func resume() {}"):
            self.assertIsNone(self.SOUNDS.search(quiet), quiet)
        for loud, found in (
            (self.SILENT_PLAYER + "func testA() async { await SilentSoundEffectPlayer().play(contentsOf: url, volume: 1) }\n", ".play("),
            ("func playChime() {}\nfunc testA() { playChime() }\n", "playChime("),
            ("func playChime() { player.play() }\n", ".play("),
            ("func playChime() { let player = AVAudioPlayer() }\n", "AVAudio"),
            ("func resume() { reader.togglePlay() }\n", "togglePlay"),
            ("func  play() {}\n", "play("),
            ("let shown = myfunc play(x)\n", "play("),
        ):
            self.assertEqual(self.sound(loud), found, loud)

    # A stopped reader built the way PhoneTextFieldScalingTests builds one: the one helper the rule lets name ReaderViewModel.
    HELPER = (
        "final class SheetTests: XCTestCase {\n"
        "    /// A stopped reader.\n"
        "    private func makeReader() -> ReaderViewModel {\n"
        "        let book = Book(title: \"Notes {braces}\", format: .txt)\n"
        "        let reader = ReaderViewModel(book: book, libraryViewModel: LibraryViewModel(initializeServices: false))\n"
        "        reader.isLoading = false\n"
        "        return reader\n"
        "    }\n"
        "    func testA() { let reader = makeReader(); host(Sheet(reader: reader)) }\n"
        "}\n"
    )

    def sound(self, source):
        """What the scanner finds in the Swift `source`: the first match, or "" when it finds nothing."""
        return uitests.ios_ui_tests.sound_in_source(source)

    def test_the_reader_helper_may_name_ReaderViewModel_and_nothing_else_may(self):
        """The allowance: ReaderViewModel inside `makeReader() -> ReaderViewModel` is let through (Q11); the real file passes."""
        self.assertEqual(self.sound(self.HELPER), "")
        real = (ROOT / "TextMouthiOSTests" / "PhoneTextFieldScalingTests.swift").read_text(encoding="utf-8")
        self.assertIn("-> ReaderViewModel", real, "the file no longer has the helper this test stands for")
        self.assertEqual(self.sound(real), "")

    def test_the_allowance_does_not_reach_the_rest_of_the_file(self):
        """The breaks: the type named anywhere outside the helper, in a second helper, or in a differently named one, is a false red."""
        outside = self.HELPER.replace("    func testA()", "    func testB() { let other: ReaderViewModel? = nil }\n    func testA()")
        self.assertEqual(self.sound(outside), "ReaderViewModel")
        after_line = self.HELPER.replace("        return reader\n    }\n", "        return reader\n    } func other() -> ReaderViewModel { fatalError() }\n")
        self.assertEqual(self.sound(after_line), "ReaderViewModel")
        second = self.HELPER.replace("    func testA()", "    func makeReader() -> ReaderViewModel { fatalError() }\n    func testA()")
        self.assertEqual(self.sound(second), "ReaderViewModel")
        renamed = self.HELPER.replace("makeReader", "makeAnyModel")
        self.assertEqual(self.sound(renamed), "ReaderViewModel")
        self.assertEqual(self.sound("final class T: XCTestCase {\n    func make() -> ReaderViewModel { fatalError() }\n}\n"), "ReaderViewModel")
        # A comment line says nothing, as before; a longer type name that starts with the name is still a false red.
        self.assertEqual(self.sound(self.HELPER.replace("    func testA()", "    // ReaderViewModel in prose\n    func testA()")), "")
        self.assertEqual(self.sound(self.HELPER.replace("reader.isLoading", "reader2 = ReaderViewModelCache()\n        reader.isLoading")), "ReaderViewModel")

    def test_the_helper_must_still_make_no_sound(self):
        """The break: a helper that plays, speaks, or resumes is read with the whole rule, whatever it is called."""
        for call in ("reader.togglePlay()", "reader.playOrResume()", "reader.play()", "speak(text)", "resume()",
                     "let engine = AudioEngine()", "import AVFoundation", "PhoneAppModel()"):
            loud = self.HELPER.replace("        return reader\n", f"        {call}\n        return reader\n")
            self.assertNotEqual(self.sound(loud), "", call)

    def test_a_helper_whose_braces_never_close_gets_no_allowance(self):
        """An unfinished helper hides nothing: the scanner reads all of it, ReaderViewModel included."""
        open_ended = "final class T: XCTestCase {\n    func makeReader() -> ReaderViewModel {\n        return x\n"
        self.assertEqual(self.sound(open_ended), "ReaderViewModel")

    def test_a_unit_test_that_calls_togglePlay_fails_the_check_even_in_a_subfolder(self):
        """The break: a scratch copy of the unit folder with one file that starts playback."""
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch) / "TextMouthiOSTests"
            (folder / "Deeper").mkdir(parents=True)
            (folder / "Clean.swift").write_text("final class CleanTests: XCTestCase {\n    func testA() {}\n}\n")
            self.assertEqual(self.sound_in(folder), {})
            (folder / "Deeper" / "Loud.swift").write_text(
                "final class LoudTests: XCTestCase {\n    func testA() { model.togglePlay() }\n}\n")
            self.assertEqual(self.sound_in(folder), {"Loud.swift": "togglePlay"})

    def test_a_shared_mac_file_that_makes_sound_fails_the_check_wherever_it_lives(self):
        """The break: a scratch tree whose project.yml lists a Mac test file, outside the unit folder, that starts playback."""
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            (root / "TextMouthiOSTests").mkdir()
            (root / "TextMouthProductionTests").mkdir()
            (root / "TextMouthiOSTests" / "Own.swift").write_text("final class OwnTests: XCTestCase {\n    func testA() {}\n}\n")
            (root / "TextMouthProductionTests" / "Shared.swift").write_text(
                "final class SharedTests: XCTestCase {\n    func testA() { reader.playOrResume() }\n}\n")
            (root / "project.yml").write_text(
                "targets:\n  TextMouthiOSTests:\n    sources:\n      - TextMouthiOSTests\n"
                "      - TextMouthProductionTests/Shared.swift\n    settings:\n      base:\n        X: y\n")
            files = uitests.ios_ui_tests.unit_source_files(root)
            self.assertEqual(sorted(path.name for path in files), ["Own.swift", "Shared.swift"])
            self.assertEqual(uitests.ios_ui_tests.sound_in_files(files), {"Shared.swift": "playOrResume"})

    def test_a_path_entry_or_a_listed_folder_that_makes_sound_fails_the_check_too(self):
        """TL61's break: a file the bundle compiles from a `path:` entry, or from a folder the list names, escaped the
        check, which read only `- X.swift` lines; the one reader of the list finds both. An entry the reader cannot read
        fails the check instead of hiding a file."""
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            for name, source in (("TextMouthiOSTests/Own.swift", "final class OwnTests: XCTestCase {}\n"),
                                 ("Extra/ByPath.swift", "final class ByPathTests: XCTestCase {\n    func testA() { model.togglePlay() }\n}\n"),
                                 ("MoreTests/Deeper/InFolder.swift", "import AVFoundation\nfinal class InFolderTests: XCTestCase {}\n"),
                                 ("Fixtures/Pack/Ignored.swift", "let p = AVAudioPlayer()\n")):
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_text(source)
            (root / "project.yml").write_text(
                "targets:\n  TextMouthiOSTests:\n    sources:\n      - TextMouthiOSTests\n      - path: Extra/ByPath.swift\n"
                "      - MoreTests\n      - path: Fixtures/Pack\n        type: folder\n        buildPhase: resources\n")
            files = uitests.ios_ui_tests.unit_source_files(root)
            self.assertEqual(sorted(path.name for path in files), ["ByPath.swift", "InFolder.swift", "Own.swift"],
                             "a folder reference is copied, never compiled, so it is not read")
            self.assertEqual(uitests.ios_ui_tests.sound_in_files(files),
                             {"ByPath.swift": "togglePlay", "InFolder.swift": "AVFoundation"})
            (root / "project.yml").write_text(
                "targets:\n  TextMouthiOSTests:\n    sources:\n      - TextMouthiOSTests\n      - path: MoreTests\n"
                "        excludes: [\"**/Deeper/*\"]\n")
            with self.assertRaises(uitests.ios_ui_tests.project_sources.SourcesError):
                uitests.ios_ui_tests.unit_source_files(root)

    # A write-only speech test, as SpeechRenderCompletenessTests writes: the speech types, a write, the render engine.
    SPEECH_WRITE = (
        "import AVFoundation\n"
        "final class WriteTests: XCTestCase {\n"
        "    func testA() throws {\n"
        "        let synthesizer = AVSpeechSynthesizer()\n"
        "        synthesizer.write(AVSpeechUtterance(string: \"Ready.\")) { buffer in _ = buffer as? AVAudioPCMBuffer }\n"
        "        let engine = AudioEngineService()\n"
        "        engine.render(SpeechRenderRequest(text: \"Ready.\", voice: nil)) { _ in }\n"
        "        synthesizer.stopSpeaking(at: .immediate)\n"
        "    }\n"
        "}\n"
    )

    def test_a_speech_write_file_may_name_the_speech_types_and_only_when_it_is_named(self):
        """The second allowance (question 5 of November 28): a file in SPEECH_WRITE_FILES may write speech; the same
        source under any other name is a false red, as before; the real files pass."""
        allowed = sorted(uitests.ios_ui_tests.SPEECH_WRITE_FILES)
        for name in allowed:
            self.assertEqual(uitests.ios_ui_tests.sound_in_source(self.SPEECH_WRITE, name), "", name)
        self.assertEqual(uitests.ios_ui_tests.sound_in_source(self.SPEECH_WRITE, "OtherTests.swift"), "AVFoundation")
        self.assertEqual(uitests.ios_ui_tests.sound_in_source(self.SPEECH_WRITE), "AVFoundation")
        # The user's answer covers a write into a file as well as into memory: writing the buffers to an AVAudioFile
        # plays nothing either. The files do not do it, so their list (TL60) leaves AVAudioFile out, and a file that
        # starts to is refused until the name is listed, reviewed like the rest.
        to_file = self.SPEECH_WRITE.replace(
            "        synthesizer.stopSpeaking",
            "        let file = try AVAudioFile(forWriting: url, settings: format.settings)\n"
            "        try file.write(from: buffer)\n"
            "        synthesizer.stopSpeaking",
        )
        listed = self.allowing(self.SPEECH_WRITE_NAMES | {"AVAudioFile"})
        for name in allowed:
            self.assertEqual(uitests.ios_ui_tests.sound_in_source(to_file, name), "AVAudioFile", name)
            with listed:
                self.assertEqual(uitests.ios_ui_tests.sound_in_source(to_file, name), "", name)
        for name in allowed:
            real = ROOT / "TextMouthProductionTests" / name
            self.assertTrue(real.is_file(), f"{name} is named in the allowance but is not in the tree")
            self.assertEqual(uitests.ios_ui_tests.sound_in_files([real]), {}, name)

    # The pitch tests' reader (FU49), the one file the file-reading allowance names.
    PITCH_READER = ROOT / "TextMouthProductionTests" / "AudioPitchTapReading.swift"

    def test_the_pitch_tests_reader_may_name_its_reading_names_and_only_under_its_own_name(self):
        """Question 105's answer b: the reader decodes into memory in the tests, so the app holds no test-only read, and
        the allowance is the reader's file's alone; the pitch tests' own file still names no audio framework."""
        text = self.PITCH_READER.read_text(encoding="utf-8")
        self.assertIn("AVAssetReaderAudioMixOutput", text, "the reader is not where this test looks")
        self.assertEqual(uitests.ios_ui_tests.sound_in_source(text, self.PITCH_READER.name), "")
        self.assertEqual(uitests.ios_ui_tests.sound_in_source(text, "AudioPitchTapTests.swift"), "AVFoundation")
        self.assertEqual(uitests.ios_ui_tests.allowed_names("AudioPitchTapTests.swift"), None)
        tests = ROOT / "TextMouthProductionTests" / "AudioPitchTapTests.swift"
        self.assertEqual(uitests.ios_ui_tests.sound_in_files([tests]), {})
        self.assertIn(self.PITCH_READER, uitests.ios_ui_tests.unit_source_files(ROOT), "the iPhone's bundle compiles it")
        self.assertNotIn("readingFileAt", (ROOT / "TextMouth" / "Services" / "AudioPitchTap.swift").read_text(encoding="utf-8"),
                         "the test-only read is back in the app")

    # What a test that plays, records, or speaks would add to the pitch tests' reader, and what the check names for each.
    LOUD_IN_THE_READER = (
        ("let player = try AVAudioPlayer(contentsOf: url)\n    player.play()", "AVAudioPlayer"),
        ("let engine = AVAudioEngine()\n    try engine.start()", "AVAudioEngine"),
        ("AudioQueueStart(queue, nil)", "AudioQueueStart"),
        ("let item = AVPlayerItem(asset: AVURLAsset(url: url))\n    AVPlayer(playerItem: item).play()", "AVPlayer"),
        ("AudioServicesPlaySystemSound(1104)", "AudioServicesPlaySystemSound"),
        ("let sampler = AVAudioUnitSampler()", "AVAudioUnitSampler"),
        ("_ = AudioPlaybackService()", "AudioPlaybackService"),
        ("let recorder = try AVAudioRecorder(url: url, settings: [:])\n    recorder.record()", "AVAudioRecorder"),
        ("AudioQueueNewInput(&format, callback, nil, nil, nil, 0, &queue)", "AudioQueueNewInput"),
        ("let capture = AVCaptureSession()\n    capture.startRunning()", "AVCaptureSession"),
        ("try AVAudioSession.sharedInstance().setCategory(.playAndRecord)", "AVAudioSession"),
        ("AVSpeechSynthesizer().speak(AVSpeechUtterance(string: \"Ready.\"))", "AVSpeechSynthesizer"),
    )

    def test_the_check_refuses_a_test_that_plays_records_or_speaks_in_the_pitch_tests_reader(self):
        """FU49's proof: the reading allowance lets its file decode into memory and nothing more. Each way to play,
        record, or speak, added to the real reader, fails the check, by NEVER_PATTERN or as an audio name the allowance
        does not list; the reader as it is passes, so each refusal is its call's."""
        text = self.PITCH_READER.read_text(encoding="utf-8")
        self.assertEqual(uitests.ios_ui_tests.sound_in_source(text, self.PITCH_READER.name), "")
        for call, refused in self.LOUD_IN_THE_READER:
            self.assertEqual(uitests.ios_ui_tests.sound_in_source(self.with_function(text, call), self.PITCH_READER.name),
                             refused, call)

    def test_a_loud_copy_of_the_reader_fails_the_bundles_check_end_to_end(self):
        """The same proof through the check's own path: a scratch tree whose iPhone target lists a copy of the reader
        that also plays fails `sound_in_files` over the bundle's files, as the check of the real tree would."""
        with tempfile.TemporaryDirectory() as scratch:
            root = Path(scratch)
            (root / "TextMouthiOSTests").mkdir()
            (root / "TextMouthiOSTests" / "Own.swift").write_text("final class OwnTests: XCTestCase {}\n")
            shared = root / "TextMouthProductionTests"
            shared.mkdir()
            reader = shared / self.PITCH_READER.name
            reader.write_text(self.PITCH_READER.read_text(encoding="utf-8"))
            (root / "project.yml").write_text(
                "targets:\n  TextMouthiOSTests:\n    sources:\n      - TextMouthiOSTests\n"
                f"      - TextMouthProductionTests/{self.PITCH_READER.name}\n")
            files = uitests.ios_ui_tests.unit_source_files(root)
            self.assertEqual(uitests.ios_ui_tests.sound_in_files(files), {}, "the reader as it is passes")
            reader.write_text(self.with_function(reader.read_text(), "let engine = AVAudioEngine()\n    try engine.start()"))
            self.assertEqual(uitests.ios_ui_tests.sound_in_files(files), {self.PITCH_READER.name: "AVAudioEngine"})

    # The speech-writing allowance's names, and a file it covers.
    SPEECH_WRITE_NAMES = uitests.ios_ui_tests.SPEECH_WRITING.names
    SPEECH_WRITE_FILE = sorted(uitests.ios_ui_tests.SPEECH_WRITING.files)[0]

    def allowing(self, names):
        """A patch under which the speech-writing allowance lists `names` in place of its own (enter it with `with`)."""
        allowance = uitests.ios_ui_tests.Allowance(files=uitests.ios_ui_tests.SPEECH_WRITING.files, names=frozenset(names))
        return mock.patch.object(uitests.ios_ui_tests, "ALLOWANCES", (allowance,))

    def with_call(self, call):
        """SPEECH_WRITE with the line `call` added to its test."""
        return self.SPEECH_WRITE.replace("        synthesizer.stopSpeaking", f"        {call}\n        synthesizer.stopSpeaking")

    def allowed_files(self):
        """Each file an allowance names, as (its name, its text in the tree, which passes the check as it is)."""
        files = {path.name: path for path in uitests.ios_ui_tests.unit_source_files(ROOT)}
        return [(name, files[name].read_text(encoding="utf-8")) for allowance in uitests.ios_ui_tests.ALLOWANCES
                for name in sorted(allowance.files)]

    @staticmethod
    def with_function(text, call):
        """`text` with a function added at its end that makes `call`."""
        return text + f"\nfunc addedByTheTest() throws {{\n    {call}\n}}\n"

    def test_each_allowance_lists_exactly_the_audio_names_its_files_use(self):
        """TL60: an allowance names what its files may use. Its list is what they use today, so a name they start to use
        is refused (the check above), and a name they stop using is struck from the list here."""
        files = {path.name: path for path in uitests.ios_ui_tests.unit_source_files(ROOT)}
        for allowance in uitests.ios_ui_tests.ALLOWANCES:
            missing = sorted(allowance.files - set(files))
            self.assertEqual(missing, [], "an allowance names a file the unit bundle does not compile")
            used = set().union(*(uitests.ios_ui_tests.audio_names_in(files[name].read_text(encoding="utf-8"))
                                 for name in allowance.files))
            self.assertEqual(sorted(used), sorted(allowance.names), f"the allowance of {sorted(allowance.files)}")
        every = [name for allowance in uitests.ios_ui_tests.ALLOWANCES for name in allowance.files]
        self.assertEqual(len(every), len(set(every)), "a file is in two allowances")

    def test_an_audio_name_its_allowance_does_not_list_is_refused_in_an_allowed_file(self):
        """TL60: every other audio name is refused in an allowed file: Apple's audio names of every shape, and the app's
        own audio types. The same line in a file no allowance names is read with the whole rule, as before."""
        for call, refused in (
            ("let reader = try AVAssetReader(asset: asset)", "AVAssetReader"),
            ("let format = kAudioFormatLinearPCM", "kAudioFormatLinearPCM"),
            ("let tap = AudioPitchTap(pitch: 2)", "AudioPitchTap"),
            ("ExtAudioFileOpenURL(url as CFURL, &file)", "ExtAudioFileOpenURL"),
            ("NewMusicSequence(&sequence)", "NewMusicSequence"),
            ("MIDIClientCreate(name, nil, nil, &client)", "MIDIClientCreate"),
            ("var graph: AUGraph?", "AUGraph"),
            ("let center = MPNowPlayingInfoCenter.default()", "MPNowPlayingInfoCenter"),
            ("_ = MediaPlayer.self", "MediaPlayer"),
            ("let status = MusicDeviceMIDIEvent(sampler, 0x90, 60, 127, 0)", "MusicDeviceMIDIEvent"),
        ):
            self.assertEqual(uitests.ios_ui_tests.sound_in_source(self.with_call(call), self.SPEECH_WRITE_FILE), refused, call)
        # A method or a property of a listed type is reached through that type: the render engine's own words pass.
        quiet = self.with_call("XCTAssertTrue(engine.hasRenderedAudio); engine.discardRenderedAudio()")
        self.assertEqual(uitests.ios_ui_tests.sound_in_source(quiet, self.SPEECH_WRITE_FILE), "")

    def test_the_whole_rules_framework_names_are_audio_names_so_an_allowance_must_list_them(self):
        """Every name SOUND_PATTERN refuses outside NEVER_PATTERN is an audio name, so an allowed file is never read more
        loosely than its list says; and the words a reader of a file needs, but no audio name, are not ones."""
        frameworks = uitests.ios_ui_tests._FRAMEWORKS.split("|")
        self.assertIn("MusicDevice", frameworks, "TL60: Audio Toolbox's instruments are a framework of the rule")
        for name in frameworks:
            self.assertTrue(uitests.ios_ui_tests.is_audio_name(name), name)
        for word in ("hasRenderedAudio", "audioMix", "CMTime", "CMSampleBufferGetDataBuffer", "SpeechRenderCoordinator",
                     "XCTestCase", "MP3Encoder", "OSAllocatedUnfairLock"):
            self.assertFalse(uitests.ios_ui_tests.is_audio_name(word), word)

    # The seven ways to sound or the microphone that TL60 found the speech-writing allowance let through, each as a test
    # would write it, then their siblings refused with them.
    TL60_SEVEN = (
        ("AudioQueueStart(queue, nil)", "AudioQueueStart"),
        ("AudioServicesPlaySystemSound(1104)", "AudioServicesPlaySystemSound"),
        ("AudioOutputUnitStart(unit)", "AudioOutputUnitStart"),
        ("MusicPlayerStart(player)", "MusicPlayerStart"),
        ("let renderer = AVSampleBufferAudioRenderer()", "AVSampleBufferAudioRenderer"),
        ("let midi = try AVMIDIPlayer(contentsOf: url, soundBankURL: nil)", "AVMIDIPlayer"),
        ("let session = AVCaptureSession()", "AVCaptureSession"),
    )
    SIBLINGS = (
        ("AudioServicesPlayAlertSound(1005)", "AudioServicesPlayAlertSound"),
        ("AudioDeviceStart(device, procID)", "AudioDeviceStart"),
        ("AUGraphStart(graph)", "AUGraphStart"),
        ("let input = AVCaptureDevice.default(for: .audio)", "AVCaptureDevice"),
    )

    def test_the_seven_ways_to_sound_tl60_found_are_refused_in_every_file_even_when_listed(self):
        """TL60: each of the seven, and its siblings, fails a file no allowance names, a file each allowance names, and
        a file whose allowance lists the very name: NEVER_PATTERN reads every allowed file, whatever its list says."""
        allowed = self.allowed_files()
        for call, refused in self.TL60_SEVEN + self.SIBLINGS:
            self.assertEqual(self.sound(f"func testA() {{ {call} }}\n"), refused, call)
            for name, text in allowed:
                self.assertEqual(uitests.ios_ui_tests.sound_in_source(self.with_function(text, call), name), refused,
                                 f"{call} in {name}")
            with self.allowing(self.SPEECH_WRITE_NAMES | {refused}):
                self.assertEqual(uitests.ios_ui_tests.sound_in_source(self.with_call(call), self.SPEECH_WRITE_FILE), refused,
                                 f"{call}, listed")

    def test_music_device_is_refused_in_every_file(self):
        """TL60: MusicDevice joins the frameworks, so its calls fail every file: by the whole rule, and as an unlisted
        audio name in an allowed one."""
        call = "MusicDeviceMIDIEvent(sampler, 0x90, 60, 127, 0)"
        self.assertEqual(self.sound(f"func testA() {{ {call} }}\n"), "MusicDevice")
        self.assertEqual(self.sound("import AudioToolbox.MusicDevice\n"), "AudioToolbox")
        self.assertEqual(self.sound("let unit: MusicDeviceComponent = sampler\n"), "MusicDevice")
        for name, text in self.allowed_files():
            self.assertEqual(uitests.ios_ui_tests.sound_in_source(self.with_function(text, call), name), "MusicDeviceMIDIEvent",
                             name)

    def test_a_player_engine_session_recorder_or_service_stays_refused_in_an_allowed_file_even_when_listed(self):
        """The rest of NEVER_PATTERN holds whatever an allowance lists: a list can let a file read or write, never play,
        record, or speak."""
        for call, refused in (("let p = AVAudioPlayer()", "AVAudioPlayer"), ("let e = AVAudioEngine()", "AVAudioEngine"),
                              ("let n = AVAudioPlayerNode()", "AVAudioPlayerNode"), ("let q = AVQueuePlayer()", "AVQueuePlayer"),
                              ("try AVAudioSession.sharedInstance().setActive(true)", "AVAudioSession"),
                              ("let r = try AVAudioRecorder(url: url, settings: [:])", "AVAudioRecorder"),
                              ("let v = SpeechService()", "SpeechService"), ("let s = PhoneAudioSession()", "PhoneAudioSession")):
            with self.allowing(self.SPEECH_WRITE_NAMES | {refused}):
                self.assertNotEqual(uitests.ios_ui_tests.sound_in_source(self.with_call(call), self.SPEECH_WRITE_FILE), "", call)

    def test_a_speech_write_file_still_may_not_play_speak_record_or_resume(self):
        """The breaks: anything that would make the written speech heard, or any other sound, fails a named file too."""
        name = sorted(uitests.ios_ui_tests.SPEECH_WRITE_FILES)[0]
        for call in ("synthesizer.speak(utterance)", "engine.play(fromCharOffset: 0)", "let e = AVAudioEngine()",
                     "let n = AVAudioPlayerNode()", "let m = AVAudioMixerNode()", "let p = AVAudioPlayer()",
                     "engine.prepareGraph()", "try AVAudioSession.sharedInstance().setActive(true)", "engine.resume()",
                     "let s = PhoneAudioSession()", "let v = SpeechService()", "let r = ReaderViewModel()",
                     "recorder.startRecording()", "model.togglePlay()", "let q = AVQueuePlayer()"):
            loud = self.SPEECH_WRITE.replace("        synthesizer.stopSpeaking", f"        {call}\n        synthesizer.stopSpeaking")
            self.assertNotEqual(uitests.ios_ui_tests.sound_in_source(loud, name), "", call)
        loud = self.SPEECH_WRITE.replace("import AVFoundation\n", "import AVFoundation\nimport Speech\n")
        self.assertEqual(uitests.ios_ui_tests.sound_in_source(loud, name), "import Speech")

    # Calls that Swift reads with no parenthesis right after the name (fu49bcheck: `swiftc -typecheck` accepts each form),
    # as a test would write them, and what the check names for each.
    SPACED_AND_TRAILING_CALLS = (
        ("synthesizer.speak (utterance)", ".speak ("),
        ("_ = service.play ()", ".play ("),
        ("player.play\t()", ".play\t("),
        ("_ = service.resume ()", "resume ("),
        ("_ = service.playClips (chain, fromChapterTime: 0)", "playClips ("),
        ("engine.play { notStarted += 1 }", ".play {"),
        ("XCTAssertTrue(engine.resume { notResumed += 1 })", ".resume {"),
    )

    def test_a_call_with_spaces_before_its_parentheses_or_a_trailing_closure_counts_in_every_file(self):
        """fu49bcheck's finding: the calls were read only with a parenthesis right after the name, so a speech writer's
        allowance let `synthesizer.speak (utterance)` and `engine.play { }` (the Mac's engine tests' own form) speak aloud,
        and any file could play `AudioPlaybackService` with `service.play ()`. Each now fails a file no allowance names and
        a speech writer alike; a bare name before a brace is a condition, not a call, and a declaration stays one."""
        for call, found in self.SPACED_AND_TRAILING_CALLS:
            self.assertEqual(self.sound(f"func testA() {{\n    {call}\n}}\n"), found, call)
            self.assertEqual(uitests.ios_ui_tests.sound_in_source(self.with_call(call), self.SPEECH_WRITE_FILE), found, call)
        for quiet in ("if let speaking {", "if timer.plays {", "while model.isPlaying {", "func play (x: Int) {}",
                      "DispatchQueue.main.async { continuation.resume () }"):
            self.assertEqual(self.sound(f"func testA() {{\n    {quiet} }}\n}}\n"), "", quiet)

    def test_avfaudio_avkit_and_the_speech_recognizer_in_any_import_form_fail_every_file(self):
        """fu49bcheck's finding: `import AVFAudio` (where AVFoundation's players, engine, session, and synthesizer are
        declared) and `import AVKit` (which brings all of AVFoundation in) passed a file no allowance names, and the speech
        recognizer was read only as `import Speech` with one space, so another spacing or an import of one declaration
        passed every file. Each now fails a file no allowance names, and the pitch tests' reader, whose list holds none."""
        reader = self.PITCH_READER.read_text(encoding="utf-8")
        for line, found in (("import AVFAudio", "AVFAudio"), ("@preconcurrency import AVKit", "AVKit"),
                            ("import  Speech", "import  Speech"), ("import\tSpeech", "import\tSpeech"),
                            ("import class Speech.SFSpeechRecognizer", "import class Speech"),
                            ("@preconcurrency import struct Speech.SpeechTranscriber", "import struct Speech")):
            self.assertEqual(self.sound(f"{line}\n"), found, line)
            self.assertEqual(uitests.ios_ui_tests.sound_in_source(f"{line}\n{reader}", self.PITCH_READER.name), found, line)
        for quiet in ("@testable import TextMouth\nlet request = SpeechRenderRequest(text: \"Ready.\", voice: nil)\n",
                      "import TextMouthBase\n"):
            self.assertEqual(self.sound(quiet), "", quiet)


class SettingUpTheSimulatorTests(unittest.TestCase):
    """ready_simulator with a stand-in for simctl: what it asks of the tool, in order, and what it does when a step fails."""

    RUNTIME = {"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-2", "version": "27.2.1", "isAvailable": True}

    def run_setup(self, devices=None, runtimes=None, boot_status=0, create=("NEWUDID\n", 0), quiet=False):
        """Runs ready_simulator, with the idle services switched off when `quiet`; returns (its answer, the simctl calls made, the log text)."""
        calls = []
        listing = {"runtimes": [self.RUNTIME] if runtimes is None else runtimes,
                   "devices": devices if devices is not None else {self.RUNTIME["identifier"]: [{"name": "iPhone 17", "udid": "OLDUDID", "isAvailable": True}]}}

        def fake_simctl(*args, timeout=0, tolerate_timeout=False):
            """Answers simctl calls from the canned state."""
            calls.append(args)
            if args[0] == "create":
                return mock.Mock(stdout=create[0], stderr="made" if create[1] == 0 else "no", returncode=create[1])
            if args[0] == "bootstatus":
                return mock.Mock(stdout="booted", stderr="" if boot_status == 0 else "failed", returncode=boot_status)
            return mock.Mock(stdout="listing", stderr="", returncode=0)

        def fake_json(*args):
            """Answers `simctl list <what> -j`."""
            return {"runtimes": listing["runtimes"]} if args[0] == "runtimes" else {"devices": listing["devices"]}

        log = io.StringIO()
        with mock.patch.object(uitests, "simctl", fake_simctl), mock.patch.object(uitests, "simctl_json", fake_json):
            try:
                answer = uitests.ready_simulator(log, quiet)
            except uitests.SimulatorFailure as failure:
                answer = failure
        return answer, calls, log.getvalue()

    def test_an_existing_iphone_17_is_booted_and_no_keyboard_setting_is_written(self):
        (udid, sentence), calls, _ = self.run_setup()
        self.assertEqual(udid, "OLDUDID")
        self.assertIn("iPhone 17, iOS 27.2.1 (OLDUDID)", sentence)
        self.assertNotIn("create", [call[0] for call in calls])
        self.assertIn(("bootstatus", "OLDUDID", "-b"), calls)
        self.assertNotIn("spawn", [call[0] for call in calls], "no `defaults write` goes into the simulator")

    def test_the_idle_services_are_switched_off_only_when_asked_and_before_the_boot(self):
        order = []
        real = uitests.wait_for_boot
        with mock.patch.object(uitests.quiet_simulator, "switch_off", lambda udid: order.append(("off", udid)) or "14 off"), \
                mock.patch.object(uitests, "wait_for_boot", lambda udid, *rest: order.append(("boot", udid)) or real(udid, *rest)):
            _, _, log = self.run_setup()
            self.assertEqual((order, "QUIET_SERVICES" in log), ([("boot", "OLDUDID")], False))
            order.clear()
            _, _, log = self.run_setup(quiet=True)
            self.assertEqual(order, [("off", "OLDUDID"), ("boot", "OLDUDID")])
            self.assertIn("QUIET_SERVICES 14 off\n", log)

    def test_with_no_iphone_17_one_is_made_on_the_runtime(self):
        (udid, _), calls, _ = self.run_setup(devices={})
        self.assertEqual(udid, "NEWUDID")
        self.assertIn(("create", "TextMouth iPhone 17", uitests.DEVICE_TYPE, self.RUNTIME["identifier"]), calls)

    def test_the_image_s_iphone_17_is_booted_though_the_iphone_duo_s_runtime_of_its_version_is_listed_first(self):
        # The xcode-27 image's two iOS 27.2 runtimes (see ChoosingTheSimulatorTests): no iPhone 17 is made on the Duo's.
        duo, main = ChoosingTheSimulatorTests.DUO_27_2, ChoosingTheSimulatorTests.MAIN_27_2
        devices = {duo["identifier"]: [{"name": "iPhone Duo", "udid": "DUOUDID", "isAvailable": True}],
                   main["identifier"]: [{"name": "iPhone 17", "udid": "OLDUDID", "isAvailable": True}]}
        (udid, sentence), calls, _ = self.run_setup(runtimes=[duo, main], devices=devices)
        self.assertEqual(udid, "OLDUDID")
        self.assertEqual(sentence, "iPhone 17, iOS 27.2 (OLDUDID)", "the wanted runtime was there")
        self.assertNotIn("create", [call[0] for call in calls])

    def test_a_tolerated_timeout_is_answered_as_a_failed_call_and_an_untolerated_one_is_a_failure(self):
        import subprocess
        expired = subprocess.TimeoutExpired(["simctl"], 1)
        with mock.patch.object(uitests.subprocess, "run", side_effect=expired):
            answer = uitests.simctl("spawn", "U", timeout=1, tolerate_timeout=True)
            self.assertEqual(answer.returncode, 124)
            self.assertIn("it had printed nothing", answer.stderr)
            with self.assertRaises(uitests.SimulatorFailure):
                uitests.simctl("spawn", "U", timeout=1)

    def test_a_boot_that_hangs_is_given_up_on_and_the_tests_get_a_new_device(self):
        # Run 43005173856 and three before it: bootstatus stuck at "Waiting on BackBoard" for the whole 300 seconds.
        calls = []
        boots = []

        def fake_simctl(*args, timeout=0, tolerate_timeout=False):
            """The first device's boot runs out its time; the second's finishes; a new device has a new id."""
            calls.append((args[0], timeout))
            if args[0] == "bootstatus":
                boots.append(args[1])
                if len(boots) == 1:
                    raise uitests.SimulatorFailure(f"simctl bootstatus did not finish in {timeout} seconds; it had printed: Waiting on BackBoard")
            if args[0] == "create":
                return mock.Mock(stdout="NEWUDID\n", stderr="", returncode=0)
            return mock.Mock(stdout="", stderr="", returncode=0)

        def fake_json(*args):
            """One runtime, one device."""
            if args[0] == "runtimes":
                return {"runtimes": [self.RUNTIME]}
            return {"devices": {self.RUNTIME["identifier"]: [{"name": "iPhone 17", "udid": "OLDUDID", "isAvailable": True}]}}

        log = io.StringIO()
        waited = []
        with mock.patch.object(uitests, "simctl", fake_simctl), mock.patch.object(uitests, "simctl_json", fake_json), \
                mock.patch.object(uitests, "end_simulator_service") as restart, \
                mock.patch.object(uitests, "wait_for_boot_retry", waited.append):
            udid, sentence = uitests.ready_simulator(log, quiet=True)
        restart.assert_not_called()
        self.assertEqual(waited, [], "a timed-out boot makes a new device instead of waiting to retry the same one")
        self.assertEqual(udid, "NEWUDID")
        self.assertIn("NEWUDID", sentence)
        self.assertEqual(log.getvalue().count("QUIET_SERVICES asked for: 13 idle services off from the boot on"), 2,
                         "the new device boots with its services off too")
        self.assertEqual(boots, ["OLDUDID", "NEWUDID"])
        names = [name for name, _ in calls]
        self.assertEqual(names[names.index("bootstatus"):names.index("bootstatus") + 4], ["bootstatus", "shutdown", "create", "bootstatus"])
        self.assertEqual([timeout for name, timeout in calls if name == "bootstatus"], [uitests.FIRST_BOOT_SECONDS, uitests.BOOT_SECONDS])
        self.assertIn("Waiting on BackBoard", log.getvalue())
        self.assertNotIn("spawn", names, "no keyboard setting is written to the new device either")

    def test_a_second_boot_that_hangs_too_is_a_failure(self):
        def fake_simctl(*args, timeout=0, tolerate_timeout=False):
            """Every boot runs out its time."""
            if args[0] == "bootstatus":
                raise uitests.SimulatorFailure(f"simctl bootstatus did not finish in {timeout} seconds; it had printed: Waiting on BackBoard")
            if args[0] == "create":
                return mock.Mock(stdout="NEWUDID\n", stderr="", returncode=0)
            return mock.Mock(stdout="", stderr="", returncode=0)

        def fake_json(*args):
            """One runtime, one device."""
            if args[0] == "runtimes":
                return {"runtimes": [self.RUNTIME]}
            return {"devices": {self.RUNTIME["identifier"]: [{"name": "iPhone 17", "udid": "OLDUDID", "isAvailable": True}]}}

        with mock.patch.object(uitests, "simctl", fake_simctl), mock.patch.object(uitests, "simctl_json", fake_json):
            with self.assertRaises(uitests.SimulatorFailure) as caught:
                uitests.ready_simulator(io.StringIO())
        self.assertIn("did not finish in 300 seconds", str(caught.exception))

    def test_a_shutdown_timeout_cannot_prevent_the_second_boot(self):
        """TL25, run 50190488793. The first boot hung, then shutdown printed nothing for its whole minute.
        Exercise the real timeout handling for both paths to a second boot, with no simulator or services."""
        import subprocess

        def run(command, **kwargs):
            """Only simctl shutdown times out. A new device, if requested, gets a different ID."""
            if command[2] == "shutdown":
                raise subprocess.TimeoutExpired(command, kwargs["timeout"])
            return subprocess.CompletedProcess(command, 0, stdout="NEWUDID\n" if command[2] == "create" else "", stderr="")

        for failure, second in [(uitests.BootTimedOut("Waiting on BackBoard"), "NEWUDID"),
                                (uitests.SimulatorFailure("Device boot failed"), "OLDUDID")]:
            with self.subTest(second=second):
                log = io.StringIO()
                listing = [{"runtimes": [self.RUNTIME]},
                           {"devices": {self.RUNTIME["identifier"]: [{"name": "iPhone 17", "udid": "OLDUDID"}]}}]
                with mock.patch.object(uitests.subprocess, "run", side_effect=run), \
                        mock.patch.object(uitests, "simctl_json", side_effect=listing), \
                        mock.patch.object(uitests, "wait_for_boot", side_effect=[failure, None]) as boots, \
                        mock.patch.object(uitests, "end_simulator_service") as restart:
                    udid, _ = uitests.ready_simulator(log)
                self.assertEqual(udid, second)
                self.assertEqual(boots.call_args_list, [mock.call("OLDUDID", uitests.FIRST_BOOT_SECONDS, log),
                                                        mock.call(second, uitests.BOOT_SECONDS, log)])
                restart.assert_called_once_with(log)
                self.assertIn(str(failure), log.getvalue())
                self.assertIn(f"simctl shutdown did not finish in {uitests.SIMCTL_SECONDS} seconds", log.getvalue())

    def test_a_device_that_cannot_be_made_is_a_failure_that_says_so(self):
        failure, _, _ = self.run_setup(devices={}, create=("", 1))
        self.assertIsInstance(failure, uitests.SimulatorFailure)
        self.assertIn("could not make an iPhone 17", str(failure))

    def test_device_pairs_are_unpaired_with_a_timeout_before_booting(self):
        # TL68: remove simulator device pairs before the first xcodebuild, with a time limit on each simctl call.
        calls = []

        def fake_simctl(*args, timeout=0, tolerate_timeout=False):
            calls.append((args, timeout, tolerate_timeout))
            if args == ("list", "pairs", "-j"):
                return mock.Mock(stdout=json.dumps({"pairs": {"PAIR-B": {}, "PAIR-A": {}}}), stderr="", returncode=0)
            return mock.Mock(stdout="ok", stderr="", returncode=0)

        def fake_json(*args):
            return {"runtimes": [self.RUNTIME]} if args[0] == "runtimes" else {
                "devices": {self.RUNTIME["identifier"]: [{"name": "iPhone 17", "udid": "OLDUDID", "isAvailable": True}]}}

        log = io.StringIO()
        with mock.patch.object(uitests, "simctl", fake_simctl), mock.patch.object(uitests, "simctl_json", fake_json):
            udid, _ = uitests.ready_simulator(log)
        self.assertEqual(udid, "OLDUDID")
        pair_calls = [(a, t, tol) for a, t, tol in calls if a[:2] == ("list", "pairs") or a[0] == "unpair"]
        self.assertEqual(pair_calls, [
            (("list", "pairs", "-j"), uitests.PAIR_SIMCTL_SECONDS, True),
            (("unpair", "PAIR-A"), uitests.PAIR_SIMCTL_SECONDS, True),
            (("unpair", "PAIR-B"), uitests.PAIR_SIMCTL_SECONDS, True),
        ])
        names = [a[0] for a, _, _ in calls]
        self.assertLess(names.index("unpair"), names.index("bootstatus"))
        self.assertIn("UNPAIR_PAIRS removed 2 of 2 device pair(s)", log.getvalue())

    def test_unpair_failure_is_logged_and_setup_goes_on(self):
        # TL68: if listing or unpairing pairs fails or times out, log it and still boot the simulator.
        def fake_simctl(*args, timeout=0, tolerate_timeout=False):
            if args == ("list", "pairs", "-j"):
                return mock.Mock(stdout=json.dumps({"pairs": {"PAIR-1": {}, "PAIR-2": {}}}), stderr="", returncode=0)
            if args == ("unpair", "PAIR-1"):
                return mock.Mock(stdout="", stderr="simctl unpair did not finish in 30 seconds", returncode=124)
            return mock.Mock(stdout="ok", stderr="", returncode=0)

        def fake_json(*args):
            return {"runtimes": [self.RUNTIME]} if args[0] == "runtimes" else {
                "devices": {self.RUNTIME["identifier"]: [{"name": "iPhone 17", "udid": "OLDUDID", "isAvailable": True}]}}

        log = io.StringIO()
        with mock.patch.object(uitests, "simctl", fake_simctl), mock.patch.object(uitests, "simctl_json", fake_json):
            udid, _ = uitests.ready_simulator(log)
        self.assertEqual(udid, "OLDUDID")
        self.assertIn("UNPAIR_PAIRS removed 1 of 2 device pair(s)", log.getvalue())

    def test_no_ios_runtime_is_a_failure(self):
        failure, _, _ = self.run_setup(runtimes=[])
        self.assertIsInstance(failure, uitests.SimulatorFailure)
        self.assertIn("no iOS simulator runtime", str(failure))

    def test_a_simulator_that_does_not_boot_is_a_failure_and_the_settings_are_not_written(self):
        failure, calls, log = self.run_setup(boot_status=1)
        self.assertIsInstance(failure, uitests.SimulatorFailure)
        self.assertIn("did not boot", str(failure))
        self.assertFalse(any(call[0] == "spawn" for call in calls))
        self.assertIn("bootstatus", log)

    def test_a_boot_that_fails_once_shuts_down_waits_and_boots_again(self):
        # TL103: SimAudioProcessorServices failed after coreaudiod restarted; log diagnostics, shut down, end
        # CoreSimulatorService, wait 10 s, and boot once more.
        calls = []
        steps = []
        tries = 0

        def fake_simctl(*args, timeout=0, tolerate_timeout=False):
            nonlocal tries
            calls.append((args, timeout))
            if args[0] in ("bootstatus", "shutdown"):
                steps.append(args[0])
            if args[0] == "bootstatus":
                tries += 1
                if tries == 1:
                    return mock.Mock(stdout="", stderr="SimAudioProcessorServices failed to create an audio route descriptor", returncode=5)
                return mock.Mock(stdout="booted on try 2", stderr="", returncode=0)
            return mock.Mock(stdout="", stderr="", returncode=0)

        def fake_json(*args):
            if args[0] == "runtimes":
                return {"runtimes": [self.RUNTIME]}
            return {"devices": {self.RUNTIME["identifier"]: [{"name": "iPhone 17", "udid": "OLDUDID", "isAvailable": True}]}}

        log = io.StringIO()
        with mock.patch.object(uitests, "simctl", fake_simctl), mock.patch.object(uitests, "simctl_json", fake_json), \
                mock.patch.object(uitests, "log_boot_diagnostics", lambda _: steps.append("diag")), \
                mock.patch.object(uitests, "end_simulator_service", lambda _: steps.append("end_service")), \
                mock.patch.object(uitests, "wait_for_boot_retry", lambda s: steps.append(("wait", s))):
            udid, sentence = uitests.ready_simulator(log)
        self.assertEqual(udid, "OLDUDID")
        self.assertIn("OLDUDID", sentence)
        self.assertEqual(steps, ["bootstatus", "diag", "shutdown", "end_service", ("wait", uitests.BOOT_RETRY_WAIT_SECONDS), "bootstatus"])
        names = [args[0] for args, _ in calls]
        self.assertNotIn("create", names)
        self.assertEqual([timeout for args, timeout in calls if args[0] == "bootstatus"],
                         [uitests.FIRST_BOOT_SECONDS, uitests.BOOT_SECONDS])
        text = log.getvalue()
        self.assertIn("SimAudioProcessorServices", text)
        self.assertIn("booted on try 2", text)
        self.assertEqual(text.count("$ xcrun simctl bootstatus OLDUDID -b"), 2)

    def test_end_simulator_service_kills_service_and_tolerates_no_process_or_timeout(self):
        # TL103: sudo killall -9 com.apple.CoreSimulator.CoreSimulatorService runs with a time limit and never raises.
        import subprocess
        seen = []

        def fake_run(command, **kwargs):
            seen.append((command, kwargs.get("timeout")))
            if len(seen) == 1:
                return mock.Mock(returncode=1, stdout="", stderr="No matching processes were found\n")
            raise subprocess.TimeoutExpired(command, kwargs["timeout"])

        log = io.StringIO()
        REAL_END_SIMULATOR_SERVICE(log, run=fake_run)
        REAL_END_SIMULATOR_SERVICE(log, run=fake_run)
        expected = ["sudo", "killall", "-9", uitests.SIMULATOR_SERVICE]
        self.assertEqual(seen, [(expected, uitests.BOOT_DIAG_SECONDS)] * 2)
        self.assertIn("-> 1 No matching processes were found", log.getvalue())
        self.assertIn("-> error:", log.getvalue())

    def test_log_boot_diagnostics_filters_ps_logs_audio_and_never_raises(self):
        # TL103: diagnostics log CoreSimulator/coreaudiod process ages and SPAudioDataType, each with a time limit.
        import subprocess
        seen = []

        def fake_run(command, **kwargs):
            seen.append((command, kwargs.get("timeout")))
            if command[0] == "ps":
                return mock.Mock(returncode=0, stderr="", stdout=(
                    "  PID     ELAPSED COMM\n"
                    "  101       04:20 /usr/sbin/coreaudiod\n"
                    "  202    01:15:00 /Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/XPCServices/com.apple.CoreSimulator.CoreSimulatorService\n"
                    "  303       00:05 /usr/bin/python3\n"))
            return mock.Mock(returncode=0, stderr="", stdout="Audio:\n    Apple Virtual Sound Device:\n      Output Channels: 2\n")

        log = io.StringIO()
        REAL_LOG_BOOT_DIAGNOSTICS(log, run=fake_run)
        self.assertEqual(seen, [(["ps", "-axo", "pid,etime,comm"], uitests.BOOT_DIAG_SECONDS),
                                (["system_profiler", "SPAudioDataType"], uitests.BOOT_DIAG_SECONDS)])
        text = log.getvalue()
        self.assertIn("coreaudiod", text)
        self.assertIn("CoreSimulatorService", text)
        self.assertNotIn("/usr/bin/python3", text)
        self.assertIn("Apple Virtual Sound Device", text)
        # Timeouts or OSErrors in diagnostics are logged and never fail the set-up.
        err_log = io.StringIO()
        REAL_LOG_BOOT_DIAGNOSTICS(err_log, run=mock.Mock(side_effect=subprocess.TimeoutExpired(["ps"], 30)))
        self.assertEqual(err_log.getvalue().count("-> error:"), 2)

    def test_a_boot_that_fails_twice_gives_up_after_one_second_try_and_logs_both(self):
        # TL103: only one second try; if the second boot fails too, ready_simulator raises and both tries are in the log.
        calls = []
        waited = []
        tries = 0

        def fake_simctl(*args, timeout=0, tolerate_timeout=False):
            nonlocal tries
            calls.append(args)
            if args[0] == "bootstatus":
                tries += 1
                return mock.Mock(stdout="", stderr=f"boot failure {tries}", returncode=5)
            return mock.Mock(stdout="", stderr="", returncode=0)

        def fake_json(*args):
            if args[0] == "runtimes":
                return {"runtimes": [self.RUNTIME]}
            return {"devices": {self.RUNTIME["identifier"]: [{"name": "iPhone 17", "udid": "OLDUDID", "isAvailable": True}]}}

        log = io.StringIO()
        with mock.patch.object(uitests, "simctl", fake_simctl), mock.patch.object(uitests, "simctl_json", fake_json), \
                mock.patch.object(uitests, "wait_for_boot_retry", waited.append):
            with self.assertRaises(uitests.SimulatorFailure) as caught:
                uitests.ready_simulator(log)
        self.assertEqual(tries, 2)
        self.assertEqual(waited, [uitests.BOOT_RETRY_WAIT_SECONDS])
        self.assertIn("boot failure 2", str(caught.exception))
        text = log.getvalue()
        self.assertIn("boot failure 1", text)
        self.assertIn("boot failure 2", text)
        self.assertEqual(text.count("$ xcrun simctl bootstatus OLDUDID -b"), 2)

    def test_a_different_ios_version_than_the_wanted_one_is_said(self):
        other = {**self.RUNTIME, "identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-4", "version": "27.4"}
        (_, sentence), _, _ = self.run_setup(runtimes=[other], devices={other["identifier"]: [{"name": "iPhone 17", "udid": "X"}]})
        self.assertIn("the wanted iOS 27.2 runtime was not there", sentence)


class TheSearchTestsRulesTests(unittest.TestCase):
    """Rules of the typed search tests that a break would otherwise slip past (review of 1f5f5f4a, finding 7)."""

    def source(self):
        """The text of the three files that wait for the sheet's status, by name: SearchUITests, LargeTextUITests, and
        TextMouthUITestCase, which holds the sheet's shared helpers (waitForResults) that the first two both use."""
        folder = ROOT / "TextMouthiOSUITests"
        return {name: (folder / f"{name}.swift").read_text() for name in ("SearchUITests", "TextMouthUITestCase", "LargeTextUITests")}

    def test_a_status_ending_in_matches_is_never_waited_for_without_the_results_heading_first(self):
        # "No matches" ends with " matches", so waiting for that ending alone passes a search that found nothing.
        files = self.source()
        wait = 'waitForStatus(ending: [" matches", " match"]'
        # The one inside waitForResults (in the shared base class), and the correction test's, which waits for the
        # heading just before it; no other test, such as the large text one, waits for the status by itself.
        self.assertEqual((files["TextMouthUITestCase"].count(wait), files["SearchUITests"].count(wait), files["LargeTextUITests"].count(wait)),
                         (1, 1, 0), "a test waits for the ' matches' status without waitForResults")
        shared = files["TextMouthUITestCase"]
        shared = shared[shared.index("func waitForResults"):]
        self.assertLess(shared.index('staticTexts["Search results"].waitForExistence'), shared.index(wait))
        correction = files["SearchUITests"][files["SearchUITests"].index("func testACorrectionMadeWhileTypingIsSearchedFor"):]
        self.assertLess(correction.index('staticTexts["Search results"].waitForExistence'), correction.index(wait))

    def test_type_taps_the_field_only_when_the_keyboard_is_not_up(self):
        base = (ROOT / "TextMouthiOSUITests" / "TextMouthUITestCase.swift").read_text()
        body = base[base.index("func type("):]
        body = body[:body.index("\n    }\n")]
        self.assertIn("if !app.keyboards.firstMatch.exists {\n            field.tap()", body)


class TheBootAndLoadLinesTests(unittest.TestCase):
    """The two lines the log gets for reading a run's timings: when the simulator booted, and the runner's load."""

    def test_the_boot_line(self):
        self.assertEqual(uitests.boot_line(1000.0, 1100.0),
                         "SIMULATOR_BOOT began=1970-01-01T00:16:40Z done=1970-01-01T00:18:20Z")

    def test_the_load_line_counts_minutes_after_the_boot_began(self):
        self.assertEqual(uitests.load_line([(1720.0, 3.5), (1780.0, 2.25)], 1000.0),
                         "RUNNER_LOAD after_boot 12.0:3.50 13.0:2.25")
        self.assertEqual(uitests.load_line([], 1000.0), "RUNNER_LOAD none")

    def test_the_load_is_read_at_once_and_the_loop_ends_when_told(self):
        stop, samples = uitests.threading.Event(), []
        stop.set()
        uitests.sample_load(stop, samples, every=60, read=lambda: (1.5, 1.0, 0.5), clock=lambda: 100.0)
        self.assertEqual(samples, [(100.0, 1.5)])

    def test_a_load_that_cannot_be_read_is_left_out(self):
        stop, samples = uitests.threading.Event(), []
        stop.set()
        uitests.sample_load(stop, samples, read=mock.Mock(side_effect=OSError("no load")))
        self.assertEqual(samples, [])


class TheSimulatorsFirstMinutesTests(unittest.TestCase):
    """The wait for the simulator's first minutes before the interface tests, and the runs it splits the tests into."""

    def test_the_wait_may_run_to_the_settle_time_after_the_boot(self):
        # Booted at 0, 5 minutes ago; 40 minutes left of the step, 20 of them the interface run's: 18 more at the most.
        limit = uitests.settle_limit(0, 300, 2400, 1200, settle_minutes=23)
        self.assertEqual(limit, (23 * 60 - 300, "23 minutes after the boot is the longest wait"))

    def test_the_wait_never_takes_the_interface_runs_time(self):
        # 25 minutes left and 20 needed: only 5 of the 18 fit.
        self.assertEqual(uitests.settle_limit(0, 300, 1500, 1200, settle_minutes=23), (300, "the step leaves no longer wait"))

    def test_no_wait_once_the_boot_is_far_enough_behind_or_when_none_fits(self):
        self.assertEqual(uitests.settle_limit(0, 30 * 60, 2400, 1200, settle_minutes=23).seconds, 0.0)
        self.assertEqual(uitests.settle_limit(0, 300, 1000, 1200, settle_minutes=23).seconds, 0.0)

    def test_the_interface_run_is_left_its_classes_times_with_a_margin_and_its_start_up(self):
        names = ["SearchUITests", "ReaderUITests"]
        recorded = sum(uitests.ios_ui_tests.estimated_seconds(names, ROOT).values())
        self.assertAlmostEqual(uitests.interface_need_seconds(names, ROOT),
                               recorded * uitests.INTERFACE_TIME_MARGIN + uitests.INTERFACE_RUN_OVERHEAD_MINUTES * 60)
        # Four repeats take the tests' time four times, and the start-up once.
        self.assertAlmostEqual(uitests.interface_need_seconds(names, ROOT, 4),
                               recorded * 4 * uitests.INTERFACE_TIME_MARGIN + uitests.INTERFACE_RUN_OVERHEAD_MINUTES * 60)

    def test_the_classes_are_split_by_their_bundle_in_their_order(self):
        unit, interface = uitests.split_by_bundle(["ReaderUITests", "BookTextEncodingTests", "SearchUITests/testA"], ROOT)
        self.assertEqual(unit, ["BookTextEncodingTests"])
        self.assertEqual(interface, ["ReaderUITests", "SearchUITests/testA"])

    OUT = Path("/tmp/out")
    UNIT, UI = uitests.ios_ui_tests.UNIT_BUNDLE, uitests.ios_ui_tests.UI_BUNDLE
    # The unit test class that writes with the system's voices (ios_ui_tests.voice_classes).
    VOICE = "SpeechRenderCompletenessTests"

    def test_both_bundles_are_two_runs_the_unit_tests_first(self):
        self.assertEqual(uitests.planned_runs(["ReaderUITests", "BookTextEncodingTests"], (self.UNIT, self.UI), self.OUT, ROOT),
                         [uitests.Run((self.UNIT,), ["BookTextEncodingTests"], self.OUT / "ios-unit-result.xcresult", False),
                          uitests.Run((self.UI,), ["ReaderUITests"], self.OUT / "ios-ui-result.xcresult", True)])

    def test_the_whole_bundles_of_a_tree_without_voice_tests_are_two_whole_runs(self):
        with tempfile.TemporaryDirectory() as folder:
            self.assertEqual(uitests.planned_runs([], (self.UNIT, self.UI), self.OUT, Path(folder)),
                             [uitests.Run((self.UNIT,), [], self.OUT / "ios-unit-result.xcresult", False),
                              uitests.Run((self.UI,), [], self.OUT / "ios-ui-result.xcresult", True)])

    def test_one_bundle_is_one_run(self):
        self.assertEqual(uitests.planned_runs(["ReaderUITests"], (self.UI,), self.OUT, ROOT),
                         [uitests.Run((self.UI,), ["ReaderUITests"], self.OUT / "ios-ui-result.xcresult", True)])
        self.assertEqual(uitests.planned_runs(["BookTextEncodingTests"], (self.UNIT,), self.OUT, ROOT),
                         [uitests.Run((self.UNIT,), ["BookTextEncodingTests"], self.OUT / "ios-ui-result.xcresult", False)])

    def test_a_voice_test_runs_late_before_the_interface_tests_in_a_run_of_its_own(self):
        """TL38: the voice tests wait on the simulator's voice service, as the interface tests' app does, so they run after
        the simulator's first minutes, ahead of the interface tests. TL51: in a run of their own, so that their host app can be
        ended before the interface run, whose bundles are merged: the early and the voice run each write a bundle."""
        runs = uitests.planned_runs(["ReaderUITests", "BookTextEncodingTests", f"{self.VOICE}/testA"],
                                    (self.UNIT, self.UI), self.OUT, ROOT)
        self.assertEqual(runs, [
            uitests.Run((self.UNIT,), ["BookTextEncodingTests"], self.OUT / "ios-unit-early.xcresult", False),
            uitests.Run((self.UNIT,), [f"{self.VOICE}/testA"], self.OUT / "ios-unit-voice.xcresult", True),
            uitests.Run((self.UI,), ["ReaderUITests"], self.OUT / "ios-ui-result.xcresult", True, handoff_first=True)])

    def test_the_voice_tests_and_the_interface_tests_without_other_unit_tests_write_the_uploaded_unit_bundle_directly(self):
        self.assertEqual(uitests.planned_runs([self.VOICE, "ReaderUITests"], (self.UNIT, self.UI), self.OUT, ROOT), [
            uitests.Run((self.UNIT,), [self.VOICE], self.OUT / "ios-unit-result.xcresult", True),
            uitests.Run((self.UI,), ["ReaderUITests"], self.OUT / "ios-ui-result.xcresult", True, handoff_first=True)])

    def test_the_interface_tests_alone_or_after_unit_tests_without_a_voice_test_have_no_handoff(self):
        """A late run of one kind is unchanged: no split, no handoff."""
        runs = uitests.planned_runs(["ReaderUITests", "BookTextEncodingTests"], (self.UNIT, self.UI), self.OUT, ROOT)
        self.assertFalse(any(run.handoff_first for run in runs))
        self.assertEqual(len(runs), 2)
        self.assertFalse(any(run.handoff_first for run in uitests.planned_runs(["ReaderUITests"], (self.UI,), self.OUT, ROOT)))

    def test_unit_tests_with_a_voice_test_are_two_runs_and_a_voice_test_alone_one_late_run(self):
        self.assertEqual(uitests.planned_runs(["BookTextEncodingTests", self.VOICE], (self.UNIT,), self.OUT, ROOT), [
            uitests.Run((self.UNIT,), ["BookTextEncodingTests"], self.OUT / "ios-unit-result.xcresult", False),
            uitests.Run((self.UNIT,), [self.VOICE], self.OUT / "ios-ui-result.xcresult", True)])
        self.assertEqual(uitests.planned_runs([self.VOICE], (self.UNIT,), self.OUT, ROOT),
                         [uitests.Run((self.UNIT,), [self.VOICE], self.OUT / "ios-ui-result.xcresult", True)])

    def test_the_whole_bundles_of_a_tree_with_a_voice_test_name_their_classes(self):
        unit = uitests.ios_ui_tests.unit_classes(ROOT)
        early, voice, interface = uitests.planned_runs([], (self.UNIT, self.UI), self.OUT, ROOT)
        self.assertEqual(early, uitests.Run((self.UNIT,), [name for name in unit if name != self.VOICE],
                                            self.OUT / "ios-unit-early.xcresult", False))
        self.assertEqual(voice, uitests.Run((self.UNIT,), [self.VOICE], self.OUT / "ios-unit-voice.xcresult", True))
        self.assertEqual(interface, uitests.Run((self.UI,), uitests.ios_ui_tests.ui_classes(ROOT),
                                                self.OUT / "ios-ui-result.xcresult", True, handoff_first=True))

    def test_a_run_of_one_whole_bundle_names_only_that_bundle(self):
        self.assertEqual(uitests.only_testing([], (uitests.ios_ui_tests.UNIT_BUNDLE,)), ["-only-testing:TextMouthiOSTests"])
        self.assertEqual(uitests.only_testing([]), ["-only-testing:TextMouthiOSTests", "-only-testing:TextMouthiOSUITests"])

    def test_a_candidate_class_absent_in_debug_is_still_named_in_the_unit_bundle(self):
        """The command must use the candidate's bundle even when a class is fenced by !DEBUG."""
        with tempfile.TemporaryDirectory() as folder, mock.patch.object(uitests, "ROOT", Path(folder)):
            units = Path(folder) / self.UNIT
            units.mkdir()
            (units / "Release.swift").write_text("#if !DEBUG\nclass ReleaseTests: XCTestCase {\n"
                                                  "    func testBook() {}\n}\n#endif\n")
            names = uitests.ios_ui_tests.wanted({"candidate": "unit"}, Path(folder))
            self.assertEqual(uitests.only_testing(names, (self.UNIT,)), ["-only-testing:TextMouthiOSTests/ReleaseTests"])

    def test_the_settle_line_says_how_long_the_wait_was_and_why_it_ended(self):
        limit = uitests.SettleLimit(780.0, "23 minutes after the boot is the longest wait")
        self.assertEqual(uitests.settle_line(uitests.Settled(240.0, True, 12.44), limit, 840.0, 2100.0),
                         "SETTLE waited 4.0 minutes: the simulator was calm (the load stayed under 30 for 60 seconds, and was "
                         "12.4); the late run (interface and voice tests) begins 14.0 minutes after the simulator's boot, with "
                         "35.0 minutes of the step left")
        self.assertEqual(uitests.settle_line(uitests.Settled(780.0, False, 91.0), limit, 1380.0, 1290.0),
                         "SETTLE waited 13.0 minutes: 23 minutes after the boot is the longest wait (the load was 91.0); the "
                         "late run (interface and voice tests) begins 23.0 minutes after the simulator's boot, with 21.5 minutes "
                         "of the step left")
        self.assertIn("(the load was unknown)", uitests.settle_line(uitests.Settled(780.0, False, None), limit, 0, 0))


class TheWaitForACalmSimulatorTests(unittest.TestCase):
    """wait_until_calm: the wait ends once the runner's load has stayed low for a minute, and at its limit whatever the load
    is. A clock of its own stands in for the time, so no test waits."""

    BUSY, LOW = 400.0, 5.0

    def wait(self, load_at, limit=1200, floor=0):
        """Runs the wait against `load_at`, a function from the seconds waited to the runner's load (an OSError it raises is a
        load that cannot be read); returns (how it ended, when each reading was made)."""
        clock, readings = [0.0], []

        def read():
            """The three load averages, as os.getloadavg gives them; only the first is read."""
            readings.append(clock[0])
            return (load_at(clock[0]), 0.0, 0.0)

        def pause(seconds):
            clock[0] += seconds

        ended = REAL_WAIT(limit, floor, read=read, clock=lambda: clock[0], pause=pause)
        return ended, readings

    def test_it_ends_a_minute_after_the_load_fell(self):
        ended, _ = self.wait(lambda now: self.BUSY if now < 300 else self.LOW)
        self.assertEqual(ended, (300 + uitests.CALM_SECONDS, True, self.LOW))

    def test_a_load_at_the_line_is_not_calm_and_the_limit_ends_the_wait(self):
        ended, readings = self.wait(lambda now: uitests.CALM_LOAD, limit=100)
        self.assertEqual(ended, (100, False, uitests.CALM_LOAD))
        self.assertEqual(readings, [0, 15, 30, 45, 60, 75, 90, 100], "the last pause ends at the limit, not past it")

    def test_a_load_that_rises_again_starts_the_minute_anew(self):
        # Low from 30 s, one busy reading at 75 s, low again from 90 s on.
        ended, _ = self.wait(lambda now: self.BUSY if now < 30 or now == 75 else self.LOW)
        self.assertEqual(ended, (90 + uitests.CALM_SECONDS, True, self.LOW))

    def test_a_low_load_soon_after_the_boot_does_not_count(self):
        # The simulator's own work can begin a while after the boot is done, so the first minutes prove nothing.
        ended, _ = self.wait(lambda now: self.LOW, floor=200)
        self.assertTrue(ended.calm)
        self.assertGreaterEqual(ended.waited, 200 + uitests.CALM_SECONDS)
        self.assertLessEqual(ended.waited, 200 + uitests.CALM_SECONDS + uitests.CALM_POLL_SECONDS)
        # A boot already far behind leaves nothing of the floor.
        self.assertEqual(self.wait(lambda now: self.LOW, floor=-400)[0].waited, uitests.CALM_SECONDS)

    def test_a_load_that_cannot_be_read_counts_as_busy(self):
        def unreadable(now):
            raise OSError("no load average")
        self.assertEqual(self.wait(unreadable, limit=90)[0], (90, False, None))

    def test_no_room_for_a_wait_is_no_wait(self):
        ended, readings = self.wait(lambda now: self.BUSY, limit=0.0)
        self.assertEqual((ended, len(readings)), ((0.0, False, self.BUSY), 1))


class TheSourcesAreReadOnceTests(unittest.TestCase):
    """The bundles of a job's classes come from one reading of the sources, not one for each class: read for each, the 70
    to 75 classes of a job took 5 to 6.4 minutes of the tests' step on the runner (train 1201-0330), the minutes after the
    simulator's boot, before xcodebuild began."""

    NAMES = ["ReaderUITests", "BookTextEncodingTests", "SearchUITests/testA", "FeedUITests"]

    def reads(self, call):
        """(how many times `call` read the unit bundle's classes, what it returned)."""
        with mock.patch.object(uitests.ios_ui_tests, "unit_classes", wraps=uitests.ios_ui_tests.unit_classes) as unit:
            result = call()
        return unit.call_count, result

    def test_the_only_testing_arguments_read_the_sources_once(self):
        count, arguments = self.reads(lambda: uitests.only_testing(self.NAMES))
        self.assertEqual(count, 1)
        self.assertEqual(arguments, ["-only-testing:TextMouthiOSUITests/ReaderUITests",
                                     "-only-testing:TextMouthiOSTests/BookTextEncodingTests",
                                     "-only-testing:TextMouthiOSUITests/SearchUITests/testA",
                                     "-only-testing:TextMouthiOSUITests/FeedUITests"])

    def test_the_split_by_bundle_reads_the_sources_once_and_keeps_a_one_pass_list_whole(self):
        count, (unit, interface) = self.reads(lambda: uitests.split_by_bundle(iter(self.NAMES), ROOT))
        self.assertEqual(count, 1)
        self.assertEqual(unit, ["BookTextEncodingTests"])
        self.assertEqual(interface, ["ReaderUITests", "SearchUITests/testA", "FeedUITests"])

    def test_the_results_look_up_the_tests_the_log_names_no_bundle_of_in_one_reading(self):
        log = ("Test case 'ReaderUITests.testA()' passed on 'iPhone 17 - xctest (1)' (1.0 seconds)\n"
               "Test case 'ReaderUITests.testB()' passed on 'iPhone 17 - xctest (1)' (1.0 seconds)\n"
               "Test case 'BookTextEncodingTests.testC()' passed on 'iPhone 17 - xctest (1)' (1.0 seconds)\n"
               "Test case 'NowhereTests.testD()' passed on 'iPhone 17 - xctest (1)' (1.0 seconds)\n")
        count, parsed = self.reads(lambda: uitests.parse_results(log, ROOT))
        self.assertEqual(count, 1)
        self.assertEqual(parsed["bundles"], {"ReaderUITests.testA": "TextMouthiOSUITests",
                                             "ReaderUITests.testB": "TextMouthiOSUITests",
                                             "BookTextEncodingTests.testC": "TextMouthiOSTests",
                                             "NowhereTests.testD": ""})

    def test_results_whose_log_names_every_bundle_read_no_sources(self):
        log = ("Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' passed (1.000 seconds).\n"
               "Test Case '-[TextMouthiOSTests.BookTextEncodingTests testC]' passed (1.000 seconds).\n")
        count, parsed = self.reads(lambda: uitests.parse_results(log, ROOT))
        self.assertEqual(count, 0)
        self.assertEqual(parsed["bundles"], {"ReaderUITests.testA": "TextMouthiOSUITests",
                                             "BookTextEncodingTests.testC": "TextMouthiOSTests"})


class RunningTheScriptTests(unittest.TestCase):
    """main() with a stand-in for simctl and for xcodebuild, in a throwaway repository."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.out = self.root / "out"
        self.out.mkdir()
        (self.root / ".github").mkdir()
        (self.root / "TextMouthiOSUITests").mkdir()
        (self.root / "TextMouthiOSUITests" / "ReaderUITests.swift").write_text("final class ReaderUITests: TextMouthUITestCase {}\n")
        self.request({"full": True, "areas": ["all"]})
        (self.out / "ios-summary.txt").write_text("iOS build: PASSED\nErrors in the app: 0 in 0 files\n")
        # main() runs only on a GitHub runner, so these tests stand in for one.
        runner = mock.patch.dict(os.environ, {"GITHUB_ACTIONS": "true"})
        runner.start()
        self.addCleanup(runner.stop)

    def request(self, request):
        """Writes the request file the script reads."""
        (self.root / ".github" / "test-request.json").write_text(json.dumps(request))

    def run_main(self, script="print('** TEST SUCCEEDED **')", ready=("UDID", "iPhone 17, iOS 27.2.1 (UDID)"), arguments=()):
        """Runs main with the simulator ready (or failing, when `ready` is an exception) and the tests replaced by
        `script` (Python source); returns (status, the summary text, the printed text)."""
        fake = [sys.executable, "-c", script]
        printed = io.StringIO()
        simulator = mock.Mock(side_effect=ready) if isinstance(ready, Exception) else mock.Mock(return_value=ready)
        # No real simctl ever runs here: the failure path lists the booted devices through it.
        with mock.patch.object(uitests, "ROOT", self.root), mock.patch.object(uitests, "ready_simulator", simulator), \
                mock.patch.object(uitests, "simctl", return_value=mock.Mock(stdout="== Devices ==\n")), \
                mock.patch.object(uitests, "test_command", return_value=fake), contextlib.redirect_stdout(printed):
            status = uitests.main(["--out", "out", *arguments])
        return status, (self.out / "ios-ui-summary.txt").read_text(), printed.getvalue()

    def test_only_githubs_own_mark_counts_as_a_runner(self):
        self.assertTrue(uitests.on_github_runner({"GITHUB_ACTIONS": "true"}))
        for environment in ({}, {"GITHUB_ACTIONS": ""}, {"GITHUB_ACTIONS": "false"}, {"GITHUB_ACTIONS": "TRUE"},
                            {"GITHUB_ACTIONS": "1"}, {"CI": "true"}):
            self.assertFalse(uitests.on_github_runner(environment), environment)

    def test_candidate_units_run_in_release_and_require_every_compiled_method(self):
        """One Debug-only method is absent by design. Removing the other would otherwise give a false pass."""
        units = self.root / "TextMouthiOSTests"
        units.mkdir()
        (units / "Item.swift").write_text("final class ItemTests: XCTestCase {\n    func testBook() {}\n"
                                          "    #if DEBUG\n    func testProbe() {}\n    #endif\n}\n")
        self.request({"candidate": "unit"})
        passed = "Test Case '-[TextMouthiOSTests.ItemTests testBook]' passed (0.1 seconds).\n** TEST EXECUTE SUCCEEDED **"
        status, summary, output = self.run_main(f"print({passed!r})")
        self.assertEqual(status, 0, summary)
        self.assertIn("-configuration Release", output)
        self.assertIn("Unit tests (TextMouthiOSTests): 1 ran", summary)
        self.assertIn("Interface tests (TextMouthiOSUITests): not asked", summary)
        status, summary, _ = self.run_main()
        self.assertEqual(status, 1, summary)
        self.assertIn("FAILED", summary)

    def test_anywhere_but_a_github_runner_it_refuses_before_reading_writing_or_starting_anything(self):
        # The development Mac stays quiet: run there, the tests would boot a simulator and press Play aloud (the check
        # of b374793e). The output folder is a new one, so that making it would show.
        for value in (None, "false"):
            with self.subTest(GITHUB_ACTIONS=value):
                environment = {key: text for key, text in os.environ.items() if key != "GITHUB_ACTIONS"}
                if value is not None:
                    environment["GITHUB_ACTIONS"] = value
                said = io.StringIO()
                with mock.patch.dict(os.environ, environment, clear=True), mock.patch.object(uitests, "ROOT", self.root), \
                        mock.patch.object(uitests, "ready_simulator", side_effect=AssertionError("no simulator may start")), \
                        mock.patch.object(uitests, "run_tests", side_effect=AssertionError("no test may run")), \
                        contextlib.redirect_stderr(said), contextlib.redirect_stdout(io.StringIO()):
                    status = uitests.main(["--out", "fresh"])
                self.assertEqual(status, 2)
                self.assertIn("runs only on a GitHub Actions runner", said.getvalue())
                self.assertFalse((self.root / "fresh").exists(), "no folder or file is written")

    def test_only_a_request_that_asks_for_the_voiceover_probe_hands_its_variable_to_the_test_run(self):
        # The test command stands in for xcodebuild and prints what the real environment handed it.
        script = ("import os; print('VOICEOVER_PROBE=' + os.environ.get('TEST_RUNNER_TEXTMOUTH_VOICEOVER_PROBE', 'absent')); "
                  "print('** TEST SUCCEEDED **')")
        for request, expected in (({"full": True, "areas": ["all"], "voiceover_probe": True}, "VOICEOVER_PROBE=1"),
                                  ({"full": True, "areas": ["all"]}, "VOICEOVER_PROBE=absent"),
                                  ({"full": True, "areas": ["all"], "voiceover_probe": "true"}, "VOICEOVER_PROBE=absent")):
            with self.subTest(request=request):
                self.request(request)
                self.run_main(script)
                self.assertIn(expected, (self.out / "ios-ui.log").read_text())

    def test_the_log_says_when_the_simulator_booted_and_how_busy_the_runner_was(self):
        self.run_main()
        log = (self.out / "ios-ui.log").read_text()
        self.assertRegex(log, r"SIMULATOR_BOOT began=\S+Z done=\S+Z")
        self.assertRegex(log, r"RUNNER_LOAD after_boot 0\.0:\d+\.\d\d", "the load is read at once, as the run begins")

    def test_passing_tests_write_a_passing_summary_and_exit_0(self):
        script = ("print(\"Test Case '-[M.ReaderUITests testA]' passed (1.0 seconds).\"); print('** TEST SUCCEEDED **')")
        status, summary, printed = self.run_main(script)
        self.assertEqual(status, 0)
        self.assertTrue(summary.startswith("iOS UI tests: PASSED\nExecuted 1 tests, with 0 tests skipped and 0 failures"))
        self.assertIn("iOS UI tests: PASSED", printed)
        self.assertIn("TEST SUCCEEDED", (self.out / "ios-ui.log").read_text())

    def test_a_failed_test_is_named_in_the_summary_and_the_exit_status_is_1(self):
        script = ("import sys\nprint('/x/ReaderUITests.swift:9: error: -[M.ReaderUITests testA] : XCTAssertEqual failed')\n"
                  "print(\"Test Case '-[M.ReaderUITests testA]' failed (1.0 seconds).\")\nprint('** TEST FAILED **')\nsys.exit(65)")
        status, summary, _ = self.run_main(script)
        self.assertEqual(status, 1, "a failed interface test fails the iPhone job")
        self.assertTrue(summary.startswith("iOS UI tests: FAILED"))
        self.assertIn("FAILED ReaderUITests.testA (TextMouthiOSUITests) at /x/ReaderUITests.swift:9: XCTAssertEqual failed", summary)

    def test_a_flaky_hunts_summary_counts_every_try(self):
        # TL71: the request's test_iterations reaches the reading of the log, which no command in it is read for.
        self.request({"classes": ["ReaderUITests"], "test_iterations": 3})
        test = "Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' "
        lines = [f"{test}started (Iteration 1 of 3).", f"{test}passed (1.0 seconds).", f"{test}started (Iteration 2 of 3).",
                 "/x/ReaderUITests.swift:9: error: -[TextMouthiOSUITests.ReaderUITests testA] : XCTAssertEqual failed",
                 f"{test}failed (1.0 seconds).", f"{test}started (Iteration 3 of 3).", f"{test}passed (1.0 seconds).",
                 "** TEST FAILED **"]
        status, summary, _ = self.run_main(f"import sys\nprint({chr(10).join(lines)!r})\nsys.exit(65)")
        self.assertEqual(status, 1)
        self.assertIn("Executed 3 tests, with 0 tests skipped and 1 failures", summary)
        self.assertIn("Interface tests (TextMouthiOSUITests): 3 ran, 0 skipped, 1 failed\n", summary)
        self.assertIn("FAILED ReaderUITests.testA (TextMouthiOSUITests) at /x/ReaderUITests.swift:9: XCTAssertEqual failed\n",
                      summary)
        self.assertIn("ITERATIONS 1 tests ran up to 3 times each (3 tries, 1 failed); not retries\n", summary)

    def test_a_log_left_by_an_earlier_run_in_the_same_folder_is_not_read_as_this_runs(self):
        # An old run's failed case and banner must not become this run's results (review of 1f5f5f4a, finding 11).
        (self.out / "ios-ui.log").write_text("Test Case '-[M.ReaderUITests testOld]' failed (1.0 seconds).\n** TEST FAILED **\n")
        script = "print(\"Test Case '-[M.ReaderUITests testA]' passed (1.0 seconds).\"); print('** TEST EXECUTE SUCCEEDED **')"
        status, summary, _ = self.run_main(script)
        self.assertEqual(status, 0, summary)
        self.assertNotIn("testOld", summary)
        self.assertNotIn("testOld", (self.out / "ios-ui.log").read_text())

    def test_a_request_that_does_not_ask_writes_not_asked_and_starts_no_simulator(self):
        self.request({"full": False, "areas": ["feeds"], "classes": ["FooTests"]})
        status, summary, _ = self.run_main(ready=AssertionError("the simulator must not start"))
        self.assertEqual(status, 0)
        self.assertTrue(summary.startswith("iOS UI tests: NOT ASKED"))

    def test_a_missing_request_asks_for_nothing(self):
        (self.root / ".github" / "test-request.json").unlink()
        status, summary, _ = self.run_main(ready=AssertionError("the simulator must not start"))
        self.assertEqual((status, summary.splitlines()[0]), (0, "iOS UI tests: NOT ASKED"))

    def test_a_build_that_did_not_pass_leaves_nothing_to_run_and_does_not_fail_the_job(self):
        (self.out / "ios-summary.txt").write_text("iOS build: FAILED\nErrors in the app: 2 in 1 files\n")
        status, summary, _ = self.run_main(ready=AssertionError("the simulator must not start"))
        self.assertEqual(status, 0, "the build's failure is the build's result, not this one's")
        self.assertTrue(summary.startswith("iOS UI tests: NOT RUN\nReason: the iPhone build did not pass"))

    def test_a_simctl_call_that_runs_out_its_limit_says_what_it_had_printed(self):
        import subprocess
        expired = subprocess.TimeoutExpired(["simctl"], 1, output=b"Monitoring boot status for iPhone 17.\nStatus=Waiting on BackBoard\n")
        with mock.patch.object(uitests.subprocess, "run", side_effect=expired):
            with self.assertRaises(uitests.SimulatorFailure) as caught:
                uitests.simctl("bootstatus", "U", timeout=1)
        self.assertIn("did not finish in 1 seconds; it had printed: Monitoring boot status", str(caught.exception))
        self.assertIn("Waiting on BackBoard", str(caught.exception))
        silent = subprocess.TimeoutExpired(["simctl"], 1)
        with mock.patch.object(uitests.subprocess, "run", side_effect=silent):
            with self.assertRaises(uitests.SimulatorFailure) as caught:
                uitests.simctl("bootstatus", "U", timeout=1)
        self.assertIn("it had printed nothing", str(caught.exception))

    def test_a_simulator_that_cannot_be_made_ready_fails_the_run_and_says_why(self):
        status, summary, _ = self.run_main(ready=uitests.SimulatorFailure("the runner has no iOS simulator runtime"))
        self.assertEqual(status, 1)
        self.assertEqual(summary.splitlines()[0], "iOS UI tests: FAILED")
        self.assertEqual(summary.splitlines()[1],
                         "Reason: the simulator could not be made ready: the runner has no iOS simulator runtime: no test was run")
        self.assertIn("simulator set-up failed", (self.out / "ios-ui.log").read_text())

    def test_tests_that_outlive_their_limit_are_stopped_and_fail(self):
        status, summary, _ = self.run_main("import time; time.sleep(60)", arguments=("--limit-minutes", "0.01"))
        self.assertEqual(status, 1)
        self.assertIn("Reason: the run was cut off at its time limit", summary)

    def test_a_set_up_that_leaves_the_step_too_little_time_fails_at_once_and_says_so(self):
        with mock.patch.object(uitests, "STEP_BUDGET_MINUTES", 3):
            status, summary, _ = self.run_main()
        self.assertEqual(status, 1)
        self.assertIn("Reason: the simulator's set-up took", summary)
        self.assertIn("for the tests", summary)

    def test_the_tests_limit_is_what_the_step_has_left_after_the_set_up_and_never_more_than_asked(self):
        # With the simulator's first minutes already behind it (no wait), the limits are what they were before the wait.
        seen = []
        with mock.patch.object(uitests, "run_tests", lambda command, log, limit, request=None: seen.append(limit) or (0, False)), \
                mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                mock.patch.object(uitests, "SETTLE_MINUTES", 0), \
                mock.patch.object(uitests, "ROOT", self.root), contextlib.redirect_stdout(io.StringIO()):
            uitests.main(["--out", "out"])
            with mock.patch.object(uitests, "STEP_BUDGET_MINUTES", 20):
                uitests.main(["--out", "out"])
        self.assertEqual(seen[0], uitests.DEFAULT_LIMIT_MINUTES, "a step with room gives the whole asked limit")
        self.assertAlmostEqual(seen[1], 20 - uitests.KILL_GRACE_SECONDS / 60, delta=0.1)

    def test_the_wait_comes_out_of_the_step_and_stops_where_the_interface_runs_time_begins(self):
        # A step of 20 minutes, the boot a moment ago: the wait takes all but the interface run's time, which is its limit.
        seen, waits = [], []
        with mock.patch.object(uitests, "run_tests", lambda command, log, limit, request=None: seen.append(limit) or (0, False)), \
                mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                mock.patch.object(uitests, "wait_until_calm", wait_to_the_limit(waits.append)), \
                mock.patch.object(uitests, "STEP_BUDGET_MINUTES", 20), \
                mock.patch.object(uitests, "ROOT", self.root), contextlib.redirect_stdout(io.StringIO()):
            uitests.main(["--out", "out"])
        need = uitests.interface_need_seconds(["ReaderUITests"], self.root)
        left = 20 * 60 - uitests.KILL_GRACE_SECONDS
        self.assertAlmostEqual(waits[0], left - need, delta=5)
        self.assertAlmostEqual(seen[0], need / 60, delta=0.1)

    def test_a_run_that_repeats_its_tests_is_left_the_time_of_every_repeat(self):
        """Reckoned once, the wait for a calm simulator took the time of the later repeats (TL133)."""
        needs = []
        for more in ({}, {"test_iterations": 4}):
            self.request({"ios_ui_classes": ["ReaderUITests"], **more})
            with mock.patch.object(uitests, "run_tests", return_value=(0, False)), \
                    mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                    mock.patch.object(uitests, "wait_until_calm", wait_to_the_limit(lambda seconds: None)), \
                    mock.patch.object(uitests, "settle_limit", side_effect=lambda *given, **_: needs.append(given[3]) or uitests.SettleLimit(0.0, "")), \
                    mock.patch.object(uitests, "ROOT", self.root), contextlib.redirect_stdout(io.StringIO()):
                uitests.main(["--out", "out"])
        self.assertEqual(needs, [uitests.interface_need_seconds(["ReaderUITests"], self.root, count) for count in (1, 4)])

    def test_a_calm_simulator_ends_the_wait_and_the_log_says_so(self):
        # The wait is asked for with the floor's rest and the longest wait's, and what it gives back is what the log says.
        asked = []

        def calm(limit_seconds, floor_seconds=0.0):
            """A wait of four minutes that a calm simulator ended."""
            asked.append((limit_seconds, floor_seconds))
            return uitests.Settled(240.0, True, 9.5)

        with mock.patch.object(uitests, "run_tests", return_value=(0, False)), \
                mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                mock.patch.object(uitests, "wait_until_calm", calm), \
                mock.patch.object(uitests, "ROOT", self.root), contextlib.redirect_stdout(io.StringIO()):
            uitests.main(["--out", "out"])
        # The boot was a moment ago, so both run from now.
        [(limit, floor)] = asked
        self.assertAlmostEqual(limit, uitests.SETTLE_MINUTES * 60, delta=5)
        self.assertAlmostEqual(floor, uitests.CALM_FLOOR_MINUTES * 60, delta=5)
        self.assertRegex((self.out / "ios-ui.log").read_text(), r"SETTLE waited 4\.0 minutes: the simulator was calm .*9\.5\)")

    def test_the_services_no_test_uses_are_off_unless_the_request_asks_for_all_and_the_log_says_which(self):
        for request, off in (({"full": True}, True), ({"full": True, "ios_services": "all"}, False)):
            with self.subTest(request=request):
                self.request(request)
                asked = []
                with mock.patch.object(uitests, "run_tests", return_value=(0, False)), \
                        mock.patch.object(uitests, "ready_simulator", lambda log, quiet: asked.append(quiet) or ("U", "sim")), \
                        mock.patch.object(uitests, "ROOT", self.root), contextlib.redirect_stdout(io.StringIO()):
                    uitests.main(["--out", "out"])
                self.assertEqual(asked, [off])
                log = (self.out / "ios-ui.log").read_text()
                # Asked once, after the wait, when launchd answers.
                self.assertEqual(re.findall(r"^QUIET_SERVICES (.*)$", log, re.M), [f"asked, quiet {off}"])
                self.assertLess(log.index("SETTLE waited"), log.index("QUIET_SERVICES"))

    def test_a_job_whose_tests_wait_for_nothing_says_that_the_services_are_not_checked(self):
        self.add_unit_tests()
        self.request({"classes": ["IOSRuntimeTests"]})
        with mock.patch.object(uitests, "run_tests", return_value=(0, False)), \
                mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                mock.patch.object(uitests, "ROOT", self.root), contextlib.redirect_stdout(io.StringIO()):
            uitests.main(["--out", "out"])
        log = (self.out / "ios-ui.log").read_text()
        self.assertEqual(re.findall(r"^QUIET_SERVICES (.*)$", log, re.M),
                         ["NOT CHECKED: no test of this job waits for a calm simulator"])

    def test_the_time_the_services_check_takes_comes_out_of_the_late_runs(self):
        limits = []

        def slow_check(udid, simctl, quiet):
            """A check that takes 30 seconds, by the clock main reads."""
            clock[0] += 30
            return "NOT CHECKED: no answer"

        def run(command, log, limit, request):
            """A run of tests that only notes the limit it was given."""
            limits.append(limit)
            return 0, False

        for seconds in (0, 30):
            clock = [1000.0]
            fake = types.SimpleNamespace(monotonic=lambda: clock[0], time=lambda: clock[0], sleep=lambda seconds: None,
                                         strftime=time.strftime, gmtime=time.gmtime)
            with mock.patch.object(uitests, "time", fake), mock.patch.object(uitests, "STEP_BUDGET_MINUTES", 30), \
                    mock.patch.object(uitests, "wait_until_calm", lambda limit, floor: uitests.Settled(0.0, True, 5.0)), \
                    mock.patch.object(uitests.quiet_simulator, "check", slow_check if seconds else lambda *a: "checked"), \
                    mock.patch.object(uitests, "run_tests", run), \
                    mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                    mock.patch.object(uitests, "ROOT", self.root), contextlib.redirect_stdout(io.StringIO()):
                uitests.main(["--out", "out"])
        self.assertAlmostEqual((limits[0] - limits[-1]) * 60, 30, delta=0.01)

    def test_the_log_says_what_kept_the_runner_busy_before_the_wait_and_after_one_without_a_calm_simulator(self):
        for calm, lines in ((True, 1), (False, 2)):
            with self.subTest(calm=calm), \
                    mock.patch.object(uitests, "wait_until_calm", lambda limit, floor: uitests.Settled(limit, calm, 9.0)), \
                    mock.patch.object(uitests, "run_tests", return_value=(0, False)), \
                    mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                    mock.patch.object(uitests, "ROOT", self.root), contextlib.redirect_stdout(io.StringIO()):
                uitests.main(["--out", "out"])
                found = re.findall(r"^BUSIEST [\d.]+ minutes after the boot: nothing 0 %$", (self.out / "ios-ui.log").read_text(), re.M)
                self.assertEqual(len(found), lines)

    def test_a_slow_unit_run_leaves_the_interface_run_what_the_step_has_left(self):
        # Train 1201-0948's first job: a unit run of 14.5 minutes on a runner the simulator kept busy left the interface
        # run 20.5 minutes (one 35-minute limit for both runs) of the 28.6 the step still had, and its last test was cut
        # off. Each run has its own limit, so the interface run gets the step's rest. A clock of its own stands in for the
        # script's, which the unit run moves on by 14.5 minutes and the wait by its length.
        self.add_unit_tests()
        clock = [1000.0]
        limits = []

        def run(command, log, limit, request=None):
            limits.append((command, limit))
            if "-only-testing:TextMouthiOSTests" in command:
                clock[0] += 14.5 * 60
            return 0, False

        def wait(seconds):
            clock[0] += seconds

        real = uitests.time
        fake = types.SimpleNamespace(monotonic=lambda: clock[0], time=lambda: clock[0], sleep=lambda seconds: None,
                                     strftime=real.strftime, gmtime=real.gmtime)
        with mock.patch.object(uitests, "run_tests", run), \
                mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                mock.patch.object(uitests, "wait_until_calm", wait_to_the_limit(wait)), \
                mock.patch.object(uitests, "time", fake), \
                mock.patch.object(uitests, "ROOT", self.root), contextlib.redirect_stdout(io.StringIO()):
            uitests.main(["--out", "out"])
        (unit_command, unit_limit), (interface_command, interface_limit) = limits
        self.assertIn("-only-testing:TextMouthiOSTests", unit_command)
        self.assertIn("-only-testing:TextMouthiOSUITests", interface_command)
        self.assertEqual(unit_limit, uitests.DEFAULT_LIMIT_MINUTES, "the unit run's own limit, the step having room")
        # The boot took no time on this clock, so the interface run begins SETTLE_MINUTES into the step and has the rest.
        rest = uitests.STEP_BUDGET_MINUTES - uitests.SETTLE_MINUTES - uitests.KILL_GRACE_SECONDS / 60
        self.assertAlmostEqual(interface_limit, min(uitests.DEFAULT_LIMIT_MINUTES, rest), delta=0.01)
        self.assertGreater(interface_limit, uitests.DEFAULT_LIMIT_MINUTES - 14.5, "the unit run took none of it")

    def add_unit_tests(self):
        """Gives the throwaway repository a unit test folder with one class of two tests."""
        (self.root / "TextMouthiOSTests").mkdir()
        (self.root / "TextMouthiOSTests" / "IOSRuntimeTests.swift").write_text(
            "final class IOSRuntimeTests: XCTestCase {\n    func testA() {}\n    func testB() {}\n}\n")

    # Two unit tests and one interface test, passing, as the fake xcodebuild prints them.
    BOTH_PASS = ("print(\"Test Case '-[TextMouthiOSTests.IOSRuntimeTests testA]' passed (0.1 seconds).\"); "
                 "print(\"Test Case '-[TextMouthiOSTests.IOSRuntimeTests testB]' passed (0.1 seconds).\"); "
                 "print(\"Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' passed (1.0 seconds).\"); "
                 "print('** TEST EXECUTE SUCCEEDED **')")

    def test_a_full_suite_runs_the_unit_bundle_then_waits_then_runs_the_interface_bundle_and_counts_each(self):
        # The unit tests run in the simulator's first minutes, and the interface tests wait for them to pass (SETTLE).
        self.add_unit_tests()
        events = []
        real = uitests.test_command

        def spy(udid, derived, bundle, classes, iterations=1, bundles=uitests.BUNDLES):
            """Records each command made, with its result bundle, and builds the real command."""
            events.append(("run", real(udid, derived, bundle, classes, iterations, bundles), Path(bundle).name))
            return [sys.executable, "-c", self.BOTH_PASS]

        with mock.patch.object(uitests, "ROOT", self.root), mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                mock.patch.object(uitests, "test_command", spy), \
                mock.patch.object(uitests, "wait_until_calm", wait_to_the_limit(lambda seconds: events.append(("settle", seconds)))), \
                contextlib.redirect_stdout(io.StringIO()):
            status = uitests.main(["--out", "out"])
        summary = (self.out / "ios-ui-summary.txt").read_text()
        self.assertEqual(status, 0, summary)
        self.assertEqual([event[0] for event in events], ["run", "settle", "run"])
        unit, settle, interface = events
        self.assertEqual([a for a in unit[1] if a.startswith("-only-testing")], ["-only-testing:TextMouthiOSTests"])
        self.assertEqual(unit[2], "ios-unit-result.xcresult")
        self.assertEqual([a for a in interface[1] if a.startswith("-only-testing")], ["-only-testing:TextMouthiOSUITests"])
        self.assertEqual(interface[2], "ios-ui-result.xcresult", "the bundle the workflow uploads holds the interface tests")
        # The boot was a moment ago: the wait runs to SETTLE_MINUTES after it, since the step leaves the room.
        self.assertGreater(settle[1], (uitests.SETTLE_MINUTES - 1) * 60)
        self.assertLessEqual(settle[1], uitests.SETTLE_MINUTES * 60)
        self.assertRegex((self.out / "ios-ui.log").read_text(), r"SETTLE waited 2\d\.\d minutes: 23 minutes after the boot is "
                         r"the longest wait \(the load was 80\.0\); the late run \(interface")
        self.assertIn("Executed 3 tests", summary)
        self.assertIn("Unit tests (TextMouthiOSTests): 2 ran, 0 skipped, 0 failed", summary)
        self.assertIn("Interface tests (TextMouthiOSUITests): 1 ran, 0 skipped, 0 failed", summary)

    def test_a_failed_unit_test_turns_the_job_red_and_is_named_with_its_bundle(self):
        self.add_unit_tests()
        script = (self.BOTH_PASS.replace("testB]' passed", "testB]' failed").replace("SUCCEEDED", "FAILED")
                  + "; import sys; sys.exit(65)")
        status, summary, _ = self.run_main(script)
        self.assertEqual(status, 1, "a failed unit test fails the iPhone job")
        self.assertIn("FAILED IOSRuntimeTests.testB (TextMouthiOSTests) at (no location): failed", summary)
        self.assertIn("Unit tests (TextMouthiOSTests): 2 ran, 0 skipped, 1 failed", summary)
        self.assertIn("Interface tests (TextMouthiOSUITests): 1 ran, 0 skipped, 0 failed", summary)

    def test_a_unit_test_that_never_reported_turns_the_job_red_though_xcodebuild_succeeded(self):
        self.add_unit_tests()
        script = "\n".join(part for part in self.BOTH_PASS.split("; ") if "testB" not in part)
        status, summary, _ = self.run_main(script)
        self.assertEqual(status, 1)
        self.assertIn("Reason: 1 unit tests (TextMouthiOSTests) results came back, and the classes asked for hold 2", summary)

    def test_a_request_naming_only_a_unit_class_runs_that_class_and_no_interface_test(self):
        self.add_unit_tests()
        self.request({"classes": ["IOSRuntimeTests"]})
        seen = []
        real = uitests.test_command

        def spy(udid, derived, bundle, classes, iterations=1, bundles=uitests.BUNDLES):
            """Records the classes the command is made for, and builds the real command."""
            seen.append(real(udid, derived, bundle, classes, iterations, bundles))
            return [sys.executable, "-c", self.BOTH_PASS.split("; ")[0] + "; " + self.BOTH_PASS.split("; ")[1] + "; print('** TEST EXECUTE SUCCEEDED **')"]

        with mock.patch.object(uitests, "ROOT", self.root), mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                mock.patch.object(uitests, "test_command", spy), contextlib.redirect_stdout(io.StringIO()):
            status = uitests.main(["--out", "out"])
        summary = (self.out / "ios-ui-summary.txt").read_text()
        self.assertEqual(status, 0, summary)
        self.assertEqual([a for a in seen[0] if a.startswith("-only-testing")], ["-only-testing:TextMouthiOSTests/IOSRuntimeTests"])
        self.assertIn("Interface tests (TextMouthiOSUITests): not asked", summary)
        self.assertIn("Unit tests (TextMouthiOSTests): 2 ran, 0 skipped, 0 failed", summary)

    def test_a_request_naming_classes_runs_only_those(self):
        (self.root / "TextMouthiOSUITests" / "Other.swift").write_text("final class SearchUITests: TextMouthUITestCase {}\n")
        self.request({"classes": ["SearchUITests"]})
        seen = []
        real = uitests.test_command

        def spy(udid, derived, bundle, classes, iterations=1, bundles=uitests.BUNDLES):
            """Records the classes the command is made for."""
            seen.append(classes)
            return real(udid, derived, bundle, classes, iterations, bundles)

        with mock.patch.object(uitests, "test_command", spy), mock.patch.object(uitests, "run_tests", return_value=(0, False)):
            fake = io.StringIO()
            with mock.patch.object(uitests, "ROOT", self.root), mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                    contextlib.redirect_stdout(fake):
                uitests.main(["--out", "out"])
        self.assertEqual(seen, [["SearchUITests"]])


class TheTwoRunsTests(unittest.TestCase):
    """main() with both bundles, or the unit bundle alone: who waits, and the verdict of two runs. It borrows the throwaway
    repository of RunningTheScriptTests without inheriting its tests."""

    request = RunningTheScriptTests.request
    add_unit_tests = RunningTheScriptTests.add_unit_tests
    UNIT_RUN_FAILS = ("import sys; "
                      "print(\"Test Case '-[TextMouthiOSTests.IOSRuntimeTests testA]' failed (0.1 seconds).\"); "
                      "print(\"Test Case '-[TextMouthiOSTests.IOSRuntimeTests testB]' passed (0.1 seconds).\"); sys.exit(65)")
    INTERFACE_RUN_PASSES = ("print(\"Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' passed (1.0 seconds).\"); "
                            "print('** TEST EXECUTE SUCCEEDED **')")

    def setUp(self):
        RunningTheScriptTests.setUp(self)
        self.add_unit_tests()

    def run_with(self, commands):
        """Runs main with the fake xcodebuild runs `commands` (Python sources, in order); returns (status, summary, waits)."""
        made = iter([sys.executable, "-c", source] for source in commands)
        waits = []
        with mock.patch.object(uitests, "ROOT", self.root), mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                mock.patch.object(uitests, "test_command", side_effect=lambda *args, **kwargs: next(made)), \
                mock.patch.object(uitests, "wait_until_calm", wait_to_the_limit(waits.append)), contextlib.redirect_stdout(io.StringIO()):
            status = uitests.main(["--out", "out"])
        return status, (self.out / "ios-ui-summary.txt").read_text(), waits

    def test_a_unit_only_request_runs_once_and_does_not_wait(self):
        self.request({"classes": ["IOSRuntimeTests"]})
        status, summary, waits = self.run_with([RunningTheScriptTests.BOTH_PASS])
        self.assertEqual(status, 0, summary)
        self.assertEqual(waits, [], "the unit tests need nothing of the simulator's first minutes")
        self.assertNotIn("SETTLE", (self.out / "ios-ui.log").read_text())

    def test_a_failed_unit_run_fails_the_job_though_the_interface_run_passes(self):
        status, summary, waits = self.run_with([self.UNIT_RUN_FAILS, self.INTERFACE_RUN_PASSES])
        self.assertEqual(status, 1)
        self.assertTrue(summary.startswith("iOS UI tests: FAILED"), summary)
        self.assertIn("FAILED IOSRuntimeTests.testA (TextMouthiOSTests)", summary)
        self.assertEqual(len(waits), 1, "the interface run still waited for the simulator's first minutes")

    def test_a_test_past_its_allowance_fails_the_job_and_is_named_though_it_printed_passed(self):
        """TL38, the first attempt of job 2 of 4 of run 46696909334: the summary said "0 failed", and only the status gave
        the job its red."""
        self.request({"classes": ["IOSRuntimeTests"]})
        timed_out = ("import sys; "
                     "print(\"Test Case '-[TextMouthiOSTests.IOSRuntimeTests testA]' started.\"); "
                     "print(\"Test Case '-[TextMouthiOSTests.IOSRuntimeTests testA]' exceeded execution time allowance of 5 "
                     "minutes. The test may have hung.\"); "
                     "print(\"Test Case '-[TextMouthiOSTests.IOSRuntimeTests testA]' passed (397.988 seconds).\"); "
                     "print(\"Test Case '-[TextMouthiOSTests.IOSRuntimeTests testB]' passed (0.1 seconds).\"); "
                     "print('Failing tests:'); print('\\tIOSRuntimeTests.testA()'); print(''); "
                     "print('** TEST EXECUTE FAILED **'); sys.exit(65)")
        status, summary, _ = self.run_with([timed_out])
        self.assertEqual(status, 1)
        self.assertIn("Unit tests (TextMouthiOSTests): 2 ran, 0 skipped, 1 failed", summary)
        self.assertIn("FAILED IOSRuntimeTests.testA (TextMouthiOSTests) at (no location): exceeded execution time allowance "
                      "of 5 minutes", summary)
        self.assertIn("Reason: 1 test(s) failed", summary)

    def test_a_voice_test_runs_after_the_wait_and_the_other_unit_tests_before_it(self):
        """TL38: a unit test that writes with the system's voices (its file is in SPEECH_WRITE_FILES) waits with the
        interface tests for the simulator's first minutes, and the other unit tests do not."""
        (self.root / "TextMouthiOSTests" / "SpeechRenderCompletenessTests.swift").write_text(
            "final class SpeechRenderCompletenessTests: XCTestCase {\n    func testA() {}\n}\n")
        self.request({"classes": ["IOSRuntimeTests", "SpeechRenderCompletenessTests"]})
        events = []
        made = iter([[sys.executable, "-c", RunningTheScriptTests.BOTH_PASS.split("; ")[0] + "; "
                      + RunningTheScriptTests.BOTH_PASS.split("; ")[1] + "; print('** TEST EXECUTE SUCCEEDED **')"],
                     [sys.executable, "-c", "print(\"Test Case '-[TextMouthiOSTests.SpeechRenderCompletenessTests testA]' "
                      "passed (1.0 seconds).\"); print('** TEST EXECUTE SUCCEEDED **')"]])

        def spy(udid, derived, bundle, classes, iterations=1, bundles=uitests.BUNDLES):
            """Records the run's classes and result bundle, and hands out the next fake run."""
            events.append(("run", list(classes), Path(bundle).name))
            return next(made)

        with mock.patch.object(uitests, "ROOT", self.root), mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                mock.patch.object(uitests, "test_command", spy), \
                mock.patch.object(uitests, "wait_until_calm", wait_to_the_limit(lambda seconds: events.append(("settle", seconds)))), \
                contextlib.redirect_stdout(io.StringIO()):
            status = uitests.main(["--out", "out"])
        summary = (self.out / "ios-ui-summary.txt").read_text()
        self.assertEqual(status, 0, summary)
        self.assertEqual([event[0] for event in events], ["run", "settle", "run"])
        self.assertEqual(events[0][1:], (["IOSRuntimeTests"], "ios-unit-result.xcresult"))
        self.assertEqual(events[2][1:], (["SpeechRenderCompletenessTests"], "ios-ui-result.xcresult"))
        self.assertIn("Unit tests (TextMouthiOSTests): 3 ran, 0 skipped, 0 failed", summary)


class ShardedRunTests(unittest.TestCase):
    """With --shard I --of N the job runs only its slice of the asked classes (the iPhone work split over several jobs).
    It borrows the throwaway repository of RunningTheScriptTests without inheriting its tests."""

    request = RunningTheScriptTests.request

    def setUp(self):
        RunningTheScriptTests.setUp(self)
        # A second interface class, with 3 tests against ReaderUITests' 1 (a test method each), so the slices differ.
        (self.root / "TextMouthiOSUITests" / "Reader.swift").write_text(
            "final class ReaderUITests: TextMouthUITestCase {\n    func testA() {}\n}\n")
        (self.root / "TextMouthiOSUITests" / "Search.swift").write_text(
            "final class SearchUITests: TextMouthUITestCase {\n    func testA() {}\n    func testB() {}\n    func testC() {}\n}\n")

    def classes_run_by(self, *arguments):
        """The classes the test command was made for when main runs with `arguments`; also returns the summary."""
        seen = []
        real = uitests.test_command

        def spy(udid, derived, bundle, classes, iterations=1, bundles=uitests.BUNDLES):
            """Records the classes the command is made for."""
            seen.append(classes)
            return real(udid, derived, bundle, classes, iterations, bundles)

        with mock.patch.object(uitests, "test_command", spy), mock.patch.object(uitests, "run_tests", return_value=(0, False)), \
                mock.patch.object(uitests, "ROOT", self.root), mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                contextlib.redirect_stdout(io.StringIO()):
            uitests.main(["--out", "out", *arguments])
        return seen, (self.out / "ios-ui-summary.txt").read_text()

    def test_the_slices_of_the_jobs_add_up_to_every_class_once(self):
        first, _ = self.classes_run_by("--shard", "1", "--of", "2")
        second, _ = self.classes_run_by("--shard", "2", "--of", "2")
        self.assertEqual(sorted(first[0] + second[0]), ["ReaderUITests", "SearchUITests"])
        self.assertEqual(len(first[0]), 1, "each job is dealt one of the two")

    def test_a_job_with_a_slice_names_its_classes_even_when_the_slice_is_every_class(self):
        # Two jobs of one class each: neither runs "both whole bundles" (which would run the other job's class too).
        seen, summary = self.classes_run_by("--shard", "1", "--of", "2")
        self.assertTrue(seen[0], "a sharded job always names its classes")
        self.assertIn("Shard: 1 of 2", summary)

    def test_the_sources_are_read_once_and_before_the_simulator_boots(self):
        # A simulator that has just booted leaves the runner no time: read after it, they cost a job 65 to 90 seconds (TL93).
        RunningTheScriptTests.add_unit_tests(self)
        events, runs = [], {}
        real = uitests.ios_ui_tests._counts_of

        def counts_of(files, base, *, release=False):
            """Notes a reading of Swift files."""
            files = list(files)
            events.append(("read", tuple(sorted(path.name for path in files)), base))
            return real(files, base, release=release)

        with mock.patch.object(uitests, "ROOT", self.root), mock.patch.object(uitests.ios_ui_tests, "_counts_of", counts_of), \
                mock.patch.object(uitests, "ready_simulator", lambda log, quiet: events.append("boot") or ("U", "sim")), \
                mock.patch.object(uitests, "run_tests", lambda *_, **__: events.append("tests") or (0, False)), \
                contextlib.redirect_stdout(io.StringIO()):
            for shard in ("1", "2"):
                events.clear()
                uitests.main(["--out", "out", "--shard", shard, "--of", "2"])
                boot = events.index("boot")
                runs[shard] = events[boot + 1:]
                self.assertEqual(len(events[:boot]), len(set(events[:boot])), "nothing is read twice before the boot")
                self.assertIn(("read", ("IOSRuntimeTests.swift",), uitests.ios_ui_tests.UNIT_BASE), events[:boot])
        # One job has the unit class and an interface class, a run for each; the other has an interface class alone.
        self.assertEqual(sorted(runs.values()), [["tests"], ["tests", "tests"]], "and nothing at all once the simulator is up")

    def test_a_job_dealt_no_class_runs_nothing_and_says_not_asked(self):
        # Three jobs for two classes: the third is dealt nothing; no simulator starts for it.
        seen, summary = self.classes_run_by("--shard", "3", "--of", "3")
        self.assertEqual(seen, [])
        self.assertTrue(summary.startswith("iOS UI tests: NOT ASKED"), summary)
        self.assertIn("shard 3 of 3 was dealt no iPhone test class", summary)

    def test_one_job_runs_everything_as_before(self):
        seen, summary = self.classes_run_by()
        self.assertEqual(seen, [[]], "no classes named: both whole bundles")
        self.assertNotIn("Shard:", summary)

    def test_a_shard_outside_the_count_is_refused(self):
        with mock.patch.object(uitests, "ROOT", self.root), contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(uitests.main(["--out", "out", "--shard", "3", "--of", "2"]), 2)


class TheSecondTryTests(unittest.TestCase):
    """The second try for SpringBoard's crash (TL49): which crash reports allow it, how its outcome is read, and main()
    running it. Reports go to a throwaway folder in place of the runner's own, and nothing waits for one. It borrows the
    throwaway repository of RunningTheScriptTests without inheriting its tests."""

    request = RunningTheScriptTests.request
    # TL49's report as the runner wrote it (SpringBoard-2026-12-06-151237.ips), cut to the fields the script reads: the
    # header's names, and the crashed thread's queue and its 20 frames, innermost first (it was thread 11 of the report).
    REPORT_NAME = "SpringBoard-2026-12-06-151237.ips"
    HEADER = {"app_name": "SpringBoard", "bundleID": "com.apple.springboard", "timestamp": "2026-12-06 15:12:37.00 +0000"}
    FRAMES = ["_os_log", "_os_log_impl", "?", "-[NSBundle bundleIdentifier]", "-[_NSProgressSubscriber startForCategory:]",
              "+[NSProgress _addSubscriberForCategory:usingPublishingHandler:]",
              "__69-[LSApplicationWorkspace installProgressForBundleID:makeSynchronous:]_block_invoke",
              "_dispatch_client_callout", "_dispatch_lane_barrier_sync_invoke_and_complete",
              "-[LSApplicationWorkspace installProgressForBundleID:makeSynchronous:]", "-[LSApplicationProxy installProgress]",
              "__68-[LSApplicationWorkspaceRemoteObserver applicationInstallsDidStart:]_block_invoke.634",
              "_dispatch_call_block_and_release", "_dispatch_client_callout", "_dispatch_lane_serial_drain",
              "_dispatch_lane_invoke", "_dispatch_root_queue_drain_deferred_wlh", "_dispatch_workloop_worker_thread",
              "_pthread_wqthread", "start_wqthread"]
    # XCTest's failure of a test that ran while SpringBoard crashed, and of one that failed on its own.
    CRASHED = "<unknown>:0: error: -[TextMouthiOSUITests.ReaderUITests {test}] : Critical process SpringBoard crashed in (null)"
    OWN_FAILURE = "/runner/ReaderUITests.swift:12: error: -[TextMouthiOSUITests.ReaderUITests {test}] : XCTAssertTrue failed"

    def setUp(self):
        RunningTheScriptTests.setUp(self)
        # The interface class has two tests, so the counts are checked as on the runner.
        (self.root / "TextMouthiOSUITests" / "ReaderUITests.swift").write_text(
            "final class ReaderUITests: TextMouthUITestCase {\n    func testA() {}\n    func testB() {}\n}\n")
        self.request({"classes": ["ReaderUITests"]})
        crashes = tempfile.TemporaryDirectory()
        self.addCleanup(crashes.cleanup)
        self.crashes = Path(crashes.name)
        patcher = mock.patch.object(uitests, "CRASH_REPORTS", self.crashes)
        patcher.start()
        self.addCleanup(patcher.stop)

    @classmethod
    def body(cls, queue="com.apple.launchservices.clientprogress", frames=None):
        """A report's body whose crashed thread, the second, serves `queue` in `frames` (TL49's by default)."""
        return {"captureTime": "2026-12-06 15:11:07.5464 +0000",
                "exception": {"type": "EXC_BAD_ACCESS", "signal": "SIGSEGV"}, "faultingThread": 1,
                "threads": [{"queue": "com.apple.main-thread", "frames": [{"symbol": "mach_msg2_trap"}]},
                            {"queue": queue, "frames": [{"symbol": symbol} for symbol in (cls.FRAMES if frames is None else frames)]}]}

    def write_report(self, name=REPORT_NAME, header=None, body=None, text=None):
        """Writes a crash report into the throwaway crash folder, as the runner would; returns its path."""
        path = self.crashes / name
        path.write_text(text if text is not None else json.dumps(header or self.HEADER) + "\n" + json.dumps(body or self.body()))
        return path

    def log_of(self, *lines):
        """A log of the given lines, each test of ReaderUITests named by its method."""
        return "\n".join(lines) + "\n"

    @staticmethod
    def case(test, outcome):
        """A test process's result line for ReaderUITests' `test`."""
        return f"Test Case '-[TextMouthiOSUITests.ReaderUITests {test}]' {outcome} (1.0 seconds)."

    def crashing_run(self, report=None, b_fails=False):
        """A fake first run in which SpringBoard crashes during testA: `report` is touched, as a report the runner writes
        during the run (after the job began), and XCTest fails testA with its words. testB passes, or fails on its own."""
        lines = [f"Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' started.", self.CRASHED.format(test="testA"),
                 self.case("testA", "failed"), f"Test Case '-[TextMouthiOSUITests.ReaderUITests testB]' started."]
        lines += [self.OWN_FAILURE.format(test="testB"), self.case("testB", "failed")] if b_fails else [self.case("testB", "passed")]
        lines += ["Failing tests:", "\tReaderUITests.testA()", *(["\tReaderUITests.testB()"] if b_fails else []), "",
                  "** TEST EXECUTE FAILED **"]
        touch = f"os.utime({str(report)!r}); " if report else ""
        return f"import os, sys; {touch}print({chr(10).join(lines)!r}); sys.exit(65)"

    # The second try of testA, passing, or failing on its own.
    PASSES_AGAIN = ("print(\"Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' started.\"); "
                    "print(\"Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' passed (40.0 seconds).\"); "
                    "print('** TEST EXECUTE SUCCEEDED **')")

    def fails_again(self):
        """A fake second try in which testA fails on its own."""
        lines = [self.OWN_FAILURE.format(test="testA"), self.case("testA", "failed"), "Failing tests:",
                 "\tReaderUITests.testA()", "", "** TEST EXECUTE FAILED **"]
        return f"import sys; print({chr(10).join(lines)!r}); sys.exit(65)"

    def run_with(self, scripts):
        """Runs main with the fake xcodebuild runs `scripts` (Python sources, in order: a run asked for beyond them stops
        the test); returns (the exit status, the summary, the log, each run's (classes named, result bundle's name))."""
        made = iter([sys.executable, "-c", source] for source in scripts)
        runs = []

        def command(udid, derived_data, result_bundle, classes, iterations=1, bundles=uitests.BUNDLES):
            runs.append((list(classes), Path(result_bundle).name))
            return next(made)

        with mock.patch.object(uitests, "ROOT", self.root), mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                mock.patch.object(uitests, "test_command", side_effect=command), contextlib.redirect_stdout(io.StringIO()):
            status = uitests.main(["--out", "out"])
        return status, (self.out / "ios-ui-summary.txt").read_text(), (self.out / "ios-ui.log").read_text(), runs

    # The reports.

    def test_tl49s_report_is_its_crash_and_its_line_says_so(self):
        path = self.write_report()
        report = uitests.read_crash_report(path)
        self.assertTrue(uitests.is_install_progress_crash(report))
        line = uitests.report_line(path, report)
        self.assertTrue(line.startswith(f"SPRINGBOARD_REPORT {self.REPORT_NAME}: TL49's crash; EXC_BAD_ACCESS (SIGSEGV)"), line)
        self.assertIn("on com.apple.launchservices.clientprogress: _os_log < _os_log_impl", line)

    def test_another_queue_other_frames_or_another_process_is_not_tl49s_crash(self):
        main_thread = self.body(queue="com.apple.main-thread")
        other_frames = self.body(frames=["objc_msgSend", "-[SBHomeScreenViewController viewDidLoad]"])
        for header, body in ((self.HEADER, main_thread), (self.HEADER, other_frames),
                             ({"app_name": "backboardd", "bundleID": "com.apple.backboardd"}, self.body())):
            report = uitests.read_crash_report(self.write_report(header=header, body=body))
            self.assertFalse(uitests.is_install_progress_crash(report), (header, body["threads"][1]))
        self.assertIn(": not TL49's crash; ", uitests.report_line(Path("x.ips"), (self.HEADER, main_thread)))

    def test_a_report_still_being_written_does_not_read_and_is_not_the_crash(self):
        path = self.write_report(text=json.dumps(self.HEADER) + "\n{\"threads\": [")
        self.assertIsNone(uitests.read_crash_report(path))
        self.assertFalse(uitests.is_install_progress_crash(None))
        self.assertIn("not readable as a crash report", uitests.report_line(path, None))

    def test_only_springboard_reports_written_since_the_job_began_count(self):
        old, new = self.write_report("SpringBoard-old.ips"), self.write_report("SpringBoard-new.ips")
        self.write_report("backboardd-new.ips")
        began = time.time()
        os.utime(old, (began - 600, began - 600))
        os.utime(new, (began + 5, began + 5))
        self.assertEqual(uitests.springboard_reports(self.crashes, began), [new])
        self.assertEqual(uitests.springboard_reports(self.crashes / "missing", began), [], "no folder: no report")

    def test_the_reports_are_waited_for_until_each_is_there_and_reads(self):
        written = []

        def wait(seconds):
            """The runner writes the report while the script waits."""
            written.append(self.write_report())

        with mock.patch.object(uitests, "wait_for_report", wait):
            reports = uitests.gather_reports(1, time.time() - 60, wait_seconds=60)
        self.assertEqual(len(written), 1, "it waited once, then found the report")
        self.assertTrue(uitests.is_install_progress_crash(reports[0][1]))
        self.assertEqual(uitests.gather_reports(1, time.time() + 60, wait_seconds=30), [], "none came: it stops waiting")

    # Which tests are tried again.

    def test_only_a_test_whose_first_message_is_springboards_crash_counts(self):
        log = self.log_of(f"Test Case '-[TextMouthiOSUITests.ReaderUITests testA]' started.", self.CRASHED.format(test="testA"),
                          self.case("testA", "failed"), self.OWN_FAILURE.format(test="testB"), self.CRASHED.format(test="testB"),
                          self.case("testB", "failed"))
        self.assertEqual(uitests.springboard_failures(uitests.parse_results(log, self.root)), ["ReaderUITests.testA"],
                         "testB failed on its own before SpringBoard crashed")

    def test_the_plan_tries_them_again_only_when_every_report_is_tl49s_crash_and_none_is_missing(self):
        tl49 = (Path(self.REPORT_NAME), (self.HEADER, self.body()))
        other = (Path("SpringBoard-other.ips"), (self.HEADER, self.body(queue="com.apple.main-thread")))
        self.assertEqual(uitests.rerun_plan([], [tl49]), ([], ""), "no failure: nothing to try")
        self.assertEqual(uitests.rerun_plan(["ReaderUITests.testA"], [tl49]), (["ReaderUITests.testA"], ""))
        tests, why = uitests.rerun_plan(["ReaderUITests.testA"], [tl49, other])
        self.assertEqual(tests, [])
        self.assertIn("another way than TL49's crash (SpringBoard-other.ips)", why)
        tests, why = uitests.rerun_plan(["ReaderUITests.testA", "ReaderUITests.testB"], [tl49])
        self.assertEqual(tests, [])
        self.assertIn("2 test(s) failed when SpringBoard crashed, and 1 SpringBoard report(s)", why)
        self.assertIn("and 0 SpringBoard report(s)", uitests.rerun_plan(["ReaderUITests.testA"], [])[1])

    # Reading the second try.

    def test_a_pass_on_the_second_try_is_retried_and_anything_else_is_one_failure_that_says_what_the_first_try_was(self):
        first = uitests.parse_results(self.log_of(self.CRASHED.format(test="testA"), self.case("testA", "failed"),
                                                  self.CRASHED.format(test="testB"), self.case("testB", "failed")), self.root)
        names, why = ["ReaderUITests.testA", "ReaderUITests.testB"], uitests.first_try_words([self.REPORT_NAME])
        for second_log, a_line in (
                (self.log_of(self.case("testA", "passed"), self.case("testB", "passed")), None),
                (self.log_of(self.OWN_FAILURE.format(test="testA"), self.case("testA", "failed"), self.case("testB", "passed")),
                 "FAILED ReaderUITests.testA (TextMouthiOSUITests) at /runner/ReaderUITests.swift:12: XCTAssertTrue failed"),
                (self.log_of(self.case("testA", "skipped"), self.case("testB", "passed")),
                 "FAILED ReaderUITests.testA (TextMouthiOSUITests) at (no location): skipped"),
                (self.log_of(self.case("testB", "passed")),
                 "FAILED ReaderUITests.testA (TextMouthiOSUITests) at (no location): gave no result")):
            merged = uitests.merge_second_try(first, uitests.parse_results(second_log, self.root), names, why)
            self.assertEqual(merged["cases"]["ReaderUITests.testB"], "passed")
            self.assertIn(f"RETRIED ReaderUITests.testB (TextMouthiOSUITests) passed on try 2 of 2: {why}", merged["retried"])
            if a_line is None:
                self.assertEqual(merged["failures"], [])
                self.assertEqual(merged["cases"]["ReaderUITests.testA"], "passed")
            else:
                self.assertEqual(merged["failures"], [f"{a_line} (on try 2 of 2; {why})"])
                self.assertEqual(merged["cases"]["ReaderUITests.testA"], "failed")
        self.assertEqual(why, f"try 1 failed when SpringBoard crashed in Apple's install-progress code (TL49; {self.REPORT_NAME})")

    def test_the_status_is_cleared_only_when_every_bad_run_failed_by_tests_that_then_passed(self):
        crashed = self.log_of(self.CRASHED.format(test="testA"), self.case("testA", "failed"))
        own_error = "** TEST EXECUTE FAILED **\n"
        passed_again = {"ReaderUITests.testA"}
        good = uitests.SecondTry(["ReaderUITests.testA"], "w", "", 0, False, 0)
        status = uitests.status_after_second_try
        self.assertEqual(status([(0, False), (65, False)], ["", crashed], good, passed_again), 0)
        self.assertEqual(status([(65, False), (65, False)], [own_error, crashed], good, passed_again), 65,
                         "the unit run ended badly with no test failed: xcodebuild's own error stays")
        self.assertEqual(status([(0, False), (65, True)], ["", crashed], good, passed_again), 65, "a run its limit stopped")
        self.assertEqual(status([(0, False), (65, False)], ["", crashed], good._replace(status=65), passed_again), 65)
        self.assertEqual(status([(0, False), (65, False)], ["", crashed], good, set()), 65, "the test did not pass again")
        # TL51: the voice tests are a run of their own, so a job has three runs, and a crash in the last of them is cleared too.
        self.assertEqual(status([(0, False), (0, False), (65, False)], ["", "", crashed], good, passed_again), 0)
        self.assertEqual(status([(0, False), (65, False), (65, False)], ["", own_error, crashed], good, passed_again), 65,
                         "the voice run's own error stays")

    # main() with a second try.

    def test_tl49s_crash_gets_a_second_try_and_its_pass_passes_the_job_with_a_retried_line(self):
        report = self.write_report()
        status, summary, log, runs = self.run_with([self.crashing_run(report), self.PASSES_AGAIN])
        self.assertEqual(status, 0, summary)
        self.assertTrue(summary.startswith("iOS UI tests: PASSED\nExecuted 2 tests, with 0 tests skipped and 0 failures"), summary)
        self.assertIn("RETRIED ReaderUITests.testA (TextMouthiOSUITests) passed on try 2 of 2: try 1 failed when SpringBoard "
                      f"crashed in Apple's install-progress code (TL49; {self.REPORT_NAME})\n", summary)
        self.assertNotIn("FAILED ", summary)
        # The throwaway repository's one class is its whole bundle, which the first run names none of; the second try
        # names the one test, with a result bundle of its own.
        self.assertEqual(runs, [([], "ios-ui-result.xcresult"), (["ReaderUITests/testA"], "ios-ui-rerun.xcresult")])
        self.assertIn(f"SPRINGBOARD_REPORT {self.REPORT_NAME}: TL49's crash", log)
        self.assertIn("\nRERUN_SPRINGBOARD ReaderUITests.testA: try 1 failed", log)

    def test_a_springboard_crash_of_another_kind_gets_no_second_try_and_says_why(self):
        report = self.write_report(body=self.body(queue="com.apple.main-thread"))
        status, summary, log, runs = self.run_with([self.crashing_run(report)])
        self.assertEqual(status, 1)
        self.assertEqual(len(runs), 1, "no second run")
        self.assertIn("FAILED ReaderUITests.testA (TextMouthiOSUITests) at <unknown>:0: Critical process SpringBoard crashed", summary)
        self.assertIn(f"Reason: SpringBoard crashed in another way than TL49's crash ({self.REPORT_NAME}), so no test was tried "
                      "again\n", summary)
        self.assertIn("SECOND_TRY none: ", log)

    def test_a_crash_with_no_report_gets_no_second_try(self):
        status, summary, _, runs = self.run_with([self.crashing_run()])
        self.assertEqual((status, len(runs)), (1, 1))
        self.assertIn("and 0 SpringBoard report(s) showed TL49's crash, so no test was tried again", summary)

    def test_a_report_written_before_the_job_began_is_not_this_jobs(self):
        report = self.write_report()
        os.utime(report, (time.time() - 3600, time.time() - 3600))
        status, summary, _, runs = self.run_with([self.crashing_run()])
        self.assertEqual((status, len(runs)), (1, 1))
        self.assertIn("and 0 SpringBoard report(s)", summary)

    def test_a_flaky_hunt_gets_no_second_try_and_says_why(self):
        self.request({"classes": ["ReaderUITests"], "test_iterations": 5})
        report = self.write_report()
        status, summary, log, runs = self.run_with([self.crashing_run(report)])
        self.assertEqual((status, len(runs)), (1, 1), "no second run")
        self.assertIn("Reason: the request runs each test 5 times (test_iterations) to count every failure, so no test was "
                      "tried again\n", summary)
        self.assertIn("SECOND_TRY none: the request runs each test 5 times", log)

    def test_the_second_try_names_each_test_in_its_bundle(self):
        with mock.patch.object(uitests, "ROOT", self.root):
            command = uitests.test_command("U", self.root / "dd", self.out / uitests.RERUN_BUNDLE, ["ReaderUITests/testA"])
        self.assertIn("-only-testing:TextMouthiOSUITests/ReaderUITests/testA", command)
        self.assertNotIn("-only-testing:TextMouthiOSTests", command, "the named test alone, not a whole bundle")
        self.assertNotIn("-retry-tests-on-failure", command, "no Xcode retry on top of the second try")

    def test_a_second_failure_fails_the_job_with_one_line_that_says_what_the_first_try_was(self):
        report = self.write_report()
        status, summary, _, _ = self.run_with([self.crashing_run(report), self.fails_again()])
        self.assertEqual(status, 1)
        failed = [line for line in summary.splitlines() if line.startswith("FAILED ")]
        self.assertEqual(failed, ["FAILED ReaderUITests.testA (TextMouthiOSUITests) at /runner/ReaderUITests.swift:12: "
                                  "XCTAssertTrue failed (on try 2 of 2; try 1 failed when SpringBoard crashed in Apple's "
                                  f"install-progress code (TL49; {self.REPORT_NAME}))"])
        self.assertNotIn("RETRIED", summary)
        self.assertIn("Executed 2 tests, with 0 tests skipped and 1 failures", summary)

    def test_another_tests_own_failure_still_fails_the_job_though_the_crashed_test_passed_again(self):
        report = self.write_report()
        status, summary, _, runs = self.run_with([self.crashing_run(report, b_fails=True), self.PASSES_AGAIN])
        self.assertEqual(status, 1)
        self.assertEqual(runs[1][0], ["ReaderUITests/testA"], "only the test SpringBoard's crash failed is tried again")
        self.assertIn("RETRIED ReaderUITests.testA (TextMouthiOSUITests) passed on try 2 of 2", summary)
        self.assertIn("FAILED ReaderUITests.testB (TextMouthiOSUITests) at /runner/ReaderUITests.swift:12: XCTAssertTrue failed\n",
                      summary)


# What `launchctl list` prints inside the simulator: the app's own line (with a pid), a job that is loaded and not running
# ("-"), the interface tests' runner, which has its own bundle id beginning with the app's, an extension of the app, and
# the old runtimes' form of a label.
LAUNCHCTL_LISTING = """\
PID\tStatus\tLabel
-\t0\tcom.apple.cfprefsd.xpc.daemon
60025\t0\tUIKitApplication:com.textmouth.TextMouth.iOS[0x1a2b][rb-legacy]
60551\t0\tUIKitApplication:com.textmouth.TextMouth.iOS.UITests.xctrunner[0x3c4d][rb-legacy]
60552\t0\tUIKitApplication:com.textmouth.TextMouth.iOS.export.widget[0x5e6f][rb-legacy]
-\t0\tUIKitApplication:com.textmouth.TextMouth.iOS[0x7a8b][rb-legacy]
60700\t0\tapplication.com.textmouth.TextMouth.iOS.1234.5678
"""


class TheHandoffTests(unittest.TestCase):
    """TL51: the voice tests' host app ends before the interface run's first launch. `simctl` is stood in by a script of
    answers, and the clock and the pause by a counter, so that no test waits or asks a simulator."""

    UDID = "UDID"

    def setUp(self):
        self.log = io.StringIO()
        self.now = [100.0]
        self.pauses = []

    def pause(self, seconds):
        """The pause's stand-in: the clock moves on by it, and it is noted."""
        self.pauses.append(seconds)
        self.now[0] += seconds

    def hand_off(self, listings, terminate=(0, ""), limit=30):
        """Runs the real hand_off with `listings` as the answers of `launchctl list`, in order (the last one repeats; an
        exception is raised, None is a failed listing), and `terminate` as the (status, message) of `simctl terminate`.
        Returns (whether the app is gone, the calls made)."""
        answers, calls = list(listings), []

        def simctl(*args, **kwargs):
            """The stand-in for simctl: records the call, and answers it."""
            calls.append(args)
            if args[0] == "terminate":
                return types.SimpleNamespace(returncode=terminate[0], stdout="", stderr=terminate[1])
            answer = answers.pop(0) if len(answers) > 1 else answers[0]
            if isinstance(answer, Exception):
                raise answer
            if answer is None:
                return types.SimpleNamespace(returncode=1, stdout="", stderr="launchctl: no such device")
            return types.SimpleNamespace(returncode=0, stdout=answer, stderr="")

        with mock.patch.object(uitests, "simctl", simctl):
            gone = REAL_HAND_OFF(self.UDID, self.log, limit_seconds=limit, clock=lambda: self.now[0], pause=self.pause)
        return gone, calls

    @staticmethod
    def listing(*pids):
        """A `launchctl list` answer holding the app with each of `pids` (and nothing of it when there are none)."""
        return "PID\tStatus\tLabel\n" + "".join(
            f"{pid}\t0\tUIKitApplication:com.textmouth.TextMouth.iOS[0x1][rb-legacy]\n" for pid in pids)

    def test_the_apps_processes_are_found_by_their_label_and_only_while_they_run(self):
        self.assertEqual(uitests.app_pids(LAUNCHCTL_LISTING), [60025, 60700],
                         "not the runner, not an extension, and not a loaded job with no pid")
        self.assertEqual(uitests.app_pids(""), [])
        self.assertEqual(uitests.app_pids(self.listing()), [])

    def test_the_app_is_ended_with_simctl_terminate_and_waited_for_until_its_process_is_gone(self):
        gone, calls = self.hand_off([self.listing(60025), self.listing(60025), self.listing(60025), self.listing()])
        self.assertTrue(gone)
        self.assertEqual([call[0] for call in calls], ["spawn", "terminate", "spawn", "spawn", "spawn"],
                         "the process list before, the terminate, then the list again until the app is gone")
        self.assertEqual(calls[1], ("terminate", "UDID", "com.textmouth.TextMouth.iOS"))
        self.assertEqual(calls[0], ("spawn", "UDID", "launchctl", "list"))
        self.assertEqual(self.pauses, [uitests.HANDOFF_POLL_SECONDS] * 2)
        self.assertEqual(self.log.getvalue(),
                         "HANDOFF the voice tests' host app (pid 60025) ended 2.0 s after simctl terminate\n")

    def test_an_app_that_is_not_running_is_fine_and_the_line_says_what_simctl_answered(self):
        gone, _ = self.hand_off([self.listing()], terminate=(3, "No such process"))
        self.assertTrue(gone)
        self.assertEqual(self.pauses, [], "nothing to wait for")
        self.assertEqual(self.log.getvalue(), "HANDOFF the voice tests' host app was not in the simulator's process list "
                         "before simctl terminate (gone at 0.0 s); simctl terminate said: No such process\n")

    def test_simctls_several_line_answer_stays_in_one_line_of_the_log(self):
        """Train 1207-0156's answer for an app that was not running: four lines, which broke the HANDOFF line."""
        answer = ("found nothing to terminate\nUnderlying error (domain=NSPOSIXErrorDomain, code=3):\n"
                  "\tThe request to terminate \"com.textmouth.TextMouth.iOS\" failed. found nothing to terminate\n")
        self.hand_off([self.listing()], terminate=(3, answer))
        line = self.log.getvalue()
        self.assertEqual(line.count("\n"), 1, line)
        self.assertIn("simctl terminate said: found nothing to terminate Underlying error (domain=NSPOSIXErrorDomain, code=3): "
                      "The request to terminate", line)

    def test_an_app_still_running_at_the_limit_is_said_so_and_the_run_goes_on(self):
        gone, calls = self.hand_off([self.listing(60025)], limit=30)
        self.assertFalse(gone)
        self.assertEqual(self.log.getvalue(), "HANDOFF the voice tests' host app (pid 60025) still running after 30 s; "
                         "the interface run starts anyway\n")
        self.assertEqual(sum(self.pauses), 30, "the wait ends at its limit, polling each second")
        self.assertLessEqual(len(calls), 40, "a bounded number of calls")

    def test_a_process_list_that_cannot_be_read_ends_the_wait_at_once_and_is_said(self):
        for broken in (None, uitests.SimulatorFailure("simctl spawn did not finish in 60 seconds; it had printed nothing")):
            self.log.truncate(0)
            self.log.seek(0)
            gone, _ = self.hand_off([broken])
            self.assertFalse(gone)
            self.assertEqual(self.pauses, [], "waiting would not mend a list that cannot be read")
            self.assertRegex(self.log.getvalue(),
                             r"^HANDOFF the voice tests' host app could not be looked for \(.+\); the interface run starts anyway")

    def test_a_terminate_that_hangs_is_noted_and_the_wait_goes_on(self):
        answers = [self.listing(60025), self.listing()]

        def simctl(*args, **kwargs):
            """The stand-in: terminate raises a failure, the list answers."""
            if args[0] == "terminate":
                raise uitests.SimulatorFailure("simctl terminate did not finish in 60 seconds; it had printed nothing")
            return types.SimpleNamespace(returncode=0, stdout=answers.pop(0) if len(answers) > 1 else answers[0], stderr="")

        with mock.patch.object(uitests, "simctl", simctl):
            gone = REAL_HAND_OFF(self.UDID, self.log, clock=lambda: self.now[0], pause=self.pause)
        self.assertTrue(gone)
        self.assertIn("simctl terminate said: simctl terminate did not finish in 60 seconds", self.log.getvalue())

    def test_the_wait_has_a_limit_that_is_longer_than_the_23_seconds_the_host_once_lived(self):
        self.assertLessEqual(uitests.HANDOFF_SECONDS, 60)
        self.assertGreater(uitests.HANDOFF_SECONDS, 23, "train 1206-2321's host was alive 23 seconds after its tests")


class TheResultBundlesTests(unittest.TestCase):
    """The unit tests' two bundles (the early run's and the voice tests') are merged into the one the workflow uploads
    (TL51). `xcresulttool` is stood in for; only a hosted run sees its real answers."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.out = Path(folder.name)
        self.early, self.voice = self.out / uitests.UNIT_EARLY_RESULT, self.out / uitests.UNIT_VOICE_RESULT
        self.final = self.out / uitests.UNIT_RESULT
        self.log = io.StringIO()
        self.calls = []

    def make(self, *bundles):
        """Makes each bundle (a folder, as xcresult bundles are)."""
        for bundle in bundles:
            bundle.mkdir()

    def tool(self, merge_status=0, summary='{"totalTestCount": 7, "passedTests": 7, "failedTests": 0}'):
        """A stand-in for subprocess.run: a merge writes its output path (when it succeeds), a summary prints `summary`."""
        def run(command, **kwargs):
            self.calls.append(command)
            if "merge" in command:
                if merge_status == 0:
                    Path(command[command.index("--output-path") + 1]).mkdir()
                return types.SimpleNamespace(returncode=merge_status, stdout="", stderr="" if merge_status == 0 else "bad bundle")
            return types.SimpleNamespace(returncode=0, stdout=summary, stderr="")
        return run

    def test_the_two_bundles_are_merged_into_the_uploaded_one_and_its_count_is_read_back(self):
        self.make(self.early, self.voice)
        self.assertTrue(uitests.merge_result_bundles([self.early, self.voice], self.final, self.log, self.tool()))
        self.assertEqual(self.calls[0], ["xcrun", "xcresulttool", "merge", str(self.early), str(self.voice),
                                         "--output-path", str(self.final)])
        self.assertTrue(self.final.is_dir())
        self.assertTrue(self.early.is_dir() and self.voice.is_dir(), "nothing is deleted")
        self.assertEqual(self.log.getvalue(), "RESULT_BUNDLES merged ios-unit-early.xcresult and ios-unit-voice.xcresult into "
                         "ios-unit-result.xcresult; it holds 7 tests, 7 passed, 0 failed\n")

    def test_a_failed_merge_leaves_the_first_bundle_as_the_uploaded_one_and_says_so(self):
        self.make(self.early, self.voice)
        self.assertFalse(uitests.merge_result_bundles([self.early, self.voice], self.final, self.log, self.tool(merge_status=1)))
        self.assertTrue(self.final.is_dir() and not self.early.exists(), "the first bundle was renamed to the uploaded name")
        self.assertTrue(self.voice.is_dir())
        self.assertEqual(self.log.getvalue(), "RESULT_BUNDLES ios-unit-result.xcresult is ios-unit-early.xcresult alone: "
                         "xcresulttool merge answered 1: bad bundle; ios-unit-voice.xcresult stays beside it, not uploaded\n")

    def test_a_run_that_wrote_no_bundle_leaves_the_other_one_as_the_uploaded_one(self):
        self.make(self.voice)
        self.assertFalse(uitests.merge_result_bundles([self.early, self.voice], self.final, self.log, self.tool()))
        self.assertEqual(self.calls, [], "nothing to merge")
        self.assertTrue(self.final.is_dir() and not self.voice.exists())
        self.assertIn("ios-unit-result.xcresult is ios-unit-voice.xcresult alone: ios-unit-early.xcresult was not written",
                      self.log.getvalue())

    def test_no_bundle_at_all_is_said_and_nothing_fails(self):
        self.assertFalse(uitests.merge_result_bundles([self.early, self.voice], self.final, self.log, self.tool()))
        self.assertEqual(self.log.getvalue(), "RESULT_BUNDLES none made: ios-unit-early.xcresult, ios-unit-voice.xcresult "
                         "was not written\n")

    def test_a_merge_that_cannot_finish_or_a_summary_that_cannot_be_read_is_said_and_never_raised(self):
        import subprocess
        self.make(self.early, self.voice)

        def hangs(command, **kwargs):
            raise subprocess.TimeoutExpired(command, 1)

        self.assertFalse(uitests.merge_result_bundles([self.early, self.voice], self.final, self.log, hangs))
        self.assertIn("xcresulttool merge could not finish", self.log.getvalue())
        self.assertIn("its summary could not be read", uitests.bundle_test_count(self.final, self.tool(summary="not json")))
        self.assertIn("its summary could not be read", uitests.bundle_test_count(self.final, self.tool(summary="{}")))


class TheVoiceRunTests(unittest.TestCase):
    """TL51 in main(): with unit tests, a voice test and interface tests, the unit tests run, the simulator's first minutes
    are waited out, the voice tests run, the voice tests' host app is handed off, and the interface tests run, each in an
    xcodebuild run of its own. It borrows the throwaway repository of RunningTheScriptTests."""

    request = RunningTheScriptTests.request
    add_unit_tests = RunningTheScriptTests.add_unit_tests
    VOICE_CLASS = "SpeechRenderCompletenessTests"
    # The fake unit run: both of IOSRuntimeTests' tests pass.
    UNIT_PASSES = ("print(\"Test Case '-[TextMouthiOSTests.IOSRuntimeTests testA]' passed (0.1 seconds).\"); "
                   "print(\"Test Case '-[TextMouthiOSTests.IOSRuntimeTests testB]' passed (0.1 seconds).\"); "
                   "print('** TEST EXECUTE SUCCEEDED **')")

    def setUp(self):
        RunningTheScriptTests.setUp(self)
        self.add_unit_tests()
        (self.root / "TextMouthiOSTests" / f"{self.VOICE_CLASS}.swift").write_text(
            f"final class {self.VOICE_CLASS}: XCTestCase {{\n    func testA() {{}}\n}}\n")
        self.request({"classes": ["IOSRuntimeTests", self.VOICE_CLASS, "ReaderUITests"]})

    @staticmethod
    def passes(bundle, klass, name="testA"):
        """Source of a fake run whose one test passes."""
        return (f"print(\"Test Case '-[{bundle}.{klass} {name}]' passed (1.0 seconds).\"); "
                "print('** TEST EXECUTE SUCCEEDED **')")

    def run_main(self, sources=None, hand_off=None, budget=None):
        """Runs main with a fake xcodebuild for each run (`sources`: Python sources, by default the three runs of a request
        with a voice test, all passing). Returns (the events in order, the status, the summary text, each run's limit in
        minutes). An event is ("run", classes, bundle name), ("settle", seconds), ("handoff", udid) or ("merge", the parts'
        names, the final's)."""
        events, limits = [], []
        made = iter([sys.executable, "-c", source] for source in sources or [
            self.UNIT_PASSES, self.passes("TextMouthiOSTests", self.VOICE_CLASS), self.passes("TextMouthiOSUITests", "ReaderUITests")])
        real_run_tests = uitests.run_tests

        def spy(udid, derived, bundle, classes, iterations=1, bundles=uitests.BUNDLES):
            """Records the run's classes and result bundle, and hands out the next fake run."""
            events.append(("run", list(classes), Path(bundle).name))
            return next(made)

        def run_tests(command, log, limit, request=None):
            """Notes the run's limit, and runs the fake for real, so that its output is in the log."""
            limits.append(limit)
            return real_run_tests(command, log, limit, request)

        with mock.patch.object(uitests, "ROOT", self.root), mock.patch.object(uitests, "ready_simulator", return_value=("U", "sim")), \
                mock.patch.object(uitests, "test_command", spy), mock.patch.object(uitests, "run_tests", run_tests), \
                mock.patch.object(uitests, "wait_until_calm", wait_to_the_limit(lambda seconds: events.append(("settle", seconds)))), \
                mock.patch.object(uitests, "hand_off", hand_off or (lambda udid, log: events.append(("handoff", udid)) or True)), \
                mock.patch.object(uitests, "merge_result_bundles",
                                  lambda parts, final, log: events.append(("merge", [p.name for p in parts], final.name))), \
                mock.patch.object(uitests, "STEP_BUDGET_MINUTES", budget or uitests.STEP_BUDGET_MINUTES), \
                contextlib.redirect_stdout(io.StringIO()):
            status = uitests.main(["--out", "out"])
        return events, status, (self.out / "ios-ui-summary.txt").read_text(), limits

    def test_each_kind_runs_on_its_own_with_the_wait_before_the_voice_tests_and_the_handoff_before_the_interface_tests(self):
        events, status, summary, _ = self.run_main()
        self.assertEqual(status, 0, summary)
        self.assertEqual([event[0] for event in events], ["run", "settle", "run", "handoff", "run", "merge"])
        self.assertEqual(events[0], ("run", ["IOSRuntimeTests"], "ios-unit-early.xcresult"))
        self.assertEqual(events[2], ("run", [self.VOICE_CLASS], "ios-unit-voice.xcresult"))
        self.assertEqual(events[3], ("handoff", "U"))
        self.assertEqual(events[4], ("run", ["ReaderUITests"], "ios-ui-result.xcresult"))
        self.assertEqual(events[5], ("merge", ["ios-unit-early.xcresult", "ios-unit-voice.xcresult"], "ios-unit-result.xcresult"),
                         "the two unit bundles are made one, the name the workflow uploads")
        self.assertIn("Unit tests (TextMouthiOSTests): 3 ran, 0 skipped, 0 failed", summary)
        self.assertIn("Interface tests (TextMouthiOSUITests): 1 ran, 0 skipped, 0 failed", summary)
        self.assertIn("Executed 4 tests", summary)

    def test_the_handoff_comes_after_the_voice_run_has_ended_and_before_the_interface_run_begins(self):
        order = []
        real = uitests.run_tests

        def run_tests(command, log, limit, request=None):
            """Notes each run's end."""
            result = real(command, log, limit, request)
            order.append("ran")
            return result

        with mock.patch.object(uitests, "run_tests", run_tests):
            _, status, _, _ = self.run_main(hand_off=lambda udid, log: order.append("handoff") or True)
        self.assertEqual(status, 0)
        self.assertEqual(order, ["ran", "ran", "handoff", "ran"])

    def test_the_wait_is_made_once_and_leaves_both_late_runs_their_time_each_with_its_own_start_up(self):
        events, status, _, limits = self.run_main(budget=20)
        self.assertEqual(status, 0)
        with mock.patch.object(uitests, "ROOT", self.root):
            voice = uitests.run_need_seconds(uitests.Run((uitests.ios_ui_tests.UNIT_BUNDLE,), [self.VOICE_CLASS], self.out, True), self.root)
            interface = uitests.run_need_seconds(uitests.Run((uitests.ios_ui_tests.UI_BUNDLE,), ["ReaderUITests"], self.out, True), self.root)
        for need in (voice, interface):
            self.assertGreaterEqual(need, uitests.INTERFACE_RUN_OVERHEAD_MINUTES * 60, "a run's own start-up is in its time")
        settles = [event[1] for event in events if event[0] == "settle"]
        self.assertEqual(len(settles), 1, "the interface run does not wait again")
        # A step of 20 minutes, the boot a moment ago: the wait takes all but the two late runs' times.
        self.assertAlmostEqual(settles[0], 20 * 60 - uitests.KILL_GRACE_SECONDS - voice - interface, delta=5)

    def test_the_voice_run_is_left_the_time_after_the_wait_less_the_interface_runs_own_and_the_interface_run_the_rest(self):
        events, status, _, limits = self.run_main()
        self.assertEqual(status, 0)
        with mock.patch.object(uitests, "ROOT", self.root):
            interface = uitests.run_need_seconds(uitests.Run((uitests.ios_ui_tests.UI_BUNDLE,), ["ReaderUITests"], self.out, True), self.root)
        wait = next(event[1] for event in events if event[0] == "settle")
        # The boot was a moment ago and no run takes time here, so what the step has left after the wait is its budget less
        # the grace and the wait.
        rest = uitests.STEP_BUDGET_MINUTES * 60 - uitests.KILL_GRACE_SECONDS - wait
        self.assertAlmostEqual(limits[1], min(uitests.DEFAULT_LIMIT_MINUTES, (rest - interface) / 60), delta=0.2)
        # The wait here moves no clock, so the interface run sees the step as it was before the wait.
        self.assertAlmostEqual(limits[2], min(uitests.DEFAULT_LIMIT_MINUTES,
                                              (uitests.STEP_BUDGET_MINUTES * 60 - uitests.KILL_GRACE_SECONDS) / 60), delta=0.2)

    def test_the_early_run_is_left_the_time_of_both_late_runs(self):
        _, status, _, limits = self.run_main(budget=30)
        self.assertEqual(status, 0)
        with mock.patch.object(uitests, "ROOT", self.root):
            needs = sum(uitests.run_need_seconds(run, self.root) for run in (
                uitests.Run((uitests.ios_ui_tests.UNIT_BUNDLE,), [self.VOICE_CLASS], self.out, True),
                uitests.Run((uitests.ios_ui_tests.UI_BUNDLE,), ["ReaderUITests"], self.out, True)))
        self.assertAlmostEqual(limits[0] * 60, 30 * 60 - uitests.KILL_GRACE_SECONDS - needs, delta=5)

    def test_a_voice_test_with_the_interface_tests_and_no_other_unit_test_writes_the_uploaded_unit_bundle_with_no_merge(self):
        self.request({"classes": [self.VOICE_CLASS, "ReaderUITests"]})
        events, status, _, _ = self.run_main(
            [self.passes("TextMouthiOSTests", self.VOICE_CLASS), self.passes("TextMouthiOSUITests", "ReaderUITests")])
        self.assertEqual(status, 0)
        self.assertEqual([event[0] for event in events], ["settle", "run", "handoff", "run"])
        self.assertEqual(events[1], ("run", [self.VOICE_CLASS], "ios-unit-result.xcresult"))
        self.assertEqual(events[3], ("run", ["ReaderUITests"], "ios-ui-result.xcresult"))

    def test_a_request_with_the_interface_tests_and_no_voice_test_has_no_handoff_and_no_merge(self):
        self.request({"classes": ["IOSRuntimeTests", "ReaderUITests"]})
        events, status, _, _ = self.run_main(
            [self.UNIT_PASSES, self.passes("TextMouthiOSUITests", "ReaderUITests")])
        self.assertEqual(status, 0)
        self.assertEqual([event[0] for event in events], ["run", "settle", "run"])
        self.assertEqual(events[0][2], "ios-unit-result.xcresult")

    def test_a_failed_voice_run_fails_the_job_though_the_interface_run_follows_and_passes(self):
        failing = ("import sys; print(\"Test Case '-[TextMouthiOSTests.SpeechRenderCompletenessTests testA]' failed (1.0 seconds).\"); "
                   "print('** TEST EXECUTE FAILED **'); sys.exit(65)")
        events, status, summary, _ = self.run_main([self.UNIT_PASSES, failing, self.passes("TextMouthiOSUITests", "ReaderUITests")])
        self.assertEqual(status, 1)
        self.assertEqual([event[0] for event in events], ["run", "settle", "run", "handoff", "run", "merge"],
                         "the interface run still follows")
        self.assertIn("FAILED SpeechRenderCompletenessTests.testA (TextMouthiOSTests)", summary)
        self.assertIn("Interface tests (TextMouthiOSUITests): 1 ran, 0 skipped, 0 failed", summary)


class StepTimeDivisionTests(unittest.TestCase):
    """TL97: divide_step_time, per-run limit lines in log and summary, and cut-off reporting."""

    def test_generous_margin_is_kept_when_step_has_plenty_of_room(self):
        # 5-piece numbers of December 25, 2026: 4.41m unit, 28.60m UI, 1 late run, 51.5m remaining.
        div = uitests.divide_step_time(4.41 * 60, 28.60 * 60, late_runs=1, remaining_seconds=51.5 * 60)
        self.assertTrue(div.fits)
        late_generous = 28.60 * uitests.INTERFACE_TIME_MARGIN + uitests.INTERFACE_RUN_OVERHEAD_MINUTES
        self.assertAlmostEqual(div.late_kept_minutes, late_generous, places=2)
        self.assertAlmostEqual(div.unit_minutes, 51.5 - late_generous, places=2)
        self.assertIn("1.25x margin", div.why)

    def test_generous_margin_gives_way_so_unit_tests_keep_their_time_with_margin(self):
        # 4-piece numbers of December 25, 2026: 5.52m unit, 35.56m UI, 1 late run, 51.5m remaining.
        # Old rule left only 3.05m (floored to 5m, cutting off unit tests); new rule gives 5.52 * 1.25 + 2.25 = 9.15m.
        div = uitests.divide_step_time(5.52 * 60, 35.56 * 60, late_runs=1, remaining_seconds=51.5 * 60)
        self.assertTrue(div.fits)
        self.assertAlmostEqual(div.unit_minutes, 5.52 * uitests.UNIT_TIME_MARGIN + uitests.UNIT_RUN_OVERHEAD_MINUTES, places=2)
        self.assertAlmostEqual(div.late_kept_minutes, 51.5 - div.unit_minutes, places=2)
        self.assertGreaterEqual(div.late_kept_minutes, 35.56 + uitests.INTERFACE_RUN_OVERHEAD_MINUTES)
        self.assertIn("estimate with 1.25x margin, their start and their end", div.why)

    def test_a_unit_run_with_a_failed_test_has_time_to_end(self):
        # Part wave4b-iphone-4 of December 26, 2026: 4.3m unit, 33.6m UI, 50.2m remaining. Its unit tests took 5.16m and began
        # 1.4m after the command, and xcodebuild was stopped as it collected the diagnostics, which takes up to 35 seconds.
        div = uitests.divide_step_time(4.3 * 60, 33.6 * 60, late_runs=1, remaining_seconds=50.2 * 60)
        self.assertGreater(div.unit_minutes, 1.4 + 5.16 + 35 / 60)

    def test_two_late_runs_each_keep_their_start_up_and_recorded_time(self):
        # Piece 3 of 4 on December 25, 2026: 5.51m unit, 31.69m UI + 0.12m voice across 2 late runs (8m start-up).
        div = uitests.divide_step_time(5.51 * 60, 31.81 * 60, late_runs=2, remaining_seconds=51.5 * 60)
        self.assertTrue(div.fits)
        self.assertAlmostEqual(div.unit_minutes, 5.51 * uitests.UNIT_TIME_MARGIN + uitests.UNIT_RUN_OVERHEAD_MINUTES, places=2)
        self.assertGreaterEqual(div.late_kept_minutes, 31.81 + 2 * uitests.INTERFACE_RUN_OVERHEAD_MINUTES)

    def test_when_even_bare_late_time_leaves_too_little_for_unit_tests_it_does_not_fit(self):
        # 10m unit (needs 14.75m with its start and end) with 38m UI + 4m start-up (42m bare) in 51.5m leaves only 9.5m.
        div = uitests.divide_step_time(10 * 60, 38 * 60, late_runs=1, remaining_seconds=51.5 * 60)
        self.assertFalse(div.fits)
        self.assertAlmostEqual(div.unit_minutes, 51.5 - 42.0, places=2)
        self.assertAlmostEqual(div.late_kept_minutes, 42.0, places=2)
        self.assertIn("minimum", div.why)

    def test_slow_setup_keeps_least_test_minutes_as_a_floor(self):
        # Slow set-up leaves only 43m total against 40m bare late need (3m spare < 5m floor).
        div = uitests.divide_step_time(5 * 60, 36 * 60, late_runs=1, remaining_seconds=43 * 60)
        self.assertFalse(div.fits)
        self.assertEqual(div.unit_minutes, uitests.LEAST_TEST_MINUTES)
        self.assertIn("floor", div.why)

    def test_cut_off_run_reports_missing_tests_and_names_mid_test_as_cut_off_not_crashed(self):
        log = ("Test Case '-[TextMouthiOSTests.IOSRuntimeTests testA]' started.\n"
               "Test Case '-[TextMouthiOSTests.IOSRuntimeTests testA]' passed (0.1 seconds).\n"
               "Test Case '-[TextMouthiOSTests.IOSRuntimeTests testB]' started.\n")
        parsed = uitests.parse_results(log, ROOT, run_timed_out=True)
        self.assertEqual(parsed["failures"], [
            f"FAILED IOSRuntimeTests.testB (TextMouthiOSTests) at (no location): {uitests.CUT_OFF}"])
        self.assertNotIn("crash", parsed["failures"][0].lower())
        passed, reasons = uitests.judge(-15, True, log, parsed, expected_by_bundle={"TextMouthiOSTests": 5})
        self.assertFalse(passed)
        self.assertEqual(reasons[0], "the run was cut off at its time limit (3 test(s) had not run)")
        # testB has no result of its own, so nothing says that every test has one.
        _, reasons = uitests.judge(-15, True, log, parsed, expected_by_bundle={"TextMouthiOSTests": 2})
        self.assertEqual(reasons[0], "the run was cut off at its time limit")

    def test_a_run_cut_off_after_its_last_test_says_that_none_is_missing(self):
        log = "Test Case '-[TextMouthiOSTests.IOSRuntimeTests testA]' passed (0.1 seconds).\n"
        parsed = uitests.parse_results(log, ROOT, run_timed_out=True)
        passed, reasons = uitests.judge(-15, True, log, parsed, expected_by_bundle={"TextMouthiOSTests": 1})
        self.assertFalse(passed)
        self.assertEqual(reasons, ["the run was cut off at its time limit (every test asked for has its result)"])

    def test_log_and_summary_hold_one_limit_line_per_run_and_distinguish_cut_off_from_crash(self):
        # Run a two-run job (unit + interface) where the unit run is cut off mid-test and the interface run passes.
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            out = root / "out"
            out.mkdir()
            (out / "ios-summary.txt").write_text("iOS build: PASSED\n", encoding="utf-8")
            (root / ".github").mkdir()
            (root / ".github" / "test-request.json").write_text(
                json.dumps({"classes": ["IOSRuntimeTests", "ReaderUITests"]}), encoding="utf-8")
            (root / "TextMouthiOSTests").mkdir()
            (root / "TextMouthiOSTests" / "IOSRuntimeTests.swift").write_text(
                "final class IOSRuntimeTests: XCTestCase {\n"
                "    func testA() {}\n    func testB() {}\n    func testC() {}\n}\n", encoding="utf-8")
            (root / "TextMouthiOSUITests").mkdir()
            (root / "TextMouthiOSUITests" / "ReaderUITests.swift").write_text(
                "final class ReaderUITests: TextMouthUITestCase {\n    func testOpen() {}\n}\n", encoding="utf-8")
            calls = []

            def fake_run_tests(command, log, limit_minutes, request=None):
                calls.append(limit_minutes)
                if len(calls) == 1:
                    log.write("Test Case '-[TextMouthiOSTests.IOSRuntimeTests testA]' passed (0.1 seconds).\n"
                              "Test Case '-[TextMouthiOSTests.IOSRuntimeTests testB]' started.\n")
                    log.flush()
                    return -15, True
                log.write("Test Case '-[TextMouthiOSUITests.ReaderUITests testOpen]' passed (1.0 seconds).\n"
                          "** TEST EXECUTE SUCCEEDED **\n")
                log.flush()
                return 0, False

            with mock.patch.dict(os.environ, {"GITHUB_ACTIONS": "true"}), \
                    mock.patch.object(uitests, "ROOT", root), \
                    mock.patch.object(uitests, "ready_simulator", return_value=("U", "iPhone 17")), \
                    mock.patch.object(uitests, "run_tests", fake_run_tests), \
                    contextlib.redirect_stdout(io.StringIO()):
                code = uitests.main(["--out", "out"])
            self.assertEqual(code, 1)
            log_text = (out / "ios-ui.log").read_text(encoding="utf-8")
            summary = (out / "ios-ui-summary.txt").read_text(encoding="utf-8")
            # One limit line per run in both the log and the summary.
            self.assertEqual(len(re.findall(r"^RUN_LIMIT ", log_text, re.M)), 2)
            self.assertIn("RUN_LIMIT unit tests:", log_text)
            self.assertIn("RUN_LIMIT interface tests:", log_text)
            self.assertIn("RUN_CUT_OFF unit tests:", log_text)
            self.assertIn("Limit (unit tests):", summary)
            self.assertIn("Limit (interface tests):", summary)
            # Mid-test cut-off is named as cut off (not crashed), and the missing count (1 of 3) is reported.
            self.assertIn(f"FAILED IOSRuntimeTests.testB (TextMouthiOSTests) at (no location): {uitests.CUT_OFF}", summary)
            self.assertNotIn("crashed", summary)
            self.assertIn("Reason: the run was cut off at its time limit (1 test(s) had not run)", summary)


if __name__ == "__main__":
    unittest.main()
