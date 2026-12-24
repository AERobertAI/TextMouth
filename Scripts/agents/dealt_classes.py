#!/usr/bin/env python3
"""dealt_classes.py: says which test classes parts of a shared list would run, by asking the scripts that would run them (TL95).

Usage: python3 -I -B Scripts/agents/dealt_classes.py TREE < PARTS.json

TREE is a folder with the files of the version that the parts are done with: its Scripts, project.yml and test folders. That version's
own scripts are asked, since it may have other classes and areas than this one, and deal them otherwise. PARTS.json holds
{part's name: [kind, request, I, N]}, for the kinds "mac-tests" and "iphone-tests". Printed is {part's name: [classes]}, with a sentence
in place of the classes if the scripts refuse the request. The sender asks before it sends a list (github_run.check_dealt).

Python 3 standard library only, and importing it leaves no __pycache__ folder.
"""
import functools
import importlib.util
import json
import subprocess
import sys
import tempfile
from pathlib import Path

# The version's scripts must leave no __pycache__ folder either.
sys.dont_write_bytecode = True

# The functions of ios_ui_tests.py that read the test folders, which takes most of the time.
READERS = ("unit_counts", "test_counts", "shared_classes", "voice_classes")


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


def iphone_classes(runner, request, number, count):
    """The classes that run-ios-ui-tests.py runs of `request` as shard `number` of `count`."""
    tests = runner.ios_ui_tests
    return tests.slice_for(tests.wanted(request), number, count)


def main(argv):
    """Answers for each part on the standard input."""
    runner, answers = runner_of(Path(argv[0]).resolve()), {}
    for name, (kind, *asked) in json.load(sys.stdin).items():
        try:
            answers[name] = (mac_classes if kind == "mac-tests" else iphone_classes)(runner, *asked)
        except subprocess.CalledProcessError as refusal:
            # run-area.py names the area that isn't there, and the closest ones.
            answers[name] = (refusal.stderr or str(refusal)).strip()
        except (LookupError, TypeError, ValueError) as refusal:
            answers[name] = str(refusal)
    print(json.dumps(answers))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
