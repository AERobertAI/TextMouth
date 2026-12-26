"""Tests of build-train.py: hourly trains that wait their turn for the heavy-work lock.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

Every test points the train and the lock at a temporary folder, and replaces
the steps that build, post, or touch the main checkout, before it calls
anything, so the real queue, trains, lock, and board are never read or changed.
"""
import fcntl
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path
from types import SimpleNamespace
from unittest import mock

# Importing heavy_lock_case turns the resource guard's lines off (it sets TEXTMOUTH_GUARD_* before any test runs), so the
# lock tests below never meet this Mac's real disk or memory; without it this file passes only when another file has
# imported it first (TL37).
from heavy_lock_case import HeavyLockTestCase  # noqa: E402,F401  (imported for that effect)
from pbxproj_fixtures import phase, project
from test_source_rules import SourceTree

AGENTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(AGENTS))
import heavy_lock  # noqa: E402  (imported by path, after sys.path is set)

# build-train.py has a hyphen in its name, so it is loaded by path.
_spec = importlib.util.spec_from_file_location("build_train", AGENTS / "build-train.py")
train = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(train)


class TrainTestCase(unittest.TestCase):
    """Points the train and the lock at a temporary folder for each test."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        records = self.folder / "train"
        self.patch(train, TRAIN_DIR=records, QUEUE=records / "queue", TRAINS=records / "trains",
                   RESULTS=records / "results", LOCK=records / "lock", STATE=records / "lock" / "state.txt",
                   NEXT=records / "next.txt")
        self.patch(heavy_lock, LOCK=self.folder / "heavy-lock", FIRST=self.folder / "heavy-lock-first.json",
                   POLL_SECONDS=0.02, DEFAULT_MAKE_ROOM=None)
        self._heavy_lock_handles = []
        self.addCleanup(self._close_heavy_lock_handles)
        # A train gives up on the lock after 3 seconds here, not 50 minutes, so no test can hang.
        self.patch(train, LOCK_WAIT_MINUTES=0.05)
        # Never let a test reach the real records or lock, whatever it does: the
        # train must use the very module patched here, and every path must be temporary.
        self.assertIs(train.heavy_lock, heavy_lock)
        for path in (train.TRAIN_DIR, train.QUEUE, train.TRAINS, train.RESULTS, train.LOCK, train.STATE,
                     train.NEXT, heavy_lock.LOCK, heavy_lock.FIRST):
            self.assertTrue(str(path).startswith(str(self.folder)), path)
        self.posts = []
        self.steps = []
        self.patch(train, post=lambda to, topic, tag="build": self.posts.append((to, topic, tag)),
                   free_gigabytes=lambda: 100,
                   prepare_worktree=lambda base, train_id: self.steps.append("prepare"),
                   regenerate_project=lambda: False,
                   ios_census=lambda train_dir: None,
                   report=self.fake_report,
                   merge_requests=self.fake_merge,
                   run_tests=self.fake_run_tests)
        self.reported = None

    def patch(self, module, **values):
        """Sets each of `values` on `module` for this test only."""
        for name, value in values.items():
            self.addCleanup(setattr, module, name, getattr(module, name))
            setattr(module, name, value)

    # The steps a train takes, stood in for, each noting that it ran.

    def fake_merge(self, requests, log):
        self.steps.append("merge")
        self.merged_requests = list(requests)
        return list(requests), {}

    def fake_run_tests(self, merged, train_dir):
        holder = heavy_lock.owner() or {}
        self.steps.append(f"tests under {holder.get('name')}")
        return "Executed 1 test, with 0 failures\nPASSED"

    def fake_report(self, train_id, base, merged, conflicts, output, train_dir, census=None, broken=(),
                    taken_back=()):
        self.steps.append("report")
        self.reported = SimpleNamespace(train_id=train_id, merged=merged, output=output, taken_back=taken_back)

    # Helpers.

    def queue(self, agent, branch="some/branch", head="0123456789abcdef"):
        """Queues a request as `build-train.py request` writes one."""
        train.QUEUE.mkdir(parents=True, exist_ok=True)
        request = {"agent": agent, "branch": branch, "head": head, "classes": ["FooTests"], "areas": [],
                   "note": "", "time": "2026-11-08T08:00:00"}
        path = train.QUEUE / f"{time.monotonic_ns()}-{agent}.json"
        path.write_text(json.dumps(request))
        return path

    def live_pid(self):
        """The process ID of another process that runs until the test ends."""
        process = subprocess.Popen(["sleep", "60"])
        self.addCleanup(process.wait)
        self.addCleanup(process.kill)
        return process.pid

    def _close_heavy_lock_handles(self):
        """Closes any flock handles opened by hold_heavy_lock()."""
        while self._heavy_lock_handles:
            self._heavy_lock_handles.pop().close()

    def hold_heavy_lock(self, name="a full suite"):
        """Makes the heavy-work lock as another job holding it would, including its kernel flock."""
        heavy_lock.LOCK.mkdir()
        (heavy_lock.LOCK / "owner.json").write_text(
            json.dumps({"pid": self.live_pid(), "name": name, "since": "2026-11-08 07:58:00"}))
        handle = (heavy_lock.LOCK / heavy_lock.OWNER_LOCK).open("w")
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        self._heavy_lock_handles.append(handle)

    def free_heavy_lock(self):
        """Frees the heavy-work lock in one step, as its job would on ending."""
        self._close_heavy_lock_handles()
        heavy_lock.LOCK.rename(self.folder / f"freed-{time.monotonic_ns()}")

    def later(self, seconds, action):
        """Runs `action` on a thread of its own after `seconds`, unless the test has ended."""
        timer = threading.Timer(seconds, action)
        self.addCleanup(timer.cancel)
        timer.start()

    def run_train(self):
        """Runs one train as the loop does, quietly; returns its exit status."""
        with redirect_stdout(io.StringIO()):
            return train.command_run(SimpleNamespace(base="train/base"))


class WaitingForTheLockTests(TrainTestCase):
    """A train never runs beside another heavy job."""

    def test_a_train_builds_and_tests_only_under_the_heavy_lock_and_then_frees_both_locks(self):
        self.queue("azw3")
        self.assertEqual(self.run_train(), 0)
        self.assertEqual(self.steps, ["prepare", "merge", "tests under build-train", "report"])
        self.assertFalse(heavy_lock.LOCK.exists(), "the train should release the heavy-work lock")
        self.assertFalse(heavy_lock.FIRST.exists(), "the train should leave no first-in-line mark")
        self.assertFalse(train.LOCK.exists(), "the train should release its own lock")

    def test_a_train_waits_for_the_job_holding_the_lock_and_says_whom_it_waits_for(self):
        self.queue("azw3")
        self.hold_heavy_lock("typecheck ioslead ios")
        self.later(0.2, self.free_heavy_lock)
        self.assertEqual(self.run_train(), 0)
        self.assertEqual(self.steps, ["prepare", "merge", "tests under build-train", "report"])
        notices = [topic for to, topic, tag in self.posts if tag == "notice"]
        self.assertEqual(len(notices), 1, self.posts)
        self.assertIn("held by typecheck ioslead ios since 2026-11-08 07:58:00", notices[0])

    def test_requests_made_while_the_train_waits_go_with_it(self):
        self.queue("azw3")
        self.hold_heavy_lock()
        self.later(0.1, lambda: self.queue("ioslead", branch="ios/lead-1108"))
        self.later(0.25, self.free_heavy_lock)
        self.run_train()
        self.assertEqual(sorted(r["agent"] for r in self.merged_requests), ["azw3", "ioslead"])
        self.assertEqual(list(train.QUEUE.glob("*.json")), [], "every request should have been taken")

    def test_a_train_that_never_gets_the_lock_runs_nothing_and_leaves_its_requests_queued(self):
        train.LOCK_WAIT_MINUTES = 0.005  # 0.3 seconds; setUp's cleanup restores the real value.
        waiting = self.queue("azw3")
        self.hold_heavy_lock("a full suite")
        self.assertEqual(self.run_train(), 0)
        self.assertEqual(self.steps, [], "nothing should run without the heavy-work lock")
        self.assertTrue(waiting.exists(), "the request should wait for the next train")
        self.assertEqual(heavy_lock.owner()["name"], "a full suite", "the holder's lock should be left alone")
        self.assertFalse(heavy_lock.FIRST.exists(), "a train that gave up should hold no one back")
        self.assertFalse(train.LOCK.exists(), "the train should release its own lock")
        gave_up = [topic for to, topic, tag in self.posts if "stayed busy" in topic]
        self.assertEqual(len(gave_up), 1, self.posts)
        self.assertEqual(self.posts[-1][0], "orchestrator")
        self.assertIn("held by a full suite since 2026-11-08 07:58:00", gave_up[0])

    def test_no_other_job_takes_the_lock_while_a_train_waits(self):
        self.queue("azw3")
        self.hold_heavy_lock()
        seen = {}

        def look():
            # A job of another process would be held off by the mark; the mark is what it reads.
            try:
                seen["mark"] = json.loads(heavy_lock.FIRST.read_text())
            except OSError:
                seen["mark"] = None
            self.free_heavy_lock()

        self.later(0.15, look)
        self.run_train()
        self.assertIsNotNone(seen["mark"], "a waiting train should mark itself first in line")
        self.assertEqual(seen["mark"]["name"], "build-train")
        self.assertIn("until", seen["mark"])

    def test_nothing_waits_means_no_lock_is_taken(self):
        self.hold_heavy_lock()
        self.assertEqual(self.run_train(), 0)
        self.assertEqual(self.steps, [])
        self.assertFalse(heavy_lock.FIRST.exists(), "a train with nothing to do should not get in line")


class StatusTests(TrainTestCase):
    """`status` says what a running train is doing."""

    def status(self):
        output = io.StringIO()
        with redirect_stdout(output):
            train.command_status(SimpleNamespace())
        return output.getvalue()

    def test_a_running_train_says_what_it_is_doing(self):
        train.LOCK.mkdir(parents=True)
        (train.LOCK / "pid").write_text(str(self.live_pid()))
        train.set_state("waiting for the heavy-work lock, held by a full suite")
        self.assertIn("running now: yes, waiting for the heavy-work lock, held by a full suite", self.status())

    def test_a_lock_left_by_a_train_that_ended_is_not_a_running_train(self):
        train.LOCK.mkdir(parents=True)
        ended = subprocess.Popen(["true"])
        ended.wait()
        (train.LOCK / "pid").write_text(str(ended.pid))
        self.assertIn("running now: no", self.status())
        self.assertTrue(train.take_lock(), "the next train should take a dead train's lock over")


class ThrowawayRepoTestCase(unittest.TestCase):
    """A real throwaway repository in a temporary folder, standing for both the main
    checkout and the train's worktree, so merges happen for real and nothing else is touched."""

    def git(self, *args):
        """Runs git in the throwaway repository; returns its output."""
        return subprocess.run(["git", *args], cwd=self.repo, capture_output=True, text=True, check=True).stdout.strip()

    def commit(self, name, text=None):
        """Commits a file `name` holding `text` (by default its name); returns the commit."""
        (self.repo / name).write_text((text or name) + "\n")
        self.git("add", name)
        self.git("commit", "-q", "-m", f"Add {name}")
        return self.git("rev-parse", "HEAD")

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.repo = self.folder / "repo"
        self.repo.mkdir()
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.email", "train@example.invalid")
        self.git("config", "user.name", "Train Test")
        self.git("config", "commit.gpgsign", "false")
        self.commit("base.txt")
        # The train's worktree, and the checkout its git() runs in by default, are the throwaway one.
        for name in ("WORKTREE", "ROOT"):
            self.addCleanup(setattr, train, name, getattr(train, name))
            setattr(train, name, self.repo)
        self.assertTrue(str(train.WORKTREE).startswith(str(self.folder)))


class RequestSourceTests(SourceTree, ThrowawayRepoTestCase):
    """Exercise request and the real lint against a private queue and tiny Git tree."""

    def setUp(self):
        """Keep the pre-fixture commit reachable and isolate all train records."""
        super().setUp()
        self.root = self.repo
        self.queue = self.folder / "queue"
        patcher = mock.patch.multiple(train, QUEUE=self.queue, NEXT=self.folder / "next",
                                      RESULTS=self.folder / "results", known_names=lambda _: (set(), set()))
        patcher.start()
        self.addCleanup(patcher.stop)
        self.git("branch", "old")
        self.write_sources()
        self.git("add", "--", *(str(p.relative_to(self.repo)) for p in self.repo.rglob("*.swift")))
        self.git("commit", "-qm", "Add the Swift fixtures")

    def request(self, branch, *options):
        """Capture the same command line and diagnostics an agent sees."""
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            code = train.main(["request", "--agent", "reader", "--branch", branch, *options])
        return code, out.getvalue(), err.getvalue()

    def queued_head(self):
        """Exactly one request must name the commit we checked."""
        request, = self.queue.glob("*.json")
        return json.loads(request.read_text())["head"]

    def test_refuses_another_branch_before_writing_and_anyway_queues_that_commit(self):
        """A clean checkout must not hide a broken request, even for --now."""
        self.git("switch", "-qc", "broken")
        head = self.commit("TextMouth/A file.swift", "// café\nPhoneView()")
        expected = list(train.source_rules.check(self.repo))
        self.git("switch", "-q", "main")
        code, out, err = self.request("broken", "--now")
        self.assertEqual(code, 2)
        self.assertFalse(self.queue.exists())
        self.assertNotIn("queued", out)
        self.assertIn("TextMouth/A file.swift:2:", err)
        self.assertIn("Nothing was requested", err)
        self.assertIn("--anyway", err)
        code, _, override = self.request("broken", "--anyway")
        self.assertEqual(code, 0)
        self.assertEqual(override.splitlines(), expected)
        self.assertEqual(self.queued_head(), head)

    def test_uncommitted_changes_do_not_break_a_clean_request(self):
        """Read both app and fixture from Git even when both are dirty."""
        self.write("TextMouth/View.swift", "PhoneView()")
        self.write("TextMouthProductionTests/IOSBranchTests.swift", "changed")
        code, out, err = self.request("main")
        self.assertEqual((code, err), (0, ""))
        self.assertNotIn("skipping", out)
        self.assertEqual(self.queued_head(), self.git("rev-parse", "HEAD"))

    def test_pre_fixture_branch_gets_one_notice_and_is_queued(self):
        """The caller has all the fixtures but this commit has none."""
        code, out, err = self.request("old")
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(len(out.splitlines()), 2)
        self.assertIn("SourceScanTestSupport.swift", out)
        self.assertEqual(self.queued_head(), self.git("rev-parse", "old"))

    def test_unreadable_commit_is_not_a_missing_fixture(self):
        """Git errors must not be mistaken for an old tree."""
        with mock.patch.object(train, "committed_sources", side_effect=OSError("read failed")):
            code, _, err = self.request("main")
        self.assertEqual(code, 2)
        self.assertIn("read failed", err)
        self.assertFalse(self.queue.exists())


class MergeTests(ThrowawayRepoTestCase):
    """A train merges the commit an agent asked for, in a real throwaway repository."""

    def setUp(self):
        super().setUp()
        self.git("checkout", "-q", "-b", "feature")
        self.asked = self.commit("asked.txt")
        self.commit("newer.txt")  # Committed after the request, so not asked for.
        self.git("checkout", "-q", "-b", "train/run", "main")

    def test_the_train_merges_the_commit_asked_for_not_the_branch_s_newest(self):
        log = io.StringIO()
        merged, conflicts = train.merge_requests(
            [{"agent": "azw3", "branch": "feature", "head": self.asked}], log)
        self.assertEqual((len(merged), conflicts), (1, {}), log.getvalue())
        self.assertTrue((self.repo / "asked.txt").exists(), "the commit asked for should be merged")
        self.assertFalse((self.repo / "newer.txt").exists(), "a commit made after the request should wait")
        self.assertEqual(self.git("log", "-1", "--format=%s"), f"Merge feature at {self.asked[:8]}")

    def test_files_and_errors_are_those_of_the_commit_asked_for(self):
        self.assertEqual(train.changed_files("main", self.asked), {"asked.txt"})
        self.assertEqual(train.errors_in_branch(["ERROR newer.txt:1: oops", "ERROR asked.txt:2: no"],
                                                "main", self.asked), ["ERROR asked.txt:2: no"])

    def test_an_error_is_the_branchs_only_where_it_names_a_file_of_the_branch_whole(self):
        # Many file names end another's (ReaderView.swift, PhoneReaderView.swift): a branch that changes the one is not
        # blamed, and so not left out of a train, for an error in the other. A path or a closing full stop still names it.
        self.git("checkout", "-q", "-b", "mac-half", "main")
        head = self.commit("ReaderView.swift")
        errors = ["ERROR PhoneReaderView.swift:3: nope", "ERROR ReaderView.swift.orig:1: nope",
                  "ERROR ReaderView.swift:4: nope", "ERROR Build input file cannot be found: '/x/ReaderView.swift'",
                  "ERROR no such file as ReaderView.swift. Was it removed?"]
        self.assertEqual(train.errors_in_branch(errors, "main", head), errors[2:])


class RegeneratedProjectTests(ThrowawayRepoTestCase):
    """The project a train regenerates is the one a merge makes, whatever order xcodegen deals its copy phases out in (TL69).
    The xcodegen on PATH is a stand-in, which lists the checkout's Swift files and swaps its two copy phases each time."""

    PROJECT = "TextMouth.xcodeproj/project.pbxproj"
    STAND_IN = """#!{python}
import pathlib
count = pathlib.Path({folder!r}, "times-run")
times = int(count.read_text()) if count.exists() else 0
count.write_text(str(times + 1))
files = " ".join(sorted(path.name for path in pathlib.Path(".").glob("*.swift")))
pathlib.Path({project!r}).write_text({orders!r}[times % 2] + "/* files: " + files + " */\\n")
"""

    def setUp(self):
        super().setUp()
        ids = ("A1" * 12, "B2" * 12)
        # The same two phases twice: the identifiers stay, and trade their destinations and files.
        orders = [project(phase(ids[i], "Licenses", ["README"]), phase(ids[1 - i], "Tables", ["en.ctb"])) for i in (0, 1)]
        tools = self.folder / "tools"
        tools.mkdir()
        self.xcodegen = tools / "xcodegen"
        self.xcodegen.write_text(self.STAND_IN.format(python=sys.executable, folder=str(self.folder), project=self.PROJECT,
                                                      orders=orders))
        self.xcodegen.chmod(0o755)
        path = mock.patch.dict(os.environ, PATH=f"{tools}:{os.environ['PATH']}")
        path.start()
        self.addCleanup(path.stop)
        self.project = self.repo / self.PROJECT
        self.project.parent.mkdir()
        subprocess.run([str(self.xcodegen)], cwd=self.repo, check=True)
        self.git("add", self.PROJECT)
        self.git("commit", "-q", "-m", "Add the project")

    def add_source(self, branch, name):
        """Adds the Swift file `name` on a branch of its own, with the project regenerated; returns the train's request."""
        self.git("checkout", "-q", "-b", branch, "main")
        self.commit(name)
        train.regenerate_project()
        self.git("commit", "-q", "-a", "-m", f"List {name} in the project")
        return {"agent": branch, "branch": branch, "head": self.git("rev-parse", "HEAD")}

    def test_another_order_of_the_copy_phases_is_no_change(self):
        before = self.project.read_text()
        self.assertFalse(train.regenerate_project())
        self.assertEqual(self.project.read_text(), before, "the order of the copy phases changed")
        self.assertEqual((self.folder / "times-run").read_text(), "2", "the stand-in did not run")

    def test_the_same_branches_make_the_same_tree_each_time_though_the_project_conflicts(self):
        requests = [self.add_source("one", "One.swift"), self.add_source("two", "Two.swift")]
        trees, runs_before = [], int((self.folder / "times-run").read_text())
        for attempt in ("first", "second", "third"):
            self.git("checkout", "-q", "-b", attempt, "main")
            log = io.StringIO()
            merged, conflicts = train.merge_requests(requests, log)
            self.assertEqual((len(merged), conflicts), (2, {}), log.getvalue())
            self.assertIn("CONFLICT", log.getvalue(), "the two branches should conflict in the project")
            self.assertIn("/* files: One.swift Two.swift */", self.project.read_text())
            trees.append(self.git("rev-parse", "HEAD^{tree}"))
        # Each attempt regenerates the project once, so the stand-in gave the second another order than the first.
        self.assertEqual(int((self.folder / "times-run").read_text()) - runs_before, 3)
        self.assertEqual(len(set(trees)), 1, "a finished run of these branches would not be recognised")

    def test_a_failing_xcodegen_is_told_and_leaves_the_merged_project(self):
        self.xcodegen.write_text("#!/bin/sh\necho 'no such spec' >&2\nexit 1\n")
        before, said = self.project.read_text(), io.StringIO()
        with redirect_stdout(said):
            self.assertFalse(train.regenerate_project())
        self.assertIn("the project was not regenerated", said.getvalue())
        self.assertIn("no such spec", said.getvalue())
        self.assertEqual(self.project.read_text(), before)


class RebuildTests(ThrowawayRepoTestCase):
    """When a train builds again without the branches that broke the build, it merges
    again the branches it left out for a conflict, in a real throwaway repository."""

    def setUp(self):
        super().setUp()
        # Every branch starts at main. `shared.txt` is where branches clash.
        self.commit("shared.txt", "original")
        self.git("branch", "base-with-shared")
        self.train_dir = self.folder / "train-1"
        self.train_dir.mkdir()
        # Files the retry sets aside (keep_aside renames them), as a first run leaves them.
        (self.train_dir / "run.log").write_text("first run\n")
        (self.train_dir / "run-summary.txt").write_text("first summary\n")
        # The retry's steps that need Xcode, stood in for. Its worktree is the throwaway repository.
        for name, value in (("regenerate_project", lambda: False),
                            ("RESULTS", self.repo / "results"),
                            ("post", lambda *args, **more: None)):
            self.addCleanup(setattr, train, name, getattr(train, name))
            setattr(train, name, value)
        self.requests = [
            self.request("broken", {"shared.txt": "broken", "Broken.swift": "does not compile"}),
            self.request("rival", {"shared.txt": "rival"}),
            self.request("stay", {"stay.txt": "a"}),
            self.request("stay-rival", {"stay.txt": "b"}),
        ]
        self.merged, self.conflicts = self.first_merge()

    def request(self, name, files):
        """A request for a branch `name` off main that writes `files` (a dict of name to text)."""
        self.git("checkout", "-q", "-b", name, "main")
        head = ""
        for filename, text in files.items():
            head = self.commit(filename, text)
        return {"agent": f"agent-{name}", "branch": name, "head": head, "classes": ["FooTests"], "areas": []}

    def first_merge(self):
        """The train's first merge of all four requests, as command_run does it; leaves the
        throwaway repository on the train's branch with `broken` and `stay` merged."""
        self.git("checkout", "-q", "-b", "train/run-1", "main")
        with open(self.train_dir / "merge.log", "w") as log:
            return train.merge_requests(self.requests, log)

    def rebuild(self, requests="in order"):
        """Runs without_broken_branches on a first build that failed to compile in Broken.swift."""
        output = "ERROR Broken.swift:1:1: error: does not compile\nFAILED\n"
        return train.without_broken_branches(
            "main", "1", self.train_dir, self.merged, self.conflicts, output,
            self.requests if requests == "in order" else requests)

    def branches(self, requests):
        """The branch names of `requests`."""
        return [request["branch"] for request in requests]

    def test_the_first_merge_leaves_out_the_two_that_conflict(self):
        self.assertEqual(self.branches(self.merged), ["broken", "stay"])
        self.assertEqual(sorted(request["branch"] for request, _ in self.conflicts.values()), ["rival", "stay-rival"])

    def test_a_branch_that_conflicted_only_with_the_branch_that_broke_the_build_is_taken_back(self):
        """The next build includes the former rival and excludes the branch with the compile error."""
        merged, conflicts, broken, taken_back = self.rebuild()
        self.assertEqual(self.branches(taken_back), ["rival"])
        self.assertEqual(self.branches(merged), ["rival", "stay"])
        self.assertEqual([request["branch"] for request, _ in broken], ["broken"])
        self.assertEqual((self.repo / "shared.txt").read_text(), "rival\n")

    def test_a_branch_that_conflicts_with_one_that_stays_is_not_taken_back(self):
        """A conflict that persists still names the file."""
        merged, conflicts, _, taken_back = self.rebuild()
        self.assertNotIn("stay-rival", self.branches(merged))
        self.assertNotIn("stay-rival", self.branches(taken_back))
        self.assertEqual([request["branch"] for request, _ in conflicts.values()], ["stay-rival"])
        self.assertEqual(list(conflicts.values())[0][1], ["stay.txt"], "the conflict should name the file")

    def test_the_branches_are_merged_again_in_the_order_they_were_requested(self):
        self.rebuild()
        subjects = self.git("log", "--merges", "--reverse", "--format=%s").splitlines()
        # The merges since the train's own first merges: the rebuild's, "rival" before "stay".
        self.assertEqual([subject.split()[1] for subject in subjects[-2:]], ["rival", "stay"])

    def test_given_the_requests_in_another_order_they_are_merged_in_that_order(self):
        # "stay-rival" now comes before "stay", so it wins their clash and "stay" is left out.
        merged, conflicts, *_ = self.rebuild(list(reversed(self.requests)))
        self.assertEqual(self.branches(merged), ["stay-rival", "rival"])
        self.assertEqual([request["branch"] for request, _ in conflicts.values()], ["stay"])

    def test_without_the_requests_the_merged_branches_come_first(self):
        """Without an explicit queue order, retry the previously merged branches first."""
        _, _, _, taken_back = self.rebuild(requests=None)
        self.assertEqual(self.branches(taken_back), ["rival"])

    def test_a_remote_run_that_executed_no_test_leaves_out_the_branch_that_broke_its_build(self):
        """TL40: a run on GitHub whose build failed counts 0 tests where a train on this Mac prints no Executed
        line; train 1201-2329 read it as a run, so fr72's compile errors kept five branches' tests from running."""
        output = ("ERROR Broken.swift:1:1: error: does not compile\n"
                  "Executed 0 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.000 (0.000) seconds\n"
                  "FAILED\n")
        merged, _, broken, _ = train.without_broken_branches(
            "main", "1", self.train_dir, self.merged, self.conflicts, output, self.requests)
        self.assertEqual([request["branch"] for request, _ in broken], ["broken"])
        self.assertNotIn("broken", self.branches(merged))
        self.assertEqual(self.branches(merged), ["rival", "stay"])

    def test_only_an_executed_line_that_counts_no_test_means_none_ran(self):
        self.assertTrue(train.ran_no_tests("no tests ran"))
        self.assertTrue(train.ran_no_tests("Executed 0 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.000 "
                                           "(0.000) seconds"))
        self.assertFalse(train.ran_no_tests("Executed 10 tests, with 0 failures (0 unexpected) in 1.0 (1.0) seconds"))
        self.assertFalse(train.ran_no_tests("Executed 100 tests, with 1 failure (0 unexpected) in 9.0 (9.0) seconds"))

    def test_an_error_naming_a_symbol_with_executed_in_it_still_leaves_out_the_branch_that_broke_the_build(self):
        """The word Executed in a symbol cannot override the zero test count."""
        # Only a line that begins with "Executed " is the Executed line. The suite has a test named
        # testAToolThatCannotBeExecutedCouldNotStart, and an error after the Executed line that named it was read as one.
        output = ("Executed 0 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.000 (0.000) seconds\n"
                  "shards: 1\nERROR Broken.swift:1: cannot find 'testAToolThatCannotBeExecutedCouldNotStart' in scope\n"
                  "FAILED\n")
        merged, _, broken, _ = train.without_broken_branches(
            "main", "1", self.train_dir, self.merged, self.conflicts, output, self.requests)
        self.assertEqual([request["branch"] for request, _ in broken], ["broken"])
        self.assertNotIn("broken", self.branches(merged))

    def test_nothing_is_taken_back_when_no_branch_broke_the_build(self):
        # A build that compiled leaves everything as it was, and merges nothing again.
        result = train.without_broken_branches("main", "1", self.train_dir, self.merged, self.conflicts,
                                               "Executed 3 tests, with 0 failures\nPASSED", self.requests)
        self.assertEqual(result, (self.merged, self.conflicts, [], []))

    def test_the_summary_says_which_were_taken_back(self):
        """The report distinguishes a resolved conflict from a persistent one."""
        merged, conflicts, broken, taken_back = self.rebuild()
        with redirect_stdout(io.StringIO()):
            train.report("1", "main", merged, conflicts, "Executed 3 tests, with 0 failures\nPASSED",
                         self.train_dir, None, broken, taken_back)
        summary = (self.train_dir / "summary.md").read_text()
        self.assertIn("## Taken back: rival (agent-rival)", summary)
        self.assertNotIn("Taken back: stay-rival", summary)
        self.assertIn("## Left out: stay-rival (agent-stay-rival) conflicts in", summary)
        self.assertIn("was left out; the train then built again without that branch",
                      (train.RESULTS / "agent-rival.md").read_text())


class LocalTrainWarningsTests(ThrowawayRepoTestCase):
    """A train on this Mac reads the Swift warnings in its run.log by make check's rule, as a remote train does, with
    its worktree's root left off each path (TL56)."""

    def setUp(self):
        super().setUp()
        self.train_dir = self.folder / "train-1"
        self.train_dir.mkdir()
        # The results go under the checkout, where short_path expects them, as RebuildTests' do.
        for name, value in (("RESULTS", self.repo / "results"), ("post", lambda *args, **more: None)):
            self.addCleanup(setattr, train, name, getattr(train, name))
            setattr(train, name, value)

    def test_a_warning_in_a_file_the_branch_changes_fails_the_train_and_is_listed_once_from_the_repositorys_top(self):
        self.git("checkout", "-q", "-b", "ledger", "main")
        head = self.commit("Ledger.swift", "struct Ledger {}")
        self.git("checkout", "-q", "main")
        warning = "Ledger.swift:3:9: warning: variable 'total' was never mutated; consider changing to 'let' constant"
        runtime = ("<unknown>:0: warning: -[TextMouthProductionTests.LedgerTests testTotals] : Thread running at "
                   "User-interactive quality-of-service class waiting on a lower QoS thread")
        (self.train_dir / "run.log").write_text(f"{train.WORKTREE}/{warning}\n{runtime}\n{train.WORKTREE}/{warning}\n"
                                                "** TEST SUCCEEDED **\n")
        request = {"agent": "ledger", "branch": "ledger", "head": head, "classes": ["LedgerTests"], "areas": []}
        with redirect_stdout(io.StringIO()):
            train.report("1", "main", [request], {}, "Executed 3 tests, with 0 failures\nPASSED", self.train_dir)
        summary = (self.train_dir / "summary.md").read_text()
        self.assertIn("- Verdict: FAILED (Swift warnings)\n- Mac suite verdict: PASSED\n", summary)
        self.assertIn("- Swift warnings in the build: 1 (make check allows none)\n", summary)
        self.assertIn(f"\n## Swift warnings\n- {warning}\n", summary)
        self.assertNotIn("Thread running", summary)
        self.assertIn(f"- Swift warnings in files your branch changes: 1\n  - {warning}\n",
                      (train.RESULTS / "ledger.md").read_text())


class RebuildIsGivenTheRequestsTests(TrainTestCase):
    """command_run hands the retry the requests in the order they were queued."""

    def test_the_retry_gets_every_request_in_queue_order_and_the_report_gets_those_taken_back(self):
        """The retry sees the original request order and can decide there is nothing to drop."""
        calls = []

        def fake_retry(base, train_id, train_dir, merged, conflicts, output, requests=None):
            """Record the requests without changing the merge."""
            calls.append([request["agent"] for request in requests])
            return merged, conflicts, [], []

        self.patch(train, without_broken_branches=fake_retry)
        self.queue("first", branch="a")
        self.queue("second", branch="b")
        self.run_train()
        self.assertEqual(calls, [["first", "second"]])
        self.assertEqual(list(self.reported.taken_back), [])

    def test_a_branch_taken_back_that_then_breaks_the_build_is_not_reported_as_taken_back(self):
        """Run only the surviving branches on each retry and report only the final survivors."""
        tested = []

        def run_tests(merged, train_dir):
            """Record the branches the local runner actually tested on each attempt."""
            tested.append([request["agent"] for request in merged])
            return "ERROR Broken.swift:1: does not compile\nFAILED"

        script = iter([
            # Pass 1: the retry takes "second" back, and drops "first".
            lambda merged, requests: (merged[1:], {}, [({"agent": "first"}, ["e"])], [merged[1]]),
            # Pass 2: "second" breaks the build and is dropped in turn (nothing is left to run, so none merged).
            lambda merged, requests: ([], {}, [({"agent": "second"}, ["e"])], []),
            # Pass 3: nothing more to drop, so the loop ends.
            lambda merged, requests: (merged, {}, [], []),
        ])

        def fake_retry(base, train_id, train_dir, merged, conflicts, output, requests=None):
            """Prepare the next merge without running any build."""
            return next(script)(merged, requests)

        self.patch(train, without_broken_branches=fake_retry, run_tests=run_tests)
        self.queue("first", branch="a")
        self.queue("second", branch="b")
        self.run_train()
        self.assertEqual(tested, [["first", "second"], ["second"]])
        self.assertEqual(list(self.reported.taken_back), [], "a branch that was dropped again was listed as taken back")


class LoopTests(unittest.TestCase):
    """The loop's schedule."""

    def test_trains_leave_every_hour_by_default(self):
        seen = {}
        original = train.command_loop
        self.addCleanup(setattr, train, "command_loop", original)
        train.command_loop = lambda args: seen.setdefault("every", args.every) and 0
        train.main(["loop"])
        self.assertEqual(seen["every"], 60)


class RerunNoteTests(unittest.TestCase):
    """The train's summary says which jobs GitHub never gave a runner and that the run was re-run once."""

    def test_nothing_is_said_when_nothing_was_rerun(self):
        self.assertEqual(train.rerun_note(None), "")
        self.assertEqual(train.rerun_note({}), "")

    def test_the_lost_jobs_and_a_second_loss_are_named(self):
        note = train.rerun_note({"lost": ["tests / a", "tests / b"], "lost_again": ["tests / b"]})
        self.assertIn("lost to GitHub's runner shortage and re-run once: tests / a; tests / b", note)
        self.assertIn("lost again, not re-run a second time: tests / b", note)

    def test_a_run_not_rerun_because_a_job_failed_names_the_lost_and_the_failed_jobs(self):
        note = train.rerun_note({"lost": ["tests / a"], "failed": ["tests / c"]})
        self.assertIn("not re-run, since other jobs failed and a re-run would have run them again: tests / a", note)
        self.assertIn("(failed: tests / c)", note)
        self.assertNotIn("re-run once", note)

    def test_a_refused_rerun_says_so(self):
        note = train.rerun_note({"lost": ["tests / a"], "lost_again": [], "refused": "HTTP 403"})
        self.assertIn("not re-run (GitHub refused: HTTP 403): tests / a", note)

    def test_the_run_line_carries_the_note(self):
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "remote.json").write_text(json.dumps({"url": "u", "minutes": 40.0, "rerun": {"lost": ["tests / a"]}}))
            line = train.remote_line(Path(folder))
        self.assertTrue(line.startswith("- Run on GitHub: u (40.0 minutes"))
        self.assertIn("re-run once: tests / a", line)


class SummarizeTests(unittest.TestCase):
    """The train's reading of a run's summary, which every caller shares (test_command.load_build_train)."""

    def test_a_timeout_without_a_location_is_a_named_failure(self):
        """TL41's bare result belongs to its class and method. Neither closing verdict names a test."""
        timeout = "FAILED ReaderTests.testWait"
        assertion = "FAILED ReaderTests.testRead at ReaderTests.swift:9: wrong"
        output = (f"Executed 3 tests, with 2 failures\n  {timeout}\n{assertion}\n"
                  "FAILED in 2 minutes 1 seconds\nFAILED: the tests did not pass\n")
        self.assertEqual(train.summarize(output)[2], [timeout, assertion])
        self.assertTrue(train.failed_in(timeout, ["ReaderTests"]))
        self.assertTrue(train.failed_in(timeout, ["ReaderTests/testWait"]))
        self.assertFalse(train.failed_in(timeout, ["ReaderTests/testRead"]))

    def test_a_failed_test_whose_name_holds_executed_is_no_executed_line(self):
        output = ("Executed 9 tests, with 1 failures (0 unexpected) in 3.0 (3.0) seconds\n"
                  "FAILED WatchedProcessSafetyTests.testAToolThatCannotBeExecutedCouldNotStart at "
                  "WatchedProcessSafetyTests.swift:212: wrong\nFAILED\n")
        self.assertEqual(train.summarize(output)[1], "Executed 9 tests, with 1 failures (0 unexpected) in 3.0 (3.0) seconds")


class ReportAccuracyTests(TrainTestCase):
    """TL92: report counts failures in area-selected classes and flags an agent's classes in a lost iPhone job."""

    def setUp(self):
        real_report = train.report
        super().setUp()
        # Restore the real `report` over TrainTestCase's stub, and stub only git diff lookups.
        self.patch(train, ROOT=self.folder, report=real_report, changed_files=lambda base, head: set(),
                   errors_in_branch=lambda errors, base, head: [])
        self.train_dir = train.TRAINS / "1221-2300"
        self.train_dir.mkdir(parents=True)
        (self.train_dir / "run.log").write_text("")

    def make_ios_tree(self, ui_classes, times=None):
        """Creates a minimal worktree with iOS UI test classes and an optional ios-class-times.json."""
        tree = self.folder / "worktree"
        ui_dir = tree / "TextMouthiOSUITests"
        ui_dir.mkdir(parents=True, exist_ok=True)
        for cls in ui_classes:
            (ui_dir / f"{cls}.swift").write_text(f"final class {cls}: TextMouthUITestCase {{\n    func testOne() {{}}\n}}\n")
        if times is not None:
            agents_dir = tree / "Scripts" / "agents"
            agents_dir.mkdir(parents=True, exist_ok=True)
            (agents_dir / "ios-class-times.json").write_text(json.dumps(times))
        return tree

    def test_area_only_request_counts_failures_in_its_classes(self):
        """A request naming only an area counts failures in classes belonging to that area (Mac and iPhone)."""
        tree = self.make_ios_tree(["PhoneReaderUITests", "PhoneLibraryUITests"])
        self.patch(train, WORKTREE=tree,
                   selected_classes=lambda areas, classes: (["ReaderAreaTests"] if "reader" in areas else []) + list(classes))
        (self.train_dir / "remote.json").write_text(json.dumps({"url": "https://example/1", "minutes": 5.0}))
        (self.train_dir / "ios-ui-summary.txt").write_text(
            "iOS UI tests: FAILED\n"
            "Executed 2 tests, with 1 failures\n"
            "FAILED PhoneReaderUITests.testOpen (TextMouthiOSUITests) at PhoneReaderUITests.swift:12: boom\n"
        )
        output = (
            "Executed 3 tests, with 1 failures\n"
            "FAILED ReaderAreaTests.testArea at ReaderAreaTests.swift:9: wrong\n"
            "FAILED\n"
        )
        merged = [{"agent": "alpha", "branch": "fix/area", "head": "12345678", "areas": ["reader", "phone"], "classes": []}]
        with redirect_stdout(io.StringIO()):
            train.report("1221-2300", "main", merged, {}, output, self.train_dir)

        result = (train.RESULTS / "alpha.md").read_text()
        self.assertIn("- Failures in the classes you asked for: 1", result)
        self.assertIn("FAILED ReaderAreaTests.testArea", result)
        self.assertIn("- Failures in the iPhone test classes you asked for: 1", result)
        self.assertIn("FAILED PhoneReaderUITests.testOpen", result)
        self.assertIn("yours: 1 Mac failure, 1 iPhone failure, 0 compile errors", self.posts[-1][1])

    def test_named_class_request_counts_its_own_failures(self):
        """A request naming a class directly still counts failures in that class and ignores others."""
        self.patch(train, selected_classes=lambda areas, classes: list(classes))
        output = (
            "Executed 2 tests, with 2 failures\n"
            "FAILED NamedTests.testOne at NamedTests.swift:4: bad\n"
            "FAILED OtherTests.testTwo at OtherTests.swift:8: bad\n"
            "FAILED\n"
        )
        merged = [{"agent": "beta", "branch": "fix/named", "head": "abcdef12", "areas": [], "classes": ["NamedTests"]}]
        with redirect_stdout(io.StringIO()):
            train.report("1221-2300", "main", merged, {}, output, self.train_dir)

        result = (train.RESULTS / "beta.md").read_text()
        self.assertIn("- Failures in the classes you asked for: 1", result)
        self.assertIn("FAILED NamedTests.testOne", result)
        self.assertNotIn("OtherTests.testTwo", result)
        self.assertIn("yours: 1 failure, 0 compile errors", self.posts[-1][1])

    def test_lost_iphone_job_flags_affected_agent_and_spares_unaffected_agent(self):
        """When an iPhone job reports nothing, the agent whose class was in it is warned and the other is not."""
        classes = ["AlphaUITests", "BetaUITests"]
        tree = self.make_ios_tree(classes, times={"AlphaUITests": 200.0, "BetaUITests": 100.0})
        # Verify which class shard 2 of 2 actually holds so the test follows ios_ui_tests.slice_for.
        lost_slice = train.ios_ui_tests.slice_for(classes, 2, 2, tree, times={"AlphaUITests": 200.0, "BetaUITests": 100.0})
        kept_slice = train.ios_ui_tests.slice_for(classes, 1, 2, tree, times={"AlphaUITests": 200.0, "BetaUITests": 100.0})
        self.assertEqual(len(lost_slice), 1)
        self.assertEqual(len(kept_slice), 1)
        lost_cls, kept_cls = lost_slice[0], kept_slice[0]

        self.patch(train, WORKTREE=tree, selected_classes=lambda areas, classes: list(classes))
        (self.train_dir / "remote.json").write_text(json.dumps({"url": "https://example/2", "minutes": 8.0}))
        (self.train_dir / "command.txt").write_text(
            "remote: " + json.dumps({"areas": [], "classes": [], "ios_ui_classes": classes}) + "\n"
        )
        (self.train_dir / "ios-ui-summary.txt").write_text(
            "iOS UI tests: FAILED\n"
            "Executed 1 test, with 0 failures\n"
            "Reason: iPhone job 2 of 2 reported nothing (it failed before the tests, or was cancelled)\n"
        )
        output = "Executed 1 test, with 0 failures\nPASSED\n"
        merged = [
            {"agent": "unlucky", "branch": "fix/lost", "head": "11111111", "areas": [], "classes": [], "ios_ui_classes": [lost_cls]},
            {"agent": "lucky", "branch": "fix/kept", "head": "22222222", "areas": [], "classes": [], "ios_ui_classes": [kept_cls]},
        ]
        with redirect_stdout(io.StringIO()):
            train.report("1221-2300", "main", merged, {}, output, self.train_dir)

        unlucky_result = (train.RESULTS / "unlucky.md").read_text()
        self.assertIn("- iPhone test classes you asked for that did not run (their job reported nothing): 1", unlucky_result)
        self.assertIn(f"  - {lost_cls}", unlucky_result)
        unlucky_post = next(topic for to, topic, _ in self.posts if to == "unlucky")
        self.assertIn("0 iPhone failures (1 iPhone class did not run)", unlucky_post)

        lucky_result = (train.RESULTS / "lucky.md").read_text()
        self.assertNotIn("did not run", lucky_result)
        lucky_post = next(topic for to, topic, _ in self.posts if to == "lucky")
        self.assertIn("0 iPhone failures, 0 compile errors", lucky_post)
        self.assertNotIn("did not run", lucky_post)

    def test_lost_iphone_job_without_request_says_classes_could_not_be_worked_out(self):
        """When command.txt is missing, report says which classes were lost could not be worked out instead of guessing."""
        tree = self.make_ios_tree(["AlphaUITests"])
        self.patch(train, WORKTREE=tree, selected_classes=lambda areas, classes: list(classes))
        (self.train_dir / "remote.json").write_text(json.dumps({"url": "https://example/3", "minutes": 8.0}))
        (self.train_dir / "ios-ui-summary.txt").write_text(
            "iOS UI tests: FAILED\n"
            "Executed 0 tests, with 0 failures\n"
            "Reason: iPhone job 2 of 2 reported nothing (it failed before the tests, or was cancelled)\n"
        )
        output = "Executed 1 test, with 0 failures\nPASSED\n"
        merged = [{"agent": "gamma", "branch": "fix/g", "head": "33333333", "areas": [], "classes": [], "ios_ui_classes": ["AlphaUITests"]}]
        with redirect_stdout(io.StringIO()):
            train.report("1221-2300", "main", merged, {}, output, self.train_dir)

        result = (train.RESULTS / "gamma.md").read_text()
        self.assertIn("which classes were in it could not be worked out", result)
        self.assertIn("some iPhone classes may not have run", self.posts[-1][1])

    def test_area_only_iphone_request_is_told_when_whole_iphone_run_reported_nothing(self):
        """When no iPhone summary exists, an agent that asked by area (`phone`/`all`) is told all of them did not run."""
        self.patch(train, selected_classes=lambda areas, classes: list(classes))
        output = "Executed 1 test, with 0 failures\nPASSED\n"
        merged = [{"agent": "delta", "branch": "fix/phone", "head": "44444444", "areas": ["phone"], "classes": []}]
        with redirect_stdout(io.StringIO()):
            train.report("1221-2300", "main", merged, {}, output, self.train_dir)

        result = (train.RESULTS / "delta.md").read_text()
        self.assertIn(
            "- iPhone test classes you asked for (all of them) did not run: only GitHub's "
            "iPhone job runs them, and this train did not use it, or it reported nothing",
            result,
        )

    def test_one_agents_two_branches_in_one_train_keep_both_in_its_result_file(self):
        """Two branches of the same agent in one train (both after a normal report and after give_up_remote with a
        broken branch) both appear in results/<agent>.md instead of the second overwriting the first (TL72)."""
        self.patch(train, selected_classes=lambda areas, classes: list(classes), changed_files=lambda base, head: set())
        waiting_req = {"agent": "same", "branch": "fix/waiting", "head": "11111111", "areas": [], "classes": []}
        broken_req = {"agent": "same", "branch": "fix/broken", "head": "22222222", "areas": [], "classes": [],
                      "build_log": "run-with-all.log"}
        (self.train_dir / "requests").mkdir(parents=True, exist_ok=True)
        with redirect_stdout(io.StringIO()):
            train.give_up_remote("1225-0100", self.train_dir, [waiting_req, broken_req], "network",
                                 broken=[(broken_req, ["ERROR Foo.swift:1: nope"])])
        result = (train.RESULTS / "same.md").read_text()
        self.assertIn("fix/waiting", result)
        self.assertIn("back in the queue", result)
        self.assertIn("fix/broken", result)
        self.assertIn("ERROR Foo.swift:1: nope", result)

        # Also check report() with two merged branches of one agent.
        output = "Executed 1 test, with 0 failures\nPASSED\n"
        merged = [
            {"agent": "dual", "branch": "fix/first", "head": "33333333", "areas": [], "classes": []},
            {"agent": "dual", "branch": "fix/second", "head": "44444444", "areas": [], "classes": []},
        ]
        with redirect_stdout(io.StringIO()):
            train.report("1225-0100", "main", merged, {}, output, self.train_dir)
        dual_result = (train.RESULTS / "dual.md").read_text()
        self.assertIn("fix/first", dual_result)
        self.assertIn("fix/second", dual_result)

    def test_two_trains_in_the_same_minute_get_distinct_folders(self):
        """allocate_train_dir appends -2, -3 when a train already claimed that minute's folder (TL72)."""
        from datetime import datetime
        fixed = datetime(2026, 12, 25, 1, 30, 0)
        trains_root = self.folder / "same-minute-trains"
        self.patch(train, TRAINS=trains_root)
        id1, dir1 = train.allocate_train_dir(now=fixed)
        id2, dir2 = train.allocate_train_dir(now=fixed)
        id3, dir3 = train.allocate_train_dir(now=fixed)
        self.assertEqual((id1, id2, id3), ("1225-0130", "1225-0130-2", "1225-0130-3"))
        self.assertEqual(len({dir1, dir2, dir3}), 3)
        self.assertTrue(all(d.is_dir() for d in (dir1, dir2, dir3)))


if __name__ == "__main__":
    unittest.main()
