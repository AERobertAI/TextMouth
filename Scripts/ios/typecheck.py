#!/usr/bin/env python3
"""typecheck.py: compile TextMouth's app sources for iOS or for macOS with SwiftPM.

Xcode refuses every iOS build until its iOS platform (about 10 GB) is
downloaded, but SwiftPM needs only the iOS SDK that Xcode already includes. So
this script copies the committed sources of a commit into a work folder of its
own, writes a Swift package around them, and builds that package for the
platform asked for, two jobs at a time to spare the Mac's 8 GB. It never
changes the repository.

What each platform compiles (the same rule as the two app targets in
project.yml):
- iOS: TextMouth/, less TextMouth/Platform/macOS/ and TextMouth/Resources/;
- macOS: TextMouth/, less TextMouth/Platform/iOS/ and TextMouth/Resources/.
Both link the C libraries the apps link (LAME and the Objective-C exception
catcher, and on iOS liblouis and the braille library, which the Mac's braille
helper links instead), so a clean run means the app compiles and links. The
iPhone's FFmpeg session (FMT54) needs FFmpeg's own build, which only Xcode
makes, so its package links a stand-in of the session's functions
(FFMPEG_SESSION_STUB), compiled against the session's real header; the real
session is built by every iPhone build on GitHub.

The modules (FR76): each layer of Scripts/layers/layers.conf whose target
project.yml has for the platform (TextMouthParsers on the Mac,
TextMouthParsers_iOS on the iPhone) is a target of the package, named for its
module, on the modules of every lower line of the conf and on what the app
links; it leaves out its own folders for the other platform. A layer of
several folders (joined by + in the conf) takes those of them the platform
compiles, under their common parent. The app and the test targets leave the
modules' folders out and depend on them all. Before project.yml has a module,
the package is the one it always was.

With `--tests` (macOS only) the package also holds the Mac's hosted test target,
TextMouthProductionTests, built with `swift build --target`, so a test file
that does not compile is found without xcodebuild. The target's sources are the
folder of that name plus the files of TextMouthTests/Sources/Tests that
project.yml lists for it (read from project.yml at the commit, so the two cannot
drift apart); errors in those files are reported under their repository paths.
Once the tree has the Mac's host-free test bundle, TextMouthModuleTests (TL43),
its folder is a test target too, on the modules alone, built after the hosted one,
with the hosted support files project.yml lists for it by path.
It compiles the tests and the app, links each test bundle, and runs nothing. Each build's log is read on its own (TL52):
a build that fails to link, or that does not finish, fails the run, and the summary names the build, with its first
undefined symbols or its last lines.
On iOS, `--tests` also compiles the iPhone's interface-test bundle,
TextMouthiOSUITests (XCUITest code that drives the app from outside, so it needs
XCTest and nothing of the app), in a second build of the same package: a compile
error in an interface test is then found here, not first on GitHub, where it fails
a whole train. The one command covers both iPhone bundles, so no train request
can skip the interface tests' check. Do this before asking the build train for a build.

The census (`--census`, iOS only) reads `import AppKit` as `import UIKit` in
the copy, so that every AppKit name a file uses is reported, instead of the
file stopping at one "no such module" error. It is for counting what is left;
the strict run (the default) is what the iOS app must pass.

With `--worktree` the copy is made from the working tree's tracked and new files (the ones git would add, less what
.gitignore hides) instead of a commit, so that one commit can hold code and the catalog it needs, and a change can be
checked before it is committed; `--ref` still checks a commit.

Every run takes the Mac's heavy-work lock first (Scripts/agents/heavy_lock.py),
which the build train takes too, so no two heavy jobs ever run at once. A run
takes about two minutes. Its results go to the main checkout's gitignored
build/typecheck/results/, one folder per run: summary.md and errors.txt.

Usage:
  typecheck.py [--platform ios|macos] [--census | --tests | --tests-census] [--ref REF | --worktree]
               [--agent SLUG] [--wait MINUTES] [--jobs N] [--no-lock] [--quiet]
Exit status: 0 when the build succeeded, 1 when it found errors, 2 for a
problem setting it up, 3 when the lock stayed busy for the whole wait or the Mac stayed short of
free disk (under 10 GB) or memory (level under 34) for it, 4 when the build was stopped to protect
the Mac (memory level under 10 or free disk under 5 GB while it ran; see resource_guard.py).
While it holds the lock and waits for free disk it removes its own work folders under build/typecheck
that no run is using (the other platform's first, then its own, the ones it is about to use last; never
results/), one at a time and only until the disk is enough, and says on stderr what it removed and how much
that freed (TL67). When the disk stays short it also prints which folders are left.
"""
import argparse
import contextlib
import datetime
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from collections import namedtuple
from pathlib import Path

sys.dont_write_bytecode = True

# The heavy-work lock, shared with the build train, and the main checkout's finder:
# Scripts/agents/heavy_lock.py and repo_paths.py beside this script's own folder
# (python3 -I leaves both out of sys.path).
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "agents"))
import heavy_lock  # noqa: E402  (imported by path, after sys.path is set)
import resource_guard  # noqa: E402
import runner_module_cache  # noqa: E402  (the same Clang diagnostics and cache folders as the GitHub builds)
import ios_ui_tests  # noqa: E402  (the iPhone test classes, and what a unit test may not name)
import project_sources  # noqa: E402  (the one reader of a target's sources in project.yml, TL61)
import repo_paths  # noqa: E402

# The main checkout, which holds the package checkouts, the lock, and the
# results, whichever worktree runs the script.
MAIN = repo_paths.main_checkout()
WORK_ROOT = MAIN / "build" / "typecheck"
RESULTS = WORK_ROOT / "results"
CHECKOUTS = MAIN / "build" / "DerivedData" / "SourcePackages" / "checkouts"
RESOLVED = Path("TextMouth.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")

# The test kit's inventory of the Mac's test classes and its areas, which the tests census reports by.
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "test"))
import testkit  # noqa: E402

# The layering's reader of its conf, which lists the module folders of TextMouth/ from the bottom up (TL43).
sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "layers"))
import check_layers  # noqa: E402

# The modules of TextMouth/ (FR76): each folder of the layering's conf can be a static library of its own, named
# "TextMouth" and the folder's name (TextMouth/Parsers is TextMouthParsers), with "_iOS" after the iPhone's twin; the
# twins have the same module name (team.md), so the package names a module's target by it on both platforms.
MODULE_PREFIX = "TextMouth"
IOS_TWIN_SUFFIX = "_iOS"
# One module the package builds: its module name, its folders (TextMouth/Parsers, and any the conf joins to it with
# +; the first names it), and its line in the conf (0 is the bottom), which says what it may depend on: the modules of
# every lower line.
Module = namedtuple("Module", "name folders level")
# The Mac's host-free test target (TL43), whose tests import the modules and nothing of the app, and the folder of the
# copy that holds the files project.yml lists for it by path.
MODULE_TEST_TARGET = testkit.MODULE_TESTS_FOLDER
MODULE_LISTED_FOLDER = f"{MODULE_TEST_TARGET}/_ListedInProjectYml"

# The hosted test target of project.yml, and the folder of the copy that holds the
# files project.yml lists for it from TextMouthTests/Sources/Tests (one SwiftPM
# target takes one folder). Diagnostics in that folder are shown under the
# files' repository paths.
TEST_TARGET = "TextMouthProductionTests"
LISTED_TESTS_FOLDER = f"{TEST_TARGET}/_ListedInProjectYml"
LISTED_TESTS_ORIGIN = "TextMouthTests/Sources/Tests"
# The iPhone app's unit-test target: its own folder, and the Mac tests' files that project.yml lists for it by path (so
# one file serves both bundles). SwiftPM takes one folder per target, so those files are copied into a folder of their own.
IOS_TEST_TARGET = "TextMouthiOSTests"
SHARED_TESTS_FOLDER = f"{IOS_TEST_TARGET}/_SharedWithTheMac"
# The iPhone app's interface-test target (XCUITest): its own folder, built with the unit target by `--tests` on iOS.
IOS_UI_TEST_TARGET = "TextMouthiOSUITests"
# The folders whose warnings the summary counts, by their repository paths: the app's, and each test bundle's own, the
# host-free one's too, since make check fails on any Swift warning in the tests (TL56). The vendored code's are hidden.
WARNED_FOLDERS = tuple(f"{folder}/" for folder in ("TextMouth", TEST_TARGET, MODULE_TEST_TARGET, IOS_TEST_TARGET,
                                                   IOS_UI_TEST_TARGET, LISTED_TESTS_ORIGIN))

# Each package: its identity in Package.resolved, its checkout's folder name,
# and the folder name the probe gives it. (swift-cmark is no package since December 6, 2026:
# Vendor/swift-cmark is compiled by the probe's own targets, as project.yml's CMarkGFM does.)
PACKAGES = [
    ("zipfoundation", "ZIPFoundation", "ZIPFoundation"),
]

# One compiler diagnostic: an absolute path to a source file (including C/Obj-C/C++ and module maps), its line and
# column, the kind (plain or fatal), and the message (TL74).
DIAGNOSTIC = re.compile(r"^(/\S+\.(?:swift|c|h|m|mm|cpp|cc|hpp|modulemap)):(\d+):(\d+): (?:fatal )?(error|warning): (.*)$")
# The terminal escapes in a compiler's colored output: color codes, and OSC 8 links. Xcode 27's
# compiler writes them even into a log file, inside each diagnostic line, and links each
# diagnostic to its documentation.
TERMINAL_ESCAPE = re.compile(r"\x1b\[[0-9;]*m|\x1b\]8;[^\x07\x1b]*(?:\x07|\x1b\\)")


def without_terminal_escapes(text):
    """`text` without color codes or links, so a colored diagnostic reads as the plain line DIAGNOSTIC matches."""
    return TERMINAL_ESCAPE.sub("", text)


# A diagnostic in the form Xcode 27.2's SwiftPM (its Swift Build system) writes for what it finds itself, before any compile:
# the kind first, then the file, line and column, then the message ("error: /x/A.swift:3:8 unable to resolve module
# dependency: 'AppKit'", an import no target of the build provides).
BUILD_SYSTEM_DIAGNOSTIC = re.compile(r"^(?:fatal )?(error|warning): (/\S+\.(?:swift|c|h|m|mm|cpp|cc|hpp|modulemap)):(\d+):(\d+) (.*)$", re.MULTILINE)


def readable_log(text):
    """`text` without terminal escapes, and with each diagnostic of the build system's form written as the compiler writes
    one, so that DIAGNOSTIC reads both: an import that no target provides counts as an error in its file."""
    return BUILD_SYSTEM_DIAGNOSTIC.sub(r"\2:\3:\4: \1: \5", without_terminal_escapes(text))


# The line a build that finished ends with: "Build complete!" (on Xcode 27.2's SwiftPM, whose Swift Build system builds
# and links each `--target` too, every build's), or "Build of target: 'X' complete!" (a target, on SwiftPM's older
# native build system). A build that failed ends "error: Build failed" instead.
FINISHED_BUILD = re.compile(r"Build complete!|Build of target: '[^']*' complete!")
# The linker's own failures, which name no source line.
LINK_FAILURE = re.compile(r"(^ld: |Undefined symbols|linker command failed|error: link command failed)")
# One undefined symbol in the linker's list ("Undefined symbols for architecture arm64:"), as it names the symbol and its first user.
UNDEFINED_SYMBOL = re.compile(r'^\s+"(.+)", referenced from:')
# How many undefined symbols, and how many of the linker's own lines, the summary shows for each build that failed to link,
# and how many of its last lines for each build that stopped with no error recognized, each cut to LAST_LINE_CHARACTERS:
# Swift Build follows a failed step with the step's whole command, one line of thousands of characters.
SYMBOLS_SHOWN = 5
LINK_LINES_SHOWN = 10
LAST_LINES_SHOWN = 30
LAST_LINE_CHARACTERS = 300
# The line main() writes above each build's log, so that the summary can say which build a failure belongs to (TL52).
BUILD_MARK = "typecheck: the log of the build of "
BUILD_MARKED = re.compile("^" + re.escape(BUILD_MARK) + "(.+)$")
# What a log without marks (one build, or a caller that wrote none) calls its one build.
UNNAMED_BUILD = "the build"


def build_name(command):
    """The name shared by a build's log mark and its retry notice."""
    return command[command.index("--target") + 1] if "--target" in command else "the app's package"


def marked_log(command, log):
    """The text of one `swift build` under a mark naming what it built."""
    return f"{BUILD_MARK}{build_name(command)}\n{log}"


def build_errors(lines):
    """Error lines, including '<unknown>:0: error:' and Clang's 'fatal error:' that have no Swift source location."""
    for line in lines:
        if "error:" not in line:
            continue
        line = line.strip()
        # Swift Build repeats that the step and build failed. Neither line diagnoses a second problem.
        if line == "error: Build failed" or (line.startswith("error: ") and
                                             " failed with a nonzero exit code. Command line:" in line):
            continue
        if re.search(r"\berror:", line):
            yield line


def first_cache_error(lines):
    """The first cache diagnostic for the summary and its short reason for the retry notice, if any."""
    for line in build_errors(lines):
        if failure := runner_module_cache.cache_failure(line):
            return line, failure
    return None, None


def cache_retry_reason(log):
    """Name the first module cache error in a failed build, even alongside other diagnostics (TL84)."""
    text = without_terminal_escapes(log)
    if FINISHED_BUILD.search(text):
        return None
    # A stale module can hide a newly declared function. Only the retry can tell which errors remain.
    _, reason = first_cache_error(text.splitlines())
    return reason


def split_builds(log_text):
    """The log of a run as [(the build's name, its text)], one for each mark main() wrote; a log with no mark is one build."""
    builds = []
    for line in log_text.splitlines():
        if marked := BUILD_MARKED.match(line):
            builds.append((marked.group(1), []))
        else:
            if not builds:
                builds.append((UNNAMED_BUILD, []))
            builds[-1][1].append(line)
    return [(name, "\n".join(lines)) for name, lines in builds] or [(UNNAMED_BUILD, "")]


class BuildLink:
    """How one build of the log ended, and how its linker did: `finished` says the build printed its line of success
    (FINISHED_BUILD), and `state` is "failed" (the linker's lines are in the log), "not reached" (a compile or cache error stopped
    the build first), "ok" (the build finished and the log has no linker error), or "unknown" (it did not finish, and no
    error in its log is one this script recognizes: two files of one name in a target, a crash of the compiler)."""

    def __init__(self, name, text, builds=1):
        """`text` is the log of the build `name`; `builds` is how many builds it holds, each of which must have finished
        (more than one only in a log written without marks, which summarize reads as one text)."""
        self.name = name
        self.text = text
        lines = text.splitlines()
        self.link_lines = [line for line in lines if LINK_FAILURE.search(line)]
        self.symbols = [match.group(1) for line in lines if (match := UNDEFINED_SYMBOL.match(line))]
        compile_error = any((match := DIAGNOSTIC.match(line)) and match.group(4) == "error" for line in lines)
        self.finished = len(FINISHED_BUILD.findall(text)) >= builds
        # A cache error may name no source file at all. Keep its full diagnostic even far above the log's last lines.
        self.cache_error, _ = first_cache_error(lines)
        self.state = ("failed" if self.link_lines else "not reached" if compile_error or self.cache_error
                      else "ok" if self.finished else "unknown")

    def describe(self):
        """One line for the summary's list of builds."""
        if self.state == "failed":
            count = len(self.symbols)
            return f"link FAILED ({count} undefined symbol{'s' if count != 1 else ''})" if count else "link FAILED"
        return {"not reached": "link not reached (a compile error stopped the build first)",
                "ok": "no linker error",
                "unknown": "did not finish, and no error in its log was recognized (its last lines are below)"}[self.state]

    def failure_lines(self):
        """The summary's lines about a build that failed to link: its first undefined symbols, then the linker's own lines."""
        lines = [f"### {self.name}", ""]
        if self.symbols:
            lines += [f"The first {min(len(self.symbols), SYMBOLS_SHOWN)} of {len(self.symbols)} undefined symbols:", "",
                      *[f"- `{symbol}`" for symbol in self.symbols[:SYMBOLS_SHOWN]], ""]
        return lines + [f"    {line}" for line in self.link_lines[:LINK_LINES_SHOWN]] + [""]

    def last_lines(self):
        """The summary's lines about a build that stopped with no error recognized: the last lines of its own log, which
        say why (another build's lines would not), each cut short with "…" where it is longer than LAST_LINE_CHARACTERS."""
        tail = [line if len(line) <= LAST_LINE_CHARACTERS else f"{line[:LAST_LINE_CHARACTERS]} …"
                for line in self.text.splitlines()[-LAST_LINES_SHOWN:]]
        return [f"### {self.name}", "", *[f"    {line}" for line in tail], ""]


def link_overview(links):
    """The summary's Link line for the builds' `BuildLink`s: the worst state, with the builds in it."""
    for state, say in (("failed", "FAILED in"), ("not reached", "not reached in"), ("unknown", "unknown in")):
        names = [link.name for link in links if link.state == state]
        if names:
            return f"{say} {', '.join(names)}"
    return "ok" if len(links) == 1 else f"ok in {', '.join(link.name for link in links)}"


# A quoted name inside a message, folded to 'X' to group messages by kind.
QUOTED = re.compile(r"'[^']*'")
# Where a tests census lists the test files that import AppKit (inside the copy, beside the target's folder).
APPKIT_IMPORTERS = "appkit-importers.txt"
# An AppKit import, which the census reads as UIKit.
APPKIT_IMPORT = re.compile(r"^(\s*(?:@preconcurrency\s+)?)import AppKit\s*$", re.MULTILINE)


def run(command, cwd=None, env=None, check=True):
    """Runs `command`, returning its completed process (output captured as text)."""
    return subprocess.run(command, cwd=cwd, env=env, capture_output=True, text=True, check=check)


def checkout_root():
    """The worktree (or main checkout) the script was started in."""
    return Path(run(["git", "rev-parse", "--show-toplevel"]).stdout.strip())


# What stands for the working tree where a commit is expected (see `--worktree`): the tracked and new files as they
# are on disk, whatever has been committed.
WORKTREE = ":worktree"


def file_at(repo, commit, path):
    """The text of `path` in `commit`, or in the working tree of `repo` when `commit` is WORKTREE."""
    if commit == WORKTREE:
        return (Path(repo) / path).read_text(encoding="utf-8")
    return run(["git", "-C", str(repo), "show", f"{commit}:{path}"]).stdout


def pinned_packages(repo, commit):
    """Each package's (location, revision), read from Package.resolved at `commit`."""
    resolved = json.loads(file_at(repo, commit, str(RESOLVED)))
    return {pin["identity"]: (pin["location"], pin["state"]["revision"]) for pin in resolved["pins"]}


def revision_of(folder):
    """The commit a package folder is checked out at, or None."""
    result = run(["git", "-C", str(folder), "rev-parse", "HEAD"], check=False)
    return result.stdout.strip() if result.returncode == 0 else None


# Written last inside a copied or cloned package folder so a copy cut short is never reused (TL73).
PACKAGE_COMPLETE = ".textmouth-complete"


def package_complete(folder, revision):
    """Whether `folder` holds a complete package copy at `revision`: both its completion marker (written last)
    and `git rev-parse HEAD` match `revision`, so an interrupted copy is never reused (TL73)."""
    try:
        marked = (folder / PACKAGE_COMPLETE).read_text(encoding="utf-8").strip()
    except OSError:
        return False
    return marked == revision and revision_of(folder) == revision


def prepare_packages(pkgs, pins, say):
    """Makes `pkgs` hold every package at its pinned revision: kept from an
    earlier run (when whole), copied from the checkouts `make build` keeps, or cloned."""
    pkgs.mkdir(parents=True, exist_ok=True)
    for identity, folder, name in PACKAGES:
        location, revision = pins[identity]
        target = pkgs / name
        if target.exists() and package_complete(target, revision):
            continue
        if target.exists():
            shutil.rmtree(target)
        source = CHECKOUTS / folder
        if source.exists() and revision_of(source) == revision:
            shutil.copytree(source, target, symlinks=True, ignore=shutil.ignore_patterns(PACKAGE_COMPLETE))
        else:
            say(f"cloning {location} at {revision[:8]}")
            run(["git", "clone", "--quiet", location, str(target)])
            run(["git", "-C", str(target), "checkout", "--quiet", revision])
        # Written last so an interrupted copy or clone is never taken for a whole one.
        (target / PACKAGE_COMPLETE).write_text(revision + "\n", encoding="utf-8")


def files_in(repo, commit, folder):
    """The repository paths of the files at or under `folder` in `commit`, or among the working tree's tracked and new
    files for WORKTREE, in any order (project_sources.compiled_swift_files lists a listed folder's files with it)."""
    if commit == WORKTREE:
        listing = run(["git", "-C", str(repo), "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", folder])
    else:
        listing = run(["git", "-C", str(repo), "ls-tree", "-r", "-z", "--name-only", commit, "--", folder])
    return [name for name in listing.stdout.split("\0") if name]


def listed_test_files(repo, commit, target=TEST_TARGET):
    """The Swift files that project.yml at `commit` compiles into the test target `target` from outside the target's own
    folder, in its order: those it lists one by one or by `path:`, and those under any other folder it lists. The one
    reader of the list, Scripts/agents/project_sources.py, reads it, as the iPhone's no-sound check does, so the two cannot
    differ (TL61); an entry it cannot read is refused. For the Mac's hosted target they are the files of
    TextMouthTests/Sources/Tests; for the iPhone's unit target, the Mac tests' files it shares."""
    try:
        sources = project_sources.target_sources(file_at(repo, commit, "project.yml"), target)
    except project_sources.SourcesError as error:
        raise RuntimeError(f"project.yml at {commit}: {error}") from error
    if sources is None:
        raise RuntimeError(f"project.yml at {commit} has no {target} target")
    files = project_sources.compiled_swift_files(sources, lambda folder: files_in(repo, commit, folder))
    return [path for path in files if not path.startswith(f"{target}/")]


def project_targets(project_text):
    """The names of the targets in a project.yml's text: the keys two spaces in under its top-level `targets:`."""
    section = re.search(r"^targets:\n(.*?)(?=^\S|\Z)", project_text, re.MULTILINE | re.DOTALL)
    return set(re.findall(r"^  (\w+):", section.group(1), re.MULTILINE)) if section else set()


def module_targets(repo, commit, platform):
    """The modules of TextMouth/ that project.yml at `commit` builds as targets of their own for `platform`, from the
    bottom up: each folder of the layering's conf whose target project.yml has (see MODULE_PREFIX). Empty at a commit
    without the conf, or before the modules exist, so the package is then the one it always was."""
    try:
        conf = file_at(repo, commit, check_layers.DEFAULT_CONF)
    except (subprocess.CalledProcessError, OSError):
        return []
    targets = project_targets(file_at(repo, commit, "project.yml"))
    suffix = IOS_TWIN_SUFFIX if platform == "ios" else ""
    try:
        layers = check_layers.parse_conf(conf, check_layers.DEFAULT_CONF)
    except check_layers.SetupError as error:
        raise RuntimeError(f"the layering's conf at {commit} cannot be read: {error}")
    return [Module(MODULE_PREFIX + Path(layer.folder).name, layer.folders, layer.level) for layer in layers
            if MODULE_PREFIX + Path(layer.folder).name + suffix in targets]


def has_folder(repo, commit, folder):
    """Whether `commit` (or the working tree, for WORKTREE) holds the folder `folder`."""
    if commit == WORKTREE:
        return (Path(repo) / folder).is_dir()
    listed = run(["git", "-C", str(repo), "ls-tree", "-d", "--name-only", commit, "--", folder], check=False)
    return listed.returncode == 0 and listed.stdout.strip() == folder


def extract_worktree(repo, paths, src):
    """Copies the files of `repo`'s working tree that match `paths` (git pathspecs) into the folder `src`: the tracked
    files, and the new ones that .gitignore does not hide. A file that is tracked but was deleted on disk is left
    out, since it is no longer there."""
    listing = run(["git", "-C", str(repo), "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", *paths])
    for name in sorted(set(filter(None, listing.stdout.split("\0")))):
        source = Path(repo) / name
        if source.is_file():
            target = src / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(source, target)


def extract(repo, commit, paths, src):
    """Extracts `paths` (git pathspecs) of `commit` into the folder `src`; of the working tree when `commit` is WORKTREE."""
    if commit == WORKTREE:
        extract_worktree(repo, paths, src)
        return
    archive = subprocess.Popen(["git", "-C", str(repo), "archive", commit, *paths], stdout=subprocess.PIPE)
    subprocess.run(["tar", "-x", "-C", str(src)], stdin=archive.stdout, check=True)
    archive.stdout.close()
    if archive.wait() != 0:
        raise RuntimeError(f"git archive {commit} failed")


def test_kind(tests):
    """The kind of test set a `tests` argument names: False for none, "mac" (True) for the Mac's hosted target compiled for
    the Mac, "ios" for the iPhone's unit target compiled for the iPhone, and "census" for every one of the Mac's test files
    compiled for the iPhone (to count which of them could run there)."""
    return "mac" if tests is True else tests


def test_names(kind):
    """(the SwiftPM test target's name and folder, the folder in it that holds the files listed by path, and the project.yml
    target that lists them) for a kind of test set (see test_kind)."""
    if kind == "ios":
        return IOS_TEST_TARGET, SHARED_TESTS_FOLDER, IOS_TEST_TARGET
    return TEST_TARGET, LISTED_TESTS_FOLDER, TEST_TARGET


def test_targets(kind, src=None):
    """The SwiftPM test targets a kind of test set builds, in order: the iPhone's unit target and then its interface-test
    target for "ios", and the one hosted target for the others, followed for the Mac's tests by the host-free target when
    the copy `src` holds its folder. Each is its own `swift build --target`, so that an error in one does not hide the
    other's."""
    if kind == "ios":
        return [IOS_TEST_TARGET, IOS_UI_TEST_TARGET]
    host_free = kind == "mac" and src is not None and (src / MODULE_TEST_TARGET).is_dir()
    return [test_names(kind)[0]] + ([MODULE_TEST_TARGET] if host_free else [])


def test_folders(repo, commit, kind):
    """The test folders a kind of test set copies from `commit`, one for each SwiftPM test target, as (the target's folder,
    the folder in it for the files project.yml lists for the target by path, those files' repository paths): the kind's
    own target, and for the Mac's tests the host-free one too once the tree has its folder (TL43); that one may list the
    hosted bundle's support files, so both bundles compile them."""
    target, listed_folder, project_target = test_names(kind)
    folders = [(target, listed_folder, listed_test_files(repo, commit, project_target))]
    if kind == "mac" and has_folder(repo, commit, MODULE_TEST_TARGET):
        folders.append((MODULE_TEST_TARGET, MODULE_LISTED_FOLDER, listed_test_files(repo, commit, MODULE_TEST_TARGET)))
    return folders


def prepare_sources(repo, commit, src, census, tests=False):
    """Replaces `src` with the committed TextMouth/, Vendor/, TextMouthBraille/, and
    TextMouthFFmpeg/ folders at `commit` (or, when `commit` is WORKTREE, the working tree's tracked and new files); with `tests` (see test_kind), also the
    test target's Swift sources, gathered into one folder; in a census, reads AppKit
    imports as UIKit there. Returns how many imports the census rewrote."""
    if src.exists():
        shutil.rmtree(src)
    src.mkdir(parents=True)
    extract(repo, commit, ["TextMouth", "Vendor", "TextMouthBraille", "TextMouthFFmpeg"], src)
    kind = test_kind(tests)
    if kind:
        folders = test_folders(repo, commit, kind)
        # Each target's own Swift files (the Mac's folder for a Mac or a census; the iPhone's for the iPhone's unit target;
        # the host-free bundle's), and the files project.yml lists for it by path.
        extract(repo, commit, [spec for target, _folder, listed in folders
                               for spec in (f":(glob){target}/**/*.swift", *listed)], src)
        if kind == "census":
            # The census reports by area.
            extract(repo, commit, [testkit.AREAS_CONF], src)
        if kind == "ios":
            # The interface tests: Swift files only (the bundle's book and sample are resources, which a compile does not read).
            extract(repo, commit, [f":(glob){IOS_UI_TEST_TARGET}/**/*.swift"], src)
        # SwiftPM takes one folder per target, so the listed files are copied beside the rest.
        for _target, listed_folder, listed in folders:
            folder = src / listed_folder
            folder.mkdir(parents=True)
            for path in listed:
                shutil.copy2(src / path, folder / Path(path).name)
    rewritten = 0
    if kind == "census":
        # A test file that imports AppKit stops the compiler at "no such module", before it type-checks the other files, so
        # the census reads the import as UIKit and lists the files it changed: each needs an edit to run on the iPhone,
        # and what is left of its errors shows how much.
        importers = []
        for path in sorted((src / TEST_TARGET).rglob("*.swift")):
            new, count = APPKIT_IMPORT.subn(r"\1import UIKit", path.read_text(encoding="utf-8", errors="replace"))
            if count:
                path.write_text(new)
                importers.append(str(path.relative_to(src / TEST_TARGET)))
        (src / APPKIT_IMPORTERS).write_text("\n".join(importers) + "\n")
    if census:
        for path in (src / "TextMouth").rglob("*.swift"):
            text = path.read_text()
            new, count = APPKIT_IMPORT.subn(r"\1import UIKit", text)
            if count:
                path.write_text(new)
                rewritten += count
    return rewritten


# The String Catalog (FR34) in TextMouth/: the pack's source, no resource of either app since FR39 phase 8, which a Swift
# package would report as an unhandled file ("found 1 file(s) which are unhandled"). Only the file is left out, not its
# folder, TextMouth/Localization/, which holds Swift sources too (FR39).
LOCALIZATION_FOLDER = "Localization/Localizable.xcstrings"


def excluded_folders(src, platform, modules=()):
    """The folders of TextMouth/ the platform does not compile, as the target's
    exclude list (only those that exist, so SwiftPM does not warn): the Mac's
    Resources, the other platform's folder, and the String Catalog's; and the
    folders of each module (see module_targets), which is a target of its own."""
    other = "macOS" if platform == "ios" else "iOS"
    candidates = ["Resources", LOCALIZATION_FOLDER, f"Platform/{other}"]
    folders = [folder for module in modules for folder in compiled_folders(src, module, platform)]
    outermost = [folder for folder in folders if not any(inside(folder, outer) for outer in folders)]
    return ([c for c in candidates if (src / "TextMouth" / c).exists()]
            + [str(Path(folder).relative_to("TextMouth")) for folder in outermost])


def inside(folder, outer):
    """Whether the folder `folder` is inside the folder `outer` (and is not `outer` itself)."""
    return folder.startswith(outer + "/")


def compiled_folders(src, module, platform):
    """The folders of `module` that `platform` compiles: its first, which names it and always stays (so a missing one is
    SwiftPM's error, as it was before a module could have more than one folder), and each other one that the copy `src`
    has and that is not inside a folder named for the other platform (TextMouth/Platform/iOS/Parsers is the iPhone's)."""
    build = "ios" if platform == "ios" else "mac"
    return [folder for index, folder in enumerate(module.folders)
            if index == 0 or (check_layers.in_build(folder + "/", build) and (src / folder).is_dir())]


def module_layout(src, module, platform):
    """(the path of `module`'s target, the folders it compiles under that path): its one compiled folder as the path
    with no `sources:` list, as before a module could have more than one, or their common parent with each folder in
    it. SwiftPM lets the app's target, whose path is TextMouth, leave those folders out while the module takes them."""
    folders = compiled_folders(src, module, platform)
    if len(folders) == 1:
        return folders[0], []
    path = os.path.commonpath(folders)
    return path, [os.path.relpath(folder, path) for folder in folders]


# What the app's target links of the vendored code and the packages, in its order, each as the package names it; the
# tests and the modules link it too.
LINKED_CODE = ['"LAME"', '"ObjCExceptionCatcher"', '"ZIPFoundation"', '"SwiftSoup"', '"cmark-gfm"', '"cmark-gfm-extensions"']


def dependency_lines(items):
    """The lines of a target's `dependencies:` list for `items`, each already as the package names it."""
    return "".join(f"\n                {item}," for item in items)


def module_excludes(src, module, modules, platform):
    """What `module`'s target leaves out of its folders (compiled_folders), relative to its path (module_layout): each
    folder in them named for the other platform (a module's own macOS/ or iOS/, team.md), and each folder of another
    module inside them, with what is in that."""
    other = "macOS" if platform == "ios" else "iOS"
    path, _sources = module_layout(src, module, platform)
    left_out = []
    for folder in compiled_folders(src, module, platform):
        inner = [inner_folder for other_module in modules if other_module != module
                 for inner_folder in other_module.folders if inside(inner_folder, folder)]
        platform_folders = sorted(str(found.relative_to(src)) for found in (src / folder).rglob(other) if found.is_dir())
        kept = [found for found in platform_folders if not any(found == i or inside(found, i) for i in inner)]
        left_out += kept + inner
    return [os.path.relpath(folder, path) for folder in left_out]


def quoted_list(items):
    """`items` as the inside of a Swift array literal of strings: "a", "b"."""
    return ", ".join(f'"{item}"' for item in items)


# The libraries' guard against printing by reflection (research/SWIFT-REFLECTION-LIBRARIES-2026-12-05.md, "A guard"):
# each library's Debug build makes a deprecated interpolation an error (project.yml's TextMouthModuleLibrary template,
# OTHER_SWIFT_FLAGS), and the probe's debug build compiles each library's ReflectionPrintGuard.swift (`#if DEBUG`), so an
# interpolation of a value with no description of its own fails here as it does in Xcode.
MODULE_GUARD_FLAGS = '"-Werror", "DeprecatedDeclaration"'


def module_target(src, module, modules, platform, include_flags):
    """The package's target for `module`: its folders (module_layout, less module_excludes), compiled with the app's
    flags, on the modules of every lower line of the layering's conf and on what the app links (LINKED_CODE)."""
    below = [f'"{other.name}"' for other in modules if other.level < module.level]
    path, sources = module_layout(src, module, platform)
    folders = " + ".join(compiled_folders(src, module, platform))
    exclude = quoted_list(module_excludes(src, module, modules, platform))
    # A module of several folders lists them under its path; one of a single folder is all of its path.
    listed = f"\n            sources: [{quoted_list(sources)}]," if sources else ""
    return f"""
        // {module.name}, the module of {folders} (FR76), on the modules below it in the layering.
        .target(
            name: "{module.name}",
            dependencies: [{dependency_lines(below + LINKED_CODE)}
            ],
            path: "{path}",
            exclude: [{exclude}],{listed}
            swiftSettings: [.unsafeFlags([{include_flags}, "-continue-building-after-errors", {MODULE_GUARD_FLAGS}])]
        ),"""


def platform_test_flags(platform):
    """The compiler flags that let a test target find XCTest on `platform`: the platform's own Developer folder holds
    XCTest, which SwiftPM adds by itself only for the host's platform. Empty for the Mac."""
    if platform != "ios":
        return []
    folder = run(["xcrun", "--sdk", "iphoneos", "--show-sdk-platform-path"]).stdout.strip()
    return ["-F", f"{folder}/Developer/Library/Frameworks", "-I", f"{folder}/Developer/usr/lib"]


# The empty folder each of the iPhone's braille C targets names as its public headers (see write_package).
NO_PUBLIC_HEADERS = "no-public-headers"
# The name of the iPhone package's C target that builds the braille library (see write_package): any name but the
# library's own module's, TextMouthBrailleLibrary, which SwiftPM's module of the target's name would clash with.
BRAILLE_LIBRARY_TARGET = "TextMouthBrailleC"

# The iPhone app links TextMouth's FFmpeg session (FMT54; project.yml's FFmpeg_iOS), whose C needs FFmpeg's own
# build, which only Xcode's FFmpeg_iOS target makes (Scripts/vendor/ffmpeg/build.py). So the iPhone's package links a
# stand-in for it instead: this C file, written into the copy, which includes the session's real header, so that
# each function is compiled against its declaration, and defines each one to fail at once. Nothing ever runs it:
# the type-check links an executable and runs nothing. test_typecheck.py checks that every function the header
# declares is here, so a new one is caught here rather than as a link error; the real session is compiled and
# linked by every iPhone build on GitHub.
FFMPEG_SESSION_STUB_TARGET = "TextMouthFFmpegSessionStub"
FFMPEG_SESSION_STUB_FOLDER = "TextMouthFFmpeg/typecheck-stub"
FFMPEG_SESSION_STUB = """\
/* Written by Scripts/ios/typecheck.py into its copy of the sources: a stand-in for TextMouth's FFmpeg session
   (TextMouthFFmpeg/Session/session.c), so that the iPhone's type-check links without FFmpeg's build. Every
   function fails at once, and nothing ever calls them: the type-check runs nothing. */
#include <stddef.h>
#include "TextMouthFFmpegProtocol.h"
#include "TextMouthFFmpegSession.h"

int tmff_session_prepare(void) { return 0; }

int tmff_session_cpu_features(void) { return 0; }

void tmff_set_allocation_cap(size_t bytes) { (void)bytes; }

int tmff_open_regular_file(const char *path) {
    (void)path;
    return -1;
}

tmff_session *tmff_session_open(int descriptor, const char *demuxer, tmff_session_mode mode, int *status) {
    return tmff_session_open_checked(descriptor, demuxer, mode, NULL, NULL, status);
}

tmff_session *tmff_session_open_checked(int descriptor, const char *demuxer, tmff_session_mode mode,
                                        tmff_stop_check check, void *context, int *status) {
    (void)descriptor;
    (void)demuxer;
    (void)mode;
    (void)check;
    (void)context;
    *status = TMFF_EXIT_USAGE;
    return NULL;
}

void tmff_session_set_stop_check(tmff_session *session, tmff_stop_check check, void *context) {
    (void)session;
    (void)check;
    (void)context;
}

int tmff_session_next(tmff_session *session, const unsigned char **bytes, size_t *length) {
    (void)session;
    *bytes = NULL;
    *length = 0;
    return TMFF_EXIT_USAGE;
}

void tmff_session_stop(tmff_session *session) { (void)session; }

void tmff_session_close(tmff_session *session) { (void)session; }

#ifdef DEBUG
int tmff_session_formcheck(char *out, size_t capacity) {
    if (capacity > 0) {
        out[0] = '\\0';
    }
    return TMFF_EXIT_USAGE;
}
#endif
"""


def write_package(src, pkgs, platform, ios_target, tests=False, skipped_tests=(), modules=()):
    """Writes the probe's Package.swift into `src`; with `tests` (see test_kind), it also
    holds the test target. `skipped_tests` are files of the test target's folder (paths inside it) that the
    package leaves out: the census builds again without the files that did not compile. `modules` (module_targets)
    are targets of their own, which the app and the tests depend on; without them the package is as it always was."""
    kind = test_kind(tests)
    target, _listed_folder, _project_target = test_names(kind or "mac")
    # Non-Swift files the Mac's folder holds are left out (only those that exist, so SwiftPM does not warn), with the skipped files.
    left_out = [name for name in ("Info.plist", "performance-baselines.json", "performance-substitutions.json")
                if (src / target / name).exists()] + list(skipped_tests)
    skipped = ", ".join(f'"{name}"' for name in left_out)
    extra_flags = platform_test_flags(platform) if kind else []
    if kind == "census":
        # One compiler job for the whole test module reports the errors of every file at once: in the default batches a
        # failing batch stopped the others, so a build named one file in a hundred.
        extra_flags += ["-whole-module-optimization"]
    flags = "".join(f', "{flag}"' for flag in extra_flags)
    excludes = quoted_list(excluded_folders(src, platform, modules))
    # The modules' names, as a dependencies list's lines: the app and every test target depend on them all.
    module_names = dependency_lines(f'"{module.name}"' for module in modules)
    # The braille helper's protocol and the FFmpeg helper's stream are header-only modules, found by their maps,
    # and so is the braille library's interface, whose map is in the folder named after its module there
    # (TextMouthBraille/include/TextMouthBrailleLibrary).
    # The system bzip2's module (Vendor/CBZip2/include), which the interface-text pack's reader imports, is found by its
    # map too.
    include_flags = (f'"-I", "{src / "Vendor" / "CBZip2" / "include"}", '
                     f'"-I", "{src / "TextMouthBraille" / "include"}", '
                     f'"-I", "{src / "TextMouthFFmpeg" / "include"}"')
    # The iPhone app links liblouis and TextMouth's braille translation, which its BrailleTranslator calls in its own
    # process (DR34; project.yml's liblouis_iOS and TextMouthBrailleLibrary_iOS); the Mac app links neither, since
    # its braille helper runs them. Neither target has public headers: each names an empty folder of the copy as
    # its public headers, since SwiftPM refuses a folder that is not there. SwiftPM still makes each a module of the
    # target's name, so the library's target is named BRAILLE_LIBRARY_TARGET, never TextMouthBrailleLibrary, the module
    # the app finds the library's interface by.
    # The FFmpeg session's stand-in (FFMPEG_SESSION_STUB) is the iPhone's too, with the same empty public headers.
    braille_dependencies = (f'\n                "liblouis",\n                "{BRAILLE_LIBRARY_TARGET}",'
                            f'\n                "{FFMPEG_SESSION_STUB_TARGET}",') if platform == "ios" else ""
    if platform == "ios":
        for target_folder in ("Vendor/liblouis", "TextMouthBraille", FFMPEG_SESSION_STUB_FOLDER):
            (src / target_folder / NO_PUBLIC_HEADERS).mkdir(parents=True, exist_ok=True)
        (src / FFMPEG_SESSION_STUB_FOLDER / "session_stub.c").write_text(FFMPEG_SESSION_STUB)
    braille_targets = f"""
        // liblouis, as project.yml's LiblouisLibrary template builds it.
        .target(
            name: "liblouis",
            path: "Vendor/liblouis",
            exclude: ["liblouis/liblouis.h.in", "tables"],
            sources: ["liblouis"],
            publicHeadersPath: "{NO_PUBLIC_HEADERS}",
            cSettings: [
                .define("LIBLOUIS_FOR_TEXTMOUTH", to: "1"),
                .headerSearchPath("."),
                .headerSearchPath("include"),
                .headerSearchPath("liblouis"),
                .unsafeFlags(["-w", "-Os"]),
            ]
        ),
        // TextMouth's braille translation, as project.yml's TextMouthBrailleLibrary_iOS target builds it.
        .target(
            name: "{BRAILLE_LIBRARY_TARGET}",
            dependencies: ["liblouis"],
            path: "TextMouthBraille",
            exclude: ["main.c", "include"],
            sources: ["TextMouthBrailleLibrary.c"],
            publicHeadersPath: "{NO_PUBLIC_HEADERS}",
            cSettings: [.unsafeFlags(["-isystem", "{src / "Vendor" / "liblouis" / "include"}", "-Os"])]
        ),
        // A stand-in for TextMouth's FFmpeg session (FMT54), which project.yml's FFmpeg_iOS builds with FFmpeg:
        // each function of its real header, failing at once (typecheck.py's FFMPEG_SESSION_STUB).
        .target(
            name: "{FFMPEG_SESSION_STUB_TARGET}",
            path: "{FFMPEG_SESSION_STUB_FOLDER}",
            sources: ["session_stub.c"],
            publicHeadersPath: "{NO_PUBLIC_HEADERS}",
            cSettings: [.unsafeFlags(["-I", "{src / "TextMouthFFmpeg" / "include"}", "-Os"])]
        ),""" if platform == "ios" else ""
    test_target = f"""
        // The tests of the platform: compiled, never run.
        .testTarget(
            name: "{target}",
            dependencies: [{dependency_lines(['"TextMouth"', *LINKED_CODE])}{module_names}
            ],
            path: "{target}",
            exclude: [{skipped}],
            swiftSettings: [.unsafeFlags([{include_flags}, "-continue-building-after-errors"{flags}])]
        ),""" if kind else ""
    # The Mac's host-free tests (TL43) link the modules and nothing of the app, as their bundle does. Only the Mac's
    # tests hold them, and only once their folder is in the copy (prepare_sources).
    module_test_target = f"""
        // The Mac's host-free tests: compiled, never run. They import the modules, never the app.
        .testTarget(
            name: "{MODULE_TEST_TARGET}",
            dependencies: [{dependency_lines(LINKED_CODE)}{module_names}
            ],
            path: "{MODULE_TEST_TARGET}",
            swiftSettings: [.unsafeFlags([{include_flags}, "-continue-building-after-errors"{flags}])]
        ),""" if MODULE_TEST_TARGET in test_targets(kind, src) else ""
    # The iPhone's interface tests drive the app from another process, so they link nothing of it: XCTest alone, found as the
    # unit tests find it. Only the iPhone's test kind holds them.
    ui_test_target = f"""
        // The iPhone's interface tests (XCUITest): compiled, never run.
        .testTarget(
            name: "{IOS_UI_TEST_TARGET}",
            path: "{IOS_UI_TEST_TARGET}",
            swiftSettings: [.unsafeFlags(["-continue-building-after-errors"{flags}])]
        ),""" if kind == "ios" else ""
    (src / "Package.swift").write_text(f"""// swift-tools-version: 6.0
// Written by Scripts/ios/typecheck.py: builds a copy of TextMouth's app sources
// for {platform}. Never run.
import PackageDescription

let package = Package(
    name: "TextMouthTypecheck",
    platforms: [.iOS("{ios_target}"), .macOS(.v14)],
    dependencies: [
        .package(path: "{pkgs / 'ZIPFoundation'}"),
    ],
    targets: [
        // LAME's encoder, as project.yml's LAME target builds it.
        .target(
            name: "LAME",
            path: "Vendor/lame",
            sources: ["libmp3lame"],
            publicHeadersPath: "include",
            cSettings: [
                .define("HAVE_CONFIG_H", to: "1"),
                .headerSearchPath("."),
                .headerSearchPath("libmp3lame"),
                .unsafeFlags(["-w", "-Os"]),
            ]
        ),
        // SwiftSoup, vendored (Vendor/SwiftSoup), as project.yml's SwiftSoup
        // target builds it: one module, its warnings hidden, with the
        // vendored SwiftReadability compiled inside it (FR67).
        .target(
            name: "SwiftSoup",
            path: "Vendor",
            sources: ["SwiftSoup/Sources", "SwiftReadability/Sources"],
            swiftSettings: [.unsafeFlags(["-suppress-warnings"])]
        ),
        // cmark-gfm and its extensions, vendored (Vendor/swift-cmark), as project.yml's CMarkGFM target builds
        // them: each target's headers are its include folder, whose module map names the Clang module
        // (cmark_gfm, cmark_gfm_extensions) that MarkdownTree imports.
        .target(
            name: "cmark-gfm",
            path: "Vendor/swift-cmark/src",
            publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-w", "-Os"])]
        ),
        .target(
            name: "cmark-gfm-extensions",
            dependencies: ["cmark-gfm"],
            path: "Vendor/swift-cmark/extensions",
            publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-w", "-Os"])]
        ),
        // The Objective-C exception catcher.
        .target(
            name: "ObjCExceptionCatcher",
            path: "Vendor/ObjCExceptionCatcher",
            publicHeadersPath: "include",
            cSettings: [.unsafeFlags(["-fobjc-arc"])]
        ),{braille_targets}{"".join(module_target(src, module, modules, platform, include_flags) for module in modules)}
        // The app's sources, as one executable target so that its @main
        // compiles; the braille protocol's header module is found by its map.
        .executableTarget(
            name: "TextMouth",
            dependencies: [{dependency_lines(LINKED_CODE[:2])}{braille_dependencies}{dependency_lines(LINKED_CODE[2:])}{module_names}
            ],
            path: "TextMouth",
            exclude: [{excludes}],
            swiftSettings: [.unsafeFlags([{include_flags}, "-continue-building-after-errors"])]
        ),{test_target}{module_test_target}{ui_test_target}
    ],
    swiftLanguageModes: [.v6]
)
""")


# What a Mac check's summary says above the warnings it lists. make check fails on any Swift warning in the Mac app and
# its tests, and so does the build train (TL56), which compile what the Mac checks compile; neither reads the iPhone
# build's warnings, so the iPhone's checks do not say it.
MAC_WARNINGS_FAIL = ("Any Swift warning fails make check and the build train (TL56), so fix each one; warnings.txt "
                     "lists them all.")


def summarize(log_text, src, header, out, tests=False, origins=None, builds=1, platform="ios"):
    """Writes errors.txt and summary.md into `out` from the build's log, and
    returns (summary text, error count, link failed, build succeeded: every build finished, with no compile error and no
    link failure). A log whose builds are marked (marked_log) is read build by build: each must have finished in its own
    text, and the summary says which of them failed to link or stopped. `origins`
    maps a listed test file's place in the copy (inside the test target's folder)
    to its repository path, which the diagnostics are shown under. `builds` is how many builds the log holds (one per test
    target): each must have finished for the run to succeed. `platform` is the check's ("ios" or "macos"): a Mac check
    that lists a warning says MAC_WARNINGS_FAIL above it."""
    origins = origins or {}
    log_text = readable_log(log_text)
    errors, warnings, package_problems = set(), set(), 0
    for line in log_text.splitlines():
        match = DIAGNOSTIC.match(line)
        # A stale module can also have a source location. Report it with its build, outside the app's error counts.
        if not match or (match.group(4) == "error" and runner_module_cache.cache_failure(line)):
            continue
        path = Path(match.group(1))
        try:
            relative = str(path.resolve().relative_to(src.resolve()))
        except ValueError:
            # Outside the copy: one of the packages.
            if match.group(4) == "error":
                package_problems += 1
            continue
        if relative in origins:
            relative = origins[relative]
        elif relative.startswith(LISTED_TESTS_FOLDER + "/"):
            relative = f"{LISTED_TESTS_ORIGIN}/{relative[len(LISTED_TESTS_FOLDER) + 1:]}"
        if not relative.startswith(WARNED_FOLDERS):
            # The vendored C code builds with its warnings hidden; only its
            # errors would matter, and they count as the app's.
            if match.group(4) == "warning":
                continue
        entry = (relative, int(match.group(2)), int(match.group(3)), match.group(5))
        (errors if match.group(4) == "error" else warnings).add(entry)
    named = split_builds(log_text)
    # A log without marks is one text for all of its `builds`, which must then hold a line of success for each of them.
    links = [BuildLink(name, text, builds if len(named) == 1 else 1) for name, text in named]
    link_failed = any(link.state == "failed" for link in links)
    # Each build must have finished on its own (TL52): on Xcode 27.2's SwiftPM every build ends "Build complete!", so one
    # build's line says nothing of another's, and a build that stopped on an error not recognized here (two files of
    # one name in a target) would otherwise pass beside one that finished. A build that failed to link has not succeeded,
    # whatever else its log says.
    succeeded = all(link.finished and not link.cache_error for link in links) and not errors and not link_failed
    ordered = sorted(errors)
    per_file = {}
    for entry in ordered:
        per_file[entry[0]] = per_file.get(entry[0], 0) + 1
    kinds = {}
    for entry in ordered:
        kind = QUOTED.sub("'X'", entry[3])
        kinds[kind] = kinds.get(kind, 0) + 1

    out.mkdir(parents=True, exist_ok=True)
    (out / "errors.txt").write_text("".join(f"{f}:{l}:{c}: error: {m}\n" for f, l, c, m in ordered))
    (out / "warnings.txt").write_text("".join(f"{f}:{l}:{c}: warning: {m}\n" for f, l, c, m in sorted(warnings)))
    lines = [header, "",
             f"- Result: {'BUILD SUCCEEDED' if succeeded else 'FAILED'}",
             f"- Errors in the app{' and its tests' if tests else ''}: **{len(ordered)}** in **{len(per_file)}** files",
             f"- Warnings in the app{' and its tests' if tests else ''}: {len(warnings)}",
             f"- Errors inside the Swift packages: {package_problems}",
             f"- Link: {link_overview(links)}",
             ""]
    # One line for each build the run made (the hosted bundle and the host-free one on the Mac, the iPhone's two bundles).
    lines += ["## Builds", "", *[f"- {link.name}: {link.describe()}" for link in links], ""]
    for link in links:
        if link.cache_error:
            lines += [f"### Module cache error in {link.name}", "", f"    {link.cache_error}", ""]
    if link_failed:
        lines += ["## Linker", "", *[line for link in links if link.state == "failed" for line in link.failure_lines()]]
    if per_file:
        lines += ["## Errors by file", "", *[f"- {f}: {n}" for f, n in sorted(per_file.items(), key=lambda i: (-i[1], i[0]))], ""]
        lines += ["## Kinds of error", "", *[f"- {n}: {k}" for k, n in sorted(kinds.items(), key=lambda i: -i[1])[:25]], ""]
    if warnings:
        gates = [MAC_WARNINGS_FAIL, ""] if platform == "macos" else []
        lines += ["## Warnings", "", *gates, *[f"- {f}:{l}: {m}" for f, l, c, m in sorted(warnings)[:40]], ""]
    # Each build that stopped with no error recognized shows its own last lines, which say why it failed the run.
    if unrecognized := [link for link in links if link.state == "unknown"]:
        lines += ["## The last lines of each build that did not finish (no error was recognized)", "",
                  *[line for link in unrecognized for line in link.last_lines()]]
    summary = "\n".join(lines)
    (out / "summary.md").write_text(summary + "\n")
    return summary, len(ordered), link_failed, succeeded


# The most builds a tests census makes: each leaves out the files that did not compile in the one before, until a build is clean.
MAX_CENSUS_ROUNDS = 12
# How many distinct messages a census keeps for a file that does not compile.
MESSAGES_KEPT = 6
# A file that fails by more messages than this of its own counts as one that cannot run on the iPhone (fewer: could, with work).
FEW_MESSAGES = 5
# A name the compiler could not find, in a message.
CANNOT_FIND = re.compile(r"cannot find (?:type )?'([^']+)' in scope")
# A declaration, to learn which names a folder of the app declares.
DECLARATION = re.compile(r"\b(?:class|struct|enum|protocol|actor|typealias|func|var|let|case)\s+([A-Za-z_]\w*)")


def errors_by_test_file(log_text, src, target):
    """The build's errors that are in the test target's files, as {path inside the target's folder: [messages]}, each file's
    messages in order and without repeats; and how many errors there are in other files (the app's own, which make a
    census meaningless). A listed file is named by its copied name, in the folder of the files listed by path."""
    found, elsewhere = {}, 0
    for line in build_errors(readable_log(log_text).splitlines()):
        # A missing or stale module is no reason to exclude a test file and start another census round.
        if runner_module_cache.cache_failure(line):
            elsewhere += 1
            continue
        match = DIAGNOSTIC.match(line)
        if not match or match.group(4) != "error":
            continue
        try:
            relative = str(Path(match.group(1)).resolve().relative_to((src / target).resolve()))
        except ValueError:
            elsewhere += 1
            continue
        messages = found.setdefault(relative, [])
        if match.group(5) not in messages:
            messages.append(match.group(5))
    return found, elsewhere


def names_declared_in_file(path):
    """The names declared (types, functions, variables, cases) in one Swift file, as a set."""
    return set(DECLARATION.findall(Path(path).read_text(encoding="utf-8", errors="replace")))


def names_declared_in(folder):
    """The names declared in the Swift files under `folder`, as a set."""
    names = set()
    for path in sorted(Path(folder).rglob("*.swift")):
        names |= names_declared_in_file(path)
    return names


def reason_for(round_number, messages, mac_names, skipped_names):
    """Why a test file did not compile for the iPhone, in a few words, from its messages and the round it first failed in:
    a file of round 1 fails by itself (AppKit, a type only the Mac's app has, or something else); a file of a later round
    fails because a file left out before it declared what it uses. `mac_names` are the names declared under
    TextMouth/Platform/macOS, `skipped_names` {a name: the file that declares it} for the files left out earlier."""
    missing = [CANNOT_FIND.search(m).group(1) for m in messages if CANNOT_FIND.search(m)]
    if messages and messages[0].startswith("no such module"):
        return "imports a module iOS lacks: " + ", ".join(re.findall(r"'([^']+)'", " ".join(messages))[:3])
    mac_only = [name for name in missing if name in mac_names or (name.startswith("NS") and name not in ("NSObject", "NSString"))]
    if mac_only:
        return "a Mac-only type (" + ", ".join(sorted(set(mac_only))[:3]) + ")"
    helpers = sorted({skipped_names[name] for name in missing if name in skipped_names})
    if helpers:
        return "needs " + ", ".join(helpers[:3]) + (", ..." if len(helpers) > 3 else "") + ", which does not compile"
    if round_number > 1:
        return "depends on a file left out earlier: " + messages[0][:80]
    return "other: " + messages[0][:100]


# An import line of a Swift file: its attributes, an optional kind (`import struct Foo.Bar`), and the module's dotted name.
IMPORT = re.compile(r"^[ \t]*(?:@\w+(?:\([^)]*\))?\s+)*import\s+(?:(?:struct|class|enum|func|typealias|protocol|var|let)\s+)?([A-Za-z_][\w.]*)", re.M)
# Modules every test file may import that are not the SDK's: the compiler is not asked about these.
KNOWN_MODULES = {"XCTest", "Testing", "TextMouth", "ZIPFoundation", "SwiftSoup", "cmark_gfm", "cmark_gfm_extensions", "LAME", "ObjCExceptionCatcher", "UIKit"}


def unavailable_imports(src, sdk, ios_target, say, own_modules=()):
    """The test files that import a module the iPhone SDK lacks, as {file inside the target's folder: [modules]}. One
    missing module stops the compiler before it type-checks any other file, so the census finds them first, by asking the
    compiler about each distinct module once (a one-line file, `import Module`, type-checked for the iPhone). TextMouth's
    own modules (`own_modules`, module_targets) are the package's targets, so they are known too."""
    known = KNOWN_MODULES | {module.name for module in own_modules}
    by_file = {}
    for path in sorted((src / TEST_TARGET).rglob("*.swift")):
        modules = {m for m in IMPORT.findall(path.read_text(encoding="utf-8", errors="replace")) if m.split(".")[0] not in known}
        if modules:
            by_file[str(path.relative_to(src / TEST_TARGET))] = modules
    missing = set()
    probe = src.parent / "import-probe.swift"
    for module in sorted(set().union(*by_file.values()) if by_file else ()):
        probe.write_text(f"import {module}\n")
        answer = subprocess.run(["swiftc", "-typecheck", "-sdk", sdk, "-target", f"arm64-apple-ios{ios_target}", str(probe)],
                                capture_output=True, text=True, timeout=120)
        if answer.returncode != 0:
            missing.add(module)
    say(f"modules the iPhone SDK lacks: {', '.join(sorted(missing)) or 'none'}")
    return {name: sorted(modules & missing) for name, modules in by_file.items() if modules & missing}


def census_rows(result, src):
    """One row for each runnable class of the Mac's hosted tests: (name, its testkit record, status, reason), where status is
    "runs" (its file compiles for the iPhone and names nothing that makes sound), "could" (with more work: its file fails by
    FEW_MESSAGES or fewer of its own, depends on a file that does not compile, or names something that makes sound) or
    "cannot" (its file fails by more messages of its own), and reason says why for the last two."""
    classes = testkit.hosted_test_classes(src)
    skipped = result["skipped"]
    mac_names = names_declared_in(src / "TextMouth" / "Platform" / "macOS")
    declared_in_skipped = {}
    for relative in skipped:
        for name in names_declared_in_file(src / TEST_TARGET / relative):
            declared_in_skipped.setdefault(name, relative)
    importers = set((src / APPKIT_IMPORTERS).read_text().split())
    rows = []
    for name, info in sorted(classes.items()):
        if not info.runnable:
            continue
        relative = info.path.split("/", 1)[1]
        if relative in importers and relative not in skipped:
            # It compiles once AppKit is read as UIKit: only its import needs a guard.
            rows.append((name, info, "could", "imports AppKit, and nothing else of it fails (guard the import)"))
            continue
        if relative in skipped:
            record = skipped[relative]
            reason = reason_for(record["round"], record["messages"], mac_names, declared_in_skipped)
            if relative in importers:
                reason = "imports AppKit; " + reason
            few = record["round"] > 1 or len(record["messages"]) <= FEW_MESSAGES
            rows.append((name, info, "could" if few else "cannot", reason))
            continue
        found = ios_ui_tests.sound_in_source(
            (src / TEST_TARGET / relative).read_text(encoding="utf-8", errors="replace"), Path(relative).name
        )
        rows.append((name, info, "could" if found else "runs", f"names something that makes sound: {found}" if found else ""))
    return rows


def census_report(result, src):
    """The tests census as Markdown, from `result` (see run_census) and the copy `src` of the sources it compiled: which of the
    Mac's hosted test classes compile for the iPhone and name nothing that makes sound, which could with more work, and which
    cannot, counted by area of Scripts/test/areas.conf, with each class's reason."""
    classes = testkit.hosted_test_classes(src)
    areas = testkit.parse_areas(src / testkit.AREAS_CONF)
    areas_of = {}
    for area in areas:
        for name in area.classes:
            areas_of.setdefault(name, []).append(area.name)
    rows = census_rows(result, src)
    totals = {key: [0, 0] for key in ("runs", "could", "cannot")}
    by_area = {}
    for name, info, status, _reason in rows:
        totals[status][0] += 1
        totals[status][1] += info.test_count
        for area in areas_of.get(name, ["(no area)"]):
            cell = by_area.setdefault(area, {key: [0, 0] for key in totals})
            cell[status][0] += 1
            cell[status][1] += info.test_count
    lines = [f"# The tests census: the Mac's hosted tests, compiled for the iPhone ({result['commit']})", "",
             f"{len(rows)} runnable classes with {sum(info.test_count for _, info, _, _ in rows)} tests, of {len(classes)} classes in "
             f"TextMouthProductionTests. {len(result['listed'])} more files, listed by path in project.yml (the legacy "
             f"scenario files), are compiled with them and not counted here.", "",
             "A class **runs** when its file compiles for the iPhone and names nothing that makes sound. It **could** with more "
             f"work when its file fails by {FEW_MESSAGES} messages or fewer of its own (fence a test, fake a service), depends on a "
             "file that does not compile, or names something that makes sound (a reviewed exception may be possible). It "
             f"**cannot** when its file fails by more than {FEW_MESSAGES} messages of its own.", "",
             f"Builds: {len(result['rounds'])} (each leaves out the files that failed in the one before); "
             f"the last one {'succeeded' if result['ok'] else 'FAILED'}.", "",
             "| Status | Classes | Tests |", "| --- | ---: | ---: |"]
    for key, label in (("runs", "Runs on the iPhone"), ("could", "Could, with more work"), ("cannot", "Cannot")):
        lines.append(f"| {label} | {totals[key][0]} | {totals[key][1]} |")
    lines += ["", "## By area (classes / tests)", "", "| Area | Runs | Could | Cannot |", "| --- | ---: | ---: | ---: |"]
    for area in [a.name for a in areas] + ["(no area)"]:
        if area in by_area:
            cell = by_area[area]
            lines.append(f"| {area} | {cell['runs'][0]} / {cell['runs'][1]} | {cell['could'][0]} / {cell['could'][1]} | "
                         f"{cell['cannot'][0]} / {cell['cannot'][1]} |")
    lines += ["", "## Reasons", ""]
    reasons = {}
    for name, info, status, reason in rows:
        if reason:
            # The reason without its detail in parentheses or after a colon, so that like reasons are counted together.
            key = re.split(r" \(|: ", reason)[0] if reason.startswith(("a Mac-only", "depends", "other", "names something", "imports AppKit", "imports a module")) else "needs a file that does not compile"
            cell = reasons.setdefault(key, [0, 0])
            cell[0] += 1
            cell[1] += info.test_count
    for key, (count, tests) in sorted(reasons.items(), key=lambda item: -item[1][0]):
        lines.append(f"- {key}: {count} classes, {tests} tests")
    lines += ["", "## Every class that does not run", "", "| Class | Tests | Status | Why | File |", "| --- | ---: | --- | --- | --- |"]
    for name, info, status, reason in rows:
        if status != "runs":
            lines.append(f"| {name} | {info.test_count} | {status} | {reason.replace('|', '/')} | {info.path.split('/', 1)[1]} |")
    return "\n".join(lines) + "\n"


def run_census(build, src, say, out=None, unavailable=None):
    """Builds the Mac's whole test target for the iPhone again and again, each time without the files that failed in the
    build before, until one build is clean (at most MAX_CENSUS_ROUNDS). `build(skipped)` writes the package without the
    `skipped` files of the target's folder, builds, and returns the build's log. Returns {"rounds": [{file: messages}],
    "skipped": {file: {"round": n, "messages": [...]}}, "compiles": [files], "listed": [files listed by path], "ok":
    whether the last build was clean, "log": the last log}."""
    everything = sorted(str(path.relative_to(src / TEST_TARGET)) for path in (src / TEST_TARGET).rglob("*.swift"))
    # Files that import a module the iPhone lacks are left out before the first build, which would stop at the first of them.
    skipped = {name: {"round": 1, "messages": [f"no such module '{m}' on iOS" for m in modules]}
               for name, modules in (unavailable or {}).items()}
    rounds, log_text, ok = [], "", False
    for number in range(1, MAX_CENSUS_ROUNDS + 1):
        say(f"census build {number}: {len(everything) - len(skipped)} of {len(everything)} test files")
        log_text = build(sorted(skipped))
        if out is not None:
            (out / f"build-round-{number}.log").write_text(log_text)
        found, elsewhere = errors_by_test_file(log_text, src, TEST_TARGET)
        rounds.append({name: messages[:MESSAGES_KEPT] for name, messages in found.items()})
        if elsewhere or not found:
            # Errors in the app itself make the counts meaningless; no error at all means the build is clean (or stopped
            # for a reason the log shows).
            ok = not elsewhere and bool(FINISHED_BUILD.search(log_text))
            break
        for name, messages in found.items():
            skipped[name] = {"round": number, "messages": messages[:MESSAGES_KEPT]}
    listed = sorted(name for name in everything if name.startswith("_ListedInProjectYml/"))
    compiles = [name for name in everything if name not in skipped]
    return {"rounds": rounds, "skipped": skipped, "compiles": compiles, "listed": listed, "ok": ok, "log": log_text}


class BuildStopped(Exception):
    """A build was stopped to protect the Mac; the message says why."""


def build_once(command, cwd):
    """Runs one `swift build` under the resource guard; returns (its log text, the reason it was stopped or None)."""
    # The log goes to a file, not a pipe, since the guard polls instead of reading.
    with tempfile.TemporaryFile("w+") as log:
        _status, reason = resource_guard.run_guarded(
            command, say=say_error, cwd=cwd, stdout=log,
            stderr=subprocess.STDOUT, text=True, env={**os.environ, "SWIFTCI_USE_LOCAL_DEPS": "1"})
        log.seek(0)
        return log.read(), reason


def say_error(text):
    """Prints `text` as this script's own line on stderr (what a person waiting for it reads)."""
    print(f"typecheck: {text}", file=sys.stderr, flush=True)


# The names of this script's work folders, matched whole: the platform alone (the strict check, the census, and every mode's
# packages), or with the mode that has a folder of its own: "-tests", "-tests-census", or "-strings" (the folders the
# --emit-strings mode of November 18, 2026 left, d800e9a02). Anything else under build/typecheck (results/ above all, or a
# person's "ios-backup") is not the script's to remove.
WORK_FOLDER = re.compile(r"(ios|macos)(-tests|-tests-census|-strings)?")
# The file a run keeps in each work folder it uses, while it uses it: {"pid": the run's process ID}.
IN_USE = ".in-use"
# A work folder is renamed to this prefix, its name, and the remover's process ID before it is deleted, so that a removal cut
# short (the run killed as it frees disk) leaves nothing under the folder's own name: a later run would take what is left for
# a warm folder, and its copy of a package is trusted by its git revision alone (prepare_packages). A folder left with this
# prefix goes first the next time the disk is short.
REMOVING = ".removing-"


@contextlib.contextmanager
def in_use(folders):
    """Marks each of `folders` as used by this process for the `with` block (see IN_USE), so that a
    holder waiting for disk (free_work_folders) leaves it alone. A mark whose process has ended
    protects nothing, so a killed run never keeps a folder for good."""
    marks = [folder / IN_USE for folder in dict.fromkeys(folders)]
    for mark in marks:
        mark.parent.mkdir(parents=True, exist_ok=True)
        mark.write_text(json.dumps({"pid": os.getpid()}))
    try:
        yield
    finally:
        for mark in marks:
            mark.unlink(missing_ok=True)


def folder_in_use(folder):
    """Whether a running process has marked `folder` as in use (see in_use)."""
    try:
        return heavy_lock.process_runs(json.loads((folder / IN_USE).read_text())["pid"])
    except (OSError, ValueError, KeyError, TypeError):
        return False  # No mark, or one that cannot be read: nobody is using it.


def tree_bytes(folder):
    """The bytes `folder` takes on disk (its files' allocated blocks; links are not followed)."""
    total = 0
    for here, _folders, names in os.walk(folder):
        for name in names:
            try:
                total += os.lstat(os.path.join(here, name)).st_blocks * 512
            except OSError:
                pass  # Gone since it was listed.
    return total


def remove_whole(folder):
    """Deletes `folder`, first renamed beside itself (one atomic step) to REMOVING, its name, and this process's ID unless it
    has that prefix already, so that no run ever finds part of it under its own name. Raises OSError when a step fails."""
    if not folder.name.startswith(REMOVING):
        folder = folder.rename(folder.with_name(f"{REMOVING}{folder.name}-{os.getpid()}"))
    shutil.rmtree(folder)


def work_folders(work_root):
    """This script's work folders directly under `work_root`, in no order: those its modes name (WORK_FOLDER) and what a
    removal cut short left (REMOVING). Never results/, a file, or a link (a link named like a work folder may reach
    anything); an empty list when `work_root` cannot be read. What free_work_folders may remove and disk_advice names."""
    try:
        return [p for p in work_root.iterdir() if p.is_dir() and not p.is_symlink()
                and (WORK_FOLDER.fullmatch(p.name) or p.name.startswith(REMOVING))]
    except OSError:
        return []


def free_work_folders(platform, enough, say, work_root=None, needed=()):
    """Removes this script's work folders that no run is using, until `enough()` says the disk is
    enough; returns the folders removed, as (name, bytes freed) pairs (empty when nothing was removed).

    TL67: on December 12, 2026 a type-check holding the heavy-work lock waited 23 minutes for free
    disk inside the lock, and nothing frees disk while it waits. No other run uses a folder now (each
    touches its folders only after the lock and the disk wait; in_use marks the one that does without
    the lock), so they can go: what a removal cut short left first (REMOVING), then the other platform's,
    then `platform`'s own, and last the folders named in `needed` (those the caller is about to use, which it
    would then build again from nothing), a folder at a time, stopping as soon as the disk is enough. Only
    those folders directly under `work_root` are removed (remove_whole): never results/, never a file or a
    link. `say` is told what was removed and how much that freed."""
    folders = work_folders(WORK_ROOT if work_root is None else work_root)
    # What a removal cut short left goes first; a work folder is named for its platform ("ios", "macos-tests"), and the
    # other platform's go next; the caller's own `needed` folders go last.
    folders.sort(key=lambda p: (not p.name.startswith(REMOVING), p.name in needed, p.name.split("-")[0] == platform, p.name))
    removed = []
    for folder in folders:
        if enough():
            break
        if folder_in_use(folder):
            continue
        size = tree_bytes(folder)
        try:
            remove_whole(folder)
        except OSError as error:
            say(f"could not remove its work folder {folder.name}: {error}")
            continue
        removed.append((folder.name, size))
        say(f"the disk is short while it holds the lock: removed its unused work folder {folder.name} "
            f"({size / resource_guard.GIB:.1f} GB freed)")
    return removed


def disk_advice(work_root=None, now=None):
    """What to tell a person whose disk is short: the work folders of this script that could be
    removed (work_folders: never results/, nor a folder of the person's own), or None when the disk
    is fine. It only names them; it removes nothing."""
    work_root = WORK_ROOT if work_root is None else work_root
    now = resource_guard.readings() if now is None else now
    if not any("disk" in line for line in resource_guard.shortfalls(now, resource_guard.start_limits())):
        return None
    folders = sorted(p.name for p in work_folders(work_root))
    if not folders:
        return "the disk is short, and typecheck has no work folders of its own to remove"
    return (f"the disk is short; typecheck's own work folders in {work_root} can be removed to free room "
            f"(results/ is the one to keep): {', '.join(folders)}")


def main(argv):
    """Parses the command line, then copies, builds, and summarizes."""
    parser = argparse.ArgumentParser(prog="typecheck.py", description=__doc__.splitlines()[0])
    parser.add_argument("--platform", choices=["ios", "macos"], default="ios")
    parser.add_argument("--census", action="store_true", help="read import AppKit as import UIKit (iOS only)")
    parser.add_argument("--tests", action="store_true",
                        help="also compile the test target of the platform: the Mac's hosted tests (macOS), or the iPhone's unit "
                             "tests with the Mac test files they share (iOS)")
    parser.add_argument("--tests-census", action="store_true",
                        help="compile every file of the Mac's hosted tests for the iPhone, leaving out those that fail until a build "
                             "is clean, and write census.md (iOS only)")
    # The tree to check: a commit (the default, HEAD) or the working tree, never both.
    tree_choice = parser.add_mutually_exclusive_group()
    tree_choice.add_argument("--ref", default="HEAD", help="the commit to check (committed work only)")
    tree_choice.add_argument("--worktree", action="store_true",
                             help="check the working tree's tracked and new files instead of a commit (uncommitted work too)")
    parser.add_argument("--agent", default=os.environ.get("BBS_AGENT", "someone"), help="who runs it, for the lock and the results' folder")
    # Three hours, as run_locked.py waits: since November 8, 2026 heavy jobs run strictly one
    # after the other, with an hourly train first in line, so a wait of an hour could run out.
    parser.add_argument("--wait", type=float, default=180, help="minutes to wait for the heavy-work lock")
    parser.add_argument("--jobs", type=int, default=2)
    parser.add_argument("--ios-target", default="26.0")
    parser.add_argument("--no-lock", action="store_true", help="for a caller that already holds the lock (the build train)")
    parser.add_argument("--quiet", action="store_true", help="print only the summary")
    args = parser.parse_args(argv)
    if args.census and args.platform != "ios":
        parser.error("--census is for --platform ios")
    if args.tests_census and (args.platform != "ios" or args.census or args.tests):
        parser.error("--tests-census is for --platform ios, without --census or --tests")
    if args.tests and args.census:
        parser.error("--tests cannot be combined with --census")
    # What the test set is: the Mac's hosted target on the Mac, the iPhone's unit target on the iPhone, or the Mac's whole
    # target on the iPhone (the census).
    tests = "census" if args.tests_census else (("ios" if args.platform == "ios" else True) if args.tests else False)

    def say(text):
        if not args.quiet:
            print(f"typecheck: {text}", flush=True)

    repo = checkout_root()
    # `tree` says where the files come from (a commit's short name, or WORKTREE); `commit` names the run: the commit's
    # short name, or HEAD's with "-wt" for the working tree (whose files may differ from it).
    tree = WORKTREE
    try:
        commit = run(["git", "-C", str(repo), "rev-parse", "--short", "HEAD" if args.worktree else args.ref]).stdout.strip()
        if args.worktree:
            commit += "-wt"
        else:
            tree = commit
        pins = pinned_packages(repo, tree)
    except (subprocess.CalledProcessError, OSError) as error:
        print(f"typecheck: cannot read {'the working tree' if args.worktree else args.ref}: "
              f"{getattr(error, 'stderr', None) or error}", file=sys.stderr)
        return 2
    mode = ("census" if args.census else "tests-census" if args.tests_census else "tests" if args.tests
            else "strict")
    # The packages are shared by every mode of a platform; each mode builds in a folder of its own (the strict check keeps
    # the plain one, so that a test run, which recompiles more, never undoes its incremental build).
    pkgs = WORK_ROOT / args.platform / "pkgs"
    work = WORK_ROOT / (f"{args.platform}-{mode}" if tests else args.platform)
    stamp = datetime.datetime.now().strftime("%m%d-%H%M%S")
    out = RESULTS / f"{re.sub(r'[^A-Za-z0-9_-]', '_', args.agent)}-{args.platform}-{mode}-{commit}-{stamp}"

    def waiting(owner):
        say(f"waiting for the heavy-work lock, held by {owner.get('name', '?') if owner else '?'} "
            f"since {owner.get('since', '?') if owner else '?'}; "
            f"{heavy_lock.describe_wait(owner) if owner else 'next in line'}")

    def make_room(enough):
        """Frees disk while this run holds the lock and waits for it (TL67): the folders this run uses go last."""
        return bool(free_work_folders(args.platform, enough, say_error, needed={work.name, pkgs.parent.name}))

    taken = True
    if not args.no_lock:
        taken = heavy_lock.acquire(f"typecheck {args.agent} {args.platform}", args.wait * 60, waiting, make_room=make_room)
        if not taken:
            why = heavy_lock.REFUSAL or f"the heavy-work lock stayed busy for {args.wait:g} minutes"
            print(f"typecheck: {why}; try again later", file=sys.stderr)
            if advice := disk_advice():
                print(f"typecheck: {advice}", file=sys.stderr)
            return 3
    if args.no_lock and (advice := disk_advice()):
        # A caller holding the lock itself (the train) skipped the start guard, so look here.
        print(f"typecheck: {advice}", file=sys.stderr)
    # The folders this run uses are marked from here, so that a holder waiting for disk never removes them.
    marks = contextlib.ExitStack()
    try:
        marks.enter_context(in_use((work, pkgs.parent)))
        say(f"{args.platform} {mode} check of {commit} from {repo}")
        prepare_packages(pkgs, pins, say)
        src = work / "src"
        rewritten = prepare_sources(repo, tree, src, args.census, tests)
        # The modules project.yml builds for this platform, each a target of the package (none before they exist).
        modules = module_targets(repo, tree, args.platform)
        if modules:
            say(f"modules: {', '.join(module.name for module in modules)}")
        sdk = run(["xcrun", "--sdk", "iphoneos" if args.platform == "ios" else "macosx", "--show-sdk-path"]).stdout.strip()
        scratch = work / "spm"
        # No index: nothing reads it here, it takes 270 MB for the two apps, and a census fails with it (one whole-module
        # job: "index output filenames do not match input source files").
        command = ["swift", "build", "--sdk", sdk, "-j", str(args.jobs), "--scratch-path", str(scratch), "--disable-index-store"]
        if args.platform == "ios":
            command += ["--triple", f"arm64-apple-ios{args.ios_target}"]
        # One build command for each test target (see test_targets), or the one plain build.
        commands = [command]
        if tests:
            # Each test target is a `swift build --target` of its own, never --build-tests, which cannot be combined with
            # --target and whose synthesized test-runner module stopped on "unexpected input file: .../plugins/testing"
            # with the toolchain of November 9, 2026. On Xcode 27.2's SwiftPM (its Swift Build system) a target's build
            # compiles it and the app it needs and links its test bundle (the "<target>-product" step), so a bundle that
            # does not link fails its build (TL52). The iPhone's two bundles are two builds, one after the other, so that
            # an error in the first does not hide the second's.
            commands = [command + ["--target", name] for name in test_targets(test_kind(tests), src)]

        retries = []

        def build(skipped=()):
            """Writes the package (without the `skipped` test files), builds each target, and returns the logs' text, joined."""
            write_package(src, pkgs, args.platform, args.ios_target, tests, skipped, modules)
            say("building (about two minutes for the app alone)")
            logs = []
            for one in commands:
                # The shared scratch folder can hold a module built from another ref's header.
                # Retry just this target under the same lock. Only its final log counts, including in a census.
                for attempt in range(2):
                    log, reason = build_once(one, src)
                    if reason:
                        raise BuildStopped(reason)
                    if attempt or not (failure := cache_retry_reason(log)):
                        break
                    note = f"Retried {build_name(one)} once after a module cache failure ({failure})."
                    say(note)
                    retries.append(note)
                    runner_module_cache.empty_module_caches(scratch, say_error, swiftpm=True)
                logs.append(marked_log(one, log))
            return "\n".join(logs)

        out.mkdir(parents=True, exist_ok=True)
        if args.tests_census:
            unavailable = unavailable_imports(src, sdk, args.ios_target, say, modules)
            result = run_census(build, src, say, out, unavailable)
            log_text = result.pop("log")
            result["commit"] = commit
            (out / "census.json").write_text(json.dumps(result, indent=1, sort_keys=True) + "\n")
            (out / "census.md").write_text(census_report(result, src))
            say(f"the census is in {out}/census.md")
        else:
            log_text = build()
        (out / "build.log").write_text(log_text)
        header = (f"# {args.platform} {mode} check of {commit} ({args.agent}, {stamp})"
                  + (f"\n\nThe census read {rewritten} AppKit imports as UIKit." if args.census else ""))
        if retries:
            header += "\n\n" + "\n".join(f"- {note}" for note in retries)
        origins = {}
        if tests:
            origins = {f"{listed_folder}/{Path(path).name}": path
                       for _target, listed_folder, listed in test_folders(repo, tree, test_kind(tests)) for path in listed}
        summary, count, _link_failed, succeeded = summarize(log_text, src, header, out, bool(tests), origins, len(commands),
                                                            args.platform)
    except BuildStopped:
        # The reason was already printed; the partial build is not summarized.
        return resource_guard.STOPPED_EXIT_CODE
    finally:
        marks.close()
        if taken and not args.no_lock:
            heavy_lock.release()
    print(summary)
    print(f"\nWritten: {out}/summary.md, errors.txt, warnings.txt, build.log")
    return 0 if succeeded else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
