#!/usr/bin/env python3
"""run-ios-ui-tests.py: runs the iPhone app's tests, its unit tests (TextMouthiOSTests) and its interface tests
(TextMouthiOSUITests), in the iOS Simulator, on a GitHub Actions runner.

The workflow's `ios` job (.github/workflows/tests.yml) calls this after run-ios-build.py has built the app and its test
bundles (`build-for-testing`). It runs them with one `xcodebuild test-without-building` (one start-up, which is 2 to 2.7
minutes less than a run for each bundle), in an iPhone 17 simulator on the iOS runtime the job downloaded. Which classes
run is decided by ios_ui_tests.py from the request the commit carries (.github/test-request.json): every full suite, a
request for the phone area, and a request that names a class of either bundle ask for them; any other request does not,
and this writes "NOT ASKED" and stops. The script keeps its name, and its summary's first line ("iOS UI tests: ..."),
because the workflow, the join, and the Mac's tools read them; the verdict is of both bundles together, and the summary
counts each bundle apart.

**The sound rule.** The interface tests press Play and type, as a person does. That makes sound, so on the development
Mac they skip: TextMouthUITestCase runs such a test only when the environment variable TEXTMOUTH_UI_SOUND is 1. (The unit
tests play and record nothing, and a test pins that no unit test file names an audio framework.) This script is the
one place that sets it (as TEST_RUNNER_TEXTMOUTH_UI_SOUND, which xcodebuild hands to the test runner without the prefix),
and it runs only on a GitHub runner, where nobody listens: anywhere else, where GITHUB_ACTIONS is not "true", it stops
at once with exit status 2, before it reads a request, writes a file, or starts a simulator. Never set the variable
anywhere else.

It writes three files into the output folder, which the workflow uploads and the Mac downloads:

  ios-ui-summary.txt   "iOS UI tests: PASSED", "FAILED", "NOT RUN" or "NOT ASKED", then the Executed line (both bundles),
                       a "Unit tests (TextMouthiOSTests): N ran, ..." line and an "Interface tests (TextMouthiOSUITests):
                       N ran, ..." line, the simulator, the minutes, a "FAILED Class.test (Bundle) at file:line: message"
                       line for each failed test (the form the Mac's runs print, with the bundle added), a
                       "Skipped Class.test: why" line for each skipped one, and a "Reason:" line for a run that did not
                       finish
  ios-ui.log           the simulator set-up and xcodebuild's whole output
  ios-ui-result.xcresult  xcodebuild's result bundle, with the screenshots and trees the tests attached

**The simulator's first boot.** On the iOS 27.2 runtime the minutes after a new simulator's first boot are busy with iOS's
own first-run work (its daemons' databases and catalogs, the lock screen's wallpapers drawn and their shaders compiled), and
the runner's three cores are saturated by it. The interface tests that ran 10 to 21 minutes after that boot stalled (trains
1201-0330 and 1201-0515: the app's main thread waited on a stuck voice service, the keyboard drew 80 times slower, and the
app's own accessibility loader, at background priority, never ran in a minute, so XCTest could not reach the app), and they
had passed in those minutes on the iOS 26 runtime. So the build step (run-ios-build.py) starts this simulator booting when
it begins (start_early_boot), and that boot's first minutes pass while the app builds, which takes 11 to 12 minutes. The
build step shuts it down again as it ends (end_early_boot), before the workflow's next step restarts the audio service: a
running simulator's sound does not survive that restart until the simulator is started again (Apple's developer forums,
threads 800956 and 802289). This script then boots it a second time, after the restart, and the tests run on that boot.
Its log says when each boot began (SIMULATOR_BOOTS) and how busy the runner was at each minute after the first
(RUNNER_LOAD), against which each test's "Start Test at" time is read.

It exits 0 when the tests passed or were not asked for or could not start for a reason that is not theirs (the build
did not pass), and 1 when an asked-for test of either bundle failed, or was missing, or the run could not be finished,
so that the job's verdict follows the iPhone tests, and never the Mac's. It exits 2, having done nothing, anywhere but on
a GitHub runner. Every wait has a limit.

Usage: python3 -I -B Scripts/agents/run-ios-ui-tests.py [--out DIR] [--derived-data DIR] [--request FILE]
                                                         [--limit-minutes N]
Run it from the repository root. Python 3 standard library only.
"""
import argparse
import io
import json
import os
import re
import subprocess
import sys
import threading
import time
from pathlib import Path

# Importing these must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
AGENTS = Path(__file__).resolve().parent
sys.path.insert(0, str(AGENTS))
import ios_ui_tests  # noqa: E402

# The repository's root, where the tests run.
ROOT = AGENTS.parents[1]
SCHEME = "TextMouthiOS"
# The two test bundles, the scheme's (the unit tests first, as the scheme lists them).
BUNDLES = (ios_ui_tests.UNIT_BUNDLE, ios_ui_tests.UI_BUNDLE)
# The simulator: an iPhone 17, as on the development Mac, on the iOS runtime of the SDK Xcode 27.2 builds with. The
# xcode-27 runner image has an iPhone 17 on its iOS 27.0 and 27.2 runtimes, and two more runtimes that hold only an iPhone Duo,
# a 27.1 and a second 27.2 (images/macos/xcode-27-arm64-Readme.md of actions/runner-images), which choose_runtime passes over;
# the platform download of the workflow adds the wanted one if it is missing. A different iOS version is used only when the
# wanted one is not there, and the summary says so.
DEVICE_NAME = "iPhone 17"
DEVICE_TYPE = "com.apple.CoreSimulator.SimDeviceType.iPhone-17"
RUNTIME_VERSION = "27.2"
# The environment variable that lets a test make sound or type, and the name xcodebuild takes it by.
SOUND_VARIABLE = "TEXTMOUTH_UI_SOUND"
RUNNER_SOUND_VARIABLE = "TEST_RUNNER_" + SOUND_VARIABLE
# The longest the iPhone tests may take, in minutes. The slowest full run so far took 21.0 minutes of interface tests (run
# 42968173876), and the 19 unit tests add about a minute (their host starts once), so 35 leaves room for a slower runner
# without a false "stopped at its time limit".
DEFAULT_LIMIT_MINUTES = 35
# The whole step, in minutes, as the workflow's step limit (`timeout-minutes: 45` of "Run the iPhone interface tests")
# less a minute of margin: the tests' limit is cut by what the simulator's set-up used, so that this script always has
# time to write its results before the runner stops the step.
STEP_BUDGET_MINUTES = 44
# The least time worth running the tests in, in minutes: with less left after a slow set-up, the run fails at once, saying so.
LEAST_TEST_MINUTES = 5
# How long the first boot of a device is waited for, in seconds: a boot took 1 to 3 minutes in the runs that finished, and four
# of the last seven on November 11, 2026 never finished ("Waiting on BackBoard", for 300 seconds). A boot not done by then
# is given up on, and the tests get a new device (see ready_simulator), which is waited for BOOT_SECONDS.
FIRST_BOOT_SECONDS = 180
# The longest the simulator may take to boot, in seconds, and one `simctl` call to answer.
BOOT_SECONDS = 300
SIMCTL_SECONDS = 60
# How many `simctl` calls the set-up makes besides the boots' waits, at the most: the listing, the runtimes, the devices, the
# device made when there is none, the shutdown of a device that did not boot, and the new device made for the second try (the
# workflow test adds their limits up, with FIRST_BOOT_SECONDS and BOOT_SECONDS). The keyboard's settings are not written: the
# `defaults write` calls of November 23 to 25 worked in 112 of 348 and took 12 to 64 seconds for the four when they did, and the
# typing tests passed in all 168 jobs (`dismissKeyboardIntroduction` taps Continue on the keyboard's first-use page). One
# more: the shutdown of a simulator the build step booted and could not shut down itself (ready_simulator).
SETUP_SIMCTL_CALLS = 7
# The file in the output folder where the build step records the simulator it started booting as it began (start_early_boot)
# and whether it shut it down again (end_early_boot), which this script reads (early_boot_record).
EARLY_BOOT_FILE = "simulator-early-boot.json"
# How many `simctl` calls the build step makes for the early boot, at the most, each at most SIMCTL_SECONDS: the listing, the
# runtimes, the devices, the device made when there is none, the boot, and the shutdown (the workflow test adds them to the
# build's share of the job).
EARLY_BOOT_SIMCTL_CALLS = 6
# How often the runner's load is read while the tests run, in seconds (sample_load).
LOAD_SAMPLE_SECONDS = 60
# How long a run past its limit is given to end after being asked to, before it is killed, in seconds.
KILL_GRACE_SECONDS = 60
# The longest one test may take, in seconds: a test that waits for a minute at a time can take several.
TEST_SECONDS = 300
# How many clones of the simulator run the tests at once (1: a single simulator). Two clones were tried on GitHub (run
# 42952036750) and took no less time for the same 34 tests (17.1 minutes against 17.5), the runner having three slow cores,
# and xcodebuild then printed no failure message or location for a failed test. So one simulator.
PARALLEL_WORKERS = 1


class SimulatorFailure(Exception):
    """The simulator could not be made ready; the message says which step failed and why."""


class BootTimedOut(SimulatorFailure):
    """A boot did not finish in the time it was given; the message holds what `simctl bootstatus` had printed."""


def simctl(*args, timeout=SIMCTL_SECONDS, tolerate_timeout=False):
    """Runs `xcrun simctl args`; returns the finished process (text). A call that hangs or cannot start is a
    SimulatorFailure, so that no wait is without limit; with `tolerate_timeout`, one that outlives its limit is stopped and
    answered as a failed call (status 124, what it had printed in stderr) instead."""
    try:
        return subprocess.run(["xcrun", "simctl", *args], capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired as expired:
        # What the call had printed before it was stopped is the only clue to why it hung (three phone-area runs on
        # November 11, 2026 lost their tests to "bootstatus did not finish in 300 seconds" with nothing else known).
        printed = "".join(part.decode("utf-8", "replace") if isinstance(part, bytes) else (part or "")
                          for part in (expired.stdout, expired.stderr)).strip()
        said = (f"simctl {args[0]} did not finish in {timeout} seconds"
                + (f"; it had printed: {printed[-400:]}" if printed else "; it had printed nothing"))
        if tolerate_timeout:
            return subprocess.CompletedProcess(args, 124, "", said)
        raise SimulatorFailure(said)
    except OSError as error:
        raise SimulatorFailure(f"could not start simctl: {error}")


def simctl_json(*args):
    """The JSON `xcrun simctl list ... -j` prints, parsed; a failure or other output is a SimulatorFailure."""
    result = simctl("list", *args, "-j")
    try:
        return json.loads(result.stdout)
    except ValueError:
        raise SimulatorFailure(f"simctl list {' '.join(args)} gave no JSON: {(result.stderr or result.stdout)[:300]}")


def version_key(version):
    """A version string such as "26.0.1" as a tuple of numbers, to order versions; an odd part counts as 0."""
    return tuple(int(part) if part.isdigit() else 0 for part in str(version).split("."))


def runs_device(runtime, device_type=DEVICE_TYPE):
    """Whether `runtime` (one of `simctl list runtimes -j`'s "runtimes") can run a device of `device_type`: whether that
    identifier is among its "supportedDeviceTypes". A runtime that lists none counts as able, so that a listing without
    the list is read as it was before."""
    supported = runtime.get("supportedDeviceTypes")
    if not isinstance(supported, list) or not supported:
        return True
    return any(isinstance(kind, dict) and kind.get("identifier") == device_type for kind in supported)


def choose_runtime(runtimes, wanted=RUNTIME_VERSION, device_type=DEVICE_TYPE):
    """The iOS runtime to use from `simctl list runtimes -j`'s "runtimes": one that is available and whose version is
    `wanted` or begins with `wanted` and a dot (the newest of those), else the newest iOS runtime there is; None when
    there is no iOS runtime. Each is a dictionary with "identifier", "version", "isAvailable" and "supportedDeviceTypes".
    Only the runtimes that can run `device_type` count (runs_device), unless none can: the xcode-27 image has two iOS 27.2
    runtimes, and the one that holds only an iPhone Duo would tie with the iPhone 17's, a tie that simctl's order decided."""
    ios = [runtime for runtime in runtimes
           if "SimRuntime.iOS-" in runtime.get("identifier", "") and runtime.get("isAvailable", True)]
    if not ios:
        return None
    # With no runtime able, the choice is the one made before the device types were read, and simctl's create says why
    # it cannot make the device there.
    ios = [runtime for runtime in ios if runs_device(runtime, device_type)] or ios
    exact = [runtime for runtime in ios
             if runtime.get("version") == wanted or str(runtime.get("version", "")).startswith(wanted + ".")]
    return max(exact or ios, key=lambda runtime: version_key(runtime.get("version", "0")))


def choose_device(devices, runtime_id, name=DEVICE_NAME):
    """The UDID of an available device called `name` among `devices` (the "devices" of `simctl list devices -j`, a
    dictionary from runtime identifier to a list of devices) under `runtime_id`, or None when there is none."""
    for device in devices.get(runtime_id, []):
        if device.get("name") == name and device.get("isAvailable", True):
            return device["udid"]
    return None


def wait_for_boot(udid, seconds, log):
    """Boots the device `udid` if nothing has and waits up to `seconds` for it to finish (`simctl bootstatus -b`). Raises
    BootTimedOut, holding what bootstatus had printed, when the time passes, and SimulatorFailure when the call fails."""
    try:
        booted = simctl("bootstatus", udid, "-b", timeout=seconds)
    except SimulatorFailure as failure:
        if "did not finish in" in str(failure):
            raise BootTimedOut(str(failure))
        raise
    log.write(f"$ xcrun simctl bootstatus {udid} -b -> {booted.returncode}\n{booted.stdout[-2000:]}{booted.stderr[-2000:]}\n")
    if booted.returncode != 0:
        raise SimulatorFailure(f"the simulator {udid} did not boot: {(booted.stderr or booted.stdout).strip()[-300:]}")


def choose_simulator(log):
    """Finds or makes an iPhone 17 on the best iOS runtime. Returns (its UDID, the runtime: one of `simctl list runtimes
    -j`'s). Every `simctl` call is written to `log`. A step that cannot finish raises SimulatorFailure, naming it. The build
    step's early boot and this script's set-up both choose with it, so they choose the same device."""
    listing = simctl("list")
    log.write(f"$ xcrun simctl list\n{listing.stdout}\n")
    runtime = choose_runtime(simctl_json("runtimes").get("runtimes", []))
    if runtime is None:
        raise SimulatorFailure("the runner has no iOS simulator runtime (the platform download did not leave one)")
    udid = choose_device(simctl_json("devices").get("devices", {}), runtime["identifier"])
    if udid is None:
        made = simctl("create", f"TextMouth {DEVICE_NAME}", DEVICE_TYPE, runtime["identifier"])
        udid = made.stdout.strip()
        log.write(f"$ xcrun simctl create -> {made.returncode}: {made.stdout}{made.stderr}\n")
        if made.returncode != 0 or not udid:
            raise SimulatorFailure(f"could not make an {DEVICE_NAME} on {runtime['identifier']}: {made.stderr.strip()[:300]}")
    return udid, runtime


def ready_simulator(log, out=None):
    """Finds or makes an iPhone 17 on the best iOS runtime, and boots it. Returns
    (its UDID, a sentence naming it). Every `simctl` call is written to `log`. A step that cannot finish raises
    SimulatorFailure, naming it. The seconds each phase took are printed, so that a run's log says where a slow set-up went.

    When the build step booted this device and could not shut it down before the audio service's restart (its record in
    `out`, EARLY_BOOT_FILE, says so), it is shut down first, so that the boot below starts its sound after the restart."""
    began = time.monotonic()

    def lap(label):
        print(f"simulator set-up: {label} at {time.monotonic() - began:.0f} s", flush=True)

    udid, runtime = choose_simulator(log)
    lap("the device is chosen")
    early = early_boot_record(out, udid) if out is not None else None
    if early is not None and not early.get("shut_down"):
        shut = simctl("shutdown", udid, tolerate_timeout=True)
        log.write(f"$ xcrun simctl shutdown {udid} (booted during the build, still up) -> {shut.returncode} {shut.stderr.strip()}\n")
    try:
        wait_for_boot(udid, FIRST_BOOT_SECONDS, log)
        lap("the first boot finished")
    except BootTimedOut as stuck:
        # The device is stuck (it prints "Waiting on BackBoard" and goes no further): shut it down and boot a new one.
        log.write(f"The boot of {udid} did not finish: {stuck}\n")
        shut = simctl("shutdown", udid)
        log.write(f"$ xcrun simctl shutdown {udid} -> {shut.returncode} {shut.stderr.strip()}\n")
        made = simctl("create", f"TextMouth {DEVICE_NAME} second try", DEVICE_TYPE, runtime["identifier"])
        udid = made.stdout.strip()
        log.write(f"$ xcrun simctl create (a new device) -> {made.returncode}: {made.stdout}{made.stderr}\n")
        if made.returncode != 0 or not udid:
            raise SimulatorFailure(f"the first boot did not finish ({stuck}) and a new device could not be made: {made.stderr.strip()[:300]}")
        wait_for_boot(udid, BOOT_SECONDS, log)
    sentence = f"{DEVICE_NAME}, iOS {runtime.get('version', '?')} ({udid})"
    if not str(runtime.get("version", "")).startswith(RUNTIME_VERSION):
        sentence += f" (the wanted iOS {RUNTIME_VERSION} runtime was not there)"
    return udid, sentence


# MARK: - The Boot During the Build

def stamp(moment):
    """A time (seconds since 1970) as the log writes it, in UTC: "2026-12-01T10:23:05Z"."""
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(moment))


def write_early_boot(out, record):
    """Writes the early boot's `record` (see start_early_boot) to EARLY_BOOT_FILE in the folder `out`."""
    (Path(out) / EARLY_BOOT_FILE).write_text(json.dumps(record, sort_keys=True) + "\n", encoding="utf-8")


def early_boot_record(out, udid):
    """The record the build step wrote in the folder `out` for the device `udid`: a dict with "udid", "began" (seconds since
    1970), and "shut_down". None when there is none, it cannot be read, or it names another device, whose boot is not this
    device's first."""
    try:
        record = json.loads((Path(out) / EARLY_BOOT_FILE).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    if not isinstance(record, dict) or record.get("udid") != udid or not isinstance(record.get("began"), (int, float)):
        return None
    return record


def start_early_boot(out, request_path, environment=None, clock=time.time):
    """Starts the tests' simulator booting, without waiting for it, as the build step begins, so that its first boot's busy
    minutes (see "The simulator's first boot" in the module's comment) pass while the app builds. Only on a GitHub runner,
    where the sound rule lets a simulator start, and only when the request asks for the iPhone tests. Writes EARLY_BOOT_FILE
    in the folder `out` and returns the record; returns None, having started nothing, otherwise, or when a step fails, which
    it prints. It never raises: a simulator not started here is booted by the tests' step, as it always was."""
    environment = os.environ if environment is None else environment
    if not on_github_runner(environment):
        return None
    try:
        request = json.loads(Path(request_path).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        request = {}
    if not ios_ui_tests.wanted(request if isinstance(request, dict) else {}, ROOT):
        return None
    try:
        udid, runtime = choose_simulator(io.StringIO())
        began = clock()
        booted = simctl("boot", udid, tolerate_timeout=True)
    except SimulatorFailure as failure:
        print(f"early boot: not started ({failure}); the tests' step boots the simulator", flush=True)
        return None
    # A boot call stopped at its limit (status 124) may have started the device all the same, so it is recorded, and the
    # device shut down as one that began booting; any other failure started nothing.
    if booted.returncode not in (0, 124):
        said = (booted.stderr or booted.stdout or "").strip()[:300]
        print(f"early boot: simctl boot {udid} -> {booted.returncode} {said}; the tests' step boots the simulator", flush=True)
        return None
    record = {"udid": udid, "runtime": runtime.get("identifier", ""), "began": began, "shut_down": False}
    write_early_boot(out, record)
    late = " (the boot call did not answer in time; the device may still be starting)" if booted.returncode == 124 else ""
    print(f"early boot: the {DEVICE_NAME} {udid} began booting at {stamp(began)}, while the app builds{late}", flush=True)
    return record


def end_early_boot(out, record, clock=time.time):
    """Shuts down the simulator start_early_boot began booting, as the build step ends: before the workflow's next step
    restarts the audio service, which a running simulator's sound does not survive, so that the tests' step boots it
    again after the restart. Writes whether it shut down into EARLY_BOOT_FILE; the tests' step shuts it down itself when
    it did not. Does nothing for no record, and never raises."""
    if not record:
        return
    try:
        shut = simctl("shutdown", record["udid"], tolerate_timeout=True)
        record["shut_down"] = shut.returncode == 0
        said = (shut.stderr or "").strip()[:300]
    except SimulatorFailure as failure:
        record["shut_down"] = False
        said = str(failure)
    record["ended"] = clock()
    write_early_boot(out, record)
    up = (record["ended"] - record["began"]) / 60
    outcome = "yes" if record["shut_down"] else "no, the tests' step shuts it down: " + said
    print(f"early boot: the simulator was up {up:.1f} minutes during the build; shut down: {outcome}", flush=True)


def boot_line(first_began, tests_boot_done, during_build):
    """The log's line saying when the simulator the tests use first began booting (during the build, or in this script's
    set-up) and when the boot the tests run on was done: the times a run's timings are read against."""
    return (f"SIMULATOR_BOOTS first_began={stamp(first_began)} tests_boot_done={stamp(tests_boot_done)} "
            f"during_build={'yes' if during_build else 'no'}")


def sample_load(stop, samples, every=LOAD_SAMPLE_SECONDS, read=os.getloadavg, clock=time.time):
    """Appends (the time, the runner's one-minute load) to `samples` at once and every `every` seconds after, until `stop`
    (a threading.Event) is set: a thread's loop while the tests run, so the log can say how busy the runner was."""
    while True:
        try:
            samples.append((clock(), read()[0]))
        except OSError:
            pass
        if stop.wait(every):
            return


def load_line(samples, first_began):
    """The log's line of the load samples: each as "minutes after the first boot:one-minute load", or "none"."""
    pairs = " ".join(f"{(moment - first_began) / 60:.1f}:{load:.2f}" for moment, load in samples)
    return f"RUNNER_LOAD after_first_boot {pairs}" if pairs else "RUNNER_LOAD none"


def parallel_arguments():
    """The xcodebuild arguments that run the tests in PARALLEL_WORKERS clones of the simulator at once, or none for one
    simulator. The first run on GitHub (42948545901, one simulator) took 17.5 minutes for 34 tests, about 25 seconds each,
    the runner being a slow virtual machine."""
    if PARALLEL_WORKERS < 2:
        return ["-parallel-testing-enabled", "NO"]
    return ["-parallel-testing-enabled", "YES", "-parallel-testing-worker-count", str(PARALLEL_WORKERS),
            "-maximum-parallel-testing-workers", str(PARALLEL_WORKERS)]


def only_testing(classes):
    """The `-only-testing:` arguments for `classes`: each class as "Bundle/Class" (the bundle that holds it), or, when
    none is named, both whole bundles. One xcodebuild run takes them all, so its start-up is paid once."""
    if not classes:
        return [f"-only-testing:{bundle}" for bundle in BUNDLES]
    return [f"-only-testing:{ios_ui_tests.bundle_of(name, ROOT)}/{name}" for name in classes]


def test_command(udid, derived_data, result_bundle, classes, iterations=1):
    """The argv of the run: `test-without-building` of the scheme, in the simulator `udid`, on both test bundles (or only
    `classes` of them, each as -only-testing), with a time limit for any one test, and each test run `iterations` times
    when that is more than one (a request's "test_iterations", for a flaky test hunt)."""
    only = only_testing(classes)
    repeats = ["-test-iterations", str(iterations)] if iterations > 1 else []
    return ["xcodebuild", "test-without-building", "-project", "TextMouth.xcodeproj", "-scheme", SCHEME,
            "-destination", f"id={udid}", "-derivedDataPath", str(derived_data), *only,
            "-resultBundlePath", str(result_bundle), *parallel_arguments(), *repeats, "-test-timeouts-enabled", "YES",
            "-default-test-execution-time-allowance", str(TEST_SECONDS),
            "-maximum-test-execution-time-allowance", str(TEST_SECONDS),
            "CODE_SIGNING_ALLOWED=NO", "COMPILER_INDEX_STORE_ENABLE=NO"]


def iterations_of(request):
    """How many times the request's "test_iterations" asks each test to run: 2 to 100, else 1 (as the Mac's runner
    reads it, `run-on-runner.py`'s `iteration_arguments`)."""
    count = request.get("test_iterations") if isinstance(request, dict) else None
    if isinstance(count, bool) or not isinstance(count, int) or not 2 <= count <= 100:
        return 1
    return count


def on_github_runner(environment):
    """Whether `environment` is a step of a GitHub Actions run: GitHub sets GITHUB_ACTIONS to exactly "true" in every
    step, and nothing on the development Mac does. Only there may the tests press Play and type, since the simulator
    plays through the speakers of the machine it runs on."""
    return environment.get("GITHUB_ACTIONS") == "true"


def test_environment():
    """The environment of the run: this process's own, plus the variable that lets the tests make sound and type. It is
    set here and nowhere else (see the module's comment)."""
    return {**os.environ, RUNNER_SOUND_VARIABLE: "1"}


# One test's result in an xcodebuild log, in the two forms Xcode prints: the test process's own,
# "Test Case '-[TextMouthiOSUITests.ReaderUITests testX]' passed (3.4 seconds).", and xcodebuild's,
# "Test case 'ReaderUITests.testX()' passed on 'iPhone 17 - TextMouthiOS (4242)' (3.4 seconds)".
# These three patterns find a test's start and result ANYWHERE in a line, not only at its start: another process's log text
# can land in front of one. Train 1122-0353's log had "...HALC_ProxyIOContext::IOWorkLoop: skippingTest Case '-[...
# testABookOfOneDocumentWhoseGuideNamesItIsNotRefused]' passed (0.161 seconds)." (CoreAudio's message cut in two by the
# result), and an anchored pattern called that passing test unfinished. The quoted "Test Case '-[" text is specific enough
# that no other line holds it.
CASE_OBJC = re.compile(r"Test Case '-\[(?:([A-Za-z0-9_]+)\.)?([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\]' (passed|failed|skipped) \(")
CASE_SWIFT = re.compile(r"Test case '([A-Za-z0-9_]+)\.([A-Za-z0-9_]+)\(\)' (passed|failed|skipped) on ")
# A test the test process began: "Test Case '-[TextMouthiOSUITests.ReaderUITests testX]' started." A test that began and has no
# outcome line was cut off: the host app crashed in the middle of it, or the time limit stopped the run there.
CASE_STARTED = re.compile(r"Test Case '-\[(?:([A-Za-z0-9_]+)\.)?([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\]' started\.")
# What the summary says of a test that began and never finished, in place of a failure message.
UNFINISHED = "started and never finished (the host app crashed, or the run was stopped, in the middle of it)"
# A line the app (not the test runner) printed: "2026-11-25 17:06:45.859092+0000 TextMouth[65200:169312] [Client] XPC ...",
# a timestamp, the process name, and [pid:tid], to the end of its line.
APP_LOG_LINE = r"\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d+[+-]\d{4} [^\s\[]+\[\d+:\d+\][^\n]*\n"
# A test's start or result line (either form) up to an app log line that landed in the middle of it: the prefix is the text of
# the line so far, and the app line is everything to its end, which was the app's own full line (train 1125-1123: the class
# name cut in two by "XPC connection interrupted").
SPLIT_RESULT = re.compile(r"(Test [Cc]ase '[^\n]*?)(" + APP_LOG_LINE + ")")
# How a start or result line ends when it is whole: "started." or "(0.003 seconds)." (a test's time ends the Objective-C form
# and the Swift form alike). A prefix that ends so is a whole line, which the app's line merely followed.
WHOLE_RESULT_END = re.compile(r"(?:started\.|\)\.)\s*$")


def rejoin_split_results(log_text):
    """`log_text` with each start or result line that an app log line split put back together: the app's line is moved in
    front of the test line, which then reads whole whether the split fell in the class, the method, or the status, and however
    many splits one line has. A start or result line that is already whole is left alone, so a test with no result line at all
    (the host app crashed in it) still has none."""
    def move(match):
        """The app line first, then the test line's text so far; a whole test line is not touched."""
        prefix, app_line = match.group(1), match.group(2)
        return match.group(0) if WHOLE_RESULT_END.search(prefix) else app_line + prefix

    # One pass takes the first split of each line (the rest of the line, after the app line, is read by the next pass).
    while True:
        joined = SPLIT_RESULT.sub(move, log_text)
        if joined == log_text:
            return log_text
        log_text = joined


# A failure the test process printed: "<path>:<line>: error: -[Module.Class test] : <message>".
FAILURE_LINE = re.compile(r"^(\S.*?):(\d+): error: -\[(?:[A-Za-z0-9_]+\.)?([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\] : (.*)$", re.M)
# A skip: "<path>:<line>: -[Module.Class test] : Test skipped - <why>".
SKIP_LINE = re.compile(r"^(?:\S.*?):\d+: -\[(?:[A-Za-z0-9_]+\.)?([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\] : Test skipped - (.*)$", re.M)
# What xcodebuild prints last when the tests passed: "** TEST SUCCEEDED **" for `test`, and, found by the full suite of
# November 10, 2026 (run 42957244945, 34 tests with no failure judged FAILED), "** TEST EXECUTE SUCCEEDED **" for
# `test-without-building`.
SUCCESS_LINE = re.compile(r"\*\* TEST (?:EXECUTE )?SUCCEEDED \*\*")
# The words every skip for sound has in its reason: TextMouthUITestCase.soundSkipMarker, the same text (a test pins that the
# two agree). This script sets the sound variable, so a test that skipped for sound means the variable did not reach the
# test runner, and the run proved nothing about those tests.
SOUND_SKIP_MARKER = "runs only on a GitHub runner"
# The longest a failure or skip message is kept, in characters: an assertion message can hold a screen's whole tree.
MESSAGE_LIMIT = 300


def relative(path, root=ROOT):
    """`path` with the repository root (and the slash after it) taken off, or unchanged when it is elsewhere."""
    prefix = str(root).rstrip("/") + "/"
    return path[len(prefix):] if path.startswith(prefix) else path


def parse_results(log_text, root=ROOT):
    """What an xcodebuild log says of the tests: a dictionary with
    "cases" (a dictionary from "Class.test" to "passed", "failed" or "skipped"; a test printed twice keeps the last; a
    test that started and has no outcome line, because the host app crashed in it or the run was stopped there, is "failed"),
    "bundles" (a dictionary from "Class.test" to the bundle the test is in, "TextMouthiOSTests" or
    "TextMouthiOSUITests", or "" when neither the log nor the sources under `root` say),
    "failures" ("FAILED Class.test (Bundle) at path:line: message", for each failed case, the first message of the case;
    the parenthesis is left out where the bundle is not known),
    and "skips" ("Class.test: why", one for each skipped case, in the order met)."""
    log_text = rejoin_split_results(log_text)
    cases = {}
    modules = {}
    for module, owner, test, outcome in CASE_OBJC.findall(log_text):
        cases[f"{owner}.{test}"] = outcome
        # The test process names the bundle as the module of the class: the bundle's own name.
        if module in BUNDLES:
            modules[f"{owner}.{test}"] = module
    for owner, test, outcome in CASE_SWIFT.findall(log_text):
        cases[f"{owner}.{test}"] = outcome
    # A test that started and has no outcome line is a failure, named: otherwise a crash in the middle of a test would show
    # only through the status and the count, and the summary would not say which test it was.
    unfinished = set()
    for module, owner, test in CASE_STARTED.findall(log_text):
        name = f"{owner}.{test}"
        if name not in cases:
            cases[name] = "failed"
            unfinished.add(name)
            if module in BUNDLES:
                modules[name] = module
    # xcodebuild's own form names no bundle, so a class it does not name there is looked up in the sources.
    bundles = {name: modules.get(name) or ios_ui_tests.bundle_of(name.split(".", 1)[0], root) for name in cases}
    first_error = {}
    for path, line, owner, test, message in FAILURE_LINE.findall(log_text):
        first_error.setdefault(f"{owner}.{test}", (relative(path, root), line, message.strip()[:MESSAGE_LIMIT]))
    failures = []
    for name, outcome in cases.items():
        if outcome != "failed":
            continue
        # The first message the test printed, where it printed one; else why it has none.
        where, message = (f"{first_error[name][0]}:{first_error[name][1]}", first_error[name][2]) if name in first_error \
            else ("(no location)", UNFINISHED if name in unfinished else "failed")
        named = f"{name} ({bundles[name]})" if bundles[name] else name
        failures.append(f"FAILED {named} at {where}: {message}")
    why = {f"{owner}.{test}": reason.strip()[:MESSAGE_LIMIT] for owner, test, reason in SKIP_LINE.findall(log_text)}
    skips = [f"{name}: {why.get(name, 'no reason printed')}" for name, outcome in cases.items() if outcome == "skipped"]
    return {"cases": cases, "bundles": bundles, "failures": failures, "skips": skips}


def bundle_results(parsed, bundle):
    """The outcomes ("passed", "failed", "skipped") of the tests of `bundle` that `parsed` (parse_results' answer) holds."""
    return [outcome for name, outcome in parsed["cases"].items() if parsed["bundles"].get(name) == bundle]


def judge(status, timed_out, log_text, parsed, expected=0, expected_by_bundle=None):
    """(whether the run passed, the reasons it did not): xcodebuild exited 0 and printed TEST SUCCEEDED, the time limit
    did not stop it, no case failed, at least one test ran (a run of nothing is a mistake, not a pass), no test skipped
    because it makes sound (this script sets the variable that allows it, so such a skip means it never arrived), and,
    when `expected` is given, at least that many results came back (the tests the asked classes hold). With
    `expected_by_bundle` ({bundle: count}), each bundle must have given back at least its own count, so a unit test
    that is missing turns the run red even when the interface tests are all there, and the other way round; each reason
    names its bundle."""
    reasons = []
    if timed_out:
        reasons.append("the run was stopped at its time limit")
    if parsed["failures"]:
        reasons.append(f"{len(parsed['failures'])} test(s) failed")
    elif not timed_out and (status != 0 or not SUCCESS_LINE.search(log_text)):
        reasons.append(f"xcodebuild ended with status {status} and did not print TEST SUCCEEDED or TEST EXECUTE SUCCEEDED")
    if not parsed["cases"]:
        reasons.append("no test result was found in the log")
    silenced = [line.split(":", 1)[0] for line in parsed["skips"] if SOUND_SKIP_MARKER in line]
    if silenced:
        reasons.append(f"{len(silenced)} test(s) skipped because they make sound, though this run allows sound: "
                       f"{SOUND_VARIABLE} did not reach the test runner ({', '.join(silenced[:3])}{', ...' if len(silenced) > 3 else ''})")
    if expected and len(parsed["cases"]) < expected:
        reasons.append(f"{len(parsed['cases'])} test results came back, and the classes asked for hold {expected}")
    for bundle, held in (expected_by_bundle or {}).items():
        came = len(bundle_results(parsed, bundle))
        if held and came < held:
            reasons.append(f"{came} {ios_ui_tests.BUNDLE_KIND[bundle]} ({bundle}) results came back, and the classes asked for hold {held}")
    return not reasons, reasons


def bundle_line(parsed, bundle, asked):
    """The line of ios-ui-summary.txt that counts one bundle's tests: "Unit tests (TextMouthiOSTests): 19 ran, 0 skipped,
    0 failed", or "...: not asked" for a bundle no asked class is in."""
    kind = ios_ui_tests.BUNDLE_KIND[bundle]
    head = f"{kind[0].upper()}{kind[1:]} ({bundle}): "
    if bundle not in asked:
        return head + "not asked"
    outcomes = bundle_results(parsed, bundle)
    return head + f"{len(outcomes)} ran, {outcomes.count('skipped')} skipped, {outcomes.count('failed')} failed"


def summary_lines(verdict, parsed, seconds, setup_seconds, simulator, classes, reasons, asked=BUNDLES):
    """The lines of ios-ui-summary.txt for a run that was made (see the module's comment for the form). `asked` holds the
    bundles the request asked for (both by default), so that a bundle left out says "not asked" and not "0 ran"."""
    counts = list(parsed["cases"].values())
    failed, skipped = counts.count("failed"), counts.count("skipped")
    shown = ", ".join(classes) if classes else "every class"
    return [f"iOS UI tests: {verdict}",
            f"Executed {len(counts)} tests, with {skipped} tests skipped and {failed} failures (0 unexpected) "
            f"in {seconds:.3f} ({seconds:.3f}) seconds",
            *[bundle_line(parsed, bundle, asked) for bundle in BUNDLES],
            f"Classes: {shown}", f"Simulator: {simulator}",
            f"Sound: allowed ({SOUND_VARIABLE}=1, set by this script alone, so the interface tests press Play and type)",
            f"Minutes: {(seconds + setup_seconds) / 60:.1f} (the simulator's set-up took {setup_seconds / 60:.1f})",
            *parsed["failures"], *[f"Skipped {line}" for line in parsed["skips"]],
            *[f"Reason: {reason}" for reason in reasons]]


def not_run_lines(verdict, reason):
    """The lines of ios-ui-summary.txt for a run that did not happen: its verdict and the reason."""
    return [f"iOS UI tests: {verdict}", f"Reason: {reason}"]


def build_passed(out):
    """Whether run-ios-build.py's summary in `out` says the build passed (the tests need its products)."""
    try:
        first = (out / "ios-summary.txt").read_text(encoding="utf-8", errors="replace").splitlines()[0]
    except (OSError, IndexError):
        return False
    return first.strip() == "iOS build: PASSED"


def run_tests(command, log, limit_minutes):
    """Runs `command` with its whole output appended to `log`; returns (its exit status, whether the limit stopped it).
    A run past the limit is asked to end, then killed KILL_GRACE_SECONDS later."""
    process = subprocess.Popen(command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, env=test_environment())
    try:
        return process.wait(timeout=limit_minutes * 60), False
    except subprocess.TimeoutExpired:
        process.terminate()
        try:
            process.wait(timeout=KILL_GRACE_SECONDS)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
        return process.returncode, True


def main(argv):
    """Decides whether the tests are asked for, runs them, writes the results, and exits by their verdict."""
    parser = argparse.ArgumentParser(prog="run-ios-ui-tests.py", description=__doc__.splitlines()[0])
    parser.add_argument("--out", default="build/remote-ios")
    parser.add_argument("--derived-data", default="build/remote-DerivedData-ios")
    parser.add_argument("--request", default=".github/test-request.json")
    parser.add_argument("--limit-minutes", type=float, default=DEFAULT_LIMIT_MINUTES)
    parser.add_argument("--shard", type=int, default=1, help="this job's number among the iPhone jobs, from 1")
    parser.add_argument("--of", type=int, default=1, help="how many jobs the iPhone tests are split into")
    args = parser.parse_args(argv)
    if not 1 <= args.shard <= max(1, args.of):
        print(f"run-ios-ui-tests.py: shard {args.shard} is not among {args.of}", file=sys.stderr)
        return 2
    # The sound rule's guard: run on this Mac, the tests would boot a simulator and press Play aloud. So anywhere but a
    # GitHub runner, stop before any request is read, any file written, or any simulator started.
    if not on_github_runner(os.environ):
        print("run-ios-ui-tests.py runs only on a GitHub Actions runner, and GITHUB_ACTIONS is not \"true\" here. "
              "Its tests press Play and type, which makes sound wherever the simulator runs. To run them, ask a GitHub "
              "run for them: a full suite, the phone area, or a unit or interface test class.", file=sys.stderr)
        return 2
    out = (ROOT / args.out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    summary = out / "ios-ui-summary.txt"

    def finish(lines, code):
        """Writes the summary, prints it, and returns the exit status."""
        summary.write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(summary.read_text(), end="")
        return code

    try:
        request = json.loads((ROOT / args.request).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        request = {}
    classes = ios_ui_tests.wanted(request if isinstance(request, dict) else {}, ROOT)
    if not classes:
        return finish(not_run_lines("NOT ASKED", "the request does not ask for the iPhone tests (a full suite, "
                                    "the phone area, or a unit or interface test class does)"), 0)
    if not build_passed(out):
        return finish(not_run_lines("NOT RUN", "the iPhone build did not pass, so there is no test bundle to run"), 0)
    # With several iPhone jobs each takes its slice of the classes (the same slices in every job: ios_ui_tests.slice_for).
    sharded = args.of > 1
    every = ios_ui_tests.all_classes(ROOT)
    if sharded:
        classes = ios_ui_tests.slice_for(classes, args.shard, args.of, ROOT)
        if not classes:
            return finish(not_run_lines("NOT ASKED", f"shard {args.shard} of {args.of} was dealt no iPhone test class"), 0)
    # All classes of both bundles are one run of the two whole bundles; a subset (and any slice) names each class.
    named = [] if classes == every and not sharded else classes
    # The bundles the asked classes are in, and how many tests each must give back.
    expected_by_bundle = ios_ui_tests.counts_by_bundle(classes, ROOT)
    asked = tuple(bundle for bundle in BUNDLES if bundle in expected_by_bundle)
    started = time.monotonic()
    setup_began = time.time()
    # One fresh handle serves the set-up's notes and xcodebuild's output, which writes through the same file. It is opened
    # to write, not to append, so that a folder used before cannot lend this run an old run's results.
    with open(out / "ios-ui.log", "w", encoding="utf-8") as log:
        try:
            udid, simulator = ready_simulator(log, out)
        except SimulatorFailure as failure:
            log.write(f"simulator set-up failed: {failure}\n")
            # What the devices were doing when it failed.
            try:
                log.write(f"$ xcrun simctl list devices booted\n{simctl('list', 'devices', 'booted').stdout}\n")
            except SimulatorFailure as again:
                log.write(f"(and the devices could not be listed: {again})\n")
            return finish(not_run_lines("FAILED", f"the simulator could not be made ready: {failure}"), 1)
        # When this device first began booting: during the build when the build step booted it, else in the set-up above.
        early = early_boot_record(out, udid)
        first_began = early["began"] if early is not None else setup_began
        log.write(boot_line(first_began, time.time(), early is not None) + "\n")
        log.flush()
        setup_seconds = time.monotonic() - started
        # The tests get what the step has left, never more than they were asked to take.
        left = STEP_BUDGET_MINUTES - (setup_seconds + KILL_GRACE_SECONDS) / 60
        if left < LEAST_TEST_MINUTES:
            return finish(not_run_lines("FAILED", f"the simulator's set-up took {setup_seconds / 60:.1f} minutes, leaving "
                                        f"{left:.1f} of the step's {STEP_BUDGET_MINUTES} for the tests"), 1)
        limit_minutes = min(args.limit_minutes, left)
        command = test_command(udid, ROOT / args.derived_data, out / "ios-ui-result.xcresult", named,
                               iterations=iterations_of(request))
        print("command:", " ".join(command), flush=True)
        began = time.monotonic()
        # The runner's load, read while the tests run and written after them, so no line of it lands inside xcodebuild's.
        samples, stop = [], threading.Event()
        sampler = threading.Thread(target=sample_load, args=(stop, samples), daemon=True)
        sampler.start()
        status, timed_out = run_tests(command, log, limit_minutes)
        stop.set()
        sampler.join(timeout=5)
        seconds = time.monotonic() - began
        log.write(load_line(list(samples), first_began) + "\n")
    log_text = (out / "ios-ui.log").read_text(encoding="utf-8", errors="replace")
    parsed = parse_results(log_text)
    # Each bundle's own count is checked (the total would say the same thing twice).
    passed, reasons = judge(status, timed_out, log_text, parsed, expected_by_bundle=expected_by_bundle)
    lines = summary_lines("PASSED" if passed else "FAILED", parsed, seconds, setup_seconds, simulator, named,
                          reasons, asked)
    if sharded:
        # Where the job sits among the iPhone jobs, which the join (merge_ios_shards.py) reads.
        lines.insert(1, f"Shard: {args.shard} of {args.of}")
    return finish(lines, 0 if passed else 1)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
