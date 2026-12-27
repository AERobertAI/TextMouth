"""resource_guard.py: is the Mac fit for a heavy job (free disk, memory, swap)?

On November 29, 2026 a type-check ran on an 8 GB Mac with about 8 GB of disk
free: its compilers pushed swap up a gigabyte at a time until the disk was
full, memory ran out, and the watchdog reset the Mac. Free disk at the start
would have caught it; a running check would have caught it mid-build
(`kern.memorystatus_level`, percent of memory available, fell 36, 23, 12, 6).

The start lines were first set at 20 GB of free disk and a memory level of 25,
without a measurement. On December 5, 2026 every kind of local build was
measured on this Mac (TL47):
- no type-check took more than 1.8 GB of memory or 0.35 GB of disk, the
  November 29 commit's included;
- a Debug build of the app and its tests from an empty DerivedData took
  2.9 GB of memory and 2.5 GB of disk;
- make check's Release build took 2.7 GB and 1.8 GB.
So that freeze came from the Mac's state just after it woke (3 GB of swap
already used), not from the build's size, and the lines below are set from
those measurements. Full-LTO builds were not measured; they run on GitHub.

This module only reads and judges; it takes no lock and kills nothing.
- `readings()`: free bytes on the repository's volume, the memory level (0-100),
  and swap used in bytes; a reading that cannot be had is None, never a number.
- `start_limits()` and `stop_limits()`: the lines, with their defaults named
  below. Each can be set from the environment (for tests, or for a bigger Mac);
  0 turns a line off, and so turns off its need for a reading.
- `shortfalls(readings, limits)`: plain sentences, one for each line crossed.
  A reading that is None counts as crossed (unknown is never fine) unless its
  line is off.
- `guard_process(child, ...)`: while a child runs, stops its whole process
  group when a stop line is crossed (see STOPPED_EXIT_CODE).

Imported by path, since `python3 -I` leaves the script's own folder out of sys.path.
"""
import os
import re
import shutil
import signal
import subprocess
import sys
from pathlib import Path

# Importing its neighbor must leave no __pycache__ folder in the checkout (git does not ignore it).
sys.dont_write_bytecode = True
# Its own folder isn't on the path, neither here nor in a script that loads this file by its place.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import process_groups  # noqa: E402

# The most any local job was measured to need on this 8 GB Mac on December 5,
# 2026 (TL47). Disk: a Debug build of the app and its tests from an empty
# DerivedData wrote 2.2 GB of DerivedData and grew swap by 0.3 GB. Memory:
# make check's Release build (-Osize, the whole app in one compiler, 2.7 GB)
# lowered the memory level from 53 to 30; the Debug build lowered it by 19
# points, and no type-check by more than 12 or took over 0.35 GB of disk.
# Since a light build generates each module's code as one unit, the Release
# golden tests lower the level from 57 to 30 (December 24, 2026).
MEASURED_DISK_GB = 2.5
MEASURED_LEVEL_DROP = 27
# Stop lines, for a job that runs: below these the child's group is stopped.
STOP_FREE_DISK_GB = 5
STOP_MEMORY_LEVEL = 10
# Start lines: a heavy job waits (and then refuses) while free disk is below
# MIN_FREE_DISK_GB or the memory level is below MIN_MEMORY_LEVEL. Each is its
# stop line plus the measured need plus a margin (the disk need once more; one
# point of level), so a normal job never meets a stop line: 10 GB and 38. The
# lines were 20 GB and 25 before, both set without a measurement, and a build
# begun right at 25 could fall through the memory stop line.
MIN_FREE_DISK_GB = STOP_FREE_DISK_GB + 2 * MEASURED_DISK_GB
MIN_MEMORY_LEVEL = STOP_MEMORY_LEVEL + MEASURED_LEVEL_DROP + 1
# The environment variable that overrides each line, by the name above.
ENVIRONMENT = {"MIN_FREE_DISK_GB": "TEXTMOUTH_GUARD_MIN_FREE_DISK_GB",
               "MIN_MEMORY_LEVEL": "TEXTMOUTH_GUARD_MIN_MEMORY_LEVEL",
               "STOP_FREE_DISK_GB": "TEXTMOUTH_GUARD_STOP_FREE_DISK_GB",
               "STOP_MEMORY_LEVEL": "TEXTMOUTH_GUARD_STOP_MEMORY_LEVEL"}
# The running guard looks this often (seconds), asks the child's group to end
# (SIGTERM), and kills it (SIGKILL) if it is still there after KILL_GRACE_SECONDS.
# On November 29 swap grew by about 1 GB every 6 seconds once memory ran out, so
# a job is stopped within about 3 seconds of crossing a line (it was 15: a look
# every 5 seconds and 10 of grace), costing at most half a gigabyte. A compiler
# has nothing to save, so a short grace loses nothing; each look is two sysctl
# reads and one statfs.
POLL_SECONDS = 1
KILL_GRACE_SECONDS = 2
# A running guard stops a job whose readings could not be had this many looks in a row.
UNKNOWN_LOOKS = 3
# The exit status of a job stopped to protect the Mac (after 0 ok, 1 failed, 2 setup, 3 lock busy).
STOPPED_EXIT_CODE = 4
GIB = 1024 ** 3
# Where the disk is measured: the volume this file (so the repository) is on.
HERE = Path(__file__).resolve().parent


def _sysctl(name):
    """The output of `sysctl -n name`, or None when it cannot be read."""
    try:
        done = subprocess.run(["sysctl", "-n", name], capture_output=True, text=True, timeout=5, check=True)
        return done.stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return None


def parse_memory_level(text):
    """The memory level (an int, 0-100) in sysctl's text, or None."""
    try:
        level = int(text)
    except (TypeError, ValueError):
        return None
    return level if 0 <= level <= 100 else None


def parse_swap_used(text):
    """Bytes of swap used, from `vm.swapusage` ("total = 2048.00M  used = 1024.50M  free = ..."), or None."""
    found = re.search(r"used = ([\d.]+)([KMG])", text or "")
    if not found:
        return None
    return int(float(found.group(1)) * {"K": 1024, "M": 1024 ** 2, "G": GIB}[found.group(2)])


def free_bytes(path=HERE):
    """Free bytes on the volume holding `path`, or None when it cannot be read."""
    try:
        return shutil.disk_usage(path).free
    except OSError:
        return None


def readings():
    """The three readings now: {"disk": bytes, "memory": level, "swap": bytes}; any may be None."""
    return {"disk": free_bytes(), "memory": parse_memory_level(_sysctl("kern.memorystatus_level")),
            "swap": parse_swap_used(_sysctl("vm.swapusage"))}


def _limit(name, default):
    """A line's value: its environment variable when set to a number, else the default."""
    try:
        return float(os.environ[ENVIRONMENT[name]])
    except (KeyError, ValueError):
        return default


def start_limits():
    """The start lines: {"disk": GB, "memory": level}."""
    return {"disk": _limit("MIN_FREE_DISK_GB", MIN_FREE_DISK_GB), "memory": _limit("MIN_MEMORY_LEVEL", MIN_MEMORY_LEVEL)}


def stop_limits():
    """The stop lines: {"disk": GB, "memory": level}."""
    return {"disk": _limit("STOP_FREE_DISK_GB", STOP_FREE_DISK_GB), "memory": _limit("STOP_MEMORY_LEVEL", STOP_MEMORY_LEVEL)}


def shortfalls(now, limits):
    """Sentences for each line of `limits` that `now` (see readings) crosses. A line set to 0 is off;
    a reading that is None under a live line counts as crossed."""
    said = []
    if limits["disk"] > 0:
        if now["disk"] is None:
            said.append("the free disk space cannot be read")
        elif now["disk"] < limits["disk"] * GIB:
            said.append(f"only {now['disk'] / GIB:.1f} GB of disk is free (the line is {limits['disk']:g} GB)")
    if limits["memory"] > 0:
        if now["memory"] is None:
            said.append("the memory level cannot be read")
        elif now["memory"] < limits["memory"]:
            swap = f", swap used {now['swap'] / GIB:.1f} GB" if now["swap"] is not None else ""
            said.append(f"only {now['memory']}% of memory is available (the line is {limits['memory']:g}%{swap})")
    return said


def disk_short(now, limits):
    """Whether `now` (see readings) has a free-disk reading that is under the disk line of `limits`.
    An unreadable reading is not "short": there is no known amount to make room for."""
    return limits["disk"] > 0 and now["disk"] is not None and now["disk"] < limits["disk"] * GIB


def is_unknown(now, limits):
    """Whether a reading under a live line is missing (so shortfalls would say "cannot be read")."""
    return (limits["disk"] > 0 and now["disk"] is None) or (limits["memory"] > 0 and now["memory"] is None)


def _end_group(child):
    """Stops the child's whole process group: SIGTERM, then SIGKILL after KILL_GRACE_SECONDS."""
    process_groups.end_group(child, ((signal.SIGTERM, KILL_GRACE_SECONDS), (signal.SIGKILL, KILL_GRACE_SECONDS)))


def guard_process(child, read=None, say=None):
    """Waits for `child` (a Popen started with start_new_session=True, so it leads its own group),
    looking at the readings every POLL_SECONDS.

    Returns (status, reason): the child's own status and None, or, when a stop line was crossed (or a
    reading was missing UNKNOWN_LOOKS looks in a row), the child's group is stopped and the result is
    (STOPPED_EXIT_CODE, "stopped to protect the Mac: <reason>")."""
    try:
        return _watch(child, read or readings, say)
    except BaseException:
        # An interrupt must not leave the child's group running on its own (it has its own session).
        if child.poll() is None:
            _end_group(child)
        raise


def _watch(child, read, say):
    """The loop of guard_process."""
    unknown_looks = 0
    while True:
        try:
            # Waits up to a poll, so a child that ends at once is not held up.
            return child.wait(timeout=POLL_SECONDS), None
        except subprocess.TimeoutExpired:
            pass
        limits, now = stop_limits(), read()
        unknown_looks = unknown_looks + 1 if is_unknown(now, limits) else 0
        # A line crossed by a reading we have stops the job at once; one missing reading is a blip,
        # but a run of them is a Mac whose state cannot be known.
        known = {line: (limit if now[line] is not None else 0) for line, limit in limits.items()}
        said = shortfalls(now, known if unknown_looks < UNKNOWN_LOOKS else limits)
        if said:
            _end_group(child)
            reason = f"stopped to protect the Mac: {'; '.join(said)}"
            if say:
                say(reason)
            return STOPPED_EXIT_CODE, reason


def run_guarded(command, say=None, **popen_options):
    """Runs `command` in its own process group under guard_process; returns (status, reason or None)."""
    child = subprocess.Popen(command, start_new_session=True, **popen_options)
    return guard_process(child, say=say)


if __name__ == "__main__":
    print(readings(), shortfalls(readings(), start_limits()))
    sys.exit(0)
