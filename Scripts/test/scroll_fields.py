"""scroll_fields.py: no text field of the iPhone app sits inside SwiftUI's `ScrollView` (B145).

From iOS 26.2 to 27.2 the app can freeze for good as the keyboard opens for a field inside a `ScrollView` (Apple's
FB22832280): UIKit asks the scroll view for its next responder while it holds Core Animation's lock, the scroll view waits
there for SwiftUI's lock, and the thread that draws SwiftUI's animations holds that one and waits for Core Animation's. A
`Form` or a `List` never waits, and neither does the project's own container, PhoneFieldScrollView.

source_rules.py runs the rule on a working tree or a commit. It reads the code the iPhone app compiles, and follows names from
each scroll view: the views the same type makes in its properties and functions, and the app's other views, in any file.
What a sheet, a popover, or a cover shows is left out, since its next responder is the screen that presented it.

Its blind spots: content a caller hands to a view that scrolls it, a field UIKit makes (the file editor's apart, which it
knows by name), and a helper whose type is not `some View`. The hosted test KeyboardChainTests measures the real thing on
the screens it opens.

Python 3 standard library only.
"""
import re

import difflint
from swiftui_shape import PRESENTATION, after_group, helper_bodies, platform_lines, without_views

# The container to use instead, a path under TextMouth/. A commit from before it has no cure to be held to.
CONTAINER = "Platform/iOS/Views/PhoneFieldScrollView.swift"
# What the iPhone app does not compile.
MAC_FOLDER = "Platform/macOS/"
FIELD = re.compile(r"\b(TextField|SecureField|TextEditor|PhoneEditableTextArea)\s*\(")
SCROLL = re.compile(r"\bScrollView\s*(?=[({])")
# A type's declaration or an extension of it, up to its opening brace.
TYPE = re.compile(r"\b(?:struct|class|enum|extension)\s+(?!func\b|var\b)(\w+)[^{}]*\{")
# A name, whether it is a member of something (`self` apart), and whether it is called or given a closure.
NAME = re.compile(r"(?P<member>(?<!\bself)\.)?\b(?P<name>\w+)\b(?P<made>\s*(?:<[^<>{}()]*>\s*)?[({])?")
BRACES = re.compile(r"\s*\{")


def block_after(code, start):
    """What the braces after `start` hold, past an argument list there, or that list when no braces follow it."""
    end = after_group(code, start + 1, "()") if code[start] == "(" else start
    braces = BRACES.match(code, end)
    return code[braces.end():after_group(code, braces.end()) - 1] if braces else code[start + 1:end - 1]


def without_presentations(code):
    """`code` without its sheets, popovers, and covers."""
    while match := re.search(PRESENTATION, code, re.MULTILINE):
        end = after_group(code, code.index("(", match.start()) + 1, "()")
        braces = BRACES.match(code, end)
        code = code[:match.start()] + code[after_group(code, braces.end()) if braces else end:]
    return code


class PhoneCode:
    """The code the iPhone app compiles, by path under TextMouth/. A file is read closely only when a name leads to it."""

    def __init__(self, app):
        self.app = {path: text for path, text in app.items() if not path.startswith(MAC_FOLDER)}
        self.read = {}      # A file's code: comments, strings, and the Mac's branches blank.
        self.members = {}   # A type's views, by the name of the property or function that makes each.
        self.files = {}     # The files that declare or extend each type.
        for path, text in self.app.items():
            for name in set(TYPE.findall(text)):
                self.files.setdefault(name, []).append(path)

    def code(self, path):
        """The code of the file at `path`."""
        if path not in self.read:
            self.read[path] = "\n".join(platform_lines(difflint.mask_swift(self.app[path]).code, "iOS"))
        return self.read[path]

    def views_of(self, name):
        """The views the type `name` makes itself, `body` among them, from its declaration and its extensions."""
        if name not in self.members:
            found = self.members[name] = {}
            for path in self.files.get(name, []):
                code = self.code(path)
                for match in TYPE.finditer(code):
                    if match[1] == name:
                        found.update(helper_bodies(without_views(block_after(code, match.end() - 1)))[0])
        return self.members[name]

    def views_named_in(self, content, owner):
        """(name, type, view) for each view that `content`, a part of the type `owner`, puts in its place: one the owner
        makes itself, a modifier the app gives every view, or another view of the app, whose body is what it shows. A type
        that is only named, as for a constant of its own, shows nothing."""
        for name in NAME.finditer(content):
            word, made = name["name"], name["made"]
            if name["member"]:
                views = [("View", word)] if made else []
            else:
                views = [(owner, word), (word, "body")] if made else [(owner, word)]
            yield from ((word, *view) for view in views if view[1] in self.views_of(view[0]))

    def way_to_field(self, content, owner, followed):
        """The names that lead from `content`, a part of the type `owner`, to its first text field, which ends them; none
        when it has no field. `followed` holds the views already read, as (type, view), so views that name each other end."""
        content = without_presentations(content)
        if field := FIELD.search(content):
            return [field[1]]
        for word, type_name, view in self.views_named_in(content, owner):
            if (type_name, view) not in followed:
                followed.add((type_name, view))
                if way := self.way_to_field(self.views_of(type_name)[view], type_name, followed):
                    return [word, *way]
        return []

    def fields_that_scroll(self):
        """(path, line, way to the field) for each scroll view that holds a text field, less those a `// lint-ok:` comment
        with a reason excuses, as in the other linters."""
        for path, text in self.app.items():
            if "ScrollView" not in text:
                continue
            code = self.code(path)
            for scroll in SCROLL.finditer(code):
                # The innermost type around the scroll view: the last one to begin before it that has not ended.
                around = [match[1] for match in TYPE.finditer(code, 0, scroll.start())
                          if after_group(code, match.end()) > scroll.start()]
                line = code.count("\n", 0, scroll.start())
                if (around and (way := self.way_to_field(block_after(code, scroll.end()), around[-1], set()))
                        and not difflint.suppression(text.split("\n")[line], difflint.mask_swift(text).code_with_strings[line])):
                    yield path, line + 1, way


def findings(app):
    """The rule's findings for the app's sources, {path under TextMouth/: text}, as lines to print. KeyError when the
    sources lack the container."""
    app[CONTAINER]
    for path, line, way in PhoneCode(app).fields_that_scroll():
        yield (f"TextMouth/{path}:{line}: B145: this ScrollView holds a text field ({' > '.join(way)}), and the iPhone can "
               "freeze as its keyboard opens: use a Form, a List, or PhoneFieldScrollView")
