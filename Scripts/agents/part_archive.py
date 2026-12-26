"""Read the logs of a shared list's part without downloading its Xcode recordings (TL104).

GitHub keeps one ZIP per part. Let zipfile read its index and check the files it extracts, over a seekable source
that fetches only the ranges it needs. Adjacent files share a buffer, but a read never runs into a skipped bundle.
"""
import io
import os
import shutil
import zipfile
import zlib
from pathlib import Path, PurePosixPath

import shared_list

# Enough for a group of small logs in one call, and a bound on the size of any one transfer.
BLOCK_BYTES = 1024 * 1024
# ZIP APPNOTE 4.3.12 and 4.3.16. Even a single file has a directory header before the end record.
DIRECTORY_HEADER_BYTES = 46
END_BYTES = 22


class _Ranges(io.RawIOBase):
    """A read-only file backed by fetch(start, stop), with a movable end for the buffer's read-ahead."""

    def __init__(self, size, fetch):
        """Get the end record and the ZIP64 locator together, staying within the smallest nonempty ZIP's index."""
        self.fetch, self.position = fetch, 0
        self.tail_start = max(0, size - END_BYTES - DIRECTORY_HEADER_BYTES)
        tail = self._fetch(self.tail_start, size)
        # GitHub's uploader sets no comment. Strip a short one if present, but never let zipfile search 64 KiB
        # backwards for a missing end record. That search can bring in a recording before we know where it is.
        # The comment length is the final two bytes of the fixed end record. Expose a comment-free view.
        signature = b"PK\x05\x06"
        start = tail.rfind(signature, 0, len(tail) - END_BYTES + len(signature))
        end = start + END_BYTES
        if start < 0 or end + int.from_bytes(tail[end - 2:end], "little") != len(tail):
            raise ValueError("missing ZIP end record or unexpected long archive comment")
        self.tail = tail[:end - 2] + b"\0\0"
        self.size = self.end = self.tail_start + len(self.tail)

    def _fetch(self, start, stop):
        """A short response is a broken transfer, even on the first read of the index."""
        data = self.fetch(start, stop)
        if len(data) != stop - start:
            raise ValueError(f"asked for {stop - start} bytes at {start}, received {len(data)}")
        return data

    def readable(self):
        """Allow BufferedReader to read from this source."""
        return True

    def seekable(self):
        """The server can start a read anywhere in the file."""
        return True

    def tell(self):
        """Where the next read will begin."""
        return self.position

    def seek(self, offset, whence=os.SEEK_SET):
        """A seek from the end counts from the end record, independent of the current read-ahead limit."""
        start = {os.SEEK_SET: 0, os.SEEK_CUR: self.position, os.SEEK_END: self.size}[whence]
        if start + offset < 0:
            raise OSError("seek before the start of the ZIP")
        self.position = start + offset
        return self.position

    def readinto(self, buffer):
        """Read at most one block. Serve the cached end of the index without fetching it a second time."""
        start = self.position
        stop = min(start + min(len(buffer), BLOCK_BYTES), self.end)
        if stop <= start:
            return 0
        if start >= self.tail_start:
            data = self.tail[start - self.tail_start:stop - self.tail_start]
        else:
            stop = min(stop, self.tail_start)
            data = self._fetch(start, stop)
        buffer[:len(data)] = data
        self.position = stop
        return len(data)


def _members(archive, recordings):
    """Return the wanted entries in file order and the offset of the next unwanted one after each.
    Walk backwards once so zipfile can read several adjacent logs with one request even when more recordings follow."""
    # zipfile has already read the central directory. It can hold thousands of Xcode file names.
    wanted, stop, has_recording = [], archive.start_dir, False
    for member in sorted(archive.infolist(), key=lambda entry: entry.header_offset, reverse=True):
        # zipfile truncates a name at NUL. Some versions read the last character unconditionally in is_dir().
        if not member.filename:
            raise ValueError("empty ZIP path")
        if member.is_dir():
            continue
        path = PurePosixPath(member.filename)
        bundle = any(piece.lower().endswith(".xcresult") for piece in path.parts)
        has_recording |= bundle
        if bundle != recordings:
            stop = member.header_offset
            continue
        if (path.is_absolute() or ".." in path.parts or "\\" in member.filename
                or str(path) != member.orig_filename or not path.name):
            raise ValueError(f"unsafe ZIP path: {member.filename!r}")
        # Older senders look for verdicts at every depth, including in a recording brought later.
        if path.name.lower() == shared_list.PART_FILE and len(path.parts) != 1:
            raise ValueError(f"unexpected nested {shared_list.PART_FILE}")
        wanted.append((member, stop))
    return reversed(wanted), has_recording


def unpack(folder, size, fetch, *, recordings=False):
    """Write just the logs, or just the .xcresult bundles, to a new scratch folder. Return whether the ZIP has a recording.
    Read each file to its end for the CRC check. Create regular files only, never links or replacements."""
    folder = Path(folder)
    folder.mkdir()
    source = _Ranges(size, fetch)
    try:
        with io.BufferedReader(source, BLOCK_BYTES) as stream, zipfile.ZipFile(stream) as archive:
            wanted, has_recording = _members(archive, recordings)
            for member, stop in wanted:
                source.end = stop
                target = folder / member.filename
                target.parent.mkdir(parents=True, exist_ok=True)
                with archive.open(member) as data, target.open("xb") as output:
                    shutil.copyfileobj(data, output)
            return has_recording
    except (zipfile.BadZipFile, EOFError, RuntimeError, zlib.error) as error:
        raise ValueError(f"could not read the results ZIP: {error}") from error
