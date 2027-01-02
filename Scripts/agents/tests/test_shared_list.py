"""Tests of the shared list of test parts (TL95): what a request may hold, and what several jobs make of it together.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_shared_list.py

The jobs are the workflow's own steps, carried out by list_world.py, in which nothing is run and no time passes.
"""
import collections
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

    def test_the_candidate_list_tests_one_revision_and_includes_every_interface_piece(self):
        """A missing, duplicate or misdirected piece must never certify the candidate."""
        source = runner_list.ROOT / "Scripts/agents/release-candidate.json"
        parts = shared_list.parts(json.loads(source.read_text()))
        self.assertTrue(all(not part.version for part in parts), "the whole list must run the sender's commit")
        self.assertEqual([part.request for part in parts[:2]], [{"candidate": "mac"}, {"candidate": "unit"}])
        pieces = parts[2:]
        self.assertGreater(len(pieces), 0)
        self.assertTrue(all(part.request == {"candidate": "interface"} for part in pieces))
        self.assertEqual([part.slice for part in pieces], [(i + 1, len(pieces)) for i in range(len(pieces))])

    def test_a_unit_candidate_without_the_minutes_for_its_build_is_not_sent(self):
        """Its list can still be read, since one that is under way may hold such a part."""
        candidate = {"name": "units", "kind": "iphone-tests", "request": {"candidate": "unit"}}
        for minutes, fits in ((100, False), (149, False), (150, True), (240, True)):
            listed = shared_list.parts({"list": [{**candidate, "minutes": minutes}]})
            with self.subTest(minutes=minutes):
                if fits:
                    shared_list.check_unit_candidates(listed)
                else:
                    with self.assertRaisesRegex(ValueError, "units: a unit candidate needs 150 minutes or more"):
                        shared_list.check_unit_candidates(listed)

    def refused(self, request, words):
        """Checks that `request` is refused for a reason with `words` in it."""
        with self.subTest(request=request), self.assertRaisesRegex(ValueError, words):
            shared_list.job_count(request, shared_list.parts(request))

    def test_a_request_without_a_list_has_no_parts_and_asks_for_a_mac(self):
        for request in ({}, {"classes": ["FooTests"], "shards": 3}, None, []):
            self.assertEqual(shared_list.parts(request), ())
        self.assertEqual(shared_list.runner_for(()), "xcode-27")

    def test_the_candidate_cannot_select_the_wrong_bundle_or_omit_classes(self):
        """Do not let a misspelling, an extra class filter or half a unit run stand in for the candidate."""
        for kind, selection in (("mac-tests", "mac"), ("iphone-tests", "unit"), ("iphone-tests", "interface")):
            part = {"name": "release", "kind": kind, "request": {"candidate": selection}}
            self.assertEqual(shared_list.read_part(part).request, part["request"])
            for wrong in ("units", True, "mac" if kind == "iphone-tests" else "unit"):
                self.refused({"list": [{**part, "request": {"candidate": wrong}}]}, "candidate")
            self.refused({"list": [{**part, "request": {**part["request"], "classes": ["One"]}}]}, "candidate")
            if selection != "interface":
                self.refused({"list": [{**part, "slice": [1, 2]}]}, "candidate")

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
        # A run takes 2 to 100 rounds. With any other number it did each test once, and its pass looked like 150 of them (TL149).
        hunt = {"name": "hunt", "kind": "iphone-tests"}
        for rounds in (150, 1, 0, True, "50", None):
            self.refused({"list": [{**hunt, "request": {"ios_ui": True, "test_iterations": rounds}}]}, "test_iterations must be .* 2 to 100")
        self.assertEqual(shared_list.parts({"list": [{**hunt, "request": {"ios_ui": True, "test_iterations": 100}}]})[0].name, "hunt")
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

    def test_a_letter_may_hold_more_than_twenty_parts_in_all_when_at_most_twenty_are_unfinished(self):
        old = [practice(name) for name in names(15)]
        more = [practice(f"b{number:02}") for number in range(1, 11)]
        done = set(names(10))
        letter = {shared_list.MAIL_KEY: "7001", shared_list.LIST_KEY: [*old, *more]}
        # With 10 done, 15 of the 25 parts are unfinished: accepted.
        self.assertEqual(shared_list.from_letter(letter, 7001, old, done=done), [*old, *more])
        # A second letter on top of a known list that already holds 25 parts works too.
        third = [*old, *more, practice("c01")]
        self.assertEqual(shared_list.from_letter({shared_list.MAIL_KEY: "7001", shared_list.LIST_KEY: third}, 7001, [*old, *more], done=done),
                         third)
        # With 21 unfinished, refused.
        too_many = [*old, *[practice(f"b{number:02}") for number in range(1, 17)]]
        with self.assertRaisesRegex(ValueError, "at most 20 unfinished parts"):
            shared_list.from_letter({shared_list.MAIL_KEY: "7001", shared_list.LIST_KEY: too_many}, 7001, old, done=done)
        # Finished parts still cannot be left out of the letter.
        with self.assertRaisesRegex(ValueError, "leaves out or changes a01"):
            shared_list.from_letter({shared_list.MAIL_KEY: "7001", shared_list.LIST_KEY: [*old[1:], *more]}, 7001, old, done=done)


    def test_a_letter_that_ends_the_run_may_leave_parts_out_but_keeps_the_done_ones_and_changes_none(self):
        known = [practice(name) for name in names(4)]
        letter = {shared_list.MAIL_KEY: "7001", shared_list.END_KEY: True, shared_list.LIST_KEY: [known[1]]}
        # A done part stays: the job that did it may still have its results to send again.
        self.assertEqual(shared_list.from_letter(letter, 7001, known, done={"a01"}), known[:2])
        with self.assertRaisesRegex(ValueError, "leaves out or changes a02"):
            shared_list.from_letter({**letter, shared_list.LIST_KEY: [practice("a02", 9)]}, 7001, known)


class VoiceOverPartTests(unittest.TestCase):
    """The plan's look at the VoiceOver parts, whose bench is not in every commit."""

    def check(self, part, bench):
        """Has the plan check `part` in a commit whose bench is `bench` (None: it has none)."""
        with mock.patch.dict(sys.modules, {"runner_voiceover_focus": bench}):
            shared_list.check_voiceover(shared_list.parts({"list": [part]}))

    def bench(self, jobs):
        """A stand-in for the bench, for whose requests `jobs` Mac jobs are planned."""
        return types.SimpleNamespace(REQUEST_KEY="a_place",
                                     asked=lambda request: types.SimpleNamespace(jobs=lambda platform: jobs) if "a_place" in request else None)

    def test_a_voiceover_part_is_one_of_the_jobs_that_the_bench_would_have_had(self):
        part = {"name": "sheets", "kind": "voiceover", "request": {"a_place": {}}, "slice": [2, 4]}
        self.check(part, self.bench(4))
        with self.assertRaisesRegex(ValueError, "slice"):
            self.check(part, self.bench(3))
        with self.assertRaisesRegex(ValueError, "must hold a_place"):
            self.check({**part, "request": {"voiceover": {}}}, self.bench(4))
        with self.assertRaisesRegex(ValueError, "this commit has no VoiceOver bench"):
            self.check(part, None)

    def test_what_asks_for_the_bench_must_say_so_by_its_kind(self):
        # run-on-runner.py goes by the request, and what is put back after the part by the kind.
        part = {"name": "sheets", "kind": "mac-tests", "request": {shared_list.BENCH_KEY: {}}}
        for bench in (self.bench(1), None):
            with self.subTest(bench=bench), self.assertRaisesRegex(ValueError, "sheets: .* the kind voiceover"):
                self.check(part, bench)
        self.check({**part, "request": {"classes": ["OneTests"]}}, None)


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

    def test_a_part_with_a_version_is_not_held_against_the_bench_of_the_runs_own_commit(self):
        # A mailed part that is still open is in the next run's list too.
        part = {"name": "sheets", "kind": "voiceover", "request": {"a_place": {}}}
        for entry, status in ((part, 2), ({**part, "version": "0" * 40}, 0)):
            with self.subTest(entry=entry), mock.patch.dict(sys.modules, {"runner_voiceover_focus": None}):
                self.assertEqual(self.plan({"list": [{"name": "speed", "kind": "speed"}, entry]})[0], status)

    def test_a_request_without_a_list_is_planned_as_before(self):
        status, lines, _ = self.plan({"classes": ["FooTests"], "shards": 2})
        self.assertEqual((status, lines["list"], lines["shards"], lines["ios"]), (0, "false", "2", "true"))

    def test_a_list_that_cannot_be_used_stops_at_the_plan(self):
        status, lines, said = self.plan({"list": [{"name": "speed", "kind": "sped"}]})
        self.assertEqual((status, lines), (2, {}))
        self.assertIn("plan_shards: speed: the kind is 'sped'", said)


class MarkTests(unittest.TestCase):
    """What a job makes of the marks it has downloaded."""

    def marks(self, **files):
        """The marks of files with the names and texts `files`, in which __ stands for a dot and _ for a hyphen."""
        with tempfile.TemporaryDirectory() as folder:
            for name, text in files.items():
                (Path(folder) / f"{name.replace('__', '.').replace('_', '-')}.json").write_text(text)
            return shared_list.read_marks(folder)

    def test_a_claim_that_cannot_be_read_claims_nothing_and_a_done_mark_still_says_done(self):
        marks = self.marks(mark_claim_a__1__2__1__1='{"at": 5, "unt', mark_claim_b__1__2__1__1="", mark_claim_c__1__2__1__1="[]",
                           mark_done_d__1__2__1__1="")
        self.assertEqual(marks, (frozenset(), {"d"}))
        listed = shared_list.parts({"list": [practice(part) for part in "dabc"]})
        self.assertEqual(shared_list.choose(listed, marks, now=0, minutes_left=300, job=1, attempt=1), (listed[1], 1))

    def test_a_claim_is_found_beside_the_others_and_in_a_folder_of_its_own(self):
        # The download that finds one mark puts it elsewhere than the next, which finds more. A copy that broke off changes nothing.
        name = "mark-claim-a-1.1.2.1.3"
        for broken in (f"{name}.json", f"{name}/{name}.json", None):
            with self.subTest(broken=broken), tempfile.TemporaryDirectory() as folder:
                (Path(folder) / name).mkdir()
                for path in (f"{name}.json", f"{name}/{name}.json"):
                    (Path(folder) / path).write_text("" if path == broken else '{"at": 7, "until": 60}')
                claim = shared_list.Claim("a-1", turn=1, job=2, attempt=1, at=7, until=60)
                self.assertEqual(shared_list.read_marks(folder), ({claim}, frozenset()))

    def test_the_earliest_claim_has_the_part_and_of_two_at_the_same_time_the_lower_job(self):
        def claims(*given):
            """The marks with claims to the part a: each is (job, time)."""
            return shared_list.Marks(frozenset(shared_list.Claim("a", 1, job, 1, at, at + 60) for job, at in given), frozenset())

        for given, has in ((((3, 5.1), (1, 5.2), (2, 5.3)), 3), (((3, 5), (2, 5), (1, 6)), 2)):
            with self.subTest(given=given):
                self.assertEqual([job for job in (1, 2, 3) if shared_list.has_part("a", 1, claims(*given), job, 1)], [has])

    def test_a_job_can_claim_again_what_it_has_already_and_nobody_else_can_before_its_time_is_over(self):
        marks = shared_list.Marks(frozenset({shared_list.Claim("a", 1, 2, 1, 0, 60)}), frozenset())
        self.assertEqual([shared_list.next_turn("a", marks, 30, job, 1) for job in (1, 2)], [None, 1])
        self.assertEqual([shared_list.next_turn("a", marks, 60, job, 1) for job in (1, 2)], [2, 2])
        self.assertEqual(shared_list.next_turn("a", marks, 30, 2, 2), 2, "the run was started again")


class StandInTests(unittest.TestCase):
    """The stand-in for GitHub keeps artifacts as GitHub did in the first trial, which the claims must live with."""

    def test_two_jobs_can_use_a_name_and_one_job_only_once_and_a_download_shows_one_of_them(self):
        artifacts = list_world.Artifacts()
        with tempfile.TemporaryDirectory() as folder:
            file = Path(folder) / "mark.json"
            file.write_text("{}")
            self.assertEqual([artifacts.upload("mark", job, file, now=0) for job in (1, 2, 3, 1)], [True, True, True, False])
        self.assertEqual(artifacts.names(), ["mark"] * 3)
        self.assertEqual(list(artifacts.seen("mark*", float("inf"))), ["mark"])


class ResultsTests(unittest.TestCase):
    """What the sender reads from the results."""

    def test_a_legacy_download_is_not_a_result_until_its_rename(self):
        """A killed sender can leave part.json in run-N/tmp… even after the new sender has finished the same download."""
        with tempfile.TemporaryDirectory() as folder:
            run = Path(folder) / "run-1"
            scratch = run / "tmp12345678" / "part-tmp-test.1.1.1.1"
            scratch.mkdir(parents=True)
            verdict = {"name": "tmp-test", "verdict": shared_list.NO_SIMULATOR}
            (scratch / shared_list.PART_FILE).write_text(json.dumps(verdict))
            for base in (folder, run):
                self.assertEqual(shared_list.results(base), {})
                self.assertEqual(shared_list.no_simulator_retries(base), set())

            # A real part can itself start with 'tmp'. Only its published copy counts as an attempt.
            published = run / "tmp-test" / scratch.name
            published.mkdir(parents=True)
            (published / shared_list.PART_FILE).write_text(json.dumps(verdict))
            for base in (folder, run, published.parent, published):
                self.assertEqual(shared_list.results(base), {"tmp-test": verdict})
                self.assertEqual(shared_list.no_simulator_retries(base), {"tmp-test"})

    def test_a_verdict_inside_an_old_recording_does_not_change_the_result(self):
        """A complete older download has its recording beside the logs. Only its top-level verdict counts."""
        with tempfile.TemporaryDirectory() as folder:
            result = Path(folder) / "run-1" / "a" / "part-a.1.1.1.1"
            recording = result / "result.xcresult" / "Data"
            recording.mkdir(parents=True)
            (result / shared_list.PART_FILE).write_text('{"name":"a","verdict":"PASSED"}')
            (recording / shared_list.PART_FILE).write_text('{"name":"a","verdict":"FAILED"}')
            self.assertEqual(shared_list.results(folder)["a"]["verdict"], "PASSED")

    def test_two_copies_of_one_job_still_need_a_simulator_retry(self):
        """An older sender may have downloaded the same result once per recovery, each in its own folder."""
        with tempfile.TemporaryDirectory() as folder:
            verdict = {"name": "a", "verdict": shared_list.NO_SIMULATOR, "job": 1, "began": 100}
            for run in ("run-1", "run-2"):
                result = Path(folder) / run / "a" / "part-a.1.1.1.1"
                result.mkdir(parents=True)
                (result / shared_list.PART_FILE).write_text(json.dumps(verdict))
            self.assertEqual(shared_list.no_simulator_retries(folder), {"a"})
            # Another run can use the same artifact name, but the job began at a different time.
            (result / shared_list.PART_FILE).write_text(json.dumps({**verdict, "began": 200}))
            self.assertEqual(shared_list.no_simulator_retries(folder), set())

    def test_of_a_part_that_two_jobs_did_a_failure_is_never_hidden_and_else_the_first_counts(self):
        for verdicts, job in ((("PASSED", "PASSED"), 1), (("PASSED", "FAILED"), 2), (("STOPPED", "PASSED"), 1), (("FAILED", "STOPPED"), 1)):
            with self.subTest(verdicts=verdicts), tempfile.TemporaryDirectory() as folder:
                for number, verdict in enumerate(verdicts, 1):
                    results = Path(folder) / f"part-a.1.{number}.1.1"
                    results.mkdir()
                    (results / shared_list.PART_FILE).write_text(json.dumps({"name": "a", "verdict": verdict, "job": number}))
                self.assertEqual(shared_list.results(folder)["a"]["job"], job)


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
        self.assertLess(job.now, 6 * 5 * MINUTE + 6 * MINUTE, "a round takes less than a minute besides its part")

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
        races = [len(world.artifacts.names(f"mark-claim-*.{job.number}.1.*")) - len(self.order(world, job.number)) for job in jobs]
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
            if name.startswith("part-a.1.1."):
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

    def test_the_trials_list_has_jobs_ask_at_once_for_most_parts_and_a_lost_machines_part_taken_over(self):
        # The list of the second trial on Linux: parts as long as a lost race takes, so that jobs that began together ask together
        # again and again. Whoever loses the first part, somebody else still works when its claim runs out.
        lost = {"name": "lost", "kind": "practice", "minutes": 1, "request": {"seconds": 1, "lost": 1}}
        same = [f"same-{number:02}" for number in range(1, 11)]
        listed = [lost, *(practice(name, 28 / 60, 2) for name in same), practice("long-1", 1.5, 4), practice("long-2", 1.5, 4)]
        for starts, contested in (((0, 0, 0, 0, 0), 13), ((0, 1, 2, 2, 3), 13), ((0, 5, 9, 20, 30), 2), ((0, 60, 60, 70, 70), 11)):
            with self.subTest(starts=starts), tempfile.TemporaryDirectory() as folder:
                world = list_world.World(folder, {"list": listed})
                for number, start in enumerate(starts, 1):
                    world.add(number, starts=start)
                world.go()
                claimed = collections.Counter(name.split(".")[0] for name in world.artifacts.names("mark-claim-*"))
                self.assertGreaterEqual(sum(count > 1 for count in claimed.values()), contested)
                self.assertEqual(sorted(self.order(world)), sorted(["lost", "lost", "long-1", "long-2", *same]))
                results = world.results()
                self.assertEqual(set(results), {part["name"] for part in listed})
                turns = [(number, began) for name, number, began, _ in world.done if name == "lost"]
                self.assertEqual((len(turns), results["lost"]["turn"]), (2, 2))
                self.assertNotEqual(turns[0][0], turns[1][0])
                self.assertGreaterEqual(turns[1][1] - turns[0][1], 55)
                self.assertLess(max(job.now for job in world.actors), 10 * MINUTE)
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

    def test_a_claim_that_does_not_come_up_is_made_again_or_another_job_does_the_part(self):
        for trouble in (list_world.NO_CONNECTION, list_world.BROKEN_OFF):
            for starts in ((0,), (0, 0, 0), (0, 40, 90)):
                with self.subTest(trouble=trouble, starts=starts), tempfile.TemporaryDirectory() as folder:
                    world = list_world.World(folder, {"list": [practice(name) for name in names(5)]})
                    world.troubles["mark-claim-a01.*"] = trouble
                    jobs = [world.add(number, starts=start) for number, start in enumerate(starts, 1)]
                    world.go()
                    self.assertEqual(sorted(self.order(world)), names(5), "each part once")
                    self.assertEqual(sorted(world.results()), names(5))
                    self.assertEqual([job.ended for job in jobs], [True] * len(jobs))

    def test_a_job_that_could_not_look_after_its_claim_still_does_the_part(self):
        world = self.world(practice("a"), practice("b"))
        whole, calls = world.artifacts.download, []

        def download(*args):
            """The real one, but for the second call: the first look after a claim."""
            calls.append(args)
            if len(calls) != 2:
                whole(*args)

        world.artifacts.download = download
        world.add(1)
        world.go()
        self.assertEqual(self.order(world), ["a", "b"])

    def test_a_claim_that_its_own_job_sees_last_does_not_leave_the_part_to_nobody(self):
        # The answer to the first job's upload is lost, and the claim appears after that job has looked twice. The second job has
        # claimed the part meanwhile, and sees the earlier claim when it looks.
        for appears in range(20, 45):
            with self.subTest(appears=appears), tempfile.TemporaryDirectory() as folder:
                world = list_world.World(folder, {"list": [practice("a", 10)]})
                whole = world.artifacts.upload

                def upload(name, job, path, now, trouble=None):
                    """The real one, but the first job's first claim takes `appears` seconds, for which its step doesn't wait."""
                    return whole(name, job, path, now, appears if name == "mark-claim-a.1.1.1.1" else trouble)

                world.artifacts.upload = upload
                for number, start in ((1, 0), (2, 8)):
                    world.add(number, starts=start)
                world.go()
                self.assertEqual(set(world.results()), {"a"})

    def test_a_claim_that_comes_up_too_late_costs_its_part_once_more_and_mixes_no_results(self):
        # The second job reads the clock before the first and its claim takes a minute, so that the first has looked and begun.
        world = self.world(*(practice(name, 10) for name in names(6)))
        world.troubles["mark-claim-a01.1.2.*"] = 60
        jobs = [world.add(1, starts=1), world.add(2)]
        world.go()
        self.assertEqual(sorted(self.order(world)), ["a01", *names(6)])
        self.assertEqual(len(world.artifacts.names("part-a01.*")), 2, "each job's results are there")
        self.assertEqual(sorted(world.results()), names(6))
        self.assertEqual([job.ended for job in jobs], [True, True])

    def test_a_late_claim_that_is_not_the_earliest_costs_nothing(self):
        world = self.world(*(practice(name, 10) for name in names(6)))
        world.troubles["mark-claim-a01.1.2.*"] = 60
        for number, start in ((1, 0), (2, 1)):
            world.add(number, starts=start)
        world.go()
        self.assertEqual(sorted(self.order(world)), names(6))

    def test_five_jobs_whose_clocks_differ_and_that_ask_at_once_again_and_again_do_each_part_once(self):
        for clocks in ((0, 0, 0, 0, 0), (0, -7, 3, 12, -20), (90, -90, 0, 45, -45)):
            with self.subTest(clocks=clocks), tempfile.TemporaryDirectory() as folder:
                world = list_world.World(folder, {"list": [practice(name, 0.5) for name in names(10)]})
                for number, ahead in enumerate(clocks, 1):
                    world.add(number, ahead=ahead)
                world.go()
                claimed = collections.Counter(name.split(".")[0] for name in world.artifacts.names("mark-claim-*"))
                self.assertGreater(sum(count > 1 for count in claimed.values()), 3, "several races must have been run")
                self.assertEqual(sorted(self.order(world)), names(10))

    def test_results_whose_upload_breaks_off_are_uploaded_again_before_the_next_part(self):
        for trouble in (list_world.NO_CONNECTION, list_world.BROKEN_OFF):
            with self.subTest(trouble=trouble), tempfile.TemporaryDirectory() as folder:
                world = list_world.World(folder, {"list": [practice("a"), practice("b")]})
                world.troubles["part-a.*"] = trouble
                job = world.add(1)
                world.go()
                self.assertEqual(self.order(world), ["a", "b"], "done once each")
                self.assertEqual([name.split(".")[0] for name in world.artifacts.names("mark-done-*")], ["mark-done-a", "mark-done-b"])
                self.assertEqual(set(world.results()), {"a", "b"})
                self.assertIs(job.ended, True)

    def test_a_done_mark_that_is_seen_a_little_late_costs_no_round_of_its_own(self):
        # As in run 51651718238: the next round's download began before the list of artifacts had the mark. A job that sent the results
        # again each time would have no rounds left for the longest list.
        listed = names(shared_list.MOST_PARTS)
        world = self.world(*map(practice, listed))
        world.artifacts.lag = 2
        job = world.add(1)
        world.go()
        self.assertEqual((self.order(world), job.ended), (listed, True))
        # Only the last part has no other after it whose claim gives the mark time.
        sent = [name.split(".")[0].removeprefix("part-") for name in world.artifacts.names("part-*")]
        self.assertEqual(sent, [*listed, listed[-1]])

    def test_a_part_whose_results_never_came_up_is_not_called_done(self):
        world = self.world(practice("a"), practice("b"))
        # Both times that they are sent: in the job's first round and in its third. In the second it looks for the mark once more.
        world.troubles.update(dict.fromkeys(("part-a.*.1", "part-a.*.3"), list_world.NO_CONNECTION))
        job = world.add(1)
        world.go()
        self.assertEqual(set(world.results()), {"b"})
        self.assertEqual([name.split(".")[0] for name in world.artifacts.names("mark-done-*")], ["mark-done-b"])
        self.assertEqual(self.order(world), ["a", "b"], "a job does no part twice")
        self.assertIs(job.ended, False, "a part passed, but nobody can see that")

    def test_a_part_that_nobody_was_told_is_done_is_not_done_again_by_the_same_job(self):
        world = self.world(*(practice(name, 30) for name in names(4)))
        world.troubles["mark-done-a01.*"] = list_world.NO_CONNECTION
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
                    name = chance.choice(("mark-claim-{}.*", "part-{}.*")).format(chance.choice(listed)["name"])
                    world.troubles[name] = chance.choice((list_world.NO_CONNECTION, list_world.BROKEN_OFF))
                else:
                    # Not both: a job whose last results needed two uploads, and whose second mark is late, fails though all is there.
                    world.artifacts.lag = chance.choice((0, 2))
                for job in range(1, chance.randint(1, 5) + 1):
                    starts = chance.choice((0, 0, 0, chance.randint(1, 1200)))
                    world.add(job, starts=starts, lost_at=starts + chance.randint(60, 20_000) if chance.random() < 0.3 else None)
                world.go()
                results, whole = world.results(), [job for job in world.actors if job.lost_at is None]
                # The parts that were run on Macs that weren't lost.
                ended = [name for name, number, _, _ in world.done if number in {job.number for job in whole}]
                self.assertEqual(len(ended), len(set(ended)), "a part was done twice by jobs that both had their Mac")
                # What a lost Mac had claimed, whether or not it had begun, is kept for it until its time is over.
                lost = [job.number for job in world.actors if job not in whole]
                kept = {part["name"] for part in listed for job in lost if world.artifacts.names(f"mark-claim-{part['name']}.*.{job}.1.*")}
                if whole:
                    room = [part for part in listed if part["name"] not in results and part["name"] not in kept]
                    for part in room:
                        self.assertTrue(all((shared_list.LIST_MINUTES - part["minutes"]) * MINUTE < job.now for job in whole),
                                        f"{part['name']} would still have fitted, and nobody did it")
                    self.assertTrue(all(job.ended for job in whole))
                retaken += any(result["turn"] > 1 for result in results.values())
        self.assertGreater(retaken, 2, "some runs must have had a part of a lost Mac done again")


if __name__ == "__main__":
    unittest.main()
