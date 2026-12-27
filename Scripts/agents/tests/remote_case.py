"""remote_case.py: a base class for tests of the GitHub runs, with a fake `gh` and a fake remote.

Nothing here reaches GitHub. A test gets:

- a throwaway repository (`self.repo`) with a commit on `main`, standing for the
  checkout a list or suite pushes from;
- a bare throwaway repository (`self.remote`) as github_run.PUSH_REMOTE, so
  `git push` is real but goes to a folder in the temporary directory, where the
  test can read exactly what was pushed. A test that needs a push to fail points
  PUSH_REMOTE at a folder that does not exist;
- a stand-in for `gh` (`self.gh`) as github_run.GH: a small Python program that
  answers `gh run list`, `gh run view` and `gh run download` from a state file
  the test writes, and logs every call it gets;
- github_run's clock and pause replaced, so that no test waits for real: the
  pause advances a pretend clock.
"""
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

import fake_gh

AGENTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(AGENTS))
import github_run  # noqa: E402  (imported by path, after sys.path is set)

# A run as `gh run list` shows one that has just started, and as it shows it done.
STARTED = {"databaseId": 7001, "status": "in_progress", "conclusion": "", "headSha": "@SHA",
           "url": "https://github.example/runs/7001", "workflowName": "Test build"}
# A result summary and log, as the runner uploads them.
PASSING_SUMMARY = "Executed 12 tests, with 0 failures\nPASSED in 41 seconds\n"
PASSING_LOG = ("Test Suite 'Selected tests' passed at 2026-11-09 10:00:00.000.\n"
               "\t Executed 12 tests, with 0 failures (0 unexpected) in 4.0 (4.5) seconds\n")
FAILING_SUMMARY = ("Executed 12 tests, with 1 failures\n"
                   "FAILED FooTests.testBar at Foo.swift:9: wrong\nFAILED in 41 seconds\n")
FAILING_LOG = ("Test Suite 'Selected tests' failed at 2026-11-09 10:00:00.000.\n"
               "\t Executed 12 tests, with 1 failures (0 unexpected) in 4.0 (4.5) seconds\n** TEST FAILED **\n")


def results(summary, log):
    """A `gh run download` answer holding the runner's two files."""
    return {"files": {"run-summary.txt": summary, "run.log": log}}


def zip_bytes(files):
    """Pack a stand-in artifact once, so every range reads from the very same ZIP."""
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w", zipfile.ZIP_DEFLATED) as archive:
        for path, content in files.items():
            archive.writestr(str(path), content)
    return data.getvalue()


class RemoteTestCase(unittest.TestCase):
    """Points github_run at a fake gh, a throwaway repository, and a fake remote."""

    @classmethod
    def setUpClass(cls):
        """Start each class with no saved repositories, even on a second run in the same process."""
        super().setUpClass()
        cls.originals = None

    def git(self, *args, cwd=None):
        """Runs git in the throwaway repository (or `cwd`); returns its output."""
        return subprocess.run(["git", *args], cwd=cwd or self.repo, capture_output=True, text=True,
                              check=True).stdout.strip()

    def commit(self, name, text=None):
        """Commits a file `name` holding `text` (by default its name); returns the commit."""
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text((text or name) + "\n")
        self.git("add", "-f", name)
        self.git("commit", "-q", "-m", f"Add {name}")
        return self.git("rev-parse", "HEAD")

    def setUp(self):
        """Give each test private copies of the starting checkout and empty bare remote."""
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.repo = self.folder / "repo"
        self.remote = self.folder / "remote.git"
        if self.originals is None:
            self.repo.mkdir()
            self.git("init", "-q", "-b", "main")
            self.git("config", "user.email", "remote@example.invalid")
            self.git("config", "user.name", "Remote Test")
            self.git("config", "commit.gpgsign", "false")
            self.head = self.commit("base.txt")
            self.git("init", "-q", "--bare", "-b", "main", str(self.remote))
            # Save only pristine repositories, before the first test can change a file, ref or lock.
            saved = tempfile.TemporaryDirectory()
            self.addClassCleanup(saved.cleanup)
            type(self).originals = shutil.copytree(self.folder, saved.name, dirs_exist_ok=True), self.head
        else:
            saved, self.head = self.originals
            shutil.copytree(saved, self.folder, dirs_exist_ok=True)
        self.gh = self.folder / "bin" / "gh"
        self.gh.parent.mkdir()
        shutil.copyfile(fake_gh.__file__, self.gh)
        self.gh.chmod(0o755)
        self.gh_state({})
        # The sender polls over a thousand times in test_github_run. Reuse this interpreter
        # for those text answers only. Git, missing commands and downloads still run as children.
        real_call = github_run.call

        def call(command, *args, **options):
            """Keep the sender's exact command and the fake program's queue and call log."""
            # A missing or non-executable stand-in must still fail at process startup.
            if (not args and not options and len(command) >= 3
                    and command[:2] == [str(self.gh), "run"] and command[2] in ("list", "view")
                    and shutil.which(command[0])):
                return fake_gh.answer(command)
            return real_call(command, *args, **options)

        # Pretend time: each pause moves the clock on, and nothing really waits.
        self.now = 0.0
        self.pauses = []
        self.patch_github(PUSH_REMOTE=str(self.remote), GH=str(self.gh), call=call, CLOCK=lambda: self.now,
                          WALL_TIME=lambda: self.now, SLEEP=self.pause)
        # The real remote and the real gh must be out of reach, whatever a test does.
        self.assertTrue(github_run.PUSH_REMOTE.startswith(str(self.folder)))
        self.assertTrue(github_run.GH.startswith(str(self.folder)))

    def pause(self, seconds):
        """The fake pause: advances the pretend clock and notes the pause."""
        self.pauses.append(seconds)
        self.now += seconds

    def patch_github(self, **values):
        """Sets each of `values` on github_run for this test only."""
        for name, value in values.items():
            self.addCleanup(setattr, github_run, name, getattr(github_run, name))
            setattr(github_run, name, value)

    def deals(self, *names):
        """Has every version deal each part the classes `names`: the throwaway repository has no scripts to ask (github_run.dealt)."""
        self.patch_github(dealt=lambda cwd, source, asked: {part.name: list(names) for part in asked})

    def gh_state(self, state):
        """Writes the fake gh's state and the ZIPs its artifact endpoint can serve (see fake_gh.py)."""
        index, number = {}, 0
        for run, artifacts in state.get("artifacts", {}).items():
            index[run] = []
            for name, files in artifacts.items():
                number += 1
                data = zip_bytes(files)
                (self.gh.parent / f"{number}.zip").write_bytes(data)
                index[run].append({"id": number, "name": name, "size_in_bytes": len(data)})
        if index:
            state = {**state, "index": index}
        (self.gh.parent / "state.json").write_text(json.dumps(state))

    def gh_calls(self):
        """The arguments of every call the fake gh has had, in order."""
        return json.loads((self.gh.parent / "state.json").read_text()).get("calls", [])

    def gh_calls_about_the_run(self):
        """Every call the fake gh has had except the push's look at whether TestBuild is idle (a `run list`
        with no --commit): the calls that find, watch, and fetch a run of the pushed commit."""
        return [call for call in self.gh_calls() if not (call[:2] == ["run", "list"] and "--commit" not in call)]

    def idle_checks(self):
        """How many times a push asked the fake gh whether TestBuild was idle."""
        return len(self.gh_calls()) - len(self.gh_calls_about_the_run())

    def pushed_refs(self):
        """The refs of the fake remote: {ref name: commit}."""
        lines = self.git("for-each-ref", "--format=%(refname) %(objectname)", cwd=self.remote).splitlines()
        return dict(line.split() for line in lines)

    def pushed_request(self, commit):
        """The request file in the tree of `commit`, as the fake remote holds it."""
        return json.loads(self.git("show", f"{commit}:{github_run.REQUEST_PATH}", cwd=self.remote))

    def assert_push_blocked(self, limit=0, message="a sender entered while the line was held", progress=None):
        """Assert that a sender trying to take `push_lock` now is blocked until `limit` seconds pass."""
        with self.assertRaises(github_run.RemoteFailure):
            with github_run.push_lock(self.repo, limit, progress):
                self.fail(message)
