"""github_run.py: sends a commit to GitHub Actions to be built and tested, and brings the result back.

The Mac's side of the TestBuild workflow (.github/workflows/test-build.yml).
The shared list (mac-list.py) and the standalone suite (run_suite.py --remote)
use the same push queue and wait for their own commit.

1. `commit_with_request` makes a commit on top of the tree to test, holding
   one more file, the test request the workflow reads. It is made with git's
   plumbing, in a temporary index, so it needs no checkout and touches no
   working tree.
2. `check_public_tree` refuses a tree that holds a path the user keeps
   private, since the repository is public and everything pushed is published.
3. `push` waits, up to a limit, while another run is queued or going on TestBuild (a newer push
   cancels the older run, so a sender must not cut off a run it did not start), then pushes that commit
   to the branch TestBuild, and to no other ref. It holds one exclusive lock, shared by every worktree of
   this repository on this Mac, from before its idle check until GitHub shows the run of its own push (matched
   by the commit's SHA): GitHub takes a few seconds to register a run, and a second sender whose idle check ran
   in that gap found nothing queued, pushed, and cancelled the first (November 11, 2026: run 43000459553, 3
   seconds after it began). Senders wait for that lock in the order they came, each with a numbered ticket
   beside it (`push_lock`): on December 12, 2026 a waiting sender lost its turn to three hand-sent runs that
   asked after it (TL63). A sender that watches its run (`run_remotely`) keeps its place until the run's last
   attempt has ended (`_send`): between a failed attempt and the re-run of its lost jobs GitHub lists no
   unfinished run, and on December 18, 2026 a sender waiting in line found TestBuild idle there, pushed, and
   cancelled a merge gate's re-run (TL85). So a sender behind waits for the whole turn of the one ahead.
4. `find_run` and `wait_for_run` find the run that push started, by the
   commit's SHA, and wait for it, up to a limit.
5. `download` brings the run's artifacts to a folder.
6. A run watched through a lost connection: a poll that fails is a missed poll (`wait_for_run`), and a run whose
   results were not collected stays recorded with the tree it tested (`record_run`), so that the next send of the
   same tree collects that run's results instead of running it again (`recorded_run`).
7. `run_list` sends a request with a list of test parts (shared_list.py), and again for the parts that are missing, until
   all are done.

Every wait has a limit. A step that cannot finish raises RemoteFailure with a
sentence for the agents and the orchestrator; callers then leave nothing half
done. Python 3 standard library only.
"""
import contextlib
import fcntl
import functools
import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from typing import NamedTuple

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
# python3 -I leaves the script's folder out of the search path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import lock_tickets  # noqa: E402
import part_archive  # noqa: E402
import runner_mac_ui  # noqa: E402
import runner_program  # noqa: E402
import shared_list  # noqa: E402

# The public repository, and the one branch anything is ever pushed to.
REPO = "AERobertAI/TextMouth"
BRANCH = "TestBuild"
# The workflow's name (the `name:` of .github/workflows/test-build.yml), and where
# in the pushed tree it finds its request. A run is found by this name and not by
# `gh run list --workflow FILE`, which looks the file up on the default branch
# and fails until the workflow has been merged into main.
WORKFLOW_NAME = "Test build"
REQUEST_PATH = ".github/test-request.json"
# The artifact the workflow always uploads: the log, the summary, and the verdict.
ARTIFACT = "test-build-results"
# The remote `git push` goes to. Tests replace it with a throwaway repository. While it is the name
# "origin", the push first checks that origin's push URL is this repository's (ORIGIN_URLS).
PUSH_REMOTE = "origin"
ORIGIN_URLS = ("git@github.com:AERobertAI/TextMouth.git", "ssh://git@github.com/AERobertAI/TextMouth.git",
               "https://github.com/AERobertAI/TextMouth.git", "https://github.com/AERobertAI/TextMouth")
# Origin's main, whose workflow files a pushed tree must not change, since origin's main holds test-build.yml
# (see check_workflows).
MAIN_REF = "origin/main"
WORKFLOW_FOLDER = ".github/workflows"
# What a pushed tree may not change either: the repository's own actions, which the workflows run (setup-xcode).
GUARDED_FOLDERS = (WORKFLOW_FOLDER, ".github/actions")
WORKFLOW_FILE = ".github/workflows/test-build.yml"
# The program that talks to GitHub. Tests replace it with a stand-in.
GH = "gh"
# Folders of the checkout the user keeps private; none may be in a pushed tree.
PRIVATE_PREFIXES = ("build/", "humanQuestions/", "humanReports/")
# How long a push waits for the runs already on TestBuild to end before it gives up, in minutes: as long
# as one run may take (LIST_RUN_LIMIT_MINUTES), since the run in front may be a shared list.
IDLE_WAIT_MINUTES = 390
# How often a push waiting its turn asks GitHub whether TestBuild is idle.
IDLE_POLL_SECONDS = 30
# How long to wait for GitHub to start the run a push caused.
RUN_APPEARS_SECONDS = 5 * 60
# How long a run may take from the push to its end. Its jobs have limits of 5 (plan), 100 (each test and iPhone job),
# 115 (the size job, which measures the apps' size when a request asks: its steps' limits add up to 115) and 10 (collect)
# minutes, 130 in all if the plan, the longest job and the join each ran to its limit; the runner script stops the tests at
# 80 minutes, so a run really ends within about 100. This adds a wait of 10 for a runner to the 130 (test_github_run.py
# checks it against tests.yml). No fixed limit holds the one plan of 6 macOS jobs (plan_shards.py: a full suite with a size
# job), whose sixth job waits for another to end.
# Nor does it hold a run of more jobs than GitHub runs at once: it starts at most five macOS jobs, and the
# iPhone's jobs run on macOS too. A run of 16 jobs (4 Mac shards, the size job, 11 iPhone jobs) took
# 145 minutes (run 50697333043, December 20), and a measurement of 11 jobs 140, so 140 cut both off just as
# they ended. 300 leaves room for a slower day; GitHub's own job limits still end any run.
RUN_LIMIT_MINUTES = 300
# The same for a run with a shared list: its jobs may take 355 minutes (tests.yml), after the plan's 5, and GitHub looks for a Mac for
# about 15 before it gives a job up.
LIST_RUN_LIMIT_MINUTES = 390
# How often at most a list is sent, and after how many runs in a row that had a Mac and brought nothing the sender stops: then the
# parts, and not the runners, are at fault.
LIST_ROUNDS = 12
MOST_FRUITLESS = 2
# What a list's folder says about the list it belongs to, with the parts added since, and the file that keeps its run until the
# results are in hand. The third is locked as long as a sender is at work on the list.
LIST_FILE, PENDING_FILE, SENDER_FILE = "list.json", "pending.json", "sender.lock"
# Part names added with --now, recorded beside `request` in LIST_FILE so the sender mails them unconditionally (TL108).
MAIL_NOW_KEY = "mail_now"
# What a list's folder keeps of the last run that the sender ended for want of Macs (TL112): {"run": its number, "listed": the
# parts the list had then, "spent": those that were done or at work then}.
ENDED_KEY = "ended"
# The key of the folder's list under which it names the parts that a new plan left out (relist).
LEFT_OUT_KEY = "left_out"
# What the letter of a new plan says in its commit's message, which is public.
RELIST_MESSAGE = "The rest of the list"
# Only a result that left a recording on GitHub needs the ZIP's id and length beside its logs.
RECORDING_FILE = ".recording.json"
# What the message of a push's last commit must hold for GitHub to start no run for it (its page "Skip workflow runs"). GitHub's
# announcement of 2021 says "any commit", but run 51652505945 started though a commit behind its own had the words.
STARTS_NO_RUN = "[skip ci]"
# What check_bench runs with the scripts of a version, whose folder is its argument: that version's own look at the VoiceOver parts
# given on its input. It ends with BENCH_REFUSED, and says why, when they can't run.
BENCH_REFUSED = 3
BENCH_CHECK = f"""
import json, sys
sys.path.insert(0, sys.argv[1])
import shared_list
try:
    shared_list.check_voiceover([shared_list.read_part(entry) for entry in json.load(sys.stdin)])
except ValueError as refusal:
    print(refusal)
    sys.exit({BENCH_REFUSED})
"""
# How often to ask GitHub how the run is going.
POLL_SECONDS = 30
# The lock every push holds (see `push`): its file's name, in the repository's common git folder, which all worktrees share.
PUSH_LOCK_NAME = "textmouth-testbuild-push.lock"
# How long a push waits, after pushing, for GitHub to show its run before it lets go of the lock and says so, and how often
# it looks. About 90 seconds: the run showed within seconds in every run so far.
REGISTER_SECONDS = 90
REGISTER_POLL_SECONDS = 5
# How often a push waiting for the lock looks again.
LOCK_POLL_SECONDS = 2
# How many times in all a failed `gh` call that asks GitHub about runs is made, and the pause between them.
GH_ATTEMPTS = 4
GH_RETRY_SECONDS = 15
# How long one ordinary `gh` or `git` call may take before it counts as failed.
CALL_SECONDS = 120
# A range of a part's ZIP gets time for the connection, then for the bytes it asks for. Allow half the 100 kB/s seen in TL104.
CONNECT_SECONDS = 20
DOWNLOAD_BYTES_PER_SECOND = 50_000
# The conclusions of a run that ended without a verdict on its tests (a cancelled run's results are partial, and none is
# collected later). run_suite.py judges a finished run by this list too.
UNFINISHED_RUNS = ("cancelled", "timed_out", "startup_failure", "skipped", "stale", "action_required")
# The words with which `gh run download` says the run has no such artifact (a run that was cancelled or broke before its
# upload), which no retry will change; any other failure of the download is a lost connection, and is retried.
NO_ARTIFACT_WORDS = ("no artifact", "no valid artifact")
# The words of a failed `gh run view` that say the run is not there at all (a record of a run that has since gone).
NO_SUCH_RUN_WORDS = ("404", "not found", "could not find")
# What GitHub's annotation on a job says when no runner took it ("The job was not acquired by Runner of type hosted even
# after multiple attempts", run 45667831635 and 45639853419, November 25, 2026, when macOS runners were scarce): a job lost
# to the runner pool, not one whose steps failed. Compared in lower case.
LOST_RUNNER_WORDS = ("was not acquired by runner",)
# The number of a run's first attempt, and how often at most the run is re-run for jobs that no runner took, unless its sender allows more
# (run_remotely's `reruns`). GitHub looks for a runner three times, as a job is queued and 5 and 10 minutes later, and then gives the job up.
FIRST_ATTEMPT = 1
RERUNS = 1
# The name of the workflow's last job (tests.yml's `collect`), which joins the other jobs' results: it runs whatever they
# did, and fails when one of them failed or never reported, so its failure follows from theirs and is not one of its own.
JOIN_JOB_NAME = "join the results"
# The step of the workflow's last job that must say `overwrite: true` for a re-run to be safe (see rerun_supported).
RERUN_UPLOAD_STEP = "name: Upload the results"
# The clock and the pause, which tests replace so that no test really waits. The clock is the Mac's waking time
# (CLOCK_UPTIME_RAW, mach_absolute_time, which time.monotonic() reads too): it stops while the Mac sleeps, so no run
# limit or push wait runs out in its sleep (TL07, November 17, 2026), and every process reads it alike, so a push
# ticket's deadline means the same to the senders behind it (Apple's Python 3.9 counts time.monotonic() from each
# process's own start). Splitting clocks (CLOCK_UPTIME_RAW here vs CLOCK_MONOTONIC in heavy_lock.py) is a
# guess/convention rather than a measured rule (TL80).
CLOCK = functools.partial(time.clock_gettime, time.CLOCK_UPTIME_RAW)
SLEEP = time.sleep
# Like a job's `began` in part.json, seconds since 1970. CLOCK instead measures local time awake.
WALL_TIME = time.time


class RemoteFailure(Exception):
    """A step of the remote run could not finish; the message says which and why."""


class ListFull(ValueError):
    """The shared list has no room right now for the parts to be added (at most shared_list.MOST_PARTS unfinished)."""


def call(command, cwd=None, env=None, input_text=None, *, timeout=None, stdout=subprocess.PIPE):
    """Run a command with a time limit. Read its output as text unless stdout goes straight to a file."""
    seconds = CALL_SECONDS if timeout is None else timeout
    try:
        return subprocess.run(command, cwd=cwd, env=env, input=input_text, stdout=stdout, stderr=subprocess.PIPE, text=True,
                              timeout=seconds)
    except subprocess.TimeoutExpired:
        raise RemoteFailure(f"`{' '.join(command[:3])}` did not finish in {seconds} seconds")
    except OSError as error:
        raise RemoteFailure(f"could not start `{command[0]}`: {error}")


def git(cwd, *args, env=None, input_text=None):
    """Runs git in `cwd`; returns its stdout, stripped. A failure is a RemoteFailure."""
    result = call(["git", *args], cwd=cwd, env=env, input_text=input_text)
    if result.returncode != 0:
        raise RemoteFailure(f"git {args[0]} failed: {(result.stderr or result.stdout).strip()[:300]}")
    return result.stdout.strip()


def commit_with_request(cwd, parent, request, message, *, already_published=()):
    """Makes a commit whose tree is `parent`'s plus the request file, with
    `parent` as its parent, and returns its SHA. The commits that parts of a
    list name (shared_list.commits) are parents too, so that a push takes them
    along and the runners can fetch them. Nothing in `cwd`'s
    working tree or index changes, and the commit holds only what git tracks:
    the tree is `parent`'s, so an untracked file can't be in it."""
    with tempfile.TemporaryDirectory() as scratch:
        env = {**os.environ, "GIT_INDEX_FILE": str(Path(scratch) / "index")}
        git(cwd, "read-tree", parent, env=env)
        blob = git(cwd, "hash-object", "-w", "--stdin", input_text=json.dumps(request, indent=2) + "\n")
        git(cwd, "update-index", "--add", "--cacheinfo", f"100644,{blob},{REQUEST_PATH}", env=env)
        tree = git(cwd, "write-tree", env=env)
    versions = shared_list.commits(request) - {parent}
    for version in versions:
        check_version(cwd, version, already_published=already_published)
    return git(cwd, "commit-tree", tree, *(word for each in (parent, *sorted(versions)) for word in ("-p", each)), "-m", message)


def check_version(cwd, commit, *, already_published=()):
    """Raises RemoteFailure unless `commit`, which a part of a list names, is here and may be published beside the run's own. No job uses
    its .github, but a push's own check of the workflow files sees those of its last commit only. One that GitHub's main or a ref in
    `already_published` (such as TestBuild's tip for a letter, TL109) already holds is not checked again: the push publishes nothing of it."""
    git(cwd, "rev-parse", "--verify", f"{commit}^{{commit}}")
    if any(call(["git", "merge-base", "--is-ancestor", commit, ref], cwd=cwd).returncode == 0 for ref in (MAIN_REF, *already_published)):
        return
    check_public_tree(cwd, commit)
    check_workflows(cwd, commit)


def nul_split(text):
    """The non-empty NUL-separated parts of `text`."""
    return [part for part in text.split("\0") if part]


def is_private(path):
    """Whether `path` is, or is inside, a folder the user keeps private."""
    return any(path == prefix.rstrip("/") or path.startswith(prefix) for prefix in PRIVATE_PREFIXES)


def tree_paths(cwd, commit):
    """Every path in `commit`'s tree, exactly as git has it: NUL-separated, so a name with a quote, a
    newline, or a non-ASCII letter is not wrapped in quotes and escapes."""
    result = call(["git", "ls-tree", "-r", "-z", "--name-only", commit], cwd=cwd)
    if result.returncode != 0:
        raise RemoteFailure(f"git ls-tree failed: {(result.stderr or result.stdout).strip()[:300]}")
    return nul_split(result.stdout)


def pushed_paths(cwd, commit):
    """The path of every object the push would send: all that `commit` reaches and no ref of origin does, so the
    commits behind the tip count, and a private file committed and later removed is still found. With
    `-z`, git prints each object's id, then `path=<path>` for those that have one."""
    result = call(["git", "rev-list", "--objects", "-z", commit, "--not", "--remotes=origin"], cwd=cwd)
    if result.returncode != 0:
        raise RemoteFailure(f"git rev-list failed: {(result.stderr or result.stdout).strip()[:300]}")
    return [part[len("path="):] for part in nul_split(result.stdout) if part.startswith("path=")]


def check_public_tree(cwd, commit):
    """Raises RemoteFailure when anything the push would publish is in a private folder: a path of the tip's tree,
    or of any object in the history behind it that origin does not have. The repository is public."""
    for paths in (tree_paths(cwd, commit), pushed_paths(cwd, commit)):
        private = [path for path in paths if is_private(path)]
        if private:
            raise RemoteFailure(f"refusing to push {commit[:8]}: it would publish private paths, such as {private[0]!r}")


def workflow_listing(cwd, ref):
    """The set of `mode type blob<TAB>path` entries under the guarded folders (.github/workflows and .github/actions)
    in `ref`'s tree, or None when `ref` is not a commit here."""
    if call(["git", "rev-parse", "--verify", "--quiet", f"{ref}^{{commit}}"], cwd=cwd).returncode != 0:
        return None
    result = call(["git", "ls-tree", "-r", "-z", ref, "--", *GUARDED_FOLDERS], cwd=cwd)
    if result.returncode != 0:
        raise RemoteFailure(f"git ls-tree failed: {(result.stderr or result.stdout).strip()[:300]}")
    return set(nul_split(result.stdout))


def check_workflows(cwd, commit, *, also_allowed=()):
    """Raises RemoteFailure when `commit`'s .github/workflows or .github/actions differ from origin's main, but only once
    origin's main holds .github/workflows/test-build.yml. GitHub runs the workflow files (and the local actions they use)
    of the pushed tree, so a branch that widened `permissions:` or added a step would run it on the public repository;
    once the guard is on, only a change that is already on origin's main may run. For a [skip ci] letter (TL109),
    `also_allowed` names the tip it stands on so its unchanged workflow files still pass after main moves on."""
    main = workflow_listing(cwd, MAIN_REF)
    if main is None or not any(entry.endswith("\t" + WORKFLOW_FILE) for entry in main):
        return
    ours = workflow_listing(cwd, commit)
    allowed = [main, *(listing for ref in also_allowed if (listing := workflow_listing(cwd, ref)) is not None)]
    if ours not in allowed:
        changed = sorted({entry.split("\t", 1)[1] for entry in ours ^ main})
        raise RemoteFailure(f"refusing to push {commit[:8]}: its {' and '.join(GUARDED_FOLDERS)} differ from "
                            f"{MAIN_REF}'s in {', '.join(changed)}; only workflow changes already on main may run")


def check_remote(cwd):
    """Raises RemoteFailure when the push would go to something other than this repository: while PUSH_REMOTE is
    the name "origin", its push URL must be one of ORIGIN_URLS."""
    if PUSH_REMOTE != "origin":
        return
    result = call(["git", "remote", "get-url", "--push", "origin"], cwd=cwd)
    url = result.stdout.strip()
    if result.returncode != 0 or url not in ORIGIN_URLS:
        raise RemoteFailure(f"refusing to push: origin's push URL is {url or 'unknown'}, not {ORIGIN_URLS[0]}")


def check_push(cwd, commit, *, also_allowed=()):
    """Raises RemoteFailure when `commit` may not be pushed to TestBuild from here."""
    check_public_tree(cwd, commit)
    if also_allowed:
        check_workflows(cwd, commit, also_allowed=also_allowed)
    else:
        check_workflows(cwd, commit)
    check_remote(cwd)


def _branch_runs(fields):
    """The latest runs of this workflow on TestBuild, asking GitHub for `fields`."""
    runs = gh_json("run", "list", "-R", REPO, "--branch", BRANCH, "--json", fields, "--limit", "10")
    return [run for run in runs if run.get("workflowName") == WORKFLOW_NAME]


def active_runs():
    """The runs of the workflow on TestBuild that have not completed (queued, waiting, or in progress), as
    {"databaseId", "status", "url"} dictionaries; empty when TestBuild is idle. A push cancels the run before it
    (the workflow's concurrency group), so these are the runs a push now would cut off."""
    return [run for run in _branch_runs("databaseId,status,url,workflowName") if run.get("status") != "completed"]


def wait_until_idle(limit_minutes=IDLE_WAIT_MINUTES, progress=None):
    """Waits until no run is queued or going on TestBuild, so that a push after it cuts off nobody's run. Asks
    every IDLE_POLL_SECONDS; past `limit_minutes` it raises RemoteFailure that names the run still going, and the
    caller pushes nothing. `progress`, when given, is told which run it is waiting for, and again whenever that
    blocker changes (TL81)."""
    started = CLOCK()
    told = None
    while True:
        busy = active_runs()
        if not busy:
            return
        if progress:
            message = f"waiting for {busy[0].get('url')} to end before pushing"
            if message != told:
                progress(message)
                told = message
        if CLOCK() - started > limit_minutes * 60:
            raise RemoteFailure(f"not pushed: {busy[0].get('url')} was still {busy[0].get('status')} on {BRANCH} "
                                f"after {limit_minutes} minutes, and a push would cancel it")
        SLEEP(IDLE_POLL_SECONDS)


def push_lock_path(cwd):
    """The lock file's path: in the git common folder of the repository at `cwd`, which every worktree of the repository
    shares (`git rev-parse --git-common-dir` is relative to `cwd` in the main checkout, absolute in a worktree)."""
    common = Path(git(cwd, "rev-parse", "--git-common-dir"))
    return (common if common.is_absolute() else Path(cwd) / common) / PUSH_LOCK_NAME


def _push_ticket(lock, commit, deadline, description=None):
    """Join the line shared by all worktrees of the caller's repository."""
    # Direct callers of push() may have only a commit, unlike run_remotely().
    name = description or f"process {os.getpid()}" + (f" pushing {commit[:8]}" if commit else "")
    return lock_tickets.ticket(lock.with_name(lock.name + "-line"), name, deadline)


def _push_ahead(ticket):
    """Name the oldest live sender ahead of this one, if any."""
    ahead = lock_tickets.line(ticket.parent, CLOCK(), before=ticket)
    return next((record["name"] for _, record in ahead), None)


def _take_turn(handle, ticket, deadline):
    """Takes the push lock (the flock on `handle`) for the sender at the head of the line; True when taken.

    A sender frozen past its deadline (stopped, say), wherever it was in its wait, may find on waking that a sender
    behind it dropped its ticket and had the turn: then it lets the lock go again, and its wait ends (the deadline has
    passed). Only such a sender drops a ticket, so one gone before the deadline (removed by hand) costs nothing."""
    try:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        return False  # A sender without a ticket still holds the lock.
    if ticket.exists() or CLOCK() <= deadline:
        return True
    fcntl.flock(handle, fcntl.LOCK_UN)
    return False


@contextlib.contextmanager
def push_lock(cwd, limit_seconds, progress=None, commit=None, description=None):
    """Holds the push lock (an exclusive `flock` on push_lock_path) for the `with` block; waiting senders take it in
    the order they came (TL63).

    Each sender takes a numbered ticket (_push_ticket) and tries the flock only while no live older ticket remains
    (_push_ahead). The flock alone decides who pushes: a sender running a copy of this script from before the tickets
    takes none and polls the flock directly, so even the head of the line must take it. The ticket stays through the
    whole push, so later senders can name the holder. A waiter looks again every LOCK_POLL_SECONDS and raises
    RemoteFailure after `limit_seconds`; `progress`, when given, is told what it waits for, and again whenever that
    blocker changes (TL81). A waiter past its deadline no longer counts, even if its process is frozen, and one whose ticket was
    dropped so never takes its turn back (_take_turn). Expiring a ticket never releases the exclusive push lock. Both
    locks go when the block ends, including on interruption or failure.
    A process that ends any other way loses both locks with it, and the next sender removes the ticket it left."""
    lock = push_lock_path(cwd)
    deadline = CLOCK() + limit_seconds
    with _push_ticket(lock, commit, deadline, description) as ticket, lock.open("a") as handle:
        told = None
        while True:
            ahead = _push_ahead(ticket)
            if ahead is None and _take_turn(handle, ticket, deadline):
                # The first directory listing could have raced the previous sender's
                # handoff to its watcher. Check again under the flock before going.
                ahead = _push_ahead(ticket)
                if ahead is None:
                    break
                fcntl.flock(handle, fcntl.LOCK_UN)
            if progress:
                if ahead:
                    message = f"waiting behind {ahead} before pushing to {BRANCH}"
                else:
                    message = "waiting for another push from this Mac to be seen by GitHub before pushing"
                if message != told:
                    progress(message)
                    told = message
            # Give up only after a look that found the way still blocked, as main's loop did: the last pause ends at the
            # limit, and the look after it still takes a lock let go during that pause.
            remaining = deadline - CLOCK()
            if remaining <= 0:
                raise RemoteFailure(f"not pushed: another push from this Mac held the push lock or was ahead in line "
                                    f"for {limit_seconds // 60} minutes")
            SLEEP(min(LOCK_POLL_SECONDS, remaining))
        try:
            yield ticket
        finally:
            fcntl.flock(handle, fcntl.LOCK_UN)


def wait_for_registration(commit, progress=None):
    """Waits, up to REGISTER_SECONDS, until GitHub lists a run of this workflow on TestBuild for `commit`: the push has
    then started a run that a later push's idle check will see. Returns whether it did. It never raises: a `gh` that fails,
    or a run that does not show in time, is told plainly through `progress` and the caller goes on (the lock is let go)."""
    started = CLOCK()
    while True:
        try:
            runs = gh_json("run", "list", "-R", REPO, "--branch", BRANCH, "--commit", commit,
                           "--json", "databaseId,headSha,workflowName", "--limit", "10")
        except RemoteFailure as failure:
            if progress:
                progress(f"could not ask GitHub whether {commit[:8]} started a run ({failure}); the push lock is let go")
            return False
        if any(run.get("headSha") == commit and run.get("workflowName") == WORKFLOW_NAME for run in runs):
            return True
        if CLOCK() - started > REGISTER_SECONDS:
            if progress:
                progress(f"GitHub showed no run of {commit[:8]} in {REGISTER_SECONDS} seconds; the push lock is let go, "
                         f"so another push may cancel it")
            return False
        SLEEP(REGISTER_POLL_SECONDS)


def push(cwd, commit, idle_minutes=IDLE_WAIT_MINUTES, progress=None, description=None):
    """Pushes `commit` to the branch TestBuild with --force, and to nothing else, in its turn in the line and once no other
    run is on it (_send); returns the clock's reading as the push began, which a caller measures its run from. The turn
    ends once GitHub shows the run of this push: a sender that also watches its run keeps its place until the run's last
    attempt has ended (run_remotely)."""
    with _send(cwd, commit, idle_minutes, progress, description) as (began, _):
        return began


def _attempt_seconds(limit_minutes):
    """Budget for asking GitHub to start an attempt and watching through its last poll, including retries."""
    call_seconds = GH_ATTEMPTS * CALL_SECONDS + (GH_ATTEMPTS - 1) * GH_RETRY_SECONDS
    return limit_minutes * 60 + POLL_SECONDS + 2 * call_seconds


def _watch_seconds(limit_minutes):
    """The longest a sender keeps its place in line after its push (_send): GitHub's start of its run, then two attempts,
    the first and one re-run of lost jobs (rerun_lost_jobs), each watched to its limit (_attempt_seconds)."""
    return RUN_APPEARS_SECONDS + 2 * _attempt_seconds(limit_minutes)


def _can_rerun(state, reruns=RERUNS):
    """Whether a run that ended in `state` may be re-run, when it may be `reruns` times in all. Never restart a cancelled run over the
    push that replaced it, even if it also lost a job."""
    return (state.get("conclusion") not in ("success", "cancelled")
            and state.get("attempt", FIRST_ATTEMPT) < FIRST_ATTEMPT + reruns)


@contextlib.contextmanager
def _send(cwd, commit, idle_minutes, progress, description, limit_minutes=None, recorded=None):
    """Takes this sender's turn in TestBuild's line (push_lock) and, unless `recorded` is an earlier send's run to collect,
    pushes `commit` in it; yields (the clock's reading as the push began, or as the turn began for a collection; the end of
    the watch's place in line, or None without `limit_minutes`).

    The checks come first, so a push that would be refused anyway never waits. The refspec is built here, from the
    constant, and from no caller's text; --no-follow-tags keeps a user's push.followTags from sending tags too. The
    exclusive flock is held from before the idle check until GitHub shows the run of this push (wait_for_registration),
    so that no other push from this Mac (of any worktree) can check for an idle branch in the gap between this push and
    its run being listed, find it idle, and cancel this run (November 11, 2026: run 43000459553).

    With `limit_minutes` (run_remotely), the sender keeps its place, without the flock, until the `with` block ends: a
    ticket at the same place (lock_tickets.ticket's `position`), published before the flock and the push's ticket go,
    with a deadline of its own that covers GitHub's start of the run and two attempts (_watch_seconds). Between a failed
    attempt and the re-run of its lost jobs GitHub lists no unfinished run, and a sender behind that found TestBuild idle
    there cancelled the re-run (TL85, December 18, 2026). The deadline keeps a watcher frozen in that gap from holding the
    line for ever, and a long wait to push costs none of the run's own time. A collected run that has ended and can need
    no re-run takes no turn."""
    if recorded and recorded.get("status") == "completed" and not _can_rerun(recorded):
        # Collecting a finished result that cannot need another attempt takes no turn.
        yield CLOCK(), None
        return
    if not recorded:
        # A refused push should never wait. A recorded run needs no new push.
        check_push(cwd, commit)
    # A sender waits in line for the whole turn of the one ahead: that one's wait for an idle branch, its push and
    # registration, and its watch through a re-run (_watch_seconds, at the longest limit of any caller). Before TL85 the
    # watch was waited for after the turn, in wait_until_idle on a limit of its own; without it here, a sender behind a
    # run whose lost job was re-run (gate B's first attempt took 111 minutes), or behind two consecutive runs,
    # gave up while the line was held as it should be. The limit is also this sender's ticket's deadline (push_lock).
    wait = idle_minutes * 60 + REGISTER_SECONDS + 60 + _watch_seconds(LIST_RUN_LIMIT_MINUTES)
    with contextlib.ExitStack() as watching:
        with push_lock(cwd, wait, progress, commit, description) as ticket:
            if recorded:
                # A collection's minutes count from its turn; no push is made.
                began = CLOCK()
            else:
                wait_until_idle(idle_minutes, progress)
                # A push's minutes count from the push itself, not from the wait for the run in front of it.
                began = CLOCK()
                # Only this branch, without any tags even if push.followTags is set.
                result = call(["git", "push", "--force", "--no-follow-tags", PUSH_REMOTE,
                               f"{commit}:refs/heads/{BRANCH}"], cwd=cwd)
                if result.returncode != 0:
                    raise RemoteFailure(f"git push to {BRANCH} failed: {(result.stderr or result.stdout).strip()[:300]}")
                wait_for_registration(commit, progress)
            deadline = None
            if limit_minutes is not None:
                # The place passes to the watch while the flock is still held, and a sender of this copy looks at the line
                # again once it holds the flock (push_lock), so it never finds the line empty between the two. (A copy from
                # before TL85 does not look again: one whose look began before this ticket and opened the push's ticket
                # after it went could still go; it would push only in a re-run's gap.) The deadline the push's ticket had,
                # this sender's wait to push, ends here.
                deadline = CLOCK() + _watch_seconds(limit_minutes)
                watching.enter_context(lock_tickets.ticket(ticket.parent, description or commit, deadline, position=ticket))
        yield began, deadline


def download_seconds(size):
    """A connection allowance plus the transfer time for `size` bytes, rounded up to the next second."""
    return CONNECT_SECONDS + (size + DOWNLOAD_BYTES_PER_SECOND - 1) // DOWNLOAD_BYTES_PER_SECOND


def _binary_call(command, byte_count):
    """Keep binary output out of the text decoder. A server that ignores Range must not put the whole ZIP in memory."""
    with tempfile.TemporaryFile() as output:
        result = call(command, timeout=download_seconds(byte_count), stdout=output)
        if result.returncode == 0:
            received = output.tell()
            if received != byte_count:
                raise RemoteFailure(f"asked for {byte_count} bytes, received {received}")
            output.seek(0)
            result.stdout = output.read()
        return result


def gh_call(args, final=lambda result: False, *, retry=True, byte_count=None, on_failure=None):
    """Runs `gh` with `args`; returns the finished process of the first call that succeeded or that `final` says no retry
    will change. A call that fails is tried again up to GH_ATTEMPTS times in all, GH_RETRY_SECONDS apart, since a
    connection to api.github.com drops now and then (it ended a wait for a pushed run on November 10, 2026, which was
    going well), and so does one that hangs or cannot start (call() raises RemoteFailure for it): only the last failure
    counts, as the last process, or as the RemoteFailure raised when the last call itself failed.
    With `byte_count` expect that many binary bytes. Without `retry` the next poll takes the place of another try.
    A caller that needs to show the wait can take each failed attempt's number and reason in `on_failure`."""
    attempts = GH_ATTEMPTS if retry else 1
    for attempt in range(1, attempts + 1):
        try:
            result = call([GH, *args]) if byte_count is None else _binary_call([GH, *args], byte_count)
        except RemoteFailure as error:
            if on_failure:
                on_failure(attempt, str(error))
            if attempt == attempts:
                raise
        else:
            if result.returncode == 0 or final(result):
                return result
            if on_failure:
                on_failure(attempt, result.stderr.strip()[:300])
            if attempt == attempts:
                return result
        SLEEP(GH_RETRY_SECONDS)


def gh_json(*args):
    """Runs `gh` with `args` (see gh_call for its tries) and returns its output parsed as JSON; a failure to run, or an
    answer that is not JSON, is a RemoteFailure."""
    result = gh_call(args)
    if result.returncode != 0:
        raise RemoteFailure(f"gh {args[0]} {args[1]} failed: {(result.stderr or result.stdout).strip()[:300]}")
    try:
        return json.loads(result.stdout)
    except ValueError:
        raise RemoteFailure(f"gh {args[0]} {args[1]} printed something other than JSON: {result.stdout[:200]!r}")


def find_run(sha):
    """The run of the workflow that `sha`'s push started: its id, url, and
    status. Waits up to RUN_APPEARS_SECONDS for GitHub to start it."""
    started = CLOCK()
    while True:
        runs = gh_json("run", "list", "-R", REPO, "--branch", BRANCH, "--commit", sha,
                       "--json", "databaseId,status,conclusion,headSha,url,workflowName", "--limit", "10")
        # The newest run of this exact commit by this workflow (a rerun has the same SHA).
        ours = [run for run in runs if run.get("headSha") == sha and run.get("workflowName") == WORKFLOW_NAME]
        if ours:
            return max(ours, key=lambda run: run["databaseId"])
        if CLOCK() - started > RUN_APPEARS_SECONDS:
            raise RemoteFailure(f"GitHub started no run for {sha[:8]} in {RUN_APPEARS_SECONDS // 60} minutes; "
                                f"is the workflow on TestBuild, and are Actions on?")
        SLEEP(min(POLL_SECONDS, 10))


def cancelling_push(run_id):
    """Find the first newer TestBuild push that overlapped this cancelled attempt.

    The workflow cancels its predecessor on a push. GitHub also allows manual cancellation,
    so require a matching workflow and overlapping times before naming another run. The
    timestamps from the same listing are UTC. A failed lookup must not hide the cancellation.
    """
    try:
        runs = _branch_runs("databaseId,url,workflowName,event,startedAt,createdAt,updatedAt")
    except RemoteFailure:
        return None
    ours = next((run for run in runs if run.get("databaseId") == run_id), None)
    if not ours or not ours.get("updatedAt"):
        return None
    start = ours.get("startedAt") or ours.get("createdAt")
    if not start:
        return None
    pushes = (run for run in runs if run.get("event") == "push"
              and run.get("databaseId", 0) > run_id and start <= run.get("createdAt", "") <= ours["updatedAt"])
    return min(pushes, key=lambda run: (run["createdAt"], run["databaseId"]), default={}).get("url")


def cancelled_message(result):
    """The reason line when `result` was cancelled and an overlapping push may have cancelled it, or None (TL86).

    Says "possibly" because GitHub's 1-second timestamps cannot distinguish a push that triggered the cancellation
    from one that arrived in the same second as a re-run's start or during a manual cancellation still tearing down."""
    if result.get("cancelled_by"):
        return (f"run {result['url']} was possibly cancelled by a newer push to {BRANCH} "
                f"after {result['minutes']} minutes (new run {result['cancelled_by']})")
    return None


def wait_for_run(run, limit_minutes=RUN_LIMIT_MINUTES, progress=None, attempt=1, meanwhile=None):
    """Waits for `run` (as find_run returns it) to complete; returns its final state: {"status", "conclusion", "url",
    "attempt"}, plus "lost_minutes" (how long, in all, GitHub could not be asked) when any poll was missed. `attempt` is the
    attempt of the run to wait for: a re-run run shows its first attempt's completed state for a moment, which is not the end.

    A poll that fails (gh_json has already tried it GH_ATTEMPTS times) is a missed poll, not the end: the run goes on, on
    GitHub, whatever the Mac can see (the lid closed on battery cut the connection for 35 and 90 minutes on November 17,
    2026, and a passed run's results were never collected). So the wait goes on until `limit_minutes` on CLOCK, which
    does not count the Mac's sleep, and `progress` (when given) is told when the connection is lost and when it is back,
    with how long it was out. Past the limit is a RemoteFailure, which says so when the connection was still lost.

    `meanwhile`, when given, is called after each poll that found the run still going."""
    started = CLOCK()
    state = run
    lost_since = None
    lost_seconds = 0.0
    last_failure = ""
    while state.get("status") != "completed" or state.get("attempt", attempt) < attempt:
        if CLOCK() - started > limit_minutes * 60:
            still_lost = (f"; GitHub could not be asked for the last {(CLOCK() - lost_since) / 60:.0f} minutes "
                          f"({last_failure})") if lost_since is not None else ""
            raise RemoteFailure(f"run {run['url']} had not ended after {limit_minutes} minutes{still_lost}")
        SLEEP(POLL_SECONDS)
        # Read before the poll, which itself takes GH_ATTEMPTS tries and their pauses: a connection lost during it was
        # lost from its start.
        polled = CLOCK()
        try:
            state = gh_json("run", "view", str(run["databaseId"]), "-R", REPO, "--json", "status,conclusion,url,attempt")
        except RemoteFailure as failure:
            # A missed poll: the last known state stands, and the watch goes on.
            last_failure = str(failure)
            if lost_since is None:
                lost_since = polled
                if progress:
                    progress(f"lost GitHub while watching {run['url']} ({last_failure}); still watching")
            continue
        if lost_since is not None:
            lost_seconds += CLOCK() - lost_since
            lost_since = None
            if progress:
                progress(f"GitHub is back; it could not be asked for {lost_seconds / 60:.0f} minutes in all")
        state.setdefault("url", run["url"])
        if meanwhile and state.get("status") != "completed":
            meanwhile()
    if lost_seconds:
        state["lost_minutes"] = round(lost_seconds / 60, 1)
    return state


def is_lost_job(job, annotations, run_conclusion):
    """Whether `job` (a job of `gh api .../runs/ID/jobs`) never had a runner: its annotations (`annotations`, the messages of
    `gh api .../check-runs/ID/annotations`) say no runner acquired it (LOST_RUNNER_WORDS), or it was cancelled before its
    first step (no steps at all) in a run that was not itself cancelled (a newer push cancels the queued jobs of a run, which
    have no steps either). A job that began its steps and failed, or was cancelled in the middle of them (the sender's own
    limit), is not lost."""
    if any(words in message.lower() for message in annotations for words in LOST_RUNNER_WORDS):
        return True
    return job.get("conclusion") == "cancelled" and not job.get("steps") and run_conclusion != "cancelled"


def jobs_of(run_id):
    """The jobs of the run's latest attempt, as `gh api` shows them."""
    return gh_json("api", f"repos/{REPO}/actions/runs/{run_id}/jobs?per_page=100").get("jobs", [])


def failed_jobs(run_id, run_conclusion):
    """({the names of the jobs of the run's latest attempt that never had a runner}, [the names of the other jobs that
    ended without success]): the jobs are read with `gh api` (see is_lost_job). A job's annotations that cannot be read
    count as none (the job is then lost only by having no steps)."""
    lost, others = [], []
    for job in jobs_of(run_id):
        if job.get("status") != "completed" or job.get("conclusion") in (None, "success", "skipped", "neutral"):
            continue
        try:
            notes = gh_json("api", f"repos/{REPO}/check-runs/{job['id']}/annotations")
            messages = [str(note.get("message", "")) for note in notes if isinstance(note, dict)]
        except RemoteFailure:
            messages = []
        (lost if is_lost_job(job, messages, run_conclusion) else others).append(job.get("name", str(job.get("id"))))
    return lost, others


def rerun_supported(cwd, commit):
    """Whether the workflow of the pushed `commit` can take a re-run: its join job's "Upload the results" step says
    `overwrite: true`. A re-run runs the join again, which uploads the artifact of the same name the first attempt's join
    uploaded, and without `overwrite` that upload fails and the results of the first attempt (a lost job reported as nothing)
    would be downloaded as the new ones."""
    shown = call(["git", "show", f"{commit}:.github/workflows/tests.yml"], cwd=cwd)
    if shown.returncode != 0 or RERUN_UPLOAD_STEP not in shown.stdout:
        return False
    step = shown.stdout[shown.stdout.index(RERUN_UPLOAD_STEP):]
    return "overwrite: true" in step.split("\n      - name:")[0]


def is_join_job(name):
    """Whether the job named `name` ("tests / join the results", as `gh api` names it) is the workflow's join."""
    return name.rsplit(" / ", 1)[-1] == JOIN_JOB_NAME


def _lost_and_failed(run, state):
    """({the jobs of the run's latest attempt that never had a runner}, {those that began and failed}), without the join, which fails
    whenever a job it joins does. A run that passed or that a newer push cancelled has neither, and GitHub isn't asked."""
    if state.get("conclusion") in ("success", "cancelled"):
        return [], []
    lost, others = failed_jobs(run["databaseId"], state.get("conclusion"))
    return lost, [name for name in others if not is_join_job(name)]


def rerun_lost_jobs(cwd, commit, run, state, limit_minutes, progress, deadline=None, reruns=RERUNS):
    """After a run ended, re-runs it if a job never had a runner and every other job that did not succeed is the join: once, or for a
    sender that allows more until every job had one, `reruns` times at most. Returns (the state to judge, a note or None): the note is
    {"lost": [job names], "lost_again": [job names]} for the sender's summary when the run was re-run ("lost" from its first attempt,
    "lost_again" from its last), and the state is then the new attempt's, waited for; a re-run GitHub refused
    adds "refused", and a run not re-run because a job began and failed has "failed": [those jobs].

    Only a job that no runner took triggers it (is_lost_job), only in the run's first `reruns` attempts, only for a run whose
    workflow can take it (rerun_supported) and that did not succeed. It runs `gh run rerun ID --failed`, which re-runs every
    failed job and the jobs after them (a single job's re-run cannot be asked for again while the run goes on). So a run in
    which a job began and failed is never re-run: the failed job would run again, and a pass on its second try would hide
    its first failure (TL39: in the December 1, 2026 merge suite, run 46696909334, one iPhone job hung a test while four
    others never had a runner, and the re-run took the hung job along and reported the suite green). That run is judged as
    it is, its lost jobs' tests not run. The join is left out of that count, since it fails whenever a job it joins does.
    The jobs that passed keep their results (their artifacts belong to the run, which is where the join looks).

    `deadline`, when given, is when the caller's place in the line to push ends (_send): a re-run that could outlast it is
    not started. For the first that is a RemoteFailure; after an earlier re-run, what came so far is the result."""
    if not _can_rerun(state, reruns):
        return state, None
    lost, failed = _lost_and_failed(run, state)
    if not lost or not rerun_supported(cwd, commit):
        return state, None
    note = {"lost": lost}
    while lost and _can_rerun(state, reruns):
        attempt = state.get("attempt", FIRST_ATTEMPT)
        if failed:
            progress(f"{len(lost)} job(s) never had a runner ({'; '.join(lost)}), and {len(failed)} began and failed "
                     f"({'; '.join(failed)}): not re-run, since a re-run would run the failed ones again and could hide their "
                     f"failure")
            return state, {**note, "failed": failed}
        # The watcher's place in line lasts until `deadline` (_send). With less of it left than a whole attempt takes (its
        # process was frozen after the first attempt ended, say), a re-run could outlast that place: a sender behind may push
        # once it lapses, and then one of the two runs would cancel the other. So none is started, and none is announced.
        if deadline is not None and CLOCK() + _attempt_seconds(limit_minutes) > deadline:
            unsafe = (f"run {run['url']} lost {len(lost)} job(s) to the runner pool and was not re-run: its place "
                      f"in the line to push to {BRANCH} ends before a re-run could")
            if attempt == FIRST_ATTEMPT:
                raise RemoteFailure(unsafe)
            progress(unsafe)
            return state, note
        times = "once" if reruns == 1 else f"(re-run {attempt} of {reruns} at most)"
        progress(f"{len(lost)} job(s) never had a runner ({'; '.join(lost)}); re-running them {times}")
        result = gh_call(["run", "rerun", str(run["databaseId"]), "-R", REPO, "--failed"])
        if result.returncode != 0:
            said = (result.stderr or result.stdout).strip()[:200]
            progress(f"the re-run was refused: {said}")
            return state, {"lost_again": [], **note, "refused": said}
        state = wait_for_run({"databaseId": run["databaseId"], "url": run["url"], "status": "queued"}, limit_minutes, progress,
                             attempt=attempt + 1)
        # An answer without its attempt's number must not count as the first one's again.
        state.setdefault("attempt", attempt + 1)
        lost, failed = _lost_and_failed(run, state)
        note["lost_again"] = lost
    if failed:
        # Record jobs that began and failed on the last re-run without reusing "failed", which means not re-run.
        note["failed_after_rerun"] = failed
    return state, note


def has_no_artifact(result):
    """Whether the finished `gh run download` process says the run has no such artifact (NO_ARTIFACT_WORDS)."""
    said = (result.stderr or result.stdout).lower()
    return any(words in said for words in NO_ARTIFACT_WORDS)


def download(run_id, destination, artifacts=("-n", ARTIFACT)):
    """Downloads the run's results artifact, or what `artifacts` names, into the folder `destination`, made if need be. Returns True
    when it was there to download, and False when the run has none (NO_ARTIFACT_WORDS). Any other failure is a lost connection:
    it is tried again as gh_call does (a call that hangs counts as a failed try), and a download that
    still fails is a RemoteFailure (never a False, which would read as a run with no results)."""
    Path(destination).mkdir(parents=True, exist_ok=True)
    result = gh_call(["run", "download", str(run_id), "-R", REPO, *artifacts, "-D", str(destination)],
                     final=has_no_artifact)
    if result.returncode == 0:
        return True
    if has_no_artifact(result):
        return False
    raise RemoteFailure(f"gh run download failed: {(result.stderr or result.stdout).strip()[:300]}")


def artifacts_of(run_id):
    """The artifacts that the run has by now, as `gh api` shows them. GitHub shows one as soon as its upload has ended, while the run
    goes on."""
    artifacts, page = [], 1
    while True:
        found = gh_json("api", f"repos/{REPO}/actions/runs/{run_id}/artifacts?per_page=100&page={page}").get("artifacts", [])
        artifacts += found
        if len(found) < 100:
            return artifacts
        page += 1


def list_progress(text):
    """Print a shared list's progress with the time, at once, since the sender's log is read as it goes."""
    print(time.strftime("%H:%M"), text, flush=True)


def part_range(artifact_id, start, stop, *, retry_progress=list_progress):
    """The bytes [start, stop) of one part's ZIP. GitHub wants the last byte included in the range.
    With no retry reporter, try only once and let the collector report the failure at this poll."""
    def report(attempt, reason):
        """Show each failed try during the final collection and downloads on request."""
        retry_progress(f"artifact {artifact_id}, bytes {start} to {stop - 1}, attempt {attempt} of {GH_ATTEMPTS} failed: {reason}")

    retry = retry_progress is not None
    result = gh_call(["api", f"repos/{REPO}/actions/artifacts/{artifact_id}/zip", "-H", f"Range: bytes={start}-{stop - 1}"],
                     retry=retry, byte_count=stop - start, on_failure=report if retry else None)
    if result.returncode:
        raise RemoteFailure(f"could not read bytes {start} to {stop - 1}: {result.stderr.strip()[:300]}")
    return result.stdout


def _unpack_part(artifact, folder, *, retry_progress=list_progress, recordings=False):
    """Read the requested half of an artifact by its immutable id, even if another job used the same name."""
    if not isinstance(artifact, dict):
        raise RemoteFailure("invalid artifact reference")
    number, size = artifact.get("id"), artifact.get("size_in_bytes")
    if not all(type(value) is int and value > 0 for value in (number, size)):
        raise RemoteFailure("missing or invalid artifact id or size")
    fetch = functools.partial(part_range, number, retry_progress=retry_progress)
    return part_archive.unpack(folder, size, fetch, recordings=recordings)


def _part_logs(artifact, part, folder, *, retry_progress):
    """Stage the logs and verify the verdict before the folder can count as a finished part."""
    has_recording = _unpack_part(artifact, folder, retry_progress=retry_progress)
    verdict = folder / shared_list.PART_FILE
    if not verdict.is_file():
        raise ValueError(f"expected one {shared_list.PART_FILE} at the top of the ZIP")
    content = json.loads(verdict.read_text(encoding="utf-8"))
    if not (isinstance(content, dict) and content.get("name") == part
            and isinstance(content.get("verdict"), str) and content["verdict"].strip()):
        raise ValueError(f"no verdict for {part} in {shared_list.PART_FILE}")
    # A malformed history must not stop the progress report halfway through the remaining parts.
    try:
        shared_list.result_line(content)
    except TypeError as error:
        raise ValueError(f"invalid {shared_list.PART_FILE}: {error}") from error
    receipt = folder / RECORDING_FILE
    if receipt.exists():
        raise ValueError(f"the ZIP contains the sender's own {RECORDING_FILE}")
    if has_recording:
        receipt.write_text(json.dumps({key: artifact[key] for key in ("id", "size_in_bytes")}) + "\n", encoding="utf-8")


def recording(folder):
    """Bring just the .xcresult bundles of one collected part. Return their folder, including for older complete downloads."""
    folder = Path(folder)
    if not (folder / shared_list.PART_FILE).is_file():
        raise RemoteFailure(f"give the result folder that contains {shared_list.PART_FILE}")
    if any(folder.glob("*.xcresult")):
        return folder
    target = folder / "recording"
    if target.exists():
        if any(target.rglob("*.xcresult")):
            return target
        raise RemoteFailure(f"cannot put the recording in {target} because it is already in use")
    receipt = folder / RECORDING_FILE
    if not receipt.is_file():
        raise RemoteFailure("this result has no recording to download")
    artifact = json.loads(receipt.read_text(encoding="utf-8"))
    with tempfile.TemporaryDirectory(dir=folder) as scratch:
        ready = Path(scratch) / "recording"
        if not _unpack_part(artifact, ready, recordings=True):
            raise RemoteFailure("this artifact holds no recording")
        ready.rename(target)
    return target


def download_parts(run_id, destination, names, on_error=None, *, saved=(), before_publish=None, progress=list_progress):
    """Yields each new result folder as soon as it is whole. One failed download must not hold back the others (TL104).
    During a run, tell `on_error` at once and let the next poll try again. At the end raise after the other downloads, so the
    record of this run stays for the next send. Skip artifacts already `saved` in earlier folders. A helper working beside
    an older sender can check that it is still safe to publish each folder just before its rename."""
    failures = []
    destination = Path(destination)
    # An older add or status reads part.json anywhere below the list. Stage beside it until every log is whole.
    staging = destination.parent.parent if (destination.parent / LIST_FILE).is_file() else destination
    for each in artifacts_of(run_id):
        artifact = each.get("name") if isinstance(each, dict) else None
        try:
            if not isinstance(artifact, str) or not artifact or Path(artifact).name != artifact:
                raise ValueError("missing or invalid artifact name")
            part = shared_list.part_of(artifact)
            if part not in names or artifact in saved:
                continue
            folder = destination / part / artifact
            if folder.exists():
                continue
            folder.parent.mkdir(parents=True, exist_ok=True)
            with tempfile.TemporaryDirectory(dir=staging) as scratch:
                ready = Path(scratch) / artifact
                _part_logs(each, part, ready, retry_progress=progress if on_error is None else None)
                if before_publish:
                    before_publish(folder)
                if folder.exists():
                    # Another collector finished this artifact in the meantime.
                    continue
                ready.rename(folder)
        except (RemoteFailure, ValueError, OSError, RecursionError) as error:
            reason = f"{artifact or 'artifact'}: {error}"
            if on_error is None:
                failures.append(reason)
            else:
                on_error(reason)
            continue
        yield folder
    if failures:
        raise RemoteFailure("; ".join(failures))


def latest_run(folder):
    """The most recent run folder of a list, counting run-10 after run-9."""
    runs = (path for path in Path(folder).glob("run-*") if path.name[4:].isdigit() and path.is_dir())
    return max(runs, key=lambda path: int(path.name[4:]), default=None)


def collect_logs(destination, name, progress=list_progress):
    """Help a sender started before TL104 get past a large download. Never mail, send or write its pending record."""
    destination = Path(destination)
    request, pending = check_list_folder(destination)
    if name not in {part.name for part in shared_list.parts(request, most=None)}:
        raise RemoteFailure(f"the list has no part {name}")
    run = latest_run(destination)
    if not pending or not run:
        raise RemoteFailure("the list has no pending run")

    def between_downloads(target):
        """An older sender stages inside run-N and expects an empty destination when it renames its copy.
        Let its current attempt finish or time out before making our logs visible to its next poll."""
        deadline = CLOCK() + GH_ATTEMPTS * (CALL_SECONDS + GH_RETRY_SECONDS) + POLL_SECONDS
        waiting = False
        while any((temp / target.name).exists() for temp in run.glob("tmp*") if temp != target.parent) and has_sender(destination):
            if CLOCK() >= deadline:
                raise RemoteFailure(f"the sender is still downloading {name}")
            if not waiting:
                progress(f"Waiting for the sender's own download of {name} to finish.")
                waiting = True
            SLEEP(LOCK_POLL_SECONDS)
        if not target.exists():
            current = read_record(destination / PENDING_FILE)
            if not current or current["run_id"] != pending["run_id"] or latest_run(destination) != run:
                raise RemoteFailure("the sender has moved on to another run")

    for folder in download_parts(pending["run_id"], run, {name}, before_publish=between_downloads, progress=progress):
        progress(f"The logs of {name}: {folder}")
    content = shared_list.results(run / name).get(name)
    if not content:
        raise RemoteFailure(f"no results for {name} yet in this run")
    progress(shared_list.result_line(content))


def request_key(cwd, parent, request):
    """Match the entire request and the tree. A repeated merge can give the same tree a new commit id."""
    return {"tree": git(cwd, "rev-parse", f"{parent}^{{tree}}"), "request": dict(request)}


def read_record(path, *, strict=False):
    """Return the run, or None for a missing or cleared record.
    When checking a list, use strict so a write interrupted in an older sender cannot hide an outstanding result."""
    try:
        record = json.loads(Path(path).read_text(encoding="utf-8"))
        if record == {}:
            return None
        if not isinstance(record, dict) or not record.get("run_id"):
            raise ValueError("missing run id")
        return record
    except FileNotFoundError:
        return None
    except (OSError, ValueError, RecursionError) as error:
        if strict:
            raise RemoteFailure(f"cannot tell whether all results arrived. Could not read {Path(path).name} ({error})") from error
        return None


def _replace_text(path, text):
    """Publish a list or run record in one rename, on the same volume. A short write leaves the original intact."""
    path = Path(path)
    with tempfile.TemporaryDirectory(dir=path.parent) as scratch:
        new = Path(scratch) / path.name
        new.write_text(text, encoding="utf-8")
        new.replace(path)


def write_record(path, record):
    """Writes `record` (a dictionary, or None for no record) to the file `path`. A record is never deleted, only replaced
    by an empty one, so that nothing here removes a file. A file that cannot be written is left: the record is a help."""
    try:
        _replace_text(path, json.dumps(record or {}, indent=2) + "\n")
    except OSError:
        pass


def record_run(path, key, run, commit):
    """Leave enough to collect this run on the next send of the same tree if the connection drops."""
    write_record(path, {**key, "run_id": run["databaseId"], "url": run["url"], "commit": commit})


def recorded_run(path, key, progress=None):
    """Resume a matching run only if GitHub still has a usable run of the recorded commit.

    Keep its attempt number so a lost job cannot be retried twice. A missing run can be replaced,
    but a connection failure leaves the record in place for another try. Never limit collections
    of a shared list. A late failure can still replace a part's earlier pass.
    """
    record = read_record(path)
    if record is None or record.get("tree") != key["tree"] or record.get("request") != key["request"]:
        return None
    try:
        state = gh_json("run", "view", str(record["run_id"]), "-R", REPO, "--json", "status,conclusion,url,headSha,attempt")
    except RemoteFailure as failure:
        if any(words in str(failure).lower() for words in NO_SUCH_RUN_WORDS):
            return None
        raise
    if state.get("headSha") != record.get("commit") or state.get("conclusion") in UNFINISHED_RUNS:
        return None
    if progress:
        progress(f"collecting run {record['url']} of the same tree, which an earlier send left, instead of pushing again")
    return {"databaseId": record["run_id"], "url": state.get("url") or record["url"], "status": state.get("status"),
            "conclusion": state.get("conclusion"), "attempt": state.get("attempt", FIRST_ATTEMPT),
            "commit": record["commit"]}


def run_remotely(cwd, parent, request, destination, message, limit_minutes=None, progress=print, pending=None, reruns=RERUNS,
                 collect=None, *, resume_key=None):
    """Pushes `parent` plus `request` to TestBuild, waits for its run, and
    downloads the results into `destination`. Returns a dictionary with the
    pushed "commit", the run's "url", its "conclusion", the "minutes" from the
    push to the end, "downloaded" (whether the results artifact came), and
    "lost_minutes" when GitHub could not be asked for a while (see wait_for_run), and "collected": True
    when the run was an earlier send's, collected rather than pushed (see `pending`).
    "cancelled_by" names the run of a newer push when the cancellation can be traced to one (cancelling_push).
    A run that ends without results (cancelled, timed out, or broken before the
    tests) comes back with downloaded False, and the caller decides what that
    means; a step that could not finish raises RemoteFailure. The send keeps its place in
    TestBuild's line from its push until its run's last attempt has ended, re-run included (_send),
    and lets the next sender go before it downloads.

    `pending`, when given, is the path of the file that keeps the run of the last send until its results are in hand:
    the run is recorded once GitHub shows it, and the record is emptied once the results came (or the run has none). A
    send that finds a record of the same tree and request collects that run's results instead of pushing again
    (recorded_run); one that ends in a RemoteFailure leaves the record for the next. `limit_minutes` is the run's own
    limit (RUN_LIMIT_MINUTES, read when this is called, when not given). `reruns` is how often at most the run is re-run for
    jobs that no runner took, as long as its place in line lasts: a sender by hand asks for more when runners are scarce.
    `collect` stands in for the download of the run's one artifact. It takes the run, its commit and whether the run still
    goes on, after each poll and once at the end. A shared list's Collector chooses its folder once the previous run has
    been verified or ruled out. Its `resume_key` is the checked request for the pending run, which can differ from the
    parts that still need sending if that run is gone."""
    limit_minutes = RUN_LIMIT_MINUTES if limit_minutes is None else limit_minutes
    key = request_key(cwd, parent, request) if pending else None
    run = recorded_run(pending, resume_key or key, progress) if pending else None
    collected = run is not None
    if isinstance(collect, Collector):
        collect.prepare(collected)
    commit = run["commit"] if collected else commit_with_request(cwd, parent, request, message)
    # A recovered run can also lose a job and need a re-run. Keep the same protection
    # through the decision and the second attempt, then let others go before download.
    with _send(cwd, commit, IDLE_WAIT_MINUTES, progress, message, limit_minutes, recorded=run) as (started, deadline):
        if not collected:
            progress(f"pushed {commit[:8]} to {BRANCH}; waiting for its run")
            run = find_run(commit)
            if pending:
                record_run(pending, key, run, commit)
        progress(f"run {run['url']}")
        state = wait_for_run(run, limit_minutes, progress, FIRST_ATTEMPT, collect and functools.partial(collect, run, commit, True))
        state, rerun = rerun_lost_jobs(cwd, commit, run, state, limit_minutes, progress, deadline, reruns)
        cancelled_by = cancelling_push(run["databaseId"]) if state.get("conclusion") == "cancelled" else None
    downloaded = collect(run, commit, False) if collect else download(run["databaseId"], destination)
    if pending:
        # The run is over and its results are in hand, or it has none to collect: nothing is left to collect later.
        write_record(pending, None)
    # From the push to the results in hand, which is what the Mac waits for.
    minutes = round((CLOCK() - started) / 60, 1)
    result = {"commit": commit, "run_id": run["databaseId"], "url": state["url"],
              "conclusion": state.get("conclusion") or "unknown", "minutes": minutes, "downloaded": downloaded}
    if state.get("lost_minutes"):
        result["lost_minutes"] = state["lost_minutes"]
    if rerun:
        result["rerun"] = rerun
    if cancelled_by:
        result["cancelled_by"] = cancelled_by
    if collected:
        # The run was an earlier send's: its minutes count from this send's turn in the line (or its start, when it
        # needed none), not from a push.
        result["collected"] = True
    return result


# Where the test classes are declared that a request names under each key. The Mac's interface tests are a bundle of their own: it runs
# no other class, and nothing else runs its classes.
MAC_UI_SOURCES = [f"{runner_mac_ui.SCHEME}/*.swift"]
OTHER_TEST_SOURCES = ["*Tests/*.swift", f":(exclude){runner_mac_ui.SCHEME}/*"]
CLASS_SOURCES = {"classes": OTHER_TEST_SOURCES, "ios_ui_classes": OTHER_TEST_SOURCES, runner_mac_ui.REQUEST_KEY: MAC_UI_SOURCES}


def unknown_classes(cwd, commit, request):
    """The test classes that `request`, or a part of its list, names and that no test source of `commit`, or of the part's own version,
    has where such a name belongs (CLASS_SOURCES). A run with such a name would run nothing for it, or fail after its build, so a sender
    asks before it sends."""
    asked = [(commit, request), *((part.version or commit, part.request) for part in shared_list.parts(request, most=None))]
    names = sorted({(str(name).split("/")[0], key, version) for version, each in asked for key in CLASS_SOURCES for name in each.get(key, [])})
    return list(dict.fromkeys(name for name, key, version in names if call(
        ["git", "grep", "-qwF", f"class {name}", version, "--", *CLASS_SOURCES[key]], cwd=cwd).returncode != 0))


def had_a_mac(result):
    """Whether a job of the run that `result` (run_remotely's) is about had a machine: a run whose every job was given up by GitHub
    for want of one says nothing about its parts."""
    if result["conclusion"] == "success":
        return True
    return bool(failed_jobs(result["url"].rsplit("/", 1)[1], result["conclusion"])[1])


def read_list(destination):
    """What the folder `destination` says of the list it belongs to (request_key), with the parts that were added since."""
    return json.loads((Path(destination) / LIST_FILE).read_text(encoding="utf-8"))


def write_list(destination, content):
    """Replaces what the folder says of its list, in one step: the sender may read it at any moment."""
    _replace_text(Path(destination) / LIST_FILE, json.dumps(content, indent=1))


@contextlib.contextmanager
def sender_at_work(destination):
    """Makes the caller the one sender of the list in the folder `destination`, for the `with` block and however it ends: a second would
    have the same parts done again. RemoteFailure when there is one."""
    with (Path(destination) / SENDER_FILE).open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RemoteFailure(f"another sender is at work on {destination}")
        yield


def has_sender(destination):
    """Whether a sender is at work on the list in the folder `destination`."""
    try:
        with sender_at_work(destination):
            return False
    except RemoteFailure:
        return True


# Old briefs and reviews of translations: more than half of Scripts, and nothing that a script reads to judge a part.
UNREAD = ("Scripts/agents/briefs", "Scripts/l10n/reviews")


def export(cwd, source, names, folder):
    """Copies the files `names` of `source`, a commit or tree, into the empty `folder`, all but UNREAD's. They go from git to tar
    through a pipe, so that no archive lies beside them (TL140)."""
    # Git refuses to leave out a path that `source` doesn't have.
    left_out = [f":(exclude){path}" for path in UNREAD if call(["git", "cat-file", "-e", f"{source}:{path}"], cwd=cwd).returncode == 0]
    copied = call(["bash", "-o", "pipefail", "-c", 'git archive --format=tar "${@:2}" | tar -xf - -C "$1"', "export", str(folder),
                   source, "--", *names, *left_out], cwd=cwd)
    if copied.returncode:
        raise RemoteFailure(f"the files of {source[:9]} can't be copied: {copied.stderr.strip()[:300]}")


def check_bench(cwd, source, listed):
    """Refuses VoiceOver parts among `listed` that the bench they are done with wouldn't take: that of their own version, or else of
    `source`, a commit or tree. The plan would refuse the whole list for one of the latter, and a Mac would find out about one of the
    former. Each version's own scripts judge its parts, as for the classes a part runs (dealt)."""
    # Without a bench: a part that asks for one under another kind.
    shared_list.check_voiceover([part for part in listed if part.kind != "voiceover"])
    by_version = {}
    for part in listed:
        if part.kind == "voiceover":
            entry = {"name": part.name, "kind": part.kind, "request": part.request, "slice": list(part.slice)}
            by_version.setdefault(part.version or source, []).append(entry)
    for version, entries in by_version.items():
        if not git(cwd, "ls-tree", "--name-only", version, "--", "Scripts/agents/shared_list.py"):
            raise RemoteFailure(f"{entries[0]['name']}: this commit has no VoiceOver bench ({version[:9]})")
        with tempfile.TemporaryDirectory() as folder:
            export(cwd, version, ["Scripts"], folder)
            said = call([sys.executable, "-I", "-B", "-c", BENCH_CHECK, f"{folder}/Scripts/agents"], input_text=json.dumps(entries))
        if said.returncode:
            why = (said.stdout if said.returncode == BENCH_REFUSED else said.stderr).strip().splitlines()[-1:]
            raise RemoteFailure(f"the VoiceOver parts of {version[:9]} were refused: {' '.join(why)[:300]}")


def dealt(cwd, source, asked):
    """Which test classes the parts `asked` would run with the files of `source`, a commit or tree, by its own scripts: {name: [classes]},
    a sentence in place of the classes, or a dict for an iPhone time-limit refusal or warning (dealt_classes.py). They read a copy of the
    files, so that `cwd` can have others."""
    with tempfile.TemporaryDirectory() as folder:
        files = [name for name in git(cwd, "ls-tree", "--name-only", source).splitlines()
                 if name in ("Scripts", "project.yml") or name.endswith("Tests")]
        export(cwd, source, files, folder)
        parts = {part.name: [part.kind, part.request, *part.slice] for part in asked}
        said = call([sys.executable, "-I", "-B", str(Path(__file__).resolve().parent / "dealt_classes.py"), folder, "--check-limits"],
                    input_text=json.dumps(parts))
    if said.returncode:
        why = said.stderr.strip().splitlines()[-1:]
        raise RemoteFailure(f"{source[:9]} can't say which tests its parts would run: {' '.join(why)[:300]}")
    return json.loads(said.stdout)


def check_programs(cwd, source, listed):
    """Refuses list parts whose "program" file is not a regular file in the part's version, or in `source`."""
    missing = []
    for part in listed:
        program = runner_program.program_of(part.request)
        if not program:
            continue
        version = part.version or source
        result = call(["git", "ls-tree", "-z", version, "--", program], cwd=cwd)
        if result.returncode != 0:
            raise RemoteFailure(f"git ls-tree failed: {(result.stderr or result.stdout).strip()[:300]}")
        if not any(entry.startswith(("100644 blob ", "100755 blob ")) and entry.split("\t", 1)[1] == program
                   for entry in nul_split(result.stdout)):
            missing.append(f"{part.name}: {version[:9]} has no program {program}")
    if missing:
        raise RemoteFailure("; ".join(missing))


def check_dealt(cwd, source, listed):
    """Refuses parts among `listed` that would run no test with their own version, or else with `source`, a commit or tree, or an
    iPhone part whose tests can't end within that version's runner limits. An older version whose scripts lack what the limit check
    needs is let through, with a line on stderr saying so."""
    asked = [part for part in listed if part.kind in shared_list.WITH_CLASSES and not runner_program.program_of(part.request)]
    answers, empty_refused, limit_refused = {}, [], []
    for version in {part.version or source for part in asked}:
        answers.update(dealt(cwd, version, [part for part in asked if (part.version or source) == version]))
    for part in asked:
        answer = answers[part.name]
        if isinstance(answer, dict):
            if "unchecked" in answer:
                print(f"{part.name}: not checked against the iPhone runner's time limits ({answer['unchecked']}).", file=sys.stderr)
            if "refused" in answer:
                limit_refused.append(f"{part.name} {answer['refused']}")
                continue
            # An older version that could not even list classes leaves "classes" None, so it is not refused as empty.
            if answer.get("classes") is None:
                continue
            answer = answer["classes"]
        if isinstance(answer, str):
            empty_refused.append(f"{part.name}: {answer}")
        elif not answer:
            piece = f"piece {part.slice[0]} of {part.slice[1]} of " if part.slice[1] > 1 else ""
            empty_refused.append(f"{part.name} would run no test: {piece}its request has no class for {part.kind}")
    if limit_refused:
        raise RemoteFailure(f"{'; '.join(limit_refused)}.")
    if empty_refused:
        raise RemoteFailure(f"{'; '.join(empty_refused)}. The whole suite, also in pieces, is \"areas\": [\"all\"] in every version")


def held_parts(destination, listed):
    """The names of the parts in `listed` that have not ended yet, and so still hold a place against MOST_PARTS."""
    done = shared_list.results(destination)
    return [entry["name"] for entry in listed if entry["name"] not in done]


def run_state(destination, run_id, request, now=None):
    """How the run `run_id` of the list `request`, whose results come to `destination`, stands: (the list's parts, the names of
    those done, the names of those at work, the ActiveMacs that the reckoning counts, how many jobs the run has, how many of
    them still wait for a Mac). None while GitHub shows no list jobs yet."""
    jobs = jobs_of(run_id)
    if not any(shared_list.JOB_NAME.search(job.get("name", "")) for job in jobs):
        return None
    listed = shared_list.parts(request, most=None)
    marks = shared_list.marks_of(artifacts_of(run_id), listed)
    macs, at_work, total, waiting = shared_list.active_macs(jobs, marks, listed, WALL_TIME() if now is None else now)
    return listed, set(shared_list.results(destination)) | set(marks.done), at_work, macs, total, waiting


def evaluate_mail(destination, run_id, request, added_names, *, already_kept=(), now=None):
    """Decides whether `added_names` (already inserted into `request`) should be mailed to `run_id` or kept for the next
    run (TL108). Returns (MailDecision, Macs that have begun and not ended, wanted_macs), or None when GitHub shows no list
    jobs yet."""
    state = run_state(destination, run_id, request, now)
    if state is None:
        return None
    listed, done, at_work, macs, total, queued = state
    added_set, kept_set = set(added_names), set(already_kept)
    waiting, added, before = [], [], None
    for part in listed:
        if part.name in added_set:
            if before is None:
                before = len(waiting)
            added.append(part.minutes)
        elif part.name not in done and part.name not in at_work and part.name not in kept_set:
            waiting.append(part.minutes)
    if not added:
        return None
    new_jobs = shared_list.job_count(request, [part for part in listed if part.name not in done])
    return shared_list.mail_or_keep(macs, waiting, added, new_jobs, before=before), len(macs) - queued, total


def check_added(cwd, tree, request, added):
    """Refuses, by a RemoteFailure or a ValueError, parts `added` to the list `request` that couldn't run with `tree`, the list's own
    commit or tree, or with their own version: as `send` checks the parts of a new list."""
    shared_list.check_unit_candidates(added)
    check_bench(cwd, tree, added)
    check_programs(cwd, tree, added)
    # Only the added parts can lack a class now, but the list's own commit isn't known here, only its tree.
    unknown = unknown_classes(cwd, tree, request)
    if unknown:
        raise RemoteFailure(f"no such test class: {', '.join(unknown)}")
    check_dealt(cwd, tree, added)


def add_parts(cwd, destination, entries, version=None, before=None, *, mail_now=False):
    """Adds the parts `entries` to the list that the folder `destination` belongs to: in front of the part named `before`, or at the end.
    With `version`, a commit, they are done with that one, and without it with the list's own. With `mail_now`, records them so the
    sender mails them even if a new run would finish sooner (TL108). Refuses, by a RemoteFailure or a ValueError, what couldn't run,
    and by ListFull (a ValueError) when the list only lacks free places right now. Returns whether a sender is at work that will mail
    them to its run. False says that there is no run yet, or no sender any more: then it must be started again (run_list)."""
    destination = Path(destination)
    if version:
        version = git(cwd, "rev-parse", "--verify", f"{version}^{{commit}}")
        entries = [{**entry, "version": version} for entry in entries]
    for commit in shared_list.commits({shared_list.LIST_KEY: entries}):
        check_version(cwd, commit)
    # Two that add at once wait for each other here, so that neither's parts are lost.
    with (destination / (LIST_FILE + ".lock")).open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        content = read_list(destination)
        listed = content["request"][shared_list.LIST_KEY]
        names = [entry["name"] for entry in listed]
        if before is not None and before not in names:
            raise RemoteFailure(f"the list has no part {before}")
        if not isinstance(entries, list) or not entries:
            raise ValueError(f"{shared_list.LIST_KEY} must hold 1 to {shared_list.MOST_PARTS} parts")
        place = len(names) if before is None else names.index(before)
        request = {**content["request"], shared_list.LIST_KEY: [*listed[:place], *entries, *listed[place:]]}
        added = [part for part in shared_list.parts(request, most=None) if part.name not in names]
        held = held_parts(destination, listed)
        if len(held) + len(entries) > shared_list.MOST_PARTS:
            free = max(0, shared_list.MOST_PARTS - len(held))
            places = "1 place is" if free == 1 else f"{free} places are"
            by = f" ({len(held)} held by {', '.join(held)})" if held else ""
            # Waiting can only free up to MOST_PARTS places; more entries than that can never fit.
            refusal = ListFull if len(entries) <= shared_list.MOST_PARTS else ValueError
            raise refusal(f"{shared_list.LIST_KEY} must hold 1 to {shared_list.MOST_PARTS} parts: "
                          f"{len(entries)} added, {places} free{by}")
        check_added(cwd, content["tree"], request, added)
        updated = {**content, "request": request}
        if mail_now:
            updated[MAIL_NOW_KEY] = list(dict.fromkeys([*content.get(MAIL_NOW_KEY, []), *(e["name"] for e in entries)]))
        write_list(destination, updated)
    # Read after the list was written: the sender empties the record of its run before it looks at the list for the last time.
    return has_sender(destination) and read_record(destination / PENDING_FILE) is not None


def run_can_end(cwd, commit):
    """Whether the Macs of the run that `commit` started know the letter that ends a run: theirs are that commit's scripts."""
    shown = call(["git", "show", f"{commit}:Scripts/agents/shared_list.py"], cwd=cwd)
    return shown.returncode == 0 and "END_KEY" in shown.stdout


def letter_commit(cwd, tip, letter, message):
    """The commit that carries `letter` to a run on top of `tip`, TestBuild's last commit, once it may be pushed from here."""
    made = commit_with_request(cwd, tip, letter, f"{message} {STARTS_NO_RUN}", already_published=(tip,))
    check_push(cwd, made, also_allowed=(tip,))
    return made


def push_letter(cwd, made):
    """Pushes the letter `made`, without --force, so that another push that came between refuses it."""
    result = call(["git", "push", "--no-follow-tags", PUSH_REMOTE, f"{made}:refs/heads/{BRANCH}"], cwd=cwd)
    if result.returncode != 0:
        raise RemoteFailure(f"the mail was not pushed: {(result.stderr or result.stdout).strip()[:300]}")


def letter_at(cwd, commit):
    """The request that `commit` carries."""
    return json.loads(git(cwd, "show", f"{commit}:{REQUEST_PATH}"))


def mail(cwd, run_id, commit, listed, done, message, *, ends=False):
    """Sends the run, which `commit` started, the list `listed` if that has parts the run doesn't know, but for those that `done` names.
    Returns the names of the new ones. With `ends`, `listed` holds the parts at work alone, and is sent as it is, as the letter
    that ends the run (shared_list.END_KEY). The letter is a commit on top of what TestBuild has, pushed without --force and with
    STARTS_NO_RUN in its message, so that GitHub starts no run, which would cancel this one.

    It takes no turn in the line of the senders (push_lock): their turn comes after this run, whose sender keeps its place and mails.
    Should another push have come between all the same, git refuses this one, since it no longer follows on the branch's tip."""
    tip = git(cwd, "ls-remote", PUSH_REMOTE, f"refs/heads/{BRANCH}").partition("\t")[0]
    if not tip or call(["git", "merge-base", "--is-ancestor", commit, tip], cwd=cwd).returncode != 0:
        raise RemoteFailure(f"{BRANCH} no longer belongs to this run")
    last = letter_at(cwd, tip)
    # After the letter that ends a run, any other would bring parts back to it. The branch says so even to a sender that was
    # stopped before it could note that letter.
    if not ends and last.get(shared_list.MAIL_KEY) == str(run_id) and last.get(shared_list.END_KEY):
        return []
    known = {entry["name"] for entry in last[shared_list.LIST_KEY]}
    new = [entry["name"] for entry in listed if entry["name"] not in known and entry["name"] not in done]
    if new or ends:
        letter = {shared_list.MAIL_KEY: str(run_id),
                  shared_list.LIST_KEY: [entry for entry in listed if ends or entry["name"] in known or entry["name"] in new]}
        if ends:
            letter[shared_list.END_KEY] = True
        push_letter(cwd, letter_commit(cwd, tip, letter, message))
    return new


# ---------------------------------------------------------------------------
# A new plan for a run at work (TL115).
# ---------------------------------------------------------------------------


class Relisted(NamedTuple):
    """What a new plan does to a run: the names of the parts done and at work, which stay by themselves; the entries of the plan
    still to do, in their order; those of the plan that are done or at work already; the (old, new) names of parts that have to be
    renamed; the names left out; and the run's ActiveMacs."""

    done: frozenset
    at_work: frozenset
    plan: list
    skipped: list
    renamed: list
    left_out: list
    macs: list


def mac_lists(cwd, run_id, commit, tip, done):
    """Every list that a Mac of the run `run_id`, which `commit` started, can hold: the run's first, and what each letter up to
    `tip` made of each of those. A Mac reads its mail before a part, and may be at a long one since any letter."""
    lists = [letter_at(cwd, commit)[shared_list.LIST_KEY]]
    later = git(cwd, "rev-list", "--reverse", "--first-parent", f"{commit}..{tip}").splitlines()
    for sent in later:
        letter = letter_at(cwd, sent)
        if letter.get(shared_list.MAIL_KEY) != str(run_id):
            raise RemoteFailure(f"{BRANCH} holds {sent[:9]}, which is no letter to this run")
        for known in list(lists):
            # A Mac that can't use a letter goes on with what it had.
            with contextlib.suppress(ValueError):
                heard = shared_list.from_letter(letter, run_id, known, done=done)
                if heard not in lists:
                    lists.append(heard)
    return lists, letter_at(cwd, tip)[shared_list.LIST_KEY]


def stem_of(name):
    """A part's name without the numbers that renaming it for a new plan added."""
    return re.sub(r"(-again|-r\d+)+$", "", name)


def next_name(name, taken):
    """`name` with the next free number after it, "-r2" first: a name that no Mac knows."""
    stem, turn = stem_of(name), 2
    while f"{stem}-r{turn}" in taken:
        turn += 1
    return f"{stem}-r{turn}"


def arrange(run_id, plan, lists, done, at_work, mailed, taken, stay):
    """The entries of the new plan so that every Mac, whatever list it holds, goes on with them in the plan's order, as (entries,
    renamed). `plan` holds the waiting entries, `lists` what Macs can hold (mac_lists), `mailed` the names that a Mac may know, `taken`
    all the run's names, `stay` the entries done or at work.

    A Mac puts the parts it knows first, in the order it knows (shared_list.from_letter). So the plan's parts keep their names only
    up to some place, the longest for which every Mac gets the plan's order, and those known after it get new names."""
    for keep in range(len(plan), -1, -1):
        entries, renamed, used = [], [], set(taken)
        for place, entry in enumerate(plan):
            name = entry["name"]
            same = all(other == entry for known in lists for other in known if other["name"] == name)
            if name not in mailed or (place < keep and same):
                entries.append(entry)
                continue
            new = next_name(name, used)
            used.add(new)
            renamed.append((name, new))
            entries.append({**entry, "name": new})
        letter = {shared_list.MAIL_KEY: str(run_id), shared_list.LIST_KEY: [*stay, *entries], shared_list.END_KEY: True}
        wanted = [entry["name"] for entry in entries]
        with contextlib.suppress(ValueError):
            if all([each["name"] for each in shared_list.from_letter(letter, run_id, known, done=done)
                    if each["name"] not in done and each["name"] not in at_work] == wanted for known in lists):
                return entries, renamed
    raise RemoteFailure("no letter gives every Mac this order")


def check_no_mac_ends(macs, old, new, no_simulator):
    """Refuses a plan of the waiting parts `new`, after `old`, that leaves a Mac without a part, which would end it for good."""
    if not new:
        raise RemoteFailure("the plan has no part for a Mac that ends its part: it would end for good")
    for mac in macs:
        free = mac.left - mac.busy
        if any(part.minutes <= free for part in old) and not any(part.minutes <= free for part in new):
            raise RemoteFailure(f"Mac {mac.number} would have no part that fits the {free:.0f} minutes it has left, and end for good")
    if no_simulator and any(part.kind != "iphone-tests" for part in old) and all(part.kind == "iphone-tests" for part in new):
        raise RemoteFailure("a Mac of this run can't boot a simulator, and the plan has only iPhone parts, so it would end for good")


def without_name(entry):
    """What the part `entry` does, apart from what it is called."""
    return {key: value for key, value in entry.items() if key != "name"}


def relist(cwd, destination, plan, *, do=False):
    """Gives the run at work of the list in `destination` the plan `plan`, a list of names and new parts in the wanted order, by the
    letter that ends a run (shared_list.END_KEY): parts may be left out, any number may wait, and the order is the plan's. Parts that
    are done or at work stay by themselves. Refuses, by a RemoteFailure or a ValueError, what couldn't run or would leave a Mac
    without a part. Only with `do` is anything written or pushed. Returns a Relisted.

    After it the sender mails nothing more to this run (the folder's list says so, ENDED_KEY) and goes on collecting. It works on the
    folder's list and record before the push, so that a sender that is started again agrees."""
    destination = Path(destination)
    pending = read_record(destination / PENDING_FILE, strict=True)
    if not pending or not pending.get("commit") or not isinstance(pending.get("request"), dict):
        raise RemoteFailure("the folder has no run at work: change the list's file and send it again")
    run_id, commit = pending["run_id"], pending["commit"]
    going = [str(run["databaseId"]) for run in active_runs()]
    if going != [str(run_id)]:
        raise RemoteFailure(f"the runs on {BRANCH} are {', '.join(going) or 'none'}, not {run_id} alone")
    git(cwd, "fetch", "-q", "--no-tags", PUSH_REMOTE, BRANCH)
    tip = git(cwd, "rev-parse", "FETCH_HEAD")
    if call(["git", "merge-base", "--is-ancestor", commit, tip], cwd=cwd).returncode != 0:
        raise RemoteFailure(f"{BRANCH} no longer belongs to this run")
    if not run_can_end(cwd, commit):
        raise RemoteFailure("the Macs of this run have older scripts, which take no letter that ends it")
    # Whoever adds parts meanwhile waits, and finds the run ended.
    with (destination / (LIST_FILE + ".lock")).open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        return _relist_locked(cwd, destination, plan, run_id, commit, tip, pending, do)


def _relist_locked(cwd, destination, plan, run_id, commit, tip, pending, do):
    """What relist does while it holds the list's lock."""
    content = read_list(destination)
    own = content["request"][shared_list.LIST_KEY]
    left_out_before = content.get(LEFT_OUT_KEY, [])
    lists, latest = mac_lists(cwd, run_id, commit, tip, set(shared_list.results(destination)))
    entries = {entry["name"]: entry for known in [*lists, latest, own] for entry in known}
    state = run_state(destination, run_id, {shared_list.LIST_KEY: list(entries.values())})
    if state is None:
        raise RemoteFailure("GitHub doesn't say what is at work")
    _, done, at_work, macs, _, _ = state
    at_work = set(at_work)
    mailed = {entry["name"] for known in lists for entry in known} | set(left_out_before)
    taken = set(entries) | mailed | done
    waiting, skipped, seen = [], [], set()
    for item in plan:
        entry = entries.get(item) if isinstance(item, str) else item
        if entry is None:
            raise RemoteFailure(f"the list has no part {item}")
        if not isinstance(entry, dict) or not isinstance(entry.get("name"), str):
            raise ValueError(f"an entry of the plan is a name or a part, not {entry!r}")
        name = entry["name"]
        if name in seen:
            raise RemoteFailure(f"the plan names {name} twice")
        seen.add(name)
        if name in done or name in at_work:
            if entry != entries.get(name, entry):
                raise RemoteFailure(f"{name} is done or at work: give the changed part another name")
            skipped.append(name)
        else:
            waiting.append(entry)
    stay = [entry for entry in latest if entry["name"] in done or entry["name"] in at_work]
    if stay or waiting:
        shared_list.parts({shared_list.LIST_KEY: [*stay, *waiting]}, most=None)
    arranged, renamed = arrange(run_id, waiting, lists, done, at_work, mailed, taken, stay)
    listed = [*stay, *arranged]
    found = shared_list.parts({shared_list.LIST_KEY: listed}, most=None)
    old = [part for part in shared_list.parts({shared_list.LIST_KEY: latest}, most=None)
           if part.name not in done and part.name not in at_work]
    new = [part for part in found if part.name not in done and part.name not in at_work]
    broken = latest_run(destination)
    no_simulator = bool(broken) and any(result.get("verdict") == shared_list.NO_SIMULATOR
                                        for result in shared_list.results(broken).values())
    check_no_mac_ends(macs, old, new, no_simulator)
    begun = shared_list.parts({shared_list.LIST_KEY: lists[0]}, most=None)
    # A run of practice parts is on Linux, and can't get a Mac any more.
    if shared_list.runner_for(begun) == shared_list.PRACTICE_RUNNER and shared_list.runner_for(found) != shared_list.PRACTICE_RUNNER:
        raise RemoteFailure("the plan has a part that needs a Mac, which only the next run gets")
    # Parts that the folder's list doesn't have yet are checked as `send` checks them. One that only got a new name is a part that
    # the list has, so it was checked when it came.
    known = [without_name(entry) for entry in own]
    unchecked = [part for part, entry in zip(found, listed) if without_name(entry) not in known and part.name not in done]
    for version in {part.version for part in unchecked if part.version}:
        check_version(cwd, version, already_published=(tip,))
    check_added(cwd, content["tree"], {shared_list.LIST_KEY: listed}, unchecked)
    kept = [entry for entry in own if entry["name"] in done or entry["name"] in at_work or entry in listed]
    fresh = kept + [entry for entry in listed if entry["name"] not in {each["name"] for each in kept}]
    names = {entry["name"] for entry in fresh}
    left_out = [name for name in dict.fromkeys([entry["name"] for entry in [*latest, *own]]) if name not in names]
    letter = {shared_list.MAIL_KEY: str(run_id), shared_list.LIST_KEY: listed, shared_list.END_KEY: True}
    made = letter_commit(cwd, tip, letter, RELIST_MESSAGE)
    outcome = Relisted(frozenset(done), frozenset(at_work), arranged, skipped, renamed,
                       [name for name in left_out if name not in {old for old, _ in renamed}], macs)
    if not do:
        return outcome
    record = {"run": run_id, "listed": [entry["name"] for entry in fresh], "spent": sorted(done | at_work)}
    updated = {**content, "request": {**content["request"], shared_list.LIST_KEY: fresh}, ENDED_KEY: record,
               LEFT_OUT_KEY: [name for name in dict.fromkeys([*left_out_before, *left_out]) if name not in names]}
    write_list(destination, updated)
    # The note of the run, by which a sender that is started again knows it: its parts as the list has them now.
    had = {entry["name"] for entry in pending["request"][shared_list.LIST_KEY]}
    noted = [entry for entry in fresh if entry["name"] in had] or fresh
    write_record(destination / PENDING_FILE, {**pending, "request": {**pending["request"], shared_list.LIST_KEY: noted}})
    try:
        push_letter(cwd, made)
    except RemoteFailure:
        # Nothing reached the Macs, so the folder says again what it said.
        write_list(destination, content)
        write_record(destination / PENDING_FILE, pending)
        raise
    return outcome


class Collector:
    """Mails new parts before looking for results at each poll. Collects once more when the run ends."""

    def __init__(self, cwd, destination, folder, message, mails, progress, *, collect_only=False, may_end=True):
        """The list's folder is `destination`, a new run's is `folder`. With `collect_only` no new run may start. Without `may_end`
        this run is not ended early, since the sender would ask for no other after it."""
        self.cwd, self.destination, self.folder, self.message, self.progress = cwd, destination, folder, message, progress
        self.collect_only, self.may_end = collect_only, may_end
        self.mails, self.mailed, self.seen, self.refusals, self.kept = mails, [], None, set(), set()
        # An old sender could spread one run over several folders. Skip only the jobs already collected, since
        # another job's failure can overturn a pass. A NO SIMULATOR retry in a new run can reuse the artifact name.
        self.saved = {place.name for place, content in shared_list.published_results(destination)
                      if content.get("verdict") != shared_list.NO_SIMULATOR}

    def prepare(self, recovered):
        """Use the same folder for the same verified run. Only a new run gets a fresh folder."""
        if recovered:
            previous = latest_run(self.destination)
            if previous:
                self.folder = previous
                return
        elif self.collect_only:
            raise RemoteFailure("could not verify the pending run to finish collecting its results. No new run was sent")
        self.folder.mkdir()

    def _trouble(self, reason):
        """Report each failed attempt. The sender prints the time, even when the reason hasn't changed."""
        self.progress(f"while the run goes on: {reason}")

    def _mail(self, run_id, commit, request, forced):
        """Try a changed list until a letter gets through. Newly added parts not in `forced` (--now) are judged once
        by mail_or_keep; kept ones stay in self.kept for this run so the next run picks them up as missing. If GitHub
        does not answer while judging, mail them as before TL108."""
        listed = request[shared_list.LIST_KEY]
        done = shared_list.results(self.destination)
        forced_set = set(forced)
        self.kept -= forced_set
        pending = read_record(self.destination / PENDING_FILE)
        note = ""
        if pending and pending.get("run_id") == run_id and isinstance(pending.get("request"), dict):
            known = ({e["name"] for e in pending["request"].get(shared_list.LIST_KEY, [])}
                     | set(pending.get("mailed", [])) | set(self.mailed))
            candidates = [e["name"] for e in listed if e["name"] not in known and e["name"] not in done
                          and e["name"] not in self.kept and e["name"] not in forced_set]
            if candidates:
                try:
                    evaluated = evaluate_mail(self.destination, run_id, request, candidates, already_kept=self.kept)
                except (RemoteFailure, ValueError, OSError):
                    # GitHub did not answer while judging; mail as before TL108 rather than stalling.
                    evaluated = None
                if evaluated is not None:
                    decision, active, wanted = evaluated
                    reason = shared_list.mail_reason(decision, active, wanted)
                    if not decision.mail:
                        self.kept.update(candidates)
                        self.progress(f"kept for the next run: {', '.join(candidates)} ({reason})")
                    else:
                        note = f" ({reason})"
        to_send = [entry for entry in listed if entry["name"] not in self.kept]
        if self.seen is not None and to_send == [entry for entry in self.seen[0] if entry["name"] not in self.kept]:
            self.seen = (listed, forced)
            return []
        # The push can be visible to a job before it returns here. Use the earliest possible send time.
        started = int(WALL_TIME())
        try:
            new = mail(self.cwd, run_id, commit, to_send, done, self.message)
        except (RemoteFailure, ValueError, OSError) as error:
            self._trouble(error)
            return []
        self.seen = (listed, forced)
        if new:
            self.mailed += new
            pending = read_record(self.destination / PENDING_FILE)
            if pending and pending.get("run_id") == run_id:
                mailed = list(dict.fromkeys([*pending.get("mailed", []), *self.mailed]))
                pending.setdefault("mailed_at", {}).update(dict.fromkeys(new, started))
                # An explicit empty record keeps status from inferring a refusal from older results (legacy senders).
                pending.setdefault("mail_refused", {})
                write_record(self.destination / PENDING_FILE, {**pending, "mailed": mailed})
            if not note and all(name in forced_set for name in new):
                note = " (--now)"
            self.progress(f"mailed to the run: {', '.join(new)}{note}")
        return new

    def _check_mail_refusals(self, run_id, collected, just_mailed):
        """Records and logs any mail refusal seen in `collected` parts, and clears refused parts once they end."""
        done = shared_list.results(self.destination)
        pending = read_record(self.destination / PENDING_FILE)
        same_run = pending is not None and pending.get("run_id") == run_id
        mailed = list(dict.fromkeys([*(pending.get("mailed", []) if same_run else []), *self.mailed]))
        mailed_at = pending.get("mailed_at", {}) if same_run else {}
        if same_run and isinstance(pending.get("mail_refused"), dict):
            kept = [name for name in pending["mail_refused"].get("parts", []) if name not in done]
            if kept != pending["mail_refused"].get("parts", []):
                pending["mail_refused"] = {**pending["mail_refused"], "parts": kept} if kept else {}
                write_record(self.destination / PENDING_FILE, pending)
        for content in collected:
            if not content.get("mail"):
                continue
            # A job reads mail before beginning its part. An already waiting result predates this poll's letter.
            refused = [name for name in mailed if name not in done and name not in just_mailed]
            # A failed transfer may have delayed this result for many polls. Older records have no mail times.
            began = content.get("began")
            if isinstance(began, (int, float)):
                refused = [name for name in refused if name not in mailed_at or mailed_at[name] <= began]
            if not refused:
                continue
            reason = str(content["mail"]).removeprefix("mail not taken: ").rstrip(".")
            key = (tuple(refused), reason)
            if key not in self.refusals:
                self.refusals.add(key)
                self.progress(f"mail refused by Mac {content.get('job')} for {', '.join(refused)}: {reason}")
            if same_run:
                pending = {**pending, "mail_refused": {"parts": refused, "reason": reason, "job": content.get("job")}}
                write_record(self.destination / PENDING_FILE, pending)

    def _say_once(self, key, text):
        """Tells the sender's log `text` the first time that `key` is seen."""
        if key not in self.refusals:
            self.refusals.add(key)
            self.progress(text)

    def _wait_for_next_run(self, ended, names):
        """Says which of the list's `names` were added after the letter that ended this run, as `ended` recorded it (TL112)."""
        later = [name for name in names if name not in ended["listed"] and name not in self.kept]
        if later:
            self.kept.update(later)
            self.progress(f"kept for the next run: {', '.join(later)} (this run ends after the parts at work)")

    def _end_if_sooner(self, run_id, commit, content):
        """Sends the letter that ends the run after the parts at work, when GitHub gave it fewer Macs than were asked for and a new
        run would finish all that is left END_GAIN_MINUTES sooner (TL112). `content` is the folder's list. All that the decision
        rests on is in the folder or comes from GitHub, so a sender that is started again decides the same."""
        request, ended = content["request"], content.get(ENDED_KEY)
        state = run_state(self.destination, run_id, request)
        if state is None:
            return
        listed, done, at_work, macs, total, queued = state
        # While a job still waits for a Mac, one may come. With no part at work there is none for the letter to list.
        if queued or not at_work:
            return
        # A Mac without a part is between two: it takes its next one before a letter can reach it, and that may be the longest of all.
        # The next look finds its mark and counts with it (TL121).
        if not all(mac.part for mac in macs):
            return
        # Not twice without a part finished that was neither done nor at work at the last time: else a day without free Macs would
        # end in runs of one part each.
        if ended and not done - set(ended["spent"]):
            return
        unfinished = [part for part in listed if part.name not in done]
        waiting = [part.minutes for part in unfinished if part.name not in at_work]
        if not waiting:
            return
        # With nothing queued and all that waits as the addition: "mailed" is the Macs at hand going on, "kept" is their end with
        # the parts at work and then a new run. That one is counted with one Mac fewer than it asks for, since GitHub has just had
        # too few: so four Macs at hand are never given up for five hoped for.
        hoped = max(1, shared_list.job_count(request, unfinished) - 1)
        decision = shared_list.mail_or_keep(macs, [], waiting, hoped)
        stay, anew = decision.mailed_minutes, decision.kept_minutes
        # Asked last, since it takes a request for each job that failed: did a job end because GitHub had no Mac for it?
        if stay - anew < shared_list.END_GAIN_MINUTES or not failed_jobs(run_id, None)[0]:
            return
        if not run_can_end(self.cwd, commit):
            self._say_once("cannot end", "a new run would finish sooner, but the Macs of this one have older scripts, which take no "
                                         "letter that ends it")
            return
        try:
            check_workflows(self.cwd, commit)
        except RemoteFailure as refusal:
            self._say_once("no new run", f"a new run would finish sooner, but none could start: {refusal}")
            return
        last = [entry for entry in request[shared_list.LIST_KEY] if entry["name"] in at_work]
        mail(self.cwd, run_id, commit, last, done, self.message, ends=True)
        # Written after the push. A sender that is stopped between the two sends the letter again, since mail() holds all else back.
        with (self.destination / (LIST_FILE + ".lock")).open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            latest = read_list(self.destination)
            record = {"run": run_id, "listed": [entry["name"] for entry in request[shared_list.LIST_KEY]],
                      "spent": sorted(done | set(at_work))}
            write_list(self.destination, {**latest, ENDED_KEY: record})
        self.progress(f"ending this run after the parts at work, {', '.join(entry['name'] for entry in last)} "
                      f"({len(macs)} of {total} Macs at work: about {round(anew)} minutes in a new run vs {round(stay)} "
                      "with these); parts added now wait for the next run")

    def __call__(self, run, commit, going):
        """Mail first, even if GitHub can't list artifacts. Never mail a finished run."""
        run_id = run["databaseId"]
        collected, just_mailed = [], []
        try:
            content = read_list(self.destination)
            listed = content["request"][shared_list.LIST_KEY]
            forced = content.get(MAIL_NOW_KEY, [])
            # After the letter that ends a run, another would bring the whole list back.
            ended = content.get(ENDED_KEY)
            if ended and ended["run"] == run_id:
                self._wait_for_next_run(ended, [entry["name"] for entry in listed])
            elif going and self.mails and (listed, forced) != self.seen:
                just_mailed = self._mail(run_id, commit, content["request"], forced)
            # A part that a new plan left out may have been taken a moment before: its results are collected all the same.
            wanted = {entry["name"] for entry in listed} | set(content.get(LEFT_OUT_KEY, []))
            for folder in download_parts(run_id, self.folder, wanted, self._trouble if going else None,
                                         saved=self.saved, progress=self.progress):
                for content in shared_list.results(folder).values():
                    self.progress(shared_list.result_line(content))
                    collected.append(content)
            if going and self.mails and self.may_end and not (ended and ended["run"] == run_id):
                # Read again: the list may have grown, and the results that came are counted.
                self._end_if_sooner(run_id, commit, read_list(self.destination))
        except (RemoteFailure, ValueError, OSError) as trouble:
            if not going:
                raise
            self._trouble(trouble)
        finally:
            if collected:
                self._check_mail_refusals(run_id, collected, just_mailed)
        return bool(shared_list.results(self.folder))


def check_list(cwd, parent, request):
    """Raises a RemoteFailure or a ValueError when the parts of the request's list couldn't run with `parent`'s version."""
    listed = shared_list.parts(request)
    if not listed:
        raise RemoteFailure(f"the request has no {shared_list.LIST_KEY}")
    shared_list.job_count(request, listed)
    check_added(cwd, parent, request, listed)


def run_list(cwd, parent, request, destination, message, progress=list_progress):
    """Has the parts of the request's list done by `parent`'s version on GitHub, and again those that are missing, until each has its
    results in `destination`, one folder for each run. Returns {"done": {part's name: its PART_FILE's content}, "missing": [names],
    "runs": [their urls]}. A part is done once it ran to its end, whatever its verdict: one that failed is not repeated, since a pass
    on the second try would hide the failure (TL39), except that a NO SIMULATOR part (which tested nothing) is sent again once (TL103).

    The results come while the run goes on (Collector). So can new parts: add_parts puts them into the folder's list, from another
    process, and they are mailed to the run, or are part of the next one if it ended first.

    It stops with parts missing after LIST_ROUNDS runs, after MOST_FRUITLESS runs in a row that had a Mac and brought nothing, and when
    somebody cancelled a run (one that a newer push cancelled is sent again). It asks for a list's jobs again by a new run and not by
    GitHub's re-run, so the next sender in line has its turn between two.

    A `destination` of the same list goes on where it stopped: what is there isn't asked for again, and a run that is still going, or
    that ended meanwhile, is collected. One that belongs to another list or version, or has a sender at work, is a RemoteFailure."""
    destination = Path(destination)
    check_list(cwd, parent, request)
    destination.mkdir(parents=True, exist_ok=True)
    with sender_at_work(destination):
        return _send_until_done(cwd, parent, request, destination, message, progress)


def check_list_folder(destination, key=None):
    """Return the list and its checked pending record, allowing for added parts, parts already collected, and parts that a new plan
    left out (relist)."""
    destination = Path(destination)
    own = read_list(destination)
    pending = read_record(destination / PENDING_FILE, strict=True)
    gone = set(own.get(LEFT_OUT_KEY, [])) - {entry["name"] for entry in own["request"][shared_list.LIST_KEY]}
    for source, record in ((destination, key), (destination / PENDING_FILE, pending)):
        if record is None:
            continue
        # The logs helper can use an old run id alone. Resuming a send always needs the tree and its request.
        if key is None and "tree" not in record and "request" not in record:
            continue
        request = record.get("request")
        names = {part.name for part in shared_list.parts(request, most=None)}
        if not names:
            raise RemoteFailure(f"{source} has no list to resume")
        request = {**request, shared_list.LIST_KEY: [entry for entry in request[shared_list.LIST_KEY] if entry["name"] not in gone]}
        # The previous request can be a subset, but each part's version, contents and order must still agree.
        subset = [entry for entry in own["request"][shared_list.LIST_KEY] if entry["name"] in names]
        if record.get("tree") != own.get("tree") or {**own["request"], shared_list.LIST_KEY: subset} != request:
            raise RemoteFailure(f"{source} belongs to another list or version")
    return own["request"], pending


def _send_until_done(cwd, parent, request, destination, message, progress):
    """What run_list does once its request is known to be sound and the folder is its own."""
    key = request_key(cwd, parent, request)
    if not (destination / LIST_FILE).exists():
        write_list(destination, key)
    _, left = check_list_folder(destination, key)
    runs, fruitless, stopped, mails = [], 0, False, True
    while True:
        request = read_list(destination)["request"]
        done = shared_list.results(destination)
        retry = shared_list.no_simulator_retries(destination)
        missing = [entry["name"] for entry in request[shared_list.LIST_KEY]
                   if entry["name"] not in done or entry["name"] in retry]
        # A pending run can have another job's result still to collect even when every part already has one.
        if (not missing and not left) or stopped or len(runs) == LIST_ROUNDS or fruitless == MOST_FRUITLESS:
            return {"done": done, "missing": missing, "runs": runs}
        if missing:
            # A new plan can leave more waiting than one request may hold: the run gets the first of them, and the rest by mail or
            # in the run after it.
            first = missing[:shared_list.MOST_PARTS]
            rest = {**request, shared_list.LIST_KEY: [entry for entry in request[shared_list.LIST_KEY] if entry["name"] in first]}
            progress(f"asking for {len(first)} of {len(request[shared_list.LIST_KEY])} parts: {', '.join(first)}")
        else:
            # Verify the original record without rewriting it as a request for zero parts.
            rest = left["request"]
            progress("checking for results still to come from the pending run")
        if left is None:
            try:
                check_workflows(cwd, parent)
            except RemoteFailure:
                progress(f"cannot start a new run because this list's workflow files differ from {MAIN_REF}'s: "
                         f"send the rest ({', '.join(missing)}) as a new list from a version with main's workflow files")
                return {"done": done, "missing": missing, "runs": runs}
        previous = latest_run(destination)
        folder = destination / f"run-{int(previous.name[4:]) + 1 if previous else 1}"
        collect = Collector(cwd, destination, folder, message, mails, progress, collect_only=not missing,
                            may_end=len(runs) + 1 < LIST_ROUNDS)
        result = run_remotely(cwd, parent, rest, folder, message, LIST_RUN_LIMIT_MINUTES, progress,
                              pending=destination / PENDING_FILE, reruns=0, collect=collect, resume_key=left)
        # A completed collection consumes the checked record. A failed collection raises and leaves it for another send.
        left = None
        runs.append(result["url"])
        if result["conclusion"] == "cancelled":
            stopped = "cancelled_by" not in result
            if stopped:
                progress(f"{result['url']} was cancelled, and by no newer push, so nothing more is sent")
            elif collect.mailed:
                # GitHub may have started a run for the letter after all. Added parts then wait for the next run.
                mails = False
                progress("the run was cancelled after a mail, so nothing more is mailed")
        else:
            fruitless = fruitless + 1 if not shared_list.results(collect.folder) and had_a_mac(result) else 0
