#!/usr/bin/env python3
"""run-ios-ui-tests.py: runs the iPhone app's tests, its unit tests (TextMouthiOSTests) and its interface tests
(TextMouthiOSUITests), in the iOS Simulator, on a GitHub Actions runner.

The workflow's `ios` job (.github/workflows/tests.yml) calls this after run-ios-build.py has built the app and its test
bundles (`build-for-testing`). It runs them with `xcodebuild test-without-building`, in an iPhone 17 simulator on the iOS
runtime the job downloaded: the unit tests first, then, once the simulator's first minutes have passed, the unit tests that
write with the system's voices and the interface tests, each in a run of its own, with a handoff between them (see "The
simulator's first minutes" and "The handoff" below; tests of one kind alone are one run). Which classes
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

**The VoiceOver probe (TL50).** A request sent by hand may ask for the VoiceOver probe, VoiceOverProbeUITests, which turns
VoiceOver on in the simulator. Only then does this script add the probe's variable to the test run's environment
(runner_voiceover_probe.runner_variables, which names the request key and the variable); no train or suite asks for it, so
in every other run the probe skips at once.

**The keyboard probe (B145).** So with KeyboardFreezeProbeTests, which opens the password prompt until the app freezes, or for
minutes: it runs only for a request sent by hand whose KEYBOARD_PROBE_KEY says how many seconds each of its tests goes on
(keyboard_probe_variables). A freeze ends the test host, so xcodebuild reports that test as crashed and goes on with the
next; the probe's own lines begin KEYBOARDPROBE.

**The large benchmarks.** A request sent by hand with "large_benchmarks": true, the key the Mac's runner reads too
(run-on-runner.py), also runs the measurements that judge nothing, which no suite waits for: the figures another limit for
the text editor would be chosen from (PhoneFileEditorMemoryTests).

It writes these files into the output folder, which the workflow uploads (the result bundles only for a failed job):

  ios-ui-summary.txt   "iOS UI tests: PASSED", "FAILED", "NOT RUN" or "NOT ASKED", then the Executed line (both bundles),
                       a "Unit tests (TextMouthiOSTests): N ran, ..." line and an "Interface tests (TextMouthiOSUITests):
                       N ran, ..." line, the simulator, the minutes, a "FAILED Class.test (Bundle) at file:line: message"
                       line for each failed test (the form the Mac's runs print, with the bundle added), a
                       "RETRIED Class.test (Bundle) passed on try 2 of 2: why" line for each test that passed on a second
                       try (see "SpringBoard's crash" below), a "Skipped Class.test: why" line for each skipped one, and a
                       "Reason:" line for a run that did not finish. A run of iterations (a request's "test_iterations")
                       counts every try, as the Mac's runs do: its Executed and bundle lines count tries, a test that
                       failed any try is FAILED, and one "ITERATIONS N tests ran up to K times each (T tries, F failed);
                       not retries" line says so (test_tries.py)
  ios-ui.log           the simulator set-up and the whole output of xcodebuild's runs
  ios-unit-result.xcresult  the unit tests' result bundle when there are two or three runs: the early run's, or, when the
                       voice tests have a run of their own beside it, the two merged (ios-unit-early.xcresult and
                       ios-unit-voice.xcresult stay beside it, not uploaded)
  ios-ui-result.xcresult  the last run's result bundle (the interface tests, with the screenshots and trees they attached),
                       or the only run's
                       After a failure it also holds the folder simctl_diagnostics (see "The simulator's diagnostics" below)
  ios-ui-rerun.xcresult  the second try's result bundle, when a test had one (the workflow does not upload it: the first
                       try's bundle holds the crash, and the log holds the second try's output)

**SpringBoard's crash (TL49).** On December 6, 2026 the simulator's SpringBoard, its home-screen process, crashed in Apple's
own code for an app install's progress, before TextMouth ran, and XCTest failed the test that was running: "Critical
process SpringBoard crashed in (null)". Such a test, and only such, gets a second try, after the runs: when every SpringBoard
crash report the job's runner wrote shows that crash (the crashed thread on LaunchServices' install-progress queue, in
its observer of an install's start), the tests it failed run once more. A pass is written as RETRIED, so that it stays in
sight, and the job passes; any other SpringBoard crash, a report that is missing, or a second failure fails the job as before.
The log holds each report's line (SPRINGBOARD_REPORT) and the second try's output, after a RERUN_SPRINGBOARD line.

**The simulator's first minutes.** On the iOS 27.2 runtime a new simulator spends the minutes after its boot on iOS's own
first-run work, and the runner's three cores are saturated by it. Every interface test of the 30 kept trains that stalled
for the environment began 10.7 to 20.9 minutes after the boot (trains 1201-0330 and 1201-0515: the app's main thread
waited on a stuck voice service, the keyboard drew 80 times slower, the app's accessibility loader never ran), and none
that began later did. Left out are the tests a run's time limit cut off, and train 1130-2350's third job, whose app showed
no screen in any of its five tests, from 11.9 to 34.8 minutes after the boot: a hung launch that no wait would have mended
(that train ran before fbba55d94 bounded the first launch's wait for the voice service). On the iOS 26 runtime the same
minutes were harmless. So the unit tests, which need nothing of XCTest's accessibility, run first in a run of their own,
and the interface tests wait until the simulator is calm before theirs: until the runner's load has stayed under CALM_LOAD
for a minute (wait_until_calm), and at the latest until SETTLE_MINUTES after the boot, as long as the step leaves their run
the time its classes take (interface_need_seconds). Before December 23, 2026 the wait always ran to SETTLE_MINUTES (TL93).
The unit tests that write with the system's voices (the classes of ios_ui_tests.SPEECH_WRITE_FILES) wait with them: their
voice lookups wait on the same stuck service, and in the merge suite of December 1, 2026 one began 9.6 minutes after the
boot and waited 6.6 minutes for it (TL38). The second run's start-up, 2 to 2.7 minutes, comes out of that wait.

The simulator boots with the services that no test uses switched off, so that it has less work of its own to do
(quiet_simulator.py says which, and why). A request with "ios_services": "all" leaves them on.

The log says when the boot began and ended (SIMULATOR_BOOT), what came of switching the services off (QUIET_SERVICES), how
long the wait was and why it ended (SETTLE), which programs kept the runner busy before the wait, and after one that ended
without a calm simulator (BUSIEST), and the runner's one-minute load each minute after the boot (RUNNER_LOAD), against which
each test's "Start Test at" time is read.

**The handoff (TL51).** xcodebuild leaves the unit tests' host app running when its run ends, and the first launch of the app by
an interface test has to end it. In train 1206-2321 it could not ("Failed to get background assertion for target app with
pid 60025": the voice tests' host, still alive 23 seconds after its tests ended) and the first interface test failed. So when
the late runs hold both kinds, the voice tests are a run of their own, and before the interface run `hand_off` ends the host
app (`simctl terminate`) and waits, to a limit, until the simulator's process list has none of it; its HANDOFF line in the log
says how long that took, or that the app was still running at the limit and the interface run began anyway. The unit tests'
two bundles are merged into ios-unit-result.xcresult, one of the two the workflow uploads (RESULT_BUNDLES line).

**The simulator's diagnostics (TL93).** By itself xcodebuild ends a run with `simctl diagnose` (the simulator's whole system log,
its launchd, its crash reports) when a test failed, but also when Xcode only noted a runtime warning: a unit run of December
25, 2026 that passed had them for two. In 71 interface runs of December 21 to 25 they took 26 seconds in the middle and up to
57, and in 26 of 65 unit runs 11 to 307, the longest in the simulator's busy first minutes. The workflow keeps a bundle only of
a job that failed. So xcodebuild is told not to collect them (`-collect-test-diagnostics never`), and when a run failed this
script does, once, after the last run (collect_diagnostics, the log's DIAGNOSTICS line). A test past its time allowance still has
its spindump: XCTest asks for that while the test runs, and the option is about the end of testing (by the words in Xcode's
IDEFoundation; not tried).

It exits 0 when the tests passed or were not asked for or could not start for a reason that is not theirs (the build
did not pass), and 1 when an asked-for test of either bundle failed, or was missing, or the run could not be finished,
so that the job's verdict follows the iPhone tests, and never the Mac's. It exits 2, having done nothing, anywhere but on
a GitHub runner. Every wait has a limit.

Usage: python3 -I -B Scripts/agents/run-ios-ui-tests.py [--out DIR] [--derived-data DIR] [--request FILE]
                                                         [--limit-minutes N]
Run it from the repository root. Python 3 standard library only.
"""
import argparse
import json
import os
import re
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import NamedTuple, Optional

# Importing these must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
AGENTS = Path(__file__).resolve().parent
sys.path.insert(0, str(AGENTS))
import app_log_lines  # noqa: E402
import ios_ui_tests  # noqa: E402
import quiet_simulator  # noqa: E402
import runner_voiceover_probe  # noqa: E402
import test_tries  # noqa: E402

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
# The request key that asks for the keyboard probe, with how many seconds each of its tests goes on, and the least and most
# it may say: a test's time limit (TEST_SECONDS) also holds the simulator's first, slow keyboard. The variable hands the
# number to the probe (KeyboardFreezeProbeTests.variable), by the name xcodebuild takes it by for the test host.
KEYBOARD_PROBE_KEY = "keyboard_probe"
KEYBOARD_PROBE_SECONDS = range(10, 231)
RUNNER_KEYBOARD_PROBE_VARIABLE = "TEST_RUNNER_TEXTMOUTH_KEYBOARD_PROBE"
# The request key that asks for the measurements that judge nothing, and their variable, both as the Mac's runner has them
# (run-on-runner.py's runner_environment).
LARGE_BENCHMARKS_KEY = "large_benchmarks"
RUNNER_LARGE_BENCHMARKS_VARIABLE = "TEST_RUNNER_TEXTMOUTH_LARGE_BENCHMARKS"
# The longest one xcodebuild run of the iPhone tests may take, in minutes; each run (the unit tests', then the interface
# tests') has its own, within what the step leaves it (STEP_BUDGET_MINUTES). Five jobs of the whole suite hold up to
# 28.6 minutes of interface tests each, by their mean times on the runner; 40 is that times INTERFACE_TIME_MARGIN, and the
# run's start-up, so that a slower runner gives no false "stopped at its time limit".
# One limit for both runs let a unit run slowed by the simulator's first minutes take the interface run's time: in train
# 1201-0948's first job a unit run of 14.5 minutes left the interface run 20.5 of the step's 28.6, and cut off its last test.
DEFAULT_LIMIT_MINUTES = 40
# The whole step, in minutes, as the workflow's step limit (`timeout-minutes: 55` of "Run the iPhone interface tests")
# less a minute of margin: the tests' limit is cut by what the simulator's set-up and the wait for its first minutes used,
# so that this script always has time to write its results before the runner stops the step.
STEP_BUDGET_MINUTES = 54
# The longest the interface tests wait to begin, in minutes after the simulator's boot (see "The simulator's first minutes" in
# the module's comment): past the 10.7 to 20.9 minutes after the boot in which every environment stall began, with a margin.
# The wait ends sooner when the simulator is calm (the three constants below).
SETTLE_MINUTES = 23
# The simulator is calm once the runner's one-minute load has stayed under CALM_LOAD for CALM_SECONDS. The load is 250 to 650
# in the first minutes after a boot and falls once, for good: in 68 jobs of December 21 to 23, 2026, 58 were calm by this rule
# before SETTLE_MINUTES, the earliest at 11.0 minutes and the middle one at 19.5, and in none of them did the load pass 30
# again before the tests began. The tests themselves then keep it at 30 to 150. Without the idle services (quiet_simulator.py)
# four jobs of December 24 were calm after 7.7 to 10.8 minutes, and their tests kept the load at 3 to 65.
CALM_LOAD = 30
CALM_SECONDS = 60
# How soon after the boot the simulator may count as calm, in minutes. Another project saw its wallpapers start drawing 1.5
# minutes after the boot was done, so a low load before that says nothing yet. 5 is a margin of ours, not a measurement.
CALM_FLOOR_MINUTES = 5
# How often the wait reads the load, in seconds.
CALM_POLL_SECONDS = 15
# What an interface run takes besides its classes' recorded times, in minutes.
INTERFACE_RUN_OVERHEAD_MINUTES = ios_ui_tests.LATE_RUN_START_MINUTES
# The interface classes' recorded times (ios-class-times.json) are multiplied by this for their run's share of the step: a
# run is slower than its classes' sum when the runner is loaded. The slowest of 34 jobs of December 21 to 24, 2026 took 1.15
# times its classes' sum.
INTERFACE_TIME_MARGIN = 1.25
# The unit classes' recorded times are multiplied by this for the early unit run's needed share of the step, so that a
# loaded simulator in its first minutes does not cut the unit tests off before the interface tests' margin gives way.
UNIT_TIME_MARGIN = 1.25
# What the early unit run takes before its first test, in minutes: about 1.4 in part iphone-1-of-4 of December 25, 2026
# (stopped 5 minutes after its command, 3.6 after its first test).
UNIT_RUN_START_MINUTES = 1.5
# The least time worth running the tests in, in minutes: with less left after a slow set-up, the run fails at once, saying so.
LEAST_TEST_MINUTES = 5
# How long the first boot of a device is waited for, in seconds: a boot took 1 to 3 minutes in the runs that finished, and four
# of the last seven on November 11, 2026 never finished ("Waiting on BackBoard", for 300 seconds). A boot not done by then
# is given up on, and the tests get a new device (see ready_simulator), which is waited for BOOT_SECONDS.
FIRST_BOOT_SECONDS = 180
# The longest the simulator may take to boot, in seconds, and one `simctl` call to answer.
BOOT_SECONDS = 300
# The simulators' own service and how long ready_simulator waits after ending it before booting once more, in seconds (TL103).
# On December 25, 2026 two Macs ran 10 and 11 parts well, then failed to boot with "SimAudioProcessorServices failed to create
# an audio route descriptor" even 20 minutes after coreaudiod restarted. Unproven guess: CoreSimulatorService lives on across
# parts while coreaudiod is restarted under it, and something in it runs out, so ending it lets launchd start a fresh copy.
SIMULATOR_SERVICE = "com.apple.CoreSimulator.CoreSimulatorService"
BOOT_RETRY_WAIT_SECONDS = 10
# Time limit for ending the simulator service and for each diagnostic command run after a boot failure, in seconds (TL103).
BOOT_DIAG_SECONDS = 30
SIMCTL_SECONDS = 60
# Time limit for each `simctl` call that lists or removes preinstalled device pairs before xcodebuild (TL68).
PAIR_SIMCTL_SECONDS = 30
# How many `simctl` calls the set-up makes besides the boots' waits, at the most: the listing, the runtimes, the devices, the
# device made when there is none, the shutdown of a device that did not boot, and the new device made for the second try when
# the first boot timed out (a boot that fails outright shuts the same device down and waits BOOT_RETRY_WAIT_SECONDS without
# creating another, so 6 remains the worst case; the workflow test adds their limits up, with FIRST_BOOT_SECONDS and
# BOOT_SECONDS). The keyboard's settings are not written: the `defaults write` calls of November 23 to 25 worked in 112 of 348
# and took 12 to 64 seconds for the four when they did, and the typing tests passed in all 168 jobs
# (`dismissKeyboardIntroduction` taps Continue on the keyboard's first-use page).
SETUP_SIMCTL_CALLS = 6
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

# The second try for SpringBoard's crash (TL49; see the module's comment). XCTest's words for a test it failed because
# SpringBoard crashed while the test ran.
SPRINGBOARD_CRASH = "Critical process SpringBoard crashed"
# Where the runner's macOS writes its crash reports. The simulator's processes run on it, so SpringBoard's land here too
# (the result bundle's diagnostics copied TL49's from this folder, its Retired subfolder beside it).
CRASH_REPORTS = Path.home() / "Library" / "Logs" / "DiagnosticReports"
# TL49's crash, as its report showed it: the thread that crashed served LaunchServices' install-progress queue, and was in
# its observer of an install's start (-[LSApplicationWorkspaceRemoteObserver applicationInstallsDidStart:]).
INSTALL_PROGRESS_QUEUE = "com.apple.launchservices.clientprogress"
INSTALL_PROGRESS_METHOD = "applicationInstallsDidStart:"
# SpringBoard's bundle identifier and process name, in a crash report's header.
SPRINGBOARD_IDS = ("com.apple.springboard", "SpringBoard")
# How long the runs' end waits for SpringBoard's reports to be written, and how often it looks, in seconds. The runner wrote
# TL49's report 90 seconds after its crash, under load.
REPORT_WAIT_SECONDS = 180
REPORT_POLL_SECONDS = 10
# The log's line before the second try's output, at which the reading of the log divides the first runs from it.
RERUN_MARKER = "RERUN_SPRINGBOARD"
# The second try's result bundle (xcodebuild writes a new one; it refuses a path that exists).
RERUN_BUNDLE = "ios-ui-rerun.xcresult"

# The result bundles the workflow uploads: the unit tests', and the interface tests' (or the only run's).
UNIT_RESULT = "ios-unit-result.xcresult"
UI_RESULT = "ios-ui-result.xcresult"
# When the unit tests are two runs (the early run and the voice tests' run), each writes a bundle of its own, and
# merge_result_bundles makes UNIT_RESULT of them (xcodebuild refuses a bundle path that exists, and nothing is deleted).
UNIT_EARLY_RESULT = "ios-unit-early.xcresult"
UNIT_VOICE_RESULT = "ios-unit-voice.xcresult"

# The handoff between the voice tests' run and the interface run (TL51; see hand_off). The iPhone app's bundle identifier
# (project.yml), which is also the unit tests' host app: xcodebuild leaves that host running when its run ends.
APP_BUNDLE_ID = "com.textmouth.TextMouth.iOS"
# How long the handoff waits for the host app's process to be gone after `simctl terminate`, and how often it looks, in
# seconds. In train 1206-2321 the host was still alive 23 seconds after its tests ended; a terminate ends a process in a
# second or two, so 30 leaves a margin, and the interface run starts anyway after it (the line says so).
HANDOFF_SECONDS = 30
HANDOFF_POLL_SECONDS = 1
# How long `xcresulttool` may take to merge two result bundles, or to read the merged one's summary, in seconds.
MERGE_SECONDS = 120
# The simulator's diagnostics after a run that failed (see collect_diagnostics): the folder's name, which is xcodebuild's own for
# them, and how long they may take, in seconds. xcodebuild's took 57 at the most at the end of an interface run.
DIAGNOSTICS_FOLDER = "simctl_diagnostics"
DIAGNOSTICS_SECONDS = 180


# The words ios-ui-summary.txt's Reason line begins with when ready_simulator fails; runner_list.py reads the same words
# to recognize NO SIMULATOR (TL103).
SIMULATOR_NOT_READY = "the simulator could not be made ready"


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


def wait_for_boot_retry(seconds):
    """Waits `seconds` before trying a failed simulator boot once more (a function of its own, so a test can stand in for it)."""
    time.sleep(seconds)


def end_simulator_service(log, run=subprocess.run):
    """Ends CoreSimulatorService so launchd starts a fresh copy at the next simctl call (TL103). Never raises; a killall
    that finds no running process, fails, or times out is only logged."""
    command = ["sudo", "killall", "-9", SIMULATOR_SERVICE]
    try:
        done = run(command, capture_output=True, text=True, timeout=BOOT_DIAG_SECONDS)
        detail = (done.stderr or done.stdout or "").strip()[-200:]
        log.write(f"$ {' '.join(command)} -> {done.returncode}" + (f" {detail}" if detail else "") + "\n")
    except (subprocess.TimeoutExpired, OSError) as error:
        log.write(f"$ {' '.join(command)} -> error: {error}\n")


def log_boot_diagnostics(log, run=subprocess.run):
    """Writes CoreSimulator/coreaudiod process ages and system_profiler audio devices to `log` after a boot failure, to
    settle whether CoreSimulatorService outlived restarts of coreaudiod (TL103). Each command has a time limit and never
    fails the set-up."""
    try:
        procs = run(["ps", "-axo", "pid,etime,comm"], capture_output=True, text=True, timeout=BOOT_DIAG_SECONDS)
        lines = [line for line in (procs.stdout or "").splitlines() if "CoreSimulator" in line or "coreaudiod" in line]
        log.write(f"$ ps -axo pid,etime,comm (CoreSimulator|coreaudiod) -> {procs.returncode}\n"
                  + ("\n".join(lines) if lines else "(none)") + "\n")
    except (subprocess.TimeoutExpired, OSError) as error:
        log.write(f"$ ps -axo pid,etime,comm -> error: {error}\n")
    try:
        audio = run(["system_profiler", "SPAudioDataType"], capture_output=True, text=True, timeout=BOOT_DIAG_SECONDS)
        body = ((audio.stdout or "") + (audio.stderr or "")).strip()[-4000:]
        log.write(f"$ system_profiler SPAudioDataType -> {audio.returncode}\n{body}\n")
    except (subprocess.TimeoutExpired, OSError) as error:
        log.write(f"$ system_profiler SPAudioDataType -> error: {error}\n")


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


def unpair_device_pairs(log):
    """Removes every simulator device pair before the first xcodebuild of the job (TL68: CoreSimulator's
    SimDeviceSet.addDevicePairAsync crashed xcodebuild on a devicePair XPC notification in run 49049002238).
    Each simctl call has a time limit (PAIR_SIMCTL_SECONDS), and any failure is logged so set-up goes on."""
    try:
        listed = simctl("list", "pairs", "-j", timeout=PAIR_SIMCTL_SECONDS, tolerate_timeout=True)
    except SimulatorFailure as error:
        log.write(f"UNPAIR_PAIRS skipped: {error}\n")
        return
    if listed.returncode != 0:
        log.write(f"UNPAIR_PAIRS skipped: simctl list pairs -> {listed.returncode} {(listed.stderr or listed.stdout).strip()[:200]}\n")
        return
    try:
        pairs = json.loads(listed.stdout).get("pairs", {})
    except (ValueError, AttributeError):
        log.write("UNPAIR_PAIRS skipped: simctl list pairs gave no JSON\n")
        return
    if not isinstance(pairs, dict) or not pairs:
        log.write("UNPAIR_PAIRS no device pairs\n")
        return
    removed = 0
    for pair_id in sorted(pairs):
        try:
            done = simctl("unpair", pair_id, timeout=PAIR_SIMCTL_SECONDS, tolerate_timeout=True)
        except SimulatorFailure as error:
            log.write(f"$ xcrun simctl unpair {pair_id} -> error: {error}\n")
            continue
        log.write(f"$ xcrun simctl unpair {pair_id} -> {done.returncode} {(done.stderr or done.stdout).strip()[:200]}\n")
        if done.returncode == 0:
            removed += 1
    log.write(f"UNPAIR_PAIRS removed {removed} of {len(pairs)} device pair(s)\n")


def ready_simulator(log, quiet=False):
    """Finds or makes an iPhone 17 on the best iOS runtime, and boots it, with the services no test uses switched off when
    `quiet` (quiet_simulator.switch_off). Returns (its UDID, a sentence naming it). Every `simctl` call is written to `log`.
    A step that cannot finish raises SimulatorFailure, naming it. The seconds each phase took are printed, so that a run's log
    says where a slow set-up went."""
    began = time.monotonic()

    def lap(label):
        print(f"simulator set-up: {label} at {time.monotonic() - began:.0f} s", flush=True)

    listing = simctl("list")
    log.write(f"$ xcrun simctl list\n{listing.stdout}\n")
    # Remove preinstalled simulator device pairs before the first xcodebuild of the job (TL68).
    unpair_device_pairs(log)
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
    lap("the device is chosen")

    def switch_off_services(udid):
        """Switches the idle services off in the simulator `udid`, which is about to boot, when they are to be."""
        if quiet:
            log.write(f"QUIET_SERVICES {quiet_simulator.switch_off(udid)}\n")

    switch_off_services(udid)
    try:
        wait_for_boot(udid, FIRST_BOOT_SECONDS, log)
        lap("the first boot finished")
    except BootTimedOut as stuck:
        # The device is stuck (it prints "Waiting on BackBoard" and goes no further): shut it down and boot a new one.
        log.write(f"The boot of {udid} did not finish: {stuck}\n")
        log_boot_diagnostics(log)
        shut = simctl("shutdown", udid)
        log.write(f"$ xcrun simctl shutdown {udid} -> {shut.returncode} {shut.stderr.strip()}\n")
        made = simctl("create", f"TextMouth {DEVICE_NAME} second try", DEVICE_TYPE, runtime["identifier"])
        udid = made.stdout.strip()
        log.write(f"$ xcrun simctl create (a new device) -> {made.returncode}: {made.stdout}{made.stderr}\n")
        if made.returncode != 0 or not udid:
            raise SimulatorFailure(f"the first boot did not finish ({stuck}) and a new device could not be made: {made.stderr.strip()[:300]}")
        switch_off_services(udid)
        wait_for_boot(udid, BOOT_SECONDS, log)
    except SimulatorFailure as failed:
        # On December 25, 2026 two Macs ran 10 and 11 parts well, then failed to boot with "SimAudioProcessorServices failed
        # to create an audio route descriptor" even 20 minutes after coreaudiod restarted. Unproven guess: CoreSimulatorService
        # lives on across parts while coreaudiod is restarted under it, and something in it runs out. Log diagnostics, shut the
        # device down, end CoreSimulatorService, wait, and boot once more (TL103).
        log.write(f"The boot of {udid} failed: {failed}\n")
        log_boot_diagnostics(log)
        shut = simctl("shutdown", udid)
        log.write(f"$ xcrun simctl shutdown {udid} -> {shut.returncode} {shut.stderr.strip()}\n")
        end_simulator_service(log)
        wait_for_boot_retry(BOOT_RETRY_WAIT_SECONDS)
        try:
            wait_for_boot(udid, BOOT_SECONDS, log)
        except SimulatorFailure:
            log_boot_diagnostics(log)
            raise
        lap("the second boot finished")
    sentence = f"{DEVICE_NAME}, iOS {runtime.get('version', '?')} ({udid})"
    if not str(runtime.get("version", "")).startswith(RUNTIME_VERSION):
        sentence += f" (the wanted iOS {RUNTIME_VERSION} runtime was not there)"
    return udid, sentence


# MARK: - When the Simulator Booted, and How Busy the Runner Was

def stamp(moment):
    """A time (seconds since 1970) as the log writes it, in UTC: "2026-12-01T10:23:05Z"."""
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(moment))


def boot_line(began, done):
    """The log's line saying when the simulator's set-up began booting it and when the boot was done: the times each
    test's start is read against (see "The simulator's first minutes" in the module's comment)."""
    return f"SIMULATOR_BOOT began={stamp(began)} done={stamp(done)}"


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


def load_line(samples, began):
    """The log's line of the load samples, each as "minutes after the boot began:one-minute load", or "none"."""
    pairs = " ".join(f"{(moment - began) / 60:.1f}:{load:.2f}" for moment, load in samples)
    return f"RUNNER_LOAD after_boot {pairs}" if pairs else "RUNNER_LOAD none"


def parallel_arguments():
    """The xcodebuild arguments that run the tests in PARALLEL_WORKERS clones of the simulator at once, or none for one
    simulator. The first run on GitHub (42948545901, one simulator) took 17.5 minutes for 34 tests, about 25 seconds each,
    the runner being a slow virtual machine."""
    if PARALLEL_WORKERS < 2:
        return ["-parallel-testing-enabled", "NO"]
    return ["-parallel-testing-enabled", "YES", "-parallel-testing-worker-count", str(PARALLEL_WORKERS),
            "-maximum-parallel-testing-workers", str(PARALLEL_WORKERS)]


def only_testing(classes, bundles=BUNDLES):
    """The `-only-testing:` arguments for `classes`: each class as "Bundle/Class" (the bundle that holds it), or, when
    none is named, the whole of each of `bundles` (both, unless a run of one bundle is asked for)."""
    classes = list(classes)  # read twice below: once for the bundles, once in order
    if not classes:
        return [f"-only-testing:{bundle}" for bundle in bundles]
    found = ios_ui_tests.bundles_of(classes, ROOT)
    return [f"-only-testing:{found[name]}/{name}" for name in classes]


def test_command(udid, derived_data, result_bundle, classes, iterations=1, bundles=BUNDLES):
    """The argv of the run: `test-without-building` of the scheme, in the simulator `udid`, on the whole of `bundles` (or
    only `classes` of them, each as -only-testing), with a time limit for any one test, and each test run `iterations`
    times when that is more than one (a request's "test_iterations", for a flaky test hunt)."""
    only = only_testing(classes, bundles)
    repeats = ["-test-iterations", str(iterations)] if iterations > 1 else []
    return ["xcodebuild", "test-without-building", "-project", "TextMouth.xcodeproj", "-scheme", SCHEME,
            "-destination", f"id={udid}", "-derivedDataPath", str(derived_data), *only,
            "-resultBundlePath", str(result_bundle), *parallel_arguments(), *repeats, "-test-timeouts-enabled", "YES",
            "-default-test-execution-time-allowance", str(TEST_SECONDS),
            "-maximum-test-execution-time-allowance", str(TEST_SECONDS),
            # Not by xcodebuild, which does it after most runs that pass too: collect_diagnostics, after a failure.
            "-collect-test-diagnostics", "never",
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


def keyboard_probe_variables(request):
    """The variable that lets KeyboardFreezeProbeTests run, when `request` asks for the keyboard probe with a whole number of
    seconds (KEYBOARD_PROBE_SECONDS), never with a word or a true; else none."""
    seconds = request.get(KEYBOARD_PROBE_KEY) if isinstance(request, dict) else None
    asked = type(seconds) is int and seconds in KEYBOARD_PROBE_SECONDS
    return {RUNNER_KEYBOARD_PROBE_VARIABLE: str(seconds)} if asked else {}


def large_benchmark_variables(request):
    """The variable that lets the large benchmarks run, when `request` asks for them; else none."""
    asked = isinstance(request, dict) and request.get(LARGE_BENCHMARKS_KEY)
    return {RUNNER_LARGE_BENCHMARKS_VARIABLE: "1"} if asked else {}


def test_environment(request=None):
    """The environment of the run: this process's own, plus the variable that lets the tests make sound and type, set here
    and nowhere else (see the module's comment), and, when `request` asks for a probe, that probe's variable: the VoiceOver
    probe's, which lets VoiceOverProbeUITests turn VoiceOver on (runner_voiceover_probe.runner_variables), the keyboard
    probe's (keyboard_probe_variables), and the large benchmarks' (large_benchmark_variables)."""
    return {**os.environ, RUNNER_SOUND_VARIABLE: "1", **runner_voiceover_probe.runner_variables(request),
            **keyboard_probe_variables(request), **large_benchmark_variables(request)}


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
# A test the test process began: "Test Case '-[TextMouthiOSUITests.ReaderUITests testX]' started.", or in a run of
# iterations "... started (Iteration 2 of 3)." A test that began and has no outcome line was cut off: the host app crashed
# in the middle of it, or the time limit stopped the run there.
CASE_STARTED = re.compile(
    r"Test Case '-\[(?:([A-Za-z0-9_]+)\.)?([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\]' started(?: \(Iteration \d+ of \d+\))?\."
)
# What the summary says of a test that began and never finished, in place of a failure message.
UNFINISHED = "started and never finished (the host app crashed, or the run was stopped, in the middle of it)"
# What the summary says of a test that was running when its run reached its time limit (not a crash).
CUT_OFF = "cut off when the run reached its time limit"
# A test XCTest found past its time allowance: "Test Case '-[TextMouthiOSTests.SpeechRenderCompletenessTests testX]' exceeded
# execution time allowance of 5 minutes. The test may have hung; ...". xcodebuild fails such a test whatever the test prints
# after it (TL38): in the merge suite of December 1, 2026 (run 46696909334, job 2 of 4, first attempt) a voice lookup
# answered after 6.6 minutes, the test went on to print "passed (397.988 seconds)", and the summary counted it passed, with
# only xcodebuild's status 65 left to say that the run had failed.
CASE_TIMED_OUT = re.compile(
    r"Test Case '-\[(?:([A-Za-z0-9_]+)\.)?([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\]' exceeded execution time allowance of ([^.\n]+)"
)
# xcodebuild's own list of the tests it failed, which ends the output of a run that had any: "Failing tests:", then one test a
# line, each indented ("\tExportUITests.testX()", train 1201-0330), until a line that is not. A bundle's name on a line of its
# own ("\tTextMouthiOSTests:"), which other Xcode versions print, names no test and is passed over.
FAILING_TESTS = re.compile(r"^Failing tests:\n((?:[ \t]+\S[^\n]*(?:\n|$))+)", re.M)
FAILING_TEST = re.compile(r"([A-Za-z0-9_]+)\.([A-Za-z0-9_]+)\(\)")
# What the summary says of a failed test whose only sign is xcodebuild's list, in place of a failure message.
LISTED_FAILING = "listed among the failing tests by xcodebuild, with no failure message"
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


def parse_results(log_text, root=ROOT, iterations=1, run_timed_out=False, cut_off=None):
    """What an xcodebuild log says of the tests: a dictionary with
    "cases" (a dictionary from "Class.test" to "passed", "failed" or "skipped"; a test printed twice keeps the last; a
    test that started and has no outcome line, because the host app crashed in it or the run was stopped there, is "failed";
    so is a test past its time allowance (CASE_TIMED_OUT) or in xcodebuild's list of failing tests (FAILING_TESTS), whatever
    outcome line it printed: xcodebuild's verdict is the one the run's status follows; in a run of `iterations` above 1, a
    request's "test_iterations", so is a test that failed any try),
    "tries" (in a run of iterations, a dictionary from "Class.test" to each try's result in order, test_tries.outcomes;
    else empty), "iterations" (the summary's ITERATIONS line for a run of iterations, test_tries.iterated_line; else None),
    "bundles" (a dictionary from "Class.test" to the bundle the test is in, "TextMouthiOSTests" or
    "TextMouthiOSUITests", or "" when neither the log nor the sources under `root` say),
    "failures" ("FAILED Class.test (Bundle) at path:line: message", for each failed case, the first message of the case,
    a time allowance's line counting as one; the parenthesis is left out where the bundle is not known),
    and "skips" ("Class.test: why", one for each skipped case, in the order met).
    When `run_timed_out` is True (or `cut_off` names a test), an unfinished test is named with CUT_OFF rather than UNFINISHED."""
    # An app log line that landed in the middle of a start or result line cut it in two (train 1125-1123: the class name
    # cut by "XPC connection interrupted"; train 1205-1453: "Tes" cut from "t Case", TL48): the lines are put back first.
    log_text = app_log_lines.rejoin(log_text)
    cases = {}
    modules = {}
    for module, owner, test, outcome in CASE_OBJC.findall(log_text):
        cases[f"{owner}.{test}"] = outcome
        # The test process names the bundle as the module of the class: the bundle's own name.
        if module in BUNDLES:
            modules[f"{owner}.{test}"] = module
    for owner, test, outcome in CASE_SWIFT.findall(log_text):
        cases[f"{owner}.{test}"] = outcome
    # A run of iterations runs every test that many times and retries none: every try counts, as on the Mac, so a test
    # that failed any try failed, though a later try passed.
    tried = test_tries.outcomes(log_text, iterations=True, unfinished_failed=True) if iterations > 1 else {}
    for name, outcome in tried.items():
        if outcome.result == "failed":
            cases[name] = "failed"
    # A test that started and has no outcome line is a failure, named: otherwise a crash in the middle of a test would show
    # only through the status and the count, and the summary would not say which test it was. In a run of iterations that
    # is a test with any try that started and never ended, though its other tries printed a result (test_tries counts such
    # a try as failed).
    unfinished = {name for name, outcome in tried.items() if outcome.unfinished}
    for module, owner, test in CASE_STARTED.findall(log_text):
        name = f"{owner}.{test}"
        if name not in cases or name in unfinished:
            cases[name] = "failed"
            unfinished.add(name)
            if module in BUNDLES:
                modules[name] = module
    # xcodebuild's verdict over the test's own last line: a test past its time allowance failed, and so did a test
    # xcodebuild lists as failing, though the test printed "passed" (the allowance's line is then the only other sign, or
    # there is none at all). Each test's first allowance line is kept as (where it is in the log, "(no location)", the
    # allowance), the form of first_error's entries below, so that the summary can give whichever message came first.
    timed_out = {}
    for match in CASE_TIMED_OUT.finditer(log_text):
        module, owner, test, allowance = match.groups()
        name = f"{owner}.{test}"
        cases[name] = "failed"
        timed_out.setdefault(name, (match.start(), "(no location)",
                                    f"exceeded execution time allowance of {allowance.strip()}"))
        if module in BUNDLES:
            modules[name] = module
    listed = set()
    for block in FAILING_TESTS.findall(log_text):
        for owner, test in FAILING_TEST.findall(block):
            name = f"{owner}.{test}"
            if cases.get(name) != "failed":
                cases[name] = "failed"
                listed.add(name)
    # xcodebuild's own form names no bundle, so a class it does not name there is looked up in the sources, all at once.
    found = ios_ui_tests.bundles_of({name.split(".", 1)[0] for name in cases if not modules.get(name)}, root)
    bundles = {name: modules.get(name) or found[name.split(".", 1)[0]] for name in cases}
    # Each test's first failure message, as (where it is in the log, "path:line", the message).
    first_error = {}
    for match in FAILURE_LINE.finditer(log_text):
        path, line, owner, test, message = match.groups()
        first_error.setdefault(f"{owner}.{test}", (match.start(), f"{relative(path, root)}:{line}",
                                                   message.strip()[:MESSAGE_LIMIT]))
    failures = []
    for name, outcome in cases.items():
        if outcome != "failed":
            continue
        # The test's first message in the log, its own failure or its time allowance, whichever came first (each entry
        # begins with its position): a failure before the allowance ran out is the cause (train 1130-2350: "The reader
        # never opened" 134 seconds in, then a teardown that hung past the allowance), and an error after it is the
        # allowance's doing, since its end of the test cut that short (train 1201-0330: "Timed out while evaluating UI
        # query"). Else why it has none.
        first = min((kept[name] for kept in (timed_out, first_error) if name in kept), default=None)
        if first:
            _, where, message = first
        else:
            where = "(no location)"
            if name in unfinished:
                message = CUT_OFF if run_timed_out or (cut_off and name in cut_off) else UNFINISHED
            else:
                message = LISTED_FAILING if name in listed else "failed"
        named = f"{name} ({bundles[name]})" if bundles[name] else name
        failures.append(f"FAILED {named} at {where}: {message}")
    why = {f"{owner}.{test}": reason.strip()[:MESSAGE_LIMIT] for owner, test, reason in SKIP_LINE.findall(log_text)}
    skips = [f"{name}: {why.get(name, 'no reason printed')}" for name, outcome in cases.items() if outcome == "skipped"]
    return {"cases": cases, "bundles": bundles, "failures": failures, "skips": skips,
            "tries": {name: outcome.results for name, outcome in tried.items()},
            "iterations": test_tries.iterated_line(tried)}


def bundle_results(parsed, bundle=None, every_try=False):
    """The outcomes ("passed", "failed", "skipped") of the tests of `bundle` (of both bundles, with None) that `parsed`
    (parse_results' answer) holds, one for each test; with `every_try`, one for each try of a run of iterations
    (parsed["tries"]), as the summary counts them, the Mac's way. A test with no tries read counts once, by its outcome.
    If a test's case outcome is "failed" (e.g. listed only under xcodebuild's "Failing tests:") while every try printed
    passed, its last try counts as "failed" so the summary never counts 0 failures beside a FAILED line (TL78)."""
    tries = parsed.get("tries", {}) if every_try else {}
    results = []
    for name, outcome in parsed["cases"].items():
        if bundle is not None and parsed["bundles"].get(name) != bundle:
            continue
        case_tries = tries.get(name) or (outcome,)
        if outcome == "failed" and "failed" not in case_tries:
            case_tries = (*case_tries[:-1], "failed")
        results.extend(case_tries)
    return results


# Uncaught Objective-C / CoreSimulator exception line in xcodebuild output (TL68, run 49049002238:
# "Uncaught Exception: Invalid parameter not satisfying: devicePair").
UNCAUGHT_EXCEPTION = re.compile(r"(?:Uncaught Exception: .+|Terminating app due to uncaught exception .+)")


def uncaught_exception_line(log_text):
    """The first uncaught-exception line in `log_text` (such as CoreSimulator's devicePair crash in TL68), or ""."""
    match = UNCAUGHT_EXCEPTION.search(log_text or "")
    return match.group(0).strip() if match else ""


def judge(status, timed_out, log_text, parsed, expected=0, expected_by_bundle=None):
    """(whether the run passed, the reasons it did not): xcodebuild exited 0 and printed TEST SUCCEEDED, the time limit
    did not stop it, no case failed, at least one test ran (a run of nothing is a mistake, not a pass), no test skipped
    because it makes sound (this script sets the variable that allows it, so such a skip means it never arrived), and,
    when `expected` is given, at least that many results came back (the tests the asked classes hold). With
    `expected_by_bundle` ({bundle: count}), each bundle must have given back at least its own count, so a unit test
    that is missing turns the run red even when the interface tests are all there, and the other way round; each reason
    names its bundle. When all unit tests went unrun, also reports it as a runner failure with any uncaught exception
    line from the log (TL68)."""
    reasons = []
    if timed_out:
        # Count how many asked-for tests never started before the time limit cut the run off.
        missing = (sum(max(0, held - len(bundle_results(parsed, bundle))) for bundle, held in expected_by_bundle.items())
                   if expected_by_bundle else max(0, expected - len(parsed["cases"])) if expected else 0)
        suffix = f" ({missing} test(s) had not run)" if missing else ""
        reasons.append(f"the run was cut off at its time limit{suffix}")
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
            if bundle == ios_ui_tests.UNIT_BUNDLE and came == 0:
                exc = uncaught_exception_line(log_text)
                detail = f": {exc}" if exc else ""
                reasons.append(f"runner failure: all {held} unit tests ({bundle}) went unrun{detail}")
    return not reasons, reasons


# The test a summary's FAILED line names, as Class.test.
FAILED_NAME = re.compile(r"^FAILED ([A-Za-z0-9_]+\.[A-Za-z0-9_]+)(?: |$)")


def failure_name(line):
    """The Class.test a summary's FAILED line names ("FAILED Class.test (Bundle) at where: message"), or "" for any other
    line."""
    match = FAILED_NAME.match(line)
    return match.group(1) if match else ""


def springboard_failures(parsed):
    """The tests (Class.test, in the summary's order) that parse_results' answer `parsed` says failed with XCTest's words
    for SpringBoard's crash as their first message. A test that failed on its own before SpringBoard crashed is not among
    them: its own failure came first, and is its cause."""
    return [failure_name(line) for line in parsed["failures"] if failure_name(line) and SPRINGBOARD_CRASH in line]


def read_crash_report(path):
    """(the header, the body) of the .ips crash report at `path`, two JSON objects, the header on the first line; None when
    the file cannot be read, or is not two objects (a report still being written, for one)."""
    try:
        header_text, _, body_text = path.read_text(encoding="utf-8", errors="replace").partition("\n")
        header, body = json.loads(header_text), json.loads(body_text)
    except (OSError, ValueError):
        return None
    return (header, body) if isinstance(header, dict) and isinstance(body, dict) else None


def springboard_reports(folder, since):
    """The SpringBoard crash reports in `folder` written at or after `since` (seconds since 1970), oldest first."""
    found = []
    for path in folder.glob("SpringBoard*.ips"):
        try:
            written = path.stat().st_mtime
        except OSError:
            continue  # gone since the folder was listed
        if written >= since:
            found.append((written, path))
    return [path for _, path in sorted(found)]


def crashed_thread(body):
    """The thread that crashed, from a crash report's body (its "threads" entry at "faultingThread"), or {} when the body
    does not say."""
    threads, index = body.get("threads"), body.get("faultingThread")
    if not isinstance(threads, list) or not isinstance(index, int) or not 0 <= index < len(threads):
        return {}
    return threads[index] if isinstance(threads[index], dict) else {}


def frame_symbols(thread, limit=None):
    """The symbols of a thread's frames, innermost first ("?" for a frame without one), at most `limit` of them."""
    frames = thread.get("frames")
    frames = frames[:limit] if isinstance(frames, list) else []
    return [frame.get("symbol", "?") if isinstance(frame, dict) else "?" for frame in frames]


def is_install_progress_crash(report):
    """Whether a crash report (read_crash_report's answer) is TL49's crash: SpringBoard's, with the crashed thread on
    LaunchServices' install-progress queue, inside its observer of an install's start. An unreadable report is not."""
    if not report:
        return False
    header, body = report
    if header.get("bundleID") not in SPRINGBOARD_IDS and header.get("app_name") not in SPRINGBOARD_IDS:
        return False
    thread = crashed_thread(body)
    return thread.get("queue") == INSTALL_PROGRESS_QUEUE and any(INSTALL_PROGRESS_METHOD in symbol
                                                                 for symbol in frame_symbols(thread))


def report_line(path, report):
    """The log's line for one SpringBoard report: its file, whether it is TL49's crash, its exception and when it was
    caught, and the crashed thread's queue and first frames."""
    if not report:
        return f"SPRINGBOARD_REPORT {path.name}: not readable as a crash report, so not TL49's crash"
    _, body = report
    exception = body.get("exception") if isinstance(body.get("exception"), dict) else {}
    thread = crashed_thread(body)
    kind = "TL49's crash" if is_install_progress_crash(report) else "not TL49's crash"
    return (f"SPRINGBOARD_REPORT {path.name}: {kind}; {exception.get('type', '?')} ({exception.get('signal', '?')}), "
            f"caught {body.get('captureTime', '?')}, on {thread.get('queue') or thread.get('name') or 'an unnamed thread'}: "
            f"{' < '.join(frame_symbols(thread, limit=8)) or 'no frames'}")


def rerun_plan(failed, reports):
    """(the tests to try again, why none is) for the tests `failed` that XCTest failed when SpringBoard crashed, given the
    job's SpringBoard reports `reports` ((path, read_crash_report's answer) pairs). They are tried again only when every
    report is TL49's crash and the reports are at least as many as the tests, so that each failure has its crash; else
    none is, and the words say why. No failed test: nothing to try, and no words."""
    if not failed:
        return [], ""
    others = [path.name for path, report in reports if not is_install_progress_crash(report)]
    if others:
        return [], f"SpringBoard crashed in another way than TL49's crash ({', '.join(others)}), so no test was tried again"
    if len(reports) < len(failed):
        return [], (f"{len(failed)} test(s) failed when SpringBoard crashed, and {len(reports)} SpringBoard report(s) "
                    f"showed TL49's crash, so no test was tried again")
    return list(failed), ""


def first_try_words(report_names):
    """The words a RETRIED line, or a second failure's FAILED line, gives the first try, with the reports that showed the
    crash."""
    return f"try 1 failed when SpringBoard crashed in Apple's install-progress code (TL49; {', '.join(report_names)})"


def merge_second_try(parsed, second, names, why):
    """parse_results' answer for the whole job once the tests `names` had a second try, from `parsed` (the first runs')
    and `second` (the second try's run alone). Each of `names` takes its second try's outcome. One that passed is no
    longer a failure, and gets a RETRIED line (under "retried"), so that it stays in sight. One that did anything else
    failed: failed again, gave no result, or skipped, which is no pass. It keeps a single FAILED line, its second try's,
    which ends with `why`, the first try's words."""
    names = set(names)
    cases = dict(parsed["cases"])
    failures = [line for line in parsed["failures"] if failure_name(line) not in names]
    retried = []
    # In the first runs' order, so that the lines come in the order the tests ran.
    for name in [name for name in parsed["cases"] if name in names]:
        bundle = parsed["bundles"].get(name, "")
        named = f"{name} ({bundle})" if bundle else name
        if second["cases"].get(name) == "passed":
            cases[name] = "passed"
            retried.append(f"RETRIED {named} passed on try 2 of 2: {why}")
            continue
        cases[name] = "failed"
        again = next((line for line in second["failures"] if failure_name(line) == name), None)
        if again is None:
            what = "skipped" if second["cases"].get(name) == "skipped" else "gave no result"
            again = f"FAILED {named} at (no location): {what}"
        failures.append(f"{again} (on try 2 of 2; {why})")
    return {**parsed, "cases": cases, "failures": failures, "retried": retried}


def bundle_line(parsed, bundle, asked):
    """The line of ios-ui-summary.txt that counts one bundle's tests: "Unit tests (TextMouthiOSTests): 19 ran, 0 skipped,
    0 failed", or "...: not asked" for a bundle no asked class is in."""
    kind = ios_ui_tests.BUNDLE_KIND[bundle]
    head = f"{kind[0].upper()}{kind[1:]} ({bundle}): "
    if bundle not in asked:
        return head + "not asked"
    outcomes = bundle_results(parsed, bundle, every_try=True)
    return head + f"{len(outcomes)} ran, {outcomes.count('skipped')} skipped, {outcomes.count('failed')} failed"


def summary_lines(verdict, parsed, seconds, setup_seconds, simulator, classes, reasons, asked=BUNDLES, run_limits=()):
    """The lines of ios-ui-summary.txt for a run that was made (see the module's comment for the form). `asked` holds the
    bundles the request asked for (both by default), so that a bundle left out says "not asked" and not "0 ran".
    `run_limits` holds one "Limit (...): ..." line for each xcodebuild run."""
    counts = bundle_results(parsed, every_try=True)
    failed, skipped = counts.count("failed"), counts.count("skipped")
    shown = ", ".join(classes) if classes else "every class"
    return [f"iOS UI tests: {verdict}",
            f"Executed {len(counts)} tests, with {skipped} tests skipped and {failed} failures (0 unexpected) "
            f"in {seconds:.3f} ({seconds:.3f}) seconds",
            *[bundle_line(parsed, bundle, asked) for bundle in BUNDLES],
            f"Classes: {shown}", f"Simulator: {simulator}",
            f"Sound: allowed ({SOUND_VARIABLE}=1, set by this script alone, so the interface tests press Play and type)",
            f"Minutes: {(seconds + setup_seconds) / 60:.1f} (the simulator's set-up took {setup_seconds / 60:.1f})",
            *run_limits,
            # A test that passed on a second try (merge_second_try) is listed after the failures, so it stays in sight,
            # and a run of iterations says it was one.
            *parsed["failures"], *parsed.get("retried", []), *filter(None, [parsed.get("iterations")]),
            *[f"Skipped {line}" for line in parsed["skips"]],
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


def split_by_bundle(classes, root=ROOT):
    """(the unit classes, the interface classes) of `classes`, each in the order given; a `Class/testMethod` goes with its
    class's bundle."""
    classes = list(classes)  # read twice below: once for the bundles, once in order
    found = ios_ui_tests.bundles_of(classes, root)
    unit, interface = [], []
    for name in classes:
        (interface if found[name] == ios_ui_tests.UI_BUNDLE else unit).append(name)
    return unit, interface


class Run(NamedTuple):
    """One xcodebuild run of the tests (see planned_runs)."""

    # The bundles the run holds; with no class named, it runs them whole.
    bundles: tuple
    # The classes (or `Class/testMethod`s) the run names, each as -only-testing; none for whole bundles.
    classes: list
    # Where the run writes its result bundle.
    result_bundle: Path
    # Whether the run is one of the late runs, which begin once the simulator is calm (the first of them waits for that; see
    # wait_until_calm).
    late: bool
    # Whether the run begins by handing off the host app of the run before it (hand_off): the interface run that follows the
    # voice tests' run. The unit tests' host app must be gone before an interface test launches the app (TL51).
    handoff_first: bool = False


def planned_runs(named, asked, out, root=ROOT):
    """The xcodebuild runs (Run), in order: an early run of the unit tests, which need nothing of the simulator's first
    minutes and so are run in them, and the late runs, which wait for those minutes to pass: the unit tests that write with
    the system's voices (ios_ui_tests.voice_classes) and the interface tests. The voice tests wait on the simulator's voice
    service, as the interface tests' app does: in the merge suite of December 1, 2026 (run 46696909334, job 2 of 4, first
    attempt) SpeechRenderCompletenessTests began 9.6 minutes after the boot and its voice lookup waited 6.6 minutes, past
    its 5-minute allowance (TL38). When the late runs hold both, the voice tests have a run of their own and the interface
    run follows them with a handoff of the voice tests' host app (TL51: in one xcodebuild run, the host stayed alive past
    the first interface launch, which failed on it in train 1206-2321). Tests of one kind alone are one run. `named` empty
    means the whole bundles `asked`, each in a run of its own; when they hold a voice test, each run names its classes
    instead. The last run writes ios-ui-result.xcresult, and the runs before it ios-unit-result.xcresult (UNIT_RESULT, the
    one the workflow uploads), or, when the unit tests are two runs, a bundle each (merge_result_bundles makes UNIT_RESULT
    of them)."""
    unit_bundle, ui_bundle = ios_ui_tests.UNIT_BUNDLE, ios_ui_tests.UI_BUNDLE
    voices = set(ios_ui_tests.voice_classes(root))
    if not named and not voices:
        # The whole bundles, none of whose tests uses the voices: the unit bundle, then the interface bundle, each whole.
        runs = [Run((bundle,), [], out / UI_RESULT, bundle == ui_bundle) for bundle in BUNDLES if bundle in asked]
    else:
        if named:
            unit, interface = split_by_bundle(named, root)
        else:
            unit = ios_ui_tests.unit_classes(root) if unit_bundle in asked else []
            interface = ios_ui_tests.ui_classes(root) if ui_bundle in asked else []
        early = [name for name in unit if ios_ui_tests.shard.class_of(name) not in voices]
        late_unit = [name for name in unit if ios_ui_tests.shard.class_of(name) in voices]
        runs = [Run((unit_bundle,), early, out / UI_RESULT, False)] if early else []
        if late_unit and interface:
            # The voice tests, then the interface tests after a handoff.
            runs += [Run((unit_bundle,), late_unit, out / UI_RESULT, True),
                     Run((ui_bundle,), interface, out / UI_RESULT, True, handoff_first=True)]
        elif late_unit or interface:
            runs.append(Run((unit_bundle,) if late_unit else (ui_bundle,), late_unit or interface, out / UI_RESULT, True))
    # The last run writes ios-ui-result.xcresult; the unit runs before it write ios-unit-result.xcresult, or (an early run
    # and a voice run) a bundle each, from which merge_result_bundles makes it.
    earlier = runs[:-1]
    names = [UNIT_RESULT] if len(earlier) == 1 else [UNIT_EARLY_RESULT, UNIT_VOICE_RESULT]
    return [run._replace(result_bundle=out / name) for run, name in zip(earlier, names)] + runs[-1:]


def interface_need_seconds(classes, root=ROOT):
    """The seconds of the step the late run of `classes` (the interface tests, and the unit tests that write with the
    system's voices) is left: their recorded times (ios-class-times.json, or their size where it has none) times
    INTERFACE_TIME_MARGIN, and the run's start-up."""
    estimated = ios_ui_tests.estimated_seconds(classes, root)
    return sum(estimated.values()) * INTERFACE_TIME_MARGIN + INTERFACE_RUN_OVERHEAD_MINUTES * 60


def run_need_seconds(run, root=ROOT):
    """The seconds of the step one late run (Run) is left: interface_need_seconds of its classes (all the interface classes
    when it runs that bundle whole), so each late run counts its own start-up."""
    return interface_need_seconds(run.classes or ios_ui_tests.ui_classes(root), root)


def run_recorded_seconds(run, root=ROOT):
    """The sum of the recorded times (ios_ui_tests.estimated_seconds) of `run`'s classes (all classes of its bundle when
    `run.classes` is empty)."""
    classes = run.classes
    if not classes:
        classes = (ios_ui_tests.ui_classes(root) if run.bundles == (ios_ui_tests.UI_BUNDLE,)
                   else ios_ui_tests.unit_classes(root) if run.bundles == (ios_ui_tests.UNIT_BUNDLE,)
                   else ios_ui_tests.all_classes(root))
    return sum(ios_ui_tests.estimated_seconds(classes, root).values())


class TimeDivision(NamedTuple):
    """How a step's remaining time is divided between an early unit run and the late runs after it (see divide_step_time)."""

    # The minutes the early unit run may take.
    unit_minutes: float
    # The minutes kept for the late runs (voice tests and interface tests).
    late_kept_minutes: float
    # Whether the unit run fits its needed time while the late runs keep at least their recorded time and start-up.
    fits: bool
    # What sets `unit_minutes`, in words for the log and summary.
    why: str


def divide_step_time(unit_seconds, late_seconds, late_runs=1, remaining_seconds=None,
                     limit_minutes=DEFAULT_LIMIT_MINUTES, setup_minutes=1.5):
    """Divides a step's remaining time between the early unit run (`unit_seconds`) and the `late_runs` late runs after it
    (`late_seconds` of voice and interface tests), without side effects. The unit run gets at least its start-up
    (UNIT_RUN_START_MINUTES) and its recorded time times UNIT_TIME_MARGIN, as long as the late runs keep their recorded time
    and their start-up (INTERFACE_RUN_OVERHEAD_MINUTES each): their generous INTERFACE_TIME_MARGIN gives way first, never
    below 1.0 times the recorded time. When even that leaves too little for the unit run, `fits` is False. LEAST_TEST_MINUTES
    stays a floor only for a slow set-up."""
    remaining = (STEP_BUDGET_MINUTES * 60 - setup_minutes * 60 - KILL_GRACE_SECONDS
                 if remaining_seconds is None else remaining_seconds)
    late_overhead = late_runs * INTERFACE_RUN_OVERHEAD_MINUTES * 60 if late_runs > 0 else 0.0
    late_generous = late_seconds * INTERFACE_TIME_MARGIN + late_overhead if late_runs > 0 else 0.0
    late_bare = late_seconds + late_overhead if late_runs > 0 else 0.0
    unit_need = unit_seconds * UNIT_TIME_MARGIN + UNIT_RUN_START_MINUTES * 60 if unit_seconds > 0 else 0.0
    spare_generous = remaining - late_generous
    spare_bare = remaining - late_bare
    # Plenty of room even with the late runs' generous 1.25x margin.
    if spare_generous >= unit_need and spare_generous >= LEAST_TEST_MINUTES * 60:
        if spare_generous / 60 >= limit_minutes:
            return TimeDivision(limit_minutes, late_generous / 60, unit_need <= limit_minutes * 60,
                                f"the run's {limit_minutes:g}-minute limit")
        why = (f"the step's remaining time less {late_generous / 60:.1f} minutes kept for the late runs "
               f"(with {INTERFACE_TIME_MARGIN:g}x margin)" if late_runs > 0 else "the step's remaining time")
        return TimeDivision(spare_generous / 60, late_generous / 60, unit_need <= limit_minutes * 60, why)
    # The late runs' 1.25x margin gives way so the unit run keeps its needed time, never pushing late runs below 1.0x + start-up.
    if spare_bare >= unit_need and (unit_need > 0 or spare_bare >= LEAST_TEST_MINUTES * 60):
        target = min(max(unit_need, LEAST_TEST_MINUTES * 60), spare_bare)
        unit_minutes = min(limit_minutes, target / 60)
        late_kept = (remaining - unit_minutes * 60) / 60
        fits = unit_need <= limit_minutes * 60
        if target / 60 >= limit_minutes:
            why = f"the run's {limit_minutes:g}-minute limit"
        elif target == unit_need:
            why = (f"the unit tests' {unit_seconds / 60:.1f}-minute estimate with {UNIT_TIME_MARGIN:g}x margin and their start "
                   f"(leaving {late_kept:.1f} minutes for the late runs, down from {late_generous / 60:.1f})")
        else:
            why = (f"the {LEAST_TEST_MINUTES}-minute floor "
                   f"(leaving {late_kept:.1f} minutes for the late runs, down from {late_generous / 60:.1f})")
        return TimeDivision(unit_minutes, late_kept, fits, why)
    # Even giving up the late runs' whole margin down to 1.0x does not fit the unit run's needed time (or set-up was slow).
    unit_minutes = min(limit_minutes, max(spare_bare / 60, LEAST_TEST_MINUTES))
    late_kept = max(0.0, (remaining - unit_minutes * 60) / 60)
    if spare_bare / 60 < LEAST_TEST_MINUTES:
        why = (f"the {LEAST_TEST_MINUTES}-minute floor (the step's remaining time less the late runs' "
               f"{late_bare / 60:.1f}-minute minimum left {spare_bare / 60:.1f} minutes)")
    else:
        why = (f"the step's remaining time less the late runs' {late_bare / 60:.1f}-minute minimum "
               f"(short of the unit tests' {unit_need / 60:.1f}-minute need)")
    return TimeDivision(unit_minutes, late_kept, False, why)


def late_run_limit(remaining_seconds, later_need_seconds, limit_minutes=DEFAULT_LIMIT_MINUTES):
    """(the minutes a late run may take, what sets that limit), leaving `later_need_seconds` for any late run after it."""
    room = remaining_seconds - later_need_seconds
    if limit_minutes <= max(room / 60, LEAST_TEST_MINUTES):
        return limit_minutes, f"the run's {limit_minutes:g}-minute limit"
    if room / 60 < LEAST_TEST_MINUTES:
        return LEAST_TEST_MINUTES, f"the {LEAST_TEST_MINUTES}-minute floor (the step left {room / 60:.1f} minutes)"
    if later_need_seconds > 0:
        return room / 60, f"the step's remaining time less {later_need_seconds / 60:.1f} minutes kept for the interface tests"
    return room / 60, "the step's remaining time"


def run_label(run, runs):
    """A short name for `run` among `runs`, for the log's RUN_LIMIT line and the summary's Limit line."""
    if not run.late:
        has_voice = any(other.late and ios_ui_tests.UNIT_BUNDLE in other.bundles for other in runs)
        return "early unit tests" if has_voice else "unit tests"
    if run.bundles == (ios_ui_tests.UNIT_BUNDLE,):
        return "voice unit tests"
    if run.bundles == (ios_ui_tests.UI_BUNDLE,):
        return "interface tests"
    return "all tests"


class SettleLimit(NamedTuple):
    """The longest the late runs may wait for the simulator to be calm (see settle_limit)."""

    # How long, in seconds from now; 0 when no wait fits, or none is needed any more.
    seconds: float
    # What sets that limit, in the words the log's SETTLE line gives when the wait reaches it.
    why: str


def settle_limit(boot_done, now, left_seconds, need_seconds, settle_minutes=SETTLE_MINUTES):
    """The longest the interface tests wait to begin (SettleLimit): until `settle_minutes` after the simulator's boot was done
    (`boot_done` and `now` in seconds since 1970), but never so long that less than `need_seconds` of the step's
    `left_seconds` remain for them. 0 when the boot is far enough behind, or no wait fits."""
    settled, spare = boot_done + settle_minutes * 60 - now, left_seconds - need_seconds
    if spare < settled:
        return SettleLimit(max(0.0, spare), "the step leaves no longer wait")
    return SettleLimit(max(0.0, settled), f"{settle_minutes} minutes after the boot is the longest wait")


class Settled(NamedTuple):
    """How a wait for the simulator ended (see wait_until_calm)."""

    # How long the wait was, in seconds.
    waited: float
    # Whether it ended because the simulator was calm, and not at its limit.
    calm: bool
    # The runner's one-minute load at the end, or None when it could not be read.
    load: Optional[float]


def busiest_line(after_boot):
    """The log's line of the runner's busiest programs, `after_boot` seconds after the simulator's boot."""
    return f"BUSIEST {after_boot / 60:.1f} minutes after the boot: {quiet_simulator.busiest()}"


def wait_until_calm(limit_seconds, floor_seconds=0.0, read=os.getloadavg, clock=time.monotonic, pause=time.sleep):
    """Waits until the simulator is calm: until the runner's one-minute load has stayed under CALM_LOAD for CALM_SECONDS, read
    every CALM_POLL_SECONDS, with no reading before `floor_seconds` counted. It ends at `limit_seconds` whatever the load is.
    A load that cannot be read counts as a busy one. Returns how it ended (Settled). `read`, `clock` and `pause` stand in for
    the load and the time, so that a test need not wait."""
    began = clock()
    calm_since = None  # when the load was first read under CALM_LOAD, with no higher reading since
    while True:
        waited = clock() - began
        try:
            load = read()[0]
        except OSError:
            load = None
        if load is None or load >= CALM_LOAD or waited < floor_seconds:
            calm_since = None
        elif calm_since is None:
            calm_since = waited
        calm = calm_since is not None and waited - calm_since >= CALM_SECONDS
        if calm or waited >= limit_seconds:
            return Settled(waited, calm, load)
        # Never past the limit: the last pause is cut to end there.
        pause(min(CALM_POLL_SECONDS, limit_seconds - waited))


def settle_line(settled, limit, after_boot, left_seconds):
    """The log's line of the wait before the late run: how long it was and why it ended (`settled`, and `limit`'s words when it
    reached its limit), how long after the boot the run begins, and the time the step leaves it (both in seconds)."""
    load = "unknown" if settled.load is None else f"{settled.load:.1f}"
    why = (f"the simulator was calm (the load stayed under {CALM_LOAD} for {CALM_SECONDS} seconds, and was {load})" if settled.calm
           else f"{limit.why} (the load was {load})")
    return (f"SETTLE waited {settled.waited / 60:.1f} minutes: {why}; the late run (interface and voice tests) begins "
            f"{after_boot / 60:.1f} minutes after the simulator's boot, with {left_seconds / 60:.1f} minutes of the step left")


# MARK: - The Handoff Between the Voice Tests and the Interface Tests (TL51)

# A running app's line in `launchctl list` inside the simulator: its PID, its status, and its label, "UIKitApplication:<bundle
# id>[0x1a2b][rb-legacy]" (older runtimes: "application.<bundle id>.<numbers>"). The bundle id must end there, so that the
# interface tests' runner (its own bundle id, which begins with the app's) and the app's extensions are not the app.
def app_pids(listing, bundle_id=APP_BUNDLE_ID):
    """The process ids of the app `bundle_id` in `listing`, the text of `launchctl list` run inside the simulator: the lines
    whose first column is a number (a loaded job that is not running has "-") and whose label names the app."""
    label = re.compile(r"(?:UIKitApplication:|application\.)" + re.escape(bundle_id) + r"(?:\[|\.\d|$)")
    return [pid for name, pid in quiet_simulator.launchd_list(listing).items() if pid is not None and label.match(name)]


def running_pids(udid, bundle_id=APP_BUNDLE_ID):
    """(the process ids of the app in the simulator `udid`, "") from the simulator's own process list, or (None, why) when the
    list could not be read: simctl did not answer, or launchctl failed."""
    try:
        listed = simctl("spawn", udid, "launchctl", "list", tolerate_timeout=True)
    except SimulatorFailure as failure:
        return None, str(failure)
    if listed.returncode != 0:
        return None, f"launchctl list answered {listed.returncode}: {(listed.stderr or listed.stdout).strip()[-200:]}"
    return app_pids(listed.stdout, bundle_id), ""


def hand_off(udid, log, limit_seconds=HANDOFF_SECONDS, clock=time.monotonic, pause=time.sleep):
    """Ends the voice tests' host app before the interface run, and writes one HANDOFF line to `log` saying what happened
    (TL51). xcodebuild leaves the unit tests' host app running when its run ends, and the interface run's first launch of
    the app has to end it: in train 1206-2321 that launch failed, "Failed to get background assertion for target app with
    pid 60025", the pid of the voice tests' host, alive 23 seconds after its tests ended. So: `simctl terminate` (an app that
    is not running answers with an error, which is fine), then a wait of up to `limit_seconds` until the simulator's process
    list holds no process of the app. At the limit the interface run starts anyway, and the line says so. Nothing here fails
    the job: whatever the answer, the line holds it. Returns whether the app is known to be gone. `clock` and `pause` stand in
    for the time, so that a test need not wait."""
    before, _ = running_pids(udid)
    began = clock()
    try:
        ended = simctl("terminate", udid, APP_BUNDLE_ID, tolerate_timeout=True)
        # simctl answers a missing app in four lines; the log's line holds them as one.
        said = "" if ended.returncode == 0 else " ".join((ended.stderr or ended.stdout).split())[-200:] or f"status {ended.returncode}"
    except SimulatorFailure as failure:
        said = str(failure)
    while True:
        pids, why = running_pids(udid)
        waited = clock() - began
        # Done when the list is read and holds no process of the app, or cannot be read (waiting would not mend that), or
        # the limit has passed.
        if not pids or waited >= limit_seconds:
            break
        pause(HANDOFF_POLL_SECONDS)
    if pids is None:
        outcome = f"{pid_words(before)} could not be looked for ({why}); the interface run starts anyway"
    elif pids:
        outcome = f"{pid_words(pids)} still running after {waited:.0f} s; the interface run starts anyway"
    elif before == []:
        outcome = f" was not in the simulator's process list before simctl terminate (gone at {waited:.1f} s)"
    else:
        outcome = f"{pid_words(before)} ended {waited:.1f} s after simctl terminate"
    log.write(f"HANDOFF the voice tests' host app{outcome}" + (f"; simctl terminate said: {said}" if said else "") + "\n")
    log.flush()
    return pids == []


def pid_words(pids):
    """" (pid 60025)" for a handoff line, or "" when no process is known; a leading space joins it to the words before."""
    return f" (pid {', '.join(map(str, pids))})" if pids else ""


def merge_result_bundles(parts, final, log, run=subprocess.run):
    """Makes the bundle `final` (UNIT_RESULT, which the workflow uploads) of the unit runs' bundles `parts`, and writes one
    RESULT_BUNDLES line to `log`: `xcresulttool merge` of the ones that exist, and the merged bundle's test count read back,
    which shows that it holds both runs. A bundle that is missing (a run stopped at its limit writes none) or a merge that
    fails never fails the job, since the bundle is only for looking into a failure: `final` is then the first bundle there is,
    renamed (nothing is deleted), and the line says so. `run` stands in for subprocess.run."""
    present = [part for part in parts if part.exists()]
    absent = [part.name for part in parts if part not in present]
    if final.exists() or not present:
        log.write("RESULT_BUNDLES none made: " + (f"{final.name} exists already" if final.exists()
                                                  else f"{', '.join(absent)} was not written") + "\n")
        return False
    why = f"{', '.join(absent)} was not written" if absent else ""
    if not why:
        try:
            merged = run(["xcrun", "xcresulttool", "merge", *map(str, present), "--output-path", str(final)],
                         capture_output=True, text=True, timeout=MERGE_SECONDS)
            if merged.returncode != 0 or not final.exists():
                why = f"xcresulttool merge answered {merged.returncode}: {(merged.stderr or merged.stdout).strip()[-300:]}"
        except (subprocess.TimeoutExpired, OSError) as failure:
            why = f"xcresulttool merge could not finish: {failure}"
    if not why:
        log.write(f"RESULT_BUNDLES merged {' and '.join(part.name for part in present)} into {final.name}; "
                  f"{bundle_test_count(final, run)}\n")
        return True
    # The first bundle there is stands as the unit tests' bundle; the rest stay beside it, not uploaded.
    if final.exists():
        # A merge that failed after it began its output: the half-made bundle is all that can be uploaded.
        log.write(f"RESULT_BUNDLES {final.name} is a partial merge: {why}; {', '.join(part.name for part in present)} stay beside it\n")
        return False
    present[0].rename(final)
    beside = f"; {', '.join(part.name for part in present[1:])} stays beside it, not uploaded" if present[1:] else ""
    log.write(f"RESULT_BUNDLES {final.name} is {present[0].name} alone: {why}{beside}\n")
    return False


def bundle_test_count(bundle, run=subprocess.run):
    """What xcresulttool says of the tests `bundle` holds, in words for a log line ("holds 120 tests, 120 passed"), or why it
    could not say."""
    try:
        read = run(["xcrun", "xcresulttool", "get", "test-results", "summary", "--path", str(bundle), "--compact"],
                   capture_output=True, text=True, timeout=MERGE_SECONDS)
        summary = json.loads(read.stdout)
        return f"it holds {summary['totalTestCount']} tests, {summary['passedTests']} passed, {summary['failedTests']} failed"
    except (subprocess.TimeoutExpired, OSError, ValueError, KeyError, TypeError) as failure:
        return f"its summary could not be read ({type(failure).__name__}: {failure})"


def run_tests(command, log, limit_minutes, request=None):
    """Runs `command` with its whole output appended to `log`, in the environment `request` calls for (test_environment);
    returns (its exit status, whether the limit stopped it). A run past the limit is asked to end, then killed
    KILL_GRACE_SECONDS later."""
    process = subprocess.Popen(command, cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, env=test_environment(request))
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


def collect_diagnostics(udid, out, log, limit_seconds, clock=time.monotonic):
    """Collects the diagnostics of the simulator `udid` after a run that failed, as xcodebuild would have (see "The simulator's
    diagnostics" in the module's comment), into the folder DIAGNOSTICS_FOLDER of the last run's result bundle: the workflow
    uploads that bundle of a failed job, and Xcode's tools read it as before with one folder more in it. Without the bundle they
    go into `out`, which a shared list's part keeps whole. It stops at `limit_seconds`, and nothing here fails the job: one
    DIAGNOSTICS line in `log` says what came of it. `clock` stands in for the time."""
    bundle, began = out / UI_RESULT, clock()
    folder = (bundle if bundle.is_dir() else out) / DIAGNOSTICS_FOLDER
    try:
        folder.mkdir()
        # -b: no Finder window at the end.
        done = simctl("diagnose", "-b", "--no-archive", f"--udid={udid}", f"--output={folder}", timeout=limit_seconds,
                      tolerate_timeout=True)
        problem = "" if done.returncode == 0 else " ".join((done.stderr or done.stdout).split())[-300:] or f"status {done.returncode}"
    except (SimulatorFailure, OSError) as failure:
        problem = str(failure)
    log.write(f"DIAGNOSTICS {'not all ' if problem else ''}in {folder.relative_to(out)} after {clock() - began:.0f} s"
              + (f": {problem}" if problem else "") + "\n")


class SecondTry(NamedTuple):
    """What the second try for SpringBoard's crash did (try_again; see the module's comment)."""

    # The tests tried again (Class.test), in the order they failed; none when there was no second try.
    tests: list
    # The words each RETRIED or FAILED line gives the first try (first_try_words), when there was a second try.
    words: str
    # Why there was none though a test failed when SpringBoard crashed (rerun_plan's words, or the step's time); "" else.
    why_not: str
    # The second run's exit status, and whether its limit stopped it (0 and False when there was no second run).
    status: int
    timed_out: bool
    # Where the second try's part of the log begins, in bytes: the log's length after the first runs when there was none.
    begins: int


def log_size(log):
    """How many bytes `log` holds, its own lines and xcodebuild's output together (both write through its descriptor)."""
    log.flush()
    return os.fstat(log.fileno()).st_size


def wait_for_report(seconds):
    """Waits `seconds` for a crash report to be written (a function of its own, so a test can stand in for it)."""
    time.sleep(seconds)


def gather_reports(count, since, wait_seconds):
    """The SpringBoard reports written since `since` (seconds since 1970), as (path, read_crash_report's answer) pairs,
    once at least `count` of them are there and each reads whole, or once `wait_seconds` have passed. The runner writes a
    report a while after its crash (TL49's 90 seconds after), and a report still being written does not read yet."""
    waited = 0
    while True:
        reports = [(path, read_crash_report(path)) for path in springboard_reports(CRASH_REPORTS, since)]
        if (len(reports) >= count and all(report for _, report in reports)) or waited >= wait_seconds:
            return reports
        wait_for_report(REPORT_POLL_SECONDS)
        waited += REPORT_POLL_SECONDS


def try_again(log, out, since, started, udid, derived_data, limit_minutes, iterations=1, request=None):
    """The second try for SpringBoard's crash (see the module's comment), after the first runs, whose output `log` holds.
    When tests failed with XCTest's words for SpringBoard's crash, it waits for the job's SpringBoard reports (those
    written since `since`, when the job began) and writes each one's line to the log. When rerun_plan allows it and the
    step has time left (`started` is when the step began, by time.monotonic), it runs those tests once more, each by name,
    with their output after a RERUN_MARKER line, no longer than `limit_minutes`, and in the environment `request` calls
    for, as the first runs were. A request that runs each test `iterations` times (more than one: a flaky hunt) gets no
    second try, as it gets no Xcode retry: it counts every failure. Returns a SecondTry."""
    begins = log_size(log)
    text = (out / "ios-ui.log").read_text(encoding="utf-8", errors="replace")
    # Most jobs never see SpringBoard crash, and their log is not read a second time.
    failed = springboard_failures(parse_results(text)) if SPRINGBOARD_CRASH in text else []
    if not failed:
        return SecondTry([], "", "", 0, False, begins)
    if iterations > 1:
        why_not = (f"the request runs each test {iterations} times (test_iterations) to count every failure, so no test "
                   f"was tried again")
        log.write(f"SECOND_TRY none: {why_not}\n")
        return SecondTry([], "", why_not, 0, False, log_size(log))

    def left():
        """The seconds the step has left for a run, its end's grace kept back."""
        return STEP_BUDGET_MINUTES * 60 - (time.monotonic() - started) - KILL_GRACE_SECONDS

    # The wait for the reports never takes the time a second run needs.
    reports = gather_reports(len(failed), since, max(0.0, min(REPORT_WAIT_SECONDS, left() - LEAST_TEST_MINUTES * 60)))
    for path, report in reports:
        log.write(report_line(path, report) + "\n")
    tests, why_not = rerun_plan(failed, reports)
    if tests and left() < LEAST_TEST_MINUTES * 60:
        tests, why_not = [], f"the step had {left() / 60:.1f} minutes left, too few for a second try (TL49)"
    if not tests:
        log.write(f"SECOND_TRY none: {why_not}\n")
        return SecondTry([], "", why_not, 0, False, log_size(log))
    words = first_try_words([path.name for path, _ in reports])
    # A line of its own, after whatever the last run printed, so that the log divides at it.
    begins = log_size(log)
    log.write(f"\n{RERUN_MARKER} {' '.join(tests)}: {words}\n")
    log.flush()
    command = test_command(udid, derived_data, out / RERUN_BUNDLE, [name.replace(".", "/", 1) for name in tests])
    print("command:", " ".join(command), flush=True)
    status, timed_out = run_tests(command, log, min(limit_minutes, left() / 60), request)
    return SecondTry(tests, words, "", status, timed_out, begins)


def status_after_second_try(results, segments, second, passed_again):
    """The job's xcodebuild status once a second try has run. It is 0 when the second run ended 0 within its limit, and
    every first run that did not end 0 failed only by tests that then passed (`passed_again`) and was not stopped at its
    limit; else the first runs' own status (the first that was not 0). `results` holds each first run's (status, timed out)
    and `segments` its part of the log: a run that ended badly with no test failure (xcodebuild's own error) is no test's
    doing, and stays a failure."""
    first = next((status for status, _ in results if status), 0)
    if second.status != 0 or second.timed_out:
        return first
    for (status, timed_out), segment in zip(results, segments):
        if status == 0:
            continue
        own = {failure_name(line) for line in parse_results(segment)["failures"]}
        if timed_out or not own or not own <= passed_again:
            return first
    return 0


@ios_ui_tests.one_reading()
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
    quiet = quiet_simulator.wanted_off(request)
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
    # All that is read of the sources is read before the boot: the simulator's first work leaves the runner no time for it.
    runs = planned_runs(named, asked, out, ROOT)
    # The time the late runs are left, from their classes (all the interface classes when a run has that bundle whole), each
    # with its own start-up.
    need = sum(run_need_seconds(run, ROOT) for run in runs if run.late)
    started = time.monotonic()
    boot_began = time.time()
    # One fresh handle serves the set-up's notes and xcodebuild's output, which writes through the same file. It is opened
    # to write, not to append, so that a folder used before cannot lend this run an old run's results.
    with open(out / "ios-ui.log", "w", encoding="utf-8") as log:
        try:
            udid, simulator = ready_simulator(log, quiet)
        except SimulatorFailure as failure:
            log.write(f"simulator set-up failed: {failure}\n")
            # What the devices were doing when it failed.
            try:
                log.write(f"$ xcrun simctl list devices booted\n{simctl('list', 'devices', 'booted').stdout}\n")
            except SimulatorFailure as again:
                log.write(f"(and the devices could not be listed: {again})\n")
            return finish(not_run_lines("FAILED", f"{SIMULATOR_NOT_READY}: {failure}: no test was run"), 1)
        boot_done = time.time()
        log.write(boot_line(boot_began, boot_done) + "\n")
        log.flush()
        setup_seconds = time.monotonic() - started
        # The tests get what the step has left, never more than they were asked to take.
        left = STEP_BUDGET_MINUTES - (setup_seconds + KILL_GRACE_SECONDS) / 60
        if left < LEAST_TEST_MINUTES:
            return finish(not_run_lines("FAILED", f"the simulator's set-up took {setup_seconds / 60:.1f} minutes, leaving "
                                        f"{left:.1f} of the step's {STEP_BUDGET_MINUTES} for the tests"), 1)
        began = time.monotonic()
        # The runner's load, read while the tests run and written after them, so no line of it lands inside xcodebuild's.
        samples, stop = [], threading.Event()
        sampler = threading.Thread(target=sample_load, args=(stop, samples), daemon=True)
        sampler.start()
        status, timed_out = 0, False
        # Each run's (status, whether its limit stopped it), where its output begins in the log, and its Limit summary line.
        results, starts, run_limits = [], [], []
        settled = False
        for index, run in enumerate(runs):
            if run.handoff_first:
                # The voice tests' host app ends before the interface run's first launch (TL51).
                hand_off(udid, log)
            remaining = STEP_BUDGET_MINUTES * 60 - (time.monotonic() - started) - KILL_GRACE_SECONDS
            if run.late and not settled:
                # The first late run waits until the simulator is calm, as long as the step leaves room.
                log.write(busiest_line(time.time() - boot_done) + "\n")
                limit = settle_limit(boot_done, time.time(), remaining, need, settle_minutes=SETTLE_MINUTES)
                wait = wait_until_calm(limit.seconds, boot_done + CALM_FLOOR_MINUTES * 60 - time.time())
                remaining -= wait.waited
                log.write(settle_line(wait, limit, time.time() - boot_done, remaining) + "\n")
                if not wait.calm:
                    log.write(busiest_line(time.time() - boot_done) + "\n")
                # Asked only now, because launchd gives no answer in the first minutes. What the answer takes is the step's
                # time, so it comes out of the late runs'.
                asked_at = time.monotonic()
                log.write(f"QUIET_SERVICES {quiet_simulator.check(udid, simctl, quiet)}\n")
                remaining -= time.monotonic() - asked_at
                log.flush()
                settled = True
            later_late = [later for later in runs[index + 1:] if later.late]
            if not run.late:
                # Early unit run: divide_step_time lets the late runs' 1.25x margin give way before cutting off unit tests.
                division = divide_step_time(run_recorded_seconds(run, ROOT),
                                            sum(run_recorded_seconds(later, ROOT) for later in later_late),
                                            len(later_late), remaining_seconds=remaining, limit_minutes=args.limit_minutes)
                limit_minutes, limit_why = division.unit_minutes, division.why
            else:
                later_need = sum(run_need_seconds(later, ROOT) for later in later_late)
                limit_minutes, limit_why = late_run_limit(remaining, later_need, args.limit_minutes)
            label = run_label(run, runs)
            log.write(f"RUN_LIMIT {label}: {limit_minutes:.1f} minutes ({limit_why})\n")
            log.flush()
            run_limits.append(f"Limit ({label}): {limit_minutes:.1f} minutes ({limit_why})")
            command = test_command(udid, ROOT / args.derived_data, run.result_bundle, run.classes,
                                   iterations=iterations_of(request), bundles=run.bundles)
            print("command:", " ".join(command), flush=True)
            starts.append(log_size(log))
            run_status, run_timed_out = run_tests(command, log, limit_minutes, request)
            if run_timed_out:
                log.write(f"RUN_CUT_OFF {label}: stopped at its {limit_minutes:.1f}-minute limit\n")
                log.flush()
            results.append((run_status, run_timed_out))
            # The verdict is of every run: one that failed, or was stopped, fails them all.
            status = status or run_status
            timed_out = timed_out or run_timed_out
        if not settled:
            log.write("QUIET_SERVICES NOT CHECKED: no test of this job waits for a calm simulator\n")
        # Two runs of the unit tests (the early run and the voice tests') have two bundles, of which the workflow uploads one.
        if len(runs) > 2:
            merge_result_bundles([run.result_bundle for run in runs[:-1]], out / UNIT_RESULT, log)
        # A test XCTest failed because SpringBoard crashed in TL49's way gets a second try. Never after a run its limit
        # stopped: the tests it cut off fail the job whatever a second try did.
        if timed_out:
            second = SecondTry([], "", "", 0, False, log_size(log))
        else:
            second = try_again(log, out, boot_began, started, udid, ROOT / args.derived_data, args.limit_minutes,
                               iterations=iterations_of(request), request=request)
        stop.set()
        sampler.join(timeout=5)
        seconds = time.monotonic() - began
        log.write(load_line(list(samples), boot_began) + "\n")
        # What the step has left, less a minute to write the results in.
        left_seconds = STEP_BUDGET_MINUTES * 60 - (time.monotonic() - started) - KILL_GRACE_SECONDS
        if (status or timed_out) and left_seconds > 0:
            collect_diagnostics(udid, out, log, min(DIAGNOSTICS_SECONDS, left_seconds))
    log_bytes = (out / "ios-ui.log").read_bytes()
    log_text = log_bytes.decode("utf-8", errors="replace")
    if second.tests:
        # The first runs are read up to the second try, and the second try alone after it: each test then has the
        # outcome of its own try, and the first runs' list of failing tests cannot mark a test that passed later.
        parsed = merge_second_try(parse_results(log_bytes[:second.begins].decode("utf-8", errors="replace")),
                                  parse_results(log_bytes[second.begins:].decode("utf-8", errors="replace")),
                                  second.tests, second.words)
        passed_again = {name for name in second.tests if parsed["cases"].get(name) == "passed"}
        segments = [log_bytes[begin:end].decode("utf-8", errors="replace")
                    for begin, end in zip(starts, [*starts[1:], second.begins])]
        status = status_after_second_try(results, segments, second, passed_again)
        timed_out = timed_out or second.timed_out
    else:
        # Tests that started and never finished inside a run stopped at its time limit are named as cut off, not as crashed.
        cut_off = set()
        if timed_out:
            for (_, run_timed_out), begin, finish_at in zip(results, starts, [*starts[1:], len(log_bytes)]):
                if run_timed_out:
                    segment = log_bytes[begin:finish_at].decode("utf-8", errors="replace")
                    seg_parsed = parse_results(segment, iterations=iterations_of(request), run_timed_out=True)
                    cut_off.update(failure_name(line) for line in seg_parsed["failures"] if line.endswith(f": {CUT_OFF}"))
        parsed = parse_results(log_text, iterations=iterations_of(request), cut_off=cut_off)
    # Each bundle's own count is checked (the total would say the same thing twice).
    passed, reasons = judge(status, timed_out, log_text, parsed, expected_by_bundle=expected_by_bundle)
    if second.why_not and not passed:
        # Why a test that failed when SpringBoard crashed had no second try.
        reasons.append(second.why_not)
    lines = summary_lines("PASSED" if passed else "FAILED", parsed, seconds, setup_seconds, simulator, named,
                          reasons, asked, run_limits=run_limits)
    if sharded:
        # Where the job sits among the iPhone jobs, which the join (merge_ios_shards.py) reads.
        lines.insert(1, f"Shard: {args.shard} of {args.of}")
    return finish(lines, 0 if passed else 1)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
