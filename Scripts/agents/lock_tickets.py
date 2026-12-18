"""Numbered waiters shared by the heavy-work and TestBuild locks.

Each caller locks its own ticket before publishing it. The kernel releases that
lock on process death, regardless of PID reuse. A ticket only orders waiters.
The caller must still take the underlying lock, including beside older scripts.

Two clocks: tickets are numbered on CLOCK_MONOTONIC, as TL63's push tickets
(which copies from before TL75 still take) are, so both kinds sort into one
line; deadlines are on clock(), the Mac's waking time.
"""
import contextlib
import fcntl
import json
import os
import tempfile
import time
from pathlib import Path


def clock():
    """Seconds the Mac has been awake since it started, read alike by every process: the clock of every wait's limit
    and every ticket's deadline, in both locks and in github_run.

    CLOCK_UPTIME_RAW is mach_absolute_time, which time.monotonic() reads too: it stops while the Mac sleeps, when no
    holder makes progress either, so no wait runs out in its sleep (github_run's waits have not counted sleep since
    November 17, 2026, TL07). time.monotonic() itself will not do here: Apple's Python 3.9 counts it from each
    process's own start, and a deadline in a ticket is read by other processes."""
    return time.clock_gettime(time.CLOCK_UPTIME_RAW)


def locked(handle):
    """A shared probe conflicts only with the owner's exclusive lock, never another probe."""
    try:
        fcntl.flock(handle, fcntl.LOCK_SH | fcntl.LOCK_NB)
    except BlockingIOError:
        return True
    return False  # The caller closes the probe immediately after checking.


@contextlib.contextmanager
def ticket(folder, name, deadline):
    """Publish a complete, locked ticket for this wait and remove it on every exit."""
    folder.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=folder, delete=False) as handle:
        pending = Path(handle.name)
        path = None
        try:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            json.dump({"name": name, "pid": os.getpid(), "deadline": deadline,
                       "since": time.strftime("%Y-%m-%d %H:%M:%S")}, handle)
            handle.flush()
            # CLOCK_MONOTONIC orders different processes even across wall-clock
            # changes, and TL63's tickets are numbered on it (not on clock(),
            # whose numbers would sort before theirs). The random suffix
            # distinguishes tickets at the same tick.
            number = time.clock_gettime_ns(time.CLOCK_MONOTONIC)
            path = folder / f"{number:020d}-{pending.name}.ticket"
            pending.rename(path)
            yield path
        finally:
            if path is not None:
                path.unlink(missing_ok=True)
            pending.unlink(missing_ok=True)


def _live_record(handle, now):
    """Read a locked ticket, including a TL63 push ticket containing just its label."""
    if not locked(handle):
        return None
    text = handle.read()
    if not text.startswith("{"):
        return {"name": text}
    record = json.loads(text)
    return record if now <= record["deadline"] else None


def line(folder, now, before=None, clean=True):
    """Yield live (path, record) pairs oldest first. A status display leaves stale files alone."""
    for path in sorted(folder.glob("*.ticket")):
        if before is not None and path.name >= before.name:
            break
        try:
            with path.open() as handle:
                record = _live_record(handle, now)
        except FileNotFoundError:
            continue  # Left the line between listing and opening.
        if record is not None:
            yield path, record
        elif clean:
            path.unlink(missing_ok=True)
