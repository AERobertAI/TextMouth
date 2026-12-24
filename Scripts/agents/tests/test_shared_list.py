"""Tests of the shared list of test parts (TL95): what a request may hold, and what several jobs make of it together.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_shared_list.py

The jobs are the workflow's own steps, carried out by list_world.py, in which nothing is run and no time passes.
"""
import contextlib
import io
import json
import random
import sys
import tempfile
import types
import unittest
from pathlib import Path
from unittest import mock

import list_world
import plan_shards
import runner_list
import shared_list

MINUTE = 60


def practice(name, takes=5, minutes=None):
    """A part that takes `takes` minutes, and says that it needs `minutes` (one more than it takes, unless given)."""
    return {"name": name, "kind": "practice", "minutes": minutes or int(takes) + 1, "request": {"seconds": takes * MINUTE}}


def names(count):
    """The names of `count` parts, in order: part-01's is "a01"."""
    return [f"a{number:02}" for number in range(1, count + 1)]


class RequestTests(unittest.TestCase):
    """What a request with a list may hold."""

    def refused(self, request, words):
        """Checks that `request` is refused for a reason with `words` in it."""
        with self.subTest(request=request), self.assertRaisesRegex(ValueError, words):
            shared_list.job_count(request, shared_list.parts(request))

    def test_a_request_without_a_list_has_no_parts_and_asks_for_a_mac(self):
        for request in ({}, {"classes": ["FooTests"], "shards": 3}, None, []):
            self.assertEqual(shared_list.parts(request), ())
        self.assertEqual(shared_list.runner_for(()), "xcode-27")

    def test_a_part_has_its_kinds_minutes_and_the_whole_request_unless_it_says_otherwise(self):
        request = {"list": [{"name": "speed", "kind": "speed"},
                            {"name": "phone-2", "kind": "iphone-tests", "minutes": 70, "request": {"ios_ui": True}, "slice": [2, 5]}]}
        self.assertEqual(shared_list.parts(request), (shared_list.Part("speed", "speed", shared_list.KINDS["speed"], {}, (1, 1)),
                                                      shared_list.Part("phone-2", "iphone-tests", 70, {"ios_ui": True}, (2, 5))))

    def test_a_mistyped_list_is_refused_with_the_reason(self):
        speed = {"name": "speed", "kind": "speed"}
        for entry, words in ((["speed"], "must be an object"), ({"kind": "speed"}, "with a name"), ({**speed, "name": "a/b"}, "no name"),
                             ({**speed, "name": "a--b"}, "no name"), ({**speed, "name": "x" * 41}, "no name"),
                             ({**speed, "kind": "sped"}, "not one of"), ({**speed, "minuets": 3}, "has no minuets"),
                             ({**speed, "minutes": 0}, "minutes must"), ({**speed, "minutes": True}, "minutes must"),
                             ({**speed, "minutes": shared_list.MOST_MINUTES + 1}, "minutes must"),
                             ({**speed, "request": {"classes": []}}, "takes no request"), ({"name": "a", "kind": "mac-tests"}, "needs"),
                             ({**speed, "slice": [3, 2]}, "slice must"), ({**speed, "slice": 2}, "slice must")):
            self.refused({"list": [entry]}, words)
        self.refused({"list": []}, "1 to 20 parts")
        self.refused({"list": [practice(name) for name in names(21)]}, "1 to 20 parts")
        self.refused({"list": [speed, speed]}, "same name")
        self.refused({"list": [speed], "classes": ["FooTests"]}, "runs nothing else")
        for jobs in (0, 6, "2", True):
            self.refused({"list": [speed], "list_jobs": jobs}, "list_jobs must")

    def test_a_list_asks_for_a_job_for_each_part_up_to_githubs_limit_unless_it_says_how_many(self):
        listed = shared_list.parts({"list": [practice(name) for name in names(9)]})
        self.assertEqual(shared_list.job_count({}, listed), 5)
        self.assertEqual(shared_list.job_count({}, listed[:2]), 2)
        self.assertEqual(shared_list.job_count({"list_jobs": 3}, listed), 3)

    def test_only_a_list_of_nothing_but_practice_runs_on_linux(self):
        self.assertEqual(shared_list.runner_for(shared_list.parts({"list": [practice("a")]})), "ubuntu-24.04")
        mixed = shared_list.parts({"list": [practice("a"), {"name": "speed", "kind": "speed"}]})
        self.assertEqual(shared_list.runner_for(mixed), "xcode-27")


class VoiceOverPartTests(unittest.TestCase):
    """The plan's look at the VoiceOver parts, whose bench is not in every commit."""

    def check(self, part, bench):
        """Has the plan check `part` in a commit whose bench is `bench` (None: it has none)."""
        with mock.patch.dict(sys.modules, {"runner_voiceover_focus": bench}):
            shared_list.check_voiceover(shared_list.parts({"list": [part]}))

    def bench(self, jobs):
        """A stand-in for the bench, for whose requests `jobs` Mac jobs are planned."""
        return types.SimpleNamespace(REQUEST_KEY="voiceover_focus",
                                     asked=lambda request: types.SimpleNamespace(jobs=lambda platform: jobs) if "voiceover_focus" in request else None)

    def test_a_voiceover_part_is_one_of_the_jobs_that_the_bench_would_have_had(self):
        part = {"name": "sheets", "kind": "voiceover", "request": {"voiceover_focus": {}}, "slice": [2, 4]}
        self.check(part, self.bench(4))
        with self.assertRaisesRegex(ValueError, "slice"):
            self.check(part, self.bench(3))
        with self.assertRaisesRegex(ValueError, "must hold voiceover_focus"):
            self.check({**part, "request": {"voiceover": {}}}, self.bench(4))
        with self.assertRaisesRegex(ValueError, "this commit has no VoiceOver bench"):
            self.check(part, None)


class PlanTests(unittest.TestCase):
    """What the plan prints for a request with a list."""

    def plan(self, request):
        """The plan's exit status, its output lines as a dictionary, and what it said."""
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "request.json"
            path.write_text(json.dumps(request))
            out, said = io.StringIO(), io.StringIO()
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(said), mock.patch.dict("os.environ"):
                plan_shards.os.environ.pop("GITHUB_STEP_SUMMARY", None)
                status = plan_shards.main([str(path)])
        return status, dict(line.split("=", 1) for line in out.getvalue().splitlines()), said.getvalue()

    def test_a_list_has_its_own_jobs_and_starts_none_of_the_others(self):
        status, lines, said = self.plan({"list_jobs": 2, "list": [{"name": "speed", "kind": "speed"}, practice("a"), practice("b")]})
        self.assertEqual(status, 0)
        self.assertEqual((lines["list"], lines["list_jobs"], lines["list_matrix"], lines["list_runner"]),
                         ("true", "2", '{"shard":[1,2]}', "xcode-27"))
        self.assertEqual((lines["ios"], lines["size"]), ("false", "false"))
        self.assertEqual(said, "This request works through a list of 3 parts in 2 jobs on xcode-27: speed, a, b.\n")

    def test_a_request_without_a_list_is_planned_as_before(self):
        status, lines, _ = self.plan({"classes": ["FooTests"], "shards": 2})
        self.assertEqual((status, lines["list"], lines["shards"], lines["ios"]), (0, "false", "2", "true"))

    def test_a_list_that_cannot_be_used_stops_at_the_plan(self):
        status, lines, said = self.plan({"list": [{"name": "speed", "kind": "sped"}]})
        self.assertEqual((status, lines), (2, {}))
        self.assertIn("plan_shards: speed: the kind is 'sped'", said)


class MarkTests(unittest.TestCase):
    """What a job makes of the marks it has downloaded."""

    def test_a_mark_that_cannot_be_read_holds_no_part_and_a_done_one_still_says_done(self):
        with tempfile.TemporaryDirectory() as name:
            folder = Path(name)
            for mark, text in (("mark-taken-a-1", '{"job": 2, "unt'), ("mark-taken-b-1", ""), ("mark-taken-c-1", "[]"), ("mark-done-d-1", "")):
                (folder / f"{mark}.json").write_text(text)
            marks = shared_list.read_marks(folder)
        listed = shared_list.parts({"list": [practice(part) for part in "dabc"]})
        self.assertEqual(shared_list.choose(listed, marks, now=0, minutes_left=300, attempt=1), (listed[1], 2))
        for part in "abc":
            self.assertEqual(shared_list.next_turn(part, marks, 0, 1), 2)
            self.assertIs(shared_list.has_part(part, 1, marks, job=1, attempt=1), True, "better twice than by nobody")

    def test_of_two_copies_of_a_mark_the_one_that_can_be_read_counts(self):
        # The download that finds one mark puts it elsewhere than the next, which finds more.
        for broken in ("mark-taken-a-1.json", "mark-taken-a-1/mark-taken-a-1.json"):
            with self.subTest(broken=broken), tempfile.TemporaryDirectory() as name:
                (Path(name) / "mark-taken-a-1").mkdir()
                for path in ("mark-taken-a-1.json", "mark-taken-a-1/mark-taken-a-1.json"):
                    (Path(name) / path).write_text("" if path == broken else '{"job": 2, "attempt": 1, "until": 60}')
                self.assertIsNone(shared_list.next_turn("a", shared_list.read_marks(name), 0, 1))


class SharedWorkTests(unittest.TestCase):
    """Several jobs at one list, by the workflow's own steps."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        # What the steps print is of interest only on GitHub.
        quiet = contextlib.redirect_stdout(io.StringIO())
        quiet.__enter__()
        self.addCleanup(quiet.__exit__, None, None, None)

    def world(self, *listed):
        """A run whose request has the parts `listed`."""
        return list_world.World(self.folder, {"list": list(listed)})

    def order(self, world, number=None):
        """The parts in the order they were begun, all of them or those of the job `number`."""
        return [name for name, job, began, _ in sorted(world.done, key=lambda each: each[2]) if number in (None, job)]

    def test_one_job_alone_does_everything_in_order_of_importance_and_ends_at_once(self):
        world = self.world(*map(practice, names(6)))
        job = world.add(1)
        world.go()
        self.assertEqual(self.order(world), names(6))
        self.assertEqual({name: result["verdict"] for name, result in world.results().items()}, dict.fromkeys(names(6), "PASSED"))
        self.assertIs(job.ended, True)
        self.assertLess(job.now, 6 * 5 * MINUTE + 3 * MINUTE, "nothing but the parts takes time")

    def test_each_result_says_what_ran_before_it_on_the_same_mac(self):
        world = self.world(*map(practice, names(3)))
        world.add(1)
        world.go()
        self.assertEqual([world.results()[name]["after"] for name in names(3)], [[], ["a01"], ["a01", "a02"]])

    def test_the_longest_list_fits_into_the_jobs_rounds(self):
        world = self.world(*map(practice, names(shared_list.MOST_PARTS)))
        world.add(1)
        world.go()
        self.assertEqual(self.order(world), names(shared_list.MOST_PARTS))

    def test_jobs_that_ask_in_the_same_second_get_different_parts_and_the_most_important_go_first(self):
        world = self.world(*map(practice, names(10)))
        jobs = [world.add(number) for number in (1, 2, 3)]
        world.go()
        self.assertEqual(sorted(self.order(world)), names(10), "each part once")
        self.assertEqual(sorted(self.order(world)[:3]), names(3))
        self.assertTrue(all(job.ended for job in jobs), "a race that is lost is no failure")
        self.assertEqual({result["verdict"] for result in world.results().values()}, {"PASSED"})
        self.assertLess(max(job.now for job in jobs), 4 * 5 * MINUTE + 5 * MINUTE, "three jobs take about a third of the time")

    def test_races_that_a_job_loses_never_keep_it_from_the_end_of_the_list(self):
        # Parts of a second or two, so that five jobs ask at once again and again.
        world = self.world(*(practice(name, 0.02) for name in names(shared_list.MOST_PARTS)))
        jobs = [world.add(number) for number in range(1, shared_list.MOST_JOBS + 1)]
        world.go()
        races = [sum(name.endswith(f"-job{job.number}") for name in world.artifacts.kept) for job in jobs]
        self.assertGreater(max(races), 4, "a job must have lost more races than there are rounds to spare")
        self.assertEqual(sorted(self.order(world)), names(shared_list.MOST_PARTS))
        self.assertEqual([job.ended for job in jobs], [True] * len(jobs))

    def test_a_job_that_gets_its_mac_late_helps_with_what_is_left_and_one_that_comes_too_late_ends_at_once(self):
        world = self.world(*map(practice, names(6)))
        world.add(1)
        world.add(2, starts=12 * MINUTE)
        late = world.add(3, starts=50 * MINUTE)
        world.go()
        self.assertEqual(sorted(self.order(world)), names(6))
        self.assertTrue(self.order(world, 2))
        self.assertEqual(self.order(world, 3), [])
        self.assertLess(late.now, 51 * MINUTE)
        self.assertIs(late.ended, True)

    def test_a_part_whose_mac_was_lost_is_taken_by_another_job_once_its_time_is_over(self):
        world = self.world(practice("important", 10), *(practice(name, 10) for name in names(6)))
        world.add(1, lost_at=5 * MINUTE)
        world.add(2, starts=1 * MINUTE)
        world.go()
        self.assertEqual(set(world.results()), {"important", *names(6)})
        self.assertEqual(world.results()["important"]["turn"], 2)
        begins = [began for name, job, began, _ in world.done if (name, job) == ("important", 2)]
        self.assertEqual(len(begins), 1)
        self.assertGreaterEqual(begins[0], (11 + shared_list.MARGIN_MINUTES) * MINUTE, "not before the lost Mac had had its time")

    def test_a_mac_lost_between_its_results_and_the_mark_that_they_are_there_costs_time_and_no_result(self):
        world = self.world(practice("a", 10), *(practice(name, 10) for name in names(4)))
        lost = world.add(1)
        world.add(2, starts=1 * MINUTE)
        whole = world.artifacts.upload

        def upload(name, *args):
            """The real one, after which the first job's Mac is gone once its first results are there."""
            if name == "part-a-1":
                lost.lost_at = 0
            return whole(name, *args)

        world.artifacts.upload = upload
        world.go()
        self.assertEqual(set(world.results()), {"a", *names(4)})
        self.assertEqual([job for name, job, _, _ in world.done if name == "a"], [1, 2], "the other job can't know that it was done")

    def test_a_clock_that_is_wrong_can_have_a_part_done_twice_and_never_by_nobody(self):
        for ahead in (-90 * MINUTE, -20 * MINUTE, 20 * MINUTE, 90 * MINUTE, 24 * 60 * MINUTE):
            with self.subTest(ahead=ahead), tempfile.TemporaryDirectory() as folder:
                world = list_world.World(folder, {"list": [practice(name, 10) for name in names(8)]})
                jobs = [world.add(1), world.add(2, ahead=ahead)]
                world.go()
                self.assertEqual(sorted(world.results()), names(8))
                self.assertTrue(all(job.ended for job in jobs))
                self.assertLessEqual(max(self.order(world).count(name) for name in names(8)), 2)

    def test_nobody_waits_for_a_part_whose_mac_was_lost_and_the_sender_sees_that_it_is_missing(self):
        world = self.world(practice("important", 60), practice("small"))
        world.add(1, lost_at=5 * MINUTE)
        other = world.add(2, starts=1 * MINUTE)
        world.go()
        self.assertEqual(set(world.results()), {"small"})
        self.assertLess(other.now, 8 * MINUTE)

    def test_a_practice_part_that_pretends_its_machine_was_lost_is_soon_taken_over_by_another_job(self):
        # The list of the trial on Linux: whoever loses the first part, somebody else still works when its mark runs out.
        lost = {"name": "lost", "kind": "practice", "minutes": 1, "request": {"seconds": 1, "lost": 1}}
        quick = [{"name": name, "kind": "practice", "request": {"seconds": 1}} for name in names(10)]
        for starts in ((0, 0, 0, 0, 0), (0, 5, 9, 20, 30), (0, 60, 60, 70, 70)):
            with self.subTest(starts=starts), tempfile.TemporaryDirectory() as folder:
                world = list_world.World(folder, {"list": [lost, practice("long-1", 1.5), practice("long-2", 1.5), *quick]})
                for number, start in enumerate(starts, 1):
                    world.add(number, starts=start)
                world.go()
                results = world.results()
                self.assertEqual(set(results), {"lost", "long-1", "long-2", *names(10)})
                turns = [(number, began) for name, number, began, _ in world.done if name == "lost"]
                self.assertEqual((len(turns), results["lost"]["turn"]), (2, 2))
                self.assertNotEqual(turns[0][0], turns[1][0])
                self.assertGreaterEqual(turns[1][1] - turns[0][1], 55)
                self.assertLess(max(job.now for job in world.actors), 5 * MINUTE)
                self.assertEqual([job.number for job in world.actors if not job.ended], [turns[0][0]], "only the job that lost it fails")

    def test_a_lost_mac_costs_only_the_part_it_was_at(self):
        world = self.world(*map(practice, names(5)))
        world.add(1, lost_at=17 * MINUTE)
        world.go()
        self.assertEqual(sorted(world.results()), names(3))

    def test_near_the_end_of_its_time_a_job_takes_what_still_fits_and_then_ends(self):
        # 330 minutes: 100, 100 and 100 leave no room for a fourth, but for the short one after it.
        world = self.world(*(practice(name, 99) for name in names(4)), practice("short", 10), practice("shorter", 20, minutes=25))
        job = world.add(1)
        world.go()
        self.assertEqual(self.order(world), ["a01", "a02", "a03", "short"])
        self.assertIs(job.ended, True, "a list that isn't finished is no failure of the job")
        self.assertLess(job.now, world.job["timeout-minutes"] * MINUTE)

    def test_parts_that_ask_for_the_most_minutes_are_done_even_after_races_that_are_lost(self):
        # The most minutes that a request may ask for: the plan refuses one more.
        most = next(minutes for minutes in range(shared_list.LIST_MINUTES, 0, -1) if self.allowed(minutes))
        world = self.world(*(practice(name, 5, minutes=most) for name in names(shared_list.MOST_JOBS)))
        for number in range(1, shared_list.MOST_JOBS + 1):
            world.add(number)
        world.go()
        self.assertEqual(sorted(world.results()), names(shared_list.MOST_JOBS))

    def allowed(self, minutes):
        """Whether a part may ask for so many `minutes`."""
        with contextlib.suppress(ValueError):
            return bool(shared_list.parts({"list": [practice("a", minutes=minutes)]}))
        return False

    def test_a_part_that_takes_too_long_is_stopped_and_the_next_goes_on(self):
        world = self.world(practice("endless", 500, minutes=30), practice("next"))
        job = world.add(1)
        world.go()
        self.assertEqual({name: result["verdict"] for name, result in world.results().items()}, {"endless": "STOPPED", "next": "PASSED"})
        self.assertIs(job.ended, False, "the job's page shows that a part didn't pass")
        self.assertLess(job.now, 40 * MINUTE)

    def test_a_part_that_cannot_be_taken_for_want_of_a_connection_is_done_all_the_same(self):
        for trouble in (list_world.NO_CONNECTION, list_world.BROKEN_OFF):
            with self.subTest(trouble=trouble), tempfile.TemporaryDirectory() as folder:
                world = list_world.World(folder, {"list": [practice("a"), practice("b")]})
                world.troubles["mark-taken-a-1"] = trouble
                world.add(1)
                world.go()
                self.assertEqual(self.order(world), ["a", "b"])
                self.assertEqual(set(world.results()), {"a", "b"})

    def test_when_a_parts_own_mark_can_never_be_uploaded_one_job_still_does_it_and_the_others_go_on(self):
        for starts in ((0, 0, 0), (0, 40, 90)):
            with self.subTest(starts=starts), tempfile.TemporaryDirectory() as folder:
                world = list_world.World(folder, {"list": [practice(name) for name in names(5)]})
                world.troubles["mark-taken-a01-1"] = list_world.BROKEN_OFF
                for number, start in enumerate(starts, 1):
                    world.add(number, starts=start)
                world.go()
                self.assertEqual(sorted(self.order(world)), names(5), "each part once")
                self.assertEqual(sorted(world.results()), names(5))

    def test_results_whose_upload_breaks_off_are_uploaded_again_in_the_next_round(self):
        for trouble in (list_world.NO_CONNECTION, list_world.BROKEN_OFF):
            with self.subTest(trouble=trouble), tempfile.TemporaryDirectory() as folder:
                world = list_world.World(folder, {"list": [practice("a"), practice("b")]})
                world.troubles["part-a-1"] = trouble
                job = world.add(1)
                world.go()
                self.assertEqual(self.order(world), ["a", "b"], "done once each")
                self.assertEqual(set(world.results()), {"a", "b"})
                self.assertIs(job.ended, True)

    def test_a_part_whose_results_never_came_up_is_not_called_done(self):
        world = self.world(practice("a"), practice("b"))
        world.troubles.update(dict.fromkeys(("part-a-1", "part-a-1-again", "part-a-2"), list_world.NO_CONNECTION))
        job = world.add(1)
        world.go()
        self.assertEqual(set(world.results()), {"b"})
        self.assertEqual(world.artifacts.seen("mark-done-*", float("inf")), ["mark-done-b-1"])
        self.assertEqual(self.order(world), ["a", "b"], "a job does no part twice")
        self.assertIs(job.ended, False, "a part passed, but nobody can see that")

    def test_a_part_that_nobody_was_told_is_done_is_not_done_again_by_the_same_job(self):
        world = self.world(*(practice(name, 30) for name in names(4)))
        world.troubles["mark-done-a01-1"] = list_world.NO_CONNECTION
        job = world.add(1)
        world.go()
        self.assertEqual(self.order(world), names(4))
        self.assertIs(job.ended, True)

    def test_a_run_started_again_does_only_what_is_missing_and_waits_for_no_job_of_the_attempt_before(self):
        world = self.world(*map(practice, names(4)))
        world.add(1, lost_at=8 * MINUTE)
        world.go()
        world.actors.clear()
        world.add(1, starts=9 * MINUTE, attempt=2)
        world.go()
        self.assertEqual(sorted(world.results()), names(4))
        self.assertEqual(self.order(world)[2:], ["a02", "a03", "a04"], "a01 was done, and a02 had only been begun")

    def test_a_part_that_breaks_the_script_off_costs_that_part_alone_and_the_job_fails(self):
        world = self.world(practice("a"), practice("broken"), practice("c"))
        whole = runner_list.Job.run_part

        def run_part(job, part, folder):
            """The real one, but for the part that breaks off."""
            if part.name == "broken":
                raise RuntimeError("no such thing")
            return whole(job, part, folder)

        with mock.patch.object(runner_list.Job, "run_part", run_part):
            job = world.add(1)
            world.go()
        self.assertEqual(set(world.results()), {"a", "c"})
        self.assertIs(job.ended, False)

    def test_a_job_whose_every_round_breaks_fails(self):
        world = self.world(practice("a"))
        with mock.patch.object(shared_list, "choose", side_effect=RuntimeError):
            job = world.add(1)
            world.go()
        self.assertIs(job.ended, False)

    def test_in_many_chance_runs_every_part_is_done_once_or_its_mac_was_lost(self):
        """100 runs of 1 to 5 jobs and 1 to 20 parts, with Macs that come late, Macs that are lost, and uploads in trouble."""
        chance = random.Random(95)
        retaken = 0
        for number in range(100):
            listed = [practice(name, chance.choice((1, 3, 10, 40, 90))) for name in names(chance.randint(1, 20))]
            with self.subTest(run=number), tempfile.TemporaryDirectory() as folder:
                world = list_world.World(folder, {"list": listed})
                if chance.random() < 0.3:
                    name = chance.choice(("mark-taken-{}-1", "part-{}-1")).format(chance.choice(listed)["name"])
                    world.troubles[name] = chance.choice((list_world.NO_CONNECTION, list_world.BROKEN_OFF))
                for job in range(1, chance.randint(1, 5) + 1):
                    starts = chance.choice((0, 0, 0, chance.randint(1, 1200)))
                    world.add(job, starts=starts, lost_at=starts + chance.randint(60, 20_000) if chance.random() < 0.3 else None)
                world.go()
                results, whole = world.results(), [job for job in world.actors if job.lost_at is None]
                # The parts that were run on Macs that weren't lost.
                ended = [name for name, number, _, _ in world.done if number in {job.number for job in whole}]
                self.assertEqual(len(ended), len(set(ended)), "a part was done twice by jobs that both had their Mac")
                begun_by_lost = {name for name, job, _, _ in world.done if name not in ended}
                if whole:
                    room = [part for part in listed if part["name"] not in results and part["name"] not in begun_by_lost]
                    for part in room:
                        self.assertTrue(all((shared_list.LIST_MINUTES - part["minutes"]) * MINUTE < job.now for job in whole),
                                        f"{part['name']} would still have fitted, and nobody did it")
                    self.assertTrue(all(job.ended for job in whole))
                retaken += any(result["turn"] > 1 for result in results.values())
        self.assertGreater(retaken, 2, "some runs must have had a part of a lost Mac done again")


if __name__ == "__main__":
    unittest.main()
