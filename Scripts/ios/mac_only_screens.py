#!/usr/bin/env python3
"""mac_only_screens.py: how many bytes of the iPhone app are the Mac's own screens, from the app's link map.

The target TextMouthiOS compiles nearly all of TextMouth/Views and TextMouth/App/MenuCommands.swift, which hold the
Mac's windows and menus. Some of those types the iPhone's screens do use, some they use only for a helper (a sentence,
a constant), and some nothing on the iPhone names. Two studies of December 23, 2026 put the bytes that could go at
0.3 MB and at 1.5 to 2.5 MB, each from the sources alone. This counts them, in two steps:

1. The sources: which of the program's types the iPhone app reaches, from its app delegate on, by following names. The
   types declared in the Mac's folders (AREA) fall into three groups:
     unused     nothing reached names the type, so its code can go as it is;
     helpers    reached code names only static members or nested types of it (`LibraryView.countText`), so the rest can
                go once those helpers live elsewhere;
     used       reached code uses the type itself, so it stays.
2. The link map: the bytes of the symbols of each group's types. A symbol belongs to the type its demangled name says
   its code is in (owner_of); a helper's own symbols are counted apart from the rest of its type.

What it cannot see, and which way it errs:
  * a name counts as a use whatever it means there, so a type with a common name can be called used when it is not: the
    counts are at the low side of the truth;
  * code of a Mac screen in a symbol that names no type of the program's (a literal string, an outlined function) is
    not counted: the low side again;
  * a type that is found by its name at run time would be called unused. The app looks none up;
  * the types outside AREA that only those screens use (a view model, say) are counted too, in a line of their own:
    they go when the screens do.

Usage (Python 3 standard library only, and Xcode's swift-demangle):
    python3 -I -B Scripts/ios/mac_only_screens.py LINK_MAP [--repo DIR] [--top N]
    python3 -I -B Scripts/ios/mac_only_screens.py --sources-only [--repo DIR]   # the groups, with no map
LINK_MAP is the iPhone app's map, plain or compressed (.gz), and DIR the checkout it was built from.
"""
import argparse
import collections
import gzip
import importlib.util
import re
import subprocess
import sys
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True

ROOT = Path(__file__).resolve().parents[2]
# Where the Mac's screens and menus are, relative to TextMouth/: a folder's name ends in a slash.
AREA = ("Views/", "App/MenuCommands.swift")
# The app's own Swift module, which its symbols' names begin with.
APP_MODULE = "TextMouth"
# The conditions of `#if` that a Release build for an iPhone settles. Any other is unknown, and both its branches count.
CONDITIONS = {"os(iOS)": True, "canImport(UIKit)": True, "os(macOS)": False, "canImport(AppKit)": False,
              "DEBUG": False, "targetEnvironment(simulator)": False, "targetEnvironment(macCatalyst)": False}
# What the system starts by itself, so that no code of the app need name it: the app and its delegates, and App Intents.
ROOTS = re.compile(r"@main\b|\b(?:UIApplicationDelegate|UIWindowSceneDelegate|UISceneDelegate|AppIntent|AppShortcutsProvider"
                   r"|AppEntity)\b")

# ---------------------------------------------------------------------------
# Reading Swift: comments and strings blanked, the iPhone's lines kept.
# ---------------------------------------------------------------------------

# What begins a comment or a string (raw strings begin with number signs), and, inside an interpolation, a parenthesis.
COMMENT_OR_STRING = re.compile(r'//|/\*|#*"')
IN_INTERPOLATION = re.compile(r'//|/\*|#*"|[()]')
NOT_NEWLINE = re.compile(r"[^\n]")


def blank(text):
    """`text` with every character but its line ends turned into a space."""
    return NOT_NEWLINE.sub(" ", text)


def comment_end(text, start):
    """Where the comment that starts at `start` ends: a line comment at its line's end, a block comment, which may hold
    others, after its last `*/`."""
    if text.startswith("//", start):
        end = text.find("\n", start)
        return len(text) if end < 0 else end
    depth, position = 0, start
    for mark in re.finditer(r"/\*|\*/", text[start:]):
        depth += 1 if mark.group() == "/*" else -1
        position = start + mark.end()
        if depth == 0:
            return position
    return len(text)


def masked_string(text, start):
    """`(end, masked)` for the string literal that starts at `start`: its characters blanked, and the code inside its
    interpolations, `\\( ... )`, kept, since that code may name a type."""
    hashes = len(text) - start - len(text[start:].lstrip("#")) if text[start] == "#" else 0
    opening = start + hashes
    triple = text.startswith('"""', opening)
    close = ('"""' if triple else '"') + "#" * hashes
    escape = "\\" + "#" * hashes
    position = opening + (3 if triple else 1)
    out = [" " * (position - start)]
    while position < len(text):
        if text.startswith(close, position):
            return position + len(close), "".join(out) + " " * len(close)
        if text.startswith(escape + "(", position):
            begin = position + len(escape) + 1
            end, code = masked_interpolation(text, begin)
            out.append(" " * (begin - position) + code)
            position = end
        elif text.startswith(escape, position):
            # An escaped character, a quotation mark among them.
            out.append(blank(text[position:position + len(escape) + 1]))
            position += len(escape) + 1
        elif text[position] == "\n" and not triple:
            # A one-line string ends with its line: whatever this was, the next line is code again.
            return position, "".join(out)
        else:
            out.append(blank(text[position]))
            position += 1
    return len(text), "".join(out)


def masked_interpolation(text, start):
    """`(end, masked)` for the code of an interpolation that begins at `start`, after its `(`, up to and with its `)`,
    which is blanked."""
    out, depth, position = [], 1, start
    while (found := IN_INTERPOLATION.search(text, position)):
        out.append(text[position:found.start()])
        mark, position = found.group(), found.end()
        if mark == "(":
            depth += 1
            out.append(mark)
        elif mark == ")":
            depth -= 1
            if depth == 0:
                return position, "".join(out) + " "
            out.append(mark)
        else:
            position, piece = masked_piece(text, found)
            out.append(piece)
    return len(text), "".join(out) + text[position:]


def masked_piece(text, found):
    """`(end, masked)` for the comment or string literal whose beginning the match `found` is."""
    if found.group() in ("//", "/*"):
        end = comment_end(text, found.start())
        return end, blank(text[found.start():end])
    return masked_string(text, found.start())


def masked(text):
    """`text`, line for line, with its comments and the characters of its strings blanked, so that every brace and every
    name left is code's."""
    out, position = [], 0
    while (found := COMMENT_OR_STRING.search(text, position)):
        out.append(text[position:found.start()])
        position, piece = masked_piece(text, found)
        out.append(piece)
    return "".join(out) + text[position:]


def condition_value(condition, conditions=CONDITIONS):
    """True, False, or None (unknown) for an `#if` expression in the given build. The device build in Release
    supplies the defaults. A condition with parentheses around a part of it is unknown."""
    def joined(parts, settles):
        """The value of `parts` when one that is `settles` decides them all: False for `&&`, True for `||`."""
        values = [condition_value(part, conditions) for part in parts]
        if settles in values:
            return settles
        return None if None in values else not settles

    condition = condition.strip()
    if "||" in condition:
        return joined(condition.split("||"), True)
    if "&&" in condition:
        return joined(condition.split("&&"), False)
    if condition.startswith("!"):
        value = condition_value(condition[1:], conditions)
        return None if value is None else not value
    return conditions.get(condition.replace(" ", ""))


def for_the_iphone(text, conditions=CONDITIONS):
    """The masked `text` without branches this iPhone build omits. The test runner supplies Simulator conditions."""
    out = []
    # For each open #if: [this branch is compiled, a branch before it is known to be the one].
    stack = []
    for line in text.split("\n"):
        word, _, condition = line.strip().replace("\t", " ").partition(" ")
        if word == "#if":
            value = condition_value(condition, conditions)
            stack.append([value is not False, value is True])
        elif word == "#elseif" and stack:
            value = condition_value(condition, conditions)
            stack[-1] = [not stack[-1][1] and value is not False, stack[-1][1] or value is True]
        elif word == "#else" and stack:
            stack[-1][0] = not stack[-1][1]
        elif word == "#endif" and stack:
            stack.pop()
        elif all(kept for kept, _ in stack):
            out.append(line)
    return "\n".join(out)


# ---------------------------------------------------------------------------
# The program: its types, their members, and what each names.
# ---------------------------------------------------------------------------

# The head of a top-level declaration with a body: its keyword and its name.
HEAD = re.compile(r"\b(class|struct|enum|actor|protocol|extension)\s+([A-Za-z_][\w.]*)")
# A line that begins a member of a type, or a global: its modifiers, its keyword, and its name.
MEMBER = re.compile(
    r"^[ \t]*((?:@\w+(?:\([^)\n]*\))?[ \t]+|(?:public|package|internal|private|fileprivate|final|static|class|override"
    r"|mutating|nonmutating|nonisolated|lazy|weak|unowned|indirect|required|convenience)(?:\(\w+\))?[ \t]+)*)"
    r"(func|var|let|case|struct|class|enum|actor|typealias|init|subscript|protocol)\b[ \t]*`?(\w*)", re.M)
# The keywords of a member that belongs to the type itself without the word `static`. A `case` is not one: naming it makes
# a value of the type.
TYPE_LEVEL = frozenset({"struct", "class", "enum", "actor", "typealias", "protocol"})
# A name, and the member asked of it, if any (`LibraryView.countText`), which the match leaves for the next one.
NAME = re.compile(r"([A-Za-z_]\w*)(?=(?:\s*\.\s*`?([A-Za-z_]\w*))?)")
# Members so common that using one proves nothing about one extension of a system type.
COMMON_MEMBERS = frozenset({"body", "id", "description", "init", "value", "name", "title", "text", "count", "hash", "", "_"})

# A piece of code: `code`, its masked text; `names`, the set of (name, the member asked of it or "") in it.
Piece = collections.namedtuple("Piece", "code names")
# One type with its extensions: `files`, where it is declared; `in_area`, whether that is among the Mac's screens;
# `pieces`, all its code; `members`, {name: its pieces}; `static`, the members that belong to the type itself.
Type = collections.namedtuple("Type", "files in_area pieces members static")
# Code that is no type of the app's: `members`, the names by which it can be used; `piece`, the code.
Loose = collections.namedtuple("Loose", "members piece")


def piece_of(code):
    """The Piece of `code`."""
    return Piece(code, frozenset((found.group(1), found.group(2) or "") for found in NAME.finditer(code)))


def declarations(text):
    """`[(keyword, name, code)]` for the top-level declarations of the masked `text`. Code between two of them (a global
    constant, a type's attributes) goes with the one after it, and code with no type's head is ("loose", "", code)."""
    out, depth, start, opened = [], 0, 0, 0
    for brace in re.finditer(r"[{}]", text):
        if brace.group() == "{":
            opened = brace.start() if depth == 0 else opened
            depth += 1
            continue
        depth = max(0, depth - 1)
        if depth == 0:
            heads = HEAD.findall(text[start:opened])
            keyword, name = heads[-1] if heads else ("loose", "")
            out.append((keyword, name.split(".")[0], text[start:brace.end()]))
            start = brace.end()
    if text[start:].strip():
        out.append(("loose", "", text[start:]))
    return out


def members_of(code):
    """`[(name, belongs to the type itself, code)]` for the members in the body of the type or extension `code`. Each
    reaches to the next one, so the attributes above a member go with the one before it."""
    opened = code.find("{")
    body = code[opened + 1:code.rfind("}")] if opened >= 0 else ""
    # How deep inside brackets of any kind each position that ends or begins one is.
    marks, depth = [(0, 0)], 0
    for bracket in re.finditer(r"[{}()\[\]]", body):
        depth += 1 if bracket.group() in "{([" else -1
        marks.append((bracket.end(), depth))
    starts, mark = [], 0
    for found in MEMBER.finditer(body):
        while mark + 1 < len(marks) and marks[mark + 1][0] <= found.start(2):
            mark += 1
        # The modifiers may hold balanced parentheses (`private(set)`), so the depth is the keyword's.
        if marks[mark][1] == 0:
            modifiers, keyword, name = found.groups()
            of_type = keyword in TYPE_LEVEL or bool(re.search(r"\b(?:static|class)\b", modifiers))
            starts.append((found.start(), name or keyword, of_type))
    ends = [start for start, _, _ in starts[1:]] + [len(body)]
    return [(name, of_type, body[start:end]) for (start, name, of_type), end in zip(starts, ends)]


def excluded_paths(project_text, target="TextMouthiOS"):
    """The paths, relative to TextMouth/, that `target` leaves out of the app's folder, from project.yml's text: the
    entries of its `excludes` list, each a folder ("Views/", from "Views/**") or a file. Raises ValueError when the
    target or its list is not where this looks."""
    found = re.search(rf"^  {target}:\n(.*?)(?=^  \S|\Z)", project_text, re.M | re.S)
    listed = re.search(r"^      - path: TextMouth\n        excludes:\n((?: {10}\S.*\n)+)", found.group(1), re.M) if found else None
    if not listed:
        raise ValueError(f"project.yml lists no excludes for {target}")
    return [entry.replace("**", "") for entry in re.findall(r'^ {10}- "([^"]+)"', listed.group(1), re.M)]


def read_program(repo):
    """`(types, loose, roots)` of the iPhone app in the checkout `repo`: {name: Type}, [Loose], and the names of the types
    the system starts (ROOTS)."""
    app = Path(repo) / "TextMouth"
    left_out = tuple(excluded_paths((Path(repo) / "project.yml").read_text(encoding="utf-8")))
    found = []
    for path in sorted(app.rglob("*.swift")):
        relative = path.relative_to(app).as_posix()
        if not relative.startswith(left_out):
            text = for_the_iphone(masked(path.read_text(encoding="utf-8", errors="replace")))
            found += [(relative, *declaration) for declaration in declarations(text)]
    types, loose, roots = {}, [], set()
    for relative, keyword, name, _ in found:
        if keyword not in ("loose", "extension"):
            files = types[name].files if name in types else []
            in_area = relative.startswith(AREA) and (name not in types or types[name].in_area)
            types[name] = Type(files + [relative], in_area, [], collections.defaultdict(list), set())
    for relative, keyword, name, code in found:
        piece = piece_of(code)
        if keyword == "loose" or name not in types:
            # Loose code is used by a global's name, and a system type's extension by a member's.
            names = {member for _, _, member in MEMBER.findall(code)} | {other for _, other in HEAD.findall(code)
                                                                        if keyword == "loose"}
            loose.append(Loose(frozenset(names - COMMON_MEMBERS), piece))
            continue
        entry = types[name]
        entry.pieces.append(piece)
        for member, of_type, member_code in members_of(code):
            entry.members[member].append(piece_of(member_code))
            if of_type:
                entry.static.add(member)
        if ROOTS.search(code):
            roots.add(name)
    return types, loose, roots


def reach(types, loose, roots):
    """`(used, helpers)`: the names of the types whose instances or whole selves code reached from `roots` uses, and
    {type: the names of its members} for the types of AREA that reached code names only by static members.

    A type outside AREA is used as soon as it is named. One in AREA that is named by a static member is reached in that
    member alone, and from there in the static members its code names; a helper that names its own type for anything
    else may make a value of it, so the whole type is used."""
    used, helpers = set(), collections.defaultdict(set)
    names, waiting, left = set(), [], list(loose)

    def use(name):
        """The whole type `name` is reached."""
        if name not in used:
            used.add(name)
            waiting.extend((piece, None) for piece in types[name].pieces)

    def use_member(name, member):
        """The one member `member` of the type `name` is reached."""
        if name not in used and member not in helpers[name]:
            helpers[name].add(member)
            waiting.extend((piece, name) for piece in types[name].members[member])

    for root in roots:
        use(root)
    while waiting or left:
        while waiting:
            piece, owner = waiting.pop()
            for name, member in piece.names:
                names.add(name)
                if owner and name in types[owner].static:
                    # A helper's code names another static member of its own type.
                    use_member(owner, name)
                name = owner if owner and name == "Self" else name
                if name in types:
                    entry = types[name]
                    if entry.in_area and member in entry.static:
                        use_member(name, member)
                    else:
                        use(name)
        # Loose code is reached when a name of its own is; code with no such name always is.
        reached = [piece for members, piece in left if not members or members & names]
        left = [entry for entry in left if entry.members and not entry.members & names]
        if not reached:
            break
        waiting.extend((piece, None) for piece in reached)
    return used, {name: members for name, members in helpers.items() if name not in used and members}


# ---------------------------------------------------------------------------
# The link map: the bytes of each group.
# ---------------------------------------------------------------------------

# A type of the app's in a demangled name, and what follows it: `TextMouth.LibraryView`, or, for a private one,
# `TextMouth.(Row in _0123ABCD)`; then `.member`, or `.(member in _0123ABCD)`.
OWNER = re.compile(rf"\b{APP_MODULE}\.(?:\((\w+) in _\w+\)|(\w+))(?:\.\(?(\w+))?")


# What separates a closure from the code around it in a demangled name: " in ", but neither a private name's
# discriminator (`(Row in _0123ABCD)`) nor an extension's module (`(extension in TextMouth)`).
CONTEXT = re.compile(r" in (?!_|\w+\))")
# Between a specialization's types and the generic code it specializes.
SPECIALIZED = "> of "
# Before the type whose conformance a protocol's witness belongs to.
CONFORMANCE = "in conformance "


def subjects(demangled):
    """The parts of the demangled name `demangled` that may name its owner, the likeliest first, and last the whole name.
    A name gives the types of its parameters too, and a closure's come before the code it is in, so the first type in the
    name is often no owner: `closure #1 (TextMouth.Book) -> () in TextMouth.LibraryView.body.getter`."""
    if CONFORMANCE in demangled:
        yield demangled.rpartition(CONFORMANCE)[2]
    if SPECIALIZED in demangled:
        demangled_code = demangled.rpartition(SPECIALIZED)[2]
        yield CONTEXT.split(demangled_code)[-1]
        yield demangled_code
    if "closure #" in demangled:
        yield CONTEXT.split(demangled)[-1]
    yield demangled


def owner_of(demangled):
    """`(type, member)` that the demangled name `demangled` belongs to: the first of the app's own types in the likeliest
    of its `subjects` to have one, and the member named after it, or "" for either."""
    for subject in subjects(demangled):
        found = OWNER.search(subject)
        if found:
            return found.group(1) or found.group(2), found.group(3) or ""
    return "", ""


def demangle(names):
    """The demangled form of each of `names`, by Xcode's swift-demangle; a name that is no Swift name comes back as it is.
    Raises ValueError when the tool gives another number of lines than it was given."""
    given = "\n".join(name.replace("\n", " ") for name in names) + "\n"
    result = subprocess.run(["xcrun", "swift-demangle"], input=given, capture_output=True, text=True, check=True)
    lines = result.stdout.split("\n")[:-1]
    if len(lines) != len(names):
        raise ValueError(f"swift-demangle gave {len(lines)} lines for {len(names)} names")
    return lines


# What a map's bytes come to: `unused` and `helpers`, {type of AREA: bytes that can go}; `kept`, the bytes of the helpers
# themselves; `area`, the bytes of every type of AREA; `elsewhere`, {type outside AREA that nothing reaches: bytes}; and
# `types`, the bytes of all the app's types.
Count = collections.namedtuple("Count", "unused helpers kept area elsewhere types")


def count(symbols, types, used, helpers):
    """The Count of `symbols`, an iterable of (demangled name, bytes)."""
    unused, partly, elsewhere = collections.Counter(), collections.Counter(), collections.Counter()
    kept = area = total = 0
    for demangled, size in symbols:
        name, member = owner_of(demangled)
        if name not in types:
            continue
        total += size
        in_area = types[name].in_area
        area += size if in_area else 0
        if name in used:
            continue
        if name in helpers:
            if member in helpers[name]:
                kept += size
            else:
                partly[name] += size
        else:
            (unused if in_area else elsewhere)[name] += size
    return Count(unused, partly, kept, area, elsewhere, total)


def load_app_size():
    """Scripts/ios/app-size.py, loaded by path (its name has a hyphen): it reads a link map, and says which bytes of the
    file each symbol holds."""
    spec = importlib.util.spec_from_file_location("app_size", ROOT / "Scripts" / "ios" / "app-size.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def read_text(path):
    """The text of the file at `path`, which may be compressed (.gz)."""
    opened = gzip.open if str(path).endswith(".gz") else open
    with opened(path, "rt", encoding="utf-8", errors="replace") as handle:
        return handle.read()


def symbols_in(map_path):
    """`[(demangled name, bytes of the file)]` for the symbols of the link map at `map_path`, the zero-filled left out."""
    app_size = load_app_size()
    counted = [(name, size) for _, name, section, size in app_size.counted_symbols(app_size.read_link_map(read_text(map_path)))
               if section not in app_size.ZERO_FILL_SECTIONS]
    return list(zip(demangle([name for name, _ in counted]), (size for _, size in counted)))


def largest(sizes, top):
    """The `top` largest of the {name: bytes} `sizes`, as "Name 12,345", with how many more there are."""
    listed = ", ".join(f"{name} {size:,}" for name, size in sizes.most_common(top))
    return listed + (f", and {len(sizes) - top} more" if len(sizes) > top else "")


def report(types, used, helpers, counted=None, top=15):
    """The lines a person reads: the groups by their number of types, and, with a Count, by their bytes."""
    area = {name for name, entry in types.items() if entry.in_area}
    unused = area - used - set(helpers)
    lines = [f"The Mac's folders declare {len(area)} types that the iPhone app compiles: {len(area & used)} it uses, "
             f"{len(helpers)} it uses only for helpers, and {len(unused)} nothing on the iPhone names."]
    if counted is None:
        lines += [f"  unused: {', '.join(sorted(unused))}"]
        return lines + [f"  helpers of {name}: {', '.join(sorted(members))}" for name, members in sorted(helpers.items())]
    now, later = sum(counted.unused.values()), sum(counted.helpers.values())
    elsewhere = sum(counted.elsewhere.values())
    lines += [f"Their symbols hold {counted.area:,} bytes of the {counted.types:,} that name a type of the app's.",
              f"Can go as it is: {now:,} bytes, of types nothing on the iPhone names.",
              f"Can go once the helpers are elsewhere: {later:,} bytes more; the helpers themselves hold {counted.kept:,}.",
              f"In other folders, of types only those screens use: {elsewhere:,} bytes.",
              f"All three together: {now + later + elsewhere:,} bytes, at the low side (see the tool's own notes)."]
    for title, sizes in (("unused", counted.unused), ("used for helpers", counted.helpers), ("elsewhere", counted.elsewhere)):
        if sizes:
            lines.append(f"  The largest, {title}: {largest(sizes, top)}.")
    return lines


def lines_for(repo, map_path=None, top=15):
    """The report's lines for the checkout `repo`, with the bytes of the map at `map_path` when there is one."""
    types, loose, roots = read_program(repo)
    used, helpers = reach(types, loose, roots)
    counted = count(symbols_in(map_path), types, used, helpers) if map_path else None
    return report(types, used, helpers, counted, top)


def main(argv=None):
    """The command line (see the module's docstring)."""
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("link_map", nargs="?", help="the iPhone app's link map, plain or .gz")
    parser.add_argument("--sources-only", action="store_true", help="list the groups of types, with no map")
    parser.add_argument("--repo", default=str(ROOT), help="the checkout the app was built from (default: this one)")
    parser.add_argument("--top", type=int, default=15, help="how many types of each group to name")
    args = parser.parse_args(argv)
    if bool(args.link_map) == args.sources_only:
        parser.error("give a link map, or --sources-only")
    print("\n".join(lines_for(args.repo, args.link_map, args.top)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
