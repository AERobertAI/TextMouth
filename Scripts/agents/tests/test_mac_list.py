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
        self.assertEqual(said, "mac-list: phone-1 would be cut off: its interface tests are estimated at 47.5 minutes "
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


if __name__ == "__main__":
    unittest.main()
