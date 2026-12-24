"""list_world.py: a stand-in for GitHub that runs the workflow's shared list (TL95), for the tests.

It reads the steps of tests.yml's job `list` and of .github/actions/next-part from the files themselves and carries them out: the
conditions, `continue-on-error`, the outputs and the environment that steps hand on, and runner_list.py's own code. Only four things
are made up:

- the artifacts (Artifacts), as GitHub kept them in the first trial: two jobs can upload the same name, one job can't upload a
  name twice, an artifact can be seen once its upload has ended, and a download by a pattern gives one artifact of each name,
  without a folder if it finds only one;
- the time. Each job has a clock of its own, and the job whose clock is furthest behind does the next step, so that the jobs see
  each other's uploads in the right order, and hours pass at once;
- the commands of the parts, which only move the clock. No command is ever run, whatever a step asks for;
- the branch TestBuild, by which parts are added while the run goes on (World.push).
"""
import functools
import json
import random
import re
from fnmatch import fnmatchcase
from pathlib import Path

import yaml

import remote_case  # noqa: F401  (puts the scripts' folder on the path)
import runner_list  # noqa: E402

REPO = Path(runner_list.ROOT)
WORKFLOW = REPO / ".github" / "workflows" / "tests.yml"
ACTIONS = {"./.github/actions/next-part": REPO / ".github" / "actions" / "next-part" / "action.yml"}
# The scripts that run tests, and the file in which each says how they went.
SUMMARY_OF = {"run-on-runner.py": "run-summary.txt", "run-ios-ui-tests.py": "ios-ui-summary.txt"}
# How long the small steps take, in seconds.
UPLOAD_SECONDS, STEP_SECONDS = 3, 2
# What an upload can meet, beside a name that is used already: no connection, or one that ends once GitHub has given the name.
NO_CONNECTION, BROKEN_OFF = "no connection", "broken off"


@functools.cache
def steps_of_the_files():
    """The job `list` of tests.yml, and the steps of each action of the repository's own that it uses, read once."""
    job = yaml.safe_load(WORKFLOW.read_text(encoding="utf-8"))["jobs"]["list"]
    return job, {name: yaml.safe_load(path.read_text(encoding="utf-8"))["runs"]["steps"] for name, path in ACTIONS.items()}


def value_of(term, steps, environment):
    """The value of one term of an expression: a text in quotes, a step's output or outcome, or a variable. A missing one is empty,
    as on GitHub. Anything else is an error, so that a new kind of expression can't pass unseen."""
    if term.startswith("'"):
        return term[1:-1]
    found = re.fullmatch(r"steps\.(\w+)\.(?:outputs\.(\w+)|(outcome))", term)
    if found:
        step = steps.get(found[1], {})
        return step.get("outputs", {}).get(found[2], "") if found[2] else step.get("outcome", "")
    found = re.fullmatch(r"env\.(\w+)", term)
    if found:
        return environment.get(found[1], "")
    raise AssertionError(f"the stand-in doesn't know the expression {term!r}")


def holds(condition, steps, environment):
    """Whether a step's `if` holds. The jobs here are never cancelled, and no step that may fail does so without
    `continue-on-error`, or ends its round (Actor.round)."""
    if condition is None:
        return True
    text = re.fullmatch(r"\$\{\{ (.*) \}\}", condition)[1].replace("!cancelled()", "'' == ''")

    def comparison(words):
        """Whether one `A == B` or `A != B` holds."""
        left, sign, right = re.fullmatch(r"(\S+) (==|!=) (\S+)", words.strip()).groups()
        return (value_of(left, steps, environment) == value_of(right, steps, environment)) == (sign == "==")

    return any(all(comparison(each) for each in either.split("&&")) for either in text.split("||"))


def filled(text, steps, environment):
    """`text` with the value of each expression in it."""
    return re.sub(r"\$\{\{ (.*?) \}\}", lambda found: value_of(found[1], steps, environment), str(text))


class Artifacts:
    """The artifacts of one run, as GitHub kept them in run 51634836500: a name is unique in a job and not in the run."""

    def __init__(self):
        self.kept = []  # (name, job, its number, when it can be seen or None if its upload broke off, {path: bytes})
        self.chance = random.Random(51634836500)
        self.lag = 0  # how long after the end of its upload an artifact can't be seen yet, in seconds

    def names(self, pattern="*"):
        """The names that match `pattern`, of every upload that GitHub gave a name."""
        return [name for name, *_ in self.kept if fnmatchcase(name, pattern)]

    def upload(self, name, job, path, now, trouble=None):
        """Uploads the file or folder `path` as `name` for `job` at the time `now`; returns whether it worked. `trouble` is what it
        meets: one of the two above, or how many seconds it takes."""
        files = [path] if path.is_file() else [each for each in path.rglob("*") if each.is_file()]
        if trouble == NO_CONNECTION or not files or (name, job) in [(own, by) for own, by, *_ in self.kept]:
            return False
        root = path.parent if path.is_file() else path
        when = None if trouble == BROKEN_OFF else now + (trouble or UPLOAD_SECONDS) + self.lag
        # The numbers that GitHub gives don't rise with the time.
        number = self.chance.random()
        self.kept.append((name, job, number, when, {each.relative_to(root): each.read_bytes() for each in files}))
        return when is not None

    def seen(self, pattern, now):
        """What a download by `pattern` finds at the time `now`, as {name: files}: of those with the same name the one with the
        highest number, as actions/download-artifact takes it."""
        found = [each for each in self.kept if each[3] is not None and each[3] <= now and fnmatchcase(each[0], pattern)]
        return {name: files for name, _, _, _, files in sorted(found, key=lambda each: each[2])}

    def download(self, pattern, folder, now):
        """Unpacks what `pattern` finds into `folder`: each into a folder of its own name, but a single one right there."""
        found = self.seen(pattern, now)
        for name, files in found.items():
            for path, content in files.items():
                target = folder / path if len(found) == 1 else folder / name / path
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(content)


class Actor:
    """One job of the list, on a machine of its own."""

    def __init__(self, world, number, starts=0, lost_at=None, attempt=1, ahead=0):
        """The job `number` gets its machine at the time `starts`, and loses it at `lost_at`, both in seconds. The machine's clock is
        `ahead` of the true time by so many."""
        self.world, self.number, self.now, self.lost_at, self.ahead = world, number, starts, lost_at, ahead
        self.ended = None  # the job's result, once it has ended by itself
        self.root = world.folder / f"job-{number}-{attempt}"
        self.home = self.root / "home"
        (self.root / ".github").mkdir(parents=True)
        self.home.mkdir()
        (self.root / runner_list.REQUEST_FILE).write_text(json.dumps(world.request))
        self.fetched = ""  # the request file at TestBuild's tip, as this job fetched it last
        self.files = {name: self.root / name for name in ("GITHUB_OUTPUT", "GITHUB_ENV", "GITHUB_STEP_SUMMARY")}
        for path in self.files.values():
            path.touch()
        self.environment = {**{name: str(path) for name, path in self.files.items()}, "GITHUB_ACTIONS": "true",
                            "GITHUB_RUN_ATTEMPT": str(attempt), "GITHUB_RUN_ID": str(world.number), "LIST_JOB": str(number),
                            **world.machine}
        self.going = self.steps()

    def command(self, command, seconds, log, cwd):
        """Stands in for runner_list.run_command: the time passes that the command takes, or its limit, and nothing is run. The two
        that fetch the mail get what TestBuild's tip has, and aren't among the world's commands."""
        if command[0] == "git" and command[-1] == runner_list.shared_list.MAILBOX:
            self.now += 1
            self.fetched = self.world.tip
            return 0 if self.fetched is not None else 1
        if "FETCH_HEAD" in " ".join(command):
            Path(command[-1]).write_text(self.fetched)
            return 0
        self.world.commands.append((self.number, command))
        log.parent.mkdir(parents=True, exist_ok=True)
        with open(log, "a") as file:
            file.write(f"$ {' '.join(command)}\n")
        takes, status = self.world.outcome(command)
        self.now += min(takes, seconds)
        summary = SUMMARY_OF.get(Path(command[3]).name) if "--out" in command else None
        if summary and self.world.summary is not None:
            (Path(command[command.index("--out") + 1]) / summary).write_text(self.world.summary)
        return None if takes > seconds else status

    def told(self, name):
        """What a step wrote to the file of the variable `name`, which is then empty again."""
        lines = self.files[name].read_text().splitlines()
        self.files[name].write_text("")
        return dict(line.split("=", 1) for line in lines)

    def script(self, command, extra):
        """Does the `run` of a step; returns whether it worked."""
        if re.fullmatch(r"sleep \d+", command):
            self.now += int(command.split()[1])
            return True
        step = re.fullmatch(r"python3 -I -B Scripts/agents/runner_list\.py (choose|do|end)", command)[1]
        environment = {**self.environment, **extra}
        job = runner_list.Job(self.root, self.home, environment, lambda: self.now + self.ahead, self.command)
        began, parts = self.now, len(job.state["parts"])
        self.now += STEP_SECONDS
        try:
            status = getattr(job, step)()
        except self.world.BREAKS:
            status = 1
        if len(job.state["parts"]) > parts:
            self.world.done.append((job.state["parts"][-1]["name"], self.number, began, self.now))
        return status == 0

    def action(self, step, steps):
        """Does the `uses` of a round's step; returns whether it worked."""
        uses = step["uses"].split("@")[0]
        given = {name: filled(value, steps, self.environment) for name, value in step["with"].items()}
        now, self.now = self.now, self.now + UPLOAD_SECONDS
        if uses == "actions/download-artifact":
            self.world.artifacts.download(given["pattern"], self.root / given["path"], now)
            return True
        assert uses == "actions/upload-artifact" and given["overwrite"] == "False" and given["if-no-files-found"] == "error"
        trouble = self.world.trouble(given["name"])
        if trouble not in (None, NO_CONNECTION, BROKEN_OFF):
            self.now = now + trouble
        job = self.number, self.environment["GITHUB_RUN_ATTEMPT"]
        return self.world.artifacts.upload(given["name"], job, self.root / given["path"], now, trouble)

    def round(self, steps_of_round):
        """Does the steps of one round, pausing before each so that other jobs can act; returns whether the round worked."""
        steps = {}
        for step in steps_of_round:
            yield
            outcome = "skipped"
            if holds(step.get("if"), steps, self.environment):
                extra = {name: filled(value, steps, self.environment) for name, value in step.get("env", {}).items()}
                worked = self.script(step["run"], extra) if "run" in step else self.action(step, steps)
                outcome = "success" if worked else "failure"
            self.environment.update(self.told("GITHUB_ENV"))
            if "id" in step:
                steps[step["id"]] = {"outcome": outcome, "outputs": self.told("GITHUB_OUTPUT")}
            if outcome == "failure" and not step.get("continue-on-error"):
                return False
        return True

    def steps(self):
        """Does the job's steps from its first round on, pausing as `round` does."""
        worked = True
        for step in self.world.job["steps"]:
            if step.get("uses") in ACTIONS:
                if holds(step.get("if"), {}, self.environment):
                    fine = yield from self.round(self.world.actions[step["uses"]])
                    worked = worked and (fine or bool(step.get("continue-on-error")))
            elif "runner_list.py" in step.get("run", ""):
                yield
                worked = self.script(step["run"], {}) and worked
        self.ended = worked


class World:
    """One run of the workflow with a list."""

    # What may break a script off in these tests.
    BREAKS = (RuntimeError,)

    def __init__(self, folder, request, machine=None, number=7001):
        """The run with the number `number` keeps its files in `folder`; `machine` holds the variables that tell what machine a job is
        on (Linux by default, where nothing is made ready)."""
        self.folder, self.request, self.number = Path(folder), request, number
        # The request file at TestBuild's tip, or None while nobody can fetch it, and what is to happen at which time.
        self.tip, self.events, self.cancelled = json.dumps(request), [], False
        self.machine = {"RUNNER_OS": "Linux", "RUNNER_ENVIRONMENT": "github-hosted"} if machine is None else machine
        self.job, self.actions = steps_of_the_files()
        self.artifacts, self.actors = Artifacts(), []
        self.done = []  # (part, job, when it began, when it ended) of each part that a job ran, whether or not it was lost
        self.commands = []  # (job, command) of each command
        self.summary = "Executed 3 tests, with 0 failures\n"  # what a script says that ran tests, or None if it leaves no file
        self.troubles = {}  # {a pattern: what the next upload of a name that matches it meets}

    def outcome(self, command):
        """How long `command` takes, in seconds, and its exit status: a practice part sleeps, and all else is over at once."""
        return (float(command[1]), 0) if command[0] == "sleep" else (0, 0)

    def trouble(self, name):
        """What the upload of `name` meets, once."""
        pattern = next((pattern for pattern in self.troubles if fnmatchcase(name, pattern)), None)
        return self.troubles.pop(pattern, None)

    def add(self, *args, **more):
        """Adds a job (Actor)."""
        self.actors.append(Actor(self, *args, **more))
        return self.actors[-1]

    def push(self, text, message="[skip ci]"):
        """Somebody pushes a commit with the request file `text` and that `message` to TestBuild while the run goes on.

        As in run 51652505945: with [skip ci] in the message the push starts no run, so the workflow's concurrency group hears nothing,
        and this run goes on. Any other push cancels it."""
        self.tip = text
        self.cancelled = self.cancelled or "[skip ci]" not in message

    def at(self, when, event):
        """Has the function `event` called at the time `when`."""
        self.events.append((when, event))

    def going(self):
        """The jobs that go on: not ended, nor lost, nor cancelled."""
        return [] if self.cancelled else [each for each in self.actors if each.ended is None
                                          and (each.lost_at is None or each.now < each.lost_at)]

    def go(self, until=float("inf")):
        """Lets every job go on until it has ended or its machine is lost, or up to the time `until`."""
        while going := self.going():
            actor = min(going, key=lambda each: each.now)
            due = min(self.events, key=lambda each: each[0], default=None)
            if due and due[0] <= min(actor.now, until):
                self.events.remove(due)
                due[1]()
            elif actor.now >= until:
                return
            else:
                next(actor.going, None)

    def results(self):
        """What the sender downloads: {part: its result}."""
        folder = self.folder / "downloaded"
        self.artifacts.download("part-*", folder, float("inf"))
        return runner_list.shared_list.results(folder)
