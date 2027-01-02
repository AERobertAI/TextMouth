#!/usr/bin/env python3
"""Runs `tmouth delete` for real: the built command, the built app, and what the system does between them (FR132).

Run as a shared-list mac-tests program: `python3 -I -B Scripts/agents/probes/tmouth-delete/run.py OUT MINUTES`.
The hosted tests have both sides of the channel in one process and a folder for the Trash. Only here does the command look
for the TextMouth that runs, open one behind the app in front, and have files moved to the Trash. run.log holds each
command, all it said and how long it took, and the app's own logs come back beside it.

It adds books to the library of the user it runs as, removes them, and ends TextMouth by force. So it runs on a GitHub
Actions runner only, and there only in the home folder of GitHub's own user.
"""
import json
import os
import pty
import select
import shutil
import subprocess
import sys
import tempfile
import time
import uuid
from collections import namedtuple
from pathlib import Path

sys.dont_write_bytecode = True
AGENTS = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(AGENTS))
import runner_settings  # noqa: E402  (the one check that a step runs on a GitHub runner)
import runner_voiceover_probe  # noqa: E402  (the command that builds the Mac app as its interface tests need it)

# The name of the home folder of the user that GitHub's Macs run as.
RUNNER_HOME = "runner"
# A command gives up by itself after 60 seconds.
COMMAND_SECONDS = 90
# How long the app has to open and to add the books.
APP_SECONDS = 180

Book = namedtuple("Book", "title id package")
Answer = namedtuple("Answer", "status said errors")


def wait_for(condition, seconds):
    """Asks `condition` twice a second until it holds, for at most `seconds`; returns whether it did."""
    end = time.monotonic() + seconds
    while not condition():
        if time.monotonic() > end:
            return False
        time.sleep(0.5)
    return True


class Probe:
    """One go through all the cases, with the app at `app`, its command linked at `command`, and the user's folder `home`."""

    def __init__(self, app, command, home):
        self.app, self.command, self.home = app, command, home
        self.data = home / ".TextMouth"
        self.checks = self.failed = 0

    def check(self, what, good):
        """Counts and prints whether `good` holds."""
        self.checks += 1
        self.failed += not good
        print(f"{'ok' if good else 'FAILED'}: {what}", flush=True)

    # The command

    def start(self, arguments, **streams):
        """Starts `tmouth delete` with `arguments`."""
        return subprocess.Popen([str(self.command), "delete", *arguments], text=True, **streams)

    def finish(self, child, arguments, began):
        """Waits for `child`, prints what came of it, and returns that. One that hangs is ended, and has no status."""
        try:
            said, errors = child.communicate(timeout=COMMAND_SECONDS)
        except subprocess.TimeoutExpired:
            child.kill()
            said, errors = child.communicate()
            child.returncode = None
        print(f"$ tmouth delete {' '.join(arguments)}\n  status {child.returncode} after {time.monotonic() - began:.1f} s, "
              f"said {said!r}, errors {errors or ''!r}", flush=True)
        return Answer(child.returncode, said, errors or "")

    def delete(self, *arguments):
        """Runs `tmouth delete` where nobody can answer a question."""
        began = time.monotonic()
        child = self.start(arguments, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        return self.finish(child, arguments, began)

    def delete_at_terminal(self, typed, *arguments):
        """Runs `tmouth delete` on a terminal and types `typed` once its question is there. The errors are what it showed."""
        began = time.monotonic()
        keyboard, terminal = pty.openpty()
        try:
            child = self.start(arguments, stdin=terminal, stdout=subprocess.PIPE, stderr=terminal)
            shown = b""
            while b"[y/N] " not in shown and select.select([keyboard], [], [], COMMAND_SECONDS)[0]:
                shown += os.read(keyboard, 4096)
            os.write(keyboard, typed.encode())
            answer = self.finish(child, arguments, began)
        finally:
            os.close(terminal)
            os.close(keyboard)
        print(f"  shown on the terminal {shown.decode('utf-8', 'replace')!r}", flush=True)
        return answer._replace(errors=shown.decode("utf-8", "replace"))

    # The app and its library

    def books(self):
        """The books of the library's saved list, by their titles."""
        try:
            rows = json.loads((self.data / "library.json").read_text(encoding="utf-8"))["books"]
        except (OSError, ValueError, KeyError):
            return {}
        return {row["title"]: Book(row["title"], row["id"], self.data / "Library" / row.get("folderPath", "") / row["tmbDirectoryName"])
                for row in rows}

    def add(self, names, folder):
        """Opens a new text of each name in TextMouth, behind the app in front, and returns the books once all are in the list."""
        mark = uuid.uuid4().hex[:6]
        files = [Path(folder) / f"{name} {mark}.txt" for name in names]
        for file in files:
            file.write_text(f"{file.stem}\n\nA short text for the test of a command, number {uuid.uuid4()}.\n", encoding="utf-8")
        subprocess.run(["open", "-g", "-a", str(self.app), *map(str, files)], check=True, timeout=COMMAND_SECONDS)
        titles = [file.stem for file in files]
        if not wait_for(lambda: set(titles) <= set(self.books()), APP_SECONDS):
            print(f"in the library: {sorted(self.books())}", flush=True)
            return None
        # Each book opens in a reader once it is added.
        time.sleep(10)
        return [self.books()[title] for title in titles]

    def stays(self, book):
        """Whether the library still lists `book` and has its files."""
        return book.title in self.books() and book.package.is_dir()

    def is_gone(self, book):
        """Whether neither the list nor the library's folder has `book`."""
        return book.title not in self.books() and not book.package.exists()

    def is_in_trash(self, book):
        """Whether the Trash has the files of `book`; None where the system lets nobody look."""
        try:
            os.lstat(self.home / ".Trash" / book.package.name)
            return True
        except FileNotFoundError:
            return False
        except PermissionError:
            return None

    @staticmethod
    def running():
        """The process IDs of the TextMouths that run, asked while no command does: that is a process of the same name."""
        return subprocess.run(["pgrep", "-x", "TextMouth"], capture_output=True, text=True, timeout=COMMAND_SECONDS).stdout.split()

    @staticmethod
    def front():
        """The name of the app in front, which the system gives between quotation marks."""
        def ask(*arguments):
            return subprocess.run(["lsappinfo", *arguments], capture_output=True, text=True, timeout=COMMAND_SECONDS).stdout.strip()
        said = ask("info", "-only", "name", ask("front"))
        return said.split('"')[1] if said.startswith('"') else said

    def end(self):
        """Ends TextMouth by force, as a crash does, so that the file of its socket stays behind."""
        subprocess.run(["pkill", "-KILL", "-x", "TextMouth"], timeout=COMMAND_SECONDS)
        wait_for(lambda: not self.running(), 30)

    # The cases

    def run(self, scratch):
        """Goes through all the cases, with the texts to add in the folder `scratch`."""
        self.end()
        books = self.add(["Crates", "Barrels", "Kegs", "Sacks", "Bales", "Drums"], scratch)
        self.check("TextMouth opened and added the books", books is not None)
        if books is None:
            return
        crates, barrels, kegs, sacks, bales, drums = books

        answer = self.delete("-y", crates.title)
        self.check("a book that is open in a reader stays",
                   answer.status == 1 and "It is open in a reader." in answer.errors and self.stays(crates))

        self.end()
        # The listener works in another app, which is opened here: while nothing but Finder has been since login, macOS
        # brings TextMouth to the front all the same (B391).
        letter = Path(scratch) / "Letter.txt"
        letter.write_text("A letter.\n", encoding="utf-8")
        subprocess.run(["open", "-a", "TextEdit", str(letter)], check=True, timeout=COMMAND_SECONDS)
        time.sleep(3)
        before = self.front()
        answer = self.delete("-y", crates.title)
        self.check("with TextMouth closed the book goes to the Trash",
                   answer[:2] == (0, f"Moved “{crates.title}” to the Trash.\n") and self.is_gone(crates))
        self.check("its files are in the Trash, or nobody may look there", self.is_in_trash(crates) in (True, None))
        self.check("the command says that TextMouth is open now", answer.errors.endswith("TextMouth is open now.\n"))
        self.check("one TextMouth stays open", len(self.running()) == 1)
        after = self.front()
        self.check(f"the app in front is the same ({before}, {after})", before == after)

        answer = self.delete("-fy", barrels.id)
        self.check("--force deletes for good",
                   answer == (0, f"Deleted “{barrels.title}” permanently.\n", "") and self.is_gone(barrels)
                   and not self.is_in_trash(barrels))
        answer = self.delete("-ky", kegs.title)
        self.check("--keep-files keeps the files",
                   answer.status == 0 and kegs.title not in self.books() and kegs.package.is_dir())

        answer = self.delete(sacks.title)
        self.check("without a terminal it needs --yes", answer.status == 1 and "--yes" in answer.errors and self.stays(sacks))
        answer = self.delete_at_terminal("\n", sacks.title)
        self.check("Return keeps the book", answer.status == 1 and sacks.title in answer.errors and self.stays(sacks))
        answer = self.delete_at_terminal("y\n", sacks.title)
        self.check("y removes the book", answer.status == 0 and self.is_gone(sacks))

        self.end()
        began = time.monotonic()
        children = [(self.start(["-y", book.id], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE), book)
                    for book in (bales, drums)]
        statuses = [self.finish(child, ["-y", book.id], began).status for child, book in children]
        self.check("two commands at once open one TextMouth, and each removes its book",
                   statuses == [0, 0] and len(self.running()) == 1 and self.is_gone(bales) and self.is_gone(drums))

        # A TextMouth from before an update runs and doesn't listen.
        (self.home / "Library/Application Support/com.textmouth.TextMouth/Terminal/app").unlink(missing_ok=True)
        time.sleep(12)
        answer = self.delete("-y", kegs.title)
        self.check("one that doesn't listen has to be opened again", answer == (1, "", "Quit TextMouth and open it again.\n"))

        self.end()
        answer = self.delete("-y", kegs.title)
        self.check("a name that fits nothing removes nothing", answer.status == 1 and "No book was removed." in answer.errors)
        time.sleep(15)
        self.check("no removed book comes back at the next launch", not {book.title for book in books} & set(self.books()))
        self.end()


def run(out, limit_minutes, *, environment=None, home=None, run_command=subprocess.run):
    """Builds the app and goes through the cases, or refuses where it may not run. Returns the exit status."""
    home = home or Path.home()
    if not runner_settings.on_github_runner(os.environ if environment is None else environment) or home.name != RUNNER_HOME:
        print("tmouth-delete: removes books from a real library, so it runs only on GitHub's runners", file=sys.stderr)
        return 1
    with tempfile.TemporaryDirectory(prefix="tmouth-delete-") as scratch:
        derived = Path(scratch) / "DerivedData"
        build = run_command(runner_voiceover_probe.app_build_command(derived), stdin=subprocess.DEVNULL, capture_output=True,
                            text=True, timeout=max(60, (limit_minutes - 15) * 60))
        app = derived / "Build/Products/Debug/TextMouth.app"
        if build.returncode or not app.is_dir():
            print(f"the build ended with status {build.returncode}:\n{build.stdout[-3000:]}\nChecks: 1, failed: 1", flush=True)
            return 1
        command = Path(scratch) / "tmouth"
        command.symlink_to(app / "Contents/MacOS/TextMouth")
        probe = Probe(app, command, home)
        probe.run(scratch)
        if (probe.data / "Logs").is_dir():
            shutil.copytree(probe.data / "Logs", Path(out) / "app-logs", dirs_exist_ok=True)
        print(f"Checks: {probe.checks}, failed: {probe.failed}", flush=True)
        return 1 if probe.failed else 0


def main(argv):
    """Parses `OUT MINUTES` and runs the probe."""
    if len(argv) != 2:
        print("usage: run.py OUT MINUTES", file=sys.stderr)
        return 2
    return run(argv[0], float(argv[1]))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
