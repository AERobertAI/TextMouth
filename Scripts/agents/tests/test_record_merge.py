"""Tests of record-merge.py: the merge record it writes in the TODO, --tick, --close, and --reorder-notes.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Each test writes a small TODO (with the anchors the script looks for) and, for
--close, an issue file, in a temporary folder of its own, and runs the real script
on them as a process, with "today" fixed through ISSUELIB_TODAY. Reorder tests
initialize a small temporary git repository in that folder. No test reads or
writes the real TODO, the real Issues/ folder, or the real repository's history.
"""
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

# The script under test, beside this tests folder.
SCRIPT = Path(__file__).resolve().parent.parent / "record-merge.py"

# A TODO with the script's anchors, an open entry for --tick, and a pointer line for --close.
TODO = """\
# TODO

## Completed fixes

- [x] **An older merge.** Merged 1234567.

**Open follow-ups noted by the September 28 agents** were handled.

## Verification record

- Baseline. After the first merge: **10 tests, 0 skipped, 0 failures**.

**Open follow-ups noted on October 3 afternoon and evening**: none yet.

## Bugs

- [ ] **FR09 — A wish of the user's.** Requested October 3.
- [ ] **B16** moved to Issues/B16.md
"""

# An open issue file, as issuelib writes one.
B16 = """\
---
id: B16
title: A test bug
kind: bug
status: in-progress
priority: P2
platform: mac
assignee: floatrender
created: 2026-11-16
updated: 2026-11-16
found-by: orchestrator
branch: fix/float64-render
merged:
reason:
related:
docs:
labels:
---

## Description

What is wrong.

## Comments
"""

ENTRY = "- [x] **B16 — the fix.** Merged 6b09b2ee2 (`fix/float64-render`).\n"
COUNTS = "After the B16 merge: **12 tests, 0 skipped, 0 failures**."


class RecordMergeCase(unittest.TestCase):
    """A temporary folder holding the TODO above, B16's issue file, and the merge entry."""

    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="record-merge-test-")
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name).resolve()
        (self.root / "Issues").mkdir()
        self.todo = self.root / "TODO-2026-09-04.md"
        self.todo.write_text(TODO, encoding="utf-8")
        self.issue = self.root / "Issues" / "B16.md"
        self.issue.write_text(B16, encoding="utf-8")
        self.entry = self.root / "entry.md"
        self.entry.write_text(ENTRY, encoding="utf-8")

    def record(self, *extra, today="2026-11-17"):
        """Run record-merge.py on the folder's TODO with the entry and counts, plus ``extra``."""
        return self.run_script("--entry", str(self.entry), "--counts", COUNTS, *extra, today=today)

    def run_script(self, *args, today="2026-11-17"):
        """Run record-merge.py on the folder's TODO with explicit ``args``."""
        env = dict(os.environ, ISSUELIB_TODAY=today)
        return subprocess.run([sys.executable, "-I", "-B", str(SCRIPT), "--todo", str(self.todo), *args],
                              capture_output=True, text=True, env=env, cwd=self.root, timeout=60)

    def assert_nothing_written(self, result):
        """The run failed and left the TODO and the issue file as they were."""
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("nothing written", result.stderr)
        self.assertEqual(self.todo.read_text(encoding="utf-8"), TODO)
        self.assertEqual(self.issue.read_text(encoding="utf-8"), B16)


class RecordTests(RecordMergeCase):
    """The record and --tick, as before --close."""

    def test_the_entry_and_counts_go_where_the_anchors_say(self):
        result = self.record()
        self.assertEqual(result.returncode, 0, result.stderr)
        text = self.todo.read_text(encoding="utf-8")
        self.assertIn("- [x] **An older merge.** Merged 1234567.\n\n" + ENTRY + "\n**Open follow-ups noted by the September 28", text)
        self.assertIn("**10 tests, 0 skipped, 0 failures**. " + COUNTS + "\n", text)
        self.assertEqual(result.stdout, "record-merge: recorded in TODO-2026-09-04.md\n")

    def test_tick_still_marks_an_entry_left_in_the_todo(self):
        result = self.record("--tick", "FR09", "--hash", "6b09b2ee2", "--date", "November 16")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("- [x] **FR09 — A wish of the user's.** Merged 6b09b2ee2, November 16 (see the merge entry above). "
                      "Requested October 3.\n", self.todo.read_text(encoding="utf-8"))
        # Without --date it writes the date it always has.
        self.todo.write_text(TODO, encoding="utf-8")
        self.record("--tick", "FR09", "--hash", "6b09b2ee2")
        self.assertIn("Merged 6b09b2ee2, October 7 (see", self.todo.read_text(encoding="utf-8"))

    def test_tick_does_not_take_a_pointer_line(self):
        result = self.record("--tick", "B16", "--hash", "6b09b2ee2")
        self.assertEqual(result.returncode, 1)
        self.assertIn("expected one open entry for B16, found 0", result.stderr)

    def test_counts_after_a_note_stays_in_merge_order(self):
        note = "After the 0.6.6 docs merge (a1b2c3d): Markdown only, no suite."
        first = self.run_script("--entry", str(self.entry), "--note", note)
        self.assertEqual(first.returncode, 0, first.stderr)
        second = self.record()
        self.assertEqual(second.returncode, 0, second.stderr)
        text = self.todo.read_text(encoding="utf-8")
        expected = ("- Baseline. After the first merge: **10 tests, 0 skipped, 0 failures**. "
                    + note + " " + COUNTS + "\n")
        self.assertIn(expected, text)

    def test_consecutive_notes_and_counts_stay_before_closing_sentences(self):
        closing = "Non-squash merges preserve every branch commit."
        self.todo.write_text(
            TODO.replace("**10 tests, 0 skipped, 0 failures**.\n",
                         "**10 tests, 0 skipped, 0 failures**. " + closing + "\n"),
            encoding="utf-8",
        )
        note1 = "After the docs merge (a1b2c3d): Markdown only."
        note2 = "After the tools merge (b2c3d4e): tools only (10 tests. No app suite)."
        for note in (note1, note2):
            result = self.run_script("--entry", str(self.entry), "--note", note)
            self.assertEqual(result.returncode, 0, result.stderr)
        result = self.record()
        self.assertEqual(result.returncode, 0, result.stderr)
        text = self.todo.read_text(encoding="utf-8")
        expected = ("- Baseline. After the first merge: **10 tests, 0 skipped, 0 failures**. "
                    + note1 + " " + note2 + " " + COUNTS + " " + closing + "\n")
        self.assertIn(expected, text)

    def test_note_text_on_another_line_is_ignored(self):
        stray = "\n- After the stray merge (deadbeef): text on another line.\n"
        self.todo.write_text(TODO + stray, encoding="utf-8")
        result = self.record()
        self.assertEqual(result.returncode, 0, result.stderr)
        text = self.todo.read_text(encoding="utf-8")
        self.assertIn("**10 tests, 0 skipped, 0 failures**. " + COUNTS + "\n", text)
        self.assertTrue(text.endswith(stray))

    def test_a_record_the_next_one_would_split_or_go_before_is_refused(self):
        # Each was on main's counts line once: a note in another form (December 12), a record's second
        # sentence left behind a later record (December 9), a counts sentence without its period that
        # ran into the next note (December 8).
        one = "must be one sentence on one line that ends in a period"
        cases = {
            "a note that does not start with its merge": (["--note", "Markdown only, so no suite ran."],
                                                          ["a note must start 'After the ... merge ...:'"]),
            "a note of two sentences": (["--note", "After the docs merge (a1b2c3d): Markdown only. The lint passed."],
                                        ["--note " + one, "it reads as 2 sentences, the first ending "
                                                          "'...erge (a1b2c3d): Markdown only.'"]),
            "a counts sentence and another": (["--counts", COUNTS + " One retry passed."],
                                              ["--counts " + one, "it reads as 2 sentences"]),
            "a counts sentence without its period": (["--counts", COUNTS.rstrip(".")],
                                                     ["--counts " + one, "it does not end in a period"]),
            "a note on two lines": (["--note", "After the docs merge (a1b2c3d): Markdown\nonly."],
                                    ["--note " + one, "it holds a line break"]),
            "a counts sentence without its counts": (["--counts", "After the B16 merge: 12 tests, no failures."],
                                                     ["the counts sentence must read"]),
        }
        for name, (extra, messages) in cases.items():
            with self.subTest(name):
                self.todo.write_text(TODO, encoding="utf-8")  # each case from the same TODO
                result = self.run_script("--entry", str(self.entry), *extra)
                self.assert_nothing_written(result)
                for message in messages:
                    self.assertIn(message, result.stderr)

    def test_a_note_with_periods_inside_it_is_one_record(self):
        note = "After the docs merge (a1b2c3d): README.md only (lint 0.6.8 clean. No suite), as planned."
        result = self.run_script("--entry", str(self.entry), "--note", note)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("**10 tests, 0 skipped, 0 failures**. " + note + "\n", self.todo.read_text(encoding="utf-8"))

    def test_unterminated_note_on_counts_line_fails_without_writing(self):
        broken = TODO.replace("**10 tests, 0 skipped, 0 failures**.\n",
                              "**10 tests, 0 skipped, 0 failures**. After the docs merge (a1b2c3d): no period\n")
        self.todo.write_text(broken, encoding="utf-8")
        result = self.record()
        self.assertEqual(result.returncode, 1)
        self.assertIn("nothing written", result.stderr)
        self.assertEqual(self.todo.read_text(encoding="utf-8"), broken)


class CloseTests(RecordMergeCase):
    """--close: the issue file closed at the merge, and its pointer ticked, or nothing written."""

    def test_close_marks_the_issue_done_with_the_merge_and_ticks_its_pointer(self):
        result = self.record("--close", "B16", "--hash", "6b09b2ee2", "--date", "November 16")
        self.assertEqual(result.returncode, 0, result.stderr)
        issue = self.issue.read_text(encoding="utf-8")
        self.assertEqual(issue, B16.replace("status: in-progress", "status: done").replace("merged:\n", "merged: 6b09b2ee2\n")
                         + "\n### 2026-11-16, orchestrator, 1 line\n\nClosed as done: merged in 6b09b2ee2.\n")
        text = self.todo.read_text(encoding="utf-8")
        self.assertIn("- [x] **B16** moved to Issues/B16.md\n", text)
        self.assertIn(ENTRY, text)
        self.assertEqual(result.stdout, "record-merge: recorded in TODO-2026-09-04.md; "
                                        "Issues/B16.md: closed as done, merged 6b09b2ee2, on 2026-11-16\n")

    def test_the_date_may_be_written_three_ways_and_defaults_to_today(self):
        cases = [("2026-11-18", "2026-11-18"), ("November 18, 2026", "2026-11-18"), ("November 18", "2026-11-18"), (None, "2026-11-20")]
        for given, expected in cases:
            with self.subTest(given=given):
                self.issue.write_text(B16, encoding="utf-8")
                self.todo.write_text(TODO, encoding="utf-8")
                extra = ["--date", given] if given else []
                result = self.record("--close", "B16", "--hash", "6b09b2ee2", *extra, today="2026-11-20")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(f"updated: {expected}\n", self.issue.read_text(encoding="utf-8"))

    def test_a_merge_dated_before_the_issue_was_filed_is_refused(self):
        result = self.record("--close", "B16", "--hash", "6b09b2ee2", "--date", "November 15")
        self.assert_nothing_written(result)
        self.assertIn("updated 2026-11-15 comes before created 2026-11-16", result.stderr)

    def test_a_date_without_a_year_ahead_of_today_is_last_years(self):
        result = self.record("--close", "B16", "--hash", "6b09b2ee2", "--date", "December 31", today="2027-01-01")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("### 2026-12-31, orchestrator", self.issue.read_text(encoding="utf-8"))

    def test_what_cannot_close_writes_nothing(self):
        cases = {
            "no hash": (["--close", "B16"], "--close needs --hash"),
            "no such issue": (["--close", "B99", "--hash", "6b09b2ee2"], "B99 has no file in Issues/"),
            "a bad date": (["--close", "B16", "--hash", "6b09b2ee2", "--date", "16 November"], "is not a date"),
            "a bad hash": (["--close", "B16", "--hash", "XYZ"], "is not a commit"),
            "twice": (["--close", "B16", "--close", "B16", "--hash", "6b09b2ee2"], "names an issue twice"),
        }
        for name, (extra, message) in cases.items():
            with self.subTest(name):
                result = self.record(*extra)
                self.assert_nothing_written(result)
                self.assertIn(message, result.stderr)

    def test_an_issue_closed_already_stops_the_whole_record(self):
        done = B16.replace("status: in-progress", "status: done").replace("merged:\n", "merged: 1234567\n")
        self.issue.write_text(done, encoding="utf-8")
        result = self.record("--close", "B16", "--hash", "6b09b2ee2")
        self.assertEqual(result.returncode, 1)
        self.assertIn("B16 is done already", result.stderr)
        self.assertEqual(self.todo.read_text(encoding="utf-8"), TODO)
        self.assertEqual(self.issue.read_text(encoding="utf-8"), done)

    def test_an_issue_with_no_pointer_line_is_closed_and_said_so(self):
        self.todo.write_text(TODO.replace("- [ ] **B16** moved to Issues/B16.md\n", ""), encoding="utf-8")
        result = self.record("--close", "B16", "--hash", "6b09b2ee2")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines()[-1],
                         "record-merge: B16 has no pointer line in TODO-2026-09-04.md, so only its issue file changed")
        self.assertIn("status: done\n", self.issue.read_text(encoding="utf-8"))

    def test_close_names_the_doc_sections_that_cite_the_issue(self):
        page = self.root / "docs" / "user" / "x.md"
        page.parent.mkdir(parents=True)
        page.write_text("# X\n<!-- id: x-top; status: incomplete; issues: B16 -->\n\nNot yet.\n", encoding="utf-8")
        result = self.record("--close", "B16", "--hash", "6b09b2ee2")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines()[-1],
                         "record-merge: docs/user/x.md:1 (x-top, status incomplete) cites B16: the next docs pass "
                         "updates that section (doclib check lists it)")

    def test_two_issues_close_at_one_merge(self):
        (self.root / "Issues" / "B17.md").write_text(B16.replace("id: B16", "id: B17"), encoding="utf-8")
        result = self.record("--close", "B16", "--close", "B17", "--hash", "6b09b2ee2")
        self.assertEqual(result.returncode, 0, result.stderr)
        for name in ("B16.md", "B17.md"):
            self.assertIn("status: done\n", (self.root / "Issues" / name).read_text(encoding="utf-8"))


class ReorderNotesTests(RecordMergeCase):
    """--reorder-notes: move drifted notes back to their merges' commit order on a fixture git repo."""

    def _git(self, *args):
        """Run git inside the temporary fixture repository with isolated fake author identity."""
        env = dict(os.environ,
                   GIT_AUTHOR_NAME="Test Reader", GIT_AUTHOR_EMAIL="reader@example.com",
                   GIT_COMMITTER_NAME="Test Reader", GIT_COMMITTER_EMAIL="reader@example.com")
        result = subprocess.run(["git", "-c", "commit.gpgsign=false", *args],
                                capture_output=True, text=True, env=env, cwd=self.root, timeout=60)
        self.assertEqual(result.returncode, 0, f"git {args} failed: {result.stderr}")
        return result

    def _init_repo_with_counts_line(self, counts_line):
        """Initialize a fixture git repo in self.root and commit the initial TODO with `counts_line`."""
        self._git("init", "-q")
        self._commit_counts_line(counts_line, "Initial TODO")

    def _commit_counts_line(self, counts_line, message):
        """Write `counts_line` into the fixture TODO's verification record and commit it."""
        text = TODO.replace("- Baseline. After the first merge: **10 tests, 0 skipped, 0 failures**.", counts_line)
        self.todo.write_text(text, encoding="utf-8")
        self._git("add", self.todo.name)
        self._git("commit", "-q", "-m", message)

    def _build_drifted_history(self):
        """Create a fixture history reproducing the drift bug, returning (drifted_line, expected_line)."""
        c1 = "- Baseline. After the first merge: **10 tests, 0 skipped, 0 failures**."
        n1 = "The October 7 docs pass changed only Markdown."
        c2 = "After the second merge: **12 tests, 0 skipped, 0 failures**."
        n2 = "After the third merge (a1b2c3d): Markdown only. Both checks passed."
        c3 = "After the fourth merge: **15 tests, 0 skipped, 0 failures**."
        n3 = "After the fifth merge (d4e5f6a): tools only."
        closing = "Non-squash merges preserve every branch commit. No push or installation was performed."

        # Commit 0: baseline and closing boilerplate.
        self._init_repo_with_counts_line(f"{c1} {closing}")
        # Commit 1: first note after c1.
        self._commit_counts_line(f"{c1} {n1} {closing}", "Record October 7 docs note")
        # Commit 2: c2 inserted before n1 (the old bug).
        self._commit_counts_line(f"{c1} {c2} {n1} {closing}", "Record second merge")
        # Commit 3: two-sentence note n2 inserted after c2, before n1.
        self._commit_counts_line(f"{c1} {c2} {n2} {n1} {closing}", "Record third merge note")
        # Commit 4: c3 inserted before n2 and n1.
        self._commit_counts_line(f"{c1} {c2} {c3} {n2} {n1} {closing}", "Record fourth merge")
        # Commit 5: trailing note n3 added after c3.
        drifted = f"{c1} {c2} {c3} {n3} {n2} {n1} {closing}"
        self._commit_counts_line(drifted, "Record fifth merge note")
        expected = f"{c1} {n1} {c2} {n2} {c3} {n3} {closing}"
        return drifted, expected

    def test_reorder_dry_run_prints_reordered_line_without_modifying_todo(self):
        drifted, expected = self._build_drifted_history()
        before = self.todo.read_text(encoding="utf-8")
        result = self.run_script("--reorder-notes", "--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, expected + "\n")
        self.assertEqual(self.todo.read_text(encoding="utf-8"), before)
        self.assertIn(drifted, before)

    def test_reorder_writes_reordered_line_and_is_idempotent(self):
        drifted, expected = self._build_drifted_history()
        before = self.todo.read_text(encoding="utf-8")
        first = self.run_script("--reorder-notes")
        self.assertEqual(first.returncode, 0, first.stderr)
        self.assertIn("reordered", first.stdout)
        after = self.todo.read_text(encoding="utf-8")
        self.assertEqual(after, before.replace(drifted, expected))

        # Running a second time is a no-op.
        second = self.run_script("--reorder-notes")
        self.assertEqual(second.returncode, 0, second.stderr)
        self.assertIn("already in order", second.stdout)
        self.assertEqual(self.todo.read_text(encoding="utf-8"), after)

    def test_reorder_handles_duplicate_notes_from_different_commits(self):
        c1 = "- Baseline. After the first merge: **10 tests, 0 skipped, 0 failures**."
        dup = "Checked by the same suite above."
        c2 = "After the second merge: **12 tests, 0 skipped, 0 failures**."
        c3 = "After the third merge: **14 tests, 0 skipped, 0 failures**."
        self._init_repo_with_counts_line(c1)
        self._commit_counts_line(f"{c1} {dup}", "First duplicate note")
        self._commit_counts_line(f"{c1} {c2} {dup}", "Second merge")
        self._commit_counts_line(f"{c1} {c2} {dup} {dup}", "Second duplicate note")
        self._commit_counts_line(f"{c1} {c2} {c3} {dup} {dup}", "Third merge")

        result = self.run_script("--reorder-notes", "--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, f"{c1} {dup} {c2} {dup} {c3}\n")

    def test_reorder_works_from_another_cwd_and_keeps_uncommitted_note_last(self):
        drifted, expected = self._build_drifted_history()
        local_note = "After the local merge (beef123): uncommitted note."
        closing = "Non-squash merges preserve every branch commit. No push or installation was performed."
        self.todo.write_text(
            self.todo.read_text(encoding="utf-8").replace(closing, f"{local_note} {closing}"),
            encoding="utf-8",
        )
        with tempfile.TemporaryDirectory(prefix="record-merge-other-cwd-") as other_dir:
            result = subprocess.run(
                [sys.executable, "-I", "-B", str(SCRIPT), "--todo", str(self.todo), "--reorder-notes", "--dry-run"],
                capture_output=True, text=True, cwd=other_dir, timeout=60,
            )
        self.assertEqual(result.returncode, 0, result.stderr)
        expected_with_local = expected.replace(closing, f"{local_note} {closing}")
        self.assertEqual(result.stdout, expected_with_local + "\n")

    def test_reorder_fails_without_writing_on_invalid_usage_or_missing_history(self):
        # Not a git repository at all, even when the temporary folder is inside a checkout (a TMPDIR under a worktree):
        # GIT_CEILING_DIRECTORIES keeps git from looking in the folders above it, as test_repo_paths.py does.
        with mock.patch.dict(os.environ, {"GIT_CEILING_DIRECTORIES": str(self.root.parent)}):
            no_git = self.run_script("--reorder-notes")
        self.assert_nothing_written(no_git)
        self.assertIn("git log failed", no_git.stderr)

        # Combining --reorder-notes with merge recording flags is refused.
        mixed = self.run_script("--reorder-notes", "--entry", str(self.entry), "--counts", COUNTS)
        self.assert_nothing_written(mixed)
        self.assertIn("cannot be combined", mixed.stderr)

        # --dry-run without --reorder-notes is refused.
        dry_only = self.record("--dry-run")
        self.assert_nothing_written(dry_only)
        self.assertIn("--dry-run", dry_only.stderr)

        # Untracked TODO inside a git repo with an existing commit (0 commits for the file).
        self._git("init", "-q")
        (self.root / "other.txt").write_text("other\n", encoding="utf-8")
        self._git("add", "other.txt")
        self._git("commit", "-q", "-m", "Other file")
        untracked = self.run_script("--reorder-notes")
        self.assert_nothing_written(untracked)
        self.assertIn("no git history found", untracked.stderr)

    def test_reorder_sees_notes_recorded_in_merge_commits(self):
        c1 = "- Baseline. After the first merge: **10 tests, 0 skipped, 0 failures**."
        n1 = "After the branch docs merge (1234567): Markdown only."
        c2 = "After the second merge: **12 tests, 0 skipped, 0 failures**."
        self._init_repo_with_counts_line(c1)
        # Add note n1 on a side branch and merge it with --no-ff.
        self._git("checkout", "-q", "-b", "side")
        self._commit_counts_line(f"{c1} {n1}", "Note on side branch")
        self._git("checkout", "-q", "-")
        self._git("merge", "-q", "--no-ff", "side", "-m", "Merge side")
        # Then add c2 before n1 (drifted).
        self._commit_counts_line(f"{c1} {c2} {n1}", "Second merge drifted before n1")

        result = self.run_script("--reorder-notes", "--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, f"{c1} {n1} {c2}\n")

    def test_reorder_keeps_a_reworded_note_at_its_merge(self):
        # As on December 9: a drifted note was reworded in place to name its merge, in the same
        # commit that removed another sentence beside it. The new wording keeps the note's date.
        c1 = "- Baseline. After the first merge: **10 tests, 0 skipped, 0 failures**."
        note = "Markdown only, so no suite ran; the docs lint passed on the merged tree."
        stray = "The first merge stopped at two tools tests of its own."
        reworded = "After the docs merge (a1b2c3d): " + note
        c2 = "After the second merge: **12 tests, 0 skipped, 0 failures**."
        self._init_repo_with_counts_line(c1)
        self._commit_counts_line(f"{c1} {note}", "Docs note")
        self._commit_counts_line(f"{c1} {c2} {stray} {note}", "Second merge, before the note")
        self._commit_counts_line(f"{c1} {c2} {reworded}", "Name the docs note's merge; drop the stray sentence")

        result = self.run_script("--reorder-notes", "--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, f"{c1} {reworded} {c2}\n")

    def test_reorder_dates_a_sentence_by_the_counts_line_alone(self):
        # The sentence stood in another paragraph from the start, but reached the counts line only
        # after the second merge's counts.
        c1 = "- Baseline. After the first merge: **10 tests, 0 skipped, 0 failures**."
        same = "Checked by the same suite above."
        c2 = "After the second merge: **12 tests, 0 skipped, 0 failures**."
        c3 = "After the third merge: **14 tests, 0 skipped, 0 failures**."
        followups = "**Open follow-ups noted on October 3 afternoon and evening**: none yet."
        self._git("init", "-q")
        self.todo.write_text(TODO.replace(followups, f"{followups} {same}"), encoding="utf-8")
        self._git("add", self.todo.name)
        self._git("commit", "-q", "-m", "A sentence in the follow-ups paragraph")
        for line, message in ((f"{c1} {c2}", "Second merge"), (f"{c1} {c2} {same}", "The sentence on the counts line"),
                              (f"{c1} {c2} {c3} {same}", "Third merge, before it")):
            self.todo.write_text(TODO.replace(followups, f"{followups} {same}").replace(
                "- Baseline. After the first merge: **10 tests, 0 skipped, 0 failures**.", line), encoding="utf-8")
            self._git("commit", "-q", "-am", message)

        result = self.run_script("--reorder-notes", "--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, f"{c1} {c2} {same} {c3}\n")

    def test_reorder_keeps_both_halves_of_a_sentence_split_by_a_missing_period(self):
        # As on main's line since December 8: a counts sentence without its period ran into the note
        # after it. Putting the period back by hand later must not date either half by that commit.
        c1 = "- Baseline. After the first merge: **10 tests, 0 skipped, 0 failures**."
        note = "After the docs merge (a1b2c3d): Markdown only."
        c2 = "After the second merge: **12 tests, 0 skipped, 0 failures** on the merged tree."
        c3 = "After the third merge: **14 tests, 0 skipped, 0 failures**."
        self._init_repo_with_counts_line(c1)
        self._commit_counts_line(f"{c1} {note}", "Docs note")
        self._commit_counts_line(f"{c1} {c2[:-1]} {note}", "Second merge, without its period")
        self._commit_counts_line(f"{c1} {c2[:-1]} {note} {c3}", "Third merge")
        self._commit_counts_line(f"{c1} {c2} {note} {c3}", "Put the second merge's period back")

        result = self.run_script("--reorder-notes", "--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, f"{c1} {c2} {note} {c3}\n")

    def test_reorder_keeps_a_moved_note_dated_by_its_merge(self):
        # A drifted note moved one place back by hand is still dated by the commit that wrote it.
        c1 = "- Baseline. After the first merge: **10 tests, 0 skipped, 0 failures**."
        note = "After the docs merge (a1b2c3d): Markdown only."
        c2 = "After the second merge: **12 tests, 0 skipped, 0 failures**."
        c3 = "After the third merge: **14 tests, 0 skipped, 0 failures**."
        self._init_repo_with_counts_line(c1)
        self._commit_counts_line(f"{c1} {note}", "Docs note")
        self._commit_counts_line(f"{c1} {c2} {note}", "Second merge")
        self._commit_counts_line(f"{c1} {c2} {c3} {note}", "Third merge")
        self._commit_counts_line(f"{c1} {c2} {note} {c3}", "Move the docs note back one place")

        result = self.run_script("--reorder-notes", "--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, f"{c1} {note} {c2} {c3}\n")

    def test_reorder_finds_the_counts_line_when_the_working_copy_has_moved_it(self):
        # An uncommitted line above the counts line moves it down; the history is still the line's.
        drifted, expected = self._build_drifted_history()
        self.todo.write_text("A line not committed yet.\n" + self.todo.read_text(encoding="utf-8"), encoding="utf-8")

        result = self.run_script("--reorder-notes", "--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, expected + "\n")


if __name__ == "__main__":
    unittest.main()
