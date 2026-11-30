#!/usr/bin/env python3
"""run-ios-build.py: builds the iPhone app and its UI-test bundle for the iOS Simulator, on a GitHub Actions runner.

The workflow's `ios` job (.github/workflows/tests.yml) calls this once the project is generated. It runs
`xcodebuild build-for-testing` on the scheme TextMouthiOS, which compiles the app (TextMouthiOS) and both of its test
bundles, TextMouthiOSTests and TextMouthiOSUITests, for a generic iOS Simulator destination. It runs no test, signs
nothing (CODE_SIGNING_ALLOWED=NO), and needs the Simulator SDK but no simulator device. It writes three files into the
output folder, which the workflow uploads and the Mac downloads:

  ios-summary.txt   a few lines: "iOS build: PASSED" or "iOS build: FAILED", the error count by file count, the
                    minutes, the reason when the build could not run at all, and a "Retried:" line when the build
                    ran twice (see below)
  ios-errors.txt    each compile or link error on a line of its own, "path:line:col: error: message", with the path
                    relative to the repository root, as the Mac train's iOS census lists its errors (build-train.py
                    reads both files)
  ios.log           xcodebuild's whole output (both tries', when it ran twice)

When the request asks for the app's size ("ios_size": true in .github/test-request.json, which `build-train.py request
--ios-size` and `run_suite.py --remote` set), the script then also builds the Release app for a device (Scripts/ios/app-size.py
says how) in the folder "device" inside the derived-data folder, which the workflow's cache keeps, and adds the measurement
to ios-summary.txt as lines starting "Size: " (the headlines) and "Size detail: ". A device build that fails or outlives
--size-limit-minutes adds one "Size: not measured" line and changes nothing else: the Simulator build's verdict stands.
A device build that fails also adds to ios.log every task of the targets its errors name and, on a runner, the Swift
compiler's crash reports (failure_digest, compiler_crash_reports), since only a few files are uploaded.

The workflow runs the device build in a job of its own, beside the iPhone jobs, so that no iPhone job waits for it (it took 12 to
18 minutes, more than the Simulator build and the tests' set-up together). The iPhone jobs run `--no-size` (the Simulator
build only), and the size job runs `--size-only`: no Simulator build, only the device build, whose lines go to
ios-size-summary.txt (the same "Size: " lines, merge_ios_shards.join_size puts them into the joined ios-summary.txt) and
whose log's last lines go to ios.log. Without either flag one run does both, as before.

A build that fails to compile is a result, not a failure of this script: it exits 0 whenever it wrote a summary, so
the run's tests and the iPhone build are judged apart, and the Mac shows the errors by file. It exits 2 only when it
cannot start (a missing output folder it cannot make). Every wait has a limit (--limit-minutes): a build that outlives
it is stopped, and the summary says so.

The restored derived-data folder may hold module caches made on another runner image, which fail a build with "file
'...module.modulemap' has been modified since the module file ... was built", or with "module file '...pcm' not found"
(runner_module_cache.py names both, in cache_failure). So the build is
preceded by runner_module_cache.prepare, which empties those caches when the toolchain differs from the one that made
them, and a build that still fails with either error is run once more with the caches emptied, in what is left of the same
time limit; the summary's "Retried:" line says so and why.

Usage: python3 -I -B Scripts/agents/run-ios-build.py [--out DIR] [--derived-data DIR] [--limit-minutes N]
Run it from the repository root. Python 3 standard library only.
"""
import argparse
import importlib.util
import json
import math
import os
import platform
import plistlib
import re
import shlex
import shutil
import subprocess
import sys
import time
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import merge_ios_shards  # noqa: E402  (the path above must be set first)
import runner_module_cache  # noqa: E402

# The repository's root, where the build runs.
ROOT = Path(__file__).resolve().parents[2]
# The longest the build may take, in minutes: under the workflow job's limit of 30, which the platform download (about 3
# minutes) comes out of. A build from nothing took 8 to 10 minutes on November 10, 2026.
DEFAULT_LIMIT_MINUTES = 20
# The least time, in minutes, that must be left of the limit for the retry to be worth starting: less would stop it before
# it had compiled anything.
MINIMUM_RETRY_MINUTES = 1.0
# The device build's own share of the job, in minutes, when the request asks for the app's size. It comes after the
# Simulator build in the same job (limit 90 minutes: the platform download about 4, the Simulator build at most
# DEFAULT_LIMIT_MINUTES, this, and the interface tests' step of at most 45). The first run on GitHub (43966277770, November 16,
# 2026) took 10.6 minutes for the device build and measuring from a cold cache, and the Simulator build 2.5 from a warm one.
# Unless --size-limit-minutes is given, the device build also takes what the Simulator build left of its own limit
# (`size_limit`): by November 25 a finished device build took 12 to 14.4 minutes, and 4 of the 10 trains before that day's
# 05:01 were stopped at 15, while the Simulator build used about 8 of its 20.
DEFAULT_SIZE_LIMIT_MINUTES = 15
# The device build's limit in the size job (`--size-only`), which has no Simulator build before it: the time both limits
# gave together, since a build that is stopped measures nothing.
SIZE_ONLY_LIMIT_MINUTES = DEFAULT_LIMIT_MINUTES + DEFAULT_SIZE_LIMIT_MINUTES
# The file the size job writes its lines to: the one the join reads them from.
SIZE_SUMMARY_FILE = merge_ios_shards.SIZE_SUMMARY_FILE
# The folder of the device build, inside the derived-data folder, and how much of its log goes into ios.log.
DEVICE_FOLDER = "device"
SIZE_LOG_LINES_KEPT = 200
# What else of a failed device build's log goes into ios.log (`failure_digest`): every line of the tasks of each target
# its errors name, as many lines as this at most, each cut to the length after it, since a command line runs to thousands
# of characters. The tail alone can miss why a build failed: train 1130-0109's device build ended with "unable to open
# dependencies file" for SwiftSoup_iOS, and nothing before it in the tail said why.
FAILURE_DIGEST_LINES_KEPT = 400
FAILURE_DIGEST_LINE_LENGTH = 600
# A task's heading in xcodebuild's log, which names its target; the task's command lines and what it printed follow it.
TASK_HEADING = re.compile(r"^\S.* \(in target '(?P<target>[^']+)' from project '[^']+'\)$")
# An error that names its target, as xcodebuild prints one for a task that failed.
TARGET_ERROR = re.compile(r"error: .*\(in target '(?P<target>[^']+)' from project '[^']+'\)")
# Where the system writes the Swift compiler's crash reports on a runner, how many a failed build's digest reads, and how
# many lines of each.
CRASH_REPORTS = Path.home() / "Library" / "Logs" / "DiagnosticReports"
CRASH_REPORTS_KEPT = 2
CRASH_REPORT_LINES_KEPT = 80
# A Swift compilation's command line under its "SwiftDriver Compilation" task, as xcodebuild prints it.
SWIFT_COMPILATION = re.compile(r"^ +builtin-Swift-Compilation -- (?P<command>\S.*)$")
# On a runner, the first Swift compilation of a failed device build's failing targets runs once more on its own
# (`rerun_swift_compilation`), for at most this many minutes and only with this many left of the build's limit, and
# the last lines of what it printed go into ios.log: in train 1130-0308 the compile of SwiftSoup_iOS printed nothing
# inside the build, and no crash report was written, so only the compiler run by itself can say why it ended. Eight
# minutes, since the second try emptied the module caches, which the compiler run again builds first; it comes out of
# the device build's own limit, so the job's limit is never reached.
RERUN_LIMIT_MINUTES = 8
MINIMUM_RERUN_MINUTES = 2
RERUN_LINES_KEPT = 150
# TEMPORARY, the orchestrator's probe of November 30, 2026, reverted once read: on a runner, the same compilation is
# first compiled with the newest Xcode installed there (`probe_newest_xcode`), to see whether a later toolchain compiles
# what Xcode 26.0.1's compiler is killed on (signal 9). Where the Xcodes are, and how many lines of the probe's run go
# into ios.log.
APPLICATIONS = Path("/Applications")
PROBE_LINES_KEPT = 40
# The scheme and destination: the committed TextMouthiOS scheme, and any iOS Simulator (no device needs to exist).
SCHEME = "TextMouthiOS"
DESTINATION = "generic/platform=iOS Simulator"
# A compiler or linker diagnostic with a file: "<path>:<line>:<column>: error: <message>".
LOCATED_ERROR = re.compile(r"^(?P<path>/[^:\n]+?):(?P<line>\d+):(?P<column>\d+): error: (?P<message>.*)$")
# An error that names no file ("error: ...", "ld: ...", "clang: error: ..."), such as a missing SDK or a link failure.
# "<unknown>:0: error: ..." is the Swift frontend's error about a module or setting rather than a line of source (train
# 1116-2122's stale-module errors came so, and the build was reported as ending "with no error line").
UNLOCATED_ERROR = re.compile(r"^(?:xcodebuild: error: |error: |ld: |clang: error: |fatal error: |<unknown>:0: error: )"
                             r"(?P<message>.*)$")
# What xcodebuild prints when the runner image has no iOS Simulator SDK or platform.
MISSING_PLATFORM = ("iOS 26.0 is not installed", "is not installed. To use with Xcode", "Unable to find a destination",
                    "SDK \"iphonesimulator\" cannot be located")


def host_architecture(machine=None):
    """The one architecture to build for: the machine's own ("arm64" or "x86_64"), since the simulator the tests run in
    is built for the machine it runs on. A generic Simulator destination builds both architectures when none is named,
    which compiled every Swift file twice (1,086 files each way in run 43716590818: about half of the build's minutes
    on a runner with three cores). `machine` is platform.machine()'s answer; an unknown one gives None, and the build
    then names no architecture."""
    machine = platform.machine() if machine is None else machine
    return {"arm64": "arm64", "aarch64": "arm64", "x86_64": "x86_64", "amd64": "x86_64"}.get(machine.lower())


def build_command(derived_data, architecture=None):
    """The argv of the build: build-for-testing of the TextMouthiOS scheme into `derived_data`, unsigned, for one
    architecture (this machine's, see host_architecture, unless `architecture` is given)."""
    architecture = architecture or host_architecture()
    only = [f"ARCHS={architecture}"] if architecture else []
    return ["xcodebuild", "build-for-testing", "-project", "TextMouth.xcodeproj", "-scheme", SCHEME,
            "-destination", DESTINATION, "-derivedDataPath", str(derived_data),
            "CODE_SIGNING_ALLOWED=NO", "COMPILER_INDEX_STORE_ENABLE=NO", *only]


def relative(path, root):
    """`path` with the repository root (and the slash after it) taken off, or unchanged when it is elsewhere."""
    prefix = str(root).rstrip("/") + "/"
    return path[len(prefix):] if path.startswith(prefix) else path


def parse_errors(log_text, root=ROOT):
    """The errors in an xcodebuild log, each once and in the order first seen, as "path:line:col: error: message"
    with the path relative to `root`, or "error: message" for one that names no file. xcodebuild prints a
    diagnostic again in its closing summary of the failed commands, so repeats are dropped."""
    found = {}
    for raw in log_text.splitlines():
        line = raw.strip()
        located = LOCATED_ERROR.match(line)
        if located:
            error = (f"{relative(located['path'], root)}:{located['line']}:{located['column']}: "
                     f"error: {located['message']}")
        else:
            unlocated = UNLOCATED_ERROR.match(line)
            if not unlocated:
                continue
            error = f"error: {unlocated['message']}"
        found.setdefault(error, None)
    return list(found)


def files_of(errors):
    """The distinct files the errors name (an error without a file names none)."""
    return sorted({error.split(":", 1)[0] for error in errors if re.match(r"^[^ ]+:\d+:\d+: error: ", error)})


def platform_missing(log_text):
    """Whether the log says the runner image lacks the iOS Simulator platform or SDK the build needs."""
    return any(phrase in log_text for phrase in MISSING_PLATFORM)


def run_build(command, log, limit_minutes, append=False, environment=None):
    """Runs `command` with its whole output in `log` (added to the end of it when `append` is true, as a retry's is),
    in `environment`, or this process's when none is given; returns (its exit status, whether the limit stopped it). A
    build past the limit is asked to end, then killed a minute later."""
    with open(log, "ab" if append else "wb") as sink:
        process = subprocess.Popen(command, cwd=ROOT, stdout=sink, stderr=subprocess.STDOUT, env=environment)
        try:
            return process.wait(timeout=limit_minutes * 60), False
        except subprocess.TimeoutExpired:
            process.terminate()
            try:
                process.wait(timeout=60)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
            return process.returncode, True


def needs_retry(status, timed_out, log_text):
    """Whether a build failed (not by its time limit) with a module-cache error (the stale module, or a precompiled
    module that is not there), which emptying the module caches cures. A real compile error never qualifies."""
    return status != 0 and not timed_out and runner_module_cache.cache_failure(log_text) is not None


def retry_note(first_minutes, failure=runner_module_cache.STALE_MARKER):
    """The summary's "Retried:" line: that the first try failed with the module-cache error `failure` (see
    runner_module_cache.cache_failure), that the module caches were emptied and the build run again, and how long the
    first try took."""
    return (f"Retried: the first try ({first_minutes:.1f} minutes) failed with \"{failure}\", "
            "so the module caches were emptied and the build ran once more")


def write_results(out, errors, log_text, status, timed_out, seconds, limit_minutes, retried=None):
    """Writes ios-summary.txt and ios-errors.txt into `out`; returns whether the build passed. `retried` is the
    "Retried:" line of a build that ran twice (see retry_note), or None. The errors and the verdict are the last try's."""
    # build-for-testing ends "** TEST BUILD SUCCEEDED **", a plain build "** BUILD SUCCEEDED **".
    passed = status == 0 and not timed_out and not errors and "BUILD SUCCEEDED **" in log_text
    files = files_of(errors)
    reasons = []
    if timed_out:
        reasons.append(f"the build was stopped after {limit_minutes:g} minutes")
    if platform_missing(log_text) and not passed:
        reasons.append("the runner image lacks the iOS Simulator platform or SDK that this build needs")
    failure = runner_module_cache.cache_failure(log_text)
    if failure and not passed and not timed_out and not reasons \
            and (not errors or runner_module_cache.stale_cache_only(errors)):
        # The error has a file in front of it ("fatal error: ..."), which the error census does not read as an error
        # line, so a build of this failure used to be reported as ending "with no error line" (train 1117-0527). The
        # cache is blamed only when no other error is listed: a real error beside it is the branch's to fix.
        reasons.append(f"the module cache failed the build (\"{failure}\"), not this branch's code; "
                       "nothing to fix in any file")
    if not passed and not errors and not timed_out and not reasons:
        reasons.append(f"xcodebuild ended with status {status} and no error line")
    lines = [f"iOS build: {'PASSED' if passed else 'FAILED'}",
             f"Errors in the app: {len(errors)} in {len(files)} files",
             f"Built: scheme {SCHEME} (the app and its test bundles TextMouthiOSTests and TextMouthiOSUITests), "
             f"{DESTINATION}, build-for-testing, unsigned; no test was run",
             f"Minutes: {seconds / 60:.1f}", *([retried] if retried else []),
             *[f"Reason: {reason}" for reason in reasons]]
    (out / "ios-summary.txt").write_text("\n".join(lines) + "\n", encoding="utf-8")
    (out / "ios-errors.txt").write_text("".join(error + "\n" for error in errors), encoding="utf-8")
    return passed


def load_app_size():
    """Scripts/ios/app-size.py loaded as a module (its name has a hyphen, so it is loaded by path)."""
    # By this file's own place, not ROOT (which a test moves): the tool is in the checkout this script is in.
    spec = importlib.util.spec_from_file_location("app_size", Path(__file__).resolve().parents[1] / "ios" / "app-size.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def size_requested(request_path):
    """Whether the request file at `request_path` says "ios_size": true. A missing or unreadable file, or any other
    value, says no, so a run without a request builds only the Simulator app."""
    try:
        request = json.loads(Path(request_path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return False
    return isinstance(request, dict) and request.get("ios_size") is True


def device_build_command(derived_data):
    """The argv of the Release device build, as Scripts/ios/app-size.py makes it (one place says how)."""
    return load_app_size().build_command(derived_data)


def start_device_folder_over(derived_data, names=(DEVICE_FOLDER,)):
    """Removes the whole build folder `derived_data`, so that the build after it starts from nothing, and returns
    whether it did. It acts only on a GitHub Actions runner and only on a folder whose name is one of `names` (the
    device build's, DEVICE_FOLDER, unless the caller names another: the Simulator build's retry names its own derived-data
    folder), never on the repository's root and never through a link, and says nothing is done anywhere else. Emptying only the module
    caches is not enough here: Xcode's build database in the folder still claims the precompiled modules it made, and
    the build then fails with "module file ... not found" (hand runs 44025566537 and 44039539045, November 17, 2026)."""
    path = Path(derived_data)
    if not runner_module_cache.on_github_runner(os.environ) or path.name not in names or path.is_symlink() \
            or path.resolve() == ROOT.resolve():
        return False
    if not path.is_dir():
        return False
    shutil.rmtree(path)
    return True


def size_limit(simulator_limit_minutes, simulator_minutes):
    """The device build's limit when none is given, in minutes: DEFAULT_SIZE_LIMIT_MINUTES and whatever the Simulator
    build, which took `simulator_minutes`, left of its own `simulator_limit_minutes`, rounded down to a tenth of a minute.
    The two builds together then never take more than the job holds for both, so its 90 minutes still hold the interface
    tests' step after them."""
    left = max(0.0, simulator_limit_minutes - simulator_minutes)
    return math.floor((DEFAULT_SIZE_LIMIT_MINUTES + left) * 10) / 10


def failure_digest(log_text, limit=FAILURE_DIGEST_LINES_KEPT, length=FAILURE_DIGEST_LINE_LENGTH):
    """What a failed build's log says of the targets its errors name: every line of each of their tasks, the heading,
    the command lines, and whatever the task printed, in the log's order, each line cut to `length` characters, at most
    `limit` lines in all. Empty when no error names a target."""
    lines = log_text.splitlines()
    failing = {match.group("target") for match in map(TARGET_ERROR.search, lines) if match}
    kept = []
    in_failing_task = False
    for line in lines:
        heading = TASK_HEADING.match(line)
        if heading:
            in_failing_task = heading.group("target") in failing
        if in_failing_task:
            kept.append(line[:length])
            if len(kept) == limit:
                break
    return kept


def failing_swift_compilations(log_text):
    """The command lines of the Swift compilations of the targets a failed build's errors name, in the log's order:
    each "SwiftDriver Compilation" task's `builtin-Swift-Compilation -- swiftc ...` line, as xcodebuild printed it."""
    lines = log_text.splitlines()
    failing = {match.group("target") for match in map(TARGET_ERROR.search, lines) if match}
    found = []
    target = None
    for line in lines:
        heading = TASK_HEADING.match(line)
        if heading:
            target = heading.group("target")
            continue
        command = SWIFT_COMPILATION.match(line)
        if command and target in failing:
            found.append(command.group("command"))
    return found


def rerun_swift_compilation(command, log, limit_minutes, kept=RERUN_LINES_KEPT, length=FAILURE_DIGEST_LINE_LENGTH):
    """Runs a failed build's Swift compilation once more by itself, from the repository's root, as xcodebuild printed
    its command line but without the parseable output that only Xcode reads, with its output in `log`, for at most
    `limit_minutes`. Returns a line saying how it ended, then the last `kept` lines it printed, each cut to `length`."""
    try:
        argv = [argument for argument in shlex.split(command) if argument != "-use-frontend-parseable-output"]
    except ValueError as error:
        return [f"The compilation could not be run again: its command line could not be read ({error})."]
    status, timed_out = run_build(argv, log, limit_minutes)
    printed = log.read_text(encoding="utf-8", errors="replace").splitlines()[-kept:]
    ending = f"stopped after {limit_minutes:g} minutes" if timed_out else f"exit status {status}"
    return [f"The compilation run again by itself ended with {ending}; the last lines it printed:",
            *(line[:length] for line in printed)]


def installed_xcodes(applications=APPLICATIONS):
    """TEMPORARY (the probe). The Xcodes in `applications` as (version, path) pairs, oldest first: the version is the
    app's CFBundleShortVersionString read as numbers ("26.0.1" is (26, 0, 1)); an app whose version can't be read is
    left out."""
    found = []
    for app in sorted(applications.glob("Xcode*.app")):
        try:
            with open(app / "Contents" / "Info.plist", "rb") as handle:
                version = plistlib.load(handle).get("CFBundleShortVersionString", "")
            numbers = tuple(int(part) for part in version.split("."))
        except (OSError, ValueError, plistlib.InvalidFileException):
            continue
        found.append((numbers, app))
    return sorted(found)


def command_for_xcode(argv, old_developer, new_developer, new_sdk, module_cache):
    """TEMPORARY (the probe). `argv`, a Swift compilation's command line, as the Xcode whose developer folder is
    `new_developer` runs it: every path inside `old_developer` moved into `new_developer`, the SDK `new_sdk`, the old
    SDK's stat cache left out, and every module cache `module_cache`, so no module one toolchain built is read by the
    other."""
    caches = {"-module-cache-path", "-clang-scanner-module-cache-path", "-sdk-module-cache-path"}
    result = []
    index = 0
    while index < len(argv):
        argument = argv[index]
        if argument == "-Xcc" and argv[index + 1:index + 2] == ["-ivfsstatcache"]:
            index += 4  # -Xcc -ivfsstatcache -Xcc <the old SDK's stat cache>
        elif argument == "-sdk" and index + 1 < len(argv):
            result += [argument, new_sdk]
            index += 2
        elif argument in caches and index + 1 < len(argv):
            result += [argument, str(module_cache)]
            index += 2
        else:
            result.append(argument.replace(old_developer, new_developer))
            index += 1
    return result


def probe_newest_xcode(command, log, limit_minutes, applications=APPLICATIONS, kept=PROBE_LINES_KEPT):
    """TEMPORARY (the probe). Compiles a failed build's Swift compilation, `command` as xcodebuild printed it, with the
    newest Xcode in `applications` (`command_for_xcode`), its output in `log`, for at most `limit_minutes`. Returns the
    lines that say which Xcodes are installed, then how the compile ended, in how many seconds and at what peak memory
    (`/usr/bin/time -l`), then the last `kept` lines it printed."""
    xcodes = installed_xcodes(applications)
    lines = ["Xcodes installed: " + (", ".join(f"{'.'.join(map(str, version))} ({app})" for version, app in xcodes)
                                     or "none found")]
    try:
        argv = [argument for argument in shlex.split(command) if argument != "-use-frontend-parseable-output"]
    except ValueError as error:
        return lines + [f"No compile with another Xcode: the command line could not be read ({error})."]
    if not xcodes or "/Toolchains/" not in argv[0]:
        return lines + ["No compile with another Xcode: none was found, or the command names no toolchain."]
    old_developer = argv[0].split("/Toolchains/", 1)[0]
    version, newest = xcodes[-1]
    new_developer = str(newest / "Contents" / "Developer")
    if Path(new_developer).resolve() == Path(old_developer).resolve():
        return lines + ["No compile with another Xcode: the newest installed is the one the build used."]
    environment = {**os.environ, "DEVELOPER_DIR": new_developer}
    sdk = subprocess.run(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"], capture_output=True, text=True,
                         env=environment).stdout.strip()
    probe = ["/usr/bin/time", "-l", *command_for_xcode(argv, old_developer, new_developer, sdk, log.parent / "newest-xcode-modules")]
    status, timed_out = run_build(probe, log, limit_minutes, environment=environment)
    printed = log.read_text(encoding="utf-8", errors="replace")
    seconds = re.search(r"^\s*([\d.]+) real", printed, re.M)
    peak = re.search(r"^\s*(\d+)\s+maximum resident set size", printed, re.M)
    ending = f"stopped after {limit_minutes:g} minutes" if timed_out else f"exit status {status}"
    lines.append(f"Compiled with Xcode {'.'.join(map(str, version))} ({newest}): {ending}, in "
                 f"{seconds.group(1) if seconds else 'unknown'} seconds, peak memory "
                 f"{int(peak.group(1)) // 1_048_576 if peak else 'unknown'} MB; the last lines it printed:")
    return lines + [line[:FAILURE_DIGEST_LINE_LENGTH] for line in printed.splitlines()[-kept:]]


def compiler_crash_reports(since, folder=CRASH_REPORTS, kept=CRASH_REPORTS_KEPT, lines=CRASH_REPORT_LINES_KEPT):
    """The first `lines` lines of each of the newest `kept` Swift compiler crash reports in `folder` written since
    `since` (seconds since the epoch), newest first, each after a line naming its file: a compiler that crashed may
    print nothing a build's log keeps. Read on a runner only (device_size_lines), never on a Mac someone works on."""
    try:
        reports = [path for path in folder.iterdir()
                   if path.name.startswith("swift-frontend") and path.stat().st_mtime >= since]
    except OSError:
        return []
    reports.sort(key=lambda path: path.stat().st_mtime, reverse=True)
    found = []
    for report in reports[:kept]:
        text = report.read_text(encoding="utf-8", errors="replace").splitlines()[:lines]
        found += [f"--- {report.name} ---", *text]
    return found


def device_size_lines(derived_data, out, limit_minutes):
    """Builds the Release app for a device into `derived_data`, measures it, and returns the lines for ios-summary.txt:
    the measurement's, or one "Size: not measured" line saying why not. The build's log is kept in `out`/ios-size.log, and
    its last lines are added to ios.log under a heading, since only the files the workflow names are uploaded."""
    app_size = load_app_size()
    log = out / "ios-size.log"
    # As for the Simulator build, a module cache made on another runner image is emptied first. Unlike the Simulator
    # build, a device build that fails for any reason but its time limit runs once more with the caches emptied, in what
    # is left of the limit: the first run on a restored cache (44025566537, November 17, 2026) failed with "module file
    # ... not found" for a precompiled module the restored folder lacked, which the stale-module check does not name, and
    # a genuine compile error only costs the second try, whose result is the one reported. The second try starts from an
    # empty device folder (start_device_folder_over), as a cold build does, which is how the first measuring succeeded.
    if runner_module_cache.prepare(derived_data) == "emptied":
        # The stamp was missing or another toolchain's: what is left of the folder cannot be trusted either.
        start_device_folder_over(derived_data)
    started = time.monotonic()
    # The wall clock's time as well, which a crash report's date is compared with.
    started_at = time.time()
    status, timed_out = run_build(device_build_command(derived_data), log, limit_minutes)
    log_text = log.read_text(encoding="utf-8", errors="replace")
    left = limit_minutes - (time.monotonic() - started) / 60
    retried = status != 0 and not timed_out and left >= MINIMUM_RETRY_MINUTES
    if retried:
        start_device_folder_over(derived_data)
        runner_module_cache.empty_module_caches(derived_data)
        status, timed_out = run_build(device_build_command(derived_data), log, left)
        log_text = log.read_text(encoding="utf-8", errors="replace")
    minutes = (time.monotonic() - started) / 60
    tail = "\n".join(log_text.splitlines()[-SIZE_LOG_LINES_KEPT:])
    with open(out / "ios.log", "a", encoding="utf-8") as joined:
        joined.write(f"\n===== device build for the app's size (the last {SIZE_LOG_LINES_KEPT} lines) =====\n{tail}\n")
        if status != 0 and not timed_out:
            # What says why, wherever in the log it is; on a runner only, the compiler's own crash reports, and its
            # first failing compilation run again by itself, in what is left of the limit.
            on_runner = runner_module_cache.on_github_runner(os.environ)
            crashes = compiler_crash_reports(started_at) if on_runner else []
            joined.write("\n===== the failed device build: every task of the targets its errors name, then the Swift "
                         "compiler's crash reports =====\n" + "\n".join(failure_digest(log_text) + crashes) + "\n")
            left = limit_minutes - (time.monotonic() - started) / 60
            compilations = failing_swift_compilations(log_text) if on_runner and left >= MINIMUM_RERUN_MINUTES else []
            if compilations:
                # TEMPORARY (the probe): the same compilation with the newest Xcode installed, first.
                joined.flush()
                newest = probe_newest_xcode(compilations[0], out / "ios-size-newest-xcode.log", min(left, RERUN_LIMIT_MINUTES))
                joined.write("\n===== TEMPORARY: the failed device build's first failing Swift compilation, with the "
                             "newest Xcode installed =====\n" + "\n".join(newest) + "\n")
                left = limit_minutes - (time.monotonic() - started) / 60
            if compilations and left >= MINIMUM_RERUN_MINUTES:
                joined.flush()
                rerun = rerun_swift_compilation(compilations[0], out / "ios-size-rerun.log", min(left, RERUN_LIMIT_MINUTES))
                joined.write("\n===== the failed device build's first failing Swift compilation, run again by itself "
                             "=====\n" + "\n".join(rerun) + "\n")
    app = Path(derived_data) / "Build" / "Products" / app_size.PRODUCTS_FOLDER / app_size.APP_NAME
    if timed_out:
        return [f"{app_size.SUMMARY_PREFIX}not measured: the device build was stopped after {limit_minutes:g} minutes."]
    if status != 0 or not app.is_dir():
        errors = parse_errors(log_text)
        return [f"{app_size.SUMMARY_PREFIX}not measured: the device build failed (xcodebuild status {status}, "
                f"{len(errors)} errors{': ' + errors[0] if errors else ''})."]
    result = app_size.measure_app(app, want_ipa=True, link_map=app_size.find_link_map(derived_data))
    note = " (the first try failed, so the module caches were emptied and it ran once more)" if retried else ""
    return [*app_size.summary_lines(result),
            f"{app_size.SUMMARY_DETAIL_PREFIX}the device build and the measuring took {minutes:.1f} minutes{note}."]


def run_size_only(out, args):
    """The size job's whole work: the device build for the app's size, when the request asks for it, and its lines written to
    SIZE_SUMMARY_FILE in `out` (a request that does not ask writes an empty file, so that the join sees the job ran). The
    device build's log tail goes to `out`/ios.log, as device_size_lines does. Returns 0, as the main run does whenever the
    results were written."""
    lines = []
    if size_requested(ROOT / args.request):
        limit = args.size_limit_minutes if args.size_limit_minutes is not None else SIZE_ONLY_LIMIT_MINUTES
        lines = device_size_lines((ROOT / args.derived_data).resolve() / DEVICE_FOLDER, out, limit)
    (out / SIZE_SUMMARY_FILE).write_text("".join(line + "\n" for line in lines), encoding="utf-8")
    print((out / SIZE_SUMMARY_FILE).read_text(), end="")
    return 0


def main(argv):
    """Builds, writes the results, prints the summary, and exits 0 whenever the results were written."""
    parser = argparse.ArgumentParser(prog="run-ios-build.py", description=__doc__.splitlines()[0])
    parser.add_argument("--out", default="build/remote-ios")
    parser.add_argument("--derived-data", default="build/remote-DerivedData-ios")
    parser.add_argument("--limit-minutes", type=float, default=DEFAULT_LIMIT_MINUTES)
    # No default: without the flag, the device build takes its share and what the Simulator build left (`size_limit`).
    parser.add_argument("--size-limit-minutes", type=float, default=None)
    parser.add_argument("--request", default=".github/test-request.json")
    # The workflow splits the two builds over jobs: the iPhone jobs pass --no-size, the size job --size-only.
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--no-size", action="store_true", help="build for the Simulator only, even when the request asks for the size")
    modes.add_argument("--size-only", action="store_true", help="build for a device only, and write ios-size-summary.txt")
    args = parser.parse_args(argv)
    out = (ROOT / args.out).resolve()
    try:
        out.mkdir(parents=True, exist_ok=True)
    except OSError as error:
        print(f"run-ios-build: cannot make {out}: {error}", file=sys.stderr)
        return 2
    if args.size_only:
        return run_size_only(out, args)
    derived = (ROOT / args.derived_data).resolve()
    # Empties the restored module caches when they were made on another toolchain, and stamps this one.
    runner_module_cache.prepare(derived)
    command = build_command(derived)
    print("command:", " ".join(command), flush=True)
    started = time.monotonic()
    log = out / "ios.log"
    status, timed_out = run_build(command, log, args.limit_minutes)
    log_text = log.read_text(encoding="utf-8", errors="replace")
    retried = None
    if needs_retry(status, timed_out, log_text):
        first_seconds = time.monotonic() - started
        left = args.limit_minutes - first_seconds / 60
        if left >= MINIMUM_RETRY_MINUTES:
            # The caches that failed the build are emptied and the build runs again in what is left of the limit. Its
            # output is added to the same log, and only that part is read for the result.
            failure = runner_module_cache.cache_failure(log_text)
            # A module the build database claims and the folder lacks is not cured by emptying the caches: the database
            # still claims it (the device build found this, hand run 44039539045; trains 1117-0527 and 1117-1219 failed so
            # with ExplicitPrecompiledModules/*.pcm "not found"). That failure starts from an empty folder, on a runner
            # only, and the toolchain's stamp is written again.
            if failure == runner_module_cache.MISSING_MARKER and start_device_folder_over(derived, names=(derived.name,)):
                print(f"run-ios-build: {failure}; starting from an empty derived-data folder and building once more",
                      flush=True)
                runner_module_cache.prepare(derived)
            else:
                print(f"run-ios-build: {failure}; emptying the module caches and building once more", flush=True)
                runner_module_cache.empty_module_caches(derived)
            first_size = log.stat().st_size
            status, timed_out = run_build(command, log, left, append=True)
            log_text = log.read_bytes()[first_size:].decode("utf-8", errors="replace")
            retried = retry_note(first_seconds / 60, failure)
    simulator_seconds = time.monotonic() - started
    write_results(out, parse_errors(log_text), log_text, status, timed_out, simulator_seconds, args.limit_minutes, retried)
    if size_requested(ROOT / args.request) and not args.no_size:
        # The request asked for the app's size: a second build, for a device. Its lines go at the end of the summary.
        limit = args.size_limit_minutes
        if limit is None:
            limit = size_limit(args.limit_minutes, simulator_seconds / 60)
        lines = device_size_lines((ROOT / args.derived_data).resolve() / DEVICE_FOLDER, out, limit)
        with open(out / "ios-summary.txt", "a", encoding="utf-8") as summary:
            summary.write("\n".join(lines) + "\n")
    print((out / "ios-summary.txt").read_text(), end="")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
