#!/usr/bin/env python3
"""Wait until a spent usage window comes back, then exit, re-invoking the orchestrator.

On a night the user lets agents run until the limit runs out (AGENTS.md: the
night before the weekly reset), the account can be refused by the API for a
while: the 5-hour window, or the weekly all-models window, reaches 0% left,
and every agent stops where it is. Nothing re-invokes the orchestrator when
the window resets, so this watcher runs as a background task and exits once
a counted window it saw spent has headroom again; its exit re-invokes the
orchestrator, which resumes the agents that were cut off (a message to each
agent's ID).

Only the windows not scoped to one model count (the 5-hour session and the
weekly all-models window), as in usage-watch-unscoped.py: a cap on the Fable
model does not count Opus work.

Usage: wait-for-usage-reset.py [poll-minutes] [spent-left-percent]
  poll-minutes: at least 1, 5 by default; spent-left-percent: 2 by default. On a day the
  normal usage rule applies, agents stop themselves at 10% left, so pass about 12 to be
  woken when a window they stopped at comes back.
Exits 0, printing every counted window, once a window it saw at or below
SPENT_LEFT percent left has at least BACK_LEFT percent left again.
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
# A window this low counts as spent: agents are being refused, or soon will be.
SPENT_LEFT = 2.0
# A spent window with this much left again has reset.
BACK_LEFT = 50.0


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


def watch(minutes=5.0, spent_left=SPENT_LEFT, read_windows=None, sleep=None):
    """Poll counted windows until one seen at or below spent_left has at least BACK_LEFT left."""
    read = counted_windows if read_windows is None else read_windows
    pause = time.sleep if sleep is None else sleep
    print(f"[wait-for-usage-reset] exits once a window seen at <= {spent_left:.0f}% left has >= {BACK_LEFT:.0f}% left; polling every {minutes:g} min", flush=True)
    spent = set()
    while True:
        try:
            windows = read()
        except Exception as error:  # a transient network or parse problem: try again later
            print(f"[wait-for-usage-reset] transient: {error}", flush=True)
            pause(minutes * 60)
            continue
        for window in windows:
            # A window resetting or absent from a plan reports left_pct=None: treat it as not yet known and keep waiting.
            left = window.get("left_pct")
            if left is None:
                continue
            if left <= spent_left and window["name"] not in spent:
                spent.add(window["name"])
                print(f"[wait-for-usage-reset] spent: {window_summary(window)}", flush=True)
            elif window["name"] in spent and left >= BACK_LEFT:
                print(f"USAGE BACK: {window_summary(window)}", flush=True)
                for each in windows:
                    print(format_window(each), flush=True)
                return 0
        pause(minutes * 60)


def main():
    """Parse CLI arguments and wait until a spent counted window has headroom again."""
    # Never poll faster than once a minute: a tight loop would hammer the usage endpoint.
    minutes = max(1.0, float(sys.argv[1])) if len(sys.argv) > 1 else 5.0
    spent_left = float(sys.argv[2]) if len(sys.argv) > 2 else SPENT_LEFT
    return watch(minutes=minutes, spent_left=spent_left)


if __name__ == "__main__":
    sys.exit(main())
