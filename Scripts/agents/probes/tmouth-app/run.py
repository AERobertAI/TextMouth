#!/usr/bin/env python3
"""Runs the commands that need the app for real: the built `tmouth` and app, and what the system does between them (FR132).

Run as a shared-list mac-tests program: `python3 -I -B Scripts/agents/probes/tmouth-app/run.py OUT MINUTES`.
The hosted tests have both sides of the channel in one process and a folder for the Trash. Only here does a command look for
the TextMouth that runs, open one behind the app in front or bring it there, hear a real Control-C, lose the app it talks to,
and have files moved to the Trash. run.log holds each command, what it said and how long it took, and the app's own logs come
back beside it.

It adds books to the library of the user it runs as, removes them, and ends TextMouth by force. So it runs on a GitHub
Actions runner only, and there only in the home folder of GitHub's own user.
"""
import fcntl
import json
import os
import pty
import re
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import termios
import time
import traceback
import uuid
import zipfile
from collections import namedtuple
from pathlib import Path

sys.dont_write_bytecode = True
AGENTS = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(AGENTS))
from app_probe import APP_SECONDS, COMMAND_SECONDS, AppProbe, may_run, wait_for  # noqa: E402
import runner_voiceover_probe  # noqa: E402  (the command that builds the Mac app as its interface tests need it)

Answer = namedtuple("Answer", "status said errors")
# How the questions of delete and of import end.
REMOVES, CHOOSES = "[y/N] ", "skip it. "
CONTROL_C = "\x03"
# How many texts an archive has whose import is to take far longer than ten seconds, and a part of what the command then shows:
# "Book 312 of 4,000: ".
MANY = 4000
COUNTS = f" of {MANY:,}: "
BOOK_ID = re.compile(r"[0-9A-F]{8}(?:-[0-9A-F]{4}){3}-[0-9A-F]{12}")
# What stands in a file that has changed since its import.
MARK = "The hoops are of iron now."


def short(text):
    """`text` for the log, without the middle when it is long."""
    return text if len(text) <= 3000 else f"{text[:1500]} ... {text[-1500:]}"


class Probe(AppProbe):
    """One go through all the cases."""

    # The command

    def start(self, arguments, **streams):
        """Starts `tmouth` with `arguments`."""
        return subprocess.Popen([str(self.command), *map(str, arguments)], text=True, **streams)

    @staticmethod
    def told(arguments, began, answer):
        """Prints what came of a command, and returns it."""
        print(f"$ tmouth {' '.join(map(str, arguments))}\n  status {answer.status} after {time.monotonic() - began:.1f} s, "
              f"said {short(answer.said)!r}, errors {short(answer.errors)!r}", flush=True)
        return answer

    def finish(self, child, arguments, began):
        """Waits for `child` and returns what came of it. One that hangs is ended, and has no status."""
        try:
            said, errors = child.communicate(timeout=COMMAND_SECONDS)
        except subprocess.TimeoutExpired:
            child.kill()
            said, errors = child.communicate()
            child.returncode = None
        return self.told(arguments, began, Answer(child.returncode, said, errors))

    def start_alone(self, arguments):
        """Starts `tmouth` where nobody can answer a question."""
        return self.start(arguments, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)

    def tmouth(self, *arguments):
        """Runs `tmouth` where nobody can answer a question."""
        began = time.monotonic()
        return self.finish(self.start_alone(arguments), arguments, began)

    def at_terminal(self, when, then, *arguments):
        """Runs `tmouth` at a terminal of its own and does `then` once it has shown `when`. All that it showed is in `said`.

        `then` is what to type, or a function that gets the process. A command that hangs is ended, and has no status.
        """
        began = time.monotonic()
        keyboard, terminal = pty.openpty()
        # Control-C reaches only the processes whose own terminal this is.
        child = self.start(arguments, stdin=terminal, stdout=terminal, stderr=terminal, start_new_session=True,
                           preexec_fn=lambda: fcntl.ioctl(0, termios.TIOCSCTTY, 0))
        os.close(terminal)
        shown, hangs = b"", False
        while True:
            left = began + COMMAND_SECONDS - time.monotonic()
            if left <= 0 or not select.select([keyboard], [], [], left)[0]:
                hangs = True
                child.kill()
                break
            try:
                part = os.read(keyboard, 4096)
            except OSError:
                part = b""
            if not part:
                break
            shown += part
            if then and when.encode() in shown:
                if callable(then):
                    then(child)
                else:
                    os.write(keyboard, then.encode())
                then = None
        status = child.wait(timeout=COMMAND_SECONDS)
        os.close(keyboard)
        # A terminal ends its lines with two characters.
        said = shown.decode("utf-8", "replace").replace("\r\n", "\n")
        return self.told(arguments, began, Answer(None if hangs else status, said, ""))

    # The app and its library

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
    def front():
        """The name of the app in front, which the system gives between quotation marks."""
        def ask(*arguments):
            return subprocess.run(["lsappinfo", *arguments], capture_output=True, text=True, timeout=COMMAND_SECONDS).stdout.strip()
        said = ask("info", "-only", "name", ask("front"))
        return said.split('"')[1] if said.startswith('"') else said

    def elsewhere(self, scratch):
        """Has the listener work in another app, and returns its name. One is opened for it: while nothing but Finder has been
        since login, macOS brings TextMouth to the front all the same (B391)."""
        letter = Path(scratch) / "Letter.txt"
        letter.write_text("A letter.\n", encoding="utf-8")
        subprocess.run(["open", "-a", "TextEdit", str(letter)], check=True, timeout=COMMAND_SECONDS)
        time.sleep(3)
        return self.front()

    def check_opened_behind(self, answer, front):
        """Checks that the command with this `answer` opened one TextMouth, said so, and left the app `front` in front."""
        self.check("the command says that TextMouth is open now", answer.errors.endswith("TextMouth is open now.\n"))
        self.check("one TextMouth stays open", len(self.running()) == 1)
        now = self.front()
        self.check(f"the app in front is the same ({front}, {now})", front == now)

    def added(self, *files):
        """What the command prints of `files` once the library has a book of each. None while it lacks one."""
        books = self.books()
        if not all(file.stem in books for file in files):
            return None
        return "".join(f"Added “{file.stem}”.\n{books[file.stem].id}\n" for file in files)

    @staticmethod
    def archive(name, scratch):
        """An archive of MANY texts, each of them called `name` and a number."""
        archive = Path(scratch) / f"{name}.zip"
        with zipfile.ZipFile(archive, "w") as file:
            for number in range(MANY):
                file.writestr(f"{name} {number:04}.txt", f"{name} {number}\n\nA short text, number {uuid.uuid4()}.\n")
        return archive

    def part_of(self, name):
        """The IDs of the books from the archive `name`. None unless they are a part of it, none of them is there twice, and the
        library's folder has the files of each and nothing else of that name."""
        books = [book for book in self.rows() if book.title.startswith(f"{name} ")]
        # A package is called after its book, with underscores for the spaces.
        packages = set((self.data / "Library").rglob(f"{name}_*.tmb"))
        is_whole = {book.package for book in books} == packages and len({book.title for book in books}) == len(books)
        print(f"  {len(books)} books of {name}, {len(packages)} packages", flush=True)
        return {book.id for book in books} if is_whole and 0 < len(books) < MANY else None

    def nothing_half_made(self):
        """Whether no import has left a package that it was still building."""
        staging = self.home / "Library/Application Support/com.textmouth.TextMouth/Import Staging"
        return not list(staging.glob(".import-*"))

    def is_read_in_front(self, title):
        """Whether TextMouth, which a build for tests calls by a longer name, is in front at once, and a reader has the book."""
        front = self.front()
        print(f"  in front: {front}", flush=True)
        return front.startswith("TextMouth") and wait_for(lambda: self.books()[title].opened is not None, COMMAND_SECONDS)

    # The cases

    def run_all(self, scratch, out):
        """Goes through the cases of each command, with files of its own in the folder `scratch`. What ends the cases of one
        early is a failed check, and the next one's go on."""
        for cases in (self.run_delete, self.run_import, self.run_open, lambda _: self.measure_access(out)):
            try:
                cases(scratch)
            except Exception:  # noqa: BLE001  (whatever it is, the log tells)
                self.check(f"these cases came to their end: {traceback.format_exc()}", False)
        self.end()

    def run_delete(self, scratch):
        """`tmouth delete`, with TextMouth open and closed."""
        self.end()
        books = self.add(["Crates", "Barrels", "Kegs", "Sacks", "Bales", "Drums"], scratch)
        self.check("TextMouth opened and added the books", books is not None)
        if books is None:
            return
        crates, barrels, kegs, sacks, bales, drums = books

        answer = self.tmouth("delete", "-y", crates.title)
        self.check("a book that is open in a reader stays",
                   answer.status == 1 and "It is open in a reader." in answer.errors and self.stays(crates))

        self.end()
        front = self.elsewhere(scratch)
        answer = self.tmouth("delete", "-y", crates.title)
        self.check("with TextMouth closed the book goes to the Trash",
                   answer[:2] == (0, f"Moved “{crates.title}” to the Trash.\n") and self.is_gone(crates))
        self.check("its files are in the Trash, or nobody may look there", self.is_in_trash(crates) in (True, None))
        self.check_opened_behind(answer, front)

        answer = self.tmouth("delete", "-fy", barrels.id)
        self.check("--force deletes for good",
                   answer == (0, f"Deleted “{barrels.title}” permanently.\n", "") and self.is_gone(barrels)
                   and not self.is_in_trash(barrels))
        answer = self.tmouth("delete", "-ky", kegs.title)
        self.check("--keep-files keeps the files",
                   answer.status == 0 and kegs.title not in self.books() and kegs.package.is_dir())

        answer = self.tmouth("delete", sacks.title)
        self.check("without a terminal it needs --yes", answer.status == 1 and "--yes" in answer.errors and self.stays(sacks))
        answer = self.at_terminal(REMOVES, "\n", "delete", sacks.title)
        self.check("Return keeps the book", answer.status == 1 and sacks.title in answer.said and self.stays(sacks))
        answer = self.at_terminal(REMOVES, "y\n", "delete", sacks.title)
        self.check("y removes the book", answer.status == 0 and self.is_gone(sacks))

        self.end()
        began = time.monotonic()
        calls = [["delete", "-y", book.id] for book in (bales, drums)]
        statuses = [self.finish(child, call, began).status for child, call in [(self.start_alone(call), call) for call in calls]]
        self.check("two commands at once open one TextMouth, and each removes its book",
                   statuses == [0, 0] and len(self.running()) == 1 and self.is_gone(bales) and self.is_gone(drums))

        # A TextMouth from before an update runs and doesn't listen.
        (self.home / "Library/Application Support/com.textmouth.TextMouth/Terminal/app").unlink(missing_ok=True)
        time.sleep(12)
        answer = self.tmouth("delete", "-y", kegs.title)
        self.check("one that doesn't listen has to be opened again", answer == (1, "", "Quit TextMouth and open it again.\n"))

        self.end()
        answer = self.tmouth("delete", "-y", kegs.title)
        self.check("a name that fits nothing removes nothing", answer.status == 1 and "No book was removed." in answer.errors)
        time.sleep(15)
        self.check("no removed book comes back at the next launch", not {book.title for book in books} & set(self.books()))

    def run_import(self, scratch):
        """`tmouth import`, with the app set to delete an original once its book is in the library."""
        self.end()
        config = self.data / "config.json"
        settings = json.loads(config.read_text(encoding="utf-8")) if config.exists() else {}
        config.write_text(json.dumps(settings | {"importDeleteBehavior": "Delete After Import"}), encoding="utf-8")
        jars, lids, reels, tins = self.texts(["Jars", "Lids", "Reels", "Tins"], scratch)
        secret, locked = "hoop-and-stave", Path(scratch) / "Locked.zip"
        subprocess.run(["zip", "-q", "-j", "-P", secret, str(locked), str(reels)], check=True, timeout=COMMAND_SECONDS)
        staves, hoops, planks = (self.archive(name, scratch) for name in ("Staves", "Hoops", "Planks"))
        given = {file: file.read_bytes() for file in (jars, lids, locked, staves, hoops, planks)}

        front = self.elsewhere(scratch)
        answer = self.tmouth("import", jars, lids)
        self.check("with TextMouth closed, both files come in, each with its title and ID",
                   answer.status == 0 and answer.said == self.added(jars, lids))
        self.check_opened_behind(answer, front)
        self.open(tins)
        self.check("a file that the app is given goes, as it was set to",
                   wait_for(lambda: tins.stem in self.books() and not tins.exists(), COMMAND_SECONDS))

        count = len(self.rows())
        answer = self.tmouth("import", jars)
        self.check("a file that the library has stays out, with the ID of its book and what to type",
                   answer[:2] == (1, "") and self.books()[jars.stem].id in answer.errors and "--keep-both" in answer.errors
                   and len(self.rows()) == count)
        answer = self.at_terminal(CHOOSES, "\n", "import", jars)
        self.check("Return leaves it out", answer.status == 1 and len(self.rows()) == count)
        answer = self.at_terminal(CHOOSES, "k\n", "import", jars)
        self.check("k keeps both", answer.status == 0 and len(self.rows()) == count + 1)
        known = self.books()[lids.stem]
        lids.write_text(f"{lids.stem}\n\n{MARK}\n", encoding="utf-8")
        given[lids] = lids.read_bytes()
        answer = self.at_terminal(CHOOSES, "r\n", "import", lids)
        now = self.books()[lids.stem]
        self.check("r puts the changed file in the place of its book, with the same ID",
                   answer.status == 0 and len(self.rows()) == count + 1 and now.id == known.id
                   and MARK in (now.package / "content.md").read_text(encoding="utf-8"))

        answer = self.tmouth("import", locked)
        self.check("an archive with a password stays out where nobody can type it",
                   answer[:2] == (1, "") and reels.stem not in self.books())
        answer = self.at_terminal("Password:", f"{secret}\n", "import", locked)
        self.check("the password typed for it lets the book in, and isn't shown",
                   answer.status == 0 and reels.stem in self.books() and secret not in answer.said)

        answer = self.at_terminal(COUNTS, CONTROL_C, "import", "--separate-books", staves)
        self.check("Control-C ends an import, and the books that were finished are in the library and named",
                   answer.status == 130 and self.part_of("Staves") == set(BOOK_ID.findall(answer.said)) and self.nothing_half_made())

        app, = self.running()
        answer = self.at_terminal(COUNTS, lambda _: os.kill(int(app), signal.SIGKILL), "import", "--separate-books", hoops)
        self.check("a command whose TextMouth has died says that it doesn't answer",
                   answer.status == 1 and "TextMouth did not answer." in answer.said)
        self.open()
        self.check("the next launch has the books that were finished, and no half of one",
                   wait_for(lambda: self.part_of("Hoops") and self.nothing_half_made(), APP_SECONDS))

        self.at_terminal(COUNTS, subprocess.Popen.kill, "import", "--separate-books", planks)
        ended = wait_for(lambda: self.part_of("Planks") and self.nothing_half_made(), COMMAND_SECONDS)
        count = len(self.rows())
        time.sleep(5)
        self.check("TextMouth ends the import of a command that has died", ended and len(self.rows()) == count)
        self.check("no file given to a command has gone or changed",
                   all(file.exists() and file.read_bytes() == words for file, words in given.items()))

    def run_open(self, scratch):
        """`tmouth open`, each time from another app."""
        self.end()
        churns, vats = self.texts(["Churns", "Vats"], scratch)
        self.elsewhere(scratch)
        answer = self.tmouth("open", churns)
        self.check("with TextMouth closed, a file comes in and opens in front",
                   answer.status == 0 and answer.said == self.added(churns) and self.is_read_in_front(churns.stem))
        self.tmouth("import", vats)
        count = len(self.rows())
        self.elsewhere(scratch)
        answer = self.tmouth("open", vats.stem)
        self.check("a book of the library opens in front, without a word", answer == (0, "", "") and self.is_read_in_front(vats.stem))
        self.elsewhere(scratch)
        answer = self.tmouth("open", churns)
        self.check("a file that the library has opens its book, which doesn't come in again",
                   answer == (0, "", "") and self.is_read_in_front(churns.stem) and len(self.rows()) == count)

    def measure_access(self, out):
        """Prints what macOS does as TextMouth reads its first file in Documents for a command."""
        file, = self.texts(["Ledger"], self.home / "Documents")
        arguments, began = ["import", file], time.monotonic()
        child = self.start_alone(arguments)
        time.sleep(15)
        print(f"after 15 s the command {'waits' if child.poll() is None else 'has ended'}", flush=True)
        subprocess.run(["screencapture", "-x", str(Path(out) / "documents.png")], timeout=COMMAND_SECONDS)
        if child.poll() is None:
            child.kill()
        self.finish(child, arguments, began)
        log = subprocess.run(["/usr/bin/log", "show", "--last", "1m", "--info", "--debug", "--style", "compact", "--predicate",
                              'process == "tccd" AND eventMessage CONTAINS[c] "textmouth"'],
                             capture_output=True, text=True, timeout=COMMAND_SECONDS)
        print(short("\n".join(log.stdout.splitlines()[:60])), flush=True)


def run(out, limit_minutes, *, environment=None, home=None, run_command=subprocess.run):
    """Builds the app and goes through the cases, or refuses where it may not run. Returns the exit status."""
    home = home or Path.home()
    if not may_run(os.environ if environment is None else environment, home):
        print("tmouth-app: removes books from a real library, so it runs only on GitHub's runners", file=sys.stderr)
        return 1
    with tempfile.TemporaryDirectory(prefix="tmouth-app-") as scratch:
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
        probe.run_all(scratch, out)
        if (probe.data / "Logs").is_dir():
            shutil.copytree(probe.data / "Logs", Path(out) / "app-logs", dirs_exist_ok=True)
        return probe.verdict()


def main(argv):
    """Parses `OUT MINUTES` and runs the probe."""
    if len(argv) != 2:
        print("usage: run.py OUT MINUTES", file=sys.stderr)
        return 2
    return run(argv[0], float(argv[1]))


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
