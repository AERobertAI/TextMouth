#!/usr/bin/env python3
"""mac-list.py: has a list of test parts done on GitHub's Macs, adds parts to it while it runs, and says how it stands (TL95).

Usage:
  python3 -I -B Scripts/agents/mac-list.py send LIST.json FOLDER [--message TEXT] [--dry-run] [--resume-at COMMIT]
      Has the list done by this checkout's last commit, and asks again until every part is done. That takes hours, so run it in the
      background. The same command goes on where it stopped, if it was cut off or parts were added after its end. --dry-run checks all
      that can be checked here, and sends nothing. TEXT is the pushed commit's message, which is public. Exit status: 0 if every
      part passed, 1 if not. With newer tools, use --resume-at with the original commit to continue an existing list.
  python3 -I -B Scripts/agents/mac-list.py add [--wait] [--now] PARTS.json... FOLDER [--before NAME] [--version COMMIT]
      Adds parts to the list of FOLDER, in front of the part NAME or at the end, done with COMMIT or else the list's own. When most
      Macs have ended and a new run would finish sooner, the parts are kept for the next run unless --now is given (TL108). Without
      --wait it takes one file and exits 3 if nobody is at work to send them. With --wait it takes one or more files, adds them in
      order as places free up (checking every 60 seconds), and exits 1 if no sender is at work or another refusal comes up.
  python3 -I -B Scripts/agents/mac-list.py relist PLAN.json FOLDER [--do]
      Gives the run at work of FOLDER a new plan: other order, parts left out, more than 20 waiting. PLAN.json is {"list": [...]} with
      the parts that the run shall still do, in this order; an entry is a part, or the name of one that the list has. Parts that are
      done or at work stay by themselves, and a part that has to move gets a new name, such as NAME-r2. Without --do it says what every
      Mac would do next and changes nothing. After it the sender mails nothing more to that run, and goes on collecting. A new
      voiceover part has to come from a checkout of its own version (TL115).
  python3 -I -B Scripts/agents/mac-list.py status FOLDER
      Says what each Mac does, which parts are done, and what is left, a sentence a line.
  python3 -I -B Scripts/agents/mac-list.py logs FOLDER PART
      Collects one part's logs for an older sender stuck on a large download. Leaves the sender and its mail in place.
  python3 -I -B Scripts/agents/mac-list.py recording RESULT
      Gets the Xcode recording for one part and prints its location. RESULT is the folder of its logs, the one with part.json.

LIST.json holds a request with a list, PARTS.json {"list": [...]} with the new parts alone. FOLDER, one for each list, gets the results;
it must be one that git ignores, such as build/lists/NAME. docs/developer/testing-github-list.md says how to write a list and how to read
its results. The work is github_run.py's.
"""
import argparse
import json
import sys
import time
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
# python3 -I leaves the script's folder out of the search path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import github_run  # noqa: E402
import shared_list  # noqa: E402

# The checkout that this script is in, whose last commit is sent.
ROOT = Path(__file__).resolve().parents[2]
# Shared definitions kept here under their existing names for callers and tests.
JOB_NAME = shared_list.JOB_NAME
seconds_of = shared_list.seconds_of
marks_of = shared_list.marks_of
# How often `add --wait` looks again when the list has no free place, in seconds; tests replace SLEEP.
WAIT_POLL_SECONDS = 60
SLEEP = time.sleep


def clock(seconds):
    """The time of day here at `seconds` since 1970."""
    return time.strftime("%H:%M", time.localtime(seconds))


def read_request(path):
    """The request with a list in the file `path`. A ValueError says what is wrong with it."""
    try:
        request = json.loads(Path(path).read_text(encoding="utf-8"))
    except json.JSONDecodeError as mistake:
        raise ValueError(f"{path} is no JSON: {mistake}")
    if not shared_list.parts(request):
        raise ValueError(f'{path} has no list: it must hold {{"list": [...]}}')
    return request


def send(given):
    """Has the list done; returns the exit status."""
    request = read_request(given.list)
    if github_run.git(ROOT, "status", "--porcelain"):
        raise github_run.RemoteFailure("this checkout has changes that aren't committed, and the Macs would work without them")
    folder = Path(given.folder).resolve()
    if given.resume_at is not None and not (folder / github_run.LIST_FILE).is_file():
        raise github_run.RemoteFailure("--resume-at needs an existing list folder")
    version = "HEAD" if given.resume_at is None else given.resume_at
    head = github_run.git(ROOT, "rev-parse", "--verify", "--end-of-options", f"{version}^{{commit}}")
    if given.dry_run:
        github_run.check_list(ROOT, head, request)
        # A plain dry run checks a proposed request without depending on the contents of a scratch folder.
        if given.resume_at is not None:
            github_run.check_list_folder(folder, github_run.request_key(ROOT, head, request))
        github_run.check_push(ROOT, github_run.commit_with_request(ROOT, head, request, given.message))
        listed = shared_list.parts(request)
        print(f"It could be sent. Nothing was. {shared_list.sentence(listed, shared_list.job_count(request, listed))}")
        return 0
    outcome = github_run.run_list(ROOT, head, request, folder, given.message)
    print("\n".join(lines(given.folder)))
    return 0 if not outcome["missing"] and all(each["verdict"] == "PASSED" for each in outcome["done"].values()) else 1


def place_for(folder, before, own_added):
    """Where to put the next file's parts when `--before` named `before`, and `own_added` names the parts this command added already:
    (the part name to pass to add_parts or None for the end, a short note when `before` is no longer waiting else '').
    Raises RemoteFailure when `before` is not in the list at all."""
    if before is None:
        return None, ""
    listed, _, _, _, done, _, left = standing(folder, with_lost=False)
    if before not in {part.name for part in listed}:
        raise github_run.RemoteFailure(f"the list has no part {before}")
    if before in left:
        return before, ""
    # `before` has started or ended: put the new parts at the front of the waiting parts, after those this same command added.
    last_own = max((index for index, name in enumerate(left) if name in own_added), default=-1)
    target = left[last_own + 1] if last_own + 1 < len(left) else None
    state = "ended" if before in done else "started"
    where = f"before {target}" if target else "at the end (no other part waits)"
    return target, f"{before} has {state}; placing {where}"


def add_waiting(files, folder, version=None, before=None, *, mail_now=False, sleep=None):
    """Adds each file of `files` to the list of `folder` in order, waiting WAIT_POLL_SECONDS whenever the list is full.
    Stops with status 1, leaving earlier files added and naming the files not added, when no sender is at work or any other refusal
    comes up."""
    pause = SLEEP if sleep is None else sleep
    own_added = set()
    # Check that `folder` holds a list before touching its sender lock.
    try:
        github_run.read_list(folder)
    except (github_run.RemoteFailure, ValueError, OSError) as refusal:
        print(f"mac-list: {refusal}; not added: {', '.join(files)}.", file=sys.stderr)
        return 1
    for index, path in enumerate(files):
        remaining = files[index:]
        try:
            entries = read_request(path)[shared_list.LIST_KEY]
        except (ValueError, OSError) as refusal:
            print(f"mac-list: {refusal}; not added: {', '.join(remaining)}.", file=sys.stderr)
            return 1
        names = [entry["name"] for entry in entries]
        waited = False
        while True:
            if not github_run.has_sender(folder):
                print(f"mac-list: no sender is at work any more; not added: {', '.join(remaining)}.", file=sys.stderr)
                return 1
            try:
                target, note = place_for(folder, before, own_added)
                mailed = github_run.add_parts(ROOT, folder, entries, version, target, mail_now=mail_now)
            except github_run.ListFull:
                if not waited:
                    github_run.list_progress(f"Waiting for a free place for {', '.join(names)}.")
                    waited = True
                pause(WAIT_POLL_SECONDS)
                continue
            except (github_run.RemoteFailure, ValueError, OSError) as refusal:
                print(f"mac-list: {refusal}; not added: {', '.join(remaining)}.", file=sys.stderr)
                return 1
            own_added.update(names)
            where = f" ({note})" if note else (f" before {target}" if target else "")
            github_run.list_progress(f"Added: {', '.join(names)}{where}.")
            if not mailed and not github_run.has_sender(folder):
                left_files = files[index + 1:]
                tail = f"; not added: {', '.join(left_files)}" if left_files else ""
                print(f"mac-list: no sender is at work any more{tail}.", file=sys.stderr)
                return 1
            break
    return 0


def add(given, sleep=None):
    """Adds parts to a list; returns the exit status."""
    if given.wait:
        return add_waiting(given.files, given.folder, given.version, given.before, mail_now=given.now, sleep=sleep)
    entries = read_request(given.list)[shared_list.LIST_KEY]
    mailed = github_run.add_parts(ROOT, given.folder, entries, given.version, given.before, mail_now=given.now)
    print(f"Added: {', '.join(entry['name'] for entry in entries)}.")
    if not mailed and not github_run.has_sender(given.folder):
        print("No sender is at work: send the list again with the same folder.")
        return 3
    if mailed and run_is_closed(given.folder):
        print("This run takes no more letters, so they wait for the next run.")
    elif mailed:
        print("The sender mails them to its run now." if given.now
              else "The sender mails them to its run, or keeps them for the next one if that is sooner; its log says which.")
    else:
        print("The sender has no run yet, and takes them along in its next one.")
    return 0


def next_takes(macs, waiting):
    """A sentence for each Mac of `macs` (ActiveMacs), the first to be free first: what it takes of `waiting`, the parts in order."""
    left, told = list(waiting), []
    for mac in sorted(macs, key=lambda mac: (mac.busy, mac.number)):
        chosen = next((part for part in left if part.minutes <= mac.left - mac.busy), None)
        at = f" is at {mac.part}, and then" if mac.part else ""
        if chosen is None:
            told.append(f"Mac {mac.number}{at} takes nothing more: no part is left that fits its time.")
        else:
            left.remove(chosen)
            told.append(f"Mac {mac.number}{at} takes {chosen.name}.")
    return told


def relist_lines(outcome, done_it):
    """What a new plan does, by the Relisted `outcome`, a sentence each; `done_it` says whether it was sent."""
    said = []
    if outcome.skipped:
        said.append(f"Left as they are, since they are done or at work: {', '.join(outcome.skipped)}.")
    if outcome.renamed:
        said.append(f"New names: {', '.join(f'{old} is now {new}' for old, new in outcome.renamed)}.")
    said.append(f"Left out: {', '.join(outcome.left_out) or 'nothing'}.")
    waiting = shared_list.parts({shared_list.LIST_KEY: outcome.plan}, most=None)
    said.append(f"Every Mac goes on with these {len(waiting)}, the next one first: {', '.join(part.name for part in waiting)}.")
    said += next_takes(outcome.macs, waiting)
    if done_it:
        said.append("Sent. The sender mails nothing more to this run, and goes on collecting. Parts added from now on wait for the next run.")
    else:
        said.append("Nothing was changed. With --do it is sent, and the sender then mails nothing more to this run, but goes on collecting.")
    return said


def relist(given):
    """Gives a run at work a new plan; returns the exit status."""
    plan = json.loads(Path(given.plan).read_text(encoding="utf-8"))
    if not isinstance(plan, dict) or not isinstance(plan.get(shared_list.LIST_KEY), list):
        raise ValueError(f'{given.plan} has no list: it must hold {{"list": [...]}}')
    outcome = github_run.relist(ROOT, given.folder, plan[shared_list.LIST_KEY], do=given.do)
    print("\n".join(relist_lines(outcome, given.do)))
    return 0


def run_is_closed(folder):
    """Whether the run at work of the list in `folder` takes no more letters, since its last one ended it."""
    ended = github_run.read_list(folder).get(github_run.ENDED_KEY)
    pending = github_run.read_record(Path(folder) / github_run.PENDING_FILE)
    return bool(ended and pending and ended["run"] == pending["run_id"])


def of_macs(jobs, lost, marks, now):
    """A sentence for each Mac of the run with these `jobs`, of which `lost` names those that GitHub had no Mac for; and the names of the
    parts that the Macs are at."""
    told, at_work = [], []
    for number, job in sorted((int(found[1]), job) for job in jobs if (found := JOB_NAME.search(job["name"]))):
        has = [claim for claim in marks.claims if claim.job == number and claim.part not in marks.done
               and shared_list.holder(claim.part, claim.turn, marks) == claim]
        if job["name"] in lost:
            told.append(f"Mac {number} never came: GitHub had none free.")
        elif shared_list.mac_state(job) == "ended":
            why = "nothing was left for it" if job["conclusion"] == "success" else f"GitHub says {job['conclusion']}"
            told.append(f"Mac {number} ended at {clock(seconds_of(job['completed_at']))}: {why}.")
            told += [f"It was at {claim.part}, which another Mac can take from {clock(claim.until)} on." for claim in has if now < claim.until]
        elif shared_list.mac_state(job) == "waiting":
            told.append(f"Mac {number} isn't there yet.")
        elif has:
            claim = max(has, key=lambda claim: claim.at)
            told.append(f"Mac {number} is at {claim.part} since {clock(claim.at)}, for {(now - claim.at) / 60:.0f} minutes.")
            at_work.append(claim.part)
        else:
            told.append(f"Mac {number} is between two parts, or not ready for its first.")
    return told, at_work


def mail_refusal(folder, run, left):
    """(the refused parts still left, the reason) for the current `run`, or ([], '') when no refusal stands."""
    if not run:
        return [], ""
    refusal = run.get("mail_refused")
    if isinstance(refusal, dict):
        refused = [name for name in refusal.get("parts", []) if name in left]
        reason = str(refusal.get("reason", "")).removeprefix("mail not taken: ").rstrip(".")
        return (refused, reason) if refused and reason else ([], "")
    refused = [name for name in run.get("mailed", []) if name in left]
    if not refused:
        return [], ""
    last = github_run.latest_run(folder)
    latest = shared_list.results(last) if last else {}
    reason = next((each["mail"] for each in latest.values() if each.get("mail")), "")
    return (refused, reason.removeprefix("mail not taken: ").rstrip(".")) if reason else ([], "")


def standing(folder, now=None, with_lost=True):
    """What is known of the list in `folder`: (listed, results, run, macs, done, at_work, left).
    Without `with_lost`, GitHub is not asked for failed jobs' annotations, which only the status lines for lost Macs need."""
    folder = Path(folder)
    listed, results = shared_list.parts(github_run.read_list(folder)["request"], most=None), shared_list.results(folder)
    run = github_run.read_record(folder / github_run.PENDING_FILE, strict=True)
    marks, macs, at_work = marks_of([], listed), [], []
    if run:
        jobs, marks = github_run.jobs_of(run["run_id"]), marks_of(github_run.artifacts_of(run["run_id"]), listed)
        lost = github_run.failed_jobs(run["run_id"], None)[0] if with_lost else ()
        macs, at_work = of_macs(jobs, lost, marks, time.time() if now is None else now)
    done = [part.name for part in listed if part.name in results or part.name in marks.done]
    left = [part.name for part in listed if part.name not in [*done, *at_work]]
    return listed, results, run, macs, done, at_work, left


def lines(folder, now=None):
    """How the list of `folder` stands, by what is there and what GitHub says of the run that goes on: a sentence each."""
    folder = Path(folder)
    listed, results, run, macs, done, at_work, left = standing(folder, now)
    bad = [name for name in done if name in results and results[name].get("verdict") != "PASSED"]
    said = [f"{len(done)} of {len(listed)} parts are done, {len(at_work)} at work, {len(left)} left."]
    if bad:
        said.append(f"Not passed: {', '.join(bad)}.")
    refused, reason = mail_refusal(folder, run, left)
    if refused:
        said.append(f"Mail refused for {', '.join(refused)}: {reason}.")
    # A done mark confirms an upload. It cannot tell us whether the sender collected all the jobs' results.
    stopped = (run is not None or len(done) < len(listed)) and not github_run.has_sender(folder)
    if stopped:
        if len(done) == len(listed):
            said.append("The pending run may still have results to collect.")
        said.append("No sender is at work: send the list again with the same folder.")
    said += macs
    for name in done:
        if name in results:
            said.append(shared_list.result_line(results[name]) + ".")
        elif stopped:
            said.append(f"{name}: done, but its logs have not arrived.")
        else:
            said.append(f"{name}: done, and its results are on their way.")
        if name in bad:
            for place in sorted(folder.glob(f"run-*/{name}/part-*")):
                said.append(f"The logs of {name}: {place}")
                if (place / github_run.RECORDING_FILE).is_file() and not (place / "recording").exists():
                    said.append("Use mac-list.py recording with this folder to get the Xcode recording.")
    if left:
        said.append(f"Left, the next one first: {', '.join(left)}.")
    left_out = github_run.read_list(folder).get(github_run.LEFT_OUT_KEY, [])
    # A part that only got a new name is still on the list.
    stems = {github_run.stem_of(part.name) for part in listed}
    gone = [name for name in left_out if github_run.stem_of(name) not in stems]
    if gone:
        said.append(f"Left out by a new plan: {', '.join(gone)}.")
    # One that a Mac had taken a moment before the plan reached it was done all the same.
    said += [shared_list.result_line(results[name]) + "." for name in left_out if name in results]
    # An address is long to listen to, so it comes last.
    return said + ([f"The run: {run['url']}"] if run else [])


def main(argv):
    """Does what the command line asks; returns the exit status."""
    parser = argparse.ArgumentParser(prog="mac-list.py", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    sending, adding, asking = (commands.add_parser(name) for name in ("send", "add", "status"))
    replanning = commands.add_parser("relist", description="Give a run at work a new plan (TL115).")
    replanning.add_argument("plan", metavar="PLAN.json")
    replanning.add_argument("folder", metavar="FOLDER", help="the list's results folder")
    replanning.add_argument("--do", action="store_true", help="send it; without it, only say what would happen")
    logs = commands.add_parser("logs", description="Bring one part's logs into the pending run's folder for an older sender.")
    logs.add_argument("folder", metavar="FOLDER", help="the list's results folder")
    logs.add_argument("part", metavar="PART", help="the name of the part the sender cannot download")
    recording = commands.add_parser("recording", description="Get a part's Xcode recording without sending the list again.")
    recording.add_argument("result", metavar="RESULT", help="the folder with part.json, shown by status for a failed part")
    sending.add_argument("list", metavar="LIST.json")
    adding.add_argument("list", metavar="PARTS.json")
    adding.add_argument("more", nargs="+", metavar="FOLDER")
    for command in (sending, asking):
        command.add_argument("folder", metavar="FOLDER")
    sending.add_argument("--message", default="Test build: a list of parts (scratch, never merged)")
    sending.add_argument("--dry-run", action="store_true")
    sending.add_argument("--resume-at", metavar="COMMIT", help="continue an existing list with its original commit")
    adding.add_argument("--before", metavar="NAME")
    adding.add_argument("--version", metavar="COMMIT")
    adding.add_argument("--wait", action="store_true")
    adding.add_argument("--now", action="store_true")
    given = parser.parse_args(argv)
    if given.command == "add":
        given.files = [given.list, *given.more[:-1]]
        given.folder = given.more[-1]
        if not given.wait and len(given.files) > 1:
            adding.error("without --wait, add takes one PARTS.json and FOLDER")
    try:
        if given.command == "logs":
            github_run.collect_logs(given.folder, given.part)
            return 0
        if given.command == "recording":
            github_run.list_progress(f"Xcode recording in {github_run.recording(given.result)}")
            return 0
        if given.command == "status":
            print("\n".join(lines(given.folder)))
            return 0
        if given.command == "relist":
            return relist(given)
        return send(given) if given.command == "send" else add(given)
    except (github_run.RemoteFailure, ValueError, OSError) as refusal:
        print(f"mac-list: {refusal}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
