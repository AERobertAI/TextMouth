"""crash_reports.py: reads the crash reports (.ips files) that macOS writes, for the scripts that run the apps on a runner.

Python 3 standard library only, and importing it leaves no __pycache__ folder.
"""
import json
import sys

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True


def read_crash_report(path):
    """(the header, the body) of the .ips crash report at `path`, two JSON objects, the header on the first line; None when
    the file cannot be read, or is not two objects (a report still being written, for one)."""
    try:
        header_text, _, body_text = path.read_text(encoding="utf-8", errors="replace").partition("\n")
        header, body = json.loads(header_text), json.loads(body_text)
    except (OSError, ValueError):
        return None
    return (header, body) if isinstance(header, dict) and isinstance(body, dict) else None


def crashed_thread(body):
    """The thread that crashed, from a crash report's body (its "threads" entry at "faultingThread"), or {} when the body
    does not say."""
    threads, index = body.get("threads"), body.get("faultingThread")
    if not isinstance(threads, list) or not isinstance(index, int) or not 0 <= index < len(threads):
        return {}
    return threads[index] if isinstance(threads[index], dict) else {}


def frame_symbols(thread, limit=None):
    """The symbols of a thread's frames, innermost first ("?" for a frame without one), at most `limit` of them."""
    frames = thread.get("frames")
    frames = frames[:limit] if isinstance(frames, list) else []
    return [frame.get("symbol", "?") if isinstance(frame, dict) else "?" for frame in frames]
