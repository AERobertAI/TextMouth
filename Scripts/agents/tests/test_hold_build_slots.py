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

    def start(self):
        """Starts the script in the background; returns its process, which a cleanup releases if the test does not."""
        env = dict(os.environ, BUILD_SLOT_ROOT=str(self.slots), HOLD_SLOTS_POLL_SECONDS="0.1")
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
