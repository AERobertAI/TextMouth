"""shared_list.py: a list of test parts that several GitHub Macs work through together (TL95).

A request sent by hand may hold a list of parts, the most important first, and nothing else:

    {"list_jobs": 3,
     "list": [{"name": "speed", "kind": "speed"},
              {"name": "sheets", "kind": "voiceover", "minutes": 100, "request": {...}, "slice": [2, 4]},
              {"name": "settings", "kind": "mac-tests", "minutes": 40, "request": {"classes": ["ConfigSyncTests"]}}]}

`list_jobs` is how many Macs are asked for at once. A part has a `name`, a `kind` (KINDS), at most `minutes` to run, the
`request` that its kind's script reads in place of the run's own, and the `slice` [I, N] of that request it does.

**How the jobs tell each other what is taken.** By small files that they upload as artifacts of the run, its marks. No upload is
refused because another job was first: GitHub takes the same name from two jobs of a run, though the action's page says otherwise
(run 51634836500, December 24, 2026). So a job announces, waits, and looks:

1. it reads all marks, chooses the first part that nobody has done or has, and uploads a claim to it under a name of its own;
2. it waits 20 seconds (.github/actions/next-part) and reads all marks again;
3. the earliest claim has the part (`holder`), by the time in it and then by the job's number. The jobs that claimed the part see
   the same claims, so they agree, even if their clocks don't. Whoever hasn't got it chooses again.

A job whose own claim didn't come up doesn't see it either, and tries again. When a part is done and its results are uploaded,
another mark says so. All that needs no permission beyond reading the repository, since an action reads and writes the artifacts
of its own run without one.

**What remains.** A job can miss an earlier claim when it looks: the claim took longer to come up than the job waited, or the
download brought only some of the marks. Then both jobs do the part. That costs its minutes on a second Mac, and never a result.

**A part whose Mac was lost.** A claim says until when its job can have the part. Once that time is over without a mark that the
part is done, another job claims it with the next number (its `turn`). So do the jobs of a run that was started again, at
once, since none of the earlier attempt's jobs still runs. Nobody waits for that: a job with nothing to do ends, and the sender asks
again for what is missing (github_run.run_list).

**Parts that are added while the list runs.** The sender pushes the longer list to the branch that the run came from, as a letter to
the run, in a commit whose message says [skip ci], so that GitHub starts no run for it and the running one goes on. Each job looks
there before it chooses a part (`from_letter`). The jobs may read it at different times, so a letter only adds: a part keeps its name,
its content and its version (`version`, the commit it is done with) for the whole run. The claims do the rest, as for every part.

The same module serves all three sides: the plan (plan_shards.py), the job (runner_list.py), and the sender (github_run.py).
Python 3 standard library only, and importing it leaves no __pycache__ folder.
"""
import contextlib
import datetime
import json
import os
import re
import sys
from pathlib import Path
from typing import NamedTuple

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))

# The request's two keys. A request with a list holds no other, since nothing else of it would run.
LIST_KEY, JOBS_KEY = "list", "list_jobs"
# The keys of a part.
PART_KEYS = frozenset({"name", "kind", "minutes", "request", "slice", "version"})
# The key of a letter that says which run it is for, and the branch that letters come by. Only who may write to the repository can push.
MAIL_KEY, MAILBOX = "mail_to", "refs/heads/TestBuild"
# The key of a letter that ends its run: it lists the parts at work alone, and the Macs begin no other (TL112).
END_KEY = "list_ends"
# The kinds of parts, and how many minutes one takes at most unless it says so itself (runner_list.py has their commands):
#   speed         how fast the Mac is (probes/machine-speed.swift), about two minutes;
#   voiceover     a place of the VoiceOver bench (runner_voiceover_focus.py), whose job had 100 minutes in tests.yml;
#   mac-tests     what run-on-runner.py does with the part's request, such as the classes it names;
#   iphone-tests  the iPhone app's build (20 minutes at most) and run-ios-ui-tests.py (54), with the part's request;
#   sound-restarts  measures whether repeated coreaudiod restarts stop an iPhone simulator from booting (runner_sound_restarts.py, TL103);
#   practice      waits for the request's "seconds". A list of nothing else runs on Linux, where machines are plenty, to try
#                 the list itself. With "lost" in its request, its first so many turns end as if their machine were lost
#                 (is_lost_on_purpose).
KINDS = {"speed": 15, "voiceover": 100, "mac-tests": 85, "iphone-tests": 80, "sound-restarts": 60, "practice": 2}
# The key by which a request asks for the VoiceOver bench (its REQUEST_KEY; not every commit has the bench).
BENCH_KEY = "voiceover_focus"
# The kinds whose script reads a request of the part's own.
WITH_REQUEST = frozenset({"voiceover", "mac-tests", "iphone-tests", "practice"})
# Those whose request says which test classes run (dealt_classes.py).
WITH_CLASSES = frozenset({"mac-tests", "iphone-tests"})
# How long a job goes on taking parts, in minutes: one is begun only if its own minutes still fit. GitHub ends a job after 6
# hours; the difference holds what comes before the first part and after the last (tests.yml's limit for the job).
LIST_MINUTES = 330
# The most minutes a part may ask for: fewer than a job has, since some pass before it gets one (a download, races that are lost).
MOST_MINUTES = 300
# The most parts a list may have. Each round of the job (tests.yml) uses up one turn of one part, done here or lost to
# another job, so there are more rounds than this.
MOST_PARTS = 20
# The most macOS jobs a free account runs at once (GitHub's limit).
MOST_JOBS = 5
# How much longer than its own minutes a job may have a part before another takes it for lost, in minutes: the Mac is made ready
# before the part, its command is stopped gently, and its results are uploaded.
MARGIN_MINUTES = 15
# A part's name is also the name of artifacts, folders and files.
NAME = re.compile(r"[a-z0-9]+(-[a-z0-9]+)*")
LONGEST_NAME = 40
# The artifacts that are marks.
MARKS_PATTERN = "mark-*"
# What a part's results folder says about it: its verdict, its minutes, and what ran before it.
PART_FILE = "part.json"
# The verdict when an iPhone part's simulator could not be made ready, so no test ran (TL103).
NO_SIMULATOR = "NO SIMULATOR"
# The runners a list's jobs ask for.
MAC_RUNNER, PRACTICE_RUNNER = "xcode-27", "ubuntu-24.04"
# The names of a list's jobs on GitHub (tests.yml), each of which is a Mac of its own.
JOB_NAME = re.compile(r"work through the list \(job (\d+) of \d+\)$")
# How many minutes each Mac of a new run needs for its first build before its first part's tests run (TL108).
FIRST_BUILD_MINUTES = 10
# How many minutes sooner a new run must finish all that is left before the sender ends a run that GitHub gave too few Macs
# (TL112). The estimate counts each part's most minutes, and the new run may get too few Macs as well, so a small gain isn't
# worth giving up the Macs at hand.
END_GAIN_MINUTES = 30
# A unit candidate first builds the iPhone app and its tests with the release's settings, which took 71 minutes on a slow Mac. The
# build gets the part's minutes but for the last UNIT_REST_MINUTES, which the simulator and the tests need (runner_list.py).
UNIT_BUILD_MINUTES, UNIT_REST_MINUTES = 90, 60


class ActiveMac(NamedTuple):
    """One Mac still alive in a running list: minutes left on its current part (0 if idle/queued), minutes left of
    LIST_MINUTES from now, its job's number, and the name of the part it is at ("" for none)."""

    busy: float
    left: float
    number: int = 0
    part: str = ""


class MailDecision(NamedTuple):
    """Whether added parts finish sooner if mailed to the running jobs or kept for the next run (TL108), with both
    estimated finish times in minutes from now."""

    mail: bool
    mailed_minutes: float
    kept_minutes: float


class Part(NamedTuple):
    """One part of a list (see the module's docstring)."""

    name: str
    kind: str
    minutes: int
    request: dict
    slice: tuple
    # The commit it is done with, or "" for the run's own.
    version: str = ""


def is_count(value, least, most):
    """Whether `value` is a whole number from `least` to `most` (a truth value is none)."""
    return isinstance(value, int) and not isinstance(value, bool) and least <= value <= most


def read_part(entry):
    """The Part that `entry`, an item of the request's list, describes; ValueError says what is wrong with it."""
    if not isinstance(entry, dict) or not isinstance(entry.get("name"), str):
        raise ValueError(f"a part must be an object with a name, not {entry!r}")
    name, kind = entry["name"], entry.get("kind")
    if not NAME.fullmatch(name) or len(name) > LONGEST_NAME:
        raise ValueError(f"{name!r} is no name for a part: small letters, digits, and single hyphens, {LONGEST_NAME} at most")
    if not isinstance(kind, str) or kind not in KINDS:
        raise ValueError(f"{name}: the kind is {kind!r}, not one of {', '.join(KINDS)}")
    if not set(entry) <= PART_KEYS:
        raise ValueError(f"{name}: a part has no {', '.join(sorted(set(entry) - PART_KEYS))}")
    minutes = entry.get("minutes", KINDS[kind])
    if not is_count(minutes, 1, MOST_MINUTES):
        raise ValueError(f"{name}: minutes must be a whole number from 1 to {MOST_MINUTES}, not {minutes!r}")
    request = entry.get("request", {})
    if not isinstance(request, dict) or bool(request) != (kind in WITH_REQUEST):
        raise ValueError(f"{name}: a part of the kind {kind} {'needs' if kind in WITH_REQUEST else 'takes no'} request")
    share = entry.get("slice", [1, 1])
    if not isinstance(share, list) or len(share) != 2 or not is_count(share[1], 1, 99) or not is_count(share[0], 1, share[1]):
        raise ValueError(f"{name}: slice must be [I, N], the I-th of N, not {share!r}")
    # Keep the optimized suites whole. Only the longer Debug interface suite is divided among Macs.
    if "candidate" in request:
        choice = request["candidate"]
        allowed = {"mac-tests": ("mac",), "iphone-tests": ("unit", "interface")}
        if len(request) != 1 or choice not in allowed.get(kind, ()) or (choice != "interface" and share != [1, 1]):
            raise ValueError(f"{name}: a candidate needs the whole Mac or iPhone unit suite, or a share of the interface suite")
    # A Mac would do each test once and say nothing of it (TL149).
    if "test_iterations" in request:
        import test_tries
        if test_tries.iterations_of(request) == 1:
            raise ValueError(f"{name}: test_iterations must be a whole number from {test_tries.FEWEST_ITERATIONS} to "
                             f"{test_tries.MOST_ITERATIONS}, not {request['test_iterations']!r}")
    if "program" in request:
        import runner_program
        if problem := runner_program.part_problem(name, kind, request):
            raise ValueError(problem)
    version = entry.get("version", "")
    if "version" in entry and not (isinstance(version, str) and re.fullmatch(r"[0-9a-f]{40}", version)):
        raise ValueError(f"{name}: version must be a commit's whole number, not {version!r}")
    return Part(name, kind, minutes, request, tuple(share), version)


def parts(request, most=MOST_PARTS):
    """The parts of the request's list, the most important first; none when it has no list. A list that can't be used raises
    ValueError, so that a mistyped one stops at the sender or the plan, and not on a Mac. `most` is the upper bound for one
    run (MOST_PARTS), or None when reading a folder's whole history across runs."""
    if not isinstance(request, dict) or LIST_KEY not in request:
        return ()
    entries = request[LIST_KEY]
    if not isinstance(entries, list) or not entries or (most is not None and len(entries) > most):
        raise ValueError(f"{LIST_KEY} must hold 1 to {most} parts" if most is not None else f"{LIST_KEY} must hold at least 1 part")
    others = set(request) - {LIST_KEY, JOBS_KEY}
    if others:
        raise ValueError(f"a request with a {LIST_KEY} runs nothing else, so it can't have {', '.join(sorted(others))}")
    found = tuple(read_part(entry) for entry in entries)
    if len({part.name for part in found}) < len(found):
        raise ValueError(f"two parts of the {LIST_KEY} have the same name")
    return found


def from_letter(letter, run, known, done=()):
    """The list that `letter`, the request file at the mailbox's tip, has for the run with the number `run`, whose jobs have the list
    `known` and know the parts in `done` to be finished; None when it is no letter to that run. ValueError when it can't be used:
    the list goes on as it is then. The letter keeps every part the run has had so jobs agree, and at most MOST_PARTS may remain
    unfinished. A letter with END_KEY is the exception: it may leave out parts, which the run then doesn't begin. Those in `done`
    stay on the list all the same, since a job may still have their results to send again."""
    if not isinstance(letter, dict) or letter.get(MAIL_KEY) != str(run):
        return None
    listed = letter.get(LIST_KEY)
    found = parts({LIST_KEY: listed}, most=None)
    ends = bool(letter.get(END_KEY))
    names = {part.name for part in found}
    changed = [entry["name"] for entry in known if entry not in listed and not (ends and entry["name"] not in names)]
    if changed:
        raise ValueError(f"it leaves out or changes {', '.join(changed)}")
    if ends:
        return [entry for entry in known if entry in listed or entry["name"] in done] + [e for e in listed if e not in known]
    if runner_for(found) != runner_for(parts({LIST_KEY: known}, most=None)):
        raise ValueError("it has a part that needs a Mac, which only the next run gets")
    if sum(part.name not in done for part in found) > MOST_PARTS:
        raise ValueError(f"{LIST_KEY} must hold at most {MOST_PARTS} unfinished parts")
    return listed


def commits(request):
    """The commits beside the run's own that the parts of the request's list need on GitHub: the versions that parts are done with, and
    those of the app that a VoiceOver part measures, which its bench's request names by "commit" and, for the versions beside that one, by
    a name of their own under "versions"."""
    return set(re.findall(r'": "([0-9a-f]{40})"', json.dumps(request.get(LIST_KEY, []))))


def job_count(request, listed):
    """How many jobs work on the list: the request's number, else one for each part of `listed`, as far as GitHub runs them at
    once."""
    wanted = request.get(JOBS_KEY, min(len(listed), MOST_JOBS) or 1)
    if not is_count(wanted, 1, MOST_JOBS):
        raise ValueError(f"{JOBS_KEY} must be a whole number from 1 to {MOST_JOBS}, not {wanted!r}")
    return wanted


def is_lost_on_purpose(part, turn):
    """Whether the `turn`-th turn of `part` only pretends that its machine was lost: it does nothing and says nothing, and its mark runs
    out with the part's own minutes, without the margin, so that a trial soon shows whether another job takes the part over."""
    return part.kind == "practice" and is_count(part.request.get("lost"), turn, MOST_JOBS)


def runner_for(listed):
    """The runner the jobs of `listed` ask for: a Mac, but for a list with nothing but practice in it."""
    return PRACTICE_RUNNER if listed and all(part.kind == "practice" for part in listed) else MAC_RUNNER


def check_voiceover(listed):
    """Raises ValueError when a VoiceOver part of `listed` can't run with this checkout's bench: it has none, or one that doesn't take the
    part's request. So only a caller asks that has the bench which the parts will run with. ValueError too for one that calls itself
    mac-tests: the bench would run, but what it changes on the Mac is put back only after a part of the kind voiceover."""
    for part in listed:
        if part.kind == "mac-tests" and BENCH_KEY in part.request:
            raise ValueError(f"{part.name}: a request with {BENCH_KEY} needs the kind voiceover, or the Mac stays changed for the next part")
        if part.kind != "voiceover":
            continue
        try:
            import runner_voiceover_focus as bench
        except ImportError:
            raise ValueError(f"{part.name}: this commit has no VoiceOver bench (Scripts/agents/runner_voiceover_focus.py)")
        measurement = bench.asked(part.request)
        if measurement is None or measurement.jobs("mac") != part.slice[1]:
            raise ValueError(f"{part.name}: its request must hold {bench.REQUEST_KEY}, and its slice be [I, N] of the N Mac jobs that "
                             "that asks for")


def check_unit_candidates(listed):
    """Raises ValueError when a unit candidate of `listed` has too few minutes for its own build: at 100 the build was cut off as it
    began to link. Asked as parts are sent, and not in read_part, so that a list which holds such a part can still be read."""
    least = UNIT_BUILD_MINUTES + UNIT_REST_MINUTES
    for part in listed:
        if part.request == {"candidate": "unit"} and part.minutes < least:
            raise ValueError(f"{part.name}: a unit candidate needs {least} minutes or more, not {part.minutes}: its build gets all but "
                             f"{UNIT_REST_MINUTES} of them, and may take {UNIT_BUILD_MINUTES}")


def sentence(listed, jobs):
    """Says what a request with a list does, for the plan's summary."""
    return (f"This request works through a list of {len(listed)} part{'' if len(listed) == 1 else 's'} in {jobs} "
            f"job{'' if jobs == 1 else 's'} on {runner_for(listed)}: {', '.join(part.name for part in listed)}.")


# ---------------------------------------------------------------------------
# The marks.
# ---------------------------------------------------------------------------

# The name of a mark's file: what it says of which part, and the numbers of the turn, the job, the run's attempt, and the job's round.
MARK_FILE = re.compile(rf"mark-(?P<says>claim|done)-(?P<part>{NAME.pattern})"
                       r"\.(?P<turn>\d+)\.(?P<job>\d+)\.(?P<attempt>\d+)\.(?P<round>\d+)\.json")


class Claim(NamedTuple):
    """What a mark says by which the job number `job` of the run's `attempt` claims a part's `turn`: when it did, and until when it
    can have the part, both in seconds since 1970."""

    part: str
    turn: int
    job: int
    attempt: int
    at: float
    until: float


class Marks(NamedTuple):
    """All that the marks say: the claims, and the names of the parts that are done."""

    claims: frozenset
    done: frozenset


def artifact_names(name, turn, job, attempt, round_number):
    """The names of the three artifacts of a job's round with the part `name`: its claim, its mark that the part is done, and the
    part's results. No other upload of the run has them: a job can't use a name again whose upload broke off, and two jobs' files
    under one name would hide each other. The dots, which a part's name can't have, tell the numbers from it."""
    numbers = f"{name}.{turn}.{job}.{attempt}.{round_number}"
    return f"mark-claim-{numbers}", f"mark-done-{numbers}", f"part-{numbers}"


def part_of(artifact):
    """The name of the part whose results the artifact called `artifact` holds, or None for a mark."""
    kind, _, rest = artifact.partition("-")
    return rest.split(".")[0] if kind == "part" else None


def read_marks(folder):
    """The Marks downloaded into `folder`. Their files are found at any depth: actions/download-artifact gives each artifact a
    folder of its own, but not when it finds only one. A claim that can't be read claims nothing: a part done twice does no harm."""
    claims, done = set(), set()
    for path in Path(folder).rglob("mark-*.json"):
        found = MARK_FILE.fullmatch(path.name)
        if found and found["says"] == "done":
            done.add(found["part"])
        elif found:
            numbers = (int(found[number]) for number in ("turn", "job", "attempt"))
            with contextlib.suppress(OSError, ValueError, KeyError, TypeError):
                content = json.loads(path.read_text(encoding="utf-8"))
                claims.add(Claim(found["part"], *numbers, float(content["at"]), float(content["until"])))
    return Marks(frozenset(claims), frozenset(done))


def holder(name, turn, marks):
    """The claim that has the `turn`-th turn of the part `name`, or None when nobody claims it."""
    claims = [claim for claim in marks.claims if (claim.part, claim.turn) == (name, turn)]
    return min(claims, key=lambda claim: (claim.at, claim.job), default=None)


def next_turn(name, marks, now, job, attempt):
    """The number of the turn in which the job number `job` of the run's `attempt` can claim the part `name` at the time `now`, or None
    while another job has it. A turn that this job has already, by a claim that it couldn't see in time, is its own."""
    turn = 1
    while claim := holder(name, turn, marks):
        if claim.attempt == attempt and now < claim.until:
            return turn if claim.job == job else None
        turn += 1
    return turn


def has_part(name, turn, marks, job, attempt):
    """Whether the job number `job` of the run's `attempt` has the part `name` in its `turn`-th turn, by the marks that it reads some
    time after its claim."""
    claim = holder(name, turn, marks)
    return name not in marks.done and claim is not None and (claim.job, claim.attempt) == (job, attempt)


def choose(listed, marks, now, minutes_left, job, attempt):
    """The part that the job number `job` claims next, as (Part, its turn): the first of `listed` that nobody has done or has, and
    that still fits into the job's `minutes_left`. None when there is none, which is the job's end."""
    for part in listed:
        if part.minutes > minutes_left or part.name in marks.done:
            continue
        turn = next_turn(part.name, marks, now, job, attempt)
        if turn is not None:
            return part, turn
    return None


# ---------------------------------------------------------------------------
# Deciding whether to mail added parts or keep them for the next run (TL108).
# ---------------------------------------------------------------------------

def seconds_of(stamp):
    """The seconds since 1970 of an ISO-8601 timestamp as GitHub writes it."""
    return datetime.datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp()


def marks_of(artifacts, listed):
    """What the names of a run's `artifacts` say of the parts `listed`, as Marks. A claim counts from its upload time here, which can be
    the same second for two jobs. The one that then took another part has left the first to the other, so each job's last claim counts."""
    minutes = {part.name: part.minutes + MARGIN_MINUTES for part in listed}
    claims, done = {}, set()
    for artifact in artifacts:
        found = MARK_FILE.fullmatch(artifact.get("name", "") + ".json")
        if found and found["says"] == "done":
            done.add(found["part"])
        elif found and found["part"] in minutes and artifact.get("created_at"):
            at = seconds_of(artifact["created_at"])
            turn, job, attempt, round_number = (int(found[number]) for number in ("turn", "job", "attempt", "round"))
            claim = Claim(found["part"], turn, job, attempt, at, at + 60 * minutes[found["part"]])
            claims[job, attempt] = max(claims.get((job, attempt), (0,)), (round_number, claim))
    return Marks(frozenset(claim for _, claim in claims.values()), frozenset(done))


def mac_state(job):
    """How far the Mac of a list's `job`, as GitHub shows it, has come: "ended", "begun", or "waiting" for GitHub to give it one."""
    if job.get("status") == "completed":
        return "ended"
    return "begun" if job.get("status") == "in_progress" else "waiting"


def active_macs(jobs, marks, listed, now):
    """The Macs still alive in a run whose GitHub `jobs` and `marks` describe `listed` at `now` (seconds since 1970):
    ([ActiveMac], at_work part names, total_jobs, how many of the ActiveMacs are still waiting for a Mac).
    Returns None when `jobs` lists no list job yet."""
    list_jobs = [(int(found[1]), job) for job in jobs if (found := JOB_NAME.search(job.get("name", "")))]
    if not list_jobs:
        return None
    minutes_by_name = {part.name: part.minutes for part in listed}
    macs, at_work, waiting = [], [], 0
    for number, job in sorted(list_jobs):
        state = mac_state(job)
        if state == "ended":
            continue
        if state == "waiting":
            waiting += 1
            macs.append(ActiveMac(0.0, float(LIST_MINUTES), number))
            continue
        job_claims = [claim for claim in marks.claims if claim.job == number]
        active = [claim for claim in job_claims if claim.part not in marks.done
                  and holder(claim.part, claim.turn, marks) == claim]
        started = seconds_of(job["started_at"]) if job.get("started_at") else min((claim.at for claim in job_claims), default=now)
        left = max(0.0, LIST_MINUTES - max(0.0, (now - started) / 60.0))
        if active:
            claim = max(active, key=lambda item: item.at)
            busy = max(0.0, minutes_by_name.get(claim.part, 0) - max(0.0, (now - claim.at) / 60.0))
            at_work.append(claim.part)
        else:
            claim, busy = None, 0.0
        macs.append(ActiveMac(busy, left, number, claim.part if claim else ""))
    return macs, at_work, len(list_jobs), waiting


def _run_once(workers, queue, *, first_build=0.0, start=0.0):
    """Simulates one run of `workers` (ActiveMacs) over `queue` (part durations in minutes), choosing the first part
    that fits each worker's remaining budget as `choose` does. Returns (run_end, leftovers)."""
    remaining = list(queue)
    pool = [[max(start, mac.busy), max(start, mac.left), first_build == 0.0] for mac in workers]
    ended = start
    while pool:
        index = min(range(len(pool)), key=lambda i: pool[i][0])
        at, limit, built = pool[index]
        ended = max(ended, at)
        extra = 0.0 if built else first_build
        chosen = next((i for i, minutes in enumerate(remaining) if at + extra + minutes <= limit), None)
        # On a fresh run, guarantee progress even if a part's minutes plus build slightly exceed LIST_MINUTES.
        if chosen is None and remaining and not built and at == start:
            chosen = 0
        if chosen is None:
            pool.pop(index)
            continue
        done_at = at + extra + remaining.pop(chosen)
        pool[index] = [done_at, limit, True]
        ended = max(ended, done_at)
    return ended, remaining


def _finish_followups(start, queue, new_jobs, build_minutes):
    """When fresh runs of `new_jobs` Macs starting at `start` finish all of `queue` (minutes each)."""
    now, remaining = start, list(queue)
    jobs = max(1, int(new_jobs))
    while remaining:
        fresh = [ActiveMac(now, now + LIST_MINUTES) for _ in range(min(jobs, len(remaining)))]
        now, remaining = _run_once(fresh, remaining, first_build=build_minutes, start=now)
    return now


def mail_or_keep(macs, waiting, added, new_jobs, *, before=None, build_minutes=FIRST_BUILD_MINUTES):
    """Decides whether `added` (minutes each) finish sooner if mailed to `macs` (ActiveMacs of the present run, which
    already has `waiting` minutes queued) or kept for a next run of `new_jobs` Macs (each needing `build_minutes` for
    its first build). When `before` places `added` ahead of waiting parts, compares when `added` finishes so a short
    urgent part is not held back behind a long queue; otherwise compares when all parts finish."""
    if not added:
        return MailDecision(False, 0.0, 0.0)
    workers = [mac if isinstance(mac, ActiveMac) else ActiveMac(*mac) for mac in macs]
    place = len(waiting) if before is None else max(0, min(before, len(waiting)))
    ahead, behind = waiting[:place], waiting[place:]
    kept_end, kept_left = _run_once(workers, waiting) if workers else (0.0, list(waiting))
    if behind:
        mailed_end, mailed_left = _run_once(workers, [*ahead, *added]) if workers else (0.0, [*ahead, *added])
        ahead_left = kept_left[:max(0, len(kept_left) - len(behind))]
        kept = _finish_followups(kept_end, [*ahead_left, *added], new_jobs, build_minutes)
    else:
        mailed_end, mailed_left = _run_once(workers, [*waiting, *added]) if workers else (0.0, [*waiting, *added])
        kept = _finish_followups(kept_end, [*kept_left, *added], new_jobs, build_minutes)
    mailed = _finish_followups(mailed_end, mailed_left, new_jobs, build_minutes)
    return MailDecision(mailed < kept, mailed, kept)


def mail_reason(decision, active, wanted):
    """One plain phrase giving the Mac counts and both estimated finish times for `decision`."""
    macs = "Mac" if wanted == 1 else "Macs"
    mailed, kept = round(decision.mailed_minutes), round(decision.kept_minutes)
    if decision.mail:
        return f"{active} of {wanted} {macs} at work: about {mailed} minutes if mailed vs {kept} in a new run"
    return f"{active} of {wanted} {macs} at work: about {kept} minutes in a new run vs {mailed} if mailed"


# ---------------------------------------------------------------------------
# The results, as the sender downloads them.
# ---------------------------------------------------------------------------

def published_results(folder):
    """Yield (artifact folder, verdict) in folder order, skipping recordings and an old sender's scratch copies."""
    root = Path(folder)
    for directory, children, files in os.walk(root):
        children.sort()
        if PART_FILE not in files:
            continue
        place = Path(directory)
        # A caller can give one artifact or a folder of artifacts directly. Deeper results must have reached
        # run-N/NAME/part-NAME.…, not run-N/tmp…/part-NAME.… (the older sender's unfinished download).
        if place != root and place.parent != root and place.parent.name != part_of(place.name):
            children.clear()
            continue
        try:
            content = json.loads((place / PART_FILE).read_text(encoding="utf-8"))
        except (OSError, ValueError, RecursionError):
            continue
        if isinstance(content, dict) and isinstance(content.get("name"), str):
            # Everything else under a result belongs to it, even if a recording also contains a part.json.
            children.clear()
            yield place, content


def results(folder):
    """What the downloaded results under `folder` say, as {part's name: the content of its PART_FILE}. Of a part that was done
    twice the first stays, by the folders' order, or the first that didn't pass (a pass must not hide a failure, TL39), except
    that any result that actually ran tests supersedes NO_SIMULATOR and NO_SIMULATOR never hides PASSED (TL103)."""
    found = {}
    for _, content in published_results(folder):
        earlier = found.get(content["name"])
        if earlier is None or (
            content.get("verdict") != NO_SIMULATOR
            and earlier.get("verdict") in ("PASSED", NO_SIMULATOR)
            and (earlier.get("verdict") == NO_SIMULATOR or content.get("verdict") != "PASSED")
        ):
            found[content["name"]] = content
    return found


def no_simulator_retries(folder):
    """The parts in `folder` whose only result so far is a single NO_SIMULATOR (tested nothing, and not yet tried again, TL103)."""
    first, retry = {}, set()
    for place, content in published_results(folder):
        # A job may upload its result twice or an old sender may collect it twice. Both copies have the same
        # start time on the same Mac. For older reports without a start time, keep counting each folder.
        name = content["name"]
        attempt = (content.get("began", place), content.get("job"))
        if name not in first:
            first[name] = attempt
            if content.get("verdict") == NO_SIMULATOR:
                retry.add(name)
        elif first[name] != attempt or content.get("verdict") != NO_SIMULATOR:
            retry.discard(name)
    return retry


def result_line(content):
    """One line about a part's result (the content of its PART_FILE), for the run's page and the sender's log. It says so if the Mac
    worked at half its speed or less (runner_list.Job.slowness), since a test of a time may have failed for that alone."""
    before = ", ".join(content.get("after", [])) or "nothing"
    version = f", version {content['version'][:9]}" if content.get("version") else ""
    mail = f"; {content['mail']}" if content.get("mail") else ""
    slower = f"; this Mac worked {content['slower']} times slower than at its start" if content.get("slower", 1) >= 2 else ""
    return (f"{content['name']}: {content.get('verdict')} in {content.get('minutes')} minutes, on Mac {content.get('job')}, "
            f"after {before}{version}{mail}{slower}")
