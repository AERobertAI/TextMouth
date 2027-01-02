#!/usr/bin/env python3
"""a11y-lint: find the SwiftUI lines a branch ADDS that a VoiceOver or braille
user could not use.

The developer is blind. Every control must be keyboard-operable, every value
spoken, nothing conveyed by sight alone, and every wording pinned by a test.
Hosted windows often do not expose accessibility to a test, so "does this new
view have a label" cannot be tested by running it. This script reads the
SwiftUI sources instead, in seconds, and only on lines the branch added (so
old code never complains and no baseline file is needed).

Usage (from anywhere inside the repository):
    python3 Scripts/test/a11y-lint.py                  # lines added since main
    python3 Scripts/test/a11y-lint.py --base team/testkit
    python3 Scripts/test/a11y-lint.py --all --counts   # audit all existing views
    python3 Scripts/test/a11y-lint.py --selftest

Exit status: 0 no ERROR (with --strict: no REVIEW either), 1 findings, 2 a
usage or git problem. A hit may be excused on its own line with a trailing
`// lint-ok: <reason>` comment (the reason is required and counted).

The engine is Scripts/test/difflint.py; this file holds only the rules. The
rules read the comment-and-string-masked code of the whole file, so they can
look at the modifiers around a hit (a SwiftUI view's accessibility modifiers
sit on the lines after it).
"""

from functools import lru_cache
import os
from pathlib import Path
import re
import sys

# The engine lives beside this script (and importing it must not leave a
# __pycache__ folder in the repository).
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import difflint  # noqa: E402
from difflint import ERROR, REVIEW, Rule  # noqa: E402
from swiftui_shape import (  # noqa: E402
    PRESENTATION, VIEW, VIEW_PROTOCOL, after_group, helper_bodies, platform_lines, view_bodies, without_views)

# The SwiftUI the app shows: its views, the menus, and, since the iOS port's
# phase 0 (November 3, 2026), the platform folders, where views only one app
# compiles now live (TextMouth/Platform/macOS/Views/, TextMouth/Platform/iOS/);
# and, since the iPhone's interface began (November 7, 2026), the iPhone's own
# shared folder, TextMouth/Phone/, whose plain types hold its words.
# The shared password presenter lives beside its model, outside Views.
DEFAULT_PATHS = ["TextMouth/Views", "TextMouth/App/MenuCommands.swift", "TextMouth/Platform", "TextMouth/Phone",
                 "TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift"]


# ---------------------------------------------------------------------------
# Reading the shape of SwiftUI code: brackets, modifier chains, statements
# ---------------------------------------------------------------------------

OPENERS = "({["
CLOSERS = ")}]"

# The standard controls: a control that VoiceOver cannot see is unusable.
CONTROL_NAMES = (r"Button|Toggle|TextField|SecureField|Picker|Slider|Stepper|"
                 r"DatePicker|TextEditor")
CONTROL_CALL = re.compile(r"\b(?:" + CONTROL_NAMES + r")\s*[({]")
CONTROL_AT_START = re.compile(r"^\s*(?:" + CONTROL_NAMES + r")\s*[({]")

# A view whose label closure is named by a Text inside it, or that carries its
# own title: an Image inside one of these is described by the text beside it.
SELF_NAMING_OWNERS = re.compile(
    r"^\s*(?:Label|Button|Menu|NavigationLink|Link|Toggle|Picker|DisclosureGroup|Section)\b")


def indent_of(line):
    """The number of leading spaces of a (code-view) line."""
    return len(line) - len(line.lstrip(" "))


def non_blank_after(lines, index, count):
    """The `count` non-blank code lines after line `index`, as one string."""
    found = []
    for line in lines[index + 1:]:
        if line.strip():
            found.append(line)
            if len(found) == count:
                break
    return "\n".join(found)


def non_blank_before(lines, index, count):
    """The `count` non-blank code lines before line `index`, as one string."""
    found = []
    for line in reversed(lines[:index]):
        if line.strip():
            found.append(line)
            if len(found) == count:
                break
    return "\n".join(reversed(found))


def match_open(lines, index):
    """For a line that starts with closing brackets (`}`, `})`, `} label: {`),
    the index of the line holding the opener of the first of them, or None.

    Counts only the leading run of closers on the line itself (anything after
    it, such as the `{` of `} label: {`, opens a new group that does not
    concern the match), then walks back across earlier lines."""
    stripped = lines[index].lstrip()
    depth = 0
    for char in stripped:
        if char in CLOSERS:
            depth += 1
        else:
            break
    if depth == 0:
        return None
    for j in range(index - 1, max(-1, index - 400), -1):
        for char in reversed(lines[j]):
            if char in CLOSERS:
                depth += 1
            elif char in OPENERS:
                depth -= 1
                if depth == 0:
                    return j
    return None


def chain_head(lines, index):
    """The index of the line where the view that line `index` modifies begins.

    SwiftUI writes a view and then its modifiers, one per line:

        Button { ... } label: { ... }
            .accessibilityHidden(true)       <- starts with `.`: go up

    A line that starts with `.` is a modifier, so the view starts higher; a
    line that starts with a closing bracket ends a closure, so the walk jumps
    to the line that opened it and carries on from there."""
    i = index
    for _ in range(400):
        stripped = lines[i].lstrip()
        if stripped[:1] == ".":
            pass                                  # a modifier: the view is above
        elif stripped[:1] in CLOSERS and stripped:
            opener = match_open(lines, i)
            if opener is None or opener >= i:
                return i
            i = opener
            continue                              # judge the opener line itself
        elif i != index or stripped:
            return i                              # a line that starts a view
        # Step up to the previous non-blank line.
        i -= 1
        while i > 0 and not lines[i].strip():
            i -= 1
        if i < 0:
            return index
    return index


def statement_extent(lines, index, start_col=0):
    """The text and last line index of the call that begins at `start_col` of
    line `index`: its parentheses and trailing closures, up to the point the
    next token is not another closure.

    `Button(action: x) { label } ` and `Button { x } label: { label }` each
    return as one piece."""
    depth = 0
    parts = []
    j = index
    col = start_col
    seen_bracket = False
    while j < len(lines) and j < index + 120:
        line = lines[j]
        k = col
        while k < len(line):
            char = line[k]
            if char in OPENERS:
                depth += 1
                seen_bracket = True
            elif char in CLOSERS:
                depth -= 1
                if depth <= 0 and seen_bracket:
                    # The call may go on in a trailing closure: look ahead.
                    rest = line[k + 1:] + "\n" + "\n".join(lines[j + 1:j + 4])
                    following = rest.lstrip()
                    if not (following.startswith("{") or following.startswith("label:")
                            or following.startswith("(")):
                        parts.append(line[col:k + 1])
                        return "\n".join(parts), j
            k += 1
        parts.append(line[col:])
        j += 1
        col = 0
    return "\n".join(parts), min(j, len(lines) - 1)


def modifier_chain_after(lines, end_index, base_indent, limit=40):
    """The text of the modifier lines that follow a statement ending on line
    `end_index` and begin at the statement's own indent (or deeper).

    A modifier at the statement's indent starts with `.`; deeper lines are the
    bodies of those modifiers' closures. The chain ends at the first line that
    is shallower, or at the same indent and not a modifier."""
    found = []
    for line in lines[end_index + 1:end_index + 1 + limit]:
        if not line.strip():
            continue
        indent = indent_of(line)
        if indent < base_indent:
            break
        if indent == base_indent and line.lstrip()[:1] not in (".", "}", ")"):
            break
        found.append(line)
    return "\n".join(found)


def modifier_chain_around(lines, index):
    """The text of the modifiers chained to the modifier on line `index`: the
    lines at its indent that start with `.`, above and below, and the lines
    nested under them."""
    base = indent_of(lines[index])
    above = []
    for j in range(index - 1, max(-1, index - 60), -1):
        line = lines[j]
        if not line.strip():
            continue
        if indent_of(line) < base:
            break
        if indent_of(line) == base and line.lstrip()[:1] not in (".", "}", ")"):
            break
        above.append(line)
    below = modifier_chain_after(lines, index, base)
    return "\n".join(list(reversed(above)) + [lines[index], below])


def enclosing_openers(lines, index, col):
    """The line indexes of the brackets that enclose position `col` of line
    `index`, nearest first (for the Image-inside-a-Button question)."""
    found = []
    depth = 0
    for j in range(index, max(-1, index - 400), -1):
        text = lines[j][:col] if j == index else lines[j]
        for char in reversed(text):
            if char in CLOSERS:
                depth += 1
            elif char in OPENERS:
                if depth == 0:
                    found.append(j)
                else:
                    depth -= 1
        if len(found) >= 6:
            break
    return found


def column_of(line, pattern):
    """The column where regex `pattern` first matches on `line`, or 0."""
    match = re.search(pattern, line)
    return match.start() if match else 0


# ---------------------------------------------------------------------------
# Excuses for the rules: True means "this hit is fine"
# ---------------------------------------------------------------------------

# What makes a tap-only row operable by VoiceOver. A view hidden from
# VoiceOver is included: VoiceOver never sees its tap gesture, so the row's
# parent must offer the actions (as SubstitutionRuleRow does); the hidden
# view is a drawing, not a control.
TAP_ACCESSIBLE = re.compile(
    r"\.accessibilityAddTraits\([^)]*isButton|\.accessibilityActions?\b|\.accessibilityElement\(|"
    r"\.accessibilityHidden\(\s*true\s*\)")
INSIDE_BUTTON = re.compile(r"\bButton\s*[({]")


def tap_has_accessible_route(lines, index):
    """An `.onTapGesture` is excused when the view also declares itself a
    button, offers accessibility actions, or builds its own accessibility
    element: in the modifiers chained to it (the lines at its indent that
    start with `.`, above and below, with the closures nested in them), or
    when it sits inside a Button (the 3 lines above open one). The next-8-lines
    window of the brief is narrowed to the chain: it also caught the NEXT
    sibling's modifiers."""
    if TAP_ACCESSIBLE.search(lines[index] + "\n" + modifier_chain_around(lines, index)):
        return True
    return INSIDE_BUTTON.search(non_blank_before(lines, index, 3)) is not None


def hides_a_control(lines, index):
    """Inverse excuse of `hidden-control`: True when the `.accessibilityHidden`
    on this line hides a standard control, on the same line or at the head of
    the modifier chain it ends."""
    line = lines[index]
    before = line[:column_of(line, r"\.accessibilityHidden")]
    if CONTROL_CALL.search(before):
        return True
    head = chain_head(lines, index) if line.lstrip()[:1] == "." else index
    return CONTROL_AT_START.match(lines[head]) is not None


def field_is_named(lines, index):
    """A control with an empty title is excused when an accessibility label
    follows within 6 code lines."""
    return re.search(
        r"\.accessibilityLabel\(", lines[index] + "\n" + non_blank_after(lines, index, 6)) is not None


# What a modifier chain may say to make an Image or a container harmless:
# hidden from VoiceOver, or its children folded away.
HIDES_OR_FOLDS = re.compile(
    r"\.accessibilityHidden\(\s*true\s*\)|\.accessibilityElement\(\s*children:\s*\.ignore")
LABELLED = re.compile(r"\.accessibilityLabel\(")
# `Button("Title")` or `Button(title)`: the title names the button.
TITLED_BUTTON = re.compile(r"\s*\w+\(\s*(?:\"|\w[\w.]*\s*[,)])")


def call_and_modifiers(lines, index, col):
    """Split the call that begins at `col` of line `index` into its own text
    (brackets and trailing closures) and its modifiers (the rest of the line
    it ends on, and the chain of modifier lines after it). Returns both."""
    extent, end = statement_extent(lines, index, col)
    chain = modifier_chain_after(lines, end, indent_of(lines[index]))
    return extent, lines[end] + "\n" + chain


def image_is_accounted_for(lines, index):
    """An Image is excused when its own modifiers hide or label it, or an
    enclosing view does: a Label (its icon), a titled or Text-bearing Button,
    Menu, or link (the text names it), or a container that is hidden or folds
    its children away."""
    col = column_of(lines[index], r"\bImage\((?:systemName:|\")")
    own, own_modifiers = call_and_modifiers(lines, index, col)
    if HIDES_OR_FOLDS.search(own_modifiers) or LABELLED.search(own_modifiers):
        return True
    for opener in enclosing_openers(lines, index, col):
        if re.search(r"\bicon:\s*\{", lines[opener]):
            return True                         # Label { ... } icon: { Image }
        head = chain_head(lines, opener)
        # The owner's own body, and the modifiers chained after it: hiding or
        # labelling counts only when chained to the owner, not when found
        # inside its body (a hidden sibling in the body hides nothing here).
        body, modifiers = call_and_modifiers(lines, head, indent_of(lines[head]))
        if HIDES_OR_FOLDS.search(modifiers):
            return True
        if re.match(r"\s*Button\b", lines[head]):
            return True                         # `icon-only-button` judges the Button
        if SELF_NAMING_OWNERS.match(lines[head]) and (
                re.search(r"\b(?:Text|Label)\(", body)
                or TITLED_BUTTON.match(lines[head].lstrip())
                or LABELLED.search(modifiers)):
            return True
    return False


def button_is_not_icon_only(lines, index):
    """The excuse of `icon-only-button`: True when the Button on this line has
    no Image, or has Text, a Label, a string title, or an accessibility label
    (in its closure or in the modifiers after it)."""
    col = column_of(lines[index], r"\bButton\s*[({]")
    extent, modifiers = call_and_modifiers(lines, index, col)
    if not re.search(r"\bImage\(", extent):
        return True                             # no icon, so not icon-only
    if re.search(r"\b(?:Text|Label)\(", extent) or TITLED_BUTTON.match(extent):
        return True
    return LABELLED.search(extent + "\n" + modifiers) is not None


def font_size_is_for_an_icon(lines, index):
    """A fixed font size on an Image sizes a symbol, not text: excused."""
    head = chain_head(lines, index) if lines[index].lstrip()[:1] == "." else index
    return "Image(" in lines[head] or "Image(" in lines[index]


def presents_from_one_view(lines, index):
    """The excuse of `section-sheet`: True when what the modifier on this line belongs to is no Section or ForEach."""
    return re.match(r"\s*(?:Section|ForEach)\b", lines[chain_head(lines, index)]) is None


# Match the SwiftUI presentation, not a factory like SleepTimerView.sheet(for:).
# Check named sheets too: adding another case to an existing switch needn't
# change the line with the .sheet modifier.
SHEET = re.compile(PRESENTATION + r"|\bstruct\s+(\w+Sheet)\b[^:{]*:\s*" + VIEW_PROTOCOL)
KEY_USE = re.compile(r"\.keyboardShortcut\s*\(\s*(?:Self\.|self\.)?(\w+)\s*(?:\(([^()]*)\))?\s*\)")
ESCAPE_KEY = (r"(?:(?:KeyboardShortcut)?\.cancelAction\b|"
              r"(?:KeyboardShortcut\s*\(\s*)?\.escape\s*,\s*modifiers:\s*\[\s*\])")
ESCAPE = re.compile(
    r"\.keyboardShortcut\s*\(\s*" + ESCAPE_KEY +
    r"|\bSilentKeyEquivalent\s*\(\s*key:\s*\.escape\b|\.onExitCommand\s*[{(]"
    r"|\bshortcut:\s*\.cancelAction\b")  # Import and recovery pass the key to a button builder.
CONDITIONAL_KEY = r"\s*((?:[^(){}?]|\([^(){}?]*\))+?)\s*\?\s*(?:(nil)\s*:\s*)?" + ESCAPE_KEY
OPTIONAL_ESCAPE = re.compile(r"\.keyboardShortcut\s*\(" + CONDITIONAL_KEY)
BRANCH = re.compile(r"(?<!#)\b(if|switch)\s+([^{}]*)\{")
ELSE = re.compile(r"\s*else\s*(?:(if)\s+[^{}]*)?\{")
CASE_OR_BRACE = re.compile(r"\b(?:case\s+[^{}:]+|(?:@unknown\s+)?default)\s*:|[{}]")


def switch_cases(body):
    """Separate a switch's rendered alternatives, leaving nested switches inside their own cases."""
    depth = 0
    start = None
    for token in CASE_OR_BRACE.finditer(body):
        if token.group() == "{":
            depth += 1
        elif token.group() == "}":
            depth -= 1
        elif depth == 0:
            if start is not None:
                yield body[start:token.start()]
            start = token.end()
    if start is not None:
        yield body[start:]


def only_content(before, after):
    """Is this the whole view builder, possibly wrapped in a transparent Group?"""
    if not before.strip() and not after.strip():
        return True
    # The import questions are grouped so the presenter can apply
    # modifiers to both. No sibling may precede or follow that group.
    if not re.fullmatch(r"\s*Group\s*\{\s*", before) or not after.lstrip().startswith("}"):
        return False
    tail = after.lstrip()[1:].strip()
    while tail.startswith("."):
        modifier, _ = statement_extent(tail.split("\n"), 0)
        tail = tail[len(modifier):].strip()
    return not tail


def view_branches(body, whole_sheet):
    """Separate always-present content from each group of mutually exclusive views."""
    siblings, alternatives = [], []
    start = 0
    while match := BRANCH.search(body, start):
        siblings.append(body[start:match.start()])
        start = after_group(body, match.end())
        inside = body[match.end():start - 1]
        if match[1] == "switch":
            alternatives.append((None, list(switch_cases(inside))))
            continue
        arms = [inside]
        while other := ELSE.match(body, start):
            start = after_group(body, other.end())
            arms.append(body[other.end():start - 1])
            if not other[1]:  # The final else completes this chain.
                break
        else:
            # Index recovery unwraps the sheet's entire content. The only
            # child of a nested stack or helper can still be an optional footer.
            whole = whole_sheet and only_content(body[:match.start()], body[start:])
            if not whole or not re.match(r"let\b", match[2]):
                arms.append("")
        alternatives.append((match[2].strip() if len(arms) == 2 else None, arms))
    siblings.append(body[start:])
    return "\n".join(siblings), alternatives


# Track the states in which Escape is missing. Each path lists the
# (condition, value) pairs that must hold together. An empty path has
# no requirements. An empty set of paths means no gap in the bindings.
ALL_STATES = {frozenset()}


def together(groups):
    """Combine simultaneous requirements, discarding only contradictory paths."""
    paths = ALL_STATES
    for group in groups:
        paths = {left | right for left in paths for right in group
                 if all((test, not value) not in left for test, value in right)}
        if not paths:
            break
    return paths


def when(test, value):
    """Describe when a flag or a simple Swift condition has the given value."""
    test = test.strip()
    if test in ("true", "false"):
        return ALL_STATES if value == (test == "true") else set()
    if re.fullmatch(r"\([^()]*\)", test):
        return when(test[1:-1], value)
    # An AND must have every term true. An OR must have every term
    # false to be false. Leave more complex expressions intact.
    if not re.search(r"[()]", test):
        for operator in ("||", "&&"):
            if operator in test:
                parts = [when(term, value) for term in test.split(operator)]
                require_all = value if operator == "&&" else not value
                return together(parts) if require_all else set.union(*parts)
    if re.fullmatch(r"!\s*(?:[\w.]+|\([^()]*\))", test):
        return when(test[1:], not value)
    # A successful optional binding and an explicit non-nil check
    # refer to the same state in Feed Info.
    if binding := re.fullmatch(r"let\s+(\w+)(?:\s*=\s*([\w.]+))?", test):
        test = (binding[2] or binding[1]) + " != nil"
    return {frozenset([(test.removeprefix("self."), value)])}


def arguments(call):
    """Read simple labelled flags and bindings, including a negated flag."""
    return dict(re.findall(r"\b(\w+)\s*:\s*\$?(!?[\w.]+)\s*(?=[,)]|$)", call))


def caller_gaps(paths, bindings, *, child=False):
    """Express a child's missing shortcuts in terms of the caller's arguments."""
    translated = set()
    for path in paths:
        # A separate view's private state can vary independently. Helpers
        # in the same view share the caller's flags without an argument.
        translated.update(together(when(bindings.get(test, test), value)
                                   for test, value in path if not child or test in bindings))
    return translated


def view_arguments(name, call, body):
    """Connect a nested view's conditional shortcuts to the enclosing sheet."""
    flags = arguments(call)
    if name == "LibraryFolderPicker":
        # The picker mirrors showNewFolder to the owner's binding.
        if "isMakingFolder" in flags:
            flags["showNewFolder"] = flags["isMakingFolder"]
        if not re.search(r"\bisDisabled\s*:", call):
            flags["isDisabled"] = "false"
        # Move disables the picker and the whole sheet's dismissal
        # together. Check the handoff while dismissal is available.
        disabled = flags.get("isDisabled")
        if disabled and f".disabled({disabled})" in body and f".interactiveDismissDisabled({disabled})" in body:
            flags["isDisabled"] = "false"
    return flags


def branch_gaps(test, gaps):
    """Each switch case must work. For an if, keep the condition with each arm's gaps."""
    if not test:
        return set.union(*gaps) if gaps else ALL_STATES
    yes, no = gaps
    if yes == no:
        return yes
    return together([when(test, True), yes]) | together([when(test, False), no])


def sheet_content(statement):
    """Isolate the trailing view builder, skipping arguments such as onDismiss."""
    tail = statement[after_group(statement, statement.index("(") + 1, "()"):].strip()
    if tail.startswith("{"):
        return re.sub(r"^\s*\w+\s+in\b", "", tail[1:-1])
    return statement[1:]  # An explicit content: argument still belongs to this sheet.


@lru_cache(maxsize=1)
def mac_views():
    """Index named views once, including the collection questions that live beside their model."""
    root = Path(__file__).resolve().parents[2] / "TextMouth"
    bodies = {}
    for folder in ("Views", "Platform/macOS/Views", "ViewModels"):
        for path in sorted((root / folder).rglob("*.swift")):
            source = path.read_text(encoding="utf-8")
            if VIEW.search(source):
                lines = difflint.mask_swift(source).code
                bodies.update(view_bodies("\n".join(platform_lines(lines, "macOS"))))
    return bodies


def sheet_has_escape(lines, index):
    """Start at the presentation or view body. Unused helpers cannot close a sheet (FU78)."""
    match = SHEET.search(lines[index])
    if not match:  # An iPhone-only presentation in shared code.
        return True
    code = "\n".join(lines)
    views = {**mac_views(), **dict(view_bodies(code))}

    def named_view(name, seen, whole_sheet=False):
        """Follow a child once per path. The uncancellable audio writer closes itself."""
        if name not in views or name in seen:
            return ALL_STATES
        if name == "AudioEditorProgressSheet" and not CONTROL_CALL.search(views[name]):
            return set()
        gaps = rendered(views[name], seen | {name}, whole_sheet)
        if name == "AudioEditorMarkersSheet":
            # isRenaming means one of the two lists has a selected row.
            # Require Escape in both kinds of row while Close has no key.
            return caller_gaps(gaps, {"isRenaming": "renaming == marker.id || renamingChapter == start"})
        return gaps

    def rendered(declarations, seen, whole_sheet, content=None):
        """Find paths without Escape through a view and its reachable helpers."""
        # A nested view has its own 'body'. Index it as a child, without
        # letting its declaration replace the parent's entry point.
        if content is None:
            declarations = without_views(declarations)
        helpers, keys = helper_bodies(declarations)

        def scan(body, active, whole=False):
            """Escape is missing only where every simultaneous child lacks it."""
            # A child sheet's Cancel can never close its parent.
            for child in reversed(list(re.finditer(PRESENTATION, body, re.MULTILINE))):
                call, _ = statement_extent(body[child.start():].split("\n"), 0)
                body = body[:child.start()] + body[child.start() + len(call):]
            plain, choices = view_branches(body, whole)
            if ESCAPE.search(plain):
                return set()
            # 'editing ? nil : .cancelAction' leaves a gap when editing
            # is true. The reversed ternary leaves one when it is false.
            parts = [when(test, bool(nil)) for test, nil in OPTIONAL_ESCAPE.findall(plain)]
            for key, args in KEY_USE.findall(plain):
                if key in keys and re.search(ESCAPE_KEY, keys[key]):
                    if conditional := re.match(CONDITIONAL_KEY, keys[key].strip().removeprefix("return ")):
                        parts.append(caller_gaps(when(conditional[1], bool(conditional[2])), arguments(args)))
                    elif "nil" not in keys[key]:
                        return set()
            for test, arms in choices:
                parts.append(branch_gaps(test, [scan(arm, active) for arm in arms]))
            # A named view can be initialized with a trailing closure alone.
            for child in re.finditer(r"\b([A-Z]\w*)\s*(?:[({]|\.sheet\()", plain):
                name = child[1]
                if name in views:
                    call, _ = statement_extent(plain[child.start():].split("\n"), 0)
                    gaps = named_view(name, seen, whole and body.strip() == call)
                    parts.append(caller_gaps(gaps, view_arguments(name, call, plain), child=True))
            # 'footer' and 'self.footer' are local references. A member
            # of some other value ('model.footer') is not.
            references = set(re.findall(r"(?<![.\w])(?:self\.)?(\w+)", plain))
            root = body.strip().removeprefix("self.")
            for name in (references & helpers.keys()) - active:
                # A helper can unwrap the entire presentation only if
                # the view builder contains just that property or call.
                only = whole and root == name
                if whole and root.startswith(name + "("):
                    only = statement_extent(root.split("\n"), 0)[0] == root
                parts.append(scan(helpers[name], active | {name}, only))
            return together(parts)

        return scan(content if content is not None else helpers.get("body", ""), {"body"}, whole_sheet)

    if match[1]:
        return not named_view(match[1], set(), whole_sheet=True)
    statement, _ = statement_extent(lines, index, match.start())
    return not rendered(code, set(), True, sheet_content(statement))


# What SwiftUI lays out around other views: a label on one is a label on the whole row (B500).
GROUP = re.compile(r"(?<![.\w])(?:LabeledContent|[HVZ]Stack|Lazy[HV](?:Stack|Grid)|Grid|GridRow|Group|ViewThatFits|ForEach|Section)"
                   r"(?=\s*[({])")
# What makes the row an element apart from its children, or puts other views in their place for VoiceOver.
APART = re.compile(r"\.accessibility(?:Representation\b|Element\(\s*(?:\)|children:\s*\.(?:ignore|contain)\b))")
CALL_NAME = re.compile(r"\.?\w+")
CALL_OPENER = re.compile(r"\s*(?:\w+:\s*)?([({])")
NEXT_MODIFIER = re.compile(r"\s*(?=\.\w)")


def call_end(code, start):
    """Where the call that begins at `start` ends, such as `HStack(spacing: 8) { ... }` or `.padding()`: behind its
    arguments and all its closures."""
    end = CALL_NAME.match(code, start).end()
    while opener := CALL_OPENER.match(code, end):
        end = after_group(code, opener.end(), "()" if opener[1] == "(" else "{}")
    return end


def modifiers_after(code, end):
    """The start and end of each modifier chained to the view whose call ends at `end`, none of those inside it."""
    while dot := NEXT_MODIFIER.match(code, end):
        end = call_end(code, dot.end())
        yield dot.end(), end


def one_view_at_a_time(code):
    """Whether a Group that holds `code` shows one view on each way through its conditions, and that view is no group:
    a label on the Group is then the view's own."""
    code = code.strip()
    if branch := BRANCH.match(code):
        end = after_group(code, branch.end())
        inside = code[branch.end():end - 1]
        arms = list(switch_cases(inside)) if branch[1] == "switch" else [inside]
        while other := ELSE.match(code, end):
            end = after_group(code, other.end())
            arms.append(code[other.end():end - 1])
        return not code[end:].strip() and all(one_view_at_a_time(arm) for arm in arms)
    if GROUP.match(code) or not CALL_NAME.match(code):
        return False
    end = call_end(code, 0)
    for _, end in modifiers_after(code, end):
        pass
    return not code[end:].strip()


def labelled_groups(lines):
    """The indexes of the lines that label a whole group whose children are neither ignored, contained nor replaced."""
    # An #if around a modifier does not end the chain.
    code = "\n".join("" if line.lstrip().startswith("#") else line for line in lines)
    found = set()
    for group in GROUP.finditer(code):
        end = call_end(code, group.start())
        chain = [start for start, _ in modifiers_after(code, end)]
        if any(APART.match(code, start) for start in chain):
            continue
        if group[0] == "Group" and one_view_at_a_time(code[group.end():end].strip()[1:-1]):
            continue
        found.update(code.count("\n", 0, start) for start in chain if LABELLED.match(code, start))
    return found


# Words and signs that point at something by sight or by a gesture, which
# nothing says to a blind user. The list starts from
# A10AccessibilityTests.testNoneOfTheseHintsNamesAGestureAClickOrASign.
SIGHT_WORDS = [
    "tap", "click", "double-click", "right-click", "swipe", "hover", "context menu", "arrows",
    "see the", "above", "below", "on the (?:left|right)", "to the (?:left|right)",
    "red", "green", "blue", "yellow", "orange", "purple", "pink", "gr[ae]y",
    "Cmd",
]
# Modifier-key signs (command, shift, option, control), which a screen reader
# reads badly or not at all.
SIGHT_SIGNS = "\u2318\u21E7\u2325\u2303"
# A user-visible literal: the first argument of these views and modifiers.
_USER_TEXT_CALL = (r"(?:\bText|\bLabel|\bButton|\.accessibilityLabel|\.accessibilityHint|"
                   r"\.accessibilityValue|\.help|\.navigationTitle)")
_COLOR_WORD_PATTERN = (
    _USER_TEXT_CALL + r'\(\s*"[^"\n]*(?:(?i:\b(?:' + "|".join(SIGHT_WORDS) + r')\b)|['
    + SIGHT_SIGNS + r'])[^"\n]*"')


# ---------------------------------------------------------------------------
# The rules (the names are part of the interface)
# ---------------------------------------------------------------------------

# An empty or blank-only string handed to a label.
_EMPTY_STRING = r'"\s*"'

RULES = [
    # ---- ERROR: almost certainly a defect --------------------------------
    Rule("empty-label", ERROR,
         r"\.accessibilityLabel\(\s*(?:Text\(\s*)?" + _EMPTY_STRING,
         "an empty accessibility label makes VoiceOver say nothing for this element; "
         "give it a label, or hide a decorative view with .accessibilityHidden(true)",
         view="code_with_strings"),
    Rule("tap-gesture-only", ERROR,
         r"\.onTapGesture\b|\.gesture\(\s*TapGesture\b",
         "a tap gesture alone is invisible to VoiceOver and the keyboard; use a Button, or add "
         ".accessibilityAddTraits(.isButton) with an .accessibilityAction (see TODO A03)",
         unless=tap_has_accessible_route),
    Rule("hidden-control", ERROR,
         r"\.accessibilityHidden\(\s*true\s*\)",
         "this hides a control (Button, Toggle, TextField, Picker, Slider, Stepper) from "
         "VoiceOver; hide only decorative views",
         unless=lambda lines, i: not hides_a_control(lines, i)),
    Rule("unnamed-field", ERROR,
         r"\b(?:TextField|SecureField|Toggle|Picker|Slider|Stepper|DatePicker)\(\s*\"\s*\"\s*[,)]",
         "a control with an empty title has no name for VoiceOver; add .accessibilityLabel",
         view="code_with_strings", unless=field_is_named),
    Rule("section-sheet", ERROR,
         r"^\s*\.(?:sheet|alert|phoneAlert|confirmationDialog|fullScreenCover|popover|fileImporter|fileExporter)\s*[({]",
         "SwiftUI gives a Section's or ForEach's modifiers to each of its rows, so every row presents this: "
         "it comes up more than once, or closes itself and the sheet under it; attach it to one row or to the Form",
         unless=presents_from_one_view),

    Rule("lazy-controls", ERROR, r"(?<![.\w])Lazy[HV](?:Stack|Grid)\b",
         "a lazy stack or grid makes only the views that show, so VoiceOver can't find the others until they are "
         "scrolled to (B516); use a VStack, a Grid, WrappingRow or a List"),
    Rule("sheet-escape", ERROR, SHEET.pattern,
         "give the Mac sheet's Cancel or Close .keyboardShortcut(.cancelAction), "
         "or use SilentKeyEquivalent(key: .escape, ...) alongside Return"),
    Rule("alert-escape", ERROR, r"\.alert\(",
         "SwiftUI gives an alert's button one key, so a Cancel that takes Return leaves Escape nothing to press; "
         "use .alertWithSafeKeys"),
    Rule("label-on-group", ERROR, LABELLED.pattern,
         "a label on a whole row or group crashed Stats on the Mac: SwiftUI and AppKit asked each other for it "
         "without end (B500). Label the control inside, give the row .accessibilityRepresentation { Text(...) }, or "
         "ignore or contain its children with .accessibilityElement"),

    # ---- REVIEW: suspect; a person decides -------------------------------
    Rule("unlabelled-image", REVIEW, r"\bImage\((?:systemName:|\")",
         "an Image with no label is read as its file name; hide it with "
         ".accessibilityHidden(true) if decorative, or give it an .accessibilityLabel",
         unless=image_is_accounted_for),
    Rule("icon-only-button", REVIEW, r"\bButton\s*[({]",
         "a Button whose label is only an Image has no name for VoiceOver; add "
         ".accessibilityLabel (.help alone does not reach braille reliably)",
         unless=button_is_not_icon_only),
    Rule("drag-without-keyboard", REVIEW,
         r"\.(?:onMove|onDrag|onDrop|draggable|dropDestination)\s*[({]",
         "drag and drop cannot be done by keyboard; confirm there are move up/down "
         "accessibility actions too (see TODO A03)"),
    Rule("hover-only", REVIEW, r"\.onHover\s*[({]",
         "an affordance that appears only on hover is unreachable by keyboard and VoiceOver"),
    Rule("fixed-font-size", REVIEW,
         r"\.font\(\s*(?:Font)?\.system\(\s*size:|\.font\(\s*(?:Font)?\.custom\([^)]*\bsize:",
         "a fixed font size ignores the user's text-size settings; use a text style "
         "(.font(.body)) or Font.custom(..., relativeTo:)",
         unless=lambda lines, i: "relativeTo" in lines[i] or font_size_is_for_an_icon(lines, i)),
    Rule("direct-announcement", REVIEW,
         r"NSAccessibility\.post\s*\(|AccessibilityNotification\.\w+",
         "spoken wording goes through VoiceOverAnnouncer (focus moves through VoiceOverFocus) "
         "so a test can pin it; do not post accessibility notifications directly"),
    Rule("color-word", REVIEW, _COLOR_WORD_PATTERN,
         "user-visible text must not point at something by sight or by gesture (a color, a "
         "position, a click, a tap, a key sign); say what the control does",
         view="code_with_strings"),
]

# VoiceOverAnnouncer.swift and VoiceOverFocus.swift ARE the places that post,
# and so is the iPhone's announcer, PhoneAnnouncer.swift.
ANNOUNCER_FILES = {"VoiceOverAnnouncer.swift", "VoiceOverFocus.swift", "PhoneAnnouncer.swift"}


# ---------------------------------------------------------------------------
# Self-test: one snippet that must hit and one that must not, per rule
# ---------------------------------------------------------------------------

# (rule name, snippet that must produce a hit, snippet that must not)
SELFTEST_CASES = [
    ("empty-label", 'Image(x)\n    .accessibilityLabel("")', 'Image(x)\n    .accessibilityLabel("Skipped")'),
    ("empty-label", 'Text("a").accessibilityLabel(Text(""))', 'Text("a").accessibilityLabel(Text("b"))'),
    ("empty-label", 'v.accessibilityLabel("  ")', 'v.accessibilityLabel(label)'),
    ("tap-gesture-only", "Row()\n    .onTapGesture { open() }\n    .opacity(1)",
     "Row()\n    .onTapGesture { open() }\n    .accessibilityAddTraits(.isButton)"),
    ("tap-gesture-only", "Row()\n    .onTapGesture { open() }",
     "Row()\n    .accessibilityAction(named: \"Open\") { open() }\n    .onTapGesture { open() }"),
    ("tap-gesture-only", "Row()\n    .onTapGesture(count: 2) { open() }",
     "Row()\n    .onTapGesture { open() }\n    .accessibilityElement(children: .combine)"),
    ("tap-gesture-only", "Row()\n    .onTapGesture { open() }",
     "Row()\n    .onTapGesture { open() }\n    .accessibilityHidden(true)"),
    ("tap-gesture-only", "Text(x)\n    .gesture(TapGesture().onEnded { open() })",
     "Button {\n    Text(x)\n        .onTapGesture { open() }\n}"),
    ("hidden-control", "Button(\"Go\") { go() }.accessibilityHidden(true)",
     'Image(systemName: "x").accessibilityHidden(true)'),
    ("hidden-control", "Toggle(isOn: $on) { Text(\"x\") }\n    .accessibilityHidden(true)",
     "HStack {\n    Toggle(isOn: $on) { Text(\"x\") }\n}\n.accessibilityHidden(true)"),
    ("hidden-control", "Button {\n    go()\n} label: {\n    Text(\"Go\")\n}\n.buttonStyle(.plain)\n.accessibilityHidden(true)",
     "Text(\"Go\")\n    .accessibilityHidden(true)"),
    ("hidden-control", "Picker(\"Mode\", selection: $m) {\n    Text(\"a\").tag(0)\n}\n.pickerStyle(.menu)\n.accessibilityHidden(true)",
     "Divider()\n    .accessibilityHidden(true)"),
    ("unnamed-field", 'TextField("", text: $name)', 'TextField("Name", text: $name)'),
    ("unnamed-field", 'Toggle("", isOn: $on)\n    .toggleStyle(.switch)',
     'Toggle("", isOn: $on)\n    .toggleStyle(.switch)\n    .accessibilityLabel("Shuffle")'),
    ("unnamed-field", 'Picker("", selection: $m) {', 'Picker(selection: $m) {'),
    ("sheet-escape", 'v.sheet(isPresented: $open) { Button("OK") {}.keyboardShortcut(.defaultAction) }',
     'v.sheet(isPresented: $open) { Button("Close") {}.keyboardShortcut(.cancelAction) }'),
    ("sheet-escape", 'v.sheet(item: $item) { x in Text(x) }\nButton("Cancel") {}.keyboardShortcut(.cancelAction)',
     'v.sheet(item: $item) { x in Editor(x).background(SilentKeyEquivalent(key: .escape, action: close)) }'),
    ("sheet-escape", 'v.popover(isPresented: $open) { Text(".cancelAction") } // .onExitCommand { leave() }',
     'v.sheet(isPresented: $open) { Form {}.onExitCommand { leave() } }'),
    ("sheet-escape", 'struct LostSheet: View { var body: some View { Text(title) } }\n'
     'struct Neighbour: View { var body: some View { Button(title) {}.keyboardShortcut(.cancelAction) } }',
     'struct GoodSheet: View { var body: some View { Button(title) {}.keyboardShortcut(.escape, modifiers: []) } }'),
    ("sheet-escape", 'v.sheet(item: $item) { _ in Unbound() }\nstruct Unbound: View { var body: some View { Text(title) } }',
     'v.sheet(item: $item) { _ in Linked() }\nstruct Linked: View { var body: some View { Button(title) {}.keyboardShortcut(.cancelAction) } }'),
    ("sheet-escape", 'v.sheet(isPresented: $open) { Text(x).accessibilityAction(.escape) { leave() } }',
     '#if os(iOS)\nv.sheet(isPresented: $open) { Text(x) }\n#endif'),
    ("sheet-escape", 'v.sheet(isPresented: $one) { Text(x).sheet(isPresented: $two) { Button(title) {}.keyboardShortcut(.cancelAction) } }',
     'v.sheet(isPresented: $one) { VStack { Header(); Footer() } }\n'
     'struct Header: View { var body: some View { Text(title) } }\n'
     'struct Footer: View { var body: some View { Button(title) {}.keyboardShortcut(.cancelAction) } }'),
    ("sheet-escape", 'v.sheet(isPresented: $one) { Button(title) {}.keyboardShortcut(editing ? nil : KeyboardShortcut.cancelAction) }',
     'v.sheet(isPresented: $one) { if editing { Button(cancel) {}.keyboardShortcut(.cancelAction) }\n'
     'Button(done) {}.keyboardShortcut(editing ? nil : KeyboardShortcut.cancelAction) }'),
    ("sheet-escape", 'v.sheet(item: $item) { x in if x.busy { Text(title) } else { Button(title) {}.keyboardShortcut(.cancelAction) } }',
     'v.sheet(item: $item) { x in if x.busy { Button(stop) {}.keyboardShortcut(.cancelAction) } '
     'else { Button(done) {}.keyboardShortcut(.escape, modifiers: []) } }'),
    ("sheet-escape", 'struct EditSheet: View { var body: some View { Text(title) }\n'
     'private var footer: some View { Button(done) {}.keyboardShortcut(.cancelAction) } }',
     'struct EditSheet: View { var body: some View { VStack { Text(title); footer } }\n'
     'private var footer: some View { Button(done) {}.keyboardShortcut(.cancelAction) } }'),
    ("sheet-escape", 'v.sheet(item: $item) { x in switch x { case .one: Button(done) {}.keyboardShortcut(.cancelAction)\n'
     'default: Text(title) } }',
     'v.sheet(item: $item) { x in switch x { case .one: Text(title)\ndefault: Text(detail) }\n'
     'Button(done) {}.keyboardShortcut(.cancelAction) }'),
    ("sheet-escape", 'v.sheet(isPresented: $one) { Button(title) {}.keyboardShortcut(editing ? .cancelAction : nil) }',
     'v.sheet(isPresented: $one) { Button(title) {}.keyboardShortcut(editing ? .cancelAction : nil)\n'
     'Button(done) {}.keyboardShortcut(editing ? nil : .cancelAction) }'),
    ("sheet-escape", 'struct EditSheet: View { var body: some View { Text(title) }\n'
     'struct Unused: View { var body: some View { Button(title) {}.keyboardShortcut(.cancelAction) } } }',
     'struct EditSheet: View { var body: some View { self.footer }\n'
     'private var footer: some View { Button(done) {}.keyboardShortcut(.cancelAction) } }'),
    ("sheet-escape", 'v.sheet(isPresented: $open) { Text(title)\nif let draft { Button(cancel) {}.keyboardShortcut(.cancelAction) } }',
     'v.sheet(isPresented: $open) { if let draft { Button(cancel) {}.keyboardShortcut(.cancelAction) } }'),
    ("sheet-escape", 'v.sheet(isPresented: $open) { Button(cancel) {}.keyboardShortcut(editing ? nil : .cancelAction)\n'
     'Button(done) {}.keyboardShortcut(editing ? nil : .cancelAction) }',
     'v.sheet(isPresented: $open) { if editing { Button(cancel) {}.keyboardShortcut(.cancelAction) }\n'
     'if !editing { Button(done) {}.keyboardShortcut(.cancelAction) } }'),
    ("sheet-escape", 'struct RenameSheet: View { var body: some View { Button(done) {}.keyboardShortcut(key) }\n'
     'var key: KeyboardShortcut? { editing ? nil : .cancelAction } }',
     'struct RenameSheet: View { var body: some View { if editing { Button(cancel) {}.keyboardShortcut(.cancelAction) }\n'
     'Button(done) {}.keyboardShortcut(key) }\nvar key: KeyboardShortcut? { editing ? nil : .cancelAction } }'),
    # Both shortcuts can disappear while editing, even with different spellings or in separate helpers.
    ("sheet-escape", 'v.sheet(isPresented: $open) { Button(cancel) {}.keyboardShortcut(editing ? nil : .cancelAction)\n'
     'Button(done) {}.keyboardShortcut(!editing ? .cancelAction : nil) }',
     'v.sheet(isPresented: $open) { Button(cancel) {}.keyboardShortcut(editing ? nil : .cancelAction)\n'
     'Button(done) {}.keyboardShortcut(!editing ? nil : .cancelAction) }'),
    ("sheet-escape", 'struct EditSheet: View { var body: some View { VStack { header; footer } }\n'
     'var header: some View { Button(cancel) {}.keyboardShortcut(editing ? nil : .cancelAction) }\n'
     'var footer: some View { Button(done) {}.keyboardShortcut(busy ? .cancelAction : nil) } }',
     'struct EditSheet: View { var body: some View { VStack { header; footer } }\n'
     'var header: some View { Button(cancel) {}.keyboardShortcut(editing ? nil : .cancelAction) }\n'
     'var footer: some View { Button(done) {}.keyboardShortcut(editing ? .cancelAction : nil) } }'),
    ("sheet-escape", 'v.sheet(isPresented: $open) { if !editing { Button(cancel) {}.keyboardShortcut(.cancelAction) }\n'
     'Button(done) {}.keyboardShortcut(editing ? nil : .cancelAction) }',
     'v.sheet(isPresented: $open) { if !editing { Button(cancel) {}.keyboardShortcut(.cancelAction) }\n'
     'Button(done) {}.keyboardShortcut(editing ? .cancelAction : nil) }'),
    ("sheet-escape", 'v.sheet(isPresented: $open) { if editing && !busy { Button(cancel) {}.keyboardShortcut(.cancelAction) }\n'
     'Button(done) {}.keyboardShortcut(editing ? nil : .cancelAction) }',
     'v.sheet(isPresented: $open) { if editing && !busy { Button(cancel) {}.keyboardShortcut(.cancelAction) }\n'
     'Button(done) {}.keyboardShortcut(!editing || busy ? .cancelAction : nil) }'),
    # Only a flag passed to the child can establish that its shortcut complements the parent's.
    ("sheet-escape", 'v.sheet(isPresented: $open) { Footer(); Button(done) {}.keyboardShortcut(editing ? nil : .cancelAction) }\n'
     'struct Footer: View { @State private var editing = false\n'
     'var body: some View { Button(cancel) {}.keyboardShortcut(editing ? .cancelAction : nil) } }',
     'v.sheet(isPresented: $open) { Footer(active: editing); Button(done) {}.keyboardShortcut(editing ? nil : .cancelAction) }\n'
     'struct Footer: View { let active: Bool\n'
     'var body: some View { Button(cancel) {}.keyboardShortcut(active ? .cancelAction : nil) } }'),
    # The optional button can be the entire inner stack while the rest of the sheet stays visible.
    ("sheet-escape", 'v.sheet(isPresented: $open) { VStack { Text(title); HStack {\n'
     'if let draft { Button(cancel) {}.keyboardShortcut(.cancelAction) } } } }',
     'v.sheet(isPresented: $open) { if let draft { VStack { Text(title); HStack {\n'
     'Button(cancel) {}.keyboardShortcut(.cancelAction) } } } }'),
    ("sheet-escape", 'v.sheet(isPresented: $open) { VStack { Text(title); footer() } }\n'
     '@ViewBuilder func footer() -> some View { if let draft { Button(cancel) {}.keyboardShortcut(.cancelAction) } }',
     'v.sheet(isPresented: $open) { editor() }\n'
     '@ViewBuilder func editor() -> some View { if let draft { Button(cancel) {}.keyboardShortcut(.cancelAction) } }'),
    # A default argument still permits the argument-free call to the footer.
    ("sheet-escape", 'struct EditSheet: View { var body: some View { Text(title) }\n'
     'func footer(_ name: String = "Close") -> some View { Button(name) {}.keyboardShortcut(.cancelAction) } }',
     'struct EditSheet: View { var body: some View { VStack { Text(title); footer() } }\n'
     'func footer(_ name: String = "Close") -> some View { Button(name) {}.keyboardShortcut(.cancelAction) } }'),
    ("sheet-escape", 'struct EditSheet: View { var body: some View { footer() }\n'
     'func footer(cancel: () -> Void = {}) -> some View { Text(title) } }',
     'struct EditSheet: View { var body: some View { footer() }\n'
     'func footer(cancel: () -> Void = {}) -> some View { Button(title, action: cancel).keyboardShortcut(.cancelAction) } }'),
    ("alert-escape", 'v.alert(title, isPresented: $asks) {\n    Button(cancel, role: .cancel) {}\n        .keyboardShortcut(.defaultAction)\n'
     '    Button(open) { go() }\n}',
     'v.alert(title, isPresented: $asks) {\n    Button(cancel, role: .cancel) {}\n    Button(open) { go() }.keyboardShortcut(.defaultAction)\n}'),
    ("alert-escape", 'v.alert(title, isPresented: $asks, presenting: item) { x in\n'
     '    Button(cancel, role: .cancel) { end(x) }.keyboardShortcut(.defaultAction)\n}',
     '#if os(iOS)\nv.alert(title, isPresented: $asks) { Button(cancel, role: .cancel) {}.keyboardShortcut(.defaultAction) }\n#endif'),
    ("section-sheet", "Section {\n    a()\n    b()\n}\n.task { load() }\n.sheet(isPresented: $shows) {\n    Copies()\n}",
     "Section {\n    Button(\"Copies\") { shows = true }\n        .sheet(isPresented: $shows) { Copies() }\n}"),
    ("section-sheet", "Section {\n    a()\n} header: {\n    Text(title)\n}\n.alert(question, isPresented: $asks) {\n    answers()\n}",
     "Form {\n    Section {\n        a()\n    }\n}\n.alert(question, isPresented: $asks) {\n    answers()\n}"),
    ("section-sheet", "ForEach(rows) { row in\n    Text(row.name)\n}\n.phoneAlert(title, isPresented: $asks)", None),
    ("label-on-group", 'LabeledContent(title) {\n    Text(value)\n}\n.accessibilityLabel(label)',
     'LabeledContent(title) {\n    Text(value)\n}\n.accessibilityRepresentation {\n    Text(label)\n}'),
    ("label-on-group", 'HStack {\n    Text(a)\n    Text(b)\n}\n.accessibilityElement(children: .combine)\n.accessibilityLabel(label)',
     'HStack {\n    Text(a)\n    Text(b)\n}\n.accessibilityElement(children: .ignore)\n.accessibilityLabel(label)'),
    # What a child does for itself is no excuse for the row.
    ("label-on-group", 'VStack(spacing: 4) {\n    Text(a)\n        .accessibilityElement(children: .ignore)\n}\n'
     '.overlay { Line() }\n.accessibilityLabel(label)',
     'VStack(spacing: 4) {\n    Text(a)\n}\n.overlay { Line() }\n.accessibilityElement(children: .contain)\n.accessibilityLabel(label)'),
    ("label-on-group", 'GridRow { Text(a); Text(b) }.accessibilityLabel(label)', 'GridRow { Text(a).accessibilityLabel(label); Text(b) }'),
    ("label-on-group", 'return Section(title) {\n    rows\n}\n.accessibilityLabel(label)',
     'Toggle(isOn: $on) {\n    HStack { Text(a); Text(b) }\n}\n.accessibilityLabel(label)'),
    # A Group may choose between controls that share a label.
    ("label-on-group", 'Group {\n    Text(a)\n    Text(b)\n}\n.accessibilityLabel(label)',
     'Group {\n    if shows { TextField(a, text: $b).padding() }\n    else { SecureField(a, text: $b) }\n}\n.accessibilityLabel(label)'),
    ("label-on-group", 'Group {\n    if wide {\n        HStack { Text(a); Text(b) }\n    } else {\n        Text(a)\n    }\n}\n.accessibilityLabel(label)',
     'Group {\n    #if os(macOS)\n    Menu(title) { rows }\n    #else\n    Button(title) { open() }\n    #endif\n}\n.accessibilityLabel(label)'),
    ("label-on-group", 'Group {\n    switch x {\n    case .one: Text(a)\n    default: Text(b); Text(c)\n    }\n}\n.accessibilityLabel(label)',
     'Group {\n    switch x {\n    case .one: Text(a)\n    default: Text(b)\n    }\n}\n.accessibilityLabel(label)'),
    ("label-on-group", 'LabeledContent(a, value: b)\n    #if os(macOS)\n    .help(c)\n    #endif\n    .accessibilityLabel(label)',
     '#if os(iOS)\nLabeledContent(a, value: b)\n    .accessibilityLabel(label)\n#endif'),
    ("lazy-controls", 'ScrollView {\n    LazyVGrid(columns: columns) {\n        buttons\n    }\n}',
     'ScrollView {\n    WrappingRow(spacing: 8) {\n        buttons\n    }\n}'),
    ("lazy-controls", 'LazyVStack(spacing: 4) { rows }', 'List { rows }'),
    ("unlabelled-image", 'Image(systemName: "star")\n    .font(.title)', 'Image(systemName: "star")\n    .accessibilityHidden(true)'),
    ("unlabelled-image", 'HStack {\n    Image(systemName: "star")\n    Text(x)\n}',
     'Image(systemName: "star").accessibilityLabel("Starred")'),
    ("unlabelled-image", 'VStack {\n    Image("logo")\n}', 'Label("Star", systemImage: "star")'),
    ("unlabelled-image", 'Image(systemName: "star")\n    .font(.title)\nText(x)\n    .accessibilityHidden(true)',
     'Button {\n    go()\n} label: {\n    HStack {\n        Image(systemName: "star")\n        Text("Star")\n    }\n}'),
    ("unlabelled-image", 'HStack {\n    Image(systemName: "star")\n}',
     'Label {\n    Text("Star")\n} icon: {\n    Image(systemName: "star")\n}'),
    ("unlabelled-image", 'HStack {\n    Image(systemName: "star")\n}',
     'HStack {\n    Image(systemName: "star")\n}\n.accessibilityHidden(true)'),
    ("icon-only-button", 'Button {\n    go()\n} label: {\n    Image(systemName: "plus")\n}\n.buttonStyle(.plain)',
     'Button {\n    go()\n} label: {\n    Image(systemName: "plus")\n}\n.accessibilityLabel("Add")'),
    ("icon-only-button", 'Button(action: add) {\n    Image(systemName: "plus")\n}',
     'Button(action: add) {\n    Image(systemName: "plus")\n    Text("Add")\n}'),
    ("icon-only-button", 'Button(action: add) { Image(systemName: "plus") }', 'Button("Add") { add() }'),
    ("icon-only-button", 'Button(role: .destructive) {\n    remove()\n} label: {\n    Image(systemName: "trash")\n}',
     'Button {\n    Text("Go")\n}'),
    ("unlabelled-image", 'VStack {\n    Image(systemName: "x")\n    Text(y)\n        .accessibilityHidden(true)\n}', None),
    ("tap-gesture-only", "Row()\n    .onTapGesture { open() }\nText(x)\n    .accessibilityHidden(true)", None),
    ("drag-without-keyboard", "ForEach(items) { row($0) }\n    .onMove { from, to in move(from, to) }", "list.onMoveCommand { }"),
    ("drag-without-keyboard", "row.draggable(item)", "row.draggedItem(item)"),
    ("drag-without-keyboard", "view.onDrop(of: types, isTargeted: nil) { _ in true }", "view.onDropped()"),
    ("hover-only", "row.onHover { over in show = over }", "row.hoverEffect()"),
    ("fixed-font-size", "Text(x)\n    .font(.system(size: 14))", "Text(x)\n    .font(.system(.body, design: .monospaced))"),
    ("fixed-font-size", 'Text(x).font(.custom("Menlo", size: 12))', 'Text(x).font(.custom("Menlo", size: 12, relativeTo: .body))'),
    ("fixed-font-size", "Text(x)\n    .font(.system(size: 14))", 'Image(systemName: "x")\n    .font(.system(size: 44))'),
    ("direct-announcement", "NSAccessibility.post(element: w, notification: .announcementRequested)", "VoiceOverAnnouncer.announce(text)"),
    ("direct-announcement", "AccessibilityNotification.Announcement(text).post()", "let a = AccessibilityTrait.x"),
    ("color-word", 'Text("Press the red button")', 'Text("Press Stop")'),
    ("color-word", 'v.accessibilityHint("Double-click to open")', 'v.accessibilityHint("Opens the book")'),
    ("color-word", 'Text("The list above shows books")', 'Text("Shows the aboveboard books")'),
    ("color-word", 'Text("Press ⌘ + R")', 'Text("Press Command + R")'),
    ("color-word", 'v.help("Tap to play")', 'let tap = 1 // "tap"'),
    ("color-word", 'Text("Add an item on the right")', 'Text(color == .red ? "On" : "Off")'),
]


# A Cancel that takes Return, with no other button between the role and the key.
CANCEL_WITH_RETURN = re.compile(r"role:\s*\.cancel\b(?:(?!\bButton\b).)*?\.keyboardShortcut\s*\(\s*\.defaultAction\b", re.S)


def alert_has_escape(lines, index):
    """SwiftUI gives a button of an alert one key, so a Cancel that takes Return loses Escape (B183)."""
    start = lines[index].find(".alert(")
    # An alert of the iPhone's in shared code is blank here.
    return start < 0 or not CANCEL_WITH_RETURN.search(statement_extent(lines, index, start)[0])


def lint(path, text, only_lines=None):
    """Lint one snippet or file with this linter's rules.

    Filter the rules that need the file's path here, for the selftest
    and for the command line alike. Only a Mac view needs a Mac shortcut, or a
    label that AppKit can read."""
    hits = _engine_lint_file(path, text, RULES, only_lines)
    if any(h.rule in ("sheet-escape", "alert-escape", "label-on-group") for h in hits):
        phone = path.startswith(("TextMouth/Platform/iOS/", "TextMouth/Phone/"))
        if not phone:
            lines = list(platform_lines(difflint.mask_swift(text).code, "macOS"))
        hits = [h for h in hits if h.rule != "sheet-escape" or (not phone and not sheet_has_escape(lines, h.line - 1))]
        hits = [h for h in hits if h.rule != "alert-escape" or (not phone and not alert_has_escape(lines, h.line - 1))]
        groups = set() if phone else labelled_groups(lines)
        hits = [h for h in hits if h.rule != "label-on-group" or h.line - 1 in groups]
    return [h for h in hits
            if not (h.rule == "direct-announcement"
                    and os.path.basename(path) in ANNOUNCER_FILES)]


# The engine calls its own lint_file for every file; route that call through
# `lint` so the per-file allowance applies on the command line too.
_engine_lint_file = difflint.lint_file


def _lint_for_engine(path, text, rules, only_lines=None):
    """Adapter with the engine's signature (it passes our RULES back)."""
    return lint(path, text, only_lines)


difflint.lint_file = _lint_for_engine


def selftest():
    """Run every canned case; print failures; return True when all pass."""
    failures = []

    def rules_hit(snippet):
        return {h.rule for h in lint("snippet.swift", snippet) if not h.suppressed}

    for rule, must_hit, must_not in SELFTEST_CASES:
        if rule not in rules_hit(must_hit):
            failures.append(f"{rule} should hit: {must_hit!r}")
        if must_not is not None and rule in rules_hit(must_not):
            failures.append(f"{rule} should not hit: {must_not!r}")

    # Every rule has at least one case.
    covered = {case[0] for case in SELFTEST_CASES}
    for rule in RULES:
        if rule.name not in covered:
            failures.append(f"{rule.name} has no selftest case")

    # lint-ok suppresses, is counted, and needs a reason.
    hits = lint("s.swift", 'v.accessibilityLabel("") // lint-ok: spoken by the parent row')
    if not (len(hits) == 1 and hits[0].suppressed):
        failures.append("lint-ok with a reason should suppress")
    hits = lint("s.swift", 'v.accessibilityLabel("") // lint-ok:')
    if not (len(hits) == 1 and not hits[0].suppressed):
        failures.append("lint-ok without a reason must not suppress")

    # A comment and a multi-line string hide their contents.
    hits = lint("s.swift", '// .accessibilityLabel("")\n/* Toggle("", isOn: x) */\nlet ok = 1')
    if hits:
        failures.append(f"a comment should hide hits: {hits}")

    # The announcer and the focus helper are the places that post.
    post = "NSAccessibility.post(element: w, notification: .announcementRequested)"
    if lint("TextMouth/Services/VoiceOverAnnouncer.swift", post):
        failures.append("direct-announcement should allow VoiceOverAnnouncer.swift")
    if not lint("TextMouth/Views/ContentView.swift", post):
        failures.append("direct-announcement should flag other files")

    # only_lines limits the check to the added lines.
    hits = lint("s.swift", 'a.accessibilityLabel("")\nb.accessibilityLabel("")', only_lines={2})
    if [h.line for h in hits] != [2]:
        failures.append("only_lines should limit the check")

    # AppKit has no part in the iPhone's rows.
    row = "HStack { Text(a); Text(b) }.accessibilityLabel(label)"
    if lint("TextMouth/Platform/iOS/Views/Row.swift", row) or not lint("TextMouth/Platform/macOS/Views/Row.swift", row):
        failures.append("label-on-group should judge the Mac's rows, and not the iPhone's")

    for failure in failures:
        print(f"selftest FAILED: {failure}")
    if not failures:
        print(f"a11y-lint selftest: all {len(SELFTEST_CASES)} rule cases passed")
    return not failures


if __name__ == "__main__":
    sys.exit(difflint.main(
        RULES, DEFAULT_PATHS, sys.argv[1:], selftest=selftest,
        description="Find SwiftUI code a branch adds that VoiceOver or the keyboard "
                    "cannot use."))
