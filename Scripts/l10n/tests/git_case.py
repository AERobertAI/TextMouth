"""A scratch git repository for tests that need real merges or diffs (l10n tests).

Every repository is a temporary folder with a configuration of its own: the user's and the system's git configuration are
not read, so nothing here touches the repository the tests run in, and `git config` is run only inside the scratch folder.
"""
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HAS_GIT = shutil.which("git") is not None
# This checkout's l10n.py, whose `merge-driver` command the scratch repositories' catalog driver runs.
L10N_SCRIPT = Path(__file__).resolve().parent.parent / "l10n.py"


class GitCase(unittest.TestCase):
    """A fresh scratch repository (`self.repo`, branch `main`) for each test; subclasses add files and commits."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.clear, folder)
        self.repo = Path(folder.name)
        # The user's and the system's git configuration are not read: only the scratch repository's own.
        self.env = {**os.environ, "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_SYSTEM": os.devnull, "GIT_CONFIG_NOSYSTEM": "1"}
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "Test")
        self.git("config", "user.email", "test@example.com")
        self.git("config", "commit.gpgsign", "false")
        # A commit or a merge leaves a maintenance process at work in .git, which the test may clear at that moment (Q83).
        self.git("config", "maintenance.auto", "false")

    def clear(self, folder):
        """Removes the scratch repository. Once something still wrote into `.git` meanwhile: a failure names what is left (Q83)."""
        try:
            folder.cleanup()
        except OSError as error:
            left = sorted(str(entry.relative_to(self.repo)) for entry in self.repo.rglob("*"))
            raise AssertionError(f"{error}; still there: {left}") from error

    def git(self, *arguments, check=True):
        """Runs git in the scratch repository; returns the completed process (text output). Fails the test when `check` and
        git exits with a status other than 0."""
        done = subprocess.run(["git", *arguments], cwd=self.repo, env=self.env, capture_output=True, text=True)
        if check and done.returncode != 0:
            self.fail(f"git {' '.join(arguments)} failed: {done.stdout}{done.stderr}")
        return done

    def put(self, name, text):
        """Writes the text file `name` (a path under the repository, folders made) and returns its path."""
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        return path

    def commit_all(self, message):
        """Stages everything and commits it."""
        self.git("add", ".")
        self.git("commit", "-q", "-m", message)

    def branch_from_main(self, name):
        """Switches to a new branch `name` made from main."""
        self.git("switch", "-q", "main")
        self.git("switch", "-q", "-c", name)

    def define_catalog_driver(self):
        """Names the catalog's merge driver for every `*.xcstrings` in `.gitattributes` (written, not committed) and defines
        it in the scratch repository's configuration as `make l10n-merge-driver` does, with this checkout's l10n.py."""
        self.put(".gitattributes", "*.xcstrings merge=xcstrings\n")
        self.git("config", "merge.xcstrings.name", "a String Catalog")
        command = " ".join(shlex.quote(str(part)) for part in (sys.executable, "-I", "-B", L10N_SCRIPT, "merge-driver"))
        self.git("config", "merge.xcstrings.driver", f"{command} %O %A %B %P")
