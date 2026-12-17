#!/usr/bin/env python3
"""Watch the usage windows that Opus work counts against, and exit when one runs low.

The claude-usage-left script's own --watch treats every window alike, and on
October 7, 2026 its "Weekly (Fable)" window (a cap on the Fable model only)
sat at a few percent left, so a stock watch would fire at once although this
session and its agents run on Opus. This watcher reads the script's JSON and
considers only windows that are not scoped to one model: the 5-hour session
and the weekly all-models window.

Usage: usage-watch-unscoped.py <threshold-left-percent> [poll-minutes]
Run it as a background task; its exit re-invokes the orchestrator.
Exits 0, printing an alert, once any counted window has at most that much left.
"""
import json
import subprocess
import sys
import time
from pathlib import Path

# Importing a sibling module must leave no __pycache__ folder in the repository (set before the import below).
sys.dont_write_bytecode = True
# repo_paths.py is beside this script; python3 -I leaves its folder out of sys.path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
import repo_paths  # noqa: E402  (imported by path, after sys.path is set)

# The claude-usage-left skill's script, in the home folder of whoever runs this.
SCRIPT = str(repo_paths.claude_usage_script())


def counted_windows(script=None):
    """Return the windows that are not scoped to a single model."""
    out = subprocess.run(["python3", SCRIPT if script is None else str(script), "--json"],
                         capture_output=True, text=True, timeout=120)
    data = json.loads(out.stdout)
    return [w for w in data["windows"] if not (w.get("scope") or {}).get("model")]


def format_window(window):
    """Format one window's reading, writing 'unknown' for a missing percentage or reset time."""
    # While a window resets or is absent from a plan, left_pct and reset_in_human are None.
    name = window.get("name") or "unknown"
    left = window.get("left_pct")
    left_text = "unknown" if left is None else f"{left:.0f}% LEFT"
    reset = window.get("reset_in_human")
    reset_text = "unknown" if not reset else str(reset)
    return f"  {name}: {left_text}, resets in {reset_text}"


def window_summary(window):
    """Return a window's summary line, falling back to its formatted reading if absent."""
    summary = window.get("summary")
    return summary if summary else format_window(window).strip()


def watch(threshold=25.0, minutes=3.0, read_windows=None, sleep=None):
    """Poll counted windows and exit 0 with an alert once any has at most threshold percent left."""
    read = counted_windows if read_windows is None else read_windows
    pause = time.sleep if sleep is None else sleep
    print(f"[usage-watch-unscoped] alert when a counted window has <= {threshold:.0f}% LEFT; polling every {minutes:g} min", flush=True)
    while True:
        try:
            windows = read()
        except Exception as error:  # a transient network or parse problem: try again later
            print(f"[usage-watch-unscoped] transient: {error}", flush=True)
            pause(minutes * 60)
            continue
        # A window resetting or absent from a plan reports left_pct=None: skip it and keep waiting.
        low = [w for w in windows if w.get("left_pct") is not None and w["left_pct"] <= threshold]
        if low:
            for w in low:
                print(f"USAGE ALERT: {window_summary(w)}", flush=True)
            for w in windows:
                print(format_window(w), flush=True)
            return 0
        pause(minutes * 60)


def main():
    """Parse CLI arguments and watch counted windows until one falls to or below the threshold."""
    threshold = float(sys.argv[1]) if len(sys.argv) > 1 else 25.0
    minutes = float(sys.argv[2]) if len(sys.argv) > 2 else 3.0
    return watch(threshold=threshold, minutes=minutes)


if __name__ == "__main__":
    sys.exit(main())
