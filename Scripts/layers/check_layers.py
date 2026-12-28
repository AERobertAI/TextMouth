#!/usr/bin/env python3
"""check_layers.py: fails when a lower layer of TextMouth's code names a declaration of a higher one.

Usage: python3 -I -B Scripts/layers/check_layers.py [options]

The layers are folders of TextMouth/, listed from the bottom up in
Scripts/layers/layers.conf; the rest of TextMouth/ is the app, the top.
A Swift file in a layer may name the declarations of its own folder and of the
layers below it. It breaks the layering when it names a declaration that
exists only in a layer above it, in a peer layer (one listed on the same line
of the conf), or in the app. A layer folder that does not exist yet is an
empty layer, so the check runs on any tree. A layer may span several folders,
joined by `+` on its line (TextMouth/Parsers + TextMouth/Phone/Parsers): a file
in any of them is the layer's, and sees the others' declarations.

The check is a ratchet. Scripts/layers/baseline.json lists each violation of
the tree it was made from, by file and name. The check fails only on a
violation the baseline lacks, and it says which listed ones have gone;
--update-baseline then lowers the list, and never adds to it. A file that moved
keeps its listed violations (it is found by its name).

Each app's build is checked on its own, as project.yml compiles it: the Mac's
leaves out every folder named iOS (TextMouth/Platform/iOS, and a layer's own
iOS/ folder), the iPhone's every folder named macOS; and each leaves out the
branches of `#if os(macOS)`, `#if os(iOS)`, `#if canImport(AppKit)`, and
`#if canImport(UIKit)` that it does not compile. A violation of one build alone
says so.

How a name is found (lexically, as the FR76 research's dependency map finds it):
  * comments are removed and string contents blanked; a string's
    interpolations, \\(...), stay, since they are code;
  * a declaration is a top-level class, struct, enum, protocol, actor,
    typealias, func, let, or var that is not private or fileprivate;
  * a file names every identifier of its code that does not follow a dot
    (Outer.Inner and .member name members, not top-level declarations);
  * `extension X` names X, since a module cannot extend a type it cannot see;
  * a name the file declares itself, at any depth, is its own;
  * a member that an extension adds (func, var, or let, not private) is found
    where a layer's file names it after a dot (`value.x`), when the extension
    is in a higher layer, a peer layer, or the app, the extended type is one
    the layer sees (a system type, or one of its own or a lower layer), and no
    file the layer sees declares that name at any depth (TL43). The name is
    printed with its dot.
    A use must also be shaped as the member is: a property without a call, or
    a call whose first argument label is the function's, so that the system's
    `sorted(by:)` is not taken for an app's `sorted(byKey:)`;
Its blind spots:
  * members are matched by name and first label: a member that shares both with
    a member of a system type, or with a declaration the layer sees, passes; so
    do a call with a trailing closure alone, a function named without a call,
    and a use without a dot inside the layer's own extension of the type
    (implicit self);
  * names are matched, not resolved to types: a name declared both below and
    above counts as the lower one, and a local name that shares a top-level
    name counts as that declaration;
  * any other #if condition (DEBUG, swift(>=6), and the like) counts as compiled.

Options:
  --list               print every violation, listed in the baseline or not, each
                       with the line of its first use, and exit 0 (to measure a cut)
  --update-baseline    drop the baseline's entries that have gone, and write the
                       moved files' entries under their new paths; never adds one
  --rebuild-baseline   write every violation of the tree into the baseline: the
                       orchestrator's, after a move that leaves some on purpose
  --root DIR           the repository (default: the one this script is in)
  --conf FILE          the layers (default Scripts/layers/layers.conf, under --root)
  --baseline FILE      the baseline (default Scripts/layers/baseline.json, under --root)
  --selftest           check the script against fixtures in a temporary folder
  -h, --help           this text

Output, one fact per line, in plain words: a NEW line for each violation the
baseline lacks, a GONE line for each listed one that has gone, a count line,
and the last line PASSED or FAILED.
Exit status: 0 passed, 1 a new violation, 2 a usage or setup error (an
unreadable conf or baseline). Python 3's standard library only; it writes
nothing but the baseline, and that only when asked.
"""

import argparse
import contextlib
import io
import json
import os
import re
import sys
import tempfile
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Set, Tuple

# Running the script must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True

# The repository this script is in: Scripts/layers/check_layers.py.
DEFAULT_ROOT = Path(__file__).resolve().parent.parent.parent
DEFAULT_CONF = "Scripts/layers/layers.conf"
DEFAULT_BASELINE = "Scripts/layers/baseline.json"

# The app's source folder: what no layer holds is the app, the top layer.
APP_FOLDER = "TextMouth"

# The two builds, each with the folder name that only the other build compiles (project.yml's
# targets leave out Platform/iOS on the Mac and Platform/macOS on the iPhone), and its words in messages.
BUILDS = ("mac", "ios")
LEFT_OUT_FOLDER = {"mac": "iOS", "ios": "macOS"}
BUILD_WORDS = {"mac": "the Mac build only", "ios": "the iPhone build only"}

# What the baseline file says about itself, so a reader of the JSON knows what its list means.
BASELINE_ABOUT = ("Scripts/layers/check_layers.py: each violation of the layering in Scripts/layers/layers.conf, "
                  "by file and the name it borrows from a higher layer or the app. The check fails only on one "
                  "this list lacks. --update-baseline drops the entries that have gone and never adds one.")


# ---------------------------------------------------------------------------
# The lexer
# ---------------------------------------------------------------------------

# In code, the characters at which the lexer's state can change: a comment or a string may start, and inside
# an interpolation a parenthesis opens or closes it. In a string: an escape, a quote that may close it, a newline.
_CODE_STOP = re.compile(r'[/"#()]')
_STRING_STOP = re.compile(r'[\\"\n]')
# In a block comment: a nested opening, a closing, or a newline (the only thing a comment leaves behind).
_COMMENT_STOP = re.compile(r"/\*|\*/|\n")


def strip_swift(src: str) -> str:
    """Returns `src` with its comments removed and its string contents blanked, keeping every newline.

    This is the FR76 research's lexer (its dependency map, climodules-depmap.py), made faster by copying
    the runs of text between the characters that can change its state. A string's interpolations
    (`\\(...)`, or `\\#(...)` in a raw string with one `#`) stay, since they are code that names types
    and functions; nested block comments, multi-line strings, and raw strings are handled."""
    out: List[str] = []
    i, n = 0, len(src)
    # Each frame is ["code", depth], where depth counts the parentheses open inside an interpolation
    # (None at the top level), or ["string", hashes, multiline].
    stack: list = [["code", None]]
    while i < n:
        top = stack[-1]
        if top[0] == "code":
            match = _CODE_STOP.search(src, i)
            if match is None:
                out.append(src[i:])
                break
            if match.start() > i:
                out.append(src[i:match.start()])
                i = match.start()
            c = src[i]
            if c == "/":
                if src.startswith("//", i):
                    # A line comment: dropped up to its newline, which stays.
                    end = src.find("\n", i)
                    i = n if end < 0 else end
                elif src.startswith("/*", i):
                    # A block comment, which may nest: only its newlines stay.
                    depth, i = 1, i + 2
                    while i < n and depth:
                        found = _COMMENT_STOP.search(src, i)
                        if found is None:
                            i = n
                            break
                        token, i = found.group(0), found.end()
                        if token == "\n":
                            out.append("\n")
                        else:
                            depth += 1 if token == "/*" else -1
                else:
                    out.append(c)
                    i += 1
                continue
            if c in '#"':
                # A string opens with any number of #s (a raw string) and a quote; a # alone is code (#if).
                j, hashes = i, 0
                while j < n and src[j] == "#":
                    hashes, j = hashes + 1, j + 1
                if j < n and src[j] == '"':
                    multiline = src.startswith('"""', j)
                    out.append('"')
                    i = j + (3 if multiline else 1)
                    stack.append(["string", hashes, multiline])
                    continue
                out.append(c)
                i += 1
                continue
            # A parenthesis: inside an interpolation, the one that closes it at depth 0 goes back to the string.
            if top[1] is not None:
                if c == "(":
                    top[1] += 1
                elif top[1] == 0:
                    stack.pop()
                    out.append(")")
                    i += 1
                    continue
                else:
                    top[1] -= 1
            out.append(c)
            i += 1
            continue
        # Inside a string: its text is blanked, its newlines kept.
        hashes, multiline = top[1], top[2]
        match = _STRING_STOP.search(src, i)
        if match is None:
            out.append(" " * (n - i))
            break
        if match.start() > i:
            out.append(" " * (match.start() - i))
            i = match.start()
        c = src[i]
        if c == "\n":
            out.append("\n")
            i += 1
            continue
        if c == "\\":
            if src.startswith("#" * hashes, i + 1):
                k = i + 1 + hashes
                if k < n and src[k] == "(":
                    # An interpolation: its contents are code until its closing parenthesis.
                    out.append(" " * (k - i))
                    out.append("(")
                    i = k + 1
                    stack.append(["code", 0])
                    continue
                # Any other escape: blanked with the character it escapes (a newline stays one).
                out.append(" " * (k - i))
                if k < n:
                    out.append("\n" if src[k] == "\n" else " ")
                i = k + 1
                continue
            # In a raw string a backslash without its #s is a plain character.
            out.append(" ")
            i += 1
            continue
        closing = ('"""' if multiline else '"') + "#" * hashes
        if src.startswith(closing, i):
            out.append('"')
            i += len(closing)
            stack.pop()
            continue
        out.append(" ")
        i += 1
    return "".join(out)


# ---------------------------------------------------------------------------
# Conditional compilation
# ---------------------------------------------------------------------------

_DIRECTIVE = re.compile(r"^\s*#(if|elseif|else|endif)\b(.*)$")
# The tokens of a #if condition: operators, parentheses, a call such as os(iOS) or swift(>=6.0), or a word.
_CONDITION_TOKEN = re.compile(r"&&|\|\||!|\(|\)|[A-Za-z_]\w*\s*\([^()]*\)|[A-Za-z_]\w*|\S")
_CALL = re.compile(r"^([A-Za-z_]\w*)\s*\(\s*([^()]*?)\s*\)$")


def _atom_value(token: str, build: str) -> Optional[bool]:
    """The value of one #if atom in `build`: True or False when the check knows it, None when it does not."""
    if token == "true":
        return True
    if token == "false":
        return False
    call = _CALL.match(token)
    if not call:
        return None  # DEBUG and any other flag: unknown, so compiled
    function, argument = call.groups()
    if function == "os":
        # TextMouth builds for macOS and iOS only: every other system is false in both builds.
        return argument == {"mac": "macOS", "ios": "iOS"}[build]
    if function == "canImport" and argument in ("AppKit", "UIKit"):
        return argument == {"mac": "AppKit", "ios": "UIKit"}[build]
    if function == "targetEnvironment" and argument == "macCatalyst":
        return False
    return None


def evaluate_condition(condition: str, build: str) -> Optional[bool]:
    """A #if condition's value in `build`, in three values: True, False, or None when unknown.

    It reads `!`, `&&`, `||`, and parentheses over the atoms _atom_value knows; a condition it cannot read
    is unknown, and an unknown branch counts as compiled."""
    tokens = _CONDITION_TOKEN.findall(condition)
    position = 0

    def peek() -> Optional[str]:
        return tokens[position] if position < len(tokens) else None

    def take() -> Optional[str]:
        nonlocal position
        token = peek()
        position += 1
        return token

    def disjunction() -> Optional[bool]:
        value = conjunction()
        while peek() == "||":
            take()
            right = conjunction()
            value = True if (value is True or right is True) else (False if value is False and right is False else None)
        return value

    def conjunction() -> Optional[bool]:
        value = negation()
        while peek() == "&&":
            take()
            right = negation()
            value = False if (value is False or right is False) else (True if value is True and right is True else None)
        return value

    def negation() -> Optional[bool]:
        if peek() == "!":
            take()
            value = negation()
            return None if value is None else not value
        if peek() == "(":
            take()
            value = disjunction()
            if take() != ")":
                raise ValueError("unbalanced parentheses")
            return value
        token = take()
        if token is None or token in ("&&", "||", ")"):
            raise ValueError("a missing operand")
        return _atom_value(token, build)

    try:
        value = disjunction()
    except ValueError:
        return None
    return value if position == len(tokens) else None


def compiled_text(code: str, build: str) -> str:
    """`code` (already stripped of comments and strings) as `build` compiles it: the lines of each #if branch
    the build leaves out are blanked, and so are the directives, so line numbers stay."""
    lines = code.split("\n")
    # Each frame is [whether the enclosing code is compiled, whether a branch of this #if was taken:
    # "no", "maybe" (an unknown branch came first), or "yes"].
    frames: List[list] = []
    active = True
    for index, line in enumerate(lines):
        directive = _DIRECTIVE.match(line)
        if not directive:
            if not active:
                lines[index] = ""
            continue
        word, condition = directive.groups()
        if word == "if":
            value = evaluate_condition(condition, build)
            frames.append([active, {True: "yes", None: "maybe", False: "no"}[value]])
            active = active and value is not False
        elif word == "elseif" and frames:
            parent, taken = frames[-1]
            value = evaluate_condition(condition, build)
            active = parent and taken != "yes" and value is not False
            if taken != "yes" and value is not False:
                frames[-1][1] = "yes" if value is True else "maybe"
        elif word == "else" and frames:
            parent, taken = frames[-1]
            active = parent and taken != "yes"
            frames[-1][1] = "yes"
        elif word == "endif" and frames:
            active = frames.pop()[0]
        lines[index] = ""
    return "\n".join(lines)


# ---------------------------------------------------------------------------
# Declarations and names
# ---------------------------------------------------------------------------

_IDENTIFIER = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")
_MODIFIERS = (
    r"(?:(?:public|internal|private|fileprivate|package|open|final|nonisolated(?:\(unsafe\))?|"
    r"indirect|static|override|convenience|required|mutating|nonmutating|lazy|weak|unowned|"
    r"dynamic|optional|prefix|postfix|infix|borrowing|consuming|isolated|distributed)\s+)*"
)
_ATTRIBUTES = r"(?:@[A-Za-z_][\w.]*(?:\([^)]*\))?\s+)*"
# A declaration at the start of a line, as the research's map reads one.
_DECLARATION = re.compile(
    r"^\s*" + _ATTRIBUTES + r"(?P<mods>" + _MODIFIERS + r")"
    r"(?P<kind>class|struct|enum|protocol|actor|typealias|extension|func|let|var)\s+"
    r"(?P<name>[A-Za-z_]\w*)")
# Any name the file declares at any depth: a type, a function, or a constant or variable.
_OWN_NAME = re.compile(r"\b(?:class|struct|enum|protocol|actor|typealias|func|let|var)\s+([A-Za-z_]\w*)")


# A name after a dot: a member, and what follows it (a call's parenthesis and first label, or a
# trailing closure's brace).
_DOTTED = re.compile(r"\.([A-Za-z_]\w*)(?:\s*(\()\s*(?:(\))|([A-Za-z_]\w*)\s*:)?|\s*(\{))?")
# A function's first parameter, after its name and any generics: none, or its external label.
_FIRST_PARAMETER = re.compile(r"\s*(?:<[^()]*>)?\s*\(\s*(?:(\))|([A-Za-z_]\w*))")
# The type an extension extends, the dots of a nested type kept.
_EXTENDED = re.compile(r"^\s*" + _ATTRIBUTES + r"(?P<mods>" + _MODIFIERS + r")extension\s+(?P<type>[A-Za-z_][\w.]*)")
# Modifiers that keep a declaration inside its file.
_HIDDEN = frozenset({"private", "fileprivate"})
# The kinds of declaration that give a type its name.
_TYPE_KINDS = frozenset({"class", "struct", "enum", "protocol", "actor", "typealias"})


@dataclass
class BuildView:
    """What one build sees of one file: the names it declares for other files, its own names, the
    names it uses with the line of each one's first use, and the same for members."""
    exports: Set[str] = field(default_factory=set)
    own: Set[str] = field(default_factory=set)
    uses: Dict[str, int] = field(default_factory=dict)
    # The types declared at the top level, for any access.
    types: Set[str] = field(default_factory=set)
    # (member, shape, extended type) of each member an extension adds for other files (_shape).
    members: Set[Tuple[str, str, str]] = field(default_factory=set)
    # Each (name, shape) used after a dot, with the line of its first use.
    dotted: Dict[Tuple[str, str], int] = field(default_factory=dict)


def _member_in(text: str, extended: str, view: BuildView) -> None:
    """Records in `view` the member that `text` (a declaration's line and the next, inside
    `extension <extended>`) declares, if it is one another file may name, with its shape: "" for a
    property, "()" for a function without parameters, "_" for one whose first is unlabeled, else
    the first label."""
    declared = _DECLARATION.match(text)
    if not declared or declared.group("kind") not in ("func", "var", "let") \
            or _HIDDEN.intersection(declared.group("mods").split()):
        return
    shape = ""
    if declared.group("kind") == "func":
        first = _FIRST_PARAMETER.match(text, declared.end())
        if not first:
            return
        shape = "()" if first.group(1) else first.group(2)
    view.members.add((declared.group("name"), shape, extended))


def _use_shape(found: re.Match) -> str:
    """The shape a use (a match of _DOTTED) asks of its member, as _member_in names one; "{" for a
    trailing closure alone, which no member has."""
    _name, call, empty, label, closure = found.groups()
    if closure:
        return "{"
    if not call:
        return ""
    return "()" if empty else label or "_"


def read_view(code: str) -> BuildView:
    """Reads one build's compiled text of a file: its top-level declarations (at brace depth 0) that are not
    private, every name it declares at any depth, each identifier with its first line (after a dot apart),
    and the members its extensions add."""
    view = BuildView()
    lines = code.split("\n")
    depth = 0
    # The extended type while its braces are open (None elsewhere, and for a private extension).
    extension, opened = None, False
    for number, line in enumerate(lines, 1):
        following = lines[number] if number < len(lines) else ""
        if depth == 0:
            found = _EXTENDED.match(line)
            if found:
                hidden = _HIDDEN.intersection(found.group("mods").split())
                extension, opened = None if hidden else found.group("type"), False
                if extension and "{" in line:
                    _member_in(line.split("{", 1)[1] + "\n" + following, extension, view)
        elif depth == 1 and extension:
            _member_in(line + "\n" + following, extension, view)
        if depth == 0:
            declared = _DECLARATION.match(line)
            # An extension's name is the extended type's, so it is a use (an extension of the app's type borrows
            # that type), not one of the file's own names.
            if declared and declared.group("kind") != "extension":
                modifiers = declared.group("mods").split()
                name = declared.group("name")
                view.own.add(name)
                if declared.group("kind") in _TYPE_KINDS:
                    view.types.add(name)
                if not _HIDDEN.intersection(modifiers):
                    view.exports.add(name)
        for own in _OWN_NAME.findall(line):
            view.own.add(own)
        for found in _IDENTIFIER.finditer(line):
            start = found.start()
            if start > 0 and line[start - 1] == ".":
                continue  # a member (.member) or a nested type (Outer.Inner)
            view.uses.setdefault(found.group(0), number)
        depth = max(0, depth + line.count("{") - line.count("}"))
        opened = opened or depth > 0
        if opened and depth == 0:
            extension = None
    # The uses after a dot, read over the whole text, since a call's first label may be on the next line.
    number, counted = 1, 0
    for found in _DOTTED.finditer(code):
        number += code.count("\n", counted, found.start())
        counted = found.start()
        view.dotted.setdefault((found.group(1), _use_shape(found)), number)
    return view


# ---------------------------------------------------------------------------
# The layers
# ---------------------------------------------------------------------------

class SetupError(Exception):
    """A problem with the conf, the baseline, or the command line; the message says where."""


@dataclass(frozen=True)
class Layer:
    """One layer of the conf: its folders (one, or several joined by `+`) and the conf line it is on (0 is the
    bottom)."""
    folders: Tuple[str, ...]
    level: int

    @property
    def folder(self) -> str:
        """The layer's first folder, which names it (Scripts/ios/typecheck.py names the layer's module after it)."""
        return self.folders[0]

    @property
    def label(self) -> str:
        """The layer as its conf line writes it, for the messages: its folders joined by ` + `."""
        return " + ".join(self.folders)


def read_conf(path: Path) -> List[Layer]:
    """Reads the layers.conf file at `path` (see parse_conf)."""
    try:
        text = path.read_text(encoding="utf-8")
    except OSError as error:
        raise SetupError(f"cannot read the layers {path}: {error}")
    return parse_conf(text, path)


def parse_conf(text: str, path) -> List[Layer]:
    """The layers of a layers.conf's `text`: one level to a line, from the bottom up; a line may hold several layers,
    separated by spaces, which are peers, and a layer may span several folders joined by `+`. `#` starts a comment.
    Each folder must be under TextMouth/ and listed once; `path`, the file's name, is for the messages.
    Scripts/ios/typecheck.py reads a commit's conf with it too."""
    layers: List[Layer] = []
    listed: Set[str] = set()
    level = 0
    for number, raw in enumerate(text.splitlines(), 1):
        groups = joined_folders(raw.split("#", 1)[0], f"{path}:{number}")
        if not groups:
            continue
        for group in groups:
            folders = tuple(folder.rstrip("/") for folder in group)
            for folder in folders:
                if not folder.startswith(APP_FOLDER + "/") or ".." in folder.split("/"):
                    raise SetupError(f"{path}:{number}: {folder} is not a folder under {APP_FOLDER}/")
                if folder in listed:
                    raise SetupError(f"{path}:{number}: {folder} is listed twice")
                listed.add(folder)
            layers.append(Layer(folders, level))
        level += 1
    return layers


def joined_folders(line: str, where: str) -> List[List[str]]:
    """The layers of one conf line, each as its folders: the words of `line`, where a `+` (alone or touching its
    folders) joins the folders on either side into one layer. `where` (file:line) is for the messages."""
    groups: List[List[str]] = []
    joining = False
    for word in re.findall(r"\+|[^\s+]+", line):
        if word == "+":
            if not groups or joining:
                raise SetupError(f"{where}: a + must stand between two folders")
            joining = True
        elif joining:
            groups[-1].append(word)
            joining = False
        else:
            groups.append([word])
    if joining:
        raise SetupError(f"{where}: a + must stand between two folders")
    return groups


def layer_of(relative: str, layers: Sequence[Layer]) -> Optional[Layer]:
    """The layer a file is in: the one with the longest listed folder that holds it, or None for the app."""
    holding = [(len(folder), layer) for layer in layers for folder in layer.folders
               if relative.startswith(folder + "/")]
    return max(holding, key=lambda pair: pair[0])[1] if holding else None


def in_build(relative: str, build: str) -> bool:
    """Whether `build` compiles the file: never one inside a folder named for the other platform."""
    return f"/{LEFT_OUT_FOLDER[build]}/" not in "/" + relative


@dataclass
class SourceFile:
    """A Swift file of TextMouth/: its path from the root, its layer (None for the app), and each build's view."""
    path: str
    layer: Optional[Layer]
    views: Dict[str, BuildView]


def load_sources(root: Path, layers: Sequence[Layer]) -> List[SourceFile]:
    """Reads and lexes every Swift file under TextMouth/, in path order, once for each build that compiles it."""
    sources = []
    base = root / APP_FOLDER
    for folder, subfolders, names in os.walk(base):
        subfolders.sort()
        for name in sorted(names):
            if not name.endswith(".swift"):
                continue
            full = Path(folder) / name
            relative = full.relative_to(root).as_posix()
            code = strip_swift(full.read_text(encoding="utf-8", errors="replace"))
            views = {build: read_view(compiled_text(code, build)) for build in BUILDS if in_build(relative, build)}
            sources.append(SourceFile(relative, layer_of(relative, layers), views))
    return sources


@dataclass
class Violation:
    """A layer's file naming a declaration it cannot see: the file, the name, the line of its first use, the
    builds it happens in, and where the name is declared."""
    path: str
    name: str
    line: int
    builds: Set[str]
    owners: List[str]

    def describe(self, layers: Sequence[Layer], sources_by_path: Dict[str, "SourceFile"]) -> str:
        """`path:line: Name, declared in <where>`, with the build when only one has it."""
        owner = self.owners[0]
        where = sources_by_path[owner].layer
        mine = sources_by_path[self.path].layer
        if where is None:
            place = f"the app ({owner})"
        elif mine is not None and where.level == mine.level:
            place = f"the peer layer {where.label} ({owner})"
        else:
            place = f"the higher layer {where.label} ({owner})"
        more = f" and {len(self.owners) - 1} more files" if len(self.owners) > 1 else ""
        only = f" ({BUILD_WORDS[next(iter(self.builds))]})" if len(self.builds) == 1 else ""
        return f"{self.path}:{self.line}: {self.name}, declared in {place}{more}{only}"


def find_violations(sources: Sequence[SourceFile]) -> List[Violation]:
    """Every name a layer's file uses that only a higher layer, a peer layer, or the app declares, in either
    build, sorted by file and name."""
    found: Dict[Tuple[str, str], Violation] = {}

    def visible(other: SourceFile, mine: Layer) -> bool:
        """Whether a file of the layer `mine` sees what `other` declares: its own folder's, or a lower layer's."""
        return other.layer is not None and (other.layer.level < mine.level or other.layer == mine)

    def add(source: SourceFile, name: str, line: int, build: str, declaring) -> None:
        """Records that `source` borrows `name` from `declaring` in `build`."""
        key = (source.path, name)
        paths = sorted(other.path for other in declaring)
        if key in found:
            found[key].builds.add(build)
            found[key].line = min(found[key].line, line)
            found[key].owners = sorted(set(found[key].owners) | set(paths))
        else:
            found[key] = Violation(source.path, name, line, {build}, paths)

    for build in BUILDS:
        # The files that declare each top-level name in this build.
        owners: Dict[str, List[SourceFile]] = defaultdict(list)
        # ... that declare each name at any depth, each type, and each member an extension adds.
        declarers: Dict[str, List[SourceFile]] = defaultdict(list)
        types: Dict[str, List[SourceFile]] = defaultdict(list)
        members: Dict[Tuple[str, str], List[Tuple[SourceFile, str]]] = defaultdict(list)
        for source in sources:
            if build in source.views:
                view = source.views[build]
                for name in view.exports:
                    owners[name].append(source)
                for name in view.own:
                    declarers[name].append(source)
                for name in view.types:
                    types[name].append(source)
                for name, shape, extended in view.members:
                    members[(name, shape)].append((source, extended))
        for source in sources:
            mine = source.layer
            if mine is None or build not in source.views:
                continue  # the app may name anything
            view = source.views[build]
            for name, line in view.uses.items():
                declaring = owners.get(name)
                if not declaring or name in view.own:
                    continue  # the system's, a member, or the file's own
                if any(visible(other, mine) for other in declaring):
                    continue  # declared in its own folder or a layer below: visible
                add(source, name, line, build, declaring)
            for (name, shape), line in view.dotted.items():
                if (name, shape) not in members or name in view.own \
                        or any(visible(other, mine) for other in declarers[name]):
                    continue
                # The extensions that add it to a type this file can hold a value of.
                adding = {other.path: other for other, extended in members[(name, shape)]
                          if not types.get(extended.split(".")[0])
                          or any(visible(owner, mine) for owner in types[extended.split(".")[0]])}
                if adding:
                    add(source, "." + name, line, build, adding.values())
    return [found[key] for key in sorted(found)]


# ---------------------------------------------------------------------------
# The baseline
# ---------------------------------------------------------------------------

def read_baseline(path: Path) -> Dict[str, List[str]]:
    """The baseline's violations, {file: [names]}; a missing file is an empty baseline."""
    if not path.exists():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        listed = data["violations"]
        if not isinstance(listed, dict) or not all(
                isinstance(names, list) and all(isinstance(n, str) for n in names) for names in listed.values()):
            raise ValueError("violations is not a map of files to lists of names")
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise SetupError(f"cannot read the baseline {path}: {error}")
    return {file: sorted(set(names)) for file, names in listed.items()}


def write_baseline(path: Path, violations: Dict[str, Sequence[str]]) -> None:
    """Writes the baseline, files and names sorted, one name to a line, so that branches merge it line by line."""
    listed = {file: sorted(set(names)) for file, names in sorted(violations.items()) if names}
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({"about": BASELINE_ABOUT, "violations": listed}, indent=2) + "\n", encoding="utf-8")


def match_baseline(violations: Sequence[Violation], baseline: Dict[str, List[str]], existing: Set[str]
                   ) -> Tuple[List[Violation], Dict[Tuple[str, str], str], List[Tuple[str, str]]]:
    """Splits the violations into new ones and listed ones, and finds the listed ones that have gone.

    A violation is listed when the baseline has its file and name, or, for a file that moved, when the
    baseline has the name under a path that no longer exists and that ends in the same file name.
    Returns (the new violations, {(path, name) of each listed violation: the baseline path it matched},
    the gone (baseline path, name) pairs)."""
    moved_from: Dict[str, List[str]] = defaultdict(list)
    for listed_path in baseline:
        if listed_path not in existing:
            moved_from[os.path.basename(listed_path)].append(listed_path)
    new: List[Violation] = []
    matched: Dict[Tuple[str, str], str] = {}
    for violation in violations:
        candidates = [violation.path] + moved_from.get(os.path.basename(violation.path), [])
        hit = next((c for c in candidates if violation.name in baseline.get(c, ())), None)
        if hit is None:
            new.append(violation)
        else:
            matched[(violation.path, violation.name)] = hit
    used = {(listed_path, name) for (_, name), listed_path in matched.items()}
    gone = [(listed_path, name) for listed_path, names in sorted(baseline.items()) for name in names
            if (listed_path, name) not in used]
    return new, matched, gone


# ---------------------------------------------------------------------------
# The command
# ---------------------------------------------------------------------------

def count_line(sources: Sequence[SourceFile], layers: Sequence[Layer], violations: Sequence[Violation],
               new: Sequence[Violation], gone: Sequence[Tuple[str, str]]) -> str:
    """One line: the files checked in each layer, the violations, how many are new, and how many have gone."""
    per_layer = []
    for layer in layers:
        files = sum(1 for source in sources if source.layer == layer)
        per_layer.append(f"{layer.label} {files}" if files else f"{layer.label} 0 (no files yet)")
    return (f"layers: files checked: {', '.join(per_layer)}; {len(violations)} violations, "
            f"{len(violations) - len(new)} in the baseline, {len(new)} new; {len(gone)} gone from the baseline")


def run(root: Path, conf: Path, baseline_path: Path, mode: str = "check") -> Tuple[int, List[str]]:
    """Runs the check on `root` and returns (the exit status, the lines to print). `mode` is "check", "list",
    "update" (lower the baseline), or "rebuild" (write it from the tree)."""
    layers = read_conf(conf)
    sources = load_sources(root, layers)
    by_path = {source.path: source for source in sources}
    violations = find_violations(sources)
    if mode == "rebuild":
        listed: Dict[str, List[str]] = defaultdict(list)
        for violation in violations:
            listed[violation.path].append(violation.name)
        write_baseline(baseline_path, listed)
        # The path as the repository names it, so the line holds no folder of this Mac.
        shown = os.path.relpath(baseline_path, root) if baseline_path.resolve().is_relative_to(root) else baseline_path
        return 0, [f"layers: wrote {len(violations)} violations in {len(listed)} files to {shown}", "PASSED"]
    baseline = read_baseline(baseline_path)
    new, matched, gone = match_baseline(violations, baseline, set(by_path))
    lines: List[str] = []
    if mode == "list":
        lines += [violation.describe(layers, by_path) for violation in violations]
        lines.append(count_line(sources, layers, violations, new, gone))
        return 0, lines
    lines += [f"NEW {violation.describe(layers, by_path)}" for violation in new]
    hint = "make lint-layers LAYERS_ARGS=--update-baseline lowers the baseline"
    lines += [f"GONE {listed_path}: {name} is no longer borrowed from above ({hint})" for listed_path, name in gone]
    if mode == "update":
        # Only what is still there stays, under the file's present path; nothing new is added.
        kept: Dict[str, List[str]] = defaultdict(list)
        for (path, name) in matched:
            kept[path].append(name)
        write_baseline(baseline_path, kept)
        lines.append(f"layers: the baseline now lists {len(matched)} violations "
                     f"({len(gone)} dropped; new ones are never added)")
    lines.append(count_line(sources, layers, violations, new, gone))
    if new:
        lines.append(f"Each NEW line is a layer's file naming what only a higher layer or the app declares "
                     f"({conf.name}): move the declaration down, or put a protocol in front of it.")
    lines.append("FAILED" if new else "PASSED")
    return (1 if new else 0), lines


def main(argv: Sequence[str]) -> int:
    """Parses the command line, runs the check or the self-test, and prints the result."""
    parser = argparse.ArgumentParser(prog="check_layers.py", add_help=False)
    parser.add_argument("-h", "--help", action="store_true")
    parser.add_argument("--list", action="store_true")
    parser.add_argument("--update-baseline", action="store_true")
    parser.add_argument("--rebuild-baseline", action="store_true")
    parser.add_argument("--root")
    parser.add_argument("--conf")
    parser.add_argument("--baseline")
    parser.add_argument("--selftest", action="store_true")
    try:
        args = parser.parse_args(argv)
    except SystemExit:
        return 2
    if args.help:
        print(__doc__)
        return 0
    if args.selftest:
        return selftest()
    if sum([args.list, args.update_baseline, args.rebuild_baseline]) > 1:
        print("check_layers.py: --list, --update-baseline, and --rebuild-baseline go one at a time", file=sys.stderr)
        return 2
    root = Path(args.root).resolve() if args.root else DEFAULT_ROOT
    conf = Path(args.conf) if args.conf else root / DEFAULT_CONF
    baseline = Path(args.baseline) if args.baseline else root / DEFAULT_BASELINE
    mode = "list" if args.list else "update" if args.update_baseline else "rebuild" if args.rebuild_baseline else "check"
    try:
        status, lines = run(root, conf, baseline, mode)
    except SetupError as error:
        print(f"check_layers.py: {error}", file=sys.stderr)
        return 2
    print("\n".join(lines))
    return status


# ---------------------------------------------------------------------------
# The self-test
# ---------------------------------------------------------------------------

# The fixture tree: a file's path and its Swift. Each comment says what the check must make of the line.
SELFTEST_FILES = {
    "TextMouth/Base/BaseLog.swift": (
        "// Book in a comment is no name, nor is \"Book\" in a string.\n"
        "public struct BaseLog {\n"
        "    let text = \"Book and ParserThing in a string\"\n"
        "    func note() -> String { \"\\(ParserThing.self)\" }   // an interpolation is code: a violation\n"
        "}\n"),
    "TextMouth/Parsers/ParserThing.swift": (
        "struct ParserThing {\n"
        "    let log = BaseLog()          // a lower layer: fine\n"
        "    let book: Book? = nil        // the app: a violation\n"
        "    let shared = Shared()        // declared in Parsers and in the app: fine\n"
        "    let inner = Outer.Inner()    // Inner follows a dot: a member, not the app's Inner\n"
        "    let member = Kind.member     // .member is a member\n"
        "    struct Library {}            // its own nested type, though the app has a Library\n"
        "    let library = Library()\n"
        "}\n"
        "private struct Settings {}       // its own private type, though the app has a Settings\n"
        "let settings = Settings()\n"),
    "TextMouth/Export/Writer.swift": (
        "struct Writer {\n"
        "    let top = count.clampedPlus(1)     // the app's extension of Int: a violation\n"
        "    let below = log.lowerOnly          // a lower layer's extension: fine\n"
        "    let app = thing.appOnly            // added to the app's type, which Export cannot hold: fine\n"
        "    let shown = text.isHollow          // added to the system's String: a violation\n"
        "    let both = text.sharedName         // the layer below declares that name too: fine\n"
        "    let secret = count.hiddenPlus(1)   // the extension is private: fine\n"
        "    let own = names.sorted(by: <)      // the app adds sorted(byKey:) only: fine\n"
        "    let keyed = names.sorted(\n"
        "        byKey: key)                    // that one, over two lines: a violation\n"
        "    let shape = count.sizeOnly()       // the app's is a property: fine\n"
        "}\n"),
    "TextMouth/Base/Lower.swift": "extension Int { var lowerOnly: Int { 0 } }\nstruct Holder { let sharedName = 1 }\n",
    "TextMouth/ViewModels/AppExtensions.swift": (
        "extension Int {\n"
        "    func clampedPlus(_ other: Int) -> Int { self + other }\n"
        "    private func hiddenPlus(_ other: Int) -> Int { other }\n"
        "}\n"
        "private extension Int { func hiddenPlus2() {} }\n"
        "extension String { var isHollow: Bool { isEmpty } }\n"
        "extension String { var sharedName: Int { 0 } }\n"
        "extension Sequence {\n"
        "    func sorted(byKey key: Int) -> [Element] { [] }\n"
        "}\n"
        "extension Int { var sizeOnly: Int { 0 } }\n"
        "extension Book { var appOnly: Int { 0 } }\n"),
    "TextMouth/Parsers/Shared.swift": "struct Shared {}\nstruct Outer { struct Inner {} }\nenum Kind { case member }\n",
    "TextMouth/Parsers/UsesHidden.swift": "let hidden = Hidden()   // the app's Hidden is private: no declaration\n",
    "TextMouth/Parsers/Extends.swift": (
        "private extension Book { var pages: Int { 0 } }    // the app's type: extending it borrows it\n"
        "extension Shared: Equatable {}                     // declared in Parsers too: fine\n"
        "extension String { var isBlank: Bool { isEmpty } } // the system's: fine\n"),
    "TextMouth/Parsers/Strings.swift": (
        "let raw = #\"Book is text here, \\(Book.self) too\"#\n"
        "let rawInterpolated = #\"\\#(MacOnly.self)\"#   // a raw string's interpolation: code\n"
        "let multi = \"\"\"\n"
        "    Book in a multi-line string, \"quoted\"\n"
        "    \"\"\"\n"
        "/* a block comment /* nested */ Book */\n"),
    "TextMouth/Parsers/PlatformUser.swift": (
        "#if os(iOS)\n"
        "let a = PhoneOnly()     // the iPhone build only\n"
        "#else\n"
        "let b = MacOnly()       // the Mac build only\n"
        "#endif\n"
        "#if os(macOS)\n"
        "let c = BothStandIn()   // the Mac build only, though the iPhone has a BothStandIn too\n"
        "#endif\n"
        "#if DEBUG\n"
        "let d = Book()          // an unknown condition counts as compiled: both builds\n"
        "#endif\n"
        "#if canImport(UIKit) && !os(macOS)\n"
        "let e = PhoneOnly2()    // the iPhone build only\n"
        "#elseif os(macOS)\n"
        "let f = MacOnly2()      // the Mac build only\n"
        "#endif\n"),
    "TextMouth/Parsers/iOS/ParserPhone.swift": "struct ParserPhone { let x = PhoneOnly() }   // an iOS folder: iPhone only\n",
    "TextMouth/Feeds/FeedThing.swift": (
        "struct FeedThing {\n"
        "    let search = SearchThing()   // a peer layer: a violation\n"
        "    let parser = ParserThing()   // a lower layer: fine\n"
        "}\n"),
    "TextMouth/Search/SearchThing.swift": "struct SearchThing {}\n",
    "TextMouth/Models/Book.swift": (
        "struct Book {}\nstruct Shared {}\nstruct Inner {}\nstruct Library {}\nstruct Settings {}\n"
        "private struct Hidden {}\n"
        "struct AppUser { let p = ParserThing(); let f = FeedThing() }   // the app may name anything\n"),
    "TextMouth/Platform/iOS/PhoneOnly.swift": "struct PhoneOnly {}\nstruct BothStandIn {}\nstruct PhoneOnly2 {}\n",
    "TextMouth/Platform/macOS/MacOnly.swift": "struct MacOnly {}\nstruct BothStandIn {}\nstruct MacOnly2 {}\n",
    # Folders outside TextMouth/Parsers that SELFTEST_JOINED_CONF joins to its layer (the app's in SELFTEST_CONF).
    "TextMouth/Parsers/UsesJoined.swift": (
        "let refusal = PhoneRefusal()   // the app's, or the layer's own when its folder is joined\n"
        "#if os(iOS)\n"
        "let standIn = XMLStandIn()     // the iPhone build only\n"
        "#endif\n"),
    "TextMouth/Phone/Parsers/PhoneRefusal.swift": (
        "struct PhoneRefusal { let book: Book? = nil }   // joined: the layer's file naming the app, a violation\n"),
    "TextMouth/Platform/iOS/Parsers/XMLStandIn.swift": "struct XMLStandIn { let log = BaseLog() }   // iPhone only\n",
}
SELFTEST_CONF = (
    "# The fixture's layers, from the bottom up.\n"
    "TextMouth/Base\n"
    "TextMouth/Archives      # no folder yet: an empty layer\n"
    "TextMouth/Parsers\n"
    "TextMouth/Feeds TextMouth/Search TextMouth/Export\n")
# What the check must find in the fixture: (file, name) -> the builds.
SELFTEST_EXPECTED = {
    ("TextMouth/Base/BaseLog.swift", "ParserThing"): {"mac", "ios"},
    ("TextMouth/Export/Writer.swift", ".clampedPlus"): {"mac", "ios"},
    ("TextMouth/Export/Writer.swift", ".isHollow"): {"mac", "ios"},
    ("TextMouth/Export/Writer.swift", ".sorted"): {"mac", "ios"},
    ("TextMouth/Feeds/FeedThing.swift", "SearchThing"): {"mac", "ios"},
    ("TextMouth/Parsers/Extends.swift", "Book"): {"mac", "ios"},
    ("TextMouth/Parsers/ParserThing.swift", "Book"): {"mac", "ios"},
    ("TextMouth/Parsers/PlatformUser.swift", "BothStandIn"): {"mac"},
    ("TextMouth/Parsers/PlatformUser.swift", "Book"): {"mac", "ios"},
    ("TextMouth/Parsers/PlatformUser.swift", "MacOnly"): {"mac"},
    ("TextMouth/Parsers/PlatformUser.swift", "MacOnly2"): {"mac"},
    ("TextMouth/Parsers/PlatformUser.swift", "PhoneOnly"): {"ios"},
    ("TextMouth/Parsers/PlatformUser.swift", "PhoneOnly2"): {"ios"},
    ("TextMouth/Parsers/Strings.swift", "MacOnly"): {"mac"},
    ("TextMouth/Parsers/iOS/ParserPhone.swift", "PhoneOnly"): {"ios"},
    ("TextMouth/Parsers/UsesJoined.swift", "PhoneRefusal"): {"mac", "ios"},
    ("TextMouth/Parsers/UsesJoined.swift", "XMLStandIn"): {"ios"},
}
# The fixture's layers with Parsers spanning three folders (the second written with a + that touches its folders).
SELFTEST_JOINED_CONF = SELFTEST_CONF.replace(
    "TextMouth/Parsers\n", "TextMouth/Parsers + TextMouth/Phone/Parsers +TextMouth/Platform/iOS/Parsers\n")
# What the check must find with SELFTEST_JOINED_CONF: the same, less what the joined folders declare, plus their own.
SELFTEST_JOINED_EXPECTED = {
    **{key: builds for key, builds in SELFTEST_EXPECTED.items() if key[0] != "TextMouth/Parsers/UsesJoined.swift"},
    ("TextMouth/Phone/Parsers/PhoneRefusal.swift", "Book"): {"mac", "ios"},
}


def selftest() -> int:
    """Checks the lexer, the #if reading, the layering, and the ratchet against fixtures written into a
    temporary folder of its own (removed by its context manager). Prints each failure and a last line."""
    failures: List[str] = []
    count = [0]

    def check(name: str, condition: bool, detail: str = "") -> None:
        count[0] += 1
        if not condition:
            failures.append(f"{name}{': ' + detail if detail else ''}")

    # The lexer: comments go, string contents are blanked, interpolations and newlines stay.
    stripped = strip_swift('let a = "x\\(B.c)y" // C\n/* D /* E */ F */ let g = #"\\(H) \\#(I)"#\n"""\nJ\n"""')
    check("lexer keeps an interpolation", "B.c" in stripped, stripped)
    check("lexer drops a line comment", "C" not in stripped, stripped)
    check("lexer drops a nested block comment", not any(w in stripped for w in ("D", "E", "F")), stripped)
    check("lexer blanks a raw string's \\( but keeps its \\#(", "H" not in stripped and "I" in stripped, stripped)
    check("lexer blanks a multi-line string", "J" not in stripped, stripped)
    check("lexer keeps every newline", stripped.count("\n") == 4, repr(stripped))
    check("lexer keeps an escaped quote inside the string", strip_swift('"a\\"b" + X') == '"    " + X',
          repr(strip_swift('"a\\"b" + X')))

    # The #if conditions, in three values.
    for condition, mac, ios in [("os(macOS)", True, False), ("!os(iOS)", True, False), ("os(Linux)", False, False),
                                ("canImport(UIKit)", False, True), ("canImport(Foundation)", None, None),
                                ("DEBUG", None, None), ("os(iOS) || DEBUG", None, True),
                                ("os(macOS) && DEBUG", None, False), ("!(os(iOS) || targetEnvironment(macCatalyst))",
                                                                       True, False),
                                ("swift(>=6.0)", None, None), ("os(macOS) &&", None, None)]:
        got = (evaluate_condition(condition, "mac"), evaluate_condition(condition, "ios"))
        check(f"#if {condition}", got == (mac, ios), f"got {got}, wanted {(mac, ios)}")
    nested = "#if os(macOS)\na\n#if DEBUG\nb\n#else\nc\n#endif\n#elseif os(iOS)\nd\n#else\ne\n#endif\nf"
    check("#if branches on the Mac", compiled_text(nested, "mac").split() == ["a", "b", "c", "f"],
          repr(compiled_text(nested, "mac")))
    check("#if branches on the iPhone", compiled_text(nested, "ios").split() == ["d", "f"],
          repr(compiled_text(nested, "ios")))
    check("#if keeps the line count", compiled_text(nested, "ios").count("\n") == nested.count("\n"))

    with tempfile.TemporaryDirectory(prefix="check-layers-selftest-") as folder:
        root = Path(folder)
        for relative, text in SELFTEST_FILES.items():
            (root / relative).parent.mkdir(parents=True, exist_ok=True)
            (root / relative).write_text(text, encoding="utf-8")
        conf = root / "layers.conf"
        conf.write_text(SELFTEST_CONF, encoding="utf-8")
        baseline = root / "baseline.json"

        # The layering, before any baseline: every violation is new.
        layers = read_conf(conf)
        found = {(v.path, v.name): v.builds for v in find_violations(load_sources(root, layers))}
        for key in sorted(set(found) | set(SELFTEST_EXPECTED)):
            check(f"violation {key[0]} names {key[1]}", found.get(key) == SELFTEST_EXPECTED.get(key),
                  f"found {found.get(key)}, wanted {SELFTEST_EXPECTED.get(key)}")
        status, lines = run(root, conf, baseline)
        check("no baseline: every violation is new and the check fails",
              status == 1 and lines[-1] == "FAILED" and sum(l.startswith("NEW ") for l in lines) == len(SELFTEST_EXPECTED),
              "\n".join(lines))
        check("a NEW line names the place and the build",
              "NEW TextMouth/Parsers/PlatformUser.swift:2: PhoneOnly, declared in the app "
              "(TextMouth/Platform/iOS/PhoneOnly.swift) (the iPhone build only)" in lines, "\n".join(lines))
        check("a NEW line names a peer layer",
              "NEW TextMouth/Feeds/FeedThing.swift:2: SearchThing, declared in the peer layer TextMouth/Search "
              "(TextMouth/Search/SearchThing.swift)" in lines, "\n".join(lines))
        check("the count line says a missing folder has no files", any(
            "TextMouth/Archives 0 (no files yet)" in l for l in lines), "\n".join(lines))

        # A layer of several folders: a file in any of them is the layer's, sees the others' declarations, and is held
        # to the layer's rules; the messages name the layer by all its folders. (Before the ratchet moves a file.)
        conf.write_text(SELFTEST_JOINED_CONF, encoding="utf-8")
        layers = read_conf(conf)
        joined = [layer.folders for layer in layers if len(layer.folders) > 1]
        check("a + joins folders into one layer of their line",
              joined == [("TextMouth/Parsers", "TextMouth/Phone/Parsers", "TextMouth/Platform/iOS/Parsers")]
              and len({layer.level for layer in layers}) == 4, str(layers))
        found = {(v.path, v.name): v.builds for v in find_violations(load_sources(root, layers))}
        for key in sorted(set(found) | set(SELFTEST_JOINED_EXPECTED)):
            check(f"with a joined layer, violation {key[0]} names {key[1]}",
                  found.get(key) == SELFTEST_JOINED_EXPECTED.get(key),
                  f"found {found.get(key)}, wanted {SELFTEST_JOINED_EXPECTED.get(key)}")
        status, lines = run(root, conf, baseline, "list")
        check("the count line names a joined layer by its folders", any(
            "TextMouth/Parsers + TextMouth/Phone/Parsers + TextMouth/Platform/iOS/Parsers 10," in l for l in lines),
            "\n".join(lines))
        conf.write_text(SELFTEST_CONF, encoding="utf-8")

        # The ratchet: a rebuilt baseline passes; a gone violation is reported; a new one fails.
        status, lines = run(root, conf, baseline, "rebuild")
        check("rebuild writes the baseline", status == 0 and baseline.exists(), "\n".join(lines))
        status, lines = run(root, conf, baseline)
        check("with the baseline the check passes", status == 0 and lines[-1] == "PASSED", "\n".join(lines))
        written = json.loads(baseline.read_text(encoding="utf-8"))["violations"]
        check("the baseline lists files and names", written.get("TextMouth/Parsers/ParserThing.swift") == ["Book"],
              json.dumps(written))

        feed = root / "TextMouth/Feeds/FeedThing.swift"
        feed.write_text("struct FeedThing { let parser = ParserThing() }\n", encoding="utf-8")
        status, lines = run(root, conf, baseline)
        check("a gone violation is a GONE line and still passes",
              status == 0 and any(l.startswith("GONE TextMouth/Feeds/FeedThing.swift: SearchThing") for l in lines),
              "\n".join(lines))
        status, lines = run(root, conf, baseline, "update")
        check("--update-baseline drops the gone entry",
              status == 0 and "TextMouth/Feeds/FeedThing.swift" not in
              json.loads(baseline.read_text(encoding="utf-8"))["violations"], "\n".join(lines))

        feed.write_text("struct FeedThing { let parser = ParserThing(); let book = Book() }\n", encoding="utf-8")
        status, lines = run(root, conf, baseline, "update")
        check("--update-baseline never adds a new violation",
              status == 1 and "TextMouth/Feeds/FeedThing.swift" not in
              json.loads(baseline.read_text(encoding="utf-8"))["violations"], "\n".join(lines))
        status, lines = run(root, conf, baseline)
        check("a new violation fails the check",
              status == 1 and "NEW TextMouth/Feeds/FeedThing.swift:1: Book, declared in the app "
              "(TextMouth/Models/Book.swift)" in lines, "\n".join(lines))
        feed.write_text("struct FeedThing { let parser = ParserThing() }\n", encoding="utf-8")

        # A file that moves keeps its listed violations, and --update-baseline writes its new path.
        old = root / "TextMouth/Parsers/ParserThing.swift"
        moved = root / "TextMouth/Parsers/Moved/ParserThing.swift"
        moved.parent.mkdir(parents=True, exist_ok=True)
        old.rename(moved)
        status, lines = run(root, conf, baseline)
        check("a moved file keeps its listed violations", status == 0, "\n".join(lines))
        run(root, conf, baseline, "update")
        written = json.loads(baseline.read_text(encoding="utf-8"))["violations"]
        check("--update-baseline writes a moved file's new path",
              written.get("TextMouth/Parsers/Moved/ParserThing.swift") == ["Book"]
              and "TextMouth/Parsers/ParserThing.swift" not in written, json.dumps(written))

        # --list prints every violation, listed or not, and exits 0.
        status, lines = run(root, conf, baseline, "list")
        check("--list prints every violation", status == 0 and any(
            l.startswith("TextMouth/Parsers/Moved/ParserThing.swift:3: Book") for l in lines), "\n".join(lines))

        # A bad conf is a setup error, with the command's exit status 2.
        for bad, why in [("Elsewhere/Base\n", "a folder outside TextMouth/"),
                         ("TextMouth/A\nTextMouth/A\n", "a folder listed twice"),
                         ("TextMouth/A TextMouth/B + TextMouth/A\n", "a joined folder listed twice"),
                         ("TextMouth/A +\n", "a + at the end of a line"), ("+ TextMouth/A\n", "a + at a line's start"),
                         ("TextMouth/A + + TextMouth/B\n", "two + in a row")]:
            conf.write_text(bad, encoding="utf-8")
            with contextlib.redirect_stderr(io.StringIO()):
                status = main(["--root", str(root), "--conf", str(conf), "--baseline", str(baseline)])
            check(f"a conf with {why} exits 2", status == 2)
        conf.write_text(SELFTEST_CONF, encoding="utf-8")
        baseline.write_text("{\"violations\": [1]}\n", encoding="utf-8")
        with contextlib.redirect_stderr(io.StringIO()):
            status = main(["--root", str(root), "--conf", str(conf), "--baseline", str(baseline)])
        check("an unreadable baseline exits 2", status == 2)

    # The repository's own conf and baseline read without an error.
    try:
        read_conf(DEFAULT_ROOT / DEFAULT_CONF)
        read_baseline(DEFAULT_ROOT / DEFAULT_BASELINE)
        check("the repository's conf and baseline read", True)
    except SetupError as error:
        check("the repository's conf and baseline read", False, str(error))

    for failure in failures:
        print(f"selftest FAILED: {failure}")
    print(f"check_layers selftest: {count[0]} checks, " + ("all passed" if not failures else f"{len(failures)} failed"))
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
