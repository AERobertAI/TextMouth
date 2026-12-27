"""HeavyLockTestCase: the base of every test that takes the heavy-work lock.

It points heavy_lock at a temporary folder before a test calls anything, so the
Mac's real lock in build/orchestrator/ is never read, taken, or removed. The
tests of heavy_lock.py, run_locked.py, and run_suite.py share it.
"""
import fcntl
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

# heavy_lock.py is beside this folder; python3 -I leaves both out of sys.path.
AGENTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(AGENTS))
import heavy_lock  # noqa: E402  (imported by path, after sys.path is set)


# The resource guard's lines (resource_guard.py) are off for every test that takes the lock, so the
# state of the Mac running the tests never decides their outcome; test_resource_guard.py sets its own.
for _line in ("MIN_FREE_DISK_GB", "MIN_MEMORY_LEVEL", "STOP_FREE_DISK_GB", "STOP_MEMORY_LEVEL"):
    os.environ.setdefault(f"TEXTMOUTH_GUARD_{_line}", "0")


class HeavyLockTestCase(unittest.TestCase):
    """Points heavy_lock at a temporary folder and polls fast, for each test."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self._lock_handles = []
        self.addCleanup(self._close_lock_handles)
        for name, value in (("LOCK", self.folder / "heavy-lock"),
                            ("FIRST", self.folder / "heavy-lock-first.json"),
                            ("POLL_SECONDS", 0.02),
                            ("DEFAULT_MAKE_ROOM", None)):
            original = getattr(heavy_lock, name)
            self.addCleanup(setattr, heavy_lock, name, original)
            setattr(heavy_lock, name, value)
        # Never let a test reach the real lock, whatever it does.
        self.assertTrue(str(heavy_lock.LOCK).startswith(str(self.folder)))
        self.assertTrue(str(heavy_lock.FIRST).startswith(str(self.folder)))
        self.assertTrue(str(heavy_lock._line_dir()).startswith(str(self.folder)))
        # Close a holder even when a test stops at an assertion, before restoring LOCK.
        self.addCleanup(heavy_lock.release)

    def live_pid(self):
        """The process ID of another process that runs until the test ends."""
        process = subprocess.Popen(["sleep", "60"])
        self.addCleanup(process.wait)
        self.addCleanup(process.kill)
        return process.pid

    @staticmethod
    def ended_pid():
        """The process ID of a process that has ended."""
        process = subprocess.Popen(["true"])
        process.wait()
        return process.pid

    def _close_lock_handles(self):
        """Closes any flock handles opened by hold_lock()."""
        while self._lock_handles:
            self._lock_handles.pop().close()

    def hold_lock(self, pid, name="holder"):
        """Makes the lock as another job holding it would, including its kernel flock when `pid` is live."""
        heavy_lock.LOCK.mkdir()
        (heavy_lock.LOCK / "owner.json").write_text(json.dumps({"pid": pid, "name": name, "since": "now"}))
        lock_file = heavy_lock.LOCK / heavy_lock.OWNER_LOCK
        handle = lock_file.open("w")
        if heavy_lock.process_runs(pid):
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            self._lock_handles.append(handle)
        else:
            handle.close()

    def free_lock(self):
        """Frees the lock as its job would on ending, in one step (a rename, so
        no waiter ever sees the folder without its owner's file)."""
        self._close_lock_handles()
        heavy_lock.LOCK.rename(self.folder / f"freed-{time.monotonic_ns()}")

    def mark_first(self, pid, until, name="priority-check"):
        """Writes a first-in-line mark as a priority caller would."""
        heavy_lock.FIRST.write_text(json.dumps({"pid": pid, "name": name, "since": "now", "until": until}))

    def write_ticket(self, pid, name, deadline=None, stamp=None):
        """Writes a ticket in the line folder, with `stamp` fixing its place in the line and an exclusive flock
        held while `pid` is live; returns its path."""
        folder = self.folder / heavy_lock.LINE_NAME
        folder.mkdir(exist_ok=True)
        stamp = time.clock_gettime_ns(time.CLOCK_MONOTONIC) if stamp is None else stamp
        path = folder / f"{stamp:020d}-{pid}.ticket"
        handle = path.open("w")
        json.dump({"pid": pid, "name": name, "since": "now",
                   "deadline": heavy_lock.CLOCK() + 600 if deadline is None else deadline}, handle)
        handle.flush()
        if heavy_lock.process_runs(pid):
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            self.addCleanup(handle.close)
        else:
            handle.close()
        return path

    def tickets(self):
        """The ticket files in the line, in the order they sort."""
        folder = self.folder / heavy_lock.LINE_NAME
        return sorted(folder.glob("*.ticket"))

    def later(self, seconds, action):
        """Runs `action` on a thread of its own after `seconds`, unless the test has ended."""
        timer = threading.Timer(seconds, action)
        self.addCleanup(timer.cancel)
        timer.start()
