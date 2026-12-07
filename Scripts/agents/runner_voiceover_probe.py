"""runner_voiceover_probe.py: does VoiceOver start, move, and give back its words on a GitHub runner (TL50)?

Xcode 27's XCUIAutomation drives VoiceOver from a test: `XCUIDevice.shared.voiceOverService` turns it on and off, moves it,
and returns what it spoke for the element it reached. Whether that works on GitHub's runners was unknown, and FR78's page
needs tests that VoiceOver's focus never moves under the user. Two probes ask, both from one request sent by hand:

- the iPhone's: the interface test VoiceOverProbeUITests, in the iOS simulator. run-ios-ui-tests.py hands the test runner
  RUNNER_VARIABLE (xcodebuild passes it on without its TEST_RUNNER_ prefix) when the request asks (`runner_variables`);
- the Mac's: `probe`, which run-on-runner.py calls before its tests, on its first shard only. It compiles
  probes/voiceover-service-probe.swift, a plain program outside any test runner, opens a text file in TextEdit for VoiceOver
  to read (the program drives VoiceOver on its main thread, so a window of its own could not answer VoiceOver), runs the
  program under a time limit, then makes sure VoiceOver and TextEdit are not left running. In run 47746225434 testmanagerd
  refused every call ("Not authorized for performing UI testing actions", XCTDaemonErrorDomain 41), so a run that gives no
  words is tried once more after macOS's UI automation mode is turned on (`automationmodetool`, through the runner's
  passwordless sudo), to tell a mode that is off from a program that is no test runner.

**Both turn VoiceOver on,** which on the development Mac would take over the user's own VoiceOver. So:
- only a request sent by hand with `"voiceover_probe": true` asks (`asked`), and no train or suite sets the key (a test of
  test_run_ios_ui_tests.py finds every tracked file that names it or the variable);
- `probe` does nothing anywhere but on a GitHub runner, before it compiles or runs anything, and the program refuses too
  unless VARIABLE is 1 and GITHUB_ACTIONS is "true", and leaves VoiceOver alone if VoiceOver is on already.

Every line of the report begins with "VOPROBE", in the job's log. Nothing printed is a verdict on the tests. Python 3
standard library only, and importing it leaves no __pycache__ folder.

Usage: send a request by hand through github_run.run_remotely, with "classes": ["VoiceOverProbeUITests"] and
"voiceover_probe": true; then read the VOPROBE lines of ios-ui.log and of the Mac test job's log.
"""
import os
import sys
import time
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import runner_audio_probe as common  # noqa: E402  (the probes' shared command runner, `run`)
import runner_settings  # noqa: E402  (the one check that a step runs on a GitHub runner)

# The request key that asks for the probes, and the variable that lets a probe turn VoiceOver on, with the name xcodebuild
# takes it by for a test runner.
REQUEST_KEY = "voiceover_probe"
VARIABLE = "TEXTMOUTH_VOICEOVER_PROBE"
RUNNER_VARIABLE = "TEST_RUNNER_" + VARIABLE
# The Mac's program, and the record it shares with the iPhone's test (the calls timed and printed), which it is compiled with.
AGENTS = Path(__file__).resolve().parent
PROBE_SOURCE = AGENTS / "probes" / "voiceover-service-probe.swift"
RECORD_SOURCE = AGENTS.parents[1] / "TextMouthiOSUITests" / "VoiceOverProbeRecord.swift"
# How long the compile may take, in seconds, and the program: its own budget for calling VoiceOver is 150 seconds
# (voiceover-service-probe.swift), and turning VoiceOver off comes after it. Both are guesses, not measurements: the probe
# exists to measure how long VoiceOver's calls take on the runner.
COMPILE_SECONDS = 300
RUN_SECONDS = 240
# How long TextEdit is given to open the file before VoiceOver starts, in seconds (any other command may take
# common.COMMAND_SECONDS).
OPEN_SECONDS = 5
# What VoiceOver should read in TextEdit: plain words, so the report shows whether it read the document.
TEXT = "TextMouth VoiceOver probe. This sentence is here for VoiceOver to read.\n"
# The program's exit status when VoiceOver gave no words in any call (voiceover-service-probe.swift).
NO_WORDS = 1
# macOS's UI automation mode, which testmanagerd's UI testing actions need: the command that says whether it is on, and the
# one that turns it on with no password asked later. That one needs root, which the runner's passwordless sudo gives; `-n`
# makes sudo fail at once rather than wait for a password.
AUTOMATION_STATUS = ["automationmodetool"]
AUTOMATION_ON = ["sudo", "-n", "automationmodetool", "enable-automationmode-without-authentication"]


def asked(request):
    """Whether `request` asks for the VoiceOver probes: only a real true, never a word or a number."""
    return isinstance(request, dict) and request.get(REQUEST_KEY) is True


def runner_variables(request):
    """The variables to add to the environment of the xcodebuild run that runs the iPhone's tests: RUNNER_VARIABLE when the
    request asks for the probes, else none."""
    return {RUNNER_VARIABLE: "1"} if asked(request) else {}


def say(text):
    """Prints a line of the report."""
    print("VOPROBE mac " + text, flush=True)


def framework_folders(developer):
    """The folders XCUIAutomation and the private frameworks it loads are in, for the developer folder `developer` (what
    `xcode-select -p` prints): the macOS platform's public and private frameworks, and Xcode's shared frameworks."""
    platform = Path(developer) / "Platforms" / "MacOSX.platform" / "Developer" / "Library"
    return [platform / "Frameworks", platform / "PrivateFrameworks", Path(developer).parent / "SharedFrameworks"]


def compile_command(binary, developer, sources=(PROBE_SOURCE, RECORD_SOURCE)):
    """The swiftc command that builds the program at `binary` from `sources`, linked against XCUIAutomation, with each
    framework folder as a run path, so the program finds the frameworks where Xcode keeps them."""
    folders = framework_folders(developer)
    paths = [argument for folder in folders for argument in ("-Xlinker", "-rpath", "-Xlinker", str(folder))]
    return ["xcrun", "swiftc", "-parse-as-library", "-swift-version", "5", "-target", "arm64-apple-macos27.0",
            "-F", str(folders[0]), "-framework", "XCUIAutomation", *paths, *map(str, sources), "-o", str(binary)]


def stop_if_running(name, run=common.run):
    """Ends the process called `name` if one is running (`killall`, the polite signal), and says what was done. `run` runs
    each command (a test's stand-in records them instead)."""
    status, found = run(["pgrep", "-x", name])
    if status != 0:
        say(f"{name} was not running afterwards")
        return
    status, output = run(["killall", name])
    say(f"{name} was still running (pid {' '.join(found.split())}); killall: exit {status} {output[:200]}")


def show(label, command, run=common.run):
    """Runs `command` and says, under `label`, its exit status and the start of its output on one line; returns the status."""
    status, output = run(command)
    say(f"{label}: exit {status} {' '.join(output.split())[:300]}")
    return status


def run_program(binary, environment, label, run=common.run):
    """Runs the program at `binary` under RUN_SECONDS, with VARIABLE set beside `environment` and its own VOPROBE lines going
    straight to the job's log, then ends VoiceOver if it was left running. Says how the run called `label` ended, and
    returns its exit status (None when it was stopped at the limit or could not start)."""
    began = time.monotonic()
    status, output = run([str(binary)], RUN_SECONDS, environment={**environment, VARIABLE: "1"}, capture=False)
    say(f"{label} ended: exit {status} in {time.monotonic() - began:.1f} s {output}")
    stop_if_running("VoiceOver", run)
    return status


def probe(scratch, environment=None, run=common.run):
    """The Mac's probe (see the module's comment), with its files in the folder `scratch`; returns whether the program ran.
    Anywhere but on a GitHub runner (judged by `environment`, this process's own when None) it says so and returns False,
    having compiled, opened, and run nothing. `run` runs each command (a test's stand-in records them instead)."""
    environment = dict(os.environ if environment is None else environment)
    if not runner_settings.on_github_runner(environment):
        say("not a GitHub runner (GITHUB_ACTIONS is not \"true\"), so nothing was compiled, opened, or run")
        return False
    scratch = Path(scratch)
    scratch.mkdir(parents=True, exist_ok=True)
    show("the runner", ["sw_vers"], run)
    status, developer = run(["xcode-select", "-p"])
    if status != 0 or not developer:
        say(f"xcode-select -p: exit {status} {developer[:200]}; nothing compiled")
        return False
    binary = scratch / "voiceover-service-probe"
    began = time.monotonic()
    status, output = run(compile_command(binary, developer.strip()), COMPILE_SECONDS)
    say(f"swiftc: exit {status} in {time.monotonic() - began:.0f} s {output[:600]}")
    if status != 0:
        return False
    document = scratch / "voiceover-probe.txt"
    document.write_text(TEXT, encoding="utf-8")
    show("open the text in TextEdit", ["open", "-a", "TextEdit", str(document)], run)
    time.sleep(OPEN_SECONDS)
    show("automation mode", AUTOMATION_STATUS, run)
    if run_program(binary, environment, "the program", run) == NO_WORDS:
        # testmanagerd refused every call of run 47746225434 ("Not authorized for performing UI testing actions"). Once more
        # with automation mode on: words then mean the mode was what was missing; the same refusal, that a plain program
        # is no test runner.
        show("turn automation mode on", AUTOMATION_ON, run)
        show("automation mode", AUTOMATION_STATUS, run)
        run_program(binary, environment, "the program with automation mode on", run)
    stop_if_running("TextEdit", run)
    return True
