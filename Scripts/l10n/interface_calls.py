"""Reads the `InterfaceText.line` calls of Swift sources (FR39), for the converter, `l10n.py sync`, and the lint.

A converted call looks like this, its translator's note on the line above:

    // Translators: VoiceOver announcement as the next book starts. %@ is the book's title.
    InterfaceText.line("endOfBook.starting", "Starting: \\(title)")

This module finds each such call and reads its ID, its English as the catalog holds it (a literal's `%` doubled where the
literal holds interpolations, `\\(number: n)` as `%lld`, any other interpolation as `%@`), its note, and its place. It
refuses what it cannot read exactly (an ID or English that is not one plain literal) with a sentence that names the file and
line, and holds each ID to the pattern and the retired list (`problems_of`).

The app's actions in Shortcuts and Siri (FR128) are the one exception to the call: the system shows their lines while the app
does not run, so App Intents takes them in forms of its own. In `classify.ACTIONS_FOLDER`, and nowhere else, this module also
reads these, each under its note as any line is:

    LocalizedStringResource("common.whereAmI", defaultValue: "Where Am I?", table: "Intents")
    Summary("Open \\(\\.$book)", table: "Intents") // l10n: openBookIntent.summary
    phrases: ["Where am I in \\(.applicationName)"] // l10n: siri.whereAmI

App Intents looks the last two up by their own text, so their ID stands at the end of the line. action_tables.py writes the
tables that the system reads, from the same catalog.

Standard library only; the tools that use it run under Xcode's Python 3.9.
"""

from __future__ import annotations

import itertools
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, Iterable, List, Optional, Sequence, Set, Tuple

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import ids  # noqa: E402
from swiftscan import classify, scanner  # noqa: E402
from swiftscan.lexer import Literal, lex  # noqa: E402

# The table the catalog's strings live in, as Xcode's `.stringsdata` files name it.
TABLE = "Localizable"
# The tables that the system reads the actions' lines from, in each language's .lproj: one of our own, and the one that
# Apple names for the phrases said to Siri.
ACTIONS_TABLE, PHRASES_TABLE = "Intents", "AppShortcuts"
# The call, as written: `InterfaceText.line(`, with any spaces the code has around the dot.
_CALL = re.compile(r"\bInterfaceText\s*\.\s*line\s*\(")
# What must follow the English of an action's title, description, or summary.
_IN_ACTIONS_TABLE = re.compile(rf',\s*table:\s*"{ACTIONS_TABLE}"\s*\)')
# The end of a line that gives its phrase or summary an ID.
_ID_MARK = re.compile(r"//\s*l10n:\s*(\S+)\s*$")
# What an interpolation of a phrase or a summary holds, `.applicationName` or `\.$book`, with the name the system gives it.
_NAMED_VALUE = re.compile(r"\s*(?:\\\.\$|\.)(\w+)\s*")
# A placeholder of the catalog's text (`%@`, `%2$@`), or a doubled percent sign.
_PLACEHOLDER = re.compile(r"%%|%(?:([1-9][0-9]*)\$)?@")
# What an interpolation of a number looks like inside: `number: n`.
_NUMBER_LABEL = re.compile(r"\s*number\s*:")
# The words a file must hold for it to be worth reading.
_MARKER = "InterfaceText"
# The most characters a note may have. The goal is about 50 for each role of the line (FU07); the longest name three roles
# or five placeholders.
NOTE_LIMIT = 200
_WHITESPACE = " \t\r\n"


@dataclass
class Call:
    """One `InterfaceText.line` call of a source file, or one line of an action of the app."""

    file: str                     # the path the source was given under (relative to the repository root)
    line: int                     # the 1-based line of the English's literal, which the note sits above
    column: int                   # the 1-based UTF-8 byte column of that literal's first character, as Xcode counts
    id: Optional[str] = None      # the ID literal's text, None when the call's first argument is not a plain literal
    english: Optional[str] = None  # the English as the catalog holds it, None when it is not one plain literal
    note: str = ""                # the translator's note above the line, "" when there is none
    problems: List[str] = field(default_factory=list)  # what stops the call being read exactly
    table: str = TABLE            # where the line is looked up: in the app's own pack, or in a table of the actions'
    names: Optional[Tuple[str, ...]] = None  # of a line looked up by its own text, what each placeholder is called

    def as_in_table(self, text: str) -> str:
        """`text`, an action's line in English or in another language, as its table holds it: in a line looked up by its own
        text, each placeholder, counted in order or by its number, is `${name}`, and a percent sign stands alone."""
        if not self.names:
            return text
        names, positions = self.names, itertools.count(1)
        return _PLACEHOLDER.sub(lambda found: "%" if found.group() == "%%"
                                else "${%s}" % names[int(found.group(1) or next(positions)) - 1], text)

    def key(self) -> Optional[str]:
        """What the system looks an action's line up by, as Xcode writes it: the ID, or the line's own text."""
        return self.id if self.names is None or self.english is None else self.as_in_table(self.english)

    def where(self) -> str:
        """`file:line`, for a sentence about the call."""
        return f"{self.file}:{self.line}"


def english_of(text: str, literal: Literal) -> Optional[str]:
    """The English of a literal as the catalog holds it, from the source `text` it is in: the literal's own text with each `%`
    doubled when the literal holds interpolations, each `\\(number: n)` as `%lld`, any other interpolation as `%@`. None for
    a literal that cannot be read this way (a multi-line one, or a raw one)."""
    if literal.multiline or text[literal.start] != '"':
        return None
    out: List[str] = []
    holes = iter(literal.interps)
    for piece in literal.pieces:
        if piece is None:
            begin, end = next(holes)
            # The interpolation's code sits between the `\\(` and the `)` that closes it.
            out.append("%lld" if _NUMBER_LABEL.match(text, begin + 2, end - 1) else "%@")
        else:
            out.append(piece.replace("%", "%%") if literal.has_interp else piece)
    return "".join(out)


def _skip(text: str, position: int) -> int:
    """The offset of the first character at or after `position` that is neither whitespace nor part of a `//` comment (a
    wrapped call may carry its note between its parenthesis and its ID)."""
    while position < len(text):
        if text[position] in _WHITESPACE:
            position += 1
        elif text.startswith("//", position):
            newline = text.find("\n", position)
            position = len(text) if newline < 0 else newline
        else:
            break
    return position


def inside_comment_or_string(text: str, position: int, literals: Sequence[Literal]) -> bool:
    """Whether the offset is in a `//` comment (on its line, before it) or in the text of a string literal (an
    interpolation's code does not count as text), so that a mention of the call in prose is not taken for a call. (apple_lookups.py asks it too, for the names of Apple's lookups.)"""
    line_start = text.rfind("\n", 0, position) + 1
    if "//" in text[line_start:position]:
        return True
    for lit in literals:
        if lit.start < position < lit.end and not any(begin <= position < end for begin, end in lit.interps):
            return True
    return False


def find_calls(text: str, path: str) -> List[Call]:
    """Every `InterfaceText.line(` call of the source `text` (of the file `path`), in order. A call whose arguments cannot be
    read as one plain literal ID and one plain literal English gets `problems`; the engine's own declaration and prose that
    only mentions the call are not calls. In the actions' folder, the lines that App Intents takes are found too."""
    if _MARKER not in text and not path.startswith(classify.ACTIONS_FOLDER):
        return []
    literals = lex(text, path)
    by_start = {lit.start: lit for lit in literals}
    lines = text.split("\n")
    calls: List[Call] = []
    for match in _CALL.finditer(text):
        if inside_comment_or_string(text, match.start(), literals):
            continue
        calls.append(read_call(text, lines, path, match, by_start))
    calls += [read_action_line(text, lines, literals, index) for index, lit in enumerate(literals) if classify.is_action_line(lit)]
    return sorted(calls, key=lambda call: (call.line, call.column))


def read_action_line(text: str, lines: List[str], literals: Sequence[Literal], index: int) -> Call:
    """The line of an action whose English is the literal at `index`: a title or a description, whose ID is the literal before
    it, or a phrase or a summary, whose ID ends its line."""
    lit = literals[index]
    call = Call(lit.file, lit.line, column_of(text, lit), english=english_of(text, lit), note=classify.note_text(lines, lit.line),
                table=PHRASES_TABLE if lit.call == "AppShortcut" else ACTIONS_TABLE)
    if call.english is None:
        call.problems.append("the English is a multi-line or raw literal, which this tool does not read")
    if lit.call == "LocalizedStringResource":
        # apple_lookups.py refuses such a call in any other form, so the literal before the English is the ID.
        call.id = literals[index - 1].text
        if lit.has_interp or literals[index - 1].has_interp:
            call.problems.append("an action's title or description, and its ID, are fixed: neither can hold a value")
    else:
        mark = _ID_MARK.search(lit.line_text)
        values = [_NAMED_VALUE.fullmatch(text, begin + 2, end - 1) for begin, end in lit.interps]
        call.id, call.names = mark and mark.group(1), tuple(value.group(1) for value in values if value)
        if mark is None:
            call.problems.append("no `// l10n: <ID>` ends the line: App Intents looks it up by its text, so its ID stands there")
        if not all(values):
            call.problems.append("a phrase or a summary holds only `.applicationName` and the action's parameters (`\\.$book`)")
    if call.table == ACTIONS_TABLE and not _IN_ACTIONS_TABLE.match(text, _skip(text, lit.end)):
        call.problems.append(f"the English must be followed by `, table: \"{ACTIONS_TABLE}\")`, the table the build writes")
    return call


def column_of(text: str, literal: Literal) -> int:
    """The 1-based UTF-8 byte column of the literal's first character, as Xcode counts."""
    line_start = text.rfind("\n", 0, literal.start) + 1
    return len(text[line_start:literal.start].encode("utf-8")) + 1


def read_call(text: str, lines: List[str], path: str, match: "re.Match[str]", by_start: Dict[int, Literal]) -> Call:
    """The call that `match` found (its opening parenthesis ends the match): its ID, English, note, and place."""
    opening = match.end()
    line_of_call = text.count("\n", 0, match.start()) + 1
    call = Call(path, line_of_call, 0)
    id_literal = by_start.get(_skip(text, opening))
    if id_literal is None or id_literal.has_interp or id_literal.multiline or text[id_literal.start] != '"':
        call.problems.append("the ID is not one plain string literal")
    else:
        call.id = id_literal.text
    after_id = _skip(text, id_literal.end) if id_literal is not None else opening
    english_literal = by_start.get(_skip(text, after_id + 1)) if text[after_id:after_id + 1] == "," else None
    if english_literal is None:
        call.problems.append("the English is not one string literal given right after the ID")
        return call
    call.line = english_literal.line
    call.column = column_of(text, english_literal)
    call.english = english_of(text, english_literal)
    if call.english is None:
        call.problems.append("the English is a multi-line or raw literal, which this tool does not read")
    elif text[_skip(text, english_literal.end):][:1] not in (",", ")"):
        call.problems.append("the English is joined to something else; it must be one literal")
        call.english = None
    call.note = classify.note_text(lines, call.line)
    return call


def source_files(root: Path, only: Optional[Iterable[str]] = None) -> List[str]:
    """The Swift files under `root`'s TextMouth/ that mention the call, and those of the app's actions, as paths from `root`
    (or only those of `only`)."""
    names = [p.as_posix() for p in scanner.swift_files(root)] if only is None else list(only)
    found = []
    for name in names:
        try:
            if name.startswith(classify.ACTIONS_FOLDER) or _MARKER in (root / name).read_text(encoding="utf-8", errors="replace"):
                found.append(name)
        except OSError:
            continue
    return found


def calls_in_tree(root: Path, only: Optional[Iterable[str]] = None) -> Dict[str, List[Call]]:
    """{path: its calls} for each Swift file of `root`'s TextMouth/ that holds one (or only the files of `only`)."""
    found: Dict[str, List[Call]] = {}
    for name in source_files(root, only):
        calls = find_calls((root / name).read_text(encoding="utf-8", errors="replace"), name)
        if calls:
            found[name] = calls
    return found


def problems_of(root: Path, calls_by_file: Dict[str, List[Call]], retired: Set[str], notes: bool = True) -> List[str]:
    """The sentences that name what is wrong with the calls, each starting with `file:line`; none when every call is right.

    A call is right when it is one plain ID literal and one plain English literal; its ID is in the ID pattern and not
    retired; its note is above it, and short; and no other call is on its line. With `notes` false only the note's length is
    asked of these (the lint's scanner holds every localized call to the rest already). That one ID has one English text is `sync`'s check, which
    sees every call at once."""
    problems: List[str] = []
    for name, calls in sorted(calls_by_file.items()):
        per_line: Dict[int, int] = {}
        for call in calls:
            per_line[call.line] = per_line.get(call.line, 0) + 1
        for call in calls:
            problems += [f"{call.where()}: {problem}" for problem in call.problems]
            if call.id is None or call.english is None:
                continue
            problems += id_problems(call, retired)
            if notes and not call.note:
                problems.append(f"{call.where()}: no `{classify.NOTE_MARKER} ...` line directly above the call")
            if len(call.note) > NOTE_LIMIT:
                problems.append(f"{call.where()}: the note has {len(call.note)} characters, and at most {NOTE_LIMIT} are "
                                "allowed: name each role of the line in about 50, then each placeholder")
            if notes and per_line[call.line] > 1:
                problems.append(f"{call.where()}: another call is on this line, and a note belongs to one call")
    return problems


def id_problems(call: Call, retired: Set[str]) -> List[str]:
    """What is wrong with one readable call's ID: outside the pattern (or over the longest an ID may be), or retired."""
    assert call.id is not None and call.english is not None
    out: List[str] = []
    if not ids.ID_PATTERN.fullmatch(call.id) or len(call.id) > ids.MAX_ID_LENGTH:
        out.append(f"{call.where()}: the ID {call.id!r} is outside the pattern (two to four lower camel case segments, "
                   f"at most {ids.MAX_ID_LENGTH} characters)")
    if call.id in retired:
        out.append(f"{call.where()}: the ID {call.id!r} is retired and must not be used again")
    return out
