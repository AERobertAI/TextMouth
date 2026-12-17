#!/usr/bin/env python3
"""Record one merge in TODO-2026-09-04.md, making the edits AGENTS.md names.

1. The merge's `- [x]` entry goes before the paragraph that begins
   "**Open follow-ups noted by the September 28 agents**".
2. A sentence with the suite's exact counts ("After the X merge: **N tests,
   S skipped, 0 failures**.") goes on the long verification paragraph's
   counts line, after its last record sentence; a merge that ran no suite (a
   Markdown-only documentation pass) gives a note with --note instead ("After
   the X merge (hash): Markdown only, so no suite ran."), which goes in the same
   place. A record sentence is a counts sentence or such a note, so each must
   be one sentence on one line ending in a period, and a note must start
   "After the ... merge ...:"; otherwise the next record would split it, run
   into it, or go before it.
3. Optional: open items found by the branch are appended to the paragraph
   that begins "**Open follow-ups noted on October 3 afternoon and evening**".
4. Optional: a feature request or bug entry (FR09, B01, ...) is ticked and
   given "Merged <hash>, <date> (see the merge entry above)."
5. Optional: an issue file (Issues/B16.md) is closed as done, merged <hash> on
   the merge's date, with a comment that says so, and its pointer line in the
   TODO ("- [ ] **B16** moved to Issues/B16.md") is ticked. --close may be
   given more than once. The issue-library skill makes the change, so its
   rules hold: the issue must be open, and the change is the orchestrator's.

Every anchor must be found exactly where expected, and every issue must close,
or nothing is written.

--reorder-notes, run once, repairs a counts line whose notes drifted out of
merge order (TL53): it sorts the line's sentences by the first-parent commit
that wrote each one there (`git log -L` follows the line, and a sentence
reworded or moved in place keeps its first date), with the line's lead-in first
and its closing sentences last. Sentences one commit wrote keep their order.
--dry-run prints the new line instead of writing it.

Usage:
  record-merge.py --entry ENTRY.md --counts "After the reading-list merge: **4700 tests, 56 skipped, 0 failures**."
                  [--followups FOLLOWUPS.txt] [--tick FR09 --hash 1a2b3c4d --date "October 7"]
                  [--close B16 --hash 1a2b3c4d --date "November 16"] [--todo PATH]
  record-merge.py --entry ENTRY.md --note "After the October 7 docs merge (1a2b3c4d): README.md and ARCHITECTURE.md only, so no suite ran."
  record-merge.py --reorder-notes [--dry-run] [--todo PATH]
"""
import argparse
import collections
import datetime
import difflib
import re
import subprocess
import sys
from pathlib import Path

# No bytecode beside the issue-library skill, whose modules --close imports by path.
sys.dont_write_bytecode = True
# The issue-library skill's scripts, in the same checkout as this script.
ISSUE_SCRIPTS = Path(__file__).resolve().parents[2] / ".claude" / "skills" / "issue-library" / "scripts"
# The date --tick writes when --date is not given, as it always has.
TICK_DATE = "October 7"

ENTRY_ANCHOR = "**Open follow-ups noted by the September 28 agents**"
FOLLOWUPS_ANCHOR = "**Open follow-ups noted on October 3 afternoon and evening**"
# A counts sentence: "After the <something> merge<anything but a bold mark>: **N tests"
COUNTS_PATTERN = re.compile(r"After the [^*]*?merge[^*]*?: \*\*\d+ tests[^*]*\*\*")
# A note sentence on the counts line: "After the <something> merge<anything before colon>:"
NOTE_PATTERN = re.compile(r"^After the [^:]*?merge[^:]*?:")
# How alike (difflib's ratio) a sentence a commit wrote in the place of one it removed from the
# counts line must be to be that sentence reworded, keeping its date for --reorder-notes. Measured
# on main's history to December 17, 2026: the eleven sentences it rewrote in place scored 0.54 to
# 0.996 against their old wording, and the one unrelated sentence removed beside two of them 0.28
# and 0.29.
REWORD_RATIO = 0.5


def fail(message):
    """Stop without writing anything."""
    print(f"record-merge: {message}; nothing written", file=sys.stderr)
    sys.exit(1)


def find_sentence_end(text, start):
    """Index just past the period that ends the sentence running from `start`, or None.

    A period inside parentheses (a note on the run) does not end it; the
    sentence ends at the first period outside them that is followed by a
    space, a newline, or the end of the text.
    """
    depth = 0
    for index in range(start, len(text)):
        char = text[index]
        if char == "(":
            depth += 1
        elif char == ")":
            depth = max(0, depth - 1)
        elif char == "." and depth == 0:
            following = text[index + 1:index + 2]
            if following in ("", " ", "\n"):
                return index + 1
    return None


def counts_line_span(text):
    """Return (start, end) of the single line holding the last counts sentence in `text`."""
    matches = list(COUNTS_PATTERN.finditer(text))
    if not matches:
        fail("no 'After the ... merge: **N tests' sentence was found")
    last = matches[-1]
    line_start = text.rfind("\n", 0, last.start()) + 1
    line_end = text.find("\n", last.end())
    if line_end < 0:
        line_end = len(text)
    return line_start, line_end


def is_record_sentence(sentence):
    """True when `sentence` is a merge record: either a counts sentence or an 'After the ... merge ...:' note."""
    return bool(COUNTS_PATTERN.search(sentence) or NOTE_PATTERN.match(sentence))


def line_sentence_spans(line, strict=False, ignore_unterminated=False):
    """Return (start, end) spans for the sentences on `line`.

    When `strict` is True, any trailing text without a closing period fails.
    When `ignore_unterminated` is True, trailing text without a period is skipped
    without failing (used when scanning historical diff lines).
    Otherwise, only an unterminated record sentence fails.
    """
    spans = []
    pos = 0
    while pos < len(line):
        while pos < len(line) and line[pos] == " ":
            pos += 1
        if pos >= len(line):
            break
        end = find_sentence_end(line, pos)
        if end is None:
            if not ignore_unterminated and (strict or is_record_sentence(line[pos:])):
                fail("the last counts sentence has no end")
            break
        spans.append((pos, end))
        pos = end
    return spans


def run_git(folder, *args):
    """git's output for `args`, run in `folder`; stops without writing when git fails or takes over 2 minutes."""
    try:
        result = subprocess.run(["git", "-C", folder, *args], capture_output=True, text=True,
                                encoding="utf-8", errors="replace", timeout=120)
    except subprocess.TimeoutExpired:
        fail(f"git {args[0]} took over 2 minutes")
    if result.returncode != 0:
        fail(f"git {args[0]} failed: {result.stderr.strip() or f'exit {result.returncode}'}")
    return result.stdout


def split_sentences(line, strict=False, ignore_unterminated=False):
    """The sentences of `line`, as line_sentence_spans finds them with the same options."""
    return [line[start:end] for start, end in line_sentence_spans(line, strict, ignore_unterminated)]


def counts_line_history(todo_path):
    """The counts line before and after each first-parent commit that changed it, oldest first.

    `git log -L` follows the line, found in the committed TODO in case the working copy has moved it,
    back through every commit that changed it, and only that line, so a sentence that stood
    elsewhere in the TODO earlier is dated by its arrival here. Each item is (before, after), each a
    list of the traced lines: `before` is empty for the commit that wrote the line, and both are
    empty for a merge whose change git does not show (the next item's `before` holds it).
    """
    resolved = todo_path.resolve()
    folder, name = str(resolved.parent), resolved.name
    if not run_git(folder, "log", "-1", "--format=%H", "--", name).strip():
        fail(f"no git history found for {name}")
    committed = run_git(folder, "show", f"HEAD:./{name}")
    start, _ = counts_line_span(committed)
    number = committed.count("\n", 0, start) + 1
    marker = "<<<RECORD-MERGE-COMMIT>>>"
    log = run_git(folder, "log", "--first-parent", "--no-color", "--no-ext-diff", "--no-textconv",
                  f"--format={marker}%H", "-L", f"{number},{number}:{name}")
    history = []
    in_hunk = False
    # split("\n"), not splitlines(), which would also break the line at characters such as U+2028.
    for raw in log.split("\n"):
        if raw.startswith(marker):
            history.append(([], []))
            in_hunk = False
        elif raw.startswith("@@ "):
            in_hunk = True
        elif in_hunk and raw[:1] in ("-", "+", " "):
            before, after = history[-1]
            if raw[0] != "+":
                before.append(raw[1:])
            if raw[0] != "-":
                after.append(raw[1:])
    history.reverse()
    return history


def carry_dates(old, old_dates, new, date):
    """Dates for the sentences `new`, the version of the counts line a commit made from `old`.

    A sentence the commit kept, or moved elsewhere on the line, keeps its date (`old_dates` holds the
    dates of `old`). A sentence written in the place of sentences the commit removed is one of them
    reworded when it is at least REWORD_RATIO alike, the most alike pairs first, or split off one of
    them when its words stood in it, and keeps that one's date. Every other sentence is new and
    gets `date`.
    """
    matcher = difflib.SequenceMatcher(a=old, b=new, autojunk=False)
    dates = [None] * len(new)
    places = []  # (removed indexes in old, written indexes in new) of each place the commit changed
    for tag, old_start, old_end, new_start, new_end in matcher.get_opcodes():
        if tag == "equal":
            dates[new_start:new_end] = old_dates[old_start:old_end]
        else:
            places.append((range(old_start, old_end), range(new_start, new_end)))
    # A moved sentence: the same text removed from one place and written in another.
    removed = collections.defaultdict(list)
    for olds, _ in places:
        for i in olds:
            removed[old[i]].append(i)
    taken = set()
    for _, news in places:
        for j in news:
            if removed.get(new[j]):
                i = removed[new[j]].pop(0)
                taken.add(i)
                dates[j] = old_dates[i]
    # A reworded sentence: the most alike pairs of one place, each sentence paired at most once.
    for olds, news in places:
        pairs = sorted(((difflib.SequenceMatcher(a=old[i], b=new[j], autojunk=False).ratio(), i, j)
                        for i in olds if i not in taken for j in news if dates[j] is None), reverse=True)
        for ratio, i, j in pairs:
            if ratio < REWORD_RATIO:
                break
            if i not in taken and dates[j] is None:
                taken.add(i)
                dates[j] = old_dates[i]
    # A sentence split off one removed from the same place, as when a missing period is put back
    # between two sentences that ran together: its words, up to its period, stood in that one.
    for olds, news in places:
        for j in news:
            if dates[j] is None:
                words = new[j][:-1] if new[j].endswith(".") else new[j]
                source = next((i for i in olds if words in old[i]), None)
                if source is not None:
                    dates[j] = old_dates[source]
    return [date if found is None else found for found in dates]


def sentence_dates(todo_path, sentences):
    """When each of `sentences`, the counts line as the TODO holds it now, was first written there.

    A date is (commit, step), oldest first: the index of the first-parent commit that wrote the
    sentence (or the sentence it rewords) on the counts line, and 1 for that commit's change, or 0
    for a merge's change shown only by the next commit. A sentence not committed yet is dated after
    every commit. Sentences one commit wrote share a date.
    """
    history = counts_line_history(todo_path)
    previous_lines, previous, dates = None, [], []
    for index, (before, after) in enumerate(history):
        for step, lines in enumerate((before, after)):
            # Most `before` lines repeat the last `after`; comparing the raw lines skips their split.
            if not lines or lines == previous_lines:
                continue
            # Text after a version's last period is left out: it is the start of a sentence cut off.
            version = [sentence for line in lines for sentence in split_sentences(line, ignore_unterminated=True)]
            dates = carry_dates(previous, dates, version, (index, step))
            previous_lines, previous = lines, version
    return carry_dates(previous, dates, sentences, (len(history), 0))


def reorder_counts_line(line, dates):
    """Return `line` with its sentences ordered by `dates`, keeping lead-in and closing sentences in place.

    Sentences with the same date keep their order on the line.
    """
    sentences = split_sentences(line, strict=True)
    indent = line[:len(line) - len(line.lstrip(" "))]  # the spaces line_sentence_spans skips before the first
    first_counts_idx = next((i for i, s in enumerate(sentences) if COUNTS_PATTERN.search(s)), None)
    if first_counts_idx is None:
        fail("no 'After the ... merge: **N tests' sentence was found")
    first_counts_date = dates[first_counts_idx]

    # Pin a leading bullet or prose lead-in at the start of the line.
    pin_first = sentences[0].startswith("- ") or not is_record_sentence(sentences[0])
    head = [sentences[0]] if pin_first else []
    start_index = 1 if pin_first else 0
    rest = [(sentences[i], dates[i], i) for i in range(start_index, len(sentences))]

    # Keep closing boilerplate added with (or before) the first counts sentence at the end.
    closing = []
    while rest and rest[-1][1] <= first_counts_date and not is_record_sentence(rest[-1][0]):
        closing.append(rest.pop()[0])
    closing.reverse()

    rest.sort(key=lambda item: (item[1], item[2]))
    reordered = head + [item[0] for item in rest] + closing
    return indent + " ".join(reordered)


def reorder_notes(todo_path, dry_run=False):
    """Reorder drifted notes on the counts line of `todo_path` by the commits that wrote them there."""
    text = todo_path.read_text(encoding="utf-8")
    line_start, line_end = counts_line_span(text)
    line = text[line_start:line_end]
    sentences = split_sentences(line, strict=True)
    new_line = reorder_counts_line(line, sentence_dates(todo_path, sentences))
    if dry_run:
        print(new_line)
        return
    if new_line == line:
        print(f"record-merge: {todo_path.name} counts line is already in order")
        return
    todo_path.write_text(text[:line_start] + new_line + text[line_end:], encoding="utf-8")
    new_sentences = split_sentences(new_line, strict=True)
    moved = sum(1 for old, new in zip(sentences, new_sentences) if old != new)
    print(f"record-merge: reordered {moved} sentences in {todo_path.name}")


def insert_entry(text, entry):
    """Put the merge entry, a paragraph of its own, just before the anchor.

    The anchor paragraph starts a line after a blank one, so the entry lands
    after the last entry's blank line and gets a blank line of its own.
    """
    position = text.find("\n" + ENTRY_ANCHOR)
    if position < 0:
        fail("the September 28 follow-ups paragraph was not found")
    anchor_start = position + 1
    return text[:anchor_start] + entry.strip("\n") + "\n\n" + text[anchor_start:]


def check_record(sentence, option):
    """Refuse a --counts or --note `sentence` that the next record would not go after.

    The next record goes just after the last record sentence on the counts line, so this sentence
    must be a record sentence itself: one sentence on one line that ends in a period (the next record
    would go between it and a second sentence, and a sentence without its period runs into the one
    after it), and a counts sentence or a note that starts 'After the ... merge ...:'.
    """
    text = sentence.strip()
    spans = line_sentence_spans(text, ignore_unterminated=True)
    if "\n" in text:
        problem = "it holds a line break"
    elif not spans or spans[-1][1] != len(text):
        problem = "it does not end in a period outside parentheses"
    elif len(spans) > 1:
        # A period then a space ends a sentence, as after "e.g." too; name where the first one ends.
        problem = f"it reads as {len(spans)} sentences, the first ending '...{text[max(0, spans[0][1] - 30):spans[0][1]]}'"
    else:
        problem = None
    if problem:
        fail(f"{option} must be one sentence on one line that ends in a period (join more with a semicolon), "
             f"or the next record would split it or run into it: {problem}")
    if option == "--counts" and not COUNTS_PATTERN.search(text):
        fail("the counts sentence must read 'After the ... merge: **N tests, S skipped, F failures**'")
    if option == "--note" and not NOTE_PATTERN.match(text):
        fail("a note must start 'After the ... merge ...:', as in 'After the docs merge (1a2b3c4d): Markdown only, "
             "so no suite ran.', or the next record would go before it")


def insert_counts(text, sentence):
    """Put the sentence after the last record sentence (counts or note) on the counts line."""
    line_start, line_end = counts_line_span(text)
    line = text[line_start:line_end]
    record_ends = [end for start, end in line_sentence_spans(line) if is_record_sentence(line[start:end])]
    if not record_ends:
        fail("no 'After the ... merge: **N tests' sentence was found")
    end = line_start + record_ends[-1]
    return text[:end] + " " + sentence.strip() + text[end:]


def append_followups(text, followups):
    """Append to the end of the October 3 afternoon follow-ups paragraph."""
    start = text.find(FOLLOWUPS_ANCHOR)
    if start < 0:
        fail("the October 3 afternoon follow-ups paragraph was not found")
    end = text.find("\n\n", start)
    if end < 0:
        fail("the October 3 afternoon follow-ups paragraph has no end")
    return text[:end] + "\n" + followups.strip() + text[end:]


def tick(text, item, merge_hash, date):
    """Tick the feature or bug entry `item` and say where it was merged."""
    pattern = re.compile(r"^- \[ \] (\*\*" + re.escape(item) + r" — .*?\*\*)", re.MULTILINE)
    found = list(pattern.finditer(text))
    if len(found) != 1:
        fail(f"expected one open entry for {item}, found {len(found)}")
    replacement = f"- [x] \\1 Merged {merge_hash}, {date} (see the merge entry above)."
    return pattern.sub(replacement, text, count=1)


def issue_library():
    """The issue-library skill's issuestore module, found by path; fail when this checkout has none."""
    if not (ISSUE_SCRIPTS / "issuestore.py").is_file():
        fail(f"--close needs the issue-library skill, and {ISSUE_SCRIPTS} is missing")
    if str(ISSUE_SCRIPTS) not in sys.path:
        sys.path.insert(1, str(ISSUE_SCRIPTS))
    import issuestore  # noqa: E402  (the skill's own module, found by path)
    return issuestore


def iso_date(text, today):
    """The merge's date as YYYY-MM-DD, from "2026-11-16", "November 16, 2026", or "November 16" (issuedates.py)."""
    import issuedates  # noqa: E402  (the issue-library skill's, on the path once issue_library() ran)
    date = issuedates.parse_date(text, today)
    if date is None:
        fail(f"--date {text!r} is not a date: write 2026-11-16, November 16, 2026, or November 16")
    return date


def close_issues(text, todo_path, issues, merge_hash, date_text):
    """Close each issue at the merge, and tick its pointer lines in `text`.

    Returns the TODO's new text, the issue files' changes, and the lines to print
    (one for an issue that has no pointer line, and one for each doc section that
    cites a closed issue, for the next docs pass), written by the caller only once
    everything has passed; fails on the first issue that cannot close (missing,
    closed already, or a file the skill refuses to change).
    """
    issuestore = issue_library()
    store = issuestore.Store(todo_path.resolve().parent, todo=todo_path.resolve())
    try:
        today = datetime.date.fromisoformat(store.today())
        date = iso_date(date_text, today) if date_text is not None else today.isoformat()
        changes = [issuestore.close(store, issue_id, issuestore.ORCHESTRATOR, merged=merge_hash, date=date)
                   for issue_id in issues]
    except (issuestore.UsageError, issuestore.Refused) as error:
        fail(f"--close: {error}")
    notes = []
    for issue_id in issues:
        text, count = issuestore.issueids.set_pointers(text, issue_id, closed=True)
        if not count:
            notes.append(f"{issue_id} has no pointer line in {todo_path.name}, so only its issue file changed")
        notes.extend(issuestore.citing_notes(store, issue_id))
    return text, changes, notes


def main():
    """Read the command line, make every edit in memory, check them all, and only then write the TODO and the issues."""
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--todo", default=str(Path(__file__).resolve().parents[2] / "TODO-2026-09-04.md"))
    parser.add_argument("--entry", help="file holding the merge's '- [x]' entry")
    sentence = parser.add_mutually_exclusive_group()
    sentence.add_argument("--counts", help="the counts sentence")
    sentence.add_argument("--note", help="for a merge that ran no suite, one sentence that starts "
                                         "'After the ... merge (hash):'")
    parser.add_argument("--followups", help="file holding sentences for the open follow-ups paragraph")
    parser.add_argument("--tick", help="a feature or bug entry to tick, such as FR09")
    parser.add_argument("--close", action="append", default=[], metavar="ID",
                        help="an issue file (Issues/ID.md) to close at this merge; more than one may be given")
    parser.add_argument("--hash", help="the merge commit, with --tick or --close")
    parser.add_argument("--date", default=None,
                        help=f"the merge's date: with --tick as the TODO writes it (default {TICK_DATE}); "
                             "with --close 2026-11-16 or November 16 (default today)")
    parser.add_argument("--reorder-notes", action="store_true",
                        help="one-time repair: move drifted notes on the counts line back to their commit order")
    parser.add_argument("--dry-run", action="store_true",
                        help="with --reorder-notes, print the reordered counts line without writing the TODO")
    args = parser.parse_args()

    if args.reorder_notes:
        if (args.entry or args.counts is not None or args.note is not None or args.followups
                or args.tick or args.close or args.hash or args.date is not None):
            fail("--reorder-notes cannot be combined with merge recording options")
        reorder_notes(Path(args.todo), dry_run=args.dry_run)
        return

    if args.dry_run:
        fail("--dry-run can only be used with --reorder-notes")
    if not args.entry:
        fail("--entry is required")
    if args.counts is None and args.note is None:
        fail("one of --counts or --note is required")

    record, option = (args.counts, "--counts") if args.counts is not None else (args.note, "--note")
    check_record(record, option)
    if args.tick and not args.hash:
        fail("--tick needs --hash")
    if args.close and not args.hash:
        fail("--close needs --hash")
    if len(set(args.close)) != len(args.close):
        fail("--close names an issue twice")

    path = Path(args.todo)
    text = path.read_text(encoding="utf-8")
    text = insert_entry(text, Path(args.entry).read_text(encoding="utf-8"))
    text = insert_counts(text, record)
    if args.followups:
        text = append_followups(text, Path(args.followups).read_text(encoding="utf-8"))
    if args.tick:
        text = tick(text, args.tick, args.hash, args.date if args.date is not None else TICK_DATE)
    changes, notes = [], []
    if args.close:
        text, changes, notes = close_issues(text, path, args.close, args.hash, args.date)
    path.write_text(text, encoding="utf-8")
    for change in changes:
        change.path.write_text(change.text, encoding="utf-8")
    print(f"record-merge: recorded in {path.name}" + (f"; ticked {args.tick}" if args.tick else "")
          + "".join(f"; {change.message}" for change in changes))
    for note in notes:
        print(f"record-merge: {note}")


if __name__ == "__main__":
    main()
