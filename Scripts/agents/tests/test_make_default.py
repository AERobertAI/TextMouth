"""TL65: a plain `make`, with no target, lists the targets and builds nothing.

On December 12, 2026 an agent's command lost its target's name and ran a plain `make`, whose default goal was then the
Makefile's first rule, `all: build`: a Release build with no lock. The user decided on December 17, 2026: "I guess for
now change MAKE to just list targets, yes." So the Makefile sets `.DEFAULT_GOAL := help`, and help only echoes its list.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Nothing here runs `make` with no target, or as a dry run, which still runs a recipe line that calls `$(MAKE)`. make runs
once, as `make -p -q -f Makefile Makefile`, in a temporary folder that holds only a copy of the Makefile, so nothing
could build there even if a command ran (as in test_mac_size.py). -p prints make's database, its own reading of the
Makefile. The goal is the Makefile itself, a file no rule makes, so question mode (-q) finds it up to date and runs no
recipe at all. With help as the goal, make 3.81's -q would still run a line of help's that calls `$(MAKE)` (measured on
December 17, 2026; make 4.3's did not). Unlike a reading of the Makefile's text, make's own reading also sees an
`override` or a `$(eval ...)` that sets the default goal again, and a prerequisite that a rule naming help among other
targets gives it.
"""
import os
import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

# The repository's Makefile: this file is in Scripts/agents/tests.
MAKEFILE = Path(__file__).resolve().parents[3] / "Makefile"

# A recipe line that only echoes one double-quoted string. It holds no `$`, through which make's expansion could run a
# command ($(shell ...), $(MAKE)), and no backquote, and nothing follows the closing quote (such as `&& make build`).
# Inside the string, only \" and \\ are escaped.
ECHO_LINE = re.compile(r'\t@echo "(?:[^"\\$`]|\\["\\])*"')


def make_database():
    """What `make -p -q -f Makefile Makefile` prints, run on a copy of the Makefile alone in a temporary folder.

    Its environment holds PATH alone, so no MAKEFLAGS or MAKEFILES handed down by a make running this suite changes the
    reading, and the database holds none of this Mac's variables. Question mode exits 0 when the goal is up to date and
    1 when a rule would remake it; 2 is an error, such as a Makefile make cannot read.
    """
    with tempfile.TemporaryDirectory() as folder:
        shutil.copyfile(MAKEFILE, Path(folder) / "Makefile")
        result = subprocess.run(["make", "-p", "-q", "-f", "Makefile", "Makefile"], cwd=folder, capture_output=True,
                                text=True, timeout=60, env={"PATH": os.environ.get("PATH", "/usr/bin:/bin")})
    if result.returncode not in (0, 1):
        raise AssertionError(f"make -p -q -f Makefile Makefile exited {result.returncode}: {result.stderr}")
    return result.stdout


class MakeDefaultTests(unittest.TestCase):
    """A plain `make` makes help, which has no prerequisites and only echoes."""

    @classmethod
    def setUpClass(cls):
        cls.database = make_database()

    def test_make_reads_help_as_its_default_goal(self):
        # The database prints the variable once, with the value it ended with, whichever line set it last.
        goals = re.findall(r"^\.DEFAULT_GOAL :?= (.*)$", self.database, re.M)
        self.assertEqual([value.split() for value in goals], [["help"]],
                         "with no default goal of its own, a plain make makes the first rule, all, the Release build")

    def test_help_has_no_prerequisites_and_only_echoes(self):
        # A target's entry: its rule line, with the prerequisites every rule naming it gave it, then make's comment
        # lines, then its recipe, one tab-indented line each. A line `help: NAME = value`, make 4's way of printing a
        # variable set for help alone, is not its rule line.
        entries = re.findall(r"^help:([^=\n]*)\n(?:#.*\n)*((?:\t.*\n)*)", self.database, re.M)
        self.assertEqual(len(entries), 1, "make's database has one entry for help")
        prerequisites, recipe = entries[0]
        self.assertEqual(prerequisites.split(), [], "a prerequisite would be made before help printed its list")
        # make 3.81 ends each recipe in its database with a line of a tab alone; an empty recipe line runs nothing.
        lines = [line for line in recipe.splitlines() if line.strip()]
        self.assertTrue(lines, "help's recipe is where make's database says it is")
        self.assertEqual([line for line in lines if not ECHO_LINE.fullmatch(line)], [],
                         "a line of help's recipe does more than echo, and a plain make would run it")


if __name__ == "__main__":
    unittest.main()
