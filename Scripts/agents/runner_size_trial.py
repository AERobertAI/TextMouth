"""runner_size_trial.py: tries a branch's size savings on GitHub's runners, beside the commit they are to improve.

A request sent by hand with "size_trial": {"base": "<full commit>"} makes the test jobs of the workflow build and measure
apps instead of running tests: run-on-runner.py hands such a request to `run`, whatever else it says. The branch is the
commit that was pushed; the base is fetched and checked out beside it when PLANS has a build of it, and each is built by its
own scripts and project.
The request needs as many "shards" as PLANS has jobs, since each job makes its own part of the builds, "ios": false, which
keeps the workflow's iPhone jobs out, and "cold": true, since a build restored from a cache measures no time.

Each build says, on lines that begin with SIZETRIAL (in the job's log, and in run.log, which the Mac downloads):
  - how long it took, and what `/usr/bin/time -l` said of it;
  - the peak memory of its compilers and its linker, one by one, and of all of them together. `time` cannot see those:
    Xcode's build service starts them, not xcodebuild. So a watcher asks macOS for each process's own peak;
  - what the build's log shows of the settings under trial: the compilations that carried each flag, and each strip;
  - the app's size as Scripts/ios/app-size.py measures it, and the parts of the executable the savings act on;
  - for an iPhone app, the bytes of the Mac's own screens in it (Scripts/ios/mac_only_screens.py).
A Mac app and an app for the simulator are then launched, each with a library of its own.

**It never passes.** A job of this kind runs no test, so its verdict is FAILED, with a reason that says whether every step
finished. That also keeps its files: the workflow uploads build/remote/result.xcresult for a job that failed, so the link
maps and the build logs, compressed, go into a folder of that name (KEPT_FOLDER). Its artifact is
test-build-result-bundle-N, kept for three days.

It does nothing anywhere but on a GitHub Actions runner: its full builds link with full link-time optimization, which
once froze a Mac with 8 GB, and it launches the app.

Python 3 standard library only, and importing it leaves no __pycache__ folder.
"""
import collections
import ctypes
import gzip
import importlib.util
import json
import os
import plistlib
import re
import shlex
import shutil
import subprocess
import sys
import threading
import time
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
AGENTS = Path(__file__).resolve().parent
sys.path.insert(0, str(AGENTS.parent))
import size_settings  # noqa: E402  (what every Release build passes; the path above must be set first)
sys.path.insert(0, str(AGENTS))
import mac_size  # noqa: E402  (the Mac build's command and where it leaves its files; the path above must be set first)
import runner_audio_probe as common  # noqa: E402  (the probes' shared command runner, `run`)
import runner_settings  # noqa: E402  (the one check that a step runs on a GitHub runner)

ROOT = AGENTS.parents[1]
# The request key, and the form of the commit it names.
REQUEST_KEY = "size_trial"
FULL_COMMIT = re.compile(r"[0-9a-f]{40}")
# What every line of the report begins with.
PREFIX = "SIZETRIAL "
# The folder of the job's output that the workflow uploads when the job fails (see the module's docstring).
KEPT_FOLDER = "result.xcresult"
# Where the base is checked out and the builds go, under the repository's ignored build folder.
WORK = Path("build") / "size-trial"

# The two trees. A build of the base with the base's own scripts is what the branch is compared with.
BASE, BRANCH = "base", "branch"
# What a build makes: the iPhone app for a device, the Mac app as it ships, or the iPhone app for the simulator.
IPHONE, MAC, SIMULATOR = "iPhone", "Mac", "simulator"
# The compiler flags under trial in the light profile (Scripts/size_settings.py).
ONE_UNIT = "-enable-single-module-llvm-emission"
RECORDS = "-conditional-runtime-records"
INTERNALIZE = "-internalize-at-link"

# One build: its `name` in the report, the `tree` it builds, `makes`, the size `profile`, and `flags`, the frontend flags
# it passes in place of the profile's own (None: the profile's own).
Build = collections.namedtuple("Build", "name tree makes profile flags")

# Each job's builds, in order: what the branch bench/size-settings still has open. A job is one runner, and two runners
# need not be equally fast, so builds whose times are to be compared go in one job.
# Runs 51460745053 and 51471168600 of December 23, 2026 measured the rest, which isn't built again: the light iPhone app
# with and without the flags (Scripts/size_settings.py has the numbers), the base's full iPhone app (25,698,857 bytes), and
# the full Mac app of the base (22,126,616) and of the branch (21,810,354), whose launch was good in run 51484727769. Three
# runs in a row found no runner for the simulator's job, so what is left goes in one job, the launch first.
PLANS = {
    1: [Build("simulator-branch", BRANCH, SIMULATOR, "light", None),
        Build("full-branch", BRANCH, IPHONE, "full", None)],
}

# The longest one build may take, in minutes, and the least that must be left of the job's time to begin one. A light
# iPhone build is expected to take about 10 minutes, and a full Mac build took 20 to 29 (mac_size.py).
BUILD_MINUTES = 45
LEAST_MINUTES = 8
# What the job keeps of its time to write its results, in minutes.
CLOSING_MINUTES = 2
# How long a launched app must stay up, in seconds, and how long a helper gets to end by itself.
STAY_UP_SECONDS = 30
HELPER_SECONDS = 10
# How long the simulator may take over one command, in seconds. A new simulator is busy in its first minutes: in run
# 51491403858, right after the app was installed, it hadn't said where the app's folder is after 60.
SIMULATOR_SECONDS = 300
# How many of a build's largest compilers the report names, and how much of a failed build's log it shows.
LARGEST_NAMED = 4
ERRORS_SHOWN = 15
# The Mac app's helper tools, in Contents/MacOS beside the app's executable.
HELPERS = ("TextMouthBraille", "TextMouthFFmpeg")


def asked(request):
    """Whether `request` asks for the trial: its key holds an object. Whether the object is any good is `base_of`'s to
    say, so that a mistyped request fails with a reason and never runs tests in its place."""
    return isinstance(request, dict) and isinstance(request.get(REQUEST_KEY), dict)


def base_of(request):
    """The commit the request names as the base. Raises ValueError unless it is a whole commit identifier, which a
    runner's shallow checkout can fetch and which cannot be read as an option."""
    base = request[REQUEST_KEY].get("base")
    if not isinstance(base, str) or not FULL_COMMIT.fullmatch(base):
        raise ValueError(f'"{REQUEST_KEY}" needs "base", a commit\'s 40 characters, not {base!r}')
    return base


# ---------------------------------------------------------------------------
# The memory of a build's processes.
# ---------------------------------------------------------------------------

# proc_pid_rusage's flavor that has a process's peak (RUSAGE_INFO_V4 in <sys/resource.h>), and where two of its numbers
# are, counted in 64-bit words, of which its UUID takes the first two: ri_phys_footprint, the memory a process is charged
# with now, and ri_lifetime_max_phys_footprint, the most it ever was.
RUSAGE_FLAVOR = 4
RUSAGE_WORDS = 64
FOOTPRINT_WORD = 9
PEAK_WORD = 30
# The programs a build consists of, by the name of their executable.
BUILD_PROGRAMS = frozenset({"xcodebuild", "SWBBuildService", "XCBBuildService", "swift-driver", "swiftc", "swift-frontend",
                            "clang", "clang++", "ld", "libtool", "dsymutil", "strip"})
# How often the watcher looks, in seconds. A process's peak is its own record, so a look a second misses only what a
# process gained in its last second, and a process that lived for less.
LOOK_SECONDS = 1.0
SWAP_USED = re.compile(r"used = ([\d.]+)M")


def footprints(pid, library=None):
    """`(now, peak)`, the bytes of memory the process `pid` is charged with, or None when it is gone or not ours to ask."""
    library = library or ctypes.CDLL("/usr/lib/libproc.dylib")
    words = (ctypes.c_uint64 * RUSAGE_WORDS)()
    if library.proc_pid_rusage(pid, RUSAGE_FLAVOR, ctypes.byref(words)) != 0:
        return None
    return words[FOOTPRINT_WORD], words[PEAK_WORD]


def build_processes():
    """`{pid: program}` of the running processes that belong to a build (BUILD_PROGRAMS)."""
    _, listed = common.run(["ps", "-axo", "pid=,comm="])
    found = {}
    for line in listed.splitlines():
        pid, _, path = line.strip().partition(" ")
        program = os.path.basename(path.strip())
        if pid.isdigit() and program in BUILD_PROGRAMS:
            found[int(pid)] = program
    return found


def label_of(program, arguments):
    """What a process works on, for the report: a compiler's module (`-module-name`), a linker's output (`-o`), or only
    the program's name."""
    option = {"swift-frontend": "-module-name", "ld": "-o"}.get(program)
    if option in arguments[:-1]:
        return f"{program} of {os.path.basename(arguments[arguments.index(option) + 1])}"
    return program


def arguments_of(pid):
    """The arguments of the process `pid`, those in its response file (`@path`) included, or none when it is gone."""
    _, line = common.run(["ps", "-ww", "-o", "args=", "-p", str(pid)])
    arguments = line.split()
    for argument in [each for each in arguments if each.startswith("@")]:
        try:
            arguments += shlex.split(Path(argument[1:]).read_text(encoding="utf-8", errors="replace"))
        except (OSError, ValueError):
            continue
    return arguments


class MemoryWatch(threading.Thread):
    """Watches a build's processes until `finish`: `peaks`, {pid: (label, the process's peak)}; `together`, the most they
    were charged with at one look, and `largest_then`, the label of the largest of them at that look; `swap`, the most
    swap in use, in megabytes."""

    def __init__(self, processes=build_processes, ask=footprints, arguments=arguments_of):
        super().__init__(daemon=True)
        self.processes, self.ask, self.arguments = processes, ask, arguments
        self.peaks, self.together, self.largest_then, self.swap = {}, 0, "", 0.0
        self.finished = threading.Event()

    def look(self):
        """One look at every process of the build."""
        now = {}
        for pid, program in self.processes().items():
            found = self.ask(pid)
            if found is None:
                continue
            label = self.peaks[pid][0] if pid in self.peaks else label_of(program, self.arguments(pid))
            self.peaks[pid] = (label, found[1])
            now[pid] = found[0]
        if now and sum(now.values()) > self.together:
            self.together = sum(now.values())
            self.largest_then = self.peaks[max(now, key=now.get)][0]
        used = SWAP_USED.search(common.run(["sysctl", "-n", "vm.swapusage"])[1])
        self.swap = max(self.swap, float(used.group(1)) if used else 0.0)

    def run(self):
        """Looks every LOOK_SECONDS until `finish`. A look that fails is one look less, and never the build's end."""
        while not self.finished.wait(LOOK_SECONDS):
            try:
                self.look()
            except (OSError, ValueError) as error:
                print(f"memory watch: {error}", flush=True)

    def finish(self):
        """Ends the watch, and waits for the look in progress."""
        self.finished.set()
        self.join(timeout=30)

    def lines(self):
        """The report: the processes together, the linkers, and the largest compilers."""
        largest = sorted(self.peaks.values(), key=lambda peak: -peak[1])
        links = [peak for peak in largest if peak[0].startswith("ld")]
        others = [peak for peak in largest if not peak[0].startswith("ld")][:LARGEST_NAMED]
        lines = [f"memory, all the build's processes together: {megabytes(self.together)} at the most, the largest then "
                 f"{self.largest_then or 'none'}; swap in use reached {self.swap:,.0f} MB."]
        return lines + [f"memory, {label}: {megabytes(peak)} at the most." for label, peak in links[:2] + others]


def megabytes(count):
    """`count` bytes as decimal megabytes, "1,234 MB"."""
    return f"{count / 1_000_000:,.0f} MB"


# ---------------------------------------------------------------------------
# What a build is, and what its log and its app show.
# ---------------------------------------------------------------------------

# A tree's own Scripts/ios/app-size.py says how its iPhone app is built. It is asked in a process of its own, since two
# trees' modules of one name cannot both be loaded here. Its arguments: the script, the derived data, and the profile.
COMMAND_PROGRAM = """
import importlib.util, json, sys
spec = importlib.util.spec_from_file_location("app_size", sys.argv[1])
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)
print(json.dumps(module.build_command(sys.argv[2], profile=sys.argv[3])))
"""
# The build setting that carries the frontend flags.
FLAGS_SETTING = "OTHER_SWIFT_FLAGS="


def with_flags(command, flags):
    """`command` with `flags` as its only frontend flags, less the optimizer's steps that every Release build leaves
    out; as it is when `flags` is None."""
    if flags is None:
        return command
    return [word for word in command if not word.startswith(FLAGS_SETTING)] + [size_settings.swift_flags(flags)]


def command_for(build, tree, derived):
    """The argv that makes `build` in the checkout `tree`, with its products in `derived` (the Mac's go where the
    Makefile puts them)."""
    if build.makes == MAC:
        return mac_size.build_command()
    result = subprocess.run([sys.executable, "-I", "-B", "-c", COMMAND_PROGRAM, str(tree / "Scripts/ios/app-size.py"),
                             str(derived), build.profile], cwd=tree, capture_output=True, text=True, check=True)
    command = with_flags(json.loads(result.stdout), build.flags)
    # The simulator's app is the device's in everything but the SDK, the strip included.
    return [word if word != "iphoneos" else "iphonesimulator" for word in command] if build.makes == SIMULATOR else command


def products_of(build, tree, derived):
    """`(app, link map or None, xcodebuild's log or None)`: where `build` leaves them. The log is None for an iPhone
    build, whose own output it is."""
    if build.makes == MAC:
        return tree / mac_size.APP, tree / mac_size.LINK_MAP, tree / mac_size.XCODEBUILD_LOG
    platform = "Release-iphonesimulator" if build.makes == SIMULATOR else "Release-iphoneos"
    maps = sorted(derived.glob(f"Build/Intermediates.noindex/*/{platform}/TextMouthiOS.build/*LinkMap-normal-arm64.txt"))
    return derived / "Build" / "Products" / platform / "TextMouth.app", maps[0] if maps else None, None


# A module's compilation in xcodebuild's log, a strip, and an app's signature.
COMPILATION = re.compile(r"^\s+builtin-SwiftDriver -- \S*swiftc .*?-module-name (\S+)(.*)$", re.M)
STRIP = re.compile(r"^\s+\S*/strip (.*)$", re.M)
SIGNATURE = re.compile(r"^\s+/usr/bin/codesign --force .*/(\S+)$", re.M)


def log_lines(text):
    """What xcodebuild's log `text` shows of the settings under trial: how many compilations carried each flag, how many
    threads they asked for, and each strip and each signature, in the order they ran."""
    compilations = COMPILATION.findall(text)
    lines = [f"log: {len(compilations)} Swift compilations; " + "; ".join(
        f"{sum(flag in rest for _, rest in compilations)} with {flag}" for flag in (ONE_UNIT, RECORDS, INTERNALIZE))
        + "; -num-threads " + (", ".join(sorted(set(re.findall(r"-num-threads (\d+)", text)))) or "not given") + "."]
    steps = [(found.start(), "strip " + " ".join(os.path.basename(word) if "/" in word else word
                                                 for word in found.group(1).split())) for found in STRIP.finditer(text)]
    steps += [(found.start(), f"codesign {found.group(1)}") for found in SIGNATURE.finditer(text)]
    return lines + [f"log: strips and signatures, in order: {', '.join(step for _, step in sorted(steps)) or 'none'}."]


# One section or segment in what `size -m` prints: "\tSection __text: 123", "\tSection (__TEXT, __text): 123", or
# "Segment __LINKEDIT: 123".
SIZE_LINE = re.compile(r"^\s*(Section|Segment) \(?(?:\w+, )?(\w+)\)?: (\d+)", re.M)
SYMBOL_TABLE = re.compile(r"\bnsyms (\d+)\n.*?\bstrsize (\d+)", re.S)
# The sections of Swift's reflection metadata, which SwiftSoup's build leaves out now.
REFLECTION = ("__swift5_fieldmd", "__swift5_reflstr")


def executable_lines(executable):
    """The parts of the executable that the savings act on: its code, its Swift metadata, and its symbol table."""
    parts = collections.Counter()
    for kind, name, size in SIZE_LINE.findall(common.run(["xcrun", "size", "-m", str(executable)])[1]):
        # The app has one section of each of these names; __LINKEDIT, which has no sections, is a segment.
        if kind == "Section" or name == "__LINKEDIT":
            parts[name] += int(size)
    swift = sum(size for name, size in parts.items() if name.startswith("__swift5_"))
    table = SYMBOL_TABLE.search(common.run(["xcrun", "otool", "-l", str(executable)])[1])
    symbols = f"{int(table.group(1)):,} symbols and {int(table.group(2)):,} bytes of names" if table else "no symbol table"
    return [f"executable: {os.path.getsize(executable):,} bytes; __text {parts['__text']:,}; __cstring "
            f"{parts['__cstring']:,}; __const {parts['__const']:,}; __eh_frame and __unwind_info "
            f"{parts['__eh_frame'] + parts['__unwind_info']:,}; Swift metadata sections {swift:,}, reflection "
            f"{sum(parts[name] for name in REFLECTION):,} of them; __LINKEDIT {parts['__LINKEDIT']:,}; {symbols}."]


def plist_line(app, makes):
    """The size and the form of the app's Info.plist."""
    path = app / "Contents" / "Info.plist" if makes == MAC else app / "Info.plist"
    data = path.read_bytes()
    form = "binary" if data.startswith(b"bplist") else "XML"
    return f"Info.plist: {len(data):,} bytes, {form}, version {plistlib.loads(data).get('CFBundleShortVersionString')}."


def load(name, path):
    """The Python script at `path`, whose name has hyphens, as the module `name`."""
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


# ---------------------------------------------------------------------------
# Launching what was built.
# ---------------------------------------------------------------------------

# Where macOS writes a crash report, of the simulator's apps too.
CRASH_REPORTS = Path("Library") / "Logs" / "DiagnosticReports"
# Where the Mac app writes its own logs while it cannot use its library's folder (TextMouthPaths.logDestination).
MAC_LOGS = Path("Library") / "Logs" / "TextMouth"
# The files a library is known by: its index, and the identity marker the app gives a library that has none as it opens it
# (LibraryIdentity.fileName, LibraryViewModel.recordLibraryIdentity). And the mark in the name of the copy it keeps of an
# index it could not read (PackageFileNames.unreadableCopyMarker).
INDEX = "library.json"
IDENTITY = "library-identity.json"
UNREADABLE_MARK = ".unreadable-"
# An empty library on its first save (Library.encode, Library.IndexNumber.added, ReadingList.encode).
EMPTY_LIBRARY = {"books": [], "folders": [], "folderSortSettings": {}, "indexNumber": 1,
                 "readingList": {"bookIDs": [], "continuation": "playBookBelow", "removesFinished": False, "skipsFinished": True}}
# How many of the paths an app added a launch that is not good names.
ADDED_NAMED = 12


def crash_reports(since):
    """The crash reports of TextMouth and its helpers written after `since` (seconds since 1970)."""
    folder = Path.home() / CRASH_REPORTS
    return sorted(path for path in folder.glob("TextMouth*") if path.stat().st_mtime >= since) if folder.is_dir() else []


def stayed_up(alive, seconds=STAY_UP_SECONDS, pause=time.sleep):
    """How many seconds a launched app stayed up, asked each second with `alive`: `seconds` when it never ended."""
    for passed in range(seconds):
        if not alive():
            return passed
        pause(1)
    return seconds


def launch_verdict(name, seconds, added, reports):
    """`(good, the report's line)` of a launch. It is good when the app stayed up the whole time, opened its library, and
    left no crash report. `added`, the paths the app added to its folder, says whether it opened the library: it then gave
    it an identity marker, and kept no copy of an index it could not read. An app that stays up without its library, as it
    does when the library is missing, showed only the window that says so."""
    names = [path.rpartition("/")[2] for path in added]
    opened = IDENTITY in names and not any(UNREADABLE_MARK in each for each in names)
    good = seconds >= STAY_UP_SECONDS and opened and not reports
    line = (f"launch of {name}: {'GOOD' if good else 'NOT GOOD'}, up for {seconds} of {STAY_UP_SECONDS} seconds, its library "
            f"{'opened' if opened else 'NOT opened'}, {len(added)} files and folders added, "
            f"{len(reports)} crash reports{': ' + ', '.join(path.name for path in reports) if reports else ''}.")
    return good, line if good else f"{line} Added: {', '.join(added[:ADDED_NAMED]) or 'nothing'}."


def paths_in(folder):
    """The files and folders in `folder`, at any depth, as paths relative to it."""
    return {path.relative_to(folder).as_posix() for path in Path(folder).rglob("*")}


def make_library(data):
    """Makes the folder `data`, with an empty library in it. A chosen data folder without a library is, to the app, a
    library that is missing: it says so in its window, and writes nothing (DataDirectoryAvailability.swift)."""
    data.mkdir(parents=True)
    (data / INDEX).write_text(json.dumps(EMPTY_LIBRARY, sort_keys=True, separators=(",", ":")), encoding="utf-8")


def launch_mac(app, name, folder):
    """Launches the Mac app at `app` with a library of its own in `folder`, the way the preference that moves the library is
    read from a command line, and returns launch_verdict's pair. The library stays in `folder` with the logs in it, and so
    do the logs the app writes elsewhere while it cannot use its library."""
    data = folder / f"{name}-data"
    make_library(data)
    before = paths_in(data)
    began = time.time()
    with open(folder / f"{name}-launch.log", "wb") as log:
        process = subprocess.Popen([str(app / "Contents" / "MacOS" / "TextMouth"), "-textMouthDataDirectory", str(data)],
                                   stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT)
        seconds = stayed_up(lambda: process.poll() is None)
        added = sorted(paths_in(data) - before)
        process.terminate()
        try:
            process.wait(timeout=HELPER_SECONDS)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
    if (Path.home() / MAC_LOGS).is_dir():
        shutil.copytree(Path.home() / MAC_LOGS, folder / f"{name}-logs", dirs_exist_ok=True)
    return launch_verdict(name, seconds, added, crash_reports(began))


def helper_lines(app):
    """How each helper of the Mac app at `app` runs: its size, that its signature holds, and how it ends when nothing is
    asked of it. The base's lines are what the branch's are read against."""
    lines = []
    for name in HELPERS:
        path = app / "Contents" / "MacOS" / name
        signed, _ = common.run(["codesign", "--verify", "--strict", str(path)])
        try:
            ended = subprocess.run([str(path)], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=HELPER_SECONDS)
            said = (ended.stdout + ended.stderr).strip().split("\n")[0][:120]
            how = f"ended with status {ended.returncode} and said {said!r}"
        except subprocess.TimeoutExpired:
            how = f"was still waiting after {HELPER_SECONDS} seconds"
        except OSError as error:
            how = f"did not start: {error}"
        lines.append(f"helper {name}: {path.stat().st_size:,} bytes; signature {'holds' if signed == 0 else 'DOES NOT HOLD'}; "
                     f"with no input it {how}.")
    signed, said = common.run(["codesign", "--verify", "--deep", "--strict", str(app)])
    return lines + [f"the app's own signature {'holds' if signed == 0 else 'DOES NOT HOLD: ' + said[:200]}."]


def launch_in_simulator(app, name, folder):
    """Installs and launches the app at `app` in an iPhone simulator, and returns launch_verdict's pair. The simulator is
    the interface tests' (run-ios-ui-tests.py readies it), and its apps are processes of this Mac, which `ps` sees. The app
    makes its own library, at its first launch, in the container the simulator gave it. A simulator that doesn't answer is a
    launch that isn't good, with the reason, so that the job goes on to its next build."""
    interface = load("run_ios_ui_tests", AGENTS / "run-ios-ui-tests.py")
    try:
        return watch_in_simulator(interface, app, name, folder)
    except interface.SimulatorFailure as failure:
        return False, f"launch of {name}: NOT GOOD, the simulator failed: {failure}"


def watch_in_simulator(interface, app, name, folder):
    """launch_in_simulator's work, with `interface`, the interface tests' module; raises its SimulatorFailure."""
    bundle = plistlib.loads((app / "Info.plist").read_bytes())["CFBundleIdentifier"]
    with open(folder / f"{name}-simulator.log", "w", encoding="utf-8") as log:
        udid, _ = interface.ready_simulator(log)
    installed = interface.simctl("install", udid, str(app), timeout=SIMULATOR_SECONDS)
    held = interface.simctl("get_app_container", udid, bundle, "data", timeout=SIMULATOR_SECONDS)
    container = held.stdout.strip()
    # What the simulator put there itself is not the app's.
    before = paths_in(container) if container else set()
    began = time.time()
    launched = interface.simctl("launch", udid, bundle, timeout=SIMULATOR_SECONDS)
    pid = launched.stdout.strip().rpartition(" ")[2]
    if installed.returncode or not container or launched.returncode or not pid.isdigit():
        said = (installed.stderr + held.stderr + launched.stderr + launched.stdout).strip()
        return False, f"launch of {name}: NOT GOOD, it did not start in the simulator: {said[-400:]}"
    seconds = stayed_up(lambda: common.run(["ps", "-p", pid])[0] == 0)
    added = sorted(paths_in(container) - before)
    # By now the launch has its answer: a picture or an end that takes too long changes nothing in it.
    interface.simctl("io", udid, "screenshot", str(folder / f"{name}.png"), tolerate_timeout=True)
    interface.simctl("terminate", udid, bundle, tolerate_timeout=True)
    return launch_verdict(name, seconds, added, crash_reports(began))


# ---------------------------------------------------------------------------
# One job.
# ---------------------------------------------------------------------------

class Trial:
    """One job's part of the trial: its output folder, its log, and what went wrong so far."""

    def __init__(self, base, out, limit_minutes, clock=time.monotonic):
        self.base, self.out, self.clock = base, out, clock
        self.ends = clock() + (limit_minutes - CLOSING_MINUTES) * 60
        self.kept = out / KEPT_FOLDER
        self.work = ROOT / WORK
        self.problems = []
        for folder in (self.kept, self.work):
            folder.mkdir(parents=True, exist_ok=True)

    def say(self, line):
        """Puts `line` in the job's log and in run.log."""
        print(PREFIX + line, flush=True)
        with open(self.out / "run.log", "a", encoding="utf-8") as log:
            log.write(PREFIX + line + "\n")

    def problem(self, line):
        """Says `line`, and keeps it for the verdict's reason."""
        self.problems.append(line)
        self.say("PROBLEM: " + line)

    def minutes_left(self):
        """The minutes left of the job's time."""
        return (self.ends - self.clock()) / 60

    def tree_of(self, build):
        """The checkout that `build` builds. The base's is made at its first use: fetched by its commit, since the
        runner's own checkout holds no history, and with its project generated, as the workflow does for the branch."""
        if build.tree == BRANCH:
            return ROOT
        tree = self.work / BASE
        if not tree.is_dir():
            for command, folder in ((["git", "fetch", "--depth", "1", "origin", self.base], ROOT),
                                    (["git", "worktree", "add", "--detach", str(tree), self.base], ROOT),
                                    (["make", "generate"], tree)):
                subprocess.run(command, cwd=folder, check=True, timeout=600)
        return tree

    def keep(self, path, name):
        """Keeps the file at `path`, compressed, as `name` for the upload."""
        if path and Path(path).is_file():
            with open(path, "rb") as source, gzip.open(self.kept / f"{name}.gz", "wb") as target:
                shutil.copyfileobj(source, target)

    def make(self, build):
        """Builds `build`, reports it, and returns its app, or None when it failed or was never begun."""
        left = self.minutes_left()
        if left < LEAST_MINUTES:
            self.problem(f"{build.name}: not begun, with {left:.0f} minutes left of the job")
            return None
        tree = self.tree_of(build)
        derived = self.work / f"{build.name}-DerivedData"
        command = command_for(build, tree, derived)
        self.say(f"== {build.name}: the {build.makes} app of the {build.tree}, {build.profile} profile, flags "
                 f"{'the profile’s own' if build.flags is None else ' '.join(build.flags) or 'none'}")
        self.say("command: " + shlex.join(command))
        output = self.work / f"{build.name}.log"
        watch = MemoryWatch()
        watch.start()
        began = self.clock()
        status, stopped = mac_size.run_build(["/usr/bin/time", "-l", *command], output, min(BUILD_MINUTES, left), tree)
        minutes = (self.clock() - began) / 60
        watch.finish()
        app, link_map, own_log = products_of(build, tree, derived)
        self.keep(own_log or output, f"{build.name}-xcodebuild.log")
        self.keep(link_map, f"{build.name}-LinkMap.txt")
        text = output.read_text(encoding="utf-8", errors="replace")
        built_log = own_log.read_text(encoding="utf-8", errors="replace") if own_log and own_log.is_file() else text
        if status != 0 or not app.is_dir():
            self.problem(f"{build.name}: the build {'was stopped at its limit' if stopped else f'failed, status {status}'}")
            errors = [line for line in built_log.splitlines() if "error:" in line] or built_log.splitlines()[-ERRORS_SHOWN:]
            for line in errors[:ERRORS_SHOWN]:
                self.say(f"{build.name}: {line.strip()[:400]}")
            return None
        lines = [f"built in {minutes:.1f} minutes."]
        lines += ["time -l: " + line.strip() for line in text.splitlines()[-40:]
                  if line.endswith(("maximum resident set size", "peak memory footprint")) or " real " in line]
        lines += watch.lines() + log_lines(built_log) + self.measured(build, tree, app, link_map)
        for line in lines:
            self.say(f"{build.name}: {line}")
        return app

    def measured(self, build, tree, app, link_map):
        """The lines of the app's size, its executable's parts, and, for an iPhone app, the Mac's screens in it."""
        app_size = load("run_ios_build", AGENTS / "run-ios-build.py").load_app_size()
        name = "Contents/MacOS/TextMouth" if build.makes == MAC else "TextMouth"
        lines = app_size.summary_lines(app_size.measure_app(app, want_ipa=build.makes == IPHONE, link_map=link_map),
                                       label=f"{build.makes} app", profile=build.profile)
        lines += executable_lines(app / name) + [plist_line(app, build.makes)]
        if build.makes == IPHONE and link_map:
            screens = load("mac_only_screens", ROOT / "Scripts" / "ios" / "mac_only_screens.py")
            lines += ["Mac screens: " + line.strip() for line in screens.lines_for(tree, link_map)]
        return lines

    def launch(self, build, app):
        """Launches what `build` made, when it is a build to launch. For the simulator, an app whose launch is not
        good is built once more with the ordinary strip and launched again, which says whether the strip is to blame."""
        if build.makes == MAC:
            for line in helper_lines(app):
                self.say(f"{build.name}: {line}")
            good, line = launch_mac(app, build.name, self.kept)
        elif build.makes == SIMULATOR:
            good, line = launch_in_simulator(app, build.name, self.kept)
        else:
            return
        self.say(line)
        if good:
            return
        self.problem(line)
        if build.makes == SIMULATOR and self.minutes_left() >= LEAST_MINUTES:
            derived = self.work / f"{build.name}-DerivedData"
            command = command_for(build, ROOT, derived) + ["STRIPFLAGS="]
            status, _ = mac_size.run_build(command, self.work / "simulator-again.log", self.minutes_left(), ROOT)
            if status == 0:
                self.say("with the ordinary strip: " + launch_in_simulator(app, f"{build.name}-ordinary", self.kept)[1])

    def step(self, build):
        """Makes `build`, launches it, and clears its products away: a runner's disk does not hold all of them. A step
        that fails for whatever reason is a problem said, and the next one still runs."""
        try:
            app = self.make(build)
            if app:
                self.launch(build, app)
        except (OSError, ValueError, KeyError, RuntimeError, subprocess.SubprocessError) as error:
            self.problem(f"{build.name}: {type(error).__name__}: {str(error)[:300]}")
        # Each path is made here, from this repository's own folder and the build's name.
        for folder in (self.work / f"{build.name}-DerivedData",
                       (self.work / BASE if build.tree == BASE else ROOT) / mac_size.DERIVED_DATA):
            shutil.rmtree(folder, ignore_errors=True)


def write_results(out, request, shard, count, problems, minutes):
    """Writes the files every shard uploads, with the verdict: FAILED, since no test ran, and why."""
    reason = (f"this request builds and measures apps, and runs no test; {len(problems)} of its steps had a problem: "
              + "; ".join(problems) if problems else
              "this request builds and measures apps, and runs no test; every step finished: read the SIZETRIAL lines")
    (out / "request.json").write_text(json.dumps({**request, "shard": f"{shard} of {count}"}, indent=2) + "\n")
    (out / "run-summary.txt").write_text(f"no tests ran\nFAILED: {reason}\n")
    (out / "summary.md").write_text(f"# Size trial\n\n- Verdict: FAILED\n- Reason: {reason}\n- Minutes: {minutes:.1f}\n")


def run(request, shard, count, out, limit_minutes, environment=None):
    """Runs job `shard` of `count` of the trial `request` asks for, with its results in `out`. Returns the job's exit
    status: 1, always (see the module's docstring), or 2 anywhere but on a GitHub runner, where nothing is done."""
    if not runner_settings.on_github_runner(os.environ if environment is None else environment):
        print("runner_size_trial: nothing is built or launched anywhere but on a GitHub runner", file=sys.stderr)
        return 2
    began = time.monotonic()
    try:
        base = base_of(request)
        if count != len(PLANS):
            raise ValueError(f'the trial has {len(PLANS)} jobs, so the request needs "shards": {len(PLANS)}, not {count}')
    except ValueError as error:
        write_results(out, request, shard, count, [str(error)], 0.0)
        return 1
    trial = Trial(base, out, limit_minutes)
    if any(build.makes != MAC for build in PLANS[shard]):
        # The runner's image has the iOS platform; the script says so in seconds, and brings it if one ever has not.
        common.run(["bash", str(AGENTS / "download-ios-platform.sh")], seconds=600)
    for build in PLANS[shard]:
        trial.step(build)
    write_results(out, request, shard, count, trial.problems, (time.monotonic() - began) / 60)
    return 1
