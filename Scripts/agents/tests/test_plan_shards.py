"""Tests of plan_shards.py: how the workflow learns how many parallel jobs a request wants.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests
"""
import contextlib
import io
import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

from remote_case import RemoteTestCase  # noqa: F401  (puts the scripts' folder on the path)
import ios_ui_tests  # noqa: E402
import plan_shards  # noqa: E402
import shard  # noqa: E402


class PlanShardsTests(unittest.TestCase):
    """The two output lines for a request file."""

    def plan(self, request):
        """Runs main() on a request file holding `request`; returns (status, the lines it printed)."""
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "request.json"
            path.write_text(request if isinstance(request, str) else json.dumps(request))
            out = io.StringIO()
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
                status = plan_shards.main([str(path)])
        return status, out.getvalue().splitlines()

    def counting_ios_as(self, total_seconds):
        """A patch that counts the iPhone classes a request asks for as `total_seconds` in all, spread evenly, so a plan rests
        on the figure a test names rather than on the tree's measured times (ios-class-times.json), which every branch that
        adds an iPhone test moves."""
        spread = lambda classes, *args, **kwargs: {name: total_seconds / max(1, len(classes)) for name in classes}  # noqa: E731
        return mock.patch.object(ios_ui_tests, "estimated_seconds", spread)

    def test_a_request_for_three_shards_gives_three_in_the_matrix(self):
        # 856 seconds of iPhone tests are two jobs, which leave the Mac its three of the five macOS slots.
        with self.counting_ios_as(856):
            status, lines = self.plan({"areas": ["all"], "shards": 3})
        self.assertEqual(status, 0)
        self.assertEqual(lines[:2], ["shards=3", 'matrix={"shard":[1,2,3]}'])

    def test_the_matrix_line_is_json_the_workflow_can_expand(self):
        _, lines = self.plan({"shards": 2})
        self.assertEqual(json.loads(lines[1].split("=", 1)[1]), {"shard": [1, 2]})

    def test_no_shards_key_means_one_job(self):
        self.assertEqual(self.plan({"areas": ["stats"]})[1][0], "shards=1")

    def test_a_request_cannot_ask_for_more_than_the_most_or_fewer_than_one(self):
        self.assertEqual(self.plan({"shards": 99})[1][0], f"shards={shard.MAX_SHARDS}")
        self.assertEqual(self.plan({"shards": 0})[1][0], "shards=1")
        self.assertEqual(self.plan({"shards": -4})[1][0], "shards=1")

    def test_a_value_that_is_not_a_number_means_one_job(self):
        for odd in ("many", None, [3], {"n": 3}):
            with self.subTest(odd=odd):
                self.assertEqual(self.plan({"shards": odd})[1][0], "shards=1")

    def test_a_request_that_is_not_an_object_means_one_job(self):
        self.assertEqual(self.plan([1, 2, 3])[1][0], "shards=1")

    def test_a_request_that_cannot_be_read_is_an_error_and_prints_nothing_to_the_output_file(self):
        status, lines = self.plan("{not json")
        self.assertEqual((status, lines), (2, []))

    def test_a_missing_file_is_an_error(self):
        with contextlib.redirect_stderr(io.StringIO()):
            self.assertEqual(plan_shards.main(["/nonexistent/request.json"]), 2)

    def output(self, request):
        """The plan's lines as {name: value}."""
        return dict(line.split("=", 1) for line in self.plan(request)[1])

    def test_the_request_is_passed_on_as_one_line_that_reads_back_the_same(self):
        request = {"areas": ["all"], "classes": ["A\nB", "Café"], "shards": 2, "full": True}
        lines = self.plan(request)[1]
        self.assertEqual(len([l for l in lines if l.startswith("request=")]), 1)
        self.assertEqual(len(lines), 7, "one output line each: no raw newline may split the request")
        self.assertEqual(json.loads(self.output(request)["request"]), request)

    def test_the_iphone_build_is_on_unless_the_request_turns_it_off(self):
        self.assertEqual(self.output({})["ios"], "true")
        self.assertEqual(self.output({"ios": False})["ios"], "false")
        self.assertEqual(self.output({"ios": True})["ios"], "true")
        self.assertEqual(self.output({"ios": "no"})["ios"], "true", "only a real false turns it off")

    def test_the_build_is_cached_unless_the_request_asks_for_a_cold_one(self):
        self.assertEqual(self.output({})["cold"], "false")
        self.assertEqual(self.output({"cold": True})["cold"], "true")
        self.assertEqual(self.output({"cold": "yes"})["cold"], "false", "only a real true makes it cold")

    def test_a_full_suite_asks_for_several_iphone_jobs_and_a_request_without_iphone_tests_for_one(self):
        full = self.output({"areas": ["all"], "full": True, "shards": 4})
        self.assertGreater(int(full["ios_shards"]), 1, "the interface tests are the longest path of a full suite")
        self.assertEqual(json.loads(full["ios_matrix"]), {"shard": list(range(1, int(full["ios_shards"]) + 1))})
        self.assertEqual(self.output({"classes": ["ChatterTests"]})["ios_shards"], "1")
        self.assertEqual(self.output({"full": True, "ios": False})["ios_shards"], "1")

    def test_a_request_may_say_how_many_iphone_jobs_within_the_most(self):
        self.assertEqual(self.output({"ios_shards": 2})["ios_shards"], "2")
        # With one Mac shard there is room for a fourth; with more Mac shards, and no interface tests asked, the most is 3.
        self.assertEqual(self.output({"ios_shards": 99})["ios_shards"], str(ios_ui_tests.MAX_SHARDS_WITH_ROOM))
        self.assertEqual(self.output({"ios_shards": 99, "shards": 2})["ios_shards"], str(ios_ui_tests.MAX_SHARDS))
        self.assertEqual(self.output({"ios_shards": 0})["ios_shards"], "1")
        for odd in (True, "2", None, 1.5):
            with self.subTest(odd=odd):
                self.assertEqual(self.output({"full": True, "ios_shards": odd})["ios_shards"],
                                 self.output({"full": True})["ios_shards"], "an odd value is the planned count")

    def test_the_mac_shards_and_the_iphone_jobs_never_exceed_the_five_macos_jobs_a_free_account_runs_at_once(self):
        # A job past the limit waits for a free one and ends last, so the Mac shards take what the iPhone jobs leave.
        for request in ({"areas": ["all"], "full": True, "shards": 4}, {"full": True, "shards": 4, "ios_shards": 3},
                        {"shards": 4}, {"shards": 4, "ios": False}, {"full": True, "shards": 99, "ios_shards": 99},
                        {"shards": 1, "ios_shards": 99}, {"shards": 2, "ios_shards": 99}):
            with self.subTest(request=request):
                out = self.output(request)
                ios_jobs = int(out["ios_shards"]) if out["ios"] == "true" else 0
                self.assertLessEqual(int(out["shards"]) + ios_jobs, plan_shards.MACOS_JOBS_AT_ONCE)
                self.assertGreaterEqual(int(out["shards"]), 1)

    def test_a_full_suite_with_three_iphone_jobs_leaves_two_mac_shards(self):
        out = self.output({"full": True, "shards": 4, "ios_shards": 3})
        self.assertEqual((out["shards"], out["ios_shards"]), ("2", "3"))

    def test_a_train_without_iphone_tests_keeps_all_the_mac_shards_beside_its_one_iphone_build(self):
        out = self.output({"classes": ["ChatterTests"], "shards": 4})
        self.assertEqual((out["shards"], out["ios_shards"]), ("4", "1"))

    def planned_ios_jobs(self, request, total_seconds):
        """The ios_shards the plan gives `request` when the iPhone classes it asks for come to `total_seconds` in all."""
        with self.counting_ios_as(total_seconds):
            return int(self.output(request)["ios_shards"])

    def test_one_mac_shard_leaves_room_for_four_iphone_jobs(self):
        # 4,280 seconds of tests are 6 jobs at the plain target, so the most decides.
        full = {"full": True, "shards": 1}
        self.assertEqual(self.planned_ios_jobs(full, 4280), ios_ui_tests.MAX_SHARDS_WITH_ROOM)
        self.assertEqual(self.planned_ios_jobs({"classes": [self.UNIT_CLASS], "shards": 2}, 4280), ios_ui_tests.MAX_SHARDS,
                         "two Mac shards leave 3 to a request without interface tests")
        out = self.output({**full, "ios_shards": 99})
        self.assertEqual((out["shards"], out["ios_shards"]), ("1", "4"))

    def test_with_room_the_tests_are_split_finer_than_without(self):
        # 856 seconds are 2 jobs at either target (ceil 1.07 and 1.43). The plain target is a request's that runs no interface
        # tests beside two Mac shards.
        full = {"full": True, "shards": 1}
        plain = {"classes": [self.UNIT_CLASS], "shards": 2}
        self.assertEqual(self.planned_ios_jobs(full, 856), 2)
        self.assertEqual(self.planned_ios_jobs(plain, 856), 2)
        # 1,300 seconds: 2 jobs at the plain target (1.63), 3 at the finer one (2.17).
        self.assertEqual(self.planned_ios_jobs(plain, 1300), 2)
        self.assertEqual(self.planned_ios_jobs(full, 1300), 3)

    # An iPhone unit test class of the tree, which runs no interface tests (see TheTwoRunsTests in test_run_ios_ui_tests.py).
    UNIT_CLASS = "BookTextEncodingTests"
    # The full suite as run_suite.py asks for it.
    FULL_SUITE = {"areas": ["all"], "classes": [], "full": True, "shards": shard.MAX_SHARDS}

    def test_a_request_with_interface_tests_is_split_as_finely_as_with_room_whatever_the_mac_wants(self):
        # The interface tests begin only after the simulator's first minutes (run-ios-ui-tests.py's SETTLE_MINUTES), so each
        # job's share must fit in what its step leaves after them: a full suite takes 4 iPhone jobs and the Mac 1 shard.
        self.assertEqual(self.planned_ios_jobs(self.FULL_SUITE, 3757), ios_ui_tests.MAX_SHARDS_WITH_ROOM)
        with self.counting_ios_as(3757):
            out = self.output(self.FULL_SUITE)
        self.assertEqual((out["shards"], out["ios_shards"]), ("1", "4"))
        # 1,300 seconds of interface tests beside three Mac shards: 3 jobs at the finer target, not 2 at the plain one.
        self.assertEqual(self.planned_ios_jobs({"classes": ["ReaderUITests"], "shards": 3}, 1300), 3)
        self.assertTrue(plan_shards.asks_interface_tests(self.FULL_SUITE))
        self.assertFalse(plan_shards.asks_interface_tests({"classes": [self.UNIT_CLASS]}))
        self.assertFalse(plan_shards.asks_interface_tests({"full": True, "ios": False}))

    # Minutes from the start of the tests' step to the end of the simulator's boot: 1.3 to 2.8 in the eight jobs of trains
    # 1201-0850 and 1201-0948.
    BOOT_MINUTES = 2
    # The minutes each interface run must have to spare past its need: train 1201-0948's first job, on a runner the simulator
    # kept busy, ran its interface tests about 1.35 times as slowly as the train before.
    SPARE_MINUTES = 5

    def test_every_iphone_job_of_a_full_suite_leaves_its_interface_run_minutes_to_spare_after_the_wait(self):
        # The tree's own recorded times (ios-class-times.json) and the runner's own figures: what the step leaves after the
        # wait for the simulator's first minutes must hold each job's interface run with SPARE_MINUTES more. Three jobs
        # needed 26 to 28 minutes each of 28; should the interface tests outgrow four jobs, this fails before GitHub does.
        import importlib.util
        spec = importlib.util.spec_from_file_location("run_ios_ui_tests_for_plan", Path(plan_shards.__file__).with_name(
            "run-ios-ui-tests.py"))
        runner = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(runner)
        count = int(self.output(self.FULL_SUITE)["ios_shards"])
        every = ios_ui_tests.wanted(self.FULL_SUITE)
        room = runner.STEP_BUDGET_MINUTES - runner.KILL_GRACE_SECONDS / 60 - self.BOOT_MINUTES - runner.SETTLE_MINUTES
        for number in range(1, count + 1):
            interface = runner.split_by_bundle(ios_ui_tests.slice_for(every, number, count))[1]
            need = runner.interface_need_seconds(interface) / 60
            with self.subTest(job=number, need=round(need, 1), room=round(room, 1)):
                self.assertGreaterEqual(room - need, self.SPARE_MINUTES,
                                        "the full suite's iPhone jobs no longer fit their step after the wait: split them "
                                        "finer or give the step more time")

    def test_a_request_with_no_iphone_tests_is_one_job_whatever_the_room(self):
        self.assertEqual(self.output({"classes": ["ChatterTests"], "shards": 1})["ios_shards"], "1")

    def test_the_most_shards_is_what_the_workflow_runs_at_once(self):
        # A free account runs a few macOS jobs at once; more shards would only queue.
        self.assertLessEqual(shard.MAX_SHARDS, 5)


if __name__ == "__main__":
    unittest.main()
