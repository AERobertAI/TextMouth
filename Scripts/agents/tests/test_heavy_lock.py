"""Tests of heavy_lock.py: one heavy job at a time, with the build train first in line.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Every test points the module at a temporary folder before it calls anything, so
the Mac's real lock in build/orchestrator/ is never read, taken, or removed.
"""
import contextlib
import io
import json
import os
import signal
import subprocess
import sys
import threading
import time
import unittest
from unittest import mock

# The shared base class is beside this file; unittest discover puts the folder on sys.path.
from heavy_lock_case import AGENTS, HeavyLockTestCase
import heavy_lock  # noqa: E402  (imported by path, after sys.path is set)


class SimulatedWaitCase(HeavyLockTestCase):
    """A temporary line with no real sleep or resource readings."""

    def setUp(self):
        """Skip machine readings and advance a fake clock at every poll."""
        super().setUp()
        self.now, self.action = heavy_lock.CLOCK(), None
        self.stub(heavy_lock, "_wait_for_resources", lambda *args: True)
        self.stub(heavy_lock, "CLOCK", lambda: self.now)
        self.stub(heavy_lock, "SLEEP", self.pause)

    def stub(self, module, name, value):
        """Replace a dependency for this test only."""
        patch = mock.patch.object(module, name, value)
        patch.start()
        self.addCleanup(patch.stop)

    def pause(self, seconds):
        """Advance the deadline clock without a real sleep."""
        self.now += seconds

        if self.action and self.now >= self.when:
            action, self.action = self.action, None
            action()

    def later(self, seconds, action):
        """Run the scheduled action at the first poll after its fake deadline."""
        self.when, self.action = self.now + seconds, action


class AcquireTests(SimulatedWaitCase):
    """The lock as every caller takes it."""

    def test_a_free_lock_is_taken_at_once_and_released(self):
        self.assertTrue(heavy_lock.acquire("a type-check", 0))
        self.assertEqual(heavy_lock.owner()["name"], "a type-check")
        self.assertEqual(heavy_lock.owner()["pid"], os.getpid())
        heavy_lock.release()
        self.assertFalse(heavy_lock.LOCK.exists(), "release() should remove the lock")

    def test_a_held_lock_is_waited_for_and_taken_when_its_job_ends(self):
        self.hold_lock(self.live_pid())
        told = []
        self.later(0.15, self.free_lock)
        self.assertTrue(heavy_lock.acquire("a type-check", 5, told.append))
        self.assertEqual([record["name"] for record in told], ["holder"],
                         "the waiter should be told once whom it waits for")
        self.assertEqual(heavy_lock.owner()["name"], "a type-check")

    def test_a_held_lock_is_not_taken_when_the_wait_runs_out(self):
        self.hold_lock(self.live_pid())
        self.assertFalse(heavy_lock.acquire("a type-check", 0.1))
        self.assertEqual(heavy_lock.owner()["name"], "holder", "the holder's lock should be left alone")

    def test_a_lock_whose_owner_has_ended_is_taken_over(self):
        self.hold_lock(self.ended_pid())
        self.assertTrue(heavy_lock.acquire("a type-check", 1))
        self.assertEqual(heavy_lock.owner()["name"], "a type-check")

    def test_release_leaves_a_lock_another_caller_of_this_process_took_since(self):
        """The caller's lock was removed (by hand, say) and another caller of the same process took the lock: its
        record has the same process ID, but its owner file is not the one the caller holds."""
        self.assertTrue(heavy_lock.acquire("first caller", 0))
        self.free_lock()
        self.hold_lock(os.getpid(), "second caller")
        (heavy_lock.LOCK / heavy_lock.OWNER_LOCK).touch()
        heavy_lock.release()
        self.assertEqual(heavy_lock.owner()["name"], "second caller", "release() removed another caller's lock")


class OwnerTests(SimulatedWaitCase):
    """Kernel ownership for new jobs and PID checks during the transition."""

    def test_status_cannot_probe_an_unlocked_owner_file_during_publication(self):
        """Read status in the gap between opening the marker and taking its lock."""
        flock = heavy_lock.fcntl.flock
        observed = []

        def check_before_lock(handle, flags):
            """Probe while the new job has written only the legacy PID record."""
            if heavy_lock.owner() and flags & heavy_lock.fcntl.LOCK_EX:
                observed.append(heavy_lock.status_lines()[0])
            return flock(handle, flags)

        with mock.patch.object(heavy_lock.fcntl, "flock", side_effect=check_before_lock):
            self.assertTrue(heavy_lock.acquire("holder", 0))
        self.assertEqual(len(observed), 1)
        self.assertIn("holder: holder", observed[0])

    def test_failed_publication_does_not_remove_a_replacement_lock(self):
        """On interruption, cleanup applies only to the folder this caller made."""
        def replace_owner(*args):
            """Simulate an older script taking the path during a failed write."""
            self.free_lock()
            self.hold_lock(os.getpid(), "replacement")
            raise KeyboardInterrupt

        with mock.patch.object(heavy_lock, "_record", side_effect=replace_owner):
            with self.assertRaises(KeyboardInterrupt):
                heavy_lock.acquire("interrupted", 0)
        self.assertEqual(heavy_lock.owner()["name"], "replacement")

    def test_new_holder_uses_the_kernel_lock_even_if_the_pid_looks_stale(self):
        """PID guesses must never displace a live owner."""
        self.assertTrue(heavy_lock.acquire("holder", 0))
        self.stub(heavy_lock, "_legacy_alive", lambda *args: False)
        self.assertFalse(heavy_lock.acquire("waiter", 1))
        self.assertEqual(heavy_lock.owner()["name"], "holder")

    def child(self, body):
        """Run a short-lived child with both lock paths redirected before any acquisition."""
        script = """
import os, sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import heavy_lock
heavy_lock.LOCK = Path(sys.argv[2])
heavy_lock.FIRST = heavy_lock.LOCK.parent / "first.json"
heavy_lock._wait_for_resources = lambda *args: True
""" + body
        subprocess.run([sys.executable, "-I", "-B", "-c", script, str(AGENTS), str(heavy_lock.LOCK)],
                       check=True, timeout=10)

    def test_dead_holder_with_reused_pid_is_taken_over(self):
        """Exit without finally, then give the abandoned record the ID of a live process."""
        self.child('os._exit(0 if heavy_lock.acquire("child", 0) else 1)')
        record = heavy_lock.owner()
        record["pid"] = os.getpid()
        (heavy_lock.LOCK / "owner.json").write_text(json.dumps(record))
        self.assertTrue(heavy_lock.acquire("successor", 1))
        self.assertEqual(heavy_lock.owner()["name"], "successor")

    def test_dead_waiter_drops_out_despite_a_reused_pid(self):
        """A child exits from the waiting callback without running ticket cleanup."""
        with heavy_lock.held("holder", 0) as taken:
            self.assertTrue(taken)
            self.child("heavy_lock.acquire('child', 60, lambda record: os._exit(0))\nsys.exit(1)")
            dead, = self.tickets()
            record = json.loads(dead.read_text())
            self.assertGreater(record["deadline"], self.now)
            record["pid"] = os.getpid()
            dead.write_text(json.dumps(record))
        self.assertTrue(heavy_lock.acquire("next", 0))
        self.assertEqual(self.tickets(), [])

    def test_a_wall_clock_step_cannot_reorder_or_expire_waiters(self):
        """Move the wall clock both ways while an older live ticket waits for its turn."""
        with heavy_lock.lock_tickets.ticket(heavy_lock._line_dir(), "older", self.now + 20):
            for step in (-3600, 3600):
                with mock.patch.object(time, "time", return_value=time.time() + step):
                    self.assertFalse(heavy_lock.acquire("later", 0))
                    self.assertIn("line 1: older", heavy_lock.status_lines()[-1])
        self.assertTrue(heavy_lock.acquire("later", 0))

    def test_waiter_past_its_deadline_cannot_take_a_newly_free_lock(self):
        """A frozen caller wakes after its deadline and cannot reclaim a discarded turn: it takes the free lock only to
        hand it back."""
        self.hold_lock(os.getpid())

        def resume_late(seconds):
            """Freeze past the deadline; meanwhile a later caller's look drops the expired ticket, and the lock comes
            free."""
            self.now += 10
            heavy_lock.line()
            self.free_lock()

        self.stub(heavy_lock, "SLEEP", resume_late)
        self.assertFalse(heavy_lock.acquire("frozen", 1))
        self.assertFalse(heavy_lock.LOCK.exists())
        self.assertEqual(self.tickets(), [])

    def test_a_waiter_frozen_between_its_look_and_the_lock_hands_the_lock_back(self):
        """Its look found no one ahead; frozen right there past its deadline, it wakes after a later caller dropped its
        ticket and had the turn."""
        look = heavy_lock.line

        def look_then_freeze(before=None, clean=True):
            """The waiter's own look, then the freeze and a later caller's look."""
            names = look(before, clean)
            self.now += 10
            look()
            return names

        self.stub(heavy_lock, "line", look_then_freeze)
        self.assertFalse(heavy_lock.acquire("frozen", 1))
        self.assertFalse(heavy_lock.LOCK.exists(), "the lock was kept out of turn")
        self.assertEqual(self.tickets(), [])

    def test_a_waiter_whose_ticket_went_before_its_deadline_still_takes_the_lock(self):
        """Only a waiter behind drops a ticket, and only one past its deadline: a ticket removed before (by hand, say)
        costs its waiter nothing."""
        look = heavy_lock.line

        def lose_the_ticket_then_look(before=None, clean=True):
            """The waiter's own ticket is removed just before its look."""
            if before is not None:
                before.unlink(missing_ok=True)
            return look(before, clean)

        self.stub(heavy_lock, "line", lose_the_ticket_then_look)
        self.assertTrue(heavy_lock.acquire("waiter", 1))
        self.assertEqual(heavy_lock.owner()["name"], "waiter")

    def test_a_lock_let_go_during_the_last_pause_is_taken_not_given_up(self):
        """The look after the last pause still counts, as before tickets, although a real pause ends a little past the
        deadline: a lock let go during it is taken."""
        self.hold_lock(os.getpid())
        deadline = self.now + 0.1

        def real_pause(seconds):
            """A pause that ends a little late, as time.sleep does; the holder lets go during the last one."""
            self.now += seconds + 0.001
            if self.now >= deadline:
                self.free_lock()

        self.stub(heavy_lock, "SLEEP", real_pause)
        self.assertTrue(heavy_lock.acquire("waiter", 0.1))
        self.assertEqual(heavy_lock.owner()["name"], "waiter")

    def test_old_holder_is_stale_only_when_reuse_is_known(self):
        """A failed start lookup leaves the old holder alone. A later start proves reuse."""
        self.hold_lock(os.getpid())
        self.stub(heavy_lock, "_started_at", lambda pid: None)
        self.assertFalse(heavy_lock.acquire("waiter", 1))
        self.stub(heavy_lock, "_started_at", lambda pid: time.time() + 3600)
        self.assertTrue(heavy_lock.acquire("successor", 1))

    def test_an_old_holder_the_wall_clock_moved_back_on_keeps_its_lock(self):
        """The wall clock went back between an old holder's start and its owner record, so by the clock the process
        started after the record was written; within the margin, that proves no reuse."""
        self.hold_lock(os.getpid())
        written = heavy_lock.LOCK.stat().st_mtime
        self.stub(heavy_lock, "_started_at", lambda pid: written + heavy_lock.WRITER_START_MARGIN_SECONDS - 1)
        self.assertFalse(heavy_lock.acquire("waiter", 1))
        self.assertEqual(heavy_lock.owner()["name"], "holder", "a live old holder's lock was taken: two holders")

    def test_a_real_processs_start_is_read_in_epoch_seconds_whatever_the_time_zone(self):
        """ps prints the start in the local time zone unless told otherwise; read as UTC, a zone east of UTC would put
        a live old holder's start hours after its record (two holders), and one west of it would hide every reuse."""
        before = int(time.time())
        pid = self.live_pid()
        with mock.patch.dict(os.environ, {"TZ": "Asia/Tokyo"}):
            started = heavy_lock._started_at(pid)
        self.assertIsNotNone(started)
        self.assertLessEqual(before - 1, started)  # ps gives whole seconds.
        self.assertLessEqual(started, time.time())
        self.assertIsNone(heavy_lock._started_at(self.ended_pid()))

    def test_stale_observers_cannot_remove_the_winners_new_lock(self):
        """Pause one stale observer just before removal and try the other's second look."""
        self.hold_lock(self.ended_pid())
        _, stale = heavy_lock._try_acquire("first", None)
        self.assertIsNotNone(stale)
        self.assertEqual(heavy_lock._try_acquire("second", None), (False, stale))
        remove = heavy_lock.shutil.rmtree

        def race(path, **options):
            """The competing observer must not reach removal while the first one is there."""
            with mock.patch.object(heavy_lock.shutil, "rmtree", side_effect=AssertionError("two removers")):
                self.assertEqual(heavy_lock._try_acquire("second", stale), (False, None))
            remove(path, **options)

        with mock.patch.object(heavy_lock.shutil, "rmtree", side_effect=race):
            self.assertEqual(heavy_lock._try_acquire("first", stale), (True, None))
        self.assertFalse(heavy_lock._try_acquire("second", stale)[0])
        self.assertEqual(heavy_lock.owner()["name"], "first")

    def test_half_written_replacement_is_not_the_previous_stale_lock(self):
        """A legacy caller can win mkdir and pause before writing its record."""
        self.hold_lock(self.ended_pid())
        _, stale = heavy_lock._try_acquire("waiter", None)
        self.free_lock()
        heavy_lock.LOCK.mkdir()
        self.assertFalse(heavy_lock._try_acquire("waiter", stale)[0])
        self.assertIsNone(heavy_lock.owner())

    def test_an_owner_file_made_between_two_looks_starts_the_stale_check_over(self):
        """An old copy that made the folder writes its owner file between two looks, and the second look comes while
        the file is still empty: the same folder, but changed since the first look, so not yet seen stale twice."""
        heavy_lock.LOCK.mkdir()
        _, stale = heavy_lock._try_acquire("waiter", None)
        self.assertIsNotNone(stale)
        (heavy_lock.LOCK / "owner.json").touch()
        self.assertFalse(heavy_lock._try_acquire("waiter", stale)[0], "a lock was taken as its owner wrote its file")
        self.assertTrue((heavy_lock.LOCK / "owner.json").exists())


class FirstInLineTests(SimulatedWaitCase):
    """The build train's turn, which comes before every other caller's."""

    def test_a_caller_first_in_line_holds_off_others_even_from_a_free_lock(self):
        self.mark_first(self.live_pid(), time.time() + 60)
        told = []
        self.assertFalse(heavy_lock.acquire("a type-check", 0.15, told.append))
        self.assertFalse(heavy_lock.LOCK.exists(), "no one but the train should take the lock while it waits")
        self.assertEqual([record["name"] for record in told], ["build-train, first in line"])

    def test_a_mark_whose_process_has_ended_counts_for_nothing(self):
        self.mark_first(self.ended_pid(), time.time() + 60)
        self.assertTrue(heavy_lock.acquire("a type-check", 0))

    def test_a_mark_written_into_the_file_a_killed_train_left_still_counts(self):
        """A train killed as it waited leaves its mark file, and the next train writes its mark into that file, which
        keeps its first birth time: only the time of the last write tells the next train from a reused process ID."""
        self.mark_first(self.ended_pid(), time.time() + 60, name="killed train")
        born = heavy_lock.FIRST.stat().st_birthtime
        pid = self.live_pid()
        self.mark_first(pid, time.time() + 60)
        # The next train started an hour after the file was made, and wrote its mark a minute after it started.
        written = born + 3660
        os.utime(heavy_lock.FIRST, (written, written))
        self.stub(heavy_lock, "_started_at", lambda asked: born + 3600)
        self.assertEqual((heavy_lock.first_in_line() or {}).get("pid"), pid, "the next train's mark was ignored")
        self.assertFalse(heavy_lock.acquire("a type-check", 0.1), "the train's turn comes first")
        # A process that started (beyond the margin) after the last write did not write the mark: the ID was reused.
        self.stub(heavy_lock, "_started_at", lambda asked: written + heavy_lock.WRITER_START_MARGIN_SECONDS + 1)
        self.assertIsNone(heavy_lock.first_in_line())

    def test_a_mark_whose_wait_has_ended_counts_for_nothing(self):
        # A live process that took the ID of a train killed as it waited, say.
        self.mark_first(self.live_pid(), time.time() - 1)
        self.assertTrue(heavy_lock.acquire("a type-check", 0))

    def test_the_first_caller_marks_its_wait_and_removes_the_mark_once_it_has_the_lock(self):
        self.hold_lock(self.live_pid())
        seen = {}

        def look_then_free():
            seen["mark"] = json.loads(heavy_lock.FIRST.read_text())
            self.free_lock()

        self.later(0.15, look_then_free)
        self.assertTrue(heavy_lock.acquire("build-train", 5, first=True))
        self.assertEqual(seen["mark"]["name"], "build-train")
        self.assertEqual(seen["mark"]["pid"], os.getpid())
        self.assertGreater(seen["mark"]["until"], time.time(), "the mark should say when the wait ends")
        self.assertFalse(heavy_lock.FIRST.exists(), "the mark should go once the lock is taken")
        self.assertEqual(heavy_lock.owner()["name"], "build-train")

    def test_the_first_caller_removes_its_mark_when_it_gives_up(self):
        self.hold_lock(self.live_pid())
        self.assertFalse(heavy_lock.acquire("build-train", 0.1, first=True))
        self.assertFalse(heavy_lock.FIRST.exists(), "a train that gave up should hold no one back")

    def test_another_callers_mark_is_left_in_place(self):
        self.mark_first(self.live_pid(), time.time() + 60)
        heavy_lock._leave_the_line()
        self.assertTrue(heavy_lock.FIRST.exists(), "only the mark's own process may remove it")

    def test_held_passes_first_on(self):
        self.hold_lock(self.live_pid())
        with heavy_lock.held("build-train", 0.1, first=True) as taken:
            self.assertFalse(taken)
        self.assertFalse(heavy_lock.FIRST.exists())
        self.assertEqual(heavy_lock.owner()["name"], "holder", "a lock not taken should not be released")


class ThreadedTests(HeavyLockTestCase):
    """Real threads poll a private lock at intervals of a few milliseconds."""

    def waiter(self, name, order):
        """A thread that waits for the lock as `name`, notes its turn, and releases."""
        def work():
            if heavy_lock.acquire(name, 10):
                order.append(name)
                heavy_lock.release()
        thread = threading.Thread(target=work, daemon=True)
        thread.start()
        return thread

    def test_three_waiters_are_served_in_the_order_they_came(self):
        heavy_lock.POLL_SECONDS = 0.003
        self.hold_lock(self.live_pid())
        order, threads = [], []
        for name in ("first", "second", "third"):
            threads.append(self.waiter(name, order))
            # Let each one take its ticket before the next starts.
            deadline = time.time() + 5
            while len(self.tickets()) < len(threads) and time.time() < deadline:
                time.sleep(0.005)
        self.assertEqual(len(self.tickets()), 3)
        self.free_lock()
        for thread in threads:
            thread.join(10)
        self.assertEqual(order, ["first", "second", "third"])
        self.assertEqual(self.tickets(), [], "every waiter should have removed its ticket")


# The last heavy_lock.py from before TL75 (main at this commit), which worktrees made before TL75 merged still run
# beside this copy. A fixed commit, so these tests still compare the two copies once main has this one.
PRE_TL75 = "08bb8c64bbde35b8f7e2889b2bebfca1dbd92aec"
# A caller in a process of its own: the heavy_lock.py in the folder argv[1], pointed at the test's lock (argv[2]) and
# first-in-line mark (argv[3]), waits up to argv[5] seconds as argv[4] (first in line when argv[6] is "first"), looking
# every 5 ms, prints whether it took the lock, and holds it until it is killed.
CALLER = """
import sys, time
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import heavy_lock
heavy_lock.LOCK, heavy_lock.FIRST, heavy_lock.POLL_SECONDS = Path(sys.argv[2]), Path(sys.argv[3]), 0.005
heavy_lock._wait_for_resources = lambda *args: True
taken = heavy_lock.acquire(sys.argv[4], float(sys.argv[5]), first=sys.argv[6] == "first")
print("taken" if taken else "gave up", flush=True)
time.sleep(600 if taken else 0)
"""


class OldCopyTests(HeavyLockTestCase):
    """The copy from before TL75 and this one, in processes of their own, as they run while the worktrees change over:
    neither takes a lock the other holds or goes before the other's train, and each takes over the lock of the other's
    dead holder."""

    def setUp(self):
        """The old copy in a folder of its own, beside stand-ins for the two modules it imports from there: its main
        checkout is this test's folder, so even its own paths lead nowhere else, and it never reads the resources."""
        super().setUp()
        self.old = self.folder / "old"
        self.old.mkdir()
        (self.old / "heavy_lock.py").write_bytes(subprocess.check_output(
            ["git", "show", f"{PRE_TL75}:Scripts/agents/heavy_lock.py"], cwd=AGENTS, timeout=10))
        (self.old / "repo_paths.py").write_text(f"from pathlib import Path\n\n\ndef main_checkout():\n"
                                                f"    return Path({str(self.folder)!r})\n")
        (self.old / "resource_guard.py").write_text("")

    def caller(self, copy, name, wait_seconds, first=False):
        """Starts a caller of the copy in the folder `copy` (self.old, or AGENTS for this one); returns its process."""
        process = subprocess.Popen([sys.executable, "-I", "-B", "-c", CALLER, str(copy), str(heavy_lock.LOCK),
                                    str(heavy_lock.FIRST), name, str(wait_seconds), "first" if first else "-"],
                                   stdout=subprocess.PIPE, text=True)
        self.addCleanup(process.stdout.close)
        self.addCleanup(process.wait)
        self.addCleanup(process.kill)
        return process

    @staticmethod
    def said(process):
        """What a caller printed: "taken" or "gave up" (or "" if it failed)."""
        return process.stdout.readline().strip()

    @staticmethod
    def end(process):
        """Kills a caller as a crash or a killed agent would end it, holding whatever it held."""
        process.kill()
        process.wait()

    def test_an_old_holder_keeps_this_copy_out_until_it_ends(self):
        old = self.caller(self.old, "old holder", 0)
        self.assertEqual(self.said(old), "taken")
        self.assertFalse(heavy_lock.acquire("waiter", 0))
        # A second look at the same folder, as a poll later: a waiter that judged the live holder gone takes it now.
        self.assertFalse(heavy_lock._try_acquire("waiter", heavy_lock._generation())[0])
        self.assertEqual(heavy_lock.owner()["name"], "old holder", "this copy took a live old holder's lock")
        self.end(old)
        self.assertTrue(heavy_lock.acquire("waiter", 5), "the dead old holder's lock was never taken over")

    def test_a_holder_of_this_copy_keeps_an_old_copy_out_until_it_ends(self):
        new = self.caller(AGENTS, "holder", 0)
        self.assertEqual(self.said(new), "taken")
        # Two looks, 5 ms apart: an old copy that judged the live holder gone would take its lock at the second.
        self.assertEqual(self.said(self.caller(self.old, "old waiter", 0.01)), "gave up")
        self.assertEqual(heavy_lock.owner()["name"], "holder", "the old copy took a live holder's lock")
        self.end(new)
        self.assertEqual(self.said(self.caller(self.old, "old waiter", 5)), "taken",
                         "the old copy never took over the dead holder's lock")

    def test_each_copys_train_goes_before_the_others_waiters(self):
        """The train is stopped while the lock is free, so a waiter that missed its mark would take the lock."""
        for train_copy, waiter_copy in ((self.old, AGENTS), (AGENTS, self.old)):
            with self.subTest(train=train_copy.name):
                self.assertTrue(heavy_lock.acquire("holder", 5))
                train = self.caller(train_copy, "train", 5, first=True)
                self.wait_until(heavy_lock.first_in_line)
                os.kill(train.pid, signal.SIGSTOP)
                heavy_lock.release()
                self.assertEqual(self.said(self.caller(waiter_copy, "waiter", 0)), "gave up")
                self.assertFalse(heavy_lock.LOCK.exists(), "a waiter went before the train")
                os.kill(train.pid, signal.SIGCONT)
                self.assertEqual(self.said(train), "taken")
                self.end(train)

    @staticmethod
    def wait_until(ready):
        """Waits (5 seconds at most) until `ready()` is true."""
        deadline = time.monotonic() + 5
        while not ready() and time.monotonic() < deadline:
            time.sleep(0.01)


class LineTests(SimulatedWaitCase):
    """Tickets: waiters are served in the order they came."""

    def test_a_dead_waiters_ticket_is_skipped(self):
        self.write_ticket(self.ended_pid(), "gone")
        self.assertTrue(heavy_lock.acquire("a type-check", 1))
        self.assertEqual(self.tickets(), [])

    def test_an_expired_ticket_is_skipped(self):
        # A live process, but its wait ended: its ticket holds no one back.
        self.write_ticket(self.live_pid(), "late", deadline=time.time() - 1)
        self.assertTrue(heavy_lock.acquire("a type-check", 1))

    def test_an_old_copys_ticket_whose_process_id_was_reused_counts_for_nothing(self):
        """The old copy's waiter ended, and a process that started after the ticket was written has its ID."""
        ticket = self.write_ticket(self.live_pid(), "old waiter")
        written = ticket.stat().st_mtime
        self.stub(heavy_lock, "_started_at", lambda pid: written + heavy_lock.WRITER_START_MARGIN_SECONDS + 1)
        self.assertTrue(heavy_lock.acquire("a type-check", 0), "a dead waiter's ticket held the line")
        self.assertFalse(ticket.exists(), "the dead waiter's ticket was left in the line")

    def test_a_live_older_ticket_is_waited_for_even_when_the_lock_is_free(self):
        self.write_ticket(self.live_pid(), "older")
        self.assertFalse(heavy_lock.acquire("a type-check", 0.15))
        self.assertFalse(heavy_lock.LOCK.exists(), "the older waiter's turn: the lock stays free")
        self.assertEqual(len(self.tickets()), 1, "the timed-out caller should leave only the older ticket")

    def test_the_mark_first_in_line_goes_ahead_of_older_tickets(self):
        self.write_ticket(self.live_pid(), "older")
        self.assertTrue(heavy_lock.acquire("build-train", 1, first=True))
        self.assertEqual(heavy_lock.owner()["name"], "build-train")
        self.assertEqual(len(self.tickets()), 1, "the train takes no ticket and leaves the others' alone")

    def test_an_old_style_caller_taking_a_free_lock_leaves_the_line_as_it_was(self):
        older = self.write_ticket(self.live_pid(), "older")
        before = older.read_text()
        # What a copy of the module from before tickets does: take the free lock.
        self.hold_lock(self.live_pid(), "old copy")
        self.assertEqual(self.tickets(), [older])
        self.assertEqual(older.read_text(), before)
        # The lock folder alone decides: the new code's waiters wait for it.
        # The older waiter leaves the line (a rename, out of the line's folder), so
        # the new caller is next in line while the old copy still holds the lock.
        self.later(0.1, lambda: older.rename(self.folder / "left-the-line.json"))
        self.assertFalse(heavy_lock.acquire("a type-check", 0.4))
        self.assertEqual(heavy_lock.owner()["name"], "old copy", "there must never be two holders")

    def test_a_waiter_that_times_out_leaves_no_ticket(self):
        self.hold_lock(self.live_pid())
        self.assertFalse(heavy_lock.acquire("a type-check", 0.1))
        self.assertEqual(self.tickets(), [])

    def test_a_waiter_that_is_interrupted_leaves_no_ticket(self):
        self.hold_lock(self.live_pid())

        def interrupt(record):
            # on_wait runs once the ticket is taken; Ctrl-C could land any time after.
            self.assertEqual(len(self.tickets()), 1)
            raise KeyboardInterrupt

        with self.assertRaises(KeyboardInterrupt):
            heavy_lock.acquire("a type-check", 5, interrupt)
        self.assertEqual(self.tickets(), [])

    def test_a_waiter_that_takes_the_lock_removes_its_ticket(self):
        self.hold_lock(self.live_pid())
        self.later(0.1, self.free_lock)
        self.assertTrue(heavy_lock.acquire("a type-check", 5))
        self.assertEqual(self.tickets(), [])

    def test_the_waiting_message_names_the_place_in_line(self):
        self.hold_lock(self.live_pid(), "run-suite")
        self.write_ticket(self.live_pid(), "typecheck-a", stamp=1)
        told = []
        self.assertFalse(heavy_lock.acquire("typecheck-b", 0.1, told.append))
        self.assertEqual(heavy_lock.describe_wait(told[0]), "second in line, behind run-suite and typecheck-a")

    def test_the_first_caller_in_line_is_told_it_is_next(self):
        self.hold_lock(self.live_pid(), "run-suite")
        told = []
        self.assertFalse(heavy_lock.acquire("typecheck-a", 0.1, told.append))
        self.assertEqual(heavy_lock.describe_wait(told[0]), "next in line, behind run-suite")

    def test_the_third_place_is_spoken_as_third(self):
        self.hold_lock(self.live_pid(), "holder")
        self.write_ticket(self.live_pid(), "typecheck-a", stamp=1)
        self.write_ticket(self.live_pid(), "run-suite", stamp=2)
        told = []
        self.assertFalse(heavy_lock.acquire("typecheck-b", 0.1, told.append))
        self.assertEqual(heavy_lock.describe_wait(told[0]),
                         "third in line, behind holder, typecheck-a and run-suite")


    def test_say_wait_prints_the_place_on_stderr(self):
        self.hold_lock(self.live_pid(), "run-suite")
        errors = io.StringIO()
        with contextlib.redirect_stderr(errors):
            self.assertFalse(heavy_lock.acquire("typecheck-a", 0.1, heavy_lock.say_wait))
        self.assertIn("next in line, behind run-suite", errors.getvalue())


class StatusTests(HeavyLockTestCase):
    """The status command prints the lock's state and changes nothing."""

    def test_status_with_no_holder_and_no_line(self):
        self.assertEqual(heavy_lock.status_lines(),
                         ["holder: none", "first in line: nobody", "line: empty"])

    def test_status_names_the_holder_and_how_long_it_has_held_the_lock(self):
        pid = self.live_pid()
        heavy_lock.LOCK.mkdir()
        since = time.strftime("%Y-%m-%d %H:%M:%S", time.localtime(time.time() - 5 * 60))
        (heavy_lock.LOCK / "owner.json").write_text(json.dumps({"pid": pid, "name": "run-suite", "since": since}))
        self.assertEqual(heavy_lock.status_lines()[0], f"holder: run-suite (process {pid}), held for 5 min")

    def test_status_shows_the_mark_and_the_line_in_order_and_changes_nothing(self):
        self.hold_lock(self.live_pid())
        pid = self.live_pid()
        self.mark_first(pid, time.time() + 60)
        # This copy's waiter came first, but the old copies' waiters go ahead of it (heavy_lock.line).
        with heavy_lock.lock_tickets.ticket(heavy_lock._line_dir(), "newer copy", heavy_lock.CLOCK() + 60):
            self.write_ticket(self.live_pid(), "second", stamp=2)
            self.write_ticket(self.live_pid(), "first", stamp=1)
            dead = self.write_ticket(self.ended_pid(), "gone", stamp=3)
            lines = heavy_lock.status_lines()
        self.assertEqual(lines[1], f"first in line: build-train (process {pid})")
        self.assertTrue(lines[2].startswith("line 1: first "), lines)
        self.assertTrue(lines[3].startswith("line 2: second "), lines)
        self.assertTrue(lines[4].startswith("line 3: newer copy "), lines)
        self.assertEqual(len(lines), 5, "a dead waiter should not be listed")
        self.assertTrue(dead.exists(), "status must change nothing, not even a dead ticket")

    def test_waits_count_the_macs_sleep_as_the_first_in_line_mark_does(self):
        # The real default (no test clock here): CLOCK_MONOTONIC, unlike github_run's waits (the Mac's waking time).
        self.assertEqual((heavy_lock.CLOCK.func, heavy_lock.CLOCK.args), (time.clock_gettime, (time.CLOCK_MONOTONIC,)))

    def test_main_prints_the_status_and_refuses_other_commands(self):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            self.assertEqual(heavy_lock.main(["status"]), 0)
        self.assertIn("holder: none", output.getvalue())
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(heavy_lock.main(["release"]), 2)


if __name__ == "__main__":
    unittest.main()
