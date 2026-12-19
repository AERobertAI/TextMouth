"""Tests of tools_tests.py: the tools tests, several files at a time, with nothing left out unseen.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_tools_tests.py

Each test writes a few small test files into a temporary folder and runs them through the real runner, each in a
process of its own, so the tools tests themselves never run from here.
"""
import contextlib
import io
import sys
import tempfile
import unittest
from pathlib import Path

# tools_tests.py is beside this folder; python3 -I leaves both out of sys.path.
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import tools_tests  # noqa: E402  (imported by path, after sys.path is set)

# A test file with the test methods put in for BODY.
FILE = "import unittest\nfrom pathlib import Path\nimport time\n\n\nclass Case(unittest.TestCase):\n{body}\n"
PASSES = "    def test_{name}(self):\n        pass\n"
FAILS = "    def test_fails(self):\n        self.assertEqual('the words', 'other words')\n"
# Passes only while its partner runs: each writes its own mark and waits for the other's.
MEETS = """    def test_meets(self):
        here = Path(__file__).parent
        (here / "{mine}").write_text("")
        deadline = time.monotonic() + 20
        while not (here / "{other}").exists():
            self.assertLess(time.monotonic(), deadline, "the other file never ran beside this one")
            time.sleep(0.02)
"""


class ToolsTestsRunnerTests(unittest.TestCase):
    """What the runner prints and answers for folders of small test files."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def write(self, name, body):
        """Writes the test file `name` with the test methods `body`."""
        path = self.folder / name
        path.parent.mkdir(exist_ok=True)
        path.write_text(FILE.format(body=body))

    def run_folder(self, jobs=2):
        """Runs the folder. Returns whether the runner called it passed, and what it printed."""
        printed = io.StringIO()
        with contextlib.redirect_stdout(printed):
            passed = tools_tests.run_folder(self.folder, jobs)
        return passed, printed.getvalue()

    def test_everything_passes_and_ends_as_unittest_does(self):
        self.write("test_one.py", PASSES.format(name="a") + PASSES.format(name="b"))
        self.write("test_two.py", PASSES.format(name="c"))
        passed, printed = self.run_folder()
        self.assertTrue(passed, printed)
        # The merge records read the count from this line.
        self.assertRegex(printed, r"(?m)^Ran 3 tests in [\d.]+s\n\nOK$")

    def test_a_failed_file_is_named_with_its_reason(self):
        self.write("test_good.py", PASSES.format(name="a"))
        self.write("test_bad.py", FAILS)
        passed, printed = self.run_folder()
        self.assertFalse(passed)
        self.assertIn("FAILED test_bad.py", printed)
        self.assertIn("'the words' != 'other words'", printed)
        self.assertNotRegex(printed, r"(?m)^OK$")

    def test_a_file_that_cannot_be_loaded_fails(self):
        self.write("test_good.py", PASSES.format(name="a"))
        (self.folder / "test_broken.py").write_text("import a_module_that_is_not_there\n")
        passed, printed = self.run_folder()
        self.assertFalse(passed)
        self.assertIn("FAILED test_broken.py", printed)

    def test_a_file_without_tests_fails(self):
        self.write("test_good.py", PASSES.format(name="a"))
        self.write("test_empty.py", "    pass")
        passed, printed = self.run_folder()
        self.assertFalse(passed)
        self.assertIn("FAILED test_empty.py", printed)

    def test_tests_the_runner_does_not_reach_fail_the_run(self):
        # unittest looks into packages below the folder; the runner runs the folder's own files.
        self.write("test_good.py", PASSES.format(name="a"))
        self.write("below/test_deeper.py", PASSES.format(name="b"))
        (self.folder / "below/__init__.py").write_text("")
        passed, printed = self.run_folder()
        self.assertFalse(passed)
        self.assertIn("1 tests of 2", printed)

    def test_a_folder_without_test_files_fails(self):
        passed, printed = self.run_folder()
        self.assertFalse(passed)
        self.assertIn("no test files", printed)

    def test_two_files_run_at_the_same_time(self):
        self.write("test_left.py", MEETS.format(mine="left", other="right"))
        self.write("test_right.py", MEETS.format(mine="right", other="left"))
        passed, printed = self.run_folder(jobs=2)
        self.assertTrue(passed, printed)

    def test_the_default_folder_is_the_tools_tests(self):
        self.assertEqual(tools_tests.TESTS, Path(__file__).resolve().parent)


if __name__ == "__main__":
    unittest.main()
