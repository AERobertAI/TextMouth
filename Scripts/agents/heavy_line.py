#!/usr/bin/env python3
"""heavy_line.py: runs a command when it is its turn, so that the agents' commands never overload this Mac together (TL100).

    python3 -I -B Scripts/agents/heavy_line.py [--light] [--since HH:MM] [--as NAME] COMMAND [ARGUMENT...]
    python3 -I -B Scripts/agents/heavy_line.py status
    python3 -I -B Scripts/agents/heavy_line.py --help

It ends with the command's exit status. It prints to stderr only when it had to wait.
--light puts a script of your own that only merges, parses, lints or reads in the light lane (git and `make lint-...` go there
by themselves). --since gives back a lost place, only when the orchestrator says so. --as names you in `status`; without it the
name is your worktree's folder. A swiftc that names no number of jobs gets -j2.

Rules the line enforces (the numbers are settings, see DEFAULTS):
- Two lanes, heavy and light, two places each, first come, first served.
- No place for what can't start yet: what a command needs (free disk, memory, the heavy-work lock) is looked at before it takes
  a place. While it is short the next one goes first, and it keeps its turn.
- A heavy place goes back by itself when the command's processes together use under 200 MB, with no compiler, for a minute.
  The command goes on. When it grows again it takes a place back if one is free, and until then the line counts it as heavy.
  A command over its time (10 minutes, 60 for typecheck.py) is named in `status` and the log, and keeps its place: taking it
  would let a third heavy program start, and a small one has lost it already.
- When the command ends, is stopped, or its caller dies, all its processes end too (SIGTERM, then SIGKILL). So don't leave a
  program running behind the line (nohup, `&` in a script that then ends). A keeper process does the same when this script
  itself is killed with SIGKILL.

The state (settings.json, jobs/, log, and the place files) is in build/orchestrator/line/ of the main checkout. While the old
line's folder build/orchestrator/dec21/turns/ exists, its place files are used instead, so old and new keep to the same two
places, and new commands wait behind every command still waiting in the old line.
"""
import ctypes
import fcntl
import json
import os
import random
import re
import signal
import subprocess
import sys
import time
from pathlib import Path

# Importing a sibling must leave no __pycache__ folder in the repository (set before the import below).
sys.dont_write_bytecode = True
# The siblings are imported by path: python3 -I leaves this script's folder out of sys.path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import heavy_lock  # noqa: E402
import lock_tickets  # noqa: E402
import process_groups  # noqa: E402
import repo_paths  # noqa: E402
import resource_guard  # noqa: E402

# Set for a turn's command to the lane it runs in, so that whatever it starts knows it (the old line's name, kept).
INSIDE = "TEXTMOUTH_INSIDE_TURN"
# Names another state folder, for tests.
STATE_VARIABLE = "TEXTMOUTH_LINE_DIR"
# A record's deadline for lock_tickets: a job leaves the line when its process ends, never by time.
NEVER = 1e18
# How many place files are looked at when counting the ones held, however few places the settings allow.
MOST_PLACES = 8
# Program names that are a compiler or linker: a command that runs one is heavy, whatever memory it shows.
COMPILERS = {"swiftc", "swift-frontend", "swift-driver", "swift-build", "swift", "clang", "clang++", "ld", "xcodebuild"}

# A command's row: how long it may run before it is named, what must be there before it takes a place (0 is no need), whether
# it takes the heavy-work lock itself, and by how much it steps ahead in the line.
HEAVY_LOCK_ROW = {"disk_gb": resource_guard.MIN_FREE_DISK_GB, "memory_level": resource_guard.MIN_MEMORY_LEVEL,
                  "memory_percent": 0, "lock": True}
DEFAULTS = {
    "places": {"heavy": 2, "light": 2},
    "closed": {},           # lane -> the reason it is closed: nobody gets a new place, everybody keeps their turn
    "poll_seconds": 0.5,    # how often a waiting or running job looks
    "sample_seconds": 3,    # how often a running job's processes are looked at
    "grace_seconds": 5,     # between SIGTERM and SIGKILL
    "small_mb": 200,
    "small_seconds": 60,
    "patience_seconds": 600,    # after this long, a command starts although memory_percent is short
    "default": {"minutes": 10, "memory_percent": 25, "memory_level": 0, "disk_gb": 0, "lock": False,
                "head_start_seconds": 0},
    # By the file name of any word of the command. `make typecheck-...` counts as typecheck.py.
    "commands": {"typecheck.py": {**HEAVY_LOCK_ROW, "minutes": 60},
                 "run_locked.py": dict(HEAVY_LOCK_ROW),
                 "run_suite.py": {**HEAVY_LOCK_ROW, "minutes": 60},
                 "check_files.py": {"head_start_seconds": 600}},
    "exceptions": [],       # {"until": "YYYY-MM-DD HH:MM", "reason": text, "set": {any of the above}}
}


def state_folder():
    """The folder of the line's files."""
    named = os.environ.get(STATE_VARIABLE)
    return Path(named) if named else repo_paths.main_checkout() / "build" / "orchestrator" / "line"


STATE = state_folder()
# The orchestrator's folder, which also holds the heavy-work lock and the old line.
ORCHESTRATOR = STATE.parent
OLD_LINE = ORCHESTRATOR / "dec21" / "turns"
heavy_lock.LOCK = ORCHESTRATOR / "heavy-lock"
heavy_lock.FIRST = ORCHESTRATOR / "heavy-lock-first.json"


# ---- Settings ----

def merged(base, given, where, problems):
    """`base` with the values of `given` that fit it; what doesn't fit is named in `problems` and left as it was."""
    if isinstance(base, dict):
        if not isinstance(given, dict):
            problems.append(f"{where.rstrip('.') or 'the file'} is not an object")
            return base
        result = dict(base)
        for key, value in given.items():
            if where == "closed.":
                template = "" if key in DEFAULTS["places"] else None    # A lane's name.
            elif where == "commands.":
                template = base.get(key, {})
                # A row may set any key of the default row, so it is judged against that and keeps only what was said.
                row = merged({**DEFAULTS["default"], **template}, value, f"{where}{key}.", problems)
                said = set(template) | (set(value) if isinstance(value, dict) else set())
                result[key] = {name: row[name] for name in said if name in row}
                continue
            else:
                template = base.get(key)
            if template is None:
                problems.append(f"{where}{key} is not a setting")
            else:
                result[key] = merged(template, value, f"{where}{key}.", problems)
        return result
    if isinstance(base, bool):
        fits = isinstance(given, bool)
    elif isinstance(base, str):
        fits = isinstance(given, str)
    else:
        fits = isinstance(given, (int, float)) and not isinstance(given, bool) and given >= 0
    if not fits:
        problems.append(f"{where.rstrip('.')} has a wrong value")
    return given if fits else base


def load_settings():
    """The settings as they are now: (settings, problems, exceptions in force). Never fails."""
    problems, active, given = [], [], {}
    try:
        given = json.loads((STATE / "settings.json").read_text())
    except FileNotFoundError:
        problems.append("there is no settings.json, so the built-in values hold")
    except (OSError, ValueError) as error:
        problems.append(f"settings.json can't be read ({error}), so the built-in values hold")
    exceptions = given.pop("exceptions", []) if isinstance(given, dict) else []
    settings = merged(DEFAULTS, given, "", problems)
    for entry in exceptions if isinstance(exceptions, list) else []:
        try:
            until = time.mktime(time.strptime(entry["until"], "%Y-%m-%d %H:%M"))
            change, reason = entry["set"], str(entry.get("reason", "no reason given"))
        except (KeyError, TypeError, ValueError):
            problems.append("an exception without a readable \"until\" and \"set\" is ignored")
            continue
        if time.time() < until:
            settings = merged(settings, change, "", problems)
            active.append(f"Exception until {entry['until']}: {reason}.")
    return settings, problems, active


def row_of(command, settings):
    """The row that holds for `command`: the default, with every matching command's row over it."""
    names = [Path(word).name for word in command]
    if names[0] in ("make", "gmake") and any(word.startswith("typecheck") for word in command[1:]):
        names.append("typecheck.py")
    row = dict(settings["default"])
    for name in names:
        row.update(settings["commands"].get(name, {}))
    if "--no-lock" in command:
        row["lock"] = False
    if "--remote" in command:    # It builds on GitHub, so it needs nothing of this Mac.
        row.update(lock=False, disk_gb=0, memory_level=0)
    return row


# ---- What a command needs ----

CACHE = {}


def cached(key, seconds, make):
    """`make()`, asked again only after `seconds`."""
    if key not in CACHE or time.monotonic() - CACHE[key][0] > seconds:
        CACHE[key] = (time.monotonic(), make())
    return CACHE[key][1]


def memory_percent():
    """The percentage of memory that macOS calls available; 100 when it can't be read, so that nobody waits for nothing."""
    try:
        text = subprocess.run(["/usr/bin/memory_pressure"], capture_output=True, text=True, timeout=10).stdout
        return int(re.search(r"free percentage: (\d+)%", text).group(1))
    except (OSError, subprocess.SubprocessError, AttributeError):
        return 100


def removable_bytes():
    """What typecheck.py's unused work folders take: a holder of the heavy-work lock removes them itself to make room."""
    ios = str(Path(__file__).resolve().parent.parent / "ios")
    sys.path.insert(0, ios)
    try:
        import typecheck
    finally:
        sys.path.remove(ios)
    return sum(typecheck.tree_bytes(folder) for folder in typecheck.work_folders(ORCHESTRATOR.parent / "typecheck")
               if not typecheck.folder_in_use(folder))


def lock_holder():
    """Who holds or is about to hold the heavy-work lock, or None."""
    mark = heavy_lock.first_in_line()
    if mark:
        return mark.get("name", "?")
    if heavy_lock._owner_alive(heavy_lock.LOCK):
        return (heavy_lock.owner() or {}).get("name", "?")
    waiting = heavy_lock.line(clean=False)
    return waiting[0][1].get("name", "?") if waiting else None


def shortfall(job, jobs, settings):
    """What keeps `job` from starting at all, as the end of "waits for ...", or None. Places are not looked at here."""
    if job["lane"] != "heavy":
        return None
    row = row_of(job["command"], settings)
    if row["lock"]:
        other = next((j for j in jobs if j["state"] == "running" and row_of(j["command"], settings)["lock"]), None)
        holder = other["name"] if other else lock_holder()
        if holder:
            return f"the heavy-work lock, held by {holder}"
    if row["disk_gb"] or row["memory_level"]:
        now = cached("readings", 2, resource_guard.readings)
        free = None if now["disk"] is None else now["disk"] / resource_guard.GIB
        if free is not None and free < row["disk_gb"] and row["lock"]:
            free += cached("removable", 60, removable_bytes) / resource_guard.GIB
        if row["disk_gb"] and (free is None or free < row["disk_gb"]):
            return f"{row['disk_gb']:g} GB of free disk (now {'unknown' if free is None else f'{free:.1f}'})"
        if row["memory_level"] and (now["memory"] is None or now["memory"] < row["memory_level"]):
            return f"a memory level of {row['memory_level']:g} (now {now['memory']})"
    if row["memory_percent"] and time.time() - job["since"] < settings["patience_seconds"]:
        available = cached("percent", 5, memory_percent)
        if available < row["memory_percent"]:
            return f"{row['memory_percent']:g} percent of memory available (now {available})"
    return None


# ---- Jobs and places ----

class Guard:
    """The one lock under which places are given and job records are written and read."""

    def __enter__(self):
        STATE.mkdir(parents=True, exist_ok=True)
        self.handle = (STATE / "guard").open("a")
        fcntl.flock(self.handle, fcntl.LOCK_EX)

    def __exit__(self, *_):
        self.handle.close()


def jobs_now(clean=True):
    """The records of every waiting and running job, oldest turn first. Call under Guard."""
    records = []
    for path, record in lock_tickets.line(STATE / "jobs", 0, clean=clean):
        if "state" in record:    # A record its owner has not filled in yet has none.
            records.append({**record, "path": str(path)})
    return sorted(records, key=lambda record: (record["order"], record["path"]))


def save(path, job):
    """Writes `job` into its ticket file, in place, so that the kernel's lock on it stays. Call under Guard."""
    path.write_text(json.dumps(job))


def place_folder():
    """Where the place files are: the old line's folder while it exists, so both lines share the places."""
    return OLD_LINE if OLD_LINE.is_dir() else STATE


def lock_file(path):
    """`path` opened and locked by this process, or None when another holds it."""
    handle = open(path, "a")
    try:
        fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return handle
    except BlockingIOError:
        handle.close()
        return None


def take_place(lane, jobs, settings):
    """A free place of `lane`, as (number, locked file), or None. Call under Guard."""
    allowed = settings["places"][lane]
    # The old line's heavy places were named "place" before there were two lanes.
    prefix = "place" if lane == "heavy" else lane
    free = []
    held = 0
    for number in range(1, max(allowed, MOST_PLACES) + 1):
        handle = lock_file(place_folder() / f"{prefix}-{number}")
        if handle is None:
            held += 1
        else:
            free.append((number, handle))
    # A job that gave its place back and grew again fills one, although it holds no file.
    unplaced = sum(1 for j in jobs if j["lane"] == lane and j["state"] == "running" and j["heavy"] and j["place"] is None)
    taken = None
    if held + unplaced < allowed:
        taken = next((entry for entry in free if entry[0] <= allowed), None)
    for entry in free:
        if entry is not taken:
            entry[1].close()
    return taken


def old_line_waits():
    """Whether a command still waits in the old line: it came before every command here, so it goes first."""
    for ticket in OLD_LINE.glob("heavy-line-*"):
        if heavy_lock.process_runs(ticket.name.rsplit("-", 1)[1]):
            return True
    return False


def closed_reason(lane, settings):
    """Why `lane` is closed, or None. The old line's closed-heavy file closes the heavy lane too."""
    if lane == "heavy" and (OLD_LINE / "closed-heavy").exists():
        return "the orchestrator closed it (closed-heavy)"
    return settings["closed"].get(lane)


def admit(job, jobs, settings):
    """(place, None) when `job` may start now, else (None, what it waits for). Call under Guard."""
    lane = job["lane"]
    reason = closed_reason(lane, settings)
    if reason:
        return None, f"the closed {lane} lane: {reason}"
    if lane == "heavy" and old_line_waits():
        return None, "the commands still waiting in the old line"
    short = shortfall(job, jobs, settings)
    if short:
        return None, short
    for other in jobs:
        if other["path"] == job["path"]:
            break
        if other["lane"] == lane and other["state"] == "waiting" and not shortfall(other, jobs, settings):
            return None, f"its turn, behind {other['name']}"
    place = take_place(lane, jobs, settings)
    return (place, None) if place else (None, "a free place")


# ---- Processes ----

def processes():
    """Every process that runs now (an ended one not yet collected does not): {pid: (parent, group, memory in KB, start,
    program name)}."""
    text = subprocess.run(["/bin/ps", "-axo", "pid=,ppid=,pgid=,rss=,state=,lstart=,comm="], capture_output=True, text=True,
                          env={**os.environ, "LC_ALL": "C"}).stdout
    table = {}
    for line in text.splitlines():
        words = line.split(None, 10)
        if len(words) == 11 and not words[4].startswith("Z"):
            table[int(words[0])] = (int(words[1]), int(words[2]), int(words[3]), " ".join(words[5:10]), Path(words[10]).name)
    return table


LIBPROC = ctypes.CDLL("/usr/lib/libproc.dylib")


def footprint_kb(pid):
    """The memory `pid` takes as Activity Monitor counts it, in KB, compressed pages included; 0 when it can't be read.
    The resident size alone falls when macOS compresses an idle program, and a big one would then pass for small."""
    usage = (ctypes.c_uint64 * 32)()    # struct rusage_info_v2: a 16-byte UUID, then 64-bit fields; the eighth is it.
    if LIBPROC.proc_pid_rusage(pid, 2, ctypes.byref(usage)):
        return 0
    return usage[9] // 1024


def family(table, leader, seen):
    """The processes of the command led by `leader`: its group, everything those started (a child may make a group of its own,
    as typecheck.py's builds do), and those `seen` before whose parent has since ended. Adds them to `seen`."""
    members = {pid for pid, row in table.items() if pid == leader or row[1] == leader}
    members |= {pid for pid, start in seen.items() if pid in table and table[pid][3] == start}
    grew = True
    while grew:
        children = {pid for pid, row in table.items() if row[0] in members} - members
        members |= children
        grew = bool(children)
    members.discard(os.getpid())
    seen.update({pid: table[pid][3] for pid in members})
    return members


def end_family(leader, seen, grace):
    """Ends every process of the command: SIGTERM, a chance to clean up, then SIGKILL."""
    for sent in (signal.SIGTERM, signal.SIGKILL):
        members = family(processes(), leader, seen)
        if not members:
            return
        for pid in members:
            try:
                os.kill(pid, sent)
            except (ProcessLookupError, PermissionError):
                pass
        until = time.monotonic() + grace
        while time.monotonic() < until and family(processes(), leader, seen):
            time.sleep(min(0.1, grace))


class Keeper:
    """A forked process that ends the command's processes when this one dies without saying "done" (SIGKILL included): it
    reads a pipe that only this process writes to, and the kernel closes it however this process ends."""

    def __init__(self, leader, grace):
        read, write = os.pipe()
        self.pid = os.fork()
        if self.pid == 0:
            os.setsid()    # A signal to the caller's group must not take the keeper with it.
            # Drop every other file, above all the locks, which would otherwise stay held while the keeper lives.
            os.closerange(3, read)
            os.closerange(read + 1, 256)
            # The caller's output too: its pipe must not wait for the keeper.
            nothing = os.open(os.devnull, os.O_RDWR)
            for standard in (0, 1, 2):
                os.dup2(nothing, standard)
            seen, text = {}, b""
            while True:
                more = os.read(read, 65536)
                if not more:
                    break
                text += more
                *lines, text = text.split(b"\n")
                for line in lines:
                    if line == b"done":
                        os._exit(0)
                    seen.update({int(pid): start for pid, start in json.loads(line).items()})
            end_family(leader, seen, grace)
            os._exit(0)
        os.close(read)
        self.pipe = write

    def tell(self, message):
        """Sends one line to the keeper."""
        try:
            os.write(self.pipe, message.encode() + b"\n")
        except OSError:
            pass    # A keeper that died keeps nothing; the command runs on.

    def stop(self):
        """Says that the command's processes are dealt with, and waits for the keeper to end."""
        self.tell("done")
        os.close(self.pipe)
        os.waitpid(self.pid, 0)


# ---- One job ----

def shown(command):
    """`command` as one short line for reading aloud: paths cut to their last name."""
    words = [Path(word).name if word.startswith("/") else word for word in command]
    text = " ".join(" ".join(words).split())    # A -c program has lines of its own.
    return text if len(text) <= 100 else text[:97] + "..."


def log(event, job, **more):
    """Adds one line to the log: what happened to which job."""
    entry = {"at": time.strftime("%H:%M:%S"), "event": event, "name": job["name"], "lane": job["lane"],
             "command": shown(job["command"]), **more}
    STATE.mkdir(parents=True, exist_ok=True)
    with open(STATE / "log", "a") as handle:
        handle.write(json.dumps(entry) + "\n")


def say(text):
    """Prints a line of this script's own, apart from the command's output."""
    print(f"heavy_line: {text}", file=sys.stderr, flush=True)


class Job:
    """This process's command, from its turn in the line to its end."""

    def __init__(self, command, lane, name, given_back):
        settings, problems, _ = load_settings()
        for problem in problems:
            if "no settings.json" not in problem:
                say(problem)
        head_start = max(given_back, row_of(command, settings)["head_start_seconds"])
        now = time.time()
        self.record = {"name": name, "lane": lane, "command": command, "pid": os.getpid(), "deadline": NEVER,
                       "since": now, "order": now - head_start, "state": "waiting", "place": None, "heavy": True,
                       "waits_for": "", "started": None, "over": False}
        self.caller = os.getppid()
        self.place = None

    def check_caller(self):
        """Ends this script, and with it the command, when the one who called it is gone."""
        if os.getppid() != self.caller:
            say("the shell that called this has ended, so the command was stopped; run it in the foreground of its call")
            raise SystemExit(128 + signal.SIGTERM)

    def update(self, **changes):
        """Changes the record, under Guard."""
        self.record.update(changes)
        save(self.path, self.record)

    def wait(self):
        """Waits until the job may start and takes its place."""
        told = False
        while True:
            self.check_caller()
            settings = load_settings()[0]
            with Guard():
                jobs = jobs_now()
                mine = {**self.record, "path": str(self.path)}
                place, why = admit(mine, jobs, settings)
                if place:
                    self.place = place[1]
                    self.update(state="running", place=place[0], started=time.time(), waits_for="")
                    return
                self.update(waits_for=why)
            if not told and time.time() - self.record["since"] > 5:
                say(f"waiting for {why}")
                told = True
            time.sleep(random.uniform(0.6, 1.4) * settings["poll_seconds"])

    def give_back(self):
        """Lets go of the place, under Guard."""
        self.place.close()
        self.place = None

    def sample(self, child, keeper, seen, small_since, settings):
        """One look at the running command: tells the keeper what runs, names a late command, and gives back or takes back
        its place. Returns since when the command has been small, or None."""
        table = processes()
        members = family(table, child.pid, seen)
        keeper.tell(json.dumps({pid: seen[pid] for pid in members}))
        limit = row_of(self.record["command"], settings)["minutes"]
        if not self.record["over"] and time.time() - self.record["started"] > limit * 60:
            with Guard():
                self.update(over=True)
            log("over time", self.record, limit_minutes=limit)
        if self.record["lane"] != "heavy":
            return None
        megabytes = sum(max(table[pid][2], footprint_kb(pid)) for pid in members) / 1024
        small = megabytes < settings["small_mb"] and not any(table[pid][4] in COMPILERS for pid in members)
        small_since = (small_since or time.monotonic()) if small else None
        with Guard():
            if small and self.record["heavy"] and time.monotonic() - small_since >= settings["small_seconds"]:
                if self.place:
                    self.give_back()
                    log("place returned", self.record, megabytes=round(megabytes))
                self.update(place=None, heavy=False)
            elif not small and self.place is None:
                others = [j for j in jobs_now() if j["path"] != str(self.path)]
                place = take_place("heavy", others, settings)
                if place:
                    self.place = place[1]
                    log("place taken back", self.record, megabytes=round(megabytes))
                elif not self.record["heavy"]:
                    log("heavy again, no place free", self.record, megabytes=round(megabytes))
                self.update(heavy=True, place=place[0] if place else None)
        return small_since

    def watch(self, child, keeper, seen):
        """Waits for the command to end, meanwhile giving its place back when it is small and naming it when it is late."""
        small_since, sampled = None, 0
        while True:
            settings = load_settings()[0]
            try:
                return child.wait(timeout=settings["poll_seconds"])
            except subprocess.TimeoutExpired:
                pass
            self.check_caller()
            if time.monotonic() - sampled >= settings["sample_seconds"]:
                sampled = time.monotonic()
                small_since = self.sample(child, keeper, seen, small_since, settings)

    def execute(self):
        """Runs the command in a process group of its own; returns its exit status. Its processes end with this script."""
        settings = load_settings()[0]
        command = ["/usr/sbin/taskpolicy", "-c", "utility", *with_few_jobs(self.record["command"])]
        # At 15, or lower if this script stands lower. macOS refuses even os.nice(0) at 20, the lowest (TL116).
        priority = max(15, os.getpriority(os.PRIO_PROCESS, 0))
        child = subprocess.Popen(command, start_new_session=True,
                                 preexec_fn=lambda: os.setpriority(os.PRIO_PROCESS, 0, priority),
                                 env={**os.environ, INSIDE: self.record["lane"]})
        seen = {}
        keeper = Keeper(child.pid, settings["grace_seconds"])
        try:
            return exit_status(self.watch(child, keeper, seen))
        finally:
            # A second signal must not cut the cleaning up short.
            for number in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
                signal.signal(number, signal.SIG_IGN)
            end_family(child.pid, seen, load_settings()[0]["grace_seconds"])
            process_groups.collect(child)
            keeper.stop()

    def run(self):
        """The whole turn: the line, the command, the log."""
        with lock_tickets.ticket(STATE / "jobs", self.record["name"], NEVER) as self.path:
            with Guard():
                save(self.path, self.record)
            self.wait()
            waited = time.time() - self.record["since"]
            if waited > 5:
                say(f"waited {waited:.0f} s for a turn")
            status = None
            try:
                status = self.execute()
                return status
            finally:
                if self.place:
                    self.place.close()
                log("ended", self.record, waited=round(waited), ran=round(time.time() - self.record["started"]),
                    status=status)


def exit_status(status):
    """A Popen status as a shell would give it."""
    return status if status >= 0 else 128 - status


def with_few_jobs(command):
    """`command` with "-j2" added when it is swiftc, straight or through xcrun, and names no number of jobs itself."""
    at = next((i for i, word in enumerate(command[:6]) if Path(word).name == "swiftc"), None)
    if at is None or any(re.fullmatch(r"-j\d*|-num-threads", word) for word in command):
        return command
    return [*command[:at + 1], "-j2", *command[at + 1:]]


def lane_of(command):
    """The lane of a command that doesn't say so itself: "light" for git and for one of make's lints."""
    program = Path(command[0]).name
    targets = [word for word in command[1:] if "=" not in word and not word.startswith("-")]
    is_lint = program in ("make", "gmake") and bool(targets) and all(word.startswith("lint-") for word in targets)
    return "light" if program == "git" or is_lint else "heavy"


def seconds_since(clock):
    """The seconds since `clock`, a time of day written HH:MM, was last on the clock; 0 when that is more than two hours ago."""
    hours, minutes = map(int, clock.split(":"))
    now = time.localtime()
    seconds = ((now.tm_hour - hours) * 3600 + (now.tm_min - minutes) * 60 + now.tm_sec) % 86400
    return seconds if seconds <= 7200 else 0


def default_name():
    """The caller's worktree folder, or else the current folder's name."""
    done = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True)
    return Path(done.stdout.strip() or os.getcwd()).name


# ---- status ----

def old_places(jobs):
    """How many heavy places commands of the old line hold. Call under Guard."""
    if not OLD_LINE.is_dir():
        return 0
    held = 0
    for number in range(1, MOST_PLACES + 1):
        handle = lock_file(OLD_LINE / f"place-{number}")
        if handle:
            handle.close()
        else:
            held += 1
    return held - sum(1 for job in jobs if job["lane"] == "heavy" and job["place"])

def counted(number, noun):
    """"1 place", "2 places"."""
    return f"{number:g} {noun}{'' if number == 1 else 's'}"


def clock(stamp):
    """A time in seconds as HH:MM."""
    return time.strftime("%H:%M", time.localtime(stamp))


def status_lines():
    """The state of the line, one plain sentence a line."""
    settings, problems, active = load_settings()
    with Guard():
        jobs = jobs_now(clean=False)
        old_holders = old_places(jobs)
    lines = [f"Note: {problem}." for problem in problems] + active
    for lane in ("heavy", "light"):
        reason = closed_reason(lane, settings)
        if reason:
            lines.append(f"The {lane} lane is closed: {reason}.")
        holders = [j for j in jobs if j["lane"] == lane and j["state"] == "running"]
        lines.append(f"The {lane} lane has {counted(settings['places'][lane], 'place')}; "
                     f"{counted(len(holders), 'command')} of it running.")
        for job in holders:
            minutes = (time.time() - job["started"]) / 60
            how = f"holds {lane} place {job['place']}" if job["place"] else (
                "runs without a place, though heavy again" if job["heavy"] else "runs without a place, being small")
            late = f" It is over its limit of {row_of(job['command'], settings)['minutes']:g} minutes." if job["over"] else ""
            lines.append(f"{job['name']} {how}, running since {clock(job['started'])} ({minutes:.0f} minutes): "
                         f"{shown(job['command'])}.{late}")
        waiting = [j for j in jobs if j["lane"] == lane and j["state"] == "waiting"]
        for number, job in enumerate(waiting, 1):
            lines.append(f"Number {number} waiting for {lane}: {job['name']}, since {clock(job['since'])}, "
                         f"for {job['waits_for'] or 'a first look'}: {shown(job['command'])}.")
    old = sum(1 for ticket in OLD_LINE.glob("*-line-*") if heavy_lock.process_runs(ticket.name.rsplit("-", 1)[1]))
    if old:
        lines.append(f"Waiting in the old line: {counted(old, 'command')}.")
    if old_holders:
        lines.append(f"Heavy places held by commands of the old line: {old_holders}.")
    try:
        entries = [json.loads(line) for line in (STATE / "log").read_text().splitlines()[-200:]]
    except (OSError, ValueError):
        entries = []
    for entry in [e for e in entries if e["event"] == "ended"][-3:]:
        how = "was stopped" if entry["status"] is None else f"ended with status {entry['status']}"
        lines.append(f"Ran last: {entry['name']}, {entry['lane']}, {how} at {entry['at']} after {entry['ran']} seconds: "
                     f"{entry['command']}.")
    return lines


# ---- The command line ----

def usage(status):
    """Prints how to call this script and returns `status`."""
    print(__doc__, file=sys.stdout if status == 0 else sys.stderr)
    return status


def stop_on_signal(number, _frame):
    """A stop asked for from outside: leave through every `finally`, which ends the command's processes."""
    raise SystemExit(128 + number)


def main(arguments):
    """Reads the options, waits for the turn, runs the command and returns its exit status."""
    is_light, given_back, name = False, 0, None
    while arguments and arguments[0].startswith("-"):
        option, arguments = arguments[0], arguments[1:]
        if option in ("-h", "--help"):
            return usage(0)
        if option == "--light":
            is_light = True
        elif option in ("--since", "--as") and arguments:
            value, arguments = arguments[0], arguments[1:]
            if option == "--as":
                name = value
            elif re.fullmatch(r"\d\d?:\d\d", value):
                given_back = seconds_since(value)
            else:
                return usage(2)
        else:
            return usage(2)
    if arguments == ["status"]:
        print("\n".join(status_lines()))
        return 0
    if not arguments:
        return usage(2)
    lane = "light" if is_light else lane_of(arguments)
    outer = os.environ.get(INSIDE)
    if outer == "heavy" or outer == lane:
        # The turn that started this one covers it. (A heavy command inside a light turn still needs a heavy place.)
        return exit_status(subprocess.run(with_few_jobs(arguments)).returncode)
    for number in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
        signal.signal(number, stop_on_signal)
    return Job(arguments, lane, name or default_name(), given_back).run()


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
