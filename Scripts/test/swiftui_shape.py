"""swiftui_shape.py: the shape of SwiftUI code, read from its text: blocks, views, their helpers, and each app's own lines.

a11y-lint.py and scroll_fields.py share it. Every function reads code whose comments and strings are blank
(`difflint.mask_swift(text).code`), so a brace in a string is never counted.

Python 3 standard library only.
"""
import re

# A SwiftUI presentation, which shows its content on a screen of its own, not a factory like SleepTimerView.sheet(for:).
PRESENTATION = r"\.(?:sheet|popover|fullScreenCover)\s*\(\s*(?:(?:item|isPresented)\s*:|$)"
# What the project's views conform to.
VIEW_PROTOCOL = r"(?:SwiftUI\.)?(?:View|SheetOverOneReader)\b"
# A view's declaration, up to its opening brace.
VIEW = re.compile(r"\bstruct\s+(\w+)(?:<[^{}]*?>)?\s*:\s*" + VIEW_PROTOCOL + r"[^{]*\{")
# A property or function, up to its type or parameters, and the types of those worth following.
HELPER = re.compile(r"\b(?:var|func)\s+(\w+)(?:<[^{}]*?>)?\s*([:(])")
HELPER_TYPE = re.compile(r"\s*(?:->\s*)?(some\s+(?:SwiftUI\.)?View|KeyboardShortcut\??)\s*\{")


def platform_lines(lines, platform):
    """Blank the other app's branches, retaining line numbers and both sides of unrelated conditions. `platform` is
    "macOS" or "iOS"."""
    other = {"macOS": "iOS", "iOS": "macOS"}[platform]
    branches = []
    for line in lines:
        directive = line.strip()
        if directive.startswith("#if "):
            branches.append({f"#if os({other})": False, f"#if os({platform})": True}.get(directive))
        elif directive == "#else" and branches and branches[-1] is not None:
            branches[-1] = not branches[-1]
        elif directive == "#endif" and branches:
            branches.pop()
        yield "" if False in branches else line


def after_group(code, start, pair="{}"):
    """Find the end of a block or argument list, starting immediately inside the opener."""
    depth = 1
    for bracket in re.compile("[" + pair + "]").finditer(code, start):
        depth += 1 if bracket.group() == pair[0] else -1
        if not depth:
            return bracket.end()
    return len(code)


def view_bodies(code):
    """Stop at each declaration's closing brace, before a neighbour's Cancel button."""
    for match in VIEW.finditer(code):
        yield match[1], code[match.end():after_group(code, match.end()) - 1]


def without_views(declarations):
    """Drop the views declared inside a type: each has a `body` of its own, which must not stand in for the type's."""
    while nested := VIEW.search(declarations):
        declarations = declarations[:nested.start()] + declarations[after_group(declarations, nested.end()):]
    return declarations


def helpers(code):
    """(name, whether it is a view, start, end) for each view and key helper, the last two around what its braces hold.
    Skip the entire parameter list, including default closures."""
    for helper in HELPER.finditer(code):
        start = after_group(code, helper.end(), "()") if helper[2] == "(" else helper.end()
        if result := HELPER_TYPE.match(code, start):
            yield helper[1], result[1].startswith("some"), result.end(), after_group(code, result.end()) - 1


def helper_bodies(code):
    """Index view and key helpers by name."""
    views, keys = {}, {}
    for name, is_view, start, end in helpers(code):
        (views if is_view else keys)[name] = code[start:end]
    return views, keys
