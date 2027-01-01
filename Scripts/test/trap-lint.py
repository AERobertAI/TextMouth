#!/usr/bin/env python3
"""trap-lint: find the lines a branch ADDS to the tests that can crash a test
host, play sound aloud, record from a real microphone, or touch the user's
real library.

The user sees a crash dialog for every test host that aborts. The rules for
tests: no unguarded subscript, force unwrap, over-fulfilled expectation or
unowned capture; no sound aloud; no real microphone; never the live library.
This script checks the common cases in seconds, and only on lines the branch
added (so old code never complains and no baseline file is needed).

Usage (from anywhere inside the repository):
    python3 Scripts/test/trap-lint.py                  # lines added since main
    python3 Scripts/test/trap-lint.py --base team/testkit
    python3 Scripts/test/trap-lint.py --all --counts   # audit all existing tests
    python3 Scripts/test/trap-lint.py --selftest

Exit status: 0 no ERROR (with --strict: no REVIEW either), 1 findings, 2 a
usage or git problem. A hit may be excused on its own line with a trailing
`// lint-ok: <reason>` comment (the reason is required and counted).

The engine is Scripts/test/difflint.py; this file holds only the rules.
"""

import os
import re
import sys

# The engine lives beside this script (and importing it must not leave a
# __pycache__ folder in the repository).
sys.dont_write_bytecode = True
sys.path.insert(0,os.path.dirname(os.path.abspath(__file__)))
import difflint  # noqa: E402
from difflint import ERROR, REVIEW, Rule  # noqa: E402
import testkit  # noqa: E402

# All that the Mac's test bundles compile: the host-free one's folder too (TL43), and the old scenarios (TL145).
DEFAULT_PATHS = list(testkit.MAC_TEST_SOURCES)


# ---------------------------------------------------------------------------
# Context helpers used by the rules' `unless` functions
# ---------------------------------------------------------------------------

def mentions_above(lines, index, window, pattern):
    """True when `pattern` occurs on the line at `index` or in the `window`
    lines above it (all in the comment-and-string-masked code view)."""
    start = max(0, index - window)
    return re.search(pattern, "\n".join(lines[start:index + 1])) is not None


def mentions_below(lines, index, window, pattern):
    """True when `pattern` occurs on the line at `index` or in the `window`
    lines below it."""
    return re.search(pattern, "\n".join(lines[index:index + window + 1])) is not None


# What leaves a block, a check that throws (an assertion around it would catch the error), and the spaces a line begins with.
_EXIT = re.compile(r"\b(?:return|throw|continue|break)\b")
_THROWING_CHECK = re.compile(r"^(?!.*XCTAssert).*\btry\s+(?:await\s+)?(?:XCTUnwrap|assert\w+|require\w+)\s*\(")
_INDENT = re.compile(r" *")
# The collection before a subscript or a call, at the end of a text: a name or a path of them (`self.book.chapters`, `rows[1].cells`).
_COLLECTION = re.compile(r"(?<![\w.)\]])(?:\w+(?:\[\d+\])*[?!]?\.)*\w+(?:\[\d+\])*(?=[?!]?$)")


def stops_when_short(lines, index, end, position):
    """Whether the collection that ends at column `end` of the line at `index` is known to hold an element at `position`:
    the line itself, or one of the 8 above, looks at its size in a way that goes no further when it is too short. That is a
    `guard`, a call that throws (`try XCTUnwrap(rows[safe: 1])`; the old scenarios' `try assertEqual(rows.count, 2)`), or an
    `if` or `while` whose block is left again or holds the line. XCTAssertEqual(rows.count, 2) is none: the test goes on."""
    found = _COLLECTION.search(lines[index][:end])
    if not found:
        return False
    name = re.escape(re.sub(r"^self\.|[?!]", "", found[0])).replace(r"\.", r"[?!]?\.")
    sizes = "count|indices|isEmpty|first|last" if position == 0 else "count|indices"
    looks = re.compile(rf"(?<![\w.])(?:self\.)?{name}[?!]?(?:\.(?:{sizes})\b|\[safe:\s*(\d+)\])")

    def look(text):
        """Where `text` first asks whether the collection reaches `position`, or None."""
        return next((asked for asked in looks.finditer(text) if asked[1] is None or int(asked[1]) >= position), None)

    before = lines[index][:found.start()]
    if look(before) and re.search(r"&&|\|\||\?|\b(?:guard|if|while)\b", before):
        return True
    for at in range(max(0, index - 8), index):
        line = lines[at]
        if re.search(r"\bguard\b", line):
            # Its condition may take several lines, up to the `else`.
            line = re.split(r"\belse\b", "\n".join(lines[at:index]), maxsplit=1)[0]
        check = look(line)
        if not check:
            continue
        before = line[:check.start()]
        if re.search(r"\bguard\b", before) or _THROWING_CHECK.search(before):
            return True
        if re.search(r"\b(?:if|while)\b", before):
            # The lines of its block are indented deeper.
            deep = len(_INDENT.match(line)[0])
            closed = next((n for n in range(at + 1, index) if lines[n].strip() and len(_INDENT.match(lines[n])[0]) <= deep), index)
            inside = closed == index and len(_INDENT.match(lines[index])[0]) > deep
            if inside or _EXIT.search("\n".join([line[check.end():], *lines[at + 1:closed]])):
                return True
    return False


def guarded_subscript(lines, index):
    """Literal subscripts are excused when each of their collections is known to be long enough (stops_when_short)."""
    return all(stops_when_short(lines, index, found.start(1), int(found[2]))
               for found in re.finditer(r"(?<=[\w)\]])[?!]?(\[)(\d+)\]", lines[index]))


# A numeric array literal, excluding subscripts such as bytes[0].
BYTE_LITERAL = r"(?<![\w)\]])\[(?=\s*(?:\d|UInt8\())"


def short_byte_chain(lines, index):
    """Excuse an addition or literal unless its expression joins four or more parts.
    Count additions in separate arguments, conditional branches, arrays and closures separately."""
    first = last = index
    while first and (lines[first].lstrip().startswith("+") or lines[first - 1].rstrip().endswith("+")):
        first -= 1
    while last + 1 < len(lines) and (lines[last + 1].lstrip().startswith("+") or lines[last].rstrip().endswith("+")):
        last += 1

    # Swift strings and comments are already masked by difflint.
    stack = []
    additions, literal = 0, False
    for token in re.finditer(r"(" + BYTE_LITERAL + r")|[\[\](){};,:=]|\+(?!=)", " ".join(lines[first:last + 1])):
        if token[0] == "+":
            additions += 1
        elif token[0] in "([{":
            stack.append((additions, literal or bool(token[1])))
            additions, literal = 0, False
        elif token[0] in ")]}" and stack:
            additions, literal = stack.pop()
        else:
            additions, literal = 0, False
        if additions >= 3 and literal:
            return False
    return True


def guarded_removal(lines, index):
    """removeFirst/removeLast is excused when its collection is known not to be empty (stops_when_short)."""
    return all(stops_when_short(lines, index, found.start(), 0)
               for found in re.finditer(r"\.(?:removeFirst|removeLast|popLast)\s*\(", lines[index]))


def guarded_fulfill(lines, index):
    """fulfill() is excused when the expectation's over-fulfilment is handled
    within the 30 lines above (a second fulfill() aborts the test host)."""
    return mentions_above(
        lines, index, 30, r"assertForOverFulfill|expectedFulfillmentCount")


def engine_never_started(lines, index):
    """An AVAudioEngine() is excused unless `.start()` follows within 30 lines
    (an engine that is never started is silent), or it is switched to manual
    rendering, which runs offline and makes no sound."""
    if mentions_below(lines, index, 30, r"enableManualRenderingMode"):
        return True
    return not mentions_below(lines, index, 30, r"\.start\(\)")


# ---------------------------------------------------------------------------
# Real speech: every real SpeechService a test makes is silent (B53)
# ---------------------------------------------------------------------------

# What makes a real SpeechService, whose system synthesizer speaks aloud: the
# service itself; a reader model, which makes one; the reader window view and
# its reader maker, which make a reader model; the iPhone session, whose
# default reader maker does; and the iPhone's app model, whose `PhoneAppModel()`
# makes such a session (FU41). A fake (`FakeSpeechService(`) is not matched.
REAL_SPEECH_OWNER = (
    r"(?<![\w.])(?:SpeechService|ReaderViewModel|BookReaderWindowView|PhoneSession|PhoneAppModel)\s*\("
    r"|\bBookReaderWindowView\.makeReader\s*\("
)

# The iPhone's app model, made bare or from parts. `PhoneAppModel()` makes
# every part itself, real ones; made from parts, it holds the session and the
# sound effects it is given, whose own lines the rules check.
APP_MODEL = re.compile(r"(?<![\w.])PhoneAppModel\s*\(")

# What keeps such a service silent: its speech handed to nothing or to a
# recorder in the synthesizer's place, or the test kept to GitHub's runners,
# where no one hears it.
SPEECH_SILENCED = re.compile(
    r"\bsilence(?:Direct)?SpeechForTesting\s*\(|\b_directUtteranceRecorderForTesting\s*=(?!=)"
    r"|\bskipUnlessGitHubRunner\s*\(")

# The calls that ask a speech service or a reader model to speak. `resume`
# counts only bare, as speech's takes no argument and a continuation's
# `resume(returning:)` does.
SPEECH_STARTS = re.compile(
    r"\.(?:speak|play|playOrResume|togglePlayPause|togglePlayPauseFromAnywhere|speakCurrentChapter|"
    r"restartPlaybackAtCursor|playUnlessUnderWay|claimAutoplayRequest|continueWaitingPlay|"
    r"startPlayHeldByWhereAmI|usePreRenderedEngine)\s*\(|\.resume\s*\(\s*\)")

# Where Am I?, which a reader model speaks through a synthesizer of its own,
# not its speech service's (FU38), and what silences that synthesizer: the
# reader's `silenceSpeechForTesting()`, a recorder in its place, or the test
# kept to GitHub's runners. Silencing only the service's direct speech
# (`silenceDirectSpeechForTesting()`, `_directUtteranceRecorderForTesting`)
# leaves Where Am I? heard.
WHERE_AM_I_STARTS = re.compile(r"\.whereAmI\s*\(")
WHERE_AM_I_SILENCED = re.compile(
    r"\bsilenceSpeechForTesting\s*\(|\b_whereAmIUtteranceRecorderForTesting\s*=(?!=)|\bskipUnlessGitHubRunner\s*\(")

# A line that declares a function, an initializer, or a deinitializer.
FUNCTION_DECLARATION = re.compile(r"\bfunc\s+\w+|\binit\b\??\s*[(<]|\bdeinit\b")


def body_end(lines, start):
    """The index of the line that closes the body of the function declared on
    line `start`, or None when no body opens. The body opens at the first `{`
    outside the signature's parentheses, so a default closure argument such
    as `= { _ in }` is not taken for it."""
    parentheses = 0
    depth = 0
    for index in range(start, len(lines)):
        for character in lines[index]:
            if depth == 0 and character == "(":
                parentheses += 1
            elif depth == 0 and character == ")":
                parentheses -= 1
            elif character == "{" and (depth > 0 or parentheses == 0):
                depth += 1
            elif character == "}" and depth > 0:
                depth -= 1
                if depth == 0:
                    return index
    return None


def enclosing_functions(lines, index):
    """The functions whose bodies hold line `index`, innermost first, each as
    (declaration line, closing line)."""
    found = []
    for start in range(index, -1, -1):
        if FUNCTION_DECLARATION.search(lines[start]):
            end = body_end(lines, start)
            if end is not None and end >= index:
                found.append((start, end))
    return found


# A wait that blocks its thread until the main queue, or an expectation, has had its turn. An awaited helper of the same
# name doesn't.
BLOCKING_WAIT = re.compile(
    r"(?<!await )(?<!func )(?<![\w.])"
    r"(?:(?:waitForMainQueueTurn|drainMainQueue|waitForExpectations)\s*\(|wait\s*\(\s*for:)")


def is_async(lines, start, end):
    """Whether the function declared on line `start`, with its body closed on
    line `end`, is `async`. The word stands after the parameters; among them
    it belongs to a closure's type."""
    if "(" not in lines[start]:
        return False
    _, close = call_span(lines, start, lines[start].index("("))
    if close is None:
        return False
    signature = "\n".join([lines[close[0]][close[1] + 1:]] + lines[close[0] + 1:end + 1]).split("{", 1)[0]
    return re.search(r"\basync\b", signature) is not None


def blocking_helpers(lines):
    """The file's own functions that aren't `async` and hold a BLOCKING_WAIT,
    by name."""
    names = set()
    for index, line in enumerate(lines):
        if BLOCKING_WAIT.search(line):
            scopes = enclosing_functions(lines, index)
            named = re.search(r"\bfunc\s+(\w+)", lines[scopes[0][0]]) if scopes else None
            if named and not is_async(lines, *scopes[0]):
                names.add(named.group(1))
    return names


def blocks_no_async_function(lines, index):
    """Excuses line `index` unless it stands in an `async` function and waits
    there by blocking, itself or through a helper of the same file."""
    scopes = enclosing_functions(lines, index)
    if not scopes or not is_async(lines, *scopes[0]):
        return True
    if BLOCKING_WAIT.search(lines[index]):
        return False
    calls = set(re.findall(r"(?<!await )(?<!func )(?<![\w.])(\w+)\s*\(", lines[index]))
    return not calls & blocking_helpers(lines)


def call_span(lines, index, start):
    """The call whose `(` is the first at or after column `start` of line
    `index`: its text up to the `)` that closes it, across lines, and where
    that `)` is as (line, column); the position is None when it never
    closes."""
    text = []
    depth = 0
    for at in range(index, len(lines)):
        offset = start if at == index else 0
        line = lines[at][offset:]
        for position, character in enumerate(line):
            if character == "(":
                depth += 1
            elif character == ")":
                depth -= 1
                if depth == 0:
                    text.append(line[:position + 1])
                    return "".join(text), (at, offset + position)
        text.append(line + "\n")
    return "".join(text), None


def read_and_dropped(lines, index, start):
    """Whether the owner made by the call at column `start` of line `index`
    is only read for a property and dropped, as in
    `SpeechService(userDefaults: d).currentVoice`: nothing can ask it to
    speak afterwards. A chained call (`.speak(text)`, or a method that may
    hand the owner on) is no read."""
    _, end = call_span(lines, index, start)
    if end is None:
        return False
    line, column = end
    return re.match(r"\s*\.\s*\w+\b(?!\s*\()", lines[line][column + 1:]) is not None


def call_arguments(lines, index, start):
    """The text between the parentheses of the call at column `start` of line
    `index`, across lines (empty for `()`), or None when it never closes."""
    text, end = call_span(lines, index, start)
    if end is None:
        return None
    return text[text.index("(") + 1:-1]


def functions_mention(lines, index, pattern):
    """True when a function whose body holds line `index` matches `pattern`;
    outside every function, the whole file is the scope."""
    scopes = enclosing_functions(lines, index) or [(0, len(lines) - 1)]
    return any(pattern.search("\n".join(lines[start:end + 1])) for start, end in scopes)


def app_model_from_parts(lines, index):
    """Whether every real speech owner on line `index` is the iPhone's app
    model made from parts given to it, not bare (`PhoneAppModel()`); a line
    that also makes another owner, as a session given inline, is not
    excused by the model."""
    owners = list(re.finditer(REAL_SPEECH_OWNER, lines[index]))
    return bool(owners) and all(
        APP_MODEL.match(lines[index], owner.start())
        and (call_arguments(lines, index, owner.start()) or "").strip()
        for owner in owners)


def where_am_i_silent(lines, index):
    """Whether no Where Am I? can be heard from a reader made on line `index`:
    the file never presses it (`WHERE_AM_I_STARTS`), or a function holding
    the line silences its synthesizer (`WHERE_AM_I_SILENCED`). A line that
    makes only bare speech services makes no reader, and so no Where Am I?
    either."""
    owners = list(re.finditer(REAL_SPEECH_OWNER, lines[index]))
    if owners and all(owner.group(0).startswith("SpeechService") for owner in owners):
        return True
    return not WHERE_AM_I_STARTS.search("\n".join(lines)) or functions_mention(lines, index, WHERE_AM_I_SILENCED)


def speech_owner_silent(lines, index):
    """A real SpeechService made on line `index` is excused when it cannot be
    heard:

    - it is only read for a property and dropped (`read_and_dropped`);
    - an iPhone session given its own reader maker (`makeReader:`): the
      readers are the maker's, whose own line this rule checks;
    - the iPhone's app model made from parts (`app_model_from_parts`): its
      session is the one given, whose own line this rule checks;
    - a function holding the line silences speech or keeps the test to
      GitHub (`SPEECH_SILENCED`); or
    - nothing in the file asks anything to speak (`SPEECH_STARTS`), and what
      was made stays in the file: made in a test method, or in a private or
      fileprivate helper. A helper other files can call hands its reader or
      service to tests that may play it, so it silences it itself.

    Either of the last two holds for a reader only while its Where Am I?
    cannot be heard either (`where_am_i_silent`).

    Made in a stored property, outside every function, the whole file is the
    scope and the property's own line says whether it is private."""
    owner = re.search(REAL_SPEECH_OWNER, lines[index])
    if owner and read_and_dropped(lines, index, owner.start()):
        return True
    session = re.search(r"(?<![\w.])PhoneSession\s*\(", lines[index])
    if session and re.search(r"\bmakeReader\s*:", call_span(lines, index, session.start())[0]):
        return True
    if app_model_from_parts(lines, index):
        return True
    if not where_am_i_silent(lines, index):
        return False
    if functions_mention(lines, index, SPEECH_SILENCED):
        return True
    functions = enclosing_functions(lines, index)
    declaration = lines[functions[-1][0]] if functions else lines[index]
    stays_in_file = re.search(r"\bfunc\s+test\w*\s*\(|\b(?:private|fileprivate)\b", declaration)
    return bool(stays_in_file) and not SPEECH_STARTS.search("\n".join(lines))


# ---------------------------------------------------------------------------
# Real sound effects: every sound effects service a test makes plays nothing (FU41)
# ---------------------------------------------------------------------------

# What makes sound effects that the system's player plays aloud: the service
# made without a player of its own (its sounds are on by default), the
# system's player itself, and the iPhone's bare app model, which makes such a
# service. A subclass that plays nothing (`RecordedSoundEffects(`) is not
# matched.
REAL_SOUND_EFFECTS = r"(?<![\w.])(?:SoundEffectService|SystemSoundEffectPlayer|PhoneAppModel)\s*\("

# What keeps a test's sound effects unheard in the function that makes them:
# the test kept to GitHub's runners, where no one hears it.
ON_GITHUB_ONLY = re.compile(r"\bskipUnlessGitHubRunner\s*\(")

# A test class's setUp and tearDown, which run before and after each of its tests.
SET_UP = re.compile(r"\bfunc\s+setUp(?:WithError)?\s*\(")
TEAR_DOWN = re.compile(r"\bfunc\s+tearDown(?:WithError)?\s*\(")


def any_function_mentions(lines, declaration, pattern):
    """Whether the body of a function of the file whose declaration line matches `declaration` matches `pattern`."""
    for start, line in enumerate(lines):
        if declaration.search(line):
            end = body_end(lines, start)
            if end is not None and pattern.search("\n".join(lines[start:end + 1])):
                return True
    return False


# A name for a file or folder of a test's own in the temporary folder, where macOS lets it lie for days (Q81): what
# follows the folder makes the name, on the same line or on the next. The folder alone names nothing new.
IN_TEMPORARY_FOLDER = r"\b(?:temporaryDirectory\b|NSTemporaryDirectory\s*\()(?!\s*:)"
NAMES_ITS_OWN = re.compile(r"\bappending(?:PathComponent|PathExtension)?\s*\(")
REMOVES = re.compile(r"\bremoveItem\s*\(")


def leaves_nothing_behind(lines, index):
    """Whether what line `index` names in the temporary folder is gone when the test ends: a function holding the line
    removes something, as a `defer` or a teardown block does, or a tearDown of the file does. A line that makes no name
    of its own, itself or on the next line, leaves nothing."""
    if not NAMES_ITS_OWN.search(" ".join(lines[index:index + 2])):
        return True
    return (any(REMOVES.search("\n".join(lines[start:end + 1])) for start, end in enclosing_functions(lines, index))
            or any_function_mentions(lines, TEAR_DOWN, REMOVES))


# A store opened by a name, and one opened again by the whole name of a store the sandbox made (`PreferencesPlace.domain`).
STORE_BY_NAME = r"\bsuiteName\s*:"
SANDBOX_STORE_AGAIN = STORE_BY_NAME + r"\s*(?:\w+\.)*place\.domain\s*[,)]"


def opens_sandbox_stores_again(lines, index):
    """Whether every store that line `index` opens by a name is one of the sandbox's, opened again."""
    return len(re.findall(STORE_BY_NAME, lines[index])) == len(re.findall(SANDBOX_STORE_AGAIN, lines[index]))


def kept_to_github(lines, index):
    """Whether what line `index` makes is made only on GitHub's runners: a
    function holding the line keeps its test there, or, for a line outside
    every function (a stored property, made for each test of its class), a
    setUp of the file does. One GitHub-only test of the class is not enough
    for such a line."""
    if enclosing_functions(lines, index):
        return functions_mention(lines, index, ON_GITHUB_ONLY)
    return any_function_mentions(lines, SET_UP, ON_GITHUB_ONLY)


def sound_effects_silent(lines, index):
    """Sound effects made on line `index` are excused when none can be heard,
    each maker on the line by itself:

    - a service given a player of its own (`player:`): a test's plays
      nothing (`SilentSoundEffectPlayer()`, or `HeldSoundEffectPlayer`,
      which records), and a system player handed to it is matched on its
      own;
    - the iPhone's app model made from parts: its sound effects are the
      service given, whose own line this rule checks;
    - one only read for a property and dropped (`read_and_dropped`); or
    - the test that makes it is kept to GitHub's runners (`kept_to_github`).

    No file-wide excuse, as the real-speech rule has: a service handed to a
    view or a reader plays for a button a test presses, which no call in the
    file names."""
    for owner in re.finditer(REAL_SOUND_EFFECTS, lines[index]):
        arguments = call_arguments(lines, index, owner.start()) or ""
        if owner.group(0).startswith("SoundEffectService") and re.search(r"\bplayer\s*:", arguments):
            continue
        if owner.group(0).startswith("PhoneAppModel") and arguments.strip():
            continue
        if read_and_dropped(lines, index, owner.start()):
            continue
        return kept_to_github(lines, index)
    return True


# ---------------------------------------------------------------------------
# Real synthesizers: Where Am I, Speak Info, and the voice previews speak
# through none a test can hear (FU38)
# ---------------------------------------------------------------------------

# What speaks through a real system synthesizer outside a SpeechService (FU41
# left these to FU38): the `StoppableSynthesizer` that Where Am I, Speak Info,
# and the voice previews speak through, made with its default factory; Speak
# Info's speaker (`LibraryInfoSpeaker`), and the iPhone's (`PhoneSpeakInfo`),
# which makes one; and Preview Voice (`VoicePreview`).
# A recorder that plays nothing (`InfoSynthesizerRecorder(`) is not matched.
REAL_SYNTHESIZER = (
    r"(?<![\w.])(?:StoppableSynthesizer|LibraryInfoSpeaker|PhoneSpeakInfo|VoicePreview)\s*\("
)

# The arguments that hand such a maker what it speaks into in place of a real
# synthesizer: a factory of the test's synthesizers, a synthesizer, or a
# speaker, whose own line this rule checks.
TEST_SYNTHESIZERS = re.compile(r"\b(?:makingSystemSynthesizersWith|makingSynthesizersWith|synthesizer|speaker)\s*:")

# A real system synthesizer named among those arguments, as in a factory of
# `{ AVSpeechSynthesizer() }`, which a test's own synthesizers are not.
SYSTEM_SYNTHESIZER = re.compile(r"(?<![\w.])AVSpeechSynthesizer\s*\(")

# VoiceOver turned off for the iPhone's Speak Info (`voiceOverRuns =`). By
# default it takes VoiceOver to run, and says a summary as an announcement,
# which a test host records, never through the synthesizer.
VOICEOVER_TURNED_OFF = re.compile(r"\bvoiceOverRuns\s*=(?!=)")


def synthesizer_silent(lines, index):
    """A real synthesizer's maker on line `index` is excused when nothing it
    makes can be heard, each maker on the line by itself:

    - one handed what it speaks into (`TEST_SYNTHESIZERS`), unless that names
      a real system synthesizer (`SYSTEM_SYNTHESIZER`): a speaker handed on
      is matched on its own, on this line or its own;
    - one only read for a property and dropped (`read_and_dropped`);
    - the iPhone's Speak Info in a file that never turns VoiceOver off for
      it (`VOICEOVER_TURNED_OFF`): it says its summaries as announcements;
      or
    - the test that makes it is kept to GitHub's runners (`kept_to_github`).

    No other file-wide excuse, as the sound effects rule has none: a speaker
    handed to a view speaks for a button a test presses, which no call in the
    file names."""
    for owner in re.finditer(REAL_SYNTHESIZER, lines[index]):
        arguments = call_arguments(lines, index, owner.start()) or ""
        if TEST_SYNTHESIZERS.search(arguments) and not SYSTEM_SYNTHESIZER.search(arguments):
            continue
        if read_and_dropped(lines, index, owner.start()):
            continue
        if owner.group(0).startswith("PhoneSpeakInfo") and not VOICEOVER_TURNED_OFF.search("\n".join(lines)):
            continue
        return kept_to_github(lines, index)
    return True


# ---------------------------------------------------------------------------
# Real alert sound: a key no view takes, or a view closing its window, makes
# no sound in a test's window (FU41)
# ---------------------------------------------------------------------------

# A plain window or panel, which plays the system alert sound for a key that
# no view in it takes (`noResponder(for:)`), and, with a title bar and no
# close button, for a view in it closing it (SwiftUI's `dismiss()` sends
# `performClose(_:)`). A test's window that plays none (`SilentTestWindow(`,
# `OffscreenTestWindow(`) is not matched.
PLAIN_WINDOW = r"(?<![\w.])(?:NSWindow|NSPanel)\s*\("

# A test's own class that inherits directly from NSWindow or NSPanel, which
# plays the system alert sound wherever another file sends it a key or hosts
# a view in it (TL105). Subclassing SilentTestWindow instead silences it.
PLAIN_WINDOW_SUBCLASS = r"\bclass\s+\w+(?:<[^>{}\n]*>)?\s*:\s*(?:AppKit\.)?(?:NSWindow|NSPanel)\b"

# What hands a window a key that can fall off the end of its responder chain:
# an event sent to a window or the application (`sendEvent`, `postEvent`), a
# key-down handed to a responder, or keys interpreted by one.
# `performKeyEquivalent(with:)` answers false instead of sounding, so it is
# not matched.
KEY_EVENT_SENT = re.compile(r"\.(?:sendEvent|postEvent)\s*\(|\.keyDown\s*\(\s*with\s*:|\binterpretKeyEvents\s*\(")

# A plain window made with a view controller for its content, and the name a
# plain window made on a line is kept under (`let window = NSWindow(`).
WINDOW_MADE_WITH_CONTENT = re.compile(r"\bcontentViewController\s*:")
WINDOW_KEPT_AS = re.compile(r"\b(?:let|var)\s+(\w+)\s*(?::[^=]*)?=\s*" + PLAIN_WINDOW)


def window_given_a_view(lines, index):
    """Whether the plain window made on line `index` is made with a view
    controller, or is given a view or view controller for its content under
    the name it is kept as, in a function that holds that line: a view that
    can close the window it is in."""
    if WINDOW_MADE_WITH_CONTENT.search(lines[index]):
        return True
    kept = WINDOW_KEPT_AS.search(lines[index])
    if not kept:
        return False
    given = re.compile(r"\b" + re.escape(kept.group(1)) + r"\.(?:contentView|contentViewController)\s*=")
    return functions_mention(lines, index, given)


def window_plays_no_alert(lines, index):
    """A plain window made on line `index` is excused when nothing in its file
    sends a key and the window is given no view: a window another file sends
    keys to, or fills, is beyond this rule."""
    return not KEY_EVENT_SENT.search("\n".join(lines)) and not window_given_a_view(lines, index)


# ---------------------------------------------------------------------------
# Force unwraps: tell `foo!` apart from an implicitly unwrapped declaration
# ---------------------------------------------------------------------------

# A `!` that follows an identifier character, `)` or `]`, that is not part of
# `!=`/`!==`, and that is not the tail of `try!` or `as!` (their own rules).
FORCE_UNWRAP = re.compile(r"(?<=[\w\)\]])(?<!\btry)(?<!\bas)!(?!=)")

# A type annotated implicitly unwrapped: `: NSWindow!`, `: [Int]!`,
# `-> Foo!`, and a closure type `var handler: (() -> Void)!`.
_IUO_TYPE = r"(?:\[[^\]\n]*\]|[A-Z][\w.]*(?:<[^>\n]*>)?)"
_IUO_ANNOTATION = re.compile(r"(?::|->)\s*" + _IUO_TYPE + r"!(?!=)")
_IUO_CLOSURE = re.compile(r"\b(?:var|let)\s+\w+\s*:\s*\(.*\)!(?!=)")
# Only lines that declare something can contain an annotation.
_DECLARES = re.compile(r"\b(?:var|let|func|init|subscript)\b")


def iuo_bang_positions(line):
    """Indexes of the `!` characters on a (code-view) line that end an
    implicitly unwrapped type rather than force-unwrap a value."""
    if not _DECLARES.search(line):
        return set()
    positions = {m.end() - 1 for m in _IUO_ANNOTATION.finditer(line)}
    positions |= {m.end() - 1 for m in _IUO_CLOSURE.finditer(line)}
    return positions


def has_real_force_unwrap(lines, index):
    """True when the line has a force unwrap that is not an IUO declaration.
    (Used inversely: the force-unwrap rule's `unless`.)"""
    line = lines[index]
    iuo = iuo_bang_positions(line)
    return any(m.start() not in iuo for m in FORCE_UNWRAP.finditer(line))


# ---------------------------------------------------------------------------
# The rules (the names are part of the interface)
# ---------------------------------------------------------------------------

# A declaration of a variable or constant whose type is implicitly unwrapped.
_IUO_DECLARATION = (r"\b(?:var|let)\s+\w+\s*:\s*(?:" + _IUO_TYPE + r"!(?!=)|\(.*\)!(?!=))")

RULES = [
    # ---- ERROR: a certain trap or a broken rule -------------------------
    Rule("try-bang", ERROR, r"\btry!",
         "try! traps when the call throws; use try, XCTAssertNoThrow, or XCTUnwrap"),
    Rule("as-bang", ERROR, r"\bas!",
         "as! traps when the cast fails; use as? with XCTUnwrap or a guard"),
    Rule("crash-call", ERROR,
         r"(?<![\w.])(?<!func )(?<!case )(?:Darwin\.|Swift\.)?"
         r"(?:fatalError|preconditionFailure|precondition|assertionFailure|assert|exit|abort)\s*\(",
         "this call ends the test host; report a failure with XCTFail instead"),
    Rule("force-unwrap", ERROR, FORCE_UNWRAP.pattern,
         "a force unwrap traps on nil; use XCTUnwrap, guard, or optional chaining",
         # Excused only when every `!` on the line is an IUO type annotation.
         unless=lambda lines, i: not has_real_force_unwrap(lines, i)),
    Rule("unowned-capture", ERROR, r"\bunowned\b",
         "unowned traps when the object is already released; capture weak"),
    # Ways to find the REAL home directory.
    Rule("real-library", ERROR,
         r"\bNSHomeDirectory\s*\(|homeDirectoryForCurrentUser|\bgetpwuid\b|\"~/",
         "this reaches the user's live library; use the sandbox TextMouthRuntime provides",
         view="code_with_strings",
         # A path built under a temporary folder is not the user's.
         unless=lambda lines, i: re.search(
             r"temporaryDirectory|NSTemporaryDirectory", lines[i]) is not None),
    # The bare literal ".TextMouth" (a path component to append to some home).
    # One inside an absolute path ("/Users/reader/.TextMouth") is an inert fake
    # path in an assertion, so a preceding "/" excuses it; and a home made by a
    # sandbox helper within the 12 lines above is the test's own folder.
    Rule("real-library", ERROR, r"(?<![/\w])\.TextMouth\"",
         "the data folder's name appended to a home; make sure that home is a "
         "sandbox, never the user's real one",
         view="code_with_strings",
         unless=lambda lines, i: mentions_above(
             lines, i, 12, r"[Ss]andbox|makeMigrationBase|[tT]emporaryDirectory")),
    Rule("real-microphone", ERROR,
         r"(?<!\w)AVAudioRecorder\s*\(|AVCaptureDevice\.requestAccess|AVCaptureDevice\.default\(for:\s*\.audio",
         "a test must never record from a real microphone; use a fake recorder"),
    # Four tests named their stores themselves, and left hundreds of files in the user's Preferences folder; and a store
    # named by a path can go on returning an old value (Q76).
    Rule("hand-named-store", ERROR, STORE_BY_NAME,
         "a store named by hand is kept in the user's own Preferences folder, or loses writes when a path names it (Q76); "
         "use makeSandboxedPreferences(_:) or SandboxedPreferences(_:)",
         unless=opens_sandbox_stores_again),
    # Eight classes left a folder behind for every test, about 780 in two days (Q81).
    Rule("left-behind", ERROR, IN_TEMPORARY_FOLDER,
         "this names a file or folder in the temporary folder that no one removes, and macOS keeps it for days (Q81); "
         "take makeSandboxDirectory(_:), or remove it in a teardown block",
         unless=leaves_nothing_behind),
    # B53: `speech.speak(text)` on a real SpeechService read a sentence aloud
    # through the user's speakers; a stop sent before the synthesizer starts
    # is lost, so only silence keeps such a test quiet.
    Rule("real-speech", ERROR, REAL_SPEECH_OWNER,
         "this makes a real SpeechService, which speaks aloud; silence it in this function "
         "(speech.silenceDirectSpeechForTesting(), reader.silenceSpeechForTesting(), which silences Where Am I? "
         "too) or keep the test to GitHub (try TestMachine.skipUnlessGitHubRunner(_:))",
         unless=speech_owner_silent),
    # FU41: sound effects are on by default, and a service made without a
    # player of its own plays them through the system's player.
    Rule("real-sound-effects", ERROR, REAL_SOUND_EFFECTS,
         "this makes sound effects that the system's player plays aloud (they are on by default); give the "
         "service a player that plays nothing (player: SilentSoundEffectPlayer()), make the "
         "iPhone's model from parts, or keep the test to GitHub (try TestMachine.skipUnlessGitHubRunner(_:))",
         unless=sound_effects_silent),
    # FU38: Where Am I, Speak Info, and the voice previews speak through a
    # system synthesizer of their own, which reads its text aloud.
    Rule("real-synthesizer", ERROR, REAL_SYNTHESIZER,
         "this makes a real system synthesizer (Where Am I, Speak Info, Preview Voice), which speaks aloud; "
         "hand it synthesizers that play nothing (makingSystemSynthesizersWith:, makingSynthesizersWith:, "
         "synthesizer:, speaker:) or keep the test to GitHub (try TestMachine.skipUnlessGitHubRunner(_:))",
         unless=synthesizer_silent),
    # FU41: the probe heard the alert sound for a key no view took, and make
    # check for a hosted view's dismiss().
    Rule("real-alert-sound", ERROR, PLAIN_WINDOW,
         "a plain window plays the system alert sound for a key no view takes, in a file that sends keys, and "
         "for a view given it that closes it (SwiftUI's dismiss()), with no close button; make it a "
         "SilentTestWindow, as hostOffscreen's and withHostedView's windows are",
         unless=window_plays_no_alert),
    # TL105: a test's own subclass of NSWindow or NSPanel can be made in one
    # file and given a view or keys in another, where the call-site rule above
    # never sees `NSWindow(...)`.
    Rule("real-alert-sound", ERROR, PLAIN_WINDOW_SUBCLASS,
         "a subclass of NSWindow or NSPanel plays the system alert sound for a key no view takes or a view's "
         "dismiss(); inherit from SilentTestWindow instead, or excuse with // lint-ok: <reason>"),

    # Two such waits cost a whole iPhone train each on December 20, 2026: the wait holds the main actor, so the
    # main queue's work it waits for never runs, and the test fails after the wait's limit.
    Rule("async-blocking-wait", ERROR, r"(?<!func )(?<![\w.])\w+\s*\(",
         "this blocks the main actor in an async test, itself or in the helper it calls, so what it waits for "
         "can't run there; use await waitForMainQueueTurnAsync() or await fulfillment(of:timeout:)",
         unless=blocks_no_async_function),

    # ---- REVIEW: suspect; a person decides -------------------------------
    # An added line can extend a chain whose literal is on an unchanged line (Q22).
    Rule("byte-chain", REVIEW, BYTE_LITERAL + r"|\+(?!=)",
         "a long array addition with numeric literals can time out in the type checker. "
         "Use joinedBytes for byte fixtures or append each part with +=",
         unless=short_byte_chain),
    Rule("literal-subscript", REVIEW, r"[\w\)\]]\[\d+\]",
         "a literal subscript traps when out of range; leave first when the collection is too short (guard, try XCTUnwrap(x[safe: 1])), "
         "or read .first/.last: after a failed XCTAssertEqual(x.count, n) the test goes on",
         unless=guarded_subscript),
    Rule("iuo-declaration", REVIEW, _IUO_DECLARATION,
         "an implicitly unwrapped optional traps when read while nil; "
         "prefer a plain optional or initialize it in setUp"),
    Rule("remove-first-last", REVIEW,
         r"\.(?:removeFirst|removeLast)\s*\(\s*\)|\.popLast\s*\(\s*\)\s*!",
         "removing from an empty collection traps; leave first when it is empty",
         unless=guarded_removal),
    Rule("fulfill-without-guard", REVIEW, r"\.fulfill\s*\(\s*\)",
         "an expectation fulfilled twice aborts the host; set assertForOverFulfill = false "
         "or expectedFulfillmentCount where it is made",
         unless=guarded_fulfill),
    Rule("main-sync", REVIEW, r"\bDispatchQueue\.main\.sync\b",
         "DispatchQueue.main.sync deadlocks when already on the main thread"),
    Rule("blocking-wait", REVIEW, r"\.wait\s*\(\s*\)",
         "wait() with no timeout can hang the test host; pass a timeout"),
    Rule("real-sound", REVIEW,
         r"(?<!\w)NSSound\s*\(|(?<!\w)NSSound\.beep|(?<!\w)AVAudioPlayer\s*\(|"
         r"(?<!\w)AV(?:Queue)?Player\s*\(|(?i:synthesizer)\w*\.speak\s*\(",
         "a test must never play sound aloud; use a fake player or write(...) buffers"),
    Rule("real-sound", REVIEW, r"(?<!\w)AVAudioEngine\s*\(\s*\)",
         "an AVAudioEngine that is started plays sound aloud; use manual rendering or a fake",
         unless=engine_never_started),
]


# ---------------------------------------------------------------------------
# Self-test: one snippet that must hit and one that must not, per rule
# ---------------------------------------------------------------------------

# (rule name, snippet that must produce a hit, snippet that must not)
SELFTEST_CASES = [
    # The three shapes that exhausted Xcode 26's type checker (Q22).
    ("byte-chain", 'let text = Array("Caf".utf8) + [0xE9] + Array("quoted".utf8) + [0x94]',
     'let text = joinedBytes(Array("Caf".utf8), [0xE9], Array("quoted".utf8), [0x94])'),
    ("byte-chain", 'let tail = padding + Array("OggS".utf8) + [0, 0, 5]\n    + Array("OggS".utf8) + padding',
     'let tail = padding + Array("OggS".utf8) + [0, 0, 5]'),
    ("byte-chain", '[0, 20] + Array("ftyp".utf8) + Array(brand.utf8) + [0, 0] + trailer',
     'let size = bytes[0] + n + length + padding'),
    ("byte-chain", 'let bytes = head +\n    [1, 2] + body + suffix',
     'check([1] + a, b + c + [2], [3] + d)'),
    ("byte-chain", 'return head + body + extra + [0xFF]',
     'let data = [2] + Array(repeating: 0, count: n + m + 1) + body'),
    ("byte-chain", 'let bytes = choose ? head : prefix + [1] + body + tail',
     'let bytes = choose ? prefix + [1] + body : other + [0] + tail'),
    ("try-bang", "let d = try! Data(contentsOf: url)", 'let s = "try! is bad" // try! no'),
    ("as-bang", "let v = thing as! Widget", "let v = thing as? Widget"),
    ("crash-call", 'fatalError("boom")', 'let s = "fatalError(" // exit('),
    ("crash-call", "precondition(x > 0)", "XCTAssert(x > 0)"),
    ("crash-call", "assert(ready)", "process.exit(0)"),
    ("crash-call", "exit(1)", "func exit(_ code: Int) {}"),
    ("force-unwrap", "let n = list.first!.name", 'let s = "Finished!"'),
    ("force-unwrap", "let n = f()!", "if !list.isEmpty { }"),
    ("force-unwrap", "let w = dict[key]!", "if a != b { }"),
    ("force-unwrap", 'let t = "x \\(maybe!) y"', "// maybe!"),
    ("force-unwrap", "let s = try XCTUnwrap(x)!", "var window: NSWindow!"),
    ("force-unwrap", "foo(label: bar!)", "let r = try! f()"),
    ("unowned-capture", "{ [unowned self] in run() }", "{ [weak self] in run() } // unowned"),
    ("real-library", "let h = NSHomeDirectory()", "let h = NSTemporaryDirectory()"),
    ("real-library", 'let p = "~/Library/x"', 'let p = FileManager.default.temporaryDirectory'),
    ("real-library", 'let u = home.appendingPathComponent(".TextMouth")', '// the .TextMouth" folder'),
    ("real-library", "let h = FileManager.default.homeDirectoryForCurrentUser", "let h = home"),
    ("real-library", 'let u = home.appendingPathComponent(".TextMouth")',
     'let home = try makeSandboxDirectory("A")\nlet u = home.appendingPathComponent(".TextMouth")'),
    ("real-library", 'let u = home.appendingPathComponent(".TextMouth")', 'let u = URL(fileURLWithPath: "/Users/reader/.TextMouth")'),
    ("real-microphone", "let r = try AVAudioRecorder(url: u, settings: s)", "let r = FakeAVAudioRecorder(url: u)"),
    ("real-microphone", "AVCaptureDevice.requestAccess(for: .audio) { _ in }", "let device = FakeCaptureDevice()"),
    ("hand-named-store", 'let store = UserDefaults(suiteName: "ATest.\\(name)") ?? .standard',
     'let store = makeSandboxedPreferences("ATest")\nlet again = UserDefaults(suiteName: place.domain)'),
    ("hand-named-store", "let store = UserDefaults(suiteName: file.path)", "let store = SandboxedPreferences(label)"),
    # Only the whole name of a sandbox's store will do: not any variable called `domain`, nor a name made from the store's,
    # nor a second store on the same line.
    ("hand-named-store", "let store = UserDefaults(suiteName: domain)",
     "let store = SilentDefaults(suiteName: suite.place.domain)"),
    ("hand-named-store", 'let store = UserDefaults(suiteName: place.domain + ".x")', None),
    ("hand-named-store", "let store = UserDefaults(suiteName: place.domain) ?? UserDefaults(suiteName: name)", None),
    # Named on the line or on the next, and removed in the function or in the class's tearDown; the folder alone is no name.
    ("left-behind",
     'func testA() throws {\n    let file = FileManager.default.temporaryDirectory.appendingPathComponent("a")\n    try d.write(to: file)\n}',
     'func testA() throws {\n    let file = FileManager.default.temporaryDirectory.appendingPathComponent("a")\n'
     "    defer { try? FileManager.default.removeItem(at: file) }\n}"),
    ("left-behind",
     "func setUp() {\n    folder = FileManager.default.temporaryDirectory\n        .appendingPathComponent(name)\n}",
     "func setUp() {\n    folder = FileManager.default.temporaryDirectory\n        .appendingPathComponent(name)\n}\n"
     "func tearDown() {\n    try? FileManager.default.removeItem(at: folder)\n}"),
    ("left-behind", 'let logs = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Logs")',
     "let parts = Parts(temporaryDirectory: FileManager.default.temporaryDirectory)\nuse(parts)"),
    # B53's own shape, and silenced, as SilentSpeechTestSupport silences it.
    ("real-speech",
     "func testLogs() {\n    let speech = SpeechService(userDefaults: d)\n    speech.speak(text)\n    speech.stop()\n}",
     "func testLogs() {\n    let speech = SpeechService(userDefaults: d)\n    speech.silenceDirectSpeechForTesting()\n"
     "    speech.speak(text)\n}"),
    # A reader plays; a recorder stands in for its synthesizer.
    ("real-speech",
     "func testPlays() {\n    let reader = ReaderViewModel(book: b)\n    reader.play()\n}",
     "func testPlays() {\n    let reader = ReaderViewModel(book: b)\n"
     "    reader.speechService._directUtteranceRecorderForTesting = { _ in }\n    reader.play()\n}"),
    # Kept to GitHub's runners; a fake is no speech service.
    ("real-speech",
     "func testHeard() throws {\n    let speech = SpeechService()\n    speech.speak(text)\n}",
     "func testHeard() throws {\n    try TestMachine.skipUnlessGitHubRunner(why)\n    let speech = SpeechService()\n"
     "    speech.speak(text)\n}\nfunc testFake() {\n    let s = FakeSpeechService()\n    s.speak(text)\n}"),
    # A helper other files can call silences what it makes, even in a file
    # that asks nothing to speak; a private one there, or a test, need not.
    ("real-speech",
     "func openReader(for b: Book) -> ReaderViewModel {\n    ReaderViewModel(book: b)\n}",
     "private func makeReader(for b: Book) -> ReaderViewModel {\n    ReaderViewModel(book: b)\n}\n"
     "func testVoice() {\n    let speech = SpeechService()\n    XCTAssertNotNil(speech.currentVoice)\n}"),
    # A file that plays something does not excuse a private helper; a
    # continuation's resume(returning:) asks nothing to speak.
    ("real-speech",
     "private func makeReader() -> ReaderViewModel {\n    ReaderViewModel(book: b)\n}\n"
     "func testPlays() {\n    makeReader().play()\n}",
     "private func makeReader() -> ReaderViewModel {\n    ReaderViewModel(book: b)\n}\n"
     "func testWaits() {\n    continuation.resume(returning: 1)\n}"),
    # A service read for its voice and dropped speaks nothing; one spoken
    # through the same chain does.
    ("real-speech",
     "func testSpeaks() {\n    SpeechService(userDefaults: d).speak(text)\n}",
     "func testVoice() {\n    let voice = SpeechService(userDefaults: d).currentVoice\n    speak(voice)\n}"),
    # A silencer counts only in a function that holds the line, not in
    # another test of the same file.
    ("real-speech",
     "func testA() {\n    let r = ReaderViewModel(book: b)\n    r.play()\n}\n"
     "func testB() {\n    let s = SpeechService()\n    s.silenceDirectSpeechForTesting()\n}",
     "func testA() {\n    let r = ReaderViewModel(book: b)\n    r.silenceSpeechForTesting()\n    r.play()\n}"),
    # The iPhone session's default maker makes real readers; one given its own
    # maker leaves the readers to it.
    ("real-speech",
     "func makeSession(make: @escaping () -> Void = { }) -> PhoneSession {\n    PhoneSession()\n}",
     "func makeSession() -> PhoneSession {\n    let s = PhoneSession(\n        library: l,\n"
     "        makeReader: { book in world.openReader(for: book) }\n    )\n    return s\n}"),
    # FU41: the iPhone's bare app model makes a session with real readers;
    # one made from parts holds the session given, checked on its own line.
    ("real-speech",
     "func testModel() {\n    let model = PhoneAppModel()\n    model.session.play()\n}",
     "func makeModel(_ parts: Parts) -> PhoneAppModel {\n    PhoneAppModel(\n        library: parts.library,\n"
     "        settings: parts.settings,\n        soundEffects: parts.sounds,\n        session: parts.session,\n"
     "        config: parts.config\n    )\n}"),
    # A model from parts does not excuse a session made bare on its line.
    ("real-speech",
     "func makeModel() -> PhoneAppModel {\n    PhoneAppModel(library: l, settings: s, soundEffects: e, "
     "session: PhoneSession(library: l, settings: s), config: c)\n}",
     None),
    # Sound effects: a service with the system's player, bare or across lines,
    # or handed to a view, plays aloud; one given a player that plays
    # nothing, or read and dropped, does not.
    ("real-sound-effects", "let sounds = SoundEffectService(preferences: store)",
     "let sounds = SoundEffectService(preferences: store, player: SilentSoundEffectPlayer())"),
    ("real-sound-effects", "let sounds = SoundEffectService(\n    preferences: makeSandboxedPreferences(label)\n)",
     "let sounds = SoundEffectService(\n    preferences: makeSandboxedPreferences(label),\n"
     "    player: SilentSoundEffectPlayer()\n)"),
    ("real-sound-effects", "view.environmentObject(SoundEffectService())",
     "let enabled = SoundEffectService(preferences: store).soundsEnabled"),
    # The system's player is matched even when handed to a service; a
    # subclass that records and plays nothing is no maker.
    ("real-sound-effects", "let s = SoundEffectService(preferences: p, player: SystemSoundEffectPlayer())",
     "let sounds = RecordedSoundEffects()"),
    # The iPhone's bare app model makes the system's player; from parts, or
    # kept to GitHub, it is excused.
    ("real-sound-effects", "func testModel() {\n    let model = PhoneAppModel()\n}",
     "func testModel() throws {\n    try TestMachine.skipUnlessGitHubRunner(why)\n    let model = PhoneAppModel()\n}\n"
     "func make(_ p: Parts) -> PhoneAppModel {\n    PhoneAppModel(library: p.l, settings: p.s, soundEffects: p.e, "
     "session: p.session, config: p.c)\n}"),
    # A stored property is made for each test of its class: one GitHub-only
    # test does not excuse it; a setUp that keeps every test there does.
    ("real-sound-effects",
     "final class T: XCTestCase {\n    let sounds = SoundEffectService()\n"
     "    func testA() throws {\n        try TestMachine.skipUnlessGitHubRunner(why)\n    }\n"
     "    func testB() {\n        sounds.play(.play)\n    }\n}",
     "final class T: XCTestCase {\n    let sounds = SoundEffectService()\n"
     "    override func setUpWithError() throws {\n        try TestMachine.skipUnlessGitHubRunner(why)\n    }\n}"),
    # FU38: a reader's Where Am I? speaks through a synthesizer of its own,
    # which silencing only the speech service's direct speech leaves heard;
    # the reader's silenceSpeechForTesting() silences both.
    ("real-speech",
     "func testA() {\n    let reader = ReaderViewModel(book: b)\n"
     "    reader.speechService.silenceDirectSpeechForTesting()\n    reader.whereAmI()\n}",
     "func testA() {\n    let reader = ReaderViewModel(book: b)\n    reader.silenceSpeechForTesting()\n"
     "    reader.whereAmI()\n}"),
    # Where Am I? pressed counts as asking to speak; a recorder in its
    # synthesizer's place hears it, as does nothing a bare service makes.
    ("real-speech",
     "func testA() {\n    let reader = ReaderViewModel(book: b)\n    reader.whereAmI(.full)\n}",
     "func testA() {\n    let reader = ReaderViewModel(book: b)\n"
     "    reader._whereAmIUtteranceRecorderForTesting = { said.append($0) }\n    reader.whereAmI()\n}\n"
     "func testB() {\n    let speech = SpeechService()\n    speech.silenceDirectSpeechForTesting()\n}"),
    # FU38: Where Am I, Speak Info, and the voice previews speak through a
    # stoppable synthesizer made bare; one given the test's own synthesizers,
    # or kept to GitHub, is heard by no one.
    ("real-synthesizer",
     "func testSpeaks() {\n    let s = StoppableSynthesizer()\n    s.speak(u)\n}",
     "func testSpeaks() {\n    let s = StoppableSynthesizer(makingSystemSynthesizersWith: systems.make)\n"
     "    s.speak(u)\n}"),
    ("real-synthesizer",
     "func testHeard() {\n    let s = StoppableSynthesizer()\n    s.speak(u)\n}",
     "func testHeard() throws {\n    try TestMachine.skipUnlessGitHubRunner(why)\n    let s = StoppableSynthesizer()\n"
     "    s.speak(u)\n}"),
    # Speak Info's speakers, the one handed on matched on its own; and the
    # iPhone's Preview Voice, its factory given across lines.
    ("real-synthesizer", "let speaker = LibraryInfoSpeaker()",
     "let speaker = LibraryInfoSpeaker(synthesizer: recorder)"),
    ("real-synthesizer", "let info = PhoneSpeakInfo(say: { _ in }, speaker: LibraryInfoSpeaker())",
     "let info = PhoneSpeakInfo(say: { _ in }, speaker: LibraryInfoSpeaker(synthesizer: recorder))"),
    ("real-synthesizer", "let preview = VoicePreview(\n    pauseBook: { nil }\n)",
     "let preview = VoicePreview(\n    pauseBook: { nil },\n"
     "    makingSynthesizersWith: { recorders.make() }\n)"),
    # A factory of real synthesizers is no test's own; a speaker read for a
    # property and dropped speaks nothing.
    ("real-synthesizer", "let s = StoppableSynthesizer(makingSystemSynthesizersWith: { AVSpeechSynthesizer() })",
     "XCTAssertFalse(LibraryInfoSpeaker().isSpeaking)"),
    # The iPhone's Speak Info speaks through its synthesizer only with
    # VoiceOver turned off; by default it says its summary through VoiceOver.
    ("real-synthesizer", "let info = PhoneSpeakInfo()\ninfo.voiceOverRuns = { false }",
     "let said = PhoneSpeakInfo().press(.brief, onRow: row, in: model, settings: s)"),
    # The alert sound: a plain window in a file that sends keys sounds for a
    # key no view takes; a silent test window does not.
    ("real-alert-sound",
     "let window = NSWindow(contentRect: r, styleMask: [.titled], backing: .buffered, defer: true)\n"
     "window.sendEvent(event)",
     "let window = SilentTestWindow(contentRect: r, styleMask: [.titled], backing: .buffered, defer: true)\n"
     "window.sendEvent(event)"),
    # A key handed to a responder counts; a window in a file that sends no key
    # is no risk.
    ("real-alert-sound", "let panel = NSPanel()\nfield.keyDown(with: event)",
     "let window = NSWindow()\nXCTAssertFalse(window.isVisible)"),
    # A key equivalent that no control takes answers false, with no sound.
    ("real-alert-sound", "front.window = NSWindow()\nNSApp.postEvent(event, atStart: false)",
     "front.window = NSWindow()\nXCTAssertFalse(window.performKeyEquivalent(with: event))"),
    # A plain window given a view, which can close it with dismiss(), sounds
    # in a file that sends no key; a silent test window given one does not.
    ("real-alert-sound",
     "let window = NSWindow(contentRect: r, styleMask: [.titled], backing: .buffered, defer: true)\n"
     "window.contentView = NSHostingView(rootView: sheet)",
     "let window = SilentTestWindow(contentRect: r, styleMask: [.titled], backing: .buffered, defer: true)\n"
     "window.contentView = NSHostingView(rootView: sheet)"),
    # Made with a view controller counts; a plain window kept under a name
    # that another function's silent window is given a view under does not.
    ("real-alert-sound", "let window = NSWindow(contentViewController: NSHostingController(rootView: sheet))",
     "func testA() {\n    let window = NSWindow()\n    XCTAssertFalse(window.isVisible)\n}\n"
     "func testB() {\n    let window = SilentTestWindow()\n    window.contentView = view\n}"),
    # TL105: a test's own class inheriting directly from NSWindow or NSPanel
    # counts even without keys or a view in the same file; SilentTestWindow,
    # protocol conformances (NSWindowDelegate), and lint-ok reasons pass.
    ("real-alert-sound", "final class ShortcutTestSheet: NSWindow {}",
     "final class ShortcutTestSheet: SilentTestWindow {}"),
    ("real-alert-sound", "private final class HelperPanel: NSPanel, NSWindowDelegate {}",
     "private final class WindowCloseRecorder: NSObject, NSWindowDelegate {}"),
    ("real-alert-sound", "final class QualifiedWindow: AppKit.NSWindow {}",
     "final class HelperWindow: NSWindow {} // lint-ok: tests NSWindow directly"),
    ("real-alert-sound", "final class GenericWindow<T>: NSWindow {}",
     "final class WindowHolder { var window: NSWindow? }"),
    ("real-alert-sound", "final class MissingReason: NSWindow {} // lint-ok:",
     "final class HelperPanel: SilentTestWindow {}"),
    ("literal-subscript", "let a = items[0]", "let a = items.first"),
    ("literal-subscript", "let a = f(x)[1]", "let r: [Int] = [0]"),
    # An assertion that fails doesn't end the test (TL141); a guard does.
    ("literal-subscript", "XCTAssertEqual(rows.count, 2)\n\nlet a = rows[1]", "guard rows.count == 2 else { return XCTFail() }\nlet a = rows[1]"),
    # The check is of the collection that is read, and says enough for the place that is read.
    ("literal-subscript", "guard !names.isEmpty else { return }\nlet a = rows[0]", "guard !rows.isEmpty else { return }\nlet a = rows[0]"),
    ("literal-subscript", "guard isOpen else { return rows.count }\nlet a = rows[1]",
     "guard isOpen,\n      rows.count == 2\nelse {\n    return\n}\nlet a = rows[1]"),
    ("literal-subscript", "guard !rows.isEmpty else { return }\nlet a = rows[1]",
     "guard let first = rows.first,\n      first.isOpen else { return }\nlet a = self.rows[0]"),
    ("literal-subscript", "guard book.rows.count == 1 else { return }\nlet a = rows[0]",
     "guard book.rows.count == 1 else { return }\nlet a = book.rows[0]"),
    ("literal-subscript", "guard page?.rows.count == 1 else { return }\nlet a = page?.rows[1].cells[0]",
     "guard page?.rows.count == 1 else { return }\nlet a = page!.rows[0]"),
    ("literal-subscript", "guard rows.count == 2 else { return }\nlet a = rows[1].cells[0]",
     "guard rows.count == 2, !rows[1].cells.isEmpty else { return }\nlet a = rows[1].cells[0]"),
    # An unwrap that throws ends the test. It has to look into the collection, and an assertion around it catches the error.
    ("literal-subscript", "let rows = try XCTUnwrap(load())\nlet a = rows[0]", "_ = try XCTUnwrap(rows.first)\nlet a = rows[0]"),
    ("literal-subscript", "_ = try XCTUnwrap(rows[safe: 0])\nlet a = rows[1]", "_ = try XCTUnwrap(rows[safe: 1])\nlet a = rows[1], b = rows[0]"),
    ("literal-subscript", "XCTAssertNoThrow(try assertEqual(rows.count, 2))\nlet a = rows[1]", "try assertEqual(rows.count, 2)\nlet a = rows[1]"),
    # A block that is left again, one that is not, and a line inside of one.
    ("literal-subscript", "if rows.isEmpty {\n    XCTFail()\n}\nlet a = rows[0]",
     "if rows.isEmpty {\n    XCTFail()\n    return\n}\nlet a = rows[0]"),
    ("literal-subscript", "if rows.isEmpty { XCTFail() }\nlet a = rows[0]", "if rows.isEmpty { return XCTFail() }\nlet a = rows[0]"),
    ("literal-subscript", "if rows.count > 1 {\n    use(rows)\n}\nlet a = rows[1]", "if rows.count > 1 {\n    let a = rows[1]\n}"),
    ("literal-subscript", "check(rows.count, rows[0])", "let a = rows.isEmpty ? nil : rows[0]"),
    ("iuo-declaration", "var window: NSWindow!", "var window: NSWindow?"),
    ("iuo-declaration", "private var items: [Item]!", 'let s = "var x: Foo!"'),
    ("iuo-declaration", "var handler: (() -> Void)!", "let x: Foo = make()"),
    ("remove-first-last", "let x = queue.removeFirst()", "let x = queue.dropFirst()"),
    ("remove-first-last", "stack.removeLast()", "guard !stack.isEmpty else { return }\nstack.removeLast()"),
    ("remove-first-last", "XCTAssertFalse(stack.isEmpty)\nstack.removeLast()", "while !stack.isEmpty {\n    stack.removeLast()\n}"),
    ("fulfill-without-guard", "done.fulfill()", "done.assertForOverFulfill = false\ndone.fulfill()"),
    ("fulfill-without-guard", "ready.fulfill()", "let e = expectation(description: \"x\")\ne.expectedFulfillmentCount = 2\ne.fulfill()"),
    ("main-sync", "DispatchQueue.main.sync { work() }", "DispatchQueue.main.async { work() }"),
    ("blocking-wait", "group.wait()", "group.wait(timeout: .now() + 1)"),
    ("async-blocking-wait", "func testA() async throws {\n    waitForMainQueueTurn()\n}",
     "func testA() throws {\n    waitForMainQueueTurn()\n}"),
    ("async-blocking-wait", "func testA(\n    _ done: () -> Void\n) async {\n    wait(for: [ready], timeout: 5)\n}",
     "func testA(_ work: () async -> Void) {\n    wait(for: [ready], timeout: 5)\n}"),
    ("async-blocking-wait", "func add() {\n    waitForMainQueueTurn()\n}\nfunc testA() async {\n    add()\n}",
     "func add() async {\n    await waitForMainQueueTurnAsync()\n}\nfunc testA() async {\n    await add()\n}"),
    ("async-blocking-wait", "func testA() async {\n    drainMainQueue()\n}",
     "func testA() async {\n    await drainMainQueue()\n    await waitForMainQueueTurnAsync()\n}"),
    ("real-sound", "NSSound.beep()", 'let n = FakeNSSound()'),
    ("real-sound", "let p = AVAudioPlayer(contentsOf: url)", "let p = FakeAVAudioPlayer()"),
    ("real-sound", "let p = AVPlayer(url: u)", "let p = AVPlayerItem(url: u)"),
    ("real-sound", "synthesizer.speak(utterance)", "fakeEngine.speak(utterance)"),
    # Writing speech into memory or a file plays nothing, so it is allowed (the user's answer of November 29, 2026).
    ("real-sound", "synthesizer.speak(utterance)", "synthesizer.write(utterance) { buffer in buffers.append(buffer) }"),
    ("real-sound", "let e = AVAudioEngine()\ntry e.start()", "let e = AVAudioEngine()\nlet n = e.mainMixerNode"),
    ("real-sound", "let e = AVAudioEngine()\ntry e.start()",
     "let e = AVAudioEngine()\ntry e.enableManualRenderingMode(.offline, format: f, maximumFrameCount: 512)\ntry e.start()"),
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
        if must_not is not None and rule in rules_hit(must_not):
            failures.append(f"{rule} should not hit: {must_not!r}")

    # A function's body opens after its signature: a default closure argument
    # is not it, and a nested function's body holds only its own lines.
    lines = ["func make(done: @escaping () -> Void = { }) -> Int {", "    func inner() {", "    }",
             "    return 1", "}"]
    if enclosing_functions(lines, 3) != [(0, 4)] or enclosing_functions(lines, 2) != [(1, 2), (0, 4)]:
        failures.append(f"enclosing_functions misread a signature: {enclosing_functions(lines, 3)}, "
                        f"{enclosing_functions(lines, 2)}")

    # Every rule has at least one case.
    covered = {case[0] for case in SELFTEST_CASES}
    for rule in RULES:
        if rule.name not in covered:
            failures.append(f"{rule.name} has no selftest case")

    # lint-ok suppresses, is counted, and needs a reason.
    hits = difflint.lint_file("s.swift", "let a = x! // lint-ok: x is set two lines up", RULES)
    if not (len(hits) == 1 and hits[0].suppressed):
        failures.append("lint-ok with a reason should suppress")
    hits = difflint.lint_file("s.swift", "let a = x! // lint-ok:", RULES)
    if not (len(hits) == 1 and not hits[0].suppressed):
        failures.append("lint-ok without a reason must not suppress")

    # A multi-line string and a block comment hide their contents.
    hits = difflint.lint_file("s.swift", 'let s = """\n  try! x!\n"""\n/* y! */\nlet ok = 1', RULES)
    if hits:
        failures.append(f"multi-line string or block comment should hide hits: {hits}")

    # only_lines limits the check to the added lines.
    hits = difflint.lint_file("s.swift", "let a = x!\nlet b = y!", RULES, only_lines={2})
    if [h.line for h in hits] != [2]:
        failures.append("only_lines should limit the check")

    # A new continuation can turn a three-part fixture into the chain that timed out in Xcode.
    fixture = 'let bytes = head + Array("OggS".utf8) + [0, 0, 5]\n    + Array("OggS".utf8) + padding'
    hits = difflint.lint_file("s.swift", fixture, RULES, only_lines={2})
    if [(h.line, h.rule) for h in hits] != [(2, "byte-chain")]:
        failures.append("the new part of a byte chain should flag the unchanged literal above it")

    for failure in failures:
        print(f"selftest FAILED: {failure}")
    if not failures:
        print(f"trap-lint selftest: all {len(SELFTEST_CASES)} rule cases passed")
    return not failures


if __name__ == "__main__":
    sys.exit(difflint.main(
        RULES, DEFAULT_PATHS, sys.argv[1:], selftest=selftest,
        description="Find test code a branch adds that can trap, play sound, "
                    "record, or touch the user's real library."))
