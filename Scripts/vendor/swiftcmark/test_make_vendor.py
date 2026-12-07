#!/usr/bin/env python3
"""Tests of make_vendor.py: run `python3 -I -B Scripts/vendor/swiftcmark/test_make_vendor.py`.

The ones that matter most need swift-cmark's checkout at the pinned revision (the
folder TEXTMOUTH_SWIFTCMARK_CHECKOUT names; no build makes one any more) and are
skipped without it: the committed copy equals what the script
writes, and every file of the copy equals the release's, byte for byte. The
others use a small release written to a temporary folder.
"""
import contextlib
import io
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import make_vendor  # noqa: E402  (imported by path, after sys.path is set)

# The checkout of swift-cmark the real-release tests read, or None (they are then skipped).
REAL_CHECKOUT = Path(os.environ["TEXTMOUTH_SWIFTCMARK_CHECKOUT"]) if os.environ.get("TEXTMOUTH_SWIFTCMARK_CHECKOUT") else None


def write(path, data):
    """Writes `data` (text or bytes) to `path`, making its folders."""
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data if isinstance(data, bytes) else data.encode("utf-8"))


def make_release(folder):
    """A release in miniature under `folder`: both products' folders with a source, a header, and a module map each;
    files the package leaves out (the re2c sources, CMake files, a template, the command-line tool); and a licence
    with CRLF line endings, which the copy must keep."""
    for name in ("src/a.c", "src/b.h", "src/table.inc", "src/include/a.h", "src/include/module.modulemap",
                 "extensions/e.c", "extensions/e.h", "extensions/include/e.h", "extensions/include/module.modulemap"):
        write(folder / name, f"// {name}\n")
    for name in ("src/scanners.re", "src/CMakeLists.txt", "src/config.h.in", "src/libcmark-gfm.pc.in",
                 "extensions/ext_scanners.re", "extensions/CMakeLists.txt", "bin/main.c", "api_test/main.c",
                 "test/spec.txt", "README.md", "Package.swift"):
        write(folder / name, "left out\n")
    write(folder / "COPYING", b"Copyright\r\nline two\r\n")
    return folder


class Real(unittest.TestCase):
    """The script on swift-cmark's own checkout and the committed copy."""

    def setUp(self):
        self.source = REAL_CHECKOUT
        if self.source is None or not (self.source / "src").is_dir():
            self.skipTest("no swift-cmark checkout: set TEXTMOUTH_SWIFTCMARK_CHECKOUT to one")

    def test_the_checkout_is_the_pinned_revision(self):
        self.assertEqual(make_vendor.checkout_revision(self.source), make_vendor.RELEASE_REVISION)

    def test_every_file_of_the_copy_is_the_releases_own_bytes(self):
        files = make_vendor.planned_files(self.source)
        self.assertGreater(len(files), 60)
        for name, data in files.items():
            if name != make_vendor.REVISION_NAME:
                self.assertEqual(data, (self.source / name).read_bytes(), name)

    def test_every_c_file_the_package_compiles_is_copied(self):
        # The package's two targets take every .c file of src and extensions (their only excludes are .re, .in, and CMake).
        files = make_vendor.planned_files(self.source)
        for folder in ("src", "extensions"):
            for path in (self.source / folder).glob("*.c"):
                self.assertIn(f"{folder}/{path.name}", files)

    def test_the_two_module_maps_and_the_licence_are_copied(self):
        files = make_vendor.planned_files(self.source)
        for name in ("src/include/module.modulemap", "extensions/include/module.modulemap", "COPYING", "REVISION"):
            self.assertIn(name, files)

    def test_nothing_the_package_leaves_out_is_copied(self):
        for name in make_vendor.planned_files(self.source):
            self.assertFalse(name.endswith((".re", ".in", "CMakeLists.txt", ".md", ".swift")), name)
            self.assertFalse(name.startswith(("bin/", "api_test/", "test/", "fuzz/", "man/")), name)

    def test_the_committed_copy_is_what_the_script_writes(self):
        if not make_vendor.DEFAULT_OUTPUT.is_dir():
            self.skipTest("no Vendor/swift-cmark to compare")
        with contextlib.redirect_stdout(io.StringIO()) as output:
            status = make_vendor.main(["--source", str(self.source), "--check"])
        self.assertEqual(status, 0, output.getvalue())


class Small(unittest.TestCase):
    """The rules, on a small release."""

    def test_only_the_products_files_are_planned(self):
        with tempfile.TemporaryDirectory() as scratch:
            files = make_vendor.planned_files(make_release(Path(scratch)), check_revision=False)
        self.assertEqual(sorted(files), sorted([
            "src/a.c", "src/b.h", "src/table.inc", "src/include/a.h", "src/include/module.modulemap",
            "extensions/e.c", "extensions/e.h", "extensions/include/e.h", "extensions/include/module.modulemap",
            "COPYING", "REVISION"]))

    def test_the_revision_file_names_the_release_the_repository_and_the_commit(self):
        lines = make_vendor.revision_file_text().splitlines()
        self.assertEqual(lines, [f"swift-cmark {make_vendor.RELEASE_VERSION}", make_vendor.RELEASE_URL,
                                 make_vendor.RELEASE_REVISION])
        self.assertRegex(make_vendor.RELEASE_REVISION, r"^[0-9a-f]{40}$")

    def test_line_endings_are_kept(self):
        with tempfile.TemporaryDirectory() as scratch:
            files = make_vendor.planned_files(make_release(Path(scratch)), check_revision=False)
        self.assertEqual(files["COPYING"], b"Copyright\r\nline two\r\n")

    def test_write_then_check_agree_and_a_change_is_found(self):
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch)
            release, output = make_release(folder / "release"), folder / "out"
            arguments = ["--source", str(release), "--output", str(output), "--no-revision-check"]
            with contextlib.redirect_stdout(io.StringIO()):
                self.assertEqual(make_vendor.main(arguments), 0)
                self.assertEqual(make_vendor.main(arguments + ["--check"]), 0, "a fresh write checks clean")
            self.assertEqual((output / "COPYING").read_bytes(), b"Copyright\r\nline two\r\n")
            # A hand edit, a missing file, and a stray file are each found.
            write(output / "src" / "a.c", "// edited\n")
            write(output / "src" / "old.c", "")
            (output / "extensions" / "e.c").unlink()
            with contextlib.redirect_stdout(io.StringIO()) as report:
                self.assertEqual(make_vendor.main(arguments + ["--check"]), 1)
            self.assertIn("differs: src/a.c", report.getvalue())
            self.assertIn("differs: extensions/e.c", report.getvalue())
            self.assertIn("extra: src/old.c", report.getvalue())

    def test_a_stray_file_is_reported_and_never_deleted(self):
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch)
            release, output = make_release(folder / "release"), folder / "out"
            write(output / "src" / "gone.c", "// the release dropped it\n")
            with contextlib.redirect_stdout(io.StringIO()) as report:
                make_vendor.main(["--source", str(release), "--output", str(output), "--no-revision-check"])
            self.assertIn("stale", report.getvalue())
            self.assertTrue((output / "src" / "gone.c").exists())

    def test_a_missing_folder_or_licence_stops_the_script_and_writes_nothing(self):
        with tempfile.TemporaryDirectory() as scratch:
            folder = Path(scratch)
            release = make_release(folder / "release")
            (release / "COPYING").unlink()
            with contextlib.redirect_stderr(io.StringIO()) as errors:
                status = make_vendor.main(["--source", str(release), "--output", str(folder / "out"), "--no-revision-check"])
            self.assertEqual(status, 2)
            self.assertIn("COPYING", errors.getvalue())
            self.assertFalse((folder / "out").exists())
            with self.assertRaises(make_vendor.VendorError):
                make_vendor.planned_files(folder / "no-such-release", check_revision=False)

    def test_a_checkout_at_another_revision_is_refused(self):
        with tempfile.TemporaryDirectory() as scratch:
            release = make_release(Path(scratch))
            write(release / ".git" / "HEAD", "0" * 40 + "\n")
            with self.assertRaises(make_vendor.VendorError) as problem:
                make_vendor.planned_files(release)
            self.assertIn(make_vendor.RELEASE_REVISION, str(problem.exception))
            # The pinned revision passes, whether HEAD names it or a branch file does.
            write(release / ".git" / "HEAD", make_vendor.RELEASE_REVISION + "\n")
            self.assertIn("COPYING", make_vendor.planned_files(release))
            write(release / ".git" / "HEAD", "ref: refs/heads/pin\n")
            write(release / ".git" / "refs" / "heads" / "pin", make_vendor.RELEASE_REVISION + "\n")
            self.assertIn("COPYING", make_vendor.planned_files(release))

    def test_the_source_is_required_and_the_usage_says_what_to_give(self):
        # No build makes a swift-cmark checkout any more, so the script has no default to fall back on.
        with contextlib.redirect_stderr(io.StringIO()) as errors:
            with self.assertRaises(SystemExit) as stopped:
                make_vendor.main([])
        self.assertEqual(stopped.exception.code, 2)
        self.assertIn("--source", errors.getvalue())
        self.assertFalse(hasattr(make_vendor, "DEFAULT_SOURCE"))
        self.assertIn("--source DIR [--output DIR]", make_vendor.__doc__)

    def test_a_checkout_with_no_history_is_refused(self):
        with tempfile.TemporaryDirectory() as scratch:
            with self.assertRaises(make_vendor.VendorError):
                make_vendor.planned_files(make_release(Path(scratch)))


class Tracking(unittest.TestCase):
    """The copy is in version control."""

    def test_the_copy_and_its_script_are_tracked_by_git(self):
        """The .gitignore ignores *.txt, *.md and the like: a file added without -f stays on one disk, and no other
        checkout can build. REVISION and the module maps are checked by name."""
        root = make_vendor.REPOSITORY
        if not (root / "Vendor" / "swift-cmark").is_dir():
            self.skipTest("no Vendor/swift-cmark")
        for name in ("COPYING", "REVISION", "src/include/module.modulemap", "extensions/include/module.modulemap",
                     "src/cmark.c", "extensions/table.c"):
            result = subprocess.run(["git", "ls-files", "--error-unmatch", f"Vendor/swift-cmark/{name}"],
                                    cwd=root, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, f"{name} is not tracked by git")


if __name__ == "__main__":
    unittest.main()
