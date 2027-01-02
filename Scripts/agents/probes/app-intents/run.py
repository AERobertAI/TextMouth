#!/usr/bin/env python3
"""Asks whether the system runs TextMouth's actions for a test when the iPhone app is signed to run locally (FR128).

The iPhone's interface tests of the actions (AppActionsUITests) run them as Shortcuts and Siri do, through Apple's
AppIntentsTesting. The runner builds the app unsigned (CODE_SIGNING_ALLOWED=NO), and the system then refuses every one:
"Unable to run internal tests on a Customer build" (AppIntentsServicesSecurityErrorDomain, code 803; part actions-iphone-b1 of
January 2, 2027). This probe builds the app and its interface tests as Xcode does for a simulator with no team, signed to run
locally, and runs one of those tests. Its report says whether that is enough, or whether the refusal is still there, which
would leave a team's signature as the only way.

The first run (part intents-signing-1) got past the refusal and met another answer: "com.textmouth.TextMouth.iOS is not
present" (AppIntentsServicesMetadataErrorDomain, code 400), 42 seconds after the app was installed in a simulator just booted,
though the build had written the app's Metadata.appintents. So the test is now tried up to TRIES times, which gives the system
some minutes to read the app's actions, and the report says at which try it passed, if at any. The whole of xcodebuild's
output is kept beside the report.

Run as a shared-list mac-tests program: `python3 -I -B Scripts/agents/probes/app-intents/run.py OUT MINUTES`.
Runs on a GitHub Actions runner only: it signs nothing with a keychain, but it builds, and boots a simulator.
"""
import json
import os
import subprocess
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True
AGENTS = Path(__file__).resolve().parents[2]
ROOT = AGENTS.parents[1]
sys.path.insert(0, str(AGENTS))
import runner_settings  # noqa: E402
import time_limit  # noqa: E402

SCHEME = "TextMouthiOS"
# Beside the part's results, not among them: what lies there is sent back, and a build takes 1.8 GB.
DERIVED = ROOT / "build" / "remote-DerivedData-ios"
# The test that asks the least of the app: Where Am I? with a book open.
TEST = "TextMouthiOSUITests/AppActionsUITests/testWhereAmIAnswersForTheOpenBook"
# What the system says when it refuses to run an action for a test, and when it doesn't know the app's actions (yet).
REFUSAL = "Unable to run internal tests on a Customer build"
UNKNOWN = "is not present"
# How often the test is tried before the probe gives up: each try is a new launch of the app, 40 seconds or more.
TRIES = 10
# The lines of xcodebuild's output that say what came of the test.
TELLING = ("error:", "Executed ", "Test Case ", "APP_ACTION", "** TEST", "AppIntentsServices", "CodeSign", "Signing Identity")


def device(listing):
    """The name of an iPhone simulator among `listing`, simctl's devices as JSON: an iPhone 17 if there is one, else the
    first iPhone, else None."""
    names = [found["name"] for runtime in json.loads(listing)["devices"].values() for found in runtime
             if found.get("isAvailable") and found["name"].startswith("iPhone")]
    return next((name for name in names if name == "iPhone 17"), names[0] if names else None)


def test_command(name, derived):
    """The argv that builds the app and its interface tests for the simulator `name` in the folder `derived`, signed to run
    locally, and runs the one test in that one simulator. No setting turns signing off, which is what the runner's own
    build does; the identity "-" needs no keychain and no team, and a simulator's build no profile."""
    return ["xcodebuild", "test", "-project", "TextMouth.xcodeproj", "-scheme", SCHEME,
            "-destination", f"platform=iOS Simulator,name={name}", "-derivedDataPath", str(derived),
            f"-only-testing:{TEST}", "-parallel-testing-enabled", "NO",
            "-retry-tests-on-failure", "-test-iterations", str(TRIES),
            "-test-timeouts-enabled", "YES", "-maximum-test-execution-time-allowance", "600",
            "CODE_SIGN_STYLE=Manual", "CODE_SIGN_IDENTITY=-", "CODE_SIGNING_REQUIRED=NO", "COMPILER_INDEX_STORE_ENABLE=NO"]


def run(out, limit_minutes, *, environment=None, run_command=subprocess.run):
    """Builds, runs the test, and prints what came of it with a closing Checks line. The check fails when the test does;
    the line before it says whether the system's refusal was the reason."""
    if not runner_settings.on_github_runner(os.environ if environment is None else environment):
        print("app-intents: builds only on GitHub's runners", file=sys.stderr)
        return 1
    Path(out).mkdir(parents=True, exist_ok=True)
    listed = run_command(["xcrun", "simctl", "list", "devices", "available", "-j"], cwd=ROOT, stdout=subprocess.PIPE,
                         stderr=subprocess.STDOUT, timeout=120)
    name = device(listed.stdout.decode("utf-8", "replace")) if listed.returncode == 0 else None
    if name is None:
        print(f"No iPhone simulator is there to test in (simctl's status {listed.returncode}).\nChecks: 1, failed: 1", flush=True)
        return 1
    started = time.monotonic()
    try:
        done = run_command(test_command(name, DERIVED), cwd=ROOT, stdout=subprocess.PIPE,
                           stderr=subprocess.STDOUT, timeout=max(60, limit_minutes * 60 - 180))
        said, status = done.stdout.decode("utf-8", "replace"), done.returncode
    except subprocess.TimeoutExpired as error:
        said, status = (error.stdout or b"").decode("utf-8", "replace"), time_limit.TIMED_OUT
    (Path(out) / "xcodebuild.log").write_text(said, encoding="utf-8")
    telling = [line for line in said.splitlines() if any(word in line for word in TELLING)]
    failed_tries = sum(1 for line in telling if line.startswith("Test Case ") and " failed (" in line)
    print(f"== the test in {name}, signed to run locally: status {status}, {time.monotonic() - started:.0f} s", flush=True)
    print("\n".join(line[:600] for line in telling[-90:]), flush=True)
    if status == 0 and failed_tries == 0:
        print("ANSWER: the system ran the action for the test: signing to run locally is enough.", flush=True)
    elif status == 0:
        print(f"ANSWER: the system ran the action at try {failed_tries + 1}: signing to run locally is enough, and the "
              "system needs time after the install before it knows the app's actions.", flush=True)
    elif REFUSAL in said:
        print("ANSWER: the system still refuses, in the same words: signing to run locally is not enough.", flush=True)
    elif UNKNOWN in said:
        print(f"ANSWER: signing to run locally gets past the refusal, but in {failed_tries} tries the system never came to "
              "know the app's actions.", flush=True)
    else:
        print("ANSWER: none. The test failed for another reason than the system's refusal, or never ran.", flush=True)
    print(f"Checks: 1, failed: {1 if status else 0}", flush=True)
    return 1 if status else 0


def main(argv):
    """Parses `OUT MINUTES` and runs the probe."""
    if len(argv) != 2:
        print("usage: run.py OUT MINUTES", file=sys.stderr)
        return 2
    return run(argv[0], float(argv[1]))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
