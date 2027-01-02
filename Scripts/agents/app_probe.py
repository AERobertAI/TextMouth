"""app_probe.py: what the programs share that run the real Mac app on a GitHub runner (tmouth-app and older-mac in probes/).

They add books to the library of the user they run as and end TextMouth by force. So each asks `may_run` first, which holds
only on a runner, in the home folder of GitHub's own user.

Python 3 standard library only, and importing it leaves no __pycache__ folder.
"""
import json
import subprocess
import sys
import time
import uuid
from collections import namedtuple
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
import runner_settings  # noqa: E402  (the one check that a step runs on a GitHub runner)

# The name of the home folder of the user that GitHub's Macs run as.
RUNNER_HOME = "runner"
# How long a command may take. One of TextMouth's gives up by itself after 60 seconds.
COMMAND_SECONDS = 90
# How long the app has to open and to add the books.
APP_SECONDS = 180

# `opened`: when a reader last opened the book, or None.
Book = namedtuple("Book", "title id package opened")


def may_run(environment, home):
    """Whether this is a GitHub runner, and `home` the home folder of GitHub's own user there."""
    return runner_settings.on_github_runner(environment) and home.name == RUNNER_HOME


def wait_for(condition, seconds):
    """Asks `condition` twice a second until it holds, for at most `seconds`; returns whether it did."""
    end = time.monotonic() + seconds
    while not condition():
        if time.monotonic() > end:
            return False
        time.sleep(0.5)
    return True


class AppProbe:
    """The app at `app`, its command linked at `command`, and the library in the user's folder `home`."""

    def __init__(self, app, command, home):
        self.app, self.command, self.home = app, command, home
        self.data = home / ".TextMouth"
        self.checks = self.failed = 0

    def check(self, what, good):
        """Counts and prints whether `good` holds."""
        self.checks += 1
        self.failed += not good
        print(f"{'ok' if good else 'FAILED'}: {what}", flush=True)

    def verdict(self):
        """Prints the line that the shared list reads the result from, and returns the exit status."""
        print(f"Checks: {self.checks}, failed: {self.failed}", flush=True)
        return 1 if self.failed else 0

    def rows(self):
        """The books of the library's saved list."""
        try:
            rows = json.loads((self.data / "library.json").read_text(encoding="utf-8"))["books"]
        except (OSError, ValueError, KeyError):
            return []
        return [Book(row["title"], row["id"], self.data / "Library" / row.get("folderPath", "") / row["tmbDirectoryName"],
                     row.get("lastOpened"))
                for row in rows]

    def books(self):
        """The same by their titles."""
        return {book.title: book for book in self.rows()}

    def open(self, *files):
        """Opens the app behind the one in front, with `files` if there are any."""
        subprocess.run(["open", "-g", "-a", str(self.app), *map(str, files)], check=True, timeout=COMMAND_SECONDS)

    @staticmethod
    def texts(names, folder):
        """Writes a new text of each name into `folder`, and returns the files. A book of one has the name of its file."""
        mark = uuid.uuid4().hex[:6]
        files = [Path(folder) / f"{name} {mark}.txt" for name in names]
        for file in files:
            file.write_text(f"{file.stem}\n\nA short text for the test of a command, number {uuid.uuid4()}.\n", encoding="utf-8")
        return files

    def add(self, names, folder):
        """Opens a new text of each name in TextMouth, and returns the books once all are in the list."""
        files = self.texts(names, folder)
        self.open(*files)
        titles = [file.stem for file in files]
        if not wait_for(lambda: set(titles) <= set(self.books()), APP_SECONDS):
            print(f"in the library: {sorted(self.books())}", flush=True)
            return None
        # Each book opens in a reader once it is added.
        time.sleep(10)
        return [self.books()[title] for title in titles]

    @staticmethod
    def running():
        """The process IDs of the TextMouths that run, asked while no command does: that is a process of the same name."""
        return subprocess.run(["pgrep", "-x", "TextMouth"], capture_output=True, text=True, timeout=COMMAND_SECONDS).stdout.split()

    def end(self):
        """Ends TextMouth by force, as a crash does, so that the file of its socket stays behind."""
        subprocess.run(["pkill", "-KILL", "-x", "TextMouth"], timeout=COMMAND_SECONDS)
        wait_for(lambda: not self.running(), 30)
