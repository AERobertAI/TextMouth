"""Tests of bundles_beside.py: `xcodebuild test` made into a build and two test runs side by side (TL93).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

A stand-in for xcodebuild prints the suite lines of the bundle it is asked for and records when it began and ended.
"""
import os
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

TOOL = Path(__file__).resolve().parents[1] / "bundles_beside.py"
sys.path.insert(0, str(TOOL.parent))
import bundles_beside  # noqa: E402  (imported by path, after sys.path is set)
import test_bundles  # noqa: E402

# The stand-in: `stand_in.py FOLDER test ARGUMENT...`. It writes "begin NAME" and "end NAME" to FOLDER/events. NAME is
# build, hosted, or module, and FOLDER/NAME.py, when there, runs in between and may set `tests`, `failures`, and `status`.
STAND_IN = r'''
import pathlib, sys, time
folder, action, rest = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3:]
name = "build" if action == "build-for-testing" else "module" if "-only-testing:TextMouthModuleTests" in rest else "hosted"

def event(text):
    """Adds a line to the events."""
    with open(folder / "events", "a") as events:
        events.write(text + "\n")

def wait_for(text):
    """Waits, 10 seconds at most, until the events hold `text`."""
    for _ in range(200):
        if text in (folder / "events").read_text().splitlines():
            return
        time.sleep(0.05)
    event("never saw " + text)

def show(line):
    """Prints a line at once."""
    print(line, flush=True)

event("begin " + name)
tests, failures, status = 2, 0, 0
if (folder / (name + ".py")).exists():
    exec((folder / (name + ".py")).read_text())
if name == "build":
    show("** TEST BUILD SUCCEEDED **")
else:
    bundle = {"module": "TextMouthModuleTests", "hosted": "TextMouthProductionTests"}[name]
    show(f"Test Suite '{bundle}.xctest' {'failed' if failures else 'passed'} at 2026-12-23 13:00:00.000.")
    show(f"\t Executed {tests} tests, with {failures} failures (0 unexpected) in 1.000 (1.000) seconds")
event("end " + name)
sys.exit(status)
'''
# The hosted run's lines around the class the module tests wait for.
PITCH_ENDS = 'show("Test Suite \'AudioPitchPlaybackTests\' passed at 2026-12-23 13:00:00.000.")\n'


class BundlesBesideTests(unittest.TestCase):
    """The three commands, their order, and the one result of the two runs."""

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.folder = Path(temporary.name)
        (self.folder / "stand_in.py").write_text(STAND_IN)

    def command(self):
        """The tool's own command line, with the stand-in for xcodebuild."""
        return [sys.executable, "-I", "-B", str(TOOL), sys.executable, str(self.folder / "stand_in.py"), str(self.folder),
                "test", "-scheme", "TextMouth"]

    def run_tool(self, **scripts):
        """Runs the tool with a script for each part named in `scripts`; returns (its exit status, its output)."""
        for name, script in scripts.items():
            (self.folder / f"{name}.py").write_text(script)
        done = subprocess.run(self.command(), capture_output=True, text=True, timeout=60)
        return done.returncode, done.stdout + done.stderr

    def events(self):
        """What the stand-ins recorded, in order."""
        return (self.folder / "events").read_text().splitlines()

    def test_the_command_becomes_a_build_and_two_runs_that_share_every_test(self):
        build, hosted, module = bundles_beside.three_commands(["xcodebuild", "test", "-scheme", "TextMouth"])
        self.assertEqual(build, ["xcodebuild", "build-for-testing", "-scheme", "TextMouth"])
        # One leaves out exactly what the other runs, so a bundle added later runs too.
        self.assertEqual(hosted, ["xcodebuild", "test-without-building", "-scheme", "TextMouth",
                                  "-skip-testing:TextMouthModuleTests"])
        self.assertEqual(module, ["xcodebuild", "test-without-building", "-scheme", "TextMouth",
                                  "-only-testing:TextMouthModuleTests"])

    def test_a_command_that_cannot_be_two_runs_is_refused(self):
        for command in (["xcodebuild", "build"], ["xcodebuild", "test", "-only-testing:TextMouthModuleTests/ATests"],
                        ["xcodebuild", "test", "-resultBundlePath", "a.xcresult"]):
            with self.assertRaises(SystemExit, msg=command) as refused:
                bundles_beside.three_commands(command)
            self.assertIn("bundles_beside:", str(refused.exception))

    def test_the_names_are_the_projects(self):
        root = TOOL.parents[2]
        self.assertIn(f"\n  {bundles_beside.MODULE_BUNDLE}:\n", (root / "project.yml").read_text(encoding="utf-8"))
        self.assertTrue((root / "TextMouthProductionTests" / f"{bundles_beside.START_AFTER}.swift").exists())

    def test_the_module_tests_run_beside_the_hosted_ones_once_the_pitch_tests_have_ended(self):
        status, output = self.run_tool(
            hosted='time.sleep(0.5)\nevent("pitch tests end")\n' + PITCH_ENDS + 'wait_for("end module")\n')
        self.assertEqual(status, 0, output)
        self.assertEqual(self.events(), ["begin build", "end build", "begin hosted", "pitch tests end", "begin module",
                                         "end module", "end hosted"])

    def test_the_module_tests_still_run_when_the_pitch_tests_never_show(self):
        status, output = self.run_tool()
        self.assertEqual(status, 0, output)
        self.assertEqual(self.events()[-2:], ["begin module", "end module"])

    def test_the_log_holds_each_bundles_lines_whole_and_the_module_tests_last(self):
        _, output = self.run_tool(hosted=PITCH_ENDS + 'wait_for("end module")\n', module="tests = 7\n")
        self.assertEqual([(name, totals.tests) for name, totals in test_bundles.bundle_totals(output.splitlines()).items()],
                         [("TextMouthProductionTests", 2), ("TextMouthModuleTests", 7)])

    def test_a_failure_of_either_run_fails_and_loses_no_line_of_the_other(self):
        for failing in ("hosted", "module"):
            with self.subTest(failing=failing):
                for script in self.folder.glob("[hm]*.py"):
                    script.unlink()
                status, output = self.run_tool(**{failing: "failures, status = 1, 65\n"})
                self.assertEqual(status, 65)
                self.assertEqual(len(test_bundles.bundle_totals(output.splitlines())), 2, output)

    def test_a_failed_build_runs_no_test(self):
        status, _ = self.run_tool(build="sys.exit(65)\n")
        self.assertEqual(status, 65)
        self.assertEqual(self.events(), ["begin build"])

    def test_a_run_that_executes_no_test_fails_though_xcodebuild_calls_it_a_success(self):
        for empty, name in (("hosted", "the hosted run"), ("module", "TextMouthModuleTests")):
            with self.subTest(empty=empty):
                for script in self.folder.glob("[hm]*.py"):
                    script.unlink()
                status, output = self.run_tool(**{empty: "tests = 0\n"})
                self.assertEqual(status, 1)
                self.assertIn(f"bundles_beside: error: {name} executed no tests", output)

    def test_a_tool_told_to_stop_stops_both_runs(self):
        write_pid = '(folder / (name + ".pid")).write_text(str(__import__("os").getpid()))\n'
        (self.folder / "hosted.py").write_text(write_pid + PITCH_ENDS + "time.sleep(30)\n")
        (self.folder / "module.py").write_text(write_pid + "event('module sleeps')\ntime.sleep(30)\n")
        tool = subprocess.Popen(self.command(), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.addCleanup(tool.kill)
        deadline = time.monotonic() + 20
        while time.monotonic() < deadline and not (
                (self.folder / "events").exists() and "module sleeps" in self.events()):
            time.sleep(0.05)
        tool.send_signal(signal.SIGTERM)
        self.assertEqual(tool.wait(timeout=10), 128 + signal.SIGTERM)
        for name in ("hosted", "module"):
            with self.assertRaises(ProcessLookupError, msg=f"the {name} run was left running"):
                os.kill(int((self.folder / f"{name}.pid").read_text()), 0)


if __name__ == "__main__":
    unittest.main()
