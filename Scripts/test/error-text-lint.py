#!/usr/bin/env python3
"""error-text-lint: fails when an error type of TextMouth's libraries has no text of its own.

Usage: python3 -I -B Scripts/test/error-text-lint.py [options]

The six libraries (the folders of Scripts/layers/layers.conf) are built without
Swift's reflection metadata (TL28). The standard library prints an enum's case
and a struct's fields from that metadata, so an error type of a library that
writes no text of its own prints as `TypeName(rawValue: <an address>)`, or as
`TypeName()`. XCTest prints an error a test throws that way, outside every
library, where the libraries' own guard (ReflectionPrintGuard.swift) sees
nothing: on December 13, 2026 two failures lost their reason (Q63). A
`LocalizedError` prints no better: `String(describing:)` never reads
`errorDescription`.

The rule: every enum, struct, class, or actor of a library that is an error
(its declaration, or an extension of it in a library, names `Error`,
`LocalizedError`, `LogDescribing`, or `CustomNSError`) also names one of
`SelfDescribingCase`, `NamedCase`, `CustomStringConvertible`, or
`CustomDebugStringConvertible`, on its declaration or on such an extension.
A fix is a conformance to `SelfDescribingCase`
(TextMouth/Base/SelfDescribingCase.swift) and a test of the text beside the
others (TextMouthModuleTests/CaseDescriptionTests.swift).

The check is a ratchet. Scripts/test/error-text-baseline.json lists the error
types that had no text when the rule was written, by library folder and name.
The check fails only on a type the baseline lacks, and says which listed ones
have gone; --update-baseline then drops those, and never adds one.

How a type is found (lexically; nothing is compiled):
  * comments are removed before a declaration is looked for;
  * a declaration's protocols are the names between its colon and its brace;
  * a nested type is named with its enclosing types (`ZipDecryptor.Failure`),
    which are the nearest declarations above it that are indented less.
Its blind spots:
  * a `private` or `fileprivate` error is left out: it is thrown and caught
    inside its own file, as a way out of a loop, and never reaches a test;
  * an extension of a type in another library than its own is not matched to it;
  * a declaration inside a multi-line string literal is read as code;
  * a conformance that comes only through another protocol of the project, or
    through a typealias, is not seen;
  * a type nested in a function is named by indentation alone, so its printed
    name can be wrong; the finding's file and line are right.

Options:
  --list               print every error type with no text, listed or not, and exit 0
  --update-baseline    drop the baseline's entries that have gone; never adds one
  --rebuild-baseline   write every error type with no text into the baseline
                       (the orchestrator's, when a gap is left on purpose)
  --root DIR           the repository (default: the one this script is in)
  --selftest           check the script against fixtures in a temporary folder
  -h, --help           this text

Exit status: 0 nothing new, 1 an error type with no text that the baseline
lacks, 2 a usage problem.
"""

import json
import re
import sys
import tempfile
import textwrap
from pathlib import Path
from typing import Dict, List, NamedTuple, Sequence, Set

# The protocols that make a type an error, and those that give a type its own text.
ERROR_PROTOCOLS = {"Error", "LocalizedError", "LogDescribing", "CustomNSError"}
TEXT_PROTOCOLS = {"SelfDescribingCase", "NamedCase", "CustomStringConvertible", "CustomDebugStringConvertible"}

# Where the libraries' folders are listed, and where the known gaps are, under the repository's root.
LAYERS_CONF = "Scripts/layers/layers.conf"
BASELINE = "Scripts/test/error-text-baseline.json"
BASELINE_ABOUT = (
    "Scripts/test/error-text-lint.py: the error types of the libraries that write no text of their own, by library "
    "folder and name. The check fails only on one this list lacks. --update-baseline drops the entries that have gone "
    "and never adds one."
)

# A type's declaration or an extension, with its indentation, its modifiers, its keyword, its name (dotted for an
# extension of a nested type), and, when it has any, the protocols between its colon and its brace.
DECLARATION = re.compile(
    r"^(?P<indent>[ \t]*)(?P<modifiers>(?:(?:@\w+(?:\([^)]*\))?|package|public|private|fileprivate|internal|open|final"
    r"|indirect|nonisolated)\s+)*)"
    r"(?P<keyword>enum|struct|class|actor|extension)\s+(?P<name>[A-Za-z_][\w.]*)\s*(?:<(?:[^<>{]|<[^<>{]*>)*>)?"
    r"\s*(?::(?P<protocols>[^{]*))?\{",
    re.M,
)
BLOCK_COMMENT = re.compile(r"/\*.*?\*/", re.S)
LINE_COMMENT = re.compile(r"//[^\n]*")


class Finding(NamedTuple):
    """An error type with no text of its own: its baseline key (library folder, a slash, its name) and its place."""
    key: str
    path: str
    line: int


def library_folders(root: Path) -> List[str]:
    """The libraries' folders, as layers.conf lists them: every word of a line that is not a comment or a `+`."""
    folders = []
    for line in (root / LAYERS_CONF).read_text(encoding="utf-8").splitlines():
        if not line.strip().startswith("#"):
            folders += [word for word in line.split() if word != "+"]
    return folders


def without_comments(source: str) -> str:
    """`source` with each comment blanked, its newlines kept, so that a declaration's line number is unchanged."""
    source = BLOCK_COMMENT.sub(lambda match: re.sub(r"[^\n]", " ", match.group()), source)
    return LINE_COMMENT.sub("", source)


def protocol_names(clause: str) -> Set[str]:
    """The protocols of an inheritance clause, without a `where` clause, attributes, or a module's name."""
    clause = clause.split(" where ")[0]
    names = set()
    for part in re.split(r"[,&]", clause):
        words = re.findall(r"[A-Za-z_][\w.]*", part)
        if words:
            # `@unchecked Sendable` names Sendable, and `Swift.Error` names Error.
            names.add(words[-1].split(".")[-1])
    return names


def library_groups(root: Path) -> Dict[str, int]:
    """Each library folder's group: the folders of one line of layers.conf are one library, in several folders."""
    groups: Dict[str, int] = {}
    number = 0
    for line in (root / LAYERS_CONF).read_text(encoding="utf-8").splitlines():
        if not line.strip().startswith("#"):
            words = [word for word in line.split() if word != "+"]
            for word in words:
                groups[word] = number
            number += 1 if words else 0
    return groups


def findings_in(root: Path) -> List[Finding]:
    """Every error type of the libraries that names no protocol giving it a text, in the order of its key."""
    groups = library_groups(root)
    # What each declaration names itself, by its key (library folder and qualified name).
    own: Dict[str, Set[str]] = {}
    # What the extensions of a qualified name add, by (library group, qualified name): an extension may sit in another
    # folder of its type's library, as the iPhone's does, so its folder is not part of the key.
    extended: Dict[tuple, Set[str]] = {}
    # Where each type that is not private is declared, and its group.
    declared: Dict[str, Finding] = {}
    group_of: Dict[str, int] = {}
    qualified: Dict[str, str] = {}
    for folder in library_folders(root):
        base = root / folder
        if not base.is_dir():
            continue
        for path in sorted(base.rglob("*.swift")):
            source = without_comments(path.read_text(encoding="utf-8"))
            # The declarations above the one being read that may enclose it: (indentation, qualified name).
            enclosing: List[tuple] = []
            for match in DECLARATION.finditer(source):
                indent = len(match.group("indent").expandtabs(4))
                while enclosing and enclosing[-1][0] >= indent:
                    enclosing.pop()
                name = match.group("name")
                if enclosing:
                    name = enclosing[-1][1] + "." + name
                enclosing.append((indent, name))
                key = folder + "/" + name
                names = protocol_names(match.group("protocols") or "")
                modifiers = match.group("modifiers").split()
                if match.group("keyword") == "extension":
                    extended.setdefault((groups[folder], name), set()).update(names)
                    continue
                own.setdefault(key, set()).update(names)
                if "private" not in modifiers and "fileprivate" not in modifiers:
                    line = source.count("\n", 0, match.start("keyword")) + 1
                    declared[key] = Finding(key, str(path.relative_to(root)), line)
                    group_of[key] = groups[folder]
                    qualified[key] = name
    found = []
    for key, finding in sorted(declared.items()):
        # A type's protocols: its own, and its extensions' in its library.
        names = own[key] | extended.get((group_of[key], qualified[key]), set())
        if names & ERROR_PROTOCOLS and not names & TEXT_PROTOCOLS:
            found.append(finding)
    return found


def read_baseline(path: Path) -> List[str]:
    """The baseline's keys; none when the file does not exist."""
    if not path.is_file():
        return []
    return list(json.loads(path.read_text(encoding="utf-8")).get("types", []))


def write_baseline(path: Path, keys: Sequence[str]) -> None:
    """Writes `keys`, sorted, as the baseline."""
    body = {"about": BASELINE_ABOUT, "types": sorted(set(keys))}
    path.write_text(json.dumps(body, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def run(root: Path, mode: str, out=sys.stdout) -> int:
    """Checks the tree at `root` and returns the exit status. `mode` is check, list, update, or rebuild."""
    baseline_path = root / BASELINE
    found = findings_in(root)
    keys = [finding.key for finding in found]
    listed = read_baseline(baseline_path)
    if mode == "list":
        for finding in found:
            note = " (in the baseline)" if finding.key in listed else ""
            print(f"{finding.path}:{finding.line}: {finding.key} has no text of its own{note}", file=out)
        print(f"error-text-lint: {len(found)} error types with no text of their own.", file=out)
        return 0
    if mode == "rebuild":
        write_baseline(baseline_path, keys)
        print(f"error-text-lint: the baseline now lists {len(set(keys))} types.", file=out)
        return 0
    gone = sorted(set(listed) - set(keys))
    if mode == "update":
        write_baseline(baseline_path, [key for key in listed if key in keys])
        print(f"error-text-lint: dropped {len(gone)} entries that have gone; {len(listed) - len(gone)} stay.", file=out)
        return 0
    new = [finding for finding in found if finding.key not in listed]
    for finding in new:
        print(
            f"{finding.path}:{finding.line}: error: {finding.key} is an error with no text of its own, so a test that "
            "throws it prints `TypeName(rawValue: <an address>)`: conform it to SelfDescribingCase "
            "(TextMouth/Base/SelfDescribingCase.swift) and test its text in "
            "TextMouthModuleTests/CaseDescriptionTests.swift.",
            file=out,
        )
    for key in gone:
        print(f"error-text-lint: {key} is fixed or gone: drop it from the baseline with --update-baseline.", file=out)
    print(
        f"error-text-lint: {len(new)} new, {len(found) - len(new)} in the baseline, {len(gone)} of the baseline gone.",
        file=out,
    )
    return 1 if new else 0


# MARK: - The Script's Own Test

# The fixture's Swift files, by path under its root: one of each thing the rule reads.
SELFTEST_FILES = {
    "TextMouth/Base/Errors.swift": """
        import Foundation

        // enum InAComment: Error {}
        /* enum InABlock: Error {
        } */
        package enum Bare: Error, Equatable {
            case one
        }
        package enum Described: Error, SelfDescribingCase { case one }
        package struct Worded: Swift.Error, CustomStringConvertible { var description: String { "x" } }
        package enum Localized: LocalizedError,
            Equatable {
            case one
        }
        package struct Logged: LogDescribing { }
        package enum Later: Error { case one }
        package enum NotAnError: String, Equatable { case one }
        package enum Outer {
            package enum Failure: Error { case one }
            package enum Fixed: Error { case one }
            private struct Stop: Error {}
        }
        package final class Boxed<Value>: @unchecked Sendable, Error where Value: Sendable {
        }
        private struct Hidden: Error {}
    """,
    "TextMouth/Base/Extensions.swift": """
        extension Later: SelfDescribingCase {}
        extension Outer.Fixed: CustomDebugStringConvertible {
        }
        extension NotAnError: Sendable {}
    """,
    "TextMouth/Parsers/Late.swift": """
        package enum MadeAnErrorLater { case one }
        extension MadeAnErrorLater: LocalizedError {}
    """,
    # Declarations the first version of the rule could not read: an attribute or `nonisolated` before the modifiers, a
    # composition of protocols, and a generic clause with another inside it.
    "TextMouth/Base/Forms.swift": """
        @frozen package enum AttrBare: Error { case one }
        nonisolated package enum IsolatedBare: Error { case one }
        package enum Composed: Error & Sendable { case one }
        package enum Generic<T: Collection<Int>>: Error { case one }
        package enum ComposedDescribed: Error & SelfDescribingCase { case one }
    """,
    # One library in two folders (a line of layers.conf): a conformance in the iPhone's folder counts for the type
    # declared in the other, and one that makes a type an error there is seen as well.
    "TextMouth/Parsers/Shared.swift": """
        package enum Shared: Error { case one }
        package enum LateError { case one }
    """,
    "TextMouth/Phone/Parsers/Shared.swift": """
        extension Shared: SelfDescribingCase {}
        extension LateError: Error {}
    """,
    # The app is no library: its metadata is kept, and the rule does not read it.
    "TextMouth/Services/AppError.swift": """
        enum AppError: Error { case one }
    """,
}
SELFTEST_CONF = "# The fixture's layers.\nTextMouth/Base\nTextMouth/Parsers + TextMouth/Phone/Parsers\n"
SELFTEST_EXPECTED = [
    "TextMouth/Base/AttrBare", "TextMouth/Base/Bare", "TextMouth/Base/Boxed", "TextMouth/Base/Composed",
    "TextMouth/Base/Generic", "TextMouth/Base/IsolatedBare", "TextMouth/Base/Localized", "TextMouth/Base/Logged",
    "TextMouth/Base/Outer.Failure", "TextMouth/Parsers/LateError", "TextMouth/Parsers/MadeAnErrorLater",
]


def selftest() -> int:
    """Checks the rule, the ratchet, and each option on a fixture tree in a temporary folder."""
    failures: List[str] = []

    def expect(what: str, got, wanted) -> None:
        if got != wanted:
            failures.append(f"{what}: got {got!r}, wanted {wanted!r}")

    class Quiet:
        """Collects what a run prints."""
        def __init__(self):
            self.text = ""

        def write(self, text):
            self.text += text

    with tempfile.TemporaryDirectory(prefix="error-text-lint-selftest-") as folder:
        root = Path(folder)
        for name, body in SELFTEST_FILES.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            # Each fixture is written as it would be in a file: no indentation of this script's, one final newline.
            path.write_text(textwrap.dedent(body).strip() + "\n", encoding="utf-8")
        (root / "Scripts/layers").mkdir(parents=True)
        (root / "Scripts/test").mkdir(parents=True)
        (root / LAYERS_CONF).write_text(SELFTEST_CONF, encoding="utf-8")

        found = findings_in(root)
        expect("the types found", [finding.key for finding in found], SELFTEST_EXPECTED)
        places = {finding.key: (finding.path, finding.line) for finding in found}
        expect("a top-level type's place", places.get("TextMouth/Base/Bare"), ("TextMouth/Base/Errors.swift", 6))
        expect("a nested type's place", places.get("TextMouth/Base/Outer.Failure"), ("TextMouth/Base/Errors.swift", 19))

        # With no baseline every type is new.
        out = Quiet()
        expect("the status with no baseline", run(root, "check", out), 1)
        expect("each new type is an error line", out.text.count(": error: "), len(SELFTEST_EXPECTED))
        # A rebuilt baseline lists them all, and the check passes.
        expect("the status of a rebuild", run(root, "rebuild", Quiet()), 0)
        expect("the rebuilt baseline", read_baseline(root / BASELINE), SELFTEST_EXPECTED)
        expect("the status with every type listed", run(root, "check", Quiet()), 0)
        # A fixed type is reported as gone, without failing, and --update-baseline drops it and adds nothing.
        fixed = root / "TextMouth/Base/Extensions.swift"
        fixed.write_text(fixed.read_text(encoding="utf-8") + "extension Bare: SelfDescribingCase {}\n", encoding="utf-8")
        (root / "TextMouth/Base/New.swift").write_text("package enum Newcomer: Error { case one }\n", encoding="utf-8")
        out = Quiet()
        expect("the status with a new type", run(root, "check", out), 1)
        expect("the gone type is named", "TextMouth/Base/Bare is fixed or gone" in out.text, True)
        expect("the new type is named", "New.swift:1: error: TextMouth/Base/Newcomer" in out.text, True)
        expect("the status of an update", run(root, "update", Quiet()), 0)
        expect(
            "the updated baseline", read_baseline(root / BASELINE),
            [key for key in SELFTEST_EXPECTED if key != "TextMouth/Base/Bare"],
        )
        expect("the status after an update, the new type unlisted", run(root, "check", Quiet()), 1)
        # --list prints every type, marks the listed ones, and never fails.
        out = Quiet()
        expect("the status of a list", run(root, "list", out), 0)
        expect("the list marks the listed", out.text.count("(in the baseline)"), len(SELFTEST_EXPECTED) - 1)
        expect("the list holds the new one", "TextMouth/Base/Newcomer has no text of its own\n" in out.text, True)

    for failure in failures:
        print(f"error-text-lint selftest: {failure}", file=sys.stderr)
    print("error-text-lint selftest: " + ("FAILED" if failures else "passed"))
    return 1 if failures else 0


def main(argv: Sequence[str]) -> int:
    """Reads the options and runs the check."""
    modes = {"--list": "list", "--update-baseline": "update", "--rebuild-baseline": "rebuild"}
    root = Path(__file__).resolve().parents[2]
    mode = "check"
    arguments = list(argv)
    while arguments:
        argument = arguments.pop(0)
        if argument in ("-h", "--help"):
            print(__doc__)
            return 0
        if argument == "--selftest":
            return selftest()
        if argument in modes:
            mode = modes[argument]
        elif argument == "--root" and arguments:
            root = Path(arguments.pop(0)).resolve()
        else:
            print(f"error-text-lint: unknown option {argument} (see --help)", file=sys.stderr)
            return 2
    if not (root / LAYERS_CONF).is_file():
        print(f"error-text-lint: {LAYERS_CONF} is not under {root}", file=sys.stderr)
        return 2
    return run(root, mode)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
