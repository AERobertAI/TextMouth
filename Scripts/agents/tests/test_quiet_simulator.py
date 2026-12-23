"""Tests of quiet_simulator.py: the simulator's services that no iPhone test uses are switched off before its boot.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests
"""
import plistlib
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

from remote_case import RemoteTestCase  # noqa: F401  (puts the scripts' folder on the path)
import quiet_simulator as quiet  # noqa: E402

ROOT = Path(quiet.__file__).resolve().parents[2]


def answer(text="", status=0):
    """A finished simctl call that printed `text`."""
    return subprocess.CompletedProcess([], status, text, "")


class TheListOfServicesTests(unittest.TestCase):
    """IDLE_SERVICES holds nothing a test needs."""

    # Parts of the names of services the iPhone's tests need: the voices and dictation, the accessibility service, the
    # keyboard, the file pickers, iCloud, notifications, the language model, what XCTest and the Home Screen run on; and
    # the services simslim and react-native-harness found that a simulator doesn't boot or launch apps without.
    NEEDED = ("voice", "tts", "speech", "axasset", "accessibility", "VoiceOver", "mobileasset", "textinput", "kbd", "fileprovider",
              "DocumentManager", "cloudd", "bird", "usernotification", "modelmanager", "generativeexperiences", "assistant",
              "SpringBoard", "backboard", "runningboard", "testmanager", "installd", "tccd", "ReportCrash", "gamed", "routined",
              "biome", "nano", "managedconfiguration", "donotdisturb", "mobiletimer")

    def test_no_service_a_test_needs_is_on_the_list(self):
        for name in quiet.IDLE_SERVICES:
            with self.subTest(name=name):
                self.assertTrue(name.startswith("com.apple."))
                self.assertEqual([part for part in self.NEEDED if part.lower() in name.lower()], [])

    def test_no_service_is_listed_twice_and_the_ones_left_alone_are_on_the_list(self):
        self.assertEqual(len(set(quiet.IDLE_SERVICES)), len(quiet.IDLE_SERVICES))
        self.assertLessEqual(quiet.ONLY_BEFORE_THE_BOOT, set(quiet.IDLE_SERVICES))

    def test_the_iphone_app_uses_none_of_the_frameworks_behind_the_list(self):
        # Widgets and Live Activities, Shortcuts and Siri, the photo picker, the Health app, Spotlight and push messages: an app
        # that begins to use one needs its service on, so this fails until the list is looked at again.
        framework = re.compile(r"^\s*(?:@\w+\s+)*import\s+(WidgetKit|ActivityKit|AppIntents|Intents|Photos|PhotosUI|HealthKit|"
                               r"CoreSpotlight|PushKit)\b|registerForRemoteNotifications", re.M)
        users = [path.relative_to(ROOT).as_posix() for path in sorted((ROOT / "TextMouth").rglob("*.swift"))
                 if framework.search(path.read_text(encoding="utf-8", errors="replace"))]
        self.assertEqual(users, [])


class SwitchingOffTests(unittest.TestCase):
    """The file that launchd reads at the boot."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)

    def read(self, udid="U"):
        """The simulator's file, as {service: whether it is off}."""
        return plistlib.loads(quiet.overrides_path(udid, self.root).read_bytes())

    def test_a_new_simulator_gets_every_idle_service_switched_off(self):
        self.assertEqual(quiet.switch_off("U", self.root), "14 idle services switched off before the boot")
        self.assertEqual(self.read(), {name: True for name in quiet.IDLE_SERVICES})
        self.assertEqual(quiet.overrides_path("U", self.root),
                         self.root / "com.apple.CoreSimulator.SimDevice.U" / "disabled.plist")
        self.assertEqual([path.name for path in quiet.overrides_path("U", self.root).parent.iterdir()], ["disabled.plist"],
                         "the half-written copy is moved into place, not left behind")

    def test_what_the_file_held_before_stays(self):
        path = quiet.overrides_path("U", self.root)
        path.parent.mkdir()
        path.write_bytes(plistlib.dumps({"com.apple.kept": False, "com.apple.chronod": False}))
        quiet.switch_off("U", self.root)
        self.assertIs(self.read()["com.apple.kept"], False)
        self.assertIs(self.read()["com.apple.chronod"], True)

    def test_a_file_that_cannot_be_read_or_written_is_left_alone_and_said(self):
        path = quiet.overrides_path("U", self.root)
        path.parent.mkdir()
        for odd in (b"not a property list", plistlib.dumps(["a list"])):
            with self.subTest(odd=odd[:10]):
                path.write_bytes(odd)
                self.assertTrue(quiet.switch_off("U", self.root).startswith("could not switch the idle services off: "))
                self.assertEqual(path.read_bytes(), odd)
        # A file where the folder should be.
        blocked = self.root / "blocked"
        blocked.write_text("")
        self.assertTrue(quiet.switch_off("U", blocked).startswith("could not switch the idle services off: "))

    def test_only_a_request_for_all_services_leaves_them_on(self):
        self.assertFalse(quiet.wanted_off({"ios_services": "all"}))
        for request in ({}, {"ios_services": "fewer"}, {"ios_services": True}, None, []):
            with self.subTest(request=request):
                self.assertTrue(quiet.wanted_off(request))


class AfterTheBootTests(unittest.TestCase):
    """What stop_running asks the simulator's launchd, and what it says of the answers."""

    LISTING = ("PID\tStatus\tLabel\n101\t0\tcom.apple.SpringBoard\n102\t0\tcom.apple.apsd\n-\t0\tcom.apple.chronod\n"
               "103\t0\tcom.apple.PosterBoard\n104\t-9\tcom.apple.suggestd\n")

    def stop(self, listing, stopped=0, seconds=0, **arguments):
        """Runs stop_running against a simulator that lists `listing`, where each stop answers `stopped` and takes `seconds`;
        returns (its words, the launchctl calls made)."""
        calls, clock = [], [0.0]

        def simctl(*args, timeout, tolerate_timeout):
            """Answers the list, and each stop."""
            self.assertEqual(args[:3], ("spawn", "U", "launchctl"))
            self.assertTrue(tolerate_timeout, "a call past its limit must not fail the job")
            calls.append(args[3:])
            if args[3] == "list":
                return listing
            clock[0] += seconds
            return answer(status=stopped)

        return quiet.stop_running("U", simctl, clock=lambda: clock[0], **arguments), calls

    def test_only_services_with_a_process_run(self):
        self.assertEqual(quiet.running_among(self.LISTING), ["com.apple.PosterBoard", "com.apple.apsd", "com.apple.suggestd"])

    def test_the_ones_that_run_anyway_are_stopped_but_for_the_wallpapers(self):
        words, calls = self.stop(answer(self.LISTING))
        self.assertEqual(words, "3 ran anyway: com.apple.PosterBoard (left alone), com.apple.apsd (stopped), "
                                "com.apple.suggestd (stopped)")
        self.assertEqual(calls, [("list",), ("bootout", "system/com.apple.apsd"), ("bootout", "system/com.apple.suggestd")])

    def test_when_none_runs_nothing_more_is_asked(self):
        self.assertEqual(self.stop(answer("101\t0\tcom.apple.SpringBoard\n")), ("none of them runs", [("list",)]))

    def test_a_stop_that_fails_and_one_past_the_limit_are_said(self):
        self.assertIn("com.apple.apsd (not stopped)", self.stop(answer(self.LISTING), stopped=3)[0])
        words, _ = self.stop(answer(self.LISTING), seconds=60, limit_seconds=50)
        self.assertIn("com.apple.apsd (stopped), com.apple.suggestd (no time left to stop it)", words)

    def test_a_simulator_that_does_not_answer_is_said_and_fails_nothing(self):
        slow = subprocess.CompletedProcess([], 124, "", "simctl spawn did not finish\nin 30 seconds")
        self.assertEqual(self.stop(slow)[0], "could not see whether they run: simctl spawn did not finish in 30 seconds")

        def broken(*args, **kwargs):
            raise RuntimeError("could not start simctl")
        self.assertEqual(quiet.stop_running("U", broken), "could not see whether they run: could not start simctl")


class TheBusiestProgramsTests(unittest.TestCase):
    """The words of the log's BUSIEST line."""

    def test_the_busiest_come_first_and_a_programs_processes_count_once(self):
        listed = answer(" 40.5 /System/A Folder/MTLCompilerService\n 99.0 /x/PridePoster\n 12.0 /y/MTLCompilerService\n  0.0 /sbin/launchd\nodd\n")
        self.assertEqual(quiet.busiest(count=2, run=lambda *a, **k: listed), "PridePoster 99 %, MTLCompilerService 52 %")

    def test_a_list_that_does_not_come_is_said(self):
        def slow(*args, **kwargs):
            raise subprocess.TimeoutExpired(["ps"], 30)
        self.assertEqual(quiet.busiest(run=slow), "not known (TimeoutExpired)")
        self.assertEqual(quiet.busiest(run=lambda *a, **k: answer("")), "not known (ps listed nothing)")


if __name__ == "__main__":
    unittest.main()
