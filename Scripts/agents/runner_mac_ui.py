"""runner_mac_ui.py: runs the Mac's interface tests on a GitHub runner (FU42).

A request of a shared list's mac-tests part names them in "mac_ui_classes", and holds no other classes or areas
(run-on-runner.py runs this script in their place). The Mac's interface tests live in TextMouthMacUITests and in no
project of the repository: this script generates one from mac-ui/MacUITests.yml with XcodeGen (which every macOS job
installs), builds the Mac app, and runs the named classes with xcodebuild, whose whole output goes to the log. It prints run-area.py's reading of that log, so the run's
verdict is read as any other's.

It does nothing anywhere but on a GitHub runner: the tests open the app, which would open on the user's screen.

Python 3 standard library only.

Usage: python3 -I -B Scripts/agents/runner_mac_ui.py --derived DIR --log FILE [--xcodebuild-arg=ARG ...] CLASS...
An ARG goes to the xcodebuild that runs the tests (the runner repeats them that way).
"""
import argparse
import os
import subprocess
import sys
import time
from dataclasses import replace
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
AGENTS = Path(__file__).resolve().parent
ROOT = AGENTS.parents[1]
sys.path.insert(0, str(AGENTS))
sys.path.insert(0, str(AGENTS.parent / "test"))
import crash_reports  # noqa: E402  (reading a crash report)
import process_groups  # noqa: E402  (a stopped run ends xcodebuild with it)
import runner_audio_probe as common  # noqa: E402  (the runner's shared command runner, `run`)
import runner_mac_ui_site  # noqa: E402  (the web site and the files that the screen walks open)
import runner_settings  # noqa: E402  (the one check that a step runs on a GitHub runner)
import runner_size_trial  # noqa: E402  (finding TextMouth's crash reports)
import runner_voiceover_probe  # noqa: E402  (the command that builds the Mac app)
import testkit  # noqa: E402  (reading an xcodebuild log)

# The request key that names the classes.
REQUEST_KEY = "mac_ui_classes"
SPEC = AGENTS / "mac-ui" / "MacUITests.yml"
# The project XcodeGen makes from SPEC, its scheme and its test target.
PROJECT = "TextMouthMacUITests.xcodeproj"
SCHEME = "TextMouthMacUITests"
# What the tests read from their environment (MacUITestCase, ScreenWalk), by the names xcodebuild hands a runner: that they may
# run, the app's path, the folder of the files and the address of the site that runner_mac_ui_site.py makes.
ALLOWED_VARIABLE = "TEST_RUNNER_TEXTMOUTH_MAC_UI_TESTS"
APP_VARIABLE = "TEST_RUNNER_TEXTMOUTH_MAC_UI_APP"
FILES_VARIABLE = "TEST_RUNNER_TEXTMOUTH_MAC_UI_FILES"
SITE_VARIABLE = "TEST_RUNNER_TEXTMOUTH_MAC_UI_SITE"
# The seconds one test may take, and the most that a test may ask for itself (ScreenWalk.allowance).
TEST_ALLOWANCE = 300
LONGEST_ALLOWANCE = 600
# Launch Services' own tool: with -u it forgets the app at a path.
LSREGISTER = ("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/"
              "lsregister")
# What a failed run appends to its log: the app's own debug log (the default data folder's) and the unified log's lines,
# the last APP_LINES of each.
DEBUG_LOG = Path.home() / ".TextMouth" / "Logs" / "textmouth_debug.log"
LOG_SHOW = ["log", "show", "--last", "15m", "--style", "compact", "--predicate", 'process == "TextMouth"']
APP_LINES = 80
# How many frames of a crash's thread a failed run shows: enough to see a cycle of calls come round.
CRASH_FRAMES = 40


# Has the app built here keep what tells the system of its actions in Shortcuts and Siri, which a Debug build leaves out
# (project.yml): AppActionsMacUITests runs them as the system does.
KEEP_ACTIONS = "LM_SKIP_METADATA_EXTRACTION=NO"


# The class that runs the app's actions through Apple's AppIntentsTesting, and the compilation condition that puts it into
# the bundle. A bundle that links that framework loads only on a Mac whose macOS is as new as Xcode's own, and on any other
# no test of the bundle runs at all (January 2, 2027: macOS 27.0.1 under Xcode 27.2). So it is compiled in only when asked for.
ACTIONS_CLASS = "AppActionsMacUITests"
WITH_ACTIONS = "SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) TEXTMOUTH_ACTIONS_TESTS"


def classes_of(request):
    """The Mac interface test classes `request` names, in order."""
    return list(request.get(REQUEST_KEY, [])) if isinstance(request, dict) else []


def test_command(project, derived, classes, extra=()):
    """The xcodebuild command that builds the bundle of `project` in `derived` and runs `classes` of it, with the arguments `extra`."""
    return ["xcodebuild", "test", "-project", str(project), "-scheme", SCHEME, "-destination", "platform=macOS",
            "-derivedDataPath", str(derived), "-test-timeouts-enabled", "YES",
            "-default-test-execution-time-allowance", str(TEST_ALLOWANCE),
            "-maximum-test-execution-time-allowance", str(LONGEST_ALLOWANCE), *extra,
            *([WITH_ACTIONS] if ACTIONS_CLASS in classes else []),
            *(f"-only-testing:{SCHEME}/{name}" for name in classes)]


def forget_other_copies(app, run=common.run, build=ROOT / "build"):
    """Has Launch Services forget each copy of TextMouth in `build` but `app`. Returns a line for the log on each.

    A test opens a book as Finder does, so the system looks for the app by its bundle ID. On a Mac that had run
    another part of the list it started that part's copy, and XCTest never saw its own app come up (December 30,
    2026)."""
    app = app.resolve()
    others = sorted(path for path in build.resolve().rglob(app.name) if path != app)
    return [f"FORGOTTEN by Launch Services, exit {run([LSREGISTER, '-u', str(path)])[0]}: {path}\n"
            for path in others]


def run_tests(classes, derived, log, environment, run=process_groups.run, app_run=common.run, extra=()):
    """Generates the project, builds the app, and runs `classes` with the xcodebuild arguments `extra`, all output in `log`.
    `run` runs each command and returns its exit status, and `app_run` runs the ones about other copies of the app (a
    test's stand-ins record them instead). Returns the exit status of the first step that failed, or of the tests."""
    work = Path(derived) / "mac-ui"
    project = work / "project"
    # XcodeGen writes the project into a folder that exists, and fails when there is none.
    project.mkdir(parents=True, exist_ok=True)
    app_derived = work / "app-DerivedData"
    app = app_derived / "Build" / "Products" / "Debug" / "TextMouth.app"
    files = work / "files"
    files.mkdir(exist_ok=True)
    runner_mac_ui_site.write_archive(files)
    site, address = runner_mac_ui_site.serve()
    steps = [(["xcodegen", "generate", "--spec", str(SPEC), "--project", str(project)], {}),
             (runner_voiceover_probe.app_build_command(app_derived) + [KEEP_ACTIONS], {}),
             (test_command(project / PROJECT, work / "bundle-DerivedData", classes, extra),
              {ALLOWED_VARIABLE: "1", APP_VARIABLE: str(app), FILES_VARIABLE: str(files), SITE_VARIABLE: address})]
    try:
        with open(log, "wb") as out:
            out.writelines(line.encode() for line in forget_other_copies(app, app_run))
            for command, variables in steps:
                out.flush()
                status = run(command, cwd=ROOT, stdout=out, stderr=subprocess.STDOUT, env={**environment, **variables})
                if status:
                    return status
        return 0
    finally:
        site.shutdown()
        site.server_close()


def append_app_lines(log, run=common.run, debug_log=DEBUG_LOG):
    """Appends the app's last lines to the file `log`, each begun by "APP-LOG", so that a failed run says what the app
    did: the unified log's and the debug log's. A log that cannot be read says so instead."""
    status, output = run(LOG_SHOW)
    sections = [("log show", output if status == 0 else f"exit {status} {output[-300:]}")]
    try:
        sections.append(("debug log", debug_log.read_text(encoding="utf-8", errors="replace")))
    except OSError as error:
        sections.append(("debug log", f"could not be read: {error}"))
    with open(log, "a", encoding="utf-8") as out:
        for name, text in sections:
            out.writelines(f"APP-LOG {name}: {line}\n" for line in text.splitlines()[-APP_LINES:])


def append_crashes(log, paths):
    """Appends a line to the file `log` for each of TextMouth's crash reports `paths`: the crash's kind, and the calls of the
    thread it came to, the innermost first."""
    with open(log, "a", encoding="utf-8") as out:
        for path in paths:
            report = crash_reports.read_crash_report(path)
            body = report[1] if report else {}
            thread = crash_reports.crashed_thread(body)
            exception = body.get("exception") or {}
            calls = " < ".join(crash_reports.frame_symbols(thread, limit=CRASH_FRAMES))
            out.write(f"CRASH-REPORT {path.name}: {exception.get('type', '?')} {exception.get('subtype', '')} on "
                      f"{thread.get('queue') or thread.get('name') or 'an unnamed thread'}: {calls or 'not readable'}\n")


def main(argv, environment=None, run=process_groups.run, app_run=common.run, crashes=runner_size_trial.crash_reports):
    """Runs the tests and prints the result; exits by it."""
    parser = argparse.ArgumentParser(prog="runner_mac_ui.py", description=__doc__.splitlines()[0])
    parser.add_argument("--derived", required=True)
    parser.add_argument("--log", required=True)
    parser.add_argument("--xcodebuild-arg", action="append", default=[])
    parser.add_argument("classes", nargs="+")
    args = parser.parse_args(argv)
    environment = dict(os.environ if environment is None else environment)
    if not runner_settings.on_github_runner(environment):
        print("runner_mac_ui.py: the Mac's interface tests run on GitHub's runners only\nFAILED")
        return 1
    began = time.time()
    status = run_tests(args.classes, args.derived, args.log, environment, run, app_run, args.xcodebuild_arg)
    summary = testkit.summarize_log(Path(args.log).read_text(encoding="utf-8", errors="replace"), ROOT)
    if status:
        summary = replace(summary, succeeded=False)
    if not summary.passed:
        append_app_lines(args.log, app_run)
        append_crashes(args.log, crashes(began))
    print("\n".join(testkit.format_summary(summary)))
    return 0 if summary.passed else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
