"""Tests of parts that are added to a shared list while its run goes on (TL95): the letter, what the jobs make of it, and the whole
way from the sender to the results.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_mailbox.py

The jobs are list_world.py's. In RehearsalTests the sender is github_run.py's own, its pushes go to a real git repository in a
temporary folder, and the jobs read their mail there; GitHub is made up (GitHub), with the sender's clock.
"""
import contextlib
import datetime
import io
import itertools
import json
import os
import random
import subprocess
import sys
import tempfile
import threading
import types
import unittest
import unittest.mock
from pathlib import Path

import list_world
import remote_case
import github_run
import runner_list
import shared_list

MINUTE = 60
NAMES = [f"a{number:02}" for number in range(1, 40)]


def practice(name, takes=5, **more):
    """A part that takes `takes` minutes and may take one more."""
    return {"name": name, "kind": "practice", "minutes": int(takes) + 1, "request": {"seconds": int(takes * MINUTE)}, **more}


def letter(listed, run=7001):
    """The request file of a letter to `run` with the parts `listed`."""
    return json.dumps({"mail_to": str(run), "list": listed})


def be_quiet(case):
    """Keeps what the steps print from the output of the test `case`: it is of interest only on GitHub."""
    quiet = contextlib.redirect_stdout(io.StringIO())
    quiet.__enter__()
    case.addCleanup(quiet.__exit__, None, None, None)


class JobTests(unittest.TestCase):
    """What the jobs make of a letter."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.work = Path(folder.name)
        be_quiet(self)

    def order(self, world):
        """The parts in the order they were begun."""
        return [name for name, *_ in sorted(world.done, key=lambda each: each[2])]

    def test_only_an_unchanged_loose_ref_can_spare_the_poll_a_git_call(self):
        """A packed branch and a changed one must still ask Git for the current commit."""
        branch, tip = "refs/heads/TestBuild", "a" * 40
        reads = unittest.mock.Mock(return_value={branch: tip})
        hub = GitHub(types.SimpleNamespace(remote=self.work, pushed_refs=reads), jobs=1)
        hub.tip = tip
        hub.notice()
        reads.assert_called_once_with()
        ref = self.work / branch
        ref.parent.mkdir(parents=True)
        ref.write_text(tip + "\n")
        hub.notice()
        reads.assert_called_once_with()
        ref.write_text("b" * 40 + "\n")
        hub.notice()
        self.assertEqual(reads.call_count, 2)

    def test_an_added_part_is_done_by_its_importance_before_old_ones_that_nobody_has_begun(self):
        old = [practice(name) for name in NAMES[:4]]
        world = list_world.World(self.work, {"list": old})
        world.add(1)
        world.at(7 * MINUTE, lambda: world.push(letter([*old[:1], practice("new"), *old[1:]])))
        world.go()
        self.assertEqual(self.order(world), ["a01", "a02", "new", "a03", "a04"], "a02 had been begun when the letter came")
        self.assertEqual(world.results()["new"]["mail"], "")

    def test_a_letter_that_cannot_be_used_changes_nothing_and_the_results_say_why(self):
        old = [practice(name) for name in NAMES[:3]]
        new = practice("new")
        for text, why in (("{", "Expecting"), (None, "could not be fetched"), (letter([*old[:2], new]), "leaves out or changes a03"),
                          (letter([*old[:2], practice("a03", 9), new]), "leaves out or changes a03"),
                          (letter([*old, {**new, "kind": "sped"}]), "not one of"),
                          (letter([*old, {**new, "kind": []}]), "not one of"), (letter("abc"), "must hold"),
                          (letter([*old, {**new, "version": "--help"}]), "a commit's whole number"),
                          (letter([practice(name) for name in NAMES[:24]]), "at most 20 unfinished parts"), (letter([*old, new], run=7002), ""),
                          ('{"list": []}', "")):
            with self.subTest(text=text), tempfile.TemporaryDirectory() as folder:
                world = list_world.World(folder, {"list": old})
                job = world.add(1)
                world.at(2 * MINUTE, lambda: world.push(text))
                world.go()
                self.assertEqual(self.order(world), NAMES[:3])
                self.assertIs(job.ended, True)
                self.assertRegex(world.results()["a02"]["mail"], f"^mail not taken: .*{why}" if why else "^$")

    def test_a_mailed_part_with_a_mistyped_key_for_the_trial_is_done_like_any_other(self):
        old = [practice(name) for name in NAMES[:2]]
        world = list_world.World(self.work, {"list": old})
        world.add(1)
        world.at(2 * MINUTE, lambda: world.push(letter([{**practice("new"), "request": {"seconds": 1, "lost": "1"}}, *old])))
        world.go()
        self.assertEqual(self.order(world), ["a01", "new", "a02"])

    def test_after_mail_that_could_not_be_fetched_the_next_look_finds_it(self):
        old = [practice(name) for name in NAMES[:3]]
        world = list_world.World(self.work, {"list": old})
        world.add(1)
        world.at(2 * MINUTE, lambda: world.push(None))
        world.at(8 * MINUTE, lambda: world.push(letter([*old, practice("new")])))
        world.go()
        self.assertEqual(self.order(world), [*NAMES[:3], "new"])

    def test_a_job_that_expected_no_voiceover_part_puts_back_what_a_mailed_one_changed(self):
        old = [{"name": "speed", "kind": "speed"}, {"name": "mac", "kind": "mac-tests", "request": {"classes": ["OneTests"]}}]
        mailed = [{"name": name, "kind": "voiceover", "request": {"a_place": {}}} for name in ("sheets", "books")]
        world = list_world.World(self.work, {"list": old}, {"RUNNER_OS": "macOS", "RUNNER_ENVIRONMENT": "github-hosted"})
        world.outcome = lambda command: (60, 1 if command[0] == "pgrep" else 0)
        job = world.add(1)
        world.at(2 * MINUTE, lambda: world.push(letter([old[0], *mailed, old[1]])))
        world.go()
        self.assertEqual((self.order(world), job.ended), (["speed", "sheets", "books", "mac"], True))
        self.assertEqual({name: result["ready"] for name, result in world.results().items()}, dict.fromkeys(self.order(world), []))
        # Both databases are copied once, and put back after each part from the first of VoiceOver's on.
        words = [next((word for word in (".backup", ".restore", "run-on-runner.py") if word in " ".join(command)), None)
                 for _, command in world.commands]
        test, back = "run-on-runner.py", [".restore"] * 2
        self.assertEqual([word for word in words if word], [".backup"] * 2 + [test, *back, test, *back, test])

    def test_one_job_has_rounds_for_the_longest_list_though_it_came_in_many_letters(self):
        listed = [practice(name, 5) for name in NAMES[:shared_list.MOST_PARTS]]
        world = list_world.World(self.work, {"list": listed[:2]})
        world.add(1)
        for number in range(3, len(listed) + 1):
            world.at((number - 2) * 4 * MINUTE, lambda number=number: world.push(letter(listed[:number])))
        world.go()
        self.assertEqual(self.order(world), NAMES[:shared_list.MOST_PARTS])

    def test_a_job_that_has_done_parts_accepts_a_letter_with_more_than_twenty_parts_in_all(self):
        old = [practice(name, 2) for name in NAMES[:15]]
        more = [practice(f"b{number:02}", 2) for number in range(1, 11)]
        world = list_world.World(self.work, {"list": old})
        job = world.add(1)
        # After ~10 parts (~25 minutes), push a letter with 25 parts in all (15 unfinished <= 20).
        world.at(26 * MINUTE, lambda: world.push(letter([*old, *more])))
        world.go()
        done = [name for name, *_ in world.done]
        self.assertEqual(len(done), len(set(done)), "no finished part is done again")
        self.assertEqual(set(done), {entry["name"] for entry in [*old, *more]})
        self.assertIs(job.ended, True)
        self.assertEqual(world.results()["b01"]["mail"], "")

    def test_a_job_that_begins_under_a_letter_with_more_than_twenty_parts_skips_done_and_held_parts(self):
        old = [practice(name, 5) for name in NAMES[:15]]
        more = [practice(f"b{number:02}", 5) for number in range(1, 11)]
        world = list_world.World(self.work, {"list": old})
        job1 = world.add(1)
        # Job 1 finishes ~10 parts by 55m, then letter arrives with 25 parts (15 unfinished),
        # and job 2 starts at 57m while job 1 is holding a11 or a12.
        world.at(56 * MINUTE, lambda: world.push(letter([*old, *more])))
        job2 = world.add(2, starts=57 * MINUTE)
        world.go()
        done = [name for name, *_ in world.done]
        self.assertEqual(len(done), len(set(done)), "no part is done twice or lost from another job")
        self.assertEqual(set(done), {entry["name"] for entry in [*old, *more]})
        self.assertTrue(any(job == 2 for _, job, _, _ in world.done), "the late job helped with the letter's parts")
        self.assertEqual((job1.ended, job2.ended), (True, True))
        self.assertEqual({name: res["mail"] for name, res in world.results().items() if res["mail"]}, {})

    def test_in_many_chance_runs_with_letters_each_part_is_done_once_and_all_that_were_mailed_in_time(self):
        """60 runs of 1 to 5 jobs, in which every letter adds up to 4 parts at any places."""
        chance = random.Random(951)
        added = 0
        for number in range(60):
            fresh = iter(NAMES)
            listed = [practice(name, chance.choice((1, 3, 10, 20))) for name in itertools.islice(fresh, chance.randint(1, 6))]
            with self.subTest(run=number), tempfile.TemporaryDirectory() as folder:
                world, letters = list_world.World(folder, {"list": listed}), {}
                for job in range(1, chance.randint(1, 5) + 1):
                    world.add(job, starts=chance.choice((0, 0, chance.randint(1, 1200))))
                for when in sorted(chance.randint(1, 45 * MINUTE) for _ in range(3)):
                    for name in itertools.islice(fresh, chance.randint(1, 4)):
                        listed = [*listed]
                        listed.insert(chance.randint(0, len(listed)), practice(name, chance.choice((1, 3, 10))))
                    letters[when] = listed
                    world.at(when, lambda listed=listed: world.push(letter(listed)))
                world.go()
                done = [name for name, *_ in world.done]
                self.assertEqual(len(done), len(set(done)), "a part was done twice")
                # Whoever went on for a round after a letter came has seen to it that its parts were done.
                end = max(job.now for job in world.actors)
                for when, mailed in letters.items():
                    if when + 31 * MINUTE < end:
                        self.assertLessEqual({entry["name"] for entry in mailed}, set(done))
                self.assertTrue(all(job.ended for job in world.actors))
                added += len(done)
        self.assertGreater(added, 300)


class GitHub:
    """GitHub as the sender sees it, on the sender's pretend clock: runs that begin with a push, their jobs (list_world.World), and
    their artifacts."""

    def __init__(self, case, jobs, honours_skip=True):
        """The runs have `jobs` jobs each. Without `honours_skip` a push starts a run whatever its message says."""
        self.case, self.jobs, self.honours_skip = case, jobs, honours_skip
        self.runs, self.tip = [], None
        self.index, self.archives = {}, {}

    def stamp(self, seconds):
        """The time `seconds` as GitHub writes one."""
        return (datetime.datetime(2026, 12, 24) + datetime.timedelta(seconds=seconds)).strftime("%Y-%m-%dT%H:%M:%SZ")

    def notice(self):
        """Does what a push does, once the branch has another tip."""
        # The eleven-hour rehearsal polls over 4,000 times for four pushes. If the loose
        # ref still names the commit Git gave us, avoid another process. Leave every
        # change and other ref storage (packed refs or reftable) to Git.
        branch = "refs/heads/TestBuild"
        ref = self.case.remote / branch
        if self.tip and ref.is_file() and ref.read_text().strip() == self.tip:
            return
        tip = self.case.pushed_refs().get(branch)
        if tip == self.tip:
            return
        self.tip, case = tip, self.case
        text = case.git("show", f"{tip}:{github_run.REQUEST_PATH}", cwd=case.remote)
        message = case.git("log", "-1", "--format=%B", tip, cwd=case.remote) if self.honours_skip else "any"
        if self.runs and self.runs[-1].world.going():
            self.runs[-1].world.push(text, message)
            if self.runs[-1].world.cancelled:
                self.runs[-1].ended = case.now
        if "[skip ci]" in message:
            return
        number = 7001 + len(self.runs)
        world = list_world.World(case.folder / f"run-{number}", json.loads(text), number=number)
        world.folder.mkdir()
        # The plan stops at a request that it can't use, and then no job starts.
        with contextlib.suppress(ValueError):
            on_linux = shared_list.runner_for(shared_list.parts(world.request)) == shared_list.PRACTICE_RUNNER
            world.machine["RUNNER_OS"] = "Linux" if on_linux else "macOS"
            for job in range(1, self.jobs + 1):
                world.add(job, starts=case.now + 20)
        self.runs.append(types.SimpleNamespace(number=number, world=world, sha=tip, began=case.now, ended=None))

    def advance(self):
        """Lets the runs go on up to the present."""
        self.notice()
        for run in self.runs:
            run.world.go(until=self.case.now)
            if not run.world.going() and run.ended is None:
                run.ended = self.case.now

    def seen(self, run):
        """The run as `gh` shows it."""
        ended = "cancelled" if run.world.cancelled else "success" if run.world.actors and all(job.ended for job in run.world.actors) else "failure"
        return {"databaseId": run.number, "headSha": run.sha, "url": f"https://github.example/runs/{run.number}", "attempt": 1,
                "workflowName": "Test build", "event": "push", "status": "completed" if run.ended is not None else "in_progress",
                "conclusion": ended if run.ended is not None else "", "createdAt": self.stamp(run.began),
                "startedAt": self.stamp(run.began), "updatedAt": self.stamp(run.ended if run.ended is not None else self.case.now)}

    def artifact(self, run, name, files):
        """A part has a stable id and a ZIP of its own throughout a run. Only mark names are needed."""
        if not name.startswith("part-"):
            return {"name": name}
        key = (run.number, name)
        if key not in self.index:
            number = len(self.index) + 1
            self.archives[number] = remote_case.zip_bytes(files)
            self.index[key] = {"name": name, "id": number, "size_in_bytes": len(self.archives[number])}
        return self.index[key]

    def part_range(self, number, start, stop, *, retry_progress):
        """Serve one byte range without touching GitHub."""
        return self.archives[number][start:stop]

    def call(self, args, final=None):
        """Stands in for github_run.gh_call."""
        self.advance()
        args, words = list(args), " ".join(args)
        if args[:2] == ["run", "list"]:
            answer = [self.seen(run) for run in self.runs if "--commit" not in args or run.sha == args[args.index("--commit") + 1]]
        elif args[:2] == ["run", "view"]:
            answer = next(self.seen(run) for run in self.runs if str(run.number) == args[2])
        elif "/artifacts" in words:
            run = next(run for run in self.runs if f"/runs/{run.number}/" in words)
            visible = run.world.artifacts.seen("*", self.case.now)
            answer = {"artifacts": [self.artifact(run, name, files) for name, files in visible.items()]}
        else:
            answer = {"jobs": []}
        return types.SimpleNamespace(returncode=0, stdout=json.dumps(answer), stderr="")


class RehearsalTests(remote_case.RemoteTestCase):
    """The whole way: the sender, its pushes, the jobs, and the results."""

    def setUp(self):
        super().setUp()
        be_quiet(self)

    def github(self, jobs=1, **more):
        """Puts the made-up GitHub in place of `gh`."""
        self.hub = GitHub(self, jobs, **more)
        self.events = []
        self.patch_github(gh_call=self.hub.call, part_range=self.hub.part_range)

    def pause(self, seconds):
        """The sender's pauses: the time in which the runs go on, and in which others do what `events` holds, as (time, function)."""
        super().pause(seconds)
        while self.events and self.events[0][0] <= self.now:
            self.events.pop(0)[1]()
        self.hub.advance()

    def send(self, *listed, said=None):
        """Sends the list; returns the outcome. `said` gets what the sender says, each with its minute."""
        self.said = [] if said is None else said
        return github_run.run_list(self.repo, self.head, {"list": list(listed)}, self.folder / "results", "Test build: list",
                                   progress=lambda text: self.said.append((round(self.now / 60), text)))

    def add(self, *entries, **more):
        """Adds parts to the list as another process does."""
        return github_run.add_parts(self.repo, self.folder / "results", list(entries), **more)

    def minute(self, words):
        """The minute at which the sender said something with `words`."""
        return next(minute for minute, text in self.said if words in text)

    def pushes(self):
        """How many commits TestBuild has beyond the list's own version."""
        return int(self.git("rev-list", "--count", "--first-parent", f"{self.head}..refs/heads/TestBuild", cwd=self.remote))

    def test_results_come_while_the_run_goes_on(self):
        self.github()
        outcome = self.send(practice("short", 2), practice("long", 60))
        self.assertEqual((outcome["missing"], len(outcome["runs"])), ([], 1))
        self.assertLess(self.minute("short: PASSED"), 6)
        self.assertGreater(self.minute("long: PASSED"), 60)
        self.assertEqual([text for _, text in self.said if "PASSED" in text].count("short: PASSED in 2.0 minutes, on Mac 1, after nothing"), 1)

    def test_a_result_that_never_comes_does_not_stop_a_letter_or_the_other_results(self):
        """TL104: while the first download fails every time, a job must still get the letter and do its part."""
        self.github()
        folder = self.folder / "results"
        self.events = [(5 * MINUTE, lambda: self.assertTrue(self.add(practice("new", 1))))]

        def answer(number, start, stop, *, retry_progress):
            """Lose the connection to just the first artifact, even after the job ends."""
            if number == 1:
                raise github_run.RemoteFailure("download timed out")
            return self.hub.part_range(number, start, stop, retry_progress=retry_progress)

        self.patch_github(part_range=answer)
        with self.assertRaisesRegex(github_run.RemoteFailure, "download timed out"):
            self.send(practice("first", 1), practice("second", 7))
        self.assertEqual((len(self.hub.runs), self.pushes()), (1, 2), "one run, then a letter")
        self.assertEqual(sorted(shared_list.results(folder)), ["new", "second"])
        self.assertEqual(github_run.read_record(folder / github_run.PENDING_FILE)["mailed"], ["new"])
        self.assertGreater(sum("download timed out" in line for _, line in self.said), 1)
        self.assertLess(self.minute("mailed to the run: new"), self.minute("second: PASSED"))

    def test_parts_that_are_added_are_mailed_and_done_in_the_same_run_with_their_own_version(self):
        self.github(jobs=2)
        self.commit("later.txt")
        version = self.git("rev-parse", "HEAD")
        self.events = [(5 * MINUTE, lambda: self.assertTrue(self.add(practice("new", 1), version=version, before="a03"))),
                       (12 * MINUTE, lambda: self.assertTrue(self.add(practice("last", 1))))]
        outcome = self.send(*(practice(name, 9) for name in NAMES[:6]))
        self.assertEqual((outcome["missing"], len(outcome["runs"]), len(self.hub.runs)), ([], 1, 1))
        order = [name for name, *_ in sorted(self.hub.runs[0].world.done, key=lambda each: each[2])]
        self.assertEqual((sorted(order[:2]), order[2], order[-1]), (["a01", "a02"], "new", "last"))
        self.assertEqual((outcome["done"]["new"]["version"], outcome["done"]["last"]["version"]), (version, ""))
        # Two letters on top of the run's commit, which bring the version along; its files are fetched by its number.
        tip = self.pushed_refs()["refs/heads/TestBuild"]
        self.assertEqual(self.pushes(), 3)
        self.git("merge-base", "--is-ancestor", self.hub.runs[0].sha, tip, cwd=self.remote)
        self.git("merge-base", "--is-ancestor", version, tip, cwd=self.remote)
        commands = [" ".join(command) for _, command in self.hub.runs[0].world.commands]
        self.assertIn(f"git fetch --no-tags --depth=1 origin {version}", commands)
        self.assertIn("git restore --source=HEAD --staged --worktree -- Scripts", commands)

    def test_mail_that_comes_as_the_list_ends_is_done_by_an_ordinary_run(self):
        # The only job finds nothing more to do at about 5.6 minutes, and the sender sees the run's end at its next look.
        runs = {}
        for second in range(240, 345, 15):
            with self.subTest(second=second), tempfile.TemporaryDirectory() as folder:
                self.now, self.folder = 0.0, Path(folder)
                self.git("push", "-q", "--force", str(self.remote), f"{self.head}:refs/heads/TestBuild")
                self.github()
                self.hub.tip = self.head
                self.events = [(second, lambda: self.add(practice("new", 1)))]
                outcome = self.send(practice("a", 4))
                self.assertEqual((outcome["missing"], sorted(outcome["done"]), self.events), ([], ["a", "new"], []))
                self.assertFalse(any(run.world.cancelled for run in self.hub.runs))
                runs[second] = len(self.hub.runs)
        self.assertEqual(set(runs.values()), {1, 2}, f"both cases must have come up: {runs}")

    def test_a_part_that_needs_a_mac_waits_for_the_next_run_when_this_one_is_on_linux(self):
        self.github()
        seen_pending = []
        self.events = [
            (MINUTE, lambda: self.add({"name": "speed", "kind": "speed"}, before="b")),
            (11 * MINUTE, lambda: seen_pending.append(github_run.read_record(self.folder / "results" / github_run.PENDING_FILE))),
        ]
        outcome = self.send(practice("a", 4), practice("b", 4), practice("c", 6))
        self.assertEqual([(run.world.machine["RUNNER_OS"], [name for name, *_ in run.world.done]) for run in self.hub.runs],
                         [("Linux", ["a", "b", "c"]), ("macOS", ["speed"])])
        self.assertRegex(outcome["done"]["b"]["mail"], "^mail not taken: .* a Mac")
        self.assertTrue(any("mail refused by Mac 1 for speed:" in text and "a Mac" in text for _, text in self.said), self.said)
        self.assertEqual(seen_pending[0].get("mail_refused", {}).get("parts"), ["speed"])
        self.assertIn("a Mac", seen_pending[0].get("mail_refused", {}).get("reason", ""))

    def test_what_is_added_after_the_sender_has_ended_is_done_when_it_is_started_again(self):
        self.github()
        self.send(practice("a", 1))
        self.assertIs(self.add(practice("new", 1)), False, "whoever adds it must be told")
        outcome = self.send(practice("a", 1))
        self.assertEqual((sorted(outcome["done"]), [len(run.world.done) for run in self.hub.runs]), (["a", "new"], [1, 1]))

    def test_if_a_letter_starts_a_run_after_all_nothing_is_lost_and_no_more_is_mailed(self):
        self.github(honours_skip=False)
        self.events = [(5 * MINUTE, lambda: self.add(practice("new", 1), before="b")), (20 * MINUTE, lambda: self.add(practice("newer", 1)))]
        outcome = self.send(practice("a", 2), practice("b", 9), practice("c", 9))
        self.assertEqual((outcome["missing"], sorted(outcome["done"])), ([], ["a", "b", "c", "new", "newer"]))
        # The run, the letter's (whose plan refuses it), and two more: "newer" came too late for the third.
        self.assertEqual([len(run.world.done) for run in self.hub.runs], [2, 0, 3, 1])
        self.assertTrue(any("nothing more is mailed" in text for _, text in self.said))

    def test_a_sender_that_was_cut_off_goes_on_with_the_run_and_the_parts_that_were_added_meanwhile(self):
        self.github()

        def cut():
            """The sender's process ends."""
            raise KeyboardInterrupt

        listed = [practice(name, 9) for name in NAMES[:4]]
        self.events = [(15 * MINUTE, cut)]
        with self.assertRaises(KeyboardInterrupt):
            self.send(*listed)
        self.assertIs(self.add(practice("new", 1), before="a03"), False, "the run goes on, but nobody mails")
        outcome = self.send(*listed)
        self.assertEqual((outcome["missing"], len(outcome["done"]), len(self.hub.runs)), ([], 5, 1))
        self.assertEqual([name for name, *_ in self.hub.runs[0].world.done], ["a01", "a02", "new", "a03", "a04"])

    def test_a_list_has_one_sender_at_a_time_even_before_its_run_has_begun(self):
        # The sender waits in line, so there is no run yet, and what is added is no reason to start another sender.
        self.github()

        def second():
            """Somebody adds a part and starts the sender again."""
            self.assertIs(self.add(practice("new", 1)), False)
            let_in = unittest.mock.patch.object(github_run, "run_remotely", side_effect=AssertionError("a second sender was let in"))
            with let_in, self.assertRaisesRegex(github_run.RemoteFailure, "another sender is at work"):
                self.send(practice("a", 9), said=[])

        whole, once = github_run.wait_until_idle, iter([second])
        self.patch_github(wait_until_idle=lambda *args: (next(once, lambda: None)(), whole(*args)))
        outcome = self.send(practice("a", 9))
        self.assertEqual((sorted(outcome["done"]), [len(run.world.done) for run in self.hub.runs]), (["a", "new"], [2]))

    def test_a_letter_never_replaces_another_push(self):
        listed = [practice("a", 9), practice("b", 9)]
        first = github_run.commit_with_request(self.repo, self.head, {"list": listed}, "run")
        other = github_run.commit_with_request(self.repo, self.head, {"list": listed[:1]}, "somebody else's")

        def push(commit):
            """Somebody's push to TestBuild."""
            self.git("push", "-q", "--force", str(self.remote), f"{commit}:refs/heads/TestBuild")

        # It came before the mail looked at the branch, or between that look and the mail's own push.
        for early, why in ((True, "no longer belongs to this run"), (False, "the mail was not pushed")):
            with self.subTest(early=early):
                push(other if early else first)
                self.patch_github(check_remote=lambda cwd: push(other))
                with self.assertRaisesRegex(github_run.RemoteFailure, why):
                    github_run.mail(self.repo, 7001, first, [*listed, practice("new")], {}, "Test build: list")
                self.assertEqual(self.pushed_refs()["refs/heads/TestBuild"], other)

    def test_what_could_not_run_is_refused_before_it_is_added(self):
        self.github()
        self.events = [(MINUTE, lambda: (_ for _ in ()).throw(KeyboardInterrupt))]
        with self.assertRaises(KeyboardInterrupt):
            self.send(practice("a", 9))
        before = github_run.read_list(self.folder / "results")
        private = self.commit("build/notes.txt")
        for entries, more, why in (([practice("a")], {}, "the same name"), ([practice("b")], {"before": "z"}, "no part z"),
                                   ([practice(name) for name in NAMES[:20]], {}, "1 to 20 parts"),
                                   ([practice("b")], {"version": private}, "private paths"),
                                   ([practice("b")], {"version": "nowhere"}, "rev-parse failed"),
                                   ([{**practice("b"), "request": {"commit": private}}], {}, "private paths"),
                                   ([{"name": "b", "kind": "sped"}], {}, "not one of")):
            with self.subTest(why=why), self.assertRaisesRegex((github_run.RemoteFailure, ValueError), why):
                self.add(*entries, **more)
        self.assertEqual(github_run.read_list(self.folder / "results"), before)

    def test_a_full_list_raises_list_full_and_other_value_errors_do_not(self):
        folder = self.folder / "results"
        folder.mkdir()
        listed = [practice(name) for name in NAMES[:shared_list.MOST_PARTS]]
        github_run.write_list(folder, github_run.request_key(self.repo, self.head, {"list": listed}))
        with self.assertRaisesRegex(github_run.ListFull, "0 places are free"):
            self.add(practice("extra"))
        # A duplicate name or a batch larger than the list limit is not a transient full list.
        for bad, why in (([practice(NAMES[0])], "the same name"), ([practice(f"b{number:02}") for number in range(1, 22)], "1 to 20 parts")):
            with self.subTest(why=why), self.assertRaisesRegex(ValueError, why) as caught:
                self.add(*bad)
            self.assertNotIsInstance(caught.exception, github_run.ListFull)

    def test_a_version_with_other_workflow_files_than_mains_is_refused_in_the_first_list_too(self):
        self.github()
        self.head = self.commit(github_run.WORKFLOW_FILE, "as on main")
        self.git("update-ref", f"refs/remotes/{github_run.MAIN_REF}", self.head)
        version = self.commit(github_run.WORKFLOW_FILE, "changed")
        with self.assertRaisesRegex(github_run.RemoteFailure, "only workflow changes already on main"):
            self.send(practice("a", 1, version=version))
        self.assertEqual(self.pushed_refs(), {})

    def test_an_older_version_of_githubs_main_is_done_though_its_workflow_files_are_older_too(self):
        # Such as a published version of the app, which a VoiceOver part measures beside the new one.
        self.github()
        older = self.commit(github_run.WORKFLOW_FILE, "older")
        self.head = self.commit(github_run.WORKFLOW_FILE, "as on main")
        self.git("update-ref", f"refs/remotes/{github_run.MAIN_REF}", self.head)
        self.assertEqual(self.send(practice("a", 1, version=older))["missing"], [])

    def test_a_class_that_the_parts_version_does_not_have_is_refused_and_one_that_only_it_has_is_not(self):
        folder = self.folder / "results"
        folder.mkdir()
        listed = [{"name": "speed", "kind": "speed"}]
        github_run.write_list(folder, github_run.request_key(self.repo, self.head, {"list": listed}))
        version = self.commit("AppTests/OneTests.swift", "final class OneTests: XCTestCase {}")
        part = {"name": "mac", "kind": "mac-tests", "request": {"classes": ["OneTests"]}}
        self.deals("OneTests")
        with self.assertRaisesRegex(github_run.RemoteFailure, "no such test class: OneTests"):
            self.add(part)
        self.assertIs(self.add(part, version=version), False, "no run is there to mail it to")

    def test_a_part_that_would_run_no_test_is_refused_and_its_own_version_is_asked(self):
        folder = self.folder / "results"
        folder.mkdir()
        github_run.write_list(folder, github_run.request_key(self.repo, self.head, {"list": [{"name": "speed", "kind": "speed"}]}))
        version, asked = self.commit("new.txt"), []

        def dealt(cwd, source, parts):
            """The version has classes for every part, and what the list is done with only for the parts called "fine"."""
            asked.append((source, [part.name for part in parts]))
            return {part.name: ["OneTests"] if source == version or part.name == "fine" else [] for part in parts}

        self.patch_github(dealt=dealt)
        suite = {"name": "suite-3", "kind": "mac-tests", "request": {"full": True}, "slice": [3, 4]}
        fine, phone = {**suite, "name": "fine"}, {"name": "phone", "kind": "iphone-tests", "request": {"ios_ui": True}}
        why = "^suite-3 would run no test: piece 3 of 4 of its request has no class for mac-tests; phone would run no test: its request has no class for i"
        for refused in (lambda: self.add(fine, suite, phone), lambda: self.send(fine, suite, phone)):
            with self.assertRaisesRegex(github_run.RemoteFailure, why):
                refused()
        self.assertIs(self.add(suite, version=version), False)
        self.assertIs(self.add(fine), False)
        names = [name for _, name in asked]
        self.assertEqual(names, [["fine", "suite-3", "phone"]] * 2 + [["suite-3"], ["fine"]], "only the added parts are asked about, all at once")
        self.patch_github(dealt=lambda cwd, source, parts: {"phone": "no area named 'fone'"})
        with self.assertRaisesRegex(github_run.RemoteFailure, "^phone: no area named 'fone'"):
            self.add(phone)

    def bench(self, jobs):
        """Commits a stand-in for a VoiceOver bench that plans `jobs` Mac jobs for a request with "a_place"; returns the commit."""
        return self.commit("Scripts/agents/runner_voiceover_focus.py", f"""import types
REQUEST_KEY = "a_place"
def asked(request):
    return types.SimpleNamespace(jobs=lambda platform: {jobs}) if REQUEST_KEY in request else None""")

    def test_a_voiceover_part_is_judged_by_the_bench_of_its_own_version(self):
        self.commit("Scripts/agents/shared_list.py", (remote_case.AGENTS / "shared_list.py").read_text(encoding="utf-8"))
        one, two = self.bench(1), self.bench(2)
        folder = self.folder / "results"
        folder.mkdir()
        # The list's own commit has no bench at all, and the checkout's last one plans two jobs.
        github_run.write_list(folder, github_run.request_key(self.repo, self.head, {"list": [{"name": "speed", "kind": "speed"}]}))
        part = {"name": "sheets", "kind": "voiceover", "request": {"a_place": {}}}
        with self.assertRaisesRegex(github_run.RemoteFailure, "sheets: this commit has no VoiceOver bench"):
            self.add(part)
        with self.assertRaisesRegex(github_run.RemoteFailure, "sheets: .*slice"):
            self.add(part, version=two)
        with self.assertRaisesRegex(github_run.RemoteFailure, "sheets: .*slice"):
            self.send({**part, "version": two})
        # Parts of two benches go along from the one checkout.
        self.assertIs(self.add(part, version=one), False)
        self.assertIs(self.add({**part, "name": "books", "slice": [2, 2]}, version=two), False)
        self.assertEqual([entry["name"] for entry in github_run.read_list(folder)["request"]["list"]], ["speed", "sheets", "books"])
        # A part without a version is judged by the list's own commit.
        github_run.check_list(self.repo, one, {"list": [part]})
        with self.assertRaisesRegex(github_run.RemoteFailure, "slice"):
            github_run.check_list(self.repo, two, {"list": [part]})

    def test_two_who_add_at_once_both_get_their_parts_in(self):
        folder = self.folder / "results"
        folder.mkdir()
        github_run.write_list(folder, github_run.request_key(self.repo, self.head, {"list": [practice("a")]}))
        threads = [threading.Thread(target=self.add, args=(practice(name),)) for name in NAMES[:8]]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()
        self.assertEqual({entry["name"] for entry in github_run.read_list(folder)["request"]["list"]}, {"a", *NAMES[:8]})

    def test_parts_that_ended_in_an_earlier_run_do_not_count_against_the_twenty_part_limit(self):
        # 19 parts of 35 minutes: one job finishes 9 in the first run, so the second run is asked for 10.
        self.github(jobs=1)
        added = [practice(f"b{number:02}", 1) for number in range(1, 4)]
        too_many = [practice(f"c{number:02}", 1) for number in range(1, 9)]
        checked = []

        def during_second_run():
            """Adds 3 parts once the second run has begun, and checks that 8 more are refused with the free count."""
            self.assertEqual(len(self.hub.runs), 2)
            self.assertEqual(len(self.hub.runs[0].world.done), 9)
            self.assertTrue(self.add(*added, before="a11"))
            with self.assertRaisesRegex(ValueError, r"7 places are free \(13 held by a10, b01, b02, b03, a11, .*a19\)"):
                self.add(*too_many)
            checked.append("added")

        def after_mailed_part_ends():
            """A part that ended in this run frees its place for further parts."""
            done = shared_list.results(self.folder / "results")
            self.assertLessEqual({"a10", "b01", "b02", "b03"}, set(done))
            too_many_now = [practice(f"c{number:02}", 1) for number in range(1, 13)]
            with self.assertRaisesRegex(ValueError, r"11 places are free \(9 held by a11, .*a19\)"):
                self.add(*too_many_now)
            checked.append("freed")

        self.events = [(340 * MINUTE, during_second_run), (370 * MINUTE, after_mailed_part_ends)]
        outcome = self.send(*(practice(name, 35) for name in NAMES[:19]))
        self.assertEqual(checked, ["added", "freed"])
        self.assertEqual((outcome["missing"], len(outcome["done"])), ([], 22))
        self.assertEqual(set(outcome["done"]), {*NAMES[:19], "b01", "b02", "b03"})
        # The second run was asked for its 10 missing parts, and its letter held those 10 plus the 3 added, not the 9 done in run 1.
        self.assertEqual([entry["name"] for entry in self.hub.runs[1].world.request["list"]], NAMES[9:19])
        second_names = [entry["name"] for entry in json.loads(self.hub.runs[1].world.tip)["list"]]
        self.assertEqual(second_names, ["a10", "b01", "b02", "b03", *NAMES[10:19]])

    def test_a_single_run_can_be_mailed_more_than_twenty_parts_as_earlier_ones_finish(self):
        self.github(jobs=2)
        more = [practice(f"b{number:02}", 5) for number in range(1, 11)]
        checked = []

        def mail_more():
            """After 10 of 15 parts finish, adds 10 more to the same run and verifies 11 more are refused."""
            done = shared_list.results(self.folder / "results")
            self.assertGreaterEqual(len(done), 10)
            unfinished = 15 - len(done)
            self.assertTrue(self.add(*more))
            free = shared_list.MOST_PARTS - (unfinished + len(more))
            with self.assertRaisesRegex(ValueError, rf"{free} places are free"):
                self.add(*(practice(f"c{number:02}", 1) for number in range(1, free + 2)))
            checked.append("mailed")

        self.events = [(35 * MINUTE, mail_more)]
        outcome = self.send(*(practice(name, 5) for name in NAMES[:15]))
        self.assertEqual(checked, ["mailed"])
        self.assertEqual((outcome["missing"], len(outcome["runs"]), len(self.hub.runs)), ([], 1, 1))
        done = [name for name, *_ in self.hub.runs[0].world.done]
        self.assertEqual(len(done), len(set(done)), "no part is done twice")
        self.assertEqual(set(outcome["done"]), {*NAMES[:15], *(entry["name"] for entry in more)})
        self.assertEqual({name: res["mail"] for name, res in outcome["done"].items() if res["mail"]}, {})

    def test_parts_kept_for_the_next_run_are_not_mailed_and_run_in_the_next_run(self):
        """TL108: when most Macs have ended and keeping is faster, no letter is pushed and the next run takes the parts."""
        self.github(jobs=1)
        # Pretend GitHub shows 1 of 5 Macs still at work (started 130m ago, 40m to go on `busy`, 200m left of 330).
        hub_call = self.hub.call
        epoch = int(datetime.datetime(2026, 12, 24, tzinfo=datetime.timezone.utc).timestamp())

        def with_jobs(args, final=None):
            result = hub_call(args, final)
            if "/runs/7001/jobs" in " ".join(args):
                now_stamp = self.hub.stamp(self.now - 130 * MINUTE)
                jobs = [{"name": "tests / work through the list (job 1 of 5)", "id": 1, "status": "in_progress",
                         "conclusion": None, "started_at": now_stamp, "steps": [{}]}]
                jobs += [{"name": f"tests / work through the list (job {n} of 5)", "id": n, "status": "completed",
                          "conclusion": "success" if n < 5 else "cancelled", "steps": [{}] if n < 5 else []}
                         for n in range(2, 6)]
                return types.SimpleNamespace(returncode=0, stdout=json.dumps({"jobs": jobs}), stderr="")
            if "/runs/7001/artifacts" in " ".join(args):
                data = json.loads(result.stdout)
                for item in data.get("artifacts", []):
                    if item["name"].startswith("mark-claim-busy"):
                        item["created_at"] = self.hub.stamp(self.now - 20 * MINUTE)
                return types.SimpleNamespace(returncode=0, stdout=json.dumps(data), stderr="")
            return result

        self.patch_github(gh_call=with_jobs, WALL_TIME=lambda: epoch + self.now)
        # Keep the 12 parts short in pretend seconds so the rehearsal finishes quickly, with 40m budgets for the decision.
        twelve = [{"name": f"s{i:02}", "kind": "practice", "minutes": 40, "request": {"seconds": 60}} for i in range(1, 13)]
        busy = {"name": "busy", "kind": "practice", "minutes": 60, "request": {"seconds": 6 * MINUTE}}
        self.events = [(3 * MINUTE, lambda: self.assertIs(self.add(*twelve), True))]
        self.said = []
        outcome = github_run.run_list(
            self.repo, self.head, {"list_jobs": 5, "list": [busy]}, self.folder / "results", "Test build: list",
            progress=lambda text: self.said.append((round(self.now / 60), text)),
        )
        self.assertEqual((outcome["missing"], len(self.hub.runs)), ([], 2))
        self.assertEqual([name for name, *_ in self.hub.runs[0].world.done], ["busy"])
        self.assertEqual(sorted(name for name, *_ in self.hub.runs[1].world.done), [e["name"] for e in twelve])
        self.assertEqual([e["name"] for e in json.loads(self.hub.runs[0].world.tip)["list"]], ["busy"],
                         "no [skip ci] letter was pushed to run 1 for the kept parts")
        self.assertTrue(any("kept for the next run:" in text and "1 of 5 Macs at work" in text for _, text in self.said), self.said)

    def test_tl109_workflow_guard_refuses_tampered_letter_new_version_and_old_new_run(self):
        """TL109 security: letters cannot alter workflow files, bring an unpublished altered version, or start a new run."""
        old_main = self.commit(github_run.WORKFLOW_FILE, "old workflow")
        self.git("update-ref", f"refs/remotes/{github_run.MAIN_REF}", old_main)
        tip = github_run.commit_with_request(self.repo, old_main, {"list": [practice("a")]}, "run 1")
        self.git("push", "-q", "--force", str(self.remote), f"{tip}:refs/heads/TestBuild")
        # Move origin/main to a newer workflow, and create a rogue branch with a third workflow.
        new_main = self.commit(github_run.WORKFLOW_FILE, "new workflow")
        self.git("update-ref", f"refs/remotes/{github_run.MAIN_REF}", new_main)
        rogue = self.commit(github_run.WORKFLOW_FILE, "rogue workflow")

        # 1. A letter commit that changes a workflow file (matches neither tip nor origin/main) is refused.
        tampered = github_run.commit_with_request(self.repo, rogue, {"mail_to": "7001", "list": [practice("a")]}, "letter [skip ci]")
        with self.assertRaisesRegex(github_run.RemoteFailure, "only workflow changes already on main"):
            github_run.check_push(self.repo, tampered, also_allowed=(tip,))

        # 2. A letter naming a new version with changed workflow files not reachable from tip is refused.
        with self.assertRaisesRegex(github_run.RemoteFailure, "only workflow changes already on main"):
            github_run.mail(self.repo, 7001, tip, [practice("a"), practice("b", version=rogue)], {}, "letter")

        # 3. A new run starting from the old workflow commit is refused by check_push and by _send_until_done.
        old_run = github_run.commit_with_request(self.repo, old_main, {"list": [practice("a")]}, "new run")
        with self.assertRaisesRegex(github_run.RemoteFailure, "only workflow changes already on main"):
            github_run.check_push(self.repo, old_run)
        self.github()
        self.head = old_main
        outcome = self.send(practice("a", 1))
        self.assertEqual((outcome["missing"], len(self.hub.runs)), (["a"], 0))
        self.assertTrue(any("send the rest (a) as a new list from a version with main's workflow files" in text
                            for _, text in self.said), self.said)

    def test_tl109_letter_passes_after_main_changes_and_next_run_stops_with_instruction(self):
        """TL109: once origin/main's workflow changes mid-run, letters still go through, while a second run stops cleanly."""
        self.github(jobs=1)
        old_main = self.commit(github_run.WORKFLOW_FILE, "old workflow")
        old_part_ver = self.commit("old_part.txt", "before push")
        self.git("update-ref", f"refs/remotes/{github_run.MAIN_REF}", old_main)
        self.head = old_main

        def main_moves_and_adds():
            """Advance origin/main's workflow while run 1 is running, then add a part on the new main."""
            new_main = self.commit(github_run.WORKFLOW_FILE, "new workflow")
            self.git("update-ref", f"refs/remotes/{github_run.MAIN_REF}", new_main)
            self.assertTrue(self.add(practice("added", 1, version=new_main)))

        # First part uses old_part_ver (published on TestBuild by run 1); b (170m) keeps run 1 alive for the letter;
        # leftover (170m) cannot fit in run 1's remaining 330m budget, so the sender would try a second run for it.
        self.events = [(2 * MINUTE, main_moves_and_adds)]
        outcome = self.send(practice("a", 1, version=old_part_ver), practice("b", 170), practice("leftover", 170))
        self.assertEqual(len(self.hub.runs), 1, "run 1 finished the mailed part, and no second run was started")
        self.assertEqual(sorted(outcome["done"]), ["a", "added", "b"])
        self.assertEqual(outcome["missing"], ["leftover"])
        self.assertTrue(any("mailed to the run: added" in text for _, text in self.said), self.said)
        self.assertTrue(any("send the rest (leftover) as a new list from a version with main's workflow files" in text
                            for _, text in self.said), self.said)


class VersionTests(remote_case.RemoteTestCase):
    """The commands of the mail and of a part with its own version, run by a real git in a clone like a runner's."""

    def test_a_part_of_every_kind_begins_with_the_files_of_its_version(self):
        for kind in shared_list.KINDS:
            part = {"name": "a", "kind": kind, "version": "0" * 40, **({"request": {"x": 1}} if kind in shared_list.WITH_REQUEST else {})}
            with self.subTest(kind=kind):
                commands = runner_list.commands_of(shared_list.read_part(part), self.repo, self.folder, "REQUEST")
                self.assertEqual([command[1] for command in commands[:4]], ["fetch", "status", "restore", "diff"])
                self.assertIn("--source=" + "0" * 40, commands[2])

    def test_a_job_reads_the_letter_and_puts_a_version_in_place_and_away_again(self):
        self.commit("Scripts/tool.py", "old tool")
        self.commit("App/same.swift")
        self.commit("App/gone.swift")
        start = self.commit("App/main.swift", "old")
        first = github_run.commit_with_request(self.repo, start, {"list": [practice("a")]}, "run")
        self.git("push", "-q", str(self.remote), f"{first}:refs/heads/TestBuild")
        # GitHub gives out any commit by its number.
        self.git("config", "uploadpack.allowAnySHA1InWant", "true", cwd=self.remote)
        clone = self.folder / "clone"
        self.git("clone", "-q", "--depth=1", "--branch", "TestBuild", f"file://{self.remote}", str(clone))
        self.git("rm", "-q", "App/gone.swift")
        (self.repo / "App/main.swift").write_text("new\n")
        (self.repo / "Scripts/tool.py").write_text("new tool\n")
        self.commit(".github/other.yml", "new workflow")
        self.git("commit", "-q", "-am", "a later version")
        version = self.commit("App/more.swift")
        listed = [practice("b", 0, version=version), practice("a")]
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(github_run.mail(self.repo, 7001, first, listed, {}, "Test build: list"), ["b"])
            environment = {"LIST_JOB": "1", "GITHUB_RUN_ID": "7001", "RUNNER_OS": "Linux"}
            environment.update({name: str(self.folder / name) for name in ("GITHUB_OUTPUT", "GITHUB_ENV", "GITHUB_STEP_SUMMARY")})
            # As the VoiceOver bench does with the times of all files.
            os.utime(clone / "App/same.swift", (1, 1))
            job = runner_list.Job(clone, self.folder, environment, lambda: 0.0, runner_list.run_command)
            job.choose()
            self.assertEqual(([part.name for part in job.parts], job.state["mail"]), (["b", "a"], ""))
            out = self.folder / "out"
            out.mkdir()
            self.assertEqual(job.run_part(job.parts[0], out), "PASSED")
        files = {str(path.relative_to(clone)) for path in clone.rglob("*") if path.is_file() and ".git/" not in str(path)}
        self.assertLessEqual({"App/more.swift", "App/main.swift", "App/same.swift"}, files)
        self.assertFalse({"App/gone.swift", ".github/other.yml"} & files, "removed there, and never put in place")
        self.assertEqual((clone / "App/main.swift").read_text(), "new\n")
        self.assertEqual((clone / "App/same.swift").stat().st_mtime, 1, "a file that is the same isn't built again")
        self.assertIn("App/main.swift", (out / "part.log").read_text(), "the log says what the version has unlike the run's")
        # A part of the run's own version puts everything back, and it too leaves a file alone that is the same.
        os.utime(clone / "App/same.swift", (2, 2))
        for command in runner_list.commands_of(shared_list.read_part({"name": "c", "kind": "mac-tests", "request": {"classes": ["X"]}}),
                                               clone, out, "REQUEST"):
            if command[0] == "git":
                subprocess.run(command, cwd=clone, check=True, stdout=subprocess.DEVNULL)
        self.assertEqual((clone / "App/same.swift").stat().st_mtime, 2)
        self.assertEqual(((clone / "App/main.swift").read_text(), (clone / "App/gone.swift").exists(), (clone / "App/more.swift").exists()),
                         ("old\n", True, False))
        self.assertEqual((clone / "Scripts/tool.py").read_text(), "old tool\n")


if __name__ == "__main__":
    unittest.main()
