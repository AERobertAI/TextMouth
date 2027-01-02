"""Tests of Scripts/install-app.py and of the recipe of `make install` that runs it (TL137): whatever goes wrong, the app that
was installed is there, whole, until the new one is.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_install_app.py

Every app here is a made-up folder in a temporary one. No test runs `make install`: the recipe's own lines, as make reads
them, run one by one with every path in the temporary folder, and a stand-in for `cp` on PATH fails where a full disk would.
"""
import os
import random
import re
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

from test_make_default import make_database

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import process_groups  # noqa: E402  (imported by path)

ROOT = Path(__file__).resolve().parents[3]
SCRIPT = ROOT / "Scripts" / "install-app.py"
# How many files a made-up app has: enough that a copy can be stopped in the middle.
FILES = 60
# How often the script is killed at a random moment.
KILLS = 25


class InstallAppTestCase(unittest.TestCase):
    """A made-up build folder and Applications folder."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.applications = self.folder / "Applications"
        self.applications.mkdir()
        self.installed = self.applications / "TextMouth.app"
        self.new = self.folder / "build" / "TextMouth.app"

    def make_app(self, path, version):
        """Writes a whole app at `path`, each of whose files says `version`, with a link as a framework has."""
        (path / "Contents" / "MacOS").mkdir(parents=True)
        for number in range(FILES):
            (path / "Contents" / f"file-{number}").write_text(version)
        (path / "Contents" / "MacOS" / "TextMouth").write_text(version)
        (path / "Contents" / "Current").symlink_to("MacOS")

    def version_at(self, path):
        """The version of the app at `path`, or why it is no whole app."""
        if not path.is_dir():
            return "no app"
        files = [file for file in path.rglob("*") if file.is_file()]
        versions = {file.read_text() for file in files}
        whole = len(files) == FILES + 1 and len(versions) == 1 and (path / "Contents" / "Current").is_symlink()
        return versions.pop() if whole else f"part of an app: {len(files)} files of {sorted(versions)}"

    def failing_cp(self):
        """An environment whose `cp` copies the app's first files and then finds the disk full."""
        stubs = self.folder / "stubs"
        stubs.mkdir()
        (stubs / "cp").write_text('#!/bin/bash\nmkdir -p "${@: -1}/Contents"\n/bin/cp "${@: -2:1}/Contents/file-1" '
                                  '"${@: -1}/Contents/"\necho "cp: No space left on device" >&2\nexit 1\n')
        (stubs / "cp").chmod(0o755)
        return {**os.environ, "PATH": f"{stubs}:{os.environ['PATH']}"}

    def start(self, **options):
        """The script, started on the made-up apps in a process group of its own, as a terminal starts a command."""
        return subprocess.Popen([sys.executable, "-I", "-B", str(SCRIPT), str(self.new), str(self.installed)],
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True, **options)

    def install(self, **options):
        """(exit status, what it said) of the script."""
        process = self.start(**options)
        said, _ = process.communicate(timeout=60)
        return process.returncode, said

    def assert_only_the_app_is_left(self):
        """Nothing but the app is in the Applications folder, hidden or not."""
        self.assertEqual([path.name for path in self.applications.iterdir()], ["TextMouth.app"])


class InstallAppTests(InstallAppTestCase):
    """The script, run as `make install` runs it."""

    def test_the_first_install_and_the_next_each_leave_one_whole_app(self):
        for version in ("one", "two"):
            self.new = self.folder / version / "TextMouth.app"
            self.make_app(self.new, version)
            self.assertEqual(self.install(), (0, ""))
            self.assertEqual(self.version_at(self.installed), version)
            self.assert_only_the_app_is_left()
            self.assertEqual(self.version_at(self.new), version, "the build's own copy stays")

    def test_a_copy_that_fails_leaves_the_app_that_was_there(self):
        self.make_app(self.installed, "old")
        self.make_app(self.new, "new")
        status, said = self.install(env=self.failing_cp())
        self.assertEqual(status, 1)
        self.assertIn("The app that was there still is.", said)
        self.assertEqual(self.version_at(self.installed), "old")
        self.assert_only_the_app_is_left()

    def test_a_first_install_that_fails_leaves_nothing(self):
        self.make_app(self.new, "new")
        status, said = self.install(env=self.failing_cp())
        self.assertEqual(status, 1)
        self.assertIn("Nothing was installed.", said)
        self.assertEqual(list(self.applications.iterdir()), [])

    def test_an_interrupted_install_leaves_the_app_that_was_there(self):
        self.make_app(self.installed, "old")
        self.make_app(self.new, "new")
        # A cp that waits, so the interrupt comes while the copy goes on. It goes to the whole group, as Ctrl-C does.
        stubs = self.folder / "stubs"
        stubs.mkdir()
        (stubs / "cp").write_text('#!/bin/bash\nmkdir -p "${@: -1}"\nexec sleep 30\n')
        (stubs / "cp").chmod(0o755)
        process = self.start(env={**os.environ, "PATH": f"{stubs}:{os.environ['PATH']}"})
        staged = self.applications / ".TextMouth.installing"
        deadline = time.monotonic() + 20
        while not staged.exists() and time.monotonic() < deadline:
            time.sleep(0.01)
        process_groups.signal_group(process.pid, signal.SIGINT)
        said, _ = process.communicate(timeout=20)
        self.assertEqual(process.returncode, 1, said)
        self.assertIn("it was interrupted. The app that was there still is.", said)
        self.assertEqual(self.version_at(self.installed), "old")
        self.assert_only_the_app_is_left()

    def test_killed_at_any_moment_it_leaves_a_whole_app_and_the_next_install_clears_up(self):
        """Installs a new version over and over and kills the script at a random moment of each, before, in or after the copy."""
        chance = random.Random(137)
        there = "version 0"
        self.make_app(self.new, there)
        began = time.monotonic()
        self.assertEqual(self.install(), (0, ""))
        took = time.monotonic() - began
        for number in range(1, KILLS + 1):
            self.new = self.folder / f"build-{number}" / "TextMouth.app"
            self.make_app(self.new, f"version {number}")
            process = self.start()
            time.sleep(chance.uniform(0, took))
            process_groups.signal_group(process.pid, signal.SIGKILL)
            process.communicate(timeout=20)
            found = self.version_at(self.installed)
            self.assertIn(found, (there, f"version {number}"), f"after kill {number}")
            there = found
        self.assertEqual(self.install(), (0, ""))
        self.assertEqual(self.version_at(self.installed), f"version {KILLS}")
        self.assert_only_the_app_is_left()

    def test_a_link_in_the_apps_place_is_replaced_and_what_it_led_to_is_left(self):
        elsewhere = self.folder / "elsewhere" / "TextMouth.app"
        self.make_app(elsewhere, "linked")
        self.installed.symlink_to(elsewhere)
        self.make_app(self.new, "new")
        self.assertEqual(self.install(), (0, ""))
        self.assertFalse(self.installed.is_symlink())
        self.assertEqual((self.version_at(self.installed), self.version_at(elsewhere)), ("new", "linked"))
        self.assert_only_the_app_is_left()

    def test_a_missing_build_or_argument_says_so(self):
        self.make_app(self.installed, "old")
        status, said = self.install()
        self.assertEqual(status, 1, said)
        self.assertEqual(self.version_at(self.installed), "old")
        done = subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), "one"], capture_output=True, text=True)
        self.assertEqual((done.returncode, done.stderr), (2, "usage: install-app.py NEW INSTALLED\n"))


class InstallRecipeTests(InstallAppTestCase):
    """The lines of the Makefile's `install` recipe, run one by one on the made-up apps until one fails, as make does."""

    def run_recipe(self, **options):
        """Runs the recipe's lines and returns the first status that isn't 0, or 0."""
        entry = re.search(r"^install:(?:[^=\n]*)\n(?:(?:#|install:).*\n)*((?:\t.*\n|[^\n]*\\\n)*)", make_database(), re.M)
        lines = [line.strip() for line in entry.group(1).replace("\\\n", " ").splitlines() if line.strip()]
        self.assertTrue(lines, "make's database shows no recipe for install")
        values = {"INSTALL_DIR": self.applications, "APP_NAME": "TextMouth", "APP_BUNDLE": self.new, "LSREGISTER": "true",
                  "BUILT_APP": self.new, "INSTALLED_DSYMS_DIR": self.folder / "dSYMs", "INSTALLED_DSYMS_KEPT": 5}
        for line in lines:
            # A variable this test doesn't know stops it: no line may run with a path of the real Makefile's.
            command = re.sub(r"\$\((\w+)\)", lambda match: str(values[match[1]]), line.lstrip("@-"))
            self.assertNotIn("$(", command)
            status = subprocess.run(["/bin/sh", "-c", command], cwd=ROOT, capture_output=True, **options).returncode
            if status:
                return status
        return 0

    def test_the_recipe_installs_the_build_over_the_app_that_was_there(self):
        self.make_app(self.installed, "old")
        self.make_app(self.new, "new")
        self.assertEqual(self.run_recipe(), 0)
        self.assertEqual(self.version_at(self.installed), "new")
        self.assert_only_the_app_is_left()

    def test_a_copy_that_fails_ends_the_recipe_with_the_app_that_was_there(self):
        self.make_app(self.installed, "old")
        self.make_app(self.new, "new")
        self.assertNotEqual(self.run_recipe(env=self.failing_cp()), 0)
        self.assertEqual(self.version_at(self.installed), "old")
        self.assert_only_the_app_is_left()


if __name__ == "__main__":
    unittest.main()
