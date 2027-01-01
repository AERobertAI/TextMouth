#!/usr/bin/env python3
"""Builds both apps with the light size settings, as `make check` does before a release, and measures them (TL124).

Run as a shared-list mac-tests program: `python3 -I -B Scripts/agents/probes/app-sizes/run.py OUT MINUTES`.
The two sections in run.log are "iPhone app" and "Mac app"; the lines after each say which files and
libraries the bytes are in, and whether the system can find and run the app's actions (FR128). The linker's
map of each app comes back too, packed, so that two versions can be compared symbol by symbol. The probe
app-sizes-full does the same with the full size settings. Runs on a GitHub Actions runner only.
"""
import gzip
import os
import shutil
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

MEASURE = ["python3", "-I", "-B", "Scripts/ios/app-size.py"]
ACTIONS = ["python3", "-I", "-B", "Scripts/app_actions.py"]
# Where the two builds leave their apps.
IPHONE_APP = "build/ios-size-DerivedData/Build/Products/Release-iphoneos/TextMouth.app"
MAC_APP = "build/TextMouth.app"
# The longest the iPhone's build may take, in minutes: a full one compiled for 25 and linked for 24 more (0.6.16).
BUILD_MINUTES = "90"


def steps(profile):
    """Each app's commands for the size `profile`, in order. The builds are the gate's own, and the Mac's is asked for its
    map as the iPhone's always is."""
    reported = ["--profile", profile, "--summary", "--top", "15"]
    return {
        "iPhone app": [[*MEASURE, "build", "--limit-minutes", BUILD_MINUTES, *reported], [*ACTIONS, IPHONE_APP]],
        "Mac app": [["make", "build", "SIGN_APP=:", f"SIZE_PROFILE={profile}", "EXTRA_SETTINGS=LD_GENERATE_MAP_FILE=YES"],
                    [*MEASURE, "measure", MAC_APP, *reported], [*ACTIONS, MAC_APP]],
    }


def keep_link_maps(build, out):
    """Packs each linker's map under the folder `build` into the folder `out`, named for its app."""
    for found in sorted(Path(build).glob("**/*LinkMap-normal-arm64.txt")):
        name = f"{'iphone' if 'iphoneos' in str(found.relative_to(build)) else 'mac'}-{found.stem}.txt.gz"
        with open(found, "rb") as source, gzip.open(Path(out) / name, "wb") as packed:
            shutil.copyfileobj(source, packed)
        print(f"Kept the map {name}", flush=True)


def run(out, limit_minutes, *, profile="light", environment=None, run_command=subprocess.run, build=ROOT / "build"):
    """Builds and measures both apps with the size `profile`, printing each step's report and a closing Checks line.
    `build` is where they are built."""
    if not runner_settings.on_github_runner(os.environ if environment is None else environment):
        print("app-sizes: builds only on GitHub's runners", file=sys.stderr)
        return 1
    Path(out).mkdir(parents=True, exist_ok=True)
    began, failures, apps = time.monotonic(), 0, steps(profile)
    for app, commands in apps.items():
        for command in commands:
            started = time.monotonic()
            left = max(60, limit_minutes * 60 - (started - began))
            try:
                done = run_command(command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=left)
                said, status = done.stdout.decode("utf-8", "replace"), done.returncode
            except subprocess.TimeoutExpired as error:
                said, status = (error.stdout or b"").decode("utf-8", "replace"), time_limit.TIMED_OUT
            # A build's own output is long: its end is enough, and all of what the measuring says.
            kept = said if "measure" in command or "--summary" in command else said[-3000:]
            print(f"== {app}: {' '.join(command[:6])}: status {status}, {time.monotonic() - started:.0f} s\n{kept[-9000:]}\n",
                  end="", flush=True)
            if status:
                failures += 1
                break
    keep_link_maps(build, out)
    print(f"Checks: {len(apps)}, failed: {failures}", flush=True)
    return 1 if failures else 0


def main(argv, profile="light"):
    """Parses `OUT MINUTES` and runs the size measurements with the size `profile`."""
    if len(argv) != 2:
        print("usage: run.py OUT MINUTES", file=sys.stderr)
        return 2
    return run(argv[0], float(argv[1]), profile=profile)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
