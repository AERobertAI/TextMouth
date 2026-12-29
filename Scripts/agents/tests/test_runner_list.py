"""Tests of runner_list.py (TL95): the commands of each kind of part, how the Mac is made ready between parts, and how a command is
stopped. test_shared_list.py has the jobs' work together.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_runner_list.py

No command that touches this Mac is run: a list keeps what would have been (list_world.py). Only StoppingTests starts processes,
harmless ones of its own.
"""
import contextlib
import io
import json
import os
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

import list_world
import runner_list
import shared_list

# The variables of a step on one of GitHub's Macs.
MAC = {"RUNNER_OS": "macOS", "RUNNER_ENVIRONMENT": "github-hosted"}


class MacCase(unittest.TestCase):
    """A run on GitHub's Macs, whose commands are only written down."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)

    def work(self, *listed, outcome=None, machine=None, **more):
        """Has one job, whose home has all SETTINGS, do the parts `listed`; returns its run. `outcome` says for a command how long it
        takes, and its status, and `summary` what the tests' script leaves (list_world.World)."""
        world = list_world.World(self.folder, {"list": list(listed)}, MAC if machine is None else machine)
        world.outcome = outcome or (lambda command: (1, 1 if command[0] == "pgrep" else 0))
        world.summary = more.get("summary", world.summary)
        job = world.add(1)
        for place in runner_list.SETTINGS:
            (job.home / place).mkdir(parents=True)
        with contextlib.redirect_stdout(io.StringIO()):
            world.go()
        return world

    def commands(self, world, begin=None):
        """The commands that were run, each as one line, or those that begin with `begin`."""
        lines = [" ".join(command) for _, command in world.commands]
        return [line for line in lines if begin is None or line.startswith(begin)]


class KindTests(MacCase):
    """What each kind of part runs."""

    def of(self, kind, **more):
        """The commands of a part of `kind`, as lines with ROOT for the checkout and OUT for the part's folder."""
        part = shared_list.read_part({"name": "it", "kind": kind, **more})
        commands = runner_list.commands_of(part, Path("ROOT"), Path("OUT"), Path("REQUEST"))
        return [" ".join(command) for command in commands]

    def test_the_speed_test_is_compiled_and_run_with_four_rounds(self):
        self.assertEqual(self.of("speed"), ["swiftc -O ROOT/Scripts/agents/probes/machine-speed.swift -o ROOT/build/list/machine-speed",
                                            "ROOT/build/list/machine-speed 4"])
        self.assertTrue((runner_list.ROOT / "Scripts/agents/probes/machine-speed.swift").is_file())

    def test_the_unit_candidate_has_its_own_release_build_and_test_products(self):
        """Keep the slower optimized build out of the interface tests' Debug directory."""
        unit = self.of("iphone-tests", request={"candidate": "unit"}, minutes=240)
        interface = self.of("iphone-tests", request={"candidate": "interface"})
        self.assertIn("--release-units", unit[-2])
        self.assertIn("--limit-minutes 180", unit[-2])
        for command in unit[-2:]:
            self.assertIn("--derived-data build/remote-DerivedData-ios-release", command)
        for command in interface[-2:]:
            self.assertNotIn("release", command)

    def test_sound_restarts_runs_its_measurement_script(self):
        self.assertEqual(self.of("sound-restarts"), ["python3 -I -B ROOT/Scripts/agents/runner_sound_restarts.py"])
        self.assertTrue((runner_list.ROOT / "Scripts/agents/runner_sound_restarts.py").is_file())

    def test_a_voiceover_part_is_the_bench_with_the_parts_request_and_share(self):
        self.assertEqual(self.of("voiceover", request={"a_place": {}}, slice=[2, 4], minutes=90),
                         ["python3 -I -B ROOT/Scripts/agents/run-on-runner.py --request REQUEST --out OUT --shard 2 --of 4 --limit-minutes 85"])

    def test_tests_of_the_app_run_in_the_commits_own_files(self):
        mac = self.of("mac-tests", request={"classes": ["FooTests"]})
        phone = self.of("iphone-tests", request={"ios_ui": True}, slice=[1, 3])
        for commands in (mac, phone):
            self.assertEqual(commands[:3], ["git status --short", "git restore --source=HEAD --staged --worktree -- . :(exclude).github",
                                            "make generate"])
        self.assertIn("run-on-runner.py", mac[3])
        self.assertEqual([line.split("/agents/")[1].split()[0] for line in phone[3:]],
                         ["download-ios-platform.sh", "run-ios-build.py", "run-ios-ui-tests.py"])
        self.assertTrue(phone[5].endswith("--request REQUEST --out OUT --shard 1 --of 3"))

    def test_every_script_that_a_part_runs_is_there_and_takes_its_options(self):
        for kind in ("mac-tests", "iphone-tests"):
            part = shared_list.read_part({"name": "it", "kind": kind, "request": {"classes": ["FooTests"]}})
            for command in runner_list.commands_of(part, runner_list.ROOT, Path("OUT"), Path("REQUEST")):
                script = next((Path(word) for word in command if "/agents/" in word), None)
                if script is None:
                    continue
                with self.subTest(script=script.name):
                    text = script.read_text(encoding="utf-8")
                    for option in (word for word in command if word.startswith("--")):
                        self.assertIn(f'"{option}"', text)


class ReadyTests(MacCase):
    """The Mac between two parts."""

    SPEED, OTHER = {"name": "speed", "kind": "speed"}, {"name": "other", "kind": "speed"}

    def test_the_settings_are_copied_before_the_first_part_and_put_back_before_the_next(self):
        world = self.work(self.SPEED, self.OTHER)
        commands = self.commands(world)
        parts = [place for place, line in enumerate(commands) if line.endswith("machine-speed 4")]
        first, between = commands[:parts[0]], commands[parts[0] + 1:parts[1]]
        self.assertEqual([line.split()[:2] for line in first if line.startswith("rsync")], [["rsync", "-a"]] * 2)
        self.assertFalse([line for line in first if "KILL" in line], "nothing is ended before the first part")
        back = [line for line in between if line.startswith("rsync")]
        self.assertEqual([line.split()[:4] for line in back], [["rsync", "-a", "-i", "--delete"]] * 2)
        copies = [command[-2:] for _, command in world.commands if command[0] == "rsync"]
        self.assertEqual([command[::-1] for command in copies[:2]], copies[2:], "what was copied goes back where it was")
        self.assertEqual([source.endswith(f"/{place}/") for (source, _), place in zip(copies, runner_list.SETTINGS)], [True, True])
        # What holds settings in memory ends before they are put back and after it.
        ends = [place for place, line in enumerate(between) if line == "killall -KILL cfprefsd"]
        self.assertEqual(len(ends), 2)
        self.assertTrue(ends[0] < between.index(back[0]) and between.index(back[1]) < ends[1])
        self.assertLess(ends[1], between.index("killall -KILL VoiceOver"))

    def test_settings_that_a_fresh_mac_does_not_have_go_once_a_part_has_made_them(self):
        # GitHub's Macs have no folder for VoiceOver's settings before VoiceOver was on (run 51655231354).
        world = list_world.World(self.folder, {"list": [self.SPEED, self.OTHER, {**self.SPEED, "name": "third"}]}, MAC)
        job = world.add(1)
        common, voiceovers = (job.home / place for place in runner_list.SETTINGS)
        common.mkdir(parents=True)

        def outcome(command):
            """The second part turns VoiceOver on."""
            if command[-1] == "4" and any("--delete" in earlier for _, earlier in world.commands):
                voiceovers.mkdir(parents=True, exist_ok=True)
            return 1, 1 if command[0] == "pgrep" else 0

        world.outcome = outcome
        with contextlib.redirect_stdout(io.StringIO()):
            world.go()
        copied = [command[-1] for _, command in world.commands if command[0] == "rsync"]
        self.assertEqual(copied[1:], [f"{common}/", f"{common}/", f"{voiceovers}/"], "one copy, then what is there before each later part")
        self.assertIn("--delete", self.commands(world, "rsync")[-1])
        self.assertEqual({name: result["ready"] for name, result in world.results().items()}, {"speed": [], "other": [], "third": []})

    def test_a_copy_that_was_not_whole_deletes_nothing_and_the_result_says_so(self):
        world = self.work(self.SPEED, self.OTHER, outcome=lambda command: (1, 1 if command[0] in ("pgrep", "rsync") else 0))
        self.assertFalse([line for line in self.commands(world, "rsync") if "--delete" in line])
        self.assertEqual(world.results()["speed"]["ready"], [])
        self.assertEqual(len(world.results()["other"]["ready"]), 2)

    def test_a_voiceover_that_would_not_end_is_told_of_in_the_result(self):
        world = self.work(self.SPEED, outcome=lambda command: (1, 0))
        self.assertEqual(world.results()["speed"]["ready"], ["VoiceOver was still on"])

    def test_sound_ready_at_once_does_not_sleep_and_leaves_no_note(self):
        # TL103: when the sound service answers with an output device on the first check, make_ready moves on at once.
        world = self.work(self.SPEED)
        check = " ".join(runner_list.AUDIO_OUTPUT_CHECK)
        lines = self.commands(world)
        self.assertEqual(lines.count(check), 1)
        self.assertLess(lines.index("sudo killall coreaudiod"), lines.index(check))
        self.assertEqual(self.commands(world, "sleep"), [])
        self.assertEqual(world.results()["speed"]["ready"], [])

    def test_sound_ready_after_some_tries_waits_and_leaves_no_note(self):
        # TL103: when coreaudiod takes a few tries to report an output device, make_ready sleeps between them and goes on.
        tries = 0
        check = list(runner_list.AUDIO_OUTPUT_CHECK)

        def outcome(command):
            nonlocal tries
            if command == check:
                tries += 1
                return 1, 0 if tries >= 3 else 1
            if command[0] == "sleep":
                return float(command[1]), 0
            return 1, 1 if command[0] == "pgrep" else 0

        world = self.work(self.SPEED, outcome=outcome)
        self.assertEqual(tries, 3)
        self.assertEqual(self.commands(world, "sleep"), [f"sleep {runner_list.AUDIO_POLL_SECONDS}"] * 2)
        self.assertEqual(world.results()["speed"]["ready"], [])

    def test_sound_never_ready_stops_after_the_limit_and_notes_it(self):
        # TL103: if no output device appears within 60 s, make_ready notes the trouble and lets the part run.
        check = list(runner_list.AUDIO_OUTPUT_CHECK)

        def outcome(command):
            if command == check:
                return 1, 1
            if command[0] == "sleep":
                return float(command[1]), 0
            return 1, 1 if command[0] == "pgrep" else 0

        world = self.work(self.SPEED, outcome=outcome)
        self.assertEqual(world.results()["speed"]["ready"], ["the sound service gave no output device in 60 s"])
        self.assertEqual(world.results()["speed"]["verdict"], "PASSED")
        self.assertGreater(len(self.commands(world, "sleep")), 1)

    def test_later_parts_skip_coreaudiod_restart_when_output_device_is_present(self):
        # TL103: coreaudiod restarts before a job's first part, and not before later parts when audio already answers.
        world = self.work(self.SPEED, self.OTHER)
        lines = self.commands(world)
        self.assertEqual(lines.count("sudo killall coreaudiod"), 1)
        self.assertEqual(lines.count(" ".join(runner_list.AUDIO_OUTPUT_CHECK)), 2)
        self.assertEqual(self.commands(world, "sleep"), [])
        self.assertEqual({name: res["ready"] for name, res in world.results().items()}, {"speed": [], "other": []})

    def test_later_part_restarts_coreaudiod_when_sound_service_gives_no_output_device(self):
        # TL103: if the sound service gives no output device before a later part, make_ready restarts coreaudiod and waits.
        check = list(runner_list.AUDIO_OUTPUT_CHECK)
        checks = 0

        def outcome(command):
            nonlocal checks
            if command == check:
                checks += 1
                # 1st check: after first-part restart (ok); 2nd: before second part (missing); 3rd: after restart (ok).
                return 1, 1 if checks == 2 else 0
            if command[0] == "sleep":
                return float(command[1]), 0
            return 1, 1 if command[0] == "pgrep" else 0

        world = self.work(self.SPEED, self.OTHER, outcome=outcome)
        lines = self.commands(world)
        self.assertEqual(lines.count("sudo killall coreaudiod"), 2)
        self.assertEqual(checks, 3)
        self.assertEqual(world.results()["other"]["ready"], [])

    def test_simulators_are_shut_down_only_after_a_part_that_had_one(self):
        phone = {"name": "phone", "kind": "iphone-tests", "request": {"ios_ui": True}}
        world = self.work(self.SPEED, self.OTHER, phone)
        self.assertEqual(self.commands(world, "xcrun"), [])
        self.assertFalse([line for line in self.commands(world) if runner_list.SIMULATOR_SERVICE in line])
        self.folder = self.folder / "second"
        self.folder.mkdir()
        world = self.work(phone, self.SPEED)
        lines = self.commands(world)
        self.assertEqual(self.commands(world, "xcrun"), ["xcrun simctl shutdown all", "xcrun simctl erase all"])
        kill_service = f"sudo killall -9 {runner_list.SIMULATOR_SERVICE}"
        self.assertEqual(lines.count(kill_service), 1)
        erase = lines.index("xcrun simctl erase all")
        killed = lines.index(kill_service)
        self.assertLess(erase, killed, "end CoreSimulatorService after erase")
        self.assertEqual(lines.count("sudo killall coreaudiod"), 1, "only before the first part when audio stays ready")
        # sound-restarts also boots a simulator, so make_ready cleans simulators after it too.
        self.folder = self.folder / "third"
        self.folder.mkdir()
        world = self.work({"name": "sound", "kind": "sound-restarts"}, self.SPEED)
        self.assertEqual(self.commands(world, "xcrun"), ["xcrun simctl shutdown all", "xcrun simctl erase all"])

    SHEETS = {"name": "sheets", "kind": "voiceover", "request": {"a_place": {}}}

    def test_after_a_voiceover_part_the_permissions_the_logs_settings_and_screen_sharing_are_put_back(self):
        world = self.work(self.SHEETS, self.SPEED)
        lines = self.commands(world)
        part = next(place for place, line in enumerate(lines) if "run-on-runner.py" in line)
        asked = [command for _, command in world.commands if command[:2] == ["sudo", "sqlite3"]]
        copied, back = asked[:2], asked[2:]
        self.assertEqual([command[2] for command in copied], [f"/{runner_list.PERMISSIONS}", str(world.actors[0].home / runner_list.PERMISSIONS)])
        self.assertEqual([[*command[:3], command[3].replace(".restore ", ".backup ")] for command in back], copied, "each from its own copy")
        self.assertLess(lines.index(" ".join(copied[1])), part)
        restored = lines.index(" ".join(back[1]))
        self.assertTrue(part < restored < lines.index("sudo killall tccd"), "what holds the permissions in memory ends after that")
        for command in runner_list.AFTER_VOICEOVER:
            self.assertEqual(lines.count(" ".join(command)), 1)
        self.assertEqual(world.results()["speed"]["ready"], [])

    def test_permissions_that_were_not_copied_are_left_alone_and_the_result_says_so(self):
        # SQLite puts back nothing from a copy that isn't there, and so empties the database.
        world = self.work(self.SHEETS, self.SPEED, outcome=lambda command: (1, 1 if command[0] == "pgrep" or command[1] == "sqlite3" else 0))
        self.assertFalse([line for line in self.commands(world, "sudo sqlite3") if ".restore" in line])
        self.assertEqual(world.results()["speed"]["ready"], ["not all permissions were put back"])

    def test_without_a_voiceover_part_the_permissions_are_copied_and_not_touched(self):
        lines = self.commands(self.work(self.SPEED, self.OTHER))
        self.assertEqual([".backup" in line for line in lines if "sqlite3" in line], [True, True])
        self.assertFalse([line for line in lines if "tccd" in line])

    def test_the_library_and_the_benchs_loose_files_go_and_its_builds_stay(self):
        world = list_world.World(self.folder, {"list": [self.SPEED, self.OTHER]}, MAC)
        job = world.add(1)
        library, bench = job.home / runner_list.LIBRARY, job.root / runner_list.BENCH_FOLDER

        def outcome(command):
            """The first part leaves a library, a product, and a loose file; the second must not find the first or the last."""
            if command[-1] == "4" and not bench.exists():
                library.mkdir()
                (bench / "app-DerivedData").mkdir(parents=True)
                (bench / "samples.json").touch()
            elif command[-1] == "4":
                self.assertEqual((library.exists(), [path.name for path in bench.iterdir()]), (False, ["app-DerivedData"]))
            return 1, 0

        world.outcome = outcome
        with contextlib.redirect_stdout(io.StringIO()):
            world.go()
        self.assertEqual(len(world.results()), 2)

    def test_anywhere_but_on_githubs_macs_nothing_is_made_ready(self):
        for machine in ({"RUNNER_OS": "Linux", "RUNNER_ENVIRONMENT": "github-hosted"}, {"RUNNER_OS": "macOS"},
                        {"RUNNER_OS": "macOS", "RUNNER_ENVIRONMENT": "self-hosted"}):
            with self.subTest(machine=machine), tempfile.TemporaryDirectory() as folder:
                self.folder = Path(folder)
                world = self.work(self.SPEED, self.OTHER, machine=machine)
                self.assertEqual({command[0].split("/")[-1] for _, command in world.commands}, {"swiftc", "machine-speed"})


class SlowMacTests(MacCase):
    """A Mac that slows down after hours of work: a fixed piece of work is timed before its first part and before each choice."""

    def slowed(self, *seconds):
        """A list of two parts on a Mac whose fixed pieces of work take these `seconds`, one after the other."""
        left = list(seconds)

        def outcome(command):
            if command == list(runner_list.PULSE):
                return left.pop(0), 0
            if command[0] == "sleep":
                return float(command[1]), 0
            return 1, 1 if command[0] == "pgrep" else 0

        world = self.work(ReadyTests.SPEED, ReadyTests.OTHER, outcome=outcome)
        self.assertEqual(left, [], "the work was asked for as often as expected")
        return world

    def test_a_mac_that_stays_slow_leaves_the_rest_to_others(self):
        world = self.slowed(1, 6, 5, 9)
        self.assertEqual(list(world.results()), ["speed"])
        self.assertEqual(self.commands(world, "sleep"), [f"sleep {runner_list.PULSE_PAUSE}"] * 2)

    def test_a_mac_that_is_slow_for_a_moment_goes_on_and_its_result_says_how_slow_it_was(self):
        results = self.slowed(1, 6, 2.5, 1).results()
        self.assertEqual({name: result["slower"] for name, result in results.items()}, {"speed": 1, "other": 2.5})
        self.assertIn("; this Mac worked 2.5 times slower than at its start", shared_list.result_line(results["other"]))
        self.assertNotIn("slower", shared_list.result_line(results["speed"]))

    def test_the_state_of_the_mac_is_written_down_before_each_part(self):
        self.assertEqual(self.commands(self.slowed(1, 1, 1)).count(" ".join(runner_list.MACHINE_STATE)), 2)


class ResultTests(MacCase):
    """What a part leaves for its sender."""

    def test_a_candidate_reports_build_memory_even_on_failure(self):
        """Use the size trial's stand-in and keep the failed verdict. Never sample processes here."""
        for name, kind, selection, fails in [("mac", "mac-tests", "mac", True), ("units", "iphone-tests", "unit", False),
                                              ("ui", "iphone-tests", "interface", False)]:
            with self.subTest(name=name), tempfile.TemporaryDirectory() as folder:
                self.folder = Path(folder)

                def outcome(command):
                    """Let the candidate's test command fail when asked."""
                    return 1, int(fails and "--out" in command)

                with mock.patch("runner_size_trial.MemoryWatch") as watch:
                    watch.return_value.lines.return_value = ["memory, build peak"]
                    world = self.work({"name": name, "kind": kind, "request": {"candidate": selection}},
                                      outcome=outcome)
                self.assertEqual(world.results()[name]["verdict"], "FAILED" if fails else "PASSED")
                if selection == "interface":
                    watch.assert_not_called()
                    continue
                watch.return_value.start.assert_called_once()
                watch.return_value.finish.assert_called_once()
                self.assertTrue(any("memory, build peak" in log.read_text() for log in self.folder.rglob("part.log")))

    def test_the_large_result_bundle_is_kept_only_when_the_part_did_not_pass(self):
        for status, kept in ((0, False), (1, True)):
            with self.subTest(status=status), tempfile.TemporaryDirectory() as folder:
                self.folder = Path(folder)

                def outcome(command):
                    """The tests leave a bundle in their folder, and end with `status`."""
                    if "--out" in command:
                        (Path(command[command.index("--out") + 1]) / "Tests.xcresult").mkdir()
                        return 60, status
                    return 1, 0

                world = self.work({"name": "mac", "kind": "mac-tests", "request": {"classes": ["FooTests"]}}, outcome=outcome)
                self.assertEqual(world.results()["mac"]["verdict"], "FAILED" if status else "PASSED")
                self.assertIs(any(self.folder.rglob("Tests.xcresult")), kept)

    def test_a_part_that_ran_no_test_did_not_pass_and_everything_that_tells_of_it_says_so(self):
        # What the scripts leave when they end well without a test: run-on-runner.py's words in run 1 of December 24, 2026, whose parts
        # were called PASSED; tests that were all skipped; run-ios-ui-tests.py's when nothing was asked or the app didn't compile; no file.
        nothing = ("Executed 0 tests, with 0 tests skipped and 0 failures (0 unexpected) in 0.000 (0.000) seconds\nPASSED in 0 seconds\n",
                   "Executed 2 tests, with 2 tests skipped and 0 failures (0 unexpected) in 0.1 (0.1) seconds\nPASSED in 9 seconds\n",
                   "iOS UI tests: NOT RUN\nReason: the iPhone build did not pass, so there is no test bundle to run\n", None)
        something = ("Executed 1 test, with 0 failures (0 unexpected) in 0 (0) seconds\nPASSED\n",
                     "iOS UI tests: PASSED\nExecuted 3 tests, with 2 tests skipped and 0 failures (0 unexpected) in 1.0 (1.0) seconds\n")
        for kind in runner_list.SUMMARIES:
            listed = {"name": "it", "kind": kind, "request": {"classes": ["FooTests"]}}
            for summary in (*nothing, *something):
                with self.subTest(kind=kind, summary=summary), tempfile.TemporaryDirectory() as folder:
                    self.folder = Path(folder)
                    world = self.work(listed, summary=summary)
                    result, ran = world.results()["it"], summary in something
                    self.assertEqual(result["verdict"], "PASSED" if ran else "FAILED: ran no test")
                    self.assertIs(world.actors[0].ended, ran, "the job's last step")
                    self.assertEqual("it: FAILED: ran no test in " in shared_list.result_line(result), not ran)

    def test_a_voiceover_part_that_gave_up_says_after_how_many_windows(self):
        """final-edits was called PASSED in run 51685744115, after 5 windows that told nothing."""
        gave_up = "focus mac it 9.1 min: FAILED: the tests gave up after 5 windows, as 5 in a row were cut short without the note's field\n"
        for said, verdict in ((gave_up, "FAILED: gave up after 5 windows"), ("focus mac it 0.7 min: FAILED: xcodebuild ended with 65\n", "FAILED")):
            with self.subTest(verdict), tempfile.TemporaryDirectory() as folder:
                self.folder = Path(folder)

                def outcome(command, said=said):
                    """The bench writes its log, and ends with 1."""
                    if "--out" in command:
                        (Path(command[command.index("--out") + 1]) / "run.log").write_text(said, encoding="utf-8")
                        return 60, 1
                    return 1, 0

                world = self.work({"name": "it", "kind": "voiceover", "request": {"classes": ["FooTests"]}}, outcome=outcome)
                self.assertEqual(world.results()["it"]["verdict"], verdict)

    def test_a_part_without_tests_of_the_app_passes_without_one(self):
        self.assertEqual(self.work({"name": "it", "kind": "speed"}, summary=None).results()["it"]["verdict"], "PASSED")

    def test_after_a_command_that_fails_the_next_is_not_run(self):
        world = self.work({"name": "speed", "kind": "speed"}, outcome=lambda command: (1, 1 if command[0] == "swiftc" else 0))
        self.assertEqual([line for line in self.commands(world) if line.endswith("machine-speed 4")], [])
        self.assertEqual(world.results()["speed"]["verdict"], "FAILED")

    def test_no_simulator_words_match_run_ios_ui_tests_and_give_no_simulator_verdict(self):
        # TL103: runner_list.NO_SIMULATOR_WORDS and run-ios-ui-tests.py's SIMULATOR_NOT_READY stay pinned together.
        import importlib.util
        spec = importlib.util.spec_from_file_location("ios_ui_for_words", runner_list.ROOT / "Scripts/agents/run-ios-ui-tests.py")
        uitests = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(uitests)
        self.assertEqual(runner_list.NO_SIMULATOR_WORDS, uitests.SIMULATOR_NOT_READY)
        no_sim = f"iOS UI tests: FAILED\nReason: {uitests.SIMULATOR_NOT_READY}: SimAudioProcessorServices failed: no test was run\n"
        phone = {"name": "phone", "kind": "iphone-tests", "request": {"ios_ui": True}}

        def outcome(command):
            if any("run-ios-ui-tests.py" in word for word in command):
                return 60, 1
            return 1, 1 if command[0] == "pgrep" else 0

        world = self.work(phone, outcome=outcome, summary=no_sim)
        result = world.results()["phone"]
        self.assertEqual(result["verdict"], shared_list.NO_SIMULATOR)
        self.assertIs(world.actors[0].ended, False, "NO SIMULATOR must never read as passed")
        self.assertIn("phone: NO SIMULATOR in ", shared_list.result_line(result))

    def test_a_platform_script_that_gets_no_answer_gives_no_simulator_and_the_tests_are_not_begun(self):
        # TL118: download-ios-platform.sh ends with its own status when the simulator doesn't answer.
        phone = {"name": "phone", "kind": "iphone-tests", "request": {"ios_ui": True}}

        def outcome(command):
            if any(runner_list.PLATFORM_SCRIPT in word for word in command):
                return 300, runner_list.NO_ANSWER_STATUS
            return 1, 1 if command[0] == "pgrep" else 0

        world = self.work(phone, {"name": "speed", "kind": "speed"}, outcome=outcome)
        self.assertEqual(world.results()["phone"]["verdict"], shared_list.NO_SIMULATOR)
        commands = self.commands(world)
        self.assertEqual([line for line in commands if "run-ios-build.py" in line or "simctl" in line], [],
                         "nothing is built, and a simulator that didn't answer isn't asked again before the next part")
        self.assertIn(f"sudo killall -9 {runner_list.SIMULATOR_SERVICE}", commands)

    def test_a_mac_with_no_simulator_skips_further_iphone_parts_and_does_other_kinds(self):
        # TL103: Mac 1 fails to boot a simulator on phone-1, skips phone-2 (left to Mac 2), and still runs speed.
        no_sim = f"iOS UI tests: FAILED\nReason: {runner_list.NO_SIMULATOR_WORDS}: broken audio: no test was run\n"
        passed = "iOS UI tests: PASSED\nExecuted 2 tests, with 0 tests skipped and 0 failures (0 unexpected) in 1.0 (1.0) seconds\n"
        listed = [
            {"name": "phone-1", "kind": "iphone-tests", "request": {"ios_ui": True}},
            {"name": "phone-2", "kind": "iphone-tests", "request": {"ios_ui": True}},
            {"name": "speed", "kind": "speed"},
        ]
        world = list_world.World(self.folder, {"list": listed}, MAC)
        mac1 = world.add(1, starts=0)
        mac2 = world.add(2, starts=200)
        for actor in (mac1, mac2):
            for place in runner_list.SETTINGS:
                (actor.home / place).mkdir(parents=True)

        def outcome(command):
            if any("run-ios-ui-tests.py" in word for word in command):
                folder = Path(command[command.index("--out") + 1])
                broken = str(mac1.root) in str(folder)
                (folder / "ios-ui-summary.txt").write_text(no_sim if broken else passed, encoding="utf-8")
                return 60, 1 if broken else 0
            return 1, 1 if command[0] == "pgrep" else 0

        world.outcome = outcome
        world.summary = None
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            world.go()
        results = world.results()
        self.assertEqual({name: res["verdict"] for name, res in results.items()},
                         {"phone-1": shared_list.NO_SIMULATOR, "phone-2": "PASSED", "speed": "PASSED"})
        self.assertEqual({name: res["job"] for name, res in results.items()}, {"phone-1": 1, "phone-2": 2, "speed": 1})
        self.assertIn("This Mac could not boot a simulator, so it took no more iPhone parts.", output.getvalue())

    def test_a_mac_with_no_simulator_ends_at_once_when_only_iphone_parts_remain(self):
        # TL103: when only iphone-tests parts remain, a Mac with NO SIMULATOR ends immediately without looping.
        no_sim = f"iOS UI tests: FAILED\nReason: {runner_list.NO_SIMULATOR_WORDS}: broken audio: no test was run\n"
        listed = [
            {"name": "phone-1", "kind": "iphone-tests", "request": {"ios_ui": True}},
            {"name": "phone-2", "kind": "iphone-tests", "request": {"ios_ui": True}},
        ]
        world = list_world.World(self.folder, {"list": listed}, MAC)
        mac1 = world.add(1)
        for place in runner_list.SETTINGS:
            (mac1.home / place).mkdir(parents=True)

        def outcome(command):
            if any("run-ios-ui-tests.py" in word for word in command):
                return 60, 1
            return 1, 1 if command[0] == "pgrep" else 0

        world.outcome = outcome
        world.summary = no_sim
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            world.go()
        self.assertEqual(list(world.results()), ["phone-1"])
        self.assertEqual(world.results()["phone-1"]["verdict"], shared_list.NO_SIMULATOR)
        self.assertEqual(mac1.environment.get("LIST_OVER"), "true")
        self.assertIs(mac1.ended, False)
        self.assertIn("This Mac could not boot a simulator, so it took no more iPhone parts.", output.getvalue())


class RefusalTests(unittest.TestCase):
    """The script changes the settings of the Mac it runs on, so it must never do that on a person's."""

    def test_off_a_github_runner_it_does_nothing(self):
        with mock.patch.dict(os.environ, {"GITHUB_ACTIONS": ""}), mock.patch.object(runner_list, "Job") as job:
            for step in ("choose", "do", "end"):
                with contextlib.redirect_stderr(io.StringIO()) as said:
                    self.assertEqual(runner_list.main([step]), 2)
                self.assertIn("only on a GitHub runner", said.getvalue())
        job.assert_not_called()


class StoppingTests(unittest.TestCase):
    """How a part's command runs and is stopped, with processes of the test's own."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.log = self.folder / "part.log"

    def run_script(self, script, seconds):
        """Runs the Python text `script` for at most `seconds`."""
        return runner_list.run_command([sys.executable, "-I", "-B", "-c", script], seconds, self.log, self.folder)

    def test_a_command_ends_with_its_own_status_and_its_words_are_in_the_log(self):
        self.assertEqual(self.run_script("import sys; print('hello'); sys.exit(3)", 30), 3)
        self.assertIn("hello", self.log.read_text())

    def test_a_command_that_is_not_there_is_a_failure_and_no_error(self):
        self.assertEqual(runner_list.run_command(["no-such-program"], 5, self.log, self.folder), 127)

    def test_a_command_over_its_time_may_end_what_it_began_and_takes_its_children_with_it(self):
        child = "import time; time.sleep(60)"
        # A shell starts its background jobs with Control-C's signal ignored, and a test run in one hands that down: the script
        # listens for it again, as it does on GitHub's Macs.
        script = ("import signal, subprocess, sys, time\n"
                  "signal.signal(signal.SIGINT, signal.default_int_handler)\n"
                  f"child = subprocess.Popen([sys.executable, '-c', {child!r}])\n"
                  "open('child', 'w').write(str(child.pid))\n"
                  "try:\n    time.sleep(60)\n"
                  "except KeyboardInterrupt:\n    open('ended', 'w').write('by itself')\n")
        began = time.monotonic()
        self.assertIsNone(self.run_script(script, 2))
        self.assertLess(time.monotonic() - began, 30)
        self.assertEqual((self.folder / "ended").read_text(), "by itself")
        child_id = int((self.folder / "child").read_text())
        for _ in range(50):
            try:
                os.kill(child_id, 0)
            except ProcessLookupError:
                return
            time.sleep(0.1)
        self.fail("the command's child still runs")

    def test_a_command_that_does_not_listen_is_killed(self):
        with mock.patch.object(runner_list, "GRACE_SECONDS", 1):
            self.assertIsNone(self.run_script("import signal, time\nsignal.signal(signal.SIGINT, signal.SIG_IGN)\ntime.sleep(60)", 2))


if __name__ == "__main__":
    unittest.main()
