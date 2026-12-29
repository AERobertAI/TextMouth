"""Tests of `mac-list.py relist` (TL115): a new plan for a run at work, by the letter that ends a run.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_relist.py

The run's first commit and its letters go to a bare repository in the temporary folder, and GitHub's answers about jobs and marks are
made up, as in test_mac_list.py.
"""
import contextlib
import io
import json
import unittest

import remote_case
import github_run  # noqa: E402
import shared_list  # noqa: E402
from test_mac_list import RUN, MacListCase, job, stamp  # noqa: E402


def part(name, minutes=30):
    """A part that only waits, with `minutes` at most."""
    return {"name": name, "kind": "practice", "minutes": minutes, "request": {"seconds": 1}}


def names(entries):
    """The names of `entries`."""
    return [entry["name"] for entry in entries]


class RelistCase(MacListCase):
    """A run at work: the parts a, b, c and d, of which Mac 1 is at a, and Mac 2 has none yet."""

    def setUp(self):
        super().setUp()
        # The last is for a Mac, so that the run is on Macs.
        self.listed = [*(part(name) for name in "abc"), {"name": "d", "kind": "speed", "minutes": 30}]
        self.results.mkdir()
        self.request = {"list_jobs": 2, "list": self.listed}
        key = github_run.request_key(self.repo, self.head, self.request)
        github_run.write_list(self.results, key)
        # The first commit of the run, and its record.
        self.first = github_run.commit_with_request(self.repo, self.head, self.request, "Test build: list")
        self.git("push", "-q", str(self.remote), f"{self.first}:refs/heads/TestBuild")
        github_run.write_record(self.results / github_run.PENDING_FILE,
                                {**key, **RUN, "commit": self.first, "request": self.request})
        self.marks = [{"name": "mark-claim-a.1.1.1.1", "created_at": stamp(0)}]
        self.now = mac_time(10)
        self.patch_github(active_runs=lambda: [{"databaseId": 7001}], run_can_end=lambda cwd, commit: True,
                          jobs_of=lambda run: [job(1), job(2)], artifacts_of=lambda run: self.marks,
                          WALL_TIME=lambda: self.now)

    def relist(self, *plan, do=False):
        """Runs the command with `plan`; returns its exit status and what it printed."""
        path = self.folder / "plan.json"
        path.write_text(json.dumps({"list": list(plan)}), encoding="utf-8")
        return self.do("relist", path, self.results, *(["--do"] if do else []))

    def tip(self):
        """The request of TestBuild's last commit."""
        return json.loads(self.git("show", f"refs/heads/TestBuild:{github_run.REQUEST_PATH}", cwd=self.remote))

    def own(self):
        """The folder's list."""
        return github_run.read_list(self.results)

    def heard(self, known):
        """The names that a Mac which holds `known` goes on with, after the letter at the branch's tip."""
        listed = shared_list.from_letter(self.tip(), 7001, known)
        return [name for name in names(listed) if name != "a"]


def mac_time(minute):
    """The time `minute` minutes after the run's beginning, in seconds since 1970."""
    return shared_list.seconds_of(stamp(minute))


class PlanTests(RelistCase):
    """What a plan does."""

    def test_without_do_it_says_what_every_mac_does_next_and_changes_nothing(self):
        before, listed = self.pushed_refs(), self.own()
        status, said = self.relist("c", "b")
        self.assertEqual(status, 0, said)
        self.assertIn("New names: b is now b-r2.", said)
        self.assertIn("Left out: d.", said)
        self.assertIn("Every Mac goes on with these 2, the next one first: c, b-r2.", said)
        self.assertIn("Mac 2 takes c.", said)
        self.assertIn("Mac 1 is at a, and then takes b-r2.", said)
        self.assertIn("Nothing was changed.", said)
        self.assertEqual((self.pushed_refs(), self.own()), (before, listed))

    def test_the_letter_ends_the_run_with_the_plans_order_and_the_folder_agrees(self):
        status, said = self.relist("c", "b", do=True)
        self.assertEqual(status, 0, said)
        self.assertIn("The sender mails nothing more to this run, and goes on collecting.", said)
        letter = self.tip()
        self.assertEqual((letter["mail_to"], letter[shared_list.END_KEY], names(letter["list"])), ("7001", True, ["a", "c", "b-r2"]))
        self.assertEqual(self.heard(self.listed), ["c", "b-r2"])
        own = self.own()
        self.assertEqual(names(own["request"]["list"]), ["a", "c", "b-r2"])
        self.assertEqual(own[github_run.LEFT_OUT_KEY], ["b", "d"])
        self.assertEqual(own[github_run.ENDED_KEY], {"run": 7001, "listed": ["a", "c", "b-r2"], "spent": ["a"]})
        # A sender that is started again with the list's first file agrees, and so does the record of its run.
        kept, pending = github_run.check_list_folder(self.results, github_run.request_key(self.repo, self.head, self.request))
        self.assertEqual(names(pending["request"]["list"]), ["a", "c"])
        status, said = self.do("status", self.results)
        self.assertIn("Left out by a new plan: d.", said)

    def test_a_part_keeps_its_name_while_every_mac_gets_it_in_the_plans_order(self):
        status, said = self.relist("b", "d", part("e"), do=True)
        self.assertEqual(status, 0, said)
        self.assertEqual(names(self.tip()["list"]), ["a", "b", "d", "e"])
        self.assertNotIn("New names", said)

    def test_a_mac_that_has_read_only_an_earlier_letter_gets_the_same_order(self):
        """An ordinary letter put x before b; a Mac at a long part knows nothing of it."""
        later = [self.listed[0], part("x"), *self.listed[1:]]
        github_run.write_list(self.results, {**self.own(), "request": {**self.request, "list": later}})
        github_run.mail(self.repo, 7001, self.first, later, {}, "Test build: list")
        status, said = self.relist("x", "b", do=True)
        self.assertEqual(status, 0, said)
        wanted = names(self.tip()["list"])[1:]
        self.assertEqual((self.heard(self.listed), self.heard(later)), (wanted, wanted))
        self.assertEqual(wanted, ["x", "b-r2"])

    def test_a_part_that_only_gets_a_new_name_is_not_checked_again(self):
        checked = []
        self.patch_github(check_added=lambda cwd, tree, request, added: checked.append([each.name for each in added]))
        self.assertEqual(self.relist("c", "b", part("new", 20), do=True)[0], 0)
        self.assertEqual(names(self.tip()["list"]), ["a", "c", "b-r2", "new"])
        self.assertEqual(checked, [["new"]])

    def test_a_second_plan_takes_the_next_free_number(self):
        self.assertEqual(self.relist("c", "b", do=True)[0], 0)
        status, said = self.relist("b-r2", "c", do=True)
        self.assertEqual(status, 0, said)
        self.assertEqual(names(self.tip()["list"]), ["a", "b-r2", "c-r2"])

    def test_a_part_that_a_mac_took_a_moment_ago_stays(self):
        self.marks.append({"name": "mark-claim-b.1.2.1.1", "created_at": stamp(10)})
        status, said = self.relist("c", "b", do=True)
        self.assertEqual(status, 0, said)
        self.assertIn("Left as they are, since they are done or at work: b.", said)
        self.assertEqual(names(self.tip()["list"]), ["a", "b", "c"])

    def test_more_than_twenty_may_wait_and_add_and_status_still_work(self):
        plan = ["b", "c", "d", *(part(f"n{number:02}") for number in range(22))]
        status, said = self.relist(*plan, do=True)
        self.assertEqual(status, 0, said)
        self.assertEqual(len(self.tip()["list"]), 26)
        self.assertEqual(self.do("status", self.results)[0], 0)

    def test_what_is_added_after_a_plan_is_said_to_wait_for_the_next_run(self):
        self.assertEqual(self.relist("b", do=True)[0], 0)
        with github_run.sender_at_work(self.results):
            status, said = self.do("add", self.results, entries=[part("z")])
        self.assertEqual(status, 0, said)
        self.assertIn("This run takes no more letters, so they wait for the next run.", said)

    def test_the_sender_collects_a_left_out_part_in_case_a_mac_took_it(self):
        self.assertEqual(self.relist("b", do=True)[0], 0)
        asked = []
        self.patch_github(download_parts=lambda run, folder, wanted, *more, **also: asked.append(wanted) or [],
                          mail=lambda *a, **k: self.fail("an ended run gets no letter"))
        collector = github_run.Collector(self.repo, self.results, self.results / "run-1", "letter", True, lambda text: None)
        collector(remote_case.STARTED, self.first, True)
        self.assertEqual(asked, [{"a", "b", "c", "d"}])

    def test_a_new_run_gets_no_more_parts_than_a_request_may_hold(self):
        self.assertEqual(self.relist("b", "c", "d", *(part(f"n{number:02}") for number in range(22)), do=True)[0], 0)
        github_run.write_record(self.results / github_run.PENDING_FILE, None)
        sent = []

        def run_remotely(cwd, parent, request, *more, **also):
            sent.append(names(request["list"]))
            raise github_run.RemoteFailure("enough")

        self.patch_github(run_remotely=run_remotely, check_workflows=lambda *a, **k: None)
        with contextlib.redirect_stdout(io.StringIO()), self.assertRaisesRegex(github_run.RemoteFailure, "enough"):
            github_run.run_list(self.repo, self.head, self.request, self.results, "Test build", progress=lambda text: None)
        self.assertEqual((len(sent[0]), sent[0][:2]), (shared_list.MOST_PARTS, ["a", "b"]))


class RefusalTests(RelistCase):
    """What a plan may not do. Nothing is written or pushed then."""

    def test_a_part_that_needs_a_mac_in_a_run_of_practice_parts(self):
        request = {"list": [part("a"), part("b")]}
        first = github_run.commit_with_request(self.repo, self.head, request, "Test build: list")
        self.git("push", "-q", "--force", str(self.remote), f"{first}:refs/heads/TestBuild")
        github_run.write_list(self.results, github_run.request_key(self.repo, self.head, request))
        github_run.write_record(self.results / github_run.PENDING_FILE, {**RUN, "commit": first, "request": request})
        self.refused("needs a Mac", "b", {"name": "s", "kind": "speed"})

    def refused(self, words, *plan):
        """The plan is refused with `words`, and nothing changes."""
        before = self.pushed_refs(), self.own()
        status, said = self.relist(*plan, do=True)
        self.assertEqual(status, 1, said)
        self.assertIn(words, said)
        self.assertEqual((self.pushed_refs(), self.own()), before)

    def test_no_part_for_a_mac_that_ends_its_part(self):
        self.refused("it would end for good", "a")

    def test_no_part_that_fits_the_time_a_mac_has_left(self):
        self.now = mac_time(280)
        self.refused("that fits the", part("long", 120))

    def test_a_name_the_list_does_not_have_or_has_twice(self):
        self.refused("the list has no part z", "z")
        self.refused("names b twice", "b", "b")

    def test_a_done_part_with_other_content(self):
        self.refused("give the changed part another name", part("a", 45), "b")

    def test_a_new_part_is_checked_as_send_checks_it(self):
        self.refused("no such test class: NoSuchTests",
                     {"name": "m", "kind": "mac-tests", "request": {"classes": ["NoSuchTests"]}})

    def test_another_run_on_the_branch(self):
        self.patch_github(active_runs=lambda: [{"databaseId": 7002}])
        self.refused("are 7002, not 7001 alone", "b")

    def test_a_folder_without_a_run(self):
        github_run.write_record(self.results / github_run.PENDING_FILE, None)
        self.refused("has no run at work", "b")

    def test_a_push_that_fails_leaves_the_folder_as_it_was(self):
        def failing(cwd, made):
            raise github_run.RemoteFailure("the mail was not pushed: somebody came first")

        self.patch_github(push_letter=failing)
        pending = (self.results / github_run.PENDING_FILE).read_text()
        self.refused("somebody came first", "b")
        self.assertEqual(json.loads((self.results / github_run.PENDING_FILE).read_text()), json.loads(pending))


if __name__ == "__main__":
    unittest.main()
