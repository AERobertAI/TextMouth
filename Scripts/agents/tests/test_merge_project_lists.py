"""Tests of merge_project_lists.py, git's merge driver for project.yml (TL91).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_merge_project_lists.py

The merges run in temporary repositories made with `git init`, with the driver named in their own config, so nothing of the
real checkout or of the user's git settings is read or written.
"""
import os
import re
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

# merge_project_lists.py is beside this folder; python3 -I leaves both out of sys.path.
AGENTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(AGENTS))
import merge_project_lists as driver  # noqa: E402  (imported by path, after sys.path is set)

ROOT = AGENTS.parents[1]
# A project with one list of files, as project.yml has it, and a setting after it.
PROJECT = """targets:
  PhoneTests:
    sources:
      - Tests/KeyTests.swift
      - Tests/LanguageTests.swift
    settings:
      LEVEL: 1
"""
AFTER_KEY = "      - Tests/KeyTests.swift\n"


def added(*names):
    """PROJECT with a line for each of `names` after KeyTests."""
    return PROJECT.replace(AFTER_KEY, AFTER_KEY + "".join(f"      - {name}\n" for name in names))


class MergingTheListsTests(unittest.TestCase):
    """Two branches of a temporary repository, merged by git with the driver."""

    def merge(self, ours, theirs, base=PROJECT):
        """Merges a branch holding `theirs` into one holding `ours`; returns git's exit status and the file afterwards."""
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        environment = {"PATH": os.environ["PATH"], "HOME": folder.name, "GIT_CONFIG_NOSYSTEM": "1",
                       "GIT_AUTHOR_NAME": "A", "GIT_AUTHOR_EMAIL": "a@example.com",
                       "GIT_COMMITTER_NAME": "A", "GIT_COMMITTER_EMAIL": "a@example.com"}

        def git(*args, check=True):
            """Runs git in the repository and returns the finished process."""
            return subprocess.run(["git", *args], cwd=root, env=environment, capture_output=True, text=True, check=check)

        def commit(text):
            """Commits project.yml with `text`; the same text twice makes an empty commit."""
            (root / "project.yml").write_text(text, encoding="utf-8")
            git("add", "project.yml", ".gitattributes")
            git("commit", "-q", "--allow-empty", "-m", "a change")

        git("init", "-q", "-b", "main")
        git("config", "merge.projectlists.driver", f'"{sys.executable}" -I -B "{AGENTS / "merge_project_lists.py"}" %O %A %B %L %P')
        (root / ".gitattributes").write_text("/project.yml merge=projectlists\n", encoding="utf-8")
        commit(base)
        git("switch", "-q", "-c", "theirs")
        commit(theirs)
        git("switch", "-q", "main")
        commit(ours)
        status = git("merge", "--no-edit", "theirs", check=False).returncode
        return status, (root / "project.yml").read_text(encoding="utf-8")

    def test_neighbouring_new_files_are_both_kept_in_the_lists_order(self):
        # The clash that would have left a branch out of a train on December 21, 2026: the folder doesn't count for the order.
        status, text = self.merge(added("Module/LRCTests.swift"), added("Tests/KindleTests.swift"))
        self.assertEqual((status, text), (0, added("Tests/KindleTests.swift", "Module/LRCTests.swift")))

    def test_a_file_both_branches_add_comes_once(self):
        status, text = self.merge(added("Tests/KindleTests.swift", "Tests/LRCTests.swift"),
                                  added("Tests/KiteTests.swift", "Tests/LRCTests.swift"))
        self.assertEqual((status, text), (0, added("Tests/KindleTests.swift", "Tests/KiteTests.swift", "Tests/LRCTests.swift")))

    def test_a_side_out_of_order_keeps_its_own_order(self):
        status, text = self.merge(added("Tests/LRCTests.swift", "Tests/KiteTests.swift"), added("Tests/KindleTests.swift"))
        self.assertEqual((status, text),
                         (0, added("Tests/LRCTests.swift", "Tests/KiteTests.swift", "Tests/KindleTests.swift")))

    def test_changes_far_apart_merge_as_git_merges_them(self):
        level = PROJECT.replace("LEVEL: 1", "LEVEL: 2")
        status, text = self.merge(added("Tests/KindleTests.swift"), level)
        self.assertEqual((status, text), (0, added("Tests/KindleTests.swift").replace("LEVEL: 1", "LEVEL: 2")))

    def test_two_values_for_one_setting_stay_a_conflict(self):
        status, text = self.merge(PROJECT.replace("LEVEL: 1", "LEVEL: 2"), PROJECT.replace("LEVEL: 1", "LEVEL: 3"))
        self.assertNotEqual(status, 0)
        self.assertRegex(text, r"(?s)<<<<<<< ours\n +LEVEL: 2\n=======\n +LEVEL: 3\n>>>>>>> theirs\n")

    def test_a_file_renamed_on_one_side_and_removed_on_the_other_stays_a_conflict(self):
        status, text = self.merge(PROJECT.replace("KeyTests", "KeysTests"), PROJECT.replace(AFTER_KEY, ""))
        self.assertNotEqual(status, 0)
        self.assertIn("<<<<<<< ours", text)

    def test_a_settled_list_does_not_hide_a_conflict_elsewhere(self):
        # The list is settled and the setting isn't, so the merge must still stop.
        status, text = self.merge(added("Tests/KindleTests.swift").replace("LEVEL: 1", "LEVEL: 2"),
                                  added("Tests/LRCTests.swift").replace("LEVEL: 1", "LEVEL: 3"))
        self.assertNotEqual(status, 0)
        self.assertIn("KindleTests.swift\n      - Tests/LRCTests.swift\n", text)
        self.assertEqual(len(re.findall(r"^<<<<<<< ", text, re.M)), 1)

    def test_added_lines_that_are_more_than_file_names_stay_a_conflict(self):
        for line in ("      - path: Tests/KindleTests.swift\n", "      - Tests/Folder\n", "    exclude: x\n",
                     "        - Tests/KindleTests.swift\n", "      - Tests/KindleTests.swift # why\n"):
            with self.subTest(line=line):
                status, text = self.merge(PROJECT.replace(AFTER_KEY, AFTER_KEY + line), added("Tests/LRCTests.swift"))
                self.assertNotEqual(status, 0)
                self.assertIn("<<<<<<< ours", text)


class TheDriversEdgesTests(unittest.TestCase):
    """What git's own merges can't bring about."""

    def test_a_wrong_call_or_a_missing_file_fails_and_changes_nothing(self):
        self.assertEqual(driver.main([]), driver.FAILED)
        with tempfile.TemporaryDirectory() as folder:
            ours = Path(folder) / "ours"
            ours.write_text(PROJECT, encoding="utf-8")
            missing = str(Path(folder) / "missing")
            self.assertEqual(driver.main([missing, str(ours), missing, "7", "project.yml"]), driver.FAILED)
            self.assertEqual(ours.read_text(encoding="utf-8"), PROJECT)

    def test_a_conflict_without_an_end_is_refused(self):
        with self.assertRaises(ValueError):
            driver.settle("<<<<<<< ours\n      - A.swift\n", 7)

    def test_the_repository_names_the_driver_for_project_yml(self):
        # .gitattributes, the Makefile's target and the script have to agree, or git falls back to text without a word.
        attributes = (ROOT / ".gitattributes").read_text(encoding="utf-8")
        makefile = (ROOT / "Makefile").read_text(encoding="utf-8")
        self.assertRegex(attributes, r"(?m)^/project\.yml merge=projectlists$")
        self.assertIn("git config merge.projectlists.driver "
                      '"python3 -I -B Scripts/agents/merge_project_lists.py %O %A %B %L %P"', makefile)


if __name__ == "__main__":
    unittest.main()
