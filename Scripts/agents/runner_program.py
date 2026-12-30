"""runner_program.py: runs a probe program named by a shared list's mac-tests part (TL124).

A mac-tests part may hold {"program": "Scripts/agents/probes/NAME/run.py"}, alone.
The runner invokes `python3 -I -B PROGRAM OUT MINUTES` in the version's root, writes its output
to `OUT/run.log`, reads the last line starting with `Checks:` (`Checks: N, failed: F`), and writes
`OUT/run-summary.txt` and `OUT/summary.md` in the form the list's reader expects.
Runs on a GitHub Actions runner only. Python 3 standard library only.
"""
import os
import re
import signal
import subprocess
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True
AGENTS = Path(__file__).resolve().parent
ROOT = AGENTS.parents[1]
sys.path.insert(0, str(AGENTS))
import process_groups  # noqa: E402
import runner_list  # noqa: E402  (the runner's shared grace period after a timeout)
import runner_settings  # noqa: E402  (the one check that a step runs on a GitHub runner)
import test_bundles  # noqa: E402  (formats the Executed line the list's reader expects)

REQUEST_KEY = "program"
PROBES_PREFIX = ("Scripts", "agents", "probes")
ENTRY_NAME = "run.py"
CHECKS_LINE = re.compile(r"^Checks:\s*(\d+),\s*failed:\s*(\d+)(?:\s|$)")


def program_of(request):
    """The program path `request` names, or None when it names none."""
    return request.get(REQUEST_KEY) if isinstance(request, dict) else None


def path_problem(path):
    """Why `path` is not a valid probe program under Scripts/agents/probes/NAME/run.py, or None."""
    if not isinstance(path, str) or not path:
        return f'"{REQUEST_KEY}" must be a path like Scripts/agents/probes/NAME/run.py'
    if "\\" in path or "\0" in path or "\n" in path:
        return f"program path {path!r} is not a relative POSIX path"
    parts = path.split("/")
    if ".." in parts:
        return f'program path {path!r} must not contain ".."'
    if tuple(parts[:3]) != PROBES_PREFIX:
        return f"program path {path!r} must be under Scripts/agents/probes/"
    if len(parts) != 5 or parts[3] in ("", ".") or parts[4] != ENTRY_NAME:
        return f"program path {path!r} must be Scripts/agents/probes/NAME/run.py"
    return None


def request_problem(request):
    """Why a request containing "program" cannot be used, or None when it is valid."""
    others = sorted(set(request) - {REQUEST_KEY})
    if others:
        return f'a request with "{REQUEST_KEY}" cannot have {", ".join(others)}'
    return path_problem(request[REQUEST_KEY])


def part_problem(name, kind, request):
    """Why a list part named `name` of `kind` with `request` containing "program" is refused, or None."""
    if kind != "mac-tests":
        return f'{name}: "{REQUEST_KEY}" runs only in a mac-tests part, not {kind}'
    problem = request_problem(request)
    return f"{name}: {problem}" if problem else None


def parse_checks(text):
    """(checks, failed) from the last line of `text` starting with "Checks:", or None when missing or malformed."""
    last = next((line for line in reversed(text.splitlines()) if line.startswith("Checks:")), None)
    found = CHECKS_LINE.match(last) if last is not None else None
    return (int(found.group(1)), int(found.group(2))) if found else None


def _write_results(out, program, counted, passed, reason, seconds):
    """Writes run-summary.txt and summary.md into `out` and prints summary.md."""
    verdict = "PASSED" if passed else f"FAILED: {reason}"
    (out / "run-summary.txt").write_text(f"{counted}\n{verdict}\n", encoding="utf-8")
    lines = ["# Test build", "", f"- Verdict: {'PASSED' if passed else 'FAILED'}", f"- {counted}",
             f"- Program: {program}", f"- Minutes: {seconds / 60:.1f}",
             *([] if passed else [f"- Reason: {reason}"])]
    summary = "\n".join(lines) + "\n"
    (out / "summary.md").write_text(summary, encoding="utf-8")
    print(summary, end="", flush=True)


def run(program, out, limit_minutes, *, root=ROOT, environment=None, grace=runner_list.GRACE_SECONDS):
    """Runs `program` in `root` with `out` and `limit_minutes`; writes run.log, run-summary.txt, summary.md. Returns 0 or 1."""
    env = dict(os.environ if environment is None else environment)
    if not runner_settings.on_github_runner(env):
        print("runner_program.py: list programs run on GitHub's runners only\nFAILED")
        return 1
    if problem := path_problem(program):
        print(f"runner_program.py: {problem}\nFAILED")
        return 1
    out, root = Path(out), Path(root)
    out.mkdir(parents=True, exist_ok=True)
    log, target = out / "run.log", root / program
    probes_root = (root / Path(*PROBES_PREFIX)).resolve()
    if target.is_symlink() or not target.is_file() or not target.resolve().is_relative_to(probes_root):
        log.write_text("", encoding="utf-8")
        _write_results(out, program, "no checks reported", False, f"program not found: {program}", 0.0)
        return 1
    command = ["python3", "-I", "-B", program, str(out), f"{float(limit_minutes):g}"]
    started, status, timed_out = time.monotonic(), 0, False
    with open(log, "wb") as output:
        child = subprocess.Popen(command, cwd=root, stdin=subprocess.DEVNULL, stdout=output, stderr=subprocess.STDOUT,
                                 env=env, start_new_session=True)
        try:
            status = child.wait(timeout=max(0.0, float(limit_minutes) * 60))
        except subprocess.TimeoutExpired:
            timed_out = True
            process_groups.end_group(child, ((signal.SIGTERM, grace), (signal.SIGKILL, grace)))
            process_groups.signal_group(child.pid, signal.SIGKILL)
            process_groups.collect(child)
        finally:
            if child.poll() is None:
                process_groups.signal_group(child.pid, signal.SIGKILL)
                process_groups.collect(child)
    seconds = time.monotonic() - started
    parsed = parse_checks(log.read_text(encoding="utf-8", errors="replace"))
    counted = ("no checks reported" if parsed is None else test_bundles.run_line(
        {"program": test_bundles.Totals("failed" if parsed[1] else "passed", parsed[0], 0, parsed[1], 0, seconds, seconds)}))
    if timed_out:
        passed, reason = False, f"the program was stopped after {float(limit_minutes):g} minutes"
    elif parsed is None:
        passed, reason = False, (f"no Checks: N, failed: F line in output (exit status {status})" if status
                                 else "no Checks: N, failed: F line in output")
    elif parsed[1] > 0:
        passed, reason = False, f"{parsed[1]} of {parsed[0]} checks failed"
    elif status != 0:
        passed, reason = False, f"the program exited with status {status} despite failed: 0"
    else:
        passed, reason = True, ""
    _write_results(out, program, counted, passed, reason, seconds)
    return 0 if passed else 1
