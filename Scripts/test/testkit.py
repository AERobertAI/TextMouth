"""testkit.py: the shared module of the test kit's scripts.

A script in this folder does `import testkit`. It holds what every area script
needs, and nothing that builds:

  * the inventory of the Mac's test classes (mac_test_classes, over the
    hosted bundle and the host-free one, each class knowing its bundle; and
    hosted_test_classes, one folder);
  * the area list (parse_areas, Area) and the resolution of names to classes
    (resolve_names);
  * the xcodebuild command (build_command);
  * the reading of an xcodebuild log (summarize_log, format_summary).

Python 3 standard library only. Output is plain words, one fact per line, for
a reader on VoiceOver and a braille display: no box drawing, no emoji, no
colors, no progress bars.
"""

import difflib
import os
import re
import shlex
import sys
from dataclasses import dataclass, field, replace
from pathlib import Path
from typing import Dict, List, Optional, Sequence, Tuple

# Importing a sibling module must leave no __pycache__ folder in the repository (set before the import below).
sys.dont_write_bytecode = True
# The reader of a retried test's tries, the mender of the lines the app's log lines cut in two, and make check's rule for
# Swift warnings live beside the agents' scripts; this folder's scripts run with `python3 -I`, which leaves their own
# folder out of the path, so it is added by location.
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "agents"))
import app_log_lines  # noqa: E402
import swift_warnings  # noqa: E402
import test_bundles  # noqa: E402
import test_tries  # noqa: E402

# The folder of hosted test sources, the project and scheme, and the wrapper
# that holds one of the machine's three build slots (all relative to the root).
TESTS_FOLDER = "TextMouthProductionTests"
# The host-free Mac bundle of the modules' tests (TL43): no app, so its tests share no app state.
MODULE_TESTS_FOLDER = "TextMouthModuleTests"
# The Mac's test bundles, each a folder at the root named for its target, the hosted one first. A class's bundle is
# the folder its file is in (HostedClass.bundle), so areas.conf and the requests keep naming classes alone.
MAC_TEST_FOLDERS = (TESTS_FOLDER, MODULE_TESTS_FOLDER)
# The iPhone unit bundle's folder: `hosted_test_classes` reads it too, with `folder_name`.
IOS_TESTS_FOLDER = "TextMouthiOSTests"
TEST_TARGET = "TextMouthProductionTests"
PROJECT = "TextMouth.xcodeproj"
SCHEME = "TextMouth"
SLOT_WRAPPER = ".claude/skills/agent-bbs/scripts/build-slot-with-bbs.sh"
AREAS_CONF = "Scripts/test/areas.conf"

# The prefix that carries an environment variable into the test host.
ENV_PREFIX = "TEST_RUNNER_"

# The built-in area that holds every runnable hosted test class: the classes
# the areas list, in their order, then the ones no area lists yet.
ALL_AREA = "all"

# How many compile errors the summary lists before "and N more".
MAX_ERRORS_SHOWN = 20


def repo_root() -> Path:
    """The repository root: the folder above Scripts/, found from this file."""
    return Path(__file__).resolve().parent.parent.parent


# ---------------------------------------------------------------------------
# The inventory of hosted test classes
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class HostedClass:
    """One class of the hosted test target.

    path is the file (relative to the root) and line the 1-based line of the
    class's own declaration. test_count is the number of tests the class runs:
    its own `func test...()` members, those of its `extension` blocks anywhere
    in the folder, and those it inherits from a base class declared there.
    A class with test_count == 0 is a helper and is not runnable.
    """
    name: str
    path: str
    line: int
    test_count: int

    @property
    def runnable(self) -> bool:
        return self.test_count > 0

    @property
    def bundle(self) -> str:
        """The test bundle (and target) that runs the class: the top folder of its file, such as
        TextMouthProductionTests or TextMouthModuleTests, each named for its target."""
        return self.path.split("/", 1)[0]


# A top-level declaration starts in column 0, with any attributes and modifiers
# before the keyword: `final class X: Y {`, `@MainActor final class X: Y {`,
# `private final class X {`, `extension X {`. The name may be dotted
# (`extension LogWriter.Environment`). The text after the name up to `{` is
# kept so a class's superclass can be read.
_DECLARATION = re.compile(
    r"^(?:@\w+(?:\([^)]*\))?\s+)*"
    r"(?:(?:private|fileprivate|internal|public|open|final|nonisolated)\s+)*"
    r"(class|extension|struct|enum|actor|protocol)\s+([A-Za-z_][\w.]*)(.*)$")
# A test: a method indented exactly one level (4 spaces) with no parameters.
_TEST_METHOD = re.compile(
    r"^    (?:@\w+\s+)*(?:(?:private|fileprivate|override)\s+)*"
    r"func\s+test\w*\s*\(\s*\)")


def hosted_test_classes(root: Path, folder_name: str = TESTS_FOLDER) -> Dict[str, HostedClass]:
    """Scans TextMouthProductionTests/*.swift (or the folder `folder_name`, such as the iPhone bundle's) and returns
    {class name: HostedClass}.

    This is a line scanner, not a Swift parser, and it has limits:
      * a scope opens at a column-0 `class`/`extension` line (attributes may
        come first on the line) and closes at the next column-0 declaration
        or column-0 `}`; test methods must be indented exactly 4 spaces (as
        everywhere in this repository);
      * a test is `func test...()` with no parameters, as XCTest requires;
        a method hidden in a `#if` is counted as if it were compiled;
      * the superclass is the first word after the colon on the declaration
        line, and only a base class declared in the folder passes tests down;
      * a class of the same name in two files (a private helper twice) keeps
        its first declaration and adds up the tests of all.
    Tests added by `extension XCTestCase` are not attributed to any class.
    """
    declared: Dict[str, Tuple[str, int, Optional[str]]] = {}  # name -> path, line, superclass
    own_tests: Dict[str, int] = {}
    folder = root / folder_name
    for source in sorted(folder.glob("*.swift")):
        relative = str(source.relative_to(root))
        current: Optional[str] = None
        for number, text in enumerate(source.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
            if text.startswith("}"):
                current = None
                continue
            # Blank, indented, comment and compiler-directive lines never start
            # or end a scope. An attribute line starts one when its declaration
            # follows on the line (`@MainActor final class X: Y {`: run-area.py
            # once refused such a class, and train 1125-2059 ran no Mac test);
            # an attribute alone on its line leaves the scope as it is. Any
            # other column-0 line starts or ends one.
            if text[:1] not in ("", " ", "\t", "/", "#"):
                match = _DECLARATION.match(text)
                if match:
                    kind, name, rest = match.groups()
                    # Only classes and extensions can hold tests; a struct or
                    # enum closes the scope of the declaration before it.
                    current = name if kind in ("class", "extension") else None
                    if kind == "class" and name not in declared:
                        superclass = re.match(r"\s*:\s*([A-Za-z_][\w.]*)", rest)
                        declared[name] = (relative, number, superclass.group(1) if superclass else None)
                elif not text.startswith("@"):
                    current = None
                continue
            if current and _TEST_METHOD.match(text):
                own_tests[current] = own_tests.get(current, 0) + 1

    def total(name: str, seen: Tuple[str, ...] = ()) -> int:
        """Own tests plus those inherited from a base class declared here."""
        count = own_tests.get(name, 0)
        parent = declared[name][2] if name in declared else None
        if parent and parent in declared and parent not in seen + (name,):
            count += total(parent, seen + (name,))
        return count

    return {name: HostedClass(name, path, line, total(name))
            for name, (path, line, _super) in declared.items()}


def _classes_by_folder(root: Path) -> List[Dict[str, HostedClass]]:
    """hosted_test_classes of each Mac test bundle's folder, in MAC_TEST_FOLDERS's order; a folder not in the tree (the
    host-free bundle's, before it exists) has none."""
    return [hosted_test_classes(root, folder) for folder in MAC_TEST_FOLDERS]


def mac_test_classes(root: Path) -> Dict[str, HostedClass]:
    """Every class of the Mac's test bundles, {class name: HostedClass}, the hosted bundle's first. Each class knows its
    bundle (HostedClass.bundle), so a run names it under the right one. A name declared in two bundles keeps the first
    runnable declaration (bundle_clashes lists a runnable name in both); with one bundle this is hosted_test_classes."""
    merged: Dict[str, HostedClass] = {}
    for found in _classes_by_folder(root):
        for name, hosted in found.items():
            kept = merged.get(name)
            if kept is None or (hosted.runnable and not kept.runnable):
                merged[name] = hosted
    return merged


def bundle_clashes(root: Path) -> List[str]:
    """The runnable class names declared in more than one Mac test bundle, each as "Name: path and path". A run names
    a class under one bundle only, so the other's class of that name would never run by name."""
    first: Dict[str, str] = {}
    clashes = []
    for found in _classes_by_folder(root):
        for name, hosted in found.items():
            if not hosted.runnable:
                continue
            if name in first:
                clashes.append(f"{name}: {first[name]} and {hosted.path}")
            else:
                first[name] = hosted.path
    return clashes


def bundle_of(name: str, classes: Optional[Dict[str, HostedClass]] = None) -> str:
    """The bundle that runs the class (or `Class/testMethod`) `name`: its file's folder in `classes`, or the hosted
    bundle for a class `classes` lacks, as every class was before there were two bundles."""
    hosted = (classes or {}).get(split_method(name)[0])
    return hosted.bundle if hosted else TEST_TARGET


# ---------------------------------------------------------------------------
# The area list
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class Area:
    """A named group of test classes, in the order areas.conf lists them."""
    name: str
    description: str
    classes: Tuple[str, ...]


class AreasError(ValueError):
    """A problem in areas.conf; the message names the file and line."""


_AREA_NAME = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
_AREA_HEADER = re.compile(r"^\[([^\]]*)\]\s*(.*)$")
_CLASS_NAME = re.compile(r"^[A-Za-z_]\w*$")


def parse_areas(path) -> List[Area]:
    """Reads areas.conf into an ordered list of Area.

    Format: `#` starts a comment (a whole line, or after a name); `[name] one-line
    description` starts an area (name: lowercase letters, digits and hyphens);
    every other non-blank line is one test class name belonging to the last
    area. A class may be listed in two areas; listed twice in one, it counts once,
    since two branches that add the same class merge both lines (areas.conf merges
    as a union, .gitattributes). A malformed line raises AreasError naming the line
    number.
    """
    areas: List[Tuple[str, str, List[str]]] = []
    for number, raw in enumerate(Path(path).read_text(encoding="utf-8").splitlines(), 1):
        where = f"{path}:{number}"
        text = raw.strip()
        if not text or text.startswith("#"):
            continue
        header = _AREA_HEADER.match(text)
        if header:
            name, description = header.group(1), header.group(2).strip()
            if not _AREA_NAME.match(name):
                raise AreasError(f"{where}: bad area name '{name}' (lowercase letters, digits and hyphens)")
            if name == ALL_AREA:
                raise AreasError(f"{where}: 'all' is built in and cannot be an area")
            if any(existing[0] == name for existing in areas):
                raise AreasError(f"{where}: area '{name}' is listed twice")
            if not description:
                raise AreasError(f"{where}: area '{name}' has no description")
            areas.append((name, description, []))
            continue
        # A class line: a name, optionally followed by a # comment.
        name = text.split("#", 1)[0].strip()
        if not _CLASS_NAME.match(name):
            raise AreasError(f"{where}: not a class name or an area header: '{text}'")
        if not areas:
            raise AreasError(f"{where}: class '{name}' comes before any [area] line")
        if name in areas[-1][2]:
            # A repeat in one area: two branches each added it, and the union merge kept both lines. It means what one does.
            continue
        areas[-1][2].append(name)
    return [Area(name, description, tuple(classes)) for name, description, classes in areas]


class UnknownName(LookupError):
    """A NAME that is neither an area nor a runnable class; carries a ready message."""


def _dedupe(items: Sequence[str]) -> List[str]:
    """Drops repeats and keeps the first occurrence's order."""
    return list(dict.fromkeys(items))


def area_classes(areas: Sequence[Area], name: str) -> Optional[List[str]]:
    """The classes of the area `name` (the built-in `all` included), or None."""
    if name == ALL_AREA:
        return _dedupe([c for area in areas for c in area.classes])
    for area in areas:
        if area.name == name:
            return list(area.classes)
    return None


# A test method's name as XCTest runs it: `test` and then word characters.
_METHOD_NAME = re.compile(r"^test\w*$")


def split_method(name: str) -> Tuple[str, Optional[str]]:
    """Splits a NAME of the form `Class/testMethod` into (class, method); a plain NAME gives (name, None)."""
    cls, slash, method = name.partition("/")
    return (cls, method) if slash else (name, None)


def declared_methods(root: Path, hosted: HostedClass) -> List[str]:
    """The names of the `func testX()` methods written in the file of `hosted`, in file order."""
    text = (root / hosted.path).read_text(encoding="utf-8", errors="replace")
    return re.findall(r"^\s*(?:@\w+\s+)*(?:(?:private|fileprivate|override)\s+)*func\s+(test\w*)\s*\(\s*\)",
                      text, flags=re.MULTILINE)


def _resolve_method(name: str, cls: str, method: str, root: Optional[Path],
                    classes: Dict[str, HostedClass]) -> str:
    """Checks `Class/testMethod` and returns it, or raises UnknownName with the closest names.

    The class must be a runnable hosted class and the method a `func testX()`
    declared in the class's own file. Without a `root` the files cannot be read, so the
    method is refused too, never taken on trust.
    """
    if cls not in classes:
        close = difflib.get_close_matches(cls, list(classes), n=5, cutoff=0.6)
        hint = f"; closest: {', '.join(close)}" if close else ""
        raise UnknownName(f"no class named '{cls}' in '{name}'{hint}")
    if not classes[cls].runnable:
        raise UnknownName(f"'{cls}' is a helper class with no tests")
    if not _METHOD_NAME.match(method):
        raise UnknownName(f"'{method}' in '{name}' is not a test method name (they start with 'test')")
    if root is None:
        raise UnknownName(f"cannot check '{name}': no repository root given")
    known = declared_methods(root, classes[cls])
    if method not in known:
        close = difflib.get_close_matches(method, known, n=5, cutoff=0.6)
        hint = f"; closest: {', '.join(f'{cls}/{m}' for m in close)}" if close else ""
        raise UnknownName(f"no test method '{method}' in {cls}{hint}")
    return name


def resolve_names(names: Sequence[str], areas: Sequence[Area],
                  classes: Dict[str, HostedClass], classes_only: bool = False,
                  root: Optional[Path] = None) -> List[str]:
    """Turns area, class, and `Class/testMethod` NAMEs into one ordered list without repeats.

    classes_only is for --classes, where an area name is refused (a method is fine). An
    unknown name raises UnknownName with the closest matches in its message. A method
    needs `root` (to read its class's file). A method whose class is also in the result,
    by name or through an area, is dropped: the class runs once, with all its methods.
    """
    result: List[str] = []
    for name in names:
        cls, method = split_method(name)
        if method is not None:
            result.append(_resolve_method(name, cls, method, root, classes))
            continue
        members = None if classes_only else area_classes(areas, name)
        if members is not None and name == ALL_AREA:
            # `all` must really be all: a class no area lists yet (a new one)
            # is still run, after the listed ones, never skipped silently.
            members = members + sorted(n for n, c in classes.items() if c.runnable)
        if members is not None:
            result.extend(members)
        elif name in classes and classes[name].runnable:
            result.append(name)
        elif name in classes:
            raise UnknownName(f"'{name}' is a helper class with no tests")
        else:
            pool = list(classes) if classes_only else [ALL_AREA] + [a.name for a in areas] + list(classes)
            close = difflib.get_close_matches(name, pool, n=5, cutoff=0.6)
            kind = "class" if classes_only else "area or class"
            hint = f"; closest: {', '.join(close)}" if close else ""
            raise UnknownName(f"no {kind} named '{name}'{hint}")
    return drop_covered_methods(_dedupe(result))


def drop_covered_methods(names: Sequence[str]) -> List[str]:
    """Drops each `Class/method` whose whole `Class` is also in `names`, keeping the order."""
    whole = {n for n in names if "/" not in n}
    return [n for n in names if "/" not in n or split_method(n)[0] not in whole]


# ---------------------------------------------------------------------------
# The command
# ---------------------------------------------------------------------------

def build_command(root: Path, classes: Sequence[str], derived_data: str, jobs: int = 4,
                  use_slot: bool = True, action: str = "test", extra: Sequence[str] = (),
                  inventory: Optional[Dict[str, HostedClass]] = None) -> List[str]:
    """The argv of one xcodebuild run of all `classes`, behind the slot wrapper.

    `action` is xcodebuild's own: "test" (the default), or "build-for-testing"
    and "test-without-building" for a build followed by several test runs.

    One invocation carries every class as its own -only-testing: argument, so
    several areas launch the test host once (each launch leaves about 23 MB in
    a system cache). Each class is named under its own bundle, which
    `inventory` (mac_test_classes) knows; a class it lacks is the hosted
    bundle's. A class named under the wrong bundle would run no test while
    xcodebuild still said TEST SUCCEEDED (measured with Xcode 27.2). Run it from
    the repository root. The wrapper is left out when use_slot is false. `extra`
    is more xcodebuild arguments, put before the classes (the GitHub runner
    passes its test time limits this way). xcodebuild refuses an option given
    twice, so an `extra` that carries `-parallel-testing-enabled` takes the
    place of the default `NO`.
    """
    command = [str(root / SLOT_WRAPPER)] if use_slot else []
    command += [
        "xcodebuild", action,
        "-project", PROJECT,
        "-scheme", SCHEME,
        "-destination", "platform=macOS",
        *([] if "-parallel-testing-enabled" in extra else ["-parallel-testing-enabled", "NO"]),
        "-jobs", str(jobs),
        "CODE_SIGNING_ALLOWED=NO",
        "COMPILER_INDEX_STORE_ENABLE=NO",
        "-derivedDataPath", derived_data,
    ]
    command += list(extra)
    command += [f"-only-testing:{bundle_of(name, inventory)}/{name}" for name in classes]
    return command


def shell_line(command: Sequence[str], env: Dict[str, str] = None) -> str:
    """The command as one shell-quoted line, with `TEST_RUNNER_X=value` words first."""
    words = [shlex.quote(f"{ENV_PREFIX}{key}={value}") for key, value in (env or {}).items()]
    return " ".join(words + [shlex.join(command)])


# ---------------------------------------------------------------------------
# Reading a log
# ---------------------------------------------------------------------------

@dataclass(frozen=True)
class Summary:
    """The facts of one xcodebuild log, in the order the summary prints them."""
    executed_line: Optional[str] = None        # the last "Executed N tests, ..." line, as printed
    executed: int = 0                          # N of that line
    failures: int = 0                          # its failure count
    failed_tests: Tuple[Tuple[str, str, str, str], ...] = ()  # (Class.test, file, line, message)
    errors: Tuple[Tuple[str, str, str], ...] = ()   # (file, line, message); file may be ""
    warnings: Tuple[Tuple[str, str, str], ...] = ()  # (path from the checkout's top, line, message): make check's
    crash: Optional[str] = None
    retried: Tuple[str, ...] = ()              # "RETRIED Class.test passed on try 2 of 3" (or skipped), one per test
    succeeded: bool = False                    # what xcodebuild's verdicts say of the run (_run_succeeded)
    tail: Tuple[str, ...] = ()                 # last log lines, shown when nothing else explains a failure
    log_path: Optional[str] = None             # set by the caller
    elapsed: Optional[float] = None            # seconds, set by the caller

    @property
    def passed(self) -> bool:
        """PASSED needs TEST SUCCEEDED, an Executed line with tests and no failures."""
        return (self.succeeded and self.executed_line is not None and self.executed > 0
                and self.failures == 0 and not self.failed_tests and not self.errors)


_EXECUTED = re.compile(r"^\s*(Executed (\d+) tests?, with (?:\d+ tests? skipped and )?(\d+) failures?.*)$")
# "/path/File.swift:123: error: -[TextMouthProductionTests.FooTests testBar] : message"
_TEST_ERROR = re.compile(r"^(.+?\.swift):(\d+): error: -\[(?:[\w.]+\.)?(\w+) (\w+)\] : (.*)$")
# Found with .search, anywhere in the line: another process's log text can land in front of a result (train 1122-0353 had
# CoreAudio's message cut in two by a result line), and a failed result with text before it would otherwise name no test.
_TEST_FAILED = re.compile(r"Test Case '-\[(?:[\w.]+\.)?(\w+) (\w+)\]' failed")
# Located compiler errors in Swift, C, Objective-C, C++, headers, and module maps, plain or fatal (TL74).
_COMPILE_ERROR = re.compile(r"^(/.+?\.(?:swift|c|h|m|mm|cpp|cc|hpp|modulemap)):(\d+):\d+: (?:fatal )?error: (.*)$")
# A printed NSError ("error: Error Domain=...") is not one: interleaved output from two processes can leave such a
# line starting at "error:".
_BARE_ERROR = re.compile(r"^(?:[\w+.-]+: )?(?:fatal )?error: (?!Error Domain=)(.*)$")
_CRASH = re.compile(r"crashed|Restarting after unexpected exit, crash, or test timeout")
# xcodebuild's own verdict: `test` prints TEST SUCCEEDED or TEST FAILED, `test-without-building` (the --repeat runs, and the
# two runs of bundles_beside.py) the same with EXECUTE.
_VERDICT = re.compile(r"\*\* TEST (?:EXECUTE )?(?:SUCCEEDED|FAILED) \*\*")
# The build wrapper copies the agent's unread board messages into the log
# (bbs.py's describe_message): a header "#2491 finding from a to b, 10:02:11
# 17 Oct: topic", then the reply, files, and body lines, each indented two
# spaces, a blank line between messages. Their words are no xcodebuild output,
# and a message about a crash ("Test host crashed 9x") must not read as one.
_BOARD_HEADER = re.compile(r"^#\d+(?: \(unread\))? \S+ from \S+ to \S+, ")
# A line the build wrapper prints itself.
_WRAPPER_PREFIX = "[build-slot]"


def _without_board_messages(lines):
    """`lines`, a log's, less the board messages the build wrapper copied into it (_BOARD_HEADER, above): each runs
    from its header through its indented lines and the blank line after them, and the first other line is
    xcodebuild's again."""
    in_board_message = False
    for line in lines:
        if _BOARD_HEADER.match(line):
            in_board_message = True
            continue
        if in_board_message:
            if line.startswith("  ") or not line.strip():
                continue
            in_board_message = False
        yield line


def _swift_warnings(text: str, root: Path) -> Tuple[Tuple[str, str, str], ...]:
    """The Swift warnings in the log `text`, by make check's rule (Scripts/agents/swift_warnings.py, TL59), less those
    in a board message: each as (path, line, message), with the checkout `root` left off the path, once.

    The rule reads the log as grep does, split at its newlines only, so a line separator a test prints inside a line
    makes no warning of what follows it; summarize_log's lines, split by splitlines, would. A warning the compiler gives
    about its own settings has no file: its path is "<unknown>" and its line 0. Two warnings that differ only in their
    column read alike here, so they are listed once."""
    found = swift_warnings.in_log("\n".join(_without_board_messages(text.split("\n"))),
                                  (root, os.path.realpath(root)))
    parts = []
    for warning in found:
        # The location ends at the first ": warning: ": path, line, and column, or "<unknown>:0".
        location, message = warning.split(": warning: ", 1)
        path, number = location.rsplit(":", 2)[:2]
        parts.append((path, number, message.rstrip("\r")))
    return tuple(dict.fromkeys(parts))


def _run_succeeded(verdicts: Sequence[str]) -> bool:
    """Whether a log's `verdicts` (_VERDICT, in their order) say that its run passed. The last one is the run's: a log joined
    from shards holds each shard's and closes with its own, which is a failure when a shard is missing (TL135). Two runs
    beside each other have a TEST EXECUTE verdict each and none together, so there a failed first one counts too."""
    if not verdicts or "SUCCEEDED" not in verdicts[-1]:
        return False
    return "EXECUTE" not in verdicts[-1] or "** TEST EXECUTE FAILED **" not in verdicts


def _executed_without_tries(line: str, tests: int, skipped: int, failures: int) -> str:
    """`line` (an Executed line) with the counts of the tests' final outcomes in place of xcodebuild's, which
    count every try of a retried test; its times are kept."""
    seconds = re.search(r" in [\d.]+ \([\d.]+\) seconds", line)
    return (f"Executed {tests} tests, with {skipped} tests skipped and {failures} failures (0 unexpected)"
            + (seconds.group(0) if seconds else ""))


def summarize_log(text: str, root: Path) -> Summary:
    """Reads an xcodebuild log into a Summary.

    The last "Executed" line wins (several print, one per suite, the total
    last). A run of several test bundles prints one total for each bundle and
    none for the run, so there the bundles' totals are added up
    (test_bundles.py). A failed test is named by its failure or timeout
    line and gets the file, line and message of its first error line, or,
    when its time allowance came first, no file and the allowance's words
    (TL41). Compile
    errors are de-duplicated (xcodebuild prints errors twice). The Swift
    warnings are make check's, by its rule (_swift_warnings), read from the
    log as written. Everything else is read once the lines the app's own log
    lines cut in two are put back together (app_log_lines.rejoin, TL71): a
    passed try cut in two read as a failed one.
    """
    executed_line, executed, failures = None, 0, 0
    test_errors: Dict[str, Tuple[str, str, str]] = {}   # "Class.test" -> first (file, line, message); file "" for a timeout
    failed_order: List[str] = []
    errors: Dict[Tuple[str, str, str], None] = {}
    crash = None
    verdicts: List[str] = []
    # make check's rule reads the warnings from the log as it was written.
    written, text = text, app_log_lines.rejoin(text)
    lines = text.splitlines()
    # A board message the wrapper copied into the log is no xcodebuild output, however it speaks of crashes or results.
    for line in _without_board_messages(lines):
        match = _EXECUTED.match(line)
        if match:
            executed_line, executed, failures = match.group(1).strip(), int(match.group(2)), int(match.group(3))
            continue
        match = _VERDICT.search(line)
        if match:
            verdicts.append(match.group())
            continue
        match = _TEST_ERROR.match(line)
        if match:
            path, number, cls, test, message = match.groups()
            key = f"{cls}.{test}"
            test_errors.setdefault(key, (os.path.basename(path), number, message))
            if key not in failed_order:
                failed_order.append(key)
            continue
        timed_out = test_tries.TIMED_OUT.search(line)
        match = _TEST_FAILED.search(line) or timed_out
        if match:
            key = f"{match.group(1)}.{match.group(2)}"
            # On a line that two processes' output glued together, the allowance may name another test than the result.
            if timed_out and timed_out.group(1, 2) == match.group(1, 2):
                # A time allowance prints no error line, so its words are the test's message, in place of a location,
                # as the iPhone's summary gives them; an error line that came first stays the message (setdefault).
                why = ("exceeded execution time allowance of " + timed_out.group(3)).strip()
                test_errors.setdefault(key, ("", "", why))
            if key not in failed_order:
                failed_order.append(key)
            continue
        match = _COMPILE_ERROR.match(line)
        if match:
            errors.setdefault((os.path.basename(match.group(1)), match.group(2), match.group(3)))
            continue
        match = _BARE_ERROR.match(line)
        if match and not line.startswith("/"):
            errors.setdefault(("", "", match.group(1)))
            continue
        # A crash line is not a test's name or an assertion message.
        if crash is None and _CRASH.search(line) \
                and not line.startswith(("Test Case ", "Test Suite ", _WRAPPER_PREFIX)) \
                and ".swift:" not in line:
            crash = line.strip()[:240]
    retried: Tuple[str, ...] = ()
    # A run of several bundles closes each with its own Executed line and prints none for the run (test_bundles.py), so
    # the run's line adds up the bundles' lines. A log of one bundle keeps its last Executed line, as it always did.
    bundles = test_bundles.bundle_totals(lines)
    if executed_line is not None and test_bundles.adds_up(bundles, "\n".join(lines[-20:])):
        executed_line = test_bundles.run_line(bundles)
        executed = sum(totals.tests for totals in bundles.values())
        failures = sum(totals.failures for totals in bundles.values())
    if test_tries.has_retries(text):
        # A run that retries: its Executed line counts every try, so the tests' last results are read instead.
        found = test_tries.outcomes(text)
        retried = tuple(test_tries.retried_line(o) for o in test_tries.retried(found))
        # A deliberate iteration run (no retry) says so on a line of its own instead of listing retries.
        retried += tuple(filter(None, [test_tries.iterated_line(found)]))
        failed_order = [name for name, o in found.items() if o.result == "failed"]
        if found and executed_line is not None:
            executed, skipped, failures = test_tries.counts(found)
            executed_line = _executed_without_tries(executed_line, executed, skipped, failures)
    failed_tests = tuple((key,) + test_errors.get(key, ("", "", "")) for key in failed_order)
    return Summary(
        executed_line=executed_line, executed=executed, failures=failures, retried=retried,
        failed_tests=failed_tests, errors=tuple(errors), warnings=_swift_warnings(written, root),
        crash=crash, succeeded=_run_succeeded(verdicts),
        tail=tuple(l.strip() for l in lines if l.strip())[-3:])


def format_elapsed(seconds: float) -> str:
    """Plain words: '45 seconds', '5 minutes 12 seconds'."""
    seconds = int(round(seconds))
    minutes, rest = divmod(seconds, 60)
    return f"{minutes} minutes {rest} seconds" if minutes else f"{rest} seconds"


def format_summary(summary: Summary) -> List[str]:
    """The lines to print: Executed line, failed tests, errors, warnings, crash, log, verdict."""
    out = [summary.executed_line or "no tests ran"]
    for test, file, number, message in summary.failed_tests:
        # A message with no file is a time allowance's, worded as the iPhone's summary words one (TL41).
        where = f" at {file}:{number}: {message}" if file else f" at (no location): {message}" if message else ""
        out.append(f"FAILED {test}{where}")
    # A test that passed (or skipped) on a later try stays visible, though it does not fail the run.
    out.extend(summary.retried)
    for file, number, message in summary.errors[:MAX_ERRORS_SHOWN]:
        out.append(f"ERROR {file}:{number}: {message}" if file else f"ERROR {message}")
    if len(summary.errors) > MAX_ERRORS_SHOWN:
        out.append(f"and {len(summary.errors) - MAX_ERRORS_SHOWN} more")
    for file, number, message in summary.warnings:
        out.append(f"WARNING {file}:{number}: {message}")
    if summary.crash:
        out.append(f"CRASH the test host crashed or restarted: {summary.crash}")
    # A failure nothing above explains: show where the log ends.
    if not summary.passed and not (summary.failed_tests or summary.errors or summary.crash) \
            and summary.executed_line is None:
        out.extend(f"LOG {line}" for line in summary.tail)
    if summary.log_path:
        out.append(f"log: {summary.log_path}")
    verdict = "PASSED" if summary.passed else "FAILED"
    if summary.elapsed is not None:
        verdict += f" in {format_elapsed(summary.elapsed)}"
    out.append(verdict)
    return out
