#!/usr/bin/env python3
"""time_limit.py: runs a command for at most so many seconds, since macOS has no `timeout` command.

Usage: python3 -I -B Scripts/agents/time_limit.py SECONDS COMMAND [ARGUMENT...]

The command leads a process group of its own. Once the seconds are over, or this script is interrupted or ended, the whole group is
killed, so that nothing the command started stays behind. The exit status is the command's own, 128 plus the signal's number if a
signal ended it, and TIMED_OUT if the seconds were over.
"""
import signal
import subprocess
import sys
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
# python3 -I leaves the script's folder out of the search path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import process_groups  # noqa: E402

# The exit status for a command that was still at work when its time was over, as the `timeout` command of other systems has it.
TIMED_OUT = 124


def run(seconds, command):
    """Runs `command` for at most `seconds`; returns the exit status described above."""
    try:
        child = subprocess.Popen(command, start_new_session=True)
    except OSError as error:
        print(f"time_limit: {error}", file=sys.stderr)
        return 127
    try:
        status = child.wait(timeout=seconds)
    except subprocess.TimeoutExpired:
        return TIMED_OUT
    finally:
        # Also after an interrupt. A group that has ended by itself takes no signal, which is fine.
        if child.poll() is None:
            process_groups.signal_group(child.pid, signal.SIGKILL)
            process_groups.collect(child)
    return status if status >= 0 else 128 - status


def main(argv):
    """Does what the command line asks; returns the exit status."""
    if len(argv) < 2:
        print("usage: time_limit.py SECONDS COMMAND [ARGUMENT...]", file=sys.stderr)
        return 2
    # A request to end becomes an exception, so that the group is killed on the way out.
    signal.signal(signal.SIGTERM, lambda number, frame: sys.exit(128 + number))
    return run(float(argv[0]), argv[1:])


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
