"""Tests of heavy_line.py, the line for heavy commands (TL100).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_heavy_line.py

Every test has a line of its own in a temporary folder (TEXTMOUTH_LINE_DIR), so the live line is never touched, and runs
only small stand-in commands. The settings turn the memory needs off and make every time short. A test waits for what
happens, never for a fixed time, so that a busy Mac makes it slower and not wrong.
"""
import fcntl
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
AGENTS = Path(__file__).resolve().parent.parent
SCRIPT = AGENTS / "heavy_line.py"
# How long a test waits for something that should happen.
PATIENCE = 20
# A stand-in's wait for the file that ends it. It ends too once that file's folder is gone, so that no failed test ever
# leaves a program running.
UNTIL_END = ("end = pathlib.Path(sys.argv[2])\n"
             "while not end.exists() and end.parent.exists(): time.sleep(0.02)\n")
# A command that says it started, then runs until the file named for its end exists. Arguments: started, end.
UNTIL_TOLD = ("import pathlib, sys, time\n"
              "pathlib.Path(sys.argv[1]).touch()\n"
              + UNTIL_END)


def alive(pid):
    """Whether the process `pid` runs (a zombie does not)."""
    done = subprocess.run(["/bin/ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True)
    return bool(done.stdout.strip()) and not done.stdout.strip().startswith("Z")


class LineCase(unittest.TestCase):
    """A temporary line, and helpers to start jobs in it and to wait for what they do."""

    def setUp(self):
        self.folder = Path(tempfile.mkdtemp(prefix="heavy-line-")).resolve()
        self.addCleanup(shutil.rmtree, self.folder, True)
        self.orchestrator = self.folder / "build" / "orchestrator"
        self.line = self.orchestrator / "line"
        self.line.mkdir(parents=True)
        self.environment = {**os.environ, "TEXTMOUTH_LINE_DIR": str(self.line)}
        self.environment.pop("TEXTMOUTH_INSIDE_TURN", None)
        self.jobs = []
        self.addCleanup(self.stop_jobs)
        self.settings()

    def settings(self, **changes):
        """Writes the settings file: short times, no memory need, and `changes` over them."""
        values = {"poll_seconds": 0.05, "sample_seconds": 0.1, "grace_seconds": 1, "small_seconds": 1000, "small_mb": 60,
                  "default": {"memory_percent": 0}, "commands": {}}
        values.update(changes)
        pending = self.line / "settings.pending"
        pending.write_text(json.dumps(values))
        pending.rename(self.line / "settings.json")

    def stop_jobs(self):
        """Ends every job a test left running, the gentle way first, so that its command ends with it."""
        for job in self.jobs:
            if job.poll() is None:
                job.terminate()
        for job in self.jobs:
            try:
                job.wait(timeout=10)
            except subprocess.TimeoutExpired:
                job.kill()
                job.wait()

    def call(self, *arguments, before=()):
        """The finished run of the script with `arguments`, started by the command `before`, such as nice."""
        return subprocess.run([*before, sys.executable, "-I", "-B", str(SCRIPT), *arguments], capture_output=True,
                              text=True, timeout=PATIENCE, env=self.environment, cwd=self.folder)

    def start(self, *arguments):
        """A job started with `arguments`, not waited for."""
        job = subprocess.Popen([sys.executable, "-I", "-B", str(SCRIPT), *arguments], env=self.environment,
                               cwd=self.folder, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.jobs.append(job)
        return job

    def held(self, name, *options, script=None):
        """A job named `name` that runs until self.end(name); `script` names a file to run instead of python's -c."""
        command = [sys.executable, str(script)] if script else [sys.executable, "-c", UNTIL_TOLD]
        return self.start(*options, "--as", name, *command, str(self.folder / f"{name}.started"),
                          str(self.folder / f"{name}.end"))

    def script(self, name, text=UNTIL_TOLD):
        """A file of this name, for the settings' rows to know."""
        path = self.folder / name
        path.write_text(text)
        return path

    def end(self, name):
        (self.folder / f"{name}.end").touch()

    def started(self, name):
        return (self.folder / f"{name}.started").exists()

    def wait_for(self, what, check):
        """Waits until `check()` is true; fails naming `what`, with the status, when it stays false."""
        until = time.monotonic() + PATIENCE
        while time.monotonic() < until:
            if check():
                return
            time.sleep(0.03)
        self.fail(f"waited in vain for {what}\n{self.status()}\n{self.log_text()}")

    def status(self):
        return self.call("status").stdout

    def says(self, *texts):
        """Waits until the status holds each of `texts`."""
        for text in texts:
            self.wait_for(f"status to say {text!r}", lambda: text in self.status())

    def log_text(self):
        path = self.line / "log"
        return path.read_text() if path.exists() else ""

    def logs(self, event):
        """Waits until the log has the event."""
        self.wait_for(f"the log to have {event!r}", lambda: f'"event": "{event}"' in self.log_text())


class CommandLine(LineCase):
    """Point 1: the old command line, and nothing but commands stands in the line."""

    def test_the_commands_status_and_output_come_back(self):
        done = self.call(sys.executable, "-c", "print('out'); raise SystemExit(7)")
        self.assertEqual((done.returncode, done.stdout), (7, "out\n"), done.stderr)

    def test_a_command_runs_at_a_low_priority_also_when_the_line_stands_at_the_lowest(self):
        # TL116: two nice commands in front of the line give 20, where macOS refuses os.nice.
        asks = (sys.executable, "-c", "import os; print(os.getpriority(os.PRIO_PROCESS, 0))")
        usual, lowest = self.call(*asks), self.call(*asks, before=("nice", "-n", "20"))
        self.assertEqual(usual.stdout, f"{max(15, os.getpriority(os.PRIO_PROCESS, 0))}\n", usual.stderr)
        self.assertIn(lowest.stdout, ("19\n", "20\n"), lowest.stderr)

    def test_help_and_status_never_stand_in_line(self):
        self.settings(places={"heavy": 0, "light": 0})
        for arguments in (["--help"], ["-h"], ["status"], ["--light", "--help"]):
            done = self.call(*arguments)
            self.assertEqual(done.returncode, 0, arguments)
            self.assertTrue(done.stdout, arguments)

    def test_a_wrong_option_is_refused_and_not_run(self):
        for arguments in (["--hepl"], ["--as"], ["--since", "soon", "true"], []):
            self.assertEqual(self.call(*arguments).returncode, 2, arguments)

    def test_the_names_are_the_one_given_or_the_folders(self):
        self.held("alpha")
        self.start("--light", sys.executable, "-c", UNTIL_TOLD, str(self.folder / "b.started"),
                   str(self.folder / "b.end"))
        self.says("alpha holds heavy place 1", f"{self.folder.name} holds light place 1")

    def test_lanes_and_swiftc_jobs(self):
        sys.path.insert(0, str(AGENTS))
        import heavy_line
        self.assertEqual(heavy_line.lane_of(["git", "log"]), "light")
        self.assertEqual(heavy_line.lane_of(["make", "lint-docs", "X=1", "-k"]), "light")
        self.assertEqual(heavy_line.lane_of(["make", "test"]), "heavy")
        self.assertEqual(heavy_line.with_few_jobs(["xcrun", "swiftc", "a"]), ["xcrun", "swiftc", "-j2", "a"])
        self.assertEqual(heavy_line.with_few_jobs(["swiftc", "-j4", "a"]), ["swiftc", "-j4", "a"])


class NeedsFirst(LineCase):
    """Point 2: no place for what can't start yet."""

    def test_a_job_short_of_disk_lets_the_next_go_first_and_keeps_its_turn(self):
        self.settings(places={"heavy": 1}, commands={"needy.py": {"disk_gb": 1000000}})
        self.held("needy", script=self.script("needy.py"))
        self.says("needy, since", "GB of free disk")
        self.held("next")
        self.wait_for("the next job to start", lambda: self.started("next"))
        self.held("last")
        self.says("Number 2 waiting for heavy: last")
        # The disk is enough now: the one that came first goes before the one that came last.
        self.settings(places={"heavy": 1})
        self.end("next")
        self.wait_for("needy to start", lambda: self.started("needy"))
        self.assertFalse(self.started("last"))

    def test_a_job_that_takes_the_heavy_work_lock_waits_for_it_outside_the_line(self):
        self.settings(commands={"needy.py": {"lock": True}})
        lock = self.orchestrator / "heavy-lock"
        lock.mkdir()
        (lock / "owner.json").write_text(json.dumps({"name": "a build", "pid": os.getpid()}))
        with open(lock / "owner.lock", "a") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX)
            script = self.script("needy.py")
            self.held("first", script=script)
            self.says("for the heavy-work lock, held by a build")
            self.held("plain")
            self.wait_for("the plain job to start", lambda: self.started("plain"))
            self.end("plain")
            self.assertFalse(self.started("first"))
            shutil.rmtree(lock)
        self.wait_for("first to start", lambda: self.started("first"))
        self.held("second", script=script)
        self.says("for the heavy-work lock, held by first")
        self.end("first")
        self.wait_for("second to start", lambda: self.started("second"))


class TypecheckFolders(LineCase):
    """What typecheck.py can remove itself counts as free disk, and only what no run is using."""

    def test_unused_work_folders_count_and_used_ones_do_not(self):
        folders = self.orchestrator.parent / "typecheck"
        for name, mark in (("ios", None), ("macos", {"pid": os.getpid()})):
            (folders / name).mkdir(parents=True)
            (folders / name / "made").write_bytes(b"x" * (4 << 20))
            if mark:
                (folders / name / ".in-use").write_text(json.dumps(mark))
        code = f"import sys; sys.path.insert(0, {str(AGENTS)!r}); import heavy_line; print(heavy_line.removable_bytes())"
        done = subprocess.run([sys.executable, "-I", "-B", "-c", code], capture_output=True, text=True,
                              env=self.environment)
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertTrue(4 << 20 <= int(done.stdout) < 8 << 20, done.stdout)

    def test_a_remote_command_needs_nothing_of_this_mac(self):
        sys.path.insert(0, str(AGENTS))
        import heavy_line
        row = heavy_line.row_of(["python3", "run_suite.py", "--remote"], heavy_line.DEFAULTS)
        self.assertEqual((row["lock"], row["disk_gb"], row["memory_level"]), (False, 0, 0))


class PlacesGoBack(LineCase):
    """Point 3: a place goes back by itself."""

    # Idles until told, then holds 150 MB until told to end. Arguments: started, end.
    GROWS = ("import pathlib, sys, time\n"
             "pathlib.Path(sys.argv[1]).touch()\n"
             "while not pathlib.Path(sys.argv[1] + '.grow').exists() and pathlib.Path(sys.argv[1]).exists():\n"
             "    time.sleep(0.02)\n"
             "ballast = b'x' * (150 * 1024 * 1024)\n"
             + UNTIL_END)

    def setUp(self):
        super().setUp()
        self.settings(places={"heavy": 1}, small_seconds=0.4)

    def test_a_small_command_gives_its_place_back_and_goes_on(self):
        first = self.held("first")
        self.wait_for("first to start", lambda: self.started("first"))
        self.held("second")
        self.wait_for("second to start", lambda: self.started("second"))
        self.assertIsNone(first.poll())
        self.says("first runs without a place, being small")
        self.logs("place returned")
        self.end("first")
        self.assertEqual(first.wait(timeout=PATIENCE), 0)

    def test_a_big_command_and_a_compiler_keep_their_place(self):
        # Long enough for a slow start of the program on a busy Mac, before it is big.
        self.settings(places={"heavy": 1}, small_seconds=1.5)
        (self.folder / "swiftc").symlink_to("/bin/sleep")
        for command in (["-c", "x = b'x' * (150 * 1024 * 1024); import time; time.sleep(30)"],
                        ["-c", f"import subprocess; subprocess.run(['{self.folder}/swiftc', '30'])"]):
            job = self.start("--as", "big", sys.executable, *command)
            self.says("big holds heavy place 1")
            self.held("waits")
            self.says("waits, since", "for a free place")
            time.sleep(2.2)
            self.assertFalse(self.started("waits"), command)
            job.terminate()
            self.wait_for("waits to start", lambda: self.started("waits"))
            self.end("waits")
            self.jobs[-1].wait(timeout=PATIENCE)
            (self.folder / "waits.started").unlink()
            (self.folder / "waits.end").unlink()

    def test_a_command_that_grows_again_takes_a_free_place_back(self):
        self.held("grower", script=self.script("grows.py", self.GROWS))
        self.logs("place returned")
        (self.folder / "grower.started.grow").touch()
        self.logs("place taken back")
        self.says("grower holds heavy place 1")

    def test_a_command_that_grows_with_no_place_free_counts_as_heavy(self):
        self.held("grower", script=self.script("grows.py", self.GROWS))
        self.logs("place returned")
        self.start("--as", "big", sys.executable, "-c", "x = b'x' * (150 * 1024 * 1024); import time; time.sleep(30)")
        self.says("big holds heavy place 1")
        (self.folder / "grower.started.grow").touch()
        self.logs("heavy again, no place free")
        self.held("third")
        self.says("third, since")
        self.jobs[1].terminate()
        # The grower fills the one place now.
        self.says("grower holds heavy place 1")
        self.assertFalse(self.started("third"))

    def test_a_late_command_is_named_and_keeps_its_place_while_big(self):
        self.settings(places={"heavy": 1}, default={"memory_percent": 0, "minutes": 0.005})
        self.start("--as", "slow", sys.executable, "-c", "x = b'x' * (150 * 1024 * 1024); import time; time.sleep(30)")
        self.logs("over time")
        self.says("It is over its limit")
        self.held("waits")
        self.says("for a free place")
        self.assertFalse(self.started("waits"))


class NothingLeftBehind(LineCase):
    """Point 4: the command's processes end with it."""

    # Starts a child in a group of its own (as typecheck.py's builds are), writes both numbers, and waits to be told.
    # A SIGTERM is noted before it ends. Arguments: numbers file, end file, note file.
    PARENT = ("import os, pathlib, signal, subprocess, sys, time\n"
              "def stop(*_):\n"
              "    pathlib.Path(sys.argv[3]).touch()\n"
              "    sys.exit(0)\n"
              "signal.signal(signal.SIGTERM, stop)\n"
              "child = subprocess.Popen(['/bin/sleep', '60'], start_new_session=True)\n"
              "pathlib.Path(sys.argv[1]).write_text(f'{os.getpid()} {child.pid}')\n"
              + UNTIL_END)

    def parent(self):
        """The command line of the parent stand-in, and a function that gives its two process numbers once written."""
        numbers = self.folder / "numbers"

        def pids():
            self.wait_for("the numbers", lambda: numbers.exists() and len(numbers.read_text().split()) == 2)
            return [int(word) for word in numbers.read_text().split()]

        script = self.script("parent.py", self.PARENT)
        return [sys.executable, str(script), str(numbers), str(self.folder / "end"), str(self.folder / "note")], pids

    def gone(self, pids):
        self.wait_for("the processes to end", lambda: not any(alive(pid) for pid in pids))

    def test_what_the_command_leaves_running_ends_with_it(self):
        command, pids = self.parent()
        job = self.start(*command)
        both = pids()
        time.sleep(0.5)    # Long enough for the line to have looked at what the command started.
        (self.folder / "end").touch()
        self.assertEqual(job.wait(timeout=PATIENCE), 0)
        self.gone(both)

    def test_a_stopped_line_ends_them_after_a_chance_to_clean_up(self):
        command, pids = self.parent()
        job = self.start(*command)
        both = pids()
        time.sleep(0.5)
        job.terminate()
        self.assertEqual(job.wait(timeout=PATIENCE), 128 + signal.SIGTERM)
        self.gone(both)
        self.assertTrue((self.folder / "note").exists())

    def test_a_killed_line_leaves_nothing_and_frees_its_place(self):
        self.settings(places={"heavy": 1})
        command, pids = self.parent()
        job = self.start(*command)
        both = pids()
        time.sleep(0.5)
        job.kill()
        job.wait()
        self.gone(both)
        self.held("next")
        self.wait_for("next to start", lambda: self.started("next"))

    def test_when_the_caller_dies_the_command_ends_and_a_waiting_job_leaves(self):
        self.settings(places={"heavy": 1})
        command, pids = self.parent()
        line = [sys.executable, "-I", "-B", str(SCRIPT)]
        # A shell that only waits for the line it started, so that it can be killed alone.
        caller = ["/bin/sh", "-c", '"$@" & wait', "sh", *line]
        runs = subprocess.Popen([*caller, *command], env=self.environment, cwd=self.folder)
        both = pids()
        waits = subprocess.Popen([*caller, "--as", "queued", "true"], env=self.environment, cwd=self.folder)
        self.says("queued, since")
        waits.kill()
        waits.wait()
        self.wait_for("the queued job to leave", lambda: "queued" not in self.status())
        runs.kill()
        runs.wait()
        self.gone(both)


class OneSettingsFile(LineCase):
    """Point 5: read again before each start and by jobs that wait; broken means built-in values."""

    def test_a_closed_lane_holds_the_waiting_job_until_it_is_opened(self):
        self.settings(closed={"heavy": "the night's check"})
        self.held("shut")
        self.says("The heavy lane is closed: the night's check.", "shut, since")
        self.assertFalse(self.started("shut"))
        self.settings()
        self.wait_for("shut to start", lambda: self.started("shut"))

    def test_a_missing_or_broken_file_is_said_and_never_stops_a_job(self):
        (self.line / "settings.json").unlink()
        self.assertIn("there is no settings.json", self.status())
        (self.line / "settings.json").write_text("{")
        self.assertIn("settings.json can't be read", self.status())
        done = self.call("--light", "true")
        self.assertEqual(done.returncode, 0)
        self.assertIn("settings.json can't be read", done.stderr)

    def test_a_wrong_value_keeps_the_built_in_one(self):
        self.settings(places={"heavy": "many"}, small_mb=-1, colour="red", closed={"heavey": "typo"})
        text = self.status()
        for expected in ("places.heavy has a wrong value", "small_mb has a wrong value", "colour is not a setting", "closed.heavey is not a setting",
                         "The heavy lane has 2 places"):
            self.assertIn(expected, text)

    def test_an_exception_holds_until_its_end(self):
        def one(until):
            return {"until": until, "reason": "a big build", "set": {"places": {"heavy": 1}}}
        self.settings(exceptions=[one("2999-01-01 00:00")])
        text = self.status()
        self.assertIn("Exception until 2999-01-01 00:00: a big build.", text)
        self.assertIn("The heavy lane has 1 place;", text)
        self.settings(exceptions=[one("2000-01-01 00:00"), {"set": {}}])
        text = self.status()
        self.assertNotIn("a big build", text)
        self.assertIn("The heavy lane has 2 places", text)
        self.assertIn("is ignored", text)


class Status(LineCase):
    """Point 6: plain sentences."""

    def test_holders_the_line_in_order_and_what_ran_last(self):
        self.call("--as", "done", "true")
        self.settings(places={"heavy": 1})
        self.held("holder")
        self.says("holder holds heavy place 1")
        for name in ("one", "two"):
            self.held(name)
            self.says(f"{name}, since")
        text = self.status()
        self.assertLess(text.index("Number 1 waiting for heavy: one"), text.index("Number 2 waiting for heavy: two"))
        self.assertIn("Ran last: done, heavy, ended with status 0", text)
        for line in text.splitlines():
            self.assertTrue(line.endswith("."), line)


class OldLine(LineCase):
    """Point 8: the old line and the new keep to the same places."""

    def setUp(self):
        super().setUp()
        self.old = self.orchestrator / "dec21" / "turns"
        self.old.mkdir(parents=True)

    def test_an_old_waiting_command_goes_first(self):
        ticket = self.old / f"heavy-line-{time.time_ns()}-{os.getpid()}"
        ticket.touch()
        self.held("new")
        self.says("Waiting in the old line: 1 command.", "for the commands still waiting in the old line")
        self.assertFalse(self.started("new"))
        ticket.unlink()
        self.wait_for("new to start", lambda: self.started("new"))

    def test_the_places_are_the_same_files(self):
        handles = [open(self.old / f"place-{number}", "a") for number in (1, 2)]
        for handle in handles:
            fcntl.flock(handle, fcntl.LOCK_EX)
        self.held("new")
        self.says("for a free place", "Heavy places held by commands of the old line: 2.")
        self.assertFalse(self.started("new"))
        handles[0].close()
        self.wait_for("new to start", lambda: self.started("new"))
        # And the new job's place is one the old line sees as taken.
        with open(self.old / "place-1", "a") as probe, self.assertRaises(BlockingIOError):
            fcntl.flock(probe, fcntl.LOCK_EX | fcntl.LOCK_NB)
        handles[1].close()

    def test_the_old_closing_file_closes_the_heavy_lane(self):
        (self.old / "closed-heavy").touch()
        self.held("new")
        self.says("closed-heavy")
        (self.old / "closed-heavy").unlink()
        self.wait_for("new to start", lambda: self.started("new"))


class Races(LineCase):
    """Many at once never take more places than there are."""

    # Marks itself as running, notes how many run, stays a moment, and unmarks itself. Arguments: folder, name.
    COUNTS = ("import pathlib, sys, time\n"
              "folder = pathlib.Path(sys.argv[1])\n"
              "mark = folder / ('running-' + sys.argv[2])\n"
              "mark.touch()\n"
              "time.sleep(0.15)\n"
              "(folder / ('seen-' + sys.argv[2])).write_text(str(len(list(folder.glob('running-*')))))\n"
              "mark.unlink()\n")

    def test_eight_at_once_never_more_than_two(self):
        script = self.script("counts.py", self.COUNTS)
        jobs = [self.start(sys.executable, str(script), str(self.folder), str(number)) for number in range(8)]
        self.assertEqual([job.wait(timeout=PATIENCE * 2) for job in jobs], [0] * 8)
        seen = [int(path.read_text()) for path in self.folder.glob("seen-*")]
        self.assertEqual(len(seen), 8)
        self.assertLessEqual(max(seen), 2)


if __name__ == "__main__":
    unittest.main()
