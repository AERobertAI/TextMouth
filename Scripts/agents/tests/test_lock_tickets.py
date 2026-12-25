"""Shared ticket behavior, entirely in temporary folders."""
import fcntl
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from remote_case import AGENTS  # noqa: F401  (adds the scripts to the import path)
import lock_tickets


class TicketTests(unittest.TestCase):
    """Both queues use the same monotonic deadline and file ownership rules."""

    def setUp(self):
        """Keep the whole line in this test's private directory."""
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def test_published_ticket_is_complete_locked_and_expires_without_process_exit(self):
        """At the deadline the last poll still counts. A later poll can pass a frozen owner."""
        with lock_tickets.ticket(self.folder, "first", 12) as path:
            (published, record), = lock_tickets.line(self.folder, 12)
            self.assertEqual((published, record["name"], record["pid"]), (path, "first", os.getpid()))
            self.assertEqual(list(lock_tickets.line(self.folder, 13, clean=False)), [])
            self.assertTrue(path.exists())
            self.assertEqual(list(lock_tickets.line(self.folder, 13)), [])
            self.assertFalse(path.exists())

    def test_arrival_numbers_come_from_the_system_monotonic_clock(self):
        """A wall clock correction or a process-local clock must not number the tickets."""
        with mock.patch.object(lock_tickets.time, "clock_gettime_ns", side_effect=[17, 18]) as number:
            with lock_tickets.ticket(self.folder, "first", 9) as first, lock_tickets.ticket(self.folder, "next", 9):
                self.assertEqual([p for p, _ in lock_tickets.line(self.folder, 1)][:1], [first])
                self.assertTrue(first.name.startswith(f"{17:020d}-"))
            self.assertEqual(number.call_args_list, [mock.call(lock_tickets.time.CLOCK_MONOTONIC)] * 2)

    def test_an_old_push_ticket_counts_only_while_locked(self):
        """TL63's plain text has no deadline, but its owner holds the same kind of flock."""
        path = self.folder / "0001-old.ticket"
        with path.open("w") as handle:
            handle.write("process 123 pushing abcdef12")
            handle.flush()
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            self.assertEqual(list(lock_tickets.line(self.folder, 1)), [(path, {"name": "process 123 pushing abcdef12"})])
        self.assertEqual(list(lock_tickets.line(self.folder, 1)), [])
        self.assertFalse(path.exists())

    def test_orphan_tmp_files_from_a_killed_maker_are_swept_once_aged_and_unlocked(self):
        """A process killed between NamedTemporaryFile and rename leaves a tmp* file; line(clean=True) sweeps it
        once unlocked and past the grace window, while leaving fresh, locked, or clean=False files alone (TL80)."""
        orphan = self.folder / "tmporphan1"
        orphan.write_text("")
        old_time = lock_tickets.time.time() - lock_tickets.TMP_GRACE_SECONDS - 10
        os.utime(orphan, (old_time, old_time))

        fresh = self.folder / "tmpfresh2"
        fresh.write_text("")

        locked_tmp = self.folder / "tmplocked3"
        with locked_tmp.open("w") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            os.utime(locked_tmp, (old_time, old_time))

            # Status display (clean=False) touches nothing.
            self.assertEqual(list(lock_tickets.line(self.folder, 1, clean=False)), [])
            self.assertTrue(orphan.exists())

            # clean=True removes only the aged, unlocked orphan.
            self.assertEqual(list(lock_tickets.line(self.folder, 1, clean=True)), [])
            self.assertFalse(orphan.exists(), "aged unlocked orphan tmp file was left behind")
            self.assertTrue(fresh.exists(), "fresh tmp file within grace window was removed")
            self.assertTrue(locked_tmp.exists(), "locked tmp file was removed")
