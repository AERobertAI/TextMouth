#!/usr/bin/env python3
"""Uses the real Mac app on the macOS that runs: its command reads and converts a book, and the app opens books (Q108).

`python3 -I -B Scripts/agents/probes/older-mac/run.py OUT MINUTES [APP]`, on a GitHub Actions runner only. The check of every
push of main gives it the app that its gate built, on the oldest macOS that GitHub still has. Without APP it builds one
itself, as a program of the shared list, whose Macs have the newest macOS: so the program can be tried before it counts.

It adds books to the library of the user it runs as and ends TextMouth by force, so it runs only in the home folder of
GitHub's own user.
"""
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.dont_write_bytecode = True
AGENTS = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(AGENTS))
import crash_reports  # noqa: E402
import runner_voiceover_probe  # noqa: E402  (the command that builds the Mac app as its interface tests need it)
from app_probe import COMMAND_SECONDS, AppProbe, may_run, wait_for  # noqa: E402

# A book with what the writers treat in a way of their own: two levels of headings, a list, a table and a link.
MARK = "The lids are nailed down."
BOOK = f"""# Crates

{MARK}

## Barrels

- Oak staves
- Iron hoops

| Size | Weight |
|---|---|
| Small | 4 |

More in [the order book](https://example.com/orders).
"""
# The formats whose files are read back: each keeps the words as text.
READ_BACK = ("txt", "md", "epub", "docx", "odt", "rtf", "html", "pdf")
# How long the app has to stay open with nothing happening.
QUIET_SECONDS = 20


class Probe(AppProbe):
    """One go through all the cases."""

    def tmouth(self, *arguments):
        """Runs `tmouth` with `arguments`, prints what came of it, and returns (the status, all it said)."""
        began = time.monotonic()
        try:
            done = subprocess.run([str(self.command), *map(str, arguments)], stdin=subprocess.DEVNULL, capture_output=True,
                                  text=True, timeout=COMMAND_SECONDS)
        except subprocess.TimeoutExpired:
            print(f"$ tmouth {' '.join(map(str, arguments))}\n  no end after {COMMAND_SECONDS} s", flush=True)
            return None, ""
        print(f"$ tmouth {' '.join(map(str, arguments))}\n  status {done.returncode} after {time.monotonic() - began:.1f} s, "
              f"said {done.stdout[:300]!r}, errors {done.stderr[:600]!r}", flush=True)
        return done.returncode, done.stdout

    def crashes(self):
        """The crash reports of TextMouth that the system has written for this user."""
        return sorted((self.home / "Library/Logs/DiagnosticReports").glob("TextMouth*.ips"))

    def check_no_crash(self, when):
        """Checks that no crash was reported, and prints where the program was in each that was."""
        reports = self.crashes()
        for report in reports:
            found = crash_reports.read_crash_report(report)
            places = crash_reports.frame_symbols(crash_reports.crashed_thread(found[1]), 12) if found else []
            print(f"{report.name}: {' < '.join(places)}", flush=True)
        self.check(f"no crash was reported {when}", not reports)

    def run_command(self, folder):
        """The command: its help, a book read, and the book converted to each format there is. Returns the EPUB."""
        book = folder / "Crates.md"
        book.write_text(BOOK, encoding="utf-8")
        status, said = self.tmouth("convert", "-h")
        formats = next((line.split(", ") for line in said.splitlines() if line.startswith("txt, md, ")), [])
        self.check("the help of convert names the formats", status == 0 and "epub" in formats)
        status, said = self.tmouth("read", book)
        self.check("a book is read", status == 0 and MARK in said)
        for form in formats:
            file = folder / f"Converted.{form}"
            status, _ = self.tmouth("convert", book, "-t", form, "-o", file)
            good = status == 0 and file.is_file() and file.stat().st_size > 0
            self.check(f"the book is converted to {form}", good)
            if good and form in READ_BACK:
                status, said = self.tmouth("read", file)
                self.check(f"the {form} is read back", status == 0 and MARK in said)
        return folder / "Converted.epub"

    def run_app(self, folder, epub):
        """The app: it starts, adds two texts and an EPUB and opens each, and after a forced end it goes on with its library."""
        self.end()
        self.check("TextMouth opened and added two texts", self.add(["Crates", "Barrels"], folder) is not None)
        count = len(self.books())
        if epub.is_file():
            self.open(epub)
        self.check("it added an EPUB", wait_for(lambda: len(self.books()) == count + 1, COMMAND_SECONDS))
        self.check("a reader opened all three", wait_for(
            lambda: sum(book.opened is not None for book in self.books().values()) >= 3, COMMAND_SECONDS))
        self.check_still_open("with three books open")

        self.end()
        kept = set(self.books())
        # Only an app that has read its library can save it with one book more.
        added = self.add(["Staves"], folder)
        self.check("it started again and added a text to the same library", added is not None and kept < set(self.books()))
        self.check_still_open("after the second start")
        self.end()

    def check_still_open(self, when):
        """Checks that the app is open, and hasn't crashed, after a while in which nothing happened."""
        time.sleep(QUIET_SECONDS)
        self.check(f"it stays open {when}", len(self.running()) == 1)
        self.check_no_crash(when)

    def run_all(self, folder):
        """Goes through all the cases. What ends them early, such as an app that can't be opened, is a failed check."""
        try:
            self.run_app(folder, self.run_command(folder))
        except (OSError, subprocess.SubprocessError) as error:
            self.check(f"all cases were tried: {error}", False)

    def keep_logs(self, out):
        """Copies the app's own logs and the crash reports to `out`."""
        if (self.data / "Logs").is_dir():
            shutil.copytree(self.data / "Logs", Path(out) / "app-logs", dirs_exist_ok=True)
        for report in self.crashes():
            shutil.copy(report, out)


def build(scratch, limit_minutes, run_command):
    """Builds the app in the folder `scratch`. Returns it, or None when that failed, and says why."""
    derived = scratch / "DerivedData"
    done = run_command(runner_voiceover_probe.app_build_command(derived), stdin=subprocess.DEVNULL, capture_output=True, text=True,
                       timeout=max(60, (limit_minutes - 15) * 60))
    app = derived / "Build/Products/Debug/TextMouth.app"
    if done.returncode == 0 and app.is_dir():
        return app
    print(f"the build ended with status {done.returncode}:\n{done.stdout[-3000:]}", flush=True)
    return None


def run(out, limit_minutes, app=None, *, environment=None, home=None, run_command=subprocess.run):
    """Goes through the cases with `app`, or with one it builds, or refuses where it may not run. Returns the exit status."""
    home = home or Path.home()
    if not may_run(os.environ if environment is None else environment, home):
        print("older-mac: adds books to a real library, so it runs only on GitHub's runners", file=sys.stderr)
        return 1
    print(run_command(["sw_vers"], capture_output=True, text=True).stdout, flush=True)
    with tempfile.TemporaryDirectory(prefix="older-mac-") as scratch:
        scratch = Path(scratch)
        app = app or build(scratch, limit_minutes, run_command)
        if not app or not (app / "Contents/MacOS/TextMouth").is_file():
            print(f"no app at {app}\nChecks: 1, failed: 1", flush=True)
            return 1
        app = app.resolve()
        command = scratch / "tmouth"
        command.symlink_to(app / "Contents/MacOS/TextMouth")
        probe = Probe(app, command, home)
        probe.run_all(scratch)
        probe.keep_logs(out)
        return probe.verdict()


def main(argv):
    """Parses `OUT MINUTES [APP]` and runs the program."""
    if len(argv) not in (2, 3):
        print("usage: run.py OUT MINUTES [APP]", file=sys.stderr)
        return 2
    Path(argv[0]).mkdir(parents=True, exist_ok=True)
    return run(argv[0], float(argv[1]), *map(Path, argv[2:]))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
