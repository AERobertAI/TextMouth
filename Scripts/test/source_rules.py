"""Check the working tree against source-text rules (TL88, TL126).

Most rules own their patterns and tables directly here, with no duplicate Swift
test. Three literal checks still read their Swift tests (`LITERALS`) because
those tests also assert on app types at runtime; if one changes shape, stop and
point to its test instead of silently passing.
"""
import ast
import re
import sys
from pathlib import Path

# python3 -I leaves this folder out of sys.path, and an import from it must leave no __pycache__ in the repository.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import difflint  # noqa: E402
import screen_walks  # noqa: E402
import scroll_fields  # noqa: E402
from swiftui_shape import after_group  # noqa: E402

ROOT = Path(__file__).resolve().parents[2]
TESTS = "TextMouthProductionTests"
# iPhone type names outside #if os(iOS) in shared code.
PHONE_NAME = re.compile(r"\bPhone[A-Z]\w*")
PHONE_FOLDERS = ("Phone/", "Platform/iOS/")
# Test teardown rules: (pattern, guard, exemptions, by_basename, advice).
TEST_BUNDLES = (("TextMouthProductionTests", 51), ("TextMouthiOSTests", 1), ("TextMouthiOSUITests", 1))
MAKERS = (
    (
        re.compile(r"\bFeedCenter\s*(?:\.init)?\s*\(\s*environment\s*:"),
        "FeedCenter",
        frozenset({"FeedTestSupport.swift", "FeedEngineTestSupport.swift"}),
        True,
        "make each engine with makeFeedEngine(on:), whose teardown lands its writes before the test's folders go",
    ),
    (
        re.compile(r"(?<![A-Za-z0-9_])ConfigService\s*(?:\.init)?\s*\(\s*fileURL\s*:|(?<![A-Za-z0-9_)\]])\.init\s*\(\s*fileURL\s*:"),
        "fileURL",
        frozenset({
            "TextMouthProductionTests/ConfigServiceTestSupport.swift",
            "TextMouthProductionTests/ConfigTestWorldTeardownTests.swift",
        }),
        False,
        "make each config service with makeConfigService(fileURL:), whose teardown drops its waiting save",
    ),
)
# Reading-list import routes: each call site must forward the shown view's reading-list choice.
IMPORT_ROUTES = (
    ("Views/ContentView.swift", (
        "addingToReadingList: shownView.addsImportedBooksToReadingList",
        "let addsToReadingList = shownView.addsImportedBooksToReadingList",
        "addingToReadingList: addsToReadingList",
    )),
    ("Views/Library/LibraryView.swift", (
        "textHub.request(folderPath: currentFolderPath, addsToReadingList: location.addsImportedBooksToReadingList)",
        "addsToReadingList: location.addsImportedBooksToReadingList, takesCommand: takesCommand",
    )),
    ("Phone/PhoneNewFromText.swift", (
        "addingToReadingList: fields.addsToReadingList",
    )),
    ("Views/Library/AddFromURLSheet.swift", (
        "folderPath: folderPath, addsToReadingList: addsToReadingList",
    )),
    ("Platform/iOS/Views/Library/PhoneLibraryView.swift", (
        "showAddToLibrary(at: rows.location)",
    )),
    ("Platform/iOS/Services/PhoneImportCopier.swift", (
        "addToLibraryFolder = PhoneAddToLibraryRequest(location: location)",
        "destination: .library(request)",
        "importWithoutOpening(copies, into: library, for: request, passwords: passwords)",
    )),
)
# Direct source assertions from tests that also check app types at runtime.
LITERALS = (
    ("PhoneLaunchRequestTests.swift", "testTheRequestIsReadOnlyInTheIPhonesDebugBuild", "sheet"),
    ("PhoneLibraryVocabularyTests.swift", "testEditDetailsWordsAreTheMacs", "reader"),
    ("PhoneReaderVocabularyTests.swift", "testThePlaybackBarsWordsAreTheMacs", "macView"),
)
# Queued index-file import checks (B60).
QUEUED_INDEX_SERVICE = (
    "Services/FileImportService+IndexFiles.swift",
    (
        "#if os(iOS)\n        let onPhone = true\n        #else\n        let onPhone = false\n        #endif",
        "#if os(iOS)\n                throw PhoneImportRefusal.indexFile\n                #else",
    ),
)
QUEUED_INDEX_MODEL = (
    "ViewModels/LibraryViewModel+Import.swift",
    "captions.isEmpty ? [(url, true)] : captions.map { ($0, false) }",
    # The queued import hands on whether to ask, and the import of one source asks.
    (
        ("func importSingleFileAsync(", "source, asksIfIndexFile: asksIfIndexFile, toFolder: folderPath,"),
        ("func importSource(", "if asksIfIndexFile {\n" + " " * 12 + "return try FileImportService.importChosenFile(from: source,"),
    ),
)
# Import sheet answer paths (must answer off the main actor except automatic answers).
IMPORT_ANSWER_PATHS = (
    "Views/Library/ImportDecisionPresenter.swift",
    "Platform/iOS/Services/PhoneImportCopier.swift",
)
# The bundles that are compiled with the app, and what comes before a name that Swift declares.
UNIT_TESTS = (TESTS, "TextMouthTests", "TextMouthiOSTests")
DECLARED = r"\b(?:var|let|func|case|struct|class|enum|actor|protocol|typealias)\s+"
# Patterns for `lazy_first` (B376, TL123).
LAZY = re.compile(r"\.\s*lazy\b")
MEMBER = re.compile(r"\.\s*(\w+)")
LAZY_KEEPERS = frozenset({"filter", "map", "reversed", "dropFirst", "dropLast", "drop", "prefix", "suffix", "joined", "lazy"})
LAZY_BINDING = re.compile(r"\b(?:let|var)\s+(\w+)\s*(?::[^=\n]+)?=")
CONDITION_START = re.compile(r"(?:else\s+)?(?:if|while|switch|for)\b")
QUIT_CALL = re.compile(r"terminate\(|#selector\([^)]*terminate|\b_?exit\(")
FIXED_FONTS = (
    re.compile(r"\.system\(\s*size\s*:"),
    re.compile(r"\.custom\(\s*[^,()]*(\([^()]*\))?[^,()]*,\s*fixedSize\s*:"),
)
# Unchecked concurrency escapes (TODO Q02): each must name its confinement in a comment on the three lines above,
# and its count is pinned here so additions and removals are reviewed with the code.
PINNED_CONCURRENCY = {
    "@unchecked Sendable": 30,
    "nonisolated(unsafe)": 19,
}
CONCURRENCY_PATTERNS = {
    "@unchecked Sendable": re.compile(r"@unchecked\s+Sendable\b"),
    "nonisolated(unsafe)": re.compile(r"\bnonisolated\(unsafe\)"),
}
STRING_LITERAL = re.compile(r'"(?:[^"\\]|\\.)*"')
CONFINEMENT_WORD = re.compile(r"[A-Z]+(?![a-z])|[A-Z]?[a-z]+|[0-9]+")
CONFINEMENT_PREFIXES = ("lock", "queue", "actor", "thread", "mutex")
ATOMIC_WRITE_ALLOWED = frozenset({
    "Base/SavedFile.swift",
    "Platform/macOS/Services/InterfaceTextEditing.swift",
    "Services/TextSubstitutionService+Lexicon.swift",
    "Views/Feeds/OPMLImportSheet.swift",
})
MARKUP_ENTRY = re.compile(r"SwiftSoup\.parse|(?<![A-Za-z0-9_])Parser\.(parse|xmlParser|htmlParser)|\.parseInput\(|XmlTreeBuilder\(")
SWIFTSOUP_PARSE = re.compile(r"SwiftSoup\.parse")
BIG_STACK_PARSE = re.compile(r"onLargeStack\s*\{\s*try\s+requireDepth\(of:\s*SwiftSoup\.parse")
PICTURE_FORBIDDEN = ("PrivateCloudCompute", "URLSession", "URLRequest", "NWConnection", "import Network", "CFNetwork")
SYSTEM_FOCUS_ARRIVAL = r".environment(\.systemFocusOnArrival"
# DiagnosticLog content policy (TODO Q07): functions that write logs and patterns they must not interpolate.
LOG_FUNCTIONS = (
    ("DiagnosticLog.event", "event", None),
    ("DiagnosticLog.trace", "trace", None),
    ("DiagnosticLog.log", None, None),
    ("SleepTimerService.log", None, None),
    ("timerLog", None, None),
    ("transitionLog", None, None),
    ("routingLog", None, None),
    ("voiceOverFocusLog", "trace", None),
    ("diagnostic", "trace", "NowPlayingService.swift"),
    ("TextMouthPaths.appendLog", "event", None),
    ("LogWriter.shared.append", "event", None),
)
COMMENT_LINE = re.compile(r"(?m)^[^\S\n]*//.*$")
LOG_BOOK_TEXT = re.compile(
    r"\b(chapterText|speakText|modifiedText|currentText|speechString|excerpt|accessibilityLabel)\b|\.(text|pattern|replacement)\b"
)
LOG_ABS_PATH = re.compile(r"\.(path|filePath|absoluteString)\b")
LOG_TITLE = re.compile(r"\.title\b|\b[a-z][A-Za-z0-9]*Title\b")
# An event names a book by its diagnosticTitle, which is its title only where the log may hold it: never for a podcast
# episode or a temporary book (FR131). A parser has no row to ask, and its caller cuts its lines (`withBookLogging`); a
# feed has a title of its own.
LOG_BOOK_TITLE = re.compile(r"\.title\b|\bbookTitle\b(?!:)")
LOG_TITLED_CATEGORY = re.compile(r"\s*(?:\.event,\s*)?\.(?:import|feeds)\b")
LOG_INTERFACE_LANG = re.compile(
    r"\b(InterfaceText\.line|CountWording\.(?!englishSeconds\b|phrase\b)\w+|TimeFormatting\.\w+|"
    r"interface(Formatted|Percent|FileSize|Clock|ClockPart|Words))\b"
)
LOG_LENGTH = re.compile(r"(\.utf16Length|\.utf16\.count|\.count|\.isEmpty|\.length)\b")
LOG_TAGGED = re.compile(r'"[A-Z][A-Z0-9]*(_[A-Z0-9]+)+[: ]')


def required(source, pattern):
    """Read one field of a Swift fixture, rejecting a missing anchor."""
    match = re.search(pattern, source, re.DOTALL)
    if not match:
        raise ValueError(f"cannot find {pattern!r}")
    return match[1]


def outside_ios(text):
    """Lines compiled outside `#if os(iOS)`, including nested conditions and the Mac's `#else`."""
    frames = []
    for number, raw in enumerate(text.split("\n"), 1):
        line = raw.strip()
        if line.startswith("#if "):
            condition = line[4:].strip()
            frames.append((condition == "os(iOS)", condition in ("os(macOS)", "!os(iOS)")))
        elif line.startswith("#elseif "):
            frames[-1:] = [(line[8:].strip() == "os(iOS)", False)]
        elif line == "#else" and frames:
            frames[-1] = (frames[-1][1], False)
        elif line == "#endif":
            del frames[-1:]
        elif not any(ios for ios, _ in frames):
            code = raw.partition("//")[0].strip()
            if code:
                yield number, code


def phone_names(app):
    """No file outside the iPhone's folders may name a `Phone*` type outside `#if os(iOS)`."""
    for path, text in app.items():
        if not path.startswith(PHONE_FOLDERS) and "Phone" in text:
            for number, code in outside_ios(text):
                match = PHONE_NAME.search(code)
                if match:
                    yield (f"TextMouth/{path}:{number}: IOSBranchTests: move {match[0]} "
                           "inside #if os(iOS) or use a shared type")


def makings(text, pattern):
    """Count the first line of each call, ignoring matches after // on that line."""
    previous, number = 0, 1
    for match in pattern.finditer(text):
        start = match.start()
        number += text.count("\n", previous, start)
        previous = start
        if text.find("//", text.rfind("\n", 0, start) + 1, start) == -1:
            yield number


def check_makers(sources, full_tree=True):
    """Each test bundle must use the teardown helpers for FeedCenter and ConfigService."""
    bundles = [(folder, minimum if full_tree else 1) for folder, minimum in TEST_BUNDLES]
    for pattern, guard, allowed, by_basename, advice in MAKERS:
        for folder, minimum in bundles:
            for path, text in sources(folder, minimum).items():
                relative = f"{folder}/{path}"
                key = path.rsplit("/", 1)[-1] if by_basename else relative
                if key not in allowed and guard in text:
                    for number in makings(text, pattern):
                        yield f"{relative}:{number}: test teardown: {advice}"


def missing(path, text, rule, expected):
    """Point to the longest leading phrase still present, or the file if none."""
    phrase = expected.split("\n", 1)[0]
    while phrase and phrase not in text:
        phrase = phrase.rpartition(" ")[0]
    if not phrase:
        first = re.search(r"\w+", expected)
        phrase = first[0] if first else ""
    number = text.count("\n", 0, max(0, text.find(phrase))) + 1
    return f"TextMouth/{path}:{number}: {rule}: restore {expected!r}"


def imports(app):
    """Compare each reading-list route ignoring whitespace, including wrapping in argument lists."""
    for path, arguments in IMPORT_ROUTES:
        text = app.get(path, "")
        compact = "".join(text.split())
        for argument in arguments:
            if "".join(argument.split()) not in compact:
                yield missing(path, text, "ReadingListImportRuleTests", argument)


def test_body(test, method):
    """Limit local variable lookups to one XCTest method."""
    return required(test, rf"func {method}\(\).*?\{{(.*?)\n    \}}")


def source_path(body, variable):
    """Read the file passed to the test's source helper."""
    return required(body, rf'let {variable} = try (?:Self\.)?source\("([^"]+)"\)')


def literal_checks(app, test, method, variable):
    """Read the test's positive and negative literal checks, comments included."""
    body = test_body(test, method)
    path = source_path(body, variable)
    pattern = rf'XCTAssert(True|False)\({variable}\.contains\(\s*("(?:[^"\\]|\\.)*")\s*\)'
    checks = re.findall(pattern, body)
    if not checks or len(checks) != body.count(f"{variable}.contains("):
        raise ValueError(f"check the literal assertions in {method}")
    if path not in app:
        yield f"TextMouth/{path}:1: {method}: restore the source or update its path"
        return
    text = app[path]
    for assertion, literal in checks:
        word = ast.literal_eval(literal)
        if assertion == "True" and word not in text:
            yield missing(path, text, method, word)
        elif assertion == "False" and word in text:
            number = text.count("\n", 0, text.index(word)) + 1
            yield f"TextMouth/{path}:{number}: {method}: remove {word!r}, even from comments"


def queued_import(app):
    """The chosen-file import asks about index files first and identifies the iPhone in #if os(iOS) alone."""
    rule = "queued-index-import"
    service_path, snippets = QUEUED_INDEX_SERVICE
    service_text = app.get(service_path, "")
    for snippet in snippets:
        if snippet not in service_text:
            yield missing(service_path, service_text, rule, snippet)
    model_path, captions, questions = QUEUED_INDEX_MODEL
    model_text = app.get(model_path, "")
    if captions not in model_text:
        yield missing(model_path, model_text, rule, captions)
    for start, question in questions:
        if start not in model_text or model_text.find(question) <= model_text.index(start):
            yield missing(model_path, model_text, rule, question) + f" after {start!r}"


def import_answers(app):
    """Both import sheets answer off the main actor; only PhoneImportQuestion.automaticAnswer may be synchronous."""
    rule = "import-answers-off-main"
    expected = ".answerImportDecisionOffMain("
    forbidden = ".answerCurrentImportDecision("
    synchronous = ".answerImportDecision("
    automatic = "PhoneImportQuestion.automaticAnswer(for:"
    for path in IMPORT_ANSWER_PATHS:
        text = app.get(path, "")
        if expected not in text:
            yield missing(path, text, rule, expected)
        for hit in re.finditer(f"{re.escape(forbidden)}|{re.escape(synchronous)}", text):
            if hit[0] == synchronous and automatic in text[max(0, hit.start() - 250):hit.start()]:
                continue
            number = text.count("\n", 0, hit.start()) + 1
            yield f"TextMouth/{path}:{number}: {rule}: use {expected} for a sheet's answer"


def record_screen_wiring(app):
    """The iPhone's New Recording screen is presented from the root, reached from Add to Library, and takes Magic Tap first."""
    rule = "record-screen-wiring"
    checks = (
        ("Platform/iOS/App/PhoneRootView.swift", (".phoneRecordingPresentations(model)",)),
        ("Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift", (
            "row(for: .newRecording)",
            "RecordingWindowController.shared.requestNewRecording(inFolder: request.folderPath)",
        )),
        ("Platform/iOS/App/PhoneImportPresentations.swift", ("RecordingWindowController.shared.showRequested()",)),
    )
    for path, snippets in checks:
        text = app.get(path, "")
        for snippet in snippets:
            if snippet not in text:
                yield missing(path, text, rule, snippet)
    window_path = "Platform/iOS/App/MagicTapWindow.swift"
    window = app.get(window_path, "")
    play_pause = "session?.performMagicTap()"
    if play_pause not in window:
        yield missing(window_path, window, rule, play_pause)
        return
    play_pos = window.index(play_pause)
    for before in ("RecordingWindowController.shared.performMagicTap()", "KeptCopiesModel.stopWhatIsHeard()"):
        pos = window.find(before)
        if pos == -1 or pos >= play_pos:
            yield missing(window_path, window, rule, before) + f" before {play_pause!r}"


def _line_comment_start(line):
    """Index of the first `//` outside a double-quoted string on `line`, or None."""
    in_string = False
    escaped = False
    for index, char in enumerate(line):
        if in_string:
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
        elif char == '"':
            in_string = True
        elif char == "/" and line[index:index + 2] == "//":
            return index
    return None


def names_confinement(comment):
    """Whether `comment` has a camel-case-split word starting with lock, queue, actor, thread, or mutex."""
    return any(match[0].lower().startswith(CONFINEMENT_PREFIXES) for match in CONFINEMENT_WORD.finditer(comment))


def declarations(app):
    """Find each `@unchecked Sendable` and `nonisolated(unsafe)` declaration and whether its comment names confinement."""
    for path, text in app.items():
        if "@unchecked" not in text and "nonisolated(" not in text:
            continue
        lines = text.split("\n")
        for index, line in enumerate(lines):
            if "@unchecked" not in line and "nonisolated(" not in line:
                continue
            cut = _line_comment_start(line)
            code = STRING_LITERAL.sub('""', line if cut is None else line[:cut])
            for kind, pattern in CONCURRENCY_PATTERNS.items():
                if pattern.search(code):
                    above = [prev[start:] for prev in lines[max(0, index - 3):index]
                             if (start := _line_comment_start(prev)) is not None]
                    yield path, index + 1, kind, names_confinement("\n".join(above))


def unchecked_concurrency(app):
    """Every unchecked concurrency escape must explain what confines it, and each kind's count is pinned."""
    found = list(declarations(app))
    for path, number, kind, explained in found:
        if not explained:
            yield (f"TextMouth/{path}:{number}: unchecked-concurrency: name the lock, queue, actor, thread, or mutex "
                   f"confining {kind} in a comment on the three lines above")
    for kind, pin in PINNED_CONCURRENCY.items():
        total = sum(key == kind for _, _, key, _ in found)
        if total != pin:
            yield (f"Scripts/test/source_rules.py:1: unchecked-concurrency: found {total} {kind} declarations, "
                   f"expected {pin}; review what confines each change and update PINNED_CONCURRENCY")


def debug_lines(text):
    """Each line's code, and whether only a Debug build compiles it."""
    frames = []
    for number, raw in enumerate(text.split("\n"), 1):
        word, _, condition = raw.strip().partition(" ")
        if word == "#if":
            frames.append(condition)
        elif word == "#elseif":
            frames[-1:] = [condition]
        elif word == "#else":
            frames[-1:] = ["DEBUG" if frames[-1:] == ["!DEBUG"] else ""]
        elif word == "#endif":
            del frames[-1:]
        else:
            yield number, raw.partition("//")[0], any("||" not in each and re.search(r"(?<!!)\bDEBUG\b", each) for each in frames)


def declares(text, name, labels=False):
    """Whether `text` declares `name`, or, with `labels`, takes an argument of that name. Reading back from each place of the
    name is quick, where a search for the declaration itself tries every word."""
    return any(re.search(rf"{DECLARED}$", text[max(0, hit.start() - 16):hit.start()]) or labels and hit[1]
               for hit in re.finditer(rf"{name}\b\s*(:?)", text))


def debug_names(app, tests):
    """A test that names what the app declares for Debug builds alone needs #if DEBUG too. A release candidate builds the
    tests with the Release settings, and four such tests ended its run after 47 minutes."""
    marked = {path: list(debug_lines(text)) for path, text in app.items() if "DEBUG" in text}
    names = {name for lines in marked.values() for _, code, debug in lines if debug for name in re.findall(rf"{DECLARED}(\w+)", code)}
    # A test names a member or a type. One that it declares itself isn't the app's.
    everything = "\n".join(tests.values())
    names = {name for name in names if (name if name[0].isupper() else f".{name}") in everything and not declares(everything, name)}
    for path, text in app.items():
        found = [name for name in names if name in text]
        if found and path in marked:
            text = "\n".join(code for _, code, debug in marked[path] if not debug)
        # Release builds have it too.
        names.difference_update([name for name in found if declares(text, name, labels=True)])
    for path, text in tests.items():
        found = [name for name in names if name in text]
        for number, code, debug in debug_lines(text) if found else ():
            code = re.sub(r'"(?:[^"\\]|\\.)*"', '""', code)
            for name in found:
                if not debug and re.search(rf"(?:\.|\b(?=[A-Z])){name}\b", code):
                    yield f"{path}:{number}: a release candidate's tests: only Debug builds of the app have {name}, so put the test in #if DEBUG"


def _in_condition(code, pos):
    """Whether `pos` sits at the top level of an `if`/`while`/`switch`/`for` condition, where `{` starts the body."""
    depth = 0
    index = pos - 1
    start = 0
    while index >= 0:
        char = code[index]
        if char in ")]}":
            depth += 1
        elif char in "([{":
            if depth == 0:
                # Inside `(...)` or `[...]`, `{` after `.first` is a trailing closure, not the statement's body.
                if char in "([":
                    return False
                start = index + 1
                break
            depth -= 1
        elif depth == 0 and char == ";":
            start = index + 1
            break
        elif depth == 0 and char == "\n":
            after = code[index + 1:pos].lstrip()
            before = code[:index].rstrip()
            if not (before.endswith((",", "=", "&&", "||", "?", ":", "->", "+", "("))
                    or after.startswith((".", "??", "&&", "||", "?", ":", "+", "-"))):
                start = index + 1
                break
        index -= 1
    return bool(CONDITION_START.match(code[start:pos].lstrip()))


def _skip_call(code, pos):
    """Skip a method's `(…)` and/or trailing `{…}` across lines; return (new_pos, called)."""
    peek = pos
    while peek < len(code) and code[peek].isspace():
        peek += 1
    called = False
    if peek < len(code) and code[peek] == "(":
        pos = after_group(code, peek + 1, "()")
        called = True
        peek = pos
        while peek < len(code) and code[peek] in " \t":
            peek += 1
        if peek < len(code) and code[peek] == "{":
            pos = after_group(code, peek + 1, "{}")
    elif peek < len(code) and code[peek] == "{":
        pos = after_group(code, peek + 1, "{}")
        called = True
    return pos, called


def _balanced_prefix(prefix):
    """Whether `prefix` between `let name =` and `.lazy` stays at top level (not wrapped in `Set(...)` etc.)."""
    depth = 0
    for char in prefix:
        if char in "([{":
            depth += 1
        elif char in ")]}":
            depth -= 1
            if depth < 0:
                return False
        elif depth == 0 and char in ",;":
            return False
    return depth == 0


def _walk_lazy(code, pos, chain_start, seen_flat=None):
    """Walk a `.lazy` chain from `pos`. Return (kind, read, end_pos, seen_flat, still_lazy)."""
    still_lazy = seen_flat is not None
    while pos < len(code):
        # `[` is a subscript only on the same line; on a new line it starts an array literal.
        horiz = pos
        while horiz < len(code) and code[horiz] in " \t":
            horiz += 1
        if horiz < len(code) and code[horiz] == "[":
            if seen_flat:
                return seen_flat, "[…]", horiz, seen_flat, False
            pos = after_group(code, horiz + 1, "[]")
            continue
        if horiz < len(code) and code[horiz] in "?!" and horiz + 1 < len(code) and code[horiz + 1] in ".[":
            pos = horiz + 1
            continue
        next_pos = pos
        while next_pos < len(code) and code[next_pos].isspace():
            next_pos += 1
        member = MEMBER.match(code, next_pos)
        if not member:
            break
        name, after_name = member[1], member.end()
        if name in ("compactMap", "flatMap"):
            end, called = _skip_call(code, after_name)
            if not called:
                break
            seen_flat = seen_flat or name
            still_lazy = True
            pos = end
        elif name == "first":
            peek = after_name
            while peek < len(code) and code[peek] in " \t":
                peek += 1
            is_method = peek < len(code) and (
                code[peek] == "(" or (code[peek] == "{" and not _in_condition(code, chain_start))
            )
            if seen_flat and not is_method:
                return seen_flat, ".first", member.start(), seen_flat, False
            still_lazy = False
            break
        elif name == "last":
            if seen_flat:
                return seen_flat, ".last", member.start(), seen_flat, False
            still_lazy = False
            break
        elif name == "startIndex":
            if seen_flat:
                return seen_flat, ".startIndex", member.start(), seen_flat, False
            still_lazy = False
            break
        elif name in LAZY_KEEPERS:
            pos, _ = _skip_call(code, after_name)
            still_lazy = seen_flat is not None
        else:
            still_lazy = False
            break
    return None, None, pos, seen_flat, still_lazy


def lazy_first(app):
    """A lazy `compactMap` or `flatMap` over a collection asks its closure twice when read through `.first`, `.last`, `[…]`
    or `.startIndex`, and stops the app if the second answer is nil (B376, TL123). Use `firstResult(_:)` instead."""
    for path, text in app.items():
        if "lazy" not in text:
            continue
        masked = difflint.mask_swift(text)
        code = "\n".join(masked.code)
        raw_lines = text.split("\n")
        reported = set()

        def emit(line_index, kind, read):
            """Yield one finding per line unless excused by `// lint-ok: reason`."""
            if line_index in reported:
                return
            if difflint.suppression(raw_lines[line_index], masked.code_with_strings[line_index]):
                return
            reported.add(line_index)
            yield (f"TextMouth/{path}:{line_index + 1}: B376: .lazy.{kind} read through {read} asks twice; "
                   "use firstResult(_:) instead")

        for match in LAZY.finditer(code):
            kind, read, end, seen_flat, still_lazy = _walk_lazy(code, match.end(), match.start())
            if kind:
                yield from emit(code.count("\n", 0, match.start()), kind, read)
            elif still_lazy and seen_flat:
                line_start = code.rfind("\n", 0, match.start()) + 1
                bindings = list(LAZY_BINDING.finditer(code, line_start, match.start()))
                if bindings and _balanced_prefix(code[bindings[-1].end():match.start()]):
                    var = bindings[-1][1]
                    block_end = after_group(code, end, "{}")
                    for use in re.finditer(rf"(?<!\.)\b{re.escape(var)}\b", code[end:block_end]):
                        use_start, use_end = end + use.start(), end + use.end()
                        u_kind, u_read, _, _, _ = _walk_lazy(code, use_end, use_start, seen_flat=seen_flat)
                        if u_kind:
                            yield from emit(code.count("\n", 0, use_start), u_kind, u_read)


def quit_calls(app):
    """No line of the app quits or ends it except through QuitRequest.ask(), unless the line says `quit-ok:`."""
    for path, text in app.items():
        if "terminate" not in text and "exit(" not in text:
            continue
        for number, line in enumerate(text.split("\n"), 1):
            if not line.lstrip().startswith("//") and "quit-ok:" not in line and QUIT_CALL.search(line):
                yield (f"TextMouth/{path}:{number}: quit-while-held: use QuitRequest.ask() instead, "
                       "or add // quit-ok: <reason> on the line")


def fixed_fonts(app):
    """The iPhone app draws no fixed-size font (A11Y-GOTO): use Dynamic Type styles or `.custom(_:size:relativeTo:)`."""
    ios_files = [(path, text) for path, text in app.items() if path.startswith("Platform/iOS/")]
    if not ios_files:
        yield "TextMouth/Platform/iOS:1: fixed-fonts: restore Platform/iOS/ or update its path"
        return
    for path, text in ios_files:
        if ".system(" not in text and "fixedSize" not in text:
            continue
        code = "\n".join(difflint.mask_swift(text).code)
        lines = {code.count("\n", 0, match.start()) + 1 for pattern in FIXED_FONTS for match in pattern.finditer(code)}
        for number in sorted(lines):
            yield (f"TextMouth/{path}:{number}: fixed-fonts: use a Dynamic Type text style or "
                   ".custom(_:size:relativeTo:) instead of a fixed-size font")


def scene_phase(app):
    """No code reads SwiftUI's `scenePhase` (FR107): it never changes under the iPhone's UIKit scene delegate."""
    for path, text in app.items():
        if "scenePhase" not in text:
            continue
        for number, line in enumerate(difflint.mask_swift(text).code, 1):
            if "scenePhase" in line:
                yield (f"TextMouth/{path}:{number}: scene-phase: observe PhoneLifeCycle or "
                       "PlatformApplication instead of SwiftUI's scenePhase")


def atomic_writes(app):
    """Every file of TextMouth's own goes through SavedFile.write(_:to:), not Foundation's `.atomic`."""
    for path, text in app.items():
        if path in ATOMIC_WRITE_ALLOWED or ("options: .atomic" not in text and "[.atomic" not in text):
            continue
        for number, line in enumerate(text.split("\n"), 1):
            if "options: .atomic" in line or "[.atomic" in line:
                yield (f"TextMouth/{path}:{number}: atomic-writes: write TextMouth's own files "
                       "with SavedFile.write(_:to:) instead of .atomic")


def markup_guard(app):
    """Every SwiftSoup parse goes through MarkupGuard, and all three inside it run inside onLargeStack + requireDepth."""
    guards = [(path, text) for path, text in app.items() if path.rsplit("/", 1)[-1] == "MarkupGuard.swift"]
    if not guards:
        yield "TextMouth/Parsers/MarkupGuard.swift:1: markup-guard: restore MarkupGuard.swift"
    for path, text in guards:
        code = "\n".join(line.partition("//")[0] for line in text.split("\n"))
        parses = len(SWIFTSOUP_PARSE.findall(code))
        big_stack = len(BIG_STACK_PARSE.findall(code))
        if parses != 3 or big_stack != parses:
            yield (f"TextMouth/{path}:1: markup-guard: expected 3 SwiftSoup.parse calls all wrapped in "
                   f"onLargeStack {{ try requireDepth(of: SwiftSoup.parse ... ) }} (found {parses} parses, {big_stack} wrapped)")
    for path, text in app.items():
        if path.rsplit("/", 1)[-1] == "MarkupGuard.swift":
            continue
        if "SwiftSoup" not in text and "Parser." not in text and ".parseInput(" not in text and "XmlTreeBuilder(" not in text:
            continue
        for number, line in enumerate(text.split("\n"), 1):
            if MARKUP_ENTRY.search(line.partition("//")[0]):
                yield f"TextMouth/{path}:{number}: markup-guard: call MarkupGuard instead of SwiftSoup's parsers directly"


def skip_unit_pickers(app):
    """Only Settings lists every SkipUnit; the playback bar filters them through navigationUnitChoices(keeping:)."""
    settings_path = "Views/Settings/SettingsView.swift"
    bar_path = "Views/Reader/PlaybackControlsView.swift"
    for path, text in app.items():
        if path != settings_path and "ForEach(SkipUnit.allCases" in text:
            for number, line in enumerate(text.split("\n"), 1):
                if "ForEach(SkipUnit.allCases" in line:
                    yield (f"TextMouth/{path}:{number}: skip-unit-pickers: use navigationUnitChoices(keeping:) "
                           "instead of ForEach(SkipUnit.allCases")
    settings_count = app.get(settings_path, "").count("ForEach(SkipUnit.allCases")
    if settings_count != 4:
        yield (f"TextMouth/{settings_path}:1: skip-unit-pickers: expected 4 ForEach(SkipUnit.allCases pickers "
               f"in SettingsView.swift, found {settings_count}")
    bar_count = app.get(bar_path, "").count("navigationUnitChoices(keeping:")
    if bar_count != 3:
        yield (f"TextMouth/{bar_path}:1: skip-unit-pickers: expected 3 navigationUnitChoices(keeping:) pickers "
               f"in PlaybackControlsView.swift, found {bar_count}")


def picture_privacy(app):
    """Picture description sources stay on-device and never name Apple's cloud model or networking APIs."""
    files = [(path, text) for path, text in app.items() if "Picture" in path.rsplit("/", 1)[-1]]
    minimum = 12 if len(app) >= 51 else 1
    if len(files) < minimum:
        yield f"TextMouth:1: picture-privacy: expected at least {minimum} *Picture*.swift files, found {len(files)}"
        return
    for path, text in files:
        for word in PICTURE_FORBIDDEN:
            if word in text:
                number = text.count("\n", 0, text.index(word)) + 1
                yield f"TextMouth/{path}:{number}: picture-privacy: picture descriptions stay on-device; remove {word}"


def system_focus_arrival(app):
    """Only Edit Mode's Move and Export in PhoneLibraryView.swift may use `.environment(\\.systemFocusOnArrival` (FR109)."""
    allowed = "Platform/iOS/Views/Library/PhoneLibraryView.swift"
    allowed_count = 0
    for path, text in app.items():
        if SYSTEM_FOCUS_ARRIVAL not in text:
            continue
        if path == allowed:
            allowed_count += text.count(SYSTEM_FOCUS_ARRIVAL)
            continue
        for number, line in enumerate(text.split("\n"), 1):
            if SYSTEM_FOCUS_ARRIVAL in line:
                yield (f"TextMouth/{path}:{number}: system-focus-arrival: only Edit Mode's Move and Export in "
                       "PhoneLibraryView.swift may set .environment(\\.systemFocusOnArrival")
    if allowed_count != 2:
        yield (f"TextMouth/{allowed}:1: system-focus-arrival: expected 2 uses of .environment(\\.systemFocusOnArrival "
               f"in PhoneLibraryView.swift, found {allowed_count}")


def _without_loggable_paths(code):
    """Strip `loggablePath(…)` calls from `code`, balancing parentheses."""
    while (start := code.find("loggablePath(")) != -1:
        end, depth = start + len("loggablePath(") - 1, 0
        while end < len(code):
            if code[end] == "(":
                depth += 1
            elif code[end] == ")":
                depth -= 1
            end += 1
            if depth == 0:
                break
        code = code[:start] + code[end:]
    return code


def _log_argument_code(code, start):
    """Arguments of a log call from after `(`, stripping literal text while keeping interpolations."""
    out, depth, in_literal, interps = [], 1, False, []
    index, limit = start, min(len(code), start + 10_000)
    while index < limit:
        char = code[index]
        if in_literal:
            if char == "\\" and index + 1 < limit:
                if code[index + 1] == "(":
                    interps.append(depth)
                    depth += 1
                    in_literal = False
                    out.append(" ")
                index += 2
                continue
            if char == '"':
                in_literal = False
            index += 1
            continue
        if char == '"':
            in_literal = True
        elif char == "(":
            depth += 1
            out.append(char)
        elif char == ")":
            depth -= 1
            if depth == 0:
                return "".join(out)
            if interps and interps[-1] == depth:
                interps.pop()
                in_literal = True
                out.append(" ")
            else:
                out.append(char)
        else:
            out.append(char)
        index += 1
    return None


def _tagged_interpolation_code(literal):
    """Code inside `\\(…)` interpolations of a one-line string literal starting with `"`."""
    out, index, length = [], 1, len(literal)
    while index < length and literal[index] != '"':
        if literal[index] != "\\" or index + 1 >= length:
            index += 1
            continue
        if literal[index + 1] != "(":
            index += 2
            continue
        depth = 1
        index += 2
        while index < length and depth > 0:
            if literal[index] == "(":
                depth += 1
            elif literal[index] == ")":
                depth -= 1
            if depth > 0:
                out.append(literal[index])
            index += 1
        out.append(" ")
    return "".join(out)


def _log_matches(pattern, code):
    """Matches of `pattern` in `code` not immediately followed by a length property."""
    return [match[0] for match in pattern.finditer(code) if not LOG_LENGTH.match(code, match.end())]


def log_content_policy(app):
    """No log call or tagged literal writes book text, rules, interface language, raw paths, trace titles, or bypasses DiagnosticLog."""
    total_calls = 0
    seen_functions = set()
    for path, text in app.items():
        name = path.rsplit("/", 1)[-1]
        code = COMMENT_LINE.sub("", text)
        for fn_name, fn_level, fn_file in LOG_FUNCTIONS:
            if fn_file is not None and fn_file != name:
                continue
            needle = f"{fn_name}("
            if needle not in code:
                continue
            pos = 0
            while (start := code.find(needle, pos)) != -1:
                pos = start + len(needle)
                if start > 0 and (code[start - 1].isalnum() or code[start - 1] == "_"):
                    continue
                if code[max(0, start - 16):start].strip().endswith("func"):
                    continue
                args = _log_argument_code(code, pos)
                if args is None:
                    continue
                total_calls += 1
                seen_functions.add(fn_name)
                line = code.count("\n", 0, start) + 1
                if fn_name == "TextMouthPaths.appendLog" and name != "DiagnosticLogFileSink.swift":
                    yield (f"TextMouth/{path}:{line}: log-content-policy: call DiagnosticLog.event or "
                           "DiagnosticLog.trace instead of TextMouthPaths.appendLog")
                elif fn_name == "LogWriter.shared.append" and name != "TextMouthPaths.swift":
                    yield (f"TextMouth/{path}:{line}: log-content-policy: route log writes through "
                           "DiagnosticLog and TextMouthPaths instead of LogWriter.shared.append")
                level = fn_level or ("event" if args.strip().startswith(".event") else "trace")
                if level == "trace":
                    titles = _log_matches(LOG_TITLE, args)
                else:
                    titles = [] if LOG_TITLED_CATEGORY.match(args) else _log_matches(LOG_BOOK_TITLE, args)
                found = (_log_matches(LOG_BOOK_TEXT, args) + _log_matches(LOG_INTERFACE_LANG, args)
                         + _log_matches(LOG_ABS_PATH, _without_loggable_paths(args)) + titles)
                for hit in found:
                    yield (f"TextMouth/{path}:{line}: log-content-policy: do not log {hit} in {fn_name}; "
                           "log lengths, DiagnosticLog.loggablePath(_:), English words, or in events only a book's "
                           "diagnosticTitle")
        if LOG_TAGGED.search(code):
            for line_number, line in enumerate(code.split("\n"), 1):
                for match in LOG_TAGGED.finditer(line):
                    ic = _tagged_interpolation_code(line[match.start():])
                    for hit in _log_matches(LOG_BOOK_TEXT, ic) + _log_matches(LOG_ABS_PATH, _without_loggable_paths(ic)):
                        yield (f"TextMouth/{path}:{line_number}: log-content-policy: do not log {hit} in a tagged line; "
                               "log lengths or DiagnosticLog.loggablePath(_:) instead")
    if len(app) >= 51:
        if total_calls <= 150:
            yield f"TextMouth:1: log-content-policy: expected more than 150 log calls, found {total_calls}"
        for fn_name, _, _ in LOG_FUNCTIONS:
            if fn_name not in seen_functions:
                yield f"TextMouth:1: log-content-policy: found no call to {fn_name}; check LOG_FUNCTIONS"


class MissingFixture(Exception):
    """An older commit may have no Swift file defining one of the rules."""


def check_sources(read_folder):
    """Run the same rules on a working tree or the sources of a Git commit."""
    cache = {}

    def sources(folder, minimum=0):
        """Keep fixture paths inside the repository and reject incomplete scans."""
        if not re.fullmatch(r"TextMouth\w*", folder):
            raise ValueError(f"unexpected source folder {folder!r}")
        if folder not in cache:
            cache[folder] = read_folder(folder)
        if len(cache[folder]) < minimum:
            raise ValueError(f"restore {folder}, expected at least {minimum} Swift files")
        return cache[folder]

    folder, fixture = TESTS, "SourceScanTestSupport.swift"
    try:
        tests = sources(TESTS)
        minimum_app = int(required(tests[fixture], r"atLeast minimum: Int = (\d+)"))
        app = sources("TextMouth", minimum_app)
        yield from phone_names(app)
        yield from check_makers(sources, full_tree=minimum_app >= 51)
        yield from imports(app)
        for fixture, method, variable in LITERALS:
            yield from literal_checks(app, tests[fixture], method, variable)
        yield from queued_import(app)
        yield from import_answers(app)
        yield from record_screen_wiring(app)
        yield from unchecked_concurrency(app)
        folder, fixture = TESTS, "SourceScanTestSupport.swift"
        yield from debug_names(app, {f"{name}/{path}": text for name in UNIT_TESTS for path, text in sources(name).items()})
        yield from lazy_first(app)
        yield from quit_calls(app)
        yield from fixed_fonts(app)
        yield from scene_phase(app)
        yield from atomic_writes(app)
        yield from markup_guard(app)
        yield from skip_unit_pickers(app)
        yield from picture_privacy(app)
        yield from system_focus_arrival(app)
        yield from log_content_policy(app)
        # Last, since a commit from before B145's cure lacks its container.
        folder, fixture = "TextMouth", scroll_fields.CONTAINER
        yield from scroll_fields.findings(app)
        # And after it, since a commit from before B502's tests has no walks.
        if minimum_app >= 51:
            folder, fixture = screen_walks.MAC, screen_walks.FIRST_WALK
            yield from screen_walks.findings(app, {name: sources(name) for name in (screen_walks.MAC, screen_walks.PHONE)})
    except KeyError as error:
        # Only the fixture lookups above require a key. Missing app files
        # are rule breaches, as are malformed fixtures and incomplete scans.
        raise MissingFixture(f"{folder}/{fixture}") from error
    except (OSError, SyntaxError, TypeError, ValueError, re.error) as error:
        yield f"{folder}/{fixture}:1: source rules: check the Swift fixture and source_rules.py ({error})"


def check(root):
    """A local lint must report even a missing test file."""
    def read_folder(folder):
        """Read each Swift file once in path order."""
        base = root / folder
        return {path.relative_to(base).as_posix(): path.read_text(encoding="utf-8")
                for path in sorted(base.rglob("*.swift"))}

    try:
        yield from check_sources(read_folder)
    except MissingFixture as path:
        yield f"{path}:1: source rules: restore the missing Swift fixture"


def main(root=ROOT):
    """Print all breaches and return the lint's exit status."""
    findings = list(check(root))
    for finding in findings:
        print(finding, file=sys.stderr)
    return int(bool(findings))


if __name__ == "__main__":
    sys.exit(main())
