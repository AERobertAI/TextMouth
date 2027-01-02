"""Tests of runner_program.py, shared-list program checks, and the probes app-sizes (TL124), tmouth-app (FR132) and
older-mac (Q108)."""
import contextlib
import gzip
import importlib.util
import io
import json
import os
import signal
import subprocess
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

import remote_case  # noqa: F401  (puts Scripts/agents on the path)
import github_run  # noqa: E402
import runner_list  # noqa: E402
import runner_program  # noqa: E402
import shared_list  # noqa: E402
import test_results  # noqa: E402
from test_mac_list import RUN, MacListCase, job, stamp  # noqa: E402

ROOT = Path(__file__).resolve().parents[3]
RUNNER_ENV = {"GITHUB_ACTIONS": "true"}


def load_module(name, path):
    """Loads a script file at `path` under module `name`."""
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def make_probe(root, folder_name, body):
    """Writes a probe script under `root/Scripts/agents/probes/<folder_name>/run.py` and returns its relative path."""
    rel = f"Scripts/agents/probes/{folder_name}/run.py"
    target = Path(root) / rel
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(body, encoding="utf-8")
    return rel


class RequestTests(unittest.TestCase):
    """How run-on-runner.py and runner_program.py parse and refuse program requests."""

    def setUp(self):
        self.runner = load_module("run_on_runner", ROOT / "Scripts/agents/run-on-runner.py")
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name) / "request.json"

    def read(self, request):
        """The runner's reading of `request`."""
        self.path.write_text(json.dumps(request), encoding="utf-8")
        return self.runner.read_request(self.path)

    def test_valid_program_request_is_accepted_and_not_dealt(self):
        for program in ("Scripts/agents/probes/app-sizes/run.py", "Scripts/agents/probes/with space/run.py"):
            request = self.read({"program": program})
            self.assertEqual(runner_program.program_of(request), program)
            self.assertEqual(self.runner.sliced(request, 2, 3), request)

    def test_program_beside_any_other_key_is_refused(self):
        for extra in ({"classes": ["ConfigSyncTests"]}, {"areas": ["all"]}, {"full": True}, {"no_warnings": True}):
            with self.assertRaisesRegex(ValueError, "cannot have", msg=extra):
                self.read({"program": "Scripts/agents/probes/app-sizes/run.py", **extra})

    def test_bad_program_paths_are_refused(self):
        bad = (
            ("Scripts/agents/run-on-runner.py", "under Scripts/agents/probes/"),
            ("/Scripts/agents/probes/app-sizes/run.py", "under Scripts/agents/probes/"),
            ("Scripts/agents/probes/../runner_mac_ui.py", r"\.\."),
            ("Scripts/agents/probes/a/../b/run.py", r"\.\."),
            ("../Scripts/agents/probes/a/run.py", r"\.\."),
            ("Scripts/agents/probes/run.py", "Scripts/agents/probes/NAME/run.py"),
            ("Scripts/agents/probes/app-sizes/other.py", "Scripts/agents/probes/NAME/run.py"),
            ("Scripts/agents/probes/a/b/run.py", "Scripts/agents/probes/NAME/run.py"),
            ("Scripts/agents/probes/./run.py", "Scripts/agents/probes/NAME/run.py"),
            ("Scripts/agents/probes//run.py", "Scripts/agents/probes/NAME/run.py"),
            ("", "must be a path"),
            (123, "must be a path"),
        )
        for path, pattern in bad:
            with self.subTest(path=path), self.assertRaisesRegex(ValueError, pattern):
                self.read({"program": path})


class ParseChecksTests(unittest.TestCase):
    """Reading the closing `Checks: N, failed: F` line."""

    def test_reads_valid_counts_also_with_text_after_or_twice(self):
        self.assertEqual(runner_program.parse_checks("log line\nChecks: 2, failed: 0\n"), (2, 0))
        self.assertEqual(runner_program.parse_checks("Checks: 4, failed: 1\nafterwards\nmore\n"), (4, 1))
        self.assertEqual(runner_program.parse_checks("Checks: 3, failed: 0 (extra note)\n"), (3, 0))
        self.assertEqual(runner_program.parse_checks("Checks: 1, failed: 1\nChecks: 5, failed: 2\n"), (5, 2))

    def test_missing_or_malformed_last_checks_line_returns_none(self):
        for text in ("", "hello\n", "  Checks: 2, failed: 0\n", "not Checks: 2, failed: 0\n",
                     "Checks: 2, failed: 0\nChecks: broken\n", "Checks: 2, failed: 0abc\n"):
            with self.subTest(text=text):
                self.assertIsNone(runner_program.parse_checks(text))


class ExecutionTests(unittest.TestCase):
    """Running real small Python programs without network or builds."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name) / "repo"
        self.out = Path(folder.name) / "out"
        self.root.mkdir()

    def run_program(self, program, limit_minutes=0.5, *, root=None, out=None, env=RUNNER_ENV, grace=0.2):
        """Runs runner_program.run capturing stdout; returns (status, printed)."""
        printed = io.StringIO()
        with contextlib.redirect_stdout(printed):
            status = runner_program.run(program, out or self.out, limit_minutes,
                                        root=root or self.root, environment=env, grace=grace)
        return status, printed.getvalue()

    def test_off_a_runner_nothing_runs(self):
        marker = self.out / "ran"
        program = make_probe(self.root, "guard", f"from pathlib import Path\nPath({str(marker)!r}).write_text('x')\n")
        status, printed = self.run_program(program, env={})
        self.assertEqual(status, 1)
        self.assertIn("GitHub", printed)
        self.assertFalse(marker.exists())

    def test_passing_program_writes_log_summary_and_passes_list_reader(self):
        program = make_probe(self.root, "ok", "import sys\nprint('hello', sys.argv[1], sys.argv[2])\nprint('Checks: 2, failed: 0')\nprint('after')\n")
        status, printed = self.run_program(program, limit_minutes=12)
        self.assertEqual(status, 0, printed)
        log = (self.out / "run.log").read_text(encoding="utf-8")
        summary_txt = (self.out / "run-summary.txt").read_text(encoding="utf-8")
        summary_md = (self.out / "summary.md").read_text(encoding="utf-8")
        self.assertIn(f"hello {self.out} 12", log)
        verdict, executed, _, _, _ = test_results.summarize(summary_txt)
        self.assertEqual(verdict, "PASSED")
        self.assertTrue(executed.startswith("Executed 2 tests, with 0 tests skipped and 0 failures"), executed)
        part = shared_list.read_part({"name": "ok", "kind": "mac-tests", "request": {"program": program}})
        self.assertTrue(runner_list.ran_a_test(part, self.out))
        self.assertIn("- Verdict: PASSED", summary_md)

    def test_failing_counts_and_nonzero_with_zero_failures_both_fail(self):
        failed = make_probe(self.root, "fail", "print('Checks: 3, failed: 1')\n")
        status, _ = self.run_program(failed)
        self.assertEqual(status, 1)
        summary = (self.out / "run-summary.txt").read_text(encoding="utf-8")
        self.assertEqual(test_results.summarize(summary)[0], "FAILED")
        self.assertIn("Executed 3 tests, with 0 tests skipped and 1 failures", summary)

        nonzero = make_probe(self.root, "nonzero", "import sys\nprint('Checks: 2, failed: 0')\nsys.exit(3)\n")
        out2 = self.out.with_name("out2")
        status, _ = self.run_program(nonzero, out=out2)
        self.assertEqual(status, 1)
        summary2 = (out2 / "run-summary.txt").read_text(encoding="utf-8")
        self.assertEqual(test_results.summarize(summary2)[0], "FAILED")
        self.assertIn("status 3", summary2)

    def test_missing_counts_and_silent_program_fail_with_reason(self):
        for name, body in (("silent", ""), ("nocounts", "print('only text')\n")):
            out = self.out.with_name(f"out-{name}")
            program = make_probe(self.root, name, body)
            status, _ = self.run_program(program, out=out)
            self.assertEqual(status, 1)
            summary = (out / "run-summary.txt").read_text(encoding="utf-8")
            self.assertEqual(test_results.summarize(summary)[0], "FAILED")
            self.assertIn("no Checks:", summary)

    def test_timeout_ends_program_and_its_child_and_keeps_log(self):
        body = (
            "import pathlib, signal, subprocess, sys, time\n"
            "signal.signal(signal.SIGTERM, signal.SIG_IGN)\n"
            "child = subprocess.Popen([sys.executable, '-I', '-B', '-c', "
            "'import signal, time; signal.signal(signal.SIGTERM, signal.SIG_IGN); time.sleep(60)'])\n"
            "pathlib.Path(sys.argv[1]).joinpath('child.pid').write_text(str(child.pid))\n"
            "print('partial output before timeout', flush=True)\n"
            "time.sleep(60)\n"
        )
        program = make_probe(self.root, "slow", body)
        # On a busy Mac a program needs longer than a second to begin. Its limit grows until it has said its line.
        for limit_minutes in (0.015, 0.1, 0.5):
            status, _ = self.run_program(program, limit_minutes=limit_minutes, grace=0.1)
            self.assertEqual(status, 1)
            log = (self.out / "run.log").read_text(encoding="utf-8")
            if "partial output before timeout" in log:
                break
        self.assertIn("partial output before timeout", log)
        self.assertIn("stopped after", (self.out / "run-summary.txt").read_text(encoding="utf-8"))
        pid = int((self.out / "child.pid").read_text(encoding="utf-8"))
        until = time.monotonic() + 5.0
        alive = True
        while time.monotonic() < until:
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                alive = False
                break
            time.sleep(0.02)
        self.assertFalse(alive, f"child process {pid} survived timeout")

    def test_path_with_space_in_root_program_and_out(self):
        spaced_root = self.root.with_name("repo with space")
        spaced_out = self.out.with_name("out with space")
        body = (
            "import os, sys\n"
            "print('CWD=' + os.getcwd())\n"
            "print('OUT=' + sys.argv[1])\n"
            "print('MIN=' + sys.argv[2])\n"
            "print('Checks: 1, failed: 0')\n"
        )
        program = make_probe(spaced_root, "with space", body)
        status, printed = self.run_program(program, limit_minutes=7, root=spaced_root, out=spaced_out)
        self.assertEqual(status, 0, printed)
        log = (spaced_out / "run.log").read_text(encoding="utf-8")
        self.assertIn(f"CWD={spaced_root.resolve()}", log)
        self.assertIn(f"OUT={spaced_out}", log)
        self.assertIn("MIN=7", log)

    def test_run_on_runner_main_dispatches_program_and_refuses_off_runner(self):
        runner = load_module("run_on_runner_exec", ROOT / "Scripts/agents/run-on-runner.py")
        program = make_probe(self.root, "dispatch", "print('ran ok')\nprint('Checks: 1, failed: 0')\n")
        req = self.root / "req.json"
        req.write_text(json.dumps({"program": program}), encoding="utf-8")
        with mock.patch.object(runner, "ROOT", self.root):
            with mock.patch.dict(os.environ, {}, clear=True):
                buf = io.StringIO()
                with contextlib.redirect_stdout(buf):
                    status = runner.main(["--request", str(req), "--out", str(self.out), "--limit-minutes", "5"])
                self.assertEqual(status, 1)
                self.assertIn("GitHub", buf.getvalue())
            with mock.patch.dict(os.environ, RUNNER_ENV, clear=True):
                buf = io.StringIO()
                with contextlib.redirect_stdout(buf):
                    status = runner.main(["--request", str(req), "--out", str(self.out), "--limit-minutes", "5"])
                self.assertEqual(status, 0, buf.getvalue())
                self.assertIn("ran ok", (self.out / "run.log").read_text(encoding="utf-8"))


class ListCheckTests(MacListCase):
    """check_list, add_parts, and relist refuse invalid or missing programs and accept valid ones."""

    def setUp(self):
        super().setUp()
        self.program = "Scripts/agents/probes/with space/run.py"
        self.with_probe = self.commit(self.program, "print('Checks: 1, failed: 0')\n")

    def part(self, name="probe", kind="mac-tests", request=None, version=None):
        """Builds a list entry for testing."""
        entry = {"name": name, "kind": kind, "request": {"program": self.program} if request is None else request}
        if version is not None:
            entry["version"] = version
        return entry

    def test_check_list_accepts_present_program_and_refuses_missing_or_bad_ones(self):
        github_run.check_list(self.repo, self.with_probe, {"list": [self.part()]})
        github_run.check_list(self.repo, self.head, {"list": [self.part(version=self.with_probe)]})
        with self.assertRaisesRegex(github_run.RemoteFailure, r"probe: .*has no program"):
            github_run.check_list(self.repo, self.head, {"list": [self.part()]})
        with self.assertRaisesRegex(github_run.RemoteFailure, r"probe: .*has no program"):
            github_run.check_list(self.repo, self.with_probe, {"list": [self.part(version=self.head)]})
        for bad, pattern in (
            (self.part(kind="iphone-tests"), r"probe: .*mac-tests"),
            (self.part(kind="voiceover"), r"probe: .*mac-tests"),
            (self.part(kind="practice"), r"probe: .*mac-tests"),
            (self.part(kind="speed"), r"probe: .*takes no request"),
            (self.part(request={"program": self.program, "classes": ["Foo"]}), r"probe: .*cannot have"),
            (self.part(request={"program": "Scripts/agents/run-on-runner.py"}), r"probe: .*Scripts/agents/probes/"),
            (self.part(request={"program": "Scripts/agents/probes/../run.py"}), r"probe: .*\.\."),
            (self.part(request={"program": "Scripts/agents/probes/run.py"}), r"probe: .*NAME/run\.py"),
        ):
            with self.subTest(bad=bad), self.assertRaisesRegex(ValueError, pattern):
                github_run.check_list(self.repo, self.with_probe, {"list": [bad]})

    def test_add_and_relist_refuse_missing_or_bad_program_and_accept_valid_one(self):
        self.results.mkdir()
        initial = {"list_jobs": 2, "list": [{"name": "a", "kind": "practice", "request": {"seconds": 1}},
                                            {"name": "b", "kind": "speed"}]}
        key = github_run.request_key(self.repo, self.head, initial)
        github_run.write_list(self.results, key)
        with self.assertRaisesRegex(github_run.RemoteFailure, r"missing-p: .*has no program"):
            github_run.add_parts(self.repo, self.results, [self.part(name="missing-p")])
        with self.assertRaisesRegex(ValueError, r"bad-p: .*mac-tests"):
            github_run.add_parts(self.repo, self.results, [self.part(name="bad-p", kind="iphone-tests")])
        self.assertIs(github_run.add_parts(self.repo, self.results, [self.part(name="good-p")], version=self.with_probe), False)

        # Also verify relist enforces the same checks on new program parts.
        first = github_run.commit_with_request(self.repo, self.head, initial, "Test build: list")
        self.git("push", "-q", str(self.remote), f"{first}:refs/heads/TestBuild")
        github_run.write_record(self.results / github_run.PENDING_FILE,
                                {**key, **RUN, "commit": first, "request": initial})
        marks = [{"name": "mark-claim-a.1.1.1.1", "created_at": stamp(0)}]
        self.patch_github(active_runs=lambda: [{"databaseId": 7001}], run_can_end=lambda cwd, commit: True,
                          jobs_of=lambda run: [job(1), job(2)], artifacts_of=lambda run: marks,
                          WALL_TIME=lambda: shared_list.seconds_of(stamp(10)))
        with self.assertRaisesRegex(github_run.RemoteFailure, r"missing-r: .*has no program"):
            github_run.relist(self.repo, self.results, ["b", self.part(name="missing-r")])
        with self.assertRaisesRegex(ValueError, r"bad-r: .*cannot have"):
            github_run.relist(self.repo, self.results, ["b", self.part(name="bad-r", request={"program": self.program, "full": True})])
        outcome = github_run.relist(self.repo, self.results, ["b", self.part(name="good-r", version=self.with_probe)])
        self.assertEqual([entry["name"] for entry in outcome.plan], ["b", "good-r"])


class TerminalCommandsProbeTests(unittest.TestCase):
    """Scripts/agents/probes/tmouth-app/run.py removes books and ends TextMouth, so it never begins on anyone's own Mac."""

    def setUp(self):
        self.probe = load_module("tmouth_app_probe", ROOT / "Scripts/agents/probes/tmouth-app/run.py")

    def at_terminal(self, script, when, then, seconds=30):
        """What comes of a shell `script` in the place of the command, at the probe's terminal, where it may take `seconds`."""
        with tempfile.TemporaryDirectory() as folder:
            command = Path(folder) / "tmouth"
            command.write_text(f"#!/bin/sh\n{script}\n", encoding="utf-8")
            command.chmod(0o755)
            with contextlib.redirect_stdout(io.StringIO()), mock.patch.object(self.probe, "COMMAND_SECONDS", seconds):
                return self.probe.Probe(None, command, Path(folder)).at_terminal(when, then, "import")

    def test_types_an_answer_once_the_question_is_there(self):
        answer = self.at_terminal('printf "Type k, or Return to skip it. "; read line; echo "typed $line"; exit 3', "skip it. ", "k\n")
        self.assertEqual(answer.status, 3)
        self.assertEqual(answer.said, "Type k, or Return to skip it. k\ntyped k\n")

    def test_control_c_reaches_the_command(self):
        answer = self.at_terminal('trap "echo; echo caught; exit 130" INT; echo "Book 3 of 4,000: a text"; while :; do sleep 0.1; done',
                                  self.probe.COUNTS, self.probe.CONTROL_C)
        self.assertEqual(answer.status, 130)
        self.assertIn("caught", answer.said)

    def test_a_function_gets_the_process_and_a_command_that_hangs_has_no_status(self):
        answer = self.at_terminal("echo ready; exec sleep 60", "ready", subprocess.Popen.kill)
        self.assertEqual(answer.status, -signal.SIGKILL)
        answer = self.at_terminal("echo ready; exec sleep 60", "nothing", "", seconds=1)
        self.assertEqual((answer.status, answer.said), (None, "ready\n"))

    def test_part_of_an_archive_needs_a_row_and_a_package_for_each_book(self):
        def part(rows, packages):
            """What the probe says of a library with the texts of these numbers in its list and, as packages, on the disk."""
            with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
                probe = self.probe.Probe(None, None, Path(folder))
                names = {number: f"Staves_{number:04}-Unknown-1767312000-{number}.tmb" for number in rows + packages}
                for number in packages:
                    (probe.data / "Library" / names[number]).mkdir(parents=True)
                books = [{"title": f"Staves {number:04}", "id": str(number), "tmbDirectoryName": names[number]} for number in rows]
                probe.data.mkdir(exist_ok=True)
                (probe.data / "library.json").write_text(json.dumps({"books": books}), encoding="utf-8")
                return probe.part_of("Staves")
        self.assertEqual(part([1, 2], [1, 2]), {"1", "2"})
        for rows, packages in (([], []), ([1], [1, 2]), ([1, 2], [1]), ([1, 1], [1])):
            with self.subTest(rows=rows, packages=packages):
                self.assertIsNone(part(rows, packages))

    def test_refuses_off_a_runner_and_in_anyone_elses_home(self):
        with tempfile.TemporaryDirectory() as folder:
            for environment, home in (({}, "runner"), (RUNNER_ENV, "reader"), ({}, "reader")):
                err = io.StringIO()
                with self.subTest(environment=environment, home=home), contextlib.redirect_stderr(err):
                    status = self.probe.run(folder, 30, environment=environment, home=Path(folder) / home,
                                            run_command=lambda *a, **k: self.fail("should not run"))
                self.assertEqual(status, 1)
                self.assertIn("GitHub", err.getvalue())

    def test_a_build_that_fails_is_one_failed_check(self):
        out = io.StringIO()
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(out):
            status = self.probe.run(folder, 30, environment=RUNNER_ENV, home=Path(folder) / "runner",
                                    run_command=lambda command, **_: subprocess.CompletedProcess(command, 65, stdout="error: no\n"))
        self.assertEqual((status, runner_program.parse_checks(out.getvalue())), (1, (1, 1)))
        self.assertIn("error: no", out.getvalue())


class OlderMacProbeTests(unittest.TestCase):
    """Scripts/agents/probes/older-mac/run.py uses the real app on GitHub's oldest macOS, and never on anyone's own Mac (Q108)."""

    # Stands in for the command: its help ends as the real one's, it knows three formats, and the lines in the middle can spoil one.
    COMMAND = """#!/bin/sh
case "$1 $2" in "convert -h") printf "%%s\\n" "tmouth convert FILE" "txt, md, epub" "- [--from txt|md|html]" "--to, --out"; exit ;; esac
%s
case "$1" in convert) cp "$2" "$6" ;; read) cat "$2" ;; esac
"""

    def setUp(self):
        self.probe = load_module("older_mac_probe", ROOT / "Scripts/agents/probes/older-mac/run.py")

    def converted(self, spoiled=""):
        """What the cases of the command print, and how many were checked and failed, when the command does `spoiled` first."""
        out = io.StringIO()
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(out):
            command = Path(folder) / "tmouth"
            command.write_text(self.COMMAND % spoiled, encoding="utf-8")
            command.chmod(0o755)
            probe = self.probe.Probe(None, command, Path(folder))
            probe.run_command(Path(folder))
        return out.getvalue(), probe.checks, probe.failed

    def test_refuses_off_a_runner_and_in_anyone_elses_home(self):
        with tempfile.TemporaryDirectory() as folder:
            for environment, home in (({}, "runner"), (RUNNER_ENV, "reader")):
                err = io.StringIO()
                with self.subTest(environment=environment, home=home), contextlib.redirect_stderr(err):
                    status = self.probe.run(folder, 30, Path(folder), environment=environment, home=Path(folder) / home,
                                            run_command=lambda *a, **k: self.fail("should not run"))
                self.assertEqual(status, 1)
                self.assertIn("GitHub", err.getvalue())

    def test_an_app_that_is_not_there_is_one_failed_check(self):
        out = io.StringIO()
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(out):
            status = self.probe.run(folder, 30, Path(folder) / "TextMouth.app", environment=RUNNER_ENV, home=Path(folder) / "runner",
                                    run_command=lambda command, **_: subprocess.CompletedProcess(command, 0, stdout="15.7"))
        self.assertEqual((status, runner_program.parse_checks(out.getvalue())), (1, (1, 1)))

    def test_an_app_that_cannot_be_opened_is_a_failure_that_keeps_the_logs(self):
        def refuses(probe, folder, epub):
            (probe.data / "Logs").mkdir(parents=True)
            (probe.data / "Logs/app.log").write_text("the last words", encoding="utf-8")
            raise subprocess.CalledProcessError(1, ["open"])

        out = io.StringIO()
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(out):
            folder = Path(folder)
            program = folder / "TextMouth.app/Contents/MacOS/TextMouth"
            program.parent.mkdir(parents=True)
            program.touch()
            with mock.patch.object(self.probe.Probe, "run_command", lambda *_: None), \
                 mock.patch.object(self.probe.Probe, "run_app", refuses):
                status = self.probe.run(folder, 30, folder / "TextMouth.app", environment=RUNNER_ENV, home=folder / "runner",
                                        run_command=lambda command, **_: subprocess.CompletedProcess(command, 0, stdout="15.7"))
            kept = (folder / "app-logs/app.log").read_text(encoding="utf-8")
        self.assertEqual((status, runner_program.parse_checks(out.getvalue()), kept), (1, (1, 1), "the last words"))

    def test_every_format_the_command_names_is_written_and_read_back(self):
        said, checks, failed = self.converted()
        self.assertEqual((checks, failed), (8, 0), said)
        for form in ("txt", "md", "epub"):
            self.assertIn(f"ok: the {form} is read back", said)

    def test_an_empty_file_an_error_and_lost_words_are_failures(self):
        for spoiled, what in (
            ('case "$4" in epub) : > "$6"; exit ;; esac', "the book is converted to epub"),
            ('case "$4" in epub) exit 1 ;; esac', "the book is converted to epub"),
            ('case "$2" in *.epub) echo "nothing"; exit ;; esac', "the epub is read back"),
        ):
            said, _, failed = self.converted(spoiled)
            with self.subTest(spoiled=spoiled):
                self.assertEqual(failed, 1, said)
                self.assertIn(f"FAILED: {what}", said)


class AppIntentsProbeTests(unittest.TestCase):
    """Scripts/agents/probes/app-intents/run.py builds the iPhone app signed to run locally, runs one test of the actions,
    and says whether the system still refused (FR128)."""

    LISTING = json.dumps({"devices": {"iOS-27-2": [
        {"name": "iPad Air", "isAvailable": True}, {"name": "iPhone 16", "isAvailable": True},
        {"name": "iPhone 17", "isAvailable": True}, {"name": "iPhone 18 Pro Max", "isAvailable": False},
    ]}}).encode()

    def setUp(self):
        self.probe = load_module("app_intents_probe", ROOT / "Scripts/agents/probes/app-intents/run.py")

    def run_probe(self, status, said, listing=LISTING):
        """Runs the probe on a runner whose xcodebuild ends with `status` and says `said`. Returns its status, its output,
        and the commands it ran."""
        ran = []

        def fake(command, **options):
            ran.append(command)
            if command[:2] == ["xcrun", "simctl"]:
                return subprocess.CompletedProcess(command, 0, stdout=listing)
            return subprocess.CompletedProcess(command, status, stdout=said.encode())

        with tempfile.TemporaryDirectory() as folder:
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                result = self.probe.run(folder, 60, environment=RUNNER_ENV, run_command=fake)
        return result, out.getvalue(), ran

    def test_refuses_off_a_runner(self):
        with tempfile.TemporaryDirectory() as folder:
            err = io.StringIO()
            with contextlib.redirect_stderr(err):
                status = self.probe.run(folder, 30, environment={}, run_command=lambda *a, **k: self.fail("should not run"))
        self.assertEqual(status, 1)
        self.assertIn("GitHub", err.getvalue())

    def test_the_build_is_signed_to_run_locally_in_an_iphone_17(self):
        status, output, ran = self.run_probe(0, "** TEST SUCCEEDED **\n")
        command = ran[-1]
        self.assertEqual((status, runner_program.parse_checks(output)), (0, (1, 0)))
        self.assertIn("platform=iOS Simulator,name=iPhone 17", command)
        self.assertIn("CODE_SIGN_IDENTITY=-", command)
        self.assertIn("CODE_SIGN_STYLE=Manual", command)
        self.assertNotIn("CODE_SIGNING_ALLOWED=NO", command)
        self.assertIn("-only-testing:TextMouthiOSUITests/AppActionsUITests/testWhereAmIAnswersForTheOpenBook", command)
        self.assertIn("signing to run locally is enough.", output)
        self.assertEqual(command[command.index("-test-iterations") + 1], "10")
        self.assertIn("-retry-tests-on-failure", command)

    def test_a_pass_at_a_later_try_says_that_the_system_needed_time(self):
        tries = ("Test Case '-[T testWhereAmI]' failed (42.4 seconds).\n" * 3 + "Test Case '-[T testWhereAmI]' passed (40.0 seconds).\n"
                 + 'error: "com.textmouth.TextMouth.iOS is not present"\n** TEST SUCCEEDED **\n')
        status, output, _ = self.run_probe(0, tries)
        self.assertEqual((status, runner_program.parse_checks(output)), (0, (1, 0)))
        self.assertIn("ran the action at try 4", output)

    def test_an_app_the_system_never_comes_to_know_is_told_from_the_refusal(self):
        tries = "Test Case '-[T testWhereAmI]' failed (42.4 seconds).\n" * 10 + 'error: "com.textmouth.TextMouth.iOS is not present"\n'
        status, output, _ = self.run_probe(65, tries)
        self.assertEqual((status, runner_program.parse_checks(output)), (1, (1, 1)))
        self.assertIn("gets past the refusal, but in 10 tries", output)

    def test_the_systems_refusal_is_told_from_another_failure(self):
        refused = 'error: caught error: "Unable to run internal tests on a Customer build"\n** TEST FAILED **\n'
        status, output, _ = self.run_probe(65, refused)
        self.assertEqual((status, runner_program.parse_checks(output)), (1, (1, 1)))
        self.assertIn("signing to run locally is not enough", output)
        status, output, _ = self.run_probe(65, "error: no such module\n")
        self.assertEqual((status, runner_program.parse_checks(output)), (1, (1, 1)))
        self.assertIn("ANSWER: none.", output)

    def test_without_an_iphone_simulator_it_fails_and_says_so(self):
        status, output, ran = self.run_probe(0, "", listing=json.dumps({"devices": {}}).encode())
        self.assertEqual((status, runner_program.parse_checks(output), len(ran)), (1, (1, 1), 1))
        self.assertIn("No iPhone simulator", output)


class AppSizesProbeTests(unittest.TestCase):
    """Scripts/agents/probes/app-sizes/run.py runs its steps and reports Checks: 2, failed: F."""

    def setUp(self):
        self.probe = load_module("app_sizes_probe", ROOT / "Scripts/agents/probes/app-sizes/run.py")

    def test_refuses_off_a_runner(self):
        with tempfile.TemporaryDirectory() as folder:
            err = io.StringIO()
            with contextlib.redirect_stderr(err):
                status = self.probe.run(folder, 30, environment={}, run_command=lambda *a, **k: self.fail("should not run"))
        self.assertEqual(status, 1)
        self.assertIn("GitHub", err.getvalue())

    def test_passing_and_failing_runs_report_two_checks(self):
        # Two commands for the iPhone and three for the Mac; an app's first failure ends its own. The third run has
        # actions on the iPhone that the system can't run.
        for statuses, expected_status, expected_failed in (([0, 0, 0, 0, 0], 0, 0), ([1, 0, 0, 0], 1, 1),
                                                           ([0, 1, 0, 0, 0], 1, 1), ([0, 0, 1], 1, 1)):
            ran, answers = [], list(statuses)

            def fake(command, **options):
                ran.append(command)
                return subprocess.CompletedProcess(command, answers.pop(0), stdout=b"size output\n")

            with tempfile.TemporaryDirectory() as folder:
                out = io.StringIO()
                with contextlib.redirect_stdout(out):
                    status = self.probe.run(folder, 30, environment=RUNNER_ENV, run_command=fake, build=folder)
            self.assertEqual(status, expected_status)
            self.assertEqual(runner_program.parse_checks(out.getvalue()), (2, expected_failed))
            self.assertIn("== iPhone app:", out.getvalue())
            self.assertIn("== Mac app:", out.getvalue())
            self.assertEqual(len(ran), len(statuses))

    def test_the_full_probe_builds_both_apps_with_the_full_profile(self):
        full, ran = load_module("app_sizes_full_probe", ROOT / "Scripts/agents/probes/app-sizes-full/run.py").app_sizes, []

        def fake(command, **options):
            ran.append(" ".join(command))
            return subprocess.CompletedProcess(command, 0, stdout=b"")

        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            full.run(folder, 30, profile="full", environment=RUNNER_ENV, run_command=fake, build=folder)
        self.assertEqual([command for command in ran if "light" in command], [])
        self.assertEqual(sum("full" in command for command in ran), 3)
        self.assertEqual([command.split()[-1] for command in ran if "app_actions.py" in command], [full.IPHONE_APP, full.MAC_APP])

    def test_brings_each_apps_linker_map_back(self):
        with tempfile.TemporaryDirectory() as folder:
            build, out = Path(folder) / "build", Path(folder) / "out"
            for place in ("ios/Release-iphoneos/TextMouthiOS", "mac/Release/TextMouth"):
                found = build / f"{place}-LinkMap-normal-arm64.txt"
                found.parent.mkdir(parents=True)
                found.write_text(place, encoding="utf-8")
            with contextlib.redirect_stdout(io.StringIO()):
                status = self.probe.run(out, 30, environment=RUNNER_ENV, build=build,
                                        run_command=lambda command, **options: subprocess.CompletedProcess(command, 0, stdout=b""))
            kept = {path.name: gzip.decompress(path.read_bytes()).decode() for path in out.iterdir()}
        self.assertEqual(status, 0)
        self.assertEqual(kept, {"iphone-TextMouthiOS-LinkMap-normal-arm64.txt.gz": "ios/Release-iphoneos/TextMouthiOS",
                                "mac-TextMouth-LinkMap-normal-arm64.txt.gz": "mac/Release/TextMouth"})

    def test_timeout_counts_as_failure_with_partial_output(self):
        calls = 0

        def fake(command, **options):
            nonlocal calls
            calls += 1
            if calls == 1:
                raise subprocess.TimeoutExpired(command, 60, output=b"partial iphone\n")
            return subprocess.CompletedProcess(command, 0, stdout=b"mac ok\n")

        with tempfile.TemporaryDirectory() as folder:
            out = io.StringIO()
            with contextlib.redirect_stdout(out):
                status = self.probe.run(folder, 30, environment=RUNNER_ENV, run_command=fake, build=folder)
        self.assertEqual(status, 1)
        self.assertIn("status 124", out.getvalue())
        self.assertIn("partial iphone", out.getvalue())
        self.assertEqual(runner_program.parse_checks(out.getvalue()), (2, 1))


if __name__ == "__main__":
    unittest.main()
