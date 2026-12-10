"""Tests of hold-build-slots.sh, which holds every build slot while the build train runs, by the board wrapper's rules.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Each test runs the script in the background on slots in a temporary folder (BUILD_SLOT_ROOT), never the real ones,
looking every tenth of a second (HOLD_SLOTS_POLL_SECONDS) instead of every minute, and ends it with its release flag.
The rules read a slot's age with macOS's stat, so the tests run on a Mac only.
"""
import os
import re
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

AGENTS = Path(__file__).resolve().parents[1]
SCRIPT = AGENTS / "hold-build-slots.sh"
RULES = AGENTS.parents[1] / ".claude" / "skills" / "agent-bbs" / "scripts" / "build-slot-rules.sh"
# How old a slot folder with no pid may grow before it is taken back: the rules' own number.
PIDLESS_SECONDS = int(re.search(r"^PIDLESS_SECONDS=(\d+)$", RULES.read_text(), re.M).group(1))
# A process ID no process has: macOS's highest is 99998.
NO_PROCESS = 999999


@unittest.skipUnless(sys.platform == "darwin", "the slot rules read ages with macOS's stat")
class HoldBuildSlotsTests(unittest.TestCase):
    """The script takes every free slot, takes back the slots left behind (TL55), leaves a holder's alone, and frees
    only its own at the release."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.slots = self.folder / "slots"
        self.flag = self.folder / "release"
        self.output = self.folder / "output.txt"

    def make_slot(self, number, age, pid=None):
        """Makes slot `number`'s folder, `age` seconds old, with a pid file holding `pid` unless it is None."""
        slot = self.slots / f"slot{number}"
        slot.mkdir(parents=True)
        if pid is not None:
            (slot / "pid").write_text(f"{pid}\n")
        changed = time.time() - age
        os.utime(slot, (changed, changed))  # after the pid file, whose writing changed the folder
        return slot

    def start(self, first_on_path=None, poll_seconds="0.1"):
        """Starts the script in the background, with the folder `first_on_path` (if given) ahead of PATH, looking at the
        slots every `poll_seconds`; returns its process, which a cleanup releases if the test does not."""
        env = dict(os.environ, BUILD_SLOT_ROOT=str(self.slots), HOLD_SLOTS_POLL_SECONDS=poll_seconds)
        if first_on_path:
            env["PATH"] = f"{first_on_path}:{env.get('PATH', '')}"
        with open(self.output, "w") as output:
            holder = subprocess.Popen(["bash", str(SCRIPT), str(self.flag)], env=env, stdout=output,
                                      stderr=subprocess.STDOUT)
        self.addCleanup(self.release, holder)
        return holder

    def release(self, holder):
        """Ends the script by its release flag and waits for it, killing it (the test's own process) if it hangs."""
        self.flag.touch()
        try:
            holder.wait(timeout=30)
        except subprocess.TimeoutExpired:
            holder.kill()
            holder.wait()

    def wait_for(self, condition, what):
        """Waits up to 30 seconds for `condition()` to hold, and fails, naming `what`, if it never does."""
        deadline = time.monotonic() + 30
        while time.monotonic() < deadline:
            if condition():
                return
            time.sleep(0.05)
        self.fail(f"{what} never happened; the script printed: {self.output.read_text()}")

    def pid_in(self, number):
        """What slot `number`'s pid file holds, or None when it has none."""
        try:
            return (self.slots / f"slot{number}" / "pid").read_text().strip()
        except OSError:
            return None

    def test_a_slot_left_with_no_pid_is_taken_back_and_held_and_a_holders_slots_are_left_alone(self):
        self.make_slot(1, PIDLESS_SECONDS + 60)  # left behind, as three were on December 8
        young = self.make_slot(2, 0)  # a holder's, between its mkdir and its pid write
        running = self.make_slot(3, 3 * 3600, pid=os.getpid())  # a build of three hours: it keeps its slot
        holder = self.start()
        self.wait_for(lambda: self.pid_in(1) == str(holder.pid), "slot1 taken back and held")
        time.sleep(0.5)  # a few more of the script's passes
        self.assertEqual((self.pid_in(2), self.pid_in(3)), (None, str(os.getpid())), "the holders' slots changed")
        self.release(holder)
        self.assertEqual(holder.returncode, 0)
        self.assertFalse((self.slots / "slot1").exists(), "the script frees the slot it held")
        self.assertTrue(young.is_dir() and running.is_dir(), "and no other")
        output = self.output.read_text()
        self.assertIn("holding slot1 from", output)
        self.assertNotIn("holding slot2", output)
        self.assertRegex(output, r"released slots 1 at \d")

    def test_a_slot_whose_holder_has_ended_is_taken_back_and_every_slot_is_held_until_the_release(self):
        self.make_slot(2, 0, pid=NO_PROCESS)
        holder = self.start()
        self.wait_for(lambda: [self.pid_in(n) for n in (1, 2, 3)] == [str(holder.pid)] * 3, "all three slots held")
        self.release(holder)
        self.assertEqual(holder.returncode, 0)
        self.assertEqual(list(self.slots.iterdir()), [], "all three freed")
        self.assertRegex(self.output.read_text(), r"released slots 1 2 3 at \d")

    def hold_all_three(self, poll_seconds="0.1"):
        """Starts the script on no slots, looking every `poll_seconds`, and waits until it holds all three; returns its
        process."""
        holder = self.start(poll_seconds=poll_seconds)
        self.wait_for(lambda: [self.pid_in(n) for n in (1, 2, 3)] == [str(holder.pid)] * 3, "all three slots held")
        return holder

    def test_the_script_keeps_its_pid_files_from_macoss_tmp_cleaner_and_writes_a_deleted_one_again(self):
        # macOS's tmp_cleaner deletes a file in /tmp untouched for three days: it left December 8's three slots with no
        # pid, and a slot with no pid is taken back after PIDLESS_SECONDS, as after the Mac slept that long.
        holder = self.hold_all_three()
        four_days_ago = time.time() - 4 * 86400
        os.utime(self.slots / "slot1" / "pid", (four_days_ago, four_days_ago))
        (self.slots / "slot2" / "pid").unlink()  # as the cleaner deletes it, in one step
        self.wait_for(lambda: (self.slots / "slot1" / "pid").stat().st_mtime > time.time() - 30,
                      "slot1's pid file touched")
        self.wait_for(lambda: self.pid_in(2) == str(holder.pid), "slot2's pid written again")
        self.assertNotIn("lost", self.output.read_text(), "a slot whose pid was deleted is still the script's")

    def test_a_slot_the_script_lost_is_taken_again_and_no_file_is_made_in_its_place(self):
        # A slot removed by hand, or taken back after the Mac slept past the rules' limits: a touch made a file named
        # slot2 there, which no rule takes back, so slot2 would have stayed blocked after the script ended.
        holder = self.hold_all_three()
        (self.slots / "slot2").rename(self.folder / "gone")  # in one step, as an rm -rf ends
        self.wait_for(lambda: (self.slots / "slot2").is_dir() and self.pid_in(2) == str(holder.pid),
                      "slot2 taken again")
        self.release(holder)
        self.assertRegex(self.output.read_text(), r"lost slot2 at \d")
        self.assertEqual(list(self.slots.iterdir()), [], "all three freed, and no file left in a slot's place")

    def test_a_slot_another_holder_took_is_left_to_it_and_survives_the_release(self):
        holder = self.hold_all_three()
        # Another live process takes slot3 over: its pid file, swapped in one step, names the test's own process.
        taken = self.folder / "pid"
        taken.write_text(f"{os.getpid()}\n")
        taken.replace(self.slots / "slot3" / "pid")
        self.wait_for(lambda: "lost slot3" in self.output.read_text(), "slot3 dropped")
        self.release(holder)
        self.assertEqual(self.pid_in(3), str(os.getpid()), "the script leaves a slot it no longer holds")
        self.assertFalse((self.slots / "slot1").exists() or (self.slots / "slot2").exists(), "and frees its own")
        self.assertRegex(self.output.read_text(), r"released slots 1 2 at \d")

    def test_a_slot_taken_after_the_last_pass_is_left_to_its_holder_at_the_release(self):
        # TL58's guard at the release: the slots the script holds are as its last pass saw them, up to a poll before,
        # and the release removed each one, though another holder had taken one since (after the Mac slept past the
        # rules' limits, or by hand). The poll is long here, and the take and the flag both come within it, so no pass
        # sees the take: the release must read the pid file again. Five seconds is the test's own margin, not measured.
        holder = self.hold_all_three(poll_seconds="5")
        taken = self.folder / "pid"
        taken.write_text(f"{os.getpid()}\n")
        taken.replace(self.slots / "slot3" / "pid")  # another live process's slot now, swapped in one step
        self.release(holder)
        self.assertEqual(self.pid_in(3), str(os.getpid()), "the holder that took slot3 keeps it")
        self.assertFalse((self.slots / "slot1").exists() or (self.slots / "slot2").exists(), "and the script frees its own")
        output = self.output.read_text()
        self.assertNotIn("lost slot3", output, "no pass saw the take, so the release alone kept it")
        self.assertRegex(output, r"left slot3 to the holder that took it, at \d")
        self.assertRegex(output, r"released slots 1 2 at \d")

    def test_a_stat_that_is_not_macoss_first_on_path_does_not_stop_the_take_back(self):
        # GNU stat reads -f as "the file system", so `stat -f %m` fails there, and every slot's age was unknown: no
        # slot left with no pid was taken back on a Mac with GNU coreutils ahead of /usr/bin on its PATH.
        tools = self.folder / "bin"
        tools.mkdir()
        (tools / "stat").write_text("#!/bin/sh\necho 'stat: not the system stat' >&2\nexit 1\n")
        (tools / "stat").chmod(0o755)
        self.make_slot(1, PIDLESS_SECONDS + 60)
        holder = self.start(first_on_path=tools)
        self.wait_for(lambda: self.pid_in(1) == str(holder.pid), "slot1 taken back and held")

    def test_without_the_wrappers_rules_it_holds_nothing(self):
        # A copy outside a checkout finds no rules beside the board's wrapper, and stops.
        lone = self.folder / "Scripts" / "agents" / "hold-build-slots.sh"
        lone.parent.mkdir(parents=True)
        lone.write_bytes(SCRIPT.read_bytes())
        result = subprocess.run(["bash", str(lone), str(self.flag)], env=dict(os.environ, BUILD_SLOT_ROOT=str(self.slots)),
                                capture_output=True, text=True, timeout=60)
        self.assertEqual(result.returncode, 2)
        self.assertIn("cannot read", result.stderr)
        self.assertFalse(self.slots.exists(), "no slot was taken")


if __name__ == "__main__":
    unittest.main()
