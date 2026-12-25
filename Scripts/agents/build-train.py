#!/usr/bin/env python3
"""build-train.py: one build at a time, on a schedule, pooling every agent's work.

On October 31, 2026 the Mac (8 GB of memory) froze under the agents' builds
and had to be restarted. The user asked for "1 build at a time maybe on a
schedule or something every 30 minutes and have the agents pool there work
into each build". So agents no longer build on their own:

- An agent commits its work on its branch and asks the train to test it
  (`request`), naming the test classes and areas it needs. The train tests the
  commit the branch was at when the agent asked; an agent that commits more
  before the train leaves asks again, and the newest request for a branch wins.
- Every hour, on the hour (`loop`), the train waits for the Mac's heavy-work
  lock, first in line, then takes every waiting request, merges each requested
  commit onto a shared base in a worktree of its own, builds once in one build
  folder of its own (kept between trains, so each build is incremental, and
  with half of xcodebuild's usual jobs, so it needs about half the memory),
  runs the union of the classes and areas asked for, and posts each agent its
  result on the message board. It left every 30 minutes until November 8,
  2026, when the user, finding the builds took a lot of CPU, asked for "the
  builds every hour and putting them one after the other".
- A branch that conflicts with the base or with a branch merged before it is
  left out of that train, and its agent is told which files conflicted.
- When the build fails to compile and every compile error is in a file that
  some of the merged branches change, the train builds again without those
  branches, so the others still get their tests, and the branches left out
  are told their errors (November 4, 2026, after two trains in one evening
  were lost to one branch's test files). Every branch left out only for a
  conflict is then merged again, in the order the requests came, with the
  branches that stay; one that now merges cleanly is taken back, and the
  summary says so. A branch that conflicts with one that stays is not.
- A train fails on any Swift warning in its build's log, as make check does,
  by the same rule (swift_warnings.py), and lists each warning once (TL56:
  on December 10, 2026 make check refused two warnings that two trains had
  built and passed). Its build is incremental, so it sees only the warnings
  of the files it compiled; make check builds from nothing.
- The build and tests run under the Mac's heavy-work lock (heavy_lock.py),
  which Scripts/ios/typecheck.py takes too, so no type-check runs beside a
  train's build. When the merged tree has that script, the train then counts
  the iOS errors left in it (a census, under the same lock) and tells each
  agent the ones in the files its branch changes (November 3, 2026).
- The train never runs without that lock. While it waits, no other job takes
  the lock before it; a train that waits LOCK_WAIT_MINUTES leaves its requests
  queued for the next train and tells the orchestrator who held the lock.

Usage:
  build-train.py request --agent SLUG --branch BRANCH [--classes A,B] [--areas x,y] [--note TEXT] [--now] [--ios-size] [--mac-size] [--anyway]
  build-train.py status
  build-train.py run [--base REF] [--remote]
  build-train.py loop [--every MINUTES (default 60)] [--hours HOURS] [--base REF] [--remote [--soon MINUTES]]

With --remote (November 9, 2026, after the user, finding the builds hard on this Mac's CPU, asked
for GitHub Actions to do them) the train merges here as always, but then pushes the merged tree
plus a request file to the branch TestBuild, waits for that commit's run (github_run.py), and
reads the log and summary the run uploads. It takes no heavy-work lock, since it loads this Mac
with a merge and a push only. If the push or the run fails, every agent is told and requests
go back in the queue except those already left out for compile errors. With --soon MINUTES the loop
leaves MINUTES after a request comes instead of on the hour. The tests' command is made in test_command.py, the one
place the train, run_suite.py, and the workflow all take it from. A name in --classes may be
Class/testMethod, one test method of a Mac or iPhone class (see unknown_names), to retry one failing
test; with --now the loop (with --soon) leaves at once, not MINUTES after the request. The run also builds the iPhone
app and its UI tests for the iOS Simulator (run-ios-build.py), and each agent's result lists the
errors in the files its branch changes, as the census of a train on this Mac does. A request with --ios-size or
--mac-size gives the whole train's run the size job, which measures that app as it ships; the result shows each
app's size under its own label.

Paths are absolute, so any worktree's agent can call it. Requests, trains,
and results live in the main checkout's gitignored build/orchestrator/train/.
"""
import argparse
import contextlib
import difflib
import io
import json
import os
import re
import shutil
import subprocess
import sys
import threading
import time
from datetime import datetime
from pathlib import Path

sys.dont_write_bytecode = True

# The heavy-work lock, beside this script (python3 -I leaves its folder out of sys.path).
sys.path.insert(0, str(Path(__file__).resolve().parent))
import app_log_lines  # noqa: E402
import github_run  # noqa: E402
import heavy_lock  # noqa: E402  (imported by path, after sys.path is set)
import ios_ui_tests  # noqa: E402
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "test"))
import source_rules  # noqa: E402
import testkit  # noqa: E402  (reads the Mac test classes and their methods, as run-area.py does)
import runner_module_cache  # noqa: E402
import mac_size  # noqa: E402
import merge_ios_shards  # noqa: E402
import repo_paths  # noqa: E402
import runner_skips  # noqa: E402
import shard  # noqa: E402
import swift_warnings  # noqa: E402
import test_bundles  # noqa: E402
import test_command  # noqa: E402
import test_tries  # noqa: E402

# The main checkout, which holds the train's queue, results, and worktree whichever worktree runs this script.
ROOT = repo_paths.main_checkout()
TRAIN_DIR = ROOT / "build" / "orchestrator" / "train"
QUEUE = TRAIN_DIR / "queue"
TRAINS = TRAIN_DIR / "trains"
RESULTS = TRAIN_DIR / "results"
LOCK = TRAIN_DIR / "lock"
NEXT = TRAIN_DIR / "next.txt"
# The file (in TRAIN_DIR) that keeps the run of a remote train until its results are in hand (github_run.recorded_run).
PENDING_RUN_NAME = "pending-run.json"
WORKTREE = ROOT / ".claude" / "worktrees" / "train"
# The train's build cache. It is kept beside the train's records, not in the user's temporary folder
# under /var/folders, because macOS sweeps that folder of files unused for three days: on 2026-11-04
# the sweep took the cache's precompiled modules (.pcm) between loops, and the next train failed
# before testing. The ".noindex" ending keeps Spotlight from indexing a gigabyte of build products.
DERIVED = TRAIN_DIR / "DerivedData.noindex"
# How long a run may write nothing to its log before its test host counts as
# hung and is killed: longer than any one test has ever taken.
HUNG_RUN_MINUTES = 15
# How long xcodebuild may stay silent after its last test ends. It normally ends
# within half a minute, so this is ample.
HUNG_AFTER_TESTS_MINUTES = 3
BBS = ROOT / ".claude" / "skills" / "agent-bbs" / "scripts" / "bbs.py"
# Regenerates a checkout's Xcode project without the noise of xcodegen's copy-phase order.
REGENERATE = Path(__file__).resolve().with_name("regenerate-project.py")
DEFAULT_BASE = "train/base"
# The fewest gigabytes free on the data volume for a train to start.
MIN_FREE_GB = 3
# How long a train waits for the heavy-work lock before it gives up until the
# next train: less than the hour between trains, so the next leaves on time.
LOCK_WAIT_MINUTES = 50
# Where a running train says what it is doing, for `status`.
STATE = LOCK / "state.txt"
# The board's limit on a post's topic.
TOPIC_LIMIT = 200
# After a remote train fails, how long the loop waits before it tries again, so that a
# push that is refused or a GitHub that is down is not asked every few minutes.
REMOTE_RETRY_MINUTES = 15
# How many times a remote train puts its requests back in the queue when no test ran at all because GitHub gave its
# jobs no runner even after the re-run (TL54). Two requeues (three trains, six GitHub attempts over ~2 hours) ride out
# a runner shortage without looping forever.
MAX_LOST_RUNNER_REQUEUES = 2
# How often a loop with --soon looks at the queue, in seconds.
SOON_POLL_SECONDS = 20
# How long the loop waits after a train that found another train running or the heavy-work
# lock busy, so that requests still waiting do not make it try again at once.
BUSY_RETRY_SECONDS = 60


def git(*args, cwd=None, check=True):
    """Runs git in `cwd` (the main checkout by default) and returns the result."""
    return subprocess.run(["git", *args], cwd=cwd or ROOT, capture_output=True, text=True, check=check)


def fit_topic(topic):
    """`topic` cut to the board's limit, ending in an ellipsis when it was cut."""
    if len(topic) > TOPIC_LIMIT:
        return topic[:TOPIC_LIMIT - 1] + "…"
    return topic


def post(to, topic, tag="build"):
    """Posts `topic` to `to` on the message board as the orchestrator, cut to the board's limit."""
    topic = fit_topic(topic)
    subprocess.run(["python3", "-I", str(BBS), "post", "orchestrator", "--to", to, "--tag", tag, "--topic", topic],
                   cwd=ROOT, capture_output=True, text=True)


def short_path(path):
    """`path` relative to the main checkout, short enough for a board post."""
    return str(Path(path).relative_to(ROOT))


def free_gigabytes():
    """The gigabytes free on the data volume, as `df -g` reports them."""
    out = subprocess.run(["df", "-g", "/System/Volumes/Data"], capture_output=True, text=True).stdout
    return int(out.splitlines()[1].split()[3])


def split_list(text):
    """A comma-separated option as a list, without empty names."""
    return [name.strip() for name in (text or "").split(",") if name.strip()]


# MARK: - Names

def known_names(cwd):
    """The areas and test classes run-area.py knows in the checkout at `cwd`:
    an unknown name makes run-area.py refuse the whole run, so every name is
    checked against these first."""
    def listed(*args):
        out = subprocess.run(["python3", "-I", "Scripts/test/run-area.py", "--list", *args],
                             cwd=cwd, capture_output=True, text=True).stdout
        return out.splitlines()
    areas = {line.split(":", 1)[0].strip() for line in listed() if ":" in line}
    classes = {line.strip() for line in listed("all") if line.strip()}
    # The iPhone's test classes (unit and interface) are not Mac test classes, but a request may name them: GitHub's
    # iPhone job runs them.
    classes |= set(ios_ui_tests.all_classes(cwd))
    return areas | {"all"}, classes


def methods_in(cls, cwd):
    """The test methods the class `cls` declares in the checkout at `cwd`: a Mac class's, from its file in either Mac
    bundle (as run-area.py reads them), and an iPhone class's, from the iPhone bundles' sources. A class that is both
    has both."""
    hosted = testkit.mac_test_classes(Path(cwd)).get(cls)
    mac = testkit.declared_methods(Path(cwd), hosted) if hosted else []
    return list(dict.fromkeys(mac + ios_ui_tests.methods_of(cls, cwd)))


def unknown_names(request, areas, classes, cwd=None):
    """The names in `request` that are neither a known area nor a known class. A class name may be
    `Class/testMethod`: it is known when its class is, and, given the checkout `cwd` to read, when the method is
    declared in the class's file (a typo is then unknown, and `closest_methods` can name the nearest)."""
    unknown = [a for a in request["areas"] if a not in areas]
    for name in request["classes"]:
        cls, method = testkit.split_method(name)
        if cls not in classes or (method is not None and cwd is not None and method not in methods_in(cls, cwd)):
            unknown.append(name)
    return unknown


def closest_methods(name, cwd):
    """The `Class/testMethod` names nearest to the unknown `name`, for a message ("" when none is near or `name` is
    not a method of a known class)."""
    cls, method = testkit.split_method(name)
    if method is None:
        return ""
    close = difflib.get_close_matches(method, methods_in(cls, cwd), n=5, cutoff=0.6)
    return ", ".join(f"{cls}/{m}" for m in close)


# MARK: - Requests

def committed_sources(head):
    """Read the requested Swift tree in two Git calls without checking it out."""
    listing = subprocess.check_output(["git", "ls-tree", "-rz", head], cwd=ROOT)
    files = []
    for entry in listing.split(b"\0"):
        # Regular files only. Never follow a link into the caller's checkout.
        if entry.startswith(b"100") and entry.endswith(b".swift"):
            metadata, path = entry.split(b"\t", 1)
            if re.match(rb"TextMouth\w*/", path):
                files.append((metadata.split()[2], path.decode("utf-8")))

    # Ask by object ID so paths with spaces or newlines are unambiguous.
    # Each answer is a header, the exact byte count it gives, and a newline.
    ids = b"".join(oid + b"\n" for oid, _ in files)
    data = io.BytesIO(subprocess.check_output(["git", "cat-file", "--batch"], input=ids, cwd=ROOT))
    folders = {}
    for oid, path in files:
        header = data.readline().split()
        if len(header) != 3 or header[:2] != [oid, b"blob"]:
            raise ValueError(f"Git could not read {path}")
        contents = data.read(int(header[2]))
        if data.read(1) != b"\n":
            raise ValueError(f"incomplete Git response for {path}")
        folder, name = path.split("/", 1)
        folders.setdefault(folder, {})[name] = contents.decode("utf-8").replace("\r\n", "\n").replace("\r", "\n")
    return folders


def source_rules_pass(head, anyway):
    """Check the exact commit to be queued, leaving older branches usable."""
    findings = []
    try:
        folders = committed_sources(head)
        findings.extend(source_rules.check_sources(lambda folder: folders.get(folder, {})))
    except source_rules.MissingFixture as path:
        print(f"build-train: {head[:8]} lacks {path}, skipping remaining source rules")
    except (OSError, subprocess.CalledProcessError, ValueError) as error:
        print(f"build-train: could not read {head[:8]} for source rules ({error}). "
              "Nothing was requested. Check the commit and retry.", file=sys.stderr)
        return False
    for finding in findings:
        print(finding, file=sys.stderr)
    if findings and not anyway:
        print(f"build-train: {head[:8]} failed source rules. Nothing was requested. "
              "Fix and commit the changes, then retry. For a deliberate break, repeat with --anyway.", file=sys.stderr)
        return False
    return True


def command_request(args):
    """Queues a request to test `--branch` with the classes and areas named."""
    head = git("rev-parse", "--verify", "--quiet", args.branch, check=False).stdout.strip()
    if not head:
        print(f"build-train: no branch named {args.branch}", file=sys.stderr)
        return 2
    if not source_rules_pass(head, getattr(args, "anyway", False)):
        return 2
    QUEUE.mkdir(parents=True, exist_ok=True)
    # Names are checked for certain against the merged tree at train time, where
    # a class new on the branch exists; main may lack it, so this is a warning.
    areas, classes = known_names(ROOT)
    asked = {"areas": split_list(args.areas), "classes": split_list(args.classes)}
    bad = unknown_names(asked, areas, classes, ROOT)
    # A method of a class main knows is a typo, or new on the branch: say which, with the nearest names.
    for name in [n for n in bad if "/" in n and testkit.split_method(n)[0] in classes]:
        near = closest_methods(name, ROOT)
        print(f"build-train: warning: main has no test method {name}" + (f"; closest: {near}" if near else "")
              + ". If your branch adds it, it runs; a name still unknown on the merged tree is left out and you are told.",
              file=sys.stderr)
    bad = [name for name in bad if "/" not in name or testkit.split_method(name)[0] not in classes]
    if bad:
        print(f"build-train: warning: main has no area or class named {', '.join(bad)}. A class is the name "
              f"after `class`, not its file's name (`Scripts/test/run-area.py --list all` lists them). If your "
              f"branch adds them, they run; a name still unknown on the merged tree is left out and you are told.",
              file=sys.stderr)
    request = {
        "agent": args.agent,
        "branch": args.branch,
        "head": head,
        "classes": split_list(args.classes),
        "areas": split_list(args.areas),
        "note": args.note or "",
        "time": datetime.now().isoformat(timespec="seconds"),
    }
    if args.ios_size:
        # Asks the train's run on GitHub to also build the iPhone app for a device and measure it (remote trains only).
        request["ios_size"] = True
    if getattr(args, "mac_size", False):
        # Asks the train's run on GitHub to also build the Mac app as it ships and measure it (remote trains only).
        request["mac_size"] = True
    leaves = NEXT.read_text().strip() if NEXT.exists() else "when the orchestrator next runs one"
    if getattr(args, "now", False):
        # A retry of one failing class or method wants no batching wait; a run that covers areas is worth batching.
        request["now"] = True
        leaves = "at once, or as soon as the running train ends"
        if request["areas"]:
            print("build-train: --now skips the batching wait, though this run covers areas; "
                  "--now is meant for a retry of one class or method with no --areas", file=sys.stderr)
    path = QUEUE / f"{int(time.time() * 1000)}-{re.sub(r'[^A-Za-z0-9_-]', '_', args.agent)}.json"
    path.write_text(json.dumps(request, indent=2))
    print(f"queued {args.branch} at {head[:8]} for {args.agent}; the next train leaves {leaves}. "
          f"Your result will be posted to you on the board and written to {RESULTS / (args.agent + '.md')}.")
    return 0


def command_status(_args):
    """Prints the waiting requests, the next train's time, and what a running train is doing."""
    waiting = sorted(QUEUE.glob("*.json")) if QUEUE.exists() else []
    print(f"next train: {NEXT.read_text().strip() if NEXT.exists() else 'not scheduled'}")
    state = running_train()
    print(f"running now: {'yes, ' + state if state else 'no'}")
    print(f"waiting requests: {len(waiting)}")
    for path in waiting:
        request = json.loads(path.read_text())
        # What else the request asks of the train, each as one word after its classes and areas.
        asks = [word for key, word in (("now", "now"), ("ios_size", "ios-size"), ("mac_size", "mac-size"))
                if request.get(key)]
        print(f"  {request['agent']}: {request['branch']} ({request['head'][:8]}) "
              f"classes={','.join(request['classes']) or '-'} areas={','.join(request['areas']) or '-'}"
              + "".join(f" {word}" for word in asks))
    return 0


# MARK: - A Train

def train_alive():
    """Whether the process named in the train's lock is running."""
    try:
        os.kill(int((LOCK / "pid").read_text()), 0)
        return True
    except (OSError, ValueError):
        return False


def running_train():
    """What the running train says it is doing, or None when no live train holds
    the lock (a train killed mid-run leaves its lock behind, and the next takes it over)."""
    if not train_alive():
        return None
    try:
        return STATE.read_text().strip() or "starting"
    except OSError:
        return "starting"


def set_state(text):
    """Records what the running train is doing, for `status` to print."""
    try:
        STATE.write_text(text + "\n")
    except OSError:
        pass  # Only `status` reads it, so a train never stops over it.


def take_lock():
    """Takes the train's lock, or returns False when a live train holds it."""
    TRAIN_DIR.mkdir(parents=True, exist_ok=True)
    try:
        LOCK.mkdir()
    except FileExistsError:
        if train_alive():
            return False
        # Its owner is gone: take the lock over.
        shutil.rmtree(LOCK, ignore_errors=True)
        LOCK.mkdir()
    (LOCK / "pid").write_text(str(os.getpid()))
    return True


def release_lock():
    """Releases the train's lock."""
    shutil.rmtree(LOCK, ignore_errors=True)


def request_key(request):
    """Requests for the same agent and branch travel together, with the latest one deciding what to run."""
    return request["agent"], request["branch"]


def take_requests(train_dir):
    """Moves every waiting request into the train's folder and returns them,
    keeping only the latest request for each agent and branch."""
    taken = []
    (train_dir / "requests").mkdir(parents=True, exist_ok=True)
    for path in sorted(QUEUE.glob("*.json")):
        target = train_dir / "requests" / path.name
        path.rename(target)
        taken.append(json.loads(target.read_text()))
    latest = {}
    for request in taken:
        latest[request_key(request)] = request
    return list(latest.values())


def prepare_worktree(base, train_id):
    """Puts the train's worktree on a fresh branch at `base`, with nothing left over."""
    if not WORKTREE.exists():
        git("worktree", "add", "--detach", str(WORKTREE), base)
    git("merge", "--abort", cwd=WORKTREE, check=False)
    git("reset", "-q", "--hard", cwd=WORKTREE)
    git("clean", "-fdq", cwd=WORKTREE)
    git("checkout", "-q", "-B", f"train/run-{train_id}", base, cwd=WORKTREE)


def regenerate_project():
    """Regenerates the Xcode project in the train's worktree; True when it changed.

    regenerate-project.py keeps the committed order of the copy phases, which xcodegen deals out anew each time. So the
    same branches on the same base always make the same tree: the one the merge makes, and the one by which a train knows
    a run that an earlier train left (github_run.recorded_run, TL69). It prints why when the project could not be
    regenerated; the train goes on with the merged one, since the run on GitHub generates its own."""
    if git("ls-files", "--unmerged", "TextMouth.xcodeproj", cwd=WORKTREE).stdout:
        # A conflict leaves the index no copy whose order could be kept: the train's own, before this merge, has one.
        git("checkout", "HEAD", "--", "TextMouth.xcodeproj", cwd=WORKTREE)
    result = subprocess.run([sys.executable, "-I", "-B", str(REGENERATE), str(WORKTREE)], capture_output=True, text=True)
    if result.returncode != 0:
        print(f"build-train: the project was not regenerated: {(result.stderr or result.stdout).strip()[:300]}")
    changed = git("status", "--porcelain", "TextMouth.xcodeproj", cwd=WORKTREE).stdout.strip()
    return bool(changed)


def merge_requests(requests, log):
    """Merges the commit each request asked for into the train, not its branch's
    newest, so the train tests what its agent asked for even when the agent has
    committed since; returns (merged, conflicts by agent)."""
    merged, conflicts = [], {}
    for request in requests:
        title = f"{request['branch']} at {request['head'][:8]}"
        result = git("merge", "--no-ff", "-q", "-m", f"Merge {title}", request["head"], cwd=WORKTREE, check=False)
        log.write(f"merge {title}: exit {result.returncode}\n{result.stdout}{result.stderr}\n")
        if result.returncode == 0:
            merged.append(request)
            continue
        unmerged = git("diff", "--name-only", "--diff-filter=U", cwd=WORKTREE).stdout.split()
        if unmerged == ["TextMouth.xcodeproj/project.pbxproj"]:
            # The project file alone conflicts: a fresh generation settles it.
            regenerate_project()
            git("add", "TextMouth.xcodeproj/project.pbxproj", cwd=WORKTREE)
            git("commit", "-q", "--no-edit", cwd=WORKTREE)
            merged.append(request)
        else:
            git("merge", "--abort", cwd=WORKTREE, check=False)
            conflicts[request["agent"]] = (request, unmerged)
    return merged, conflicts


def changed_files(base, commit):
    """The files `commit` changes since its branch left `base`."""
    return set(git("diff", "--name-only", f"{base}...{commit}", check=False).stdout.split())


def errors_in_branch(errors, base, commit):
    """The compile errors (summarize's "ERROR …" lines) that name a file `commit`
    changes since its branch left `base`. The lines give a file by its name
    alone, so a name is matched wherever the branch's file is, but only whole:
    on December 2, 2026, 51 of the repository's Swift file names ended another's,
    most of them a Mac view and its iPhone twin (ReaderView.swift and
    PhoneReaderView.swift), and a branch that changes the one must not be left
    out of a train, or told of errors, for the other's."""
    names = {Path(path).name for path in changed_files(base, commit)}
    if not names:
        return []  # An empty alternation would match every line.
    # A changed name with no file-name character before it, and none after it but a closing full stop.
    whole = re.compile(r"(?<![\w.+-])(?:" + "|".join(map(re.escape, sorted(names))) + r")(?!\.?[\w+-])")
    return [error for error in errors if whole.search(error)]


def tests_have_ended(log):
    """Whether a run's log ends with its last test suite's summary, so that all
    its results are already written and only xcodebuild's own wrapping up is left.

    A run of several test bundles (TL43) starts the next bundle's root suite after
    one bundle's summary, and the bundle after it may be quiet in a long test: the
    summary must be the tail's last suite line, with no suite started after it."""
    with open(log, "rb") as handle:
        handle.seek(0, os.SEEK_END)
        handle.seek(max(0, handle.tell() - 4096))
        tail = handle.read().decode("utf-8", "replace")
    summaries = list(re.finditer(r"Test Suite '(Selected tests|All tests)' (passed|failed) at", tail))
    return bool(summaries) and re.search(r"Test Suite '[^']*' started at", tail[summaries[-1].end():]) is None


def tests_all_passed(log):
    """Whether a run's log says its last test suite passed, for a run whose
    xcodebuild was stopped before it could print its own verdict.

    A host that crashed or quit is restarted by xcodebuild, and the suite after
    the restart can pass though the test that ended the host failed: on
    November 7, 2026 one run's last suite passed and xcodebuild still said
    TEST FAILED. So a restart anywhere in the log means not passed.

    A run that retries failing tests prints a `failed` suite line though every test finally passed (a test
    that failed on try 1 and passed on try 2 fails its suite), so there the tests' own last results decide.

    A run of several test bundles (TL43) closes each bundle under a root suite of its own, so the last root suite
    speaks for the last bundle alone: a bundle whose own suite failed (test_bundles.py) is not passed, unless the run
    retries and every test's last result passed. And a run stopped inside a bundle, whose suite started and never
    ended, is not passed, whatever the bundles before it said; xcodebuild prints TEST SUCCEEDED only when every
    bundle ended, so a log with it is judged by its suites alone, as before.

    The log is read once the lines the app's own log lines cut in two are put back together (app_log_lines.rejoin,
    TL71): a passed last try cut in two read as a failed one."""
    text = app_log_lines.rejoin(Path(log).read_text(encoding="utf-8", errors="replace"))
    if "Restarting after unexpected exit, crash, or test timeout" in text:
        return False
    lines = text.splitlines()
    if "** TEST SUCCEEDED **" not in text[-4096:] and test_bundles.unfinished(lines):
        return False
    bundle_failed = test_bundles.any_failed(test_bundles.bundle_totals(lines))
    if not bundle_failed and re.search(r"Test Suite '(Selected tests|All tests)' passed at", text[-4096:]) is not None:
        return True
    if not test_tries.has_retries(text) or (test_tries.last_suite_verdict(text) != "failed" and not bundle_failed):
        return False
    found = test_tries.outcomes(text)
    return bool(found) and all(outcome.result != "failed" for outcome in found.values())


def watch_for_a_hung_run(log, finished, stopped):
    """Ends a run whose log has stopped growing, until `finished` is set, and sets
    `stopped` if it ended xcodebuild itself. Runs on a thread of its own. There are
    two ways a run hangs, and neither ends by itself:

    - A test that waits forever never fails, so xcodebuild waits with it, and every
      agent's request waits behind the heavy-work lock: on November 6, 2026 one
      unbounded `await` held a train for 90 minutes. Killing the host fails that test
      as a crash, and xcodebuild goes on with the tests after it. The pattern is the
      host under the train's own derived data, so it never matches the user's
      installed app.
    - xcodebuild can outlive its tests: the same evening one sat silent for 14 minutes
      after its last test had ended. Its results are in the log by then, so stopping
      it loses nothing. The pattern names the train's derived data, so it never
      matches an xcodebuild of anyone else's.

    A quiet compile has no host and no finished tests, so it is left alone."""
    host = str(DERIVED / "Build" / "Products" / "Debug" / "TextMouth.app" / "Contents" / "MacOS" / "TextMouth")
    runner = f"xcodebuild test .*{re.escape(str(DERIVED))}"
    while not finished.wait(60):
        try:
            idle = time.time() - log.stat().st_mtime
            ended = tests_have_ended(log)
        except OSError:
            continue  # The run has not written its log yet.
        if ended and idle >= HUNG_AFTER_TESTS_MINUTES * 60:
            # SIGTERM, as xcodebuild then says so in the log and exits by itself.
            if subprocess.run(["pkill", "-f", runner], check=False).returncode == 0:
                stopped.set()
                post("orchestrator", f"build-train: xcodebuild was silent for {HUNG_AFTER_TESTS_MINUTES} minutes "
                                     f"after its last test ended, so it was stopped; its results stand: {log}",
                     tag="notice")
        elif idle >= HUNG_RUN_MINUTES * 60 and subprocess.run(["pkill", "-9", "-f", host], check=False).returncode == 0:
            post("orchestrator", f"build-train: a test wrote nothing for {HUNG_RUN_MINUTES} minutes, "
                                 f"so its test host was killed; see the end of {log}", tag="notice")


NO_TESTS_RAN = "no tests ran: every name asked for was unknown\nFAILED"
# What a remote train's output says when every class asked for is one the runner does not run.
NOTHING_RUNS_ON_GITHUB = ("no tests ran: every class asked for is one the GitHub runner does not run "
                          "(see \"Not run on GitHub\" in each result)\nFAILED")
# What a result tells an agent after the list of what was not run on GitHub.
RUN_ON_THE_MAC = ("- The orchestrator can run those on this Mac: a local `build-train.py run` (without --remote) takes the "
                  "heavy-work lock and builds here.")


def choose_tests(merged):
    """The areas and classes to run for the merged requests: the union of what each
    asked for. Names the merged tree does not know are left out, and each request
    keeps a list of its own (`dropped`), so its agent is told. Local and remote
    trains choose alike."""
    known_areas, known_classes = known_names(WORKTREE)
    areas, classes = [], []
    for request in merged:
        request["dropped"] = unknown_names(request, known_areas, known_classes, WORKTREE)
        areas += [a for a in request["areas"] if a in known_areas and a not in areas]
        # The iPhone's classes go to GitHub's iPhone job by the one rule `ios_ui_tests.split_classes` keeps: an
        # iPhone-only class leaves the Mac's classes, and a class the two bundles share stays in them, since the Mac
        # runs it too. The request keeps its iPhone classes, in "ios_ui_classes", for choose_interface_tests.
        split = ios_ui_tests.split_classes({"classes": list(request["classes"])}, WORKTREE)
        request["ios_ui_classes"] = [c for c in split.get("ios_ui_classes", []) if c not in request["dropped"]]
        classes += [c for c in split["classes"] if c not in request["dropped"] and c not in classes]
    return areas, testkit.drop_covered_methods(classes)


def choose_interface_tests(merged):
    """The iPhone test classes (unit and interface) the merged requests name (choose_tests found them), once each, in order."""
    return list(dict.fromkeys(name for request in merged for name in request.get("ios_ui_classes", [])))


def run_tests(merged, train_dir):
    """Runs the union of the merged requests' areas and classes on this Mac;
    returns run-area's output."""
    areas, classes = choose_tests(merged)
    if not areas and not classes:
        return NO_TESTS_RAN
    # The orchestrator holds all three build slots while trains run, so no
    # agent can start a build of its own; the train itself runs outside them.
    command = test_command.area_command(areas, classes, DERIVED, train_dir / "run.log", jobs=2, slot=False)
    (train_dir / "command.txt").write_text(" ".join(command) + "\n")
    # A test that hangs must not hold the train, and every agent behind it, for ever.
    finished, stopped = threading.Event(), threading.Event()
    threading.Thread(target=watch_for_a_hung_run, args=(train_dir / "run.log", finished, stopped), daemon=True).start()
    try:
        result = subprocess.run(command, cwd=WORKTREE, capture_output=True, text=True,
                                env={**os.environ, "BBS_AGENT": "build-train"})
    finally:
        finished.set()
    output = result.stdout + result.stderr
    # xcodebuild stopped by the watchdog says BUILD INTERRUPTED, which would read as
    # a failure of tests that passed: the verdict follows the tests instead.
    if stopped.is_set() and tests_all_passed(train_dir / "run.log"):
        output += "\nPASSED, though xcodebuild had to be stopped after its tests ended\n"
    (train_dir / "run-summary.txt").write_text(output)
    return output


# A run that ended like one of these has no verdict on the tests: GitHub stopped it
# (a newer push to TestBuild cancelled it, or its time ran out) or never started its job.
UNFINISHED_RUNS = github_run.UNFINISHED_RUNS


def selected_classes(areas, classes):
    """Every test class the areas and classes name, in the merged tree, as run-area.py lists them
    (an area's classes, every class for "all"), without repeats."""
    names = test_command.area_names(areas)
    listed = []
    if names:
        listed = subprocess.run(["python3", "-I", "Scripts/test/run-area.py", "--list", *names], cwd=WORKTREE,
                                capture_output=True, text=True).stdout.split()
    return list(dict.fromkeys(listed + list(classes)))


def mark_what_the_runner_leaves_out(merged):
    """Gives each merged request a `not_run` list: the entries of the merged tree's runner-skips.conf that cover a class
    it asked for (its classes, and the classes of its areas), each as "Class (reason)" or "Class.test (reason)". Returns
    whether every class the train asks for is one the runner skips whole, so that nothing would run at all. A bad
    skips file raises github_run.RemoteFailure: the runner would refuse it too."""
    try:
        skips = runner_skips.read_skips(WORKTREE / "Scripts" / "agents" / "runner-skips.conf")
    except runner_skips.BadSkipLine as error:
        raise github_run.RemoteFailure(f"the merged tree's runner-skips.conf is malformed: {error}")
    whole = {owner for owner, test, _ in skips if test is None}
    asked = set()
    for request in merged:
        classes = selected_classes(request["areas"], request["classes"])
        request["not_run"] = runner_skips.not_run_by(classes, skips)
        # A method is as skipped as its class.
        asked.update(testkit.split_method(name)[0] for name in classes)
    return bool(asked) and asked <= whole


# Matches a workflow iPhone job name ("tests / build the iPhone app (job 4 of 4)").
IOS_JOB_NAME = re.compile(r"build the iPhone app \(job (\d+) of (\d+)\)")


def recover_missing_ios_from_logs(train_dir, run_id):
    """When an iPhone job ended in success on GitHub but its artifact upload failed (TL45, run 47489861131),
    reads its build and test summary blocks from `gh api repos/<repo>/actions/jobs/<id>/logs` and folds them
    into `ios-summary.txt` and `ios-ui-summary.txt` in `train_dir`. A job that did not end in success, or whose
    log cannot be read or holds no summary block, stays NOT RUN so the verdict fails closed. Returns the sorted
    labels of the jobs recovered from logs (such as ["iPhone job 4 of 4"])."""
    build_path, ui_path = train_dir / "ios-summary.txt", train_dir / "ios-ui-summary.txt"
    build_lines = merge_ios_shards.read_lines(build_path)
    ui_lines = merge_ios_shards.read_lines(ui_path)
    missing_build = set(merge_ios_shards.missing_jobs(build_lines))
    missing_ui = set(merge_ios_shards.missing_jobs(ui_lines))
    missing = missing_build | missing_ui
    if not missing or not run_id:
        return []
    try:
        jobs = github_run.jobs_of(run_id)
    except github_run.RemoteFailure:
        return []
    # Match only missing iPhone jobs whose latest attempt ended in success.
    candidates = {}
    for job in jobs:
        if job.get("conclusion") != "success":
            continue
        match = IOS_JOB_NAME.search(job.get("name", ""))
        if not match:
            continue
        key = (int(match.group(1)), int(match.group(2)))
        if key in missing and job.get("id") is not None:
            candidates[key] = job["id"]
    if not candidates:
        return []
    recovered_build, recovered_ui, labels = {}, {}, []
    expected = max(total for _, total in missing)
    for (number, total), job_id in sorted(candidates.items()):
        try:
            log_text = github_run.job_log(job_id)
        except github_run.RemoteFailure:
            log_text = None
        if not log_text:
            continue
        b_block, u_block = merge_ios_shards.extract_log_summaries(log_text)
        got_any = False
        if (number, total) in missing_build and b_block:
            recovered_build[number] = b_block
            got_any = True
        if (number, total) in missing_ui and u_block:
            recovered_ui[number] = u_block
            got_any = True
        if got_any:
            labels.append(f"iPhone job {number} of {total}")
    if recovered_build and build_lines is not None:
        folded = merge_ios_shards.fold_build(build_lines, recovered_build, expected)
        build_path.write_text("\n".join(folded) + "\n", encoding="utf-8")
    if recovered_ui and ui_lines is not None:
        folded = merge_ios_shards.fold_tests(ui_lines, recovered_ui, expected)
        ui_path.write_text("\n".join(folded) + "\n", encoding="utf-8")
    return labels


class LostRunnerFailure(github_run.RemoteFailure):
    """Raised by remote_run_tests when no test ran at all because GitHub gave the run's jobs no runner (TL54)."""


def lost_to_runner_pool(result, output, train_dir):
    """Whether the remote run in `result` ran no test at all because GitHub never gave its jobs a runner, even after
    the re-run (TL54). False when any Mac or iPhone test ran, any build failed (compile errors, failed iPhone build, or
    a job that began and failed), or the failure cannot be tied to lost runners."""
    rerun = result.get("rerun")
    if not rerun or rerun.get("failed") or rerun.get("failed_after_rerun"):
        return False
    if not (rerun.get("lost_again") or (rerun.get("refused") and rerun.get("lost"))):
        return False
    mac_verdict, executed, failures, errors, crashed = summarize(output)
    if not ran_no_tests(executed) or failures or errors or crashed:
        return False
    interface = remote_ios_ui_result(train_dir)
    asked_ui = bool(interface) and interface[0] != IOS_UI_NOT_ASKED
    if asked_ui:
        ui_verdict, ui_executed, ui_failures, _ = interface
        if ui_failures or (ui_executed and not ran_no_tests(ui_executed)):
            return False
    if mac_verdict == "PASSED" and (not asked_ui or interface[0] == "PASSED"):
        return False
    census = remote_ios_result(train_dir)
    if census and (census[1] or ios_build_verdict(census) == "FAILED"):
        return False
    return True


def remote_run_tests(merged, train_dir):
    """Runs the union of the merged requests' areas and classes on GitHub Actions;
    returns run-area's output, read from the run's summary, as run_tests does.

    The merged tree plus the request file is pushed to TestBuild and the run of
    that commit is waited for, with a limit. The run's log and summary come back to
    the train's folder as run.log and run-summary.txt, and remote.json keeps the
    run's link and minutes. A run that did not finish its tests (cancelled, timed
    out) or left no results raises github_run.RemoteFailure, and the train then
    puts its requests back; a run whose tests failed is an ordinary result."""
    areas, classes = choose_tests(merged)
    interface = choose_interface_tests(merged)
    if not areas and not classes and not interface:
        return NO_TESTS_RAN
    if mark_what_the_runner_leaves_out(merged):
        (train_dir / "run-summary.txt").write_text(NOTHING_RUNS_ON_GITHUB)
        return NOTHING_RUNS_ON_GITHUB
    # A long request runs as several jobs side by side; the times are those of the merged tree.
    times = shard.load_times(WORKTREE / "Scripts" / "agents" / "class-times.json")
    shards = shard.shard_count(selected_classes(areas, classes), times)
    request = {"areas": areas, "classes": classes, "full": False, "shards": shards, "train": train_dir.name,
               "requests": [{"agent": r["agent"], "branch": r["branch"], "head": r["head"]} for r in merged]}
    if interface:
        request["ios_ui_classes"] = interface
    # One request that asks for an app's size gives the whole train's run that measurement.
    for key in ("ios_size", "mac_size"):
        if any(r.get(key) for r in merged):
            request[key] = True
    (train_dir / "command.txt").write_text("remote: " + json.dumps(request) + "\n")
    head = git("rev-parse", "HEAD", cwd=WORKTREE).stdout.strip()
    # A retry of the same train (without a broken branch) downloads beside the first run's.
    attempt = 1
    while (train_dir / f"remote-{attempt}").exists():
        attempt += 1
    folder = train_dir / f"remote-{attempt}"
    # TRAIN_DIR / PENDING_RUN_NAME keeps a run the train could not collect (a lost connection) for the next train (TL07).
    result = github_run.run_remotely(WORKTREE, head, request, folder, f"Test build: train {train_dir.name}",
                                     progress=lambda text: set_state(f"train {train_dir.name}: {text}"),
                                     pending=TRAIN_DIR / PENDING_RUN_NAME)
    (train_dir / "remote.json").write_text(json.dumps(result, indent=2) + "\n")
    if result["conclusion"] in UNFINISHED_RUNS:
        # Keep both runs in the failure record and in each agent's result.
        cancelled = github_run.cancelled_message(result)
        if cancelled:
            raise github_run.RemoteFailure(cancelled)
        raise github_run.RemoteFailure(f"the run ended {result['conclusion']} after {result['minutes']} minutes: "
                                       f"{result['url']}")
    if not result["downloaded"] or not (folder / "run-summary.txt").exists():
        raise github_run.RemoteFailure(f"the run ended {result['conclusion']} without results: {result['url']}")
    # The tests' log and summary, the iPhone build's summary, errors, and log, the interface tests' summary and log, and the
    # Mac app's size and its build's log.
    for name in ("run.log", "run-summary.txt", "ios-summary.txt", "ios-errors.txt", "ios.log", "ios-ui-summary.txt",
                 "ios-ui.log", mac_size.SUMMARY_FILE, mac_size.LOG_FILE):
        if (folder / name).exists():
            shutil.copyfile(folder / name, train_dir / name)
    # TL45: if an iPhone job ended in success but its results artifact was not uploaded, recover its summary from its log.
    from_log = recover_missing_ios_from_logs(train_dir, result.get("run_id"))
    if from_log:
        result["ios_from_log"] = from_log
        (train_dir / "remote.json").write_text(json.dumps(result, indent=2) + "\n")
    output = (train_dir / "run-summary.txt").read_text(encoding="utf-8", errors="replace")
    # TL54: when no test ran at all because GitHub gave the jobs no runner even after the re-run, put the requests back
    # in the queue up to MAX_LOST_RUNNER_REQUEUES times instead of reporting a bogus FAILED.
    if lost_to_runner_pool(result, output, train_dir) and all(
            int(r.get("lost_runner_requeues", 0)) < MAX_LOST_RUNNER_REQUEUES for r in merged):
        lost = result["rerun"].get("lost_again") or result["rerun"].get("lost") or []
        raise LostRunnerFailure(f"no tests ran because GitHub gave {counted(len(lost), 'job')} no runner "
                                f"even after the re-run ({'; '.join(lost)}): {result['url']}")
    return output


def keep_aside(path, stem, suffix):
    """Renames a run's file and returns its path, using `stem` plus `suffix`, or `stem-2` and on when an
    earlier retry of the same train already took that name, so every run's log is kept."""
    target = path.with_name(stem + suffix)
    number = 2
    while target.exists():
        target = path.with_name(f"{stem}-{number}{suffix}")
        number += 1
    return path.rename(target)


def without_broken_branches(base, train_id, train_dir, merged, conflicts, output, requests=None):
    """Prepares the next build without the branches that broke the last one.

    When the run compiled nothing and every compile error lies in a file that
    a merged branch changes, the branches whose files hold errors are taken
    out, and the rest are merged again, ready for the caller to run them (it
    records the branches taken out first, so that a run that then fails on
    GitHub still tells them their errors). A branch that merged
    another one, as a reader branch may merge its neighbour to settle a
    conflict, changes that branch's files too, so it goes with it. Nothing is
    retried when every branch would go, or when an error lies in a file no
    branch changes, which the remaining branches might still break.

    A branch left out of the first merge only for a conflict may have conflicted
    with a branch that has now gone, so every such branch is merged again, in
    the order the requests came, with the branches that stay. Those that merge
    cleanly are kept (taken back); those that still conflict stay left out.
    `requests` is the train's requests in that order; without it, the merged
    branches come before the conflicting ones.

    The run's log and summary are kept beside the next ones, as
    run-with-all.log and run-summary-with-all.txt for the first run, then
    run-with-all-2.log and on (keep_aside); each branch taken out gets the
    name of the log that holds its errors as its request's "build_log".

    Returns (merged, conflicts, broken, taken_back): the branches to run, the
    branches still left out for a conflict (with the files that conflict), the branches left out for breaking
    the build, each as (request, its errors), and the requests taken back."""
    _, executed, _, errors, _ = summarize(output)
    if not errors or not ran_no_tests(executed):
        return merged, conflicts, [], []
    blamed = [(request, errors_in_branch(errors, base, request["head"])) for request in merged]
    broken = [(request, mine) for request, mine in blamed if mine]
    kept = [request for request, mine in blamed if not mine]
    explained = {error for _, mine in broken for error in mine}
    if not broken or not kept or explained != set(errors):
        return merged, conflicts, [], []
    # Every request that can be tried again, in its original order: the branches
    # that stay, and those left out only for a conflict (by identity, since a
    # request is a dict).
    left_for_conflict = [request for request, _ in conflicts.values()]
    candidates = [request for request in (requests if requests is not None else merged + left_for_conflict)
                  if any(request is other for other in kept + left_for_conflict)]
    # A later build can expose another branch's errors. Point each branch at the log that contains its own.
    build_log = keep_aside(train_dir / "run.log", "run-with-all", ".log")
    for request, _ in broken:
        request["build_log"] = build_log.name
    keep_aside(train_dir / "run-summary.txt", "run-summary-with-all", ".txt")
    prepare_worktree(base, train_id)
    with open(train_dir / "merge.log", "a") as log:
        log.write("\n# The build failed to compile in the files of "
                  + ", ".join(request["branch"] for request, _ in broken)
                  + "; merging again without them\n")
        kept, conflicts = merge_requests(candidates, log)
        taken_back = [request for request in kept if any(request is other for other in left_for_conflict)]
        if taken_back:
            log.write("# Taken back, no longer in conflict: "
                      + ", ".join(request["branch"] for request in taken_back) + "\n")
    if kept and regenerate_project():
        git("add", "TextMouth.xcodeproj", cwd=WORKTREE)
        git("commit", "-q", "-m", f"Regenerate the project for train {train_id}", cwd=WORKTREE)
    return kept, conflicts, broken, taken_back


def ios_census(train_dir):
    """Counts the iOS errors left in the merged tree with Scripts/ios/typecheck.py
    (a census, which reads AppKit imports as UIKit so every use is counted).
    Returns (the summary's count line, the errors as "path:line:col: error: …"
    lines), or None when the merged tree has no such script. The caller holds
    the heavy-work lock, so the check runs with --no-lock."""
    script = WORKTREE / "Scripts" / "ios" / "typecheck.py"
    if not script.exists():
        return None
    result = subprocess.run(["python3", "-I", str(script), "--platform", "ios", "--census", "--no-lock",
                             "--agent", "build-train", "--quiet"],
                            cwd=WORKTREE, capture_output=True, text=True)
    output = result.stdout + result.stderr
    (train_dir / "ios-census.txt").write_text(output)
    count = next((l.strip("- ").strip() for l in output.splitlines() if l.startswith("- Errors in the app:")),
                 "the census did not finish; see ios-census.txt")
    written = next((l for l in output.splitlines() if l.startswith("Written: ")), "")
    errors = []
    if written:
        errors_file = Path(written.split("Written: ", 1)[1].split("/summary.md", 1)[0]) / "errors.txt"
        if errors_file.exists():
            errors = errors_file.read_text().splitlines()
    return count.replace("**", ""), errors


# What the iOS line of a train's result calls itself. A train on this Mac counts the AppKit uses left in the
# iOS sources (a census, which is no build); a train on GitHub builds the iPhone app and its UI tests for the Simulator.
IOS_CENSUS_LABEL = "iOS census of the merged tree"
IOS_BUILD_LABEL = "iOS build of the merged tree on GitHub (the app and its UI tests, for the Simulator, nothing run)"
# The line of ios-summary.txt that counts the errors (run-ios-build.py writes it).
IOS_ERRORS_LINE = re.compile(r"^Errors in the app: (\d+) in (\d+) files$", re.M)


def remote_ios_result(train_dir):
    """The iPhone build a remote train's run made on GitHub, read from the ios-summary.txt and ios-errors.txt that
    remote_run_tests copied into `train_dir`, in the form ios_census returns plus its label: (the count line,
    the errors as "path:line:col: error: ..." lines, the label). None when the run left no summary (a run of a
    workflow from before the iPhone build, or a request that left it out)."""
    try:
        summary = (train_dir / "ios-summary.txt").read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None
    lines = summary.splitlines()
    verdict = lines[0].removeprefix("iOS build: ") if lines else "unknown"
    counted = IOS_ERRORS_LINE.search(summary)
    count = f"{verdict}, {counted.group(1)} errors in {counted.group(2)} files" if counted else verdict
    reasons = [line.removeprefix("Reason: ") for line in lines if line.startswith("Reason: ")]
    try:
        errors = (train_dir / "ios-errors.txt").read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        errors = []
    # Errors that are all a module-cache failure ("has been modified since the module file", or a precompiled module that
    # "module file ... not found") are the runner's cache and in no file of the branch: the line says so, so that no agent
    # chases them. A build the script ran twice says that too.
    if runner_module_cache.stale_cache_only(errors):
        reasons.append(runner_module_cache.STALE_SENTENCE)
    reasons += [line.removeprefix("Retried: ") for line in lines if line.startswith("Retried: ")]
    if reasons:
        count += f" ({'; '.join(reasons)})"
    return count, errors, IOS_BUILD_LABEL


def remote_size_lines(path):
    """The size lines of the summary at `path`, as (the headline lines, the detail lines), each without its "Size: " or
    "Size detail: " prefix. Both are empty when the file is missing or holds no size line."""
    try:
        lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return [], []
    sizes = merge_ios_shards.size_lines(lines)
    return ([line.removeprefix(merge_ios_shards.SIZE_PREFIX) for line in sizes if line.startswith(merge_ios_shards.SIZE_PREFIX)],
            [line.removeprefix(merge_ios_shards.SIZE_DETAIL_PREFIX) for line in sizes
             if line.startswith(merge_ios_shards.SIZE_DETAIL_PREFIX)])


def remote_ios_size_lines(train_dir):
    """The iPhone app's size a remote train's run measured, read from the ios-summary.txt that remote_run_tests copied
    into `train_dir` (see remote_size_lines). Both lists are empty when the request did not ask for the size, or the run
    left no summary."""
    return remote_size_lines(train_dir / "ios-summary.txt")


# Why a train that asked for the Mac app's size shows none: on GitHub, a run that sent no Mac size back (its workflow had
# no size job, as origin's main before the size job reached it, or its join failed); on this Mac, no build of the Mac app
# as it ships at all (its full link-time optimization is for a runner).
MAC_SIZE_NOT_SENT = "not measured: the run on GitHub sent back no Mac app's size (a workflow without the size job, or a join that failed)."
MAC_SIZE_LOCAL = "not measured: only a train on GitHub (--remote) measures the Mac app's size."


def mac_size_lines(train_dir, asked, remote):
    """The Mac app's size for a train's result, as (the headline lines, the detail lines) without their prefixes: what the
    run measured, read from the mac-size-summary.txt that remote_run_tests copied into `train_dir`; one "not measured"
    headline when a request `asked` for it and none came back (MAC_SIZE_NOT_SENT for a train on GitHub, `remote`;
    MAC_SIZE_LOCAL for one on this Mac); and nothing when nobody asked."""
    headlines, details = remote_size_lines(train_dir / mac_size.SUMMARY_FILE)
    if headlines or not asked:
        return headlines, details
    return [MAC_SIZE_NOT_SENT if remote else MAC_SIZE_LOCAL], []


# What the iPhone tests' lines of a train's result call them: the unit tests and the interface tests, which run together.
IOS_UI_LABEL = ("iPhone tests on GitHub (unit tests and interface tests, in the iOS Simulator; "
                "the interface tests press Play and type there)")
# The verdict of a run that was not asked for the iPhone tests, which most requests are.
IOS_UI_NOT_ASKED = "NOT ASKED"


def ios_ui_summary(train_dir):
    """The text of the ios-ui-summary.txt that remote_run_tests copied into `train_dir`, or None when the run left none (a
    workflow from before the interface tests ran)."""
    try:
        return (train_dir / "ios-ui-summary.txt").read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None


def remote_ios_ui_result(train_dir):
    """The iPhone tests (unit and interface) a remote train's run made on GitHub, read from its ios-ui-summary.txt
    (ios_ui_summary): (the first line's verdict such as "FAILED", the Executed line with how many unit tests and how many
    interface tests ran, or "", the failed tests as "FAILED Class.test (Bundle) at path:line: message" lines, the
    reasons). None when the run left no summary."""
    text = ios_ui_summary(train_dir)
    if text is None:
        return None
    lines = text.splitlines()
    verdict = lines[0].removeprefix("iOS UI tests: ").strip() if lines else "unknown"
    executed = ios_ui_tests.executed_with_counts(lines)
    failures = [line.strip() for line in lines if line.startswith("FAILED ")]
    reasons = [line.removeprefix("Reason: ").strip() for line in lines if line.startswith("Reason: ")]
    return verdict, executed, failures, reasons


def remote_ios_retried(train_dir):
    """The iPhone tests a remote train's run passed only on a second try, each as its "RETRIED Class.test (Bundle) passed
    on try 2 of 2: why" line (the iPhone job tries a test again only after TL49's SpringBoard crash); none when the run
    left no summary."""
    return retried_tests(ios_ui_summary(train_dir) or "")


def ios_ui_line(found):
    """The one line of a result about the interface tests, from remote_ios_ui_result's answer; "" when there is no
    answer, or the run was not asked for them."""
    if not found or found[0] == IOS_UI_NOT_ASKED:
        return ""
    verdict, executed, _, reasons = found
    text = f"- {IOS_UI_LABEL}: {verdict}"
    if executed:
        text += f"; {executed}"
    if reasons:
        text += f" ({'; '.join(reasons)})"
    return text


def ios_label_and_file(census, train_dir):
    """The label and the details file of a result's iOS line: a census (two parts) has the first label and
    ios-census.txt, an iPhone build from GitHub (three parts) its own label and ios-errors.txt."""
    if len(census) > 2:
        return census[2], train_dir / "ios-errors.txt"
    return IOS_CENSUS_LABEL, train_dir / "ios-census.txt"


# Where GitHub's macOS runners check the repository out (their GITHUB_WORKSPACE, /Users/runner/work/<name>/<name>): the
# run.log of a remote train names its files from there, as a train on this Mac names them from WORKTREE.
RUNNER_CHECKOUT = "/Users/runner/work/{0}/{0}".format(github_run.REPO.split("/")[-1])


def train_warnings(train_dir):
    """The Swift warnings in the train's build, read from its run.log by make check's rule (swift_warnings.py): each
    once, in the order the build first reported it, with its path from the repository's top (the train's worktree or
    GitHub's checkout left off). None when there is no log to read, as when the train ran nothing (its output then says
    FAILED); train_verdict fails a passing run that left none. A log that exists is always read, so a reading that fails
    stops the report rather than passing the train.
    Only the Mac run's log is read, never the iPhone jobs' (ios.log, ios-ui.log): a train refuses what make check
    refuses, and make check reads the warnings of the Mac app's builds only (it builds the iPhone app for its size
    without reading them, and never builds the iPhone tests). The iPhone jobs report warnings no Mac build does (on
    December 10, 2026, four iOS 18 deprecations in test files the iPhone shares)."""
    log = train_dir / "run.log"
    if not log.exists():
        return None
    return swift_warnings.in_log(swift_warnings.read_log(log), (WORKTREE, RUNNER_CHECKOUT))


def warnings_in_files(warnings, files):
    """The Swift warnings among `warnings` (train_warnings' lines) in one of `files`, repository-relative paths such as
    changed_files gives: those whose path, before the line number, is one of them, whole, as the census's errors are
    matched. A file that only shares a name with another, in another folder, is not it."""
    return [warning for warning in warnings if warning.split(":", 1)[0] in files]


def warnings_line(warnings):
    """The line of summary.md and of each result that counts the Swift warnings in the train's build. A train's build is
    incremental, so "none" is said of the files it compiled only."""
    if warnings is None:
        return "- Swift warnings in the build: not read, since the run left no log"
    if not warnings:
        return "- Swift warnings in the build: none in the files it compiled"
    return f"- Swift warnings in the build: {len(warnings)} (make check allows none)"


def in_words(parts):
    """`parts` joined as a sentence lists them: "a", "a and b", "a, b and c"."""
    return " and ".join(parts) if len(parts) < 3 else f"{', '.join(parts[:-1])} and {parts[-1]}"


def ios_build_verdict(census):
    """The verdict word of a remote iPhone build result ("PASSED", "FAILED", "NOT RUN"), or None for a local census
    or when no iPhone build ran."""
    if not census or len(census) <= 2:
        return None
    head = census[0].split(",", 1)[0].split("(", 1)[0].strip()
    return head or None


def train_verdict(mac_verdict, interface, warnings=(), ios_build=None):
    """The verdict of the whole train, for every place one is written (summary.md, each agent's result, the board post).
    `mac_verdict` is the Mac suite's ("PASSED", "FAILED", or "NOT RUN" for a train that ran nothing), `interface` is
    remote_ios_ui_result's answer, `warnings` is train_warnings' (by default, none found), and `ios_build` is
    ios_build_verdict's ("NOT RUN" when the iPhone build job never ran, TL35). The iPhone tests count only when the run
    reported them: an answer that is neither None nor IOS_UI_NOT_ASKED. Any Swift warning counts, since make check allows
    none (TL56), and so does a passing run that left no log to read them in, since make check fails on a missing log too:
    its warnings are unknown. The train is PASSED only when every part that counts passed (the iPhone tests pass only with
    their own verdict PASSED, and an iPhone build that did not run never passes the train even when no iPhone tests were
    asked). Otherwise the verdict begins with FAILED, which readers match with startswith, and names the parts that failed
    in brackets. A train with no iPhone tests, no missing iPhone build, and nothing to say of Swift warnings keeps the Mac
    suite's verdict, plain."""
    asked = bool(interface) and interface[0] != IOS_UI_NOT_ASKED
    build_not_run = ios_build == "NOT RUN"
    # The Swift warnings' part of the verdict, or "" when they pass. A failed Mac suite's missing log adds nothing to it.
    warned = ("Swift warnings" if warnings else
              "Swift warnings unknown" if warnings is None and mac_verdict == "PASSED" else "")
    if mac_verdict == "NOT RUN" or not (asked or build_not_run or warned):
        # Nothing ran, or only the Mac suite counts: its verdict is the train's, as it always was.
        return mac_verdict
    failed = []
    if mac_verdict != "PASSED":
        failed.append("Mac suite")
    if asked and interface[0] != "PASSED":
        failed.append("iPhone tests")
    elif build_not_run:
        failed.append("iPhone build not run")
    if warned:
        failed.append(warned)
    return f"FAILED ({in_words(failed)})" if failed else "PASSED"


def counted(count, noun):
    """"1 failure", "0 failures": `count` with `noun` in the right number."""
    return f"{count} {noun}" + ("" if count == 1 else "s")


def yours_words(mac_failures, iphone_failures, compile_errors, warnings=None, iphone_not_run=None):
    """The board post's "yours:" count. `iphone_failures` is None when the run had no iPhone tests, and the words are then
    the plain "N failures" they were; otherwise the Mac's and the iPhone's failures are counted apart. `warnings`, the
    Swift warnings in the agent's files, is None when the train's build had none, and the words then leave them out.
    `iphone_not_run` is a positive int when that many of the agent's iPhone classes were in a lost job, or "unknown"
    when an iPhone job reported nothing and its classes could not be worked out safely (TL92)."""
    if iphone_failures is None:
        words = f"{counted(mac_failures, 'failure')}, {counted(compile_errors, 'compile error')}"
    else:
        iphone_part = counted(iphone_failures, "iPhone failure")
        if iphone_not_run == "unknown":
            iphone_part += " (some iPhone classes may not have run)"
        elif iphone_not_run:
            noun = "class" if iphone_not_run == 1 else "classes"
            iphone_part += f" ({iphone_not_run} iPhone {noun} did not run)"
        words = f"{counted(mac_failures, 'Mac failure')}, {iphone_part}, {counted(compile_errors, 'compile error')}"
    return words if warnings is None else f"{words}, {counted(warnings, 'Swift warning')}"


# An Executed line that counts no test. A run on GitHub whose build failed prints one ("Executed 0 tests, with 0 tests
# skipped and 0 failures ..."), where a train on this Mac prints no Executed line at all, which summarize reads as
# "no tests ran". Read as anything else, a remote train never left out the branch that broke its build: train
# 1201-2329 (December 1, 2026) blamed fr72's two files rightly and still ran nothing for its five branches (TL40).
NO_TEST_EXECUTED = re.compile(r"^Executed 0 tests\b")


def ran_no_tests(executed):
    """Whether `executed`, summarize's Executed line, says that no test ran: there was none, or it counts 0 tests."""
    return executed == "no tests ran" or bool(NO_TEST_EXECUTED.match(executed))


def summarize(output):
    """The run's verdict, its Executed line, its failures, and its compile errors. The Executed line is the last line
    that begins with "Executed ", as run-area.py and merge_shards.py print it, or "no tests ran" when there is none."""
    lines = [line.strip() for line in output.splitlines()]
    # Only a line that begins so. The failures and errors come after it, and one that names a test or a symbol with the
    # word inside (the suite has WatchedProcessSafetyTests.testAToolThatCannotBeExecutedCouldNotStart) was read as the
    # Executed line: a result then showed a FAILED line for the count, and in a build that failed, ran_no_tests did not see
    # that no test ran, so the train kept the branch that broke the build (TL40).
    executed = next((line for line in reversed(lines) if line.startswith("Executed ")), "no tests ran")
    failures = [line for line in lines if test_tries.FAILED_TEST.fullmatch(line)]
    errors = [line for line in lines if line.startswith("ERROR ")]
    crashed = any(line.startswith("CRASH") for line in lines)
    verdict = "PASSED" if lines and lines[-1].startswith("PASSED") else "FAILED"
    return verdict, executed, failures, errors, crashed


def retried_tests(output):
    """The tests a run's summary says passed on a later try ("RETRIED Class.test passed on try 2 of 3" lines),
    each as that line, so that a test which fails now and then stays visible though it does not fail the run."""
    return [l.strip() for l in output.splitlines() if l.strip().startswith("RETRIED ")]


def failure_class(line):
    """The test class a FAILED line names ("FAILED FooTests.testBar at …")."""
    match = test_tries.FAILED_TEST.fullmatch(line)
    return match.group(1) if match else ""


def failed_in(line, names):
    """Whether the FAILED `line` is in one of the `names` an agent asked for: a class named whole, or the one test
    method named as `Class/testMethod`."""
    match = test_tries.FAILED_TEST.fullmatch(line)
    return bool(match) and (match.group(1) in names or f"{match.group(1)}/{match.group(2)}" in names)


# Matches a lost iPhone job reason written by merge_ios_shards.py ("iPhone job 10 of 11 reported nothing (...)").
LOST_IOS_JOB = re.compile(r"^iPhone job (\d+) of (\d+) reported nothing\b")


def remote_train_request(train_dir):
    """The remote request dict recorded in `train_dir / command.txt`, or None when missing or unreadable."""
    try:
        text = (train_dir / "command.txt").read_text(encoding="utf-8").strip()
    except OSError:
        return None
    if not text.startswith("remote: "):
        return None
    try:
        data = json.loads(text.removeprefix("remote: "))
    except ValueError:
        return None
    return data if isinstance(data, dict) else None


def lost_ios_classes(train_dir, reasons, root=None):
    """The iPhone test classes that belonged to any iPhone job that reported nothing (TL92).

    Returns `[]` when no iPhone job reported nothing; a list of class/method names when every lost job's slice can be
    reconstructed via `ios_ui_tests.slice_for` from `train_dir / command.txt` and `root` (defaults to WORKTREE); or
    `None` when a job was lost but the deal cannot be worked out safely from what the result writer has."""
    lost_jobs = []
    for reason in reasons:
        match = LOST_IOS_JOB.match(reason)
        if match:
            lost_jobs.append((int(match.group(1)), int(match.group(2))))
    if not lost_jobs:
        return []
    tree = Path(WORKTREE if root is None else root)
    train_request = remote_train_request(train_dir)
    if not train_request or not tree.exists():
        return None
    try:
        train_classes = ios_ui_tests.wanted(train_request, tree)
    except (OSError, TypeError, ValueError):
        return None
    if not train_classes:
        return None
    times = ios_ui_tests.load_times(tree / "Scripts" / "agents" / "ios-class-times.json")
    missing = []
    for number, count in lost_jobs:
        if count < 1 or number < 1 or number > count:
            return None
        missing.extend(ios_ui_tests.slice_for(train_classes, number, count, tree, times=times))
    return list(dict.fromkeys(missing))


def classes_in_lost(asked, lost):
    """The names in `asked` (classes or `Class/testMethod`) covered by a lost job's `lost` slice."""
    lost_whole = {name for name in lost if "/" not in name}
    lost_set = set(lost)
    return [name for name in asked if name in lost_set or shard.class_of(name) in lost_whole]


def asks_all_ios_classes(request):
    """Whether `request` asks for every iPhone test class, by flag (`full`, `ios_ui`) or area (`phone`, `all`)."""
    return bool(request.get("full") or request.get("ios_ui") is True
                or any(area in ios_ui_tests.AREAS_THAT_RUN_THEM for area in request.get("areas", [])))


def selected_ios_classes(request, asked_mac, all_ios):
    """Every iPhone test class (unit and interface) `request` asked for (TL92): its explicit `ios_ui_classes`, every
    iPhone class from `ios_ui_tests.wanted` when its areas/flags run all iPhone tests (`phone`, `all`, `full`,
    `ios_ui`), and any class of `asked_mac` (from its areas or classes) that is also an iPhone test class."""
    explicit = list(request.get("ios_ui_classes", []))
    wanted = ios_ui_tests.wanted(request, WORKTREE) if asks_all_ios_classes(request) and Path(WORKTREE).exists() else []
    shared = [name for name in asked_mac if shard.class_of(name) in all_ios] if all_ios else []
    return list(dict.fromkeys(explicit + wanted + shared))


def remote_line(train_dir):
    """A summary line naming the GitHub run a remote train used, with its minutes, or
    "" for a train that ran on this Mac."""
    try:
        run = json.loads((train_dir / "remote.json").read_text())
    except (OSError, ValueError):
        return ""
    if run.get("collected"):
        # The run is an earlier train's of the same tree: no push was made, and the minutes are only this train's wait.
        line = (f"- Run on GitHub: {run['url']} (collected: the results are those of an earlier train's run of the same "
                f"tree and request; this train waited {run['minutes']} minutes for it)")
        return line + ios_from_log_note(run.get("ios_from_log"))
    line = f"- Run on GitHub: {run['url']} ({run['minutes']} minutes from the push to its end)"
    return line + rerun_note(run.get("rerun")) + ios_from_log_note(run.get("ios_from_log"))


def ios_from_log_note(jobs):
    """What the summary adds when a passing iPhone job's results were read from its log after a missed upload (TL45)."""
    if not jobs:
        return ""
    return f"\n- iPhone results read from the job's log (its artifact was missing): {', '.join(jobs)}"


def rerun_note(rerun):
    """What the summary adds when GitHub gave some jobs no runner (github_run.rerun_lost_jobs): which jobs were lost, and
    whether the run was re-run once, a job was lost again, GitHub refused the re-run, or the run was not re-run because
    other jobs had failed (a re-run would have run them again). "" when no job was lost."""
    if not rerun:
        return ""
    lost = '; '.join(rerun['lost'])
    if rerun.get("failed"):
        return (f"\n- Jobs lost to GitHub's runner shortage, not re-run, since other jobs failed and a re-run would have run "
                f"them again: {lost} (failed: {'; '.join(rerun['failed'])})")
    if rerun.get("refused"):
        return f"\n- Jobs lost to GitHub's runner shortage, not re-run (GitHub refused: {rerun['refused']}): {lost}"
    note = f"\n- Jobs lost to GitHub's runner shortage and re-run once: {lost}"
    if rerun.get("lost_again"):
        note += f"; lost again, not re-run a second time: {'; '.join(rerun['lost_again'])}"
    return note


def write_result(agent, text, written):
    """Writes `text` to `RESULTS / f"{agent}.md"`, appending when the same train has already written another branch
    for `agent` (tracked in `written`) so two branches of one agent never overwrite each other (TL72)."""
    path = RESULTS / f"{agent}.md"
    if agent in written:
        path.write_text(path.read_text() + "\n" + text)
    else:
        path.write_text(text)
        written.add(agent)
    return path


def allocate_train_dir(now=None):
    """Creates and returns `(train_id, train_dir)` under `TRAINS`, appending `-2`, `-3`, ... when a train already
    claimed that minute's folder so two trains started in the same minute never share one (TL72)."""
    TRAINS.mkdir(parents=True, exist_ok=True)
    base_id = (datetime.now() if now is None else now).strftime("%m%d-%H%M")
    suffix = 1
    while True:
        train_id = base_id if suffix == 1 else f"{base_id}-{suffix}"
        train_dir = TRAINS / train_id
        try:
            train_dir.mkdir(exist_ok=False)
            return train_id, train_dir
        except FileExistsError:
            suffix += 1


def result_post(train_id, verdict, yours, ios_note, result_path, executed):
    """The board post that tells an agent its train's result: the whole train's verdict and what is the agent's own, then
    the result file, then the Executed line, which goes last because the board's limit cuts the end off."""
    return fit_topic(f"train {train_id}: {verdict}; yours: {yours}{ios_note}; see {result_path}; {executed}")


def report(train_id, base, merged, conflicts, output, train_dir, census=None, broken=(), taken_back=()):
    """Writes each agent's result and posts it to them on the board. `broken`
    holds the branches without_broken_branches left out, each as (request,
    the compile errors in its files), and `taken_back` the requests it merged
    after all, having left them out for a conflict with a branch that broke
    the build."""
    mac_verdict, executed, failures, errors, crashed = summarize(output) if merged else ("NOT RUN", "", [], [], False)
    remote = remote_line(train_dir)
    interface = remote_ios_ui_result(train_dir) if remote else None
    # The Swift warnings in the build: make check allows none, so neither does a train (TL56).
    warnings = train_warnings(train_dir) if merged else None
    # The whole train's verdict counts the iPhone tests (TL23), an iPhone build that did not run (TL35), and the Swift
    # warnings too; the Mac suite's own stays on its own line.
    ios_build = ios_build_verdict(census)
    verdict = train_verdict(mac_verdict, interface, warnings, ios_build)
    RESULTS.mkdir(parents=True, exist_ok=True)
    written = set()
    summary = [f"# Train {train_id}", "", f"- Base: {base}",
               f"- Merged: {', '.join(r['branch'] + ' (' + r['agent'] + ')' for r in merged) or 'none'}",
               f"- Verdict: {verdict}", f"- Mac suite verdict: {mac_verdict}", f"- {executed}", f"- Crash: {'yes' if crashed else 'no'}",
               f"- Log: {train_dir / 'run.log'}"]
    if merged:
        summary += [warnings_line(warnings)]
    if remote:
        summary += [remote]
    if census:
        ios_label, ios_file = ios_label_and_file(census, train_dir)
        summary += [f"- {ios_label}: {census[0]} ({ios_file})"]
    interface_line = ios_ui_line(interface)
    if interface_line:
        summary += [interface_line]
    # The tests that passed only on a later try, the Mac suite's and the iPhone's: shown, so that one that fails now and
    # then is seen, though it does not fail the train.
    retried = retried_tests(output)
    retried_ui = remote_ios_retried(train_dir) if interface_line else []
    # Each app's size, when a request asked for it: the headlines, then the details beneath, the iPhone's and then the Mac's,
    # each under its own label.
    size_headlines, size_details = remote_ios_size_lines(train_dir)
    summary += [f"- iPhone app size: {line}" for line in size_headlines]
    summary += [f"  - {line}" for line in size_details]
    mac_headlines, mac_details = mac_size_lines(train_dir, any(r.get("mac_size") for r in merged), bool(remote))
    summary += [f"- Mac app size: {line}" for line in mac_headlines]
    summary += [f"  - {line}" for line in mac_details]
    summary += [""]
    if errors:
        summary += ["## Compile errors", *[f"- {e}" for e in errors], ""]
    if warnings:
        summary += ["## Swift warnings", *[f"- {w}" for w in warnings], ""]
    if failures:
        summary += ["## Failures", *[f"- {f}" for f in failures], ""]
    passed_retry, skipped_retry = test_tries.split_retried(retried)
    passed_ui, skipped_ui = test_tries.split_retried(retried_ui)
    if passed_retry:
        summary += ["## Passed on a later try", *[f"- {r}" for r in passed_retry], ""]
    if skipped_retry:
        summary += ["## Skipped on a later try", *[f"- {r}" for r in skipped_retry], ""]
    if interface_line and interface[2]:
        summary += ["## iPhone test failures", *[f"- {f}" for f in interface[2]], ""]
    if passed_ui:
        summary += ["## iPhone tests passed on a later try", *[f"- {r}" for r in passed_ui], ""]
    if skipped_ui:
        summary += ["## iPhone tests skipped on a later try", *[f"- {r}" for r in skipped_ui], ""]
    for agent, (request, files) in conflicts.items():
        summary += [f"## Left out: {request['branch']} ({agent}) conflicts in", *[f"- {f}" for f in files], ""]
    for request, mine in broken:
        summary += [f"## Left out: {request['branch']} ({request['agent']}) broke the build "
                    f"(log: {train_dir / request['build_log']})",
                    *[f"- {e}" for e in mine], ""]
    for request in taken_back:
        summary += [f"## Taken back: {request['branch']} ({request['agent']}) first conflicted with a branch that "
                    f"broke the build, and merged cleanly without it", ""]
    (train_dir / "summary.md").write_text("\n".join(summary))

    all_ios = set(ios_ui_tests.all_classes(WORKTREE)) if interface_line and Path(WORKTREE).exists() else set()
    lost_ios = lost_ios_classes(train_dir, interface[3]) if interface_line else []
    for request in merged:
        agent = request["agent"]
        # Include every Mac class from the request's areas as well as its named classes (TL92).
        asked_mac = selected_classes(request.get("areas", []), request.get("classes", []))
        mine = [f for f in failures if failed_in(f, asked_mac)]
        touched = changed_files(base, request["head"])
        my_errors = errors_in_branch(errors, base, request["head"])
        lines = [f"# {agent}: train {train_id}", "", f"- Your branch: {request['branch']} at {request['head'][:8]}",
                 f"- Verdict of the whole train: {verdict}", f"- Mac suite verdict: {mac_verdict}", f"- {executed}",
                 f"- Failures in the classes you asked for: {len(mine)}", *[f"  - {f}" for f in mine],
                 f"- Compile errors in files your branch changes: {len(my_errors)}", *[f"  - {e}" for e in my_errors],
                 warnings_line(warnings)]
        # The train's Swift warnings in this branch's files; every one is in the summary.
        my_warnings = warnings_in_files(warnings or [], touched)
        if warnings:
            lines += [f"- Swift warnings in files your branch changes: {len(my_warnings)}",
                      *[f"  - {w}" for w in my_warnings]]
        # Tests of the train that passed or skipped on a later try: shown under separate headings (TL78).
        lines += [f"- Passed on a later try: {len(passed_retry)}", *[f"  - {r}" for r in passed_retry]]
        if skipped_retry:
            lines += [f"- Skipped on a later try: {len(skipped_retry)}", *[f"  - {r}" for r in skipped_retry]]
        if any(request is other for other in taken_back):
            lines[2:2] = ["- Your branch first conflicted with a branch that broke the build, so it was left out; "
                          "the train then built again without that branch and your branch merged cleanly.", ""]
        if remote:
            lines += [remote]
        explicit_ui = list(request.get("ios_ui_classes", []))
        asked_ui = selected_ios_classes(request, asked_mac, all_ios) if interface_line else explicit_ui
        # The failures in the iPhone test classes this agent asked for, named as the Mac's failures are.
        mine_ui = [f for f in interface[2] if failed_in(f, asked_ui)] if interface_line else []
        iphone_not_run = None
        if interface_line:
            lines += [interface_line]
            if asked_ui:
                lines += [f"- Failures in the iPhone test classes you asked for: {len(mine_ui)}",
                          *[f"  - {f}" for f in mine_ui]]
                if lost_ios is None:
                    iphone_not_run = "unknown"
                    lines += ["- iPhone test classes you asked for may not have run: an iPhone job reported nothing, "
                              "and which classes were in it could not be worked out"]
                elif lost_ios:
                    mine_ui_not_run = classes_in_lost(asked_ui, lost_ios)
                    if mine_ui_not_run:
                        iphone_not_run = len(mine_ui_not_run)
                        lines += [f"- iPhone test classes you asked for that did not run (their job reported nothing): "
                                  f"{len(mine_ui_not_run)}", *[f"  - {name}" for name in mine_ui_not_run]]
            # The iPhone tests that passed or skipped on a later try, told to every agent, as the Mac suite's are.
            lines += [f"- iPhone tests passed on a later try: {len(passed_ui)}", *[f"  - {r}" for r in passed_ui]]
            if skipped_ui:
                lines += [f"- iPhone tests skipped on a later try: {len(skipped_ui)}", *[f"  - {r}" for r in skipped_ui]]
        elif explicit_ui or asks_all_ios_classes(request):
            asked_text = ", ".join(explicit_ui) if explicit_ui else "all of them"
            lines += [f"- iPhone test classes you asked for ({asked_text}) did not run: only GitHub's "
                      f"iPhone job runs them, and this train did not use it, or it reported nothing"]
        ios_note = ""
        if census:
            # The census's paths are repository-relative, as `touched` is.
            my_ios = [e for e in census[1] if e.split(":", 1)[0] in touched]
            lines += [f"- {ios_label}: {census[0]}",
                      f"- iOS errors in files your branch changes: {len(my_ios)}", *[f"  - {e}" for e in my_ios[:30]]]
            if len(my_ios) > 30:
                lines += [f"  - … and {len(my_ios) - 30} more, in {ios_file}"]
            ios_note = "; iPhone build NOT RUN" if ios_build == "NOT RUN" else f"; iOS errors in your files: {len(my_ios)}"
            if runner_module_cache.stale_cache_only(census[1]):
                # The board post is what an agent reads first, so it says whose fault the iPhone build's failure is.
                ios_note += "; the iPhone build failed for the runner's stale module cache, not for your code"
        # Each app's size headlines; the details stay in the train's summary, which a measured size points to.
        for label, headlines, details in (("iPhone app size", size_headlines, size_details),
                                          ("Mac app size", mac_headlines, mac_details)):
            lines += [f"- {label}: {line}" for line in headlines]
            if details:
                lines += [f"  - the biggest files and libraries: {train_dir / 'summary.md'}"]
        not_run = runner_skips.not_run_lines(request.get("not_run", []))
        if not_run:
            lines += [*not_run, RUN_ON_THE_MAC]
        lines += [f"- Names left out, unknown to run-area.py on the merged tree: "
                  f"{', '.join(request.get('dropped', [])) or 'none'}",
                  f"- Every failure and error in the train: {train_dir / 'summary.md'}", ""]
        write_result(agent, "\n".join(lines), written)
        if request.get("not_run"):
            ios_note += f"; {len(request['not_run'])} of what you asked for NOT RUN on GitHub (see your result)"
        post(agent, result_post(train_id, verdict, yours_words(len(mine), len(mine_ui) if interface_line else None,
                                                               len(my_errors), len(my_warnings) if warnings else None,
                                                               iphone_not_run=iphone_not_run),
                                ios_note, short_path(RESULTS / (agent + ".md")), executed))
    for agent, (request, files) in conflicts.items():
        write_result(agent,
            f"# {agent}: train {train_id}\n\n- {request['branch']} was left out: it conflicts with the base "
            f"or a branch merged before it, in:\n" + "".join(f"  - {f}\n" for f in files) +
            "- Rebase it onto the base, or ask the orchestrator, then request again.\n", written)
        post(agent, f"train {train_id}: {request['branch']} LEFT OUT; see {short_path(RESULTS / (agent + '.md'))}; "
                    f"conflicts in {', '.join(Path(f).name for f in files)}")
    report_broken(train_id, train_dir, broken, written)
    print("\n".join(summary))


def report_broken(train_id, train_dir, broken, written=None):
    """Give each excluded branch its own compile errors even if the retry never ran."""
    if written is None:
        written = set()
    for request, mine in broken:
        agent = request["agent"]
        build = "first build" if request["build_log"] == "run-with-all.log" else "retry"
        write_result(agent,
            f"# {agent}: train {train_id}\n\n- Your branch: {request['branch']} at {request['head'][:8]}\n"
            f"- The train's {build} failed to compile, with errors in files your branch changes. "
            "The train left your branch out.\n" + "".join(f"  - {e}\n" for e in mine) +
            f"- Build log: {train_dir / request['build_log']}\n"
            "- Fix the errors, then request again.\n", written)
        post(agent, f"train {train_id}: {request['branch']} LEFT OUT, {counted(len(mine), 'compile error')} in your files; "
                    f"see {short_path(RESULTS / (agent + '.md'))}")


def requeue(train_dir, excluded, lost_runner=False):
    """Restore the old queue order, leaving even superseded copies of excluded requests in the train's archive.
    When `lost_runner` is True, each requeued request's `lost_runner_requeues` count is raised by one so a runner
    outage cannot loop the same request forever (TL54)."""
    QUEUE.mkdir(parents=True, exist_ok=True)
    loaded = [(path, json.loads(path.read_text())) for path in sorted((train_dir / "requests").glob("*.json"))]
    counts = {}
    if lost_runner:
        # Keep the highest count for each (agent, branch) so an older superseded file cannot lower it.
        for _, request in loaded:
            key = request_key(request)
            counts[key] = max(counts.get(key, 0), int(request.get("lost_runner_requeues", 0)))
    for path, request in loaded:
        key = request_key(request)
        if excluded and key in excluded:
            continue
        if lost_runner:
            request["lost_runner_requeues"] = counts[key] + 1
            path.write_text(json.dumps(request, indent=2))
        path.rename(QUEUE / path.name)


def give_up_remote(train_id, train_dir, requests, reason, broken=(), lost_runner=False):
    """Ends a remote train whose push or run failed, leaving nothing half done:
    requests without known compile errors go back in the queue, each agent is told, and
    the orchestrator gets a notice, and a second one naming the branches left out for
    compile errors when there are any. A branch pushed to TestBuild stays there, which
    is harmless; the next push replaces it."""
    excluded = {request_key(request) for request, _ in broken}
    waiting = [request for request in requests if request_key(request) not in excluded]
    requeue(train_dir, excluded, lost_runner=lost_runner)
    (train_dir / "remote-failure.txt").write_text(reason + "\n")
    RESULTS.mkdir(parents=True, exist_ok=True)
    written = set()
    for request in waiting:
        agent = request["agent"]
        write_result(agent,
            f"# {agent}: train {train_id}\n\n- Your branch: {request['branch']} at {request['head'][:8]}\n"
            f"- The train could not test it: the run on GitHub failed ({reason}).\n"
            "- Your request is back in the queue and goes with the next train. You need not ask again.\n", written)
        post(agent, f"train {train_id}: the run on GitHub failed, so your request waits for the next train; "
                    f"see {short_path(RESULTS / (agent + '.md'))}")
    # Append the compile errors alongside any waiting branch of the same agent rather than overwriting it (TL72).
    report_broken(train_id, train_dir, broken, written)
    message = (f"build-train: remote train {train_id} failed ({reason}); "
               f"{counted(len(waiting), 'request')} queued for the next train")
    print(message)
    post("orchestrator", message, tag="notice")
    if broken:
        # A failed train writes no summary.md, so this is where the orchestrator learns which branches it left out
        # for their compile errors. A notice of its own, since the first one's reason can fill the board's limit.
        left_out = (f"build-train: remote train {train_id} left out for compile errors, not queued again: "
                    + ", ".join(f"{request['branch']} ({request['agent']})" for request, _ in broken))
        print(left_out)
        post("orchestrator", left_out, tag="notice")


def run_one_train(args):
    """Runs one train now, if anything waits, and says what happened: "none" (nothing
    waited), "skipped" (no disk, or the heavy-work lock stayed busy), "busy" (another
    train is running), "failed" (a remote train's push or run failed, and requests
    without known compile errors went back in the queue), or "ran". The requests
    wait in the queue after "skipped" and "busy" (the train never took them) and
    after "failed" (all but those left out for compile errors, give_up_remote).

    With `args.remote` the tests run on GitHub Actions (remote_run_tests): the train
    still merges here, but it loads this Mac with a merge and a push only, so it takes
    no heavy-work lock and skips the disk check and the iOS census (its run builds the iPhone app on GitHub instead)."""
    remote = getattr(args, "remote", False)
    waiting = list(QUEUE.glob("*.json")) if QUEUE.exists() else []
    if not waiting:
        print("build-train: nothing waits")
        return "none"
    if not remote and free_gigabytes() < MIN_FREE_GB:
        print(f"build-train: only {free_gigabytes()} GB free; this train waits for the next")
        post("orchestrator", f"build-train: skipped a train, only {free_gigabytes()} GB free", tag="notice")
        return "skipped"
    if not take_lock():
        print("build-train: a train is running")
        return "busy"
    try:
        def on_wait(holder):
            holder = holder or {}
            set_state(f"waiting for the heavy-work lock, held by {holder.get('name', '?')}")
            post("orchestrator", f"build-train: a train waits for the heavy-work lock, held by "
                                 f"{holder.get('name', '?')} since {holder.get('since', '?')}", tag="notice")
        set_state("starting" if remote else "waiting for the heavy-work lock")
        # One heavy job at a time, as the user asked: the train waits its turn,
        # first in line, and never runs beside another heavy job. A remote train
        # builds nowhere near this Mac, so it takes no part in that queue.
        gate = (contextlib.nullcontext(True) if remote
                else heavy_lock.held("build-train", LOCK_WAIT_MINUTES * 60, on_wait, first=True))
        with gate as taken:
            if not taken:
                holder = heavy_lock.owner() or {}
                message = (f"build-train: the heavy-work lock stayed busy for {LOCK_WAIT_MINUTES} minutes, held by "
                           f"{holder.get('name', '?')} since {holder.get('since', '?')}; "
                           f"its requests wait for the next train")
                print(message)
                post("orchestrator", message, tag="notice")
                return "skipped"
            # The requests are taken only now, so those made while the train
            # waited for the lock go with it.
            train_id, train_dir = allocate_train_dir()
            set_state(f"train {train_id}: merging")
            requests = take_requests(train_dir)
            runner = remote_run_tests if remote else run_tests
            # A remote failure can happen on the first attempt or after several compile failures.
            broken = []
            try:
                prepare_worktree(args.base, train_id)
                with open(train_dir / "merge.log", "w") as log:
                    merged, conflicts = merge_requests(requests, log)
                if merged and regenerate_project():
                    git("add", "TextMouth.xcodeproj", cwd=WORKTREE)
                    git("commit", "-q", "-m", f"Regenerate the project for train {train_id}", cwd=WORKTREE)
                output, census, taken_back = "", None, []
                if merged:
                    set_state(f"train {train_id}: building and testing "
                              + ", ".join(f"{r['branch']} ({r['agent']})" for r in merged))
                    output = runner(merged, train_dir)
                    # The compiler stops at the first files it can't build, so a second
                    # broken branch shows only once the first is out: on November 7 one
                    # such branch kept every agent's tests from running. So retry, up
                    # to three times, while each pass finds branches to leave out.
                    # (A remote train's retry runs on GitHub again.)
                    for _ in range(3):
                        merged, conflicts, more, back = without_broken_branches(
                            args.base, train_id, train_dir, merged, conflicts, output, requests)
                        if not more:
                            break
                        # Record the compiler's verdict before a failed push or download can interrupt the retry.
                        broken += more
                        taken_back += back
                        output = runner(merged, train_dir) if merged else ""
                    # A branch taken back may itself have broken a later build.
                    taken_back = [request for request in taken_back if any(request is other for other in merged)]
                    # A train on this Mac counts the iOS errors with a census here; a remote train keeps clear
                    # of that and reports the iPhone build its run made on GitHub, if the run made one.
                    census = remote_ios_result(train_dir) if remote else ios_census(train_dir)
            except github_run.RemoteFailure as failure:
                give_up_remote(train_id, train_dir, requests, str(failure), broken,
                               lost_runner=isinstance(failure, LostRunnerFailure))
                return "failed"
        report(train_id, args.base, merged, conflicts, output, train_dir, census, broken, taken_back)
    finally:
        release_lock()
    return "ran"


def command_run(args):
    """Runs one train now, if anything waits; returns 0 when it ran, had nothing
    to do, gave up waiting for the heavy-work lock (its requests then wait), or
    could not finish a remote run (its requests then wait too)."""
    run_one_train(args)
    return 0


def next_train_time(args, now, queue_times, not_before=0, now_times=()):
    """When the loop's next train should leave, or None when none should yet.

    By default the schedule is clock time: the next whole multiple of `--every`
    minutes, so trains leave on the hour. With `--soon MINUTES` (remote only), a train
    leaves MINUTES after the oldest waiting request was made (`queue_times`, their
    times in seconds), or at once if that has passed, and None means no request
    waits. Either way it never leaves before `not_before`, which a failed remote
    train sets so that the loop does not ask a broken GitHub every few minutes.

    A waiting request made with `--now` (`now_times`, its time, a subset of `queue_times`) ends the `--soon` wait: the
    train leaves at once, or at `not_before` after a failed one. Without `--soon` the clock rules and `--now` does not
    change it, as a train on this Mac stays hourly. A train that is running has the loop busy, so the next train
    leaves, as soon as that one ends, by this same rule."""
    if args.soon:
        if not queue_times:
            return None
        if now_times:
            return max(not_before, now)
        return max(min(queue_times) + args.soon * 60, not_before, now)
    period = args.every * 60
    return max((int(now // period) + 1) * period, not_before)


def waiting_times(only_now=False):
    """The times, in seconds, at which the waiting requests were made; with `only_now`, only those of requests made
    with `--now`."""
    paths = QUEUE.glob("*.json") if QUEUE.exists() else []
    if only_now:
        paths = [path for path in paths if requested_now(path)]
    return [path.stat().st_mtime for path in paths]


def requested_now(path):
    """Whether the queued request file `path` was made with `--now` (an unreadable file was not)."""
    try:
        return json.loads(path.read_text()).get("now") is True
    except (OSError, ValueError, AttributeError):
        return False


def command_loop(args):
    """Runs a train every `--every` minutes, at whole multiples of that period (on
    the hour for the default 60, on the hour and the half hour for 30), for
    `--hours` hours. A train still running at its successor's time makes that
    one wait for the next multiple, so trains never overlap.

    With `--remote` the trains run on GitHub. With `--remote --soon MINUTES` the loop
    stops keeping the clock: a train leaves MINUTES after a request comes, since a
    remote train costs this Mac nothing (the default stays the hour). After a remote
    train fails, the next waits REMOTE_RETRY_MINUTES."""
    if args.soon and not args.remote:
        print("build-train: --soon needs --remote: a train on this Mac takes its turn on the hour", file=sys.stderr)
        return 2
    deadline = time.time() + args.hours * 3600
    not_before = 0
    while time.time() < deadline:
        due = next_train_time(args, time.time(), waiting_times(), not_before, waiting_times(only_now=True))
        NEXT.parent.mkdir(parents=True, exist_ok=True)
        if due is None:
            NEXT.write_text(f"within {args.soon:g} minutes of a request\n")
            time.sleep(min(SOON_POLL_SECONDS, max(0, deadline - time.time())))
            continue
        NEXT.write_text(datetime.fromtimestamp(due).strftime("%H:%M") + "\n")
        # Sleep in short slices, so that a `--now` request made meanwhile ends the wait at once.
        while time.time() < due:
            time.sleep(min(SOON_POLL_SECONDS, max(0, due - time.time())))
            if args.soon and waiting_times(only_now=True):
                due = min(due, next_train_time(args, time.time(), waiting_times(), not_before, waiting_times(only_now=True)))
        outcome = run_one_train(args)
        # Requests that still wait after a train that did not run must not make the
        # loop try again at once: a failed remote train waits longer than a busy one.
        if outcome == "failed":
            not_before = time.time() + REMOTE_RETRY_MINUTES * 60
        elif outcome in ("busy", "skipped"):
            not_before = time.time() + BUSY_RETRY_SECONDS
        sys.stdout.flush()
    NEXT.unlink(missing_ok=True)
    print("build-train: the loop ended")
    return 0


def main(argv):
    """Parses the command line and runs the command."""
    parser = argparse.ArgumentParser(prog="build-train.py", description=__doc__.splitlines()[0])
    sub = parser.add_subparsers(dest="command", required=True)
    request = sub.add_parser("request", help="queue a branch to test")
    request.add_argument("--agent", required=True)
    request.add_argument("--branch", required=True)
    request.add_argument("--classes", default="")
    request.add_argument("--areas", default="")
    request.add_argument("--note", default="")
    request.add_argument("--anyway", action="store_true",
                         help="queue a deliberate break even when the requested commit fails source rules")
    request.add_argument("--now", action="store_true", help="leave at once, not after the --soon wait (or as soon as the running train ends); other waiting requests ride along. Meant for a retry of ONE failing class or method with no --areas; a run that covers areas should wait and batch (with --areas, one line says the batching was skipped)")
    request.add_argument("--ios-size", action="store_true", help="have the train's run on GitHub also build the iPhone app for a device (Release, unsigned) and measure it: the app, the IPA, the App Store download, the biggest files, the libraries (12 to 18 minutes, in the size job beside the other jobs)")
    request.add_argument("--mac-size", action="store_true", help="have the train's run on GitHub also build the Mac app as it ships (make release: every size setting, Xcode's ad hoc signature only, a link map) and measure it: the app, the biggest files, the executable by library (an estimated 20 to 35 minutes, in the size job beside the other jobs)")
    sub.add_parser("status", help="show waiting requests and the next train")
    run = sub.add_parser("run", help="run one train now")
    run.add_argument("--base", default=DEFAULT_BASE)
    run.add_argument("--remote", action="store_true", help="run the tests on GitHub Actions (a push to TestBuild) instead of on this Mac: no heavy-work lock, and the iPhone app is built on GitHub too, not counted in a census here")
    loop = sub.add_parser("loop", help="run a train on a schedule")
    loop.add_argument("--every", type=int, default=60)
    loop.add_argument("--hours", type=float, default=12)
    loop.add_argument("--base", default=DEFAULT_BASE)
    loop.add_argument("--remote", action="store_true", help="run the tests on GitHub Actions (a push to TestBuild) instead of on this Mac: no heavy-work lock, and the iPhone app is built on GitHub too, not counted in a census here")
    loop.add_argument("--soon", type=float, default=0, metavar="MINUTES",
                      help="with --remote: leave MINUTES after a request comes, not on the hour")
    args = parser.parse_args(argv)
    return {"request": command_request, "status": command_status,
            "run": command_run, "loop": command_loop}[args.command](args)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
