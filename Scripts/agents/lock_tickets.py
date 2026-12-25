"""Numbered waiters shared by the heavy-work and TestBuild locks.

Each caller locks its own ticket before publishing it. The kernel releases that
lock on process death, regardless of PID reuse. A ticket only orders waiters.
The caller must still take the underlying lock, including beside older scripts.

Tickets are numbered on CLOCK_MONOTONIC, as TL63's push tickets (which copies
from before TL75 still take) are, so both kinds sort into one line. A ticket's
deadline is on its own lock's clock, the `now` its waiters pass to line().
"""
import contextlib
import fcntl
import json
import os
import tempfile
import time
from pathlib import Path


def locked(handle):
    """A shared probe conflicts only with the owner's exclusive lock, never another probe."""
    try:
        fcntl.flock(handle, fcntl.LOCK_SH | fcntl.LOCK_NB)
    except BlockingIOError:
        return True
    return False  # The caller closes the probe immediately after checking.


@contextlib.contextmanager
def ticket(folder, name, deadline, position=None):
    """Publish a complete, locked ticket for this wait and remove it on every exit.

    `position`, when given, is a live ticket of the caller's own whose place this one takes: it sorts just before that
    ticket and after every older one, so publishing it before that ticket goes hands the place on with no gap."""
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
            # changes, and TL63's tickets are numbered on it. The random suffix
            # distinguishes tickets at the same tick.
            # A sender holding the push lock may pass its place to its watcher.
            # Give it a distinct path so cleanup of the old ticket cannot unlink it.
            prefix = position.stem if position else f"{time.clock_gettime_ns(time.CLOCK_MONOTONIC):020d}"
            path = folder / f"{prefix}-{pending.name}.ticket"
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


# How old an unlocked `tmp*` file must be before it counts as left by a killed ticket maker (TL80). A maker locks its file at
# once, but a Mac that sleeps or swaps can hold it up in between, and sweeping its file would end its wait with an error. An
# hour is a guess; the file is empty, so waiting costs nothing.
TMP_GRACE_SECONDS = 3600


def _clean_orphan_temps(folder):
    """Unlinks unlocked `tmp*` files older than `TMP_GRACE_SECONDS` left by a process killed before renaming its ticket."""
    cutoff = time.time() - TMP_GRACE_SECONDS
    for path in folder.glob("tmp*"):
        try:
            if path.stat().st_mtime > cutoff:
                continue
            with path.open() as handle:
                if not locked(handle):
                    path.unlink(missing_ok=True)
        except OSError:
            continue


def line(folder, now, before=None, clean=True):
    """Yield live (path, record) pairs oldest first. A status display leaves stale files alone."""
    if clean:
        _clean_orphan_temps(folder)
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
