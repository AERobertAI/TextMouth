"""Tests of run-ios-build.py: the iPhone build the GitHub workflow runs beside the tests.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

No test builds anything. Each replaces the xcodebuild command with a small Python child that prints what a build
prints, and gives the script an output folder in a temporary directory.
"""
import contextlib
import importlib.util
import io
import os
import shlex
import shutil
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from heavy_lock_case import HeavyLockTestCase  # noqa: F401  (puts the scripts' folder on the path)
import test_command  # noqa: E402

AGENTS = Path(test_command.AGENTS)
# The script's name has hyphens, so it is loaded by path.
_spec = importlib.util.spec_from_file_location("run_ios_build", AGENTS / "run-ios-build.py")
ios = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(ios)

# Where a runner checks the repository out, and a log of a build that failed to compile in two files.
RUNNER_ROOT = Path("/Users/runner/work/TextMouth/TextMouth")
LOG_FAILED = f"""\
CompileSwift normal arm64 {RUNNER_ROOT}/TextMouth/Phone/PhoneAppModel.swift
{RUNNER_ROOT}/TextMouth/Phone/PhoneAppModel.swift:41:9: error: cannot find 'NSWorkspace' in scope
        NSWorkspace.shared.open(url)
        ^~~~~~~~~~~
{RUNNER_ROOT}/TextMouth/Phone/PhoneAppModel.swift:77:3: warning: variable 'x' was never mutated
{RUNNER_ROOT}/TextMouth/Services/Foo.swift:5:1: error: expected declaration
{RUNNER_ROOT}/TextMouth/Services/Foo.swift:5:1: error: expected declaration
{RUNNER_ROOT}/TextMouth/Phone/PhoneAppModel.swift:41:9: error: cannot find 'NSWorkspace' in scope
** TEST BUILD FAILED **
"""
LOG_PASSED = "CompileSwift normal arm64 Foo.swift\n** TEST BUILD SUCCEEDED **\n"


class ParsingTests(unittest.TestCase):
    """The errors are read from the log once each, with paths relative to the repository."""

    def test_errors_are_listed_once_in_first_seen_order_with_repository_relative_paths(self):
        self.assertEqual(ios.parse_errors(LOG_FAILED, RUNNER_ROOT), [
            "TextMouth/Phone/PhoneAppModel.swift:41:9: error: cannot find 'NSWorkspace' in scope",
            "TextMouth/Services/Foo.swift:5:1: error: expected declaration"])

    def test_warnings_and_notes_are_not_errors(self):
        log = f"{RUNNER_ROOT}/A.swift:1:1: warning: w\n{RUNNER_ROOT}/A.swift:1:1: note: n\n"
        self.assertEqual(ios.parse_errors(log, RUNNER_ROOT), [])

    def test_an_error_that_names_no_file_is_kept_without_one(self):
        log = "error: Unable to find a destination matching the provided destination specifier\nld: symbol(s) not found\n"
        self.assertEqual(ios.parse_errors(log, RUNNER_ROOT), [
            "error: Unable to find a destination matching the provided destination specifier",
            "error: symbol(s) not found"])

    def test_xcodebuilds_own_error_line_is_an_error_without_a_file(self):
        log = "xcodebuild: error: Unable to find a destination matching the provided destination specifier:\n"
        self.assertEqual(ios.parse_errors(log, RUNNER_ROOT),
                         ["error: Unable to find a destination matching the provided destination specifier:"])

    def test_the_swift_frontends_unknown_location_error_is_an_error_without_a_file(self):
        # Train 1116-2122's stale-module errors came as "<unknown>:0: error: ..." and the build was reported as ending
        # "with no error line".
        log = ("<unknown>:0: error: file '/r/TextMouthBraille/include/module.modulemap' has been modified since the module "
               "file '/r/dd/SwiftExplicitPrecompiledModules/A.pcm' was built: size changed (was 383, now 849)\n"
               "<unknown>:0: note: please rebuild precompiled file '/r/dd/SwiftExplicitPrecompiledModules/A.pcm'\n")
        errors = ios.parse_errors(log, RUNNER_ROOT)
        self.assertEqual(len(errors), 1, errors)
        self.assertTrue(errors[0].startswith("error: file '/r/TextMouthBraille/include/module.modulemap' has been modified"))
        self.assertTrue(ios.runner_module_cache.stale_cache_only(errors), "all of them are the stale cache's")

    def test_a_path_outside_the_repository_stays_whole(self):
        log = "/Users/runner/Library/Foo.swift:2:3: error: bad\n"
        self.assertEqual(ios.parse_errors(log, RUNNER_ROOT), ["/Users/runner/Library/Foo.swift:2:3: error: bad"])

    def test_files_are_counted_once_each_and_an_unlocated_error_names_none(self):
        errors = ["a/B.swift:1:2: error: x", "a/B.swift:9:9: error: y", "c/D.swift:1:1: error: z", "error: no file"]
        self.assertEqual(ios.files_of(errors), ["a/B.swift", "c/D.swift"])

    def test_a_missing_platform_is_recognised(self):
        self.assertTrue(ios.platform_missing("error: iOS 26.0 is not installed. To use with Xcode, first download and install the platform"))
        self.assertFalse(ios.platform_missing(LOG_FAILED))

    def test_a_missing_platform_is_recognised_whatever_the_xcodes_ios_version(self):
        # Each Xcode names its own SDK: 26.0.1 said "iOS 26.0 is not installed", 27.2 says 27.2.
        for version in ("26.0", "27.2", "28"):
            with self.subTest(version=version):
                self.assertTrue(ios.platform_missing(f"error: iOS {version} is not installed. Please download and install the platform"))
        self.assertFalse(ios.platform_missing("note: Xcode is not installed on a volume"))


class SummaryTests(unittest.TestCase):
    """The summary says passed or failed, with the counts and the reason a build could not run."""

    def write(self, errors, log, status=0, timed_out=False, seconds=90.0):
        """Writes the results into a temporary folder; returns (passed, summary text, errors text)."""
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            passed = ios.write_results(out, errors, log, status, timed_out, seconds, 45)
            return passed, (out / "ios-summary.txt").read_text(), (out / "ios-errors.txt").read_text()

    def test_a_build_that_succeeded_passes_with_no_errors_listed(self):
        passed, summary, errors = self.write([], LOG_PASSED)
        self.assertTrue(passed)
        self.assertEqual(summary.splitlines()[:3][0], "iOS build: PASSED")
        self.assertIn("Errors in the app: 0 in 0 files", summary)
        self.assertIn("Minutes: 1.5", summary)
        self.assertEqual(errors, "")

    def test_a_build_with_errors_fails_and_lists_them_by_file(self):
        found = ios.parse_errors(LOG_FAILED, RUNNER_ROOT)
        passed, summary, errors = self.write(found, LOG_FAILED, status=65)
        self.assertFalse(passed)
        self.assertIn("iOS build: FAILED", summary)
        self.assertIn("Errors in the app: 2 in 2 files", summary)
        self.assertEqual(errors.splitlines(), found)

    def test_a_zero_exit_without_the_success_line_is_not_a_pass(self):
        passed, summary, _ = self.write([], "nothing useful\n", status=0)
        self.assertFalse(passed)
        self.assertIn("Reason: xcodebuild ended with status 0 and no error line", summary)

    def test_a_stopped_build_says_so(self):
        passed, summary, _ = self.write([], LOG_PASSED, status=-15, timed_out=True)
        self.assertFalse(passed)
        self.assertIn("Reason: the build was stopped after 45 minutes", summary)

    def test_a_missing_platform_is_named_as_the_reason(self):
        log = "error: iOS 26.0 is not installed. To use with Xcode, first download and install the platform\n"
        passed, summary, _ = self.write(ios.parse_errors(log, RUNNER_ROOT), log, status=70)
        self.assertFalse(passed)
        self.assertIn("lacks the iOS Simulator platform or SDK", summary)


class CommandTests(unittest.TestCase):
    """The build is the committed iPhone scheme, for a generic Simulator, unsigned, and runs no test."""

    def test_the_candidate_builds_a_testable_release_app_for_the_unit_bundle(self):
        """A Debug interface run keeps the scheme defaults. Only the candidate units use the full profile."""
        command = ios.build_command("build/x", release=True)
        self.assertEqual(command[command.index("-configuration") + 1], "Release")
        for setting in ("SWIFT_LTO=" + ios.size_settings.LTO_BUT_IN_TESTS, "ENABLE_TESTABILITY=YES", "LD_EXPORT_SYMBOLS=YES",
                        "SWIFT_OPTIMIZATION_LEVEL=-Osize"):
            self.assertIn(setting, command)
        self.assertNotIn("-internalize-at-link", " ".join(command))
        self.assertNotIn("-configuration", ios.build_command("build/x"))

    def test_the_command_builds_for_testing_without_signing_or_a_device(self):
        command = ios.build_command("build/x")
        self.assertEqual(command[:2], ["xcodebuild", "build-for-testing"])
        self.assertEqual(command[command.index("-scheme") + 1], "TextMouthiOS")
        self.assertEqual(command[command.index("-destination") + 1], "generic/platform=iOS Simulator")
        self.assertEqual(command[command.index("-derivedDataPath") + 1], "build/x")
        self.assertIn("CODE_SIGNING_ALLOWED=NO", command)
        self.assertNotIn("test", command[1:2])

    def test_only_a_github_runner_signs_the_build_and_then_to_run_locally(self):
        """The system runs the app's actions for a test in no unsigned build (FR128), and nothing is signed on the Mac."""
        here = ios.build_command("build/x", environment={})
        self.assertIn("CODE_SIGNING_ALLOWED=NO", here)
        self.assertNotIn("CODE_SIGN_IDENTITY=-", here)
        there = ios.build_command("build/x", environment={"GITHUB_ACTIONS": "true"})
        self.assertNotIn("CODE_SIGNING_ALLOWED=NO", there)
        for setting in ("CODE_SIGN_STYLE=Manual", "CODE_SIGN_IDENTITY=-", "CODE_SIGNING_REQUIRED=NO"):
            self.assertIn(setting, there)
        self.assertFalse([word for word in there if "DEVELOPMENT_TEAM" in word or "keychain" in word.lower()])

    def test_the_command_builds_for_one_architecture_only(self):
        """Both architectures compiled every file twice on the runner; the command names the machine's own."""
        self.assertIn("ARCHS=arm64", ios.build_command("build/x", architecture="arm64"))
        self.assertIn("ARCHS=x86_64", ios.build_command("build/x", architecture="x86_64"))
        with mock.patch.object(ios.platform, "machine", return_value="arm64"):
            self.assertIn("ARCHS=arm64", ios.build_command("build/x"))

    def test_the_host_architecture_is_named_by_xcodes_word(self):
        self.assertEqual(ios.host_architecture("arm64"), "arm64")
        self.assertEqual(ios.host_architecture("aarch64"), "arm64")
        self.assertEqual(ios.host_architecture("x86_64"), "x86_64")
        self.assertEqual(ios.host_architecture("AMD64"), "x86_64")
        # A machine that is neither names no architecture, and the build asks for none.
        self.assertIsNone(ios.host_architecture("riscv64"))
        with mock.patch.object(ios.platform, "machine", return_value="riscv64"):
            self.assertFalse([word for word in ios.build_command("build/x") if word.startswith("ARCHS=")])

    def test_the_scheme_the_command_names_is_committed(self):
        scheme = AGENTS.parents[1] / "TextMouth.xcodeproj" / "xcshareddata" / "xcschemes" / "TextMouthiOS.xcscheme"
        self.assertTrue(scheme.exists(), "the iPhone scheme is gone, so the runner's build has nothing to build")


class RunTests(unittest.TestCase):
    """main() with a stand-in for xcodebuild."""

    def test_the_candidate_build_requires_a_github_runner(self):
        """Do not let a full link run on a development Mac even if its request is copied there."""
        with mock.patch.dict(os.environ, {"GITHUB_ACTIONS": "false"}), \
                mock.patch.object(ios, "run_build", side_effect=AssertionError("started a build")), \
                contextlib.redirect_stderr(io.StringIO()) as error:
            status = ios.main(["--release-units"])
        self.assertEqual(status, 2)
        self.assertIn("GitHub", error.getvalue())

    def run_main(self, script, *arguments):
        """Runs main with the build replaced by `script` (Python source); returns (status, output folder text files)."""
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        out = Path(folder.name) / "out"
        fake = [sys.executable, "-c", script]
        output = io.StringIO()
        with mock.patch.object(ios, "build_command", return_value=fake), mock.patch.object(ios, "ROOT", Path(folder.name)), \
                contextlib.redirect_stdout(output):
            status = ios.main(["--out", "out", *arguments])
        return status, {path.name: path.read_text() for path in out.iterdir()}, output.getvalue()

    def test_a_build_that_compiles_writes_a_passing_summary_and_exits_0(self):
        status, files, printed = self.run_main("print('** TEST BUILD SUCCEEDED **')")
        self.assertEqual(status, 0)
        self.assertTrue(files["ios-summary.txt"].startswith("iOS build: PASSED"))
        self.assertIn("TEST BUILD SUCCEEDED", files["ios.log"])
        self.assertIn("iOS build: PASSED", printed)

    def test_a_build_that_does_not_compile_is_a_result_and_still_exits_0(self):
        script = ("import sys; print('/x/Foo.swift:3:4: error: no such thing'); print('** TEST BUILD FAILED **'); "
                  "sys.exit(65)")
        status, files, _ = self.run_main(script)
        self.assertEqual(status, 0, "the tests and the iPhone build are judged apart")
        self.assertTrue(files["ios-summary.txt"].startswith("iOS build: FAILED"))
        self.assertEqual(files["ios-errors.txt"], "/x/Foo.swift:3:4: error: no such thing\n")

    def test_a_build_that_outlives_its_limit_is_stopped_and_says_so(self):
        status, files, _ = self.run_main("import time; time.sleep(60)", "--limit-minutes", "0.01")
        self.assertEqual(status, 0)
        self.assertIn("Reason: the build was stopped after 0.01 minutes", files["ios-summary.txt"])


# The error of train 1116-1349's iPhone build, which no branch's code caused: a module cache from another runner image.
STALE_ERROR = ("error: Clang dependency scanner failure: fatal error: file '/Applications/Xcode_26.0.1.app/Contents/Developer/"
               "Toolchains/XcodeDefault.xctoolchain/usr/lib/swift/clang/include/module.modulemap' has been modified since the "
               "module file '/Users/runner/work/TextMouth/TextMouth/build/remote-DerivedData-ios/ModuleCache.noindex/"
               "1TV4X376J16CB/_Builtin_stdbool-FTUUUU4ZHFEK.pcm' was built: mtime changed (was 1793595417, now 1794497068)")


# What train 1117-0527 (TextMouthBrailleLibrary.c, a race) and train 1117-1219 (a restored cache) printed: the error has a
# file in front of it as "fatal error:", so the error census reads no error line, and it is not the stale-module error.
MISSING_ERROR = ("/Users/runner/work/TextMouth/TextMouth/TextMouthBraille/TextMouthBrailleLibrary.c:39:2: fatal error: module "
                 "file '/Users/runner/work/TextMouth/TextMouth/build/remote-DerivedData-ios/Build/Intermediates.noindex/"
                 "ExplicitPrecompiledModules/_Builtin_stdint-KLL6A9NC5YCI0GN88HDENJNR.pcm' not found: module file not found")
# Train 1117-1219's line, from the toolchain's own header.
MISSING_ERROR_STDDEF = ("/Applications/Xcode_26.0.1.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/clang/17/"
                        "include/stddef.h:89:2: fatal error: module file '/Users/runner/work/TextMouth/TextMouth/build/"
                        "remote-DerivedData-ios/Build/Intermediates.noindex/ExplicitPrecompiledModules/"
                        "_Builtin_stddef-9GGUBAMBUN08H8VY1LWYJDQUK.pcm' not found: module file not found")
# Train 1130-1802's first try under Xcode 27.2: a restored explicit module built from an older TextMouthFFmpegSession.h.
STALE_EXPLICIT_ERROR = ("<unknown>:0: error: file '/Users/runner/work/TextMouth/TextMouth/TextMouthFFmpeg/include/"
                        "TextMouthFFmpegSession.h' has been modified since the module file '/Users/runner/work/TextMouth/"
                        "TextMouth/build/remote-DerivedData-ios/Build/Intermediates.noindex/SwiftExplicitPrecompiledModules/"
                        "TextMouthFFmpegSession-DQTMCLFMNONQEAVM33IXAS3SJ.pcm' was built")
# And its retry's line, once the caches were emptied: the dependency scan the build database still counted was gone.
SCAN_ERROR = ("error: Failed to query serialized dependencies at '/Users/runner/work/TextMouth/TextMouth/build/"
              "remote-DerivedData-ios/Build/Intermediates.noindex/ExplicitPrecompiledModules/"
              "cmark_gfm-BATG8UYE1L470IDULDJU8OYC7.scan' with timestamp <unknown>; No such file or directory (2)")


# A missing header, as Clang words it: a file, a line and a column in front of "fatal error:" (TL08).
MISSING_HEADER = "/Users/runner/work/TextMouth/TextMouth/TextMouthBraille/TextMouthBrailleLibrary.c:12:10: fatal error: 'liblouis.h' file not found"
# The stale-module error with a file in front of it. A made-up line: no train's line kept here has that error so (train
# 1116-1349's came after "error: Clang dependency scanner failure:", trains 1116-2122's and 1130-1802's as "<unknown>:0:
# error:"); only its module's name is 1116-1349's.
STALE_LOCATED_ERROR = ("/Users/runner/work/TextMouth/TextMouth/TextMouthBraille/TextMouthBrailleLibrary.c:1:1: fatal error: file "
                       "'/r/TextMouthBraille/include/module.modulemap' has been modified since the module file '/r/dd/"
                       "ModuleCache.noindex/A/_Builtin_stdbool-FTUUUU4ZHFEK.pcm' was built: mtime changed (was 1, now 2)")


class LocatedFatalErrorTests(unittest.TestCase):
    """TL08: a "fatal error:" with a file in front of it is an error of that file, unless the module cache caused it."""

    def test_a_missing_header_is_an_error_of_its_file_with_a_repository_relative_path(self):
        self.assertEqual(ios.parse_errors(MISSING_HEADER + "\n", RUNNER_ROOT),
                         ["TextMouthBraille/TextMouthBrailleLibrary.c:12:10: error: 'liblouis.h' file not found"])

    def test_a_located_fatal_error_has_the_same_file_in_a_single_job_and_the_joined_count(self):
        errors = ios.parse_errors(MISSING_HEADER + f"\n{RUNNER_ROOT}/A.swift:1:2: error: x\n", RUNNER_ROOT)
        self.assertEqual(ios.files_of(errors), ["A.swift", "TextMouthBraille/TextMouthBrailleLibrary.c"])
        # merge_ios_shards.join_build and run_suite need to count the same files.
        lines, joined = ios.merge_ios_shards.join_build({1: ["iOS build: FAILED"]}, {1: errors}, 1)
        self.assertEqual(joined, errors)
        self.assertIn("Errors in the app: 2 in 2 files", lines)

    def test_a_located_fatal_error_printed_twice_is_listed_once(self):
        # xcodebuild repeats a diagnostic in its closing summary of the failed commands.
        self.assertEqual(len(ios.parse_errors(f"{MISSING_HEADER}\n{MISSING_HEADER}\n", RUNNER_ROOT)), 1)

    def test_the_module_cache_errors_in_located_form_are_not_counted(self):
        # TL06 names these (the missing module of train 1117-0527, the stale module): the cache's, not the branch's.
        for line in (MISSING_ERROR, MISSING_ERROR_STDDEF, STALE_LOCATED_ERROR):
            with self.subTest(line=line[-60:]):
                self.assertEqual(ios.parse_errors(line + "\n", RUNNER_ROOT), [])

    def test_the_cache_errors_that_name_no_file_are_still_counted_as_before(self):
        # They start at "error:", so the census has always read them; TL06's cure reads them from ios-errors.txt.
        for line in (STALE_ERROR, SCAN_ERROR, STALE_EXPLICIT_ERROR):
            with self.subTest(line=line[:40]):
                self.assertEqual(len(ios.parse_errors(line + "\n", RUNNER_ROOT)), 1)

    def test_a_missing_header_beside_a_cache_error_counts_only_the_header(self):
        errors = ios.parse_errors(f"{MISSING_ERROR}\n{MISSING_HEADER}\n", RUNNER_ROOT)
        self.assertEqual(errors, ["TextMouthBraille/TextMouthBrailleLibrary.c:12:10: error: 'liblouis.h' file not found"])
        self.assertFalse(ios.runner_module_cache.stale_cache_only(errors), "a real error is the branch's to fix")

    def test_a_build_that_fails_on_a_missing_header_names_its_file_and_not_the_missing_error_line(self):
        log = f"{MISSING_HEADER}\n** TEST BUILD FAILED **\n"
        with tempfile.TemporaryDirectory() as folder:
            out = Path(folder)
            passed = ios.write_results(out, ios.parse_errors(log, RUNNER_ROOT), log, 65, False, 60.0, 45)
            summary = (out / "ios-summary.txt").read_text()
            listed = (out / "ios-errors.txt").read_text()
        self.assertFalse(passed)
        self.assertIn("Errors in the app: 1 in 1 files", summary)
        self.assertNotIn("no error line", summary)
        self.assertNotIn("module cache", summary)
        self.assertEqual(listed, "TextMouthBraille/TextMouthBrailleLibrary.c:12:10: error: 'liblouis.h' file not found\n")

    def test_a_missing_header_is_not_retried_as_a_cache_failure(self):
        self.assertFalse(ios.needs_retry(65, False, MISSING_HEADER))


class RetryTests(unittest.TestCase):
    """A build that fails for the module cache is run once more in the same limit: on a runner from an empty derived-data
    folder, elsewhere with the module caches emptied. A test whose answer differs on a runner says which it is."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        # The derived-data folder the script uses by default, with a module cache and a product in it.
        self.derived = self.folder / "build" / "remote-DerivedData-ios"
        (self.derived / "ModuleCache.noindex").mkdir(parents=True)
        (self.derived / "ModuleCache.noindex" / "old.pcm").write_text("x")
        (self.derived / "Build" / "Products").mkdir(parents=True)
        (self.derived / "Build" / "Products" / "kept.o").write_text("x")
        # Xcode 26's explicitly built Swift modules, which a stale build of train 1116-2122 failed on (TL02).
        self.explicit = self.derived / "Build" / "Intermediates.noindex" / "SwiftExplicitPrecompiledModules"
        self.explicit.mkdir(parents=True)
        (self.explicit / "Stale-ABC.pcm").write_text("x")
        self.limits = []

    def fake_build(self, first, second):
        """A stand-in build: its first run prints `first` and exits 65 when `first` is not None, and every later run does
        what `second` says (its text, exiting 0 if it holds SUCCEEDED, else 65). It also prints whether the module cache
        was still there when it started, so that a test sees what the retry emptied."""
        marker = self.folder / "tried"
        program = (
            "import os, sys\n"
            f"marker = {str(marker)!r}\n"
            f"cache = {str(self.derived / 'ModuleCache.noindex')!r}\n"
            "print('MODULE CACHE', 'present' if os.path.exists(cache) else 'gone')\n"
            "again = os.path.exists(marker)\n"
            "open(marker, 'w').write('x')\n"
            f"text = {second!r} if again else {first!r}\n"
            "print(text)\n"
            "sys.exit(0 if 'SUCCEEDED' in text else 65)\n")
        return [sys.executable, "-c", program]

    def run_main(self, command, limit="20"):
        """Runs main with `command` as the build; returns (status, the output folder's files, what was printed)."""
        real = ios.run_build

        def spy(build, log, limit_minutes, append=False):
            self.limits.append(limit_minutes)
            return real(build, log, limit_minutes, append)

        output = io.StringIO()
        with mock.patch.object(ios, "build_command", return_value=command), mock.patch.object(ios, "ROOT", self.folder), \
                mock.patch.object(ios, "run_build", spy), contextlib.redirect_stdout(output):
            status = ios.main(["--out", "out", "--limit-minutes", limit])
        out = self.folder / "out"
        return status, {path.name: path.read_text() for path in out.iterdir()}, output.getvalue()

    def test_off_a_runner_a_build_that_fails_for_the_stale_cache_is_run_again_with_the_caches_emptied_and_passes(self):
        with mock.patch.dict(ios.os.environ, {"GITHUB_ACTIONS": "false"}):
            status, files, printed = self.run_main(self.fake_build(STALE_ERROR, "** TEST BUILD SUCCEEDED **"))
        self.assertEqual(status, 0)
        self.assertTrue(files["ios-summary.txt"].startswith("iOS build: PASSED"), files["ios-summary.txt"])
        # The first try saw the old cache and the second did not.
        self.assertEqual(files["ios.log"].count("MODULE CACHE present"), 1)
        self.assertEqual(files["ios.log"].count("MODULE CACHE gone"), 1)
        self.assertEqual(files["ios-errors.txt"], "", "only the retry's errors count")
        # Everything but the module caches is kept: this is not a clean build.
        self.assertTrue((self.derived / "Build" / "Products" / "kept.o").exists())
        self.assertFalse(self.explicit.exists(), "the retry emptied the explicitly built Swift modules too")

    def test_a_build_that_fails_for_a_module_file_not_found_is_run_again_with_the_caches_emptied_and_passes(self):
        # TL06: the same cure as for the stale module, from the same test of the log.
        status, files, _ = self.run_main(self.fake_build(MISSING_ERROR, "** TEST BUILD SUCCEEDED **"))
        self.assertEqual(status, 0)
        self.assertTrue(files["ios-summary.txt"].startswith("iOS build: PASSED"), files["ios-summary.txt"])
        self.assertEqual(files["ios.log"].count("MODULE CACHE gone"), 1, "the retry started with the caches emptied")
        retried = [line for line in files["ios-summary.txt"].splitlines() if line.startswith("Retried: ")]
        self.assertEqual(len(retried), 1)
        self.assertIn(ios.runner_module_cache.MISSING_MARKER, retried[0])

    def test_a_module_file_not_found_starts_from_an_empty_folder_on_a_runner_and_restamps(self):
        # The build database still claims the missing module, so emptying the caches is not the cure (TL06 review 2).
        for line in (MISSING_ERROR, MISSING_ERROR_STDDEF):
            (self.derived / "Build" / "Products").mkdir(parents=True, exist_ok=True)
            (self.derived / "Build" / "Products" / "kept.o").write_text("x")
            (self.derived / "tried-marker-folder").mkdir(exist_ok=True)
            stamped = []
            (self.folder / "tried").unlink(missing_ok=True)
            with mock.patch.dict(ios.os.environ, {"GITHUB_ACTIONS": "true"}), \
                    mock.patch.object(ios.runner_module_cache, "prepare", lambda derived, root: stamped.append(Path(derived))):
                _, files, _ = self.run_main(self.fake_build(line, "** TEST BUILD SUCCEEDED **"))
            self.assertTrue(files["ios-summary.txt"].startswith("iOS build: PASSED"), files["ios-summary.txt"])
            self.assertFalse((self.derived / "Build" / "Products" / "kept.o").exists(), "the whole folder was started over")
            self.assertFalse((self.derived / "tried-marker-folder").exists())
            # Once before the first build, and once more for the folder that was started over.
            self.assertEqual([path.resolve() for path in stamped], [self.derived.resolve()] * 2,
                             "the toolchain's stamp is written again for the folder")

    def test_a_module_file_not_found_off_a_runner_only_empties_the_caches(self):
        with mock.patch.dict(ios.os.environ, {"GITHUB_ACTIONS": "false"}):
            _, files, _ = self.run_main(self.fake_build(MISSING_ERROR, "** TEST BUILD SUCCEEDED **"))
        self.assertTrue((self.derived / "Build" / "Products" / "kept.o").exists())
        self.assertEqual(files["ios.log"].count("MODULE CACHE gone"), 1)

    def test_a_stale_module_on_a_runner_starts_from_an_empty_folder_and_restamps(self):
        # Xcode 26 rebuilt a stale module once the caches were emptied, so this retry used to keep the rest of the folder.
        # Under Xcode 27 emptying them leaves the build database claiming the scans it removed (train 1130-1802), so a
        # stale module starts over as a missing one does.
        stamped = []
        with mock.patch.dict(ios.os.environ, {"GITHUB_ACTIONS": "true"}), \
                mock.patch.object(ios.runner_module_cache, "prepare", lambda derived, root: stamped.append(Path(derived))):
            _, files, printed = self.run_main(self.fake_build(STALE_EXPLICIT_ERROR, "** TEST BUILD SUCCEEDED **"))
        self.assertTrue(files["ios-summary.txt"].startswith("iOS build: PASSED"), files["ios-summary.txt"])
        self.assertFalse((self.derived / "Build" / "Products" / "kept.o").exists(), "the whole folder was started over")
        self.assertEqual([path.resolve() for path in stamped], [self.derived.resolve()] * 2,
                         "the toolchain's stamp is written again for the folder")
        self.assertIn("starting from an empty derived-data folder", printed)
        retried = [line for line in files["ios-summary.txt"].splitlines() if line.startswith("Retried: ")]
        self.assertEqual(len(retried), 1, files["ios-summary.txt"])
        self.assertIn(ios.runner_module_cache.STALE_MARKER, retried[0])
        self.assertIn("the derived-data folder was started over", retried[0])

    def fake_xcode27_build(self, first):
        """A stand-in for Xcode 27.2's build of explicit modules: its first run prints `first` and exits 65; a later run
        fails as train 1130-1802's retry did (SCAN_ERROR, 65) while the build database (XCBuildData) is there but the
        dependency scan it counts is not, and otherwise succeeds, as a build from an empty folder does."""
        marker = self.folder / "tried"
        intermediates = self.derived / "Build" / "Intermediates.noindex"
        program = (
            "import os, sys\n"
            f"marker = {str(marker)!r}\n"
            f"database = {str(intermediates / 'XCBuildData')!r}\n"
            f"scan = {str(intermediates / 'ExplicitPrecompiledModules' / 'cmark_gfm-BATG8UYE1L470IDULDJU8OYC7.scan')!r}\n"
            "again = os.path.exists(marker)\n"
            "open(marker, 'w').write('x')\n"
            f"text = {first!r}\n"
            "if again:\n"
            f"    text = {SCAN_ERROR!r} if os.path.exists(database) and not os.path.exists(scan) "
            "else '** TEST BUILD SUCCEEDED **'\n"
            "print(text)\n"
            "sys.exit(0 if 'SUCCEEDED' in text else 65)\n")
        return [sys.executable, "-c", program]

    def give_the_folder_xcode27s_scans(self):
        """Puts into the derived-data folder what Xcode 27.2 keeps there: its build database and a dependency scan in
        ExplicitPrecompiledModules (one of the module caches the retry may empty)."""
        intermediates = self.derived / "Build" / "Intermediates.noindex"
        (intermediates / "XCBuildData").mkdir(parents=True)
        (intermediates / "XCBuildData" / "build.db").write_text("x")
        (intermediates / "ExplicitPrecompiledModules").mkdir(parents=True)
        (intermediates / "ExplicitPrecompiledModules" / "cmark_gfm-BATG8UYE1L470IDULDJU8OYC7.scan").write_text("x")

    def test_train_1130_1802s_stale_explicit_module_passes_on_a_runner_once_the_retry_starts_over(self):
        # The first try fails on the stale module; emptying the caches alone would leave the database claiming the
        # removed scan, and the retry would fail as train 1130-1802's did. Starting over passes.
        self.give_the_folder_xcode27s_scans()
        with mock.patch.dict(ios.os.environ, {"GITHUB_ACTIONS": "true"}), \
                mock.patch.object(ios.runner_module_cache, "prepare", lambda derived, root: None):
            _, files, _ = self.run_main(self.fake_xcode27_build(STALE_EXPLICIT_ERROR))
        self.assertTrue(files["ios-summary.txt"].startswith("iOS build: PASSED"), files["ios-summary.txt"])
        self.assertEqual(files["ios-errors.txt"], "")
        self.assertEqual(len(self.limits), 2, "one retry")

    def test_off_a_runner_the_same_retry_fails_on_the_missing_scan_and_blames_the_cache(self):
        # Off a runner the folder is never removed, so the retry meets Xcode 27's missing scan; the summary names the
        # cache and no file of the branch, and there is no third try.
        self.give_the_folder_xcode27s_scans()
        with mock.patch.dict(ios.os.environ, {"GITHUB_ACTIONS": "false"}):
            _, files, _ = self.run_main(self.fake_xcode27_build(STALE_EXPLICIT_ERROR))
        self.assertTrue(files["ios-summary.txt"].startswith("iOS build: FAILED"), files["ios-summary.txt"])
        self.assertIn("Errors in the app: 1 in 0 files", files["ios-summary.txt"])
        self.assertIn("Reason: the module cache failed the build", files["ios-summary.txt"])
        self.assertIn(ios.runner_module_cache.MISSING_SCAN_MARKER, files["ios-summary.txt"])
        self.assertEqual(len(self.limits), 2, "one retry, never more")

    def test_a_first_try_that_fails_on_a_missing_scan_is_retried_from_an_empty_folder_on_a_runner(self):
        # A restored folder saved after such a retry fails its first try the same way; it is a cache failure, not the
        # branch's, and starting over cures it.
        self.give_the_folder_xcode27s_scans()
        (self.derived / "Build" / "Intermediates.noindex" / "ExplicitPrecompiledModules"
         / "cmark_gfm-BATG8UYE1L470IDULDJU8OYC7.scan").unlink()
        with mock.patch.dict(ios.os.environ, {"GITHUB_ACTIONS": "true"}), \
                mock.patch.object(ios.runner_module_cache, "prepare", lambda derived, root: None):
            _, files, printed = self.run_main(self.fake_xcode27_build(SCAN_ERROR))
        self.assertTrue(files["ios-summary.txt"].startswith("iOS build: PASSED"), files["ios-summary.txt"])
        self.assertIn(f"{ios.runner_module_cache.MISSING_SCAN_MARKER}; starting from an empty derived-data folder", printed)

    def test_a_module_file_not_found_that_fails_again_is_named_not_reported_as_no_error_line(self):
        _, files, _ = self.run_main(self.fake_build(MISSING_ERROR, MISSING_ERROR))
        self.assertEqual(len(self.limits), 2, "one retry, never more")
        self.assertNotIn("no error line", files["ios-summary.txt"])
        self.assertIn("Reason: the module cache failed the build", files["ios-summary.txt"])

    def test_a_real_error_beside_a_cache_error_is_not_blamed_on_the_cache(self):
        # The retry hit the cache error again and the log also holds an error of the branch's code.
        real = "/x/Foo.swift:3:4: error: cannot find 'x' in scope"
        _, files, _ = self.run_main(self.fake_build(MISSING_ERROR + "\n" + real, MISSING_ERROR + "\n" + real))
        self.assertIn("Errors in the app: 1 in 1 files", files["ios-summary.txt"])
        self.assertNotIn("not this branch's code", files["ios-summary.txt"])
        self.assertNotIn("Reason:", files["ios-summary.txt"])

    def test_a_real_compile_error_is_neither_retried_nor_blamed_on_the_cache(self):
        _, files, _ = self.run_main(self.fake_build("/x/Foo.swift:3:4: error: cannot find 'x' in scope", ""))
        self.assertEqual(len(self.limits), 1)
        self.assertNotIn("module cache failed", files["ios-summary.txt"])

    def test_the_summary_says_the_retry_happened_and_why(self):
        # Off a runner, where the caches alone are emptied (on a runner the note says the folder was started over).
        with mock.patch.dict(ios.os.environ, {"GITHUB_ACTIONS": "false"}):
            _, files, printed = self.run_main(self.fake_build(STALE_ERROR, "** TEST BUILD SUCCEEDED **"))
        retried = [line for line in files["ios-summary.txt"].splitlines() if line.startswith("Retried: ")]
        self.assertEqual(len(retried), 1, files["ios-summary.txt"])
        self.assertIn("has been modified since the module file", retried[0])
        self.assertIn("module caches were emptied", retried[0])
        self.assertIn("building once more", printed)

    def test_the_retry_note_counts_the_first_tries_minutes_not_its_seconds(self):
        # A pretend clock that moves 87 seconds at every reading: the first try lasted 87 seconds, 1.4 minutes.
        readings = iter(range(0, 10000, 87))
        with mock.patch.object(ios.time, "monotonic", lambda: next(readings)):
            _, files, _ = self.run_main(self.fake_build(STALE_ERROR, "** TEST BUILD SUCCEEDED **"))
        retried = [line for line in files["ios-summary.txt"].splitlines() if line.startswith("Retried: ")]
        self.assertIn("(1.4 minutes)", retried[0])
        self.assertEqual(ios.retry_note(2.9).count("2.9 minutes"), 1)
        # The next 87 seconds went into resetting the build folder. Those minutes have gone too.
        self.assertAlmostEqual(self.limits[-1], 20 - 2 * 87 / 60)

    def test_both_tries_are_in_the_log_and_the_retry_has_what_is_left_of_the_limit(self):
        _, files, _ = self.run_main(self.fake_build(STALE_ERROR, "** TEST BUILD SUCCEEDED **"), limit="20")
        self.assertIn("1TV4X376J16CB", files["ios.log"])
        self.assertIn("TEST BUILD SUCCEEDED", files["ios.log"])
        self.assertEqual(len(self.limits), 2)
        self.assertEqual(self.limits[0], 20.0)
        self.assertTrue(19.0 < self.limits[1] <= 20.0, self.limits)

    def test_a_retry_that_fails_again_is_the_end_and_its_errors_are_the_results(self):
        again = "/x/Foo.swift:3:4: error: no such thing"
        status, files, _ = self.run_main(self.fake_build(STALE_ERROR, again))
        self.assertEqual(status, 0)
        self.assertEqual(len(self.limits), 2, "one retry, never more")
        self.assertTrue(files["ios-summary.txt"].startswith("iOS build: FAILED"))
        self.assertEqual(files["ios-errors.txt"], "/x/Foo.swift:3:4: error: no such thing\n",
                         "the first try's stale error is not among the retry's results")

    def test_a_retry_that_fails_with_the_stale_error_again_is_not_retried_a_third_time(self):
        _, files, _ = self.run_main(self.fake_build(STALE_ERROR, STALE_ERROR))
        self.assertEqual(len(self.limits), 2)
        self.assertEqual(files["ios-errors.txt"].count("has been modified since the module file"), 1)

    def test_any_other_error_is_not_retried(self):
        _, files, _ = self.run_main(self.fake_build("/x/Foo.swift:3:4: error: no such thing", "** TEST BUILD SUCCEEDED **"))
        self.assertEqual(len(self.limits), 1)
        self.assertNotIn("Retried:", files["ios-summary.txt"])
        self.assertTrue((self.derived / "ModuleCache.noindex" / "old.pcm").exists(), "an ordinary failure leaves the caches")

    def test_a_build_that_passed_the_first_time_is_not_retried(self):
        _, files, _ = self.run_main(self.fake_build("** TEST BUILD SUCCEEDED **", ""))
        self.assertEqual(len(self.limits), 1)
        self.assertNotIn("Retried:", files["ios-summary.txt"])

    def test_with_less_than_a_minute_of_the_limit_left_there_is_no_retry(self):
        _, files, _ = self.run_main(self.fake_build(STALE_ERROR, "** TEST BUILD SUCCEEDED **"), limit="0.5")
        self.assertEqual(len(self.limits), 1)
        self.assertNotIn("Retried:", files["ios-summary.txt"])
        self.assertTrue(files["ios-summary.txt"].startswith("iOS build: FAILED"))

    def test_the_stamp_is_checked_before_the_build_in_the_runs_own_derived_data_folder(self):
        seen = []
        with mock.patch.object(ios.runner_module_cache, "prepare", lambda derived, root: seen.append(Path(derived))):
            self.run_main(self.fake_build("** TEST BUILD SUCCEEDED **", ""))
        self.assertEqual(seen, [self.derived.resolve()])
# A stand-in for the device build: it makes a small app in the products folder the real build writes, named by its
# first argument (the derived-data folder), the way Xcode lays it out.
FAKE_DEVICE_BUILD = """
import os, sys
app = os.path.join(sys.argv[1], 'Build', 'Products', 'Release-iphoneos', 'TextMouth.app')
os.makedirs(app)
open(os.path.join(app, 'TextMouth'), 'wb').write(b'\\xcf\\xfa\\xed\\xfe' + b'x' * 5000)
open(os.path.join(app, 'Info.plist'), 'wb').write(b'plist' * 100)
print('** BUILD SUCCEEDED **')
"""
# A small link map of the device app's shape, which app-size.py reads like a real one.
DEVICE_LINK_MAP = """\
# Path: /runner/device/Build/Products/Release-iphoneos/TextMouth.app/TextMouth
# Arch: arm64
# Object files:
[  0] linker synthesized
[  1] /runner/device/Build/Intermediates.noindex/TextMouth.build/Release-iphoneos/TextMouthiOS.build/App.o
# Sections:
# Address\tSize    \tSegment\tSection
0x100000000\t0x00001000\t__TEXT\t__text
# Symbols:
# Address\tSize    \tFile  Name
0x100000000\t0x00000300\t[  1] _main
"""


class KeepFilesTests(unittest.TestCase):
    """keep_files: the size builds' own files, copied for the size job to upload as the artifact "size-files"."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)

    def test_each_file_is_copied_under_its_own_name_and_one_missing_or_none_is_left_out(self):
        first, second = self.root / "app" / "TextMouth", self.root / "maps" / "map.txt"
        first.parent.mkdir()
        second.parent.mkdir()
        first.write_bytes(b"\xcf\xfa\xed\xfe" + b"x" * 100)
        second.write_text("map")
        kept = ios.keep_files(self.root / "out" / "files", [first, None, self.root / "missing", second])
        self.assertEqual(kept, ["TextMouth", "map.txt"])
        self.assertEqual((self.root / "out" / "files" / "TextMouth").read_bytes(), first.read_bytes())
        self.assertEqual((self.root / "out" / "files" / "map.txt").read_text(), "map")

    def test_nothing_to_keep_makes_no_folder(self):
        self.assertEqual(ios.keep_files(self.root / "files", [None, self.root / "missing"]), [])
        self.assertFalse((self.root / "files").exists())

    def test_a_folder_given_as_a_file_is_left_out(self):
        (self.root / "derived").mkdir()
        self.assertEqual(ios.keep_files(self.root / "files", [self.root / "derived"]), [])

    def test_a_file_that_cannot_be_copied_is_named_on_stderr_and_the_others_are_still_kept(self):
        (self.root / "one").write_text("1")
        (self.root / "two").write_text("2")
        copy = shutil.copyfile

        def fails_for_one(source, destination):
            """shutil.copyfile, except that copying the file named "one" fails as a full disk would."""
            if Path(source).name == "one":
                raise OSError("No space left on device")
            return copy(source, destination)

        errors = io.StringIO()
        with mock.patch.object(ios.shutil, "copyfile", fails_for_one), contextlib.redirect_stderr(errors):
            self.assertEqual(ios.keep_files(self.root / "files", [self.root / "one", self.root / "two"]), ["two"])
        self.assertIn(f"keep_files: {self.root / 'one'} not kept: No space left on device", errors.getvalue())
        self.assertEqual((self.root / "files" / "two").read_text(), "2")


class SizeTests(unittest.TestCase):
    """main() when the request asks for the app's size: the Simulator build, then a device build that is measured."""

    def test_the_build_cannot_discard_its_output_with_derived_data(self):
        """Check the combined and split builds before any command can empty the folder."""
        with tempfile.TemporaryDirectory() as temporary, mock.patch.object(ios, "ROOT", Path(temporary)), \
                mock.patch.object(ios, "build_command", return_value=[sys.executable, "-c", "pass"]), \
                mock.patch.object(ios.runner_module_cache, "prepare") as prepare, contextlib.redirect_stdout(io.StringIO()):
            for mode in ([], ["--size-only", "--out", "build/device/reports"], ["--no-size"]):
                with self.subTest(mode=mode), contextlib.redirect_stderr(io.StringIO()) as errors:
                    status = ios.main(["--derived-data", "build", *mode])
                    self.assertEqual(status, 2)
                    self.assertIn("--out", errors.getvalue())
            # The size job alone clears only build/device, so its sibling is safe.
            self.assertEqual(ios.main(["--derived-data", "build", "--size-only"]), 0)
            prepare.assert_not_called()

    def run_main(self, request, device_script=FAKE_DEVICE_BUILD, *arguments):
        """Runs main in a temporary repository whose request file holds `request` (None: no file), with both builds
        replaced by stand-ins; returns (the summary text, the folder of output files, the device build's folder)."""
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        (root / ".github").mkdir()
        if request is not None:
            (root / ".github" / "test-request.json").write_text(request)
        simulator = [sys.executable, "-c", "print('** TEST BUILD SUCCEEDED **')"]

        def device(derived):
            """The fake device build's argv, handed the derived-data folder it is asked to build into."""
            return [sys.executable, "-c", device_script, str(derived)]

        with mock.patch.object(ios, "build_command", return_value=simulator), mock.patch.object(ios, "ROOT", root), \
                mock.patch.object(ios, "device_build_command", device), contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(ios.main(["--out", "out", *arguments]), 0)
        out = root / "out"
        return (out / "ios-summary.txt").read_text(), out, root / "build" / "remote-DerivedData-ios" / "device"

    def test_a_request_for_the_size_adds_the_measurement_after_the_simulator_builds_lines(self):
        for on_runner, profile in (("true", "full"), ("false", "light")):
            with self.subTest(GITHUB_ACTIONS=on_runner), mock.patch.dict(ios.os.environ, {"GITHUB_ACTIONS": on_runner}):
                summary, out, _ = self.run_main('{"ios_size": true}')
            lines = summary.splitlines()
            self.assertEqual(lines[0], "iOS build: PASSED")
            sizes = [line for line in lines if line.startswith(("Size: ", "Size detail: "))]
            self.assertTrue(sizes[0].startswith(f"Size: iPhone app ({profile} build): 0.0 MB (5,504 bytes) in 2 files, within the 30 MB limit."), sizes)
            self.assertTrue(sizes[1].startswith(f"Size: iPhone app ({profile} build) IPA: "), sizes)
            self.assertTrue(sizes[2].startswith(f"Size: iPhone app ({profile} build) App Store download, estimated"), sizes)
            self.assertIn("device build for the app's size", (out / "ios.log").read_text())

    def test_the_join_reads_the_size_lines_back(self):
        summary, _, _ = self.run_main('{"ios_size": true}')
        sys.path.insert(0, str(AGENTS))
        import merge_ios_shards
        # Three headlines, the two files, and the minutes the build took.
        self.assertEqual(len(merge_ios_shards.size_lines(summary.splitlines())), 3 + 2 + 1)

    def test_a_request_that_does_not_ask_builds_no_device_app(self):
        for request in (None, "{}", '{"ios_size": false}', '{"ios_size": "yes"}', "not json", "[1]"):
            summary, _, device = self.run_main(request)
            self.assertNotIn("Size", summary, request)
            self.assertFalse(device.exists(), f"a device build ran for {request!r}")

    def test_a_device_build_that_fails_says_so_in_one_line_and_leaves_the_simulator_verdict_alone(self):
        script = "import sys; print('/x/Foo.swift:3:4: error: no slice for arm64'); sys.exit(65)"
        summary, out, _ = self.run_main('{"ios_size": true}', script)
        self.assertTrue(summary.startswith("iOS build: PASSED"))
        self.assertIn("Size: not measured: the device build failed (xcodebuild status 65, 1 errors: /x/Foo.swift:3:4: "
                      "error: no slice for arm64).", summary)
        self.assertIn("no slice for arm64", (out / "ios.log").read_text())

    def test_a_device_build_that_fails_adds_the_failing_targets_tasks_from_before_its_tail(self):
        # The compiler's own words come far ahead of the error that ends the log, beyond the tail, as in train 1130-0109.
        log = FailureDigestTests.LOG.replace("FILLER", "\n".join(f"Ld other{n}.o (in target 'LAME_iOS' from project 'TextMouth')"
                                                                for n in range(ios.SIZE_LOG_LINES_KEPT + 50)))
        script = f"import sys; print({log!r}); sys.exit(65)"
        _, out, _ = self.run_main('{"ios_size": true}', script)
        joined = (out / "ios.log").read_text()
        tail, digest = joined.split("===== the failed device build:", 1)
        self.assertNotIn("Stack dump:", tail.split("device build for the app's size")[1], "the test's premise: the tail misses it")
        self.assertIn("Stack dump:", digest)
        self.assertIn("error: unable to open dependencies file", digest)
        self.assertNotIn("other10.o", digest, "a task of a target no error names")


    def limits_passed(self, *arguments):
        """Runs main for a size request with the device build replaced by a spy, and returns the limits it was given."""
        limits = []

        def spy(derived_data, out, limit_minutes):
            limits.append(limit_minutes)
            return ["Size: not measured: a stand-in."]

        with mock.patch.object(ios, "device_size_lines", spy):
            self.run_main('{"ios_size": true}', FAKE_DEVICE_BUILD, *arguments)
        return limits

    def test_the_device_build_takes_what_the_simulator_build_left_of_its_limit(self):
        # Without --size-limit-minutes, the device build has its own share and what the Simulator build, a moment here,
        # left of its limit: nearly both (trains 1125-0350 and 1125-0501 were stopped at 15 with about 12 left unused).
        limits = self.limits_passed()
        self.assertEqual(len(limits), 1)
        both = ios.DEFAULT_SIZE_LIMIT_MINUTES + ios.DEFAULT_LIMIT_MINUTES
        self.assertGreater(limits[0], both - 1)
        self.assertLessEqual(limits[0], both)

    def test_a_size_limit_given_is_the_limit_whatever_the_simulator_build_left(self):
        self.assertEqual(self.limits_passed("--size-limit-minutes", "7"), [7.0])

    def test_the_size_limit_adds_only_what_the_simulator_build_left_rounded_down(self):
        self.assertEqual(ios.size_limit(20, 8), 27.0)
        self.assertEqual(ios.size_limit(20, 8.04), 26.9, "rounded down to a tenth of a minute")
        self.assertEqual(ios.size_limit(20, 0), 35.0)
        self.assertEqual(ios.size_limit(20, 20), ios.DEFAULT_SIZE_LIMIT_MINUTES)
        self.assertEqual(ios.size_limit(20, 26), ios.DEFAULT_SIZE_LIMIT_MINUTES, "a Simulator build past its limit leaves nothing")

    def test_a_device_build_that_outlives_its_limit_is_stopped_and_says_so(self):
        summary, _, _ = self.run_main('{"ios_size": true}', "import time; time.sleep(60)", "--size-limit-minutes", "0.01")
        self.assertIn("Size: not measured: the device build was stopped after 0.01 minutes.", summary)
        self.assertTrue(summary.startswith("iOS build: PASSED"))

    def test_a_device_build_that_fails_with_the_stale_module_error_runs_once_more_and_is_measured(self):
        # The first try prints the runner's stale-module error and stops; the second finds the flag file and builds.
        script = ("import os, sys\n"
                  "flag = sys.argv[1] + '-tried'\n"
                  "if not os.path.exists(flag):\n"
                  "    os.makedirs(os.path.dirname(flag), exist_ok=True)\n"
                  "    open(flag, 'w').close()\n"
                  f"    print({ios.runner_module_cache.STALE_MARKER!r})\n"
                  "    sys.exit(65)\n") + FAKE_DEVICE_BUILD
        seen = []
        with mock.patch.object(ios.runner_module_cache, "prepare", lambda derived, root: seen.append(Path(derived).name)):
            summary, _, _ = self.run_main('{"ios_size": true}', script)
        self.assertEqual(seen[-1], "device", "the stamp is checked in the device build's own folder, before it")
        expected = f"Size: iPhone app ({ios.load_app_size().size_settings.resolved()} build): 0.0 MB (5,504 bytes)"
        self.assertIn(expected, summary)
        self.assertNotIn("not measured", summary)

    def test_a_device_build_that_fails_for_any_other_reason_also_runs_once_more(self):
        # A restored cache that lacks a precompiled module fails "module file ... not found", not the stale-module error.
        script = ("import os, sys\n"
                  "flag = sys.argv[1] + '-tried'\n"
                  "if not os.path.exists(flag):\n"
                  "    os.makedirs(os.path.dirname(flag), exist_ok=True)\n"
                  "    open(flag, 'w').close()\n"
                  "    print('fatal error: module file x.pcm not found: module file not found')\n"
                  "    sys.exit(65)\n") + FAKE_DEVICE_BUILD
        summary, _, _ = self.run_main('{"ios_size": true}', script)
        expected = f"Size: iPhone app ({ios.load_app_size().size_settings.resolved()} build): 0.0 MB (5,504 bytes)"
        self.assertIn(expected, summary)
        self.assertIn("the first try failed, so the module caches were emptied and it ran once more", summary)

    def test_the_second_try_of_a_device_build_starts_from_an_empty_folder_on_a_runner_only(self):
        # The first try leaves a file in the device folder and fails; the second finds it gone only on a runner.
        script = ("import os, sys\n"
                  "marker = os.path.join(sys.argv[1], 'left-by-the-first-try')\n"
                  "if not os.path.exists(sys.argv[1] + '-tried'):\n"
                  "    os.makedirs(sys.argv[1], exist_ok=True)\n"
                  "    open(marker, 'w').close()\n"
                  "    open(sys.argv[1] + '-tried', 'w').close()\n"
                  "    sys.exit(65)\n"
                  "print('second try saw the leftover:', os.path.exists(marker))\n") + FAKE_DEVICE_BUILD
        for on_runner, expected in (("true", "saw the leftover: False"), ("false", "saw the leftover: True")):
            # The stamp check is stood in for: it would ask this machine's toolchain, which the test does not need.
            with mock.patch.dict(ios.os.environ, {"GITHUB_ACTIONS": on_runner}), \
                    mock.patch.object(ios.runner_module_cache, "prepare", lambda derived, root: "kept"):
                _, out, _ = self.run_main('{"ios_size": true}', script)
            self.assertIn(expected, (out / "ios-size.log").read_text(), f"GITHUB_ACTIONS={on_runner}")

    def test_a_size_request_never_follows_the_simulator_folders_link_to_remove_a_build(self):
        """The combined build must keep the same unresolved path as --size-only."""
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            other = root / "other"
            (other / "device").mkdir(parents=True)
            kept = other / "device" / "keep.txt"
            kept.write_text("keep")
            (root / "linked").symlink_to(other)
            with mock.patch.object(ios, "ROOT", root), mock.patch.dict(os.environ, {"GITHUB_ACTIONS": "true"}), \
                    mock.patch.object(ios, "size_requested", return_value=True), \
                    mock.patch.object(ios.runner_module_cache, "current_stamp", return_value={"modulemap_mtime": 1}), \
                    mock.patch.object(ios, "build_command", return_value=[sys.executable, "-c", "pass"]), \
                    mock.patch.object(ios, "device_build_command", return_value=[sys.executable, "-c", "pass"]), \
                    contextlib.redirect_stdout(io.StringIO()):
                ios.main(["--out", "out", "--derived-data", "linked"])
            self.assertTrue(kept.exists())
            self.assertFalse((other / "device" / ios.runner_module_cache.STAMP_NAME).exists())

    def test_only_a_folder_named_device_is_ever_removed(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name).resolve()
        other = root / "remote-DerivedData-ios"
        device = other / "device"
        device.mkdir(parents=True)
        with mock.patch.dict(ios.os.environ, {"GITHUB_ACTIONS": "true"}), mock.patch.object(ios, "ROOT", root):
            self.assertFalse(ios.start_device_folder_over(other), "the Simulator build's folder is never removed")
            self.assertTrue(other.is_dir() and device.is_dir())
            self.assertTrue(ios.start_device_folder_over(device))
            self.assertFalse(device.exists() and any(device.iterdir()))
            self.assertTrue(other.is_dir(), "its parent stays")
            self.assertFalse(ios.start_device_folder_over(device), "a folder that is already gone is not removed again")

    def test_a_device_build_that_fails_twice_is_not_measured_and_says_how_it_failed(self):
        script = "import sys; print('/x/Foo.swift:3:4: error: second try'); sys.exit(65)"
        summary, out, _ = self.run_main('{"ios_size": true}', script)
        self.assertIn("Size: not measured: the device build failed (xcodebuild status 65, 1 errors: /x/Foo.swift:3:4: "
                      "error: second try).", summary)

    def test_a_device_build_that_made_no_app_is_not_measured(self):
        summary, _, _ = self.run_main('{"ios_size": true}', "print('** BUILD SUCCEEDED **')")
        self.assertIn("Size: not measured: the device build failed (xcodebuild status 0, 0 errors)", summary)

    def test_the_device_builds_executable_link_map_and_whole_log_are_kept_for_the_size_jobs_upload(self):
        # A link map where app-size.py's find_link_map looks for the device build's, written after the fake app.
        script = FAKE_DEVICE_BUILD + (
            "maps = os.path.join(sys.argv[1], 'Build', 'Intermediates.noindex', 'TextMouth.build', 'Release-iphoneos',"
            " 'TextMouthiOS.build')\n"
            "os.makedirs(maps)\n"
            f"open(os.path.join(maps, 'TextMouth-LinkMap-normal-arm64.txt'), 'w').write({DEVICE_LINK_MAP!r})\n")
        summary, out, device = self.run_main('{"ios_size": true}', script)
        expected = f"Size: iPhone app ({ios.load_app_size().size_settings.resolved()} build): "
        self.assertIn(expected, summary, "measured as before")
        kept = out / ios.FILES_FOLDER
        self.assertEqual(sorted(path.name for path in kept.iterdir()),
                         ["TextMouth", "TextMouth-LinkMap-normal-arm64.txt", "ios-size.log"])
        app = device / "Build" / "Products" / "Release-iphoneos" / "TextMouth.app"
        self.assertEqual((kept / "TextMouth").read_bytes(), (app / "TextMouth").read_bytes(), "the executable itself")
        self.assertEqual((kept / "TextMouth-LinkMap-normal-arm64.txt").read_text(), DEVICE_LINK_MAP)
        self.assertEqual((kept / "ios-size.log").read_text(), (out / "ios-size.log").read_text(), "the whole log")

    def test_a_device_build_that_fails_keeps_its_whole_log_alone(self):
        script = "import sys; print('/x/Foo.swift:3:4: error: no slice for arm64'); sys.exit(65)"
        _, out, _ = self.run_main('{"ios_size": true}', script)
        kept = out / ios.FILES_FOLDER
        self.assertEqual([path.name for path in kept.iterdir()], ["ios-size.log"])
        self.assertIn("no slice for arm64", (kept / "ios-size.log").read_text())


    def test_on_a_runner_the_failing_swift_compilation_runs_again_by_itself_and_nowhere_else(self):
        script = f"import sys; print({FailureDigestTests.COMPILATION_LOG!r}); sys.exit(65)"
        with mock.patch.dict(os.environ, {"GITHUB_ACTIONS": "true"}), \
                mock.patch.object(ios.runner_module_cache, "prepare", return_value="skipped"), \
                mock.patch.object(ios, "compiler_crash_reports", return_value=[]):
            _, out, _ = self.run_main('{"ios_size": true}', script)
        rerun = (out / "ios.log").read_text().split("run again by itself =====", 1)[1]
        self.assertIn("ended with exit status 1", rerun)
        self.assertIn("Stack dump:", rerun)
        with mock.patch.dict(os.environ, {"GITHUB_ACTIONS": ""}):
            _, quiet, _ = self.run_main('{"ios_size": true}', script)
        self.assertNotIn("run again by itself", (quiet / "ios.log").read_text(), "a compilation was run again off a runner")


class FailureDigestTests(unittest.TestCase):
    """What a failed device build adds to ios.log besides its tail: every task of each target its errors name, and the
    Swift compiler's crash reports."""

    # A device build of train 1130-0109's shape: the compiler's output in a task of SwiftSoup_iOS, other targets' tasks
    # after it (FILLER, which the tests replace), and the error that names the target last.
    LOG = "\n".join([
        "SwiftDriver SwiftSoup_iOS normal arm64 com.apple.xcode.tools.swift.compiler (in target 'SwiftSoup_iOS' from project 'TextMouth')",
        "    builtin-SwiftDriver -- swiftc -module-name SwiftSoup -Osize " + "-Xfrontend -flag " * 200,
        "SwiftCompile normal arm64 Compiling ArticleGrabber.swift, Attribute.swift (in target 'SwiftSoup_iOS' from project 'TextMouth')",
        "Stack dump:",
        "0.\tProgram arguments: swift-frontend -frontend -c",
        "FILLER",
        "SwiftDriver\\ Compilation\\ Requirements SwiftSoup_iOS normal arm64 com.apple.xcode.tools.swift.compiler (in target "
        "'SwiftSoup_iOS' from project 'TextMouth')",
        "error: unable to open dependencies file (/x/SwiftSoup_iOS-primary.d) (in target 'SwiftSoup_iOS' from project 'TextMouth')",
        "** BUILD FAILED **",
    ])

    def test_every_task_of_a_target_an_error_names_is_kept_and_no_other(self):
        digest = ios.failure_digest(self.LOG.replace("FILLER", "CompileC encoder.o encoder.c (in target 'LAME_iOS' from project 'TextMouth')\n"
                                                                  "    clang -x c encoder.c"))
        for expected in ("Stack dump:", "0.\tProgram arguments: swift-frontend -frontend -c", "** BUILD FAILED **"):
            self.assertIn(expected, digest)
        self.assertFalse([line for line in digest if "encoder" in line], digest)
        self.assertTrue(all(len(line) <= ios.FAILURE_DIGEST_LINE_LENGTH for line in digest), "a command line was kept whole")

    def test_the_digest_stops_at_its_limit_and_is_empty_when_no_error_names_a_target(self):
        self.assertEqual(len(ios.failure_digest(self.LOG, limit=3)), 3)
        self.assertEqual(ios.failure_digest("Ld x.o (in target 'App' from project 'TextMouth')\nerror: no target named\n"), [])

    # A failing target's Swift compilation, as xcodebuild prints its task: the command is a stand-in that prints what a
    # crashing compiler prints, and the flag only Xcode reads, which the rerun leaves out.
    RERUN = shlex.join([sys.executable, "-c", "print('Stack dump:'); print('0.  Program arguments: swift-frontend'); "
                        "raise SystemExit(1)", "-use-frontend-parseable-output"])
    COMPILATION_LOG = "\n".join([
        "SwiftDriver\\ Compilation SwiftSoup_iOS normal arm64 com.apple.xcode.tools.swift.compiler (in target 'SwiftSoup_iOS' "
        "from project 'TextMouth')",
        "    builtin-Swift-Compilation -- " + RERUN,
        "SwiftDriver\\ Compilation Other normal arm64 com.apple.xcode.tools.swift.compiler (in target 'Other' from project 'TextMouth')",
        "    builtin-Swift-Compilation -- swiftc -module-name Other",
        "SwiftDriver\\ Compilation\\ Requirements SwiftSoup_iOS normal arm64 com.apple.xcode.tools.swift.compiler (in target "
        "'SwiftSoup_iOS' from project 'TextMouth')",
        "    builtin-Swift-Compilation-Requirements -- swiftc -module-name SwiftSoup",
        "error: unable to open dependencies file (/x/SwiftSoup_iOS-primary.d) (in target 'SwiftSoup_iOS' from project 'TextMouth')",
    ])

    def test_the_failing_targets_swift_compilations_are_found_and_no_other(self):
        self.assertEqual(ios.failing_swift_compilations(self.COMPILATION_LOG), [self.RERUN])
        self.assertEqual(ios.failing_swift_compilations(self.LOG), [], "a Requirements task is no compilation")

    def test_a_compilation_run_again_says_how_it_ended_and_what_it_printed(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        log = Path(folder.name) / "rerun.log"
        lines = ios.rerun_swift_compilation(self.RERUN, log, 1)
        self.assertEqual(lines[0], "The compilation run again by itself ended with exit status 1; the last lines it printed:")
        self.assertEqual(lines[1:], ["Stack dump:", "0.  Program arguments: swift-frontend"], "the parseable flag reached the run")
        self.assertIn("could not be read", ios.rerun_swift_compilation("swiftc 'unclosed", log, 1)[0])

    def test_crash_reports_are_the_compilers_since_the_build_began_newest_first(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        reports = Path(folder.name)
        for name, written, text in (("swift-frontend-1.ips", 100, "old"), ("swift-frontend-2.ips", 300, "newer\nline"),
                                    ("swift-frontend-3.ips", 200, "new"), ("TextMouth-4.ips", 400, "another program")):
            (reports / name).write_text(text)
            os.utime(reports / name, (written, written))
        self.assertEqual(ios.compiler_crash_reports(150, folder=reports, lines=1),
                         ["--- swift-frontend-2.ips ---", "newer", "--- swift-frontend-3.ips ---", "new"])
        self.assertEqual(ios.compiler_crash_reports(0, folder=reports / "missing"), [])


class SplitSizeTests(unittest.TestCase):
    """The two modes that split the device build off the iPhone jobs: --no-size (the Simulator build only) and --size-only
    (the device build only, written to ios-size-summary.txt). Uses SizeTests' device build stand-in."""

    def run_split(self, request, flag, device_script=FAKE_DEVICE_BUILD):
        """Runs main with `flag` for a request file holding `request`; returns (the output folder's files by name, the
        device build's folder, the number of times the Simulator build was started), and keeps the output folder in
        self.out."""
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        (root / ".github").mkdir()
        if request is not None:
            (root / ".github" / "test-request.json").write_text(request)
        simulator_runs = []

        def simulator(derived, architecture=None, *, release=False):
            """Check the profile requested of the build without invoking Xcode."""
            self.assertEqual(release, flag == "--release-units")
            simulator_runs.append(1)
            return [sys.executable, "-c", "print('** TEST BUILD SUCCEEDED **')"]

        with mock.patch.object(ios, "build_command", simulator), mock.patch.object(ios, "ROOT", root), \
                mock.patch.object(ios, "device_build_command", lambda derived: [sys.executable, "-c", device_script, str(derived)]), \
                contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(ios.main(["--out", "out", flag]), 0)
        self.out = root / "out"
        # Its files alone: the folder of the device build's own files (FILES_FOLDER) is read by the tests about it.
        files = {path.name: path.read_text() for path in self.out.iterdir() if path.is_file()}
        return files, root / "build" / "remote-DerivedData-ios" / "device", len(simulator_runs)

    def test_candidate_units_build_only_the_optimized_simulator_app(self):
        """Even a size request cannot turn a unit part into the separate device measurement."""
        with mock.patch.dict(os.environ, {"GITHUB_ACTIONS": "true"}), mock.patch.object(ios.runner_module_cache, "prepare"):
            files, device, builds = self.run_split('{"ios_size": true}', "--release-units")
        self.assertEqual(builds, 1)
        self.assertTrue(files["ios-summary.txt"].startswith("iOS build: PASSED"))
        self.assertFalse(device.exists())

    def test_no_size_builds_the_simulator_app_and_never_the_device_app_even_when_asked(self):
        files, device, simulator_runs = self.run_split('{"ios_size": true}', "--no-size")
        self.assertEqual(simulator_runs, 1)
        self.assertTrue(files["ios-summary.txt"].startswith("iOS build: PASSED"))
        self.assertNotIn("Size", files["ios-summary.txt"])
        self.assertFalse(device.exists())
        self.assertNotIn(ios.SIZE_SUMMARY_FILE, files)

    def test_size_only_builds_the_device_app_alone_and_writes_the_size_lines_to_their_own_file(self):
        files, device, simulator_runs = self.run_split('{"ios_size": true}', "--size-only")
        self.assertEqual(simulator_runs, 0, "no Simulator build in the size job")
        self.assertNotIn("ios-summary.txt", files, "the verdict of the iPhone build is the iPhone jobs' alone")
        lines = files[ios.SIZE_SUMMARY_FILE].splitlines()
        expected = f"Size: iPhone app ({ios.load_app_size().size_settings.resolved()} build): 0.0 MB (5,504 bytes) in 2 files, within the 30 MB limit."
        self.assertTrue(lines[0].startswith(expected), lines)
        self.assertTrue(all(line.startswith(("Size: ", "Size detail: ")) for line in lines), "nothing but size lines")
        self.assertIn("device build for the app's size", files["ios.log"])
        self.assertTrue(device.is_dir())

    def test_size_only_keeps_the_device_builds_own_files_in_the_output_folder_the_size_job_uploads(self):
        self.run_split('{"ios_size": true}', "--size-only")
        # The stand-in build writes no link map, so the executable and the whole log are kept.
        self.assertEqual(sorted(path.name for path in (self.out / ios.FILES_FOLDER).iterdir()), ["TextMouth", "ios-size.log"])

    def test_size_only_without_a_request_for_the_size_writes_an_empty_file_and_builds_nothing(self):
        for request in (None, "{}", '{"ios_size": false}'):
            files, device, simulator_runs = self.run_split(request, "--size-only")
            self.assertEqual((files, device.exists(), simulator_runs), ({ios.SIZE_SUMMARY_FILE: ""}, False, 0), request)

    def test_size_only_says_when_the_device_build_fails_and_still_writes_the_file(self):
        files, _, _ = self.run_split('{"ios_size": true}', "--size-only", "import sys; sys.exit(65)")
        self.assertIn("Size: not measured: the device build failed (xcodebuild status 65", files[ios.SIZE_SUMMARY_FILE])

    def test_size_only_has_the_limits_of_both_builds_unless_one_is_given(self):
        self.assertEqual(ios.SIZE_ONLY_LIMIT_MINUTES, ios.DEFAULT_LIMIT_MINUTES + ios.DEFAULT_SIZE_LIMIT_MINUTES)
        limits = []

        def spy(derived_data, out, limit_minutes):
            limits.append(limit_minutes)
            return []

        with mock.patch.object(ios, "device_size_lines", spy):
            self.run_split('{"ios_size": true}', "--size-only")
        self.assertEqual(limits, [ios.SIZE_ONLY_LIMIT_MINUTES])

    def test_the_two_modes_cannot_be_asked_together(self):
        with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit):
            ios.main(["--no-size", "--size-only"])


if __name__ == "__main__":
    unittest.main()
