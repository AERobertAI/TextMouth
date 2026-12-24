"""Tests of dealt_classes.py and of github_run.dealt, which asks it (TL95): which test classes a part of a list would run.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_dealt_classes.py

The repository's own scripts and tests are asked, as before a list is sent. What the sender does with the answer is in test_mailbox.py.
"""
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import remote_case
import github_run  # noqa: E402
import ios_ui_tests  # noqa: E402
import runner_skips  # noqa: E402
import shared_list  # noqa: E402

REPO = remote_case.AGENTS.parents[1]


def asked(tree, **parts):
    """The answers for `parts`, {name: [kind, request, I, N]}, by the files in the folder `tree`."""
    done = subprocess.run([sys.executable, "-I", "-B", str(remote_case.AGENTS / "dealt_classes.py"), str(tree)], input=json.dumps(parts),
                          capture_output=True, text=True, check=True)
    return json.loads(done.stdout)


class DealtClassesTests(unittest.TestCase):
    """What the scripts of this checkout would run."""

    def test_the_answer_is_what_the_scripts_run_and_empty_when_that_is_nothing(self):
        phone = ios_ui_tests.wanted({"ios_ui": True})
        owner, test = next((owner, test) for owner, test, _ in runner_skips.read_skips() if test)
        # The class of `one` is made up: that a named class exists is another check's (github_run.unknown_classes).
        suite, one = {"full": True, "no_warnings": True}, {"classes": ["ShardedSuiteTests/testIt", "ShardedSuiteTests/testThat"]}
        found = asked(REPO, first=["mac-tests", suite, 1, 2], second=["mac-tests", suite, 2, 2], whole=["mac-tests", suite, 1, 1],
                      mistyped=["mac-tests", {"areas": ["feds"]}, 1, 1],
                      method=["mac-tests", one, 2, 2], beyond=["mac-tests", one, 3, 3], unnamed=["mac-tests", {"no_warnings": True}, 1, 1],
                      phones=["mac-tests", {"classes": ["ReaderUITests"]}, 1, 1], skipped=["mac-tests", {"classes": [f"{owner}/{test}"]}, 1, 1],
                      phone=["iphone-tests", {"ios_ui": True}, 2, 3], reader=["iphone-tests", {"classes": ["ReaderUITests"]}, 1, 1],
                      mac=["iphone-tests", {"classes": ["ShardedSuiteTests"]}, 1, 1], last=["iphone-tests", {"classes": ["ReaderUITests"]}, 2, 2])
        self.assertEqual({name for name, classes in found.items() if not classes},
                         {"beyond", "unnamed", "phones", "skipped", "mac", "last"})
        self.assertFalse(set(found["first"]) & set(found["second"]))
        self.assertGreater(len(found["first"]) + len(found["second"]), 1000)
        self.assertEqual((found["whole"], len(found["method"]), found["reader"]), (["all"], 1, ["ReaderUITests"]))
        self.assertEqual(found["phone"], ios_ui_tests.slice_for(phone, 2, 3))
        self.assertIn("no area or class named 'feds'; closest: feeds", found["mistyped"])


class VersionTests(unittest.TestCase):
    """How the sender asks a commit."""

    def test_the_files_of_a_tree_answer_and_one_without_the_scripts_is_refused(self):
        part = shared_list.read_part({"name": "it", "kind": "mac-tests", "request": {"areas": ["all"]}, "slice": [2, 2]})
        # A tree, as a part is added to a list whose commit isn't known any more.
        tree = github_run.git(REPO, "rev-parse", "HEAD^{tree}")
        self.assertGreater(len(github_run.dealt(REPO, tree, [part])["it"]), 500)
        with tempfile.TemporaryDirectory() as folder:
            github_run.git(folder, "init", "-q")
            empty = github_run.git(folder, "hash-object", "-t", "tree", "-w", "--stdin", input_text="")
            with self.assertRaisesRegex(github_run.RemoteFailure, f"^{empty[:9]} can't say which tests its parts would run: .*run-on-runner.py"):
                github_run.dealt(Path(folder), empty, [part])


if __name__ == "__main__":
    unittest.main()
