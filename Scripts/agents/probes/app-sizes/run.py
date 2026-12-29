#!/usr/bin/env python3
"""Builds both apps with the light size settings, as `make check` does before a release, and measures them (TL124).

Run as a shared-list mac-tests program: `python3 -I -B Scripts/agents/probes/app-sizes/run.py OUT MINUTES`.
The two sections in run.log are "iPhone app" and "Mac app"; the lines after each say which files and
libraries the bytes are in. The linker's map of each app comes back too, packed, so that two versions
can be compared symbol by symbol. Runs on a GitHub Actions runner only.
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
# Each app's commands, in order: the builds are the gate's own, and the Mac's is asked for its map as the iPhone's always is.
STEPS = {
    "iPhone app": [[*MEASURE, "build", "--profile", "light", "--summary", "--top", "15"]],
    "Mac app": [["make", "build", "SIGN_APP=:", "SIZE_PROFILE=light", "EXTRA_SETTINGS=LD_GENERATE_MAP_FILE=YES"],
                [*MEASURE, "measure", "build/TextMouth.app", "--profile", "light", "--summary", "--top", "15"]],
}


def keep_link_maps(build, out):
    """Packs each linker's map under the folder `build` into the folder `out`, named for its app."""
    for found in sorted(Path(build).glob("**/*LinkMap-normal-arm64.txt")):
        name = f"{'iphone' if 'iphoneos' in str(found.relative_to(build)) else 'mac'}-{found.stem}.txt.gz"
        with open(found, "rb") as source, gzip.open(Path(out) / name, "wb") as packed:
            shutil.copyfileobj(source, packed)
        print(f"Kept the map {name}", flush=True)


def run(out, limit_minutes, *, environment=None, run_command=subprocess.run, build=ROOT / "build"):
    """Builds and measures both apps, printing each step's report and a closing Checks line. `build` is where they are built."""
    if not runner_settings.on_github_runner(os.environ if environment is None else environment):
        print("app-sizes: builds only on GitHub's runners", file=sys.stderr)
        return 1
    Path(out).mkdir(parents=True, exist_ok=True)
    began, failures = time.monotonic(), 0
    for app, commands in STEPS.items():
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
    print(f"Checks: {len(STEPS)}, failed: {failures}", flush=True)
    return 1 if failures else 0


def main(argv):
    """Parses `OUT MINUTES` and runs the size measurements."""
    if len(argv) != 2:
        print("usage: run.py OUT MINUTES", file=sys.stderr)
        return 2
    return run(argv[0], float(argv[1]))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
