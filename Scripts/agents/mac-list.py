#!/usr/bin/env python3
"""mac-list.py: has a list of test parts done on GitHub's Macs, adds parts to it while it runs, and says how it stands (TL95).

Usage:
  python3 -I -B Scripts/agents/mac-list.py send LIST.json FOLDER [--message TEXT] [--dry-run]
      Has the list done by this checkout's last commit, and asks again until every part is done. That takes hours, so run it in the
      background. The same command goes on where it stopped, if it was cut off or parts were added after its end. --dry-run checks all
      that can be checked here, and sends nothing. TEXT is the pushed commit's message, which is public. Exit status: 0 if every
      part passed, 1 if not.
  python3 -I -B Scripts/agents/mac-list.py add PARTS.json FOLDER [--before NAME] [--version COMMIT]
      Adds parts to the list of FOLDER, in front of the part NAME or at the end, done with COMMIT or else the list's own. Exit status: 3
      if nobody is at work to send them.
  python3 -I -B Scripts/agents/mac-list.py status FOLDER
      Says what each Mac does, which parts are done, and what is left, a sentence a line.

LIST.json holds a request with a list, PARTS.json {"list": [...]} with the new parts alone. FOLDER, one for each list, gets the results;
it must be one that git ignores, such as build/lists/NAME. docs/developer/testing-github-list.md says how to write a list and how to read
its results. The work is github_run.py's.
"""
import argparse
import datetime
import json
import re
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
# The names of a list's jobs on GitHub (tests.yml), each of which is a Mac of its own.
JOB_NAME = re.compile(r"work through the list \(job (\d+) of \d+\)$")


def clock(seconds):
    """The time of day here at `seconds` since 1970."""
    return time.strftime("%H:%M", time.localtime(seconds))


def seconds_of(stamp):
    """The seconds since 1970 of a time as GitHub writes it."""
    return datetime.datetime.fromisoformat(stamp.replace("Z", "+00:00")).timestamp()


def tell(text):
    """Prints a line with the time, at once, since a send's output is read while it goes on."""
    print(clock(time.time()), text, flush=True)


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
    head, listed = github_run.git(ROOT, "rev-parse", "HEAD"), shared_list.parts(request)
    if given.dry_run:
        github_run.check_list(ROOT, head, request)
        github_run.check_push(ROOT, github_run.commit_with_request(ROOT, head, request, given.message))
        print(f"It could be sent. Nothing was. {shared_list.sentence(listed, shared_list.job_count(request, listed))}")
        return 0
    outcome = github_run.run_list(ROOT, head, request, Path(given.folder).resolve(), given.message, progress=tell)
    print("\n".join(lines(given.folder)))
    return 0 if not outcome["missing"] and all(each["verdict"] == "PASSED" for each in outcome["done"].values()) else 1


def add(given):
    """Adds parts to a list; returns the exit status."""
    entries = read_request(given.list)[shared_list.LIST_KEY]
    mailed = github_run.add_parts(ROOT, given.folder, entries, given.version, given.before)
    print(f"Added: {', '.join(entry['name'] for entry in entries)}.")
    if not mailed and not github_run.has_sender(given.folder):
        print("No sender is at work: send the list again with the same folder.")
        return 3
    print("The sender mails them to its run." if mailed else "The sender has no run yet, and takes them along in its next one.")
    return 0


def marks_of(artifacts, listed):
    """What the names of the run's `artifacts` say of the parts `listed`, as shared_list.Marks. A claim counts from its upload here, some
    seconds after the time that it holds itself, for which it would have to be downloaded."""
    minutes = {part.name: part.minutes + shared_list.MARGIN_MINUTES for part in listed}
    claims, done = set(), set()
    for artifact in artifacts:
        found = shared_list.MARK_FILE.fullmatch(artifact["name"] + ".json")
        if found and found["says"] == "done":
            done.add(found["part"])
        elif found and found["part"] in minutes:
            at = seconds_of(artifact["created_at"])
            numbers = (int(found[number]) for number in ("turn", "job", "attempt"))
            claims.add(shared_list.Claim(found["part"], *numbers, at, at + 60 * minutes[found["part"]]))
    return shared_list.Marks(frozenset(claims), frozenset(done))


def of_macs(jobs, lost, marks, now):
    """A sentence for each Mac of the run with these `jobs`, of which `lost` names those that GitHub had no Mac for; and the names of the
    parts that the Macs are at."""
    told, at_work = [], []
    for number, job in sorted((int(found[1]), job) for job in jobs if (found := JOB_NAME.search(job["name"]))):
        has = [claim for claim in marks.claims if claim.job == number and claim.part not in marks.done
               and shared_list.holder(claim.part, claim.turn, marks) == claim]
        if job["name"] in lost:
            told.append(f"Mac {number} never came: GitHub had none free.")
        elif job["status"] == "completed":
            why = "nothing was left for it" if job["conclusion"] == "success" else f"GitHub says {job['conclusion']}"
            told.append(f"Mac {number} ended at {clock(seconds_of(job['completed_at']))}: {why}.")
            told += [f"It was at {claim.part}, which another Mac can take from {clock(claim.until)} on." for claim in has if now < claim.until]
        elif job["status"] != "in_progress":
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
    runs = sorted(folder.glob("run-*"), key=lambda path: int(path.name.split("-")[1]) if path.name.split("-")[1].isdigit() else 0)
    latest = shared_list.results(runs[-1]) if runs else {}
    reason = next((each["mail"] for each in latest.values() if each.get("mail")), "")
    return (refused, reason.removeprefix("mail not taken: ").rstrip(".")) if reason else ([], "")


def lines(folder, now=None):
    """How the list of `folder` stands, by what is there and what GitHub says of the run that goes on: a sentence each."""
    folder = Path(folder)
    listed, results = shared_list.parts(github_run.read_list(folder)["request"], most=None), shared_list.results(folder)
    run = github_run.read_record(folder / github_run.PENDING_FILE)
    marks, macs, at_work = marks_of([], listed), [], []
    if run:
        jobs, marks = github_run.jobs_of(run["run_id"]), marks_of(github_run.artifacts_of(run["run_id"]), listed)
        macs, at_work = of_macs(jobs, github_run.failed_jobs(run["run_id"], None)[0], marks, time.time() if now is None else now)
    done = [part.name for part in listed if part.name in results or part.name in marks.done]
    left = [part.name for part in listed if part.name not in [*done, *at_work]]
    bad = [name for name in done if name in results and results[name].get("verdict") != "PASSED"]
    said = [f"{len(done)} of {len(listed)} parts are done, {len(at_work)} at work, {len(left)} left."]
    if bad:
        said.append(f"Not passed: {', '.join(bad)}.")
    refused, reason = mail_refusal(folder, run, left)
    if refused:
        said.append(f"Mail refused for {', '.join(refused)}: {reason}.")
    if len(done) < len(listed) and not github_run.has_sender(folder):
        said.append("No sender is at work: send the list again with the same folder.")
    said += macs
    for name in done:
        said.append(shared_list.result_line(results[name]) + "." if name in results else f"{name}: done, and its results are on their way.")
        said += [f"The logs of {name}: {place}" for place in sorted(folder.glob(f"run-*/{name}/*")) if name in bad]
    if left:
        said.append(f"Left, the next one first: {', '.join(left)}.")
    # An address is long to listen to, so it comes last.
    return said + ([f"The run: {run['url']}"] if run else [])


def main(argv):
    """Does what the command line asks; returns the exit status."""
    parser = argparse.ArgumentParser(prog="mac-list.py", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    sending, adding, asking = (commands.add_parser(name) for name in ("send", "add", "status"))
    sending.add_argument("list", metavar="LIST.json")
    adding.add_argument("list", metavar="PARTS.json")
    for command in (sending, adding, asking):
        command.add_argument("folder", metavar="FOLDER")
    sending.add_argument("--message", default="Test build: a list of parts (scratch, never merged)")
    sending.add_argument("--dry-run", action="store_true")
    adding.add_argument("--before", metavar="NAME")
    adding.add_argument("--version", metavar="COMMIT")
    given = parser.parse_args(argv)
    try:
        if given.command == "status":
            print("\n".join(lines(given.folder)))
            return 0
        return send(given) if given.command == "send" else add(given)
    except (github_run.RemoteFailure, ValueError, OSError) as refusal:
        print(f"mac-list: {refusal}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
