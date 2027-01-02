#!/usr/bin/env python3
"""run-on-runner.py: runs the tests a request file names, on a GitHub Actions runner.

The shared list and the workflow's test shards call this after generating the project.
It reads a part's request or .github/test-request.json, runs the tests through test_command.py,
and writes four files for the job to upload.

  request.json       the request, as it ran
  run.log            xcodebuild's whole output
  run-summary.txt    the Executed line, failures and errors, and the verdict
  summary.md         the same in a few lines, for the run's summary page

The list's {"candidate": "mac"} runs the whole suite on a testable Release build with the full profile (TL22).
It keeps the warning check and the runner's normal skips. Only GitHub Actions may start this build.
A request may carry "limit_minutes" to shorten that limit (it cannot lengthen it). It may also carry
"strict_performance": true, which runs the performance baselines strictly (a number more than twice its baseline
fails, and a busy machine does not skip them), and "no_warnings": true, which fails the run when the build's log
shows a Swift warning, by make check's rule (swift_warnings.py). xcodebuild reports a file's warnings only when it
compiles that file, so a build from the cache refuses only the warnings of the files it compiled, and a build from
nothing, "cold": true, every one. The reproducibility gate (check.yml) asks for both, from nothing.
A request of a list's part may name the Mac's interface tests in "mac_ui_classes", alone (runner_mac_ui.py),
or a probe program in "program", alone (runner_program.py).
A request sent by hand may carry "update_goldens": true (with "no_skips": true, and the class DocumentGoldenTests), which
records the document goldens on the runner and prints them into run.log (runner_goldens.py extracts them on the Mac).
A request sent by hand may carry "type_select_probe": true, which lets LibraryTypeSelectProbeTests run (it skips
otherwise, since it costs about 72 seconds and its findings are settled), "speech_stop_probes": true, which does the same
for the probes of SpeechStopSameTurnProbeTests (48 seconds), "flac_block_size_probe": true, which lets the tiny-block
FLAC test of FLACEncoderTests run (B331), "alert_sound_probe": true, which lets the intentional beep probe of
HostedTestIsolationTests run (TL105), or "large_benchmarks": true, which lets the benchmarks run
that no suite waits for (SpeechDirectChunkingTests' measure the synthesizer). A part of a shared list that names classes
compiles only the test files they need, unless it says "every_test_file": true (compiles_only_needed). One may also ask for the
VoiceOver probe (runner_voiceover_probe.py, which names its request key), which the first shard runs before its tests,
whatever classes the request names: it asks whether VoiceOver starts, moves, and speaks on the runner, and it is no
verdict on the tests.
And one may ask for a size trial (runner_size_trial.py, which names its key too): the job then builds and measures apps,
and runs no test.

Before the build the derived-data folder's module caches are emptied when they were made on another runner image or
toolchain (runner_module_cache.py). A runner whose build still fails on a stale or missing module or dependency scan
before any test starts rebuilds once from an empty folder in the remaining time. The summary names the cache failure.

It exits 0 when the tests passed and 1 when they did not. Every wait has a
limit: the whole run (--limit-minutes), and a test host that writes nothing
to the log for too long is killed.

The host-free test bundle runs beside the hosted one, not after it (bundles_beside.py, TL93), as in make check.

With --shard I --of N (N above 1) the job runs only its share of the request's classes, the I-th of N
slices shard.py makes of them, so that N jobs run the request side by side; merge_shards.py joins
their results.

Usage: python3 -I -B Scripts/agents/run-on-runner.py [--request FILE] [--out DIR] [--limit-minutes N] [--shard I --of N]
Run it from the repository root.
"""
import argparse
import json
import os
import platform
import re
import subprocess
import sys
import threading
import time
from pathlib import Path

# Importing these must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True

AGENTS = Path(__file__).resolve().parent
sys.path.insert(0, str(AGENTS.parent))
import size_settings  # noqa: E402
sys.path.insert(0, str(AGENTS))
import alert_sounds  # noqa: E402  (the path above must be set first)
import app_log_lines  # noqa: E402
import github_run  # noqa: E402
import runner_audio_probe  # noqa: E402
import runner_goldens  # noqa: E402
import runner_ax_probe  # noqa: E402
import runner_module_cache  # noqa: E402
import runner_diagnose  # noqa: E402
import runner_settings  # noqa: E402
import runner_size_trial  # noqa: E402
import runner_voiceover_probe  # noqa: E402
import runner_mac_ui  # noqa: E402
import runner_program  # noqa: E402
import ios_ui_tests  # noqa: E402
import shard  # noqa: E402
import swift_warnings  # noqa: E402
import test_command  # noqa: E402
import test_results  # noqa: E402
import test_tries  # noqa: E402
from runner_skips import (BadSkipLine, SKIPS_FILE, read_skips, selected_skips, skip_arguments)  # noqa: E402,F401
sys.path.insert(0, str(AGENTS.parent / "test"))
import testkit  # noqa: E402  (the Mac's test classes and the xcodebuild command)

# The repository's root, where the commands run.
ROOT = AGENTS.parents[1]
# The whole run may take this long, in minutes: less than the workflow's job limit,
# so this script ends the run and writes its results before the job is cancelled.
DEFAULT_LIMIT_MINUTES = 80
# The longest one test may take on the runner, in seconds. xcodebuild fails a test that passes it, so a test
# that waits for something the runner lacks costs this and not its own limit (5 minutes for an audio read).
# xcodebuild rounds the limit up to a whole minute (its logs say "exceeded execution time allowance of 2
# minutes"), so 120 is what is meant: a hung test costs two minutes plus the host's restart.
# The slowest test on the development Mac takes 21 seconds, so 120 leaves a wide margin.
TEST_SECONDS = 120
# xcodebuild's -jobs on the runner (a free macOS runner has 3 or 4 cores).
RUNNER_JOBS = 3


def time_limit_arguments(request):
    """The xcodebuild arguments that fail a test passing its time limit: the request's
    "test_seconds", or TEST_SECONDS."""
    seconds = str(int(request.get("test_seconds", TEST_SECONDS)))
    return ["-test-timeouts-enabled", "YES", "-default-test-execution-time-allowance", seconds,
            "-maximum-test-execution-time-allowance", seconds]


# How much longer than on the development Mac the few timing tests that cannot compare the app with itself may let it
# take on the runner (TestMachine.timeScale in HostedTestIsolationSupport.swift). The runner is a virtual machine with
# 3 or 4 slower cores: a hostile-index read that is within 1.0 second here took 1.35 there. The development Mac never
# sets it, so its limits stay as written. A request may carry "time_scale" to try another.
RUNNER_TIME_SCALE = 2.5
# The most a request may widen the limits: a hand-sent request cannot make a timing test pass by waiting for ever.
MAX_TIME_SCALE = 10.0


def time_scale_problem(request):
    """Why the request's "time_scale" cannot be used, or None when it can (or is absent): it must be a number (not a
    truth value or a word) from 1 to MAX_TIME_SCALE. A scale below 1 would only be read as 1 by the tests, and one
    above the most would hide a slow test."""
    if "time_scale" not in request:
        return None
    value = request["time_scale"]
    if isinstance(value, bool) or not isinstance(value, (int, float)) or value != value:
        return f"the request's time_scale {value!r} is not a number"
    if not 1 <= value <= MAX_TIME_SCALE:
        return f"the request's time_scale {value!r} is not from 1 to {MAX_TIME_SCALE:g}"
    return None


def runner_environment(request):
    """The environment the test command runs in: this process's own, plus TEST_RUNNER_TEXTMOUTH_TEST_TIME_SCALE (the
    runner's time scale), and, for a request that asks for strict performance baselines,
    TEST_RUNNER_TEXTMOUTH_PERFORMANCE_STRICT=1, for one that asks for the type-select probe,
    TEST_RUNNER_TEXTMOUTH_TYPE_SELECT_PROBE=1, for one that asks for the probes of how speech stops,
    TEST_RUNNER_TEXTMOUTH_SPEECH_STOP_PROBES=1, for one that asks for the tiny-block FLAC probe,
    TEST_RUNNER_TEXTMOUTH_FLAC_BLOCK_SIZE_PROBE=1, for one that asks for the alert-sound probe,
    TEST_RUNNER_TEXTMOUTH_ALERT_SOUND_PROBE=1, or, for one that asks for the large benchmarks,
    TEST_RUNNER_TEXTMOUTH_LARGE_BENCHMARKS=1. xcodebuild hands each to the test host without its TEST_RUNNER_ prefix
    (as `make test PERFORMANCE_STRICT=1` does for the gate on the Mac)."""
    environment = dict(os.environ)
    # main() refuses a request whose scale is no good before it gets here; the default stands in if one gets through.
    scale = RUNNER_TIME_SCALE if time_scale_problem(request) else float(request.get("time_scale", RUNNER_TIME_SCALE))
    environment["TEST_RUNNER_TEXTMOUTH_TEST_TIME_SCALE"] = str(scale)
    if request.get("strict_performance"):
        environment["TEST_RUNNER_TEXTMOUTH_PERFORMANCE_STRICT"] = "1"
    if request.get("type_select_probe"):
        environment["TEST_RUNNER_TEXTMOUTH_TYPE_SELECT_PROBE"] = "1"
    if request.get("speech_stop_probes"):
        environment["TEST_RUNNER_TEXTMOUTH_SPEECH_STOP_PROBES"] = "1"
    if request.get("flac_block_size_probe"):
        environment["TEST_RUNNER_TEXTMOUTH_FLAC_BLOCK_SIZE_PROBE"] = "1"
    if request.get("alert_sound_probe"):
        environment["TEST_RUNNER_TEXTMOUTH_ALERT_SOUND_PROBE"] = "1"
    if request.get("large_benchmarks"):
        environment["TEST_RUNNER_TEXTMOUTH_LARGE_BENCHMARKS"] = "1"
    if request.get("update_goldens") is True:
        # DocumentGoldenTests records instead of comparing; main() then prints the goldens into the log (runner_goldens.py).
        environment["TEST_RUNNER_TEXTMOUTH_UPDATE_GOLDENS"] = "1"
    return environment


# The most test-host clones a request may ask for (the runner has 3 cores and 7 GB).
MAX_PARALLEL_WORKERS = 3


def parallel_arguments(request):
    """The xcodebuild arguments that run the tests in the request's "parallel_workers" clones of the test host (2 to
    MAX_PARALLEL_WORKERS), or none for any other value. They come after the command's own `-parallel-testing-enabled NO`,
    so they win. A request sent by hand tests whether the runner's cores make the tests faster. No
    suite sets it."""
    workers = request.get("parallel_workers")
    if isinstance(workers, bool) or not isinstance(workers, int) or not 2 <= workers <= MAX_PARALLEL_WORKERS:
        return []
    return ["-parallel-testing-enabled", "YES", "-parallel-testing-worker-count", str(workers),
            "-maximum-parallel-testing-workers", str(workers)]


# The fewest and most times a request may ask for every test to run (a flaky test hunt, sent by hand).
MIN_TEST_ITERATIONS = 2
MAX_TEST_ITERATIONS = 100


def iteration_arguments(request):
    """The xcodebuild arguments that run every test the request's "test_iterations" times (MIN_TEST_ITERATIONS to
    MAX_TEST_ITERATIONS), or none for any other value. A failure in any iteration fails the run, since a run that repeats
    its tests takes no retry (`test_command.retry_arguments`). A request sent by hand asks for it to prove a fix for a
    flaky test. A normal suite leaves it unset."""
    count = request.get("test_iterations")
    if isinstance(count, bool) or not isinstance(count, int) or not MIN_TEST_ITERATIONS <= count <= MAX_TEST_ITERATIONS:
        return []
    return ["-test-iterations", str(count)]


def runner_arguments(request, skips):
    """Every extra xcodebuild argument the runner adds: the time limit, the clones of the test host a hand-sent request
    asks for, the repeats a hand-sent request asks for, and the tests left out, each under its class's bundle (the
    tree's test classes are read only when something is left out)."""
    chosen = selected_skips(request, skips)
    inventory = testkit.mac_test_classes(ROOT) if chosen else None
    release = []
    if request.get("candidate") == "mac":
        release = size_settings.testable(size_settings.FULL)
        # The hosted view tests need the counter, and four Mac tests drive the helper's
        # test modes. Keep DEBUG off in the app and the audio and braille libraries.
        release.append("SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) TEXTMOUTH_COUNT_VIEW_BODIES")
        release.append("OTHER_CFLAGS=$(inherited) -DTMFF_TEST_MODES=1")
    return (release + time_limit_arguments(request) + parallel_arguments(request) + iteration_arguments(request)
            + skip_arguments(chosen, inventory))


def read_request(path):
    """The request file as a dictionary, with its lists and flag filled in. The names of the iPhone's interface test
    classes are moved out of its "classes" into "ios_ui_classes": they are run by the iPhone job
    (run-ios-ui-tests.py), and run-area.py would refuse them as unknown."""
    request = json.loads(Path(path).read_text(encoding="utf-8"))
    # The plan and runner both read this. Older versions see no test selection
    # in a candidate request, so the list refuses it before sending (TL22).
    if request == {"candidate": "mac"}:
        return {**request, "areas": [], "classes": [], "full": True, "no_warnings": True}
    if isinstance(request, dict) and runner_program.REQUEST_KEY in request:
        if problem := runner_program.request_problem(request):
            raise ValueError(problem)
        return {**request, "areas": [], "classes": [], "full": False}
    request.setdefault("areas", [])
    request.setdefault("classes", [])
    request.setdefault("full", False)
    # The Mac's interface tests have a run of their own (runner_mac_ui.py), so they share no request with other tests.
    if runner_mac_ui.classes_of(request) and (request["classes"] or request["areas"] or request["full"]):
        raise ValueError(f'a request with "{runner_mac_ui.REQUEST_KEY}" names no other classes or areas')
    return ios_ui_tests.split_classes(request, ROOT)


# How often, in seconds, the runner prints where the log has got to.
PROGRESS_SECONDS = 60


def print_progress(log, finished):
    """Prints, every PROGRESS_SECONDS until `finished` is set, how long the run has
    gone and the last line of its log, so that the run's page shows what a long
    build or a silent test is doing; a step's log is otherwise empty until it ends."""
    started = time.monotonic()
    while not finished.wait(PROGRESS_SECONDS):
        try:
            size, tail = test_results.log_tail(log)
            lines = [line for line in tail.splitlines() if line.strip()]
        except OSError:
            size, lines = 0, []
        print(f"progress: {(time.monotonic() - started) / 60:.0f} min, log {size} bytes, last: "
              f"{lines[-1].strip()[:160] if lines else '(nothing yet)'}", flush=True)


def classes_of(request):
    """The test classes a request names, in order and without repeats: its areas expanded by
    run-area.py (which lists an area's classes, and every class for "all"), then its own classes,
    or the Mac's interface classes in their place. The full suite is every class, whether or not the request
    names "all" beside it. A method whose class is there too is left out, as run-area.py leaves it out: dealt to
    another slice than its class it would run twice (TL132)."""
    names = test_command.area_names([testkit.ALL_AREA] if request.get("full") else request["areas"])
    listed = []
    if names:
        listed = subprocess.run(["python3", "-I", "Scripts/test/run-area.py", "--list", *names], cwd=ROOT,
                                capture_output=True, text=True, check=True).stdout.split()
    return testkit.drop_covered_methods(list(dict.fromkeys(
        listed + list(request["classes"]) + runner_mac_ui.classes_of(request))))


def dealt(names, count):
    """The test classes `names` in `count` slices of about equal time, each class in one of them. The hosted classes and the
    host-free ones are dealt apart: a job runs the two beside each other (bundles_beside.py) and lasts as long as the longer,
    the hosted, so one deal by their sum gave a job with few host-free classes more to wait for. The host-free slices go to
    the jobs from the last to the first, so that a request of one class of each kind fills two jobs."""
    known = testkit.mac_test_classes(ROOT)
    free = {name for name in names if testkit.bundle_of(name, known) == testkit.MODULE_TESTS_FOLDER}
    times = shard.load_times()
    hosted_slices = shard.split([name for name in names if name not in free], times, count)
    return [sorted(hosted + beside) for hosted, beside in zip(hosted_slices, reversed(shard.split(free, times, count)))]


def sliced(request, number, count):
    """The request narrowed to shard `number` of `count` (1-based): only that shard's classes, never
    the full-suite flag, and the whole request beside them, which merge_shards.py gives back.
    With a count of 1 the request is returned as it is."""
    # A probe program is not dealt: every shard runs it as given.
    if count <= 1 or runner_program.program_of(request):
        return request
    mine = dealt(classes_of(request), count)[number - 1]
    # The Mac's interface classes stay under the key of their own run.
    key = runner_mac_ui.REQUEST_KEY if runner_mac_ui.classes_of(request) else "classes"
    return {**request, "areas": [], key: mine, "full": False, "shard": f"{number} of {count}", shard.WHOLE_REQUEST: request}


# The least time, in minutes, that must be left of the limit for a retry to be worth starting.
MINIMUM_RETRY_MINUTES = 5.0
# The summary's line about a retry (it starts the output, and summary.md shows it). It says nothing of "Executed", which
# the summaries are searched for.
RETRY_NOTE = 'Module caches: the first try ended before any test with "{marker}", so {action} and the run went again'


def build_failure(text, errors):
    """Return the cache failure eligible for a retry, or the other error that rules it out."""
    for error in errors:
        if not runner_module_cache.cache_failure(error):
            return None, error
    # run-area.py prints only the first errors. A long list of absent scans can crowd out a source error.
    if len(errors) >= testkit.MAX_ERRORS_SHOWN:
        for file, line, message in testkit.summarize_log(text, ROOT).errors[testkit.MAX_ERRORS_SHOWN:]:
            if not runner_module_cache.cache_failure(message):
                return None, f"{file}:{line}: {message}" if file else message
    # Test output can share a line with an app message or be cut in two by it.
    if re.search(r"Test (?:Suite|Case) ", app_log_lines.rejoin(text)):
        return None, None
    return runner_module_cache.cache_failure(text), None


# What the first try's result bundle is called once the retry has taken its place (a number follows if that name is taken).
FIRST_TRY_BUNDLE = "result.first-try.xcresult"


def set_first_try_bundle_aside(bundle):
    """Moves the first try's result bundle `bundle` out of the way and returns where it went, or None when there was
    none. xcodebuild refuses a -resultBundlePath that already exists ("Existing file at
    -resultBundlePath"), so the retry, which gets the same command, could not start while the first try's bundle
    was there (train 1116-2122). The moved bundle stays beside it for diagnosis, and the retry writes `bundle` itself,
    which is the one the workflow uploads and the results are read from."""
    if not os.path.lexists(bundle):
        return None
    target = bundle.with_name(FIRST_TRY_BUNDLE)
    number = 1
    while os.path.lexists(target):
        # A name taken already (a second retry of the same folder): take the next free one.
        number += 1
        target = bundle.with_name(f"result.first-try-{number}.xcresult")
    bundle.rename(target)
    return target


# An unfinished test with no output for this many minutes can hold up every later test.
HUNG_RUN_MINUTES = 15


def watch_for_a_hung_run(log, finished, derived, configuration="Debug", bundles=()):
    """Stop only this build's silent test host, or xcodebuild itself after the final suite ended.

    A quiet compile has no host and no finished suite. A hung test can be killed without ending the
    other tests. Once all results are in the log, a lingering xcodebuild can be stopped safely: for
    a run that goes through `bundles`, once each of them has ended (TL146).
    Both process patterns name this run's derived-data folder.
    """
    # Match the executable itself. bundles_beside.py carries the whole command as arguments
    # and can still be running the other bundle when the first bundle has printed its summary.
    host = derived / "Build/Products" / configuration / "TextMouth.app/Contents/MacOS/TextMouth"
    host_pattern = f"^{re.escape(str(host))}( |$)"
    runner = f"^([^ ]*/)?xcodebuild test (.* )?-derivedDataPath {re.escape(str(derived))}( |$)"
    while not finished.wait(60):
        try:
            idle = time.time() - log.stat().st_mtime
            ended = test_results.tests_have_ended(log, bundles)
        except OSError:
            continue  # The build hasn't created the log yet.
        if ended and idle >= test_results.HUNG_AFTER_TESTS_MINUTES * 60:
            if subprocess.run(["pkill", "-f", runner], check=False).returncode == 0:
                print(f"notice: stopped silent xcodebuild after its tests ended. Results in {log}", flush=True)
        elif idle >= HUNG_RUN_MINUTES * 60:
            if subprocess.run(["pkill", "-9", "-f", host_pattern], check=False).returncode == 0:
                print(f"notice: stopped the test host after {HUNG_RUN_MINUTES} silent minutes. See {log}", flush=True)


def compiles_only_needed(request, environment):
    """A shared list's class-only part uses run-area.py --needed-files unless it asks for every test file.
    The list's workflow sets LIST_JOB. Areas and slices of the suite still compile the whole test bundle."""
    return ("LIST_JOB" in environment and bool(request["classes"])
            and not any(request.get(key) for key in ("areas", "full", "shard", "every_test_file")))


def execute(derived, command, sink_log, request, log, limit_minutes):
    """Runs `command` once under the watchdog and the time limit; returns (the printed result, whether the time
    limit stopped it). `sink_log` is True for the full suite, whose whole output is its log and whose result is
    run-area.py's reading of that log; for an area run, run-area.py writes the log and prints the result."""
    # The suite's whole output is its log; run-area.py writes its own log.
    sink = open(log, "wb") if sink_log else subprocess.PIPE
    print("command:", " ".join(command), flush=True)
    process = subprocess.Popen(command, cwd=ROOT, stdout=sink, stderr=subprocess.STDOUT, env=runner_environment(request))
    finished = threading.Event()
    configuration = "Release" if request.get("candidate") == "mac" else "Debug"
    # The full suite is the scheme's whole test action, one bundle after the other.
    bundles = testkit.MAC_TEST_FOLDERS if request["full"] else ()
    threading.Thread(target=watch_for_a_hung_run, args=(log, finished, derived, configuration, bundles), daemon=True).start()
    threading.Thread(target=print_progress, args=(log, finished), daemon=True).start()
    timed_out = False
    try:
        output, _ = process.communicate(timeout=limit_minutes * 60)
    except subprocess.TimeoutExpired:
        # Ask first, then insist, so that xcodebuild can write what it has.
        timed_out = True
        process.terminate()
        try:
            output, _ = process.communicate(timeout=60)
        except subprocess.TimeoutExpired:
            process.kill()
            output, _ = process.communicate()
    finally:
        finished.set()
    if sink_log:
        sink.close()
        read = subprocess.run(["python3", "-I", "Scripts/test/run-area.py", "--summarize", str(log)],
                              cwd=ROOT, capture_output=True, text=True)
        return read.stdout + read.stderr, timed_out
    return (output or b"").decode("utf-8", "replace"), timed_out


def run_tests(request, out, limit_minutes, derived):
    """Runs the request's tests; returns (the printed result, whether the time
    limit stopped the run). The result is run-area.py's own output, or, for the
    full suite, run-area.py's reading of the log the suite wrote. A cache failure before the tests can retry once."""
    started = time.monotonic()
    log = out / "run.log"
    interface = runner_mac_ui.classes_of(request)
    if not interface and not request["full"] and not request["classes"] and (request.get("shard") or not request["areas"]):
        # A shard dealt no classes (more shards than classes) has nothing to run, nor has a request that names only
        # the iPhone's interface tests (which the iPhone job runs).
        log.write_text("This shard was dealt no test classes.\n"
                       "Test Suite 'Selected tests' passed at (nothing to run).\n")
        return ("Executed 0 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.000 (0.000) seconds\n"
                "PASSED in 0 seconds\n"), False
    if interface:
        command = ["python3", "-I", "-B", "Scripts/agents/runner_mac_ui.py", "--derived", str(derived),
                   "--log", str(log), *(f"--xcodebuild-arg={argument}" for argument in iteration_arguments(request)), *interface]
    elif request["full"]:
        command = test_command.full_suite_command(derived, out / "result.xcresult",
                                                  extra=runner_arguments(request, read_skips()))
    else:
        command = test_command.area_command(request["areas"], request["classes"], derived, log,
                                            jobs=RUNNER_JOBS, beside=True,
                                            needed_files=compiles_only_needed(request, os.environ),
                                            extra=runner_arguments(request, read_skips())
                                            + ["-resultBundlePath", str(out / "result.xcresult")])
    if request.get("diagnose"):
        # A request sent by hand asks for the build to be timed apart first (runner_diagnose.py); the tests then find it built.
        runner_diagnose.diagnose(ROOT, derived, testkit.build_command(
            ROOT, [], str(derived), jobs=RUNNER_JOBS, use_slot=False, action="build-for-testing"), out)
    # The system settings the tests assume (Keyboard navigation on), written on a GitHub runner only.
    runner_settings.apply(os.environ)
    if request.get("ax_probe"):
        # A request sent by hand asks whether a process here can be an accessibility client (runner_ax_probe.py).
        runner_ax_probe.probe(out / "ax-probe")
    if request.get("audio_probe"):
        # A request sent by hand asks whether audio decodes here and what makes it (runner_audio_probe.py).
        runner_audio_probe.probe(out / "audio-probe")
    # Empties the restored module caches when they were made on another toolchain, and stamps this one.
    runner_module_cache.prepare(derived, ROOT)
    output, timed_out = execute(derived, command, request["full"], request, log, limit_minutes)
    left = limit_minutes - (time.monotonic() - started) / 60
    verdict, _, failures, errors, crashed = test_results.summarize(output)
    if timed_out or left < MINIMUM_RETRY_MINUTES or not log.exists() or verdict == "PASSED" or failures or crashed:
        return output, timed_out
    failure, _ = build_failure(log.read_text(encoding="utf-8", errors="replace"), errors)
    if failure:
        started_over = runner_module_cache.reset_for_retry(derived, ROOT)
        # Removing the old build and checking the toolchain again use the same time allowance.
        left = limit_minutes - (time.monotonic() - started) / 60
        if started_over is None or left < MINIMUM_RETRY_MINUTES:
            return output, timed_out
        # The retry cannot reuse an occupied result path. Keep the first verdict if the move fails.
        try:
            set_first_try_bundle_aside(out / "result.xcresult")
        except OSError as error:
            print(f"run-on-runner: could not move result.xcresult aside: {error}", flush=True)
            return output, timed_out
        action = "the runner started from an empty derived-data folder" if started_over else "the module caches were emptied"
        note = RETRY_NOTE.format(marker=failure, action=action)
        print(f"run-on-runner: {note}", flush=True)
        output, timed_out = execute(derived, command, request["full"], request, log, left)
        output = note + "\n" + output
    return output, timed_out


def judge(output, log, timed_out, limit_minutes):
    """Returns (the output with a closing FAILED line when the run did not pass,
    whether it passed). A host that restarted can leave a passing last suite behind a failure."""
    passed = test_results.summarize(output)[0] == "PASSED" and not timed_out
    reason = f"the run was stopped after {limit_minutes:g} minutes" if timed_out else ""
    if passed and log.exists() and not test_results.tests_all_passed(log):
        passed, reason = False, "the log shows the test host restarted or its last suite did not pass"
    if not passed:
        # "FAILED:" with a colon is not a failed-test line, which has a space after FAILED.
        output += f"\nFAILED: {reason or unexplained_failure(output, log)}\n"
    return output, passed


def unexplained_failure(output, log):
    """Why a run that did not pass says so, when no time limit or restart explains it: the first compile or log
    ERROR line, else the first CRASH line, else (with a log that lacks it) that xcodebuild never printed TEST SUCCEEDED,
    or, in a run of two bundles side by side, that it printed TEST EXECUTE FAILED for one of them.
    A failed test needs no reason, for it is named in the summary. Run 42911613586 had 11,849 tests and no failure and
    was judged FAILED for an ERROR line of the log, and its page said only "the tests did not pass"."""
    _, _, failures, errors, crashed = test_results.summarize(output)
    if failures:
        return "the tests did not pass"
    text = log.read_text(encoding="utf-8", errors="replace") if log.exists() else ""
    # Xcode can name no source file for a missing scan. Keep the cause visible even on the final try.
    failure, other = build_failure(text, errors)
    if failure and not crashed:
        return f"the module cache failed the build ({failure})"
    if errors:
        return f"no test failed, but the log holds an error: {(other or errors[0])[:240]}"
    if crashed:
        line = next((l.strip() for l in output.splitlines() if l.strip().startswith("CRASH")), "CRASH")
        return f"no test failed, but {line[:240]}"
    if "** TEST EXECUTE FAILED **" in text:
        return "no test failed, but xcodebuild printed ** TEST EXECUTE FAILED ** in the log"
    if text and "** TEST SUCCEEDED **" not in text and "** TEST EXECUTE SUCCEEDED **" not in text:
        return "no test failed, but xcodebuild never printed ** TEST SUCCEEDED ** in the log"
    return "the tests did not pass"


# How many warnings a failed run names.
WARNINGS_NAMED = 5


def enforce_no_warnings(request, output, passed, log):
    """Returns (the output, whether the run passed) after the rule of a request that says "no_warnings": true, that
    the build's log shows no Swift warning. A run that broke it fails, and says how many warnings and the first few."""
    if not request.get("no_warnings") or not log.exists():
        return output, passed
    # The rule is make check's (swift_warnings.py): XCTest's runtime warnings and other tools' are not Swift warnings.
    warnings = swift_warnings.in_log(swift_warnings.read_log(log), (ROOT,))
    if not warnings:
        return output, passed
    named = " | ".join(warnings[:WARNINGS_NAMED])
    output += (f"\nFAILED: {len(warnings)} Swift warnings in the build (the gate allows none), "
               f"the first {min(len(warnings), WARNINGS_NAMED)}: {named}\n")
    return output, False


def with_note(output, note):
    """`output` with the line `note` in front of its last one. That one is the verdict, for each reader of a summary
    (test_results.summarize): a note behind it made GitHub's check of main say FAILED over tests that all passed (TL113)."""
    *before, verdict = output.rstrip("\n").split("\n")
    return "\n".join([*before, note, verdict]) + "\n"


def check_alert_sounds(output, passed, log, started_wall, ended_wall, *, query=None):
    """Checks `systemsoundserverd`'s log once for alert sounds from the test host (TL105). Any sound names its test(s)
    in the summary and fails the run, unless a test that runs on GitHub's Macs only may have made it, being under way then or a
    moment before or after; an unreadable log is noted without changing `passed`. The run's log says when each sound came."""
    if not log.exists():
        return output, passed
    text = log.read_text(encoding="utf-8", errors="replace")
    pids = alert_sounds.host_pids(text)
    if not pids:
        return output, passed
    began = time.monotonic()
    try:
        events, elapsed = (query or alert_sounds.query_sound_log)(start=started_wall - 1, end=ended_wall + 1)
    except (OSError, subprocess.SubprocessError, RuntimeError) as error:
        elapsed = time.monotonic() - began
        print(f"run-on-runner: alert-sound log check failed after {elapsed:.2f}s: {error}", flush=True)
        return with_note(output, f"Alert sounds: log could not be read ({error})"), passed
    hits = [when for when, pid in events if pid in pids]
    print(f"run-on-runner: alert-sound log check took {elapsed:.2f}s ({len(hits)} sound(s) for host PID(s) "
          f"{','.join(map(str, sorted(pids)))})", flush=True)
    for when in hits:
        print(f"  at {alert_sounds.clock(when)}: {alert_sounds.describe_time(text, when)}", flush=True)
    if not hits:
        return output, passed
    here = alert_sounds.github_only_tests(text)
    early = alert_sounds.EARLY_SECONDS
    faults = [when for when in hits if not here.intersection(alert_sounds.tests_before(text, when, early=early))]
    if meant := len(hits) - len(faults):
        output = with_note(output, f"Alert sounds: {meant} in tests that run on GitHub's Macs only, where they are meant")
    if not faults:
        return output, passed
    summary = ", ".join(dict.fromkeys(alert_sounds.describe_time(text, when) for when in faults))
    output += f"\nAlert sounds: {len(faults)} from test host ({summary})\nFAILED: alert sound played: {summary}\n"
    return output, False


def write_results(request, out, output, passed, seconds, left_out=0):
    """Writes request.json, run-summary.txt and summary.md into `out`."""
    (out / "request.json").write_text(json.dumps(request, indent=2) + "\n")
    (out / "run-summary.txt").write_text(output)
    _, executed, failures, errors, _ = test_results.summarize(output)
    failed = failures + errors
    wanted = "the full suite" if request["full"] else (
        "areas " + (", ".join(request["areas"]) or "none") + "; classes "
        + (", ".join((request["classes"] + runner_mac_ui.classes_of(request))[:20]) or "none")
        + (f" and {len(request['classes']) - 20} more" if len(request["classes"]) > 20 else ""))
    if request.get("shard"):
        wanted += f" (shard {request['shard']})"
    lines = ["# Test build", "", f"- Verdict: {'PASSED' if passed else 'FAILED'}", f"- {executed}",
             f"- Asked for: {wanted}", f"- Minutes: {seconds / 60:.1f}",
             f"- Runner: macOS {platform.mac_ver()[0]}, {platform.machine()}",
             f"- Left out on the runner: {left_out} tests or classes (Scripts/agents/runner-skips.conf)",
             f"- Failures and errors: {len(failed)}", *[f"  - {line}" for line in failed[:40]]]
    # Notes on stale module caches and alert-sound checks (TL105) go into summary.md as top-level bullets.
    lines += [f"- {line.strip()}" for line in output.splitlines() if line.startswith(("Module caches:", "Alert sounds:"))]
    # Tests that passed or skipped on a later try (test_tries.py): no failure, but listed under separate headings (TL78).
    retried = [line.strip() for line in output.splitlines() if line.strip().startswith("RETRIED ")]
    passed_retry, skipped_retry = test_tries.split_retried(retried)
    lines += [f"- Passed on a later try: {len(passed_retry)}", *[f"  - {line}" for line in passed_retry[:40]]]
    if skipped_retry:
        lines += [f"- Skipped on a later try: {len(skipped_retry)}", *[f"  - {line}" for line in skipped_retry[:40]]]
    # A run of iterations (a request's "test_iterations") says so, with its counts, as the merged page does (TL71).
    lines += [f"- {line.strip()}" for line in output.splitlines() if line.strip().startswith("ITERATIONS ")]
    # Why a run with no failed test failed (a host that restarted, a time limit, a Swift warning the gate allows none of),
    # on the run's page and in the job's log, where the next reader looks first.
    lines += [f"- Reason: {line.strip()[len('FAILED:'):].strip()}" for line in output.splitlines()
              if line.strip().startswith("FAILED:")]
    if len(failed) > 40:
        lines += [f"  - and {len(failed) - 40} more, in run-summary.txt"]
    (out / "summary.md").write_text("\n".join(lines) + "\n")


def main(argv):
    """Runs the request, writes the results, and exits by the verdict."""
    parser = argparse.ArgumentParser(prog="run-on-runner.py", description=__doc__.splitlines()[0])
    parser.add_argument("--request", default=github_run.REQUEST_PATH)
    parser.add_argument("--out", default="build/remote")
    parser.add_argument("--limit-minutes", type=float, default=DEFAULT_LIMIT_MINUTES)
    parser.add_argument("--shard", type=int, default=1, help="this job's number among the shards, from 1")
    parser.add_argument("--of", type=int, default=1, help="how many shards the request is split into")
    args = parser.parse_args(argv)
    out = (ROOT / args.out).resolve()
    derived = runner_module_cache.build_path(ROOT, "build/remote-DerivedData", out)
    if derived is None:
        return 2
    try:
        request = read_request(ROOT / args.request)
    except (OSError, ValueError) as error:
        print(f"run-on-runner: cannot read the request {args.request}: {error}", file=sys.stderr)
        return 2
    # A full link can exhaust a development Mac's memory.
    if request.get("candidate") == "mac" and not runner_settings.on_github_runner(os.environ):
        print("run-on-runner: a Release candidate runs only on GitHub Actions", file=sys.stderr)
        return 2
    if not 1 <= args.shard <= max(1, args.of):
        print(f"run-on-runner: shard {args.shard} is not among {args.of}", file=sys.stderr)
        return 2
    if program := runner_program.program_of(request):
        return runner_program.run(program, out, args.limit_minutes, root=ROOT)
    if runner_size_trial.asked(request):
        # A request sent by hand builds and measures apps in place of the tests, and writes its own results.
        status = runner_size_trial.run(request, args.shard, args.of, out, args.limit_minutes)
        if (out / "summary.md").is_file():
            print((out / "summary.md").read_text())
        return status
    try:
        read_skips()  # A bad line stops the job before the build, naming the line.
    except BadSkipLine as error:
        print(f"run-on-runner: {error}", file=sys.stderr)
        return 2
    problem = time_scale_problem(request)
    if problem:
        # An error, not a crash: the results are written, saying why no test ran, and the run fails.
        write_results(request, out, f"no tests ran\nFAILED: {problem}\n", False, 0.0,
                      len(selected_skips(request, read_skips())))
        print((out / "summary.md").read_text())
        return 1
    if runner_voiceover_probe.asked(request) and args.shard == 1:
        # A request sent by hand asks whether VoiceOver starts and speaks here (TL50). Once a job, before the tests, since a
        # request that names only the iPhone's probe class leaves this shard no class to run.
        runner_voiceover_probe.probe(out / "voiceover-probe")
    request = sliced(request, args.shard, args.of)
    started_wall = time.time()
    started = time.monotonic()
    # A request may ask for a shorter limit than the default (never a longer one), as a trial run does.
    limit = min(args.limit_minutes, float(request.get("limit_minutes", args.limit_minutes)))
    output, timed_out = run_tests(request, out, limit, derived)
    output, passed = judge(output, out / "run.log", timed_out, limit)
    output, passed = enforce_no_warnings(request, output, passed, out / "run.log")
    output, passed = check_alert_sounds(output, passed, out / "run.log", started_wall, time.time())
    if request.get("update_goldens") is True:
        # A request sent by hand records the document goldens; the log carries them back to the Mac (runner_goldens.py).
        print(f"run-on-runner: {runner_goldens.emit(ROOT, out / 'run.log')} goldens written into run.log", flush=True)
    write_results(request, out, output, passed, time.monotonic() - started,
                  len(selected_skips(request, read_skips())))
    print((out / "summary.md").read_text())
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
