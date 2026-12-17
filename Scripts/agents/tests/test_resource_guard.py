"""Tests of resource_guard.py and its two uses: the start guard in heavy_lock.acquire and the
running guard in run_locked.py.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Nothing here fills the disk, uses memory, or builds: the disk, memory, and swap readings are
injected, and the only child process is a `sleep` in its own process group.
"""
import contextlib
import importlib.util
import io
import os
import subprocess
import sys
import time
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from heavy_lock_case import HeavyLockTestCase, AGENTS
import heavy_lock  # noqa: E402  (imported by path, after sys.path is set)
import resource_guard  # noqa: E402
import run_locked  # noqa: E402

# typecheck.py is in Scripts/ios, beside Scripts/agents.
_spec = importlib.util.spec_from_file_location("typecheck_for_guard", AGENTS.parent / "ios" / "typecheck.py")
typecheck = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(typecheck)

GIB = resource_guard.GIB
# Readings: plenty of everything, then one short of each line.
FINE = {"disk": 50 * GIB, "memory": 60, "swap": GIB}
LOW_DISK = {**FINE, "disk": 8 * GIB}
LOW_MEMORY = {**FINE, "memory": 12}
# The lines as the defaults give them, whatever the environment of the test run says.
DEFAULT_LINES = {"disk": resource_guard.MIN_FREE_DISK_GB, "memory": resource_guard.MIN_MEMORY_LEVEL}
STOP_LINES = {"disk": resource_guard.STOP_FREE_DISK_GB, "memory": resource_guard.STOP_MEMORY_LEVEL}
# The developer page that tells people when a heavy job waits and when the running guard stops it; the docs tests
# below keep its numbers from drifting from the code.
LOCK_DOCS = AGENTS.parent.parent / "docs" / "developer" / "heavy-work-lock.md"


class MeasuredLinesTests(unittest.TestCase):
    """The start lines come from TL47's measurements, and the developer docs state the lines the code has."""

    def test_each_start_line_clears_its_stop_line_by_the_measured_need_and_a_margin(self):
        # A job that needs the most measured, begun right at a start line, must end above the stop line, with room to
        # spare: the disk line leaves the need twice over, the memory line the drop and at least one point.
        disk_room = resource_guard.MIN_FREE_DISK_GB - resource_guard.STOP_FREE_DISK_GB
        self.assertGreaterEqual(disk_room, 2 * resource_guard.MEASURED_DISK_GB)
        level_room = resource_guard.MIN_MEMORY_LEVEL - resource_guard.STOP_MEMORY_LEVEL
        self.assertGreater(level_room, resource_guard.MEASURED_LEVEL_DROP)

    def test_the_developer_docs_state_the_lines_the_code_has(self):
        docs = LOCK_DOCS.read_text(encoding="utf-8")
        self.assertIn(f"under {resource_guard.MIN_FREE_DISK_GB:g} GB of free disk", docs)
        self.assertIn(f"under {resource_guard.MIN_MEMORY_LEVEL:g}.", docs)
        self.assertIn(f"falls under {resource_guard.STOP_MEMORY_LEVEL:g} or free disk under {resource_guard.STOP_FREE_DISK_GB:g} GB", docs)


class ReactionTimeTests(unittest.TestCase):
    """The running guard stops a job soon after it crosses a line (TL47)."""

    def test_a_job_is_stopped_within_three_seconds_of_crossing_a_line(self):
        # The worst case is a look just missed, then the full grace after SIGTERM; SIGKILL acts at once. On November
        # 29 swap grew by about 1 GB every 6 seconds, so 3 seconds cost at most half a gigabyte.
        self.assertLessEqual(resource_guard.POLL_SECONDS + resource_guard.KILL_GRACE_SECONDS, 3)

    def test_the_developer_docs_state_the_reaction_time_the_code_has(self):
        docs = LOCK_DOCS.read_text(encoding="utf-8")
        self.assertIn("looks every second" if resource_guard.POLL_SECONDS == 1
                      else f"looks every {resource_guard.POLL_SECONDS:g} seconds", docs)
        self.assertIn(f"within about {resource_guard.POLL_SECONDS + resource_guard.KILL_GRACE_SECONDS:g} seconds", docs)


class ParsingTests(unittest.TestCase):
    """The readings' parsing: a failed read is None, never a number."""

    def test_memory_level(self):
        self.assertEqual(resource_guard.parse_memory_level("36\n"), 36)
        for bad in (None, "", "lots", "-1", "101"):
            self.assertIsNone(resource_guard.parse_memory_level(bad), bad)

    def test_swap_used(self):
        self.assertEqual(resource_guard.parse_swap_used("total = 2048.00M  used = 1024.00M  free = 1024.00M  (encrypted)"), 1024 * 1024 ** 2)
        self.assertEqual(resource_guard.parse_swap_used("total = 3.00G  used = 1.50G  free = 1.50G"), int(1.5 * GIB))
        for bad in (None, "", "no swap"):
            self.assertIsNone(resource_guard.parse_swap_used(bad), bad)

    def test_a_failed_sysctl_gives_none_readings(self):
        with mock.patch.object(resource_guard, "_sysctl", return_value=None), \
                mock.patch.object(resource_guard, "free_bytes", return_value=None):
            self.assertEqual(resource_guard.readings(), {"disk": None, "memory": None, "swap": None})

    def test_a_missing_sysctl_program_is_none(self):
        with mock.patch.object(resource_guard.subprocess, "run", side_effect=FileNotFoundError):
            self.assertIsNone(resource_guard._sysctl("kern.memorystatus_level"))


class JudgingTests(unittest.TestCase):
    """shortfalls(): which line is crossed, in plain words."""

    def test_nothing_is_said_when_all_is_fine(self):
        self.assertEqual(resource_guard.shortfalls(FINE, DEFAULT_LINES), [])

    def test_low_disk_and_low_memory_are_named(self):
        self.assertIn("8.0 GB of disk", resource_guard.shortfalls(LOW_DISK, DEFAULT_LINES)[0])
        said = resource_guard.shortfalls(LOW_MEMORY, DEFAULT_LINES)
        self.assertEqual(len(said), 1)
        self.assertIn("12% of memory", said[0])

    def test_an_unknown_reading_is_never_fine(self):
        said = resource_guard.shortfalls({"disk": None, "memory": None, "swap": None}, DEFAULT_LINES)
        self.assertEqual(len(said), 2)
        self.assertTrue(all("cannot be read" in line for line in said))

    def test_a_line_set_to_zero_is_off_even_for_an_unknown_reading(self):
        self.assertEqual(resource_guard.shortfalls({"disk": None, "memory": None, "swap": None}, {"disk": 0, "memory": 0}), [])

    def test_lines_come_from_the_environment(self):
        with mock.patch.dict(os.environ, {"TEXTMOUTH_GUARD_MIN_FREE_DISK_GB": "40", "TEXTMOUTH_GUARD_STOP_MEMORY_LEVEL": "3"}):
            self.assertEqual(resource_guard.start_limits()["disk"], 40)
            self.assertEqual(resource_guard.stop_limits()["memory"], 3)
            self.assertEqual(resource_guard.start_limits()["memory"], resource_guard.MIN_MEMORY_LEVEL if "TEXTMOUTH_GUARD_MIN_MEMORY_LEVEL" not in os.environ else float(os.environ["TEXTMOUTH_GUARD_MIN_MEMORY_LEVEL"]))

    def test_a_bad_environment_value_keeps_the_default(self):
        with mock.patch.dict(os.environ, {"TEXTMOUTH_GUARD_MIN_FREE_DISK_GB": "plenty"}):
            self.assertEqual(resource_guard.start_limits()["disk"], resource_guard.MIN_FREE_DISK_GB)


class DiskAdviceTests(unittest.TestCase):
    """typecheck.disk_advice names its own work folders, except results/, and removes nothing."""

    def test_it_names_the_work_folders_but_not_results_and_deletes_nothing(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for name in ("ios", "macos-tests", "results"):
                (root / name).mkdir()
            with mock.patch.dict(os.environ, {"TEXTMOUTH_GUARD_MIN_FREE_DISK_GB": "20"}):
                advice = typecheck.disk_advice(root, LOW_DISK)
            self.assertIn("ios, macos-tests", advice)
            self.assertNotIn("results,", advice)
            self.assertNotIn(", results", advice)
            self.assertEqual(sorted(p.name for p in root.iterdir()), ["ios", "macos-tests", "results"])

    def test_it_says_nothing_when_the_disk_is_fine(self):
        with mock.patch.dict(os.environ, {"TEXTMOUTH_GUARD_MIN_FREE_DISK_GB": "20"}):
            self.assertIsNone(typecheck.disk_advice(Path("/nonexistent"), FINE))


class StartGuardTests(HeavyLockTestCase):
    """heavy_lock.acquire waits, then refuses, when the Mac is short."""

    def setUp(self):
        super().setUp()
        # The lines on at their defaults, with the readings injected.
        env = mock.patch.dict(os.environ, {"TEXTMOUTH_GUARD_MIN_FREE_DISK_GB": "20", "TEXTMOUTH_GUARD_MIN_MEMORY_LEVEL": "25"})
        env.start()
        self.addCleanup(env.stop)

    def acquire(self, readings, wait=0.3):
        """Acquires with `readings` as the Mac's; returns (taken, stderr text)."""
        errors = io.StringIO()
        with mock.patch.object(resource_guard, "readings", side_effect=readings if callable(readings) else None,
                               return_value=None if callable(readings) else readings), contextlib.redirect_stderr(errors):
            return heavy_lock.acquire("job", wait), errors.getvalue()

    def test_it_takes_the_lock_when_the_mac_has_room(self):
        taken, errors = self.acquire(FINE)
        self.assertTrue(taken)
        self.assertIsNone(heavy_lock.REFUSAL)
        self.assertEqual(errors, "")
        heavy_lock.release()

    def test_it_waits_saying_why_then_refuses_and_frees_the_lock(self):
        started = time.monotonic()
        taken, errors = self.acquire(LOW_DISK)
        self.assertFalse(taken)
        self.assertGreaterEqual(time.monotonic() - started, 0.25, "it did not wait")
        self.assertIn("8.0 GB of disk", heavy_lock.REFUSAL)
        self.assertIn("waits", errors)
        self.assertEqual(errors.count("waits"), 1, "it said why more than once")
        self.assertFalse(heavy_lock.LOCK.exists(), "a refused caller kept the lock")

    def test_it_refuses_for_low_memory_too(self):
        taken, _ = self.acquire(LOW_MEMORY)
        self.assertFalse(taken)
        self.assertIn("12% of memory", heavy_lock.REFUSAL)

    def test_it_goes_on_when_the_mac_recovers_within_the_wait(self):
        answers = iter([LOW_MEMORY, LOW_MEMORY])
        taken, errors = self.acquire(lambda: next(answers, FINE), wait=5)
        self.assertTrue(taken)
        self.assertIn("waits", errors)
        self.assertIsNone(heavy_lock.REFUSAL)
        heavy_lock.release()

    def test_an_unknown_reading_makes_it_wait_and_refuse(self):
        taken, _ = self.acquire({"disk": None, "memory": None, "swap": None})
        self.assertFalse(taken)
        self.assertIn("cannot be read", heavy_lock.REFUSAL)

    def test_a_busy_lock_leaves_no_refusal_sentence(self):
        self.hold_lock(self.live_pid())
        taken, _ = self.acquire(LOW_DISK, wait=0.1)
        self.assertFalse(taken)
        self.assertIsNone(heavy_lock.REFUSAL)

    def test_the_lines_can_be_lowered_from_the_environment(self):
        with mock.patch.dict(os.environ, {"TEXTMOUTH_GUARD_MIN_FREE_DISK_GB": "5"}):
            taken, _ = self.acquire(LOW_DISK)
        self.assertTrue(taken)
        heavy_lock.release()


class MakeRoomTests(HeavyLockTestCase):
    """A holder that waits for disk calls `make_room` (TL67), and goes on once the disk is enough."""

    def setUp(self):
        super().setUp()
        env = mock.patch.dict(os.environ, {"TEXTMOUTH_GUARD_MIN_FREE_DISK_GB": "10", "TEXTMOUTH_GUARD_MIN_MEMORY_LEVEL": "25"})
        env.start()
        self.addCleanup(env.stop)
        # A fake disk: 9.9 GB free, and `step` bytes more for each call of `free_one` (a fake removal).
        self.freed = 0
        self.step = GIB
        mock.patch.object(resource_guard, "readings", side_effect=self.reading).start()
        self.addCleanup(mock.patch.stopall)

    def reading(self):
        """The fake Mac's readings now."""
        return {"disk": int(9.9 * GIB) + self.freed * self.step, "memory": 60, "swap": 0}

    def free_one(self, enough):
        """A `make_room` that frees one gigabyte per call, up to three, when the disk is not enough."""
        if enough() or self.freed >= 3:
            return False
        self.freed += 1
        return True

    def test_a_holder_waiting_for_disk_frees_room_and_goes_on_at_once(self):
        calls = []
        started = time.monotonic()
        taken = heavy_lock.acquire("job", 5, make_room=lambda enough: calls.append(enough) or self.free_one(enough))
        self.assertTrue(taken)
        self.assertEqual(self.freed, 1, "it kept freeing after the line was met")
        self.assertEqual(len(calls), 1)
        self.assertLess(time.monotonic() - started, 2, "it waited instead of looking again at once")
        self.assertIsNone(heavy_lock.REFUSAL)
        heavy_lock.release()

    def test_without_make_room_the_same_holder_is_refused_as_before(self):
        self.assertFalse(heavy_lock.acquire("job", 0.2))
        self.assertIn("9.9 GB of disk", heavy_lock.REFUSAL)
        self.assertFalse(heavy_lock.LOCK.exists())

    def test_make_room_is_not_called_when_only_memory_is_short(self):
        calls = []
        with mock.patch.object(resource_guard, "readings", return_value={"disk": 50 * GIB, "memory": 5, "swap": 0}):
            taken = heavy_lock.acquire("job", 0.2, make_room=lambda enough: calls.append(1) or True)
        self.assertFalse(taken)
        self.assertEqual(calls, [])

    def test_make_room_is_not_called_when_the_disk_cannot_be_read(self):
        calls = []
        with mock.patch.object(resource_guard, "readings", return_value={"disk": None, "memory": 60, "swap": 0}):
            taken = heavy_lock.acquire("job", 0.2, make_room=lambda enough: calls.append(1) or True)
        self.assertFalse(taken)
        self.assertEqual(calls, [])

    def test_a_holder_with_nothing_to_remove_waits_and_then_refuses(self):
        calls = []
        taken = heavy_lock.acquire("job", 0.3, make_room=lambda enough: calls.append(1) and False)
        self.assertFalse(taken)
        self.assertGreaterEqual(len(calls), 2, "it asked only once, though it waited")
        self.assertIn("of disk is free", heavy_lock.REFUSAL)
        self.assertFalse(heavy_lock.LOCK.exists(), "a refused caller kept the lock")

    def test_a_holder_whose_removals_do_not_make_enough_is_refused_after_the_last_one(self):
        self.step = GIB // 100  # Three removals of 0.01 GB cannot make 9.9 into 10 GB.
        taken = heavy_lock.acquire("job", 0.3, make_room=lambda enough: self.free_one(lambda: False))
        self.assertFalse(taken)
        self.assertEqual(self.freed, 3)
        self.assertIn("of disk is free", heavy_lock.REFUSAL)


class RunningGuardTests(HeavyLockTestCase):
    """guard_process stops a child's whole group when a stop line is crossed."""

    def setUp(self):
        super().setUp()
        for name, value in (("POLL_SECONDS", 0.05), ("KILL_GRACE_SECONDS", 1)):
            original = getattr(resource_guard, name)
            self.addCleanup(setattr, resource_guard, name, original)
            setattr(resource_guard, name, value)
        env = mock.patch.dict(os.environ, {"TEXTMOUTH_GUARD_STOP_FREE_DISK_GB": "5", "TEXTMOUTH_GUARD_STOP_MEMORY_LEVEL": "10"})
        env.start()
        self.addCleanup(env.stop)

    def sleeper(self):
        """A `sleep` in its own group (as run_guarded starts a child); killed at the test's end."""
        child = subprocess.Popen(["sleep", "60"], start_new_session=True)
        self.addCleanup(child.wait)
        self.addCleanup(child.kill)
        return child

    def test_it_stops_the_child_when_memory_falls_and_reports_why(self):
        child, said = self.sleeper(), []
        status, reason = resource_guard.guard_process(child, read=lambda: {**FINE, "memory": 6}, say=said.append)
        self.assertEqual(status, resource_guard.STOPPED_EXIT_CODE)
        self.assertIn("stopped to protect the Mac", reason)
        self.assertIn("6% of memory", reason)
        self.assertEqual(said, [reason])
        self.assertIsNotNone(child.poll(), "the child is still running")

    def test_it_stops_the_child_when_the_disk_fills(self):
        status, reason = resource_guard.guard_process(self.sleeper(), read=lambda: {**FINE, "disk": 2 * GIB})
        self.assertEqual(status, resource_guard.STOPPED_EXIT_CODE)
        self.assertIn("2.0 GB of disk", reason)

    def test_it_kills_the_whole_group_including_a_grandchild_and_a_child_ignoring_sigterm(self):
        # A shell that ignores SIGTERM and has a grandchild: SIGKILL after the grace must take both.
        child = subprocess.Popen(["sh", "-c", "trap '' TERM; sleep 60 & wait"], start_new_session=True, stdout=subprocess.DEVNULL)
        self.addCleanup(child.wait)
        self.addCleanup(child.kill)
        status, _ = resource_guard.guard_process(child, read=lambda: {**FINE, "memory": 1})
        self.assertEqual(status, resource_guard.STOPPED_EXIT_CODE)
        time.sleep(0.2)
        with self.assertRaises(ProcessLookupError):
            os.killpg(child.pid, 0)

    def test_a_child_that_ends_on_its_own_keeps_its_status(self):
        child = subprocess.Popen([sys.executable, "-I", "-B", "-c", "raise SystemExit(7)"], start_new_session=True)
        self.assertEqual(resource_guard.guard_process(child, read=lambda: FINE), (7, None))

    def test_one_unknown_reading_is_a_blip_but_a_run_of_them_stops_the_child(self):
        unknown = {"disk": None, "memory": None, "swap": None}
        answers = iter([unknown, FINE, unknown, unknown, unknown])
        child = self.sleeper()
        status, reason = resource_guard.guard_process(child, read=lambda: next(answers))
        self.assertEqual(status, resource_guard.STOPPED_EXIT_CODE)
        self.assertIn("cannot be read", reason)

    def test_an_interrupt_ends_the_childs_group(self):
        child = self.sleeper()
        with self.assertRaises(KeyboardInterrupt):
            resource_guard.guard_process(child, read=mock.Mock(side_effect=KeyboardInterrupt))
        self.assertIsNotNone(child.poll())

    def test_run_locked_returns_the_stopped_status_and_says_why(self):
        errors = io.StringIO()
        argv = ["run_locked.py", "job", "sleep", "60"]
        with mock.patch.object(sys, "argv", argv), mock.patch.object(resource_guard, "readings", return_value={**FINE, "memory": 3}), \
                contextlib.redirect_stderr(errors):
            status = run_locked.main()
        self.assertEqual(status, resource_guard.STOPPED_EXIT_CODE)
        self.assertIn("stopped to protect the Mac", errors.getvalue())
        self.assertFalse(heavy_lock.LOCK.exists(), "a stopped job left the lock held")


if __name__ == "__main__":
    unittest.main()
