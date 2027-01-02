#!/usr/bin/env python3
"""ui-loop-lint: find the lines a branch ADDS to the interface tests that search with
`for _ in 0..<n where <condition> { step }`.

Such a loop does not stop when its condition holds: it skips the body, but it asks the
condition again on every turn left. In an interface test each ask queries the app (0.2 to
1.5 seconds on GitHub's simulator), so a search that succeeded early went on asking for
minutes: gate B1b's Arabic language test spent about 100 seconds that way and ran past its
5 minutes (Q64). The helper `TextMouthUITestCase.repeatUntil` (and `repeatUntilOrStopped`,
for a step that can give up) does the step until the condition holds, at most n times, and
never asks again once it does.

A `for` loop over a real collection with a `where` filter (`for title in titles where ...`)
is not the search, and is not flagged: the rule looks for the `_` that discards the count.

Usage (from anywhere inside the repository):
    python3 Scripts/test/ui-loop-lint.py                  # lines added since main
    python3 Scripts/test/ui-loop-lint.py --base team/testkit
    python3 Scripts/test/ui-loop-lint.py --all            # list every such loop
    python3 Scripts/test/ui-loop-lint.py --selftest

Exit status: 0 no finding, 1 findings, 2 a usage or git problem. A line may be excused with
a trailing `// lint-ok: <reason>` comment. The engine is Scripts/test/difflint.py; this file
holds only the rule.
"""

import os
import sys

# The engine lives beside this script (and importing it must not leave a
# __pycache__ folder in the repository).
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import difflint  # noqa: E402
from difflint import ERROR, Rule  # noqa: E402

# The folders of the iPhone's and the Mac's interface tests.
DEFAULT_PATHS = ["TextMouthiOSUITests", "TextMouthMacUITests"]

RULES = [
    Rule("ui-test-for-where",
         ERROR,
         # `for _ in <range or sequence> where`: a loop whose variable is discarded is a count of tries, and a
         # `where` on it is a condition asked on every turn.
         r"\bfor\s+_\s+in\b[^{]*\bwhere\b",
         "a `for _ in … where` loop asks its condition on every turn left after it holds, and in an interface test "
         "each ask queries the app (Q64): use `Self.repeatUntil(<condition>, atMost: n) { <step> }` "
         "(`repeatUntilOrStopped` when the step can give up), from the iPhone's TextMouthUITestCase; "
         "in the Mac's tests, which have no such helper, leave the loop with `break`"),
]

# (rule name, snippet that must hit, snippet that must not)
SELFTEST_CASES = [
    ("ui-test-for-where", "for _ in 0..<15 where !isReady() {", "for _ in 0..<15 {"),
    ("ui-test-for-where", "            for _ in 0..<3 where button.exists && (button.value as? String) != \"x\" {",
     "for title in titles where !done(title) {"),
    ("ui-test-for-where", "for _ in 0...n where !(a.exists && a.isHittable) { app.swipeUp() }",
     "Self.repeatUntil(a.exists, atMost: 3) { app.swipeUp() }"),
    ("ui-test-for-where", "for _ in 0..<20 where !syncNow.waitForExistence(timeout: 3) {",
     "// for _ in 0..<20 where !isReady() { was the old loop"),
    # A where that belongs to a later statement, not the loop's header, is not the loop.
    ("ui-test-for-where", "for _ in 0..<2 where !a() {", "for _ in 0..<2 { let x = y; func f<T>(_ t: T) where T: P {} }"),
]


def selftest():
    """Run every canned case; print failures; return True when all pass."""
    failures = []

    def rules_hit(snippet):
        hits = difflint.lint_file("snippet.swift", snippet, RULES)
        return {h.rule for h in hits if not h.suppressed}

    for rule, must_hit, must_not in SELFTEST_CASES:
        if rule not in rules_hit(must_hit):
            failures.append(f"{rule} should hit: {must_hit!r}")
        if rule in rules_hit(must_not):
            failures.append(f"{rule} should not hit: {must_not!r}")

    # Every rule has at least one case.
    covered = {case[0] for case in SELFTEST_CASES}
    for rule in RULES:
        if rule.name not in covered:
            failures.append(f"{rule.name} has no selftest case")

    # A reviewed line is excused with a reason, and only with one.
    hits = difflint.lint_file("s.swift", "for _ in 0..<2 where !a() { // lint-ok: a is a flag, no query", RULES)
    if not (len(hits) == 1 and hits[0].suppressed):
        failures.append("lint-ok with a reason should suppress")
    hits = difflint.lint_file("s.swift", "for _ in 0..<2 where !a() { // lint-ok:", RULES)
    if not (len(hits) == 1 and not hits[0].suppressed):
        failures.append("lint-ok without a reason must not suppress")

    # A string or a block comment hides its text, and only the added lines are checked.
    hits = difflint.lint_file("s.swift", 'let s = "for _ in 0..<3 where x {"\n/* for _ in 0..<3 where x { */', RULES)
    if hits:
        failures.append(f"a string or a block comment should hide hits: {hits}")
    hits = difflint.lint_file("s.swift", "for _ in 0..<2 where !a() {\nfor _ in 0..<2 where !b() {", RULES, only_lines={2})
    if [h.line for h in hits] != [2]:
        failures.append("only_lines should limit the check")

    for failure in failures:
        print(f"selftest FAILED: {failure}")
    if not failures:
        print(f"ui-loop-lint selftest: all {len(SELFTEST_CASES)} rule cases passed")
    return not failures


if __name__ == "__main__":
    sys.exit(difflint.main(
        RULES, DEFAULT_PATHS, sys.argv[1:], selftest=selftest,
        description="Find interface-test loops a branch adds that go on asking their "
                    "condition after it holds (`for _ in … where`)."))
