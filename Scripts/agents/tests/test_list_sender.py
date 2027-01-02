"""Tests of github_run.run_list (TL95): how a sender has a shared list done, and asks again for what is missing.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_list_sender.py

GitHub is a stand-in, and the branch it is sent to a folder (remote_case.py).
"""
import json
import sys
import unittest
from unittest import mock

import remote_case
import github_run  # noqa: E402

URL = "https://github.example/runs/{}"
# What GitHub says about a job that no runner took.
LOST_WORDS = "The job was not acquired by Runner of type hosted even after multiple attempts"


def part(name, verdict="PASSED"):
    """The artifact with one part's results, and its files."""
    return {f"part-{name}.1.1.1.1": {"part.json": json.dumps({"name": name, "verdict": verdict, "minutes": 2, "job": 1, "after": []})}}


def job(number, *, lost=False):
    """A job of the list that failed, as `gh api` shows it: one that no runner took, or one that did."""
    return {"id": 90 + number if lost else number, "name": f"tests / work through the list (job {number} of 2)", "status": "completed",
            "conclusion": "failure", "steps": [] if lost else [{"name": "Check out the commit"}]}


class EndRunTests(remote_case.RemoteTestCase):
    """TL112: a run that got one Mac of five is ended after the part at work, so that all five are asked for again.

    The case is that of December 27, 2026, with 15 parts of an hour: one job in progress since minute 10 and at p01 since minute 12,
    four that failed with no runner. At minute 25 the one Mac would need 477 minutes for all, a new run, counted with four Macs, 297."""

    NAMES = [f"p{number:02}" for number in range(1, 16)]

    def setUp(self):
        super().setUp()
        self.patch_github(check_workflows=lambda *args, **more: None)
        self.commit("Scripts/agents/shared_list.py", "END_KEY")
        self.results = self.folder / "results"
        self.results.mkdir()
        self.request = {"list_jobs": 5, "list": [self.part(name) for name in self.NAMES]}
        github_run.write_list(self.results, {"request": self.request})
        self.said = []
        self.gh_state({"annotations": {str(number): [LOST_WORDS] for number in range(2, 6)}})
        self.start_run(7001)
        self.marks("claim-p01.1.1.1.1")

    def part(self, name, minutes=60):
        """A part of an hour, or of `minutes`."""
        return {"name": name, "kind": "practice", "minutes": minutes, "request": {"seconds": 1}}

    def stamp(self, minute):
        """The time `minute` minutes into the run, as GitHub writes it."""
        return f"2026-12-27T14:{minute:02}:00Z"

    def jobs(self, *others):
        """Has GitHub show one job in progress and four more, each as `others` says: (status, conclusion, runner's name)."""
        shown = [("in_progress", None, "mac-1"), *(others or [("completed", "failure", "")] * 4)]
        jobs = [{"id": number, "name": f"tests / work through the list (job {number} of 5)", "status": status,
                 "conclusion": conclusion, "runner_name": runner, "started_at": self.stamp(10), "completed_at": self.stamp(25),
                 "steps": [{}] if runner else []} for number, (status, conclusion, runner) in enumerate(shown, 1)]
        self.patch_github(jobs_of=lambda run: jobs)

    def marks(self, *names):
        """Has the run show the marks `names`, all uploaded at minute 12."""
        shown = [{"name": f"mark-{name}", "created_at": self.stamp(12)} for name in names]
        self.patch_github(artifacts_of=lambda run: shown)

    def start_run(self, number):
        """Pushes a run of the whole list to the stand-in for TestBuild, with one Mac at minute 25."""
        self.run_id = number
        self.commit_of_run = github_run.commit_with_request(self.repo, self.git("rev-parse", "HEAD"), self.request, f"run {number}")
        self.git("push", "-q", "--force", str(self.remote), f"{self.commit_of_run}:refs/heads/TestBuild")
        github_run.write_record(self.results / github_run.PENDING_FILE, {"run_id": number, "request": self.request})
        self.patch_github(WALL_TIME=lambda: github_run.shared_list.seconds_of(self.stamp(25)))
        self.jobs()

    def sender(self, **more):
        """A sender's collector, as one that has just started on the folder."""
        return github_run.Collector(self.repo, self.results, self.results / "run-1", "Test build: list", True, self.said.append,
                                    **more)

    def poll(self, collector=None):
        """One look at the run by `collector`, or by a new sender."""
        (collector or self.sender())({"databaseId": self.run_id}, self.commit_of_run, True)

    def tip(self):
        """The commit that TestBuild has."""
        return self.pushed_refs()["refs/heads/TestBuild"]

    def letter(self):
        """What the request file at TestBuild's tip says."""
        return json.loads(self.git("show", f"{self.tip()}:{github_run.REQUEST_PATH}", cwd=self.remote))

    def names(self):
        """The parts of the letter at TestBuild's tip."""
        return [entry["name"] for entry in self.letter()["list"]]

    def assert_nothing_sent(self):
        """One look, after which TestBuild has the run's own commit still."""
        self.poll()
        self.assertEqual(self.tip(), self.commit_of_run, self.said)

    def test_the_run_is_ended_after_the_part_at_work_and_the_log_says_why_once(self):
        sender = self.sender()
        self.poll(sender)
        letter = self.letter()
        self.assertEqual((self.names(), letter[github_run.shared_list.END_KEY], letter[github_run.shared_list.MAIL_KEY]),
                         (["p01"], True, "7001"))
        first = self.tip()
        self.poll(sender)
        self.assertEqual(self.tip(), first)
        self.assertEqual([line for line in self.said if line.startswith("ending")], [
            "ending this run after the parts at work, p01 (1 of 5 Macs at work: about 297 minutes in a new run vs 477 with these); "
            "parts added now wait for the next run"])
        # The Mac takes it, and begins nothing else.
        self.assertEqual(github_run.shared_list.from_letter(letter, 7001, self.request["list"]), [self.request["list"][0]])

    def test_neither_a_new_part_nor_a_new_order_brings_the_list_back_also_to_a_sender_started_again(self):
        sender = self.sender()
        self.poll(sender)
        ended = self.tip()
        content = github_run.read_list(self.results)
        listed = content["request"]["list"]
        for changed, started_again in (([*listed, self.part("new")], False), (listed[::-1], False),
                                       ([self.part("newer"), *listed[::-1]], True)):
            content["request"]["list"] = changed
            github_run.write_list(self.results, content)
            self.poll(None if started_again else sender)
            self.assertEqual((self.tip(), self.names()), (ended, ["p01"]))
        self.assertIn("kept for the next run: new (this run ends after the parts at work)", self.said)
        self.assertIn("kept for the next run: newer (this run ends after the parts at work)", self.said)

    def test_a_sender_stopped_before_it_noted_the_letter_sends_no_list_but_the_parts_at_work(self):
        self.poll()
        content = github_run.read_list(self.results)
        del content[github_run.ENDED_KEY]
        content["request"]["list"].append(self.part("new"))
        github_run.write_list(self.results, content)
        self.poll()
        self.assertEqual(self.names(), ["p01"])
        self.assertFalse(any(line.startswith("mailed") for line in self.said), self.said)

    def test_nothing_is_sent_while_a_job_waits_or_when_every_mac_came_or_the_gain_is_small(self):
        lost = ("completed", "failure", "")
        self.jobs(lost, lost, lost, ("queued", None, None))
        self.assert_nothing_sent()
        self.jobs(*[("completed", "success", "mac-2")] * 4)
        self.assert_nothing_sent()
        # One part waits: the Mac at hand ends it at minute 107 from now, a new run at 117.
        self.jobs()
        github_run.write_list(self.results, {"request": {**self.request, "list": self.request["list"][:2]}})
        self.poll()
        self.assertEqual(self.names(), self.NAMES)
        self.assertFalse(any(line.startswith("ending") for line in self.said), self.said)

    def test_four_macs_at_hand_are_not_given_up_for_five_hoped_for(self):
        # Each is at a part of 200 minutes, after which its time holds two more of an hour, so that two of the ten wait for a next
        # run in any case. Five new Macs would be an hour sooner, four no minute.
        self.request = {"list_jobs": 5, "list": [*(self.part(f"long{number}", 200) for number in range(1, 5)),
                                                 *(self.part(name) for name in self.NAMES[:10])]}
        github_run.write_list(self.results, {"request": self.request})
        self.start_run(7001)
        self.jobs(*[("in_progress", None, f"mac-{number}") for number in (2, 3, 4)], ("completed", "failure", ""))
        self.marks(*(f"claim-long{number}.1.{number}.1.1" for number in range(1, 5)))
        self.assert_nothing_sent()
        self.assertEqual(self.said, [])

    def test_a_mac_between_two_parts_takes_its_next_one_first(self):
        # TL121: on December 28, 2026, a letter went out half a minute after a Mac had begun a part of 160 minutes that had no mark yet.
        lost = ("completed", "failure", "")
        self.jobs(("in_progress", None, "mac-2"), lost, lost, lost)
        taken = ["claim-p01.1.1.1.1", "claim-p02.1.2.1.1"]
        self.marks(*taken, "done-p02.1.2.1.1")
        self.assert_nothing_sent()
        self.marks(*taken, "done-p02.1.2.1.1", "claim-p03.1.2.1.1")
        self.poll()
        self.assertEqual(self.names(), ["p01", "p03"])

    def test_a_run_is_not_ended_again_before_a_part_that_began_later_is_done(self):
        self.poll()
        self.start_run(7002)
        # p01 was at work when the last run was ended, so that it is done now counts for nothing.
        self.marks("done-p01.1.1.1.1", "claim-p02.1.1.1.1")
        self.assert_nothing_sent()
        self.marks("done-p01.1.1.1.1", "done-p02.1.1.1.1", "claim-p03.1.1.1.1")
        self.poll()
        self.assertEqual(self.names(), ["p03"])

    def test_a_run_with_older_scripts_is_left_alone_and_the_log_says_so_once(self):
        self.commit("Scripts/agents/shared_list.py", "older")
        self.start_run(7001)
        self.marks("claim-p01.1.1.1.1")
        sender = self.sender()
        for _ in range(2):
            self.poll(sender)
        self.assertEqual(self.tip(), self.commit_of_run)
        self.assertEqual(sum("older scripts" in line for line in self.said), 1, self.said)

    def test_when_github_does_not_answer_nothing_is_done_and_it_is_asked_again(self):
        def silent(run_id):
            """GitHub is out of reach."""
            raise github_run.RemoteFailure("api unavailable")

        sender = self.sender()
        self.patch_github(jobs_of=silent)
        self.poll(sender)
        self.assertEqual(self.tip(), self.commit_of_run)
        self.assertIn("while the run goes on: api unavailable", self.said)
        self.jobs()
        self.poll(sender)
        self.assertEqual(self.names(), ["p01"])

    def test_the_last_run_that_the_sender_asks_for_is_not_ended(self):
        self.poll(self.sender(may_end=False))
        self.assertEqual(self.tip(), self.commit_of_run)


class ListSenderTests(remote_case.RemoteTestCase):
    """What is sent, how often, and when the sender stops."""

    # The folder that the results come to.
    results = "results"
    LIST = {"list_jobs": 2, "list": [{"name": name, "kind": "practice", "request": {"seconds": 1}} for name in ("a", "b", "c")]}

    def github(self, *runs, **more):
        """Has the stand-in answer with `runs`, one after another: each is (its conclusion, its jobs that failed, its artifacts)."""
        numbered = list(enumerate(runs, 7001))
        self.gh_state({
            # Each push asks for its run twice: whether GitHub shows it, and which it is.
            "list": [[{**remote_case.STARTED, "databaseId": number, "url": URL.format(number)}] for number, _ in numbered for _ in "12"],
            "view": [{"status": "completed", "conclusion": conclusion, "url": URL.format(number), "attempt": 1}
                     for number, (conclusion, _, _) in numbered],
            "jobs": [jobs for conclusion, jobs, artifacts in runs if not artifacts and conclusion == "failure"],
            "artifacts": {str(number): artifacts for number, (_, _, artifacts) in numbered},
            "annotations": {str(90 + number): [LOST_WORDS] for number in range(1, 6)}, **more})

    def setUp(self):
        """Notes, besides, what each push asks for."""
        super().setUp()
        whole = github_run.commit_with_request

        def commit_with_request(cwd, parent, request, message):
            """Notes the names that this push asks for."""
            self.asked.append([entry["name"] for entry in request["list"]])
            return whole(cwd, parent, request, message)

        self.patch_github(commit_with_request=commit_with_request)

    def send(self, request=None):
        """Sends the list; returns the outcome. What the sender says and what each push asked for are kept."""
        self.said, self.asked = [], []
        return github_run.run_list(self.repo, self.head, request or self.LIST, self.folder / self.results, "Test build: list",
                                   progress=self.said.append)

    def reruns(self):
        """The calls that asked GitHub to run a run again."""
        return [call for call in self.gh_calls() if call[:2] == ["run", "rerun"]]

    def reads(self):
        """The ids of the requested ZIPs in order, with each poll marked by 'view'."""
        reads = []
        for call in self.gh_calls():
            if call[:2] == ["run", "view"]:
                reads.append("view")
            elif call[0] == "api" and call[1].endswith("/zip"):
                self.assertIn("Range: bytes=", call[call.index("-H") + 1])
                reads.append(int(call[1].split("/")[-2]))
        return reads

    def test_a_list_that_is_done_in_one_run_is_sent_once_and_its_parts_are_downloaded(self):
        self.github(("success", [], {**part("a"), **part("b"), **part("c")}))
        outcome = self.send()
        self.assertEqual((sorted(outcome["done"]), outcome["missing"], outcome["runs"]), (["a", "b", "c"], [], [URL.format(7001)]))
        self.assertEqual(self.asked, [["a", "b", "c"]])
        self.assertIn("a: PASSED in 2 minutes, on Mac 1, after nothing", self.said)
        self.assertEqual(list(dict.fromkeys(self.reads())), ["view", 1, 2, 3])
        self.assertFalse(any(call[:2] == ["run", "download"] for call in self.gh_calls()))

    def test_a_parts_results_come_while_the_run_goes_on_and_only_once(self):
        self.github(("success", [], {**part("a"), **part("b"), **part("c")}))
        state = json.loads((self.gh.parent / "state.json").read_text())
        state["view"] = [{**state["view"][0], "status": "in_progress", "conclusion": ""}, *state["view"]]
        # No pause for another attempt during a poll. The final collection retries the missing range.
        self.gh_state({**state, "break_off": {"part-b.1.1.1.1": github_run.GH_ATTEMPTS}})
        self.assertEqual(self.send()["missing"], [])
        calls = self.reads()
        first_end = calls.index("view", 1)
        self.assertEqual(set(calls[1:first_end]), {1, 2, 3})
        self.assertEqual(calls[1:first_end].count(2), 1, "retrying a stalled result must wait for the next poll")
        self.assertEqual(set(calls[first_end + 1:]), {2})
        self.assertEqual(sum("a: PASSED" in text for text in self.said), 1)
        self.assertTrue(any(text.startswith("while the run goes on: part-b.1.1.1.1:") and "connection reset" in text for text in self.said))

    def test_only_the_logs_land_in_the_original_folder_for_a_failed_part(self):
        """The same upload an older job made, with a recording beside the logs, still counts as one finished part."""
        files = {"part.json": json.dumps({"name": "a", "verdict": "FAILED"}), "part.log": "part log",
                 "ios-ui-result.xcresult/Data/1": "recording", "ios-ui.log": "test log", "ios-ui-summary.txt": "failed"}
        self.github(("failure", [], {"part-a.1.1.1.1": files, **part("b"), **part("c")}))
        outcome = self.send()
        self.assertEqual((outcome["done"]["a"]["verdict"], len(self.asked)), ("FAILED", 1))
        folder = self.folder / self.results / "run-1" / "a" / "part-a.1.1.1.1"
        self.assertEqual((folder / "ios-ui.log").read_text(), "test log")
        self.assertEqual((folder / "ios-ui-summary.txt").read_text(), "failed")
        self.assertFalse((folder / "ios-ui-result.xcresult").exists())
        self.assertTrue((folder / github_run.RECORDING_FILE).is_file())
        self.assertFalse(any(call[:2] == ["run", "download"] for call in self.gh_calls()))

    def test_a_cut_in_the_middle_leaves_no_visible_verdict_or_result_folder(self):
        """Even a status command running during extraction must not count a half-written result."""
        folder = self.folder / self.results
        run = folder / "run-1"
        run.mkdir(parents=True)
        github_run.write_list(folder, {"request": self.LIST})
        files = {**next(iter(part("a").values())), "result.xcresult/Data/1": "recording", "run.log": "test log"}
        self.github(("failure", [], {"part-a.1.1.1.1": files}))
        archive = (self.gh.parent / "1.zip").read_bytes()
        log = archive.index(b"run.log")

        def lose_log(number, start, stop, *, retry_progress):
            """The index and part.json come through, then the log's range fails."""
            if start <= log < stop:
                self.assertEqual(github_run.shared_list.results(folder), {})
                raise github_run.RemoteFailure("lost the log")
            return archive[start:stop]

        with mock.patch.object(github_run, "part_range", lose_log), self.assertRaisesRegex(github_run.RemoteFailure, "lost the log"):
            list(github_run.download_parts(7001, run, {"a"}))
        self.assertEqual(github_run.shared_list.results(folder), {})
        place = run / "a" / "part-a.1.1.1.1"
        self.assertFalse(place.exists())
        self.assertEqual(list(github_run.download_parts(7001, run, {"a"})), [place])
        self.assertEqual((place / "run.log").read_text(), "test log")

    def test_a_broken_zip_or_another_parts_verdict_does_not_publish_a_folder(self):
        """A subsequent send must try again, even if part.json arrived before the damage."""
        for index, files in enumerate(({"part.json": "{"}, {"part.json": '{"name":"b","verdict":"PASSED"}'},
                                       {"part.json": '{"name":"a","verdict":" "}'},
                                       {"part.log": "ran nothing"}, {"part.json": "{}", "../outside.log": "wrong"})):
            with self.subTest(files=files):
                self.results = f"broken-{index}"
                self.github(("success", [], {"part-a.1.1.1.1": files, **part("b"), **part("c")}))
                with self.assertRaisesRegex(github_run.RemoteFailure, "part-a"):
                    self.send()
                folder = self.folder / self.results
                self.assertFalse((folder / "run-1" / "a" / "part-a.1.1.1.1").exists())
                self.assertEqual(sorted(github_run.shared_list.results(folder)), ["b", "c"])

    def test_each_poll_tries_mail_first_and_collects_even_if_mail_failed(self):
        """TL104: the list changes while downloads are broken, then the letter itself needs another try."""
        folder = self.folder / self.results
        run = folder / "run-1"
        run.mkdir(parents=True)
        github_run.write_list(folder, {"request": self.LIST})
        events, said = [], []
        collect = github_run.Collector(self.repo, folder, run, "letter", True, said.append)

        def mail(*args):
            """The first look at the branch fails. Only a successful look may mark this list seen."""
            events.append("mail")
            if events.count("mail") == 1:
                raise github_run.RemoteFailure("branch unavailable")
            return ["b"]

        def artifacts(run_id):
            """Looking for results independently fails on each call."""
            events.append("results")
            raise github_run.RemoteFailure("listing unavailable")

        self.patch_github(mail=mail, artifacts_of=artifacts)
        for _ in range(3):
            self.assertFalse(collect(remote_case.STARTED, self.head, True))
        self.assertEqual(events, ["mail", "results", "mail", "results", "results"])
        self.assertEqual(collect.mailed, ["b"])
        self.assertEqual(sum("listing unavailable" in line for line in said), 3)
        self.assertEqual(sum("branch unavailable" in line for line in said), 1)
        with self.assertRaisesRegex(github_run.RemoteFailure, "listing unavailable"):
            collect(remote_case.STARTED, self.head, False)

    def test_an_invalid_artifact_or_damaged_file_name_cannot_stop_the_queue(self):
        """Even if the server loses a name or a ZIP's name starts with a NUL, the next result must get through."""
        damaged = remote_case.zip_bytes({"part.json": '{"name":"b","verdict":"FAILED"}', "b.log": "broken"})
        archives = {2: damaged.replace(b"b.log", b"\0.log"), 3: remote_case.zip_bytes(next(iter(part("c").values())))}
        index = [{}, {"name": "part-a.1.1.1.1", "id": 1, "size_in_bytes": 0}]
        index += [{"name": f"part-{name}.1.1.1.1", "id": number, "size_in_bytes": len(archives[number])}
                  for number, name in ((2, "b"), (3, "c"))]
        self.patch_github(artifacts_of=lambda run: index,
                          part_range=lambda number, start, stop, retry_progress: archives[number][start:stop])
        errors = []
        folders = list(github_run.download_parts(7001, self.folder, {"a", "b", "c"}, errors.append))
        self.assertEqual([folder.name for folder in folders], ["part-c.1.1.1.1"])
        self.assertEqual(len(errors), 3, errors)
        self.assertIn("part-a", errors[1])
        self.assertIn("part-b", errors[2])

    def test_a_final_download_failure_keeps_the_record_and_saves_every_other_result(self):
        """The last poll must finish the queue before reporting all the artifacts still missing."""
        self.github(("failure", [], {**part("a"), **part("b", "FAILED"), **part("c")}),
                    break_off={f"part-{name}.1.1.1.1": github_run.GH_ATTEMPTS for name in "ac"})
        with self.assertRaises(github_run.RemoteFailure) as trouble:
            self.send()
        for name in "ac":
            self.assertIn(f"part-{name}.1.1.1.1", str(trouble.exception))
        folder = self.folder / self.results
        self.assertEqual(github_run.shared_list.results(folder)["b"]["verdict"], "FAILED")
        self.assertEqual(github_run.read_record(folder / github_run.PENDING_FILE)["run_id"], 7001)
        self.assertEqual(self.asked, [["a", "b", "c"]])

    def test_only_the_missing_parts_are_asked_for_again_in_their_order(self):
        self.github(("failure", [job(1)], part("b")), ("success", [], {**part("a"), **part("c")}))
        outcome = self.send()
        self.assertEqual(self.asked, [["a", "b", "c"], ["a", "c"]])
        self.assertEqual((outcome["missing"], len(outcome["runs"])), ([], 2))
        self.assertEqual(self.reruns(), [], "GitHub's own re-run would ask for whole jobs")

    def test_a_break_and_its_fix_share_one_push_and_the_failed_part_is_not_repeated(self):
        """TL82: keep both verdicts for the same class, alongside another sender's part."""
        # Make siblings so pushing either version alone cannot bring the other along as an ancestor.
        common = self.commit("AppTests/OneTests.swift", "final class OneTests: XCTestCase {}")
        broken = self.commit("App/Value.swift", "let value = 0")
        self.git("checkout", "-q", "--detach", common)
        fixed = self.commit("App/Value.swift", "let value = 1")
        self.deals("OneTests")
        versions = [("broken", broken), ("fixed", fixed)]
        parts = [{"name": name, "version": version, "kind": "mac-tests", "request": {"classes": ["OneTests"]}}
                 for name, version in versions]
        self.github(("failure", [job(1)], {**part("broken", "FAILED"), **part("fixed"), **part("other")}))
        outcome = self.send({"list": [*parts, {"name": "other", "kind": "practice", "request": {"seconds": 1}}]})
        self.assertEqual(self.asked, [["broken", "fixed", "other"]])
        # Both commits must be reachable on the runner, including the version expected to fail.
        pushed = self.pushed_refs()["refs/heads/TestBuild"]
        self.assertEqual(self.pushed_request(pushed)["list"][:2], parts)
        commits = set(self.git("rev-list", pushed, cwd=self.remote).splitlines())
        self.assertTrue({broken, fixed} <= commits, commits)
        self.assertEqual({name: result["verdict"] for name, result in outcome["done"].items()},
                         {"broken": "FAILED", "fixed": "PASSED", "other": "PASSED"})

    def test_a_no_simulator_part_is_sent_again_once_and_its_second_result_replaces_it(self):
        # TL103: a part that ended NO SIMULATOR tested nothing, so the next run asks for it once more.
        self.github(("failure", [job(1)], {**part("a", "NO SIMULATOR"), **part("b"), **part("c")}),
                    ("success", [], part("a", "PASSED")))
        outcome = self.send()
        self.assertEqual(self.asked, [["a", "b", "c"], ["a"]])
        self.assertEqual((outcome["done"]["a"]["verdict"], outcome["missing"], len(outcome["runs"])), ("PASSED", [], 2))

    def test_a_part_that_meets_no_simulator_twice_stops_and_stays_no_simulator(self):
        # TL103: a second NO SIMULATOR stays as it is, so nothing loops forever.
        self.github(("failure", [job(1)], {**part("a", "NO SIMULATOR"), **part("b"), **part("c")}),
                    ("failure", [job(1)], part("a", "NO SIMULATOR")))
        outcome = self.send()
        self.assertEqual(self.asked, [["a", "b", "c"], ["a"]])
        self.assertEqual((outcome["done"]["a"]["verdict"], outcome["missing"], len(outcome["runs"])), ("NO SIMULATOR", [], 2))

    def test_as_long_as_no_mac_is_free_the_list_is_sent_again_up_to_its_limit(self):
        self.github(("failure", [job(1, lost=True), job(2, lost=True)], {}))
        outcome = self.send()
        self.assertEqual(len(self.asked), github_run.LIST_ROUNDS)
        self.assertEqual(outcome["missing"], ["a", "b", "c"])

    def test_two_runs_in_a_row_that_had_a_mac_and_brought_nothing_end_it(self):
        self.github(("failure", [job(1), job(2, lost=True)], {}))
        self.assertEqual((self.send()["missing"], len(self.asked)), (["a", "b", "c"], github_run.MOST_FRUITLESS))

    def test_a_run_that_a_newer_push_cancelled_is_sent_again(self):
        times = {"workflowName": "Test build", "event": "push", "createdAt": "2026-12-24T10:00:00Z", "updatedAt": "2026-12-24T11:00:00Z"}
        own = {**times, "databaseId": 7001, "url": URL.format(7001), "status": "completed", "startedAt": "2026-12-24T10:00:00Z"}
        newer = {**times, "databaseId": 7002, "url": URL.format(7002), "status": "completed", "createdAt": "2026-12-24T10:30:00Z"}
        runs = ("cancelled", [], part("a")), ("success", [], {**part("b"), **part("c")})
        self.github(*runs, active=[[own, newer]])
        self.assertEqual((self.send()["missing"], self.asked), ([], [["a", "b", "c"], ["b", "c"]]))

    def test_a_run_that_a_person_cancelled_is_the_last(self):
        self.github(("cancelled", [], part("a")))
        outcome = self.send()
        self.assertEqual((outcome["missing"], sorted(outcome["done"]), len(self.asked)), (["b", "c"], ["a"], 1))

    def test_a_download_that_breaks_off_is_tried_again_without_the_parts_that_are_here(self):
        self.github(("success", [], {**part("a"), **part("b"), **part("c")}), break_off={"part-b.1.1.1.1": 1})
        self.assertEqual((self.send()["missing"], len(self.asked)), ([], 1))

    def test_resuming_a_failed_collection_must_not_let_a_pass_hide_another_jobs_failure(self):
        """Both jobs ran a. All names have results, but the first job's failure could not yet be collected."""
        second = {"part-a.1.2.1.1": next(iter(part("a").values()))}
        self.github(("failure", [], {**part("a", "FAILED"), **second, **part("b"), **part("c")}),
                    break_off={"part-a.1.1.1.1": github_run.GH_ATTEMPTS})
        with self.assertRaises(github_run.RemoteFailure):
            self.send()
        # Until GitHub can confirm the original commit, keep the record and send no new request.
        pending = self.folder / self.results / github_run.PENDING_FILE
        before = pending.read_bytes()
        with self.assertRaisesRegex(github_run.RemoteFailure, "could not verify the pending run"):
            self.send()
        self.assertEqual((self.asked, pending.read_bytes()), ([], before))
        state = json.loads((self.gh.parent / "state.json").read_text())
        state["view"][0]["headSha"] = self.pushed_refs()["refs/heads/TestBuild"]
        self.gh_state({**state, "calls": []})
        outcome = self.send()
        self.assertEqual(outcome["done"]["a"]["verdict"], "FAILED")
        self.assertEqual(self.asked, [], "a second collection must never start another run for completed parts")
        self.assertEqual(set(self.reads()), {"view", 1})
        self.assertIsNone(github_run.read_record(pending))

    def test_collecting_one_run_twice_preserves_the_no_simulator_retry(self):
        """The same NO SIMULATOR artifact in a recovered run cannot count as a second attempt (TL103)."""
        self.github(("failure", [], {**part("a", "NO SIMULATOR"), **part("b"), **part("c")}),
                    ("success", [], part("a")), break_off={"part-b.1.1.1.1": github_run.GH_ATTEMPTS})
        with self.assertRaises(github_run.RemoteFailure):
            self.send()
        state = json.loads((self.gh.parent / "state.json").read_text())
        previous = {"headSha": self.pushed_refs()["refs/heads/TestBuild"], "status": "completed", "conclusion": "failure"}
        self.gh_state({**state, "view": [previous, *state["view"]], "calls": []})
        outcome = self.send()
        self.assertEqual((self.asked, outcome["done"]["a"]["verdict"]), ([["a"]], "PASSED"))
        self.assertEqual(set(self.reads()), {"view", 2, 4})

    def test_repeated_interruptions_cannot_spend_a_lists_last_chance_to_collect_a_failure(self):
        """Resume even an old record with a high retry count. A failure can arrive after an earlier pass."""
        request = {**self.LIST, "list": self.LIST["list"][:1]}
        folder = self.folder / self.results
        earlier = folder / "run-1" / "a" / "part-a.1.2.1.1"
        earlier.mkdir(parents=True)
        (earlier / "part.json").write_text('{"name":"a","verdict":"PASSED"}')
        key = github_run.request_key(self.repo, self.head, request)
        github_run.write_list(folder, key)
        pending = folder / github_run.PENDING_FILE
        github_run.write_record(pending, {**key, "commit": self.head, "run_id": 7001, "url": URL.format(7001),
                                          "tries": 100})
        self.gh_state({"view": [{"status": "completed", "conclusion": "failure", "headSha": self.head}],
                       "artifacts": {"7001": part("a", "FAILED")}})

        self.assertEqual(self.send(request)["done"]["a"]["verdict"], "FAILED")
        self.assertEqual(self.asked, [])
        self.assertIsNone(github_run.read_record(pending))

    def test_a_send_that_was_cut_off_goes_on_in_the_same_folder_and_collects_its_run(self):
        # The connection is lost for good at the second run's results: before the first of them, or after it.
        for lost in "bc":
            with self.subTest(lost=lost):
                self.github(("failure", [job(1)], part("a")), ("success", [], {**part("b"), **part("c")}),
                            break_off={f"part-{lost}.1.1.1.1": github_run.GH_ATTEMPTS})
                self.results = f"results-{lost}"
                with self.assertRaises(github_run.RemoteFailure):
                    self.send()
                state = json.loads((self.gh.parent / "state.json").read_text())
                state["view"] = [{**state["view"][0], "headSha": self.pushed_refs()["refs/heads/TestBuild"]}]
                self.gh_state(state)
                self.assertEqual(self.send()["missing"], [])
                self.assertEqual(self.asked, [], "the run of the first send was collected, and nothing pushed")

    def test_after_a_cut_a_run_that_cannot_be_collected_costs_only_the_parts_that_are_not_here(self):
        self.github(("success", [], {**part("a"), **part("b"), **part("c")}), break_off={"part-b.1.1.1.1": github_run.GH_ATTEMPTS})
        with self.assertRaises(github_run.RemoteFailure):
            self.send()
        # GitHub's answer about the run now names no commit, so it isn't collected. The next run has the rest.
        self.github(("success", [], {**part("b"), **part("c")}))
        # The download of b failed, but c was still collected in the first run.
        self.assertEqual((self.send()["missing"], self.asked), ([], [["b"]]))

    def test_a_folder_of_another_list_is_refused(self):
        self.github(("success", [], {**part("a"), **part("b"), **part("c")}))
        self.send()
        with self.assertRaisesRegex(github_run.RemoteFailure, "another list or version"):
            self.send({**self.LIST, "list_jobs": 1})

    def test_a_mistyped_list_is_refused_before_anything_is_sent(self):
        self.github()
        with self.assertRaisesRegex(ValueError, "not one of"):
            self.send({"list": [{"name": "a", "kind": "sped"}]})
        with self.assertRaisesRegex(ValueError, "list_jobs"):
            self.send({**self.LIST, "list_jobs": 9})
        with self.assertRaisesRegex(github_run.RemoteFailure, "has no list"):
            self.send({"classes": ["FooTests"]})
        with self.assertRaisesRegex(github_run.RemoteFailure, "sheets: this commit has no VoiceOver bench"):
            self.send({"list": [{"name": "sheets", "kind": "voiceover", "request": {"a_place": {}}}]})
        self.assertEqual((self.asked, self.pushed_refs(), (self.folder / "results").exists()), ([], {}, False))

    def test_the_versions_of_the_app_that_a_part_measures_go_along_so_that_the_macs_can_fetch_them(self):
        self.asked = []
        app, beside = self.commit("App/New.swift"), self.commit("App/Beside.swift")

        def pushed(commit, **versions):
            """What would be pushed for a part that measures `commit`, and `versions` beside it, with its parents."""
            request = {"a_place": {"candidates": [{"name": "new", "commit": commit}], "versions": versions}}
            made = github_run.commit_with_request(self.repo, self.head, {"list": [{"name": "sheets", "kind": "voiceover", "request": request}]}, "run")
            return self.git("rev-list", "--parents", "-n", "1", made).split()

        self.assertEqual(pushed(app)[1:], [self.head, app])
        # A version beside it that was only on this Mac was never built, and its 12 windows told nothing (B249).
        self.assertEqual({*pushed(app, other=beside)[1:]}, {self.head, app, beside})
        with self.assertRaisesRegex(github_run.RemoteFailure, "rev-parse failed"):
            pushed("0" * 40)

    def test_the_copy_that_judges_a_part_holds_no_archive_and_nothing_unread(self):
        """Each version's took 105 MB, half of it the archive it came from (TL140)."""
        for name in ("Scripts/agents/tool.py", "Scripts/agents/briefs/old.md", "Scripts/l10n/reviews/es.json"):
            head = self.commit(name, "text")
        folder = self.folder / "copy"
        folder.mkdir()
        github_run.export(self.repo, head, ["Scripts"], folder)
        self.assertEqual([str(path.relative_to(folder)) for path in folder.rglob("*") if path.is_file()], ["Scripts/agents/tool.py"])
        with self.assertRaisesRegex(github_run.RemoteFailure, "can't be copied: .*Nowhere"):
            github_run.export(self.repo, head, ["Nowhere"], folder)

    def test_a_test_class_that_the_version_does_not_have_is_refused_before_anything_is_sent(self):
        self.github()
        head = self.commit("AppTests/OneTests.swift", "final class OneTests: XCTestCase {}")
        listed = {"list": [{"name": "mac", "kind": "mac-tests", "request": {"classes": ["OneTests/testIt", "TwoTests", "One"]}}]}
        self.assertEqual(github_run.unknown_classes(self.repo, head, listed), ["One", "TwoTests"])
        self.assertEqual(github_run.unknown_classes(self.repo, head, {"classes": ["OneTests"]}), [])
        # Unknown iPhone classes are left out there in silence, and with "ios_ui" all classes run when none is left.
        self.assertEqual(github_run.unknown_classes(self.repo, head, {"ios_ui": True, "ios_ui_classes": ["OneTests", "PhoneTests"]}), ["PhoneTests"])
        with self.assertRaisesRegex(github_run.RemoteFailure, "no such test class: One, TwoTests"):
            github_run.run_list(self.repo, head, listed, self.folder / "results", "Test build: list", progress=print)
        self.assertEqual(self.pushed_refs(), {})

    def test_a_mac_interface_class_is_looked_up_in_its_own_bundle(self):
        """A hosted class under the interface tests' key, or the other way round, would run nothing either (TL142)."""
        self.github()
        self.commit("AppTests/OneTests.swift", "final class OneTests: XCTestCase {}")
        head = self.commit("TextMouthMacUITests/TreeMacUITests.swift", "final class TreeMacUITests: XCTestCase {}")
        names = ["TreeMacUITests/testIt", "TreMacUITests", "OneTests"]
        self.assertEqual(github_run.unknown_classes(self.repo, head, {"mac_ui_classes": names}), ["OneTests", "TreMacUITests"])
        self.assertEqual(github_run.unknown_classes(self.repo, head, {"classes": names}), ["TreMacUITests", "TreeMacUITests"])
        listed = {"list": [{"name": "tree", "kind": "mac-tests", "request": {"mac_ui_classes": ["TreMacUITests"]}}]}
        with self.assertRaisesRegex(github_run.RemoteFailure, "no such test class: TreMacUITests"):
            github_run.run_list(self.repo, head, listed, self.folder / "results", "Test build: list", progress=print)
        self.assertEqual(self.pushed_refs(), {})


if __name__ == "__main__":
    unittest.main()
