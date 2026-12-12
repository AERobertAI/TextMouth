"""Tests of runner_goldens.py: the goldens a GitHub runner records come back through the run's log whole or not at all.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Every file is made in a temporary folder this test deletes itself.
"""
import hashlib
import tempfile
import unittest
from pathlib import Path

from heavy_lock_case import HeavyLockTestCase  # noqa: F401  (puts the scripts' folder on the path)
import runner_goldens as goldens  # noqa: E402

# A golden's own bytes: lines, a non-ASCII letter, and a length that is no multiple of the chunk.
SAMPLE = ("# TextMouth document golden, format 2\nfile: a.pdf\nmacOS: 27.0\ntitle: Café “one”\n" * 7).encode("utf-8")


class FramingTests(unittest.TestCase):
    """A framed golden reads back as the same bytes, whatever surrounds its lines."""

    def test_a_golden_reads_back_as_the_same_bytes(self):
        found = goldens.parse_blocks(goldens.frame("a.pdf.golden", SAMPLE))
        self.assertEqual(found, {"a.pdf.golden": SAMPLE})

    def test_an_empty_golden_has_no_data_lines_and_reads_back(self):
        lines = goldens.frame("empty.golden", b"")
        self.assertEqual(len(lines), 2)
        self.assertEqual(goldens.parse_blocks(lines), {"empty.golden": b""})

    def test_lines_of_other_output_between_and_before_the_frame_are_ignored(self):
        lines = goldens.frame("a.pdf.golden", SAMPLE)
        # Odd lines get a prefix, as a test host's output gets one in xcodebuild's log.
        noisy = ["Test Case '-[X y]' started."] + [
            f"2026-12-12 01:00:00.000 TextMouth[1:2] {line}" if i % 2 else line for i, line in enumerate(lines)
        ]
        noisy.insert(3, "unrelated output")
        self.assertEqual(goldens.parse_blocks(noisy), {"a.pdf.golden": SAMPLE})

    def test_a_block_with_a_wrong_checksum_length_or_data_is_left_out(self):
        lines = goldens.frame("a.golden", SAMPLE)
        digest = hashlib.sha256(SAMPLE).hexdigest()
        cases = {
            "checksum": [lines[0].replace(digest, "0" * 64)] + lines[1:],
            "length": [lines[0].replace(f" {len(SAMPLE)}", f" {len(SAMPLE) + 1}")] + lines[1:],
            "cut off": lines[:-2] + lines[-1:],
            "not base64": lines[:2] + ["GOLDENS-DATA !!!!"] + lines[2:],
            "no end": lines[:-1],
        }
        for label, broken in cases.items():
            with self.subTest(label=label):
                self.assertEqual(goldens.parse_blocks(broken), {})

    def test_only_a_plain_golden_file_name_is_accepted(self):
        for name in ("../escape.golden", "folder/a.golden", "a.txt", ".."):
            with self.subTest(name=name):
                self.assertEqual(goldens.parse_blocks(goldens.frame(name, SAMPLE)), {})

    def test_a_block_cut_off_does_not_swallow_the_next(self):
        first = goldens.frame("first.golden", SAMPLE)[:-1]
        second = goldens.frame("second.golden", b"two\n")
        self.assertEqual(goldens.parse_blocks(first + second), {"second.golden": b"two\n"})


class FilesTests(unittest.TestCase):
    """emit carries every golden of a checkout into a log, and extract writes them into a folder."""

    def test_the_goldens_of_a_checkout_travel_through_a_log_into_a_folder(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder, "checkout")
            (root / goldens.GOLDEN_FOLDER).mkdir(parents=True)
            (root / goldens.GOLDEN_FOLDER / "a.pdf.golden").write_bytes(SAMPLE)
            (root / goldens.GOLDEN_FOLDER / "b.rtf.golden").write_bytes(b"plain\n")
            (root / goldens.GOLDEN_FOLDER / "notes.txt").write_bytes(b"not a golden")
            log = Path(folder, "run.log")
            log.write_text("Test Suite 'All tests' passed.\n")
            self.assertEqual(goldens.emit(root, log), 2)
            names = goldens.extract(log, Path(folder, "back"))
            self.assertEqual(names, ["a.pdf.golden", "b.rtf.golden"])
            self.assertEqual(Path(folder, "back", "a.pdf.golden").read_bytes(), SAMPLE)
            self.assertEqual(Path(folder, "back", "b.rtf.golden").read_bytes(), b"plain\n")
            self.assertFalse(Path(folder, "back", "notes.txt").exists())

    def test_a_log_with_no_goldens_writes_none_and_the_command_says_so(self):
        with tempfile.TemporaryDirectory() as folder:
            log = Path(folder, "run.log")
            log.write_text("nothing here\n")
            self.assertEqual(goldens.extract(log, Path(folder, "back")), [])
            self.assertEqual(goldens.main(["extract", str(log), str(Path(folder, "back"))]), 1)
            self.assertEqual(goldens.main(["extract"]), 2)


if __name__ == "__main__":
    unittest.main()
