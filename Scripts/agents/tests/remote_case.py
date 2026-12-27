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

AGENTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(AGENTS))
import github_run  # noqa: E402  (imported by path, after sys.path is set)

# The stand-in for `gh`. It reads state.json beside itself:
#   "list":     the answers to `run list --commit SHA`, one per call (the last repeats); "@SHA" in a
#               run's headSha stands for the commit the call asked for
#   "active":   the answers to `run list` without --commit, which a push asks to see whether TestBuild
#               is idle; the same way, and empty (idle) unless a test says otherwise
#   "view":     the answers to `run view`, the same way
#   "download": the answers to `run download`, the same way: {"files": {name: text}},
#               or {"fail": true} (with "message": what gh says; "no artifact" unless given)
#   "artifacts": {run's id: {artifact's name: {file: text}}}. gh_state packs them and writes the index for gh api and its ranges.
#   "break_off": {artifact's name: N}: its first N downloads break off
#   "fail":     a command word (such as "list") to answer with an error
#   "fail_first": {command word: N}: that word's first N calls fail, and the rest are answered as usual
# and appends each call's arguments to "calls".
FAKE_GH = r'''#!/usr/bin/env python3
import json, sys
from pathlib import Path

here = Path(__file__).resolve().parent
state = json.loads((here / "state.json").read_text())
arguments = sys.argv[1:]
state.setdefault("calls", []).append(arguments)


def next_answer(key):
    """The next queued answer for `key`; the last one is answered again and again."""
    queue = state.get(key, [])
    if not queue:
        return None
    if len(queue) > 1:
        state[key] = queue[1:]
    return queue[0]


def finish(code):
    (here / "state.json").write_text(json.dumps(state))
    sys.exit(code)


word = arguments[1] if len(arguments) > 1 else ""
first_failures = state.setdefault("fail_first", {})
if first_failures.get(word, 0) > 0:
    first_failures[word] -= 1
    print("error connecting to api.github.com", file=sys.stderr)
    finish(1)
if state.get("fail") == word:
    print("gh: simulated failure", file=sys.stderr)
    finish(1)
if arguments[:1] == ["api"]:
    # `gh api repos/R/actions/runs/ID/jobs...`: the next queued {"jobs": [...]}; `gh api repos/R/check-runs/ID/annotations`:
    # state["annotations"][ID], a list of messages (none by default); `gh api repos/R/actions/runs/ID/artifacts...`: their names.
    if "/artifacts/" in word and word.endswith("/zip"):
        # Return exactly the requested bytes of this artifact, including binary data.
        number = int(word.split("/")[-2])
        name = next(item["name"] for items in state["index"].values() for item in items if item["id"] == number)
        if state.get("break_off", {}).get(name, 0) > 0:
            state["break_off"][name] -= 1
            print("connection reset by peer", file=sys.stderr)
            finish(1)
        header = arguments[arguments.index("-H") + 1]
        first, last = map(int, header.removeprefix("Range: bytes=").split("-"))
        with (here / f"{number}.zip").open("rb") as archive:
            archive.seek(first)
            sys.stdout.buffer.write(archive.read(last - first + 1))
    elif "/artifacts" in word:
        run_id = word.split("/runs/")[1].split("/")[0]
        print(json.dumps({"artifacts": state.get("index", {}).get(run_id, [])}))
    elif "/annotations" in word:
        job_id = word.split("/check-runs/")[1].split("/")[0]
        print(json.dumps([{"message": m} for m in state.get("annotations", {}).get(job_id, [])]))
    else:
        print(json.dumps({"jobs": next_answer("jobs") or []}))
    finish(0)
if arguments[:2] == ["run", "rerun"]:
    if state.get("rerun_fail"):
        print("HTTP 403: Workflow is already running", file=sys.stderr)
        finish(1)
    finish(0)
if word == "list":
    sha = arguments[arguments.index("--commit") + 1] if "--commit" in arguments else ""
    runs = next_answer("list" if sha else "active") or []
    print(json.dumps([{**run, "headSha": sha if run.get("headSha") == "@SHA" else run.get("headSha")} for run in runs]))
elif word == "view":
    print(json.dumps(next_answer("view") or {}))
elif word == "download":
    answer = next_answer("download") or {"fail": True}
    if answer.get("fail"):
        print(answer.get("message", "no artifact"), file=sys.stderr)
        finish(1)
    folder = Path(arguments[arguments.index("-D") + 1])
    folder.mkdir(parents=True, exist_ok=True)
    for name, text in answer["files"].items():
        (folder / name).write_text(text)
finish(0)
'''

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
        self.gh.write_text(FAKE_GH)
        self.gh.chmod(0o755)
        self.gh_state({})
        # Pretend time: each pause moves the clock on, and nothing really waits.
        self.now = 0.0
        self.pauses = []
        self.patch_github(PUSH_REMOTE=str(self.remote), GH=str(self.gh), CLOCK=lambda: self.now,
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
        """Writes the fake gh's state and the ZIPs its artifact endpoint can serve (see FAKE_GH)."""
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
