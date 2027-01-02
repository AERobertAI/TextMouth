"""Tests of the workflows that run the suite on GitHub: the safety rules they must keep.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Four files make the run (the first two are workflows):
- .github/workflows/test-build.yml  the caller for a push to the branch TestBuild;
- .github/workflows/tests.yml       the jobs themselves (plan, test shards, iPhone build, join), which
                                    check.yml, the reproducibility gate on main, calls too;
- .github/actions/setup-xcode/action.yml  the Xcode and XcodeGen every macOS job sets up;
- .github/actions/next-part/action.yml    one round of a job that works on a shared list of parts.

The repository is public, so what may start these workflows, what they may read, and what code they
may run matter. Python has no YAML reader in its standard library, so these tests read the files
as text: they check the lines that carry each rule, which the files' layout keeps simple.
"""
import json
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

import remote_case  # noqa: F401  (puts the scripts' folder on the path)
import github_run  # noqa: E402
import shared_list  # noqa: E402
import test_command  # noqa: E402

REPO = Path(test_command.AGENTS).parents[1]
WORKFLOWS = REPO / ".github" / "workflows"
CALLER = WORKFLOWS / "test-build.yml"
JOBS = WORKFLOWS / "tests.yml"
CHECK = WORKFLOWS / "check.yml"
SETUP_ACTION = REPO / ".github" / "actions" / "setup-xcode" / "action.yml"
NEXT_PART = REPO / ".github" / "actions" / "next-part" / "action.yml"


def code_of(path):
    """The file without its comment lines, so that a rule named in a comment does not count as the rule."""
    text = path.read_text(encoding="utf-8")
    return "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("#"))


def job_of(code, name):
    """The text of one job of a workflow, from its heading to the next job's."""
    jobs = code.split("\njobs:\n")[1]
    parts = re.split(r"(?m)^  ([a-z]+):\n", jobs)
    # parts is ["", name, body, name, body, ...]
    return dict(zip(parts[1::2], parts[2::2]))[name]


def trigger_of(code):
    """The text under a workflow's `on:`."""
    return re.search(r"^on:\n((?:[ \t]+.*\n|\n)+)", code + "\n", re.M).group(1)


class CallerTests(unittest.TestCase):
    """test-build.yml: what starts a run on TestBuild, and what keeps runs from touching each other's."""

    @classmethod
    def setUpClass(cls):
        cls.code = code_of(CALLER)

    def test_it_runs_for_a_push_to_testbuild_and_nothing_else(self):
        on = trigger_of(self.code)
        self.assertEqual(re.findall(r"^  (\w+):", on, re.M), ["push"], on)
        self.assertEqual(re.findall(r"branches: \[(.*?)\]", on), [github_run.BRANCH])

    def test_it_never_runs_for_pull_requests_forks_or_with_pull_request_target(self):
        for forbidden in ("pull_request", "pull_request_target", "workflow_run", "issue_comment", "workflow_dispatch",
                          "schedule"):
            self.assertNotIn(forbidden, self.code)

    def test_the_token_may_only_read_and_no_secret_is_used(self):
        self.assertRegex(self.code, r"(?m)^permissions:\n  contents: read\n")
        self.assertEqual(len(re.findall(r"(?m)^\s*permissions:", self.code)), 1, "no job may widen the permissions")
        self.assertNotIn("secrets", self.code)
        self.assertNotIn("GITHUB_TOKEN", self.code)

    def test_one_run_at_a_time_a_newer_push_cancels_an_older_run(self):
        self.assertRegex(self.code, r"(?m)^concurrency:\n  group: test-build\n  cancel-in-progress: true\n")

    def test_its_one_job_calls_the_shared_jobs_and_nothing_else(self):
        self.assertEqual(re.findall(r"(?m)^  ([a-z]+):\n", self.code.split("\njobs:\n")[1]), ["run"])
        self.assertEqual(re.findall(r"uses:\s*(\S+)", self.code), ["./.github/workflows/tests.yml"])
        self.assertNotIn("with:", self.code, "a push to TestBuild takes its request from the pushed commit")

    def test_the_workflow_is_named_as_github_run_looks_for_it(self):
        self.assertRegex(self.code, rf"(?m)^name: {re.escape(github_run.WORKFLOW_NAME)}\n")

    def test_the_gate_workflow_check_yml_does_not_also_run_for_a_push_to_testbuild(self):
        # check.yml (make check) runs for every push to main and every pull request. A push to
        # TestBuild must start this workflow alone: two builds of one commit would waste a runner.
        on = trigger_of(code_of(CHECK))
        self.assertRegex(on, r"push:\n\s+branches: \[main\]", "check.yml must name the branches it runs for")
        self.assertNotIn(github_run.BRANCH, on)

    def test_a_check_run_can_never_cancel_a_run_on_testbuild(self):
        # A concurrency group cancels the runs of its own name only: check.yml's must differ from this one's.
        groups = re.findall(r"(?m)^\s+group: (.*)$", code_of(CHECK))
        self.assertTrue(groups)
        for group in groups:
            self.assertNotIn("test-build", group)


class JobsTests(unittest.TestCase):
    """tests.yml: the jobs the suite runs as, for a push to TestBuild and for the gate."""

    @classmethod
    def setUpClass(cls):
        cls.code = code_of(JOBS)

    def job(self, name):
        return job_of(self.code, name)

    def test_it_is_called_by_other_workflows_and_starts_by_nothing_else(self):
        on = trigger_of(self.code)
        self.assertEqual(re.findall(r"^  (\w+):", on, re.M), ["workflow_call"], on)
        for forbidden in ("pull_request", "push:", "workflow_dispatch", "schedule", "workflow_run"):
            self.assertNotIn(forbidden, self.code)

    def test_it_has_no_concurrency_group_of_its_own(self):
        # A group in a called workflow can cancel the runs of whichever workflow calls it.
        self.assertNotIn("concurrency", self.code)

    def test_the_token_may_only_read_and_no_secret_is_used(self):
        self.assertRegex(self.code, r"(?m)^permissions:\n  contents: read\n")
        self.assertEqual(len(re.findall(r"(?m)^\s*permissions:", self.code)), 1, "no job may widen the permissions")
        self.assertNotIn("secrets", self.code)
        self.assertNotIn("GITHUB_TOKEN", self.code)

    def test_every_action_is_githubs_own_and_pinned_to_a_full_commit_hash_or_the_repositorys_own(self):
        uses = re.findall(r"uses:\s*(\S+)", self.code)
        self.assertGreaterEqual(len(uses), 5)
        for use in uses:
            with self.subTest(use=use):
                self.assertRegex(use, r"^(actions/(checkout|cache/restore|cache/save|upload-artifact|download-artifact)"
                                      r"@[0-9a-f]{40}|\./\.github/actions/(setup-xcode|next-part))$")

    def test_the_request_given_as_an_input_or_planned_reaches_a_job_only_through_the_environment(self):
        # Text of the request must never be part of a script, where a quote or a $( ) in it would be code.
        for place in re.finditer(r"\$\{\{\s*(inputs\.request-json|needs\.plan\.outputs\.request)\s*\}\}", self.code):
            line = self.code[self.code.rfind("\n", 0, place.start()) + 1:self.code.index("\n", place.end())]
            with self.subTest(line=line.strip()):
                self.assertRegex(line, r"^\s+REQUEST_JSON: \$\{\{", "the request may only be set as an environment value")

    def test_there_are_six_jobs_plan_test_ios_size_list_and_collect(self):
        self.assertEqual(re.findall(r"(?m)^  ([a-z]+):\n", self.code.split("\njobs:\n")[1]),
                         ["plan", "test", "ios", "size", "list", "collect"])

    def test_only_the_test_iphone_and_size_jobs_use_a_macos_runner_and_the_others_are_cheap_linux_jobs(self):
        for name in ("test", "ios", "size"):
            self.assertIn("runs-on: xcode-27", self.job(name), "the runner-images Xcode 27 image (macos-26 has Xcode 26 only)")
        for name in ("plan", "collect"):
            self.assertRegex(self.job(name), r"runs-on: ubuntu-24\.04\n")
        self.assertIn("runs-on: ${{ needs.plan.outputs.list_runner }}\n", self.job("list"), "the plan says which of the two")
        for name in ("plan", "test", "ios", "size", "list", "collect"):
            self.assertRegex(self.job(name), r"timeout-minutes: \d+\n")

    def test_the_macos_jobs_set_up_the_pinned_xcode_through_the_one_local_action(self):
        for name in ("test", "ios", "size", "list"):
            self.assertIn("uses: ./.github/actions/setup-xcode", self.job(name))
        self.assertNotIn("xcodegen.zip", self.code, "the toolchain is pinned in the local action alone")
        self.assertNotIn("XCODE_VERSION", self.code)

    def test_the_caches_name_the_xcode_the_action_selected_and_no_version_is_written_in_a_workflow(self):
        # One place pins the version (the local action); the keys read it from the step's output, so a new Xcode
        # needs no second edit and an old cache of another Xcode is never restored.
        self.assertNotRegex(self.code, r"-xcode-\d")
        for name in ("test", "ios"):
            job = self.job(name)
            self.assertIn("id: xcode\n        uses: ./.github/actions/setup-xcode", job)
            for key in re.findall(r"key: (build-.+)", job):
                self.assertIn("xcode-${{ steps.xcode.outputs.xcode-version }}-", key)

    def test_the_tests_run_through_the_shared_runner_and_the_project_is_generated_first(self):
        self.assertLess(self.code.index("make generate"), self.code.index("run-on-runner.py"))
        self.assertNotIn("xcodebuild test", self.code, "the test command comes from test_command.py alone")
        self.assertNotIn("run-area.py", self.code, "the test command comes from test_command.py alone")

    def test_the_shards_run_side_by_side_and_one_failing_does_not_cancel_the_others(self):
        test = self.job("test")
        self.assertIn("fail-fast: false", test)
        self.assertIn("needs: plan", test)
        self.assertIn("matrix: ${{ fromJSON(needs.plan.outputs.matrix) }}", test)

    def test_the_iphone_work_is_a_matrix_of_jobs_the_plan_counts_and_one_failing_does_not_cancel_the_others(self):
        ios = self.job("ios")
        self.assertIn("fail-fast: false", ios)
        self.assertIn("matrix: ${{ fromJSON(needs.plan.outputs.ios_matrix) }}", ios)
        plan = self.job("plan")
        for output in ("ios_shards", "ios_matrix"):
            self.assertIn(f"{output}: ${{{{ steps.plan.outputs.{output} }}}}", plan)

    def test_each_iphone_job_runs_its_own_slice_of_the_classes(self):
        ios = self.job("ios")
        step = ios[ios.index("Run the iPhone interface tests"):]
        command = re.search(r"run: (python3 .*run-ios-ui-tests\.py.*)", step).group(1)
        self.assertIn("--shard ${{ matrix.shard }} --of ${{ needs.plan.outputs.ios_shards }}", command)

    def test_the_iphone_jobs_artifacts_have_names_of_their_own_and_the_join_reads_them_all(self):
        ios = self.job("ios")
        self.assertEqual(re.findall(r"name: (ios-[a-z-]+)-\$\{\{ matrix.shard \}\}", ios),
                         ["ios-results", "ios-results", "ios-results", "ios-ui-result-bundle", "ios-unit-result-bundle"])
        self.assertNotRegex(ios, r"name: ios-[a-z-]+\n", "no job may upload under a name another job uses")
        collect = self.job("collect")
        self.assertIn("pattern: ios-results-*", collect)
        self.assertRegex(collect, r"merge_shards\.py --size build/size build/shards build/remote "
                                  r"\$\{\{ needs\.plan\.outputs\.shards \}\} build/ios \$\{\{ needs\.plan\.outputs\.ios_shards \}\}")

    def test_only_the_first_iphone_job_saves_the_build_products(self):
        ios = self.job("ios")
        save = ios[ios.index("Save the build products"):]
        self.assertIn("matrix.shard == 1 &&", save.split("uses:")[0])

    def test_the_join_waits_for_the_shards_the_iphone_build_and_the_size_and_runs_whether_they_passed_failed_or_were_stopped(self):
        collect = self.job("collect")
        self.assertIn("needs: [plan, test, ios, size]", collect)
        self.assertRegex(collect, r"if: \$\{\{ always\(\)")

    def test_the_results_are_uploaded_even_when_the_tests_fail(self):
        for name, artifact in (("test", "shard-results-"), ("ios", "ios-results"), ("size", "size-results"),
                               ("collect", github_run.ARTIFACT)):
            with self.subTest(job=name):
                job = self.job(name)
                step = job[job.index(f"name: {artifact}") - 300:]
                self.assertIn("if: always()", step.split("path:")[0])
                self.assertRegex(job, r"retention-days: [1-9]\b")

    def test_the_iphone_builds_upload_waits_and_retries_twice_and_no_try_can_fail_the_job(self):
        # Run 42932008427 (ETIMEDOUT) and run 47489861131 (ENOTFOUND, TL45): wait before the second upload, and add a
        # third after a longer wait; none may fail the job.
        ios = self.job("ios")
        first = ios[ios.index("name: Upload the iPhone build's results\n"):ios.index("name: Wait before retrying the iPhone build's upload")]
        wait1 = ios[ios.index("name: Wait before retrying the iPhone build's upload"):ios.index("name: Upload the iPhone build's results again")]
        second = ios[ios.index("name: Upload the iPhone build's results again"):ios.index("name: Wait before a third try of the iPhone build's upload")]
        wait2 = ios[ios.index("name: Wait before a third try of the iPhone build's upload"):ios.index("name: Upload the iPhone build's results a third time")]
        third = ios[ios.index("name: Upload the iPhone build's results a third time"):ios.index("name: Upload the interface tests' result bundle")]
        self.assertIn("id: upload", first)
        self.assertIn("id: upload2", second)
        for step in (first, wait1, second, wait2, third):
            self.assertIn("continue-on-error: true", step)
        for step in (wait1, second):
            self.assertIn("steps.upload.outcome == 'failure'", step)
        for step in (wait2, third):
            self.assertIn("steps.upload.outcome == 'failure' && steps.upload2.outcome == 'failure'", step)
        delay1 = int(re.search(r"sleep (\d+)", wait1).group(1))
        delay2 = int(re.search(r"sleep (\d+)", wait2).group(1))
        self.assertGreaterEqual(delay1, 30)
        self.assertGreater(delay2, delay1)
        for attempt in (first, second, third):
            self.assertIn("name: ios-results", attempt)

    def test_every_upload_overwrites_so_that_a_rerun_of_a_job_can_upload_again(self):
        # github_run.rerun_lost_jobs re-runs the jobs no runner took, and the join after them, in the same run. An upload
        # of a name the first attempt already made fails without `overwrite`, and the join would then hand on the first
        # attempt's results (github_run.rerun_supported reads the join's step for this). The nine uploads are each shard's
        # results and failed result bundle, the iPhone job's results and their one retry, its interface tests' and its unit
        # tests' result bundles, the size job's results and their one retry, and the join's results.
        uploads = re.split(r"(?m)^      - name: ", self.code)
        steps = [step for step in uploads if "uses: actions/upload-artifact@" in step]
        self.assertGreaterEqual(len(steps), 9)
        for step in steps:
            with self.subTest(step=step.split("\n")[0]):
                self.assertIn("overwrite: true", step)

    def test_the_artifact_the_mac_downloads_is_made_by_the_join_alone(self):
        for name in ("test", "ios", "size"):
            self.assertNotIn(f"name: {github_run.ARTIFACT}\n", self.job(name))
        self.assertIn(f"name: {github_run.ARTIFACT}\n", self.job("collect"))

    def test_the_join_has_the_name_github_run_knows_it_by(self):
        # rerun_lost_jobs leaves the join out of the jobs that ran and failed, by this name (github_run.is_join_job), since
        # the join fails whenever a job it joins does. Renamed here alone, every run with a lost job would count its failed
        # join as a job that ran and failed, and none would be re-run (TL39).
        self.assertRegex(self.job("collect"), rf"^    name: {re.escape(github_run.JOIN_JOB_NAME)}\n")

    def test_the_join_passes_the_iphone_builds_files_on_to_the_mac(self):
        collect = self.job("collect")
        for name in ("ios-summary.txt", "ios-errors.txt"):
            self.assertIn(f"build/remote/{name}", collect)

    def test_the_join_passes_the_interface_tests_files_on_to_the_mac(self):
        collect = self.job("collect")
        for name in ("ios-ui-summary.txt", "ios-ui.log"):
            self.assertIn(f"build/remote/{name}", collect)
        ios = self.job("ios")
        for name in ("ios-ui-summary.txt", "ios-ui.log"):
            self.assertEqual(ios.count(f"build/remote-ios/{name}"), 3, f"all three tries of the upload carry {name}")

    def test_the_iphone_job_writes_the_request_then_builds_then_runs_the_interface_tests_after_the_build(self):
        ios = self.job("ios")
        order = [ios.index(text) for text in ("Write the request", "Download the iOS platform", "run-ios-build.py",
                                               "Restart the audio service", "run-ios-ui-tests.py", "Did the build finish?")]
        self.assertEqual(order, sorted(order), "the steps are out of order")

    def test_the_interface_tests_step_runs_unless_cancelled_and_sets_nothing_itself(self):
        ios = self.job("ios")
        step = ios[ios.index("name: Run the iPhone interface tests"):]
        step = step[:step.index("\n\n")]
        self.assertIn("if: ${{ !cancelled() }}", step)
        self.assertNotIn("env:", step, "the step sets no variable; the script alone lets a test make sound")
        self.assertNotIn("TEXTMOUTH_UI_SOUND", ios, "the workflow does not name the sound variable in code")

    def test_the_request_reaches_the_iphone_job_only_through_the_environment(self):
        ios = self.job("ios")
        step = ios[ios.index("name: Write the request"):]
        step = step[:step.index("\n\n")]
        self.assertIn("REQUEST_JSON: ${{ needs.plan.outputs.request }}", step)
        self.assertIn("""printf '%s\\n' "$REQUEST_JSON" > .github/test-request.json""", step)

    def test_a_failed_interface_test_fails_only_the_iphone_job_and_the_join_still_runs(self):
        # The script exits 1 for a failed test; the later steps are not skipped, and the join runs whatever its needs did.
        ios = self.job("ios")
        for name in ("Did the build finish?", "Save the build products", "Upload the iPhone build's results"):
            step = ios[ios.index(f"name: {name}"):]
            self.assertRegex(step.split("uses:")[0].split("run:")[0], r"if: (\$\{\{ )?(!cancelled\(\)|always\(\))", name)
        self.assertIn("needs: [plan, test, ios, size]", self.job("collect"))
        between = ios[ios.index("name: Run the iPhone interface tests"):ios.index("name: Did the build finish?")]
        self.assertNotIn("continue-on-error", between, "a failed interface test must fail the job")

    def test_the_interface_tests_result_bundle_is_uploaded_only_on_failure(self):
        ios = self.job("ios")
        bundle = ios[ios.index("name: Upload the interface tests' result bundle"):]
        self.assertIn("if: ${{ failure() }}", bundle.split("uses:")[0])
        self.assertIn("path: build/remote-ios/ios-ui-result.xcresult", bundle)

    def test_the_unit_tests_result_bundle_is_uploaded_only_on_failure_too(self):
        # run-ios-ui-tests.py runs the unit tests in a run of their own, whose bundle the interface tests' does not hold.
        ios = self.job("ios")
        bundle = ios[ios.index("name: Upload the unit tests' result bundle"):]
        self.assertIn("if: ${{ failure() }}", bundle.split("uses:")[0])
        self.assertIn("continue-on-error: true", bundle.split("uses:")[0])
        self.assertIn("path: build/remote-ios/ios-unit-result.xcresult", bundle.split("- name:")[0])

    def scripts_constants(self):
        """The limits the two iPhone scripts hold, as {script: module}."""
        import importlib.util
        modules = {}
        for name in ("run-ios-build.py", "run-ios-ui-tests.py"):
            spec = importlib.util.spec_from_file_location("limits_" + name[:-3].replace("-", "_"), test_command.AGENTS / name)
            module = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(module)
            modules[name] = module
        return modules

    def step_limit(self, ios, step_name):
        """The `timeout-minutes` of the step called `step_name`, or None when it has none."""
        step = ios[ios.index(f"name: {step_name}"):]
        step = step.split("\n      - name:")[0]
        found = re.search(r"timeout-minutes: (\d+)", step)
        return int(found.group(1)) if found else None

    def test_the_interface_tests_step_has_a_limit_that_holds_the_scripts_whole_run(self):
        # The script cuts its tests' limit by the set-up's time (STEP_BUDGET_MINUTES), so that it can write its results
        # before the runner stops the step; that budget and the kill's grace must fit in the step's limit.
        ui = self.scripts_constants()["run-ios-ui-tests.py"]
        step = self.step_limit(self.job("ios"), "Run the iPhone interface tests")
        self.assertEqual(step, 55)
        self.assertLessEqual(ui.STEP_BUDGET_MINUTES + 1, step, "the budget and a minute's margin fit the step")
        self.assertEqual(ui.DEFAULT_LIMIT_MINUTES, 40)
        # The wait for the simulator's first minutes comes out of the same step, beside the tests' own limit: a unit run
        # leaves the interface tests about 10 minutes to wait (they begin about 13 minutes after the boot without it).
        self.assertGreaterEqual(ui.STEP_BUDGET_MINUTES - ui.DEFAULT_LIMIT_MINUTES - ui.KILL_GRACE_SECONDS / 60, 10,
                                "the step holds a ten-minute wait beside the tests' own limit")
        # The set-up's worst case: every simctl call at its limit and the boot's wait; the tests keep a useful time after it.
        setup = (ui.SETUP_SIMCTL_CALLS * ui.SIMCTL_SECONDS + ui.FIRST_BOOT_SECONDS + ui.BOOT_SECONDS) / 60
        left = ui.STEP_BUDGET_MINUTES - setup - ui.KILL_GRACE_SECONDS / 60
        self.assertGreaterEqual(left, ui.LEAST_TEST_MINUTES, "a set-up in which every call used its whole limit leaves no time for tests")

    def test_the_iphone_job_has_room_for_every_steps_limit_added_up(self):
        # The platform download, the build and its grace, and the interface tests' step (set-up, tests, and the kill's grace),
        # each at its limit, must fit in the job's.
        modules = self.scripts_constants()
        ios = self.job("ios")
        job = int(re.search(r"timeout-minutes: (\d+)", ios).group(1))
        download = self.step_limit(ios, "Download the iOS platform")
        build = modules["run-ios-build.py"].DEFAULT_LIMIT_MINUTES + 1
        tests = self.step_limit(ios, "Run the iPhone interface tests")
        self.assertGreaterEqual(job, download + build + tests, "the job's limit is under the sum of its steps' limits")

    def test_the_result_bundle_is_uploaded_only_on_failure(self):
        job = self.job("test")
        bundle = job[job.index("Upload the result bundle"):]
        self.assertIn("if: failure()", bundle.split("path:")[0])

    def test_only_the_first_shard_saves_the_build_products_and_never_after_a_cancel(self):
        job = self.job("test")
        save = job[job.index("Save the build products"):]
        self.assertIn("!cancelled() && matrix.shard == 1 &&", save.split("uses:")[0])

    def test_each_cache_is_saved_only_on_a_miss_and_without_the_logs_folder(self):
        # The Mac's cache is one a day; the iPhone's is one for each commit (see the next test).
        for name, derived in (("test", "build/remote-DerivedData"), ("ios", "build/remote-DerivedData-ios")):
            with self.subTest(job=name):
                job = self.job(name)
                keys = [line.strip() for line in job.splitlines() if line.strip().startswith("key:")]
                self.assertEqual(len(keys), 2, "a restore and a save")
                for key in keys:
                    self.assertIn("steps.day.outputs.day", key)
                    if name == "test":
                        self.assertNotIn("github.sha", key, "a key that changes with every push fills the cache")
                for step in ("Restore the build products", "Save the build products"):
                    part = job[job.index(step):]
                    part = part[:part.index("key:")]
                    self.assertIn(f"!{derived}/Logs", part, f"{step} must leave the Logs folder out")
                save = job[job.index("Save the build products"):]
                self.assertIn("steps.cache.outputs.cache-hit != 'true'", save.split("uses:")[0])

    def test_the_iphone_cache_is_made_again_for_each_commit_and_the_newest_is_restored(self):
        """Run 43716590818 restored the day's first cache, made 6 hours before from another tree, and compiled all 1,086 files
        of its modules in 8 to 12 minutes. The key holds the commit, so every run that finishes a build leaves its products
        for the next, and the restore falls back to the newest cache by the key's prefix, which the commit does not end."""
        job = self.job("ios")
        keys = [line.strip() for line in job.splitlines() if line.strip().startswith("key:")]
        self.assertEqual(len(keys), 2)
        for key in keys:
            self.assertTrue(key.endswith("-${{ steps.day.outputs.day }}-${{ github.sha }}"), key)
        fallback = job[job.index("restore-keys:"):].splitlines()[1].strip()
        self.assertEqual(fallback, "build-ios-v2-${{ runner.os }}-${{ runner.arch }}-xcode-${{ steps.xcode.outputs.xcode-version }}-")
        for key in keys:
            self.assertTrue(key.split("key: ")[1].startswith(fallback), "the prefix must match the keys it falls back to")

    def test_a_days_cache_is_saved_only_from_a_build_that_finished(self):
        # The cache is one a day and never saved again once it exists: the first probe run of November 10 lacked the
        # iOS platform, stopped after 20 seconds, saved that, and kept the day's real build from being saved.
        for name in ("test", "ios"):
            with self.subTest(job=name):
                job = self.job(name)
                finished = job[job.index("Did the build finish?"):]
                self.assertIn("if: ${{ !cancelled() }}", finished.split("run:")[0], "it must run after a failed step too")
                save = job[job.index("Save the build products"):]
                self.assertIn("steps.built.outputs.finished == 'true'", save.split("uses:")[0])
                self.assertLess(job.index("Did the build finish?"), job.index("Save the build products"))

    def test_the_two_jobs_caches_have_names_of_their_own(self):
        keys = re.findall(r"key: (build-[a-z]+(?:-[a-z]+)?)-", self.code)
        self.assertEqual(sorted(set(keys)), ["build-ios", "build-test-build"])

    def test_a_cold_request_uses_no_cache_in_either_job(self):
        for name in ("test", "ios"):
            job = self.job(name)
            for step in ("Restore the build products", "Save the build products", "Keep unchanged files looking unchanged"):
                part = job[job.index(step):]
                self.assertIn("needs.plan.outputs.cold != 'true'", part.split("uses:")[0].split("run:")[0], f"{name}: {step}")

    def test_the_build_products_are_restored_before_the_files_times_are_set_and_the_build_runs(self):
        job = self.job("test")
        order = [job.index(name) for name in ("Restore the build products", "Generate the Xcode project",
                                              "restore_mtimes.py", "run-on-runner.py")]
        self.assertEqual(order, sorted(order))

    def test_the_iphone_build_is_the_shared_script_and_a_request_can_leave_it_out(self):
        ios = self.job("ios")
        self.assertIn("run-ios-build.py", ios)
        self.assertIn("if: ${{ needs.plan.outputs.ios == 'true' }}", ios.split("runs-on:")[0])
        self.assertNotIn("xcodebuild", ios, "the build command lives in run-ios-build.py, the download's in "
                                            "download-ios-platform.sh")
        self.assertIn("download-ios-platform.sh", ios.split("run-ios-build.py")[0], "the platform comes before the build")

    def test_the_download_of_the_platform_is_one_script_and_a_failed_download_never_stops_the_job(self):
        ios = self.job("ios")
        step = ios[ios.index("name: Download the iOS platform"):].split("\n      - name:")[0]
        self.assertIn("run: bash Scripts/agents/download-ios-platform.sh", step)
        self.assertIn("continue-on-error: true", step)
        script = (REPO / "Scripts" / "agents" / "download-ios-platform.sh").read_text(encoding="utf-8")
        self.assertIn("xcodebuild -downloadPlatform iOS", script)
        self.assertIn("for attempt in 1 2 3", script, "tried up to three times, as the inline step was")

    def test_the_download_script_is_valid_bash_and_executable(self):
        import os
        import subprocess
        path = REPO / "Scripts" / "agents" / "download-ios-platform.sh"
        self.assertTrue(os.access(path, os.X_OK))
        self.assertEqual(subprocess.run(["bash", "-n", str(path)], capture_output=True).returncode, 0)

    def test_the_request_path_is_the_one_the_mac_pushes(self):
        self.assertIn(github_run.REQUEST_PATH, self.code)


def strings_in(value):
    """Every string in a value parsed from YAML (a mapping's keys and values, a list's items), in their order."""
    if isinstance(value, str):
        return [value]
    if isinstance(value, dict):
        return [text for key, item in value.items() for text in strings_in(key) + strings_in(item)]
    if isinstance(value, list):
        return [text for item in value for text in strings_in(item)]
    return []


def needs_of(job):
    """The jobs a parsed job needs, as a list (`needs:` may be one name or a list)."""
    needs = job.get("needs", [])
    return [needs] if isinstance(needs, str) else list(needs)


def step_named(job, name):
    """The parsed step of `job` called `name`."""
    return next(step for step in job["steps"] if step.get("name") == name)


def uploads_of(job):
    """The parsed steps of `job` that upload an artifact."""
    return [step for step in job["steps"] if step.get("uses", "").startswith("actions/upload-artifact@")]


def run_argument(command, option):
    """The value after `option` in a step's `run` command."""
    return re.search(rf"{re.escape(option)} (\S+)", command).group(1)


class SharedListTests(unittest.TestCase):
    """The job `list` and its rounds: what test_shared_list.py, which carries out their steps, can't see."""

    @classmethod
    def setUpClass(cls):
        import yaml
        cls.jobs = yaml.safe_load(JOBS.read_text(encoding="utf-8"))["jobs"]
        cls.job = cls.jobs["list"]
        cls.steps = yaml.safe_load(NEXT_PART.read_text(encoding="utf-8"))["runs"]["steps"]

    def test_a_shared_list_keeps_its_build_products_on_its_own_mac(self):
        """A new cache of the simulator build at every commit filled the repository's cache (TL09)."""
        for step in [*self.job["steps"], *self.steps]:
            if step.get("uses", "").startswith("actions/cache"):
                self.assertNotIn("remote-DerivedData", step["with"]["path"], step["name"])

    def test_a_request_runs_either_the_list_or_the_other_jobs(self):
        self.assertEqual(self.job["if"], "${{ needs.plan.outputs.list == 'true' }}")
        self.assertEqual(self.jobs["test"]["if"], "${{ needs.plan.outputs.list != 'true' }}")
        self.assertIn("needs.plan.outputs.list != 'true'", self.jobs["collect"]["if"])
        # The plan itself turns the other two off (test_shared_list.py, PlanTests).
        self.assertEqual((self.jobs["ios"]["if"], self.jobs["size"]["if"]),
                         ("${{ needs.plan.outputs.ios == 'true' }}", "${{ needs.plan.outputs.size == 'true' }}"))

    def test_a_list_that_the_plan_refuses_fails_the_plan(self):
        step = next(step for step in self.jobs["plan"]["steps"] if step.get("id") == "plan")
        # The two commands that GitHub documents for a step's shell. Only the one that is named fails when the plan does,
        # whose output goes through tee.
        shell = {None: ["bash", "-e"], "bash": ["bash", "--noprofile", "--norc", "-eo", "pipefail"]}[step.get("shell")]
        for kind, stops in (("sped", True), ("speed", False)):
            with self.subTest(kind=kind), tempfile.TemporaryDirectory() as folder:
                (Path(folder) / ".github").mkdir()
                (Path(folder) / "Scripts").symlink_to(REPO / "Scripts")
                environment = {"PATH": os.environ["PATH"], "GITHUB_OUTPUT": str(Path(folder) / "output"),
                               "REQUEST_JSON": json.dumps({"list": [{"name": "speed", "kind": kind}]})}
                done = subprocess.run([*shell, "-c", step["run"]], cwd=folder, env=environment, capture_output=True, text=True)
                self.assertIs(done.returncode != 0, stops, done.stderr)

    def test_the_job_ends_before_githubs_limit_and_after_its_last_part(self):
        self.assertLess(self.job["timeout-minutes"], 360)
        self.assertGreaterEqual(self.job["timeout-minutes"], shared_list.LIST_MINUTES + shared_list.MARGIN_MINUTES)
        self.assertIs(self.job["strategy"]["fail-fast"], False)

    def test_there_are_rounds_for_the_longest_list_and_every_mac_but_one_lost_and_they_are_all_alike(self):
        rounds = [step for step in self.job["steps"] if step.get("uses") == "./.github/actions/next-part"]
        # A turn of a part costs a job one round at most, whether it does the part or loses the race for it (test_shared_list.py).
        # Each Mac that is lost adds a turn, and the last round finds that nothing is left. Three are for results sent again.
        self.assertGreaterEqual(len(rounds), shared_list.MOST_PARTS + (shared_list.MOST_JOBS - 1) + 1 + 3)
        self.assertTrue(all(each == rounds[0] for each in rounds))
        self.assertIs(rounds[0]["continue-on-error"], True)

    def test_a_rounds_actions_are_githubs_own_and_the_same_versions_as_the_workflows(self):
        uses = {step["uses"] for step in self.steps if "uses" in step}
        self.assertEqual({use.split("@")[0] for use in uses}, {"actions/upload-artifact", "actions/download-artifact"})
        for use in uses:
            self.assertIn(f"uses: {use} #", JOBS.read_text(encoding="utf-8"))

    def test_every_upload_has_the_name_of_its_own_that_the_choice_gave_it_and_may_fail(self):
        uploads = [step for step in self.steps if "upload-artifact" in step.get("uses", "")]
        self.assertEqual([step["with"]["name"] for step in uploads],
                         [f"${{{{ steps.choice.outputs.{name} }}}}" for name in ("claim", "results", "done")])
        for step in uploads:
            with self.subTest(step=step["name"]):
                self.assertEqual(step["with"]["if-no-files-found"], "error")
                self.assertIs(step["continue-on-error"], True)

    def test_a_round_reads_the_marks_by_the_names_they_have_and_needs_no_permission(self):
        for step in self.steps:
            if "download-artifact" in step.get("uses", ""):
                self.assertEqual(step["with"], {"pattern": shared_list.MARKS_PATTERN, "path": "build/list/marks"})
        for word in ("token", "secrets", "permissions"):
            self.assertNotIn(word, code_of(NEXT_PART))


class ParsedWorkflowTests(unittest.TestCase):
    """tests.yml read as YAML (PyYAML, which Scripts/ios/check-licenses.py and its tests need too): the names that every job
    must spell alike (needs, outputs, step ids, artifacts, and paths), and the size job's limits and conditions."""

    @classmethod
    def setUpClass(cls):
        import yaml
        cls.jobs = yaml.safe_load(JOBS.read_text(encoding="utf-8"))["jobs"]
        cls.size = cls.jobs["size"]

    def test_every_job_needs_only_jobs_defined_before_it(self):
        names = list(self.jobs)
        for name, job in self.jobs.items():
            for needed in needs_of(job):
                with self.subTest(job=name, needs=needed):
                    self.assertIn(needed, names[:names.index(name)])

    def test_every_needs_expression_names_a_job_it_needs_and_an_output_that_job_declares(self):
        # GitHub gives a job only its own needs' results and outputs; a misspelt output reads as an empty string, which
        # would silently skip a job or a step.
        found = 0
        for name, job in self.jobs.items():
            for text in strings_in(job):
                for needed, output in re.findall(r"needs\.([a-z_]+)\.(?:outputs\.([a-z_]+)|result)", text):
                    found += 1
                    with self.subTest(job=name, expression=f"needs.{needed}.{output or 'result'}"):
                        self.assertIn(needed, needs_of(job))
                        if output:
                            self.assertIn(output, self.jobs[needed].get("outputs", {}))
        self.assertGreater(found, 20, "the expressions were found")

    def test_every_step_expression_names_a_step_of_its_own_job(self):
        for name, job in self.jobs.items():
            ids = {step["id"] for step in job["steps"] if "id" in step}
            for text in strings_in(job["steps"]):
                for step_id in re.findall(r"steps\.([a-z_-]+)\.(?:outputs|outcome|conclusion)", text):
                    with self.subTest(job=name, step=step_id):
                        self.assertIn(step_id, ids)

    def test_the_plans_outputs_are_the_lines_plan_shards_prints_each_under_its_own_name(self):
        import plan_shards
        import ios_ui_tests
        outputs = self.jobs["plan"]["outputs"]
        for name, value in outputs.items():
            with self.subTest(output=name):
                self.assertEqual(value, f"${{{{ steps.plan.outputs.{name} }}}}")
        import contextlib
        import io
        import tempfile
        from unittest import mock
        with tempfile.TemporaryDirectory() as folder:
            request = Path(folder) / "request.json"
            request.write_text('{"mac_size": true}')
            printed = io.StringIO()
            # The request asks for no iPhone test, so the tree's iPhone tests need not be read.
            with mock.patch.object(ios_ui_tests, "unit_counts", return_value={}), \
                    mock.patch.object(ios_ui_tests, "test_counts", return_value={}), contextlib.redirect_stdout(printed):
                self.assertEqual(plan_shards.main([str(request)]), 0)
        self.assertEqual(sorted(line.split("=", 1)[0] for line in printed.getvalue().splitlines()), sorted(outputs))

    def test_the_join_downloads_only_artifacts_another_job_uploads(self):
        uploaded = [step["with"]["name"].replace("${{ matrix.shard }}", "*")
                    for name, job in self.jobs.items() if name != "collect" for step in uploads_of(job)]
        downloads = [step["with"] for step in self.jobs["collect"]["steps"]
                     if step.get("uses", "").startswith("actions/download-artifact@")]
        self.assertEqual(len(downloads), 3, "the shards', the iPhone jobs', and the size job's")
        for download in downloads:
            wanted = download.get("name") or download.get("pattern")
            with self.subTest(download=wanted):
                self.assertIn(wanted, uploaded)

    def test_the_size_job_runs_when_the_plan_says_so_needs_only_the_plan_and_has_one_job_not_a_matrix(self):
        self.assertEqual(needs_of(self.size), ["plan"])
        self.assertEqual(self.size["if"], "${{ needs.plan.outputs.size == 'true' }}")
        self.assertNotIn("strategy", self.size)
        self.assertIn("size", needs_of(self.jobs["collect"]), "the join waits for it")

    def test_each_measurement_runs_only_when_its_size_is_asked_and_neither_can_fail_the_job(self):
        expected = {"Download the iOS platform": "ios_size", "Build the iPhone app for a device and measure it": "ios_size",
                    "Build the Mac app as it ships and measure it": "mac_size"}
        for name, output in expected.items():
            with self.subTest(step=name):
                step = step_named(self.size, name)
                self.assertEqual(step["if"], f"${{{{ needs.plan.outputs.{output} == 'true' }}}}")
                self.assertIs(step["continue-on-error"], True)

    def test_the_size_job_builds_without_a_cache_and_runs_no_test(self):
        code = job_of(code_of(JOBS), "size")
        for absent in ("actions/cache", "run-on-runner.py", "run-ios-ui-tests.py", "matrix"):
            self.assertNotIn(absent, code)

    def test_the_iphone_jobs_build_for_the_simulator_only_and_the_size_job_measures_each_app_once(self):
        build = step_named(self.jobs["ios"], "Build the iPhone app and its UI tests")["run"]
        self.assertIn("--no-size", build)
        iphone = step_named(self.size, "Build the iPhone app for a device and measure it")["run"]
        self.assertEqual(iphone, "python3 -I -B Scripts/agents/run-ios-build.py --out build/remote-size --size-only")
        mac = step_named(self.size, "Build the Mac app as it ships and measure it")["run"]
        self.assertEqual(mac, "python3 -I -B Scripts/agents/mac_size.py --out build/remote-size")

    def test_the_size_jobs_upload_carries_the_files_its_scripts_write_and_the_join_reads(self):
        import mac_size
        import merge_ios_shards
        folder = run_argument(step_named(self.size, "Build the Mac app as it ships and measure it")["run"], "--out")
        self.assertEqual(run_argument(step_named(self.size, "Build the iPhone app for a device and measure it")["run"],
                                      "--out"), folder, "both scripts write into the folder the upload sends")
        files = [f"{folder}/{name}" for name in (merge_ios_shards.SIZE_SUMMARY_FILE, merge_ios_shards.SIZE_LOG_FILE,
                                                   mac_size.SUMMARY_FILE, mac_size.LOG_FILE)]
        uploads = [step for step in uploads_of(self.size) if step["with"]["name"] == "size-results"]
        self.assertEqual([step["name"] for step in uploads], ["Upload the size results", "Upload the size results again"])
        for step in uploads:
            with self.subTest(step=step["name"]):
                self.assertEqual(step["with"]["path"].split(), files)
                self.assertIs(step["with"]["overwrite"], True)
                self.assertIs(step["continue-on-error"], True, "neither try may fail the job")
        self.assertEqual(uploads[0]["id"], "upload")
        self.assertEqual(uploads[0]["if"], "always()")
        self.assertEqual(uploads[1]["if"], "${{ always() && steps.upload.outcome == 'failure' }}")

    def test_the_size_job_last_uploads_each_builds_own_files_for_three_days_and_nothing_downloads_them(self):
        import importlib.util
        import mac_size
        spec = importlib.util.spec_from_file_location("files_run_ios_build", test_command.AGENTS / "run-ios-build.py")
        ios_build = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(ios_build)
        folder = run_argument(step_named(self.size, "Build the Mac app as it ships and measure it")["run"], "--out")
        step = step_named(self.size, "Upload the size builds' files")
        self.assertIs(self.size["steps"][-1], step, "after the summary results, and their retry")
        self.assertEqual(step["with"]["name"], "size-files")
        self.assertEqual(step["with"]["path"].split(),
                         [f"{folder}/{ios_build.FILES_FOLDER}/", f"{folder}/{mac_size.FILES_FOLDER}/"])
        self.assertEqual(step["with"]["retention-days"], 3)
        self.assertEqual(step["with"]["if-no-files-found"], "ignore", "a request may ask for one app's size alone")
        self.assertIs(step["with"]["overwrite"], True)
        self.assertEqual(step["if"], "always()", "a failed build's log is kept too")
        self.assertIs(step["continue-on-error"], True, "the files are information: their upload may not fail the job")
        downloaded = [step["with"].get("name") for job in self.jobs.values() for step in job["steps"]
                      if step.get("uses", "").startswith("actions/download-artifact@")]
        self.assertNotIn("size-files", downloaded, "the join does not take them")
        self.assertNotEqual(github_run.ARTIFACT, "size-files", "nor does the sender")

    def test_the_join_takes_the_size_folder_it_downloaded_and_hands_the_macs_files_on(self):
        import mac_size
        collect = self.jobs["collect"]
        download = step_named(collect, "Download the size results")
        self.assertEqual(download["with"], {"name": "size-results", "path": "build/size"})
        self.assertEqual(download["if"], "${{ needs.plan.outputs.size == 'true' }}")
        self.assertIs(download["continue-on-error"], True)
        join = step_named(collect, "Join the results")["run"]
        commands = [line.strip() for line in join.splitlines() if "merge_shards.py" in line]
        self.assertEqual(len(commands), 2)
        for command in commands:
            with self.subTest(command=command):
                self.assertEqual(run_argument(command, "--size"), download["with"]["path"])
                self.assertIn(" build/remote ", command, "the joined files are in build/remote")
        self.assertIn("mkdir -p build/shards build/ios build/size", join)
        paths = step_named(collect, "Upload the results")["with"]["path"].split()
        for name in (mac_size.SUMMARY_FILE, mac_size.LOG_FILE):
            self.assertIn(f"build/remote/{name}", paths)

    def test_every_job_has_a_limit_and_every_size_step_too_within_the_jobs(self):
        for name, job in self.jobs.items():
            with self.subTest(job=name):
                self.assertIsInstance(job.get("timeout-minutes"), int)
        limits = [step.get("timeout-minutes") for step in self.size["steps"]]
        self.assertTrue(all(isinstance(limit, int) and limit > 0 for limit in limits), limits)
        self.assertLessEqual(sum(limits), self.size["timeout-minutes"],
                             "the job's limit holds every step's, so that the uploads run whichever step was stopped")

    def test_the_measuring_steps_hold_their_scripts_limits_the_kills_grace_and_the_measuring(self):
        import importlib.util
        import mac_size
        spec = importlib.util.spec_from_file_location("limits_run_ios_build_size", test_command.AGENTS / "run-ios-build.py")
        ios_build = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(ios_build)
        iphone = step_named(self.size, "Build the iPhone app for a device and measure it")["timeout-minutes"]
        self.assertGreater(iphone, ios_build.SIZE_ONLY_LIMIT_MINUTES + 1, "the build, a minute's grace, and the measuring")
        mac = step_named(self.size, "Build the Mac app as it ships and measure it")["timeout-minutes"]
        self.assertGreater(mac, mac_size.LIMIT_MINUTES + mac_size.KILL_GRACE_SECONDS / 60,
                           "the build, the kill's grace, and the measuring")


class GateTests(unittest.TestCase):
    """check.yml: the reproducibility gate keeps every check it made, through the shared jobs."""

    @classmethod
    def setUpClass(cls):
        cls.code = code_of(CHECK)

    def test_the_gate_still_regenerates_resolves_and_builds_release_and_leaves_the_suite_to_the_shards(self):
        gate = job_of(self.code, "gate")
        self.assertIn("run: make check CHECK_ARGS=--without-tests", gate)
        self.assertIn("run: make check-selftest", gate)
        self.assertIn("timeout-minutes: 60", gate)

    def test_the_suite_is_the_shared_jobs_asked_for_the_full_suite_cold_strict_and_without_warnings(self):
        import json
        suite = job_of(self.code, "suite")
        self.assertIn("uses: ./.github/workflows/tests.yml", suite)
        request = json.loads(re.search(r"request-json: '(.*)'", suite).group(1))
        self.assertEqual(request["areas"], ["all"], "every test of the scheme, dealt out among the shards")
        self.assertTrue(request["full"])
        self.assertTrue(request["cold"], "xcodebuild reports a file's warnings only when it compiles that file")
        self.assertTrue(request["no_warnings"])
        self.assertTrue(request["strict_performance"])
        self.assertFalse(request["ios"], "the gate's checks are the project, the pins, Release, and the suite")
        self.assertGreaterEqual(request["shards"], 2)

    def test_the_suite_runs_for_pushes_and_for_pull_requests_of_this_repository_but_not_for_forks(self):
        # The call starts 5 macOS jobs, which GitHub runs at once; a fork's pull request could keep TestBuild waiting.
        suite = job_of(self.code, "suite")
        self.assertIn(
            "if: ${{ github.event_name != 'pull_request' || github.event.pull_request.head.repo.full_name == github.repository }}",
            suite.split("uses:")[0])

    def test_the_gate_job_still_runs_for_every_pull_request(self):
        self.assertNotIn("if:", job_of(self.code, "gate").split("steps:")[0])

    def test_the_comments_say_what_is_true_of_forks_and_of_the_baselines(self):
        # A comment is the only place these are said, so they are pinned as text (code_of drops comments).
        check = CHECK.read_text(encoding="utf-8")
        jobs = JOBS.read_text(encoding="utf-8")
        self.assertNotIn("Nothing runs for a pull request's fork here", jobs)
        self.assertIn("not for one from a fork", jobs)
        self.assertIn("not from a fork", check)
        self.assertIn("no baseline is checked here", check, "strict baselines run only on the Mac model that recorded them")
        self.assertNotIn("a busy machine does not skip them", check)
        for weaker in ("runner-skips.conf", "KF8HostileFileTests", "-onlyUsePackageVersionsFromResolvedFile"):
            self.assertIn(weaker, check, f"the ways the suite is weaker than make check's must be said: {weaker}")

    def test_the_gate_runs_on_the_xcode_27_image_and_its_swiftpm_cache_names_the_selected_xcode(self):
        self.assertIn("runs-on: xcode-27", self.code)
        self.assertNotIn("macos-26", self.code)
        self.assertIn("id: xcode\n        uses: ./.github/actions/setup-xcode", self.code)
        self.assertIn("-xcode-${{ steps.xcode.outputs.xcode-version }}-", self.code)
        self.assertNotRegex(self.code, r"-xcode-\d")

    def test_the_gate_workflow_repeats_neither_the_toolchain_nor_the_suites_jobs(self):
        self.assertNotIn("xcodegen.zip", self.code)
        self.assertNotIn("run-on-runner.py", self.code)
        self.assertEqual(self.code.count("uses: ./.github/actions/setup-xcode"), 1)

    def test_the_token_may_only_read(self):
        self.assertRegex(self.code, r"(?m)^permissions:\n  contents: read\n")
        self.assertNotIn("secrets", self.code)

    def test_every_action_is_githubs_own_and_pinned_or_the_repositorys_own(self):
        for used in re.findall(r"uses: (\S+)", self.code):
            self.assertRegex(used, r"^(actions/[a-z-]+@[0-9a-f]{40}|\./\.github/.+)$")

    def test_the_app_the_gate_built_is_used_on_the_oldest_macos_of_githubs(self):
        # The gate's own app, whole: a second build would be another app, and an artifact's ZIP drops links and permissions.
        gate, older = job_of(self.code, "gate"), job_of(self.code, "older")
        self.assertIn("needs: gate\n    runs-on: macos-15\n", older)
        self.assertLess(gate.index("make check CHECK_ARGS"), gate.index("ditto -c -k --keepParent build/TextMouth.app build/gate-app/TextMouth.zip"))
        for job in (gate, older):
            self.assertIn("name: gate-app\n", job)
        self.assertIn("ditto -x -k build/gate-app/TextMouth.zip build/older-mac\n", older)
        self.assertIn("probes/older-mac/run.py build/older-mac-results 25 build/older-mac/TextMouth.app", older)
        self.assertNotIn("xcodebuild", older)
        self.assertNotIn("setup-xcode", older, "that macOS has no Xcode 27")


class SetupActionTests(unittest.TestCase):
    """The local action every macOS job sets up its toolchain with."""

    @classmethod
    def setUpClass(cls):
        cls.code = code_of(SETUP_ACTION)

    def test_it_pins_xcode_and_checks_the_xcodegen_download_against_its_digest(self):
        self.assertRegex(self.code, r'XCODE_VERSION: "27\.')
        self.assertIn("xcode-version:", self.code, "the version is the action's output, for the cache keys")
        self.assertIn('echo "version=${XCODE_VERSION}" >> "$GITHUB_OUTPUT"', self.code)
        self.assertRegex(self.code, r"XCODEGEN_SHA256: [0-9a-f]{64}")
        self.assertIn("shasum -a 256 --check", self.code)

    def test_the_xcodegen_download_retries_all_errors_with_a_delay(self):
        # TL35: curl's --retry alone skips HTTP error statuses (such as 618 in run 46595812303) without --retry-all-errors.
        curl_line = next(line for line in self.code.splitlines() if "curl " in line)
        self.assertRegex(curl_line, r"--retry \d+")
        self.assertIn("--retry-all-errors", curl_line)
        self.assertRegex(curl_line, r"--retry-delay \d+")

    def test_the_simulator_runtime_the_ui_tests_want_is_the_selected_xcodes_ios(self):
        # Xcode 27.2 builds with the iOS 27.2 SDK, and run-ios-ui-tests.py boots that runtime; a new Xcode needs both changed.
        # The runtime is named by the SDK's major and minor version, which an Xcode's patch release keeps (26.0.1 built with
        # iOS 26.0, and "26.0" chose its 26.0.1 runtime), so the comparison drops the patch. An Xcode may also ship an older
        # minor's SDK (26.3 built with iOS 26.2): the image's README lists each Xcode's SDKs.
        xcode = re.search(r'XCODE_VERSION: "([0-9.]+)"', self.code).group(1)
        script = (test_command.AGENTS / "run-ios-ui-tests.py").read_text(encoding="utf-8")
        wanted = re.search(r'^RUNTIME_VERSION = "([0-9.]+)"', script, re.M).group(1)
        self.assertEqual(wanted, ".".join(xcode.split(".")[:2]))

    def test_it_uses_no_other_action_and_no_secret(self):
        self.assertEqual(re.findall(r"uses:\s*(\S+)", self.code), [])
        self.assertNotIn("secrets", self.code)

    def test_it_is_a_composite_action_whose_every_run_step_names_its_shell(self):
        self.assertIn("using: composite", self.code)
        self.assertEqual(self.code.count("run: |"), self.code.count("shell: bash"))


if __name__ == "__main__":
    unittest.main()
