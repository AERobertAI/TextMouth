"""runner_voiceover_probe.py: does VoiceOver start, move, and give back its words on a GitHub runner (TL50)?

Xcode 27's XCUIAutomation drives VoiceOver from a test: `XCUIDevice.shared.voiceOverService` turns it on and off, moves it,
and returns what it spoke for the element it reached. Whether that works on GitHub's runners was unknown, and FR78's page
needs tests that VoiceOver's focus never moves under the user. Three probes ask, all from one request sent by hand:

- the iPhone's: the interface test VoiceOverProbeUITests, in the iOS simulator. run-ios-ui-tests.py hands the test runner
  RUNNER_VARIABLE (xcodebuild passes it on without its TEST_RUNNER_ prefix) when the request asks (`runner_variables`);
- the Mac's two, which `probe` runs (run-on-runner.py calls it before its tests, on its first shard only):
  - `program_probe` compiles probes/voiceover-service-probe.swift, a plain program outside any test runner, opens a text
    file in TextEdit for VoiceOver to read (the program drives VoiceOver on its main thread, so a window of its own could
    not answer VoiceOver), and runs the program under a time limit. testmanagerd refused every call of runs 47746225434
    and 47756269117 ("Not authorized for performing UI testing actions", XCTDaemonErrorDomain 41), even after the second
    run's `automationmodetool enable-automationmode-without-authentication` (which allows UI automation mode without a
    password, and does not turn it on): only a UI test runner may drive VoiceOver;
  - `ui_probe` is that test runner: it generates probes/voiceover-mac/VoiceOverMacProbe.yml's project of its own with
    XcodeGen (which every macOS job installs), builds the Mac app, and tests the bundle's VoiceOverMacProbeUITests over
    the app's first window, handing the test runner RUNNER_VARIABLE and the app's path (RUNNER_APP_VARIABLE).
  Each step makes sure VoiceOver and the app it used are not left running.

**All turn VoiceOver on,** which on the development Mac would take over the user's own VoiceOver. So:
- only a request sent by hand with `"voiceover_probe": true` asks (`asked`), and no train or suite sets the key (a test of
  test_run_ios_ui_tests.py finds every tracked file that names it or the variable);
- `probe` does nothing anywhere but on a GitHub runner, before it compiles, generates, builds, or runs anything; the program
  refuses too unless VARIABLE is 1 and GITHUB_ACTIONS is "true", each test skips unless VARIABLE is 1, and each leaves
  VoiceOver alone if VoiceOver is on already;
- the Mac's bundle is in no project of the development Mac (see VoiceOverMacProbe.yml): nothing there can build or run it.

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
# The variable that names the app the Mac's bundle launches, by the name xcodebuild takes it by for the test runner.
RUNNER_APP_VARIABLE = RUNNER_VARIABLE + "_APP"
# The Mac's program, and the record it shares with the iPhone's test (the calls timed and printed), which it is compiled with.
AGENTS = Path(__file__).resolve().parent
ROOT = AGENTS.parents[1]
PROBE_SOURCE = AGENTS / "probes" / "voiceover-service-probe.swift"
RECORD_SOURCE = ROOT / "TextMouthiOSUITests" / "VoiceOverProbeRecord.swift"
# The Mac's UI-testing bundle: the XcodeGen spec of its project of its own, the project's name, and its scheme.
UI_SPEC = AGENTS / "probes" / "voiceover-mac" / "VoiceOverMacProbe.yml"
UI_PROJECT = "VoiceOverMacProbe.xcodeproj"
UI_SCHEME = "VoiceOverMacProbeUITests"
# The app the bundle's test launches: the Mac app, built here, or TextEdit when that build fails, so that the run still
# says whether VoiceOver speaks to a test runner.
TEXTEDIT = "/System/Applications/TextEdit.app"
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
# macOS's UI automation mode, which testmanagerd's UI testing actions need: the command that says whether it is on, and
# whether turning it on asks for a password.
AUTOMATION_STATUS = ["automationmodetool"]
# The limits of the Mac's bundle, in seconds: the Mac app's build (a clean one, in a folder of its own), the bundle's
# xcodebuild run (its build and its one test), and what xcodebuild allows the test itself, which the test's budget for
# calling VoiceOver fits in (VoiceOverMacProbeUITests.budget). Guesses, not measurements.
APP_BUILD_SECONDS = 1200
UI_RUN_SECONDS = 900
UI_TEST_ALLOWANCE = 300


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


def program_probe(scratch, environment, run=common.run):
    """The Mac's plain program (see the module's comment), with its files in the folder `scratch`: compiles it, opens the
    text in TextEdit, runs the program, and ends TextEdit. Returns the program's exit status (None when it was not
    compiled, was stopped at its limit, or could not start)."""
    status, developer = run(["xcode-select", "-p"])
    if status != 0 or not developer:
        say(f"xcode-select -p: exit {status} {developer[:200]}; nothing compiled")
        return None
    binary = scratch / "voiceover-service-probe"
    began = time.monotonic()
    status, output = run(compile_command(binary, developer.strip()), COMPILE_SECONDS)
    say(f"swiftc: exit {status} in {time.monotonic() - began:.0f} s {output[:600]}")
    if status != 0:
        return None
    document = scratch / "voiceover-probe.txt"
    document.write_text(TEXT, encoding="utf-8")
    show("open the text in TextEdit", ["open", "-a", "TextEdit", str(document)], run)
    time.sleep(OPEN_SECONDS)
    status = run_program(binary, environment, "the program", run)
    stop_if_running("TextEdit", run)
    return status


def app_build_command(derived):
    """The xcodebuild command that builds the Mac app, Debug, in the derived-data folder `derived`, with signing off as the
    hosted tests build it."""
    return ["xcodebuild", "build", "-project", str(ROOT / "TextMouth.xcodeproj"), "-scheme", "TextMouth",
            "-configuration", "Debug", "-destination", "platform=macOS", "-derivedDataPath", str(derived),
            "CODE_SIGNING_ALLOWED=NO", "COMPILER_INDEX_STORE_ENABLE=NO"]


def build_app(scratch, run=common.run):
    """Builds the Mac app in the folder `scratch`, and returns the path of the app for the bundle's test to launch: the Mac
    app, or TextEdit when the build failed, saying which and, after a failure, why (the build's first errors, since its
    whole output is too long for the log)."""
    derived = scratch / "app-DerivedData"
    began = time.monotonic()
    status, output = run(app_build_command(derived), APP_BUILD_SECONDS)
    took = f"in {time.monotonic() - began:.0f} s"
    app = derived / "Build" / "Products" / "Debug" / "TextMouth.app"
    if status == 0 and app.is_dir():
        say(f"build the Mac app: exit 0 {took}")
        return app
    errors = [line.strip() for line in output.splitlines() if "error:" in line][:10]
    why = f"no app at {app}" if status == 0 else " | ".join(errors) or output[-600:]
    say(f"build the Mac app: exit {status} {took}, so the bundle's test launches TextEdit; {why}")
    return Path(TEXTEDIT)


def ui_test_command(project, derived):
    """The xcodebuild command that builds the bundle of the generated `project` in the derived-data folder `derived` and runs
    its test, which xcodebuild holds to UI_TEST_ALLOWANCE."""
    return ["xcodebuild", "test", "-project", str(project), "-scheme", UI_SCHEME, "-destination", "platform=macOS",
            "-derivedDataPath", str(derived), "-test-timeouts-enabled", "YES",
            "-default-test-execution-time-allowance", str(UI_TEST_ALLOWANCE),
            "-maximum-test-execution-time-allowance", str(UI_TEST_ALLOWANCE)]


def ui_probe(scratch, environment, run=common.run):
    """The Mac's UI-testing bundle (see the module's comment), with its files in the folder `scratch`: generates its project,
    builds the Mac app, and runs the test under UI_RUN_SECONDS with RUNNER_VARIABLE and RUNNER_APP_VARIABLE beside
    `environment`, its output, the test's VOPROBE lines among it, going straight to the job's log; then ends VoiceOver and
    the app if either was left running. Returns the test run's exit status (None when the project was not generated, or
    the run was stopped at its limit or could not start)."""
    folder = scratch / "project"
    # XcodeGen writes the project into a folder that exists, and fails when there is none.
    folder.mkdir(parents=True, exist_ok=True)
    generate = ["xcodegen", "generate", "--spec", str(UI_SPEC), "--project", str(folder)]
    if show("generate the bundle's project", generate, run) != 0:
        return None
    app = build_app(scratch, run)
    began = time.monotonic()
    variables = {RUNNER_VARIABLE: "1", RUNNER_APP_VARIABLE: str(app)}
    status, output = run(ui_test_command(folder / UI_PROJECT, scratch / "bundle-DerivedData"), UI_RUN_SECONDS,
                         environment={**environment, **variables}, capture=False)
    say(f"the bundle's test run ended: exit {status} in {time.monotonic() - began:.1f} s {output}")
    stop_if_running("VoiceOver", run)
    stop_if_running(app.stem, run)
    return status


def probe(scratch, environment=None, run=common.run):
    """The Mac's two probes (see the module's comment), with their files in the folder `scratch`: the plain program, then the
    UI-testing bundle, whatever the program did. Returns whether they ran. Anywhere but on a GitHub runner (judged by
    `environment`, this process's own when None) it says so and returns False, having compiled, generated, built, opened,
    and run nothing. `run` runs each command (a test's stand-in records them instead)."""
    environment = dict(os.environ if environment is None else environment)
    if not runner_settings.on_github_runner(environment):
        say("not a GitHub runner (GITHUB_ACTIONS is not \"true\"), so nothing was compiled, generated, built, opened, or "
            "run")
        return False
    scratch = Path(scratch)
    scratch.mkdir(parents=True, exist_ok=True)
    show("the runner", ["sw_vers"], run)
    show("automation mode", AUTOMATION_STATUS, run)
    program_probe(scratch, environment, run)
    ui_probe(scratch, environment, run)
    return True
