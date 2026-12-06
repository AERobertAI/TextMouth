"""Tests of the Mac app's size build: the Makefile's EXTRA_SETTINGS, through which the size job builds `make release`.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Nothing here builds. The Makefile is run as `make -n` (which prints a build's commands and runs none of them) in a
temporary folder that holds only copies of the Makefile and Scripts/size_settings.py, as Scripts/check-selftest.sh's
copy_makefile makes one: with no project beside it, nothing could build there even if a command ran.
"""
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from heavy_lock_case import AGENTS  # noqa: F401  (sets sys.path as the other script tests do)

# The repository's root: this file is in Scripts/agents/tests.
REPO = AGENTS.parents[1]


def dry_run(*arguments):
    """(exit status, what it printed) of `make -n` with `arguments`, in a temporary folder holding only the Makefile and
    the size settings' script. GITHUB_ACTIONS is left out, as on a Mac, so the profile `auto` would be light: the
    release target must make the build full whatever the environment."""
    with tempfile.TemporaryDirectory() as folder:
        sandbox = Path(folder)
        shutil.copyfile(REPO / "Makefile", sandbox / "Makefile")
        (sandbox / "Scripts").mkdir()
        shutil.copyfile(REPO / "Scripts" / "size_settings.py", sandbox / "Scripts" / "size_settings.py")
        environment = {name: value for name, value in os.environ.items() if name != "GITHUB_ACTIONS"}
        result = subprocess.run(["make", "-n", *arguments], cwd=sandbox, capture_output=True, text=True, timeout=60,
                                env=environment)
    return result.returncode, result.stdout + result.stderr


def xcodebuild_command(printed):
    """The xcodebuild command of the build rule in what `make -n` printed: from `xcodebuild` to its `build` action."""
    found = re.search(r"xcodebuild \\\n.*?\n\s*build > ", printed, re.S)
    if found is None:
        raise AssertionError(f"make -n printed no xcodebuild build command:\n{printed}")
    return found.group(0)


class ExtraSettingsTests(unittest.TestCase):
    """EXTRA_SETTINGS reaches the build rule's xcodebuild line, and is empty unless a command line gives it."""

    def test_the_size_jobs_release_build_has_the_link_map_and_every_size_setting_and_no_signing(self):
        status, printed = dry_run("release", "SIGN_APP=:", "EXTRA_SETTINGS=LD_GENERATE_MAP_FILE=YES")
        self.assertEqual(status, 0, printed)
        command = xcodebuild_command(printed)
        self.assertIn("LD_GENERATE_MAP_FILE=YES", command)
        self.assertIn("-configuration Release", command)
        # The profile `full`, which `release` sets, though a Mac's `auto` is light.
        self.assertIn("SWIFT_LTO=YES", command)
        self.assertIn("SWIFT_OPTIMIZATION_LEVEL=-Osize", command)
        # SIGN_APP=: leaves the copy with Xcode's own ad hoc signature, as `make check` builds it.
        self.assertIn(': "build/TextMouth.app"', printed)
        self.assertNotIn("make-signing-identity.sh", printed)

    def test_no_build_has_extra_settings_unless_its_command_line_gives_them(self):
        for target in ("build", "release"):
            with self.subTest(target=target):
                status, printed = dry_run(target)
                self.assertEqual(status, 0, printed)
                self.assertNotIn("LD_GENERATE_MAP_FILE", printed)
                plain = xcodebuild_command(printed)
                status, printed = dry_run(target, "EXTRA_SETTINGS=")
                self.assertEqual(xcodebuild_command(printed), plain, "the default is empty")

    def test_the_extra_settings_are_the_xcodebuild_lines_own_settings_before_the_action(self):
        status, printed = dry_run("build", "EXTRA_SETTINGS=FIRST=1 SECOND=2")
        self.assertEqual(status, 0, printed)
        command = xcodebuild_command(printed)
        self.assertRegex(command, r"FIRST=1 SECOND=2 \\\n", "given as written, each a setting of its own")
        self.assertLess(command.index("FIRST=1"), command.index("build > "))


if __name__ == "__main__":
    unittest.main()
