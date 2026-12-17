"""TL65. Read the Makefile without running make. Even a dry run can execute recursive recipes."""

import unittest
from pathlib import Path


class MakeDefaultTests(unittest.TestCase):
    def test_only_help_runs_when_the_target_name_is_missing(self):
        """An empty target must never fall through to all, which builds the Release app."""
        makefile = Path(__file__).resolve().parents[3] / "Makefile"
        lines = makefile.read_text(encoding="utf-8").splitlines()

        # Check every assignment so a later one cannot silently restore the build.
        goals = [line.split() for line in lines if line.lstrip().startswith(".DEFAULT_GOAL")]
        self.assertEqual(goals, [[".DEFAULT_GOAL", ":=", "help"]])

        # A prerequisite would run before help printed its list.
        self.assertEqual([line for line in lines if line.startswith("help:")], ["help:"])
