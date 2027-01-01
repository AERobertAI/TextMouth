"""Tests of dealt_classes.py and of github_run.dealt, which asks it (TL95, TL96): which test classes a part of a list would run,
and whether an iPhone part fits within its runner's time limits.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_dealt_classes.py

The repository's own scripts and tests are asked, as before a list is sent. What the sender does with the answer is in test_mailbox.py.
"""
import importlib.util
import json
import subprocess
import sys
import tempfile
import types
import unittest
from pathlib import Path

import remote_case
import github_run  # noqa: E402
import ios_ui_tests  # noqa: E402
import runner_skips  # noqa: E402
import shared_list  # noqa: E402

_spec = importlib.util.spec_from_file_location("dealt_classes", remote_case.AGENTS / "dealt_classes.py")
dealt_classes = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(dealt_classes)

REPO = remote_case.AGENTS.parents[1]


def asked(tree, *flags, **parts):
    """The answers for `parts`, {name: [kind, request, I, N]}, by the files in the folder `tree`."""
    done = subprocess.run([sys.executable, "-I", "-B", str(remote_case.AGENTS / "dealt_classes.py"), str(tree), *flags],
                          input=json.dumps(parts), capture_output=True, text=True, check=True)
    return json.loads(done.stdout)


def fake_ios_tests(ui, unit, times):
    """A stand-in ios_ui_tests module with made-up `ui` and `unit` classes and `times` ({name: seconds})."""
    all_names = [*unit, *ui]

    def wanted(request):
        """Returns the named classes, or all classes when ios_ui is true."""
        named = [name for name in [*request.get("ios_ui_classes", []), *request.get("classes", [])] if name.split("/")[0] in all_names]
        return named or (list(all_names) if request.get("ios_ui") else [])

    def slice_for(classes, number, count):
        """Deals `classes` into `count` pieces by descending time, returning piece `number` (1-based)."""
        if count <= 1:
            return list(classes)
        bins, totals = [[] for _ in range(count)], [0.0] * count
        for name in sorted(classes, key=lambda each: (-times.get(each, 0.0), each)):
            lightest = min(range(count), key=lambda i: (totals[i], i))
            bins[lightest].append(name)
            totals[lightest] += times.get(name, 0.0)
        return sorted(bins[number - 1])

    return types.SimpleNamespace(wanted=wanted, slice_for=slice_for, estimated_seconds=lambda names: {n: times[n] for n in names},
                                 ui_classes=lambda: list(ui))


class DealtClassesTests(unittest.TestCase):
    """What the scripts of this checkout would run."""

    def test_the_answer_is_what_the_scripts_run_and_empty_when_that_is_nothing(self):
        phone = ios_ui_tests.wanted({"ios_ui": True})
        owner, test = next((owner, test) for owner, test, _ in runner_skips.read_skips() if test)
        # The class of `one` is made up: that a named class exists is another check's (github_run.unknown_classes).
        suite, one = {"full": True, "no_warnings": True}, {"classes": ["ShardedSuiteTests/testIt", "ShardedSuiteTests/testThat"]}
        found = asked(REPO, first=["mac-tests", suite, 1, 2], second=["mac-tests", suite, 2, 2], whole=["mac-tests", suite, 1, 1],
                      mistyped=["mac-tests", {"areas": ["feds"]}, 1, 1],
                      method=["mac-tests", one, 2, 2], beyond=["mac-tests", one, 3, 3], unnamed=["mac-tests", {"no_warnings": True}, 1, 1],
                      phones=["mac-tests", {"classes": ["ReaderUITests"]}, 1, 1], skipped=["mac-tests", {"classes": [f"{owner}/{test}"]}, 1, 1],
                      phone=["iphone-tests", {"ios_ui": True}, 2, 3], reader=["iphone-tests", {"classes": ["ReaderUITests"]}, 1, 1],
                      mac=["iphone-tests", {"classes": ["ShardedSuiteTests"]}, 1, 1], last=["iphone-tests", {"classes": ["ReaderUITests"]}, 2, 2])
        self.assertEqual({name for name, classes in found.items() if not classes},
                         {"beyond", "unnamed", "phones", "skipped", "mac", "last"})
        self.assertFalse(set(found["first"]) & set(found["second"]))
        self.assertGreater(len(found["first"]) + len(found["second"]), 1000)
        self.assertEqual((found["whole"], len(found["method"]), found["reader"]), (["all"], 1, ["ReaderUITests"]))
        self.assertEqual(found["phone"], ios_ui_tests.slice_for(phone, 2, 3))
        self.assertIn("no area or class named 'feds'; closest: feeds", found["mistyped"])


    def test_a_class_that_the_iphone_does_not_have_is_named(self):
        # ShardedSuiteTests is made up, and TextMouth's own class is one whose file only the Mac's bundle compiles (TL119).
        names = ["ReaderUITests/testIt", "VoiceOverAnnouncerTests", "ShardedSuiteTests/testIt"]
        found = asked(REPO, "--check-limits", some=["iphone-tests", {"ios_ui_classes": names}, 1, 1],
                      all=["iphone-tests", {"ios_ui_classes": names[:1]}, 1, 1])
        self.assertEqual(found["some"], "the iPhone's test bundles don't have VoiceOverAnnouncerTests, ShardedSuiteTests/testIt")
        self.assertEqual(found["all"], names[:1])


class VersionTests(unittest.TestCase):
    """How the sender asks a commit."""

    def test_the_files_of_a_tree_answer_and_one_without_the_scripts_is_refused(self):
        part = shared_list.read_part({"name": "it", "kind": "mac-tests", "request": {"areas": ["all"]}, "slice": [2, 2]})
        # A tree, as a part is added to a list whose commit isn't known any more.
        tree = github_run.git(REPO, "rev-parse", "HEAD^{tree}")
        self.assertGreater(len(github_run.dealt(REPO, tree, [part])["it"]), 500)
        with tempfile.TemporaryDirectory() as folder:
            github_run.git(folder, "init", "-q")
            empty = github_run.git(folder, "hash-object", "-t", "tree", "-w", "--stdin", input_text="")
            with self.assertRaisesRegex(github_run.RemoteFailure, f"^{empty[:9]} can't say which tests its parts would run: .*run-on-runner.py"):
                github_run.dealt(Path(folder), empty, [part])


class IphoneFitTests(unittest.TestCase):
    """Refusing iPhone parts that exceed the runner's limits, proposing pieces, and letting older versions through (TL96)."""

    def test_interface_limit_refuses_too_few_pieces_and_proposes_the_fewest_that_fit(self):
        # Four UI classes of 25 minutes each (27.5 with the margin) plus two short unit classes, against limits (40, 54).
        ui = ["AlphaUITests", "BetaUITests", "GammaUITests", "DeltaUITests"]
        unit = ["FirstUnitTests", "SecondUnitTests"]
        times = {**dict.fromkeys(ui, 25 * 60), **dict.fromkeys(unit, 2 * 60)}
        tests = fake_ios_tests(ui, unit, times)
        # In 2 pieces, each has 2 UI classes (55 min > 40); 3 pieces still puts 2 in one; 4 pieces fits (27.5 <= 40).
        refused = dealt_classes.iphone_checked(tests, (40, 54), {"ios_ui": True}, 1, 2)
        self.assertEqual(refused, {"refused": "would be cut off: its interface tests are estimated at 55.0 minutes (limit 40), "
                                              "so use at least 4 pieces"})
        accepted = dealt_classes.iphone_checked(tests, (40, 54), {"ios_ui": True}, 1, 4)
        self.assertIsInstance(accepted, list)
        self.assertTrue(accepted)
        # A part that names only a few classes passes.
        few = dealt_classes.iphone_checked(tests, (40, 54), {"ios_ui_classes": ["AlphaUITests"]}, 1, 1)
        self.assertEqual(few, ["AlphaUITests"])

    def test_step_budget_refuses_long_total_even_when_interface_tests_fit(self):
        # UI is 22.0 min (within 40), but total is 88.0 min (past step limit 54); 2 pieces fits (44.0 <= 54).
        ui = ["OneUITests", "TwoUITests"]
        unit = [f"Unit{i}Tests" for i in range(6)]
        times = dict.fromkeys([*ui, *unit], 10 * 60)
        tests = fake_ios_tests(ui, unit, times)
        refused = dealt_classes.iphone_checked(tests, (40, 54), {"ios_ui": True}, 1, 1)
        self.assertEqual(refused, {"refused": "would be cut off: its tests are estimated at 88.0 minutes (step limit 54), "
                                              "so use at least 2 pieces"})
        self.assertIsInstance(dealt_classes.iphone_checked(tests, (40, 54), {"ios_ui": True}, 1, 2), list)

    def test_a_single_class_past_the_limit_is_refused_without_proposing_pieces(self):
        tests = fake_ios_tests(["GiantUITests"], [], {"GiantUITests": 50 * 60})
        refused = dealt_classes.iphone_checked(tests, (40, 54), {"ios_ui": True}, 1, 1)
        self.assertEqual(refused, {"refused": "would be cut off: its interface tests are estimated at 55.0 minutes (limit 40), "
                                              "and a single class exceeds the limit"})

    def test_a_part_that_repeats_its_tests_is_judged_by_the_time_of_every_repeat(self):
        """One class of 847 seconds fits once and twice, and four times it takes 62 minutes of the 40 a run has (TL133)."""
        found = asked(REPO, "--check-limits", **{
            f"times_{count}": ["iphone-tests", {"ios_ui_classes": ["ScreenOpeningUITests"], "test_iterations": count}, 1, 1]
            for count in (1, 2, 4)})
        self.assertEqual((found["times_1"], found["times_2"]), (["ScreenOpeningUITests"],) * 2)
        self.assertRegex(found["times_4"]["refused"], r"interface tests are estimated at \d\d\.\d minutes \(limit 40\), and a single class")

    def test_an_older_version_lacking_limits_or_estimates_is_let_through_unchecked(self):
        tests = fake_ios_tests(["AlphaUITests"], [], {"AlphaUITests": 50 * 60})
        no_limits = dealt_classes.iphone_checked(tests, None, {"ios_ui": True}, 1, 1)
        self.assertEqual(no_limits["classes"], ["AlphaUITests"])
        self.assertIn("time limits", no_limits["unchecked"])
        older_tests = types.SimpleNamespace(wanted=tests.wanted, slice_for=tests.slice_for)
        no_estimates = dealt_classes.iphone_checked(older_tests, (40, 54), {"ios_ui": True}, 1, 1)
        self.assertEqual(no_estimates["classes"], ["AlphaUITests"])
        self.assertIn("estimated_seconds", no_estimates["unchecked"])

    def test_the_real_suite_refuses_two_pieces_and_accepts_four_and_a_few_classes(self):
        found = asked(REPO, "--check-limits",
                      two_1=["iphone-tests", {"ios_ui": True}, 1, 2], two_2=["iphone-tests", {"ios_ui": True}, 2, 2],
                      four_1=["iphone-tests", {"ios_ui": True}, 1, 4], four_4=["iphone-tests", {"ios_ui": True}, 4, 4],
                      few=["iphone-tests", {"ios_ui_classes": ["ReaderUITests"]}, 1, 1])
        for name in ("two_1", "two_2"):
            self.assertIn("refused", found[name])
            # How many it takes changes with the measured class times.
            self.assertRegex(found[name]["refused"], r"so use at least [3-9] pieces")
        self.assertIsInstance(found["four_1"], list)
        self.assertIsInstance(found["four_4"], list)
        self.assertEqual(found["few"], ["ReaderUITests"])

    def test_december_25_2026_numbers_refuse_four_pieces_under_old_rule_and_accept_five_or_new_rule(self):
        # December 25, 2026 (TL97): ~142.2m of UI tests (35.56m/quarter, 28.45m/fifth) and ~22.1m of unit tests (5.52m/quarter, 4.42m/fifth).
        ui = [f"Screen{i:02d}UITests" for i in range(20)]
        unit = [f"Core{i:02d}Tests" for i in range(20)]
        times = {**dict.fromkeys(ui, 35.56 * 60 / 5), **dict.fromkeys(unit, 5.52 * 60 / 5)}
        tests = fake_ios_tests(ui, unit, times)
        # Old rule (version lacking divide_step_time): room = max(54 - 1.5 - (35.56*1.25 + 4), 5) = 5.0m < 5.52m -> refuses 4, accepts 5.
        refused = dealt_classes.iphone_checked(tests, (40, 54), {"ios_ui": True}, 1, 4)
        self.assertIn("refused", refused)
        self.assertIn("unit tests", refused["refused"])
        self.assertIn("so use at least 5 pieces", refused["refused"])
        self.assertIsInstance(dealt_classes.iphone_checked(tests, (40, 54), {"ios_ui": True}, 1, 5), list)
        # New rule (this repo's divide_step_time): 1.25x margin gives way so unit tests get 6.9m -> accepts 4 pieces.
        limits = dealt_classes.ios_limits_of(REPO)
        self.assertIsNotNone(limits.divide)
        self.assertIsInstance(dealt_classes.iphone_checked(tests, limits, {"ios_ui": True}, 1, 4), list)

    def test_divide_step_time_refuses_piece_when_unit_tests_do_not_fit_even_at_bare_late_time(self):
        # 4 UI classes of 36m (39.6m with the 1.1 margin <= 40m) and 4 unit classes of 10m (total 46*1.1 = 50.6m <= 54m).
        # Under divide_step_time: 36m + 4m = 40m bare late need leaves 11.5m < 14m unit need -> refuses 4, proposes 5+.
        ui = [f"Big{i}UITests" for i in range(4)]
        unit = [f"Slow{i}Tests" for i in range(4)]
        times = {**dict.fromkeys(ui, 36 * 60), **dict.fromkeys(unit, 10 * 60)}
        tests = fake_ios_tests(ui, unit, times)
        limits = dealt_classes.ios_limits_of(REPO)
        refused = dealt_classes.iphone_checked(tests, limits, {"ios_ui": True}, 1, 4)
        self.assertIn("refused", refused)
        self.assertIn("unit tests", refused["refused"])
        self.assertIn("so use at least", refused["refused"])


if __name__ == "__main__":
    unittest.main()
