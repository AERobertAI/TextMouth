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

    @classmethod
    def setUpClass(cls):
        """Parses the real Swift files once for the class: every plan, and the runner's checks of each job's share, read
        them through unit_counts and test_counts, so those two stand in for the parse from then on. Each reading gets its
        own copy, as each real parse makes a new one, so what one test does to the counts it read reaches no other."""
        cls.units = ios_ui_tests.unit_counts()
        cls.interface = ios_ui_tests.test_counts()

        def copies_of(counts):
            """A stand-in for a parse that found `counts`: a new copy of them at each call, whatever the arguments."""
            return mock.Mock(side_effect=lambda *args, **kwargs: dict(counts))

        sources = mock.patch.multiple(ios_ui_tests, unit_counts=copies_of(cls.units), test_counts=copies_of(cls.interface))
        sources.start()
        cls.addClassCleanup(sources.stop)

    def test_each_reading_of_the_counts_is_its_own_copy_so_no_test_changes_what_another_reads(self):
        # A class taken out of one reading is still in the next, as with a real parse.
        for reader in ("unit_counts", "test_counts"):
            with self.subTest(reader=reader):
                read = getattr(ios_ui_tests, reader)
                name, count = read().popitem()
                self.assertEqual(read().get(name), count, "a change to one reading reached the next")

    def plan(self, request):
        """Runs main() on a request file holding `request`; returns (status, the lines it printed)."""
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "request.json"
            path.write_text(request if isinstance(request, str) else json.dumps(request))
            out, self.said = io.StringIO(), io.StringIO()
            self.summary = Path(folder) / "summary.md"
            self.summary.write_text("An earlier step's words.\n")
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(self.said), \
                    mock.patch.dict("os.environ", {"GITHUB_STEP_SUMMARY": str(self.summary)}):
                status = plan_shards.main([str(path)])
            self.summary_text = self.summary.read_text()
        return status, out.getvalue().splitlines()

    def test_the_jobs_summary_says_how_many_of_the_iphones_classes_a_request_runs(self):
        every = ios_ui_tests.all_classes()
        interface = len(ios_ui_tests.ui_classes())
        some = [ios_ui_tests.ui_classes()[0], self.UNIT_CLASS]
        for request, sentence in (
                # The mistake of December 23, 2026: a class beside "ios_ui": true is the only one that runs.
                ({"ios_ui": True, "classes": some}, f"This request runs 2 of the iPhone's {len(every)} test classes (1 interface, "
                                                    "1 unit), in 1 job."),
                ({"ios_ui": True, "ios_shards": 5}, f"This request runs all {len(every)} of the iPhone's test classes ({interface} "
                                                    f"interface, {len(every) - interface} unit), in 5 jobs."),
                ({"classes": [f"{some[0]}/testOne", self.UNIT_CLASS]}, f"This request runs 2 of the iPhone's {len(every)} test "
                 "classes, 1 of them only in part (1 interface, 1 unit), in 1 job."),
                ({"classes": []}, f"This request builds the iPhone app and runs none of the iPhone's {len(every)} test classes."),
                ({"full": True, "ios": False}, f"This request builds no iPhone app and runs none of the iPhone's {len(every)} "
                                               "test classes.")):
            with self.subTest(request=request):
                status, lines = self.plan(request)
                self.assertEqual((status, self.said.getvalue()), (0, sentence + "\n"))
                self.assertEqual(self.summary_text, "An earlier step's words.\n" + sentence + "\n", "added to the summary")
                self.assertNotIn(sentence, lines, "stdout holds the step's outputs alone")

    def test_away_from_github_the_sentence_is_only_printed(self):
        with mock.patch.dict("os.environ"), contextlib.redirect_stderr(io.StringIO()) as said:
            plan_shards.os.environ.pop("GITHUB_STEP_SUMMARY", None)
            plan_shards.say("This request runs 1 of 2.")
        self.assertEqual(said.getvalue(), "This request runs 1 of 2.\n")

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
        self.assertEqual(len(lines), 14, "one output line each: no raw newline may split the request")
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
        # Check the plan estimates every class found in the real files, including the Mac tests the iPhone shares.
        ios_ui_tests.unit_counts.reset_mock()
        ios_ui_tests.test_counts.reset_mock()
        # A separate scan (for example of just the shared classes) would bypass the two bundle counts.
        with mock.patch.object(ios_ui_tests, "_counts_of", side_effect=AssertionError("unexpected Swift scan")), \
                mock.patch.object(ios_ui_tests, "estimated_seconds", wraps=ios_ui_tests.estimated_seconds) as estimate:
            full = self.output({"areas": ["all"], "full": True, "shards": 4})
        ios_ui_tests.unit_counts.assert_called_once()
        ios_ui_tests.test_counts.assert_called_once()
        self.assertIn(self.UNIT_CLASS, self.units)
        self.assertEqual(estimate.call_args.args[0], sorted(self.units) + sorted(self.interface))
        self.assertGreater(int(full["ios_shards"]), 1, "the interface tests are the longest path of a full suite")
        self.assertEqual(json.loads(full["ios_matrix"]), {"shard": list(range(1, int(full["ios_shards"]) + 1))})
        self.assertEqual(self.output({"classes": ["ChatterTests"]})["ios_shards"], "1")
        self.assertEqual(self.output({"full": True, "ios": False})["ios_shards"], "1")

    def test_repeats_count_in_the_plan_but_plan_no_job_without_a_class(self):
        """Tests repeated four times take the time of four (TL133). One class is one job's all the same."""
        some = ios_ui_tests.ui_classes()[:3]
        with self.counting_ios_as(700):
            jobs = [self.output({"classes": classes, "test_iterations": count})["ios_shards"]
                    for classes, count in ((some, 1), (some, 4), (some[:1], 4))]
        self.assertEqual(jobs, ["2", "3", "1"])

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

    def macos_jobs(self, out):
        """The macOS jobs a plan's output `out` runs: the Mac's shards, the iPhone jobs, and the size job."""
        ios_jobs = int(out["ios_shards"]) if out["ios"] == "true" else 0
        return int(out["shards"]) + ios_jobs + (1 if out["size"] == "true" else 0)

    def test_the_mac_shards_and_the_iphone_jobs_never_exceed_the_five_macos_jobs_a_free_account_runs_at_once(self):
        # A job past the limit waits for a free one and ends last, so the Mac shards take what the iPhone jobs leave.
        for request in ({"areas": ["all"], "full": True, "shards": 4}, {"full": True, "shards": 4, "ios_shards": 3},
                        {"shards": 4}, {"shards": 4, "ios": False}, {"full": True, "shards": 99, "ios_shards": 99},
                        {"shards": 1, "ios_shards": 99}, {"shards": 2, "ios_shards": 99}):
            with self.subTest(request=request):
                out = self.output(request)
                # B70: the count for interface tests may pass the 5 (their jobs past it queue, see
                # ios_ui_tests.MAX_SHARDS_INTERFACE); the Mac then takes the shards it asked for.
                if plan_shards.asks_interface_tests(request) and out["ios"] == "true":
                    self.assertLessEqual(int(out["ios_shards"]), ios_ui_tests.MAX_SHARDS_ASKED if "ios_shards" in request
                                         else ios_ui_tests.MAX_SHARDS_INTERFACE)
                else:
                    self.assertLessEqual(self.macos_jobs(out), plan_shards.MACOS_JOBS_AT_ONCE)
                self.assertGreaterEqual(int(out["shards"]), 1)

    def test_the_size_job_runs_when_either_size_is_asked_and_the_iphones_only_beside_an_iphone_build(self):
        sizes = lambda request: tuple(self.output(request)[key] for key in ("ios_size", "mac_size", "size"))  # noqa: E731
        self.assertEqual(sizes({}), ("false", "false", "false"))
        self.assertEqual(sizes({"ios_size": True}), ("true", "false", "true"))
        self.assertEqual(sizes({"mac_size": True}), ("false", "true", "true"))
        self.assertEqual(sizes({"ios_size": True, "mac_size": True}), ("true", "true", "true"))
        # The join adds the iPhone's lines to the iPhone build's summary, which a request without the iPhone build lacks.
        self.assertEqual(sizes({"ios_size": True, "ios": False}), ("false", "false", "false"))
        self.assertEqual(sizes({"ios_size": True, "mac_size": True, "ios": False}), ("false", "true", "true"))
        for odd in ("yes", 1, None, [True]):
            with self.subTest(odd=odd):
                self.assertEqual(sizes({"ios_size": odd, "mac_size": odd}), ("false", "false", "false"),
                                 "only a real true asks")

    def test_the_size_job_takes_one_of_the_five_macos_jobs_from_the_mac_shards(self):
        # The request, and the (Mac shards, iPhone jobs) planned beside the size job.
        no_iphone_tests = {"classes": ["ChatterTests"]}
        for request, expected in (({**no_iphone_tests, "shards": 4, "mac_size": True}, ("3", "1")),
                                  ({**no_iphone_tests, "shards": 4, "ios_size": True}, ("3", "1")),
                                  ({"shards": 4, "ios": False, "mac_size": True}, ("4", "1")),
                                  ({"shards": 2, "ios_shards": 99, "mac_size": True}, ("1", "3"))):
            with self.subTest(request=request):
                out = self.output(request)
                self.assertEqual((out["shards"], out["ios_shards"]), expected)
                self.assertLessEqual(self.macos_jobs(out), plan_shards.MACOS_JOBS_AT_ONCE)

    def test_beside_a_size_job_one_mac_shard_leaves_no_room_for_a_fourth_iphone_job(self):
        # Without interface tests to fit, the fourth iPhone job was only for room, which the size job now takes.
        self.assertEqual(self.output({"shards": 1, "ios_shards": 99})["ios_shards"],
                         str(ios_ui_tests.MAX_SHARDS_WITH_ROOM))
        for size in ("ios_size", "mac_size"):
            with self.subTest(size=size):
                out = self.output({"shards": 1, "ios_shards": 99, size: True})
                self.assertEqual((out["shards"], out["ios_shards"]), ("1", str(ios_ui_tests.MAX_SHARDS)))
                self.assertEqual(self.macos_jobs(out), plan_shards.MACOS_JOBS_AT_ONCE)
        self.assertFalse(plan_shards.has_room(1, size=True))
        self.assertTrue(plan_shards.has_room(1))

    def test_interface_tests_keep_their_four_iphone_jobs_beside_a_size_job_which_is_then_a_sixth_macos_job(self):
        # A full suite's interface runs fit their step in 4 jobs and not in 3 (the next test checks the 4), so a size job
        # takes no iPhone job from them. run_suite.py --remote asks for the iPhone's size so.
        alone = self.output(self.FULL_SUITE)["ios_shards"]
        for size in ("ios_size", "mac_size"):
            with self.subTest(size=size):
                out = self.output({**self.FULL_SUITE, size: True})
                self.assertEqual((out["shards"], out["ios_shards"], out["size"]), (str(self.FULL_SUITE["shards"]), alone, "true"))
                # B70: the full suite's measured interface times take 7 jobs, so the macOS jobs pass 6 and the jobs past the
                # 5 at once queue for a free slot.
                self.assertGreater(int(alone), ios_ui_tests.MAX_SHARDS_WITH_ROOM)
                self.assertGreater(self.macos_jobs(out), plan_shards.MACOS_JOBS_AT_ONCE)
        # Asked for 3 iPhone jobs, the size job's slot comes out of the Mac's shards: 1, 3, and the size job make 5.
        out = self.output({**self.FULL_SUITE, "ios_shards": 3, "ios_size": True})
        self.assertEqual((out["shards"], out["ios_shards"]), ("1", "3"))
        self.assertEqual(self.macos_jobs(out), plan_shards.MACOS_JOBS_AT_ONCE)

    def test_the_mac_takes_the_shards_it_asked_for_once_the_iphone_jobs_fill_every_slot(self):
        # One shard can't hold the Mac's whole suite: its machine was lost after 85 minutes (train 1220-0559).
        most = plan_shards.MACOS_JOBS_AT_ONCE
        for iphone_jobs, mac_shards in ((most - 1, 1), (most, 4), (most + 5, 4)):
            with self.subTest(iphone_jobs=iphone_jobs), \
                    mock.patch.object(plan_shards, "ios_shard_total", return_value=iphone_jobs):
                self.assertEqual(self.output({"areas": ["all"], "shards": 4})["shards"], str(mac_shards))
                self.assertEqual(self.output({"areas": ["all"], "shards": 2})["shards"], str(min(2, mac_shards)))
                # Without the iPhone its planned count takes no slot.
                self.assertEqual(self.output({"areas": ["all"], "shards": 4, "ios": False})["shards"], "4")

    def test_a_full_suite_with_three_iphone_jobs_leaves_two_mac_shards(self):
        out = self.output({"full": True, "shards": 4, "ios_shards": 3})
        self.assertEqual((out["shards"], out["ios_shards"]), ("2", "3"))

    def test_a_request_without_iphone_tests_keeps_all_the_mac_shards_beside_its_one_iphone_build(self):
        out = self.output({"classes": ["ChatterTests"], "shards": 4})
        self.assertEqual((out["shards"], out["ios_shards"]), ("4", "1"))

    def planned_ios_jobs(self, request, total_seconds):
        """The ios_shards the plan gives `request` when the iPhone classes it asks for come to `total_seconds` in all."""
        with self.counting_ios_as(total_seconds):
            return int(self.output(request)["ios_shards"])

    def test_one_mac_shard_leaves_room_for_four_iphone_jobs(self):
        # 4,280 seconds of tests are 6 jobs at the plain target, so the most decides.
        full = {"full": True, "shards": 1}
        # B70: a request with interface tests may pass the room, up to MAX_SHARDS_INTERFACE; one without keeps to it.
        # 6,600 seconds are 11 jobs at the room's target, past that most (5).
        self.assertEqual(self.planned_ios_jobs(full, 6600), ios_ui_tests.MAX_SHARDS_INTERFACE)
        self.assertEqual(self.planned_ios_jobs({"classes": [self.UNIT_CLASS], "shards": 2}, 4280), ios_ui_tests.MAX_SHARDS,
                         "two Mac shards leave 3 to a request without interface tests")
        out = self.output({**full, "ios_shards": 99})
        self.assertEqual((out["shards"], out["ios_shards"]), ("1", str(ios_ui_tests.MAX_SHARDS_ASKED)))

    def test_a_request_may_ask_for_more_iphone_jobs_than_the_plan_takes(self):
        # Ten jobs, where the plan takes five: a run sent by hand, on a day when the simulators are slow to calm.
        out = self.output({"ios_ui": True, "ios_shards": 10, "shards": 1})
        self.assertEqual((out["shards"], out["ios_shards"]), ("1", "10"))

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
        # job's share must fit in what its step leaves after them: a full suite takes 5 iPhone jobs, and the Mac, whose shards
        # wait in line with them, all of its own.
        with self.counting_ios_as(3757):
            out = self.output(self.FULL_SUITE)
        self.assertEqual((out["shards"], out["ios_shards"]), (str(shard.MAX_SHARDS), "5"))
        # 1,300 seconds of interface tests beside three Mac shards: 3 jobs at the finer target, not 2 at the plain one.
        self.assertEqual(self.planned_ios_jobs({"classes": ["ReaderUITests"], "shards": 3}, 1300), 3)
        self.assertTrue(plan_shards.asks_interface_tests(self.FULL_SUITE))
        self.assertFalse(plan_shards.asks_interface_tests({"classes": [self.UNIT_CLASS]}))
        self.assertFalse(plan_shards.asks_interface_tests({"full": True, "ios": False}))

    # Minutes from the start of the tests' step to the end of the simulator's boot: 1.3 to 2.8 in the eight jobs of trains
    # 1201-0850 and 1201-0948.
    BOOT_MINUTES = 2
    # The minute after its boot by which a simulator without its idle services (quiet_simulator.py) is taken to be calm: every
    # job's step must leave its wait at least this long, with the tests' own margin (INTERFACE_TIME_MARGIN) kept. Interface
    # tests that began 10.7 to 20.9 minutes after the boot failed at random while those services ran. Without them four jobs
    # were calm after 7.7 to 10.8 minutes (run 51537469925).
    CALM_BY_MINUTES = 11

    @staticmethod
    def ui_runner():
        """run-ios-ui-tests.py as a module, for the runner's own figures."""
        import importlib.util
        spec = importlib.util.spec_from_file_location("run_ios_ui_tests_for_plan", Path(plan_shards.__file__).with_name(
            "run-ios-ui-tests.py"))
        runner = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(runner)
        return runner

    def wait_left(self, runner, classes):
        """How long after its boot a job that holds `classes` can wait for a calm simulator, in minutes: what its step leaves
        when the boot, the late runs (the voice tests' and the interface tests', each with its start-up and its margin) and the
        script's end are taken off."""
        voice = set(ios_ui_tests.voice_classes())
        late = [[name for name in classes if name in voice], runner.split_by_bundle(classes)[1]]
        need = sum(runner.interface_need_seconds(names) for names in late if names)
        return runner.STEP_BUDGET_MINUTES - self.BOOT_MINUTES - (runner.KILL_GRACE_SECONDS + need) / 60

    def test_every_iphone_job_of_a_full_suite_leaves_its_simulator_time_to_become_calm(self):
        # The tree's own recorded times (ios-class-times.json) and the runner's own figures. Should the interface tests outgrow
        # the planned jobs, this fails before GitHub does.
        runner = self.ui_runner()
        self.assertGreater(self.CALM_BY_MINUTES, runner.CALM_FLOOR_MINUTES + runner.CALM_SECONDS / 60)
        count = int(self.output(self.FULL_SUITE)["ios_shards"])
        every = ios_ui_tests.wanted(self.FULL_SUITE)
        for number in range(1, count + 1):
            classes = ios_ui_tests.slice_for(every, number, count)
            left = self.wait_left(runner, classes)
            with self.subTest(job=number, of=count, wait_left=round(left, 1)):
                self.assertGreaterEqual(left, self.CALM_BY_MINUTES,
                                        "the full suite's iPhone jobs no longer fit their step after the wait: plan more of "
                                        "them (MAX_SHARDS_INTERFACE) or give the step more time")
                self.assertLessEqual(runner.interface_need_seconds(runner.split_by_bundle(classes)[1]) / 60,
                                     runner.DEFAULT_LIMIT_MINUTES, "the interface run's own limit would cut it off")

    def test_no_single_interface_class_by_its_measured_time_overfills_a_job(self):
        # B70: ScreenOrderUITests was recorded at 194 s and took about 800, so a job planned with it overran its step. A job
        # holds whole classes, so the slowest one alone must leave its simulator time too.
        times = ios_ui_tests.load_times()
        slowest = max(ios_ui_tests.ui_classes(), key=lambda name: times.get(name, 0))
        self.assertGreaterEqual(self.wait_left(self.ui_runner(), [slowest]), self.CALM_BY_MINUTES,
                                f"{slowest}'s recorded time alone overfills a job")
        # And every interface class has a measured time at all, so that no plan rests on a guess.
        for name in ios_ui_tests.ui_classes():
            with self.subTest(name=name):
                self.assertIn(name, times, "an interface class has no measured time in ios-class-times.json")

    def test_a_request_with_no_iphone_tests_is_one_job_whatever_the_room(self):
        self.assertEqual(self.output({"classes": ["ChatterTests"], "shards": 1})["ios_shards"], "1")

    def test_the_most_shards_is_what_the_workflow_runs_at_once(self):
        # A free account runs a few macOS jobs at once; more shards would only queue.
        self.assertLessEqual(shard.MAX_SHARDS, 5)


if __name__ == "__main__":
    unittest.main()
