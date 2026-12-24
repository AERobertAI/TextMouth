"""shared_list.py: a list of test parts that several GitHub Macs work through together (TL95).

A request sent by hand may hold a list of parts, the most important first, and nothing else:

    {"list_jobs": 3,
     "list": [{"name": "speed", "kind": "speed"},
              {"name": "sheets", "kind": "voiceover", "minutes": 100, "request": {"voiceover_focus": {...}}, "slice": [2, 4]},
              {"name": "settings", "kind": "mac-tests", "minutes": 40, "request": {"classes": ["ConfigSyncTests"]}}]}

`list_jobs` is how many Macs are asked for at once. A part has a `name`, a `kind` (KINDS), at most `minutes` to run, the
`request` that its kind's script reads in place of the run's own, and the `slice` [I, N] of that request it does.

**How the jobs tell each other what is taken.** The name of an artifact is unique in a run, and GitHub refuses a second
upload of the same name (actions/upload-artifact, "overwrite"). So a job takes a part by uploading a small file, a mark, under a
name that only this part has: of two jobs that ask at once, one gets it. A second mark says that the part is done and its results
are uploaded. Every job reads all marks before it chooses. That needs no permission beyond reading the repository, since an
action reads and writes the artifacts of its own run without one.

**In doubt.** An upload also fails without a connection, or when an earlier one of the same name broke off, and its step doesn't
tell which it was. So a job whose mark failed uploads it under a name of its own too, and reads the marks again a little later. If
nobody has the part's own mark then, the job with the lowest number among those in doubt does it (`has_part`).

**A part whose Mac was lost.** A mark says until when its job can have the part. Once that time is over without a mark that the
part is done, another job takes it by a mark with the next number (its `turn`). So do the jobs of a run that was started again, at
once, since none of the earlier attempt's jobs still runs. Nobody waits for that: a job with nothing to do ends, and the sender asks
again for what is missing (github_run.run_list).

The same module serves all three sides: the plan (plan_shards.py), the job (runner_list.py), and the sender (github_run.py).
Python 3 standard library only, and importing it leaves no __pycache__ folder.
"""
import json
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
PART_KEYS = frozenset({"name", "kind", "minutes", "request", "slice"})
# The kinds of parts, and how many minutes one takes at most unless it says so itself (runner_list.py has their commands):
#   speed         how fast the Mac is (probes/machine-speed.swift), about two minutes;
#   voiceover     a place of the VoiceOver bench (runner_voiceover_focus.py), whose job had 100 minutes in tests.yml;
#   mac-tests     what run-on-runner.py does with the part's request, such as the classes it names;
#   iphone-tests  the iPhone app's build (20 minutes at most) and run-ios-ui-tests.py (54), with the part's request;
#   practice      waits for the request's "seconds". A list of nothing else runs on Linux, where machines are plenty, to try
#                 the list itself. With "lost" in its request, its first so many turns end as if their machine were lost
#                 (is_lost_on_purpose).
KINDS = {"speed": 15, "voiceover": 100, "mac-tests": 85, "iphone-tests": 80, "practice": 2}
# The kinds whose script reads a request of the part's own.
WITH_REQUEST = frozenset({"voiceover", "mac-tests", "iphone-tests", "practice"})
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
# The runners a list's jobs ask for.
MAC_RUNNER, PRACTICE_RUNNER = "xcode-27", "ubuntu-24.04"


class Part(NamedTuple):
    """One part of a list (see the module's docstring)."""

    name: str
    kind: str
    minutes: int
    request: dict
    slice: tuple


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
    if kind not in KINDS:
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
    return Part(name, kind, minutes, request, tuple(share))


def parts(request):
    """The parts of the request's list, the most important first; none when it has no list. A list that can't be used raises
    ValueError, so that a mistyped one stops at the sender or the plan, and not on a Mac."""
    if not isinstance(request, dict) or LIST_KEY not in request:
        return ()
    entries = request[LIST_KEY]
    if not isinstance(entries, list) or not 1 <= len(entries) <= MOST_PARTS:
        raise ValueError(f"{LIST_KEY} must hold 1 to {MOST_PARTS} parts")
    others = set(request) - {LIST_KEY, JOBS_KEY}
    if others:
        raise ValueError(f"a request with a {LIST_KEY} runs nothing else, so it can't have {', '.join(sorted(others))}")
    found = tuple(read_part(entry) for entry in entries)
    if len({part.name for part in found}) < len(found):
        raise ValueError(f"two parts of the {LIST_KEY} have the same name")
    return found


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
    return part.kind == "practice" and turn <= part.request.get("lost", 0)


def runner_for(listed):
    """The runner the jobs of `listed` ask for: a Mac, but for a list with nothing but practice in it."""
    return PRACTICE_RUNNER if listed and all(part.kind == "practice" for part in listed) else MAC_RUNNER


def check_voiceover(listed):
    """Raises ValueError when a VoiceOver part of `listed` can't run: its bench isn't in this checkout, or doesn't take the part's
    request. Only the plan asks, since it alone has the commit that will run."""
    for part in listed:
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


def sentence(listed, jobs):
    """Says what a request with a list does, for the plan's summary."""
    return (f"This request works through a list of {len(listed)} part{'' if len(listed) == 1 else 's'} in {jobs} "
            f"job{'' if jobs == 1 else 's'} on {runner_for(listed)}: {', '.join(part.name for part in listed)}.")


# ---------------------------------------------------------------------------
# The marks.
# ---------------------------------------------------------------------------

def taken_mark(name, turn):
    """The name of the mark by which a job takes the part `name` for the `turn`-th time (from 1)."""
    return f"mark-taken-{name}-{turn}"


def doubt_mark(name, turn, job):
    """The name of the mark by which the job number `job` asks for that turn when it couldn't upload the turn's own mark."""
    return f"{taken_mark(name, turn)}-job{job}"


def done_mark(name, turn):
    """The name of the mark that says that the part `name` is done and its results are uploaded, in its `turn`-th turn."""
    return f"mark-done-{name}-{turn}"


def results_name(name, turn):
    """The name of the artifact with the results of the part `name` from its `turn`-th turn. Each turn has names of its own: a Mac
    lost in the middle of an upload may leave a name that nobody can use again."""
    return f"part-{name}-{turn}"


def read_marks(folder):
    """The marks downloaded into `folder`, as {mark's name: what it holds}. Each is a file named after its mark, found at any
    depth: actions/download-artifact gives each artifact a folder of its own, but not when it finds only one. One that can't be
    read is empty: it still says that a part is done, but holds none (is_held), since a part done twice does no harm."""
    marks = {}
    for path in Path(folder).rglob("mark-*.json"):
        try:
            content = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            content = {}
        marks[path.stem] = (content if isinstance(content, dict) else {}) or marks.get(path.stem, {})
    return marks


def is_done(name, marks):
    """Whether a mark says that the part `name` is done, in whichever turn."""
    pattern = re.compile(re.escape(done_mark(name, "")) + r"\d+")
    return any(pattern.fullmatch(mark) for mark in marks)


def is_held(mark, now, attempt):
    """Whether the job that uploaded `mark` can still have its part at the time `now`, seen from a job of the run's `attempt`."""
    return mark.get("attempt") == attempt and now < mark.get("until", now)


def marks_of_turn(name, turn, marks):
    """What the marks for the `turn`-th turn of the part `name` hold: the turn's own, and those of jobs in doubt."""
    pattern = re.compile(re.escape(taken_mark(name, turn)) + r"(-job\d+)?")
    return [content for mark, content in marks.items() if pattern.fullmatch(mark)]


def next_turn(name, marks, now, attempt):
    """The number of the turn in which the part `name` can be taken now, or None while another job has it."""
    turn = 1
    while found := marks_of_turn(name, turn, marks):
        if any(is_held(mark, now, attempt) for mark in found):
            return None
        turn += 1
    return turn


def has_part(name, turn, marks, job, attempt):
    """Whether the job number `job` of the run's `attempt`, which couldn't upload the mark for this turn of the part `name`, does
    the part all the same. The turn's own mark decides if it can be read: it may be this job's after all, when only GitHub's answer
    was lost. Without it nobody has the part, and the lowest number does it among the jobs that ask for it."""
    own = marks.get(taken_mark(name, turn))
    if own:
        return (own.get("job"), own.get("attempt")) == (job, attempt)
    return all(mark.get("job", job) >= job for mark in marks_of_turn(name, turn, marks))


def choose(listed, marks, now, minutes_left, attempt):
    """The part a job takes next, as (Part, its turn): the first of `listed` that nobody has done or has, and that still fits into
    the job's `minutes_left`. None when there is none, which is the job's end."""
    for part in listed:
        if part.minutes > minutes_left or is_done(part.name, marks):
            continue
        turn = next_turn(part.name, marks, now, attempt)
        if turn is not None:
            return part, turn
    return None


# ---------------------------------------------------------------------------
# The results, as the sender downloads them.
# ---------------------------------------------------------------------------

def results(folder):
    """What the downloaded results under `folder` say, as {part's name: the content of its PART_FILE}. Of a part that was done
    twice the first stays, by the folders' order."""
    found = {}
    for path in sorted(Path(folder).rglob(PART_FILE)):
        try:
            content = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
        if isinstance(content, dict) and isinstance(content.get("name"), str):
            found.setdefault(content["name"], content)
    return found


def result_line(content):
    """One line about a part's result (the content of its PART_FILE), for the run's page and the sender's log."""
    before = ", ".join(content.get("after", [])) or "nothing"
    return (f"{content['name']}: {content.get('verdict')} in {content.get('minutes')} minutes, by job {content.get('job')}, "
            f"after {before}")
