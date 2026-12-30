"""Tests of runner_size_trial.py: the hand-sent request that builds and measures apps on a GitHub runner in place of the
tests.

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests

No test builds or fetches anything, or launches the app: the builds are stand-ins, a shell script stands in for the app, and
the logs and tool outputs are samples of what Xcode 27.2 prints.
"""
import contextlib
import gzip
import io
import json
import os
import plistlib
import re
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

from heavy_lock_case import AGENTS  # noqa: F401  (sets sys.path as the other script tests do)
import merge_shards  # noqa: E402
import runner_size_trial as trial  # noqa: E402
import shard  # noqa: E402

COMMIT = "0123456789abcdef0123456789abcdef01234567"
# The trial's jobs, and a request for them.
JOBS = len(trial.PLANS)
REQUEST = {"areas": [], "classes": [], "shards": JOBS, "ios": False, "cold": True, trial.REQUEST_KEY: {"base": COMMIT}}
RUNNER = {"GITHUB_ACTIONS": "true"}


class FolderTestCase(unittest.TestCase):
    """An output folder and a work folder in a temporary directory, so that no test writes in the checkout."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = Path(folder.name)
        self.out = self.folder / "out"
        self.out.mkdir()
        self.change("ROOT", self.folder / "checkout")

    def change(self, name, value):
        """Replaces the trial module's `name` with `value` for this test."""
        patcher = mock.patch.object(trial, name, value)
        patcher.start()
        self.addCleanup(patcher.stop)

    def quietly(self, action):
        """What `action` returns, with its printing kept out of the tests' output."""
        with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
            return action()


class RequestTests(FolderTestCase):
    """Which requests start a trial, and which are refused."""

    def test_only_a_request_with_the_key_asks(self):
        self.assertTrue(trial.asked(REQUEST))
        # A mistyped object still asks, and then fails with a reason, rather than run the tests.
        self.assertTrue(trial.asked({trial.REQUEST_KEY: {}}))
        for request in ({}, None, [], {trial.REQUEST_KEY: True}, {trial.REQUEST_KEY: COMMIT}, {"full": True}):
            self.assertFalse(trial.asked(request), request)

    def test_the_base_is_a_whole_commit_and_nothing_else(self):
        self.assertEqual(trial.base_of(REQUEST), COMMIT)
        for base in (None, "main", COMMIT[:12], COMMIT + "0", "--upload-pack=x", COMMIT.upper(), 5):
            with self.assertRaises(ValueError, msg=str(base)):
                trial.base_of({trial.REQUEST_KEY: {"base": base}})

    def test_nothing_happens_anywhere_but_on_a_github_runner(self):
        with mock.patch.object(trial, "Trial", side_effect=AssertionError("a trial began")):
            for environment in ({}, {"GITHUB_ACTIONS": "false"}, {"CI": "true"}):
                self.assertEqual(self.quietly(lambda: trial.run(REQUEST, 1, JOBS, self.out, 80, environment)), 2)
        self.assertEqual(list(self.out.iterdir()), [])

    def test_a_request_that_cannot_run_fails_with_its_reason(self):
        for request, count, said in (({trial.REQUEST_KEY: {}}, JOBS, "40 characters"),
                                     (REQUEST, JOBS + 1, f'"shards": {JOBS}, not {JOBS + 1}')):
            self.assertEqual(self.quietly(lambda: trial.run(request, 1, count, self.out, 80, RUNNER)), 1)
            self.assertIn(said, (self.out / "run-summary.txt").read_text())

    def test_no_list_suite_or_workflow_sets_the_key(self):
        repository = AGENTS.parents[1]
        for path in (AGENTS / "mac-list.py", AGENTS / "run_suite.py", *sorted((repository / ".github").rglob("*.yml"))):
            self.assertNotIn(trial.REQUEST_KEY, path.read_text(), path.name)


class PlanTests(unittest.TestCase):
    """Each job's builds."""

    def test_the_jobs_are_numbered_from_one_and_each_name_is_one_builds(self):
        self.assertEqual(sorted(trial.PLANS), list(range(1, JOBS + 1)))
        self.assertLessEqual(JOBS, shard.MAX_SHARDS)
        names = [build.name for builds in trial.PLANS.values() for build in builds]
        self.assertEqual(len(names), len(set(names)))

    def test_only_what_is_still_open_is_built_in_one_job_the_launch_first(self):
        # The branch as it stands, with each profile's own flags: the simulator's app for its launch, and the full
        # iPhone app for its size. Three earlier runs measured everything else (see PLANS).
        self.assertEqual([[(build.tree, build.makes, build.profile, build.flags) for build in builds]
                          for _, builds in sorted(trial.PLANS.items())],
                         [[(trial.BRANCH, trial.SIMULATOR, "light", None), (trial.BRANCH, trial.IPHONE, "full", None)]])


class CommandTests(unittest.TestCase):
    """What a build runs, asked of this checkout's own scripts."""

    def command(self, makes=trial.IPHONE, profile="light", flags=None):
        """The argv of such a build of this checkout."""
        return trial.command_for(trial.Build("x", trial.BRANCH, makes, profile, flags), trial.ROOT, Path("/derived"))

    def test_a_light_build_is_light_on_a_runner_too(self):
        with mock.patch.dict(os.environ, RUNNER):
            command = self.command()
        self.assertNotIn("SWIFT_LTO=YES", command)
        self.assertIn("GCC_OPTIMIZATION_LEVEL=z", command)
        self.assertIn("LD_GENERATE_MAP_FILE=YES", command)
        self.assertIn("DEPLOYMENT_POSTPROCESSING=YES", command, "or nothing is stripped")

    def test_the_flags_given_replace_the_profiles_own(self):
        def passed(flags):
            """The value of the setting that carries the flags, or None."""
            return next((word for word in self.command(flags=flags) if word.startswith(trial.FLAGS_SETTING)), None)
        steps = ("-Xllvm -sil-disable-pass=compute-escape-effects -Xllvm -sil-disable-pass=closure-specialization "
                 "-Xllvm -enable-linkonceodr-outlining")
        self.assertEqual(passed(()), f"OTHER_SWIFT_FLAGS=$(inherited) {steps}", "every trial keeps what isn't under trial")
        self.assertEqual(passed(("-one", "-two")), f"OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -one -Xfrontend -two {steps}")
        for flag in (trial.ONE_UNIT, trial.RECORDS, trial.INTERNALIZE):
            self.assertIn(flag, passed(None), "the branch's own light build")

    def test_a_full_build_is_full_and_the_simulators_differs_in_the_sdk_alone(self):
        self.assertIn("SWIFT_LTO=YES", self.command(profile="full"))
        device, simulator = self.command(), self.command(makes=trial.SIMULATOR)
        self.assertEqual([pair for pair in zip(device, simulator) if pair[0] != pair[1]], [("iphoneos", "iphonesimulator")])
        self.assertEqual(self.command(makes=trial.MAC, profile="full"), trial.mac_size.build_command())


class ReadingTests(unittest.TestCase):
    """What is read from a build's log and its executable."""

    LOG = """
SwiftDriver TextMouthBase normal arm64 com.apple.xcode.tools.swift.compiler (in target 'TextMouthBase' from project 'TextMouth')
    builtin-SwiftDriver -- /X/usr/bin/swiftc -module-name TextMouthBase -Osize -Xfrontend -enable-single-module-llvm-emission -num-threads 8
    builtin-SwiftDriver -- /X/usr/bin/swiftc -parse-as-library -module-name ZIPFoundation -Osize -j8
    /X/usr/bin/strip -D /b/Release/TextMouthBraille
    /usr/bin/codesign --force --sign - --timestamp\\=none /b/Release/TextMouthBraille
    /X/usr/bin/strip -N -D /b/Release/TextMouth.app/Contents/MacOS/TextMouth
    /usr/bin/codesign --force --sign - /b/Release/TextMouth.app
"""

    def test_the_log_says_which_flags_reached_the_compiler_and_that_the_strip_came_before_the_signature(self):
        flags, steps = trial.log_lines(self.LOG)
        self.assertIn("2 Swift compilations; 1 with -enable-single-module-llvm-emission; 0 with -conditional-runtime-records", flags)
        self.assertIn("-num-threads 8.", flags)
        self.assertTrue(steps.endswith("strip -D TextMouthBraille, codesign TextMouthBraille, strip -N -D TextMouth, codesign TextMouth.app."))
        self.assertEqual(trial.log_lines("")[1], "log: strips and signatures, in order: none.")

    def test_the_executables_parts_are_read_from_apples_tools(self):
        said = {"size": "Segment __TEXT: 32768\n\tSection __text: 1000\n\tSection __swift5_fieldmd: 30\n\tSection __swift5_types: 5\n"
                        "\ttotal 1035\nSegment __LINKEDIT: 4096\n",
                "otool": "     cmd LC_SYMTAB\n cmdsize 24\n  symoff 51472\n   nsyms 536\n  stroff 51720\n strsize 19192\n"}
        with tempfile.NamedTemporaryFile() as executable, \
                mock.patch.object(trial.common, "run", lambda command, *_: (0, said[command[1]])):
            line, = trial.executable_lines(Path(executable.name))
        for part in ("__text 1,000;", "sections 35, reflection 30 of them", "__LINKEDIT 4,096;", "536 symbols and 19,192 bytes"):
            self.assertIn(part, line)

    def test_a_plists_form_is_told_by_its_first_bytes(self):
        with tempfile.TemporaryDirectory() as folder:
            for form, name in ((plistlib.FMT_BINARY, "binary"), (plistlib.FMT_XML, "XML")):
                (Path(folder) / "Info.plist").write_bytes(plistlib.dumps({"CFBundleShortVersionString": "1.2"}, fmt=form))
                self.assertRegex(trial.plist_line(Path(folder), trial.IPHONE), rf"bytes, {name}, version 1\.2\.$")


class MemoryTests(unittest.TestCase):
    """The watcher, with made-up processes."""

    def test_the_peaks_of_the_processes_and_of_all_of_them_together(self):
        looks = [{1: "ld", 2: "swift-frontend", 3: "swift-frontend"}, {1: "ld", 3: "swift-frontend"}, {}]
        # (now, peak) of each process at each look; the third is another user's, which macOS does not tell.
        memory = [{1: (100_000_000, 100_000_000), 2: (50_000_000, 80_000_000)}, {1: (900_000_000, 950_000_000)}, {}]
        words = {1: ["ld", "-o", "/b/TextMouth"], 2: ["swift-frontend", "-module-name", "SwiftSoup"], 3: ["swift-frontend"]}
        watch = trial.MemoryWatch(processes=lambda: looks[0], ask=lambda pid: memory[0].get(pid), arguments=words.get)
        with mock.patch.object(trial.common, "run", return_value=(0, "total = 1024.00M  used = 12.50M  free = 1011.50M")):
            while looks:
                watch.look()
                del looks[0], memory[0]
                watch.processes = lambda: looks[0]
        self.assertEqual(watch.together, 900_000_000)
        self.assertEqual(watch.swap, 12.5)
        lines = watch.lines()
        self.assertIn("together: 900 MB at the most, the largest then ld of TextMouth", lines[0])
        self.assertEqual(lines[1:], ["memory, ld of TextMouth: 950 MB at the most.", "memory, swift-frontend of SwiftSoup: 80 MB at the most."])

    def test_macos_tells_this_process_its_own_memory(self):
        now, peak = trial.footprints(os.getpid())
        self.assertGreater(now, 1_000_000)
        self.assertGreaterEqual(peak, now)

    def test_a_response_files_arguments_are_read(self):
        with tempfile.NamedTemporaryFile("w", suffix=".resp") as response:
            response.write('-module-name "TextMouth"\n-Osize')
            response.flush()
            with mock.patch.object(trial.common, "run", return_value=(0, f"/X/swift-frontend @{response.name}")):
                self.assertEqual(trial.label_of("swift-frontend", trial.arguments_of(1)), "swift-frontend of TextMouth")
        self.assertEqual(trial.label_of("ld", ["ld", "-o"]), "ld", "a cut-off line names nothing")


class LaunchTests(FolderTestCase):
    """What counts as a good launch."""

    # What an app that opened its library adds to the library's folder.
    OPENED = ["Library", "Logs", trial.IDENTITY]

    def test_an_app_that_ends_did_not_stay_up(self):
        answers = iter([True, True, False])
        self.assertEqual(trial.stayed_up(lambda: next(answers), pause=lambda _: None), 2)
        self.assertEqual(trial.stayed_up(lambda: True, seconds=5, pause=lambda _: None), 5)

    def test_a_good_launch_needs_the_time_the_library_and_no_crash_report(self):
        full, report = trial.STAY_UP_SECONDS, Path("/r/TextMouth-1.ips")
        good, line = trial.launch_verdict("x", full, self.OPENED, [])
        self.assertTrue(good)
        self.assertEqual(line, "launch of x: GOOD, up for 30 of 30 seconds, its library opened, 3 files and folders added, "
                               "0 crash reports.")
        unread = f"{trial.INDEX}{trial.UNREADABLE_MARK}20261223T000000Z"
        for seconds, added, reports, said in (
                (full - 1, self.OPENED, [], "up for 29 of 30"), (full, self.OPENED, [report], "1 crash reports: TextMouth-1.ips"),
                (full, [], [], "NOT opened, 0 files and folders added, 0 crash reports. Added: nothing."),
                # Files alone are not enough: the library's identity must be among them, and no copy of a damaged index.
                (full, ["Library", "Logs"], [], "NOT opened"), (full, [*self.OPENED, unread], [], "NOT opened")):
            good, line = trial.launch_verdict("x", seconds, added, reports)
            self.assertFalse(good, said)
            self.assertIn("NOT GOOD", line)
            self.assertIn(said, line)

    def launch(self, script):
        """launch_mac's pair for an app that is the shell `script`, whose $2 is its data folder. The launch waits
        until the script is done, and the trial looks for logs and crash reports in a temporary home folder."""
        done = self.folder / "done"
        executable = self.folder / "TextMouth.app" / "Contents" / "MacOS" / "TextMouth"
        executable.parent.mkdir(parents=True)
        executable.write_text(f"#!/bin/sh\n{script}\n: > '{done}'\nexec sleep 60\n")
        executable.chmod(0o755)

        def up(alive):
            """Waits for the script, at most ten seconds, and says that it stayed up if it did."""
            ends = time.monotonic() + 10
            while not done.exists() and time.monotonic() < ends:
                time.sleep(0.01)
            return trial.STAY_UP_SECONDS if alive() else 0
        self.change("stayed_up", up)
        with mock.patch.object(Path, "home", return_value=self.folder / "home"):
            return trial.launch_mac(self.folder / "TextMouth.app", "x", self.out)

    def test_the_mac_app_is_given_a_library_and_only_what_it_adds_counts(self):
        good, line = self.launch(f'[ -f "$2/{trial.INDEX}" ] && echo "{{}}" > "$2/{trial.IDENTITY}"')
        self.assertTrue(good, line)
        self.assertIn("1 files and folders added", line, "the library it was given is not counted")
        self.assertEqual(json.loads((self.out / "x-data" / trial.INDEX).read_text()), trial.EMPTY_LIBRARY)

    def simulator(self, slow=""):
        """A stand-in for the interface tests' module: its simulator gives the app a folder, in which the app makes its
        library as it is launched. The command `slow` doesn't answer. Every command's time limit is kept in `limits`."""
        container = self.folder / "container"
        container.mkdir()
        limits = {}

        class SimulatorFailure(Exception):
            """The real module's name for a simulator that doesn't answer."""

        def simctl(command, *_, timeout=60, tolerate_timeout=False):
            limits[command] = timeout
            if command == slow:
                if tolerate_timeout:
                    return mock.Mock(returncode=124, stdout="", stderr="slow")
                raise SimulatorFailure(f"simctl {command} did not finish")
            if command == "launch":
                (container / trial.IDENTITY).write_text("{}")
            said = {"get_app_container": f"{container}\n", "launch": "com.example: 4242\n"}.get(command, "")
            return mock.Mock(returncode=0, stdout=said, stderr="")
        return mock.Mock(simctl=simctl, SimulatorFailure=SimulatorFailure, ready_simulator=lambda _: ("UDID", "")), limits

    def launch_in(self, interface):
        """launch_in_simulator's pair for an app with only an Info.plist, in the simulator of `interface`."""
        app = self.folder / "TextMouth.app"
        app.mkdir()
        (app / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "com.example"}))
        with mock.patch.object(trial, "load", return_value=interface), mock.patch.object(trial, "crash_reports", return_value=[]), \
                mock.patch.object(trial, "stayed_up", return_value=trial.STAY_UP_SECONDS):
            return trial.launch_in_simulator(app, "x", self.out)

    def test_an_app_in_the_simulator_is_judged_as_on_the_mac_and_a_new_simulator_gets_its_time(self):
        interface, limits = self.simulator()
        good, line = self.launch_in(interface)
        self.assertTrue(good, line)
        for command in ("install", "get_app_container", "launch"):
            self.assertEqual(limits[command], trial.SIMULATOR_SECONDS, command)

    def test_a_simulator_that_does_not_answer_is_a_launch_that_is_not_good(self):
        interface, _ = self.simulator(slow="get_app_container")
        good, line = self.launch_in(interface)
        self.assertFalse(good)
        self.assertIn("NOT GOOD, the simulator failed: simctl get_app_container", line)

    def test_a_slow_picture_takes_nothing_from_a_good_launch(self):
        interface, _ = self.simulator(slow="io")
        self.assertTrue(self.launch_in(interface)[0])

    def test_a_mac_app_that_stays_up_without_its_library_is_no_good_launch(self):
        good, line = self.launch(":")
        self.assertFalse(good)
        self.assertIn("up for 30 of 30 seconds, its library NOT opened, 0 files", line)

    def test_the_logs_the_mac_app_writes_elsewhere_are_kept(self):
        logs = self.folder / "home" / trial.MAC_LOGS
        logs.mkdir(parents=True)
        (logs / "debug.log").write_text("DATA_DIRECTORY_UNAVAILABLE")
        self.launch(":")
        self.assertTrue((self.out / "x-logs" / "debug.log").is_file())

    def test_the_library_is_named_and_written_as_the_app_does_it(self):
        def source(path):
            """The Swift file at `path` in the app's sources."""
            return (AGENTS.parents[1] / "TextMouth" / path).read_text()

        def keys(text):
            """The keys of the file's coding keys that have a line of their own: `case a, b, c`."""
            block = text.partition("enum CodingKeys: String, CodingKey, CaseIterable")[2] or text
            return set(re.search(r"case (\w+(?:, \w+){2,})\n", block).group(1).split(", "))
        reading_list = source("Models/ReadingList.swift")
        self.assertEqual(set(trial.EMPTY_LIBRARY), keys(source("Models/Library.swift")))
        self.assertEqual(trial.EMPTY_LIBRARY["indexNumber"], 1)
        # The scope is written only when one is set.
        self.assertEqual(set(trial.EMPTY_LIBRARY["readingList"]) | {"playbackScope"}, keys(reading_list))
        self.assertIn(f"case {trial.EMPTY_LIBRARY['readingList']['continuation']}\n", reading_list)
        self.assertIn(f'static let fileName = "{trial.IDENTITY}"', source("Services/LibraryIdentity.swift"))
        self.assertIn(f'static let unreadableCopyMarker = "{trial.UNREADABLE_MARK}"', source("Parsers/PackageFileNames.swift"))


class TrialTests(FolderTestCase):
    """One job, with a stand-in for each build."""

    BUILD = trial.Build("light-x", trial.BRANCH, trial.IPHONE, "light", ())

    def job(self, minutes=80, clock=lambda: 0.0):
        """A job with `minutes` of time."""
        return trial.Trial(COMMIT, self.out, minutes, clock)

    def stand_in(self, status=0, app=True, log="** BUILD SUCCEEDED **\n        9.50 real         8.00 user         1.00 sys\n"):
        """Replaces the build by one that writes `log`, makes an app and a link map, and ends with `status`."""
        def built(command, output, limit, folder):
            derived = trial.ROOT / trial.WORK / "light-x-DerivedData" / "Build"
            Path(output).write_text(log)
            maps = derived / "Intermediates.noindex/TextMouth.build/Release-iphoneos/TextMouthiOS.build"
            maps.mkdir(parents=True)
            (maps / "TextMouth-LinkMap-normal-arm64.txt").write_text("# Path: x\n")
            if app:
                (derived / "Products/Release-iphoneos/TextMouth.app").mkdir(parents=True)
            return status, False
        self.change("command_for", lambda build, tree, derived: ["xcodebuild", "build"])
        self.change("MemoryWatch", lambda: mock.Mock(lines=lambda: ["memory line"]))
        patcher = mock.patch.object(trial.mac_size, "run_build", built)
        patcher.start()
        self.addCleanup(patcher.stop)
        measured = mock.patch.object(trial.Trial, "measured", lambda *_: ["Size: measured"])
        measured.start()
        self.addCleanup(measured.stop)

    def test_a_build_is_reported_its_files_kept_and_its_products_cleared(self):
        self.stand_in()
        job = self.job()
        self.quietly(lambda: job.step(self.BUILD))
        self.assertEqual(job.problems, [])
        log = (self.out / "run.log").read_text()
        for line in ("built in 0.0 minutes.", "time -l: 9.50 real", "memory line", "Size: measured"):
            self.assertIn(f"SIZETRIAL light-x: {line}", log)
        kept = self.out / trial.KEPT_FOLDER
        self.assertEqual(gzip.decompress((kept / "light-x-LinkMap.txt.gz").read_bytes()), b"# Path: x\n")
        self.assertTrue((kept / "light-x-xcodebuild.log.gz").is_file())
        self.assertFalse((trial.ROOT / trial.WORK / "light-x-DerivedData").exists())

    def test_a_failed_build_shows_its_errors_and_the_job_goes_on(self):
        self.stand_in(status=65, app=False, log="note: x\n/a/B.swift:1:2: error: no such thing\n** BUILD FAILED **\n")
        job = self.job()
        self.quietly(lambda: job.step(self.BUILD))
        self.assertEqual(job.problems, ["light-x: the build failed, status 65"])
        self.assertIn("SIZETRIAL light-x: /a/B.swift:1:2: error: no such thing", (self.out / "run.log").read_text())

    def test_no_build_begins_without_the_time_for_it(self):
        with mock.patch.object(trial.mac_size, "run_build", side_effect=AssertionError("a build began")):
            job = self.job(minutes=trial.LEAST_MINUTES + trial.CLOSING_MINUTES - 1)
            self.quietly(lambda: job.step(self.BUILD))
        self.assertIn("not begun", job.problems[0])

    def test_a_step_that_breaks_is_a_problem_and_no_crash(self):
        with mock.patch.object(trial.Trial, "make", side_effect=ValueError("no such file")):
            job = self.job()
            self.quietly(lambda: job.step(self.BUILD))
        self.assertEqual(job.problems, ["light-x: ValueError: no such file"])


class VerdictTests(FolderTestCase):
    """The job's results, as the join and the Mac read them."""

    def test_a_trial_never_passes_and_the_join_says_why(self):
        # Three jobs, however many PLANS has now: the join must name the one with a problem.
        jobs = 3
        shards = self.folder / "shards"
        for number in range(1, jobs + 1):
            folder = shards / f"shard-results-{number}"
            folder.mkdir(parents=True)
            trial.write_results(folder, REQUEST, number, jobs, ["mac-branch: gone"] if number == 2 else [], 61.0)
            (folder / "run.log").write_text(f"SIZETRIAL line of {number}\n")
        joined = self.folder / "joined"
        self.assertFalse(merge_shards.merge(shards, joined, jobs))
        summary = (joined / "run-summary.txt").read_text()
        self.assertEqual(summary.splitlines()[-1], "FAILED")
        self.assertIn("runs no test; every step finished: read the SIZETRIAL lines", summary)
        self.assertIn("1 of its steps had a problem: mac-branch: gone", summary)
        self.assertIn("SIZETRIAL line of 3", (joined / "run.log").read_text())
        self.assertEqual(json.loads((shards / "shard-results-2" / "request.json").read_text())["shard"], f"2 of {jobs}")

    def test_a_job_runs_its_own_builds_in_order(self):
        first, second, other = (trial.Build(name, trial.BRANCH, trial.MAC, "full", None) for name in ("a", "b", "c"))
        self.change("PLANS", {1: [other], 2: [first, second]})
        steps = []
        with mock.patch.object(trial.Trial, "step", lambda self, build: steps.append(build.name)), \
                mock.patch.object(trial.common, "run", return_value=(0, "")):
            self.assertEqual(self.quietly(lambda: trial.run(REQUEST, 2, 2, self.out, 80, RUNNER)), 1)
        self.assertEqual(steps, ["a", "b"])


if __name__ == "__main__":
    unittest.main()
