#!/usr/bin/env python3
"""Answer a test's GitHub commands, either here or as its temporary gh executable."""
import json
import subprocess
import sys
from pathlib import Path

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


def answer(command):
    """Consume one command in the temporary bin folder and return its text output."""
    here = Path(command[0]).resolve().parent
    state = json.loads((here / "state.json").read_text())
    arguments = command[1:]
    state.setdefault("calls", []).append(arguments)

    def next_answer(key):
        """The next queued answer for this key, repeating the last one."""
        queue = state.get(key, [])
        if not queue:
            return None
        if len(queue) > 1:
            state[key] = queue[1:]
        return queue[0]

    def finish(value=None, *, error=None):
        """Save the call and any queue changes, even on a simulated failure."""
        (here / "state.json").write_text(json.dumps(state))
        stdout = "" if value is None else json.dumps(value) + "\n"
        stderr = "" if error is None else error + "\n"
        return subprocess.CompletedProcess(command, int(error is not None), stdout, stderr)

    word = arguments[1] if len(arguments) > 1 else ""
    first_failures = state.setdefault("fail_first", {})
    if first_failures.get(word, 0) > 0:
        first_failures[word] -= 1
        return finish(error="error connecting to api.github.com")
    if state.get("fail") == word:
        return finish(error="gh: simulated failure")
    if arguments[:1] == ["api"]:
        # The API serves the jobs queue, annotations by job, and artifacts by run.
        if "/artifacts/" in word and word.endswith("/zip"):
            # Only the executable handles binary downloads. Return exactly the requested range.
            number = int(word.split("/")[-2])
            name = next(item["name"] for items in state["index"].values() for item in items if item["id"] == number)
            if state.get("break_off", {}).get(name, 0) > 0:
                state["break_off"][name] -= 1
                return finish(error="connection reset by peer")
            header = arguments[arguments.index("-H") + 1]
            first, last = map(int, header.removeprefix("Range: bytes=").split("-"))
            with (here / f"{number}.zip").open("rb") as archive:
                archive.seek(first)
                sys.stdout.buffer.write(archive.read(last - first + 1))
            return finish()
        if "/artifacts" in word:
            run_id = word.split("/runs/")[1].split("/")[0]
            return finish({"artifacts": state.get("index", {}).get(run_id, [])})
        if "/annotations" in word:
            job_id = word.split("/check-runs/")[1].split("/")[0]
            return finish([{"message": m} for m in state.get("annotations", {}).get(job_id, [])])
        return finish({"jobs": next_answer("jobs") or []})
    if arguments[:2] == ["run", "rerun"]:
        if state.get("rerun_fail"):
            return finish(error="HTTP 403: Workflow is already running")
        return finish()
    if word == "list":
        sha = arguments[arguments.index("--commit") + 1] if "--commit" in arguments else ""
        runs = next_answer("list" if sha else "active") or []
        return finish([{**run, "headSha": sha if run.get("headSha") == "@SHA" else run.get("headSha")} for run in runs])
    if word == "view":
        return finish(next_answer("view") or {})
    if word == "download":
        download = next_answer("download") or {"fail": True}
        if download.get("fail"):
            return finish(error=download.get("message", "no artifact"))
        folder = Path(arguments[arguments.index("-D") + 1])
        folder.mkdir(parents=True, exist_ok=True)
        for name, text in download["files"].items():
            (folder / name).write_text(text)
    return finish()


if __name__ == "__main__":
    result = answer(sys.argv)
    sys.stdout.write(result.stdout)
    sys.stderr.write(result.stderr)
    sys.exit(result.returncode)
