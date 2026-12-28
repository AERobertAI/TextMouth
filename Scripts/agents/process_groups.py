"""Ends a command together with everything that it started: signals to its whole process group.

The command leads a group of its own when Popen started it with `start_new_session=True`.
Python 3 standard library only.
"""
import contextlib
import os
import subprocess


def signal_group(leader, sent):
    """Sends `sent` to every process of the group that the process number `leader` leads. Returns whether one was there to take it.

    A group whose processes have all ended is gone, also before anybody has collected them. macOS refuses a signal to such a group with
    "Operation not permitted" and only later says that there is no such process, so a job stopped at its very end failed with that
    error and lost its reason (TL114)."""
    try:
        os.killpg(leader, sent)
        return True
    except (ProcessLookupError, PermissionError):
        return False


def end_group(child, steps):
    """Ends the group that `child` (a Popen) leads: each signal of `steps`, (signal, seconds) pairs, until the child has ended within
    that signal's seconds or nothing of the group is left."""
    for sent, seconds in steps:
        if not signal_group(child.pid, sent):
            return
        try:
            child.wait(timeout=seconds)
            return
        except subprocess.TimeoutExpired:
            continue


def collect(child):
    """Waits until `child` (a Popen) has ended, as its own `wait` does, in a script that a signal's exception is ending.

    Popen's `wait` and `poll` take a lock, and such an exception may come in the instant before they are sure to give it back. The
    next `wait` then never returned, which held the script, and whoever read its output, for good (TL122)."""
    if child.returncode is None:
        with contextlib.suppress(ChildProcessError):  # It is collected already, and its status was lost with the exception.
            child.returncode = os.waitstatus_to_exitcode(os.waitpid(child.pid, 0)[1])
