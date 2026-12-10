"""Tests of swift_warnings.py: the one rule make check, the build train, and the GitHub runner read build logs by (TL56).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

The made-up lines below take the forms of make check's self-test fixtures (Scripts/check-selftest.sh), and the real
ones are excerpts of two trains' logs (warning_logs.py). Nothing here reads a real log or the checkout.
"""
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

AGENTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(AGENTS))
import swift_warnings  # noqa: E402  (imported by path, after sys.path is set)
from warning_logs import TRAIN_1209_1622, TRAIN_1210_0415  # noqa: E402

# The GitHub runner's checkout, where both real logs were made.
RUNNER = "/Users/runner/work/TextMouth/TextMouth"
# A made-up checkout for the made-up lines.
ROOT = "/Users/reader/TextMouth"

# Each kind of line the rule must tell apart, in a made-up log.
COMPILER_WARNING = (f"{ROOT}/TextMouth/Services/Ledger.swift:12:9: warning: capture of 'entry' with non-Sendable type "
                    "'Entry' in a '@Sendable' closure [#SendableClosureCaptures]")
SETTINGS_WARNING = "<unknown>:0: warning: the compiler ignored an option"
RUNTIME_UNKNOWN = ("<unknown>:0: warning: -[TextMouthModuleTests.DeckTests testReads] : Thread running at "
                   "User-interactive quality-of-service class waiting on a lower QoS thread")
RUNTIME_FILE_LINE = (f"{ROOT}/TextMouthProductionTests/SyncFixtures.swift:14: warning: "
                     "-[TextMouthProductionTests.SyncTests testUploads] : [Internal] Thread running")
RUNTIME_WITH_COLUMN = (f"{ROOT}/TextMouthProductionTests/SyncTests.swift:30:9: warning: "
                       "-[TextMouthProductionTests.SyncTests testWaits] : Thread running")
LINKER_WARNING = "ld: warning: ignoring duplicate libraries: '-lc++'"
TOOL_WARNING = ("2026-01-01 00:00:00.000 appintentsmetadataprocessor[100:200] warning: Metadata extraction skipped. "
                "No AppIntents.framework dependency found.")
PRINTED_NO_COLUMN = f"{ROOT}/TextMouthProductionTests/LedgerTests.swift:41: warning: printed by a test, with no column"
PRINTED_NO_FILE = "warning: printed by a test, with no file"
NOTE_LINE = "    |         `- warning: 'ended' mutated after capture by sendable closure"

# FR78's two warnings in train 1209-1622's log, as make check named them on December 10 (the checkout's root left off).
FR78_WARNINGS = [
    "TextMouthProductionTests/FormattedMarkdownWriterTests.swift:758:9: warning: 'ended' mutated after capture by "
    "sendable closure",
    "TextMouthProductionTests/FormattedMarkdownWriterTests.swift:795:9: warning: 'mayEnd' mutated after capture by "
    "sendable closure"]


def log(*lines):
    """A made-up log of `lines`, each ended by a newline, as xcodebuild writes one."""
    return "".join(line + "\n" for line in lines)


class TheRuleTests(unittest.TestCase):
    """Which lines are Swift warnings, each once, and how a path is shown."""

    def test_the_compilers_warnings_about_a_file_or_its_settings_are_swift_warnings(self):
        self.assertEqual(swift_warnings.in_log(log(COMPILER_WARNING, SETTINGS_WARNING)),
                         [COMPILER_WARNING, SETTINGS_WARNING])

    def test_xctests_runtime_warnings_are_not_swift_warnings_in_any_of_their_forms(self):
        # With no file, with a file and a line, and with a column as well, which a compiler warning has too.
        text = log(RUNTIME_UNKNOWN, RUNTIME_FILE_LINE, RUNTIME_WITH_COLUMN)
        self.assertEqual(swift_warnings.in_log(text), [])
        self.assertEqual(swift_warnings.runtime_in_log(text), [RUNTIME_UNKNOWN, RUNTIME_FILE_LINE, RUNTIME_WITH_COLUMN])

    def test_other_tools_warnings_and_what_a_test_prints_are_not_swift_warnings(self):
        text = log(LINKER_WARNING, TOOL_WARNING, PRINTED_NO_COLUMN, PRINTED_NO_FILE, NOTE_LINE)
        self.assertEqual(swift_warnings.in_log(text), [])
        self.assertEqual(swift_warnings.runtime_in_log(text), [])

    def test_each_warning_counts_once_in_the_order_the_build_first_reported_it(self):
        # A Release build compiles each file once for each architecture; a sharded run's log holds a build per shard.
        text = log(SETTINGS_WARNING, COMPILER_WARNING, LINKER_WARNING, COMPILER_WARNING, SETTINGS_WARNING)
        self.assertEqual(swift_warnings.in_log(text), [SETTINGS_WARNING, COMPILER_WARNING])
        self.assertEqual(swift_warnings.runtime_in_log(log(RUNTIME_UNKNOWN, RUNTIME_UNKNOWN)), [RUNTIME_UNKNOWN])

    def test_the_root_is_left_off_only_as_a_whole_folder_at_the_start_of_the_path(self):
        self.assertEqual(swift_warnings.in_log(log(COMPILER_WARNING), [ROOT]),
                         [COMPILER_WARNING[len(ROOT) + 1:]])
        self.assertEqual(swift_warnings.in_log(log(COMPILER_WARNING), [ROOT + "/"]), [COMPILER_WARNING[len(ROOT) + 1:]],
                         "a root given with its slash is the same folder")
        # A folder whose name the root's only begins, and a root that is not at the start, are left alone.
        self.assertEqual(swift_warnings.in_log(log(COMPILER_WARNING), ["/Users/reader/Text"]), [COMPILER_WARNING])
        self.assertEqual(swift_warnings.in_log(log(SETTINGS_WARNING), ["<unknown>"]), [SETTINGS_WARNING])

    def test_one_warning_under_two_spellings_of_the_checkout_counts_once(self):
        # A train's worktree may be named by its path and by its real path; the first root that fits is left off.
        other = COMPILER_WARNING.replace(ROOT, "/private/reader/TextMouth")
        self.assertEqual(swift_warnings.in_log(log(COMPILER_WARNING, other), [ROOT, "/private/reader/TextMouth"]),
                         [COMPILER_WARNING[len(ROOT) + 1:]])

    def test_a_log_is_split_at_its_newlines_only_as_grep_splits_it(self):
        # A test may print a Unicode line separator; what follows it in the line is no line of its own.
        self.assertEqual(swift_warnings.in_log(f"printed by a test {SETTINGS_WARNING}\n"), [])
        self.assertEqual(swift_warnings.in_log(f"printed by a test\n{SETTINGS_WARNING}\n"), [SETTINGS_WARNING])

    def test_a_log_with_no_warning_or_no_text_has_none(self):
        self.assertEqual(swift_warnings.in_log(""), [])
        self.assertEqual(swift_warnings.in_log(log("** TEST SUCCEEDED **")), [])


class RealTrainLogTests(unittest.TestCase):
    """The rule on excerpts of the two trains' logs that TL56 names (warning_logs.py)."""

    def test_train_1209_1622s_log_holds_exactly_fr78s_two_warnings(self):
        self.assertEqual(swift_warnings.in_log(TRAIN_1209_1622, [RUNNER]), FR78_WARNINGS)
        self.assertEqual(swift_warnings.in_log(TRAIN_1209_1622), [f"{RUNNER}/{line}" for line in FR78_WARNINGS],
                         "without a root, each warning is the log's own line")

    def test_train_1209_1622s_runtime_warnings_are_xctests_each_once(self):
        found = swift_warnings.runtime_in_log(TRAIN_1209_1622)
        self.assertEqual(len(found), 7, "eight lines in the excerpt, one of them twice")
        self.assertTrue(all(": warning: -[TextMouthProductionTests." in line for line in found), found)

    def test_train_1210_0415s_log_holds_no_swift_warning_and_its_three_runtime_warnings_are_xctests(self):
        self.assertEqual(swift_warnings.in_log(TRAIN_1210_0415, [RUNNER]), [])
        found = swift_warnings.runtime_in_log(TRAIN_1210_0415)
        self.assertEqual([line.split(" : ")[0].rsplit(" ", 1)[-1] for line in found],
                         ["testAPlayerThatRaisesOnPlayLeavesTheEngineStopped]",
                          "testAPlayerThatRaisesOnResetDoesNotEndTheApp]",
                          "testAPlayerThatRaisesOnResumeLeavesTheEnginePaused]"])


class CommandTests(unittest.TestCase):
    """The command make check's gate runs (Scripts/check.sh's swift_warnings and its runtime report)."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def run_tool(self, *arguments):
        """Runs swift_warnings.py as the gate does; returns the finished process."""
        return subprocess.run([sys.executable, "-I", "-B", str(AGENTS / "swift_warnings.py"), *arguments],
                              capture_output=True, text=True, timeout=60)

    def write_log(self, data):
        """Writes `data` (text or bytes) to a log file in the test's folder; returns its path as a string."""
        path = self.folder / "build.log"
        if isinstance(data, bytes):
            path.write_bytes(data)
        else:
            path.write_text(data, encoding="utf-8")
        return str(path)

    def test_it_prints_each_swift_warning_once_with_the_root_left_off(self):
        path = self.write_log(TRAIN_1209_1622 + TRAIN_1209_1622)
        result = self.run_tool("--root", RUNNER, path)
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, log(*FR78_WARNINGS), ""))

    def test_it_prints_nothing_for_a_log_with_no_swift_warning(self):
        result = self.run_tool("--root", RUNNER, self.write_log(TRAIN_1210_0415))
        self.assertEqual((result.returncode, result.stdout), (0, ""))

    def test_with_runtime_it_prints_xctests_runtime_warnings_instead(self):
        result = self.run_tool("--runtime", self.write_log(TRAIN_1210_0415))
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, log(*swift_warnings.runtime_in_log(TRAIN_1210_0415)))
        self.assertEqual(len(result.stdout.splitlines()), 3)

    def test_a_log_it_cannot_read_fails_with_status_2_and_prints_no_warning(self):
        result = self.run_tool(str(self.folder / "missing.log"))
        self.assertEqual((result.returncode, result.stdout), (2, ""))
        self.assertIn("cannot read", result.stderr)

    def test_a_byte_that_is_not_utf8_does_not_stop_the_reading(self):
        path = self.write_log(b"a test printed \xff\xfe here\n" + SETTINGS_WARNING.encode() + b"\n")
        result = self.run_tool(path)
        self.assertEqual((result.returncode, result.stdout), (0, SETTINGS_WARNING + "\n"))

    def test_a_carriage_return_ends_no_line_as_grep_reads_the_log(self):
        # make check read its logs with grep, which ends a line at a newline only. Python's default reading ends one at
        # a carriage return too, which made the first line here a warning, and drops the one before a newline.
        path = self.write_log(b"progress\r<unknown>:0: warning: printed after a carriage return\n"
                              + SETTINGS_WARNING.encode() + b"\r\n")
        self.assertEqual(swift_warnings.in_log(swift_warnings.read_log(path)), [SETTINGS_WARNING + "\r"])
        # The command's bytes, beside grep's own reading of the log by the same pattern.
        tool = subprocess.run([sys.executable, "-I", "-B", str(AGENTS / "swift_warnings.py"), path],
                              capture_output=True, timeout=60)
        grep = subprocess.run(["grep", "-E", swift_warnings.SWIFT_WARNING.pattern, path], capture_output=True, timeout=60)
        self.assertEqual((tool.returncode, tool.stdout), (0, SETTINGS_WARNING.encode() + b"\r\n"))
        self.assertEqual(tool.stdout, grep.stdout)

    def test_a_warning_that_quotes_any_character_is_printed(self):
        quoted = f"{ROOT}/TextMouth/Café.swift:3:1: warning: 'naïve' was never used ☃"
        result = self.run_tool("--root", ROOT, self.write_log(log(quoted)))
        self.assertEqual((result.returncode, result.stdout), (0, quoted[len(ROOT) + 1:] + "\n"))


if __name__ == "__main__":
    unittest.main()
