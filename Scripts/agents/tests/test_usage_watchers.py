"""Tests of wait-for-usage-reset.py and usage-watch-unscoped.py (TL64, TL46).

Run with: python3 -I -B -m unittest discover -s Scripts/agents/tests -p test_usage_watchers.py

Nothing here touches the network, the real claude-usage-left script, or real wall-clock sleep:
readings are injected directly or served by a temporary fake script, and sleep is recorded
without waiting.
"""
import contextlib
import importlib.util
import io
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

# The Scripts/agents folder holds the hyphenated watcher scripts, loaded by path below.
AGENTS = Path(__file__).resolve().parents[1]


def load_script(module_name, filename):
    """Load a hyphenated Python script from Scripts/agents by path."""
    spec = importlib.util.spec_from_file_location(module_name, AGENTS / filename)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


wait_for_reset = load_script("wait_for_usage_reset", "wait-for-usage-reset.py")
usage_watch = load_script("usage_watch_unscoped", "usage-watch-unscoped.py")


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
    """Write a fake claude-usage-left script in `folder` that prints one payload per call."""
    queue_file = Path(folder) / "payloads.json"
    index_file = Path(folder) / "index.txt"
    queue_file.write_text(json.dumps(payloads), encoding="utf-8")
    index_file.write_text("0", encoding="utf-8")
    script = Path(folder) / "fake_claude_usage.py"
    script.write_text(
        "import json, sys\n"
        "from pathlib import Path\n"
        f"queue = json.loads(Path({str(queue_file)!r}).read_text(encoding='utf-8'))\n"
        f"idx_path = Path({str(index_file)!r})\n"
        "idx = int(idx_path.read_text(encoding='utf-8'))\n"
        "idx_path.write_text(str(min(idx + 1, len(queue) - 1)), encoding='utf-8')\n"
        "print(json.dumps(queue[idx]))\n",
        encoding="utf-8",
    )
    return script


class WaitForUsageResetTests(unittest.TestCase):
    """wait-for-usage-reset.py treats None left_pct as unknown and exits 0 cleanly on reset."""

    def run_watch(self, readings, minutes=5.0, spent_left=wait_for_reset.SPENT_LEFT):
        """Run watch() over a sequence of readings (or callables/exceptions); return (code, stdout, sleeps)."""
        steps = iter(readings)
        sleeps = []

        def read_next():
            step = next(steps)
            if isinstance(step, Exception):
                raise step
            return step

        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = wait_for_reset.watch(
                minutes=minutes,
                spent_left=spent_left,
                read_windows=read_next,
                sleep=sleeps.append,
            )
        return code, out.getvalue(), sleeps

    def test_format_window_prints_unknown_for_missing_percentage_and_reset_time(self):
        self.assertEqual(
            wait_for_reset.format_window(make_window("5-hour session", 75.0, "2h 10m")),
            "  5-hour session: 75% LEFT, resets in 2h 10m",
        )
        self.assertEqual(
            wait_for_reset.format_window(make_window("5-hour session", 0.0, "45m")),
            "  5-hour session: 0% LEFT, resets in 45m",
        )
        self.assertEqual(
            wait_for_reset.format_window(make_window("5-hour session", None, None)),
            "  5-hour session: unknown, resets in unknown",
        )
        self.assertEqual(
            wait_for_reset.format_window(make_window("Weekly (all models)", 80.0, None)),
            "  Weekly (all models): 80% LEFT, resets in unknown",
        )
        self.assertEqual(
            wait_for_reset.format_window(make_window("5-hour session", None, "1h 5m")),
            "  5-hour session: unknown, resets in 1h 5m",
        )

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
        code, output, sleeps = self.run_watch(readings, minutes=5.0)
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
        code, output, sleeps = self.run_watch(readings, minutes=2.0)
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
        code, output, sleeps = self.run_watch(readings, minutes=1.0)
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
        sleeps = []
        out = io.StringIO()
        with tempfile.TemporaryDirectory() as folder:
            fake_script = write_fake_usage_script(folder, payloads)
            with mock.patch.object(wait_for_reset, "SCRIPT", str(fake_script)), \
                    mock.patch.object(wait_for_reset.time, "sleep", side_effect=sleeps.append), \
                    mock.patch.object(sys, "argv", ["wait-for-usage-reset.py", "0.1"]), \
                    contextlib.redirect_stdout(out):
                code = wait_for_reset.main()
        output = out.getvalue()
        self.assertEqual(code, 0)
        # 0.1 minutes was clamped up to 1.0 minute (60 seconds), and Fable's reset on poll 2 did not exit.
        self.assertEqual(sleeps, [60.0, 60.0])
        self.assertIn("  5-hour session: unknown, resets in unknown", output)
        self.assertIn("  Weekly (all models): 100% LEFT, resets in 6d 23h", output)
        self.assertNotIn("Weekly (Fable)", output)
        self.assertNotIn("None", output)


class UsageWatchUnscopedTests(unittest.TestCase):
    """usage-watch-unscoped.py skips None windows while waiting and prints them as 'unknown' on alert."""

    def run_watch(self, readings, threshold=25.0, minutes=3.0):
        """Run watch() over a sequence of readings (or exceptions); return (code, stdout, sleeps)."""
        steps = iter(readings)
        sleeps = []

        def read_next():
            step = next(steps)
            if isinstance(step, Exception):
                raise step
            return step

        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = usage_watch.watch(
                threshold=threshold,
                minutes=minutes,
                read_windows=read_next,
                sleep=sleeps.append,
            )
        return code, out.getvalue(), sleeps

    def test_format_window_prints_unknown_for_missing_percentage_and_reset_time(self):
        self.assertEqual(
            usage_watch.format_window(make_window("5-hour session", 20.0, "1h 15m")),
            "  5-hour session: 20% LEFT, resets in 1h 15m",
        )
        self.assertEqual(
            usage_watch.format_window(make_window("5-hour session", 0.0, "10m")),
            "  5-hour session: 0% LEFT, resets in 10m",
        )
        self.assertEqual(
            usage_watch.format_window(make_window("5-hour session", None, None)),
            "  5-hour session: unknown, resets in unknown",
        )
        self.assertEqual(
            usage_watch.format_window(make_window("Weekly (all models)", 10.0, None)),
            "  Weekly (all models): 10% LEFT, resets in unknown",
        )

    def test_none_window_does_not_alert_and_alert_beside_none_prints_unknown(self):
        readings = [
            # All unknown: never triggers an alert; keep waiting.
            [make_window("5-hour session", None, None), make_window("Weekly (all models)", None, None)],
            # One unknown, one above threshold: still keep waiting.
            [make_window("5-hour session", None, None), make_window("Weekly (all models)", 40.0, "3d 2h")],
            # Low window beside a None/None window: alert and exit 0, printing both cleanly.
            [make_window("5-hour session", None, None), make_window("Weekly (all models)", 10.0, "2d 3h")],
        ]
        code, output, sleeps = self.run_watch(readings, threshold=25.0, minutes=3.0)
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
        code, output, sleeps = self.run_watch(readings, threshold=25.0, minutes=3.0)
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
        code, output, sleeps = self.run_watch(readings, threshold=25.0, minutes=2.0)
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
        sleeps = []
        out = io.StringIO()
        with tempfile.TemporaryDirectory() as folder:
            fake_script = write_fake_usage_script(folder, payloads)
            with mock.patch.object(usage_watch, "SCRIPT", str(fake_script)), \
                    mock.patch.object(usage_watch.time, "sleep", side_effect=sleeps.append), \
                    mock.patch.object(sys, "argv", ["usage-watch-unscoped.py", "20", "4"]), \
                    contextlib.redirect_stdout(out):
                code = usage_watch.main()
        output = out.getvalue()
        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [240.0])
        self.assertIn("USAGE ALERT: Weekly (all models): 12% left", output)
        self.assertIn("  5-hour session: unknown, resets in unknown", output)
        self.assertIn("  Weekly (all models): 12% LEFT, resets in 3d 20h", output)
        self.assertNotIn("Weekly (Fable)", output)
        self.assertNotIn("None", output)


if __name__ == "__main__":
    unittest.main()
