"""Tests of resource_guard.py and its two uses: the start guard in heavy_lock.acquire and the
running guard in run_locked.py.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Nothing here fills the disk, uses memory, or builds: the disk, memory, and swap readings are
injected, and the only child process is a `sleep` in its own process group.
"""
import contextlib
import importlib.util
import io
import json
import os
import subprocess
import sys
import threading
import time
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from heavy_lock_case import HeavyLockTestCase, AGENTS
import heavy_lock  # noqa: E402  (imported by path, after sys.path is set)
import process_groups  # noqa: E402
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

    def test_it_names_only_the_folders_free_work_folders_would_remove(self):
        # A person's ios-backup, a file, and a link named like a work folder are not typecheck's to offer for removal; the
        # old --emit-strings mode's macos-strings is.
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            for name in ("ios-backup", "macos-strings", "results"):
                (root / name).mkdir()
            (root / "ios.log").write_text("log")
            (root / "ios").symlink_to(root / "results", target_is_directory=True)
            with mock.patch.dict(os.environ, {"TEXTMOUTH_GUARD_MIN_FREE_DISK_GB": "20"}):
                advice = typecheck.disk_advice(root, LOW_DISK)
            self.assertTrue(advice.endswith("(results/ is the one to keep): macos-strings"), advice)

    def test_it_says_nothing_when_the_disk_is_fine(self):
        with mock.patch.dict(os.environ, {"TEXTMOUTH_GUARD_MIN_FREE_DISK_GB": "20"}):
            self.assertIsNone(typecheck.disk_advice(Path("/nonexistent"), FINE))


def folders_said(lines):
    """The work folders that free_work_folders' lines name, in the order they were said."""
    return [line.split("work folder ")[1].split(" ")[0] for line in lines if "work folder " in line]


class FreeWorkFoldersTests(HeavyLockTestCase):
    """typecheck.free_work_folders removes the work folders nobody uses (TL67), in a temporary work root."""

    # The work folders, in the order a macos run removes them: the other platform's first, then its own.
    FOLDERS = ["ios", "ios-tests", "macos", "macos-tests"]

    def setUp(self):
        super().setUp()
        self.root = self.folder / "typecheck"
        for name in (*self.FOLDERS, "results"):
            (self.root / name).mkdir(parents=True)
            (self.root / name / "file.txt").write_text("x" * 1000)
        self.said = []
        # Never reach the real work folders, whatever a test calls.
        for name, value in (("WORK_ROOT", self.root), ("RESULTS", self.root / "results")):
            self.addCleanup(setattr, typecheck, name, getattr(typecheck, name))
            setattr(typecheck, name, value)
        self.assertTrue(str(typecheck.WORK_ROOT).startswith(str(self.folder)))

    def left(self):
        """The folders still under the work root, sorted."""
        return sorted(p.name for p in self.root.iterdir())

    def free(self, enough=lambda: False, platform="macos", needed=()):
        """Calls free_work_folders on the temporary root; returns the folders removed, as (name, bytes) pairs."""
        return typecheck.free_work_folders(platform, enough, self.said.append, self.root, needed)

    def test_it_removes_the_other_platforms_folders_first_then_its_own_and_never_results(self):
        self.free()
        self.assertEqual(self.left(), ["results"])
        self.assertEqual(folders_said(self.said), self.FOLDERS)
        self.assertTrue((self.root / "results" / "file.txt").exists())

    def test_the_other_platform_goes_first_for_an_iphone_run_too(self):
        self.free(platform="ios")
        self.assertEqual(folders_said(self.said), ["macos", "macos-tests", "ios", "ios-tests"])

    def test_the_folders_the_run_is_about_to_use_go_last(self):
        # An iPhone unit-test check uses ios-tests and ios (its packages): the census's folder, which it does not use,
        # goes before them, so a disk made enough by that one leaves this run's own build warm.
        (self.root / "ios-tests-census").mkdir()
        self.free(platform="ios", needed={"ios-tests", "ios"})
        self.assertEqual(folders_said(self.said), ["macos", "macos-tests", "ios-tests-census", "ios", "ios-tests"])
        self.said.clear()
        # A strict Mac check uses macos alone (its build and its packages), so macos-tests goes before it.
        for name in self.FOLDERS:
            (self.root / name).mkdir()
        self.free(needed={"macos"})
        self.assertEqual(folders_said(self.said), ["ios", "ios-tests", "macos-tests", "macos"])

    def test_it_stops_as_soon_as_the_disk_is_enough(self):
        # Enough once two folders are gone: the warm folders that are left stay for the next run.
        self.free(enough=lambda: len(self.left()) <= 3)
        self.assertEqual(self.left(), ["macos", "macos-tests", "results"])

    def test_it_removes_nothing_when_the_disk_is_already_enough(self):
        self.assertEqual(self.free(enough=lambda: True), [])
        self.assertEqual(len(self.left()), 5)
        self.assertEqual(self.said, [])

    def test_it_says_what_it_removed_and_how_much_that_freed(self):
        with mock.patch.object(typecheck, "tree_bytes", side_effect=[2 * GIB, GIB // 2, GIB, 3 * GIB]):
            removed = self.free()
        self.assertEqual(sum(size for _name, size in removed), int(6.5 * GIB))
        self.assertEqual([name for name, _size in removed], self.FOLDERS)
        self.assertIn("removed its unused work folder ios (2.0 GB freed)", self.said[0])
        self.assertIn("ios-tests (0.5 GB freed)", self.said[1])
        self.assertIn("macos-tests (3.0 GB freed)", self.said[3])

    def test_a_folder_in_use_is_never_removed(self):
        # The marks of a run that uses macos-tests, and so the packages' folder macos too.
        for name in ("macos", "macos-tests"):
            (self.root / name / typecheck.IN_USE).write_text(json.dumps({"pid": os.getpid()}))
        self.free()
        self.assertEqual(self.left(), ["macos", "macos-tests", "results"])
        self.assertTrue((self.root / "macos-tests" / "file.txt").exists())

    def test_a_mark_of_a_process_that_has_ended_protects_nothing(self):
        (self.root / "ios").joinpath(typecheck.IN_USE).write_text(json.dumps({"pid": self.ended_pid()}))
        (self.root / "ios-tests").joinpath(typecheck.IN_USE).write_text("not json")
        self.free()
        self.assertEqual(self.left(), ["results"])

    def test_only_work_folders_are_removed_not_other_folders_files_or_links(self):
        (self.root / "notes").mkdir()
        (self.root / "ios.log").write_text("log")
        # A link named like a work folder, to a folder outside the work root: neither is a candidate, so neither the link
        # nor what it reaches is touched, and nothing is said of it.
        outside = self.folder / "outside"
        outside.mkdir()
        (outside / "keep.txt").write_text("keep")
        (self.root / "ios-tests-census").symlink_to(outside, target_is_directory=True)
        self.free()
        self.assertEqual(self.left(), ["ios-tests-census", "ios.log", "notes", "results"])
        self.assertTrue((self.root / "ios-tests-census").is_symlink())
        self.assertTrue((outside / "keep.txt").exists())
        self.assertEqual([line for line in self.said if "ios-tests-census" in line], [])
        self.assertTrue((self.root / "results" / "file.txt").exists())

    def test_only_the_modes_own_folders_go_not_folders_named_like_them(self):
        # A person's ios-backup or macos-old is not the script's; macos-strings (the old --emit-strings mode's folder) and
        # ios-tests-census are.
        for name in ("ios-backup", "macos-old", "macos-strings", "ios-tests-census"):
            (self.root / name).mkdir()
        self.free()
        self.assertEqual(self.left(), ["ios-backup", "macos-old", "results"])

    def test_a_folder_that_cannot_be_removed_is_said_and_the_rest_go(self):
        real = typecheck.shutil.rmtree
        renamed = f"{typecheck.REMOVING}ios-{os.getpid()}"
        def refuse_ios(path, *args, **options):
            if Path(path).name == renamed:
                raise PermissionError("not yours")
            return real(path, *args, **options)
        with mock.patch.object(typecheck.shutil, "rmtree", side_effect=refuse_ios):
            self.free()
        # What could not be deleted keeps the name it was given first, so that no run takes it for a warm folder.
        self.assertEqual(self.left(), [renamed, "results"])
        self.assertIn("could not remove its work folder ios", self.said[0])

    def test_a_removal_cut_short_leaves_no_part_of_a_folder_under_its_own_name(self):
        # The run is killed as it frees disk, one file into its first folder. What is left must not keep the name of a work
        # folder, where a later run would reuse it as a warm one; the next holder short of disk removes it first.
        def cut_short(path, *args, **options):
            next(Path(path).rglob("file.txt")).unlink()
            raise KeyboardInterrupt
        with mock.patch.object(typecheck.shutil, "rmtree", side_effect=cut_short), self.assertRaises(KeyboardInterrupt):
            self.free()
        leftover = f"{typecheck.REMOVING}ios-{os.getpid()}"
        self.assertEqual(self.left(), [leftover, "ios-tests", "macos", "macos-tests", "results"],
                         "a half-removed folder kept its work folder's name")
        self.said.clear()
        self.free(enough=lambda: leftover not in self.left())
        self.assertEqual(self.left(), ["ios-tests", "macos", "macos-tests", "results"])
        self.assertIn(f"work folder {leftover} ", self.said[0])

    def test_a_missing_work_root_removes_nothing(self):
        self.assertEqual(typecheck.free_work_folders("ios", lambda: False, self.said.append, self.folder / "absent"), [])

    def test_in_use_marks_its_folders_for_the_block_and_clears_them_after(self):
        work, pkgs = self.root / "macos-tests", self.root / "macos"
        with typecheck.in_use((work, pkgs)):
            self.assertTrue(typecheck.folder_in_use(work) and typecheck.folder_in_use(pkgs))
            self.assertFalse(typecheck.folder_in_use(self.root / "ios"))
        self.assertFalse(typecheck.folder_in_use(work) or typecheck.folder_in_use(pkgs))

    def test_in_use_clears_its_marks_when_the_block_fails_and_marks_a_shared_folder_once(self):
        shared = self.root / "ios"
        with self.assertRaises(RuntimeError):
            with typecheck.in_use((shared, shared)):  # the strict check's work folder is also its packages' folder
                raise RuntimeError("build failed")
        self.assertFalse((shared / typecheck.IN_USE).exists())

    def short_disk(self, free_gb):
        """Fakes, until the test ends, a disk short of a 10 GB start line: `free_gb` GB free and one more for each work
        folder gone, with memory to spare (60 against a line of 25). stderr is kept quiet; the buffer it goes to is
        returned."""
        start = len(self.left())
        words = io.StringIO()
        fakes = contextlib.ExitStack()
        self.addCleanup(fakes.close)
        fakes.enter_context(mock.patch.dict(os.environ, {"TEXTMOUTH_GUARD_MIN_FREE_DISK_GB": "10",
                                                         "TEXTMOUTH_GUARD_MIN_MEMORY_LEVEL": "25"}))
        fakes.enter_context(mock.patch.object(resource_guard, "readings", side_effect=lambda: {
            "disk": (free_gb + start - len(self.left())) * GIB, "memory": 60, "swap": 0}))
        fakes.enter_context(contextlib.redirect_stderr(words))
        return words

    def make_room(self, enough):
        """The callback a macos run hands the lock, as typecheck's main() makes it: frees work folders until `enough`."""
        return bool(typecheck.free_work_folders("macos", enough, typecheck.say_error, self.root))

    def test_a_holder_waiting_for_disk_frees_folders_and_the_line_moves_again(self):
        # 7 GB free and one more for each work folder gone, so the 10 GB line needs three gone.
        words = self.short_disk(7)
        self.assertTrue(heavy_lock.acquire("typecheck a macos", 5, make_room=self.make_room))
        self.assertEqual(self.left(), ["macos-tests", "results"], "it removed more than the line needed")
        self.assertEqual(words.getvalue().count("removed its unused work folder"), 3)
        heavy_lock.release()

    def test_the_job_waiting_in_line_takes_the_lock_once_the_holder_has_freed_the_disk(self):
        # The brief's proof that the line moves: a second job comes while the holder holds the lock and waits for disk
        # (make_room starts it, and frees folders once its ticket is in the line); when the holder is done, the job
        # waiting in line takes the lock on the disk the holder freed.
        self.short_disk(7)
        waiter = {}
        thread = threading.Thread(target=lambda: waiter.update(taken=heavy_lock.acquire("typecheck b ios", 10)), daemon=True)
        self.addCleanup(lambda: thread.is_alive() and thread.join(15))  # Joined before the fakes go (cleanups run last first).
        def make_room(enough):
            if thread.ident is None:
                thread.start()
                deadline = time.time() + 5
                while not self.tickets() and time.time() < deadline:
                    time.sleep(0.005)
                waiter["in line"] = bool(self.tickets())
            return self.make_room(enough)
        self.assertTrue(heavy_lock.acquire("typecheck a macos", 5, make_room=make_room), "the holder never made room")
        self.assertTrue(waiter.get("in line"), "the second job never stood in line behind the holder")
        self.assertTrue(thread.is_alive(), "the second job stopped waiting while the holder held the lock")
        heavy_lock.release()
        # The waiter takes the lock at its next look (POLL_SECONDS); one that only gets it when its own 10 seconds are
        # spent (its ticket gone stale) is not a line that moves, and is still waiting when these 5 run out.
        thread.join(5)
        self.assertTrue(waiter.get("taken"), "the job waiting in line never took the lock")
        self.assertEqual(heavy_lock.owner()["name"], "typecheck b ios")
        self.assertEqual((self.left(), self.tickets()), (["macos-tests", "results"], []))
        heavy_lock.release()

    def test_a_holder_leaves_a_folder_in_use_and_is_refused_when_that_is_all_that_is_left(self):
        # Three folders are free to go but the fourth is in use, and the disk needs all four: refused, not stuck.
        (self.root / "macos-tests" / typecheck.IN_USE).write_text(json.dumps({"pid": os.getpid()}))
        self.short_disk(6)
        self.assertFalse(heavy_lock.acquire("typecheck a macos", 0.3, make_room=self.make_room))
        self.assertEqual(self.left(), ["macos-tests", "results"])
        self.assertIn("of disk is free", heavy_lock.REFUSAL)


class TypecheckMainWiringTests(HeavyLockTestCase):
    """main() hands the lock its disk-freeing callback and marks the folders it uses (TL67)."""

    def setUp(self):
        super().setUp()
        self.root = self.folder / "typecheck"
        for name, value in (("WORK_ROOT", self.root), ("RESULTS", self.root / "results")):
            self.addCleanup(setattr, typecheck, name, getattr(typecheck, name))
            setattr(typecheck, name, value)
        self.assertTrue(str(typecheck.WORK_ROOT).startswith(str(self.folder)))
        # main() reads the disk for its advice: a fake reading, and a trip wire on the Mac's real disk.
        for patch in (mock.patch.object(resource_guard, "readings", return_value=FINE),
                      mock.patch.object(resource_guard, "free_bytes", side_effect=AssertionError("a test read the real disk"))):
            patch.start()
            self.addCleanup(patch.stop)

    def test_the_lock_is_asked_with_a_callback_that_frees_this_platforms_work_folders(self):
        for name in ("ios", "macos", "macos-tests"):
            (self.root / name).mkdir(parents=True)
        with mock.patch.object(heavy_lock, "acquire", return_value=False) as acquire, \
                contextlib.redirect_stderr(io.StringIO()) as errors, contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(typecheck.main(["--platform", "macos"]), 3)
            # A strict macos run frees ios first, then macos-tests, and last macos, the folder it is about to use; the
            # callback goes on to the rest while the disk is short.
            self.assertTrue(acquire.call_args.kwargs["make_room"](lambda: False))
        self.assertEqual(sorted(p.name for p in self.root.iterdir()), [])
        self.assertEqual(folders_said(errors.getvalue().splitlines()), ["ios", "macos-tests", "macos"])

    def test_the_folders_in_use_are_marked_while_it_runs_and_cleared_after(self):
        seen = {}
        def stop_here(pkgs, pins, say):
            # What a holder waiting for disk would see now: the work folder and the packages' folder in use.
            seen.update({name: typecheck.folder_in_use(self.root / name) for name in ("macos", "macos-tests", "ios")})
            raise RuntimeError("stop after the marks")
        with mock.patch.object(heavy_lock, "acquire", return_value=True), \
                mock.patch.object(typecheck, "prepare_packages", side_effect=stop_here), \
                contextlib.redirect_stdout(io.StringIO()), self.assertRaises(RuntimeError):
            typecheck.main(["--platform", "macos", "--tests", "--no-lock"])
        self.assertEqual(seen, {"macos": True, "macos-tests": True, "ios": False})
        self.assertFalse(typecheck.folder_in_use(self.root / "macos") or typecheck.folder_in_use(self.root / "macos-tests"))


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
        # What a waiting holder says is kept out of the tools tests' own output, where it would read as a real wait.
        quiet = contextlib.redirect_stderr(io.StringIO())
        quiet.__enter__()
        self.addCleanup(quiet.__exit__, None, None, None)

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

    def test_a_wait_cut_short_gives_the_lock_back_at_once(self):
        # The run is stopped while make_room removes a folder: the lock must not stay held until the process has ended
        # and a waiter has seen it stale twice.
        def interrupted(enough):
            raise KeyboardInterrupt
        with self.assertRaises(KeyboardInterrupt):
            heavy_lock.acquire("job", 5, make_room=interrupted)
        self.assertFalse(heavy_lock.LOCK.exists(), "the interrupted holder kept the lock")

    def test_a_lock_another_job_took_meanwhile_is_left_to_it(self):
        # The lock was removed by hand while this holder waited, and another job took it: neither a wait cut short nor a
        # refused one may take that job's lock away.
        other = self.live_pid()
        def hand_to_other(interrupt):
            (heavy_lock.LOCK / "owner.json").write_text(json.dumps({"pid": other, "name": "other", "since": "now"}))
            if interrupt:
                raise KeyboardInterrupt
            return False
        with self.assertRaises(KeyboardInterrupt):
            heavy_lock.acquire("job", 5, make_room=lambda enough: hand_to_other(True))
        self.assertEqual((heavy_lock.owner() or {}).get("pid"), other, "a wait cut short removed another job's lock")
        self.free_lock()
        self.assertFalse(heavy_lock.acquire("job", 0.2, make_room=lambda enough: hand_to_other(False)))
        self.assertEqual((heavy_lock.owner() or {}).get("pid"), other, "a refused holder removed another job's lock")

    def test_a_make_room_that_always_removes_something_still_meets_its_deadline(self):
        # A folder that keeps coming back (a killed run's compilers still writing into it) is removed at every look and
        # the disk never gains: the holder must still sleep between looks and give the lock back at its deadline.
        calls = []
        def always_removes(enough):
            calls.append(1)
            return len(calls) < 5000  # Bounded, so that a loop that never looks at its deadline still ends.
        taken = heavy_lock.acquire("job", 0.2, make_room=always_removes)
        self.assertFalse(taken)
        self.assertLess(len(calls), 100, "it called make_room again at once, never sleeping or looking at its deadline")
        self.assertFalse(heavy_lock.LOCK.exists(), "a refused caller kept the lock")

    def test_holder_without_make_room_frees_unused_typecheck_work_folders_by_default(self):
        """A holder such as run_locked or run_suite that passes no make_room still frees unused typecheck work
        folders through DEFAULT_MAKE_ROOM instead of stalling the line on a short disk (TL73)."""
        work_root = self.folder / "typecheck-work"
        unused = work_root / "ios"
        unused.mkdir(parents=True)
        (unused / "junk").write_bytes(b"x" * 1024)
        ios_dir = str(AGENTS.parent / "ios")
        if ios_dir not in sys.path:
            sys.path.insert(0, ios_dir)
        import typecheck as tc_mod
        readings = lambda: {"disk": (15 if not unused.exists() else 8) * GIB, "memory": 60, "swap": 0}
        with mock.patch.object(resource_guard, "readings", side_effect=readings), \
             mock.patch.object(heavy_lock, "DEFAULT_MAKE_ROOM", heavy_lock.default_make_room), \
             mock.patch.object(tc_mod, "WORK_ROOT", work_root):
            with heavy_lock.held("run_suite", 0.3) as taken:
                self.assertTrue(taken, "holder without make_room stalled instead of freeing unused work folder")
                self.assertFalse(unused.exists())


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
        # A killed process ends a moment later, and a busy Mac takes longer for it.
        until = time.monotonic() + 10
        while (left := process_groups.signal_group(child.pid, 0)) and time.monotonic() < until:
            time.sleep(0.02)
        self.assertFalse(left, "something of the group outlived the guard")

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
