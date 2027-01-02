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

    def test_no_service_is_listed_twice(self):
        self.assertEqual(len(set(quiet.IDLE_SERVICES)), len(quiet.IDLE_SERVICES))

    def test_the_iphone_app_uses_none_of_the_frameworks_behind_the_list(self):
        # Widgets and Live Activities, the photo picker, the Health app, Spotlight and push messages: an app that begins to
        # use one needs its service on, so this fails until the list is looked at again. The app's actions in Shortcuts and
        # Siri (FR128) use AppIntents, and Shortcuts' service is off the list for them (the test below).
        framework = re.compile(r"^\s*(?:@\w+\s+)*import\s+(WidgetKit|ActivityKit|Intents|Photos|PhotosUI|HealthKit|"
                               r"CoreSpotlight|PushKit)\b|registerForRemoteNotifications", re.M)
        users = [path.relative_to(ROOT).as_posix() for path in sorted((ROOT / "TextMouth").rglob("*.swift"))
                 if framework.search(path.read_text(encoding="utf-8", errors="replace"))]
        self.assertEqual(users, [])

    def test_shortcuts_own_service_stays_on_for_the_apps_actions(self):
        # AppActionsUITests runs the app's actions as Shortcuts and Siri do.
        self.assertTrue(list((ROOT / "TextMouth" / "Intents").glob("*.swift")), "the actions have moved")
        self.assertNotIn("com.apple.siriactionsd", quiet.IDLE_SERVICES)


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
        self.assertEqual(quiet.switch_off("U", self.root), "asked for: 13 idle services off from the boot on")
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


class TheCheckTests(unittest.TestCase):
    """What `check` asks the simulator's launchd, and what it says of the answers."""

    HEADING = "PID\tStatus\tLabel\n"
    OTHERS = "101\t0\tcom.apple.SpringBoard\n-\t0\tcom.apple.gamed\n104\t-9\tcom.apple.voiced\n"

    def check(self, answered, **arguments):
        """Runs `check` against a simulator whose launchd gives `answered`; returns its words."""
        def simctl(*args, timeout, tolerate_timeout):
            """The one question that is asked."""
            self.assertEqual(args, ("spawn", "U", "launchctl", "list"))
            self.assertTrue(tolerate_timeout, "a call past its limit must not fail the job")
            return answered
        return quiet.check("U", simctl, **arguments)

    def test_a_list_is_read_as_what_is_loaded_and_what_runs(self):
        self.assertEqual(quiet.launchd_list(self.HEADING + self.OTHERS + "odd line\n"),
                         {"com.apple.SpringBoard": 101, "com.apple.gamed": None, "com.apple.voiced": 104})

    def test_none_loaded_is_off_and_the_words_count_what_else_runs(self):
        self.assertEqual(self.check(answer(self.HEADING + self.OTHERS)),
                         "OFF: of the 13 idle services 0 run and 0 are loaded, of 2 running and 3 loaded in all")

    def test_one_that_is_loaded_and_does_not_run_is_no_proof(self):
        # launchd loads no service that is switched off, so this simulator may never have read the file.
        self.assertEqual(self.check(answer(self.HEADING + self.OTHERS + "-\t0\tcom.apple.chronod\n")),
                         "NOT PROVEN: of the 13 idle services 0 run and 1 are loaded, of 2 running and 4 loaded in all: "
                         "com.apple.chronod")

    def test_those_that_run_though_they_were_switched_off_are_named(self):
        listing = self.HEADING + self.OTHERS + ("102\t0\tcom.apple.apsd\n103\t0\tcom.apple.PosterBoard\n"
                                                "-\t0\tcom.apple.chronod\n")
        self.assertEqual(self.check(answer(listing)), "NOT OFF: of the 13 idle services 2 run and 3 are loaded, of 4 running "
                                                      "and 6 loaded in all: com.apple.PosterBoard, com.apple.apsd")

    def test_with_every_service_left_on_the_words_say_so_and_how_many_run(self):
        # Such a job shows that the check can see these services at all.
        self.assertEqual(self.check(answer(self.HEADING + self.OTHERS + "102\t0\tcom.apple.apsd\n"), quiet=False),
                         "left on, as the request asks: of the 13 idle services 1 run and 1 are loaded, of 3 running and 4 "
                         "loaded in all: com.apple.apsd")

    def test_no_answer_is_never_a_proof(self):
        late = subprocess.CompletedProcess([], 124, "", "simctl spawn did not finish\nin 30 seconds")
        self.assertEqual(self.check(late), "NOT CHECKED: simctl spawn did not finish in 30 seconds")
        for empty in ("", self.HEADING, self.HEADING + "-\t0\tcom.apple.gamed\n"):
            with self.subTest(empty=empty):
                self.assertEqual(self.check(answer(empty)), "NOT CHECKED: launchd's list names no service that runs")

        def broken(*args, **kwargs):
            raise RuntimeError("could not start simctl")
        self.assertEqual(quiet.check("U", broken), "NOT CHECKED: could not start simctl")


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
