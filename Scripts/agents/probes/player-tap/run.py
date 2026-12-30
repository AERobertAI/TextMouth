#!/usr/bin/env python3
"""Measures what an AVPlayer does with a processing tap, for the Audio pitch of audiobooks (FU47).

Run as a shared-list mac-tests program: `python3 -I -B Scripts/agents/probes/player-tap/run.py OUT MINUTES`.
It builds player-tap.swift, whose comment says what is measured, and plays a test signal with it while it listens to the
Mac's own output. Everything it finds is in run.log. Runs on a GitHub Actions runner only, since it makes sound.
"""
import os
import subprocess
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True
HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[1]))
import runner_settings  # noqa: E402  (the one check that a step runs on a GitHub runner)

SOURCE = HERE / "player-tap.swift"
# The ways of listening to the Mac's own output, best first.
WAYS = ("process-tap", "screen")


def show(label, command, seconds=60):
    """Prints a command's output under `label`; returns its exit status, or None when it took longer than `seconds`."""
    print(f"-- {label}", flush=True)
    try:
        return subprocess.run(command, timeout=seconds, stdin=subprocess.DEVNULL, stderr=subprocess.STDOUT).returncode
    except subprocess.TimeoutExpired:
        print(f"stopped after {seconds} seconds", flush=True)
        return None


def run(limit_minutes, *, environment=None):
    """Builds the probe, makes its files, and plays every case. Returns the exit status."""
    if not runner_settings.on_github_runner(os.environ if environment is None else environment):
        print("player-tap: plays only on GitHub's runners", file=sys.stderr)
        return 1
    with tempfile.TemporaryDirectory(prefix="player-tap-") as scratch:
        folder = Path(scratch)
        binary = folder / "player-tap"
        show("the Mac", ["sw_vers"])
        show("its sound", ["system_profiler", "SPAudioDataType"])
        if show("building", ["swiftc", "-O", "-swift-version", "5", "-suppress-warnings", str(SOURCE), "-o", str(binary)], 600) != 0:
            print("Checks: 1, failed: 1")
            return 1
        # The offline trial writes the signal, which afconvert then makes an AAC file of.
        show("offline, into memory", [str(binary), "offline", scratch], 120)
        show("an AAC file", ["afconvert", "-f", "m4af", "-d", "aac", "-b", "128000",
                             str(folder / "one-44100.wav"), str(folder / "one-44100.m4a")])
        # What the Mac lets a program record is only read. Each way of listening is tried by itself, as one may never answer.
        show("what programs may record", ["sqlite3", str(Path.home() / "Library/Application Support/com.apple.TCC/TCC.db"),
                                          "select service, client, auth_value from access where service like '%Capture%' or service like '%Microphone%'"])
        way = next((way for way in WAYS if show(f"trial of {way}", [str(binary), "trial", way, scratch], 60) == 0), "none")
        return show("live", [str(binary), "live", way, scratch], max(60, int(limit_minutes * 60) - 540)) or 0


def main(argv):
    """Parses `OUT MINUTES` and runs the probe; OUT holds nothing but the log that the runner writes."""
    if len(argv) != 2:
        print("usage: run.py OUT MINUTES", file=sys.stderr)
        return 2
    return run(float(argv[1]))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
