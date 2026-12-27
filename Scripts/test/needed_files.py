#!/usr/bin/env python3
"""Which files of the Mac's test bundles a few test classes need, so that a small run compiles only those.

Usage: python3 -I Scripts/test/needed_files.py CLASS [CLASS ...]

Every run compiled both test bundles whole, about 1,300 files, also for a single class: 4 to 5 of the 12 minutes that a small part
takes on GitHub's Macs. `run-area.py --needed-files` leaves out the files that the named classes don't need.

A file needs every file that declares a name it mentions, and so on from there. What counts as declared: the types, functions and
values at a file's top level, and the members that an extension adds. Who mentions a type that is extended with a protocol or an
initializer needs that extension too, since such a use doesn't name it.

This is a line scanner, not a Swift parser, and it leans to the safe side: words in strings and trailing comments count as well, so a
class gets more files than it needs. Should one be missing all the same, the compiler says so, and run-area.py compiles all of them.

As a program it prints how many files the classes need, and their names.
"""

import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Dict, Iterable, List, NamedTuple, Set

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import testkit  # noqa: E402  (the path above must be set first)

# The folders whose Swift files the Mac's test bundles compile; the last holds the old scenarios that project.yml lists one by one.
TEST_FOLDERS = (*testkit.MAC_TEST_FOLDERS, "TextMouthTests/Sources/Tests")
# The class that each bundle starts with (NSPrincipalClass). Nothing names them, and a bundle can't do without its own.
PRINCIPAL_CLASSES = ("TextMouthTestBundle", "ModuleTestBundle")
# What Swift itself calls, so that no file which uses it names it: a file that adds one of these belongs to every run.
CALLED_UNNAMED = ("appendInterpolation", "appendLiteral", "callAsFunction", "dynamicallyCall")
# xcodebuild's setting for the files that a build leaves out: names, for every target of the project. It reads each as a pattern, and
# a space as the end of one.
SETTING = "EXCLUDED_SOURCE_FILE_NAMES"
_SETTING_NAME = re.compile(r"[\w+.-]+")

_WORD = re.compile(r"[A-Za-z_]\w*")
# A comment of its own line. (Those behind code stay: `//` can be part of a string, such as an address.)
_COMMENT_LINE = re.compile(r"^\s*//.*$", re.MULTILINE)
# A declaration at the beginning of a line, behind its attributes and modifiers. `class` and `static` before `func` are modifiers.
_DECLARATION = re.compile(
    r"^(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?P<modifiers>(?:(?:private|fileprivate|internal|public|open|final|static|class|nonisolated|mutating|override|convenience|"
    r"indirect|lazy|weak|prefix|postfix|infix)(?:\([a-z]+\))?\s+)*?)"
    r"(?P<kind>class|struct|enum|actor|protocol|extension|typealias|func|let|var|init|subscript|macro)\b(?!\s+(?:func|var|let|subscript)\b)"
    r"\s*(?P<name>[A-Za-z_][\w.]*)?(?P<rest>.*)$")
# The indentation of an extension's own members, everywhere in this repository.
_MEMBER_INDENT = "    "


class Need(NamedTuple):
    """What a run of a few classes compiles: the paths of the test files, and the names of all others, which the build leaves out."""
    needed: List[str]
    left_out: List[str]


def declared_names(text: str) -> Set[str]:
    """The names that a file gives to the others of its bundle: what it declares at its top level and adds in extensions, except
    what is private. A type that it extends with a protocol, an initializer or a subscript counts as declared here as well."""
    names: Set[str] = set()
    extended = None  # the type whose extension the line stands in
    for line in text.split("\n"):
        inside = line.startswith(_MEMBER_INDENT) and not line.startswith(_MEMBER_INDENT + " ")
        if line[:1] in ("", " ", "\t", "/", "#", ")") and not (extended and inside):
            continue
        match = _DECLARATION.match(line.strip() if inside else line)
        if not match:
            # An attribute may have a line of its own before what it belongs to; anything else in column 0 ends the extension.
            if not inside and not line.startswith("@"):
                extended = None
            continue
        kind, name, hidden = match["kind"], match["name"], "private" in match["modifiers"]
        if not inside:
            extended = name.split(".")[-1] if kind == "extension" and name and not hidden else None
            if extended:
                if ":" in match["rest"].split("{")[0]:
                    names.add(extended)
                continue
        if hidden:
            continue
        if kind in ("init", "subscript"):
            names.add(extended)
        elif name:
            names.add(name)
    return names


def needed_files(root: Path, classes: Iterable[str]) -> Need:
    """The files that `classes` (each a class, or Class/testMethod) need in the Mac's test bundles, and the names of the others.

    Both bundles always keep the class they start with, so neither is ever empty. The build's setting goes by a file's name alone,
    for every target. So a test file is compiled, and needs what it mentions, as soon as another file of its name is compiled: one
    of the app, of a vendored library, of the iPhone's tests, or of the other bundle."""
    texts = {str(path.relative_to(root)): _COMMENT_LINE.sub("", path.read_text(encoding="utf-8", errors="replace"))
             for folder in TEST_FOLDERS for path in sorted((root / folder).rglob("*.swift"))}
    words = {path: set(_WORD.findall(text)) for path, text in texts.items()}
    homes: Dict[str, List[str]] = defaultdict(list)
    for path, text in texts.items():
        for name in declared_names(text):
            homes[name].append(path)

    namesakes: Dict[str, List[str]] = defaultdict(list)
    for path in texts:
        namesakes[Path(path).name].append(path)
    elsewhere = {path.name for folder in root.iterdir()
                 if folder.is_dir() and (folder.name == "Vendor" or folder.name.startswith("TextMouth"))
                 for path in folder.rglob("*.swift") if str(path.relative_to(root)) not in texts}

    first = [*PRINCIPAL_CLASSES, *CALLED_UNNAMED, *(testkit.split_method(name)[0] for name in classes)]
    waiting = [path for name in first for path in homes.get(name, [])]
    for name, paths in namesakes.items():
        if name in elsewhere or not _SETTING_NAME.fullmatch(name):
            waiting += paths
    found: Set[str] = set()
    while waiting:
        path = waiting.pop()
        if path not in found:
            found.add(path)
            waiting += namesakes[Path(path).name]
            waiting += (home for word in words[path] if word in homes for home in homes[word] if home not in found)
    return Need(sorted(found), sorted(set(namesakes) - {Path(path).name for path in found}))


def build_setting(need: Need) -> List[str]:
    """The arguments that make xcodebuild leave out the files that `need` doesn't hold; none if it holds all."""
    return [f"{SETTING}={' '.join(need.left_out)}"] if need.left_out else []


def main(classes: List[str]) -> int:
    """Prints what the classes need; the exit status."""
    if not classes or classes[0].startswith("-"):
        print(__doc__)
        return 0 if classes in (["-h"], ["--help"]) else 2
    root = testkit.repo_root()
    unknown = [name for name in classes if testkit.split_method(name)[0] not in testkit.mac_test_classes(root)]
    if unknown:
        print(f"needed_files.py: no such test class: {', '.join(unknown)}", file=sys.stderr)
        return 2
    need = needed_files(root, classes)
    print(f"{len(need.needed)} files needed, {len(need.left_out)} left out")
    print("\n".join(need.needed))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
