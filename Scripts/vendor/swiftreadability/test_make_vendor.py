#!/usr/bin/env python3
"""Tests of make_vendor.py's patch step: run `python3 -I Scripts/vendor/swiftreadability/test_make_vendor.py`.

The patch is written by `patch_text` and applied by `patched`; these tests hold
the two to each other (what one writes, the other applies exactly), and hold
`patched` to stopping when a hunk does not fit. With a checkout of the pinned
revision named in TEXTMOUTH_SWIFTREADABILITY_CHECKOUT, they also check that
Vendor/SwiftReadability is what the script writes; without one that test is
skipped.
"""
import os
import random
import re
import subprocess
import sys
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import make_vendor  # noqa: E402  (imported by path, after sys.path is set)

# A file of numbered lines, long enough for several hunks with unchanged lines between them.
BEFORE = "\n".join(f"line {number}" for number in range(1, 61)) + "\n"


def edited(text, generator):
    """`text` with a few of its lines changed, removed, or added to, as `generator` chooses."""
    lines = text.split("\n")
    for _ in range(generator.randint(1, 6)):
        place = generator.randrange(len(lines))
        choice = generator.choice(["change", "remove", "add"])
        if choice == "change":
            lines[place] = lines[place] + " changed"
        elif choice == "remove" and len(lines) > 1:
            del lines[place]
        else:
            lines.insert(place, f"added {generator.random()}")
    return "\n".join(lines)


class ThePatch(unittest.TestCase):
    """What `patch_text` writes, `patched` applies."""

    def test_an_empty_patch_changes_nothing(self):
        files = {"A.swift": BEFORE, "B.swift": "one\ntwo\n"}
        self.assertEqual(make_vendor.patch_text(files, files), "")
        self.assertEqual(make_vendor.patched(files, ""), files)

    def test_a_patch_written_is_the_patch_applied(self):
        # Two hundred sets of edits, the same ones on every run: first and last lines, runs side by side, files left alone.
        generator = random.Random(2026_11_30)
        for _ in range(200):
            before = {"A.swift": BEFORE, "B.swift": "one\ntwo\nthree\n", "C.swift": BEFORE}
            after = {"A.swift": edited(BEFORE, generator), "B.swift": edited(before["B.swift"], generator), "C.swift": BEFORE}
            patch = make_vendor.patch_text(before, after)
            self.assertEqual(make_vendor.patched(before, patch), after, patch)

    def test_edits_at_both_ends_of_a_file_apply(self):
        before = {"A.swift": BEFORE}
        after = {"A.swift": "a new first line\n" + BEFORE.replace("line 60\n", "line 60, changed\nand a last line\n")}
        self.assertEqual(make_vendor.patched(before, make_vendor.patch_text(before, after)), after)

    def test_a_hunk_that_does_not_fit_stops_the_script(self):
        patch = make_vendor.patch_text({"A.swift": BEFORE}, {"A.swift": BEFORE.replace("line 30\n", "line thirty\n")})
        # The release moved the code: a line above the hunk is gone, and one of the hunk's own lines changed.
        for moved in (BEFORE.replace("line 5\n", ""), BEFORE.replace("line 29\n", "line 29, upgraded\n")):
            with self.assertRaises(SystemExit) as stopped:
                make_vendor.patched({"A.swift": moved}, patch)
            self.assertIn("does not fit A.swift", str(stopped.exception))

    def test_a_patch_for_a_file_the_copy_lacks_stops_the_script(self):
        patch = make_vendor.patch_text({"Gone.swift": "one\n"}, {"Gone.swift": "two\n"})
        with self.assertRaises(SystemExit) as stopped:
            make_vendor.patched({"A.swift": BEFORE}, patch)
        self.assertIn("Gone.swift", str(stopped.exception))


class TheCopy(unittest.TestCase):
    """The committed copy and its patch."""

    def test_a_cache_lookup_never_hashes_a_whole_subtree(self):
        """The port's fallback mutation token read all text again on each lookup, outside ReaderWork (FU36)."""
        sources = make_vendor.DEFAULT_OUTPUT / make_vendor.PACKAGE_SOURCES
        for path in sources.glob("*.swift"):
            text_hash = re.search(r"textContentPreservingWhitespace\([^)]*\)\s*\.hashValue\b", path.read_text(encoding="utf-8"))
            self.assertIsNone(text_hash, path.name)

    def test_the_patch_is_in_version_control_and_names_only_copied_files(self):
        result = subprocess.run(["git", "ls-files", "--error-unmatch", make_vendor.PATCH.name],
                                cwd=make_vendor.PATCH.parent, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, f"{make_vendor.PATCH.name} is not tracked by git")
        copied = {path.name for path in (make_vendor.DEFAULT_OUTPUT / make_vendor.PACKAGE_SOURCES).glob("*.swift")}
        named = {line[len("--- a/"):] for line in make_vendor.PATCH.read_text(encoding="utf-8").split("\n") if line.startswith("--- a/")}
        self.assertGreater(len(named), 0)
        self.assertLessEqual(named, copied)

    def test_the_committed_copy_is_what_the_script_writes(self):
        checkout = os.environ.get("TEXTMOUTH_SWIFTREADABILITY_CHECKOUT")
        if not checkout:
            self.skipTest("no SwiftReadability checkout named in TEXTMOUTH_SWIFTREADABILITY_CHECKOUT")
        self.assertEqual(make_vendor.differences(make_vendor.DEFAULT_OUTPUT, make_vendor.planned(Path(checkout))), [])


if __name__ == "__main__":
    unittest.main()
