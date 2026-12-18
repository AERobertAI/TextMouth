"""Tests of wait-for-usage-reset.py and usage-watch-unscoped.py (TL64, TL46).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_usage_watchers.py

Nothing here touches the network, the real claude-usage-left script, or real wall-clock sleep:
readings are injected directly or served by a temporary fake script, and sleep is recorded
without waiting. A watcher that reads or pauses past the readings its test gave it raises
WatcherStillWaiting, so a watcher that never exits fails its test instead of hanging the suite.
"""
import contextlib
import importlib.util
import io
import json
import sys
import tempfile
import types
import unittest
from pathlib import Path
from unittest import mock

# The Scripts/agents folder holds the hyphenated watcher scripts, loaded by path below.
AGENTS = Path(__file__).resolve().parents[1]
# How long the fake usage script lingers after closing its output (see write_fake_usage_script).
FAKE_SCRIPT_LINGER_SECONDS = 0.02


def load_script(module_name, filename):
    """Load a hyphenated Python script from Scripts/agents by path."""
    spec = importlib.util.spec_from_file_location(module_name, AGENTS / filename)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


wait_for_reset = load_script("wait_for_usage_reset", "wait-for-usage-reset.py")
usage_watch = load_script("usage_watch_unscoped", "usage-watch-unscoped.py")
# Both watchers, for the tests that hold for each alike.
WATCHERS = (wait_for_reset, usage_watch)

# A window with no figure exactly as claude-usage-left's --json gave it on December 17, 2026 (the 5-hour
# session window, all afternoon): left_pct and resets_at None, and reset_in_human "unknown", not None.
NO_FIGURE_WINDOW = {
    "name": "5-hour session", "used_pct": None, "left_pct": None, "status": "unknown",
    "guidance": "no data reported for this window", "summary": "5-hour session: no usage data reported.",
    "resets_at": None, "reset_in_seconds": None, "reset_in_human": "unknown", "severity": None, "scope": None,
}


def make_window(name, left_pct, reset_in_human=None, model=None, summary=None):
    """Build one usage window dict matching claude-usage-left's JSON schema."""
    used_pct = None if left_pct is None else 100.0 - left_pct
    if summary is None:
        left_label = "unknown" if left_pct is None else f"{left_pct:.0f}% left"
        summary = f"{name}: {left_label}"
    window = {
        "name": name,
        "left_pct": left_pct,
        "used_pct": used_pct,
        "resets_at": None if reset_in_human is None else "2026-12-19T12:00:00Z",
        "reset_in_human": reset_in_human,
        "status": "unknown" if left_pct is None else "ok",
        "summary": summary,
    }
    if model is not None:
        window["scope"] = {"model": model}
    return window


def write_fake_usage_script(folder, payloads):
    """Write a fake claude-usage-left script in `folder` that prints one payload per call.

    After printing, the script closes its output and lingers before it exits, as a real process may
    between its last write and its exit. subprocess.run (given a timeout) then waits for it in a loop
    that calls time.sleep on every call, not now and then (2 of 300 calls on December 17, 2026), so a
    test that recorded the watcher's pauses by patching the time module's own sleep fails every time.
    """
    queue_file = Path(folder) / "payloads.json"
    index_file = Path(folder) / "index.txt"
    queue_file.write_text(json.dumps(payloads), encoding="utf-8")
    index_file.write_text("0", encoding="utf-8")
    script = Path(folder) / "fake_claude_usage.py"
    script.write_text(
        "import json, os, time\n"
        "from pathlib import Path\n"
        f"queue = json.loads(Path({str(queue_file)!r}).read_text(encoding='utf-8'))\n"
        f"idx_path = Path({str(index_file)!r})\n"
        "idx = int(idx_path.read_text(encoding='utf-8'))\n"
        "idx_path.write_text(str(min(idx + 1, len(queue) - 1)), encoding='utf-8')\n"
        "print(json.dumps(queue[idx]), flush=True)\n"
        "os.close(1)\n"
        "os.close(2)\n"
        f"time.sleep({FAKE_SCRIPT_LINGER_SECONDS})\n"
        "os._exit(0)\n",
        encoding="utf-8",
    )
    return script


class WatcherStillWaiting(BaseException):
    """Raised when a watcher reads or pauses past the end of what its test gave it.

    A BaseException, not an Exception: both watchers retry after any Exception (meant for a transient
    network or parse problem), so an Exception here would be retried for ever, and a watcher that never
    exits would hang its test, growing its recorded pauses and output without end, instead of failing it.
    """


def run_watch(watch, readings, **arguments):
    """Run a watcher's watch() over `readings`, each a list of windows or an exception for the read to raise.

    `arguments` go to watch() as they are (minutes, spent_left, threshold). Returns (the exit code, the printed
    output, the pauses in seconds), each pause recorded instead of slept. A read past the last reading raises
    WatcherStillWaiting.
    """
    steps = iter(readings)
    pauses = []

    def read_next():
        """Return the next reading, or raise it when it is an exception."""
        # None marks the end: a reading is always a list of windows or an exception.
        step = next(steps, None)
        if step is None:
            raise WatcherStillWaiting(
                f"the watcher read again after its last reading ({len(readings)} given) without exiting")
        if isinstance(step, Exception):
            raise step
        return step

    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        code = watch(read_windows=read_next, sleep=pauses.append, **arguments)
    return code, out.getvalue(), pauses


def run_main(watcher, argv, payloads):
    """Run a watcher's main() with `argv` against a fake usage script that prints `payloads` in turn.

    Returns (the exit code, the printed output, the pauses in seconds), each pause recorded instead of slept.
    Only the watcher's own name `time` is replaced: subprocess, which runs the fake script, calls time.sleep
    in its own wait loop, and those calls are not the watcher's pauses. The fake script prints its last payload
    again on every later call, so a pause after the last payload raises WatcherStillWaiting.
    """
    pauses = []

    def pause(seconds):
        """Record one pause, and stop a watcher that pauses after its last payload."""
        pauses.append(seconds)
        if len(pauses) >= len(payloads):
            raise WatcherStillWaiting(
                f"the watcher paused after its last payload ({len(payloads)} given) without exiting")

    out = io.StringIO()
    with tempfile.TemporaryDirectory() as folder:
        fake_script = write_fake_usage_script(folder, payloads)
        with mock.patch.object(watcher, "SCRIPT", str(fake_script)), \
                mock.patch.object(watcher, "time", types.SimpleNamespace(sleep=pause)), \
                mock.patch.object(sys, "argv", argv), \
                contextlib.redirect_stdout(out):
            code = watcher.main()
    return code, out.getvalue(), pauses


class FormatWindowTests(unittest.TestCase):
    """Both watchers print a window alike, writing "unknown" for a missing percentage or reset time."""

    # Each case: (the window, the line format_window prints for it).
    CASES = [
        (make_window("5-hour session", 75.0, "2h 10m"), "  5-hour session: 75% LEFT, resets in 2h 10m"),
        (make_window("5-hour session", 0.0, "45m"), "  5-hour session: 0% LEFT, resets in 45m"),
        (make_window("5-hour session", None, None), "  5-hour session: unknown, resets in unknown"),
        (make_window("Weekly (all models)", 80.0, None), "  Weekly (all models): 80% LEFT, resets in unknown"),
        (make_window("5-hour session", None, "1h 5m"), "  5-hour session: unknown, resets in 1h 5m"),
        (NO_FIGURE_WINDOW, "  5-hour session: unknown, resets in unknown"),
    ]

    def test_each_watcher_prints_unknown_for_a_missing_percentage_or_reset_time(self):
        """None, or the real script's "unknown", prints as unknown; a figure prints whole, 0% included."""
        for watcher in WATCHERS:
            for window, line in self.CASES:
                with self.subTest(watcher=watcher.__name__, line=line):
                    self.assertEqual(watcher.format_window(window), line)

    def test_each_watcher_summarises_a_window_by_its_summary_or_else_by_its_reading(self):
        """The usage script's own sentence when it gave one; the window's formatted reading when not."""
        with_summary = make_window("Weekly (all models)", 0.0, "3m", summary="Weekly (all models): 0% left.")
        without_summary = {key: value for key, value in with_summary.items() if key != "summary"}
        for watcher in WATCHERS:
            with self.subTest(watcher=watcher.__name__):
                self.assertEqual(watcher.window_summary(with_summary), "Weekly (all models): 0% left.")
                self.assertEqual(watcher.window_summary(without_summary), "Weekly (all models): 0% LEFT, resets in 3m")
                self.assertEqual(watcher.window_summary({**with_summary, "summary": ""}),
                                 "Weekly (all models): 0% LEFT, resets in 3m")


class WaitForUsageResetTests(unittest.TestCase):
    """wait-for-usage-reset.py treats None left_pct as unknown and exits 0 cleanly on reset."""

    def test_none_window_is_neither_spent_nor_reset_and_reset_beside_none_exits_zero(self):
        readings = [
            # Both unknown: neither spent nor reset; keep waiting.
            [make_window("5-hour session", None, None), make_window("Weekly (all models)", None, None)],
            # 5-hour jumps to 100% without ever being spent (must not exit); Weekly is now spent.
            [make_window("5-hour session", 100.0, "5h 0m"), make_window("Weekly (all models)", 0.0, "3m")],
            # Weekly momentarily reports None while resetting: stays spent, does not exit yet.
            [make_window("5-hour session", 100.0, "4h 55m"), make_window("Weekly (all models)", None, None)],
            # Weekly has reset while 5-hour session reads None/None: exits 0 and prints 'unknown'.
            [make_window("5-hour session", None, None), make_window("Weekly (all models)", 100.0, "6d 23h")],
        ]
        code, output, sleeps = run_watch(wait_for_reset.watch, readings, minutes=5.0)
        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [300.0, 300.0, 300.0])
        self.assertIn("[wait-for-usage-reset] spent: Weekly (all models): 0% left", output)
        self.assertIn("USAGE BACK: Weekly (all models): 100% left", output)
        self.assertIn("  5-hour session: unknown, resets in unknown", output)
        self.assertIn("  Weekly (all models): 100% LEFT, resets in 6d 23h", output)
        self.assertNotIn("None", output)

    def test_reset_prints_unknown_when_reset_window_also_lacks_reset_time(self):
        readings = [
            [make_window("Weekly (all models)", 1.0, "1m"), make_window("5-hour session", None, None)],
            [make_window("Weekly (all models)", 95.0, None), make_window("5-hour session", None, None)],
        ]
        code, output, sleeps = run_watch(wait_for_reset.watch, readings, minutes=2.0)
        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [120.0])
        self.assertIn("  Weekly (all models): 95% LEFT, resets in unknown", output)
        self.assertIn("  5-hour session: unknown, resets in unknown", output)
        self.assertNotIn("None", output)

    def test_transient_read_error_sleeps_and_retries(self):
        readings = [
            RuntimeError("temporary outage"),
            [make_window("Weekly (all models)", 0.0, "5m")],
            [make_window("Weekly (all models)", 100.0, "6d 23h")],
        ]
        code, output, sleeps = run_watch(wait_for_reset.watch, readings, minutes=1.0)
        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [60.0, 60.0])
        self.assertIn("[wait-for-usage-reset] transient: temporary outage", output)
        self.assertIn("USAGE BACK: Weekly (all models): 100% left", output)

    def test_main_uses_fake_script_filters_model_scoped_windows_and_enforces_one_minute_floor(self):
        payloads = [
            {
                "windows": [
                    make_window("5-hour session", None, None),
                    make_window("Weekly (all models)", 0.0, "2m"),
                    # Scoped to one model: must be ignored even if it jumps from 0% to 100%.
                    make_window("Weekly (Fable)", 0.0, "1m", model="fable"),
                ]
            },
            {
                "windows": [
                    make_window("5-hour session", None, None),
                    make_window("Weekly (all models)", 20.0, "1m"),
                    make_window("Weekly (Fable)", 100.0, "6d 23h", model="fable"),
                ]
            },
            {
                "windows": [
                    make_window("5-hour session", None, None),
                    make_window("Weekly (all models)", 100.0, "6d 23h"),
                    make_window("Weekly (Fable)", 100.0, "6d 23h", model="fable"),
                ]
            },
        ]
        code, output, sleeps = run_main(wait_for_reset, ["wait-for-usage-reset.py", "0.1"], payloads)
        self.assertEqual(code, 0)
        # 0.1 minutes was clamped up to 1.0 minute (60 seconds), and Fable's reset on poll 2 did not exit.
        self.assertEqual(sleeps, [60.0, 60.0])
        self.assertIn("  5-hour session: unknown, resets in unknown", output)
        self.assertIn("  Weekly (all models): 100% LEFT, resets in 6d 23h", output)
        self.assertNotIn("Weekly (Fable)", output)
        self.assertNotIn("None", output)


class UsageWatchUnscopedTests(unittest.TestCase):
    """usage-watch-unscoped.py skips None windows while waiting and prints them as 'unknown' on alert."""

    def test_none_window_does_not_alert_and_alert_beside_none_prints_unknown(self):
        readings = [
            # All unknown: never triggers an alert; keep waiting.
            [make_window("5-hour session", None, None), make_window("Weekly (all models)", None, None)],
            # One unknown, one above threshold: still keep waiting.
            [make_window("5-hour session", None, None), make_window("Weekly (all models)", 40.0, "3d 2h")],
            # Low window beside a None/None window: alert and exit 0, printing both cleanly.
            [make_window("5-hour session", None, None), make_window("Weekly (all models)", 10.0, "2d 3h")],
        ]
        code, output, sleeps = run_watch(usage_watch.watch, readings, threshold=25.0, minutes=3.0)
        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [180.0, 180.0])
        self.assertIn("USAGE ALERT: Weekly (all models): 10% left", output)
        self.assertIn("  5-hour session: unknown, resets in unknown", output)
        self.assertIn("  Weekly (all models): 10% LEFT, resets in 2d 3h", output)
        self.assertNotIn("None", output)

    def test_alert_prints_unknown_when_low_window_also_lacks_reset_time(self):
        readings = [
            [make_window("5-hour session", None, None), make_window("Weekly (all models)", 0.0, None)],
        ]
        code, output, sleeps = run_watch(usage_watch.watch, readings, threshold=25.0, minutes=3.0)
        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [])
        self.assertIn("  5-hour session: unknown, resets in unknown", output)
        self.assertIn("  Weekly (all models): 0% LEFT, resets in unknown", output)
        self.assertNotIn("None", output)

    def test_transient_read_error_sleeps_and_retries(self):
        readings = [
            RuntimeError("temporary outage"),
            [make_window("5-hour session", None, None), make_window("Weekly (all models)", 15.0, "1d 4h")],
        ]
        code, output, sleeps = run_watch(usage_watch.watch, readings, threshold=25.0, minutes=2.0)
        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [120.0])
        self.assertIn("[usage-watch-unscoped] transient: temporary outage", output)
        self.assertIn("USAGE ALERT: Weekly (all models): 15% left", output)
        self.assertIn("  5-hour session: unknown, resets in unknown", output)

    def test_main_uses_fake_script_and_ignores_model_scoped_windows(self):
        payloads = [
            {
                "windows": [
                    make_window("5-hour session", None, None),
                    make_window("Weekly (all models)", 50.0, "4d 1h"),
                    # Model-scoped window at 0% must not trigger an alert.
                    make_window("Weekly (Fable)", 0.0, "1d 0h", model="fable"),
                ]
            },
            {
                "windows": [
                    make_window("5-hour session", None, None),
                    make_window("Weekly (all models)", 12.0, "3d 20h"),
                    make_window("Weekly (Fable)", 0.0, "1d 0h", model="fable"),
                ]
            },
        ]
        code, output, sleeps = run_main(usage_watch, ["usage-watch-unscoped.py", "20", "4"], payloads)
        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [240.0])
        self.assertIn("USAGE ALERT: Weekly (all models): 12% left", output)
        self.assertIn("  5-hour session: unknown, resets in unknown", output)
        self.assertIn("  Weekly (all models): 12% LEFT, resets in 3d 20h", output)
        self.assertNotIn("Weekly (Fable)", output)
        self.assertNotIn("None", output)


if __name__ == "__main__":
    unittest.main()
