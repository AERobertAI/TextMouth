"""Tests of runner_mac_ui.py and of how run-on-runner.py runs a request for the Mac's interface tests (FU42)."""
import contextlib
import importlib.util
import inspect
import io
import json
import re
import tempfile
import unittest
import urllib.error
import urllib.request
import zipfile
from pathlib import Path
from unittest import mock

import testkit_path  # noqa: F401  (puts Scripts/test on the path)
import testkit  # noqa: F401  (puts Scripts/agents on the path)
import process_groups
import runner_mac_ui
import runner_mac_ui_site

# The repository's root: Scripts/agents/tests is three folders below it.
ROOT = Path(__file__).resolve().parents[3]
# A Mac interface test class that the request and the tests here name.
CLASS = "FormattedTextTreeMacUITests"


def load_runner():
    """run-on-runner.py as a module (its name has hyphens, so it cannot be imported by name)."""
    spec = importlib.util.spec_from_file_location("run_on_runner", ROOT / "Scripts/agents/run-on-runner.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class RequestTests(unittest.TestCase):
    """How run-on-runner.py reads a request that names Mac interface classes."""

    def setUp(self):
        self.runner = load_runner()
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "request.json"

    def read(self, request):
        """The runner's reading of `request`."""
        self.path.write_text(json.dumps(request), encoding="utf-8")
        return self.runner.read_request(self.path)

    def test_the_classes_count_as_the_requests_own(self):
        self.assertEqual(self.runner.classes_of(self.read({"mac_ui_classes": [CLASS]})), [CLASS])

    def test_each_class_is_in_one_slice(self):
        """Every slice ran them all, so a list of two did each test twice (TL143)."""
        names = [CLASS, "OtherMacUITests", "ThirdMacUITests"]
        request = self.read({"mac_ui_classes": names, "test_iterations": 4})
        slices = [self.runner.sliced(request, number, 2) for number in (1, 2)]
        self.assertEqual(sorted(sum((self.runner.classes_of(one) for one in slices), [])), sorted(names))
        for one in slices:
            self.assertEqual((one["classes"], one["test_iterations"]), ([], 4), "they stay under their own key, with the request's rules")
        # A slice more than there are classes gets none. The sender refuses such a part, and the runner runs nothing for it.
        alone = self.read({"mac_ui_classes": [CLASS]})
        self.assertEqual([self.runner.classes_of(self.runner.sliced(alone, number, 2)) for number in (1, 2)], [[CLASS], []])

    def test_a_request_to_repeat_the_tests_reaches_them(self):
        """It was left out on the way here, and the tests ran once (TL143)."""
        commands = []
        with mock.patch.object(self.runner, "execute", lambda derived, command, *_: commands.append(command) or ("PASSED", False)), \
                mock.patch.object(self.runner.runner_module_cache, "prepare"):
            for more in ({"test_iterations": 4}, {}):
                self.runner.run_tests(self.read({"mac_ui_classes": [CLASS], **more}), self.path.parent, 1, self.path.parent)
        self.assertEqual(commands[0][-3:], ["--xcodebuild-arg=-test-iterations", "--xcodebuild-arg=4", CLASS])
        self.assertEqual(commands[1][-2:], [str(self.path.parent / "run.log"), CLASS])

    def test_a_request_cannot_mix_them_with_other_tests(self):
        for extra in ({"classes": ["ConfigSyncTests"]}, {"areas": ["all"]}, {"full": True}):
            with self.assertRaises(ValueError, msg=extra):
                self.read({"mac_ui_classes": [CLASS], **extra})


class CommandTests(unittest.TestCase):
    """What the script runs, with a stand-in for every command."""

    def run_main(self, environment, statuses=(), extra=()):
        """main() with commands recorded and answered from `statuses`; returns (status, output, the commands run). `extra` are
        more arguments for the script."""
        ran = []
        answers = list(statuses)

        def fake(command, **options):
            ran.append((command, options))
            options["stdout"].write(b"Executed 1 test, with 0 failures (0 unexpected) in 1.0 (1.0) seconds\n"
                                    b"** TEST SUCCEEDED **\n")
            return answers.pop(0) if answers else 0

        with tempfile.TemporaryDirectory() as folder:
            printed = io.StringIO()
            with contextlib.redirect_stdout(printed):
                status = runner_mac_ui.main(["--derived", folder, "--log", f"{folder}/run.log", *extra, CLASS],
                                            environment=environment, run=fake, app_run=lambda command: (0, "app line"),
                                            crashes=lambda since: [])
        return status, printed.getvalue(), ran

    def test_off_a_runner_nothing_runs(self):
        status, output, ran = self.run_main({})
        self.assertEqual((status, ran), (1, []))
        self.assertIn("GitHub", output)

    def test_on_a_runner_it_generates_builds_and_tests_only_the_named_class(self):
        status, output, ran = self.run_main({"GITHUB_ACTIONS": "true"})
        self.assertEqual(status, 0, output)
        self.assertEqual([command[:2] for command, _ in ran],
                         [["xcodegen", "generate"], ["xcodebuild", "build"], ["xcodebuild", "test"]])
        command, options = ran[-1]
        self.assertIn(f"-only-testing:TextMouthMacUITests/{CLASS}", command)
        self.assertEqual(options["env"][runner_mac_ui.ALLOWED_VARIABLE], "1")
        self.assertTrue(options["env"][runner_mac_ui.APP_VARIABLE].endswith("TextMouth.app"))
        self.assertTrue(options["env"][runner_mac_ui.FILES_VARIABLE].endswith("files"))
        self.assertTrue(options["env"][runner_mac_ui.SITE_VARIABLE].startswith("http://127.0.0.1:"))

    def test_the_app_it_builds_keeps_its_actions_for_shortcuts(self):
        """A Debug build leaves them out (project.yml), and AppActionsMacUITests runs them as the system does."""
        _, output, ran = self.run_main({"GITHUB_ACTIONS": "true"})
        self.assertEqual(["LM_SKIP_METADATA_EXTRACTION=NO" in command for command, _ in ran], [False, True, False], output)
        settings = (ROOT / "project.yml").read_text(encoding="utf-8")
        self.assertIn("          LM_SKIP_METADATA_EXTRACTION: YES\n", settings)

    def test_the_actions_class_is_compiled_in_only_when_it_is_asked_for(self):
        """Its framework keeps the whole bundle from loading on a Mac with an older macOS than Xcode's own."""
        project = Path("/scratch/TextMouthMacUITests.xcodeproj")
        setting = "SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) TEXTMOUTH_ACTIONS_TESTS"
        self.assertNotIn(setting, runner_mac_ui.test_command(project, Path("/scratch/derived"), [CLASS]))
        self.assertIn(setting, runner_mac_ui.test_command(project, Path("/scratch/derived"), [CLASS, "AppActionsMacUITests"]))
        source = (ROOT / "TextMouthMacUITests/AppActionsMacUITests.swift").read_text(encoding="utf-8")
        code = [line for line in source.splitlines() if line.strip() and not line.startswith("//")]
        self.assertEqual((code[0], code[-1]), ("#if TEXTMOUTH_ACTIONS_TESTS", "#endif"))
        others = [path.name for path in sorted((ROOT / "TextMouthMacUITests").glob("*.swift"))
                  if "AppIntentsTesting" in path.read_text(encoding="utf-8") and path.name != "AppActionsMacUITests.swift"]
        self.assertEqual(others, [], "another file of the bundle imports AppIntentsTesting")

    def test_an_xcodebuild_argument_goes_to_the_tests_alone(self):
        _, output, ran = self.run_main({"GITHUB_ACTIONS": "true"}, extra=["--xcodebuild-arg=-test-iterations", "--xcodebuild-arg=4"])
        self.assertEqual(["-test-iterations" in command for command, _ in ran], [False, False, True], output)
        command = ran[-1][0]
        self.assertEqual(command[command.index("-test-iterations") + 1], "4")

    def test_a_failed_build_stops_before_the_tests_and_fails(self):
        status, output, ran = self.run_main({"GITHUB_ACTIONS": "true"}, statuses=[0, 65])
        self.assertEqual((status, len(ran)), (1, 2), output)

    def test_each_command_ends_with_the_script(self):
        """run-on-runner.py tells this script to end at its time limit, and xcodebuild must not go on alone (TL136)."""
        self.assertIs(inspect.signature(runner_mac_ui.main).parameters["run"].default, process_groups.run)


class OtherCopiesTests(unittest.TestCase):
    """The system must find only the copy of the app under test."""

    def test_every_other_built_copy_is_forgotten_and_the_tested_one_is_not(self):
        ran = []

        def fake(command):
            ran.append(command)
            return 0, ""

        with tempfile.TemporaryDirectory() as folder:
            build = Path(folder).resolve()
            tested, hosted, candidate = (build / name / "TextMouth.app" for name in ("mac-ui", "Debug", "candidate"))
            for app in (tested, hosted, candidate):
                (app / "Contents").mkdir(parents=True)
            lines = runner_mac_ui.forget_other_copies(tested, run=fake, build=build)
        self.assertEqual(ran, [[runner_mac_ui.LSREGISTER, "-u", str(app)] for app in (hosted, candidate)])
        self.assertEqual(len(lines), 2)
        self.assertIn(str(hosted), lines[0])


class AppLinesTests(unittest.TestCase):
    """What a failed run says of the app."""

    def test_the_last_lines_of_both_logs_are_appended(self):
        with tempfile.TemporaryDirectory() as folder:
            log, debug = Path(folder) / "run.log", Path(folder) / "debug.log"
            log.write_text("first\n", encoding="utf-8")
            debug.write_text("".join(f"line {n}\n" for n in range(200)), encoding="utf-8")
            runner_mac_ui.append_app_lines(log, run=lambda command: (0, "unified"), debug_log=debug)
            lines = log.read_text(encoding="utf-8").splitlines()
        self.assertEqual(lines[:2], ["first", "APP-LOG log show: unified"])
        self.assertEqual(len(lines), 2 + runner_mac_ui.APP_LINES)
        self.assertEqual(lines[-1], "APP-LOG debug log: line 199")


    def test_a_crash_names_its_kind_and_the_calls_of_its_thread(self):
        with tempfile.TemporaryDirectory() as folder:
            log, report = Path(folder) / "run.log", Path(folder) / "TextMouth-1.ips"
            log.write_text("first\n", encoding="utf-8")
            report.write_text(json.dumps({"app_name": "TextMouth"}) + "\n" + json.dumps({
                "exception": {"type": "EXC_BAD_ACCESS", "subtype": "stack guard"}, "faultingThread": 0,
                "threads": [{"queue": "main", "frames": [{"symbol": "inner"}, {"symbol": "outer"}]}]}), encoding="utf-8")
            unreadable = Path(folder) / "TextMouth-2.ips"
            unreadable.write_text("no report", encoding="utf-8")
            runner_mac_ui.append_crashes(log, [report, unreadable])
            lines = log.read_text(encoding="utf-8").splitlines()
        self.assertEqual(lines[1], "CRASH-REPORT TextMouth-1.ips: EXC_BAD_ACCESS stack guard on main: inner < outer")
        self.assertIn("TextMouth-2.ips", lines[2])
        self.assertIn("not readable", lines[2])


class SiteTests(unittest.TestCase):
    """What the screen walks open that is no sample: the web site and the archive."""

    def test_the_site_serves_its_pages_with_its_own_address_and_nothing_else(self):
        server, address = runner_mac_ui_site.serve()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        for name in (*runner_mac_ui_site.TYPES, "tone.wav?second"):
            with urllib.request.urlopen(f"{address}/{name}", timeout=10) as answer:
                body = answer.read()
            self.assertTrue(body, name)
            self.assertNotIn(runner_mac_ui_site.PLACEHOLDER, body, name)
        with self.assertRaises(urllib.error.HTTPError) as refused:
            urllib.request.urlopen(f"{address}/../AGENTS.md", timeout=10)
        refused.exception.close()
        self.assertEqual(refused.exception.code, 404)

    def test_the_walks_ask_for_the_feed_as_it_is(self):
        feed = (runner_mac_ui_site.PAGES / "feed.xml").read_text(encoding="utf-8")
        walk = (ROOT / "TextMouthMacUITests/FeedScreens.swift").read_text(encoding="utf-8")
        for title in re.findall(r'private static let (?:feed|episode) = "([^"]*)"', walk):
            self.assertIn(f"<title>{title}</title>", feed)

    def test_the_archive_holds_several_books(self):
        with tempfile.TemporaryDirectory() as folder:
            runner_mac_ui_site.write_archive(folder)
            with zipfile.ZipFile(Path(folder) / runner_mac_ui_site.ARCHIVE) as archive:
                self.assertEqual(len(archive.namelist()), 2)


class SampleTests(unittest.TestCase):
    """The book and what the tests ask of it stay one."""

    def test_every_word_that_the_tests_look_for_is_in_the_book(self):
        swift = (ROOT / "TextMouthiOSUITests/FormattedTreeSample.swift").read_text(encoding="utf-8")
        book = (ROOT / "TestData/FormattedTreeSample.md").read_text(encoding="utf-8")
        looked_for = [word for line in re.findall(r"static let (?:headings|link|listItems|tableCells|"
                                                  r"pictureDescription) = (.*)", swift)
                      for word in re.findall(r'"([^"]*)"', line) if not word.isdigit() or word == "22"]
        self.assertGreater(len(looked_for), 12)
        for word in looked_for:
            self.assertIn(word, book)


if __name__ == "__main__":
    unittest.main()
