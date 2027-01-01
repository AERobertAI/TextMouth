"""The lints of the tests, run in a small repository that has a file in each folder of tests."""
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import testkit_path  # noqa: F401  (puts Scripts/test on the path)
import testkit

ROOT = Path(__file__).resolve().parents[3]
LINTS = ROOT / "Scripts/test"
# The folders of the interface tests. Each is a source of a target: in project.yml, and in the Mac's own project.
INTERFACE_TESTS = {"TextMouthiOSUITests": "project.yml", "TextMouthMacUITests": "Scripts/agents/mac-ui/MacUITests.yml"}
FOLDERS = (*testkit.MAC_TEST_SOURCES, *INTERFACE_TESTS)


class LintFoldersTests(unittest.TestCase):
    """A line that a branch changes is read in whichever folder it stands."""

    def setUp(self):
        """Commits an assertion in every folder as `main`, then begins a branch."""
        holder = tempfile.TemporaryDirectory()
        self.addCleanup(holder.cleanup)
        self.root = Path(holder.name)
        self.git("init", "-q", "-b", "main")
        self.write_everywhere("func check() {\n    XCTAssertEqual(part, 1)\n}\n")
        self.git("add", ".")
        self.git("-c", "user.name=Test", "-c", "user.email=test@example.com", "commit", "-q", "-m", "tests")
        self.git("checkout", "-q", "-b", "work")

    def git(self, *arguments):
        """Runs git in the repository."""
        subprocess.run(["git", *arguments], cwd=self.root, check=True, capture_output=True)

    def write_everywhere(self, text):
        """Writes `text` as the one file of each folder."""
        for folder in FOLDERS:
            (self.root / folder).mkdir(parents=True, exist_ok=True)
            (self.root / folder / "PartTests.swift").write_text(text)

    def lint(self, name):
        """Runs a lint as `make lint-tests` does; returns (the folders it finds something in, its whole answer)."""
        done = subprocess.run([sys.executable, "-I", "-B", str(LINTS / name), "--base", "main"], cwd=self.root,
                              capture_output=True, text=True)
        return set(re.findall(r"^(\S+)/PartTests\.swift:\d+: ", done.stdout, re.M)), done

    def test_all_that_the_mac_bundles_compile_is_read(self):
        """The old scenarios' files, which project.yml lists one by one, were passed over (TL145)."""
        self.write_everywhere("func check() {\n    play(part!)\n}\n")
        for name in ("trap-lint.py", "test-diff.py"):
            with self.subTest(lint=name):
                folders, done = self.lint(name)
                self.assertEqual(folders, set(testkit.MAC_TEST_SOURCES), done.stdout + done.stderr)

    def test_the_interface_tests_of_both_platforms_are_read(self):
        """The loop lint named a folder that never was, and called the Mac's interface tests clean (TL144)."""
        for folder, project in INTERFACE_TESTS.items():
            self.assertRegex((ROOT / project).read_text(encoding="utf-8"), rf"(?m)^ +- (?:path: )?(?:\.\./)*{folder}$")
        self.write_everywhere("func check() {\n    for _ in 0..<9 where !isReady() { swipe() }\n}\n")
        folders, done = self.lint("ui-loop-lint.py")
        self.assertEqual(folders, set(INTERFACE_TESTS), done.stdout + done.stderr)

    def test_a_folder_that_is_gone_is_no_clean_folder(self):
        for name, folder in (("ui-loop-lint.py", "TextMouthMacUITests"), ("trap-lint.py", testkit.SCENARIOS_FOLDER),
                             ("test-diff.py", testkit.SCENARIOS_FOLDER)):
            with self.subTest(lint=name):
                self.git("mv", "-k", folder, "Renamed")
                _, done = self.lint(name)
                self.assertEqual(done.returncode, 2, done.stdout)
                self.assertIn(f"nothing to lint at {folder}", done.stderr)
                self.git("reset", "-q", "--hard")


if __name__ == "__main__":
    unittest.main()
