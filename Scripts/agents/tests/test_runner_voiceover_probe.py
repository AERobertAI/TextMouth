"""Tests of runner_voiceover_probe.py: TL50's VoiceOver probes, which turn VoiceOver on, and so may run only on a GitHub
runner, for a request sent by hand.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

No test compiles or runs a probe, opens an app, or touches VoiceOver: every command goes to a stand-in that records it, and
the Swift probes are only read.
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
# The two Swift probes: the iPhone's interface test and the Mac's plain program.
IPHONE_PROBE = ROOT / "TextMouthiOSUITests" / "VoiceOverProbeUITests.swift"
MAC_PROBE = voprobe.PROBE_SOURCE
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
    NAMING_WORDS = {"open": 3, "xcrun": 2, "pgrep": 3, "killall": 2, "sudo": 3}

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
    """The Mac's probe compiles, opens, and runs nothing off a GitHub runner, and on one does each step in order."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.scratch = Path(folder.name) / "voiceover-probe"
        # TextEdit's moment to open the file is not waited for here.
        patcher = mock.patch.object(voprobe, "OPEN_SECONDS", 0)
        patcher.start()
        self.addCleanup(patcher.stop)

    def probe(self, environment, recorder):
        """Runs the probe with `recorder` for every command; returns (what it returned, what it printed)."""
        said = io.StringIO()
        with contextlib.redirect_stdout(said):
            ran = voprobe.probe(self.scratch, environment=environment, run=recorder)
        return ran, said.getvalue()

    def test_off_a_github_runner_it_compiles_opens_and_runs_nothing(self):
        # The development Mac: the program would take over the user's own VoiceOver.
        for environment in ({}, {"GITHUB_ACTIONS": "false"}, {"GITHUB_ACTIONS": "TRUE"}, {"GITHUB_ACTIONS": "1"},
                            {"CI": "true"}):
            with self.subTest(environment=environment):
                recorder = Recorder()
                ran, said = self.probe(environment, recorder)
                self.assertFalse(ran)
                self.assertEqual(recorder.calls, [], "no command may run")
                self.assertFalse(self.scratch.exists(), "nothing is written")
                self.assertIn("VOPROBE mac not a GitHub runner", said)

    def test_on_a_runner_it_compiles_opens_the_text_runs_the_program_and_ends_what_is_left_running(self):
        recorder = Recorder([(["xcode-select"], (0, DEVELOPER + "\n")), (["pgrep", "-x", "VoiceOver"], (1, "")),
                             (["pgrep", "-x", "TextEdit"], (0, "4242\n"))])
        ran, said = self.probe({"GITHUB_ACTIONS": "true", "HOME": "/Users/runner"}, recorder)
        self.assertTrue(ran)
        self.assertEqual(recorder.commands(), ["sw_vers", "xcode-select", "xcrun swiftc", "open -a TextEdit",
                                               "automationmodetool", "voiceover-service-probe", "pgrep -x VoiceOver",
                                               "pgrep -x TextEdit", "killall TextEdit"])
        compiled, opened, program = recorder.calls[2], recorder.calls[3], recorder.calls[5]
        self.assertEqual(compiled["command"], voprobe.compile_command(self.scratch / "voiceover-service-probe", DEVELOPER))
        self.assertEqual(compiled["seconds"], voprobe.COMPILE_SECONDS)
        document = Path(opened["command"][-1])
        self.assertEqual(document.read_text(encoding="utf-8"), voprobe.TEXT)
        # The program, and only the program, gets the variable, beside the step's own environment; its output goes to the log.
        self.assertEqual(program["environment"], {"GITHUB_ACTIONS": "true", "HOME": "/Users/runner", voprobe.VARIABLE: "1"})
        self.assertEqual((program["seconds"], program["capture"]), (voprobe.RUN_SECONDS, False))
        self.assertTrue(all(call["environment"] is None for call in recorder.calls if call is not program))
        self.assertIn("VoiceOver was not running afterwards", said)
        self.assertIn("TextEdit was still running (pid 4242)", said)

    def program_answering(self, answer):
        """A Recorder whose program (by its path in the scratch folder) answers `answer`, (status, output), every time."""
        return Recorder([(["xcode-select"], (0, DEVELOPER)), ([str(self.scratch / "voiceover-service-probe")], answer),
                         (["pgrep"], (1, ""))])

    def test_a_program_that_got_no_words_runs_once_more_after_automation_mode_is_turned_on(self):
        recorder = self.program_answering((voprobe.NO_WORDS, ""))
        ran, said = self.probe({"GITHUB_ACTIONS": "true"}, recorder)
        self.assertTrue(ran)
        self.assertEqual(recorder.commands()[4:], [
            "automationmodetool", "voiceover-service-probe", "pgrep -x VoiceOver",
            "sudo -n automationmodetool", "automationmodetool", "voiceover-service-probe", "pgrep -x VoiceOver",
            "pgrep -x TextEdit"])
        self.assertEqual(recorder.calls[7]["command"], voprobe.AUTOMATION_ON)
        first, second = (call for call in recorder.calls if call["command"][0].endswith("voiceover-service-probe"))
        self.assertEqual((second["environment"], second["seconds"], second["capture"]),
                         (first["environment"], voprobe.RUN_SECONDS, False), "the second run is the first one again")
        self.assertIn("VOPROBE mac the program with automation mode on ended: exit 1", said)

    def test_a_program_that_spoke_was_stopped_or_refused_is_not_run_again(self):
        # Words need no second try; a run stopped at its limit would only hang again; a refusal would refuse again.
        for answer in ((0, ""), (None, "(timed out)"), (2, ""), (3, "")):
            with self.subTest(answer=answer):
                recorder = self.program_answering(answer)
                self.probe({"GITHUB_ACTIONS": "true"}, recorder)
                commands = recorder.commands()
                self.assertEqual(commands.count("voiceover-service-probe"), 1)
                self.assertNotIn("sudo -n automationmodetool", commands, "automation mode is left as the runner has it")

    def test_a_compile_that_fails_opens_and_runs_nothing(self):
        recorder = Recorder([(["xcode-select"], (0, DEVELOPER)), (["xcrun", "swiftc"], (1, "error: no such module"))])
        ran, said = self.probe({"GITHUB_ACTIONS": "true"}, recorder)
        self.assertFalse(ran)
        self.assertEqual(recorder.commands(), ["sw_vers", "xcode-select", "xcrun swiftc"])
        self.assertIn("swiftc: exit 1", said)
        self.assertIn("error: no such module", said)

    def test_with_no_developer_folder_nothing_is_compiled(self):
        recorder = Recorder([(["xcode-select"], (2, "xcode-select: error: no developer tools"))])
        ran, said = self.probe({"GITHUB_ACTIONS": "true"}, recorder)
        self.assertFalse(ran)
        self.assertEqual(recorder.commands(), ["sw_vers", "xcode-select"])
        self.assertIn("nothing compiled", said)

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

    def test_both_probes_read_the_one_variable_and_neither_sets_it(self):
        for path in (IPHONE_PROBE, MAC_PROBE):
            with self.subTest(probe=path.name):
                code = code_of(path)
                self.assertIn(f'"{voprobe.VARIABLE}"', code)
                self.assertRegex(code, r'environment\[(Self\.)?probeVariable\] == "1"')
                self.assertNotRegex(code, r"\b(setenv|putenv|unsetenv)\b")

    def iphone_tests(self, code):
        """{name: body} of each test method of the iPhone's probe class: from its `func test` line to the next `func`."""
        starts = [found for found in re.finditer(r"\bfunc (\w+)\(", code)]
        tests = {}
        for index, found in enumerate(starts):
            if found.group(1).startswith("test"):
                end = starts[index + 1].start() if index + 1 < len(starts) else len(code)
                tests[found.group(1)] = code[found.start():end]
        return tests

    def test_each_iphone_test_skips_before_it_touches_voiceover_and_has_it_turned_off_however_it_ends(self):
        code = code_of(IPHONE_PROBE)
        tests = self.iphone_tests(code)
        self.assertGreaterEqual(len(tests), 2, "the probe and the focus test")
        for name, body in tests.items():
            with self.subTest(test=name):
                flag = self.position(body, r"XCTSkipUnless\(ProcessInfo\.processInfo\.environment\[Self\.probeVariable\]", "flag")
                service = self.position(body, r"XCUIDevice\.shared\.voiceOverService", "the service")
                already_on = self.position(body, r"XCTSkipIf\(service\.isEnabled", "the check that VoiceOver is off")
                teardown = self.position(body, r"turnVoiceOverOffAtTheEnd\(service", "the teardown that turns VoiceOver off")
                enable = self.position(body, r"service\.enable\(\)", "enable")
                self.assertLess(flag, service, "the skip without the variable comes before the service is reached")
                self.assertLess(already_on, enable, "a VoiceOver that is on already is left alone")
                self.assertLess(teardown, enable, "the teardown that turns VoiceOver off is in place before it is turned on")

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


if __name__ == "__main__":
    unittest.main()
