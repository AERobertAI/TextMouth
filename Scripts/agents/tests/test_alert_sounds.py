"""Tests for Scripts/agents/alert_sounds.py (TL105)."""
import contextlib
import datetime
import io
import sys
import tempfile
import unittest
from pathlib import Path

AGENTS = Path(__file__).resolve().parents[1]
if str(AGENTS) not in sys.path:
    sys.path.insert(0, str(AGENTS))

import alert_sounds  # noqa: E402


def epoch(stamp):
    """Local epoch seconds for a `YYYY-MM-DD HH:MM:SS.mmm` timestamp."""
    return datetime.datetime.fromisoformat(stamp).timestamp()


SAMPLE_SOUND_LOG = """\
Filtering the log data using "process == ..."
Timestamp               Ty Process[PID:TID]
2026-12-26 15:00:01.200 Df systemsoundserverd[400:1a] [com.apple.audio] SystemSoundServer-OSX.peer[10639] connected
2026-12-26 15:00:01.250 Df systemsoundserverd[400:1a] [com.apple.audio] Incoming Request : actionID 1, inClientPID 10639(TextMouth), volume 1.0
2026-12-26 15:00:03.900 Df systemsoundserverd[400:1a] [com.apple.audio] Incoming Request : actionID 1, inClientPID 99999(Finder), volume 1.0
"""

SAMPLE_RUN_LOG = """\
2026-12-26 15:00:00.100000-0500 TextMouth[10639:55] BUILD_IDENTITY version=0.6.15
Test Suite 'Selected tests' started at 2026-12-26 15:00:00.500.
Test Suite 'TextMouthProductionTests.xctest' started at 2026-12-26 15:00:00.500.
Test Suite 'SheetKeysTests' started at 2026-12-26 15:00:00.500.
Test Case '-[TextMouthProductionTests.SheetKeysTests testAlpha]' started.
Test Case '-[TextMouthProductionTests.SheetKeysTests testAlpha]' passed (1.000 seconds).
Test Case '-[TextMouthProductionTests.SheetKeysTests testBeta]' started.
Test Case '-[TextMouthProductionTests.SheetKeysTests testBeta]' passed (1.000 seconds).
Test Suite 'SheetKeysTests' passed at 2026-12-26 15:00:02.600.
Test Suite 'LateTests' started at 2026-12-26 15:00:05.000.
Test Case '-[TextMouthProductionTests.LateTests testStillRunning]' started.
"""


class AlertSoundsTests(unittest.TestCase):
    """Pure log parsing, test-time attribution, and CLI."""

    def test_parse_sound_log_extracts_peer_and_incoming_request_pids_with_times(self):
        events = alert_sounds.parse_sound_log(SAMPLE_SOUND_LOG)
        self.assertEqual(events, [
            (epoch("2026-12-26 15:00:01.200"), 10639),
            (epoch("2026-12-26 15:00:01.250"), 10639),
            (epoch("2026-12-26 15:00:03.900"), 99999),
        ])

    def test_the_tests_that_run_on_github_only_say_so_themselves(self):
        log = SAMPLE_RUN_LOG.replace("SheetKeysTests testAlpha]' started.\n", "SheetKeysTests testAlpha]' started.\nGITHUB_ONLY_TEST\n")
        self.assertEqual(alert_sounds.github_only_tests(log), {"SheetKeysTests.testAlpha"})
        # Between two tests it is nobody's.
        self.assertEqual(alert_sounds.github_only_tests("GITHUB_ONLY_TEST\n" + SAMPLE_RUN_LOG), set())

    def test_host_pids_reads_textmouth_log_lines(self):
        self.assertEqual(alert_sounds.host_pids(SAMPLE_RUN_LOG), {10639})
        self.assertEqual(alert_sounds.host_pids("TextMouthTests-4242"), {4242})
        self.assertEqual(alert_sounds.host_pids("no host here"), set())

    def test_test_at_names_clear_match_boundary_pair_open_test_and_outside(self):
        # Clearly inside testAlpha (15:00:00.500..15:00:01.500).
        self.assertEqual(alert_sounds.test_at(SAMPLE_RUN_LOG, epoch("2026-12-26 15:00:01.000")),
                         ("SheetKeysTests.testAlpha",))
        self.assertEqual(alert_sounds.describe_tests(("SheetKeysTests.testAlpha",)), "SheetKeysTests.testAlpha")

        # Within margin of boundary 15:00:01.500 between testAlpha and testBeta -> both in order, described with "about".
        pair = alert_sounds.test_at(SAMPLE_RUN_LOG, epoch("2026-12-26 15:00:01.480"))
        self.assertEqual(pair, ("SheetKeysTests.testAlpha", "SheetKeysTests.testBeta"))
        self.assertEqual(alert_sounds.describe_tests(pair), "about SheetKeysTests.testAlpha or SheetKeysTests.testBeta")

        # Live test that started and has not ended yet (as seen by the Mac watchdog).
        self.assertEqual(alert_sounds.test_at(SAMPLE_RUN_LOG, epoch("2026-12-26 15:00:08.000")),
                         ("LateTests.testStillRunning",))

        # Far outside any test interval.
        self.assertEqual(alert_sounds.test_at(SAMPLE_RUN_LOG, epoch("2026-12-26 15:00:04.000")), ())
        self.assertEqual(alert_sounds.describe_tests(()), "unknown test")

    def test_a_sound_that_comes_late_is_given_to_the_test_before_it(self):
        for stamp, tests, words in [
            # A test under way, and the one that ended within two seconds of the sound.
            ("15:00:02.200", ("SheetKeysTests.testAlpha", "SheetKeysTests.testBeta"), "SheetKeysTests.testBeta"),
            # After the suite's last test, as a run's first sound comes on GitHub's Mac.
            ("15:00:03.300", ("SheetKeysTests.testAlpha", "SheetKeysTests.testBeta"), "soon after SheetKeysTests.testBeta"),
            ("15:00:04.400", ("SheetKeysTests.testBeta",), "soon after SheetKeysTests.testBeta"),
            # Later than that it is nobody's, and a test that began after the sound never made it.
            ("15:00:04.700", (), "unknown test"),
        ]:
            with self.subTest(stamp=stamp):
                when = epoch(f"2026-12-26 {stamp}")
                self.assertEqual(alert_sounds.tests_before(SAMPLE_RUN_LOG, when), tests)
                self.assertEqual(alert_sounds.describe_time(SAMPLE_RUN_LOG, when), words)

    def test_a_sound_logged_just_before_a_test_may_be_that_tests_when_asked_so(self):
        early = alert_sounds.EARLY_SECONDS
        for stamp, tests in [
            # The two logs' clocks differ: 0.4 seconds before the late suite's test began, and then more than they ever differ.
            ("15:00:04.600", ("LateTests.testStillRunning",)),
            ("15:00:04.350", ("SheetKeysTests.testBeta",)),
        ]:
            with self.subTest(stamp=stamp):
                when = epoch(f"2026-12-26 {stamp}")
                found = alert_sounds.tests_before(SAMPLE_RUN_LOG, when, early=early)
                self.assertEqual(found[-1:], tests)

    def test_cli_joins_sound_log_pid_filter_and_test_log(self):
        with tempfile.TemporaryDirectory() as folder:
            sound = Path(folder) / "sound.log"
            run = Path(folder) / "run.log"
            sound.write_text(SAMPLE_SOUND_LOG, encoding="utf-8")
            run.write_text(SAMPLE_RUN_LOG, encoding="utf-8")
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                status = alert_sounds.main(["--sound-log", str(sound), "--pid", "10639", "--log", str(run)])
        self.assertEqual(status, 0)
        self.assertEqual(out.getvalue().splitlines(), [
            "15:00:01.200 10639 SheetKeysTests.testAlpha",
            "15:00:01.250 10639 SheetKeysTests.testAlpha",
        ])


if __name__ == "__main__":
    unittest.main()
