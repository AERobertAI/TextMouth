#!/usr/bin/env python3
"""runner_sound_restarts.py: measures whether repeated restarts of coreaudiod stop an iPhone simulator from booting (TL103).

On December 25, 2026, a simulator failed to boot in 4 of 6 iPhone parts that were the 11th or 12th part of their GitHub Mac,
and in none of 21 earlier ones, always with "SimAudioProcessorServices failed to create an audio route descriptor". Ending
CoreSimulatorService between parts did not stop it. This script tests the remaining suspect: `make_ready` in runner_list.py
restarted coreaudiod before every part, so restarts grew with the parts.

What it measures, in order:
  1. Control: boot one iPhone simulator, wait until booted, shut it down, CONTROL_ROUNDS (8) times without restarting coreaudiod.
  2. Restarts: up to RESTART_ROUNDS (20) rounds of restarting coreaudiod and waiting for an output device (sharing
     runner_list.restart_audio), then booting and shutting down the same simulator.
  3. After the first boot failure in the restart rounds, four recovery tries in order:
     - retry without a restart;
     - wait 60 seconds, then retry;
     - end CoreSimulatorService, then retry;
     - restart coreaudiod once more, then retry.

One line is printed per round (and per recovery try) with the round, restarts so far, seconds to boot, result, audio device
count, and count of processes whose name holds "Sim" or "audio". The last line says plainly "failed first after N restarts" or
"20 restarts, no failure", with the control's result and which recovery tries helped.

Every command has a time limit. The script exits 0 (PASSED) once it has measured, whatever it found, and refuses to run
anywhere but on a GitHub runner (exit 2). Python 3 standard library only.
"""
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

# Importing siblings must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import runner_list  # noqa: E402
import runner_settings  # noqa: E402

# How many control boots (without restarting coreaudiod) and how many restart rounds to run.
CONTROL_ROUNDS = 8
RESTART_ROUNDS = 20
# Preferred iPhone simulator name; any available iPhone on the newest iOS runtime is used if missing.
PREFERRED_DEVICE = "iPhone 17"
# Time limits for each command, in seconds.
BOOT_SECONDS = 180
SIMCTL_SECONDS = 60
PROBE_SECONDS = 30
COMMAND_SECONDS = 60
RECOVERY_WAIT_SECONDS = 60


def run_cmd(command, timeout):
    """Runs `command` with `timeout` seconds and returns (returncode_or_None_on_timeout, stdout, stderr)."""
    try:
        done = subprocess.run(command, capture_output=True, text=True, timeout=timeout, stdin=subprocess.DEVNULL)
        return done.returncode, done.stdout or "", done.stderr or ""
    except subprocess.TimeoutExpired:
        return None, "", f"timed out after {timeout} s"
    except OSError as error:
        return 127, "", str(error)


def _runtime_version(runtime_id):
    """Parses the numeric version from a runtime identifier such as '...SimRuntime.iOS-27-2'."""
    found = re.search(r"SimRuntime\.iOS-(\d+(?:-\d+)*)", runtime_id)
    return tuple(int(part) for part in found.group(1).split("-")) if found else ()


def pick_simulator(run):
    """Picks an available iPhone simulator from `xcrun simctl list devices available -j`.
    Returns (udid, name, state) or None when none is available."""
    status, stdout, _ = run(["xcrun", "simctl", "list", "devices", "available", "-j"], SIMCTL_SECONDS)
    if status != 0:
        return None
    try:
        by_runtime = json.loads(stdout).get("devices", {})
    except (ValueError, AttributeError):
        return None
    if not isinstance(by_runtime, dict):
        return None
    ios_runtimes = sorted((r for r in by_runtime if "SimRuntime.iOS-" in r), key=_runtime_version, reverse=True)
    for runtime in ios_runtimes:
        iphones = [d for d in by_runtime.get(runtime, [])
                   if isinstance(d, dict) and d.get("isAvailable", True) and str(d.get("name", "")).startswith("iPhone")
                   and d.get("udid")]
        if not iphones:
            continue
        chosen = next((d for d in iphones if d.get("name") == PREFERRED_DEVICE), iphones[0])
        return chosen["udid"], chosen["name"], str(chosen.get("state", ""))
    return None


def count_audio_devices(run):
    """Counts coreaudiod's audio devices via `system_profiler SPAudioDataType -json`, or returns None on error."""
    status, stdout, _ = run(["system_profiler", "SPAudioDataType", "-json"], PROBE_SECONDS)
    if status != 0:
        return None
    try:
        sections = json.loads(stdout).get("SPAudioDataType", [])
    except (ValueError, AttributeError):
        return None
    if not isinstance(sections, list):
        return None
    total = 0
    for section in sections:
        if isinstance(section, dict):
            items = section.get("_items")
            total += len(items) if isinstance(items, list) else 1
    return total


def count_sim_audio_procs(run):
    """Counts running processes whose name holds 'Sim' or 'audio' (case-insensitive) via `ps -axo comm=`."""
    status, stdout, _ = run(["ps", "-axo", "comm="], PROBE_SECONDS)
    if status != 0:
        return None
    count = 0
    for line in stdout.splitlines():
        name = os.path.basename(line.strip())
        lower = name.lower()
        if "sim" in lower or "audio" in lower:
            count += 1
    return count


def _clean_detail(stdout, stderr):
    """One short line from a failed command's stderr/stdout, for the round log."""
    text = " ".join((stderr or stdout or "").split())
    return text[:180]


def boot_and_shutdown(udid, run, clock):
    """Boots `udid` (`simctl bootstatus -b`), measures boot seconds, then shuts it down.
    Returns (booted_ok, boot_seconds, result_label)."""
    began = clock()
    status, stdout, stderr = run(["xcrun", "simctl", "bootstatus", udid, "-b"], BOOT_SECONDS)
    elapsed = max(0.0, clock() - began)
    if status == 0:
        ok, label = True, "ok"
    elif status is None:
        ok, label = False, "timeout"
    else:
        detail = _clean_detail(stdout, stderr)
        ok, label = False, f"fail(rc={status}" + (f": {detail})" if detail else ")")
    # Always shut down after a boot attempt so the next round starts from Shutdown.
    run(["xcrun", "simctl", "shutdown", udid], SIMCTL_SECONDS)
    return ok, elapsed, label


def format_line(label, restarts, boot_seconds, result, audio_devices, procs, extra=""):
    """Formats one round's single log line."""
    devices = "?" if audio_devices is None else str(audio_devices)
    proc_count = "?" if procs is None else str(procs)
    suffix = f" {extra}" if extra else ""
    return (f"{label}: restarts={restarts} boot={boot_seconds:.1f}s result={result} "
            f"audio_devices={devices} sim_audio_procs={proc_count}{suffix}")


def measure(run=run_cmd, clock=time.monotonic, say=print):
    """Runs the control rounds, restart rounds, and (on first failure) recovery probes.
    Returns 0 once measured, or 1 if no available iPhone simulator could be found."""
    def emit(line):
        say(line, flush=True)

    def order(*command):
        """Adapter for runner_list.restart_audio: runs `command` with COMMAND_SECONDS and returns its status."""
        status, _, _ = run(list(command), COMMAND_SECONDS)
        return 124 if status is None else status

    picked = pick_simulator(run)
    if picked is None:
        emit("RESULT: could not measure; no available iPhone simulator found")
        return 1
    udid, name, state = picked
    emit(f"simulator: {name} ({udid}, initial_state={state or 'unknown'})")
    if state != "Shutdown":
        run(["xcrun", "simctl", "shutdown", udid], SIMCTL_SECONDS)

    restarts = 0
    control_ok = 0
    for i in range(1, CONTROL_ROUNDS + 1):
        ok, elapsed, result = boot_and_shutdown(udid, run, clock)
        if ok:
            control_ok += 1
        emit(format_line(f"control {i}/{CONTROL_ROUNDS}", restarts, elapsed, result,
                         count_audio_devices(run), count_sim_audio_procs(run)))

    failed_after = None
    for i in range(1, RESTART_ROUNDS + 1):
        audio_ready = runner_list.restart_audio(order, clock)
        restarts += 1
        ok, elapsed, result = boot_and_shutdown(udid, run, clock)
        extra = "" if audio_ready else "audio_ready=no"
        emit(format_line(f"round {i}/{RESTART_ROUNDS}", restarts, elapsed, result,
                         count_audio_devices(run), count_sim_audio_procs(run), extra=extra))
        if not ok:
            failed_after = restarts
            break

    control_summary = f"control: {control_ok}/{CONTROL_ROUNDS} ok"
    if failed_after is None:
        emit(f"RESULT: {RESTART_ROUNDS} restarts, no failure; {control_summary}")
        return 0

    # After the first failure to boot, try four recoveries in order and note which ones helped.
    helped = []
    steps = (
        ("retry-no-restart", lambda: None),
        ("after-60s", lambda: run(["sleep", str(RECOVERY_WAIT_SECONDS)], RECOVERY_WAIT_SECONDS + 10)),
        ("end-CoreSimulatorService", lambda: run(["sudo", "killall", "-9", runner_list.SIMULATOR_SERVICE], PROBE_SECONDS)),
        ("restart-coreaudiod", lambda: runner_list.restart_audio(order, clock)),
    )
    for step_name, prepare in steps:
        prep_out = prepare()
        extra = ""
        if step_name == "restart-coreaudiod":
            restarts += 1
            if prep_out is False:
                extra = "audio_ready=no"
        ok, elapsed, result = boot_and_shutdown(udid, run, clock)
        if ok:
            helped.append(step_name)
        emit(format_line(f"recovery {step_name}", restarts, elapsed, result,
                         count_audio_devices(run), count_sim_audio_procs(run), extra=extra))

    recovery_summary = f"recovery helped: {', '.join(helped)}" if helped else "recovery helped: none"
    emit(f"RESULT: failed first after {failed_after} restarts; {control_summary}; {recovery_summary}")
    return 0


def main(argv):
    """Refuses anywhere but on a GitHub runner, else runs the measurement."""
    if not runner_settings.on_github_runner(os.environ):
        print("runner_sound_restarts.py restarts coreaudiod and boots simulators, so it runs only on a GitHub runner.",
              file=sys.stderr)
        return 2
    if argv:
        print("usage: runner_sound_restarts.py", file=sys.stderr)
        return 2
    return measure()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
