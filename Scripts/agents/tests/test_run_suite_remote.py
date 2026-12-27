"""Tests of run_suite.py --remote: the full suite on GitHub Actions, judged as a local run is.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

The push goes to a temporary bare repository. A stand-in for gh, a fake clock and
the repository's own push queue keep the tests away from live runs.
"""
import contextlib
import importlib.util
import io
import sys
import unittest
from unittest import mock

from remote_case import (AGENTS, FAILING_LOG, PASSING_LOG, STARTED, RemoteTestCase, results)
import github_run  # noqa: E402
import heavy_lock  # noqa: E402
import merge_shards  # noqa: E402
import run_suite  # noqa: E402

# The runner's script, whose name has hyphens, loaded by path: its rule for a request's "no_warnings" (TL57).
_spec = importlib.util.spec_from_file_location("run_on_runner", AGENTS / "run-on-runner.py")
runner = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(runner)

DONE = {"status": "completed", "conclusion": "success", "url": "https://github.example/runs/7001"}
# The tail of a full run's log, as xcodebuild prints it.
SUITE_PASSED = ("Test Suite 'All tests' passed at 2026-11-09 10:00:00.000.\n"
                "\t Executed 11853 tests, with 81 tests skipped and 0 failures (0 unexpected) in 900.0 (901.0) seconds\n"
                "** TEST SUCCEEDED **\n")
SUITE_FAILED = ("Test Suite 'All tests' failed at 2026-11-09 10:00:00.000.\n"
                "\t Executed 11853 tests, with 2 failures (0 unexpected) in 900.0 (901.0) seconds\n"
                "** TEST FAILED **\n")
# A Swift warning as the build on GitHub's runner prints one, from the runner's checkout.
RUNNER_WARNING = ("/Users/runner/work/TextMouth/TextMouth/TextMouthProductionTests/FormattedMarkdownWriterTests.swift:"
                  "758:13: warning: mutation of captured var 'ended' in concurrently-executing code")


class RunSuiteRemoteTests(RemoteTestCase):
    """run_suite.py --remote COMMIT NAME LOG, with a fake gh and a fake remote."""

    def setUp(self):
        super().setUp()
        # A remote suite must never ask for the heavy-work lock.
        patcher = mock.patch.object(heavy_lock, "held", side_effect=AssertionError("no heavy-work lock for a remote suite"))
        patcher.start()
        self.addCleanup(patcher.stop)
        self.log = self.folder / "suite.log"

    def run_remote(self, name="suite", **options):
        """Runs run_suite's remote path from the throwaway repository, with run_remote's keyword `options`; returns
        (status, stdout, stderr)."""
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            status = run_suite.run_remote(name, str(self.log), self.head, cwd=self.repo, **options)
        return status, out.getvalue(), err.getvalue()

    def gh_runs(self, *downloads, view=DONE):
        """Tells the fake gh a run starts, ends as `view` says, and uploads each of `downloads`."""
        self.gh_state({"list": [[STARTED]], "view": [view], "download": list(downloads)})

    def test_a_passing_remote_suite_exits_zero_and_leaves_the_log_where_a_local_one_would(self):
        self.gh_runs(results("PASSED\n", SUITE_PASSED))
        status, out, _ = self.run_remote()
        self.assertEqual(status, 0, out)
        self.assertEqual(self.log.read_text(), SUITE_PASSED)
        self.assertIn("Executed 11853 tests, with 81 tests skipped and 0 failures", out)
        self.assertIn("https://github.example/runs/7001", out)

    def test_a_log_in_a_folder_that_does_not_exist_yet_is_written_all_the_same(self):
        self.log = self.folder / "new-folder" / "suite.log"
        self.gh_runs(results("PASSED\n", SUITE_PASSED))
        status, out, _ = self.run_remote()
        self.assertEqual(status, 0, out)
        self.assertEqual(self.log.read_text(), SUITE_PASSED)

    def test_a_remote_log_keeps_the_link_and_the_permissions_of_its_target(self):
        """A reader following an existing log should see the new run, as for a local suite."""
        target = self.folder / "résultat.log"
        target.write_text(SUITE_FAILED * 2)
        target.chmod(0o600)
        self.log.symlink_to(target.name)
        self.gh_runs(results("PASSED\n", SUITE_PASSED))
        status, out, _ = self.run_remote()
        self.assertEqual(status, 0, out)
        self.assertTrue(self.log.is_symlink())
        self.assertEqual(target.read_text(), SUITE_PASSED)
        self.assertEqual(target.stat().st_mode & 0o777, 0o600)
        # If LOG already follows the download, publishing it must not truncate the source.
        run_suite.publish_log(target, self.log)
        self.assertEqual(target.read_text(), SUITE_PASSED)

    def test_a_log_that_cannot_be_written_names_the_kept_download(self):
        """An unusable destination must leave the only copy of the run available."""
        self.log.mkdir()
        self.gh_runs(results("PASSED\n", SUITE_PASSED))
        status, _, err = self.run_remote()
        self.assertEqual(status, 4)
        downloaded = self.folder / "suite.log.remote-1" / "run.log"
        self.assertIn(str(downloaded), err)
        self.assertEqual(downloaded.read_text(), SUITE_PASSED)

    def test_the_suite_pushed_is_the_full_suite_of_the_commit_to_testbuild_only(self):
        self.gh_runs(results("PASSED\n", SUITE_PASSED))
        self.run_remote("orchestrator-suite")
        refs = self.pushed_refs()
        self.assertEqual(list(refs), ["refs/heads/TestBuild"])
        request = self.pushed_request(refs["refs/heads/TestBuild"])
        self.assertTrue(request["full"])
        self.assertEqual((request["areas"], request["shards"]), (["all"], run_suite.shard.MAX_SHARDS),
                         "the full suite is every test, dealt out as widely as the workflow allows")
        self.assertEqual(request["requests"], [{"agent": "orchestrator-suite", "head": self.head}])
        self.assertIs(request["ios_size"], True, "the release check also measures the iPhone app")
        # The gate of every push of main measures the Mac app already; the Mac's build in the size job would make the
        # release check longer (run_remote's comment says why).
        self.assertNotIn("mac_size", request, "the release check does not ask for the Mac app's size")

    def test_a_merges_gate_leaves_out_the_iphone_apps_size(self):
        # The size job makes the device build when the request asks for the size: a full suite's sixth macOS job.
        self.gh_runs(results("PASSED\n", SUITE_PASSED))
        status, out, _ = self.run_remote("gate", ios_size=False)
        self.assertEqual(status, 0, out)
        request = self.pushed_request(self.pushed_refs()["refs/heads/TestBuild"])
        self.assertIs(request["ios_size"], False)
        self.assertTrue(request["full"], "the gate is still the full suite")

    def test_the_gate_and_the_release_check_both_ask_the_runner_to_refuse_a_swift_warning(self):
        # TL57: make check refuses a Swift warning, and until December 10, 2026 the merge gate's run did not.
        for ios_size in (False, True):
            with self.subTest(ios_size=ios_size):
                self.gh_runs(results("PASSED\n", SUITE_PASSED))
                self.run_remote("gate", ios_size=ios_size)
                request = self.pushed_request(self.pushed_refs()["refs/heads/TestBuild"])
                self.assertIs(request["no_warnings"], True)
                self.assertNotIn("cold", request, "the build starts from the runner's cache, as it always did")

    def shard_results(self, log, shards=1):
        """A `gh run download` answer as the workflow's join writes it for `shards` shards whose tests all passed, each
        with `log` as its run.log (every shard builds the same tree): the runner's own rule judges each shard by the
        request the gate pushes (enforce_no_warnings with suite_request's request), and the join's own code
        (merge_shards.merge) writes the files the Mac downloads."""
        passed = "Executed 11853 tests, with 81 tests skipped and 0 failures (0 unexpected)\nPASSED in 900 seconds\n"
        request = run_suite.suite_request("gate", self.head, ios_size=False)
        for number in range(1, shards + 1):
            shard = self.folder / "shards" / f"shard-results-{number}"
            shard.mkdir(parents=True)
            (shard / "run.log").write_text(log)
            output, _ = runner.enforce_no_warnings(request, passed, True, shard / "run.log")
            (shard / "run-summary.txt").write_text(output)
        joined = self.folder / "joined"
        merge_shards.merge(self.folder / "shards", joined, shards)
        return results((joined / "run-summary.txt").read_text(), (joined / "run.log").read_text())

    def test_a_swift_warning_in_the_build_fails_the_gate_though_every_test_passed(self):
        # The runner fails the shard, the join closes the run's log as failed, and the log's verdict is the exit status.
        self.gh_runs(self.shard_results(f"{RUNNER_WARNING}\n{SUITE_PASSED}"), view={**DONE, "conclusion": "failure"})
        status, out, _ = self.run_remote()
        self.assertEqual(status, 1, out)
        self.assertIn("with 81 tests skipped and 0 failures", out, "no test failed")

    def test_the_gate_lists_each_swift_warning_once_from_the_repositorys_top(self):
        # Both shards built the same tree and printed the same warning; the Executed line counts no failure, so the
        # listed warning is what says why the gate failed.
        self.gh_runs(self.shard_results(f"{RUNNER_WARNING}\n{SUITE_PASSED}", shards=2),
                     view={**DONE, "conclusion": "failure"})
        status, out, _ = self.run_remote()
        self.assertEqual(status, 1, out)
        self.assertIn("run_suite: Swift warnings in the build: 1 (make check allows none)\n", out)
        listed = "run_suite:   TextMouthProductionTests/FormattedMarkdownWriterTests.swift:758:13: warning: mutation of captured"
        self.assertEqual(out.count(listed), 1, out)

    def test_a_build_with_no_swift_warning_still_passes_the_gate_and_lists_none(self):
        # The same pieces, with no warning: the request's rule must not fail a clean run, nor the gate speak of warnings.
        self.gh_runs(self.shard_results(SUITE_PASSED))
        status, out, _ = self.run_remote()
        self.assertEqual(status, 0, out)
        self.assertNotIn("Swift warning", out)

    def test_a_remote_suite_with_failing_tests_exits_one(self):
        self.gh_runs(results("FAILED\n", SUITE_FAILED), view={**DONE, "conclusion": "failure"})
        status, out, _ = self.run_remote()
        self.assertEqual(status, 1)
        self.assertIn("run_suite: xcodebuild says TEST FAILED", out)

    def test_a_host_that_restarted_does_not_pass_though_its_last_suite_did(self):
        self.gh_runs(results("PASSED\n", "Restarting after unexpected exit, crash, or test timeout\n" + SUITE_PASSED))
        status, _, _ = self.run_remote()
        self.assertEqual(status, 1)

    def test_a_cancelled_run_has_no_verdict_and_writes_no_log(self):
        self.gh_runs({"fail": True}, view={**DONE, "conclusion": "cancelled"})
        status, _, err = self.run_remote()
        self.assertEqual(status, 4)
        self.assertIn("cancelled", err)
        self.assertNotIn("newer push", err)
        self.assertFalse(self.log.exists(), "a log from an older run must not be mistaken for this one's")

    def test_a_cancelled_run_names_an_overlapping_push_that_may_have_cancelled_it(self):
        """TL86: run_suite.py --remote names the overlapping push, saying 'possibly'."""
        cancelled = {**STARTED, **DONE, "conclusion": "cancelled",
                     "startedAt": "2026-12-18T15:59:56Z", "updatedAt": "2026-12-18T15:59:58Z"}
        newer = {**STARTED, "databaseId": 7003, "url": "https://github.example/runs/7003",
                 "event": "push", "createdAt": "2026-12-18T15:59:57Z"}
        self.gh_state({"list": [[STARTED]], "view": [{**DONE, "conclusion": "cancelled"}],
                       "active": [[], [newer, cancelled]], "download": [{"fail": True}]})
        status, _, err = self.run_remote()
        self.assertEqual(status, 4)
        self.assertIn("possibly cancelled by a newer push to TestBuild", err)
        self.assertIn(cancelled["url"], err)
        self.assertIn(newer["url"], err)
        self.assertFalse(self.log.exists())

    def test_a_rerun_with_the_same_log_is_never_judged_by_an_earlier_runs_log(self):
        # An earlier run left a passing log where this one's results would go (the review's blocker).
        for older in ("suite.log.remote", "suite.log.remote-1"):
            with self.subTest(older=older):
                folder = self.folder / older
                folder.mkdir(parents=True, exist_ok=True)
                (folder / "run.log").write_text(SUITE_PASSED)
                # This run ended in failure and brought back nothing.
                self.gh_runs({"fail": True}, view={**DONE, "conclusion": "failure"})
                status, _, err = self.run_remote()
                self.assertEqual(status, 4, "a run with no results has no verdict")
                self.assertIn("without a log", err)
                self.assertFalse(self.log.exists())

    def test_each_run_downloads_into_a_folder_of_its_own(self):
        self.gh_runs(results("PASSED\n", SUITE_PASSED))
        self.run_remote()
        self.gh_runs(results("PASSED\n", SUITE_PASSED))
        self.run_remote()
        folders = sorted(path.name for path in self.folder.glob("suite.log.remote-*"))
        self.assertEqual(folders, ["suite.log.remote-1", "suite.log.remote-2"])

    def test_a_push_that_fails_is_exit_four_and_frees_the_push_lock(self):
        self.patch_github(PUSH_REMOTE=str(self.folder / "no-such-remote.git"))
        status, _, err = self.run_remote()
        self.assertEqual(status, 4)
        self.assertIn("failed", err)
        with github_run.push_lock(self.repo, 0):
            pass  # The next sender can take its turn immediately.

    def test_a_remote_suite_queues_behind_one_sender_and_ahead_of_the_next(self):
        """TL42: wait in the common queue so a later sender cannot take the suite's turn."""
        self.gh_runs(results("PASSED\n", SUITE_PASSED))
        with contextlib.ExitStack() as earlier:
            earlier.enter_context(github_run.push_lock(self.repo, 60, description="earlier sender"))

            def hand_over(seconds):
                """Release the first ticket while the suite waits, then try to jump the queue."""
                earlier.close()
                self.assert_push_blocked()
                self.pause(seconds)

            self.patch_github(SLEEP=hand_over)
            status, out, err = self.run_remote()
        self.assertEqual(status, 0, err)
        self.assertIn("waiting behind earlier sender", out)

    def test_waiting_suites_reserve_different_folders_before_either_downloads(self):
        """Two senders with the same log name must never read one another's downloads."""
        first = run_suite.fresh_folder(self.log)
        second = run_suite.fresh_folder(self.log)
        self.assertNotEqual(first, second)
        self.assertTrue(first.is_dir() and second.is_dir())

    def test_a_second_suite_writing_the_same_log_cannot_hide_a_failure(self):
        """A sender can finish while another is still reporting its downloaded log."""
        self.gh_runs(results("FAILED\n", SUITE_FAILED), view={**DONE, "conclusion": "failure"})
        judge = run_suite.judge_log

        def another_suite_finished(path):
            """Publish a later pass before the first sender reads its own verdict."""
            self.log.write_text(SUITE_PASSED)
            return judge(path)

        with mock.patch.object(run_suite, "judge_log", another_suite_finished):
            status, out, _ = self.run_remote()
        self.assertEqual(status, 1, out)

    def test_the_command_line_takes_the_remote_option_before_name_and_log(self):
        self.gh_runs(results("PASSED\n", SUITE_PASSED))
        out = io.StringIO()
        argv = ["run_suite.py", "--remote", self.head, "suite", str(self.log)]
        with mock.patch.object(sys, "argv", argv), mock.patch.object(run_suite.os, "getcwd", return_value=str(self.repo)), \
                contextlib.redirect_stdout(out):
            status = run_suite.main()
        self.assertEqual(status, 0, out.getvalue())

    def with_iphone_build(self, summary, errors=""):
        """A `gh run download` answer holding the suite's files and the iPhone build's."""
        files = results("PASSED\n", SUITE_PASSED)["files"]
        return {"files": {**files, "ios-summary.txt": summary, "ios-errors.txt": errors}}

    def test_the_iphone_build_is_reported_by_file_and_never_changes_the_suites_verdict(self):
        errors = ("TextMouth/Phone/A.swift:3:4: error: bad\nTextMouth/Phone/A.swift:9:1: error: worse\n"
                  "TextMouth/Services/B.swift:1:1: error: also\nerror: Unable to find a destination\n")
        summary = "iOS build: FAILED\nErrors in the app: 4 in 2 files\nMinutes: 4.2\n"
        self.gh_runs(self.with_iphone_build(summary, errors))
        status, out, _ = self.run_remote()
        self.assertEqual(status, 0, "the tests passed, whatever the iPhone build did")
        self.assertIn("run_suite: iOS build of the merged tree on GitHub", out)
        self.assertIn("FAILED, 4 errors in 2 files", out)
        self.assertIn("run_suite:   TextMouth/Phone/A.swift: 2 errors", out)
        self.assertIn("run_suite:   TextMouth/Services/B.swift: 1 error\n", out)
        self.assertIn("run_suite:   (no file): 1 error\n", out)

    def test_the_iphone_report_explains_a_cache_failure_and_retry(self):
        """The retry and the reason for it must survive the download."""
        summary = "iOS build: FAILED\nReason: build stopped\nRetried: emptied the cache\n"
        errors = "error: 'module.modulemap' has been modified since the module file 'Darwin.pcm' was built\n"
        self.gh_runs(self.with_iphone_build(summary, errors))
        _, out, _ = self.run_remote()
        self.assertIn("FAILED (build stopped; the runner's module cache", out)
        self.assertIn("; emptied the cache)", out)

    def test_a_passing_iphone_build_is_one_line(self):
        self.gh_runs(self.with_iphone_build("iOS build: PASSED\nErrors in the app: 0 in 0 files\n"))
        _, out, _ = self.run_remote()
        self.assertIn("PASSED, 0 errors in 0 files", out)
        self.assertNotIn("run_suite:   ", out)

    def test_the_iphone_apps_size_is_printed_as_headlines_then_details(self):
        summary = ("iOS build: PASSED\nErrors in the app: 0 in 0 files\n"
                   "Size: iPhone app: 20.1 MB (20,123,456 bytes) in 90 files, within the 30 MB limit.\n"
                   "Size: iPhone app IPA: 8.0 MB (8,000,000 bytes).\n"
                   "Size detail: 9.0 MB (9,000,000 bytes)  TextMouth\n")
        self.gh_runs(self.with_iphone_build(summary))
        _, out, _ = self.run_remote()
        self.assertIn("run_suite: iPhone app size: iPhone app: 20.1 MB (20,123,456 bytes) in 90 files, within the 30 MB limit.\n", out)
        self.assertIn("run_suite: iPhone app size: iPhone app IPA: 8.0 MB (8,000,000 bytes).\n", out)
        self.assertIn("run_suite:   9.0 MB (9,000,000 bytes)  TextMouth\n", out)

    def test_a_run_with_no_iphone_build_says_nothing_of_one(self):
        self.gh_runs(results("PASSED\n", SUITE_PASSED))
        _, out, _ = self.run_remote()
        self.assertNotIn("iOS", out)

    def test_the_iphone_build_is_reported_even_when_the_tests_failed(self):
        files = results("FAILED\n", SUITE_FAILED)["files"]
        self.gh_runs({"files": {**files, "ios-summary.txt": "iOS build: PASSED\nErrors in the app: 0 in 0 files\n"}},
                     view={**DONE, "conclusion": "failure"})
        status, out, _ = self.run_remote()
        self.assertEqual(status, 1)
        self.assertIn("PASSED, 0 errors in 0 files", out)

    def with_interface_tests(self, summary):
        """A `gh run download` answer holding the suite's files and the interface tests' summary."""
        files = results("PASSED\n", SUITE_PASSED)["files"]
        return {"files": {**files, "ios-ui-summary.txt": summary, "ios-ui.log": "xcodebuild output\n"}}

    def test_the_interface_tests_are_reported_with_each_failure_and_never_change_the_suites_verdict(self):
        summary = ("iOS UI tests: FAILED\nExecuted 30 tests, with 6 tests skipped and 1 failures (0 unexpected) in 200.000 (200.000) seconds\n"
                   "FAILED PlaybackUITests.testA at TextMouthiOSUITests/PlaybackUITests.swift:9: no Pause\nReason: 1 test(s) failed\n")
        self.gh_runs(self.with_interface_tests(summary))
        status, out, _ = self.run_remote()
        self.assertEqual(status, 0, "the Mac tests passed, whatever the interface tests did")
        self.assertIn("run_suite: iPhone tests on GitHub", out)
        self.assertIn("FAILED; Executed 30 tests, with 6 tests skipped and 1 failures", out)
        self.assertIn("run_suite:   FAILED PlaybackUITests.testA at TextMouthiOSUITests/PlaybackUITests.swift:9: no Pause", out)

    def test_an_interface_test_that_passed_on_a_second_try_is_reported(self):
        retried = ("RETRIED ReaderUITests.testA (TextMouthiOSUITests) passed on try 2 of 2: try 1 failed when "
                   "SpringBoard crashed in Apple's install-progress code (TL49; SpringBoard-2026-12-06-151237.ips)")
        summary = ("iOS UI tests: PASSED\nExecuted 30 tests, with 6 tests skipped and 0 failures (0 unexpected) in 200.000 (200.000) seconds\n"
                   f"{retried}\n")
        self.gh_runs(self.with_interface_tests(summary))
        status, out, _ = self.run_remote()
        self.assertEqual(status, 0)
        self.assertIn(f"run_suite:   {retried}\n", out)

    def test_interface_tests_not_asked_for_are_not_mentioned(self):
        self.gh_runs(self.with_interface_tests("iOS UI tests: NOT ASKED\nReason: x\n"))
        _, out, _ = self.run_remote()
        self.assertNotIn("interface", out)

    def test_the_remote_option_needs_its_commit_name_and_log(self):
        err = io.StringIO()
        with mock.patch.object(sys, "argv", ["run_suite.py", "--remote", self.head, "suite"]), \
                contextlib.redirect_stderr(err):
            self.assertEqual(run_suite.main(), 2)
        self.assertIn("usage: run_suite.py [--remote COMMIT [--no-ios-size]] NAME LOG", err.getvalue())

    def test_the_command_line_takes_no_ios_size_after_the_commit(self):
        self.gh_runs(results("PASSED\n", SUITE_PASSED))
        out = io.StringIO()
        argv = ["run_suite.py", "--remote", self.head, "--no-ios-size", "suite", str(self.log)]
        with mock.patch.object(sys, "argv", argv), mock.patch.object(run_suite.os, "getcwd", return_value=str(self.repo)), \
                contextlib.redirect_stdout(out):
            status = run_suite.main()
        self.assertEqual(status, 0, out.getvalue())
        self.assertIs(self.pushed_request(self.pushed_refs()["refs/heads/TestBuild"])["ios_size"], False)

    def test_no_ios_size_without_remote_is_a_usage_error(self):
        # A local suite builds no iPhone app, so the option would mean nothing there.
        err = io.StringIO()
        with mock.patch.object(sys, "argv", ["run_suite.py", "--no-ios-size", "suite", str(self.log)]), \
                contextlib.redirect_stderr(err):
            self.assertEqual(run_suite.main(), 2)
        self.assertIn("usage:", err.getvalue())


if __name__ == "__main__":
    unittest.main()
