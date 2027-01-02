"""screen_walks.py: an interface test opens every screen of both apps and reads it whole, or a table says why none can.

With VoiceOver on, TextMouth ended in two tabs of Settings as their rows were read, and no test had ever opened those tabs
(B500, B502). The walks (`*Screens.swift` in TextMouthMacUITests and TextMouthiOSUITests) now open the app's windows and
sheets as a person does and read every element of each. This rule keeps them complete: whatever puts a window, a sheet, or a
pushed screen on the screen has a row in screen_walks.conf, which names the walk's screen or the older test that reads it.

source_rules.py runs the rule on a working tree or a commit. Its blind spots: plain alerts and confirmation questions, which
have no views of their own, and a screen that is named in the table but shows more in some state than the walk sees.

Python 3 standard library only.
"""
import re
from pathlib import Path

TABLE = Path(__file__).with_suffix(".conf")
TABLE_NAME = f"Scripts/test/{TABLE.name}"
MAC, PHONE = "TextMouthMacUITests", "TextMouthiOSUITests"
# The first walk, a path under TextMouthMacUITests/. A commit from before it has no walks to be held to.
FIRST_WALK = "LibraryScreens.swift"
WALK = re.compile(r"(?:^|/)\w+Screens\.swift$")

COMMENT = re.compile(r"(?m)^[^\S\n]*//.*$")
# What presents a screen: a sheet's state, or else the name of what makes a window or a pushed screen.
PRESENTER = re.compile(
    r"\.(?:sheet|popover|fullScreenCover|inspector)\(\s*(?:item|isPresented):\s*([^\s,)]+)"
    r"|\b((?:WindowGroup|Window|DocumentGroup|MenuBarExtra|NavigationLink|navigationDestination)(?=\(| \{)"
    r"|(?:NSWindow|NSPanel)(?=\()|accessoryView(?= = ))"
    r"|\bclass \w+: (NSWindow|NSPanel)\b"
    r"|(?<=    )(Settings)(?= \{)"
)
# A test of TextMouthMacUITests or TextMouthiOSUITests, where the table doesn't name a walk's screen.
TEST = re.compile(r"(\w+)\.(test\w+)")
# The fewest letters of a reason that explains something.
SHORTEST_REASON = 15


def presenters(app):
    """Yield the file, the line, and the name of whatever presents a screen; the second of a name in a file is `NAME #2`."""
    for path, text in app.items():
        seen = {}
        for match in PRESENTER.finditer(text):
            if text[text.rfind("\n", 0, match.start()) + 1:match.end()].lstrip().startswith("//"):
                continue
            name = next(filter(None, match.groups()))
            seen[name] = seen.get(name, 0) + 1
            yield path, text.count("\n", 0, match.start()) + 1, name if seen[name] == 1 else f"{name} #{seen[name]}"


def rows(table):
    """Yield the line, the file, the presenter, the enumeration's case or "", and what the row says, for each row."""
    for number, line in enumerate(table.split("\n"), 1):
        if not line.strip() or line.startswith("#"):
            continue
        if len(parts := [part.strip() for part in line.split(" | ")]) != 3:
            raise ValueError(f"{TABLE_NAME}:{number}: a row is FILE | PRESENTER | SCREEN")
        path, shown, screens = parts
        name, _, case = shown.partition(", ")
        yield number, path, name, case, screens


def cases_of(name, path, app):
    """The file, the line, and the cases of the enumeration `name`: the one in `path`, or else the app's own."""
    start = re.compile(rf"(?m)^([^\S\n]*)(?:\w+ )*enum {re.escape(name)}\b[^{{\n]*\{{")
    for file in [path, *app]:
        if f"enum {name}" not in app[file] or not (found := start.search(code := COMMENT.sub("", app[file]))):
            continue
        # The project's own layout: the cases one step further in than the enumeration, which ends at its own depth.
        body = code[found.end():code.index(f"\n{found[1]}}}", found.end())]
        lines = re.findall(rf"(?m)^{found[1]}    (?:indirect )?case (.+)$", body)
        names = [re.match(r"\w+", part.strip())[0] for line in lines for part in re.sub(r"\([^)]*\)", "", line).split(",")]
        return file, code.count("\n", 0, found.start()) + 1, names
    raise ValueError(f"no enumeration {name}")


def reads(screen, path, tests):
    """Whether a walk has the screen of that name, or the test it names exists, in the app that `path` belongs to."""
    folders = [PHONE] if path.startswith("Platform/iOS/") else [MAC] if path.startswith("Platform/macOS/") else [MAC, PHONE]
    files = [(file, text) for folder in folders for file, text in tests[folder].items()]
    if test := TEST.fullmatch(screen):
        owner = re.compile(rf"\b(?:class|extension) {test[1]}\b")
        return any(owner.search(text) and f"func {test[2]}(" in text for _, text in files)
    return any(f'"{screen}"' in text for file, text in files if WALK.search(file))


def findings(app, tests, table=None):
    """Every screen that no test reads, and every row of the table that no longer says the truth."""
    if FIRST_WALK not in tests[MAC]:
        raise KeyError(FIRST_WALK)
    table = TABLE.read_text(encoding="utf-8") if table is None else table
    advice = (f"Open it in a walk ({MAC}/*Screens.swift for the Mac, {PHONE}/PhoneScreens.swift for the iPhone) with "
              f"read(\"NAME\", ...), and add the row \"%s | %s | NAME\" to {TABLE_NAME}, or \"- REASON\" for NAME if none can")
    known = {}
    for number, path, name, case, screens in rows(table):
        known.setdefault((path, name), {})[case] = number
        where = f"{TABLE_NAME}:{number}: screen-walks:"
        if screens.startswith("- "):
            if len(screens) < SHORTEST_REASON:
                yield f"{where} say why no interface test can open what {name} presents in {path}"
            continue
        for screen in screens.split("; "):
            if not reads(screen, path, tests):
                yield (f"{where} no walk reads a screen \"{screen}\", and no test has that name; "
                       "write the step, or correct the name")
    present = {}
    for path, line, name in presenters(app):
        present[path, name] = line
        if (path, name) not in known:
            yield f"TextMouth/{path}:{line}: screen-walks: no interface test reads what {name} presents. {advice % (path, name)}"
    for (path, name), cases in known.items():
        if (path, name) not in present:
            yield (f"{TABLE_NAME}:{min(cases.values())}: screen-walks: {path} no longer presents {name}; "
                   "take the row out, or correct it if the screen moved")
            continue
        for kind in sorted({case.rpartition(".")[0] for case in cases if case}):
            file, line, names = cases_of(kind, path, app)
            listed = {case.rpartition(".")[2]: number for case, number in cases.items() if case.rpartition(".")[0] == kind}
            for missing in [each for each in names if each not in listed]:
                shown = f"{name}, {kind}.{missing}"
                yield (f"TextMouth/{file}:{line}: screen-walks: no interface test reads the sheet {missing}. "
                       f"{advice % (path, shown)}")
            for case in [each for each in listed if each not in names]:
                yield f"{TABLE_NAME}:{listed[case]}: screen-walks: {kind} has no case {case}; take the row out, or correct it"
