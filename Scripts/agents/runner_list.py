#!/usr/bin/env python3
"""runner_list.py: one GitHub job's work on a shared list of test parts (shared_list.py says how the jobs share it; TL95).

The job (tests.yml, `list`) repeats one round, .github/actions/next-part, until this script says that nothing is left. A round
downloads the marks, asks `choose` for a part, uploads the claim to it, downloads the marks again a little later, has `do` run the
part, and uploads its results and the mark that it is done. The uploads are steps of the round, since GitHub lets only actions
reach a run's artifacts. All else is here.

  choose   writes the chosen part's names to the step's outputs, or LIST_OVER=true for the job's later steps;
  do       runs the chosen part, if the marks that were read after its claim say that this job has it (shared_list.has_part);
  end      says how this job's parts ended, and fails if one didn't pass or isn't called done, or if the job didn't come to the end
           of the list.

Before it chooses, `choose` looks for parts that the sender has added since (`read_mail`). An added part may have a version of its
own: its files are put in place of the run's for that part, all but .github, and the tools are the run's again afterwards.

An upload can fail after a part. Its job then finds no mark that the part is done, and sends the same results once more before it
takes another part. It never runs a part twice.

Before each part the Mac is made as it was before the first one (`make_ready`): what a part left running ends, the settings of the
user and of VoiceOver are put back, the app's library goes, and simulators are shut down and erased. The builds stay, so a part
compiles only what no earlier part has. Every result names the parts that ran before it on its Mac.

A Mac can slow down for good after hours of work. So a fixed piece of work is timed before each part (`slowness`), and a Mac that
takes too long for it leaves the rest of the list to others.

It ends programs and replaces the user's settings, so it runs only on GitHub's machines: anywhere else it refuses at once.

Usage, by the steps of the round alone: python3 -I -B Scripts/agents/runner_list.py choose|do|end
"""
import contextlib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

# Importing these must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
import process_groups  # noqa: E402
import runner_settings  # noqa: E402  (the one check that a step runs on a GitHub runner)
import shared_list  # noqa: E402
import test_bundles  # noqa: E402  (the numbers of an Executed line)

ROOT = Path(__file__).resolve().parents[2]
# The request of the run, and the job's own folder, both from the repository's root.
REQUEST_FILE = ".github/test-request.json"
WORK = "build/list"
# How long a part's command gets to end by itself once its time is over, and how long any command may take that makes the Mac
# ready, in seconds.
GRACE_SECONDS = 60
READY_SECONDS = 300
# How long each of the two commands may take that fetch the mail, in seconds: without it the job goes on with the list it has.
MAIL_SECONDS = 60
# How much sooner than its part run-on-runner.py stops the tests, in minutes, so that it still writes their results.
CLOSING_MINUTES = 5
# How many times the speed test repeats its rounds.
SPEED_ROUNDS = "4"
# How much of a part's log its step shows.
LINES_SHOWN = 40
# The folders of settings in the user's home that are put back: every preference, and VoiceOver's own.
SETTINGS = ("Library/Preferences", "Library/Group Containers/group.com.apple.VoiceOver/Library/Preferences")
# The database of what programs may do, accessibility among it: the system's from / and the user's from the home.
PERMISSIONS = "Library/Application Support/com.apple.TCC/TCC.db"
# What undoes the rest of a VoiceOver part's changes (ready_voiceover in runner_voiceover_focus.py): the log's settings for the
# speech engine, which make it write much more, and Screen Sharing switched off.
AFTER_VOICEOVER = (
    ("sudo", "rm", "-f", "/Library/Preferences/Logging/Subsystems/com.apple.Accessibility.plist"),
    ("sudo", "/usr/bin/log", "config", "--subsystem", "com.apple.Accessibility", "--reset"),
    ("sudo", "launchctl", "bootstrap", "system", "/System/Library/LaunchDaemons/com.apple.screensharing.plist"),
)
# The app's library in the user's home.
LIBRARY = ".TextMouth"
# How long make_ready waits after restarting coreaudiod for the sound service to answer with an output device, and how
# long it pauses between tries, in seconds (TL103). On December 25, 2026 a simulator failed to boot with
# "SimAudioProcessorServices failed to create an audio route descriptor" in 4 of 6 iPhone parts that were the 11th or 12th
# part of their Mac, and in none of 21 earlier ones; ending CoreSimulatorService between parts did not stop it.
AUDIO_WAIT_SECONDS = 60
AUDIO_POLL_SECONDS = 2
# The command that checks whether macOS's sound service answers with an output device (tests.yml asks system_profiler
# SPAudioDataType for the devices).
AUDIO_OUTPUT_CHECK = ("bash", "-c", 'system_profiler SPAudioDataType | grep -q "Output Channels:"')
# What make-ready.log holds of the Mac's state before each part: how long it has been on, its room, its memory, and what takes its time.
MACHINE_STATE = ("bash", "-c", "uptime; df -m /System/Volumes/Data; sysctl vm.swapusage; ps -Aro pid,etime,pcpu,rss,comm | head -12")
# A fixed piece of work, about a second on a healthy Mac.
PULSE = ("python3", "-I", "-c", "sum(number * number for number in range(20_000_000))")
# A Mac takes no more parts once PULSE takes TOO_SLOW times as long as before its first part, PULSE_TRIES times running with
# PULSE_PAUSE seconds between them. On December 26, 2026 three Macs slowed down after more than four hours: on one, reading the names
# of the test classes, 2 seconds of work, hadn't ended after 20 minutes, and on another a small part was stopped while it compiled.
TOO_SLOW, PULSE_TRIES, PULSE_PAUSE = 5, 3, 60
# The simulators' own service, ended after an iphone-tests part so no later part inherits it across coreaudiod restarts (TL103).
SIMULATOR_SERVICE = "com.apple.CoreSimulator.CoreSimulatorService"
# What a part may leave running, by the programs' names: `log` is the reader of the system's log that the VoiceOver bench starts.
LEFT_RUNNING = ("TextMouth", "xcodebuild", "Simulator", "log", "VoiceOver")
# The file in which the script of each kind that runs tests says how they went.
SUMMARIES = {"voiceover": "run-summary.txt", "mac-tests": "run-summary.txt", "iphone-tests": "ios-ui-summary.txt"}
# The verdict on a part of such a kind whose commands all ended well without a test.
RAN_NOTHING = "FAILED: ran no test"
# The words run-ios-ui-tests.py writes to ios-ui-summary.txt when its simulator could not be made ready (SIMULATOR_NOT_READY,
# pinned by a test so the two files cannot drift apart, TL103).
NO_SIMULATOR_WORDS = "the simulator could not be made ready"
# The script that readies an iPhone part's platform, and the status with which it ends when the simulator doesn't answer (TL118).
PLATFORM_SCRIPT, NO_ANSWER_STATUS = "download-ios-platform.sh", 3
# What the VoiceOver bench writes to its log when its tests stop early, since window after window told nothing (runner_voiceover_focus.py, measure).
GAVE_UP = re.compile(r"FAILED: the tests (gave up after \d+ windows)")
# Where the VoiceOver bench works: its builds are folders there, and everything else is one measurement's.
BENCH_FOLDER = "build/focus"


def run_command(command, seconds, log, cwd):
    """Runs `command` in the folder `cwd` with its output added to the file `log`, and returns its exit status, or None when it was
    stopped after `seconds`. It has a process group of its own, so that what it started is stopped with it: by the signal of
    Control-C first, on which a Python script still ends what it began."""
    with open(log, "ab") as output:
        output.write(f"$ {' '.join(command)}\n".encode())
        output.flush()
        try:
            process = subprocess.Popen(command, cwd=cwd, stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT,
                                       start_new_session=True)
        except OSError as error:
            output.write(f"{error}\n".encode())
            return 127
        try:
            return process.wait(max(0, seconds))
        except subprocess.TimeoutExpired:
            for stop in (signal.SIGINT, signal.SIGKILL):
                process_groups.signal_group(process.pid, stop)
                with contextlib.suppress(subprocess.TimeoutExpired):
                    process.wait(GRACE_SECONDS)
            return None


def is_hosted_mac(environment):
    """Whether `environment` is a step's on one of GitHub's own Macs, which are thrown away after the job."""
    return (runner_settings.on_github_runner(environment) and environment.get("RUNNER_ENVIRONMENT") == "github-hosted"
            and environment.get("RUNNER_OS") == "macOS")


def wait_for_audio_output(order, clock, wait=AUDIO_WAIT_SECONDS, poll=AUDIO_POLL_SECONDS):
    """Waits up to `wait` seconds for the sound service to answer with an output device (TL103). `order(*command)` runs one
    command and returns its exit status; `clock()` returns seconds. Returns True once an output device is reported, or False
    when the limit passes without one."""
    deadline = clock() + wait
    while order(*AUDIO_OUTPUT_CHECK) != 0:
        left = deadline - clock()
        if left <= 0:
            return False
        order("sleep", str(min(poll, max(1, int(left)))))
    return True


def restart_audio(order, clock, wait=AUDIO_WAIT_SECONDS, poll=AUDIO_POLL_SECONDS):
    """Restarts coreaudiod and waits up to `wait` seconds for the sound service to answer with an output device (TL103).
    Shared by make_ready and runner_sound_restarts.py so the measurement restarts audio exactly as make_ready does."""
    order("sudo", "killall", "coreaudiod")
    return wait_for_audio_output(order, clock, wait=wait, poll=poll)


def is_missing(folder):
    """Whether there surely is no `folder`: one that can't be looked at may be there."""
    try:
        folder.stat()
    except FileNotFoundError:
        return True
    except OSError:
        pass
    return False


def commands_of(part, root, folder, request_file):
    """The commands that do `part`, one after another, writing their results into `folder`. Each needs the one before it."""
    agents = root / "Scripts" / "agents"

    def script(name, *more):
        """One of the scripts that the other jobs run, with the part's request, its share, and its folder."""
        return ["python3", "-I", "-B", str(agents / name), "--request", str(request_file), "--out", str(folder), *more]

    share = ["--shard", str(part.slice[0]), "--of", str(part.slice[1])]
    # The files of the part's version, or the pushed commit's own, since the part before may have left others: all but .github, which
    # holds the run's request. `git status` has git compare the files' contents: else it would write each file again whose time was
    # changed (the VoiceOver bench does that), and all of them be compiled.
    own_files = [["git", "status", "--short"],
                 ["git", "restore", f"--source={part.version or 'HEAD'}", "--staged", "--worktree", "--", ".", ":(exclude).github"]]
    if part.version:
        # The part's log says what its version has unlike the run's.
        own_files = [["git", "fetch", "--no-tags", "--depth=1", "origin", part.version], *own_files, ["git", "diff", "--stat", "HEAD"]]
    # For the kinds that need no file of the app, or put its files in place themselves, all but the tools, as the VoiceOver bench does.
    tools = own_files if part.version else []
    generate = ["make", "generate"]
    if part.kind == "speed":
        source, program = agents / "probes" / "machine-speed.swift", root / WORK / "machine-speed"
        return [*tools, ["swiftc", "-O", str(source), "-o", str(program)], [str(program), SPEED_ROUNDS]]
    if part.kind == "sound-restarts":
        return [*tools, ["python3", "-I", "-B", str(agents / "runner_sound_restarts.py")]]
    if part.kind == "practice":
        return [*tools, ["sleep", str(part.request.get("seconds", 1))]]
    if part.kind == "iphone-tests":
        # A failed download doesn't stop the tests, since the image has the platform: the script then ends well. It fails only
        # when the simulator doesn't answer.
        platform = ["bash", str(agents / PLATFORM_SCRIPT)]
        # The candidate builds the units in Release, apart from the Debug interface runs. Leave UNIT_REST_MINUTES
        # of the part for platform setup and the test step with its existing time limit (TL22).
        units = part.request == {"candidate": "unit"}
        folder_args = ["--derived-data", "build/remote-DerivedData-ios-release"] if units else []
        build = ["--release-units", "--limit-minutes", str(max(1, part.minutes - shared_list.UNIT_REST_MINUTES))] if units else ["--no-size"]
        return [*own_files, generate, platform, script("run-ios-build.py", *build, *folder_args),
                script("run-ios-ui-tests.py", *share, *folder_args)]
    tests = script("run-on-runner.py", *share, "--limit-minutes", str(max(1, part.minutes - CLOSING_MINUTES)))
    return [*tools, tests] if part.kind == "voiceover" else [*own_files, generate, tests]


def ran_a_test(part, folder):
    """Whether the results in `folder` count a test of `part` that ran and wasn't skipped. The scripts end well without one: that is right
    for a job of an ordinary run that was dealt no class, and for the iPhone's when the app didn't compile, which another step tells."""
    summary = folder / SUMMARIES[part.kind]
    text = summary.read_text(encoding="utf-8", errors="replace") if summary.exists() else ""
    return any(int(counted[1]) > int(counted[2] or 0) for counted in test_bundles.EXECUTED.finditer(text))


def failure_of(folder, kind=None):
    """The verdict on a part one of whose commands failed: NO_SIMULATOR when an iPhone part's summary says the simulator could
    not be made ready (TL103), FAILED with the VoiceOver bench's words when its log says it gave up, else FAILED."""
    if kind == "iphone-tests":
        summary = folder / SUMMARIES[kind]
        if summary.exists() and NO_SIMULATOR_WORDS in summary.read_text(encoding="utf-8", errors="replace"):
            return shared_list.NO_SIMULATOR
    log = folder / "run.log"
    gave_up = GAVE_UP.search(log.read_text(encoding="utf-8", errors="replace")) if log.exists() else None
    return f"FAILED: {gave_up[1]}" if gave_up else "FAILED"


class Job:
    """One job's work on the list, from step to step: what must outlast a step is in the file job.json."""

    def __init__(self, root, home, environment, clock, run):
        """`root` is the checkout, `home` the user's folder, `environment` the step's, `clock` gives the time in seconds since 1970, and
        `run` is run_command, or a test's stand-in for it."""
        self.root, self.home, self.environment, self.clock, self.run = root, home, environment, clock, run
        self.work = root / WORK
        self.work.mkdir(parents=True, exist_ok=True)
        self.number, self.attempt = int(environment["LIST_JOB"]), int(environment.get("GITHUB_RUN_ATTEMPT", 1))
        self.state_file = self.work / "job.json"
        # The list as the job knows it, what was wrong with the last mail, when the job began its first round, how many rounds it had,
        # what it chose last with the names of the artifacts, its last claim, the seconds that PULSE took before the first part and how
        # many times longer it took last (`pulse`, `slower`), and its parts so far with their kinds, verdicts, turns, results' names,
        # how often the results were sent, and whether their mark didn't come up (`unseen`).
        listed = json.loads((root / REQUEST_FILE).read_text(encoding="utf-8"))[shared_list.LIST_KEY]
        fresh = {"list": listed, "mail": "", "began": clock(), "rounds": 0, "parts": []}
        self.state = json.loads(self.state_file.read_text()) if self.state_file.exists() else fresh
        self.parts = shared_list.parts({shared_list.LIST_KEY: self.state["list"]}, most=None)

    def keep_state(self):
        """Writes the state for the next step."""
        self.state_file.write_text(json.dumps(self.state), encoding="utf-8")

    def tell(self, variable, **values):
        """Adds `values` to the file that the environment's `variable` names: GITHUB_OUTPUT for this round's steps, GITHUB_ENV for
        the job's."""
        with open(self.environment[variable], "a", encoding="utf-8") as file:
            file.writelines(f"{name}={value}\n" for name, value in values.items())

    def marks(self):
        """All that the marks say that were downloaded so far. A mark never changes, so those of earlier rounds still count."""
        return shared_list.read_marks(self.work / "marks")

    def read_mail(self):
        """Takes over the list that the sender has mailed to this run (shared_list.MAILBOX). With none there, or one that can't be
        fetched, read or used, the job keeps the list it has; what was wrong stands in the results of its next part."""
        letter, log = self.work / "letter.json", self.work / "mail.log"
        fetch = ["git", "fetch", "--no-tags", "--depth=1", "origin", shared_list.MAILBOX]
        show = ["bash", "-c", 'git show "FETCH_HEAD:$0" > "$1"', REQUEST_FILE, str(letter)]
        self.state["mail"] = ""
        try:
            if any(self.run(command, MAIL_SECONDS, log, self.root) != 0 for command in (fetch, show)):
                raise ValueError("it could not be fetched")
            done = self.marks().done | {each["name"] for each in self.state["parts"] if each["sent"]}
            listed = shared_list.from_letter(json.loads(letter.read_text(encoding="utf-8")), self.environment["GITHUB_RUN_ID"],
                                             self.state["list"], done=done)
        except (OSError, ValueError) as problem:
            self.state["mail"] = f"mail not taken: {problem}"
            print(self.state["mail"])
            return
        if listed is not None and listed != self.state["list"]:
            print(f"The sender has added to the list, which is now: {', '.join(entry['name'] for entry in listed)}.")
            self.state["list"], self.parts = listed, shared_list.parts({shared_list.LIST_KEY: listed}, most=None)

    def unsent(self, marks):
        """What the state says of a part whose results this job has sent once, and which `marks` don't call done; None without one."""
        return next((each for each in self.state["parts"] if each["sent"] == 1 and each["name"] not in marks.done), None)

    def pulse(self, log):
        """The seconds that PULSE takes now; its command is written to `log`."""
        began = self.clock()
        self.run(list(PULSE), READY_SECONDS, log, self.root)
        return self.clock() - began

    def slowness(self):
        """How many times longer PULSE takes than before the job's first part. A Mac may be busy for a moment, so one that is too slow
        is asked again, and its quickest answer counts. 1 before the first part, and where no Mac is made ready."""
        first = self.state.get("pulse")
        if not first:
            return 1
        log, times = self.work / "pulse.log", []
        for turn in range(PULSE_TRIES):
            if turn:
                self.run(["sleep", str(PULSE_PAUSE)], READY_SECONDS, log, self.root)
            times.append(self.pulse(log) / first)
            if times[-1] < TOO_SLOW:
                break
        return min(times)

    def choose(self):
        """Chooses the next part and writes the file of the claim to it, or says that the job is over."""
        self.read_mail()
        self.state["slower"] = round(self.slowness(), 1)
        too_slow = self.state["slower"] >= TOO_SLOW
        now = self.clock()
        left = shared_list.LIST_MINUTES - (now - self.state["began"]) / 60
        marks = self.marks()
        own = {each["name"] for each in self.state["parts"]}
        no_simulator = any(each["verdict"] == shared_list.NO_SIMULATOR for each in self.state["parts"])
        others = [part for part in self.parts
                  if not too_slow and part.name not in own and not (no_simulator and part.kind == "iphone-tests")]
        # This job's last claim counts even if it can't be seen yet: once it can, the others leave the part to this job.
        last = {shared_list.Claim(*self.state["claim"])} if "claim" in self.state else set()
        choice = shared_list.choose(others, marks._replace(claims=marks.claims | last), now, left, self.number, self.attempt)
        unsent = self.unsent(marks)
        # A mark that was uploaded a moment ago may not be seen yet, so while there is another part, `do` looks once more.
        if unsent and (choice is None or unsent["unseen"]):
            unsent["sent"] = 2
            choice = next(part for part in self.parts if part.name == unsent["name"]), unsent["turn"]
        if choice is None:
            open_parts = [part.name for part in self.parts if part.name not in marks.done]
            skipped = " (this Mac could not boot a simulator, so it left iPhone parts to other Macs)" if no_simulator else ""
            if too_slow:
                skipped = f" (it works {self.state['slower']:.0f} times slower than before its first part, so it left them to other Macs)"
            print(f"Nothing is left for this job, which has {left:.0f} minutes{skipped}. With other jobs, or too long for it: "
                  f"{', '.join(open_parts) or 'none'}.")
            self.tell("GITHUB_ENV", LIST_OVER="true")
        else:
            part, turn = choice
            print(f"Next: {part.name}, turn {turn}, at most {part.minutes} of the {left:.0f} minutes left.")
            self.state["rounds"] += 1
            claim, done, results = shared_list.artifact_names(part.name, turn, self.number, self.attempt, self.state["rounds"])
            self.state["chosen"] = {"name": part.name, "turn": turn, "done": done, "results": results}
            margin = 0 if shared_list.is_lost_on_purpose(part, turn) else shared_list.MARGIN_MINUTES
            until = now + 60 * (part.minutes + margin)
            self.state["claim"] = shared_list.Claim(part.name, turn, self.number, self.attempt, now, until)
            self.write_mark(claim, {"at": now, "until": until})
            self.tell("GITHUB_OUTPUT", part=part.name, claim=claim, done=done, results=results)
        self.keep_state()
        return 0

    def write_mark(self, name, content):
        """Writes the file of the mark called `name`, which a step uploads."""
        (self.work / f"{name}.json").write_text(json.dumps(content), encoding="utf-8")

    def do(self):
        """Runs the chosen part, or takes its results if this job ran it before, and writes the file of the mark that it is done."""
        name, turn, done, results = (self.state["chosen"][key] for key in ("name", "turn", "done", "results"))
        folder = self.work / "parts" / results
        earlier = next((each for each in self.state["parts"] if each["name"] == name), None)
        if earlier:
            print(f"This job has done {name}. Its results are sent again.")
            folder.with_name(earlier["results"]).rename(folder)
            self.write_mark(done, json.loads((folder / shared_list.PART_FILE).read_text(encoding="utf-8")))
            self.tell("GITHUB_OUTPUT", did="true")
            return 0
        marks = self.marks()
        unsent = self.unsent(marks)
        if unsent:
            # Before another part, which may take hours or cost the Mac, the next round sends these results again.
            print(f"The mark that {unsent['name']} is done didn't come up, so {name} waits.")
            unsent["unseen"] = True
            self.keep_state()
            return 0
        if not shared_list.has_part(name, turn, marks, self.number, self.attempt):
            print(f"Another job has {name}, or this job's claim to it didn't come up.")
            return 0
        part = next(part for part in self.parts if part.name == name)
        before = [each["name"] for each in self.state["parts"]]
        # Until the part has ended, its verdict is that it broke this script off.
        self.state["parts"].append({"name": name, "kind": part.kind, "verdict": "BROKEN OFF", "turn": turn, "results": results,
                                    "sent": 0, "unseen": False})
        self.keep_state()
        if shared_list.is_lost_on_purpose(part, turn):
            print(f"This job pretends that its machine was lost at {name}, so another job must take it.")
            return 1
        folder.mkdir(parents=True, exist_ok=True)
        ready = self.make_ready(folder / "make-ready.log")
        began = self.clock()
        try:
            verdict = self.run_part(part, folder)
        finally:
            if part.version:
                # The next round's scripts are the run's own again, whatever the part's version has in their place.
                self.run(["git", "restore", "--source=HEAD", "--staged", "--worktree", "--", "Scripts"], READY_SECONDS,
                         folder / "make-ready.log", self.root)
        result = {"name": name, "kind": part.kind, "verdict": verdict, "minutes": round((self.clock() - began) / 60, 1),
                  "began": round(began), "job": self.number, "attempt": self.attempt, "turn": turn, "after": before, "ready": ready,
                  "slower": self.state["slower"], "version": part.version, "mail": self.state["mail"]}
        (folder / shared_list.PART_FILE).write_text(json.dumps(result, indent=1), encoding="utf-8")
        self.write_mark(done, result)
        self.state["parts"][-1].update(verdict=verdict, sent=1)
        self.keep_state()
        line = shared_list.result_line(result)
        print(line)
        with open(self.environment["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as summary:
            summary.write(f"- {line}\n")
        self.tell("GITHUB_OUTPUT", did="true")
        return 0

    def run_part(self, part, folder):
        """Runs the commands of `part` within its minutes, and returns its verdict: PASSED, failure_of its folder, RAN_NOTHING, or STOPPED."""
        log, request_file = folder / "part.log", folder / "part-request.json"
        request_file.write_text(json.dumps(part.request, indent=1), encoding="utf-8")
        end, status = self.clock() + 60 * part.minutes, 0
        # Measure the two full links on GitHub's Macs only. A build that fails under memory
        # pressure needs the same record as a passing one (TL22).
        watch = None
        if part.request.get("candidate") in ("mac", "unit") and is_hosted_mac(self.environment):
            import runner_size_trial
            watch = runner_size_trial.MemoryWatch()
            watch.start()
        try:
            for command in commands_of(part, self.root, folder, request_file):
                status = self.run(command, end - self.clock(), log, self.root)
                if status != 0:
                    break
        finally:
            if watch is not None:
                watch.finish()
                with log.open("a", encoding="utf-8") as report:
                    print(*watch.lines(), sep="\n", file=report)
        if log.exists():
            print("\n".join(log.read_text(encoding="utf-8", errors="replace").splitlines()[-LINES_SHOWN:]))
        if status is None:
            return "STOPPED"
        if status != 0:
            if status == NO_ANSWER_STATUS and command[-1].endswith(PLATFORM_SCRIPT):
                return shared_list.NO_SIMULATOR
            return failure_of(folder, part.kind)
        if part.kind in SUMMARIES and not ran_a_test(part, folder):
            return RAN_NOTHING
        # The result bundle is large, and only a failure is looked into.
        for bundle in folder.glob("*.xcresult"):
            shutil.rmtree(bundle)
        return "PASSED"

    def make_ready(self, log):
        """Makes the Mac as it was before the job's first part, writing what the commands say to `log`. Returns what a reader of the
        part's result must know of it. Anywhere but on one of GitHub's Macs it does nothing."""
        if not is_hosted_mac(self.environment):
            return []

        def order(*command):
            """Runs one command. None is needed: what stays undone is in the notes, and in the log."""
            return self.run(list(command), READY_SECONDS, log, self.root)

        notes = []
        first_part = "kept" not in self.state
        if first_part:
            # Before the first part: a copy of the settings, and whether each folder's is whole.
            self.state["kept"] = {}
            for place in SETTINGS:
                (self.work / "kept" / place).mkdir(parents=True, exist_ok=True)
                # An empty copy is the whole of a folder that isn't there yet, as VoiceOver's on a fresh Mac.
                self.state["kept"][place] = (is_missing(self.home / place)
                                             or order("rsync", "-a", f"{self.home / place}/", f"{self.work / 'kept' / place}/") == 0)
            # The permissions too, whatever the list has: a VoiceOver part may still come by mail. By SQLite, since the system has the
            # databases open. Only a copy that was made is put back: SQLite would empty a database for want of one.
            copies = {f"/{PERMISSIONS}": self.work / "kept" / "system.db", str(self.home / PERMISSIONS): self.work / "kept" / "user.db"}
            self.state["permissions"] = [(database, str(copy)) for database, copy in copies.items()
                                         if order("sudo", "sqlite3", database, f".backup '{copy}'") == 0]
        else:
            order("sudo", "killall", "-KILL", *LEFT_RUNNING)
            # The service that holds the settings in memory ends before they are put back, so that it can't write over them, and
            # after it, so that it reads them.
            order("killall", "-KILL", "cfprefsd")
            for place, whole in self.state["kept"].items():
                if is_missing(self.home / place) and not any((self.work / "kept" / place).iterdir()):
                    continue
                # Files that are new go too, but only if the copy surely had all that there were.
                status = order("rsync", "-a", "-i", *(["--delete"] if whole else []), f"{self.work / 'kept' / place}/", f"{self.home / place}/")
                if status != 0 or not whole:
                    notes.append(f"not all of {place} was put back")
            order("killall", "-KILL", "cfprefsd")
            # The system starts VoiceOver again while its setting is on, as it was until now.
            order("killall", "-KILL", "VoiceOver")
            if (self.home / LIBRARY).exists():
                (self.work / "left").mkdir(exist_ok=True)
                shutil.move(str(self.home / LIBRARY), str(self.work / "left" / f"library-{len(self.state['parts'])}"))
            for path in (self.root / BENCH_FOLDER).glob("*"):
                if path.is_file():
                    path.unlink()
            kinds = {part["kind"] for part in self.state["parts"][:-1]}
            if "voiceover" in kinds:
                back = [order("sudo", "sqlite3", database, f".restore '{copy}'") for database, copy in self.state["permissions"]]
                if back != [0, 0]:
                    notes.append("not all permissions were put back")
                order("sudo", "killall", "tccd")
                for command in AFTER_VOICEOVER:
                    order(*command)
            # Asked only after a part that had one: asking starts the simulators' service. Ending CoreSimulatorService here
            # did not stop late-job boot failures on December 25, 2026 (TL103), but still leaves no simulator service running.
            if kinds & {"iphone-tests", "sound-restarts"}:
                # A simulator that didn't answer isn't asked: each call could stand until its limit, before every later part.
                if not any(part["verdict"] == shared_list.NO_SIMULATOR for part in self.state["parts"]):
                    order("xcrun", "simctl", "shutdown", "all")
                    order("xcrun", "simctl", "erase", "all")
                order("sudo", "killall", "-9", SIMULATOR_SERVICE)
        # Before a job's first part, restart coreaudiod as the other jobs do (tests.yml, "Restart the audio service").
        # Before later parts, restart it only if the sound service gives no output device (TL103).
        if first_part or order(*AUDIO_OUTPUT_CHECK) != 0:
            if not restart_audio(order, self.clock):
                notes.append(f"the sound service gave no output device in {AUDIO_WAIT_SECONDS} s")
        if order("pgrep", "-x", "VoiceOver") == 0:
            notes.append("VoiceOver was still on")
        order(*MACHINE_STATE)
        if first_part:
            self.state["pulse"] = self.pulse(log)
        self.keep_state()
        return notes

    def end(self):
        """Says how this job's parts ended. Fails if one didn't pass or isn't called done, so that the run's page shows it, and if no
        round came to find nothing left: then rounds broke, which their steps don't show."""
        marks = self.marks()
        fine = [part for part in self.state["parts"] if part["verdict"] == "PASSED" and part["name"] in marks.done]
        for part in self.state["parts"]:
            told = "" if part["name"] in marks.done else ", but its results may not have been uploaded"
            print(f"{part['name']}: {part['verdict']}{told}")
        if any(part["verdict"] == shared_list.NO_SIMULATOR for part in self.state["parts"]):
            print("This Mac could not boot a simulator, so it took no more iPhone parts.")
        if self.state.get("slower", 1) >= TOO_SLOW:
            print(f"This Mac had become {self.state['slower']:.0f} times slower, so it took no more parts.")
        if not self.state["parts"]:
            print("This job did no part.")
        over = self.environment.get("LIST_OVER") == "true"
        if not over:
            print("This job didn't come to the end of the list. Its steps above say why.")
        return 0 if over and len(fine) == len(self.state["parts"]) else 1


def main(argv):
    """Does one step of a round, or refuses anywhere but on GitHub."""
    if not runner_settings.on_github_runner(os.environ):
        print("runner_list.py ends programs and replaces settings, so it runs only on a GitHub runner.", file=sys.stderr)
        return 2
    steps = {"choose": Job.choose, "do": Job.do, "end": Job.end}
    if len(argv) != 1 or argv[0] not in steps:
        print("usage: runner_list.py choose|do|end", file=sys.stderr)
        return 2
    return steps[argv[0]](Job(ROOT, Path.home(), os.environ, time.time, run_command))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
