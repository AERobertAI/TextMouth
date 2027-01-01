#!/usr/bin/env python3
"""dealt_classes.py: says which test classes parts of a shared list would run, by asking the scripts that would run them (TL95), and
checks whether an iPhone part fits within its runner's time limits (TL96).

Usage: python3 -I -B Scripts/agents/dealt_classes.py TREE [--check-limits] < PARTS.json

TREE is a folder with the files of the version that the parts are done with: its Scripts, project.yml and test folders. That version's
own scripts are asked, since it may have other classes and areas than this one, and deal them otherwise. PARTS.json holds
{part's name: [kind, request, I, N]}, for the kinds "mac-tests" and "iphone-tests". Printed is {part's name: [classes]}, with a sentence
in place of the classes if the scripts refuse the request, or if it names a class that the iPhone's bundles don't have (TL119).
With --check-limits, an iphone-tests part whose tests are estimated past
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
from typing import NamedTuple, Optional

# The version's scripts must leave no __pycache__ folder either.
sys.dont_write_bytecode = True

# The functions of ios_ui_tests.py that read the test folders or times file, which takes most of the time.
READERS = ("unit_counts", "test_counts", "shared_classes", "voice_classes", "load_times")
# What a part's recorded times are multiplied by. They are real ones: the interface tests of a whole suite on December 26, 2026 took
# 7,853 seconds, recorded 7,828. But the 40 minutes a run may take hold its start as well, 3.5 minutes at the most
# (ios_ui_tests.LATE_RUN_START_MINUTES), so 36.4 recorded minutes are as many as fit. Four pieces of the suite pass (31 minutes of
# interface tests at the most, TL93), and two (61) and three (41) are refused.
ESTIMATE_MARGIN = 1.1
# The attributes ios_ui_tests must hold for the iPhone time-limit check.
IPHONE_FIT_TOOLS = ("wanted", "slice_for", "estimated_seconds", "ui_classes")
# The largest slice denominator a part may ask for (shared_list.read_part).
MAX_PIECES = 99
# Assumed simulator set-up time, in minutes, when checking whether a piece's unit tests fit before the late runs.
SETUP_MINUTES = 1.5
# The old runner's parameters, used only when a version's run-ios-ui-tests.py lacks divide_step_time (TL97).
OLD_INTERFACE_MARGIN = 1.25
OLD_LATE_OVERHEAD_MINUTES = 4.0
OLD_LEAST_TEST_MINUTES = 5.0


class IosLimits(NamedTuple):
    """The iPhone runner's time limits and time-division function loaded from a version's run-ios-ui-tests.py."""

    ui_limit: float
    step_limit: float
    # The version's divide_step_time function, or None when that version lacks it (so the old rule applies).
    divide: Optional[object] = None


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
    """The iPhone runner's time limits and divide_step_time function in `tree` (IosLimits), or None when that version
    lacks run-ios-ui-tests.py or either limit."""
    path = Path(tree) / "Scripts" / "agents" / "run-ios-ui-tests.py"
    if not path.is_file():
        return None
    try:
        spec = importlib.util.spec_from_file_location("run_ios_ui_tests", path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        ui_limit, step_limit = module.DEFAULT_LIMIT_MINUTES, module.STEP_BUDGET_MINUTES
        divide = getattr(module, "divide_step_time", None)
    except Exception:
        return None
    if not (isinstance(ui_limit, (int, float)) and not isinstance(ui_limit, bool) and ui_limit > 0
            and isinstance(step_limit, (int, float)) and not isinstance(step_limit, bool) and step_limit > 0):
        return None
    return IosLimits(ui_limit, step_limit, divide if callable(divide) else None)


def slice_minutes(classes, times, ui):
    """The estimated minutes of `classes` after ESTIMATE_MARGIN: (interface tests' minutes, all tests' minutes)."""
    # A class name may be "Class/testMethod"; `ui` holds class names alone.
    ui_seconds = math.fsum(times.get(name, 0.0) for name in classes if name.split("/", 1)[0] in ui)
    total_seconds = math.fsum(times.get(name, 0.0) for name in classes)
    return ui_seconds * ESTIMATE_MARGIN / 60, total_seconds * ESTIMATE_MARGIN / 60


def slice_times(classes, times, ui, voice=()):
    """Breaks `classes` into seconds by run kind: (unit_seconds, late_seconds, late_runs, ui_seconds, total_seconds, has_unit).
    `ui` holds interface class names and `voice` holds voice unit class names (each kind of late class present is one late run)."""
    ui_vals, voice_vals, unit_vals = [], [], []
    has_ui = has_voice = has_unit = False
    for name in classes:
        cls = name.split("/", 1)[0]
        secs = times.get(name, 0.0)
        if cls in ui:
            ui_vals.append(secs)
            has_ui = True
        elif cls in voice:
            voice_vals.append(secs)
            has_voice = True
        else:
            unit_vals.append(secs)
            has_unit = True
    ui_s, voice_s, unit_s = math.fsum(ui_vals), math.fsum(voice_vals), math.fsum(unit_vals)
    late_s = math.fsum((ui_s, voice_s))
    total_s = math.fsum((unit_s, late_s))
    late_runs = (1 if has_ui else 0) + (1 if has_voice else 0)
    return unit_s, late_s, late_runs, ui_s, total_s, has_unit


def piece_refusal(classes, times, ui, voice, limits):
    """Why `classes` would be cut off under `limits` ((ui_limit, step_limit) or IosLimits), or None when it fits."""
    ui_limit, step_limit, divide = (*limits, None)[:3]
    unit_s, late_s, late_runs, ui_s, total_s, has_unit = slice_times(classes, times, ui, voice)
    ui_min = ui_s * ESTIMATE_MARGIN / 60
    total_min = total_s * ESTIMATE_MARGIN / 60
    if ui_min > ui_limit:
        return f"its interface tests are estimated at {ui_min:.1f} minutes (limit {ui_limit:g})"
    if total_min > step_limit:
        return f"its tests are estimated at {total_min:.1f} minutes (step limit {step_limit:g})"
    if not has_unit:
        return None
    if divide is not None:
        # Ask the version's own runner how the step's time is divided between the unit run and the late runs.
        division = divide(unit_s, late_s, late_runs, limit_minutes=ui_limit, setup_minutes=SETUP_MINUTES)
        if not division.fits:
            return (f"its unit tests are estimated at {unit_s / 60:.1f} minutes, "
                    f"past the {division.unit_minutes:.1f} minutes left for them")
        return None
    # Older version without divide_step_time: the old rule leaves step budget minus set-up minus (late * 1.25 + 4m per late run),
    # floored at 5 minutes, and refuses when the unit tests' estimate is above it.
    late_need_min = (late_s * OLD_INTERFACE_MARGIN / 60 + late_runs * OLD_LATE_OVERHEAD_MINUTES) if late_runs > 0 else 0.0
    room_min = min(ui_limit, max(step_limit - SETUP_MINUTES - late_need_min, OLD_LEAST_TEST_MINUTES))
    if unit_s / 60 > room_min:
        return f"its unit tests are estimated at {unit_s / 60:.1f} minutes, past the {room_min:.1f} minutes left for them"
    return None


def pieces_that_fit(tests, all_wanted, times, ui, ui_limit, step_limit, start, voice=(), divide=None):
    """The fewest pieces (from `start` on) into which `all_wanted` can be split so every piece fits within `ui_limit` for its
    interface tests, `step_limit` for all its tests, and its unit tests' room, or None when even one class alone exceeds a limit."""
    limits = IosLimits(ui_limit, step_limit, divide)
    # If any single class exceeds a limit on its own, no split by class can fit.
    for name in all_wanted:
        if piece_refusal([name], times, ui, voice, limits) is not None:
            return None
    for pieces in range(start, min(len(all_wanted), MAX_PIECES) + 1):
        if all(piece_refusal(tests.slice_for(all_wanted, index, pieces), times, ui, voice, limits) is None
               for index in range(1, pieces + 1)):
            return pieces
    return None


def iphone_classes(runner, request, number, count):
    """The classes that run-ios-ui-tests.py runs of `request` as shard `number` of `count`."""
    tests = runner.ios_ui_tests
    return tests.slice_for(tests.wanted(request), number, count)


def unknown_on_iphone(tests, request):
    """A sentence with the names in the "ios_ui_classes" of `request` that neither of the iPhone's bundles has, such as a Mac test class whose
    file the iPhone doesn't share, or None. The run would leave them out, and only its log would say so."""
    have = {name.split("/", 1)[0] for name in tests.wanted(request)}
    missing = [name for name in request.get("ios_ui_classes", []) if name.split("/", 1)[0] not in have]
    return f"the iPhone's test bundles don't have {', '.join(missing)}" if missing else None


def iphone_checked(tests, limits, request, number, count):
    """The classes of an iphone-tests part, or a dict refusing it when its tests are estimated past `limits`
    (IosLimits or (DEFAULT_LIMIT_MINUTES, STEP_BUDGET_MINUTES)), or marking it unchecked when `tests` or `limits` lacks what is needed.
    Tests that the request repeats on purpose take their time once for each repeat (TL133)."""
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
    ui_limit, step_limit, divide = (*limits, None)[:3]
    # An older version, which doesn't say how often a request repeats its tests, is judged by one time of each.
    repeats = tests.iterations_of(request) if hasattr(tests, "iterations_of") else 1
    times, ui = {name: seconds * repeats for name, seconds in tests.estimated_seconds(all_wanted).items()}, set(tests.ui_classes())
    voice = set(tests.voice_classes()) if hasattr(tests, "voice_classes") else set()
    why = piece_refusal(classes, times, ui, voice, limits)
    if why is None:
        return classes
    needed = pieces_that_fit(tests, all_wanted, times, ui, ui_limit, step_limit, count + 1, voice=voice, divide=divide)
    advice = f"so use at least {needed} pieces" if needed else "and a single class exceeds the limit"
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
            elif why := unknown_on_iphone(runner.ios_ui_tests, asked[0]):
                answers[name] = why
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
