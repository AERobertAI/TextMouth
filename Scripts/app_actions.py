#!/usr/bin/env python3
"""Says whether the system can find and run the actions of a built app (FR128).

Shortcuts, Spotlight, and Siri know an app's actions from the `Metadata.appintents` folder that Xcode writes into the app. To run
one, the system starts the app, which asks the Swift runtime for the type that the metadata names. Three things can go wrong
there without a word from the build, and each leaves an action that shows in Shortcuts but fails or has no name:

- link-time optimization drops a type that nothing else in the app names (the full profile of size_settings.py does);
- the metadata names a line that some language's table lacks, or a table that the app doesn't have;
- the phrases' tables come into the app after Xcode trained Siri, which then knows the English ones alone.

Usage: python3 -I -B Scripts/app_actions.py APP
APP is a Release build of the Mac's or the iPhone's app. Prints what it holds, then each problem. Exit 0 with no problem, 1 with
any, and 2 when APP can't be read. Standard library only, and Xcode's swift-demangle and plutil.
"""

from __future__ import annotations

import json
import plistlib
import struct
import subprocess
import sys
from pathlib import Path
from typing import Dict, Iterator, List, NamedTuple, Set, Tuple

# The tables of the app's actions, which Scripts/l10n/action_tables.py writes: their lines, and the phrases for Siri.
LINES_TABLE, PHRASES_TABLE = "Intents", "AppShortcuts"
# The folder in a language's .lproj that Xcode puts the phrases into that it trained Siri for. It does so for the iPhone only.
TRAINED = "nlu.appintents"
# What holds the name of a type in the metadata, as the compiler mangles it.
TYPE_KEYS = {"mangledTypeName", "mangledTypeNameV2", "autoShortcutProviderMangledName"}

# A 64-bit Mach-O file as <mach-o/loader.h> lays it out: its first number, its header's size, a load command's start, and the
# command for a segment with its sections. Every number is little-endian.
MAGIC, HEADER_SIZE = 0xFEEDFACF, 32
COMMAND = struct.Struct("<2I")
SEGMENT_COMMAND = 0x19
SEGMENT = struct.Struct("<2I16s4Q4I")
SECTION = struct.Struct("<16s16s2Q8I")

# The section that lists an app's types for the Swift runtime, one relative pointer of four bytes each. The low two bits say what
# it points at: 0 is the type's own descriptor (swift/ABI/MetadataValues.h, TypeReferenceKind).
TYPES_SECTION = "__swift5_types"
# A descriptor begins with its flags, whose low five bits are its kind, then relative pointers to its parent and its name
# (swift/ABI/Metadata.h, TargetContextDescriptor). These kinds have a name: a module, a class, a structure, an enumeration.
KIND_BITS = 0x1F
NAMED_KINDS = {0, 16, 17, 18}


class Unreadable(Exception):
    """An app or a part of it that can't be read. Its text says which, and why."""


class App(NamedTuple):
    """Where the parts of a built app are."""
    resources: Path
    program: Path
    is_phone: bool


class Program:
    """A linked program: its bytes, and where its segments and sections lie when it runs."""

    def __init__(self, data: bytes) -> None:
        if len(data) < HEADER_SIZE or struct.unpack_from("<I", data)[0] != MAGIC:
            raise Unreadable("the program is no 64-bit Mach-O file for one processor")
        self.data = data
        self.segments: List[Tuple[int, int, int]] = []  # address, size in the file, place in the file
        self.sections: Dict[str, Tuple[int, int]] = {}  # name: address, size
        place = HEADER_SIZE
        for _ in range(struct.unpack_from("<I", data, 16)[0]):
            command, size = COMMAND.unpack_from(data, place)
            if command == SEGMENT_COMMAND:
                _, _, _, address, _, at, length, _, _, count, _ = SEGMENT.unpack_from(data, place)
                self.segments.append((address, length, at))
                for index in range(count):
                    name, _, start, extent, *_ = SECTION.unpack_from(data, place + SEGMENT.size + index * SECTION.size)
                    self.sections[name.rstrip(b"\0").decode()] = (start, extent)
            place += size

    def place(self, address: int) -> int:
        """Where the byte at `address` is in the file."""
        for start, length, at in self.segments:
            if start <= address < start + length:
                return address - start + at
        raise Unreadable(f"the program has nothing at address {address:#x}")

    def number(self, address: int) -> int:
        """The signed number of four bytes at `address`."""
        return struct.unpack_from("<i", self.data, self.place(address))[0]

    def text(self, address: int) -> str:
        """The C string at `address`."""
        start = self.place(address)
        return self.data[start:self.data.index(b"\0", start)].decode("utf-8", "replace")

    def type_name(self, descriptor: int) -> str:
        """The name of the type that `descriptor` describes, from its module down: TextMouth.WhereAmIIntent."""
        names: List[str] = []
        while True:
            if self.number(descriptor) & KIND_BITS in NAMED_KINDS:
                names.append(self.text(descriptor + 8 + self.number(descriptor + 8)))
            parent = self.number(descriptor + 4)
            # A parent of 0 ends the chain. An odd one goes by way of another pointer, as no type of the app's own does.
            if parent == 0 or parent & 1:
                return ".".join(reversed(names))
            descriptor += 4 + parent

    def types(self) -> Set[str]:
        """The names of the types that the program lists for the Swift runtime."""
        start, size = self.sections.get(TYPES_SECTION, (0, 0))
        records = ((record, self.number(record)) for record in range(start, start + size, 4))
        return {self.type_name(record + pointer) for record, pointer in records if pointer & 3 == 0}


def app_at(path: Path) -> App:
    """The parts of the app at `path`: the Mac's keeps them in its Contents folder, the iPhone's in the app itself."""
    for contents, resources, programs in ((path / "Contents", "Resources", "MacOS"), (path, "", "")):
        info = contents / "Info.plist"
        if info.is_file():
            name = plistlib.loads(info.read_bytes())["CFBundleExecutable"]
            return App(contents / resources, contents / programs / name, is_phone=contents == path)
    raise Unreadable(f"{path} is no app: it has no Info.plist")


def dictionaries(node: object) -> Iterator[dict]:
    """Every dictionary in the JSON value `node`, at any depth."""
    if isinstance(node, dict):
        yield node
    for child in node.values() if isinstance(node, dict) else node if isinstance(node, list) else ():
        yield from dictionaries(child)


def named_types(metadata: dict) -> Set[str]:
    """The types that `metadata` names, as Module.Type."""
    mangled = sorted({found[key] for found in dictionaries(metadata) for key in TYPE_KEYS & found.keys() if found[key]})
    if not mangled:
        return set()
    done = subprocess.run(["xcrun", "swift-demangle", "-compact", *(f"$s{name}" for name in mangled)],
                          stdout=subprocess.PIPE, check=True, encoding="utf-8")
    return set(done.stdout.split())


def phrases_of(metadata: dict) -> List[str]:
    """The phrases for Siri in `metadata`: the keys of their table."""
    return [phrase["key"] for shortcut in metadata.get("autoShortcuts", []) for phrase in shortcut["phraseTemplates"]]


def lines_of(metadata: dict) -> Set[Tuple[str, str]]:
    """The (table, key) of every other line that `metadata` has the system look up."""
    return {(found["table"], found["key"]) for found in dictionaries(metadata) if "key" in found and found.get("table")}


def read_table(path: Path) -> Dict[str, str]:
    """{key: text} of the .strings table at `path`; empty when there is none. Raises Unreadable for a file that is no table."""
    if not path.is_file():
        return {}
    done = subprocess.run(["plutil", "-convert", "json", "-o", "-", str(path)], stdout=subprocess.PIPE)
    if done.returncode:
        raise Unreadable(f"plutil can't read {path} as a table of lines")
    return json.loads(done.stdout)


def missing_lines(languages: List[Path], table: str, keys: Set[str]) -> List[str]:
    """A sentence for each of `keys` that `table` lacks in some of the folders `languages`, naming those languages."""
    held = {language.stem: read_table(language / f"{table}.strings") for language in languages}
    lacking = {key: [name for name, lines in held.items() if key not in lines] for key in sorted(keys)}
    return [f"{table}.strings has no line {key} in {', '.join(names)}" for key, names in lacking.items() if names]


def bytes_in(paths: List[Path]) -> int:
    """The bytes of the files among `paths` and in the folders among them."""
    return sum(file.stat().st_size for path in paths for file in (path.rglob("*") if path.is_dir() else [path]) if file.is_file())


def report(path: Path) -> Tuple[List[str], List[str]]:
    """What the app at `path` holds for its actions, and each problem with it. Raises Unreadable."""
    app = app_at(path)
    folder = app.resources / "Metadata.appintents"
    try:
        metadata = json.loads((folder / "extract.actionsdata").read_bytes())
    except FileNotFoundError:
        return [], ["the app has no Metadata.appintents, so the system knows none of its actions"]
    languages = sorted(app.resources.glob("*.lproj"))
    phrases, wanted = phrases_of(metadata), lines_of(metadata)
    named = named_types(metadata)
    problems = [f"no type {name} in the program: the system can't run what needs it (did link-time optimization drop it?)"
                for name in sorted(named - Program(app.program.read_bytes()).types())]
    problems += [f"{key} is looked up in the table {table}, which the app doesn't have"
                 for table, key in sorted(wanted) if table != LINES_TABLE]
    needed = {LINES_TABLE: {key for table, key in wanted if table == LINES_TABLE}, PHRASES_TABLE: set(phrases)}
    for table, keys in needed.items():
        problems += missing_lines(languages, table, keys)
    trained = [language / TRAINED for language in languages if (language / TRAINED).is_dir()]
    if app.is_phone and phrases and len(trained) < len(languages):
        problems.append(f"Siri is trained for the phrases of {len(trained)} languages of {len(languages)}")
    tables = [language / f"{table}.strings" for language in languages for table in needed]
    return [
        f"actions: {', '.join(sorted(metadata['actions'])) or 'none'}",
        f"kinds of things they take: {', '.join(sorted(metadata['entities'])) or 'none'}",
        f"phrases for Siri: {', '.join(phrases) or 'none'}",
        f"types the metadata names: {', '.join(sorted(named)) or 'none'}",
        f"languages: {len(languages)}, with {len(needed[LINES_TABLE])} lines and {len(phrases)} phrases each; "
        f"Siri trained in {len(trained)}",
        f"bytes: {bytes_in([folder])} of metadata, {bytes_in([table for table in tables if table.exists()])} of tables, "
        f"{bytes_in(trained)} of trained phrases",
    ], problems


def main(arguments: List[str]) -> int:
    """Reports on the app named on the command line."""
    if len(arguments) != 1:
        print("usage: app_actions.py APP", file=sys.stderr)
        return 2
    try:
        said, problems = report(Path(arguments[0]))
    except Unreadable as error:
        print(f"app_actions: {error}", file=sys.stderr)
        return 2
    print("\n".join(said + [f"PROBLEM: {problem}" for problem in problems]))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
