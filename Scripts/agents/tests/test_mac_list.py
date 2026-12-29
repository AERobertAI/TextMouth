"""Tests of mac-list.py (TL95): sending a list, adding to it, and saying how it stands.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_mac_list.py

What is sent and mailed is tested in test_list_sender.py and test_mailbox.py; here GitHub is remote_case.py's stand-in, or answers made up
after run 51655231354, the first list on GitHub's Macs.
"""
import contextlib
import importlib.util
import io
import json
import re
import unittest

import list_world
import remote_case
import github_run  # noqa: E402

_spec = importlib.util.spec_from_file_location("mac_list", remote_case.AGENTS / "mac-list.py")
mac_list = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(mac_list)

RUN = {"run_id": 7001, "url": "https://github.example/runs/7001"}
MINUTE = 60


def practice(name):
    """A part that only waits."""
    return {"name": name, "kind": "practice", "request": {"seconds": 1}}


def stamp(minute):
    """The time `minute` minutes after the run's beginning, as GitHub writes it."""
    return f"2026-12-24T{19 + minute // 60}:{minute % 60:02}:00Z"


def job(number, status="in_progress", conclusion=None, ended=None):
    """A Mac of the list, as `gh api` shows it."""
    return {"name": f"tests / work through the list (job {number} of 3)", "id": number, "status": status, "conclusion": conclusion,
            "completed_at": None if ended is None else stamp(ended), "steps": [{}]}


class MacListCase(remote_case.RemoteTestCase):
    """The script, working in the throwaway repository."""

    def setUp(self):
        super().setUp()
        self.results = self.folder / "results"
        before, mac_list.ROOT = mac_list.ROOT, self.repo
        self.addCleanup(setattr, mac_list, "ROOT", before)

    def do(self, command, *words, entries=None):
        """Runs the script, with a file of the list `entries` if given; returns its exit status, and what it printed."""
        if entries is not None:
            path = self.folder / "list.json"
            path.write_text(json.dumps({"list": entries}))
            words = (str(path), *words)
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            status = mac_list.main([command, *map(str, words)])
        return status, out.getvalue()


class OlderSenderTests(MacListCase):
    """A sender started before TL104 still has its own sender.lock and expects results in its current run folder."""

    def setUp(self):
        """An older list, now on run 10, with one large result holding up its mail."""
        super().setUp()
        self.run = self.results / "run-10"
        self.run.mkdir(parents=True)
        (self.results / "run-9").mkdir()
        request = {"list": [practice("a"), practice("b")]}
        github_run.write_list(self.results, github_run.request_key(self.repo, self.head, request))
        github_run.write_record(self.results / github_run.PENDING_FILE, {**RUN, "mailed": ["b"]})
        self.artifact = "part-a.1.1.1.1"
        self.gh_state({"artifacts": {"7001": {self.artifact: {"part.json": '{"name":"a","verdict":"FAILED"}',
                                                             "part.log": "complete", "result.xcresult/Data/1": "screen"},
                                              "part-b.1.1.1.2": {"part.json": '{"name":"b","verdict":"PASSED"}'}}}})

    def test_the_new_sender_resumes_the_original_tree_with_its_old_logs_and_mailed_parts(self):
        """A new tool checkout necessarily has a different tree. Require the old version and prove no fresh send is needed."""
        original = [practice("a")]
        key = github_run.request_key(self.repo, self.head, {"list": original})
        commit = github_run.commit_with_request(self.repo, self.head, key["request"], "previous send")
        github_run.record_run(self.results / github_run.PENDING_FILE, key, remote_case.STARTED, commit)
        earlier = self.run / "a" / self.artifact
        earlier.mkdir(parents=True)
        (earlier / "part.json").write_text('{"name":"a","verdict":"PASSED"}')
        (earlier / "part.log").write_text("earlier log")
        # The longer list includes b from an earlier letter. The pending run has just ended.
        state = json.loads((self.gh.parent / "state.json").read_text())
        ended = {"headSha": commit, "status": "completed", "conclusion": "success", "url": RUN["url"]}
        self.gh_state({**state, "view": [ended]})
        other = self.commit("Scripts/new-tool.py")
        for args in ([], ["--resume-at", other], ["--resume-at", other, "--dry-run"]):
            with self.subTest(args=args):
                status, said = self.do("send", self.results, *args, entries=original)
                self.assertEqual(status, 1, said)
                self.assertIn("another list or version", said)
        args = ["--resume-at", self.head]
        self.assertEqual(self.do("send", self.results, *args, "--dry-run", entries=original)[0], 0)
        self.assertEqual(self.gh_calls(), [])
        status, said = self.do("send", self.results, *args, entries=original)
        self.assertEqual(status, 0, said)
        self.assertIn("collecting run", said)
        self.assertIn("2 of 2 parts are done", said)
        self.assertEqual((earlier / "part.log").read_text(), "earlier log")
        self.assertFalse(any("/artifacts/1/zip" in call[1] for call in self.gh_calls()))
        self.assertIsNone(github_run.read_record(self.results / github_run.PENDING_FILE))
        self.assertEqual(self.pushed_refs(), {})

    def test_resume_cannot_start_a_new_list_or_take_a_live_senders_lock(self):
        """The original sender's protections still apply."""
        args = ["--resume-at", self.head]
        entries = [practice("a")]
        status, said = self.do("send", self.folder / "new", *args, entries=entries)
        self.assertEqual(status, 1, said)
        self.assertIn("existing list", said)
        with github_run.sender_at_work(self.results):
            status, said = self.do("send", self.results, *args, entries=entries)
        self.assertEqual(status, 1, said)
        self.assertIn("another sender", said)
        self.assertEqual(self.gh_calls(), [])
        self.assertEqual(self.pushed_refs(), {})

    def test_a_legacy_resume_can_leave_the_same_run_in_two_folders(self):
        """An older send created a new folder even for a recovered run. An earlier pass must not hide a late failure."""
        request = github_run.read_list(self.results)["request"]
        key = github_run.request_key(self.repo, self.head, request)
        github_run.record_run(self.results / github_run.PENDING_FILE, key, remote_case.STARTED, self.head)
        # The first send got the pass. Its next try made run-10, then stopped before getting the other job's failure.
        passed = "part-a.1.2.1.1"
        earlier = self.results / "run-9" / "a" / passed
        earlier.mkdir(parents=True)
        (earlier / "part.json").write_text('{"name":"a","verdict":"PASSED"}')
        state = json.loads((self.gh.parent / "state.json").read_text())
        state["artifacts"]["7001"][passed] = {"part.json": (earlier / "part.json").read_text()}
        state["view"] = [{"headSha": self.head, "status": "completed", "conclusion": "failure"}]
        self.gh_state(state)
        status, said = self.do("send", self.results, entries=request["list"])
        self.assertEqual(status, 1, said)
        self.assertIn("a: FAILED", said)
        self.assertFalse((self.run / "a" / passed).exists(), "the previous complete download is still there")
        self.assertTrue((self.run / "a" / self.artifact / "part.log").is_file())
        self.assertEqual(self.pushed_refs(), {})

    def test_resume_never_relabels_a_different_pending_run_as_this_lists(self):
        """Even a genuine GitHub commit can be the wrong one for the folder. Keep the record for diagnosis."""
        original = github_run.read_list(self.results)
        other = self.commit("changed.txt")
        pending = self.results / github_run.PENDING_FILE
        different = {"list": [{**practice("a"), "request": {"seconds": 15}}]}
        for version, request in ((other, original["request"]), (self.head, different)):
            with self.subTest(version=version):
                key = github_run.request_key(self.repo, version, request)
                github_run.record_run(pending, key, remote_case.STARTED, version)
                before = pending.read_bytes()
                state = json.loads((self.gh.parent / "state.json").read_text())
                state["view"] = [{"headSha": version, "status": "completed", "conclusion": "success"}]
                self.gh_state(state)
                status, said = self.do("logs", self.results, "a")
                self.assertEqual(status, 1, said)
                self.assertIn("another list or version", said)
                for more in ([], ["--dry-run"]):
                    status, said = self.do("send", self.results, "--resume-at", self.head, *more,
                                           entries=original["request"]["list"])
                    self.assertEqual(status, 1, said)
                    self.assertIn("another list or version", said)
                    self.assertEqual(pending.read_bytes(), before)
                self.assertEqual(self.gh_calls(), [])
                self.assertEqual(self.pushed_refs(), {})

    def test_a_torn_pending_record_cannot_turn_an_incomplete_collection_into_a_pass(self):
        """An older sender wrote in place. Its last mail update could stop while a failed job's result was still due."""
        for name in ("a", "b"):
            passed = self.run / name / f"part-{name}.1.2.1.1"
            passed.mkdir(parents=True)
            (passed / "part.json").write_text(json.dumps({"name": name, "verdict": "PASSED"}))
        pending = self.results / github_run.PENDING_FILE
        entries = [practice("a"), practice("b")]
        for broken in ('{"run_id":7', '{"mailed":["b"]}'):
            pending.write_text(broken)
            for command, args in (("status", []), ("send", ["--dry-run"]), ("send", [])):
                with self.subTest(broken=broken, command=command, args=args):
                    if command == "status":
                        status, said = self.do(command, self.results)
                    else:
                        status, said = self.do(command, self.results, "--resume-at", self.head, *args, entries=entries)
                    self.assertEqual(status, 1, said)
                    self.assertIn("pending.json", said)
                    self.assertEqual(pending.read_text(), broken)
        self.assertEqual(self.gh_calls(), [])
        self.assertEqual(self.pushed_refs(), {})
        # A completed collection explicitly empties the record, which is safe to read.
        github_run.write_record(pending, None)
        self.assertEqual(self.do("send", self.results, entries=entries)[0], 0)

    def test_logs_fit_the_live_senders_folder_without_touching_its_list_mail_or_lock(self):
        """One specific stuck part, no other download, no mail and no pushes from the helper."""
        records = [self.results / name for name in (github_run.PENDING_FILE, github_run.LIST_FILE)]
        before = [record.read_bytes() for record in records]
        with github_run.sender_at_work(self.results):
            status, said = self.do("logs", self.results, "a")
            self.assertEqual(status, 0, said)
            self.assertTrue(github_run.has_sender(self.results))
            self.assertEqual([record.read_bytes() for record in records], before)
        place = self.run / "a" / self.artifact
        self.assertIn(str(place), said)
        self.assertIn("a: FAILED", said)
        self.assertEqual((place / "part.log").read_text(), "complete")
        self.assertEqual(list(self.results.rglob("part.json")), [place / "part.json"])
        self.assertTrue(all(call[0] == "api" and ("/runs/7001/" in call[1] or "/artifacts/1/zip" in call[1])
                            for call in self.gh_calls()))
        self.assertEqual(self.pushed_refs(), {})

    def test_a_live_sender_already_downloading_this_part_gets_to_publish_first(self):
        """The old sender would fail on a rename over our nonempty folder. Wait for its scratch download to end."""
        in_progress = self.run / "tmp-active" / self.artifact
        in_progress.mkdir(parents=True)
        place = self.run / "a" / self.artifact

        def finish(seconds):
            """The old sender actually got the whole result this time."""
            self.pause(seconds)
            self.assertFalse(place.exists())
            (in_progress / "part.json").write_text('{"name":"a","verdict":"FAILED"}')
            (in_progress / "part.log").write_text("older sender")
            in_progress.rename(place)

        self.patch_github(SLEEP=finish)
        with github_run.sender_at_work(self.results):
            status, said = self.do("logs", self.results, "a")
        self.assertEqual(status, 0, said)
        self.assertEqual((place / "part.log").read_text(), "older sender")

    def test_the_helper_fills_the_gap_after_an_older_download_times_out(self):
        """A failed legacy download leaves no target. The next poll can use the helper's complete logs."""
        in_progress = self.run / "tmp-active" / self.artifact
        in_progress.mkdir(parents=True)

        def time_out(seconds):
            """The sender's scratch copy goes away between two polls."""
            self.pause(seconds)
            in_progress.rename(self.folder / "incomplete")

        self.patch_github(SLEEP=time_out)
        with github_run.sender_at_work(self.results):
            status, said = self.do("logs", self.results, "a")
        self.assertEqual(status, 0, said)
        self.assertIn("Waiting for the sender", said)
        self.assertEqual((self.run / "a" / self.artifact / "part.log").read_text(), "complete")

    def test_waiting_for_a_busy_sender_is_bounded(self):
        """An abandoned scratch directory must not hold the helper forever."""
        (self.run / "tmp-active" / self.artifact).mkdir(parents=True)
        with github_run.sender_at_work(self.results):
            status, said = self.do("logs", self.results, "a")
        self.assertEqual(status, 1, said)
        self.assertIn("still downloading a", said)
        self.assertLess(self.now, 600)
        self.assertFalse((self.run / "a" / self.artifact).exists())

    def test_no_longer_pending_or_not_yet_available_publishes_nothing(self):
        """An ill-timed request cannot write into a different run."""
        self.assertEqual(self.do("logs", self.results, "unknown")[0], 1)
        self.assertEqual(self.gh_calls(), [])
        read = github_run.part_range

        def advance(*args, **kwargs):
            """The old sender moved on during the range downloads."""
            github_run.write_record(self.results / github_run.PENDING_FILE, {**RUN, "run_id": 7002})
            return read(*args, **kwargs)

        self.patch_github(part_range=advance)
        self.assertEqual(self.do("logs", self.results, "a")[0], 1)
        self.assertEqual(self.do("logs", self.results, "b")[0], 1)
        self.assertEqual(list(self.results.rglob("part.json")), [])


class RecordingTests(MacListCase):
    """TL104: the optional recording of one result must never start a sender or change its logs."""

    def collect(self):
        """Collect a failed iPhone part. After the run ends only its folder knows the id of the ZIP."""
        files = {"part.json": json.dumps({"name": "phone", "verdict": "FAILED"}), "part.log": "log",
                 "ios-unit-result.xcresult/Info.plist": "unit", "ios-ui-result.xcresult/Data/1": "screen"}
        self.gh_state({"artifacts": {"7001": {"part-phone.1.1.1.1": files}}})
        run = self.results / "run-1"
        run.mkdir(parents=True)
        folder, = github_run.download_parts(7001, run, {"phone"})
        self.assertEqual(list(folder.rglob("*.xcresult")), [])
        return folder

    def test_the_recording_comes_only_on_request_and_a_second_request_uses_it(self):
        """The stored id works after pending.json has gone, for every bundle, with no duplicate verdict."""
        folder = self.collect()
        github_run.write_list(self.results, {"request": {"list": [practice("phone")]}})
        self.assertIn("mac-list.py recording", self.do("status", self.results)[1])
        before = len(self.gh_calls())
        status, said = self.do("recording", folder)
        target = folder / "recording"
        self.assertEqual(status, 0, said)
        self.assertIn(str(target), said)
        self.assertEqual((target / "ios-unit-result.xcresult" / "Info.plist").read_text(), "unit")
        self.assertEqual((target / "ios-ui-result.xcresult" / "Data" / "1").read_text(), "screen")
        self.assertFalse((target / "part.log").exists())
        self.assertEqual(list(self.results.rglob("part.json")), [folder / "part.json"])
        self.assertEqual((folder / "part.log").read_text(), "log")
        calls = self.gh_calls()
        self.assertGreater(len(calls), before)
        self.assertTrue(all(call[0] == "api" and call[1].endswith("/1/zip") for call in calls[before:]))
        self.assertEqual(self.do("recording", folder)[0], 0)
        self.assertNotIn("mac-list.py recording", self.do("status", self.results)[1])
        self.assertEqual(self.gh_calls(), calls)
        self.assertEqual(self.pushed_refs(), {})

    def test_a_file_inside_a_recording_cannot_be_taken_for_another_verdict(self):
        """The list searches its whole folder for part.json. Reject another one before it could be seen there."""
        files = {"part.json": '{"name":"phone","verdict":"FAILED"}',
                 "result.xcresult/part.json": '{"name":"other","verdict":"PASSED"}'}
        self.gh_state({"artifacts": {"7001": {"part-phone.1.1.1.1": files}}})
        self.results.mkdir()
        folder, = github_run.download_parts(7001, self.results, {"phone"})
        self.assertEqual(self.do("recording", folder)[0], 1)
        self.assertEqual(list(github_run.shared_list.results(self.results)), ["phone"])

    def test_a_broken_recording_leaves_the_logs_and_no_partial_copy(self):
        """A clean later attempt succeeds in the same folder."""
        folder = self.collect()
        state = json.loads((self.gh.parent / "state.json").read_text())
        self.gh_state({**state, "break_off": {"part-phone.1.1.1.1": github_run.GH_ATTEMPTS}})
        status, said = self.do("recording", folder)
        self.assertEqual(status, 1, said)
        self.assertIn("connection reset", said)
        self.assertFalse((folder / "recording").exists())
        self.assertEqual((folder / "part.log").read_text(), "log")
        self.assertEqual(self.do("recording", folder)[0], 0)

    def test_old_results_need_no_lookup_and_bad_references_make_no_request(self):
        """A previous sender brought the whole ZIP. Leave its recording in place."""
        self.results.mkdir()
        (self.results / "part.json").write_text('{"name":"phone","verdict":"FAILED"}')
        self.assertEqual(self.do("recording", self.results)[0], 1)
        for receipt in ([], {"id": "../other", "size_in_bytes": 1}, {"id": 1, "size_in_bytes": -2}):
            with self.subTest(receipt=receipt):
                (self.results / github_run.RECORDING_FILE).write_text(json.dumps(receipt))
                self.assertEqual(self.do("recording", self.results)[0], 1)
        (self.results / "result.xcresult").mkdir()
        status, said = self.do("recording", self.results)
        self.assertEqual(status, 0, said)
        self.assertIn(str(self.results), said)
        self.assertEqual(self.gh_calls(), [])


class SendTests(MacListCase):
    """Sending and adding."""

    def github(self, **verdicts):
        """Has GitHub do one run, whose parts end with `verdicts`."""
        artifacts = {f"part-{name}.1.1.1.1": {"part.json": json.dumps({"name": name, "verdict": verdict, "minutes": 2, "job": 1, "after": []})}
                     for name, verdict in verdicts.items()}
        ended = "success" if set(verdicts.values()) == {"PASSED"} else "failure"
        self.gh_state({"list": [[remote_case.STARTED]], "artifacts": {"7001": artifacts},
                       "view": [{"status": "completed", "conclusion": ended, "url": RUN["url"], "attempt": 1}]})

    def test_a_send_ends_with_how_the_list_stands_and_its_status_says_whether_all_passed(self):
        for verdict, status in (("PASSED", 0), ("FAILED", 1), ("FAILED: ran no test", 1)):
            with self.subTest(verdict=verdict):
                self.results = self.folder / verdict
                self.github(a=verdict, b="PASSED")
                ended, said = self.do("send", self.results, entries=[practice("a"), practice("b")])
                self.assertEqual(ended, status, said)
                self.assertRegex(said, rf"\n\d\d:\d\d a: {verdict} in 2 minutes")
                self.assertIn(f"\na: {verdict} in 2 minutes, on Mac 1, after nothing.\n", said)
                self.assertIn("\n2 of 2 parts are done, 0 at work, 0 left.\n", said)
                self.assertEqual("Not passed: a." in said, status == 1)
                self.assertEqual(f"The logs of a: {self.results / 'run-1/a/part-a.1.1.1.1'}\n" in said, status == 1)

    def test_no_simulator_never_reads_as_passed_in_send_or_status(self):
        # TL103: a part that ends NO SIMULATOR twice fails mac-list send and is listed under Not passed.
        artifacts = {f"part-{name}.1.1.1.1": {"part.json": json.dumps({"name": name, "verdict": verdict, "minutes": 2, "job": 1, "after": []})}
                     for name, verdict in (("a", "NO SIMULATOR"), ("b", "PASSED"))}
        again = {"part-a.1.1.1.1": {"part.json": json.dumps({"name": "a", "verdict": "NO SIMULATOR", "minutes": 2, "job": 1, "after": []})}}
        self.gh_state({
            "list": [[remote_case.STARTED], [remote_case.STARTED], [{**remote_case.STARTED, "databaseId": 7002}], [{**remote_case.STARTED, "databaseId": 7002}]],
            "artifacts": {"7001": artifacts, "7002": again},
            "view": [
                {"status": "completed", "conclusion": "failure", "url": RUN["url"], "attempt": 1},
                {"status": "completed", "conclusion": "failure", "url": "https://github.example/runs/7002", "attempt": 1},
            ],
        })
        ended, said = self.do("send", self.results, entries=[practice("a"), practice("b")])
        self.assertEqual(ended, 1, said)
        self.assertIn("Not passed: a.", said)
        self.assertIn("a: NO SIMULATOR in 2 minutes, on Mac 1, after nothing.", said)

    def test_the_same_failure_is_told_with_the_time_at_each_poll(self):
        """A timed-out result must never leave the sender's log silent while it keeps trying."""
        self.github(a="PASSED", b="PASSED")
        state = json.loads((self.gh.parent / "state.json").read_text())
        self.gh_state({**state, "view": [remote_case.STARTED, remote_case.STARTED, *state["view"]],
                       "break_off": {"part-a.1.1.1.1": 3 * github_run.GH_ATTEMPTS}})
        status, said = self.do("send", self.results, entries=[practice("a"), practice("b")])
        self.assertEqual(status, 1, said)
        tries = [line for line in said.splitlines() if "while the run goes on" in line and "part-a." in line]
        self.assertEqual(len(tries), 2, said)
        for line in tries:
            self.assertRegex(line, r"^\d\d:\d\d ")
        # On the final pass there is no next poll, so the sender retries the missing range itself.
        final = [line for line in said.splitlines() if "artifact 1, bytes" in line and "connection reset" in line]
        self.assertEqual(len(final), github_run.GH_ATTEMPTS, said)
        for attempt, line in enumerate(final, 1):
            self.assertRegex(line, rf"^\d\d:\d\d .*attempt {attempt} of {github_run.GH_ATTEMPTS}")
        self.assertIn("b: PASSED in 2 minutes", said)

    def test_a_refusal_in_a_waiting_result_cannot_name_a_letter_just_sent(self):
        """Mail goes first now. A result already waiting at that poll can report only earlier letters."""
        self.results.mkdir()
        listed = [practice(name) for name in ("ready", "new")]
        github_run.write_list(self.results, {"request": {"list": listed}})
        pending = self.results / github_run.PENDING_FILE
        github_run.write_record(pending, RUN)
        result = {"name": "ready", "verdict": "PASSED", "job": 1, "mail": "mail not taken: fetch failed"}
        self.gh_state({"artifacts": {"7001": {"part-ready.1.1.1.1": {"part.json": json.dumps(result)}}}})
        self.patch_github(mail=lambda *args: ["new"])
        said = []
        collector = github_run.Collector(self.repo, self.results, self.results / "run-1", "letter", True, said.append)
        self.assertTrue(collector(remote_case.STARTED, self.head, True))
        self.assertIn("mailed to the run: new", said)
        self.assertFalse(any("mail refused by" in line for line in said), said)
        self.assertEqual(mac_list.mail_refusal(self.results, github_run.read_record(pending), ["new"]), ([], ""))

    def test_a_delayed_refusal_still_belongs_to_the_earlier_letter_after_a_restart(self):
        """A broken transfer can move a result past the poll that sent a new letter, or past the sender's restart."""
        run = self.results / "run-1"
        run.mkdir(parents=True)
        listed = [practice(name) for name in ("ready", "earlier", "new")]
        github_run.write_list(self.results, {"request": {"list": listed}})
        pending = self.results / github_run.PENDING_FILE
        github_run.write_record(pending, {**RUN, "mailed": ["earlier"]})
        result = {"name": "ready", "verdict": "PASSED", "job": 1, "began": 10, "mail": "mail not taken: fetch failed"}
        artifact = "part-ready.1.1.1.1"
        self.gh_state({"artifacts": {"7001": {artifact: {"part.json": json.dumps(result)}}}, "break_off": {artifact: 1}})
        self.now = 60
        said = []
        self.patch_github(mail=lambda *args: ["new"])
        sender = github_run.Collector(self.repo, self.results, run, "letter", True, said.append)
        self.assertFalse(sender(remote_case.STARTED, self.head, True))
        resumed = github_run.Collector(self.repo, self.results, run, "letter", False, said.append)
        self.assertTrue(resumed(remote_case.STARTED, self.head, False))
        self.assertIn("mail refused by Mac 1 for earlier: fetch failed", said)
        self.assertEqual(mac_list.mail_refusal(self.results, github_run.read_record(pending), ["earlier", "new"]),
                         (["earlier"], "fetch failed"))

    def test_a_dry_run_sends_nothing_and_refuses_what_a_send_would(self):
        entries = [{"name": "mac", "kind": "mac-tests", "request": {"classes": ["OneTests"]}}]
        self.assertEqual(self.do("send", self.results, "--dry-run", entries=entries), (1, "mac-list: no such test class: OneTests\n"))
        self.commit("AppTests/OneTests.swift", "final class OneTests: XCTestCase {}")
        self.deals("OneTests")
        status, said = self.do("send", self.results, "--dry-run", entries=entries)
        self.assertEqual(status, 0, said)
        self.assertRegex(said, "^It could be sent. Nothing was. .* a list of 1 part in 1 job on xcode-27: mac.\n$")
        self.commit("build/notes.txt")
        self.assertIn("private paths", self.do("send", self.results, "--dry-run", entries=entries)[1])
        self.assertEqual((self.pushed_refs(), self.results.exists()), ({}, False))

    def test_changes_that_are_not_committed_are_refused(self):
        (self.repo / "new.txt").write_text("new")
        status, said = self.do("send", self.results, entries=[practice("a")])
        self.assertEqual((status, "aren't committed" in said, self.results.exists()), (1, True, False))

    def test_a_file_without_a_list_is_refused(self):
        empty = self.folder / "empty.json"
        empty.write_text("{}")
        broken = self.folder / "broken.json"
        broken.write_text('{"list": [}')
        for command, path, why in (("send", empty, "has no list"), ("add", empty, "has no list"), ("add", self.folder / "none.json", "No such file"),
                                   ("send", broken, "broken.json is no JSON: ")):
            with self.subTest(command=command, path=path.name):
                status, said = self.do(command, path, self.results)
                self.assertEqual((status, why in said, said.startswith("mac-list: ")), (1, True, True), said)

    def test_whoever_adds_parts_hears_who_will_send_them(self):
        self.results.mkdir()
        github_run.write_list(self.results, github_run.request_key(self.repo, self.head, {"list": [practice("a")]}))
        status, said = self.do("add", self.results, entries=[practice("b")])
        self.assertEqual((status, "No sender is at work" in said), (3, True))
        with github_run.sender_at_work(self.results):
            status, said = self.do("add", self.results, "--before", "a", entries=[practice("c")])
            self.assertEqual((status, "in its next one" in said), (0, True))
            github_run.write_record(self.results / github_run.PENDING_FILE, RUN)
            status, said = self.do("add", self.results, entries=[practice("d")])
            self.assertEqual((status, "mails them to its run" in said), (0, True))
        self.assertEqual([entry["name"] for entry in github_run.read_list(self.results)["request"]["list"]], ["c", "a", "b", "d"])

    def commit_fake_iphone_scripts(self):
        """Commits minimal Scripts/agents files with made-up iPhone classes, times, and runner limits."""
        ios_ui_tests_code = (
            "UI = ['AlphaUITests', 'BetaUITests', 'GammaUITests', 'DeltaUITests']\n"
            "TIMES = {name: 1500.0 for name in UI}\n"
            "def wanted(req):\n"
            "    named = [n for n in req.get('ios_ui_classes', []) if n in UI]\n"
            "    return named or (list(UI) if req.get('ios_ui') else [])\n"
            "def slice_for(classes, number, count):\n"
            "    return [c for i, c in enumerate(classes) if i % count == number - 1] if count > 1 else list(classes)\n"
            "def estimated_seconds(classes):\n"
            "    return {c: TIMES[c] for c in classes}\n"
            "def ui_classes():\n"
            "    return list(UI)\n"
        )
        run_on_runner_code = (
            "import sys\nfrom pathlib import Path\n"
            "sys.path.insert(0, str(Path(__file__).resolve().parent))\n"
            "import ios_ui_tests\n"
        )
        self.commit("TextMouthiOSUITests/AlphaUITests.swift", "final class AlphaUITests: TextMouthUITestCase {}")
        self.commit("Scripts/agents/ios_ui_tests.py", ios_ui_tests_code)
        self.commit("Scripts/agents/run-on-runner.py", run_on_runner_code)
        self.head = self.commit("Scripts/agents/run-ios-ui-tests.py", "DEFAULT_LIMIT_MINUTES = 40\nSTEP_BUDGET_MINUTES = 54\n")
        return self.head

    def test_send_and_add_refuse_an_iphone_part_past_runner_limits_and_allow_older_versions(self):
        self.commit_fake_iphone_scripts()
        too_big = [{"name": "phone-1", "kind": "iphone-tests", "request": {"ios_ui": True}, "slice": [1, 2]}]
        fits = [{"name": "phone-1", "kind": "iphone-tests", "request": {"ios_ui": True}, "slice": [1, 4]}]
        few = [{"name": "alpha", "kind": "iphone-tests", "request": {"ios_ui_classes": ["AlphaUITests"]}}]
        # send --dry-run refuses 2 pieces (proposing 4), accepts 4 pieces, and accepts a few classes.
        status, said = self.do("send", self.results, "--dry-run", entries=too_big)
        self.assertEqual(status, 1, said)
        self.assertEqual(said, "mac-list: phone-1 would be cut off: its interface tests are estimated at 55.0 minutes "
                               "(limit 40), so use at least 4 pieces.\n")
        for ok in (fits, few):
            status, said = self.do("send", self.results, "--dry-run", entries=ok)
            self.assertEqual(status, 0, said)
            self.assertIn("It could be sent.", said)
        # add refuses 2 pieces and accepts 4 pieces.
        self.results.mkdir()
        github_run.write_list(self.results, github_run.request_key(self.repo, self.head, {"list": [practice("a")]}))
        status, said = self.do("add", self.results, entries=too_big)
        self.assertEqual(status, 1, said)
        self.assertIn("so use at least 4 pieces", said)
        status, said = self.do("add", self.results, entries=fits)
        self.assertEqual(status, 3, said)  # no sender is at work, so exit 3 after adding
        self.assertIn("Added: phone-1.", said)
        # An older version whose scripts lack the limits is let through with a line saying it wasn't checked.
        older = self.commit("Scripts/agents/run-ios-ui-tests.py", "# older version without limits\n")
        self.head = older
        status, said = self.do("send", self.results, "--dry-run", entries=too_big)
        self.assertEqual(status, 0, said)
        self.assertIn("phone-1: not checked against the iPhone runner's time limits", said)
        status, said = self.do("add", self.results, "--version", older, entries=[{**too_big[0], "name": "phone-old"}])
        self.assertEqual(status, 3, said)
        self.assertIn("phone-old: not checked against the iPhone runner's time limits", said)

    def test_send_and_add_refuse_a_unit_candidate_without_the_minutes_for_its_build(self):
        self.commit_fake_iphone_scripts()
        short = [{"name": "units", "kind": "iphone-tests", "request": {"candidate": "unit"}, "minutes": 100}]
        status, said = self.do("send", self.results, "--dry-run", entries=short)
        self.assertEqual(status, 1, said)
        self.assertIn("units: a unit candidate needs 150 minutes or more, not 100", said)
        self.results.mkdir()
        github_run.write_list(self.results, github_run.request_key(self.repo, self.head, {"list": [practice("a")]}))
        status, said = self.do("add", self.results, entries=short)
        self.assertEqual(status, 1, said)
        self.assertIn("units: a unit candidate needs 150 minutes or more, not 100", said)

    def test_send_refuses_an_iphone_part_whose_unit_tests_would_be_cut_off_under_old_rule(self):
        # An older runner without divide_step_time refuses 4 pieces of Dec 25 numbers (35.56m UI + 5.52m unit each) and proposes 5.
        ios_ui_tests_code = (
            "UI = [f'Screen{i:02d}UITests' for i in range(20)]\n"
            "UNIT = [f'Core{i:02d}Tests' for i in range(20)]\n"
            "TIMES = {**{n: 35.56 * 60 / 5 for n in UI}, **{n: 5.52 * 60 / 5 for n in UNIT}}\n"
            "def wanted(req):\n"
            "    return [*UNIT, *UI] if req.get('ios_ui') else []\n"
            "def slice_for(classes, number, count):\n"
            "    return [c for i, c in enumerate(classes) if i % count == number - 1] if count > 1 else list(classes)\n"
            "def estimated_seconds(classes):\n"
            "    return {c: TIMES[c] for c in classes}\n"
            "def ui_classes():\n"
            "    return list(UI)\n"
        )
        run_on_runner_code = (
            "import sys\nfrom pathlib import Path\n"
            "sys.path.insert(0, str(Path(__file__).resolve().parent))\n"
            "import ios_ui_tests\n"
        )
        self.commit("Scripts/agents/ios_ui_tests.py", ios_ui_tests_code)
        self.commit("Scripts/agents/run-on-runner.py", run_on_runner_code)
        self.head = self.commit("Scripts/agents/run-ios-ui-tests.py", "DEFAULT_LIMIT_MINUTES = 40\nSTEP_BUDGET_MINUTES = 54\n")
        four = [{"name": "phone-1", "kind": "iphone-tests", "request": {"ios_ui": True}, "slice": [1, 4]}]
        five = [{"name": "phone-1", "kind": "iphone-tests", "request": {"ios_ui": True}, "slice": [1, 5]}]
        status, said = self.do("send", self.results, "--dry-run", entries=four)
        self.assertEqual(status, 1, said)
        self.assertIn("unit tests", said)
        self.assertIn("so use at least 5 pieces", said)
        status, said = self.do("send", self.results, "--dry-run", entries=five)
        self.assertEqual(status, 0, said)
        self.assertIn("It could be sent.", said)


class StatusTests(MacListCase):
    """How a list stands."""

    LIST = [{"name": name, "kind": "speed", "minutes": 30} for name in ("rest", "phone", "sheets", "books", "last")]

    def stands(self, minute, jobs, marks, lost=(), sender=True):
        """What is said `minute` minutes after the run's beginning, of `marks`: (its name without the word, the minute it came up)."""
        self.results.mkdir(exist_ok=True)
        github_run.write_list(self.results, github_run.request_key(self.repo, self.head, {"list": self.LIST}))
        github_run.write_record(self.results / github_run.PENDING_FILE, RUN)
        artifacts = [{"name": name if name.startswith("part") else f"mark-{name}", "created_at": stamp(came)} for name, came in marks]
        self.patch_github(jobs_of=lambda run: jobs, artifacts_of=lambda run: artifacts, failed_jobs=lambda run, conclusion: (list(lost), []))
        with github_run.sender_at_work(self.results) if sender else contextlib.nullcontext():
            return mac_list.lines(self.results, mac_list.seconds_of(stamp(minute)))

    def result(self, name, verdict):
        """The results of a part come to the folder."""
        folder = self.results / "run-1" / name / f"part-{name}.1.1.1.1"
        folder.mkdir(parents=True)
        (folder / "part.json").write_text(json.dumps({"name": name, "verdict": verdict, "minutes": 14, "job": 1, "after": []}))
        # The Finder leaves such a file in a folder it has shown, and it holds no logs.
        (folder.parent / ".DS_Store").touch()
        return folder

    def test_each_mac_and_each_part_has_a_sentence(self):
        folder = self.result("rest", "FAILED")
        said = self.stands(95, [job(3, "queued"), job(1), job(2), {"name": "tests / plan the shards", "status": "completed"}],
                           [("claim-rest.1.1.1.1", 50), ("done-rest.1.1.1.1", 64), ("part-rest.1.1.1.1", 64), ("claim-sheets.1.1.1.2", 65),
                            ("claim-phone.1.2.1.1", 50), ("done-phone.1.2.1.1", 80), ("claim-books.1.2.1.2", 81)])
        times = [mac_list.clock(mac_list.seconds_of(stamp(minute))) for minute in (65, 81)]
        self.assertEqual(said, [
            "2 of 5 parts are done, 2 at work, 1 left.", "Not passed: rest.",
            f"Mac 1 is at sheets since {times[0]}, for 30 minutes.", f"Mac 2 is at books since {times[1]}, for 14 minutes.",
            "Mac 3 isn't there yet.", "rest: FAILED in 14 minutes, on Mac 1, after nothing.", f"The logs of rest: {folder}",
            "phone: done, and its results are on their way.", "Left, the next one first: last.", f"The run: {RUN['url']}"])

    def test_a_race_for_a_part_gives_it_to_the_first_and_the_other_is_between_two(self):
        said = self.stands(52, [job(1), job(2)], [("claim-rest.1.2.1.1", 50), ("claim-rest.1.1.1.1", 51)])
        self.assertIn("Mac 1 is between two parts, or not ready for its first.", said)
        self.assertTrue(any(line.startswith("Mac 2 is at rest since") for line in said))

    def test_done_marks_do_not_hide_a_sender_that_stopped_during_collection(self):
        """Even after every job ended, an outstanding download can still change a verdict."""
        self.LIST = [practice("rest")]
        marks = [("done-rest.1.1.1.1", 5)]
        for downloaded in (False, True):
            with self.subTest(downloaded=downloaded):
                if downloaded:
                    self.result("rest", "PASSED")
                said = self.stands(6, [], marks, sender=False)
                self.assertIn("The pending run may still have results to collect.", said)
                self.assertIn("No sender is at work: send the list again with the same folder.", said)
                self.assertFalse(any("on their way" in line for line in said), said)
                if not downloaded:
                    self.assertIn("rest: done, but its logs have not arrived.", said)

    def test_macs_that_ended_or_never_came_are_told_of_and_when_the_part_of_a_lost_one_can_be_taken(self):
        ended = [job(1, "completed", "success", 70), job(2, "completed", "failure", 60), job(3, "completed", "cancelled", 20)]
        marks = [("claim-rest.1.2.1.1", 50)]
        at = [mac_list.clock(mac_list.seconds_of(stamp(minute))) for minute in (70, 60, 95)]
        said = self.stands(71, ended, marks, lost=[ended[2]["name"]], sender=False)
        self.assertEqual(said[1:6], [
            "No sender is at work: send the list again with the same folder.",
            f"Mac 1 ended at {at[0]}: nothing was left for it.", f"Mac 2 ended at {at[1]}: GitHub says failure.",
            f"It was at rest, which another Mac can take from {at[2]} on.", "Mac 3 never came: GitHub had none free."])
        # Another Mac has taken it since.
        said = self.stands(97, [job(1), *ended[1:]], [*marks, ("claim-rest.2.1.1.3", 96)])
        self.assertTrue(any(line.startswith("Mac 1 is at rest since") for line in said))
        self.assertFalse(any("another Mac can take" in line for line in said))

    def test_of_two_macs_that_claimed_a_part_in_one_second_the_one_that_stayed_is_at_it(self):
        # A Mac's lower number doesn't give it the part: it has gone on to another.
        claims = [("claim-rest.1.1.1.1", 50), ("claim-rest.1.2.1.1", 50), ("claim-sheets.1.1.1.2", 51)]
        said = self.stands(60, [job(1), job(2)], claims)
        for start in ("Mac 1 is at sheets since", "Mac 2 is at rest since"):
            self.assertTrue(any(line.startswith(start) for line in said), said)

    def test_a_folder_without_a_list_is_refused(self):
        status, said = self.do("status", self.folder)
        self.assertEqual((status, said.startswith("mac-list: ")), (1, True))

    def test_a_job_of_the_list_is_known_by_the_name_that_the_workflow_gives_it(self):
        name = re.sub(r"\$\{\{.*?\}\}", "2", list_world.steps_of_the_files()[0]["name"])
        self.assertEqual(mac_list.JOB_NAME.search(f"tests / {name}")[1], "2")

    def test_status_reads_a_list_with_more_than_twenty_parts_across_runs(self):
        self.results.mkdir()
        listed = [practice(f"p{number:02}") for number in range(1, 23)]
        github_run.write_list(self.results, github_run.request_key(self.repo, self.head, {"list": listed}))
        for number in range(1, 10):
            self.result(f"p{number:02}", "PASSED")
        said = mac_list.lines(self.results)
        self.assertEqual(said[0], "9 of 22 parts are done, 0 at work, 13 left.")

    def test_status_reports_a_refused_mail_with_its_parts_until_they_are_taken(self):
        # Recorded refusal in pending.json: names the parts still left and omits ones at work or done.
        said = self.stands(60, [job(1)], [("claim-rest.1.1.1.1", 50)])
        self.assertFalse(any("Mail refused" in line for line in said))
        github_run.write_record(self.results / github_run.PENDING_FILE, {
            **RUN, "mailed": ["sheets", "books"],
            "mail_refused": {"parts": ["sheets", "books"], "reason": "list must hold at most 20 unfinished parts", "job": 1},
        })
        said = mac_list.lines(self.results, mac_list.seconds_of(stamp(60)))
        self.assertIn("Mail refused for sheets, books: list must hold at most 20 unfinished parts.", said)
        # Once Mac 1 takes sheets, only books stays refused.
        self.patch_github(artifacts_of=lambda run: [{"name": "mark-claim-sheets.1.1.1.2", "created_at": stamp(55)}])
        said = mac_list.lines(self.results, mac_list.seconds_of(stamp(60)))
        self.assertIn("Mail refused for books: list must hold at most 20 unfinished parts.", said)
        # Once both are done, no refusal line is shown.
        self.result("sheets", "PASSED")
        self.result("books", "PASSED")
        said = mac_list.lines(self.results, mac_list.seconds_of(stamp(60)))
        self.assertFalse(any("Mail refused" in line for line in said))
        # Also detected from part.json's "mail" field when pending.json only lists "mailed".
        folder = self.result("rest", "PASSED")
        (folder / "part.json").write_text(json.dumps({
            "name": "rest", "verdict": "PASSED", "minutes": 5, "job": 1, "after": [],
            "mail": "mail not taken: it has a part that needs a Mac, which only the next run gets",
        }))
        github_run.write_record(self.results / github_run.PENDING_FILE, {**RUN, "mailed": ["last"]})
        self.patch_github(artifacts_of=lambda run: [])
        said = mac_list.lines(self.results, mac_list.seconds_of(stamp(60)))
        self.assertIn("Mail refused for last: it has a part that needs a Mac, which only the next run gets.", said)


class AddWaitTests(MacListCase):
    """Adding one or more files with --wait as places free up."""

    def write_parts_file(self, filename, *entries):
        """Writes a PARTS.json file in the test folder and returns its path."""
        path = self.folder / filename
        path.write_text(json.dumps({"list": list(entries)}))
        return path

    def seed_list(self, names, with_run=True):
        """Creates a list folder with `names` as practice parts and an optional active run record."""
        self.results.mkdir(exist_ok=True)
        github_run.write_list(self.results, github_run.request_key(self.repo, self.head, {"list": [practice(name) for name in names]}))
        if with_run:
            github_run.write_record(self.results / github_run.PENDING_FILE, RUN)

    def finish_part(self, name):
        """Writes a PASSED result for `name` into the results folder so it frees a place."""
        folder = self.results / "run-1" / name / f"part-{name}.1.1.1.1"
        folder.mkdir(parents=True, exist_ok=True)
        (folder / "part.json").write_text(json.dumps({"name": name, "verdict": "PASSED", "minutes": 2, "job": 1, "after": []}))

    def run_add(self, *words, sleep=None):
        """Runs `mac-list.py add` with an optional stand-in `sleep`; returns (status, output)."""
        before_sleep = mac_list.SLEEP
        if sleep is not None:
            mac_list.SLEEP = sleep
        try:
            return self.do("add", *words)
        finally:
            mac_list.SLEEP = before_sleep

    def list_names(self):
        """The part names currently recorded in the list folder, in order."""
        return [entry["name"] for entry in github_run.read_list(self.results)["request"]["list"]]

    def test_wait_adds_several_files_in_order_as_a_full_list_frees_one_place_at_a_time(self):
        initial = [f"a{number:02}" for number in range(1, 21)]
        self.seed_list(initial)
        files = [self.write_parts_file(f"f{number}.json", practice(f"b{number:02}")) for number in (1, 2, 3)]
        slept, to_finish = [], iter(initial[:3])

        def fake_sleep(seconds):
            """Records the wait and finishes one part so a single place opens."""
            slept.append(seconds)
            self.finish_part(next(to_finish))

        with github_run.sender_at_work(self.results):
            status, said = self.run_add("--wait", *files, self.results, sleep=fake_sleep)
        self.assertEqual(status, 0, said)
        self.assertEqual(slept, [60, 60, 60])
        self.assertEqual(self.list_names(), [*initial, "b01", "b02", "b03"])
        for name in ("b01", "b02", "b03"):
            self.assertIn(f"Added: {name}.", said)

    def test_wait_with_before_places_files_in_order_before_a_waiting_part(self):
        self.seed_list(["a01", "a02", "a03", "a04"])
        f1 = self.write_parts_file("f1.json", practice("b01"))
        f2 = self.write_parts_file("f2.json", practice("b02"))
        self.patch_github(
            jobs_of=lambda run: [job(1)],
            artifacts_of=lambda run: [{"name": "mark-claim-a01.1.1.1.1", "created_at": stamp(10)}],
        )
        with github_run.sender_at_work(self.results):
            status, said = self.run_add("--wait", f1, f2, self.results, "--before", "a03", sleep=lambda s: None)
        self.assertEqual(status, 0, said)
        self.assertEqual(self.list_names(), ["a01", "a02", "b01", "b02", "a03", "a04"])
        self.assertIn("Added: b01 before a03.", said)
        self.assertIn("Added: b02 before a03.", said)

    def test_wait_falls_back_to_front_of_waiting_parts_after_own_when_before_starts_or_ends(self):
        initial = [f"a{number:02}" for number in range(1, 21)]
        self.seed_list(initial)
        files = [self.write_parts_file(f"f{number}.json", practice(f"b{number:02}")) for number in (1, 2, 3)]
        state = {"jobs": [job(1)], "artifacts": [{"name": "mark-claim-a01.1.1.1.1", "created_at": stamp(10)}]}
        self.patch_github(jobs_of=lambda run: state["jobs"], artifacts_of=lambda run: state["artifacts"])
        slept = []

        def fake_sleep(seconds):
            """Advances the run one step per sleep so a02 starts, then ends, then no other part waits."""
            slept.append(seconds)
            if len(slept) == 1:
                # a01 finishes (1 place free) and Mac 1 starts a02: b01 should go before a03.
                self.finish_part("a01")
                state["artifacts"] = [
                    {"name": "mark-done-a01.1.1.1.1", "created_at": stamp(12)},
                    {"name": "mark-claim-a02.1.1.1.2", "created_at": stamp(13)},
                ]
            elif len(slept) == 2:
                # a02 finishes (1 place free) while b01 still waits: b02 should go after b01, before a03.
                self.finish_part("a02")
                state["artifacts"] = [
                    {"name": "mark-done-a01.1.1.1.1", "created_at": stamp(12)},
                    {"name": "mark-done-a02.1.1.1.2", "created_at": stamp(15)},
                ]
            elif len(slept) == 3:
                # All remaining original parts finish and b01 finishes, b02 is at work: no other part waits, so b03 goes at the end.
                for name in [*initial[2:], "b01"]:
                    self.finish_part(name)
                state["artifacts"] = [{"name": "mark-claim-b02.1.1.1.3", "created_at": stamp(20)}]

        with github_run.sender_at_work(self.results):
            status, said = self.run_add("--wait", *files, self.results, "--before", "a02", sleep=fake_sleep)
        self.assertEqual(status, 0, said)
        self.assertEqual(slept, [60, 60, 60])
        names = self.list_names()
        self.assertEqual(names[:5], ["a01", "a02", "b01", "b02", "a03"])
        self.assertEqual(names[-1], "b03")
        self.assertIn("a02 has started; placing before a03", said)
        self.assertIn("a02 has ended; placing before a03", said)
        self.assertIn("a02 has ended; placing at the end (no other part waits)", said)

    def test_wait_ends_with_status_1_when_sender_stops_leaving_earlier_files_added(self):
        initial = [f"a{number:02}" for number in range(1, 21)]
        self.seed_list(initial)
        files = [self.write_parts_file(f"f{number}.json", practice(f"b{number:02}")) for number in (1, 2, 3)]
        # No sender at all: stops immediately with status 1 and adds nothing.
        status, said = self.run_add("--wait", *files, self.results, sleep=lambda s: self.fail("should not sleep"))
        self.assertEqual(status, 1, said)
        self.assertIn("no sender is at work", said)
        for path in files:
            self.assertIn(str(path), said)
        self.assertEqual(self.list_names(), initial)

        # Sender stops while waiting for the second file: first stays added, second and third are named as not added.
        sender = github_run.sender_at_work(self.results)
        sender.__enter__()
        slept = []

        def fake_sleep(seconds):
            """Frees a place for f1 on the first sleep, then ends the sender on the second."""
            slept.append(seconds)
            if len(slept) == 1:
                self.finish_part("a01")
            else:
                sender.__exit__(None, None, None)

        try:
            status, said = self.run_add("--wait", *files, self.results, sleep=fake_sleep)
        finally:
            if len(slept) < 2:
                sender.__exit__(None, None, None)
        self.assertEqual(status, 1, said)
        self.assertEqual(self.list_names(), [*initial, "b01"])
        self.assertIn("no sender is at work", said)
        self.assertIn(f"not added: {files[1]}, {files[2]}", said)

    def test_wait_ends_with_status_1_when_part_name_is_taken_or_version_is_refused(self):
        # Name taken (even when the list is full after f1 fills the 20th place): fails at once without sleeping.
        initial = [f"a{number:02}" for number in range(1, 20)]
        self.seed_list(initial)
        f1 = self.write_parts_file("f1.json", practice("b01"))
        dup = self.write_parts_file("dup.json", practice("a01"))
        f3 = self.write_parts_file("f3.json", practice("b03"))
        with github_run.sender_at_work(self.results):
            status, said = self.run_add("--wait", f1, dup, f3, self.results, sleep=lambda s: self.fail("should not wait on duplicate name"))
        self.assertEqual(status, 1, said)
        self.assertEqual(self.list_names(), [*initial, "b01"])
        self.assertIn("same name", said)
        self.assertIn(f"not added: {dup}, {f3}", said)

        # Refused version (private path): f1 stays added, bad version and later file are reported as not added.
        self.results = self.folder / "results-version"
        self.seed_list(["a01", "a02"])
        private = self.commit("build/secret.txt")
        bad_ver = self.write_parts_file("bad_ver.json", {**practice("b02"), "version": private})
        with github_run.sender_at_work(self.results):
            status, said = self.run_add("--wait", f1, bad_ver, f3, self.results, sleep=lambda s: self.fail("should not sleep"))
        self.assertEqual(status, 1, said)
        self.assertEqual(self.list_names(), ["a01", "a02", "b01"])
        self.assertIn("private paths", said)
        self.assertIn(f"not added: {bad_ver}, {f3}", said)

    def test_without_wait_multiple_files_are_refused(self):
        self.seed_list(["a01"])
        f1 = self.write_parts_file("f1.json", practice("b01"))
        f2 = self.write_parts_file("f2.json", practice("b02"))
        with self.assertRaises(SystemExit) as caught:
            self.run_add(f1, f2, self.results)
        self.assertEqual(caught.exception.code, 2)


class MailOrKeepTests(MacListCase):
    """TL108: keeping added parts for the next run when most Macs have ended, and mailing them with --now or when faster."""

    REAL_ADDED = [25, 30, 35, 40, 45, 50, 55, 60, 30, 40, 50, 60]

    def part(self, name, minutes):
        """A practice part whose `minutes` limit is `minutes`."""
        return {"name": name, "kind": "practice", "minutes": minutes, "request": {"seconds": 1}}

    def five_jobs(self, *, active_count=1, now_minute=130):
        """Five list jobs as GitHub returns them: `active_count` in progress (started at minute 0), one never came
        when `active_count < 5`, and the rest completed."""
        jobs = []
        for number in range(1, 6):
            if number <= active_count:
                jobs.append({"name": f"tests / work through the list (job {number} of 5)", "id": number,
                             "status": "in_progress", "conclusion": None, "started_at": stamp(0), "steps": [{}]})
            elif number == 5:
                jobs.append({"name": f"tests / work through the list (job {number} of 5)", "id": number,
                             "status": "completed", "conclusion": "cancelled", "completed_at": stamp(18), "steps": []})
            else:
                jobs.append({"name": f"tests / work through the list (job {number} of 5)", "id": number,
                             "status": "completed", "conclusion": "success", "completed_at": stamp(now_minute - 10), "steps": [{}]})
        return jobs

    def seed_running(self, initial, jobs, artifacts, *, now_minute=130, list_jobs=5):
        """Sets up a running list folder with `initial` parts, `jobs`, `artifacts`, and clock at `now_minute`."""
        self.results.mkdir(exist_ok=True)
        request = {"list_jobs": list_jobs, "list": initial}
        key = github_run.request_key(self.repo, self.head, request)
        github_run.write_list(self.results, key)
        github_run.write_record(self.results / github_run.PENDING_FILE, {**RUN, "request": request})
        self.now = mac_list.seconds_of(stamp(now_minute))
        self.patch_github(jobs_of=lambda run: jobs, artifacts_of=lambda run: artifacts)

    def test_pure_decision_covers_real_case_ordinary_urgent_and_before_short_part(self):
        sl = github_run.shared_list
        # Real case (Dec 26): 5 Macs asked for, 1 at work with 40m to go and 200m left of 330, 12 parts of 25..60m added -> kept.
        real = sl.mail_or_keep([sl.ActiveMac(40, 200)], [], self.REAL_ADDED, 5)
        self.assertEqual((real.mail, real.kept_minutes, real.mailed_minutes), (False, 185, 315))

        # Ordinary case: all 5 Macs at work -> mailed (avoids waiting for all 5 to end plus 10m rebuild).
        all_five = [sl.ActiveMac(20 + 5 * i, 290) for i in range(5)]
        ordinary = sl.mail_or_keep(all_five, [], self.REAL_ADDED, 5)
        self.assertTrue(ordinary.mail)
        self.assertLess(ordinary.mailed_minutes, ordinary.kept_minutes)

        # One short urgent part with 1 Mac at work -> mailed (55m vs 65m).
        urgent = sl.mail_or_keep([sl.ActiveMac(40, 200)], [], [15], 5)
        self.assertEqual((urgent.mail, urgent.mailed_minutes, urgent.kept_minutes), (True, 55, 65))

        # Short part placed --before a long waiting list -> mailed (55m vs 185m), whereas at the end -> kept (230m vs 245m).
        long_wait = [60] * 6
        ahead = sl.mail_or_keep([sl.ActiveMac(40, 200)], long_wait, [15], 5, before=0)
        self.assertEqual((ahead.mail, ahead.mailed_minutes, ahead.kept_minutes), (True, 55, 185))
        at_end = sl.mail_or_keep([sl.ActiveMac(40, 200)], long_wait, [15], 5)
        self.assertEqual((at_end.mail, at_end.kept_minutes, at_end.mailed_minutes), (False, 230, 245))

        # A long batch placed --before a waiting part is still kept when a new run finishes it sooner.
        long_ahead = sl.mail_or_keep([sl.ActiveMac(40, 200)], [30], [40] * 12, 5, before=0)
        self.assertEqual((long_ahead.mail, long_ahead.kept_minutes, long_ahead.mailed_minutes), (False, 200, 290))

    def test_real_case_keeps_twelve_parts_and_subsequent_short_part_still_mails_alone(self):
        # Job 1 started at 0, claimed 60m part `busy` at 110; at minute 130 it has 40m to go and 200m left of 330.
        jobs = self.five_jobs(active_count=1, now_minute=130)
        artifacts = [{"name": "mark-claim-busy.1.1.1.1", "created_at": stamp(110)}]
        self.seed_running([self.part("busy", 60)], jobs, artifacts, now_minute=130)
        twelve = [self.part(f"s{i:02}", m) for i, m in enumerate(self.REAL_ADDED, 1)]

        # `add` asks GitHub nothing and leaves the decision to the sender.
        with github_run.sender_at_work(self.results):
            status, said = self.do("add", self.results, entries=twelve)
        self.assertEqual((status, self.gh_calls()), (0, []), said)
        self.assertIn("The sender mails them to its run, or keeps them for the next one if that is sooner; its log says which.", said)

        # Collector judges them once, keeps them in memory, logs both times, and omits them from mail().
        sent, logged = [], []
        self.patch_github(mail=lambda cwd, run_id, commit, listed, done, msg: (sent.append([e["name"] for e in listed]), [])[1])
        collector = github_run.Collector(self.repo, self.results, self.results / "run-1", "letter", True, logged.append)
        collector(remote_case.STARTED, self.head, True)
        self.assertEqual(sent, [["busy"]], "kept parts are omitted from what mail() sees")
        self.assertEqual(sum("kept for the next run:" in line for line in logged), 1, logged)
        self.assertTrue(any("185 minutes in a new run vs 315 if mailed" in line for line in logged), logged)

        # A short urgent part added next is judged without the 12 already-kept parts, so it is mailed alone.
        with github_run.sender_at_work(self.results):
            status, said = self.do("add", self.results, entries=[self.part("urgent", 15)])
        self.assertEqual(status, 0, said)
        self.patch_github(mail=lambda cwd, run_id, commit, listed, done, msg: (sent.append([e["name"] for e in listed]), ["urgent"])[1])
        collector(remote_case.STARTED, self.head, True)
        self.assertEqual(sent[-1], ["busy", "urgent"], "only the urgent part is mailed; the 12 kept parts stay for run 2")
        self.assertTrue(any("mailed to the run: urgent (1 of 5 Macs at work: about 55 minutes if mailed vs 65 in a new run)" in line
                            for line in logged), logged)

    def test_ordinary_all_five_macs_at_work_mails_with_both_times(self):
        jobs = self.five_jobs(active_count=5, now_minute=40)
        initial = [self.part(f"p{i}", 60) for i in range(1, 6)]
        artifacts = [{"name": f"mark-claim-p{i}.1.{i}.1.1", "created_at": stamp(5 * i)} for i in range(1, 6)]
        self.seed_running(initial, jobs, artifacts, now_minute=40)
        twelve = [self.part(f"s{i:02}", m) for i, m in enumerate(self.REAL_ADDED, 1)]

        with github_run.sender_at_work(self.results):
            self.assertEqual(self.do("add", self.results, entries=twelve)[0], 0)
        sent, logged = [], []
        self.patch_github(mail=lambda cwd, run_id, commit, listed, done, msg: (
            sent.append([e["name"] for e in listed]), [e["name"] for e in twelve])[1])
        collector = github_run.Collector(self.repo, self.results, self.results / "run-1", "letter", True, logged.append)
        collector(remote_case.STARTED, self.head, True)
        self.assertEqual(sent, [[*(e["name"] for e in initial), *(e["name"] for e in twelve)]])
        self.assertTrue(any("mailed to the run:" in line and "5 of 5 Macs at work: about " in line
                            and "minutes if mailed vs " in line for line in logged), logged)

    def test_a_job_that_still_waits_for_a_mac_is_not_counted_as_at_work(self):
        jobs = self.five_jobs(active_count=1, now_minute=40)
        jobs[1:] = [{**each, "status": "queued", "conclusion": None, "completed_at": None} for each in jobs[1:]]
        self.seed_running([self.part("busy", 60)], jobs, [{"name": "mark-claim-busy.1.1.1.1", "created_at": stamp(5)}],
                          now_minute=40)
        request = {"list_jobs": 5, "list": [self.part("busy", 60), self.part("more", 15)]}
        _, at_work, total = github_run.evaluate_mail(self.results, RUN["run_id"], request, ["more"])
        self.assertEqual((at_work, total), (1, 5))

    def test_before_short_part_is_mailed_ahead_of_long_waiting_list(self):
        jobs = self.five_jobs(active_count=1, now_minute=130)
        initial = [self.part("busy", 60), *(self.part(f"w{i}", 60) for i in range(1, 7))]
        artifacts = [{"name": "mark-claim-busy.1.1.1.1", "created_at": stamp(110)}]
        self.seed_running(initial, jobs, artifacts, now_minute=130)

        with github_run.sender_at_work(self.results):
            self.assertEqual(self.do("add", self.results, "--before", "w1", entries=[self.part("urgent", 15)])[0], 0)
        logged = []
        self.patch_github(mail=lambda *args: ["urgent"])
        collector = github_run.Collector(self.repo, self.results, self.results / "run-1", "letter", True, logged.append)
        collector(remote_case.STARTED, self.head, True)
        self.assertTrue(any("mailed to the run: urgent (1 of 5 Macs at work: about 55 minutes if mailed vs 185 in a new run)" in line
                            for line in logged), logged)

    def test_now_mails_even_when_a_new_run_would_finish_sooner_and_github_error_falls_back_to_mailing(self):
        jobs = self.five_jobs(active_count=1, now_minute=130)
        artifacts = [{"name": "mark-claim-busy.1.1.1.1", "created_at": stamp(110)}]
        self.seed_running([self.part("busy", 60)], jobs, artifacts, now_minute=130)
        twelve = [self.part(f"s{i:02}", m) for i, m in enumerate(self.REAL_ADDED, 1)]

        with github_run.sender_at_work(self.results):
            status, said = self.do("add", "--now", self.results, entries=twelve)
        self.assertEqual(status, 0, said)
        self.assertIn("The sender mails them to its run now.", said)

        sent, logged = [], []
        self.patch_github(mail=lambda cwd, run_id, commit, listed, done, msg: (
            sent.append([e["name"] for e in listed]), [e["name"] for e in twelve])[1])
        collector = github_run.Collector(self.repo, self.results, self.results / "run-1", "letter", True, logged.append)
        collector(remote_case.STARTED, self.head, True)
        self.assertEqual(sent, [["busy", *(e["name"] for e in twelve)]])
        self.assertTrue(any("mailed to the run:" in line and "(--now)" in line for line in logged), logged)

        # When GitHub fails while judging a non-forced addition, the sender mails as before TL108.
        with github_run.sender_at_work(self.results):
            self.assertEqual(self.do("add", self.results, entries=[self.part("fallback", 40)])[0], 0)
        self.patch_github(jobs_of=lambda run: (_ for _ in ()).throw(github_run.RemoteFailure("api unavailable")),
                          mail=lambda cwd, run_id, commit, listed, done, msg: (sent.append([e["name"] for e in listed]), ["fallback"])[1])
        collector(remote_case.STARTED, self.head, True)
        self.assertIn("fallback", sent[-1])
        self.assertIn("mailed to the run: fallback", logged)


if __name__ == "__main__":
    unittest.main()
