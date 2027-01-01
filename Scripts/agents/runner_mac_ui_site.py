"""runner_mac_ui_site.py: what the Mac's screen walks (TextMouthMacUITests/ScreenWalk.swift) open that is no sample of TestData:
a small web site with a feed, served on the runner itself, and an archive of several books.

runner_mac_ui.py makes both on a GitHub runner and tells the tests where they are. The site answers on 127.0.0.1 alone, on a port
that the system picks, for as long as the script runs.

Python 3 standard library only, and importing it leaves no __pycache__ folder.
"""
import sys
import threading
import zipfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

# Importing this module must leave no __pycache__ folder in the repository.
sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[2]
SAMPLES = ROOT / "TestData" / "format-samples"
# The site's pages, each with its type. {site} in one stands for the address that serves it.
PAGES = ROOT / "Scripts" / "agents" / "mac-ui" / "site"
TYPES = {"feed.xml": "application/rss+xml", "feeds.html": "text/html; charset=utf-8"}
PLACEHOLDER = b"{site}"
# The sound of each episode.
EPISODE = ("tone.wav", SAMPLES / "m3u" / "tone1.wav", "audio/x-wav")
# The archive, and the books in it: an import of more than one asks for a folder.
ARCHIVE = "SeveralBooks.zip"
ARCHIVED = (SAMPLES / "brf" / "pride-and-prejudice-ch1.txt", SAMPLES / "brf" / "grade2-short.txt")


def contents(address):
    """What the site at `address` serves, by path: (type, bytes)."""
    served = {name: (kind, (PAGES / name).read_bytes().replace(PLACEHOLDER, address.encode())) for name, kind in TYPES.items()}
    name, sound, kind = EPISODE
    return {**served, name: (kind, sound.read_bytes())}


class Handler(BaseHTTPRequestHandler):
    """Answers a request for one of the site's pages, and 404 for anything else."""

    def do_GET(self):
        """Sends the page that the path names, whatever its query says."""
        found = self.server.contents.get(self.path.lstrip("/").partition("?")[0])
        if not found:
            return self.send_error(404)
        kind, body = found
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        """Says nothing: the log is the tests'."""


def serve():
    """Starts the site; returns (the server, whose `shutdown` ends it, and the site's address)."""
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    address = f"http://127.0.0.1:{server.server_port}"
    server.contents = contents(address)
    # It looks for the end twenty times a second, so that ending it takes no half second.
    threading.Thread(target=server.serve_forever, args=(0.05,), daemon=True).start()
    return server, address


def write_archive(folder):
    """Writes the archive of several books into `folder`."""
    with zipfile.ZipFile(Path(folder) / ARCHIVE, "w") as archive:
        for book in ARCHIVED:
            archive.write(book, book.name)
