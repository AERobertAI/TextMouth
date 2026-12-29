"""github_only.py: which Mac test classes hold tests that run on GitHub's Mac only (TL120).

A test that needs a window on the screen or an open menu calls `TestMachine.skipUnlessGitHubRunner`,
`skipUnlessMenusMayOpen` or `assertOnlyTheAnswerActs`, and skips on every other Mac. A run on the development
Mac reports it as skipped, so a class can look green there though its new test has never run. This module
finds those classes by reading the source (run-area.py --github-only), and reads the skipped tests of a run's
log (run-area.py --changed), so that a run says what it left out.

A class counts when a line of its own declarations, or of a helper it calls, skips it. Three kinds of helper
are followed, each a function that itself skips or calls another such function:
  * one declared outside any class, in an `extension XCTestCase`, `extension TestMachine` or at the top
    level: every class that calls it counts;
  * one of a class: the class counts for its own direct call, and a subclass counts with it;
  * any of these reached through another (the closure is followed to its end).

It is a reading of the source, not of Swift: a skip behind a condition that never holds still counts, and
a helper reached through a closure stored in a value is missed.

Python 3 standard library only.
"""

import re
from pathlib import Path

import difflint
import testkit
import test_tries  # testkit puts the agents' folder on the path

# The three calls that make a test skip on every Mac but GitHub's.
SKIP_CALLS = ("skipUnlessGitHubRunner", "skipUnlessMenusMayOpen", "assertOnlyTheAnswerActs")

# The end of the message of every skip those calls make (HostedTestIsolationSupport.swift).
SKIP_REASON = "so it runs on GitHub's runner only"

# A function's declaration, and its name, wherever it is indented.
_FUNCTION = re.compile(r"\bfunc\s+(\w+)")

# The types whose functions every test class may call, so that a helper in one of their extensions is shared.
_SHARED_TYPES = frozenset({"XCTestCase", "XCTest", "TestMachine"})


def _call_pattern(names):
    """A pattern that finds a call of any of `names`: the name, then `(` or a trailing closure's `{`, and not the
    declaration of it. A call through an object (`panel.ask(`) is another function, but one through `TestMachine`
    or `self` is this one."""
    alternatives = "|".join(sorted(map(re.escape, names)))
    return re.compile(rf"(?<!func )(?:(?<!\.)|(?<=TestMachine\.)|(?<=self\.))\b(?:{alternatives})\b\s*[({{]")


def _scopes(code):
    """For each line of `code` (a file's masked lines), the name of the column-0 class or extension that holds it,
    or None for the top level and for a struct or enum: the scopes testkit.hosted_test_classes reads."""
    found, current = [], None
    for line in code:
        if line.startswith("}"):
            found.append(current)
            current = None
            continue
        if line[:1] not in ("", " ", "\t", "#"):
            match = testkit._DECLARATION.match(line)
            if match:
                kind, name, _rest = match.groups()
                current = name if kind in ("class", "extension") else None
            elif not line.startswith("@"):
                current = None
        found.append(current)
    return found


def _functions(code, scopes):
    """Each function of a file as (name, scope, text of its body): from its declaration to the brace that closes it.
    A declaration with no body (a protocol's requirement) has none."""
    for start, line in enumerate(code):
        match = _FUNCTION.search(line)
        if not match:
            continue
        depth, opened, body = 0, False, []
        for number in range(start, len(code)):
            text = code[number]
            if not opened and number > start and _FUNCTION.search(text):
                break  # the next function began before this one's brace
            body.append(text)
            depth += text.count("{") - text.count("}")
            opened = opened or "{" in text
            if opened and depth <= 0:
                break
        if opened:
            # What follows the first brace, so the name in the declaration is no call of itself.
            yield match.group(1), scopes[start], "\n".join(body).split("{", 1)[1]


def _superclasses(code):
    """{class: its superclass's name} for the classes declared at column 0 in a file."""
    found = {}
    for line in code:
        match = testkit._DECLARATION.match(line)
        if match and match.group(1) == "class":
            parent = re.match(r"\s*:\s*([A-Za-z_][\w.]*)", match.group(3))
            if parent:
                found[match.group(2)] = parent.group(1)
    return found


def classes_with_github_only(root: Path, folders=testkit.MAC_TEST_FOLDERS):
    """The runnable classes of the Mac's test bundles that hold a test which skips on every Mac but GitHub's, as a
    set of names."""
    files = {}
    for folder in folders:
        for source in sorted((root / folder).glob("*.swift")):
            code = difflint.mask_swift(source.read_text(encoding="utf-8", errors="replace")).code
            files[source] = (code, _scopes(code))
    classes = testkit.mac_test_classes(root)

    # The shared helpers, closed over: a function that no test class declares and that skips, or calls one that does.
    functions = [found for code, scopes in files.values() for found in _functions(code, scopes)]
    shared = set(SKIP_CALLS)
    while True:
        calls = _call_pattern(shared)
        added = {name for name, scope, body in functions
                 if not name.startswith("test") and (scope is None or scope in _SHARED_TYPES)
                 and name not in shared and calls.search(body)}
        if not added:
            break
        shared |= added

    # The classes whose own lines call a skip or a shared helper (their declarations and extensions alike).
    calls = _call_pattern(shared)
    holding, parents = set(), {}
    for code, scopes in files.values():
        parents.update(_superclasses(code))
        # A helper's own call inside `extension XCTestCase` or `TestMachine` is not a test class's.
        holding.update(scope for line, scope in zip(code, scopes)
                       if scope and scope not in _SHARED_TYPES and calls.search(line))

    def inherits(name, seen=()):
        """Whether the class or one of the classes it derives from skips."""
        parent = parents.get(name)
        return name in holding or bool(parent and parent not in seen and inherits(parent, seen + (name,)))

    return {name for name, hosted in classes.items() if hosted.runnable and inherits(name)}


def classes_declared_in(root: Path, paths):
    """The names of the classes that the files `paths` declare or extend, at column 0."""
    found = set()
    for path in paths:
        try:
            code = difflint.mask_swift((root / path).read_text(encoding="utf-8", errors="replace")).code
        except OSError:
            continue  # a file the branch deleted holds no test any more
        found.update(scope for scope in _scopes(code) if scope)
    return found


def skipped_classes(log_text: str):
    """The classes of which a run's log says a test skipped because it runs on GitHub's Mac only, sorted."""
    return sorted({owner for owner, _test, reason in test_tries.SKIP_LINE.findall(log_text) if SKIP_REASON in reason})
