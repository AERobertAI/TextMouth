"""project_sources.py: the Swift files a target of project.yml compiles, read one way for every tool (TL61).

project.yml is XcodeGen's spec of the Xcode project. A target's `sources` is one source or a list of them, and a source is
a path (`- TextMouthiOSTests`, `- TextMouthProductionTests/ToneWriting.swift`) or an object whose `path` names it and whose
other keys say how it is added (`- path: Scripts/l10n/tests/fixtures/pack`, with `type: folder` and `buildPhase: resources`
on the lines below); see Target Source in XcodeGen's Docs/ProjectSpec.md. As XcodeGen reads a source:
- a path with an extension is a file (`type: file`): a Swift file compiles, and nothing else here does;
- a path without one is a group (`type: group`): every Swift file under it compiles, subfolders and all (were the project
  to set `defaultSourceDirectoryType`, a folder read as a group might not be one: more files read than compile, the safe
  side);
- a folder reference (`type: folder`) and a build phase other than `sources` compile nothing.

The no-sound check of the iPhone's unit tests (Scripts/agents/ios_ui_tests.py) and the type-check of the test bundles
(Scripts/ios/typecheck.py) both read a target's sources here, so a file a bundle compiles is scanned and type-checked
whatever form lists it. Each read only the `- X.swift` lines before, so a `path:` entry or a listed folder escaped both.

What this reader cannot read faithfully raises SourcesError, naming the line, so a new form is taught here instead of
being passed over: an option that changes which files compile (`excludes`, `includes`, `destinationFilters`,
`inferDestinationFiltersByPath`, `explicitFolders`, a synchronized folder, a build phase given as an object), a key it
does not know, sources a target may take from a template or a merge key, a flow-style list or object, an anchor, an
alias, a tag, a quoted path with an escape, a path outside the repository, and a tab before a line's text. So is what
could bring in sources it cannot see (fu49bcheck): another spec merged in by a top-level `include`, a variable XcodeGen
expands (`${NAME}`) in a path or a key, and a key it cannot read (a quoted one) or a merge key (`<<`) at the top level,
among the targets, or in the target.

Python 3 standard library only, and importing it leaves no __pycache__ folder in the repository.
"""
import itertools
import re
import sys
from pathlib import Path, PurePosixPath
from typing import NamedTuple, Optional

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True


class SourcesError(ValueError):
    """A target's sources in project.yml hold something this reader cannot read faithfully. The message names its line."""


class Source(NamedTuple):
    """One source of a target: its path, relative to project.yml's folder (the repository's root), the `type` and
    `buildPhase` it was given (None for those it was not), and its line in project.yml, from 1."""

    path: str
    type: Optional[str]
    build_phase: Optional[str]
    line: int


class _Line(NamedTuple):
    """One line of project.yml that holds something: its number from 1, the spaces before it, and its text without them
    and without a comment after it."""

    number: int
    indent: int
    text: str


# The keys of a source object that leave which files compile as they are (Target Source in XcodeGen's ProjectSpec.md).
_HARMLESS_KEYS = frozenset({"name", "group", "compilerFlags", "createIntermediateGroups", "headerVisibility", "attributes",
                            "resourceTags", "optional"})
# The keys whose plain values this reader reads.
_READ_KEYS = frozenset({"path", "type", "buildPhase"})
# The types and build phases it knows: the others, as `syncedFolder` and `copyFiles` (an object), are refused.
_TYPES = frozenset({"file", "group", "folder"})
_BUILD_PHASES = frozenset({"sources", "resources", "headers", "none"})
# A key and its value on one line (`path: X`, `sources:`): the key, then a colon at the end or before a space.
_KEY = re.compile(r"(?P<key>[A-Za-z_][\w-]*|<<)\s*:(?:\s+(?P<value>.*))?$")
# What a plain path may not start with: a flow collection, an anchor, an alias, a tag, a block scalar, or a reserved sign.
_NOT_PLAIN = tuple("[]{}&*!|>%@`")


def _without_comment(text):
    """`text` without a comment after it: from a `#` that starts it or follows a space, outside a quoted value (a quote
    opens one only where a value starts: at the start, or after `:`, `-`, `[`, `{`, or `,`)."""
    quote = None
    for index, char in enumerate(text):
        if quote:
            quote = None if char == quote else quote
        elif char in "'\"" and (index == 0 or text[:index].rstrip().endswith((":", "-", "[", "{", ","))):
            quote = char
        elif char == "#" and (index == 0 or text[index - 1] in " \t"):
            return text[:index].rstrip()
    return text.rstrip()


def _content_lines(text):
    """The lines of project.yml's `text` that hold something, as _Line, comment lines left out. A tab before a line's
    text is refused, as YAML refuses one there."""
    lines = []
    for number, raw in enumerate(text.splitlines(), start=1):
        body = raw.lstrip(" ")
        if body.startswith("\t"):
            raise SourcesError(f"line {number}: a tab before the text")
        text_of_line = _without_comment(body)
        if text_of_line:
            lines.append(_Line(number, len(raw) - len(body), text_of_line))
    return lines


def _entries(lines):
    """The block `lines` (its first line at the block's own indent) as its entries, [(head, body)]: each line at that
    indent, with the deeper lines after it as its body. A line indented less than the first is refused: inside a block, it
    is neither an entry nor part of one."""
    entries = []
    for line in lines:
        if line.indent == lines[0].indent:
            entries.append((line, []))
        elif line.indent > lines[0].indent:
            entries[-1][1].append(line)
        else:
            raise SourcesError(f"line {line.number}: indented less than the entries before it")
    return entries


def _key_of(line):
    """(key, value) of the `key: value` line `line`, value "" when the line holds only its key, or (None, "") when it
    is no such line (a list's entry, or the end of a flow value that runs over several lines)."""
    match = _KEY.match(line.text)
    return (match.group("key"), (match.group("value") or "").strip()) if match else (None, "")


def _scalar(value, line):
    """The plain or quoted value `value` of `line`, unquoted. A form that is not a plain path (a flow collection, an
    anchor, an alias, a tag, a block scalar, a quote inside the quotes, an escape) is refused, and so is an empty one."""
    if value and value[0] in "'\"":
        inner = value[1:-1]
        if len(value) < 2 or value[-1] != value[0] or value[0] in inner or "\\" in inner:
            raise SourcesError(f"line {line.number}: a quoted value this reader cannot read: {value}")
        value = inner
    elif value.startswith(_NOT_PLAIN):
        raise SourcesError(f"line {line.number}: a flow list or object, an anchor, an alias, or a tag: {value}")
    if not value:
        raise SourcesError(f"line {line.number}: an empty value")
    return value


def _path(value, line):
    """The repository path the source path `value` (of `line`) names, normalized (`./X/` is `X`). A path that is absolute,
    or that climbs out of the repository with `..`, is refused, and so is one holding a `$`: XcodeGen expands
    `${NAME}` from its environment, so the path read here would not be the one it compiles."""
    path = PurePosixPath(_scalar(value, line))
    if path.is_absolute() or ".." in path.parts:
        raise SourcesError(f"line {line.number}: a path outside the repository: {value}")
    if "$" in str(path):
        raise SourcesError(f"line {line.number}: a path with a variable XcodeGen expands, which this reader cannot read: "
                           f"{value}")
    return str(path)


def _source_object(head, body, value):
    """The source object whose first `key: value` (`value`, what follows the list entry's dash) is on `head`, and whose
    other keys are the lines of `body` in that key's column (a deeper line belongs to the value of the key above it)."""
    column = head.indent + len(head.text) - len(value)
    options = {}
    for key_line, nested in _entries([_Line(head.number, column, value)] + body):
        key, text = _key_of(key_line)
        if key is None:
            raise SourcesError(f"line {key_line.number}: not a `key: value` line in the source on line {head.number}")
        if key in options:
            raise SourcesError(f"line {key_line.number}: `{key}` twice in one source")
        if key not in _HARMLESS_KEYS | _READ_KEYS:
            raise SourcesError(f"line {key_line.number}: `{key}`, which may change which files compile, and this reader "
                               "cannot read it")
        if key in _READ_KEYS and (nested or not text):
            raise SourcesError(f"line {key_line.number}: `{key}` holds no plain value on its line")
        options[key] = (text, key_line)
    if "path" not in options:
        raise SourcesError(f"line {head.number}: a source without a `path`")
    kind = _scalar(*options["type"]) if "type" in options else None
    phase = _scalar(*options["buildPhase"]) if "buildPhase" in options else None
    if kind is not None and kind not in _TYPES:
        raise SourcesError(f"line {options['type'][1].number}: the type `{kind}`, which this reader cannot read")
    if phase is not None and phase not in _BUILD_PHASES:
        raise SourcesError(f"line {options['buildPhase'][1].number}: the build phase `{phase}`, which this reader cannot read")
    return Source(_path(*options["path"]), kind, phase, head.number)


def _source(head, body):
    """The source of the list entry `head` (a line that starts with a dash) and the deeper lines of `body`: a path, or
    an object (`- path: X` and its keys)."""
    if not re.match(r"-(?:\s|$)", head.text):
        raise SourcesError(f"line {head.number}: not an entry of the list: {head.text}")
    value = head.text[1:].strip()
    if not value:
        raise SourcesError(f"line {head.number}: a dash alone on its line")
    if _KEY.match(value):
        return _source_object(head, body, value)
    if body:
        raise SourcesError(f"line {body[0].number}: a path that runs on past its line")
    return Source(_path(value, head), None, None, head.number)


def _readable_keys(entries, name):
    """`entries` (a mapping's block, from _entries), returned as they are once every head is found to be a plain
    `key: value` line or a list's entry (YAML lets a list sit at its key's own indent). Two kinds of head are refused,
    since either may hold what the reader looks for in the mapping `name` names (for the message): one it cannot read
    as a key, such as a quoted key or a variable XcodeGen expands (`${NAME}:`), and a merge key (`<<`), which brings
    keys from elsewhere."""
    for head, _ in entries:
        key = _key_of(head)[0]
        if key == "<<":
            raise SourcesError(f"line {head.number}: {name} takes keys from elsewhere (`<<`), which may add sources this "
                               "reader cannot see")
        if key is None and not head.text.startswith("-"):
            raise SourcesError(f"line {head.number}: {name} holds a key this reader cannot read: {head.text}")
    return entries


def _keys_under(head, body, name):
    """The keys of the mapping `name` whose key line is `head` and whose lines are `body`, as _readable_keys passes them.
    A value on the key's own line (an alias, a flow mapping) is refused, since the keys are then elsewhere."""
    if _key_of(head)[1]:
        raise SourcesError(f"line {head.number}: {name} holds a value on its line, not its keys")
    return _readable_keys(_entries(body) if body else [], name)


def target_sources(text, target):
    """The sources of the target `target` in project.yml's `text`, in order, as Source; None when its `targets:` has no
    such target, and none when the target has no `sources`. Raises SourcesError on what it cannot read faithfully (see the
    module's comment): among it, whatever could add sources it cannot see, as a spec that includes others (`include`),
    a key it cannot read or a merge key at the top level, among the targets, or in the target, and a template."""
    lines = _content_lines(text)
    top = _readable_keys(_entries(lines) if lines else [], "the top level")
    for head, _ in top:
        if _key_of(head)[0] == "include":
            raise SourcesError(f"line {head.number}: `include`, which merges other specs into this one and may add "
                               "sources this reader cannot see")
    found = next(((head, body) for head, body in top if _key_of(head)[0] == "targets"), None)
    targets = _keys_under(*found, "`targets`") if found else []
    named = next(((head, body) for head, body in targets if _key_of(head)[0] == target), None)
    if named is None:
        return None
    keys = _keys_under(*named, f"the target `{target}`")
    for key_head, _ in keys:
        if _key_of(key_head)[0] == "templates":
            raise SourcesError(f"line {key_head.number}: the target `{target}` takes keys from elsewhere (`templates`), "
                               "which may add sources this reader cannot see")
    for index, (key_head, key_body) in enumerate(keys):
        key, value = _key_of(key_head)
        if key != "sources":
            continue
        if value:
            # One source on the key's own line: `sources: TextMouthiOSTests`.
            if key_body:
                raise SourcesError(f"line {key_body[0].number}: `sources:` holds a value on its line and lines under it")
            return [Source(_path(value, key_head), None, None, key_head.number)]
        # A list under the key, or one at the key's own indent, which YAML allows: the dash entries that follow it.
        entries = _entries(key_body) if key_body else list(
            itertools.takewhile(lambda entry: entry[0].text.startswith("-"), keys[index + 1:]))
        return [_source(entry, entry_body) for entry, entry_body in entries]
    return []


def compiled_swift_files(sources, files_under):
    """The Swift files that `sources` (target_sources) compile, as repository paths, each once, in the sources' order: a
    Swift file a source names, and the Swift files under a group, sorted by path, as `files_under(folder)` lists the
    repository paths of the files under `folder` (from the working tree or from a commit). A source that compiles nothing
    (see the module's comment) adds none. Whether a named file exists is left to the caller."""
    found = []
    for source in sources:
        if source.build_phase not in (None, "sources") or source.type == "folder":
            continue
        if source.type == "group" or (source.type is None and not PurePosixPath(source.path).suffix):
            found += sorted(path for path in files_under(source.path) if path.endswith(".swift"))
        elif source.path.endswith(".swift"):
            found.append(source.path)
    return list(dict.fromkeys(found))


def files_on_disk(root):
    """A `files_under` for compiled_swift_files that reads the tree at `root`, as git lists a commit's: the repository
    paths of the files under a folder, subfolders included; a file itself when the path names one; none when it names
    nothing."""
    root = Path(root)

    def files_under(folder):
        """The repository paths of the files at or under `folder` in the tree at `root`."""
        base = root / folder
        if base.is_file():
            return [folder]
        return [str(path.relative_to(root)) for path in base.rglob("*") if path.is_file()] if base.is_dir() else []

    return files_under
