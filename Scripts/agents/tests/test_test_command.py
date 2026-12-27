"""Tests of test_command.py: the one place the hosted tests' command is made.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Pin the arguments the full suite and GitHub runner pass to xcodebuild and run-area.py.
"""
import subprocess
import unittest
from pathlib import Path

from heavy_lock_case import HeavyLockTestCase  # noqa: F401  (puts the scripts' folder on the path)
import run_suite  # noqa: E402
import test_command  # noqa: E402

# The full suite's command as run_suite.py spelled it before it took the command from test_command.
OLD_SUITE_COMMAND = ["xcodebuild", "test", "-project", "TextMouth.xcodeproj", "-scheme", "TextMouth",
                     "-destination", "platform=macOS", "-parallel-testing-enabled", "NO",
                     "CODE_SIGNING_ALLOWED=NO", "SWIFT_STRICT_CONCURRENCY=complete",
                     "-derivedDataPath", "build/DerivedData"]
# What a failing test is given since November 15, 2026: up to three tries in all, Xcode's own retry.
RETRY_WORDS = ["-retry-tests-on-failure", "-test-iterations", "3"]
RETRY_ARGUMENTS_AS_RUN_AREA_TAKES_THEM = ["--xcodebuild-arg=-retry-tests-on-failure",
                                          "--xcodebuild-arg=-test-iterations", "--xcodebuild-arg=3"]


class FullSuiteCommandTests(unittest.TestCase):
    """The orchestrator's full suite."""

    def test_the_command_is_what_run_suite_ran_before(self):
        self.assertEqual(test_command.full_suite_command("build/DerivedData"), [*OLD_SUITE_COMMAND, *RETRY_WORDS])

    def test_run_suite_takes_its_command_from_here(self):
        self.assertEqual(run_suite.COMMAND, [*OLD_SUITE_COMMAND, *RETRY_WORDS])

    def test_a_failing_test_is_tried_up_to_three_times_in_all(self):
        command = test_command.full_suite_command("/d")
        self.assertIn("-retry-tests-on-failure", command)
        self.assertEqual(command[command.index("-test-iterations") + 1], "3")

    def test_a_result_bundle_is_added_at_the_end_when_asked_for(self):
        command = test_command.full_suite_command("/d", "/r/result.xcresult")
        self.assertEqual(command[-2:], ["-resultBundlePath", "/r/result.xcresult"])
        self.assertEqual(command[:-2], [*OLD_SUITE_COMMAND[:-1], "/d", *RETRY_WORDS])

    def test_the_suite_signs_nothing_and_does_not_run_in_parallel(self):
        command = test_command.full_suite_command("/d")
        self.assertIn("CODE_SIGNING_ALLOWED=NO", command)
        self.assertEqual(command[command.index("-parallel-testing-enabled") + 1], "NO")


class AreaCommandTests(unittest.TestCase):
    """The runner's selection of areas and classes."""

    def test_areas_and_classes_make_the_runner_command(self):
        self.assertEqual(
            test_command.area_command(["feeds", "logs"], ["FooTests", "BarTests"], "/d", "/l"),
            ["python3", "-I", "Scripts/test/run-area.py", "feeds", "logs", "--classes", "FooTests,BarTests",
             "--jobs", "2", "--no-slot", "--derived-data", "/d", "--log", "/l",
             *RETRY_ARGUMENTS_AS_RUN_AREA_TAKES_THEM])

    def test_all_stands_for_everything_and_drops_the_classes(self):
        command = test_command.area_command(["feeds", "all"], ["FooTests"], "/d", "/l")
        self.assertEqual(command[3:5], ["all", "--jobs"])
        self.assertNotIn("--classes", command)

    def test_classes_alone_need_no_area(self):
        command = test_command.area_command([], ["FooTests"], "/d", "/l")
        self.assertEqual(command[2:5], ["Scripts/test/run-area.py", "--classes", "FooTests"])

    def test_jobs_and_the_build_slot_are_the_callers_to_choose(self):
        self.assertNotIn("--bundles-beside", test_command.area_command(["feeds"], [], "/d", "/l"))
        self.assertIn("--bundles-beside", test_command.area_command(["feeds"], [], "/d", "/l", beside=True))
        self.assertNotIn("--needed-files", test_command.area_command([], ["FooTests"], "/d", "/l"))
        self.assertIn("--needed-files", test_command.area_command([], ["FooTests"], "/d", "/l", needed_files=True))
        command = test_command.area_command(["feeds"], [], "/d", "/l", jobs=3, slot=True)
        self.assertEqual(command[command.index("--jobs") + 1], "3")
        self.assertNotIn("--no-slot", command)

    def test_extra_xcodebuild_arguments_are_passed_with_an_equals_sign(self):
        command = test_command.area_command(["feeds"], [], "/d", "/l", extra=["-test-timeouts-enabled", "YES"])
        self.assertEqual(command[-2:], ["--xcodebuild-arg=-test-timeouts-enabled", "--xcodebuild-arg=YES"])
        self.assertEqual(command[-5:-2], RETRY_ARGUMENTS_AS_RUN_AREA_TAKES_THEM)

    def test_extra_arguments_reach_the_full_suite_before_its_result_bundle(self):
        command = test_command.full_suite_command("/d", "/r.xcresult", extra=["-test-timeouts-enabled", "YES"])
        self.assertEqual(command[-4:], ["-test-timeouts-enabled", "YES", "-resultBundlePath", "/r.xcresult"])

    def test_the_command_is_made_of_plain_strings(self):
        command = test_command.area_command(["feeds"], [], Path("/d"), Path("/l"))
        self.assertTrue(all(isinstance(word, str) for word in command))


class DryRunTests(unittest.TestCase):
    """The area command is one run-area.py really accepts."""

    def test_run_area_accepts_the_command_the_runner_builds(self):
        root = Path(test_command.AGENTS).parents[1]
        if not (root / "Scripts" / "test" / "run-area.py").exists():
            self.skipTest("this checkout has no run-area.py")
        command = test_command.area_command(["stats", "logs"], ["CountWordingTests"], "/tmp/none", "/tmp/none.log")
        # A dry run prints the xcodebuild command and builds nothing.
        dry = subprocess.run([*command, "--dry-run"], cwd=root, capture_output=True, text=True)
        self.assertEqual(dry.returncode, 0, dry.stderr)
        self.assertIn("xcodebuild test", dry.stdout)
        self.assertIn("-only-testing:TextMouthProductionTests/CountWordingTests", dry.stdout)

    def test_an_extra_parallel_option_replaces_the_default_in_both_commands_since_xcodebuild_refuses_a_repeat(self):
        extra = ["-parallel-testing-enabled", "YES", "-parallel-testing-worker-count", "2"]
        full = test_command.full_suite_command("/tmp/d", extra=extra)
        self.assertEqual(full.count("-parallel-testing-enabled"), 1)
        self.assertEqual(full[full.index("-parallel-testing-enabled") + 1], "YES")
        plain = test_command.full_suite_command("/tmp/d")
        self.assertEqual(plain[plain.index("-parallel-testing-enabled") + 1], "NO", "the default stays when none is asked for")
        root = Path(test_command.AGENTS).parents[1]
        if not (root / "Scripts" / "test" / "run-area.py").exists():
            self.skipTest("this checkout has no run-area.py")
        command = test_command.area_command(["stats"], [], "/tmp/none", "/tmp/none.log", extra=extra)
        dry = subprocess.run([*command, "--dry-run"], cwd=root, capture_output=True, text=True)
        self.assertEqual(dry.returncode, 0, dry.stderr)
        self.assertEqual(dry.stdout.count("-parallel-testing-enabled"), 1, dry.stdout)
        self.assertIn("-parallel-testing-enabled YES", dry.stdout)


if __name__ == "__main__":
    unittest.main()
