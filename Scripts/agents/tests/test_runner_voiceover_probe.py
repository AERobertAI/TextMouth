"""Tests of runner_voiceover_probe.py: TL50's VoiceOver probes, which turn VoiceOver on, and so may run only on a GitHub
runner, for a request sent by hand.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

No test compiles, generates, builds, or runs a probe, opens an app, or touches VoiceOver: every command goes to a stand-in
that records it, and the Swift probes and the bundle's project spec are only read.
"""
import contextlib
import io
import re
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from heavy_lock_case import HeavyLockTestCase  # noqa: F401  (puts the scripts' folder on the path)
import runner_voiceover_probe as voprobe  # noqa: E402

ROOT = Path(voprobe.AGENTS).parents[1]
# The three Swift probes: the iPhone's interface test, the Mac's plain program, and the Mac's UI-testing bundle's test.
IPHONE_PROBE = ROOT / "TextMouthiOSUITests" / "VoiceOverProbeUITests.swift"
MAC_PROBE = voprobe.PROBE_SOURCE
MAC_UI_PROBE = voprobe.AGENTS / "probes" / "VoiceOverMacProbeUITests.swift"
# The teardown block the interface tests share, which turns VoiceOver off however a test ends.
TEARDOWN = ROOT / "TextMouthiOSUITests" / "VoiceOverProbeTeardown.swift"
# A developer folder made up for the tests (what `xcode-select -p` prints).
DEVELOPER = "/Apps/Xcode-27.app/Contents/Developer"


def code_of(path):
    """The Swift source at `path` without its comment lines, so that only code is read."""
    return "\n".join(line for line in path.read_text(encoding="utf-8").splitlines() if not line.strip().startswith("//"))


class Recorder:
    """A stand-in for the probes' shared `run` (runner_audio_probe.run): records each call (the command, its limit, None for
    the default one, its environment, whether its output was captured) and answers from `answers`, a list of (first words
    of a command, (status, output)) pairs, the first match winning; anything else answers (0, "")."""

    def __init__(self, answers=()):
        self.calls = []
        self.answers = list(answers)

    def __call__(self, command, seconds=None, environment=None, capture=True):
        self.calls.append({"command": command, "seconds": seconds, "environment": environment, "capture": capture})
        for start, answer in self.answers:
            if command[:len(start)] == list(start):
                return answer
        return 0, ""

    # How many words of these commands name them in `commands`.
    NAMING_WORDS = {"open": 3, "xcrun": 2, "pgrep": 3, "killall": 2, "xcodegen": 2, "xcodebuild": 2}

    def call(self, name):
        """The one recorded call that `commands` names `name`; fails unless there is exactly one."""
        found = [call for call, named in zip(self.calls, self.commands()) if named == name]
        assert len(found) == 1, f"{len(found)} calls named {name!r} in {self.commands()}"
        return found[0]

    def commands(self):
        """A short name for each command, in order: its first words for those in NAMING_WORDS, else the file name of its
        program ("sw_vers", or "voiceover-service-probe" for the program run by its path)."""
        named = []
        for call in self.calls:
            command = call["command"]
            words = self.NAMING_WORDS.get(command[0])
            named.append(" ".join(command[:words]) if words else Path(command[0]).name)
        return named


class AskingTests(unittest.TestCase):
    """Only a request sent by hand with the key set to a real true asks, and only then does the iPhone's run get the variable."""

    def test_only_a_real_true_asks_for_the_probes(self):
        self.assertTrue(voprobe.asked({voprobe.REQUEST_KEY: True}))
        for value in ("true", 1, "yes", None, False, [], {}):
            with self.subTest(value=value):
                self.assertFalse(voprobe.asked({voprobe.REQUEST_KEY: value}))
        for request in (None, [], "voiceover_probe", {"full": True}):
            with self.subTest(request=request):
                self.assertFalse(voprobe.asked(request))

    def test_the_iphone_test_runner_gets_the_variable_only_when_the_request_asks(self):
        self.assertEqual(voprobe.RUNNER_VARIABLE, "TEST_RUNNER_" + voprobe.VARIABLE)
        self.assertEqual(voprobe.runner_variables({voprobe.REQUEST_KEY: True}), {voprobe.RUNNER_VARIABLE: "1"})
        for request in (None, {}, {voprobe.REQUEST_KEY: "true"}, {"full": True}):
            with self.subTest(request=request):
                self.assertEqual(voprobe.runner_variables(request), {})


class TheMacProbeTests(unittest.TestCase):
    """The Mac's probes compile, generate, build, open, and run nothing off a GitHub runner; on one, the plain program and
    then the UI-testing bundle do their steps in order, and only the program and the bundle's test get the variable."""

    # The plain program's steps, and the bundle's when the Mac app's build leaves no app (as a stand-in build does), so
    # that its test launches TextEdit.
    PROGRAM_STEPS = ["xcode-select", "xcrun swiftc", "open -a TextEdit", "voiceover-service-probe", "pgrep -x VoiceOver",
                     "pgrep -x TextEdit"]
    BUNDLE_STEPS = ["xcodegen generate", "xcodebuild build", "xcodebuild test", "pgrep -x VoiceOver", "pgrep -x TextEdit"]

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.scratch = Path(folder.name) / "voiceover-probe"
        # A GitHub runner's environment, as far as the probe reads it.
        self.environment = {"GITHUB_ACTIONS": "true", "HOME": "/Users/runner"}
        # TextEdit's moment to open the file is not waited for here.
        patcher = mock.patch.object(voprobe, "OPEN_SECONDS", 0)
        patcher.start()
        self.addCleanup(patcher.stop)

    def probe(self, recorder, environment=None):
        """Runs the probe with `recorder` for every command, in `environment` (the runner's when None); returns (what it
        returned, what it printed)."""
        said = io.StringIO()
        with contextlib.redirect_stdout(said):
            ran = voprobe.probe(self.scratch, environment=self.environment if environment is None else environment,
                                run=recorder)
        return ran, said.getvalue()

    def test_off_a_github_runner_it_compiles_generates_builds_opens_and_runs_nothing(self):
        # The development Mac: the probes would take over the user's own VoiceOver.
        for environment in ({}, {"GITHUB_ACTIONS": "false"}, {"GITHUB_ACTIONS": "TRUE"}, {"GITHUB_ACTIONS": "1"},
                            {"CI": "true"}):
            with self.subTest(environment=environment):
                recorder = Recorder()
                ran, said = self.probe(recorder, environment)
                self.assertFalse(ran)
                self.assertEqual(recorder.calls, [], "no command may run")
                self.assertFalse(self.scratch.exists(), "nothing is written")
                self.assertIn("VOPROBE mac not a GitHub runner", said)

    def test_on_a_runner_the_program_runs_then_the_bundle_and_each_ends_what_is_left_running(self):
        recorder = Recorder([(["xcode-select"], (0, DEVELOPER + "\n")), (["pgrep", "-x", "VoiceOver"], (1, "")),
                             (["pgrep", "-x", "TextEdit"], (0, "4242\n"))])
        ran, said = self.probe(recorder)
        self.assertTrue(ran)
        self.assertEqual(recorder.commands(), ["sw_vers", "automationmodetool", *self.PROGRAM_STEPS, "killall TextEdit",
                                               *self.BUNDLE_STEPS, "killall TextEdit"])
        compiled, opened = recorder.call("xcrun swiftc"), recorder.call("open -a TextEdit")
        self.assertEqual(compiled["command"], voprobe.compile_command(self.scratch / "voiceover-service-probe", DEVELOPER))
        self.assertEqual(compiled["seconds"], voprobe.COMPILE_SECONDS)
        self.assertEqual(Path(opened["command"][-1]).read_text(encoding="utf-8"), voprobe.TEXT)
        self.assertIn("VoiceOver was not running afterwards", said)
        self.assertIn("TextEdit was still running (pid 4242)", said)

    def test_only_the_program_and_the_bundles_test_get_the_variable_each_under_its_limit_with_its_output_in_the_log(self):
        recorder = Recorder([(["xcode-select"], (0, DEVELOPER)), (["pgrep"], (1, ""))])
        self.probe(recorder)
        program, test = recorder.call("voiceover-service-probe"), recorder.call("xcodebuild test")
        self.assertEqual(program["environment"], {**self.environment, voprobe.VARIABLE: "1"})
        self.assertEqual((program["seconds"], program["capture"]), (voprobe.RUN_SECONDS, False))
        # The test runner takes its variables with xcodebuild's TEST_RUNNER_ prefix, which it drops.
        self.assertEqual(test["environment"], {**self.environment, voprobe.RUNNER_VARIABLE: "1",
                                               voprobe.RUNNER_APP_VARIABLE: voprobe.TEXTEDIT})
        self.assertEqual((test["seconds"], test["capture"]), (voprobe.UI_RUN_SECONDS, False))
        self.assertEqual(recorder.call("xcodebuild build")["seconds"], voprobe.APP_BUILD_SECONDS)
        self.assertTrue(all(call["environment"] is None for call in recorder.calls
                            if call is not program and call is not test))

    def test_the_bundles_test_launches_the_mac_app_that_was_built_and_it_is_ended_afterwards(self):
        app = self.scratch / "app-DerivedData" / "Build" / "Products" / "Debug" / "TextMouth.app"
        app.mkdir(parents=True)
        recorder = Recorder([(["xcode-select"], (0, DEVELOPER)), (["pgrep", "-x", "TextMouth"], (0, "99\n")),
                             (["pgrep"], (1, ""))])
        ran, said = self.probe(recorder)
        self.assertTrue(ran)
        self.assertEqual(recorder.call("xcodebuild test")["environment"][voprobe.RUNNER_APP_VARIABLE], str(app))
        self.assertEqual(recorder.commands()[-3:], ["pgrep -x VoiceOver", "pgrep -x TextMouth", "killall TextMouth"])
        self.assertIn("VOPROBE mac build the Mac app: exit 0", said)
        self.assertIn("TextMouth was still running (pid 99)", said)

    def test_a_failed_build_of_the_mac_app_leaves_the_bundles_test_to_launch_textedit_and_says_why(self):
        log = "CompileSwift normal arm64 Reader.swift\nReader.swift:3:5: error: cannot find 'x' in scope\n** BUILD FAILED **"
        recorder = Recorder([(["xcode-select"], (0, DEVELOPER)), (["pgrep"], (1, "")), (["xcodebuild", "build"], (65, log))])
        ran, said = self.probe(recorder)
        self.assertTrue(ran)
        self.assertEqual(recorder.call("xcodebuild test")["environment"][voprobe.RUNNER_APP_VARIABLE], voprobe.TEXTEDIT)
        self.assertIn("build the Mac app: exit 65", said)
        self.assertIn("so the bundle's test launches TextEdit; Reader.swift:3:5: error: cannot find 'x' in scope", said)

    def test_a_project_that_was_not_generated_builds_and_tests_nothing(self):
        recorder = Recorder([(["xcode-select"], (0, DEVELOPER)), (["pgrep"], (1, "")),
                             (["xcodegen"], (1, "Spec validation error"))])
        ran, said = self.probe(recorder)
        self.assertTrue(ran)
        self.assertEqual(recorder.commands()[-1], "xcodegen generate")
        self.assertIn("generate the bundle's project: exit 1 Spec validation error", said)
        self.assertTrue((self.scratch / "project").is_dir(), "XcodeGen is given a folder that exists")

    def test_the_program_runs_once_whatever_it_answers_and_the_bundle_runs_after_it(self):
        # No second try: words need none, a run stopped at its limit would only hang again, and a refusal would refuse again.
        for answer in ((0, ""), (1, ""), (None, "(timed out)"), (2, ""), (3, "")):
            with self.subTest(answer=answer):
                recorder = Recorder([(["xcode-select"], (0, DEVELOPER)),
                                     ([str(self.scratch / "voiceover-service-probe")], answer), (["pgrep"], (1, ""))])
                ran, _ = self.probe(recorder)
                self.assertTrue(ran)
                commands = recorder.commands()
                self.assertEqual(commands.count("voiceover-service-probe"), 1)
                self.assertEqual(commands[-len(self.BUNDLE_STEPS):], self.BUNDLE_STEPS)

    def test_a_compile_that_fails_runs_no_program_and_the_bundle_still_runs(self):
        recorder = Recorder([(["xcode-select"], (0, DEVELOPER)), (["xcrun", "swiftc"], (1, "error: no such module")),
                             (["pgrep"], (1, ""))])
        ran, said = self.probe(recorder)
        self.assertTrue(ran)
        self.assertEqual(recorder.commands(), ["sw_vers", "automationmodetool", "xcode-select", "xcrun swiftc",
                                               *self.BUNDLE_STEPS])
        self.assertIn("swiftc: exit 1", said)
        self.assertIn("error: no such module", said)

    def test_with_no_developer_folder_no_program_is_compiled_and_the_bundle_still_runs(self):
        recorder = Recorder([(["xcode-select"], (2, "xcode-select: error: no developer tools")), (["pgrep"], (1, ""))])
        ran, said = self.probe(recorder)
        self.assertTrue(ran)
        self.assertEqual(recorder.commands(), ["sw_vers", "automationmodetool", "xcode-select", *self.BUNDLE_STEPS])
        self.assertIn("nothing compiled", said)

    def test_the_mac_app_is_built_debug_and_unsigned_and_the_bundle_is_tested_from_the_project_generated_for_it(self):
        derived = self.scratch / "app-DerivedData"
        build = voprobe.app_build_command(derived)
        self.assertEqual(build[:2], ["xcodebuild", "build"])
        for option, value in (("-project", str(ROOT / "TextMouth.xcodeproj")), ("-scheme", "TextMouth"),
                              ("-configuration", "Debug"), ("-destination", "platform=macOS"),
                              ("-derivedDataPath", str(derived))):
            self.assertEqual(build[build.index(option) + 1], value)
        self.assertIn("CODE_SIGNING_ALLOWED=NO", build)
        recorder = Recorder([(["xcode-select"], (0, DEVELOPER)), (["pgrep"], (1, ""))])
        self.probe(recorder)
        folder = self.scratch / "project"
        self.assertEqual(recorder.call("xcodegen generate")["command"],
                         ["xcodegen", "generate", "--spec", str(voprobe.UI_SPEC), "--project", str(folder)])
        self.assertEqual(recorder.call("xcodebuild build")["command"], build)
        test = recorder.call("xcodebuild test")["command"]
        self.assertEqual(test, voprobe.ui_test_command(folder / voprobe.UI_PROJECT, self.scratch / "bundle-DerivedData"))
        self.assertEqual(test[:2], ["xcodebuild", "test"])
        for option, value in (("-project", str(folder / voprobe.UI_PROJECT)), ("-scheme", voprobe.UI_SCHEME),
                              ("-destination", "platform=macOS"), ("-test-timeouts-enabled", "YES"),
                              ("-default-test-execution-time-allowance", str(voprobe.UI_TEST_ALLOWANCE)),
                              ("-maximum-test-execution-time-allowance", str(voprobe.UI_TEST_ALLOWANCE))):
            self.assertEqual(test[test.index(option) + 1], value)

    def test_the_program_is_built_with_the_shared_record_against_xcuiautomation_where_xcode_keeps_it(self):
        binary = self.scratch / "voiceover-service-probe"
        command = voprobe.compile_command(binary, DEVELOPER)
        library = f"{DEVELOPER}/Platforms/MacOSX.platform/Developer/Library"
        self.assertEqual(command[:3], ["xcrun", "swiftc", "-parse-as-library"])
        self.assertEqual(command[command.index("-F") + 1], f"{library}/Frameworks")
        self.assertEqual(command[command.index("-framework") + 1], "XCUIAutomation")
        # Each run path is passed to the linker as `-Xlinker -rpath -Xlinker <folder>`.
        paths = [command[index + 2] for index, argument in enumerate(command) if argument == "-rpath"]
        self.assertEqual(paths, [f"{library}/Frameworks", f"{library}/PrivateFrameworks",
                                 "/Apps/Xcode-27.app/Contents/SharedFrameworks"])
        self.assertIn(str(voprobe.PROBE_SOURCE), command)
        self.assertIn(str(voprobe.RECORD_SOURCE), command)
        self.assertEqual(command[-2:], ["-o", str(binary)])
        for source in (voprobe.PROBE_SOURCE, voprobe.RECORD_SOURCE):
            self.assertTrue(source.is_file(), f"{source.name} is not where the probe compiles it from")

    def test_a_process_left_running_is_ended_and_one_that_is_not_is_left_alone(self):
        gone = Recorder([(["pgrep"], (1, ""))])
        with contextlib.redirect_stdout(io.StringIO()):
            voprobe.stop_if_running("VoiceOver", gone)
        self.assertEqual([call["command"] for call in gone.calls], [["pgrep", "-x", "VoiceOver"]])
        left = Recorder([(["pgrep"], (0, "77\n"))])
        with contextlib.redirect_stdout(io.StringIO()):
            voprobe.stop_if_running("VoiceOver", left)
        self.assertEqual([call["command"] for call in left.calls], [["pgrep", "-x", "VoiceOver"], ["killall", "VoiceOver"]])


class TheSwiftProbesTests(unittest.TestCase):
    """The guards each Swift probe keeps, read from its source: they read the one variable and never set it, leave a VoiceOver
    that is on already alone, and turn VoiceOver off after turning it on."""

    def position(self, code, pattern, name):
        """Where `pattern` (a regular expression) first matches in `code`; fails, naming `name`, when it does not."""
        found = re.search(pattern, code)
        self.assertIsNotNone(found, f"{name}: no {pattern!r}")
        return found.start()

    def test_every_probe_reads_the_one_variable_and_none_sets_it(self):
        for path in (IPHONE_PROBE, MAC_PROBE, MAC_UI_PROBE):
            with self.subTest(probe=path.name):
                code = code_of(path)
                self.assertIn(f'"{voprobe.VARIABLE}"', code)
                self.assertRegex(code, r'environment\[(Self\.)?probeVariable\] == "1"')
                self.assertNotRegex(code, r"\b(setenv|putenv|unsetenv)\b")

    def bodies_of_tests(self, code):
        """{name: body} of each test method of an interface test class: from its `func test` line to the next `func`."""
        starts = [found for found in re.finditer(r"\bfunc (\w+)\(", code)]
        tests = {}
        for index, found in enumerate(starts):
            if found.group(1).startswith("test"):
                end = starts[index + 1].start() if index + 1 < len(starts) else len(code)
                tests[found.group(1)] = code[found.start():end]
        return tests

    def test_each_interface_test_skips_before_it_touches_voiceover_and_has_it_turned_off_however_it_ends(self):
        # The iPhone's probe and focus test, and the Mac's bundle's test.
        for path, least in ((IPHONE_PROBE, 2), (MAC_UI_PROBE, 1)):
            tests = self.bodies_of_tests(code_of(path))
            self.assertGreaterEqual(len(tests), least, f"{path.name} holds its tests")
            for name, body in tests.items():
                with self.subTest(test=name):
                    flag = self.position(body, r'XCTSkipUnless\((ProcessInfo\.processInfo\.)?environment\[Self\.probeVariable\] == "1"',
                                         "flag")
                    service = self.position(body, r"XCUIDevice\.shared\.voiceOverService", "the service")
                    already_on = self.position(body, r"XCTSkipIf\(service\.isEnabled", "the check that VoiceOver is off")
                    teardown = self.position(body, r"turnVoiceOverOffAtTheEnd\(service", "the teardown that turns VoiceOver off")
                    enable = self.position(body, r"service\.enable\(\)", "enable")
                    self.assertLess(flag, service, "the skip without the variable comes before the service is reached")
                    self.assertLess(already_on, enable, "a VoiceOver that is on already is left alone")
                    self.assertLess(teardown, enable, "the teardown that turns VoiceOver off is in place before it is turned on")

    def test_the_mac_bundles_test_asks_the_system_too_whether_voiceover_is_on_and_launches_only_the_app_it_is_handed(self):
        code = code_of(MAC_UI_PROBE)
        self.assertRegex(code, r"XCTSkipIf\(service\.isEnabled \|\| NSWorkspace\.shared\.isVoiceOverEnabled,")
        launch = self.position(code, r"XCUIApplication\(url: URL\(fileURLWithPath: path\)\)", "the launch of the app handed")
        self.assertLess(self.position(code, r"XCTSkipIf\(service\.isEnabled", "the check"), launch)
        self.assertNotRegex(code, r"XCUIApplication\(\)", "the bundle names no target application")
        # The variable that names the app, as the script hands it to the test runner.
        self.assertIn(f'"{voprobe.RUNNER_APP_VARIABLE.removeprefix("TEST_RUNNER_")}"', code)

    def test_the_shared_teardown_turns_voiceover_off_whatever_the_budget_says(self):
        # The helper every interface test calls, on both platforms: a teardown block whose first call turns VoiceOver off.
        code = code_of(TEARDOWN)
        helper = code[self.position(code, r"func turnVoiceOverOffAtTheEnd\(", "the helper"):]
        self.assertRegex(helper, r'addTeardownBlock \{\s*record\.action\("disable", ignoringBudget: true\) \{ try service\.disable\(\) \}')

    def test_the_mac_program_refuses_before_it_touches_voiceover_and_turns_it_off_after_its_walk(self):
        code = code_of(MAC_PROBE)
        flag = self.position(code, r'environment\["GITHUB_ACTIONS"\] == "true"', "the runner check")
        on_already = self.position(code, r"guard !NSWorkspace\.shared\.isVoiceOverEnabled", "the system's check")
        service = self.position(code, r"XCUIDevice\.shared\.voiceOverService", "the service")
        service_on = self.position(code, r"guard !service\.isEnabled", "the service's check")
        enable = self.position(code, r"service\.enable\(\)", "enable")
        walk = self.position(code, r"record\.walk\(service", "the walk")
        disable = self.position(code, r'action\("disable", ignoringBudget: true\) \{ try service\.disable\(\) \}', "disable")
        self.assertLess(flag, service)
        self.assertLess(on_already, service)
        self.assertLess(service_on, enable)
        self.assertLess(walk, disable, "VoiceOver is turned off after the walk, whatever the budget says")


class TheBundlesProjectTests(unittest.TestCase):
    """The Mac's UI-testing bundle is in a project of its own, generated only by the script, and names no app: no project
    or scheme of the development Mac takes it in, so nothing there can build or run it."""

    def setUp(self):
        self.spec = voprobe.UI_SPEC.read_text(encoding="utf-8")

    def test_its_project_and_scheme_are_the_ones_the_script_tests(self):
        self.assertIn(f"\nname: {Path(voprobe.UI_PROJECT).stem}\n", self.spec)
        self.assertIn(f"\n  {voprobe.UI_SCHEME}:\n    type: bundle.ui-testing\n    platform: macOS\n", self.spec)
        self.assertIn(f"\n    scheme:\n      testTargets:\n        - {voprobe.UI_SCHEME}\n", self.spec)

    def test_it_names_no_app_and_depends_on_nothing(self):
        # A UI-testing bundle that names the Mac app as its target joins the scheme Xcode makes for the app, which
        # `make test` runs whole (VoiceOverMacProbe.yml).
        for word in ("TEST_TARGET_NAME", "TEST_HOST", "dependencies"):
            with self.subTest(word=word):
                self.assertNotIn(word, self.spec)

    def test_its_sources_are_the_mac_test_and_the_shared_record_and_teardown_all_outside_its_folder(self):
        folder = voprobe.UI_SPEC.parent
        sources = [(folder / source).resolve() for source in re.findall(r"^      - (\S+\.swift)$", self.spec, re.MULTILINE)]
        self.assertEqual(sources, [MAC_UI_PROBE, voprobe.RECORD_SOURCE, TEARDOWN])
        for source in sources:
            self.assertTrue(source.is_file(), f"{source.name} is not where the spec says")
        # XcodeGen writes a wrong path for a source in the spec's own folder when the project is generated elsewhere.
        self.assertEqual(list(folder.glob("*.swift")), [])

    def test_no_project_of_the_development_mac_takes_it_in(self):
        for name in ("project.yml", "TextMouth.xcodeproj/project.pbxproj"):
            with self.subTest(file=name):
                self.assertNotIn(MAC_UI_PROBE.stem, (ROOT / name).read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
