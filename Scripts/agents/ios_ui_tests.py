"""ios_ui_tests.py: which of the iPhone app's tests a test request asks for: its interface tests (TextMouthiOSUITests)
and its unit tests (TextMouthiOSTests).

The iPhone job of the GitHub workflow builds the iPhone app and both test bundles, then runs them in the iOS Simulator
(run-ios-ui-tests.py), in one xcodebuild run. Whether they run, and which classes, is decided here, in one place, for
every caller: the runner, the standalone suite and their tests. The two bundles are asked for together: a request
that asks for one asks for the other, except that a request naming classes runs those classes alone and a
release candidate runs one bundle at a time.

A request asks for the iPhone tests in these ways, strongest first:

- `{"candidate": "unit"}` runs the Release unit suite and `{"candidate": "interface"}` the Debug interface suite.
- `"ios": false` leaves the whole iPhone job out, so nothing runs;
- `"ios_ui": false` runs none, and `"ios_ui": true` runs the classes named, or every class when none is named (a request
  sent by hand);
- the full suite (`"full": true`) runs every class of both bundles, and so does a request for the area "all" or the
  area "phone";
- a request that names an iPhone test class (of either bundle), in `"classes"` or in `"ios_ui_classes"`, runs those
  classes alone;
- a name may also be `Class/testMethod`, one test method of such a class, and then only that method runs (a method whose
  class is named whole runs with the class).

The iPhone test classes are not Mac test classes, so Scripts/test/run-area.py does not know them: `split_classes`
moves their names out of a request's `"classes"` into `"ios_ui_classes"` (the key is there only when it holds a name)
before the Mac tests are planned, so a name given in either place works. The key keeps its old name though it holds
unit test classes too. Python 3 standard library only, and importing it leaves no __pycache__ folder.
"""
import contextlib
import functools
import math
import re
import sys
from pathlib import Path
from typing import NamedTuple

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import shard  # noqa: E402
import project_sources  # noqa: E402  (the one reader of project.yml's sources, TL61)
# Use the lints' Swift masker (it knows regular expressions) and the link map reader's conditional branches.
sys.path.append(str(Path(__file__).resolve().parents[1] / "test"))
import difflint  # noqa: E402
sys.path.append(str(Path(__file__).resolve().parents[1] / "ios"))
import mac_only_screens  # noqa: E402

# The repository's root, and the folders holding the two bundles' tests (each folder is named for its bundle).
ROOT = Path(__file__).resolve().parents[2]
UI_FOLDER = "TextMouthiOSUITests"
UNIT_FOLDER = "TextMouthiOSTests"
UI_BUNDLE = UI_FOLDER
UNIT_BUNDLE = UNIT_FOLDER
# What each bundle's tests are called in a summary.
BUNDLE_KIND = {UNIT_BUNDLE: "unit tests", UI_BUNDLE: "interface tests"}
# The areas of Scripts/test/areas.conf whose request also runs every iPhone test: the iPhone's own, and everything.
AREAS_THAT_RUN_THEM = ("phone", "all")
# What may stand before a declaration on its line (or on the lines before it): attributes, with or without arguments
# (`@MainActor`, `@available(iOS 26, *)`), and modifiers. `project.yml` compiles every Swift file under each test folder, so
# the sources are read the same way, subfolders and all.
_BEFORE = r"(?:(?:@\w+(?:\([^)]*\))?|public|internal|open|final|private|fileprivate|override|nonisolated)\s+)*"
# A place where tests are declared: a class, or an extension of a type (an extension in another file or after another class
# adds its tests to the type it names). `class` captures its name and its first base class; `extension` its type's name.
_SCOPE = re.compile(
    r"^[ \t]*" + _BEFORE + r"(?:class\s+(?P<class>[A-Za-z0-9_]+)\s*:\s*(?P<base>[A-Za-z0-9_.]+)|extension\s+(?P<ext>[A-Za-z0-9_.]+))",
    re.M,
)
# The base class a test class of each folder inherits. The interface folder's own base class, `TextMouthUITestCase`, is not
# a test class itself: it inherits XCTestCase, not itself.
UI_BASE = "TextMouthUITestCase"
UNIT_BASE = "XCTestCase"
# One test method of a class: `func testSomething(`, with any attributes or modifiers before `func`
# (`@MainActor func testA()`). A method inside `#if DEBUG` counts except in a candidate's Release unit run.
TEST_METHOD = re.compile(r"^[ \t]*" + _BEFORE + r"func\s+(test[A-Za-z0-9_]*)\s*\(", re.M)


# What would make sound or use a microphone, in three groups, so a unit test of either bundle may name none of them:
# - the audio frameworks by name (_FRAMEWORKS: MusicDevice, Audio Toolbox's instruments, since TL60; AVFAudio, where
#   AVFoundation's players, engine, session, and synthesizer are declared, and AVKit, which brings all of AVFoundation in,
#   since fu49bcheck) and the app's render engine (`AudioEngineService`), which a file with an allowance (ALLOWANCES,
#   below) may name when its allowance lists them;
# - what plays, records, or opens the microphone (_NEVER), which no file may name, whatever its allowance:
#   - Apple's players, audio engines and their nodes, audio session, recorders, and capture (the microphone and camera);
#   - Audio Toolbox's and Core Audio's calls and types that start sound. TL60 found seven that a file with an allowance
#     could name (AudioQueueStart, AudioServicesPlaySystemSound, AudioOutputUnitStart, MusicPlayerStart,
#     AVSampleBufferAudioRenderer, AVMIDIPlayer, AVCaptureSession); their siblings AudioServicesPlayAlertSound,
#     AudioDeviceStart, AUGraphStart, and every AVCapture type are refused with them;
#   - the speech recognizer (`import Speech` uses the microphone's permission), however the import is spaced and whatever
#     kind of declaration it names (`import class Speech.SFSpeechRecognizer`);
#   - the app's own ways in, which `@testable import TextMouth` exposes: its speech engine and service, its audio session,
#     its models, and its audio engine's graph;
# - calls that start sound, which no file may make either: `togglePlay()`, `playOrResume()`, `playSelection()`, `playAudioChapter()`,
#   `startPunchIn()` and `.play(at:)` (any arguments), and any call beginning with play or speak, and `resume(` (a Swift continuation's is not one; `resumeIndexWrites(` is a library helper).
#   Swift reads two more forms as calls, so they count too (fu49bcheck, December 12, 2026): spaces or tabs before the
#   parentheses (`synthesizer.speak (utterance)`), and `.play`, `.speak`, or `.resume` with a trailing closure and no
#   parentheses at all (`engine.play { notStarted += 1 }`, as the Mac's engine tests call AudioEngineService). A bare name
#   before a brace is not read, since `if let speaking {` and `if timer.plays {` are conditions.
#   A call on a `…Wording` type (`PhoneReaderWording.playHint(movingBy:)`) only returns the text a control says, so it is
#   not one either; the same name called on anything else still counts.
#   Nor is a method's own declaration (`func play(contentsOf url: URL, volume: Float) {}`, the sound effects player that
#   plays nothing, FU41): its body is read with the rest of the file, and a call of it still counts. Only `func` and one
#   space before the name mark a declaration, so any other spacing is a false red.
# A bare `record(...)` is not read: in these tests it is the feed store, the log, or a test's own list recording a value, and the
# recorder types and `startRecording` are named above.
# A false red is the safe side. The check of the unit bundle's files (test_run_ios_ui_tests.py) and the tests census
# (Scripts/ios/typecheck.py) both read these patterns, through `sound_in_source`.
# What may not come just before a call's name: `func` and one space, which make it the method's declaration (above).
_NOT_A_DECLARATION = r"(?<!\bfunc\s)"
# What opens a call's arguments after its name: the parentheses, after any spaces or tabs on the name's line.
_ARGUMENTS = r"[ \t]*\("
_SOUND_CALLS = (
    r"Recorder|RecordingService|togglePlay|playOrResume|playSelection|playAudioChapter|startPunchIn|startRecording|"
    r"\.(?:play|speak)" + _ARGUMENTS + r"|\.(?:play|speak|resume)[ \t]*\{|"
    r"(?<!Wording\.)" + _NOT_A_DECLARATION + r"\b(?:play|speak)\w*" + _ARGUMENTS + r"|"
    r"(?<!continuation\.)" + _NOT_A_DECLARATION + r"\bresume" + _ARGUMENTS
)
# The frameworks, and the app's render engine. They come first in SOUND_PATTERN, so that a name both groups hold is reported
# by its framework (`AVAudio` for AVAudioPlayer).
_FRAMEWORKS = r"AVFoundation|AVFAudio|AVKit|AVAudio|AVSpeech|AudioToolbox|AudioUnit|CoreAudio|MediaPlayer|MusicDevice|AudioEngine"
_NEVER = (
    r"AVPlayer|AVQueuePlayer|AVAudioPlayer|AVAudioEngine|AVAudio\w*Node|AVAudioSession|AVAudioRecorder|AVCapture\w*|"
    r"AVMIDIPlayer|AVSampleBufferAudioRenderer|AudioQueueStart|AudioServicesPlay\w*|AudioOutputUnitStart|AudioDeviceStart|"
    r"AUGraphStart|MusicPlayerStart|\bimport\s+(?:\w+\s+)?Speech\b|"
    r"SpeechEngine|SpeechService|PhoneAudioSession|PhoneAppModel|ReaderViewModel|prepareGraph|" + _SOUND_CALLS
)
# The whole rule, which reads every file no allowance names.
SOUND_PATTERN = re.compile(_FRAMEWORKS + "|" + _NEVER)
# What a file with an allowance may still not name, listed or not.
NEVER_PATTERN = re.compile(_NEVER)


class Allowance(NamedTuple):
    """One allowance of the sound rule (TL60): the test files it covers, by file name, and the audio names
    (`is_audio_name`) they may use. A file it covers is read with NEVER_PATTERN, and every other audio name in it is
    refused, so it may use what its allowance lists and nothing more. Only the files named get it, so each new one is
    added on purpose and reviewed, its names with it."""

    files: frozenset
    names: frozenset


# The speech-writing allowance, the user's answer to question 5 of November 28, 2026 ("writing audio to memory is fine ...
# if it's not played", on the Mac and on GitHub alike): a test file that only writes speech, with
# `AVSpeechSynthesizer.write(_:toBufferCallback:)`, into memory or a file, which plays nothing, may name AVFoundation, the
# speech and audio-buffer types, and the app's render engine (`AudioEngineService`, whose render never builds its audio
# engine). The names are those the two files used when TL60 made the list (December 11, 2026); a name added to either
# file is refused until it is listed here.
SPEECH_WRITING = Allowance(
    files=frozenset({"RealSpeechTestSupport.swift", "SpeechRenderCompletenessTests.swift"}),
    names=frozenset({"AVFoundation", "AVSpeechSynthesizer", "AVSpeechSynthesizerDelegate", "AVSpeechSynthesisVoice",
                     "AVSpeechUtterance", "AVAudioPCMBuffer", "AudioEngineService"}),
)
# The files that write with the system's voices (voice_classes, and run-ios-ui-tests.py, read them).
SPEECH_WRITE_FILES = SPEECH_WRITING.files
# The file-reading allowance, question 105's answer b (FU49), under the same rule of the user's (November 28-29, 2026:
# decoding audio into memory without playing it is fine): the pitch tests' reader decodes a file the tests wrote, through a
# pitch tap's audio mix, into memory with an `AVAssetReaderAudioMixOutput`, and plays nothing. It may name AVFoundation,
# the asset, the composition that holds one at another speed with silence after it (FU47), the reader and its output, the
# linear PCM settings' keys and format (the 13 reading names), and the tap it reads through; nothing that could play what
# it read.
FILE_READING = Allowance(
    files=frozenset({"AudioPitchTapReading.swift"}),
    names=frozenset({"AVFoundation", "AVURLAsset", "AVMutableComposition", "AVAssetReader", "AVAssetReaderAudioMixOutput",
                     "AVFormatIDKey", "kAudioFormatLinearPCM", "AVLinearPCMBitDepthKey", "AVLinearPCMIsFloatKey",
                     "AVLinearPCMIsNonInterleaved", "AVLinearPCMIsBigEndianKey", "AVSampleRateKey", "AVNumberOfChannelsKey",
                     "AudioPitchTap"}),
)
# Every allowance. A file is in one at most.
ALLOWANCES = (SPEECH_WRITING, FILE_READING)

# The names-only allowance: the words of SOUND_PATTERN's that one file may name, since nothing plays through them there. Only
# those words are taken out of that file's code, which is then read with the whole rule, so a call that plays is refused in it
# as everywhere. Each entry says why, and is added on purpose.
NAMES_ONLY = {
    # Stopped readers over a book without a file, asked for the voice, speed, and pitch they were given (FR112); each is closed.
    # `playbackScope(of:)` names the settings a folder keeps of its own.
    "BookSettingsModelTests.swift": ("ReaderViewModel", "playbackScope"),
    # The made-up book of the long lists' tests (B221), in a stopped reader over no file, whose speech is handed to nothing.
    "LongBookSupport.swift": ("ReaderViewModel",),
    # A reader over a missing file, whose speech is handed to nothing and whose renders never start, pressed and paused as headphones
    # come and go (B508). The headphones are numbers of the test's own, and AVFoundation gives the iPhone's reasons for a route change.
    "LostOutputTests.swift": ("AVFoundation", "AudioEngineService", "ReaderViewModel", "playOrResume", "togglePlayPause"),
    # A static function of the reader's, which reads a book's text and weighs its row against its record (B433). No reader is made.
    "MergedPlaceHistoryTests.swift": ("ReaderViewModel",),
    # A pure function of the reader's: which sentence of a narration belongs to a time of its recording. No reader is made.
    "NarrationTranscriptTests.swift": ("ReaderViewModel",),
    # AVMetadataItem's names of iTunes tags, which the conversion of an audio file writes; nothing is played.
    "OwnAudioImportTests.swift": ("AVFoundation",),
    # A stopped reader held in memory, over a book without a file, whose speech is handed to nothing; what it would play is
    # the test's own counter. One test starts it in a note the narrator left out: a call must keep the place (FR113).
    "PhoneBookTextViewTests.swift": ("ReaderViewModel", "playAudioChapter", "playOrResume"),
    # The name of a source file, which the test reads as text.
    "PhoneLaunchRequestTests.swift": ("PhoneAppModel",),
    # The Library screen's model for a list of thousands of books (FU28): its sounds go to SilentSoundEffectPlayer, and it opens no book.
    "PhoneLongListTests.swift": ("PhoneAppModel",),
    # Play and Pause of LongBookSupport.swift's reader, whose speech is handed to nothing, as headphones leave (B508). The audio
    # session is held as for a recording, which never begins, so that it refuses to start a book (FR128).
    "PhoneMediaCommandsTests.swift": ("playOrResume", "togglePlayPause", "PhoneAudioSession"),
    # One sentence of the speech service's, compared as text; no service is made.
    "PhoneReaderControlsTests.swift": ("SpeechService",),
    # The hook that takes what would be said in the place of the voice.
    "PhoneSheetFarewellTests.swift": ("_whereAmIUtteranceRecorderForTesting",),
    # The Play or Pause command, a case of ShortcutAction: the test reads the words for its keys and runs no command.
    "PhoneShortcutKeysTests.swift": ("togglePlayback",),
    # The type of LongBookSupport.swift's two stopped readers, which a stand-in for the reader's screen hands to its sheets.
    "PhoneSyncedMarksTests.swift": ("ReaderViewModel",),
    # `PictureReading.speaks(_:)`, which says whether a description is among a book's words.
    "RTFDAttachmentTests.swift": ("speaks",),
    # What keeps a test silent (B53): extensions of the two types that hand their speech to nothing, by the hooks that take it.
    "SilentSpeechTestSupport.swift": ("ReaderViewModel", "SpeechService", "_directUtteranceRecorderForTesting",
                                      "_whereAmIUtteranceRecorderForTesting"),
}

# A word of Swift code (a name, or a keyword).
_WORD = re.compile(r"\b[A-Za-z_]\w*")
# The shapes of an audio name (see is_audio_name): a start of AV, AU, or MP and a capital, or Audio, Music, or MIDI anywhere;
# and a name of _FRAMEWORKS anywhere.
_AUDIO_SHAPE = re.compile(r"(?:AV|AU|MP)[A-Z]|.*(?:Audio|Music|MIDI)")
_FRAMEWORK_NAME = re.compile(_FRAMEWORKS)


def is_audio_name(word):
    """Whether `word`, a word of a file's code, is an audio name: one that a file with an allowance may use only when its
    allowance lists it. It is the name of a type, a function, or a constant (a capital first, or `k` and a capital) that
    begins with AV, AU, or MP and a capital (AVFoundation's and AVFAudio's names, AVAssetReader, AVAudioPCMBuffer; Audio
    Toolbox's AUGraph; MediaPlayer's MPMusicPlayerController), or holds Audio, Music, or MIDI (Audio Toolbox's and Core
    Audio's AudioQueueStart, ExtAudioFileRead, kAudioFormatLinearPCM, NewMusicSequence, MIDIClientCreate; the app's
    AudioEngineService and AudioPitchTap), or holds a name of _FRAMEWORKS (MediaPlayer). So every name the whole rule
    refuses is either one or in NEVER_PATTERN. A name that starts in lower case (a method or a property, as the render
    engine's `hasRenderedAudio`) is reached through a type the file names, so it is not one. A false red is the safe side."""
    if not re.match(r"k?[A-Z]", word):
        return False
    return bool(_AUDIO_SHAPE.match(word) or _FRAMEWORK_NAME.search(word))


def allowed_names(name):
    """The audio names the test file named `name` may use (its allowance's), or None when no allowance names the file, so
    that SOUND_PATTERN reads it whole."""
    return next((allowance.names for allowance in ALLOWANCES if name in allowance.files), None)


# The first allowance in the rule above: a test may name `ReaderViewModel` inside one helper, `func makeReader() -> ReaderViewModel`,
# so that the sheets that take a reader (Go To, Search in Book, Sleep Timer) are hosted as the user meets them. The helper
# builds a stopped reader, services off and content set directly. `sound_in_source` finds its head and cuts it out by its
# braces, and the rule still reads the helper (without that one type name) and everything outside it (with it): the helper
# may call nothing that plays, speaks, or resumes, and nothing else in the file may name the type, not even a second helper.
_READER_HELPER_HEAD = re.compile(r"^[ \t]*(?:private\s+|fileprivate\s+)?func\s+makeReader\s*\(\s*\)\s*->\s*ReaderViewModel\s*\{", re.M)
# A string literal, blanked before braces are counted so that a brace inside a string cannot move the helper's end.
_STRING_LITERAL = re.compile(r'"(?:\\.|[^"\\\n])*"')


def _cut_reader_helper(code):
    """`code` (comment lines already removed) as (the helper, the rest). The helper is the first `makeReader() -> ReaderViewModel`
    function, from its head to the brace that closes it; the rest is everything else, so it is read with the whole rule. When
    there is no helper, or its braces do not close, the helper is "" and the rest is all of `code`: no allowance is made."""
    head = _READER_HELPER_HEAD.search(code)
    if not head:
        return "", code
    # Count braces on a copy whose string literals are blanked out, same length so that its indexes are the code's.
    bare = _STRING_LITERAL.sub(lambda found: " " * len(found.group(0)), code)
    depth = 0
    for index in range(head.end() - 1, len(bare)):
        depth += {"{": 1, "}": -1}.get(bare[index], 0)
        if depth == 0:
            # The closing brace itself ends the helper: anything after it on its line is read as the rest.
            return code[head.start():index + 1], code[:head.start()] + code[index + 1:]
    return "", code


def _code_of(text):
    """The Swift source `text` without its comment lines: comments say "plays" in prose, so only code counts, and a line
    that starts with `//` is not read."""
    return "\n".join(line for line in text.splitlines() if not line.strip().startswith("//"))


def audio_names_in(text):
    """The audio names (`is_audio_name`) the code of the Swift source `text` uses, as a set: what an allowance must list
    for a file of this text to pass."""
    return {word for word in _WORD.findall(_code_of(text)) if is_audio_name(word)}


def _first_refused(code, allowed):
    """The first thing in `code` that the rule refuses, or "" when there is none: with `allowed` None, the first match of
    SOUND_PATTERN; with an allowance's names, the first match of NEVER_PATTERN or the first audio name they do not list,
    whichever comes first in the code."""
    if allowed is None:
        match = SOUND_PATTERN.search(code)
        return match.group(0) if match else ""
    never = NEVER_PATTERN.search(code)
    unlisted = next((word for word in _WORD.finditer(code) if is_audio_name(word.group(0)) and word.group(0) not in allowed),
                    None)
    found = [match for match in (never, unlisted) if match]
    return min(found, key=lambda match: match.start()).group(0) if found else ""


def sound_in_source(text, name=""):
    """The first thing in the Swift source `text` that would make sound (see SOUND_PATTERN), or "" when there is none.
    Only code counts (`_code_of`). There are three kinds of allowance: the `makeReader() -> ReaderViewModel` helper (see
    _READER_HELPER_HEAD), whose body is read with the type's name removed; a file `name`d in one of ALLOWANCES, which
    may use the audio names its allowance lists and nothing else of SOUND_PATTERN's (`_first_refused`); and a file of
    NAMES_ONLY, which is read without the words listed for it."""
    allowed = allowed_names(name)
    code = _code_of(text)
    for word in NAMES_ONLY.get(name, ()):
        code = re.sub(rf"\b{word}\b", "Named", code)
    helper, rest = _cut_reader_helper(code)
    # Outside the helper every name counts, ReaderViewModel included; inside it only that one name is let through.
    for part in (rest, re.sub(r"\bReaderViewModel\b", "Reader", helper)):
        found = _first_refused(part, allowed)
        if found:
            return found
    return ""


def sound_in_files(files):
    """The files (paths) that name something that makes sound, as {file name: first match}."""
    found = {}
    for path in files:
        match = sound_in_source(Path(path).read_text(encoding="utf-8", errors="replace"), Path(path).name)
        if match:
            found[Path(path).name] = match
    return found


def swift_files(folder):
    """The Swift files under `folder`, subfolders included, in path order; none when the folder is absent (a tree from
    before the tests)."""
    folder = Path(folder)
    return sorted(folder.rglob("*.swift")) if folder.is_dir() else []


def unit_source_files(root=ROOT):
    """Every Swift file the unit bundle compiles, in path order: its own folder's, and the Swift files project.yml
    compiles into it from elsewhere (so that one file serves the Mac's bundle and the iPhone's; see `shared_files`).
    A file listed but absent from the tree is left out."""
    root = Path(root)
    return sorted(set(swift_files(root / UNIT_FOLDER)) | set(shared_files(root)))


def shared_files(root=ROOT):
    """The Swift files outside the unit folder that project.yml compiles into TextMouthiOSTests, as absolute paths in
    the order listed: the Mac tests' files the two bundles share, whether listed one by one, by `path:`, or in a listed
    folder. project_sources.py reads the list, as Scripts/ios/typecheck.py does, so neither misses a form (TL61); an entry
    it cannot read raises its SourcesError. None when project.yml is absent or has no such target; a file listed but
    absent from the tree is left out."""
    root = Path(root)
    project = root / "project.yml"
    if not project.is_file():
        return []
    sources = project_sources.target_sources(project.read_text(encoding="utf-8"), UNIT_BUNDLE) or []
    listed = project_sources.compiled_swift_files(sources, project_sources.files_on_disk(root))
    return [root / path for path in listed if not path.startswith(f"{UNIT_FOLDER}/") and (root / path).is_file()]


def without_mac_only(text, *, release=False):
    """Keep the Simulator's branches. Mask strings and comments first so a quoted directive or test never counts."""
    conditions = {**mac_only_screens.CONDITIONS, "targetEnvironment(simulator)": True, "DEBUG": not release}
    return mac_only_screens.for_the_iphone("\n".join(difflint.mask_swift(text).code), conditions)


# A brace of the masked code (see _scope_runs).
_BRACE = re.compile(r"[{}]")


def _scope_runs(code):
    """The stretches of the masked `code` each class or extension holds itself, as [(start, end, name)] in
    file order, `name` None outside them all. A scope's stretch runs from its declaration to its closing brace. A scope
    declared inside another (a helper class inside a test class) holds only its own braces, and the outer one's stretch
    resumes after them, so the tests after a nested helper still count for the class they are in. A scope whose closing
    brace never comes runs to the end."""
    # Each opening brace's end: the offset just after its closing brace. A closing brace with none open is passed over.
    ends, opened = {}, []
    for brace in _BRACE.finditer(code):
        if brace.group() == "{":
            opened.append(brace.start())
        elif opened:
            ends[opened.pop()] = brace.end()
    runs, inside, cursor = [], [], 0  # inside: (name, end) of the scopes open at the cursor, the innermost last

    def leave_before(position):
        """Closes every open scope that ends at or before `position`, each with the last stretch it holds."""
        nonlocal cursor
        while inside and inside[-1][1] <= position:
            name, end = inside.pop()
            runs.append((cursor, end, name))
            cursor = end

    for match in _SCOPE.finditer(code):
        start = match.start()
        leave_before(start)
        runs.append((cursor, start, inside[-1][0] if inside else None))
        brace = code.find("{", match.end())
        inside.append((match.group("class") or match.group("ext").split(".")[-1],
                       ends.get(brace, len(code)) if brace >= 0 else len(code)))
        cursor = start
    leave_before(len(code))
    runs.append((cursor, len(code), None))
    return [run for run in runs if run[0] < run[1]]


def _counts_of(files, base, *, release=False, own=False):
    """How many test methods each test class declared in `files` (paths) holds, as {class: count}: a test class is one
    that inherits `base`, or inherits a class of these files that is one (so a shared helper base such as the Mac tests'
    `CloudMaintenanceTestCase` counts). A method counts for the class or extension it follows, wherever that is in the
    files: an extension of a test class adds to its count, an extension of any other type (or a class that inherits
    something else) adds to none, and a class nested in a test class holds only its own braces (`_scope_runs`). A class
    also runs the tests it inherits from a class of these files, as each walk through the iPhone's screens does, so they
    count for it too, unless `own`. The runner checks that at least this many results came back (a run that returns fewer
    has lost tests)."""
    codes = [without_mac_only(path.read_text(encoding="utf-8", errors="replace"), release=release) for path in files]
    # First every test class of the files, so an extension may come before its class or in another file. A class that
    # inherits one found already is found in a later pass, so the order of the files does not matter.
    declared = [(match.group("class"), match.group("base").split(".")[-1])
                for code in codes for match in _SCOPE.finditer(code) if match.group("class")]
    bases, methods = {base: None}, {}
    grown = True
    while grown:
        grown = False
        for name, parent in declared:
            if parent in bases and name not in methods:
                methods[name] = []
                bases[name] = parent
                grown = True
    for code in codes:
        for start, end, name in _scope_runs(code):
            if name in methods:
                # pos and endpos, not a slice: `^` still matches only where a line of the file begins.
                methods[name] += TEST_METHOD.findall(code, start, end)
    counts = {name: len(held) for name, held in methods.items()}
    for name in () if own else methods:
        known, parent = set(methods[name]), bases[name]
        while parent in methods:
            # A test that the class overrides runs once.
            inherited = [test for test in methods[parent] if test not in known]
            counts[name] += len(inherited)
            known.update(inherited)
            parent = bases[parent]
    return counts


def _counts_in(folder, base):
    """`_counts_of` the Swift files under `folder`."""
    return _counts_of(swift_files(folder), base)


def ui_classes(root=ROOT):
    """The interface test classes in `root`'s TextMouthiOSUITests folder, sorted: every class that inherits
    `TextMouthUITestCase`. An absent folder (a tree from before the interface tests) has none."""
    return sorted(test_counts(root))


def unit_classes(root=ROOT):
    """The unit test classes of `root`, sorted: every class that inherits `XCTestCase` in the TextMouthiOSTests folder or
    in a Mac test file that project.yml lists for the bundle."""
    return sorted(unit_counts(root))


def shared_classes(root=ROOT):
    """The unit test classes that are also Mac test classes, sorted: those declared in the files the two bundles share.
    Their names stay in a request's `"classes"` for the Mac, and are added to the iPhone's."""
    return sorted(_counts_of(shared_files(root), UNIT_BASE))


def voice_classes(root=ROOT):
    """The unit test classes that write with the system's voices, sorted: those declared in the files the sound rule lets
    write speech (SPEECH_WRITE_FILES), as the unit bundle compiles them. Their voice lookups wait on the simulator's asset
    service, which a newly booted simulator can keep from answering for minutes (TL38: 6.6 minutes, 9.6 minutes after the
    boot, in the merge suite of December 1, 2026), so run-ios-ui-tests.py runs them after the simulator's first minutes,
    with the interface tests. Only those files are read, so the runner's one reading of all the sources stays one."""
    files = [path for path in unit_source_files(root) if path.name in SPEECH_WRITE_FILES]
    return sorted(_counts_of(files, UNIT_BASE))


def all_classes(root=ROOT, *, counts=None):
    """Every iPhone test class, the unit tests' first (the scheme lists that bundle first), each bundle's sorted: from
    `counts` (bundle_counts' reading) when the caller has it already, else from a reading of its own."""
    held = bundle_counts(root) if counts is None else counts
    return sorted(held[UNIT_BUNDLE]) + sorted(held[UI_BUNDLE])


def bundles_of(names, root=ROOT):
    """{name: bundle} for the classes (or methods `Class/testMethod`) `names`: the bundle that holds each (UNIT_BUNDLE or
    UI_BUNDLE, the unit bundle when both do), or "" when neither does. Each bundle's classes are read from the sources once
    for all the names, and not at all for none: read again for each name, the 70 to 75 classes of a job took 5 to 6.4
    minutes of the tests' step on the runner, whose cores the newly booted simulator kept busy (train 1201-0330, 4.3 to 5.2
    seconds a class)."""
    names = list(names)
    if not names:
        return {}
    unit, interface = set(unit_classes(root)), set(ui_classes(root))
    found = {}
    for name in names:
        cls = shard.class_of(name)
        found[name] = UNIT_BUNDLE if cls in unit else UI_BUNDLE if cls in interface else ""
    return found


def bundle_of(name, root=ROOT):
    """The bundle the class `name` (or the method `Class/testMethod`) is in (UNIT_BUNDLE or UI_BUNDLE), or "" when
    neither holds it. It reads the sources each time: for many names, bundles_of reads them once."""
    return bundles_of([name], root)[name]


def methods_of(name, root=ROOT):
    """The test methods the iPhone class `name` holds, in file order, from its class and its extensions in the bundle's
    sources (as `_counts_of` counts them); none for a name neither bundle holds."""
    bundle = bundle_of(name, root)
    files = unit_source_files(root) if bundle == UNIT_BUNDLE else swift_files(Path(root) / UI_FOLDER) if bundle else []
    methods = []
    for path in files:
        text = without_mac_only(path.read_text(encoding="utf-8", errors="replace"))
        for start, end, scope in _scope_runs(text):
            if scope == name:
                methods += TEST_METHOD.findall(text, start, end)
    return methods


def test_counts(root=ROOT):
    """How many test methods each interface test class holds, as {class: count}."""
    return _counts_in(Path(root) / UI_FOLDER, UI_BASE)


def unit_counts(root=ROOT, *, release=False):
    """How many test methods each unit test class holds, as {class: count}, the shared Mac test files' included."""
    return _counts_of(unit_source_files(root), UNIT_BASE, release=release)


def bundle_counts(root=ROOT):
    """How many test methods each class of each bundle holds, as {bundle: {class: count}} (unit_counts and test_counts):
    one reading of both bundles' sources. A plan reads it once and hands it on (plan_shards.ios_shard_total), so it
    parses each bundle once; nothing keeps it after, since a later call may find other Swift files in the tree (but see
    one_reading)."""
    return {UNIT_BUNDLE: unit_counts(root), UI_BUNDLE: test_counts(root)}


# The functions that read the Swift files of a test folder, which is nearly all the time a question about the classes takes.
_READERS = ("unit_counts", "test_counts", "shared_classes", "voice_classes")


@contextlib.contextmanager
def one_reading():
    """Within it (or in a function it decorates), the test folders are read once: each of _READERS keeps its answer, and every
    question asked here is answered from it. For a program whose tree stays as it is while it runs, as on a runner. A reading
    takes about a second of an idle Mac, and a job of run-ios-ui-tests.py made nine, five of them between the simulator's boot
    and the first test run. There the simulator's own first work leaves the runner no time: they took 65 to 90 seconds in the
    8 jobs of December 24, 2026 whose logs were read (TL93)."""
    readers = {name: globals()[name] for name in _READERS}
    globals().update({name: functools.cache(reader) for name, reader in readers.items()})
    try:
        yield
    finally:
        globals().update(readers)


def counts_by_bundle(names, root=ROOT, *, release=False):
    """How many tests the classes `names` hold, as {bundle: count}, for the bundles they are in (a name in neither bundle
    counts nowhere; a `Class/testMethod` counts one). The runner expects at least this many results back from each bundle."""
    held = {UNIT_BUNDLE: unit_counts(root, release=True)} if release else bundle_counts(root)
    totals = {}
    whole = {name for name in names if "/" not in name}
    for name in names:
        # A `Class/testMethod` is one test; it adds nothing when its whole class is there too.
        cls = shard.class_of(name)
        if name != cls and cls in whole:
            continue
        for bundle, counts in held.items():
            if cls in counts:
                totals[bundle] = totals.get(bundle, 0) + (counts[cls] if name == cls else 1)
    return totals


def split_classes(request, root=ROOT):
    """A copy of `request` with the iPhone test classes (of either bundle) named in its "classes" added to
    "ios_ui_classes" (joined with any already there, once each, in order). An iPhone-only class is moved out of "classes",
    so that "classes" holds only Mac test classes for run-area.py; a class the two bundles share stays in "classes" as
    well, because the Mac still runs it. A `Class/testMethod` follows its class."""
    known = set(all_classes(root))
    shared = set(shared_classes(root))
    classes = list(request.get("classes", []))
    moved = [name for name in classes if shard.class_of(name) in known]
    kept = [name for name in classes if shard.class_of(name) not in known or shard.class_of(name) in shared]
    already = [name for name in request.get("ios_ui_classes", []) if isinstance(name, str)]
    joined = list(dict.fromkeys(already + moved))
    split = {**request, "classes": kept}
    # The key is there only when it holds a name, so a request without any stays as it was.
    if joined:
        split["ios_ui_classes"] = joined
    else:
        split.pop("ios_ui_classes", None)
    return split


def _named_in_order(every, names):
    """The `names` that name a class or a method of a class in `every`, in the order of `every`: a class named whole stands
    for itself (a method of it in `names` is dropped), and a class's methods follow in the order they were named."""
    # Both request lists can include Mac-only names. Group the methods once instead of scanning both lists per class.
    whole, methods = set(), {}
    for name in dict.fromkeys(name for name in names if isinstance(name, str)):
        if "/" in name:
            methods.setdefault(shard.class_of(name), []).append(name)
        else:
            whole.add(name)
    ordered = []
    for cls in every:
        if cls in whole:
            ordered.append(cls)
        else:
            ordered.extend(methods.get(cls, ()))
    return ordered


def wanted(request, root=ROOT, *, counts=None):
    """The iPhone test classes (unit and interface) `request` asks to run, in the order of `all_classes`: none when the
    iPhone job is left out or the request does not ask for them (see the module's comment). Names the folders do not
    hold are ignored; a name in "classes" that is not a string raises TypeError. `counts` is bundle_counts' reading,
    when the caller has it already."""
    # A candidate exercises the app's optimized code in the unit bundle.
    # Only a Debug app understands the interface tests' launch instructions.
    if request == {"candidate": "unit"}:
        return sorted(unit_counts(root, release=True))
    if request == {"candidate": "interface"}:
        return ui_classes(root)
    if request.get("ios") is False:
        return []
    explicit = request.get("ios_ui")
    if explicit is False:
        return []
    every = all_classes(root, counts=counts)
    classes = list(request.get("classes", []))
    # The Mac's runner (run-on-runner.py) reads "classes" with split_classes, which fails on a name that is not a
    # string, so this reading fails on it too: the plan job stops such a request before any job builds.
    for name in classes:
        if not isinstance(name, str):
            raise TypeError(f'the request\'s "classes" holds {name!r}, which is not a test class\'s name')
    # The iPhone takes names from both lists, explicit iPhone names first. Only the Mac needs split_classes to
    # read the shared files separately and decide which of those names also stay on its list.
    named = _named_in_order(every, [*request.get("ios_ui_classes", []), *classes])
    # "ios_ui": true with classes named runs those alone, as a request for classes does; with none it runs them all.
    if explicit is True:
        return named or every
    if request.get("full") or any(area in AREAS_THAT_RUN_THEM for area in request.get("areas", [])):
        return every
    return named


def iterations_of(request):
    """How many times the request's "test_iterations" asks each test to run: 2 to 100, else 1 (as the Mac's runner
    reads it, `run-on-runner.py`'s `iteration_arguments`)."""
    count = request.get("test_iterations") if isinstance(request, dict) else None
    if isinstance(count, bool) or not isinstance(count, int) or not 2 <= count <= 100:
        return 1
    return count


def executed_with_counts(lines):
    """The Executed line of an ios-ui-summary.txt (`lines`, its lines) with the per-bundle count lines joined on, so that a
    reader that shows one line shows how many unit tests and how many interface tests ran: "Executed 52 tests, ...;
    unit tests (TextMouthiOSTests): 19 ran, 0 skipped, 0 failed; interface tests (TextMouthiOSUITests): ...". An empty
    string when the summary has no Executed line. The count lines of the summary begin with the kind's name, capitalised
    ("Unit tests (TextMouthiOSTests): ...")."""
    executed = next((line.strip() for line in lines if line.startswith("Executed ")), "")
    if not executed:
        return ""
    kinds = tuple(kind[0].upper() + kind[1:] for kind in BUNDLE_KIND.values())
    counts = [line.strip()[0].lower() + line.strip()[1:] for line in lines if line.startswith(kinds)]
    return "; ".join([executed, *counts])


# ---------------------------------------------------------------------------
# Sharding: the iPhone job as several jobs (the workflow's `ios` matrix)
# ---------------------------------------------------------------------------

# The seconds each class took in a run on the runner, {class: seconds}, beside this script (class_times.py writes it from the
# `ios-ui.log` of a full suite).
TIMES_FILE = Path(__file__).resolve().parent / "ios-class-times.json"
# What a class that the times file does not know is counted as, for each test it holds: an interface test launches the app
# (10 to 15 seconds on the runner's three cores) and waits for screens, 25 to 35 seconds each in the runs of November 10 to 13;
# a unit test is far quicker: 1,979 of them, most shared with the Mac, took 70.9 seconds of test time in run 43690096205,
# about 0.04 seconds each, so 0.05 is counted. So a class a later change adds is dealt out by its size and not as one second,
# and the unit bundle's 1,960 tests do not pass for half an hour of work (they took the Mac tests' third shard when counted
# at a second each).
SECONDS_PER_TEST = {UI_BUNDLE: 25.0, UNIT_BUNDLE: 0.05}
# One iPhone job's share of tests, in seconds, past which another job is worth its own set-up (the platform's download, the
# build, the simulator's boot: about 12 minutes on the runner, since the build names one architecture). A third job saves
# only part of the tests' time but takes a macOS slot from the Mac tests' shards (5 at once, plan_shards.py), whose third
# shard then ends 5 or more minutes later (run 43716590818). So the full suite is two jobs as long as two jobs' tests end
# before the Mac's three shards do. Measured on the runs of November 23, 2026: about 1,350 seconds of tests (1,259 of
# interface tests in 10 classes, the Arabic and Spanish switch alone 296), so a third job came only past 1,600 seconds.
# Under Xcode 27.2 and the iOS 27.2 runtime the same suite took 3,757 seconds (3,325 of interface tests in 16 classes;
# train 1201-0107, which ios-class-times.json now holds), so a full suite takes every job the slots allow. A request with
# interface tests is now split by the finer pair below (plan_shards.asks_interface_tests), since those tests begin only
# after the simulator's first minutes and must fit in what their job's step leaves; this pair is for the rest.
TARGET_SHARD_SECONDS = 800
# The most iPhone jobs: a free account runs 5 macOS jobs at once, and the Mac tests' shards share them.
MAX_SHARDS = 3
# The most iPhone jobs when nothing else wants the slots, or when the request runs interface tests: a request for one Mac
# shard leaves 4 of the 5 to the iPhone (plan_shards.py), and a full suite's 4 iPhone jobs leave the Mac one shard (built
# and run as two, 30.3 and 27.5 minutes in run 46441238230; one fits its 80-minute run). A job's set-up, 14 minutes in the
# median (the platform's download 3.8, the Simulator build 4.9, the simulator's set-up 5.7; the 39 jobs of the 22 trains of
# November 23 to 25), is the same however few tests it holds, so a fourth job takes the tests' share from about 15 minutes
# (unit tests 3.6, interface tests 11.3) down to about 11.
MAX_SHARDS_WITH_ROOM = 4
# The most iPhone jobs the plan takes for a request that runs interface tests (B70, TL93): as many as the macOS jobs a free
# account runs at once. A sixth would wait for a free one, and the whole suite would take two rounds of jobs, not one.
# Each job must fit in its 55-minute step: the boot, the wait for a calm simulator, and its interface tests, up to 28.6 minutes
# of them in five jobs of the whole suite when the numbers below were found. Since TL93 it is 25, so there is more room now.
#
# - The wait: five jobs leave it 11 minutes after the boot (test_plan_shards.py holds the plan to it). Without its idle
#   services (quiet_simulator.py) the simulator was calm after 7.7 to 10.8 minutes in the four jobs of run 51537469925, and at
#   minute 11 the runner's load was 22 to 39, where it was 67 to 525 in 30 jobs with them.
# - A slow machine: in 34 jobs of December 21 to 24, 2026 the interface tests took 0.86 to 1.15 times their recorded times. A
#   job of five is stopped at its limit from 1.25 to 1.3 times on.
#
# When interface tests are added and that test fails, this must rise (six jobs leave the wait 17 minutes, seven 21), or the
# step's limit, which takes a push of main (the workflow guard).
MAX_SHARDS_INTERFACE = 5
# The most a request with interface tests may ask for itself ("ios_shards"), for a day when the simulators are slow to calm.
MAX_SHARDS_ASKED = 11
# One iPhone job's share of tests, in seconds, past which another job is taken when slots stand idle (the same room): an
# idle macOS slot costs the Mac tests nothing, so the plan splits finer than TARGET_SHARD_SECONDS, which weighs a job against
# the Mac shards it would displace. At 600 seconds a split saves about 5 minutes of the slowest job's tests.
TARGET_SHARD_SECONDS_WITH_ROOM = 600
# What a run of tests on the simulator takes besides its classes' recorded times, in minutes: xcodebuild's start-up, the app's
# install, and the closing of the result bundle. In 30 jobs of December 21 to 24, 2026 it was 2.1 in the middle and 3.5 at the
# most, read from a log with one line a minute.
LATE_RUN_START_MINUTES = 4


def load_times(path=TIMES_FILE):
    """{class: seconds} from the times file; empty when it is missing or unreadable (see shard.load_times)."""
    return shard.load_times(path)


def estimated_seconds(classes, root=ROOT, times=None, *, counts=None):
    """{class: seconds} for `classes`: the time the file holds, else the number of tests the class holds times the
    SECONDS_PER_TEST of its bundle (a class in neither bundle counts as shard.DEFAULT_SECONDS). `counts` is bundle_counts'
    reading, when the caller has it already."""
    times = load_times() if times is None else times
    held = bundle_counts(root) if counts is None else counts
    seconds = {}
    for name in classes:
        if name in times:
            seconds[name] = times[name]
            continue
        # A `Class/testMethod` is one test of its class.
        cls = shard.class_of(name)
        matches = [(bundle, counted[cls] if name == cls else 1) for bundle, counted in held.items() if cls in counted]
        seconds[name] = matches[0][1] * SECONDS_PER_TEST[matches[0][0]] if matches else shard.DEFAULT_SECONDS
    return seconds


def shard_count(classes, root=ROOT, times=None, target=TARGET_SHARD_SECONDS, most=MAX_SHARDS, *, counts=None):
    """How many iPhone jobs `classes` need: one for each `target` seconds of tests, at least 1, at most `most` (`counts`
    as estimated_seconds takes it)."""
    return shard.shard_count(list(classes), estimated_seconds(classes, root, times, counts=counts), target, most)


def slice_for(classes, number, count, root=ROOT, times=None):
    """The classes of shard `number` of `count` (1-based), dealt out by their estimated seconds (shard.split), so every job
    computes the same slices from the same request. With a count of 1, all of them.

    The late classes (interface tests, and the voice classes) and the other unit tests are dealt separately. A job's unit
    tests run while its simulator is still busy, so they cost no time of their own, and what the late ones take decides when
    the job ends and how long it can wait for a calm simulator. Dealt together, a job with few unit tests got more interface
    tests: 25.9 to 29.8 minutes of them in five jobs of the whole suite, and the longest had the voice tests' run as well."""
    if count <= 1:
        return list(classes)
    # One reading of the sources serves the estimate and the choice.
    counts, voice = bundle_counts(root), set(voice_classes(root))
    seconds = estimated_seconds(classes, root, times, counts=counts)
    late, early = {}, []
    for name in classes:
        cls = shard.class_of(name)
        if cls in voice:
            # The voice tests are a run of their own, whose start-up the job that gets them pays for.
            late[name] = seconds[name] + LATE_RUN_START_MINUTES * 60
        elif cls in counts[UI_BUNDLE]:
            late[name] = seconds[name]
        else:
            early.append(name)
    late_slices = shard.split(list(late), late, count)
    early_slices = shard.split(early, seconds, count)
    # The heaviest late slice gets the lightest slice of unit tests, the next heaviest the next lightest, and so on. Slices are often
    # equally long, and `sum` rounds their totals otherwise from Python 3.12 on, so it put them in another order on another computer
    # (December 24, 2026: two jobs' unit tests changed places between the Mac and GitHub). `fsum` gives the same total everywhere.
    heaviest_first = sorted(range(count), key=lambda i: (-math.fsum(late[name] for name in late_slices[i]), i))
    lightest_first = sorted(range(count), key=lambda i: (math.fsum(seconds[name] for name in early_slices[i]), i))
    place = heaviest_first.index(number - 1)
    return sorted(late_slices[number - 1] + early_slices[lightest_first[place]])
