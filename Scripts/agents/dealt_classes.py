#!/usr/bin/env python3
"""dealt_classes.py: says which test classes parts of a shared list would run, by asking the scripts that would run them (TL95), and
checks whether an iPhone part fits within its runner's time limits (TL96).

Usage: python3 -I -B Scripts/agents/dealt_classes.py TREE [--check-limits] < PARTS.json

TREE is a folder with the files of the version that the parts are done with: its Scripts, project.yml and test folders. That version's
own scripts are asked, since it may have other classes and areas than this one, and deal them otherwise. PARTS.json holds
{part's name: [kind, request, I, N]}, for the kinds "mac-tests" and "iphone-tests". Printed is {part's name: [classes]}, with a sentence
in place of the classes if the scripts refuse the request. With --check-limits, an iphone-tests part whose tests are estimated past
run-ios-ui-tests.py's limits is answered as {"refused": sentence}, and an older version that lacks the limits or time estimates as
{"classes": [classes] or None, "unchecked": why}. The sender asks before it sends a list (github_run.check_dealt).

Python 3 standard library only, and importing it leaves no __pycache__ folder.
"""
import functools
import importlib.util
import json
import math
import subprocess
import sys
import tempfile
from pathlib import Path

# The version's scripts must leave no __pycache__ folder either.
sys.dont_write_bytecode = True

# The functions of ios_ui_tests.py that read the test folders or times file, which takes most of the time.
READERS = ("unit_counts", "test_counts", "shared_classes", "voice_classes", "load_times")
# ios-class-times.json overestimates real times on the quiet simulator: in the two-piece run, 87 of 111 interface tests
# from a 67-minute estimate ran in 40 minutes (~0.76 of the estimate). This margin of ours leaves about a quarter of headroom
# above that for a slower Mac (~0.76 * 1.25 = 0.95), so four pieces of the suite pass (30 to 34 minutes of interface tests
# against the 40-minute limit) while two (64 to 68) and three (41 to 45) are refused.
ESTIMATE_MARGIN = 0.95
# The attributes ios_ui_tests must hold for the iPhone time-limit check.
IPHONE_FIT_TOOLS = ("wanted", "slice_for", "estimated_seconds", "ui_classes")
# The largest slice denominator a part may ask for (shared_list.read_part).
MAX_PIECES = 99


def runner_of(tree):
    """The module run-on-runner.py of the files in `tree`, which finds its own siblings there. It reads each test folder only once."""
    spec = importlib.util.spec_from_file_location("run_on_runner", tree / "Scripts" / "agents" / "run-on-runner.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    tests = module.ios_ui_tests
    for name in READERS:
        if hasattr(tests, name):  # an older version may lack one
            setattr(tests, name, functools.cache(getattr(tests, name)))
    return module


def mac_classes(runner, request, number, count):
    """The classes that run-on-runner.py runs of `request` as shard `number` of `count`, without those that GitHub's Macs leave out."""
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "request.json"
        path.write_text(json.dumps(request), encoding="utf-8")
        mine = runner.sliced(runner.read_request(path), number, count)
    if mine["full"]:
        return [runner.testkit.ALL_AREA]
    left_out = {f"{owner}/{test}" if test else owner for owner, test, _ in runner.selected_skips(mine, runner.read_skips())}
    return [name for name in runner.classes_of(mine) if not {name, runner.shard.class_of(name)} & left_out]


def ios_limits_of(tree):
    """The iPhone runner's two time limits in `tree`, as (DEFAULT_LIMIT_MINUTES, STEP_BUDGET_MINUTES), or None when that version
    lacks run-ios-ui-tests.py or either limit."""
    path = Path(tree) / "Scripts" / "agents" / "run-ios-ui-tests.py"
    if not path.is_file():
        return None
    try:
        spec = importlib.util.spec_from_file_location("run_ios_ui_tests", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        ui_limit, step_limit = module.DEFAULT_LIMIT_MINUTES, module.STEP_BUDGET_MINUTES
    except Exception:
        return None
    if not (isinstance(ui_limit, (int, float)) and not isinstance(ui_limit, bool) and ui_limit > 0
            and isinstance(step_limit, (int, float)) and not isinstance(step_limit, bool) and step_limit > 0):
        return None
    return ui_limit, step_limit


def slice_minutes(classes, times, ui):
    """The estimated minutes of `classes` after ESTIMATE_MARGIN: (interface tests' minutes, all tests' minutes)."""
    # A class name may be "Class/testMethod"; `ui` holds class names alone.
    ui_seconds = math.fsum(times.get(name, 0.0) for name in classes if name.split("/", 1)[0] in ui)
    total_seconds = math.fsum(times.get(name, 0.0) for name in classes)
    return ui_seconds * ESTIMATE_MARGIN / 60, total_seconds * ESTIMATE_MARGIN / 60


def pieces_that_fit(tests, all_wanted, times, ui, ui_limit, step_limit, start):
    """The fewest pieces (from `start` on) into which `all_wanted` can be split so every piece fits within `ui_limit` for its
    interface tests and `step_limit` for all its tests, or None when even one class alone exceeds a limit."""
    # If any single class exceeds a limit on its own, no split by class can fit.
    for name in all_wanted:
        ui_min, total_min = slice_minutes([name], times, ui)
        if ui_min > ui_limit or total_min > step_limit:
            return None
    for pieces in range(start, min(len(all_wanted), MAX_PIECES) + 1):
        if all((mins := slice_minutes(tests.slice_for(all_wanted, index, pieces), times, ui))[0] <= ui_limit
               and mins[1] <= step_limit for index in range(1, pieces + 1)):
            return pieces
    return None


def iphone_classes(runner, request, number, count):
    """The classes that run-ios-ui-tests.py runs of `request` as shard `number` of `count`."""
    tests = runner.ios_ui_tests
    return tests.slice_for(tests.wanted(request), number, count)


def iphone_checked(tests, limits, request, number, count):
    """The classes of an iphone-tests part, or a dict refusing it when its tests are estimated past `limits`
    (DEFAULT_LIMIT_MINUTES, STEP_BUDGET_MINUTES), or marking it unchecked when `tests` or `limits` lacks what is needed."""
    missing = [name for name in IPHONE_FIT_TOOLS if not hasattr(tests, name)]
    if missing:
        classes = tests.slice_for(tests.wanted(request), number, count) if not {"wanted", "slice_for"} & set(missing) else None
        return {"classes": classes, "unchecked": f"its scripts lack {', '.join(missing)}"}
    all_wanted = tests.wanted(request)
    classes = tests.slice_for(all_wanted, number, count)
    if limits is None:
        return {"classes": classes, "unchecked": "its scripts lack run-ios-ui-tests.py's time limits"}
    if not classes:
        return classes
    ui_limit, step_limit = limits
    times, ui = tests.estimated_seconds(all_wanted), set(tests.ui_classes())
    ui_min, total_min = slice_minutes(classes, times, ui)
    if ui_min <= ui_limit and total_min <= step_limit:
        return classes
    needed = pieces_that_fit(tests, all_wanted, times, ui, ui_limit, step_limit, count + 1)
    advice = f"so use at least {needed} pieces" if needed else "and a single class exceeds the limit"
    if ui_min > ui_limit:
        why = f"its interface tests are estimated at {ui_min:.1f} minutes (limit {ui_limit:g})"
    else:
        why = f"its tests are estimated at {total_min:.1f} minutes (step limit {step_limit:g})"
    return {"refused": f"would be cut off: {why}, {advice}"}


def main(argv):
    """Answers for each part on the standard input."""
    check_limits = "--check-limits" in argv[1:]
    tree = Path(argv[0]).resolve()
    runner, parts, answers = runner_of(tree), json.load(sys.stdin), {}
    limits = ios_limits_of(tree) if check_limits and any(kind == "iphone-tests" for kind, *_ in parts.values()) else None
    for name, (kind, *asked) in parts.items():
        try:
            if kind == "mac-tests":
                answers[name] = mac_classes(runner, *asked)
            elif check_limits:
                answers[name] = iphone_checked(runner.ios_ui_tests, limits, *asked)
            else:
                answers[name] = iphone_classes(runner, *asked)
        except subprocess.CalledProcessError as refusal:
            # run-area.py names the area that isn't there, and the closest ones.
            answers[name] = (refusal.stderr or str(refusal)).strip()
        except (LookupError, TypeError, ValueError) as refusal:
            answers[name] = str(refusal)
    print(json.dumps(answers))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
