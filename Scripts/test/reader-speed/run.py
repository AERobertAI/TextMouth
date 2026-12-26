#!/usr/bin/env python3
"""run.py: builds and runs the reader-mode probe (main.swift beside this file).

Usage: python3 -I Scripts/test/reader-speed/run.py COMMAND [--work DIR] [--seconds N]

  sweep    time the article finder on every layout at three small sizes
           (about 0.1, 0.2 and 0.4 million characters): a light run, a few
           seconds once the probe is built.
  big      the same at about 2, 1, 4 and 8 million characters, in that order,
           the sizes the limits in TextMouth/Parsers/HTMLReaderMode.swift
           rest on (8 for the search the listener asks for): for whoever
           sets the limits. On a working Mac, through the heavy-work lock.
  limits   the pages reader mode is held to: every layout but the deep ones,
           which its limits refuse, just under their 2 million characters,
           and the news page at 4 million, a search the listener asks for.
           ReaderModeBigPageTests runs it on GitHub's runner, within a
           test's time allowance.
  record   find the article of every TestData/reader-mode/NAME.page again
           and write it beside the page as NAME.article (see that folder's
           README.md before recording).
  build    build the probe and stop.

  --work DIR  where the probe is built (default: build/reader-speed of this
              checkout). Files in it are overwritten, none deleted.
  --seconds N stop after N seconds from the start, the build included: each
              page not measured by then is named on a READERSPEED-STOPPED
              line, which is no measurement and no failure.

The probe is the vendored SwiftSoup and SwiftReadability with main.swift,
compiled as the app's Release build compiles them: one module, -Osize, on
one thread (about 25 seconds and 1 GB); on three for `limits`, which has the
runner to itself: the articles found and the times are the same. Each page is measured in a process
of its own, so its peak memory is that page's alone.

Each line of a sweep: the layout and its units, the page's characters (of its
HTML, not the text the limits count, which is fewer) and elements, the parse
and the extraction in milliseconds, the finder's work counts (ReaderWork), a
hash of the article found, and the peak memory in MB.

Exit status: 0, or 2 when the probe cannot be built or run.
"""
import argparse
import re
import subprocess
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True

HERE = Path(__file__).resolve().parent
# The repository this script is in (Scripts/test/reader-speed/ is three folders down).
REPOSITORY = HERE.parent.parent.parent
# The module's sources: the vendored parser, and the finder compiled inside it.
SOURCE_FOLDERS = [REPOSITORY / "Vendor" / "SwiftSoup" / "Sources", REPOSITORY / "Vendor" / "SwiftReadability" / "Sources"]
CORPUS = REPOSITORY / "TestData" / "reader-mode"

# The units of each layout that make a page of about 100,000 characters.
UNITS_PER_100K = {
    "flat": 221, "flatdiv": 221, "grouped": 221, "nested": 221, "small": 118, "huge": 225, "brs": 221, "br1": 1560,
    "cjk": 340, "deepcjk": 340, "links": 99, "divp": 206, "inline": 1750, "tables": 184, "empties": 196, "list": 221,
    "table": 211, "real": 158,
}
# The sizes of each sweep, in units of 100,000 characters, each size for every
# layout before the next: big measures first the size the automatic limit rests
# on, so a run cut short by --seconds still holds it.
SIZES = {"sweep": [1, 2, 4], "big": [20, 10, 40, 80]}
# The layouts whose pages the limits refuse at every size of `big`: their text is read again at each of a hundred
# levels. `limits` leaves them out: no test holds them to anything, and the two took 22 of the test's 80 seconds.
PAST_THE_LIMITS = {"nested", "deepcjk"}
# The size of the others in `limits`: at 20, half of them are a little over the 2 million characters of the limit.
JUST_WITHIN = 19
# The longest one page may take before the sweep gives up on it, in seconds.
PAGE_TIMEOUT = 300


def stop(message):
    """Ends the run with `message` and the status for a problem."""
    print(f"reader-speed: {message}", file=sys.stderr)
    sys.exit(2)


def build(work, threads=0):
    """Builds the probe into `work`, its code generated on `threads` threads (0: on the one), and returns its path."""
    work.mkdir(parents=True, exist_ok=True)
    sources = sorted(str(path) for folder in SOURCE_FOLDERS for path in folder.rglob("*.swift"))
    file_list = work / "sources.txt"
    file_list.write_text("\n".join(sources + [str(HERE / "main.swift")]) + "\n", encoding="utf-8")
    probe = work / "reader-speed"
    command = ["xcrun", "swiftc", "-Osize", "-wmo", "-num-threads", str(threads), "-suppress-warnings", "-module-name", "SwiftSoup",
               f"@{file_list}", "-o", str(probe)]
    try:
        result = subprocess.run(command, capture_output=True, text=True)
    except OSError as problem:
        stop(f"cannot run the compiler: {problem}")
    if result.returncode != 0:
        stop("the probe does not compile:\n" + result.stderr[-4000:])
    return probe


def measured(probe, layout, units, timeout=PAGE_TIMEOUT):
    """One page's line from the probe, with its peak memory in MB added, or a line saying why there is none
    (a page that outruns `timeout` seconds gave no answer)."""
    try:
        result = subprocess.run(["/usr/bin/time", "-l", str(probe), "measure", layout, str(units)],
                                capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return f"READERSPEED {layout}/{units} gave no answer in {timeout:.0f} seconds"
    line = next((line for line in result.stdout.splitlines() if line.startswith("READERSPEED ")), None)
    peak = re.search(r"(\d+)\s+maximum resident set size", result.stderr)
    if result.returncode != 0 or line is None or peak is None:
        return f"READERSPEED {layout}/{units} failed with status {result.returncode}"
    return f"{line} peak_mb={int(peak.group(1)) // 1_048_576}"


def within_budget(probe, layout, units, seconds, started):
    """The page's line from `measured`, given what is left of `seconds` from `started` (all of PAGE_TIMEOUT
    when `seconds` is None): a page the budget leaves no time for, or cuts short, is named on a
    READERSPEED-STOPPED line instead, which a reader of the measurements skips."""
    left = PAGE_TIMEOUT if seconds is None else min(PAGE_TIMEOUT, seconds - (time.monotonic() - started))
    stopped = f"READERSPEED-STOPPED {layout}/{units}: the run's {seconds} seconds were spent"
    if left < 1:
        return stopped
    line = measured(probe, layout, units, left)
    if left < PAGE_TIMEOUT and line.startswith(f"READERSPEED {layout}/{units} gave no answer"):
        return stopped
    return line


def pages(command):
    """The pages `command` measures, in order: each a layout and its size, in units of 100,000 characters."""
    if command == "limits":
        return [(layout, JUST_WITHIN) for layout in UNITS_PER_100K if layout not in PAST_THE_LIMITS] + [("real", 40)]
    return [(layout, size) for size in SIZES[command] for layout in UNITS_PER_100K]


def main():
    """Runs the command named on the command line."""
    parser = argparse.ArgumentParser(description="Builds and runs the reader-mode probe.")
    parser.add_argument("command", choices=["sweep", "big", "limits", "record", "build"])
    parser.add_argument("--work", type=Path, default=REPOSITORY / "build" / "reader-speed")
    parser.add_argument("--seconds", type=float, help="stop after this many seconds, the build included")
    arguments = parser.parse_args()

    started = time.monotonic()
    probe = build(arguments.work, threads=3 if arguments.command == "limits" else 0)
    if arguments.command == "build":
        print(probe)
    elif arguments.command == "record":
        sys.exit(subprocess.run([str(probe), "record", str(CORPUS), str(CORPUS)]).returncode)
    else:
        for layout, size in pages(arguments.command):
            print(within_budget(probe, layout, UNITS_PER_100K[layout] * size, arguments.seconds, started), flush=True)


if __name__ == "__main__":
    main()
