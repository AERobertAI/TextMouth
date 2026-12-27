"""Tests of github_run.py: pushing a request to TestBuild, finding its run, and bringing the results back.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Nothing reaches GitHub (see remote_case.py): the push goes to a bare repository in a
temporary folder, `gh` is a stand-in, and the clock is pretend, so no test waits.
"""
import contextlib
import functools
import json
import os
import queue
import subprocess
import sys
import threading
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest import mock

# remote_case puts the scripts' folder on the path, so it is imported first.
from remote_case import (FAILING_LOG, FAILING_SUMMARY, PASSING_LOG, PASSING_SUMMARY, STARTED, RemoteTestCase,
                         results)
import github_run  # noqa: E402

REQUEST = {"areas": ["stats"], "classes": ["FooTests"], "full": False}


class CommitWithRequestTests(RemoteTestCase):
    """The commit that is pushed holds the parent's tree plus the request, and nothing else."""

    def test_the_next_test_gets_clean_repositories_without_repeating_git_setup(self):
        """A changed checkout and a push in one case must not enter the next case."""
        later = self.commit("later.txt")
        self.git("push", "-q", str(self.remote), f"{later}:refs/heads/TestBuild")
        other = type(self)()
        self.addCleanup(other.doCleanups)
        with mock.patch.object(other, "git", side_effect=AssertionError("repeated repository setup")):
            other.setUp()
        self.assertEqual(other.git("rev-parse", "HEAD"), self.head)
        self.assertEqual(other.git("status", "--porcelain"), "")
        self.assertFalse((other.repo / "later.txt").exists())
        self.assertEqual(other.pushed_refs(), {})

    def test_the_commit_adds_only_the_request_file_on_top_of_the_parent(self):
        commit = github_run.commit_with_request(self.repo, self.head, REQUEST, "Test build: x")
        self.assertEqual(self.git("rev-parse", f"{commit}^"), self.head, "the parent should be the only parent")
        changed = self.git("diff", "--name-status", self.head, commit).splitlines()
        self.assertEqual(changed, [f"A\t{github_run.REQUEST_PATH}"])
        self.assertEqual(json.loads(self.git("show", f"{commit}:{github_run.REQUEST_PATH}")), REQUEST)

    def test_making_the_commit_changes_neither_the_working_tree_nor_the_index_nor_the_branch(self):
        (self.repo / "untracked.txt").write_text("not tracked\n")
        before = (self.git("status", "--porcelain"), self.git("rev-parse", "HEAD"), self.git("ls-files"))
        github_run.commit_with_request(self.repo, self.head, REQUEST, "Test build: x")
        self.assertEqual((self.git("status", "--porcelain"), self.git("rev-parse", "HEAD"), self.git("ls-files")),
                         before)
        self.assertFalse((self.repo / github_run.REQUEST_PATH).exists())

    def test_an_untracked_file_is_not_in_the_commit(self):
        (self.repo / "untracked.txt").write_text("secret\n")
        commit = github_run.commit_with_request(self.repo, self.head, REQUEST, "Test build: x")
        self.assertNotIn("untracked.txt", self.git("ls-tree", "-r", "--name-only", commit))


class PushTests(RemoteTestCase):
    """The push goes to TestBuild, forced, and to nothing else."""

    def test_the_push_makes_only_the_branch_testbuild_at_the_commit(self):
        commit = github_run.commit_with_request(self.repo, self.head, REQUEST, "Test build: x")
        github_run.push(self.repo, commit)
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": commit})
        self.assertEqual(self.pushed_request(commit), REQUEST)

    def test_a_second_push_replaces_the_first_even_when_it_is_not_a_descendant(self):
        first = github_run.commit_with_request(self.repo, self.head, REQUEST, "Test build: first")
        github_run.push(self.repo, first)
        later = self.commit("later.txt")
        self.git("reset", "-q", "--hard", self.head)  # The next send starts again from the base.
        second = github_run.commit_with_request(self.repo, self.head, {**REQUEST, "areas": ["logs"]}, "second")
        self.assertNotEqual(first, second)
        github_run.push(self.repo, second)
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": second})
        self.assertNotEqual(later, second)

    def test_a_tree_holding_a_private_path_is_refused_and_nothing_is_pushed(self):
        for private in ("build/lists/x.json", "humanQuestions/2026-11-09.md",
                        "humanReports/tokens.md"):
            with self.subTest(private=private):
                parent = self.commit(private)
                commit = github_run.commit_with_request(self.repo, parent, REQUEST, "Test build: x")
                with self.assertRaises(github_run.RemoteFailure) as caught:
                    github_run.push(self.repo, commit)
                self.assertIn("private", str(caught.exception))
                self.assertEqual(self.pushed_refs(), {}, "a refused tree must not reach the remote at all")
                self.git("reset", "-q", "--hard", self.head)

    def test_a_push_that_the_remote_refuses_is_a_remote_failure(self):
        self.patch_github(PUSH_REMOTE=str(self.folder / "no-such-remote.git"))
        commit = github_run.commit_with_request(self.repo, self.head, REQUEST, "Test build: x")
        with self.assertRaises(github_run.RemoteFailure) as caught:
            github_run.push(self.repo, commit)
        self.assertIn("push to TestBuild failed", str(caught.exception))

    def test_the_branch_and_the_repository_are_fixed(self):
        self.assertEqual(github_run.BRANCH, "TestBuild")
        self.assertEqual(github_run.REPO, "AERobertAI/TextMouth")


class PrivatePathTests(RemoteTestCase):
    """The review's three cases for the privacy guard, and its neighbours."""

    def refused(self, parent):
        """Pushes a request commit on `parent`; asserts it is refused as private and that nothing reached the remote."""
        commit = github_run.commit_with_request(self.repo, parent, REQUEST, "Test build: x")
        with self.assertRaises(github_run.RemoteFailure) as caught:
            github_run.push(self.repo, commit)
        self.assertIn("private", str(caught.exception))
        self.assertEqual(self.pushed_refs(), {}, "a refused tree must not reach the remote at all")

    def test_names_git_would_quote_are_still_checked(self):
        # git quotes non-ASCII letters and quote marks in `ls-tree --name-only` unless told to use NUL separators.
        for private in ("build/kfx-private/Caf\u00e9.kfx", 'humanReports/a "b".txt', "humanQuestions/line\nbreak.md"):
            with self.subTest(private=private):
                parent = self.commit(private)
                self.refused(parent)
                self.git("reset", "-q", "--hard", self.head)

    def test_a_private_file_in_history_behind_the_tip_is_refused_though_the_tip_no_longer_has_it(self):
        self.commit("build/kfx-private/old.kfx")
        self.git("rm", "-q", "build/kfx-private/old.kfx")
        self.git("commit", "-q", "-m", "remove it again")
        tip = self.git("rev-parse", "HEAD")
        self.assertNotIn("build/kfx-private/old.kfx", self.git("ls-tree", "-r", "--name-only", tip))
        self.refused(tip)

    def test_history_that_origin_already_has_is_not_checked_again(self):
        # The same old commit, once origin's refs hold it, is not something this push would send.
        self.commit("build/kfx-private/old.kfx")
        self.git("rm", "-q", "build/kfx-private/old.kfx")
        self.git("commit", "-q", "-m", "remove it again")
        tip = self.git("rev-parse", "HEAD")
        self.git("update-ref", "refs/remotes/origin/main", tip)
        commit = github_run.commit_with_request(self.repo, tip, REQUEST, "Test build: x")
        github_run.push(self.repo, commit)
        self.assertEqual(list(self.pushed_refs()), ["refs/heads/TestBuild"])

    def test_a_file_named_like_a_private_folder_is_refused_too(self):
        parent = self.commit("build")
        self.refused(parent)

    def test_a_folder_that_only_starts_like_a_private_one_is_fine(self):
        parent = self.commit("builder/notes.txt")
        commit = github_run.commit_with_request(self.repo, parent, REQUEST, "Test build: x")
        github_run.push(self.repo, commit)
        self.assertEqual(list(self.pushed_refs()), ["refs/heads/TestBuild"])

    def test_humanreports_is_ignored_by_version_control_as_a_folder(self):
        ignored = subprocess.run(["git", "check-ignore", "-q", "humanReports/anything.csv"],
                                 cwd=Path(github_run.__file__).resolve().parents[2]).returncode
        self.assertEqual(ignored, 0, "/humanReports/ must be in .gitignore, not only its .md and .txt files")


class WorkflowGuardTests(RemoteTestCase):
    """Once the workflow is on main, no pushed tree may change .github/workflows."""

    WORKFLOW = "name: Test build\non:\n  push:\n    branches: [TestBuild]\npermissions:\n  contents: read\n"

    def main_has_the_workflow(self):
        """Commits the workflow, and makes it origin's main."""
        main = self.commit(github_run.WORKFLOW_FILE, self.WORKFLOW)
        self.git("update-ref", "refs/remotes/origin/main", main)
        return main

    def push_of(self, parent):
        """A request commit on `parent`, pushed; returns nothing or raises."""
        commit = github_run.commit_with_request(self.repo, parent, REQUEST, "Test build: x")
        github_run.push(self.repo, commit)

    def test_a_tree_with_main_s_workflow_may_be_pushed(self):
        self.push_of(self.main_has_the_workflow())
        self.assertEqual(list(self.pushed_refs()), ["refs/heads/TestBuild"])

    def test_a_branch_that_widens_the_workflow_s_permissions_is_refused(self):
        self.main_has_the_workflow()
        widened = self.commit(github_run.WORKFLOW_FILE, self.WORKFLOW.replace("read", "write"))
        with self.assertRaises(github_run.RemoteFailure) as caught:
            self.push_of(widened)
        self.assertIn(".github/workflows and .github/actions differ", str(caught.exception))
        self.assertEqual(self.pushed_refs(), {})

    def test_a_branch_that_changes_a_local_action_the_workflows_run_is_refused(self):
        # The workflows run .github/actions/setup-xcode, so changing it changes what runs on the public repository.
        self.main_has_the_workflow()
        self.commit(".github/actions/setup-xcode/action.yml", "name: a\n")
        self.git("update-ref", "refs/remotes/origin/main", self.git("rev-parse", "HEAD"))
        changed = self.commit(".github/actions/setup-xcode/action.yml", "name: b\n")
        with self.assertRaises(github_run.RemoteFailure) as caught:
            self.push_of(changed)
        self.assertIn(".github/actions/setup-xcode/action.yml", str(caught.exception))
        self.assertEqual(self.pushed_refs(), {})

    def test_a_branch_that_adds_a_local_action_is_refused(self):
        self.main_has_the_workflow()
        added = self.commit(".github/actions/extra/action.yml", "name: x\n")
        with self.assertRaises(github_run.RemoteFailure):
            self.push_of(added)

    def test_a_branch_that_adds_another_workflow_is_refused(self):
        self.main_has_the_workflow()
        added = self.commit(".github/workflows/extra.yml", "on: push\n")
        with self.assertRaises(github_run.RemoteFailure) as caught:
            self.push_of(added)
        self.assertIn("extra.yml", str(caught.exception))

    def test_a_branch_that_removes_the_workflow_is_refused(self):
        self.main_has_the_workflow()
        self.git("rm", "-q", github_run.WORKFLOW_FILE)
        self.git("commit", "-q", "-m", "remove it")
        with self.assertRaises(github_run.RemoteFailure):
            self.push_of(self.git("rev-parse", "HEAD"))

    def test_before_the_workflow_is_on_main_nothing_is_compared(self):
        self.git("update-ref", "refs/remotes/origin/main", self.head)  # main has no workflow yet
        self.push_of(self.commit(github_run.WORKFLOW_FILE, self.WORKFLOW))
        self.assertEqual(list(self.pushed_refs()), ["refs/heads/TestBuild"])

    def test_with_no_origin_main_at_all_nothing_is_compared(self):
        self.push_of(self.commit(github_run.WORKFLOW_FILE, self.WORKFLOW))
        self.assertEqual(list(self.pushed_refs()), ["refs/heads/TestBuild"])

    def test_the_request_file_beside_the_workflows_is_not_a_workflow_change(self):
        self.push_of(self.main_has_the_workflow())  # the commit adds .github/test-request.json
        names = self.git("ls-tree", "-r", "--name-only", self.pushed_refs()["refs/heads/TestBuild"], cwd=self.remote)
        self.assertIn(github_run.REQUEST_PATH, names)


class PushSafetyTests(RemoteTestCase):
    """What keeps a push to one branch of one repository."""

    def test_tags_are_not_pushed_even_when_the_user_asked_git_to_follow_them(self):
        self.git("config", "push.followTags", "true")
        self.git("tag", "-a", "-m", "a release", "v9.9.9", self.head)
        commit = github_run.commit_with_request(self.repo, self.head, REQUEST, "Test build: x")
        github_run.push(self.repo, commit)
        self.assertEqual(list(self.pushed_refs()), ["refs/heads/TestBuild"], "an annotated tag reachable from the commit went too")

    def test_origin_must_be_this_repository(self):
        self.patch_github(PUSH_REMOTE="origin")
        self.git("remote", "add", "origin", str(self.remote))
        commit = github_run.commit_with_request(self.repo, self.head, REQUEST, "Test build: x")
        with self.assertRaises(github_run.RemoteFailure) as caught:
            github_run.push(self.repo, commit)
        self.assertIn("push URL", str(caught.exception))
        self.assertEqual(self.pushed_refs(), {}, "nothing is pushed to a remote that is not this repository")

    def test_the_urls_of_this_repository_pass_the_check(self):
        self.patch_github(PUSH_REMOTE="origin")
        for url in github_run.ORIGIN_URLS:
            with self.subTest(url=url):
                self.git("remote", "remove", "origin") if "origin" in self.git("remote").split() else None
                self.git("remote", "add", "origin", url)
                github_run.check_remote(self.repo)

    def test_a_push_url_that_differs_from_the_fetch_url_is_the_one_checked(self):
        self.patch_github(PUSH_REMOTE="origin")
        self.git("remote", "add", "origin", github_run.ORIGIN_URLS[0])
        self.git("remote", "set-url", "--push", "origin", str(self.remote))
        with self.assertRaises(github_run.RemoteFailure):
            github_run.check_remote(self.repo)


class FindingTheRunTests(RemoteTestCase):
    """The run is found by its commit's SHA and its workflow's name, with a limit."""

    def test_polls_give_the_same_answers_without_a_new_process_for_each_one(self):
        """Compare the fast path with the executable, including a failed call and the repeated last answer."""
        state = {"fail_first": {"list": 1}, "list": [[], [STARTED]], "view": [STARTED]}
        listing = [str(self.gh), "run", "list", "--commit", "e" * 40]
        commands = [listing] * 4 + [[str(self.gh), "run", "view", "7001"]]
        self.gh_state(state)
        expected = [subprocess.run(cmd, capture_output=True, text=True) for cmd in commands]
        calls = self.gh_calls()
        self.gh_state(state)
        with mock.patch.object(subprocess, "run", side_effect=AssertionError("a new process for a poll")):
            for cmd, answer in zip(commands, expected):
                got = github_run.call(cmd)
                self.assertEqual((got.returncode, got.stdout, got.stderr), (answer.returncode, answer.stdout, answer.stderr))
        self.assertEqual(self.gh_calls(), calls)

    def test_the_run_is_found_once_github_has_started_it(self):
        self.gh_state({"list": [[], [], [STARTED]]})
        run = github_run.find_run("a" * 40)
        self.assertEqual(run["databaseId"], 7001)
        self.assertEqual(len(self.pauses), 2, "it should have waited twice for the run to appear")

    def test_the_list_is_asked_for_the_commit_on_the_testbuild_branch_of_the_public_repository(self):
        self.gh_state({"list": [[STARTED]]})
        github_run.find_run("b" * 40)
        call = self.gh_calls()[0]
        self.assertEqual(call[:2], ["run", "list"])
        for flag, value in (("-R", "AERobertAI/TextMouth"), ("--branch", "TestBuild"), ("--commit", "b" * 40)):
            self.assertEqual(call[call.index(flag) + 1], value)

    def test_runs_of_another_commit_or_another_workflow_are_not_ours(self):
        other_sha = {**STARTED, "databaseId": 1, "headSha": "c" * 40}
        other_workflow = {**STARTED, "databaseId": 2, "workflowName": "Check"}
        self.gh_state({"list": [[other_sha, other_workflow, {**STARTED, "databaseId": 3}]]})
        self.assertEqual(github_run.find_run("d" * 40)["databaseId"], 3)

    def test_the_newest_run_of_the_commit_wins(self):
        self.gh_state({"list": [[{**STARTED, "databaseId": 5}, {**STARTED, "databaseId": 9}]]})
        self.assertEqual(github_run.find_run("e" * 40)["databaseId"], 9)

    def test_a_run_that_never_starts_is_a_remote_failure_after_the_limit(self):
        self.gh_state({"list": [[]]})
        with self.assertRaises(github_run.RemoteFailure) as caught:
            github_run.find_run("f" * 40)
        self.assertIn("started no run", str(caught.exception))
        self.assertLessEqual(self.now, github_run.RUN_APPEARS_SECONDS + github_run.POLL_SECONDS)

    def test_gh_failing_is_a_remote_failure_after_a_few_tries(self):
        self.gh_state({"fail": "list"})
        with self.assertRaises(github_run.RemoteFailure) as caught:
            github_run.find_run("a" * 40)
        self.assertIn("gh run list failed", str(caught.exception))
        self.assertEqual(len(self.gh_calls()), github_run.GH_ATTEMPTS, "it should try the whole number of times and no more")
        self.assertEqual(self.pauses, [github_run.GH_RETRY_SECONDS] * (github_run.GH_ATTEMPTS - 1))

    def test_a_dropped_connection_is_tried_again_and_the_run_is_found(self):
        # The wait for a pushed run on November 10, 2026 ended at one "error connecting to api.github.com".
        self.gh_state({"list": [[STARTED]], "fail_first": {"list": 2}})
        self.assertEqual(github_run.find_run("a" * 40)["databaseId"], 7001)
        self.assertEqual(self.pauses, [github_run.GH_RETRY_SECONDS] * 2)

    def test_a_watch_for_a_run_goes_on_after_a_dropped_connection(self):
        done = {"status": "completed", "conclusion": "success", "url": "https://github.example/runs/7001"}
        self.gh_state({"view": [done], "fail_first": {"view": 2}})
        self.assertEqual(github_run.wait_for_run(STARTED)["conclusion"], "success")

    def test_gh_missing_is_a_remote_failure(self):
        self.patch_github(GH=str(self.folder / "no-gh"))
        with self.assertRaises(github_run.RemoteFailure):
            github_run.find_run("a" * 40)

    def test_a_poll_cannot_succeed_after_the_program_loses_execute_permission(self):
        """The in-process stand-in must preserve a failure to start the configured program."""
        self.gh_state({"list": [[STARTED]]})
        self.gh.chmod(0o600)
        with self.assertRaisesRegex(github_run.RemoteFailure, "could not start"):
            github_run.find_run("a" * 40)
        self.assertEqual(self.gh_calls(), [])


class WaitingForTheRunTests(RemoteTestCase):
    """A run is waited for until it completes, and no longer than the limit."""

    def test_it_returns_the_final_state_once_the_run_completes(self):
        done = {"status": "completed", "conclusion": "success", "url": "https://github.example/runs/7001"}
        self.gh_state({"view": [{"status": "in_progress", "conclusion": ""}, done]})
        state = github_run.wait_for_run(STARTED)
        self.assertEqual((state["status"], state["conclusion"]), ("completed", "success"))
        self.assertEqual(len(self.pauses), 2)

    def test_a_run_already_completed_is_not_waited_for(self):
        state = github_run.wait_for_run({**STARTED, "status": "completed", "conclusion": "failure"})
        self.assertEqual(state["conclusion"], "failure")
        self.assertEqual(self.pauses, [])

    def test_a_run_that_does_not_end_in_time_is_a_remote_failure(self):
        self.gh_state({"view": [{"status": "in_progress", "conclusion": ""}]})
        with self.assertRaises(github_run.RemoteFailure) as caught:
            github_run.wait_for_run(STARTED, limit_minutes=10)
        self.assertIn("had not ended after 10 minutes", str(caught.exception))
        self.assertLess(self.now, 10 * 60 + 2 * github_run.POLL_SECONDS, "it should stop soon after the limit")


class LostConnectionTests(RemoteTestCase):
    """TL07: a Mac that loses GitHub for a while keeps watching its run, and collects it when GitHub is back."""

    DONE = {"status": "completed", "conclusion": "success", "url": "https://github.example/runs/7001"}

    def test_a_watch_goes_on_through_many_failed_polls_and_ends_with_the_runs_state(self):
        # Ten failed `gh` calls are two and a half polls, each of which gh_json tried GH_ATTEMPTS times in all.
        self.gh_state({"view": [self.DONE], "fail_first": {"view": 10}})
        told = []
        state = github_run.wait_for_run(STARTED, progress=told.append)
        self.assertEqual(state["conclusion"], "success")
        self.assertGreater(state["lost_minutes"], 0, "the minutes the connection was out are in the answer")
        self.assertTrue(any("lost GitHub" in text for text in told), told)
        self.assertTrue(any("GitHub is back" in text and "minutes" in text for text in told), told)

    def test_a_watch_that_loses_the_connection_for_good_is_a_remote_failure_at_the_runs_limit(self):
        self.gh_state({"fail": "view"})
        with self.assertRaises(github_run.RemoteFailure) as caught:
            github_run.wait_for_run(STARTED, limit_minutes=10)
        self.assertIn("had not ended after 10 minutes", str(caught.exception))
        self.assertIn("could not be asked", str(caught.exception))
        self.assertGreater(self.now, 10 * 60, "it watched until the limit, not 45 seconds")
        self.assertLess(self.now, 10 * 60 + 2 * github_run.POLL_SECONDS + 2 * github_run.GH_ATTEMPTS * github_run.GH_RETRY_SECONDS)

    def test_the_lost_minutes_count_from_the_start_of_the_first_failed_poll(self):
        # Polls begin at 30 s (the pause), 105 s, and 180 s; the third gets through at 210 s after two failed tries.
        # The connection was lost from 30 s, so 180 s = 3.0 minutes (counted from the poll's end, it was 2.2).
        self.gh_state({"view": [self.DONE], "fail_first": {"view": 10}})
        self.assertEqual(github_run.wait_for_run(STARTED)["lost_minutes"], 3.0)

    def test_a_connection_that_never_dropped_adds_no_lost_minutes(self):
        self.gh_state({"view": [self.DONE]})
        self.assertNotIn("lost_minutes", github_run.wait_for_run(STARTED))

    def test_the_download_is_tried_again_after_a_dropped_connection(self):
        self.gh_state({"fail_first": {"download": 2}, "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        self.assertTrue(github_run.download(7001, self.folder / "out"))
        self.assertEqual((self.folder / "out" / "run-summary.txt").read_text(), PASSING_SUMMARY)
        self.assertEqual(self.pauses, [github_run.GH_RETRY_SECONDS] * 2)

    def test_a_download_that_never_gets_through_is_a_remote_failure_not_a_run_without_results(self):
        self.gh_state({"fail": "download"})
        with self.assertRaises(github_run.RemoteFailure):
            github_run.download(7001, self.folder / "out")
        self.assertEqual(len(self.gh_calls()), github_run.GH_ATTEMPTS)

    def test_a_download_that_hangs_once_is_tried_again(self):
        # call() raises RemoteFailure for a gh that does not finish in CALL_SECONDS; that is a failed try, not the end.
        real = github_run.call
        tries = []

        def hangs_once(command, **more):
            tries.append(command)
            if len(tries) == 1:
                raise github_run.RemoteFailure("`gh run download` did not finish in 120 seconds")
            return real(command, **more)

        self.patch_github(call=hangs_once)
        self.gh_state({"download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        self.assertTrue(github_run.download(7001, self.folder / "out"))
        self.assertEqual(len(tries), 2)
        self.assertEqual(self.pauses, [github_run.GH_RETRY_SECONDS])

    def test_a_download_that_always_hangs_is_a_remote_failure_after_all_its_tries(self):
        tries = []

        def hangs(command, **more):
            tries.append(command)
            raise github_run.RemoteFailure("`gh run download` did not finish in 120 seconds")

        self.patch_github(call=hangs)
        with self.assertRaises(github_run.RemoteFailure):
            github_run.download(7001, self.folder / "out")
        self.assertEqual(len(tries), github_run.GH_ATTEMPTS)

    def test_gh_other_wording_for_a_run_with_no_artifact_is_not_downloaded_and_not_retried_either(self):
        # gh's wording when a run has uploaded no artifact at all.
        self.gh_state({"download": [{"fail": True, "message": "no valid artifacts found to download"}]})
        self.assertFalse(github_run.download(7001, self.folder / "out"))
        self.assertEqual(len(self.gh_calls()), 1)

    def test_a_run_with_no_artifact_is_not_downloaded_and_not_retried(self):
        self.gh_state({"download": [{"fail": True}]})
        self.assertFalse(github_run.download(7001, self.folder / "out"))
        self.assertEqual(len(self.gh_calls()), 1)
        self.assertEqual(self.pauses, [])


class PartDownloadTests(RemoteTestCase):
    """TL104: limits follow the bytes actually requested. No test moves a large file or waits on a real transfer."""

    def test_a_range_has_a_size_dependent_timeout_and_gets_exactly_its_binary_bytes(self):
        """The end of an HTTP byte range is inclusive. A transfer at 100 kB/s has to fit."""
        seen = []

        def answer(command, *, timeout, stdout):
            """Write exact binary data as gh would, including bytes which text mode would change."""
            first, last = map(int, command[-1].removeprefix("Range: bytes=").split("-"))
            seen.append((command, timeout))
            stdout.write(b"\xff\r\n\x00" * ((last - first + 1) // 4))
            return subprocess.CompletedProcess(command, 0)

        self.patch_github(call=answer)
        self.assertEqual(github_run.part_range(71, 17, 21), b"\xff\r\n\x00")
        self.assertEqual(len(github_run.part_range(71, 17, 1_000_017)), 1_000_000)
        self.assertEqual(seen[0][0], [str(self.gh), "api", f"repos/{github_run.REPO}/actions/artifacts/71/zip",
                                     "-H", "Range: bytes=17-20"])
        self.assertLess(seen[0][1], seen[1][1])
        self.assertGreater(seen[1][1], 1_000_000 / 100_000)
        self.assertGreater(github_run.download_seconds(115_000_000), 115_000_000 / 100_000)

    def test_a_range_that_stalls_during_a_run_waits_for_the_next_poll(self):
        """During collection one hanging request must not use up the final download's four attempts."""
        attempts = []

        def broken(command, *, timeout, stdout):
            """Fail after a partial response to make the next attempt start from an empty file."""
            attempts.append(timeout)
            stdout.write(b"x")
            if len(attempts) == 3:
                stdout.write(b"yz")
            return subprocess.CompletedProcess(command, 0)

        self.patch_github(call=broken)
        with self.assertRaisesRegex(github_run.RemoteFailure, "bytes"):
            github_run.part_range(11, 7, 10, retry_progress=None)
        self.assertEqual((len(attempts), self.pauses), (1, []))
        said = []
        self.assertEqual(github_run.part_range(11, 7, 10, retry_progress=said.append), b"xyz")
        self.assertEqual(said, [f"artifact 11, bytes 7 to 9, attempt 1 of {github_run.GH_ATTEMPTS} failed: "
                                "asked for 3 bytes, received 1"])
        self.assertEqual((len(attempts), self.pauses), (3, [github_run.GH_RETRY_SECONDS]))

    def test_a_timeout_names_the_limit_that_the_process_got(self):
        """An ordinary poll still has its old limit. A stalled transfer reports its own."""
        def hang(command, **options):
            """Let the timeout arrive immediately."""
            raise subprocess.TimeoutExpired(command, options["timeout"])

        with mock.patch.object(subprocess, "run", side_effect=hang) as run:
            for size in (None, 50_001):
                seconds = github_run.CALL_SECONDS if size is None else github_run.download_seconds(size)
                with self.subTest(size=size), self.assertRaisesRegex(github_run.RemoteFailure, f"in {seconds} seconds"):
                    github_run.gh_call(["api", "test"], retry=False, byte_count=size)
                self.assertEqual(run.call_args.kwargs["timeout"], seconds)


class CollectingARecordedRunTests(RemoteTestCase):
    """TL07: a run whose results a sender could not collect is collected by the next send of the same tree."""

    DONE = {"status": "completed", "conclusion": "success", "url": "https://github.example/runs/7001"}

    def setUp(self):
        super().setUp()
        self.pending = self.folder / "pending-run.json"

    def send(self, request=None, attempt="t1"):
        """Send the given request with a persistent record and fresh download folder."""
        request = {**REQUEST, **(request or {})}
        # Ten minutes of lost contact can pass in one real second. Give Git the sender's clock
        # so an identical request after the outage gets a different commit even on a fast run.
        with mock.patch.dict(os.environ, GIT_COMMITTER_DATE=f"@{int(self.now)} +0000"):
            return github_run.run_remotely(self.repo, self.head, request, self.folder / f"results-{attempt}", "Test build: t",
                                           progress=lambda text: None, pending=self.pending, limit_minutes=10)

    def lose_the_connection_for_good(self):
        """A first send whose watch ends at the limit with the connection lost; returns the commit it pushed."""
        self.gh_state({"list": [[STARTED]], "fail": "view"})
        with self.assertRaises(github_run.RemoteFailure):
            self.send()
        return github_run.read_record(self.pending)["commit"]

    def test_a_send_that_lost_its_run_leaves_a_record_of_the_run_and_its_commit(self):
        commit = self.lose_the_connection_for_good()
        record = github_run.read_record(self.pending)
        self.assertEqual((record["run_id"], record["commit"]), (7001, commit))
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": commit})

    def test_the_next_send_of_the_same_tree_collects_the_run_and_pushes_nothing(self):
        commit = self.lose_the_connection_for_good()
        # GitHub is back; the run passed. The next send tests the same tree and request.
        self.gh_state({"view": [{**self.DONE, "headSha": commit}], "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        result = self.send(attempt="t2")
        self.assertEqual((result["conclusion"], result["downloaded"], result["commit"]), ("success", True, commit))
        self.assertEqual((self.folder / "results-t2" / "run-summary.txt").read_text(), PASSING_SUMMARY)
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": commit}, "nothing was pushed again")
        self.assertTrue(result["collected"], "the result says the run was collected, not pushed")
        self.assertEqual(self.idle_checks(), 0, "no push, so no look at whether TestBuild is idle")
        self.assertIsNone(github_run.read_record(self.pending), "the record is spent once the results are in hand")

    def test_a_recorded_run_that_ended_failure_is_collected_not_pushed_again(self):
        # A failing run is a verdict, with results to read; only a run with no verdict (cancelled and so on) is run again.
        commit = self.lose_the_connection_for_good()
        failed = {**self.DONE, "conclusion": "failure", "headSha": commit}
        self.gh_state({"view": [failed], "download": [results(FAILING_SUMMARY, FAILING_LOG)]})
        result = self.send(attempt="t2")
        self.assertEqual((result["conclusion"], result["downloaded"], result["collected"]), ("failure", True, True))
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": commit})

    def test_a_collected_run_its_earlier_send_already_reran_is_not_rerun_again(self):
        """The earlier send re-ran its run for a lost job (rerun_lost_jobs), then lost GitHub while the second attempt ran.
        The next send collects the ended second attempt, whose job was lost again: the attempt comes with the run, so it
        is not re-run a second time (a run is re-run once at most), and its results are read as they are."""
        commit = self.lose_the_connection_for_good()
        self.patch_github(rerun_supported=lambda cwd, commit: True)
        second = {**self.DONE, "conclusion": "failure", "attempt": 2, "headSha": commit}
        self.gh_state({"view": [second], "jobs": [[job(1, SHARD, "cancelled", 0)]],
                       "download": [results(FAILING_SUMMARY, FAILING_LOG)]})
        result = self.send(attempt="t2")
        self.assertEqual([call for call in self.gh_calls() if call[:2] == ["run", "rerun"]], [])
        self.assertEqual((result["conclusion"], result["downloaded"], result["collected"]), ("failure", True, True))
        self.assertNotIn("rerun", result)

    def test_a_failed_mail_update_leaves_the_previous_run_readable_throughout(self):
        """A helper and a later sender both need the same pending id if the disk fills during a mail update."""
        previous = {"run_id": 7001, "mailed": ["a"]}
        github_run.write_record(self.pending, previous)
        write, seen = Path.write_text, []

        def disk_full(path, text, **options):
            """Lose the disk after the writer opened and wrote the first character."""
            write(path, text[:1], **options)
            seen.append(github_run.read_record(self.pending))
            raise OSError("no space left")

        with mock.patch.object(Path, "write_text", disk_full):
            github_run.write_record(self.pending, {**previous, "mailed": ["a", "b"]})
        self.assertEqual(seen, [previous])
        self.assertEqual(github_run.read_record(self.pending), previous)

    def test_a_finished_run_that_needs_no_rerun_is_collected_without_waiting_for_a_turn_in_line(self):
        """TL85: a send takes a turn in the line to push, or to watch a run that may still need its one re-run (_send). A
        run that has ended and can need none is collected at once, even while another sender holds the line for an hour."""
        commit = self.lose_the_connection_for_good()
        self.gh_state({"view": [{**self.DONE, "headSha": commit}], "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        lock = github_run.push_lock_path(self.repo)
        with github_run._push_ticket(lock, None, self.now + 60 * 60, "Test build: a hand-sent run"):
            before = self.now
            result = self.send(attempt="t2")
        self.assertEqual(self.now, before, "the collection waited for a turn in the line")
        self.assertEqual((result["collected"], result["downloaded"]), (True, True))

    def test_a_record_of_a_run_still_going_is_waited_for(self):
        commit = self.lose_the_connection_for_good()
        going = {"status": "in_progress", "conclusion": "", "url": "u", "headSha": commit}
        self.gh_state({"view": [going, {**self.DONE, "headSha": commit}],
                       "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        self.assertTrue(self.send(attempt="t2")["downloaded"])
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": commit})

    def test_a_record_whose_request_differs_is_ignored_and_the_new_request_is_pushed(self):
        commit = self.lose_the_connection_for_good()
        self.gh_state({"list": [[STARTED]], "view": [self.DONE], "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        result = self.send({"classes": ["FooTests", "BarTests"]}, attempt="t2")
        self.assertNotEqual(result["commit"], commit)
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": result["commit"]})

    def test_a_record_of_another_tree_is_ignored_and_the_new_tree_is_pushed(self):
        commit = self.lose_the_connection_for_good()
        self.head = self.commit("another.txt")
        self.gh_state({"list": [[STARTED]], "view": [self.DONE], "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        result = self.send(attempt="t2")
        self.assertNotEqual(result["commit"], commit)
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": result["commit"]})

    def assert_replaced(self, commit, view):
        """A run with no usable verdict must leave a new commit on the remote and return its result."""
        self.gh_state({"list": [[STARTED]], "view": [view, self.DONE],
                       "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        result = self.send(attempt="t2")
        self.assertNotEqual(result["commit"], commit)
        self.assertNotIn("collected", result)
        self.assertEqual(result["conclusion"], "success")
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": result["commit"]})

    def test_a_cancelled_run_is_replaced(self):
        """Keep the same tree, request and message. Only cancellation rules out this run."""
        commit = self.lose_the_connection_for_good()
        self.assert_replaced(commit, {**self.DONE, "conclusion": "cancelled", "headSha": commit})

    def test_a_run_of_another_commit_is_replaced(self):
        """Use a fresh remote so a previous replacement cannot satisfy the check for a new push."""
        commit = self.lose_the_connection_for_good()
        self.assert_replaced(commit, {**self.DONE, "headSha": "0" * 40})

    def test_a_damaged_record_is_ignored_outside_the_strict_list_check(self):
        self.pending.write_text("not json {")
        self.assertIsNone(github_run.read_record(self.pending))
        self.gh_state({"list": [[STARTED]], "view": [self.DONE], "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        self.assertTrue(self.send(attempt="t3")["downloaded"])

    def test_with_the_connection_still_lost_the_record_waits_and_nothing_is_pushed(self):
        commit = self.lose_the_connection_for_good()
        self.gh_state({"fail": "view"})
        with self.assertRaises(github_run.RemoteFailure):
            self.send(attempt="t2")
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": commit})
        self.assertEqual(github_run.read_record(self.pending)["commit"], commit, "the record is kept for the next send")

    def test_a_run_that_is_gone_is_ignored(self):
        self.lose_the_connection_for_good()
        key = github_run.request_key(self.repo, self.head, {**REQUEST})

        def gone(*args):
            """GitHub's answer for a run that has been deleted; the fake gh's failures word it otherwise."""
            raise github_run.RemoteFailure("gh run view failed: HTTP 404: Not Found")

        self.patch_github(gh_json=gone)
        self.assertIsNone(github_run.recorded_run(self.pending, key))

    def test_a_send_without_a_record_file_pushes_as_before(self):
        self.gh_state({"list": [[STARTED]], "view": [self.DONE], "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        result = github_run.run_remotely(self.repo, self.head, REQUEST, self.folder / "r", "Test build: t",
                                         progress=lambda text: None)
        self.assertTrue(result["downloaded"])
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": result["commit"]})


class WaitingForAnIdleBranchTests(RemoteTestCase):
    """A push waits while another run is on TestBuild, since a newer push cancels the run before it."""

    # A run that is going on TestBuild, and one that is waiting for a machine.
    GOING = {"databaseId": 6001, "status": "in_progress", "url": "https://github.example/runs/6001",
             "workflowName": "Test build"}
    QUEUED = {**GOING, "databaseId": 6002, "status": "queued", "url": "https://github.example/runs/6002"}
    DONE = {**GOING, "databaseId": 6003, "status": "completed", "url": "https://github.example/runs/6003"}

    def push_it(self, **options):
        """Pushes a request commit of the throwaway repository; returns the commit."""
        commit = github_run.commit_with_request(self.repo, self.head, {"areas": [], "classes": ["A"]}, "m")
        self.commit_pushed = commit
        github_run.push(self.repo, commit, **options)
        return commit

    def test_an_idle_branch_is_pushed_to_at_once(self):
        self.gh_state({"active": [[]], "list": [[STARTED]]})
        commit = self.push_it()
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": commit})
        self.assertEqual(self.pauses, [])
        self.assertEqual(self.idle_checks(), 1)

    def test_the_idle_check_asks_for_the_runs_on_the_testbuild_branch_of_the_public_repository(self):
        self.gh_state({"active": [[]], "list": [[STARTED]]})
        self.push_it()
        call = self.gh_calls()[0]
        self.assertEqual(call[:2], ["run", "list"])
        for flag, value in (("-R", "AERobertAI/TextMouth"), ("--branch", "TestBuild")):
            self.assertEqual(call[call.index(flag) + 1], value)
        self.assertNotIn("--commit", call)

    def test_a_push_waits_for_a_run_going_and_a_run_queued_and_pushes_only_after_both_are_gone(self):
        self.gh_state({"active": [[self.GOING], [self.QUEUED], [self.QUEUED, self.GOING], []], "list": [[STARTED]]})
        # Nothing may be on the remote while the push is still waiting.
        seen = []
        original = self.pause
        self.patch_github(SLEEP=lambda seconds: (seen.append(dict(self.pushed_refs())), original(seconds)))
        commit = self.push_it()
        self.assertEqual(self.pauses, [github_run.IDLE_POLL_SECONDS] * 3)
        self.assertEqual(seen, [{}, {}, {}], "the push must not happen while a run is on the branch")
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": commit})

    def test_a_completed_run_and_a_run_of_another_workflow_do_not_hold_a_push_back(self):
        other_workflow = {**self.GOING, "databaseId": 6004, "workflowName": "Check"}
        self.gh_state({"active": [[self.DONE, other_workflow]], "list": [[STARTED]]})
        self.push_it()
        self.assertEqual(self.pauses, [])

    def test_a_branch_that_never_goes_idle_is_a_remote_failure_that_names_the_run_and_pushes_nothing(self):
        self.gh_state({"active": [[self.GOING]]})
        with self.assertRaises(github_run.RemoteFailure) as caught:
            self.push_it(idle_minutes=10)
        message = str(caught.exception)
        self.assertIn("https://github.example/runs/6001", message)
        self.assertIn("after 10 minutes", message)
        self.assertIn("would cancel it", message)
        self.assertEqual(self.pushed_refs(), {}, "a push that gave up must have sent nothing")
        self.assertLess(self.now, 10 * 60 + 2 * github_run.IDLE_POLL_SECONDS, "it should stop soon after the limit")

    def test_the_default_wait_is_as_long_as_a_run_may_take(self):
        self.assertGreaterEqual(github_run.IDLE_WAIT_MINUTES, github_run.RUN_LIMIT_MINUTES)

    def test_gh_failing_while_it_looks_is_a_remote_failure_and_nothing_is_pushed(self):
        self.gh_state({"fail": "list"})
        with self.assertRaises(github_run.RemoteFailure) as caught:
            self.push_it()
        self.assertIn("gh run list failed", str(caught.exception))
        self.assertEqual(self.pushed_refs(), {})

    def test_a_push_that_would_be_refused_anyway_does_not_wait(self):
        self.commit("build/secret.txt")
        self.gh_state({"active": [[self.GOING]]})
        with self.assertRaises(github_run.RemoteFailure) as caught:
            github_run.push(self.repo, self.git("rev-parse", "HEAD"))
        self.assertIn("private", str(caught.exception))
        self.assertEqual(self.gh_calls(), [])
        self.assertEqual(self.pauses, [])

    def test_the_wait_is_told_once_which_run_it_is_waiting_for(self):
        self.gh_state({"active": [[self.GOING], [self.GOING], []], "list": [[STARTED]]})
        messages = []
        self.push_it(progress=messages.append)
        self.assertEqual(messages, ["waiting for https://github.example/runs/6001 to end before pushing"])

    def test_the_wait_names_a_new_run_when_the_first_ends_and_another_starts(self):
        """TL81: wait_until_idle updates progress when the blocking run changes, without repeating the same run."""
        self.gh_state({"active": [[self.GOING], [self.GOING], [self.QUEUED], [self.QUEUED], []], "list": [[STARTED]]})
        messages = []
        self.push_it(progress=messages.append)
        self.assertEqual(messages, [
            "waiting for https://github.example/runs/6001 to end before pushing",
            "waiting for https://github.example/runs/6002 to end before pushing",
        ])


class PushTicketTests(RemoteTestCase):
    """Each test's tickets live only under its temporary repository's .git folder."""

    def test_a_waiter_times_out_behind_an_older_ticket_even_with_the_flock_free(self):
        """A later poll cannot steal an older waiter's turn or remove its ticket."""
        messages = []
        lock = github_run.push_lock_path(self.repo)
        with github_run._push_ticket(lock, "a" * 40, self.now + 60) as first:
            self.assert_push_blocked(5, "the older ticket was skipped", messages.append)
            self.assertEqual(self.now, 5)
            self.assertEqual(len(messages), 1)
            self.assertIn("aaaaaaaa", messages[0])
            self.assertEqual(list(first.parent.iterdir()), [first])
        with github_run.push_lock(self.repo, 5):
            self.assertEqual(self.now, 5, "the next ticket should enter immediately")
        self.assertEqual(list(first.parent.iterdir()), [])

    def test_run_remotely_names_the_run_to_the_sender_behind_it(self):
        """Observe the ticket during the idle check, before any transfer can happen."""
        description = "Test build: list 1217-1800"
        messages = []

        def observe(minutes, progress=None):
            """A second sender gets the first run's description on its first blocked poll."""
            self.assert_push_blocked(0, "second sender entered during the first idle check", messages.append)
            raise github_run.RemoteFailure("stop before transfer")

        self.patch_github(wait_until_idle=observe)
        with self.assertRaisesRegex(github_run.RemoteFailure, "stop before transfer"):
            github_run.run_remotely(self.repo, self.head, REQUEST, self.folder, description)
        self.assertEqual(messages, [f"waiting behind {description} before pushing to TestBuild"])

    def test_push_lock_reports_again_when_the_blocker_changes(self):
        """TL81: push_lock updates progress as the blocker moves from sender A to sender B to the flock."""
        import fcntl
        lock = github_run.push_lock_path(self.repo)
        messages = []
        polls = []
        original = github_run.SLEEP
        first_cm = github_run._push_ticket(lock, None, self.now + 600, "first sender")
        second_cm = github_run._push_ticket(lock, None, self.now + 600, "second sender")
        first_cm.__enter__()
        second_cm.__enter__()
        holder = lock.open("a")
        fcntl.flock(holder, fcntl.LOCK_EX)

        def step(seconds):
            """Advance through blockers: stay on first for 2 polls, then second for 2, then flock for 1, then free."""
            polls.append(seconds)
            if len(polls) == 2:
                first_cm.__exit__(None, None, None)
            elif len(polls) == 4:
                second_cm.__exit__(None, None, None)
            elif len(polls) == 5:
                fcntl.flock(holder, fcntl.LOCK_UN)
            original(seconds)

        self.patch_github(SLEEP=step)
        try:
            with github_run.push_lock(self.repo, 600, messages.append):
                pass
        finally:
            holder.close()
        self.assertEqual(messages, [
            "waiting behind first sender before pushing to TestBuild",
            "waiting behind second sender before pushing to TestBuild",
            "waiting for another push from this Mac to be seen by GitHub before pushing",
        ])

    def test_a_frozen_sender_stops_counting_at_its_own_limit(self):
        """The older process and its ticket descriptor stay alive while a later caller proceeds."""
        lock = github_run.push_lock_path(self.repo)
        with github_run._push_ticket(lock, None, self.now + 1, "frozen") as frozen:
            with github_run.push_lock(self.repo, 60):
                self.assertEqual(self.pauses, [github_run.LOCK_POLL_SECONDS])
                self.assertFalse(frozen.exists())

    def test_an_expired_waiter_cannot_resume_and_steal_a_turn(self):
        """Freeze a waiter until another caller has passed and cleaned its ticket."""
        lock = github_run.push_lock_path(self.repo)

        def resume_late(seconds):
            """After both waiters expire, let a third take and release the free flock."""
            self.pause(10)
            with github_run.push_lock(self.repo, 5):
                pass

        self.patch_github(SLEEP=resume_late)
        with github_run._push_ticket(lock, None, self.now + 1):
            self.assert_push_blocked(5, "an expired waiter reclaimed its discarded ticket")

    def test_a_sender_frozen_between_its_look_and_the_lock_lets_the_lock_go(self):
        """Its look found no one ahead; frozen right there past its deadline, it wakes after a later sender dropped its
        ticket and had the turn: it takes the free flock only to let it go, and pushes nothing."""
        import fcntl
        look = github_run._push_ahead

        def look_then_freeze(ticket):
            """The sender's own look, then the freeze and a later sender's look."""
            ahead = look(ticket)
            self.now += 10
            list(github_run.lock_tickets.line(ticket.parent, self.now))
            return ahead

        self.patch_github(_push_ahead=look_then_freeze)
        self.assert_push_blocked(5, "a sender whose ticket was dropped pushed out of turn")
        with open(github_run.push_lock_path(self.repo), "a") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)  # It was let go: the next sender takes it at once.

    def test_a_sender_whose_ticket_went_before_its_limit_still_pushes(self):
        """Only a sender behind drops a ticket, and only one past its limit: a ticket removed before (by hand, say)
        costs its sender nothing."""
        look = github_run._push_ahead

        def lose_the_ticket_then_look(ticket):
            """The sender's own ticket is removed just before its look."""
            ticket.unlink(missing_ok=True)
            return look(ticket)

        self.patch_github(_push_ahead=lose_the_ticket_then_look)
        with github_run.push_lock(self.repo, 5):
            self.assertEqual(self.now, 0, "the sender waited")

    def test_interrupted_waiter_removes_only_its_own_ticket(self):
        """Ctrl-C while waiting leaves the holder alone and no stale turn behind."""
        def interrupt(seconds):
            """Interrupt the first poll without a real sleep."""
            raise KeyboardInterrupt

        self.patch_github(SLEEP=interrupt)
        with github_run.push_lock(self.repo, 5):
            folder = self.repo / ".git" / (github_run.PUSH_LOCK_NAME + "-line")
            holder, = folder.iterdir()
            with self.assertRaises(KeyboardInterrupt):
                with github_run.push_lock(self.repo, 5):
                    self.fail("the holder has not released the lock")
            self.assertEqual(list(folder.iterdir()), [holder])
        self.assertEqual(list(folder.iterdir()), [])

    def test_only_older_live_pushes_count_and_the_oldest_is_named(self):
        """A holder and two waiting pushes may even come from the same process."""
        lock = github_run.push_lock_path(self.repo)
        with github_run._push_ticket(lock, "a" * 40, self.now + 60) as first, \
                github_run._push_ticket(lock, "b" * 40, self.now + 60) as second, \
                github_run._push_ticket(lock, "c" * 40, self.now + 60) as third:
            self.assertEqual(first.parent.parent, self.repo / ".git")
            self.assertIsNone(github_run._push_ahead(first))
            self.assertIn(str(os.getpid()), github_run._push_ahead(second))
            self.assertIn("aaaaaaaa", github_run._push_ahead(third))
        self.assertEqual(list(first.parent.iterdir()), [])

    def test_an_ended_process_leaves_no_turn_to_wait_for(self):
        """An unlocked ticket is dead even when the PID on it has been reused."""
        lock = github_run.push_lock_path(self.repo)
        with github_run._push_ticket(lock, "a" * 40, self.now + 60) as ticket:
            dead = ticket.parent / f"{1:020d}-gone.ticket"
            dead.write_text(f"process {os.getpid()}")
            self.assertIsNone(github_run._push_ahead(ticket))
            self.assertFalse(dead.exists())

    def in_another_process(self, body):
        """Runs the Python `body` in a new process of this interpreter, where `os`, `github_run` (this checkout's) and
        `repo` (this test's repository, as a Path) are defined; returns what it printed."""
        script = ("import os, sys\nfrom pathlib import Path\nsys.path.insert(0, sys.argv[1])\nimport github_run\n"
                  "repo = Path(sys.argv[2])\n" + body)
        return subprocess.run([sys.executable, "-I", "-B", "-c", script, str(Path(github_run.__file__).resolve().parent),
                               str(self.repo)], capture_output=True, text=True, check=True, timeout=60).stdout

    def test_the_run_limits_and_the_push_waits_are_on_the_macs_waking_time(self):
        """The real default, in a fresh process outside the test clock patches: CLOCK_UPTIME_RAW, which stops while the
        Mac sleeps, as time.monotonic() does, and which every process reads alike, as the push tickets' deadlines need."""
        clock = self.in_another_process("import time\nprint(github_run.CLOCK.func is time.clock_gettime, "
                                        "github_run.CLOCK.args == (time.CLOCK_UPTIME_RAW,))\n")
        self.assertEqual(clock.strip(), "True True")

    def test_a_dead_sender_watching_a_recorded_run_leaves_the_line(self):
        """Exit mid-watch with no finally. A resumed run also needs protection through its last attempt."""
        self.in_another_process("""
github_run.recorded_run = lambda *args: {"commit": "a" * 40, "url": "fake", "databaseId": 42}
github_run.wait_for_run = lambda *args: os._exit(0)
github_run.run_remotely(repo, "HEAD", {"areas": ["all"]}, repo, "gate", pending=repo / "pending", progress=lambda _: None)
""")
        folder = self.repo / ".git" / (github_run.PUSH_LOCK_NAME + "-line")
        tickets = list(folder.glob("*.ticket"))
        self.assertEqual(len(tickets), 1, "the sender must still have its ticket while watching")
        dead, = tickets
        self.assertEqual(json.loads(dead.read_text())["name"], "gate")
        with github_run.push_lock(self.repo, 0):
            self.assertFalse(dead.exists())

    def test_the_sender_rechecks_after_a_listing_that_missed_the_watch_ticket(self):
        """The old ticket can disappear between a listing and open, after the new one was published."""
        lock = github_run.push_lock_path(self.repo)
        look = github_run._push_ahead

        def missed_first_look(ticket):
            """The next look under the flock sees the watcher."""
            github_run._push_ahead = look
            return None

        with github_run._push_ticket(lock, None, 60, "watcher"):
            self.patch_github(_push_ahead=missed_first_look)
            self.assert_push_blocked(0, "the initial stale listing let the sender through")

    def test_a_real_process_that_ends_holding_the_lock_leaves_no_turn_to_wait_for(self):
        """A sender's process that ends while it holds the lock (os._exit, so no `finally` runs) leaves its ticket
        file, but the kernel has let go of both its locks: the next sender removes the ticket and goes at once."""
        self.in_another_process("with github_run.push_lock(repo, 5, commit='d' * 40):\n    os._exit(0)\n")
        dead, = (self.repo / ".git" / (github_run.PUSH_LOCK_NAME + "-line")).glob("*.ticket")
        with github_run.push_lock(self.repo, 5):
            self.assertEqual(self.now, 0, "the next sender waited for a process that had ended")
        self.assertFalse(dead.exists())

    def test_a_ticket_taken_later_in_a_newer_process_stands_behind_an_older_ones(self):
        """Tickets of different processes are numbered on one clock. This process has run longer than the new one
        will have when it takes its ticket, so a clock counted from each process's start (Apple's Python 3.9's
        time.monotonic_ns) would put the newer process's ticket first."""
        lock = github_run.push_lock_path(self.repo)
        # A deadline no clock reaches (this process's clock is the test's): only the order is tested.
        with github_run._push_ticket(lock, "a" * 40, 1e12):
            ahead = self.in_another_process("lock = github_run.push_lock_path(repo)\n"
                                            "with github_run._push_ticket(lock, 'b' * 40, github_run.CLOCK() + 60) as ticket:\n"
                                            "    print(github_run._push_ahead(ticket))\n")
        self.assertIn("aaaaaaaa", ahead)


class PushLockTests(RemoteTestCase):
    """Every push holds one lock from before its idle check until GitHub shows the run of its own push, so that a second
    push cannot check for an idle branch in the gap and cancel the first (November 11, 2026: run 43000459553 was cancelled
    3 seconds after it began by another agent's push). Nothing real runs: gh, the push, and the checks are stand-ins."""

    def setUp(self):
        super().setUp()
        self.events = []
        self.shown = set()      # the commits whose run GitHub lists
        self.lock = threading.Lock()
        self.patch_github(check_public_tree=lambda cwd, commit: None, check_workflows=lambda cwd, commit: None,
                          check_remote=lambda cwd: None)
        self.patch_github(wait_until_idle=lambda minutes, progress=None: self.note("idle"))
        self.real_call = github_run.call
        self.patch_github(call=self.fake_call, gh_json=self.fake_gh_json)

    def note(self, what):
        """Records an event with the name of the thread it happened in."""
        with self.lock:
            self.events.append((what, threading.current_thread().name))

    def fake_call(self, command, cwd=None, env=None, input_text=None):
        """A git push that succeeds and is noted; any other call (the git that finds the lock's folder) really runs."""
        if command[:2] != ["git", "push"]:
            self.assertEqual(command[:2], ["git", "rev-parse"], command)
            return self.real_call(command, cwd=cwd, env=env, input_text=input_text)
        self.note("push")
        return subprocess.CompletedProcess(command, 0, "", "")

    def fake_gh_json(self, *args):
        """`gh run list --commit SHA` lists the run of a commit once the test has said GitHub shows it."""
        commit = args[args.index("--commit") + 1]
        if commit in self.shown:
            self.note("seen")
            return [{"databaseId": 1, "headSha": commit, "workflowName": github_run.WORKFLOW_NAME}]
        return []

    def test_three_waiters_push_in_arrival_order_even_when_the_newest_polls_first(self):
        """Hold registration open, then poll in reverse order after each release."""
        names = ("holder", "first", "second", "third")
        commits = dict(zip(names, ("a" * 40, "b" * 40, "c" * 40, "d" * 40)))
        messages = []
        steps = queue.Queue()
        resume = {name: threading.Event() for name in names}

        def pause(seconds):
            """Give control back to the test until it chooses this sender to poll."""
            self.pause(seconds)
            name = threading.current_thread().name
            steps.put((name, "waiting"))
            self.assertTrue(resume[name].wait(timeout=10), name)
            resume[name].clear()

        def send(name):
            """Report completion as well as pauses so an out-of-turn push fails immediately."""
            threading.current_thread().name = name
            github_run.push(self.repo, commits[name], progress=messages.append)
            steps.put((name, "done"))

        self.patch_github(SLEEP=pause)
        with ThreadPoolExecutor(max_workers=len(names)) as pool:
            jobs = {}
            for name in names:
                jobs[name] = pool.submit(send, name)
                self.assertEqual(steps.get(timeout=10), (name, "waiting"))
            # Until GitHub lists the holder's run, nobody else may even check for idle.
            self.assertEqual(self.events, [("idle", "holder"), ("push", "holder")])
            self.shown.update(commits.values())
            for index, name in enumerate(names):
                # No push holds the flock after the previous turn. Give every
                # later ticket a chance to steal it before waking the oldest.
                if index:
                    for later in reversed(names[index + 1:]):
                        resume[later].set()
                        self.assertEqual(steps.get(timeout=10), (later, "waiting"))
                resume[name].set()
                self.assertEqual(steps.get(timeout=10), (name, "done"))
                jobs[name].result(timeout=10)
        self.assertEqual(self.events, [(step, name) for name in names for step in ("idle", "push", "seen")])
        # TL81: each waiter reports again as the blocker ahead of it changes (3 behind a, 2 behind b, 1 behind c).
        self.assertEqual(len(messages), 6)
        self.assertEqual(sum("aaaaaaaa" in message for message in messages), 3)
        self.assertEqual(sum("bbbbbbbb" in message for message in messages), 2)
        self.assertEqual(sum("cccccccc" in message for message in messages), 1)

    def test_the_lock_is_let_go_when_the_run_is_seen_and_a_later_push_takes_it_at_once(self):
        self.shown.update({"a" * 40, "b" * 40})
        github_run.push(self.repo, "a" * 40)
        github_run.push(self.repo, "b" * 40)
        self.assertEqual([event[0] for event in self.events], ["idle", "push", "seen", "idle", "push", "seen"])

    def test_a_sender_waits_through_the_whole_turn_of_a_sender_whose_lost_job_is_re_run(self):
        """TL85: the sender ahead keeps its place in line through its watch, re-run included, so a sender behind it waits
        that long for its turn. Gate B (December 18, 2026) held TestBuild 111 minutes in its first attempt, then
        re-ran a lost iPhone job: here the earlier sender's watch ends after 170 minutes, and the sender behind it then pushes,
        rather than giving up at the 142 minutes a sender waited in line before the watch was part of the turn."""
        self.shown.update({"a" * 40, "b" * 40})
        earlier = contextlib.ExitStack()
        self.addCleanup(earlier.close)
        earlier.enter_context(github_run._send(self.repo, "a" * 40, github_run.IDLE_WAIT_MINUTES, None, "Test build: suite",
                                             limit_minutes=github_run.RUN_LIMIT_MINUTES))
        watch_ends = self.now + 170 * 60

        def pause(seconds):
            """The pretend clock moves on, and the earlier sender's watch ends at its time."""
            self.pause(seconds)
            if self.now >= watch_ends:
                earlier.close()

        self.patch_github(SLEEP=pause)
        github_run.push(self.repo, "b" * 40)
        self.assertGreaterEqual(self.now, watch_ends, "the sender pushed while the earlier sender still watched its run")
        self.assertEqual([event[0] for event in self.events], ["idle", "push", "seen"] * 2)

    def test_a_run_that_never_shows_is_given_about_ninety_seconds_then_said_plainly_and_the_lock_is_let_go(self):
        messages = []
        github_run.push(self.repo, "a" * 40, progress=messages.append)
        self.assertEqual(len(messages), 1)
        self.assertIn("GitHub showed no run of aaaaaaaa in 90 seconds", messages[0])
        self.assertIn("the push lock is let go", messages[0])
        self.assertGreater(self.now, github_run.REGISTER_SECONDS)
        self.assertLess(self.now, github_run.REGISTER_SECONDS + 10)
        # The lock was let go: the next push takes it without waiting.
        before = self.now
        self.shown.add("b" * 40)
        github_run.push(self.repo, "b" * 40)
        self.assertEqual(self.now, before)

    def test_gh_failing_while_the_run_is_looked_for_is_told_not_raised_and_the_lock_is_let_go(self):
        def failing(*args):
            raise github_run.RemoteFailure("gh run list failed: no network")

        self.patch_github(gh_json=failing)
        messages = []
        github_run.push(self.repo, "a" * 40, progress=messages.append)
        self.assertEqual(len(messages), 1)
        self.assertIn("could not ask GitHub whether aaaaaaaa started a run", messages[0])
        self.assertIn("gh run list failed: no network", messages[0])
        self.patch_github(gh_json=self.fake_gh_json)
        self.shown.add("b" * 40)
        github_run.push(self.repo, "b" * 40)

    def test_a_push_that_fails_lets_the_lock_go(self):
        def refusing(command, cwd=None, env=None, input_text=None):
            return subprocess.CompletedProcess(command, 1, "", "remote: refused")

        self.patch_github(call=refusing)
        with self.assertRaises(github_run.RemoteFailure):
            github_run.push(self.repo, "a" * 40)
        self.patch_github(call=self.fake_call)
        self.shown.add("b" * 40)
        github_run.push(self.repo, "b" * 40)

    def test_a_push_that_cannot_get_the_lock_in_time_is_a_remote_failure_that_pushes_nothing(self):
        import fcntl
        with open(github_run.push_lock_path(self.repo), "a") as holder:
            fcntl.flock(holder, fcntl.LOCK_EX)
            with self.assertRaises(github_run.RemoteFailure) as caught:
                github_run.push(self.repo, "a" * 40, idle_minutes=1)
        self.assertIn("held the push lock", str(caught.exception))
        self.assertEqual(self.events, [], "nothing was checked or pushed")

    def test_a_lock_let_go_during_the_last_pause_is_taken_not_given_up(self):
        """The limit ends a wait only after the look that follows the last pause, as it did before the tickets: the
        last pause ends at the limit, and a sender whose way clears during it goes on rather than giving up."""
        import fcntl
        poll = github_run.LOCK_POLL_SECONDS
        with open(github_run.push_lock_path(self.repo), "a") as holder:
            fcntl.flock(holder, fcntl.LOCK_EX)

            def pause(seconds):
                """Moves the pretend clock on; the holder (a sender with no ticket) lets go as the limit comes."""
                self.pause(seconds)
                if self.now >= 2 * poll:
                    fcntl.flock(holder, fcntl.LOCK_UN)

            self.patch_github(SLEEP=pause)
            with github_run.push_lock(self.repo, 2 * poll):
                self.assertEqual(self.now, 2 * poll)
        self.assertEqual(self.pauses, [poll, poll])

    def test_a_lock_let_go_during_a_last_pause_that_ends_past_the_limit_is_taken(self):
        """As above, with pauses that end a little late, as time.sleep's do: the look after the last one still counts."""
        import fcntl
        poll = github_run.LOCK_POLL_SECONDS
        with open(github_run.push_lock_path(self.repo), "a") as holder:
            fcntl.flock(holder, fcntl.LOCK_EX)

            def real_pause(seconds):
                """Moves the pretend clock on a little past the pause; the holder lets go during the last one."""
                self.pause(seconds + 0.001)
                if self.now >= 2 * poll:
                    fcntl.flock(holder, fcntl.LOCK_UN)

            self.patch_github(SLEEP=real_pause)
            with github_run.push_lock(self.repo, 2 * poll):
                self.assertGreater(self.now, 2 * poll)

    def test_a_push_waiting_for_the_lock_says_so_once(self):
        import fcntl
        messages = []
        ticks = []
        original = github_run.SLEEP

        def release_after_a_few(seconds):
            ticks.append(seconds)
            if len(ticks) == 3:
                fcntl.flock(holder, fcntl.LOCK_UN)
            original(seconds)

        self.patch_github(SLEEP=release_after_a_few)
        self.shown.add("a" * 40)
        with open(github_run.push_lock_path(self.repo), "a") as holder:
            fcntl.flock(holder, fcntl.LOCK_EX)
            github_run.push(self.repo, "a" * 40, progress=messages.append)
        self.assertEqual(messages, ["waiting for another push from this Mac to be seen by GitHub before pushing"])

    def test_the_lock_file_is_in_the_git_common_folder_so_every_worktree_shares_it(self):
        worktree = self.folder / "other-worktree"
        self.git("worktree", "add", "-q", "-b", "other", str(worktree))
        self.assertEqual(github_run.push_lock_path(worktree).resolve(), github_run.push_lock_path(self.repo).resolve())
        self.assertEqual(github_run.push_lock_path(self.repo).name, github_run.PUSH_LOCK_NAME)
        self.assertEqual(github_run.push_lock_path(self.repo).resolve().parent, (self.repo / ".git").resolve())

    def test_a_registration_wait_asks_for_the_pushed_commit_on_testbuild_and_this_workflow_only(self):
        asked = []

        def recording(*args):
            asked.append(args)
            other = {"databaseId": 2, "headSha": "a" * 40, "workflowName": "Check"}
            return [other]

        self.patch_github(gh_json=recording, REGISTER_POLL_SECONDS=30)
        self.assertFalse(github_run.wait_for_registration("a" * 40))
        first = asked[0]
        self.assertEqual(first[:2], ("run", "list"))
        self.assertEqual(first[first.index("--commit") + 1], "a" * 40)
        self.assertEqual(first[first.index("--branch") + 1], "TestBuild")
        self.assertEqual(first[first.index("-R") + 1], "AERobertAI/TextMouth")


# A worktree on this older commit shares the push queue with the current sender.
PRE_TL85 = "f7486c4b6c9ab58abe1df9d6b9053521598e68ee"
# A sender of the copy in the folder argv[1], in a process of its own: it waits in the line of the repository argv[2] up
# to argv[3] seconds, looking every 5 ms, and prints whether it had its turn.
OLD_SENDER = """
import sys
from pathlib import Path
sys.path.insert(0, sys.argv[1])
import github_run
github_run.LOCK_POLL_SECONDS = 0.005
try:
    with github_run.push_lock(Path(sys.argv[2]), float(sys.argv[3])):
        print("taken")
except github_run.RemoteFailure:
    print("gave up")
"""


class OldCopyLineTests(RemoteTestCase):
    """An older sender must still wait through the gap before a re-run (TL85)."""

    def setUp(self):
        """The old copy in a folder of its own; the pushes, the checks, and GitHub are the base class's stand-ins."""
        super().setUp()
        self.old = self.folder / "old"
        self.old.mkdir()
        agents = Path(github_run.__file__).resolve().parent
        for name in ("github_run.py", "lock_tickets.py"):
            (self.old / name).write_bytes(subprocess.check_output(
                ["git", "show", f"{PRE_TL85}:Scripts/agents/{name}"], cwd=agents, timeout=10))
        # The Mac's own clock, which the old copy reads in its process, so a ticket's deadline means the same to both.
        self.patch_github(CLOCK=functools.partial(time.clock_gettime, time.CLOCK_UPTIME_RAW))
        # GitHub shows the pushed commit's run at once, so this copy's push ends its turn without waiting.
        self.gh_state({"list": [[STARTED]]})

    def old_sender(self, wait_seconds):
        """Runs a sender of the old copy in its own process; returns "taken" or "gave up"."""
        return subprocess.run([sys.executable, "-I", "-B", "-c", OLD_SENDER, str(self.old), str(self.repo),
                               str(wait_seconds)], capture_output=True, text=True, check=True, timeout=60).stdout.strip()

    def test_an_old_sender_waits_behind_this_copys_watch_and_goes_once_it_ends(self):
        with github_run._send(self.repo, self.head, github_run.IDLE_WAIT_MINUTES, None, "Test build: suite",
                              limit_minutes=github_run.RUN_LIMIT_MINUTES):
            # The push lock is free and the push's ticket gone: only the watch's ticket holds the line now, as it must
            # in the gap between a failed attempt and its re-run, when GitHub lists no run.
            self.assertEqual(self.old_sender(0.05), "gave up", "an old sender went while this copy watched its run")
        self.assertEqual(self.old_sender(5), "taken", "an old sender kept waiting after the watch ended")


class RunRemotelyTests(RemoteTestCase):
    """The whole round trip: push, find, wait, download."""

    def run_it(self, request=REQUEST):
        """Runs run_remotely from the throwaway repository into a results folder."""
        self.destination = self.folder / "results"
        messages = []
        result = github_run.run_remotely(self.repo, self.head, request, self.destination, "Test build: t",
                                         progress=messages.append)
        return result, messages

    def test_a_passing_run_comes_back_with_its_results_and_its_minutes(self):
        done = {"status": "completed", "conclusion": "success", "url": "https://github.example/runs/7001"}
        self.gh_state({"list": [[STARTED]], "view": [done], "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        result, messages = self.run_it()
        self.assertEqual((result["conclusion"], result["downloaded"], result["url"]),
                         ("success", True, "https://github.example/runs/7001"))
        self.assertEqual(self.pushed_refs(), {"refs/heads/TestBuild": result["commit"]})
        self.assertEqual((self.destination / "run-summary.txt").read_text(), PASSING_SUMMARY)
        self.assertEqual((self.destination / "run.log").read_text(), PASSING_LOG)
        self.assertEqual(result["minutes"], round(github_run.POLL_SECONDS / 60, 1))
        self.assertTrue(any("pushed" in m for m in messages))

    def test_a_run_that_waited_its_turn_counts_its_minutes_from_the_push_and_tells_why_it_waited(self):
        done = {"status": "completed", "conclusion": "success", "url": "u"}
        going = {"databaseId": 6001, "status": "in_progress", "url": "https://github.example/runs/6001",
                 "workflowName": "Test build"}
        self.gh_state({"active": [[going], [going], []], "list": [[STARTED]], "view": [done],
                       "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        result, messages = self.run_it()
        self.assertGreaterEqual(self.now, 2 * github_run.IDLE_POLL_SECONDS)
        self.assertEqual(result["minutes"], round(github_run.POLL_SECONDS / 60, 1), "the wait must not be counted")
        self.assertTrue(any("waiting for https://github.example/runs/6001" in m for m in messages))

    def test_the_default_limit_is_read_when_the_run_is_sent_not_when_the_module_is_imported(self):
        self.patch_github(RUN_LIMIT_MINUTES=5)
        self.gh_state({"list": [[STARTED]], "view": [{"status": "in_progress", "conclusion": ""}]})
        with self.assertRaises(github_run.RemoteFailure) as caught:
            self.run_it()
        self.assertIn("had not ended after 5 minutes", str(caught.exception))

    def test_a_run_whose_tests_failed_is_a_result_not_a_remote_failure(self):
        done = {"status": "completed", "conclusion": "failure", "url": "https://github.example/runs/7001"}
        self.gh_state({"list": [[STARTED]], "view": [done], "download": [results(FAILING_SUMMARY, FAILING_LOG)]})
        result, _ = self.run_it()
        self.assertEqual((result["conclusion"], result["downloaded"]), ("failure", True))

    def test_a_run_with_no_results_comes_back_as_not_downloaded(self):
        done = {"status": "completed", "conclusion": "cancelled", "url": "https://github.example/runs/7001"}
        self.gh_state({"list": [[STARTED]], "view": [done], "download": [{"fail": True}]})
        result, _ = self.run_it()
        self.assertEqual((result["conclusion"], result["downloaded"]), ("cancelled", False))

    def test_the_results_are_asked_for_by_run_and_artifact_name(self):
        done = {"status": "completed", "conclusion": "success", "url": "u"}
        self.gh_state({"list": [[STARTED]], "view": [done], "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        self.run_it()
        call = next(c for c in self.gh_calls() if c[:2] == ["run", "download"])
        self.assertEqual(call[2], "7001")
        self.assertEqual(call[call.index("-n") + 1], github_run.ARTIFACT)

    def test_a_push_that_fails_never_asks_github_about_a_run(self):
        self.patch_github(PUSH_REMOTE=str(self.folder / "no-such-remote.git"))
        with self.assertRaises(github_run.RemoteFailure):
            self.run_it()
        self.assertEqual(self.gh_calls_about_the_run(), [])

    def test_the_pushed_commit_is_made_of_tracked_files_only(self):
        (self.repo / "scratch.txt").write_text("untracked\n")
        done = {"status": "completed", "conclusion": "success", "url": "u"}
        self.gh_state({"list": [[STARTED]], "view": [done], "download": [results(PASSING_SUMMARY, PASSING_LOG)]})
        result, _ = self.run_it()
        names = self.git("ls-tree", "-r", "--name-only", result["commit"], cwd=self.remote).split()
        self.assertEqual(sorted(names), sorted(["base.txt", github_run.REQUEST_PATH]))


def job(number, name, conclusion, steps=1):
    """A job as `gh api .../runs/ID/jobs` shows it: finished, with `steps` steps (0: it never had a runner)."""
    return {"id": number, "name": f"tests / {name}", "status": "completed", "conclusion": conclusion,
            "steps": [{"name": f"step {n}"} for n in range(steps)]}


SHARD = "test (shard 1 of 1)"
IPHONE_1, IPHONE_2 = "build the iPhone app (job 1 of 3)", "build the iPhone app (job 2 of 3)"
JOIN = "join the results"
LOST_NOTE = "The job was not acquired by Runner of type hosted even after multiple attempts"


class ReRunningLostJobsTests(RemoteTestCase):
    """A job no runner took (GitHub's runner shortage) is re-run once, or as often as its sender allows; nothing else triggers a re-run."""

    DONE_1 = {"status": "completed", "conclusion": "failure", "url": "https://github.example/runs/7001", "attempt": 1}
    STALE = {**DONE_1}
    DONE_2 = {"status": "completed", "conclusion": "success", "url": "https://github.example/runs/7001", "attempt": 2}

    def run_it(self, first_jobs, second_jobs=(), annotations=None, supported=True, views=None, later_jobs=(), reruns=1, **state):
        """Runs run_remotely, which may re-run `reruns` times, against a fake GitHub whose first attempt shows `first_jobs`, whose second
        (if asked for) shows `second_jobs`, and whose later ones show each of `later_jobs`; returns (the result, the messages). `views` are
        the run's states, one for each poll."""
        self.patch_github(rerun_supported=lambda cwd, commit: supported)
        views = views or [self.DONE_1, self.STALE, self.DONE_2]
        self.gh_state({"list": [[STARTED]], "view": views, "jobs": [list(first_jobs), list(second_jobs), *map(list, later_jobs)],
                       "annotations": annotations or {}, "download": [results(PASSING_SUMMARY, PASSING_LOG)], **state})
        # Kept on the test too, for a send that ends in a RemoteFailure and so returns nothing.
        self.messages = messages = []
        result = github_run.run_remotely(self.repo, self.head, REQUEST, self.folder / "results", "Test build: t",
                                         progress=messages.append, reruns=reruns)
        return result, messages

    def reruns(self):
        """The `gh run rerun` calls the fake gh had."""
        return [call for call in self.gh_calls() if call[:2] == ["run", "rerun"]]

    def test_a_waiting_sender_cannot_see_idle_between_attempts_or_during_the_rerun(self):
        """Reproduce gate B: GitHub would say idle while the lost iPhone job is being re-run."""
        lock = github_run.push_lock_path(self.repo)
        register, call = github_run.wait_for_registration, github_run.gh_call
        polls = []
        with contextlib.ExitStack() as waiting:
            def register_with_waiter(commit, progress):
                """Queue a sender before the first sender hands its place to its watcher."""
                self.waiter = waiting.enter_context(github_run._push_ticket(lock, None, 1e12, "later"))
                return register(commit, progress)

            def observe(args, *options, **kwargs):
                """Poll during the decision, before dispatch and while GitHub still shows attempt one."""
                args = list(args)
                if args[:2] == ["run", "rerun"] or args[0] == "api" or (
                        args[:2] == ["run", "view"] and self.reruns()):
                    polls.append(args[0:2])
                    self.assertEqual(github_run._push_ahead(self.waiter), "Test build: t")
                    messages = []
                    self.assert_push_blocked(0, "a later sender found the branch idle", messages.append)
                    self.assertEqual(messages, ["waiting behind Test build: t before pushing to TestBuild"])
                elif args[:2] == ["run", "download"]:
                    self.assertIsNone(github_run._push_ahead(self.waiter), "download must not hold the line")
                return call(args, *options, **kwargs)

            # Two long attempts exceed the original ticket's wait limit.
            self.patch_github(wait_for_registration=register_with_waiter, gh_call=observe, POLL_SECONDS=60 * 60)
            result, _ = self.run_it([job(1, IPHONE_1, "cancelled", 0)])
        self.assertEqual(result["conclusion"], "success")
        self.assertIn(["run", "rerun"], polls)
        self.assertEqual(polls.count(["run", "view"]), 2)
        self.assertEqual(self.idle_checks(), 1, "only the original push may ask whether TestBuild is idle")
        self.assertEqual(list(self.waiter.parent.iterdir()), [])

    def test_frozen_watcher_loses_its_turn_and_cannot_dispatch_the_rerun_on_waking(self):
        """A live process frozen after the failed attempt holds no flock and eventually loses its ticket."""
        jobs = github_run.failed_jobs

        def freeze(*args):
            """A later sender can go after the deadline even while this watcher remains alive."""
            lost = jobs(*args)
            self.now += 24 * 60 * 60
            with github_run.push_lock(self.repo, 0):
                pass
            return lost

        self.patch_github(failed_jobs=freeze)
        with self.assertRaisesRegex(github_run.RemoteFailure, "lost 1 job.* was not re-run: its place in the line"):
            self.run_it([job(1, IPHONE_1, "cancelled", 0)])
        self.assertEqual(self.reruns(), [])
        # The progress line must not say it re-ran a job it then did not re-run.
        self.assertFalse(any("re-running them once" in message for message in self.messages), self.messages)

    def test_a_lost_job_is_rerun_once_and_the_new_attempt_is_the_result(self):
        result, messages = self.run_it([job(1, SHARD, "cancelled", 0), job(2, IPHONE_1, "success", 19)], [])
        self.assertEqual(self.reruns(), [["run", "rerun", "7001", "-R", github_run.REPO, "--failed"]])
        self.assertEqual(result["conclusion"], "success", "the second attempt's conclusion")
        self.assertEqual(result["rerun"], {"lost": [f"tests / {SHARD}"], "lost_again": []})
        self.assertTrue(result["downloaded"])
        self.assertTrue(any("never had a runner" in m for m in messages))

    def test_two_lost_jobs_are_rerun_by_the_one_call_and_both_are_named(self):
        result, _ = self.run_it([job(1, SHARD, "cancelled", 0), job(2, IPHONE_1, "cancelled", 0), job(3, IPHONE_2, "cancelled", 0),
                                 job(4, "build the iPhone app (job 3 of 3)", "success", 19)])
        self.assertEqual(len(self.reruns()), 1)
        self.assertEqual(result["rerun"]["lost"], [f"tests / {SHARD}", f"tests / {IPHONE_1}", f"tests / {IPHONE_2}"])

    def test_a_lost_join_is_rerun(self):
        # The join never had a runner: the tests passed, and the run still has no results.
        result, _ = self.run_it([job(1, SHARD, "success", 20), job(2, JOIN, "cancelled", 0)])
        self.assertEqual(len(self.reruns()), 1)
        self.assertEqual(result["rerun"]["lost"], [f"tests / {JOIN}"])

    def test_a_job_that_failed_after_starting_never_triggers_a_rerun(self):
        result, _ = self.run_it([job(1, IPHONE_1, "failure", 19), job(2, JOIN, "success", 9)], views=[self.DONE_1])
        self.assertEqual(self.reruns(), [])
        self.assertNotIn("rerun", result)
        self.assertEqual(result["conclusion"], "failure")

    def test_a_job_cancelled_in_the_middle_of_its_steps_is_not_lost(self):
        result, _ = self.run_it([job(1, IPHONE_1, "cancelled", 12)], views=[self.DONE_1])
        self.assertEqual((self.reruns(), "rerun" in result), ([], False))

    def test_a_run_with_no_losses_is_not_even_asked_about_its_jobs(self):
        done = {**self.DONE_2, "attempt": 1}
        result, _ = self.run_it([], views=[done])
        self.assertEqual(self.reruns(), [])
        self.assertEqual([c for c in self.gh_calls() if c[0] == "api"], [])
        self.assertNotIn("rerun", result)

    def test_a_second_loss_after_the_rerun_is_reported_and_never_rerun_again(self):
        again = {**self.DONE_1, "attempt": 2}
        result, _ = self.run_it([job(1, SHARD, "cancelled", 0)], [job(1, SHARD, "cancelled", 0)], views=[self.DONE_1, again])
        self.assertEqual(len(self.reruns()), 1, "one re-run at most")
        self.assertEqual(result["rerun"]["lost_again"], [f"tests / {SHARD}"])
        self.assertEqual(result["conclusion"], "failure")

    def test_a_sender_that_allows_more_reruns_asks_until_every_job_had_a_runner(self):
        """On December 22, 2026, a run of five jobs got one runner in its second attempt and none in its first."""
        lost_shard, lost_iphone = job(1, SHARD, "cancelled", 0), job(2, IPHONE_1, "cancelled", 0)
        views = [self.DONE_1, {**self.DONE_1, "attempt": 2}, {**self.DONE_2, "attempt": 3}]
        result, messages = self.run_it([lost_shard, lost_iphone], [lost_iphone], views=views, reruns=5)
        self.assertEqual(self.reruns(), 2 * [["run", "rerun", "7001", "-R", github_run.REPO, "--failed"]])
        self.assertEqual(result["conclusion"], "success", "the last attempt's conclusion")
        self.assertEqual(result["rerun"], {"lost": [f"tests / {SHARD}", f"tests / {IPHONE_1}"], "lost_again": []})
        self.assertEqual([m.split("; ")[-1] for m in messages if "never had a runner" in m],
                         ["re-running them (re-run 1 of 5 at most)", "re-running them (re-run 2 of 5 at most)"])

    def test_the_asking_ends_with_the_last_rerun_allowed(self):
        lost = [job(1, SHARD, "cancelled", 0)]
        views = [{**self.DONE_1, "attempt": attempt} for attempt in (1, 2, 3)]
        result, _ = self.run_it(lost, lost, later_jobs=[lost], views=views, reruns=2)
        self.assertEqual(len(self.reruns()), 2)
        self.assertEqual(result["rerun"], {"lost": [f"tests / {SHARD}"], "lost_again": [f"tests / {SHARD}"]})
        self.assertEqual(result["conclusion"], "failure")

    def test_a_job_that_began_and_failed_in_a_rerun_ends_the_asking(self):
        lost, failed = job(1, SHARD, "cancelled", 0), job(2, IPHONE_1, "failure", 19)
        views = [self.DONE_1, {**self.DONE_1, "attempt": 2}]
        result, _ = self.run_it([lost, job(2, IPHONE_1, "cancelled", 0)], [lost, failed], views=views, reruns=5)
        self.assertEqual(len(self.reruns()), 1)
        self.assertEqual((result["rerun"]["lost_again"], result["rerun"]["failed"]), ([f"tests / {SHARD}"], [f"tests / {IPHONE_1}"]))

    def test_the_asking_ends_before_its_place_in_line_and_keeps_what_came(self):
        """A first re-run that no longer fits is an error; after one, the results so far are worth having."""
        lost = [job(1, SHARD, "cancelled", 0)]
        asked, answers = [], github_run.failed_jobs

        def late(*args):
            """The second attempt ends long after the place in line could hold another."""
            asked.append(args)
            if len(asked) == 2:
                self.now += 24 * 60 * 60
            return answers(*args)

        self.patch_github(failed_jobs=late)
        result, messages = self.run_it(lost, lost, views=[self.DONE_1, {**self.DONE_1, "attempt": 2}], reruns=5)
        self.assertEqual(len(self.reruns()), 1)
        self.assertEqual(result["rerun"]["lost_again"], [f"tests / {SHARD}"])
        self.assertTrue(result["downloaded"])
        self.assertTrue(any("was not re-run: its place in the line" in m for m in messages), messages)

    def test_a_run_that_is_already_a_rerun_is_not_rerun_again(self):
        second = {**self.DONE_1, "attempt": 2}
        self.run_it([job(1, SHARD, "cancelled", 0)], views=[second])
        self.assertEqual(self.reruns(), [])

    def test_the_annotation_alone_makes_a_job_lost(self):
        # Cancelled or failed with steps listed, but GitHub's note says no runner took it.
        result, _ = self.run_it([job(5, IPHONE_2, "failure", 1)], annotations={"5": [LOST_NOTE]})
        self.assertEqual(result["rerun"]["lost"], [f"tests / {IPHONE_2}"])

    def test_other_annotations_do_not_make_a_job_lost(self):
        note = "Due to capacity constraints, jobs targeting macOS arm64 runners may experience longer queue times."
        self.run_it([job(5, IPHONE_2, "failure", 19)], annotations={"5": [note]}, views=[self.DONE_1])
        self.assertEqual(self.reruns(), [])

    def test_jobs_a_newer_push_cancelled_before_they_started_are_not_lost(self):
        cancelled = {**self.DONE_1, "conclusion": "cancelled"}
        self.run_it([job(1, SHARD, "cancelled", 0), job(2, IPHONE_1, "cancelled", 0)], views=[cancelled])
        self.assertEqual(self.reruns(), [], "a cancelled run's queued jobs have no steps either")

    def test_a_cancelled_run_with_a_lost_job_stays_cancelled_when_the_lookup_fails(self):
        """A runner shortage must not restart a cancelled run over its replacement."""
        cancelled = {**self.DONE_1, "conclusion": "cancelled"}
        original = github_run.gh_json
        lookups = []

        def answer(*args):
            """Only the branch listing after cancellation fails."""
            if args[:2] == ("run", "list") and "--commit" not in args and self.idle_checks():
                lookups.append(args)
                raise github_run.RemoteFailure("offline")
            return original(*args)

        self.patch_github(gh_json=answer)
        result, _ = self.run_it([job(1, IPHONE_1, "cancelled", 0)], annotations={"1": [LOST_NOTE]},
                                views=[cancelled, self.DONE_2])
        self.assertEqual(len(lookups), 1)
        self.assertEqual(self.reruns(), [])
        self.assertEqual(result["conclusion"], "cancelled")
        self.assertNotIn("cancelled_by", result)

    def test_a_second_attempt_cancelled_by_a_push_is_judged_cancelled_without_asking_for_its_jobs(self):
        """TL85: gate B's second attempt was cancelled by a newer push. A cancelled run is never re-run, so none of its
        jobs counts as lost again, and its jobs are not asked for: a failed ask (GitHub lost, here) would end the send in a
        RemoteFailure that hid the cancellation, and so the push that caused it, from the sender's result."""
        original = github_run.gh_json
        asked = []

        def answer(*args):
            """The first attempt's jobs come back; any later ask for the run's jobs fails."""
            if args[0] == "api" and "/jobs" in args[1]:
                asked.append(args)
                if len(asked) > 1:
                    raise github_run.RemoteFailure("gh api failed: error connecting to api.github.com")
            return original(*args)

        self.patch_github(gh_json=answer)
        cancelled = {**self.DONE_2, "conclusion": "cancelled"}
        result, _ = self.run_it([job(1, IPHONE_1, "cancelled", 0)], views=[self.DONE_1, self.STALE, cancelled])
        self.assertEqual(len(self.reruns()), 1)
        self.assertEqual((result["conclusion"], result["rerun"]["lost_again"]), ("cancelled", []))
        self.assertEqual(len(asked), 1, "the cancelled second attempt's jobs were asked for")

    def test_a_job_that_began_and_failed_keeps_a_run_with_lost_jobs_from_being_rerun(self):
        """TL39: `--failed` would run the failed job again, and a pass on its second try would hide its first failure."""
        result, messages = self.run_it([job(1, SHARD, "cancelled", 0), job(2, IPHONE_1, "failure", 19),
                                        job(3, JOIN, "failure", 1)], views=[self.DONE_1])
        self.assertEqual(self.reruns(), [])
        self.assertEqual(result["rerun"], {"lost": [f"tests / {SHARD}"], "failed": [f"tests / {IPHONE_1}"]})
        self.assertEqual(result["conclusion"], "failure", "the first attempt is the verdict")
        self.assertTrue(any("not re-run" in m and f"tests / {IPHONE_1}" in m for m in messages), messages)

    def test_the_december_first_merge_suite_is_not_rerun(self):
        """Run 46696909334's first attempt: the Mac shard and three iPhone jobs never had a runner, the fourth iPhone job
        hung a test, and the join failed for them all. It was re-run, the hung job passed on its second try, and the suite
        was reported green."""
        iphone = [f"build the iPhone app (job {n} of 4)" for n in range(1, 5)]
        result, _ = self.run_it([job(1, SHARD, "cancelled", 0), job(2, iphone[0], "cancelled", 0),
                                 job(3, iphone[1], "failure", 18), job(4, iphone[2], "cancelled", 0),
                                 job(5, iphone[3], "cancelled", 0), job(6, JOIN, "failure", 1)],
                                annotations={str(n): [LOST_NOTE] for n in (1, 2, 4, 5)}, views=[self.DONE_1])
        self.assertEqual(self.reruns(), [])
        self.assertEqual(result["rerun"]["failed"], [f"tests / {iphone[1]}"])
        self.assertEqual(len(result["rerun"]["lost"]), 4)

    def test_a_failed_join_alone_does_not_keep_the_lost_jobs_from_their_rerun(self):
        # The join fails whenever a job it joins never reported, so its failure is not one of its own.
        result, _ = self.run_it([job(1, SHARD, "cancelled", 0), job(2, IPHONE_1, "success", 19), job(3, JOIN, "failure", 1)])
        self.assertEqual(len(self.reruns()), 1)
        self.assertEqual(result["rerun"], {"lost": [f"tests / {SHARD}"], "lost_again": []})
        self.assertEqual(result["conclusion"], "success")

    def test_only_the_workflows_join_is_the_join(self):
        self.assertTrue(github_run.is_join_job("tests / join the results"))
        self.assertTrue(github_run.is_join_job("join the results"))
        self.assertFalse(github_run.is_join_job("tests / build the iPhone app (job 1 of 4)"))
        self.assertFalse(github_run.is_join_job("tests / join the results again"))

    def test_a_workflow_that_cannot_take_a_rerun_gets_none(self):
        result, _ = self.run_it([job(1, SHARD, "cancelled", 0)], supported=False, views=[self.DONE_1])
        self.assertEqual((self.reruns(), "rerun" in result), ([], False))

    def test_a_rerun_github_refuses_leaves_the_first_attempts_results_and_says_so(self):
        result, _ = self.run_it([job(1, SHARD, "cancelled", 0)], views=[self.DONE_1], rerun_fail=True)
        self.assertEqual(result["conclusion"], "failure")
        self.assertIn("already running", result["rerun"]["refused"])
        self.assertEqual(result["rerun"]["lost"], [f"tests / {SHARD}"])

    def test_the_wait_ignores_the_first_attempts_state_that_shows_for_a_moment(self):
        # After the re-run the run still reads "completed" with attempt 1 for a poll or two: that is not the end.
        result, _ = self.run_it([job(1, SHARD, "cancelled", 0)], views=[self.DONE_1, self.STALE, self.STALE, self.DONE_2])
        self.assertEqual(result["conclusion"], "success")
        self.assertGreaterEqual(len([c for c in self.gh_calls() if c[:2] == ["run", "view"]]), 4)


class RerunSupportedTests(RemoteTestCase):
    """Only a workflow whose join overwrites its artifact may be re-run (a re-run's join uploads the same name again)."""

    def workflow(self, upload):
        """Commits a tests.yml whose last step is `upload`; returns the commit."""
        path = self.repo / ".github" / "workflows" / "tests.yml"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("jobs:\n  collect:\n    steps:\n      - name: Show the summary\n        run: x\n\n" + upload)
        self.git("add", "-A")
        self.git("commit", "-q", "-m", "w")
        return self.git("rev-parse", "HEAD")

    def test_a_join_with_overwrite_is_supported(self):
        commit = self.workflow("      - name: Upload the results\n        uses: a/b\n        with:\n          overwrite: true\n")
        self.assertTrue(github_run.rerun_supported(self.repo, commit))

    def test_a_join_without_overwrite_is_not(self):
        commit = self.workflow("      - name: Upload the results\n        uses: a/b\n        with:\n          name: x\n")
        self.assertFalse(github_run.rerun_supported(self.repo, commit))

    def test_an_overwrite_in_another_step_does_not_count(self):
        commit = self.workflow("      - name: Upload the results\n        uses: a/b\n\n      - name: Other\n        with:\n          overwrite: true\n")
        self.assertFalse(github_run.rerun_supported(self.repo, commit))

    def test_a_tree_with_no_workflow_is_not_supported(self):
        self.assertFalse(github_run.rerun_supported(self.repo, self.head))


class RunLimitTests(unittest.TestCase):
    """RUN_LIMIT_MINUTES against the limits of .github/workflows/tests.yml's jobs, which its comment derives it from."""

    # The wait for a runner the limit adds to the jobs' limits, in minutes.
    RUNNER_WAIT_MINUTES = 10

    def test_a_run_may_take_the_plan_its_longest_job_and_the_join_each_at_its_limit_and_a_wait_for_a_runner(self):
        import yaml  # PyYAML, which Scripts/ios/check-licenses.py and its tests need too
        workflow = Path(github_run.__file__).resolve().parents[2] / ".github" / "workflows" / "tests.yml"
        jobs = yaml.safe_load(workflow.read_text(encoding="utf-8"))["jobs"]
        plan, join = jobs["plan"]["timeout-minutes"], jobs["collect"]["timeout-minutes"]
        longest = max(job["timeout-minutes"] for name, job in jobs.items() if name not in ("plan", "list", "collect"))
        self.assertGreaterEqual(github_run.RUN_LIMIT_MINUTES, plan + longest + join + self.RUNNER_WAIT_MINUTES)
        # A shared list's run has the plan and the list's own jobs, and no join.
        self.assertGreaterEqual(github_run.LIST_RUN_LIMIT_MINUTES, plan + jobs["list"]["timeout-minutes"] + self.RUNNER_WAIT_MINUTES)
        self.assertGreaterEqual(github_run.IDLE_WAIT_MINUTES, max(github_run.RUN_LIMIT_MINUTES, github_run.LIST_RUN_LIMIT_MINUTES),
                                "a push waits as long as the run in front of it may take")


if __name__ == "__main__":
    unittest.main()
