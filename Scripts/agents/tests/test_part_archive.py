"""The logs of a shared list's part, with a recording before, between and after them (TL104)."""

import io
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import part_archive  # noqa: E402


class PartArchiveTests(unittest.TestCase):
    """An in-memory server keeps every range, including reads that zipfile makes for its index."""

    def setUp(self):
        """Give each extraction an empty folder and start with no bytes transferred."""
        scratch = tempfile.TemporaryDirectory()
        self.addCleanup(scratch.cleanup)
        self.folder, self.reads = Path(scratch.name), []

    def pack(self, files, comment=b""):
        """Store the recording uncompressed so its first and last byte in the ZIP are known exactly."""
        stream = io.BytesIO()
        with zipfile.ZipFile(stream, "w") as archive:
            archive.comment = comment
            for name, content in files.items():
                method = zipfile.ZIP_STORED if ".xcresult/" in name else zipfile.ZIP_DEFLATED
                archive.writestr(name, content, compress_type=method)
        self.data = stream.getvalue()

    def fetch(self, start, stop):
        """Answer a read of bytes [start, stop) and check the bounds of the request."""
        self.assertTrue(0 <= start < stop <= len(self.data), (start, stop, len(self.data)))
        self.reads.append((start, stop))
        return self.data[start:stop]

    def test_the_log_reader_never_asks_for_recording_data_even_in_small_archives(self):
        """Check actual bytes on the wire, not just which files ended up on disk."""
        for size in (97, 2_000_000):
            with self.subTest(size=size):
                log = b"test output\n" * 300
                recordings = {"ios-unit-result.xcresult/Data/1": b"a" * size,
                              "result.first-try.xcresult/Data/2": b"b" * size,
                              "ios-ui-result.xcresult/Info.plist": b"c" * size}
                first, middle, last = recordings
                self.pack({first: recordings[first], "part.json": b"{}", "part.log": log, middle: recordings[middle],
                           "ios-ui-summary.txt": b"FAILED\n", "probe/detail.log": log, last: recordings[last]})
                self.reads.clear()
                target = self.folder / str(size)
                self.assertTrue(part_archive.unpack(target, len(self.data), self.fetch))
                self.assertEqual((target / "part.log").read_bytes(), log)
                self.assertEqual((target / "part.json").read_bytes(), b"{}")
                self.assertEqual((target / "ios-ui-summary.txt").read_bytes(), b"FAILED\n")
                self.assertEqual((target / "probe/detail.log").read_bytes(), log)
                self.assertEqual(list(target.rglob("*.xcresult")), [])
                for payload in recordings.values():
                    at = self.data.index(payload)
                    self.assertTrue(all(stop <= at or start >= at + size for start, stop in self.reads), self.reads)
                self.assertLessEqual(len(self.reads), 6, "one request per group of logs after the index")

    def test_only_a_request_for_recordings_gets_the_bundles_and_it_reads_in_bounded_pieces(self):
        """A large bundle may have thousands of small members. It must not take a request for every file."""
        files = {f"result.xcresult/Data/{number}": b"binary\0" * 3000 for number in range(150)}
        self.pack({"part.json": b"{}", **files, "part.log": b"not part of the recording"})
        target = self.folder / "recordings"
        self.assertTrue(part_archive.unpack(target, len(self.data), self.fetch, recordings=True))
        self.assertFalse((target / "part.json").exists())
        self.assertFalse((target / "part.log").exists())
        for name, content in files.items():
            self.assertEqual((target / name).read_bytes(), content)
        self.assertLessEqual(max(stop - start for start, stop in self.reads), part_archive.BLOCK_BYTES)
        self.assertLess(len(self.reads), 15, self.reads)

    def test_a_trailing_comment_or_broken_end_cannot_trigger_a_scan_into_the_recording(self):
        """zipfile normally searches the last 64 KiB if the end record isn't in the last 22 bytes."""
        bundle = b"x" * 100_000
        for comment in (b"", b"zip comment", b"damaged", b"x" * 47):
            with self.subTest(comment=comment):
                self.pack({"part.json": b"{}", "result.xcresult/Data/1": bundle}, comment=comment)
                recording, index = self.data.index(bundle), self.data.index(b"PK\x01\x02")
                self.reads.clear()
                target = self.folder / str(len(comment))
                if comment == b"damaged":
                    self.data = self.data.replace(b"PK\x05\x06", b"gone")
                if comment == b"damaged" or len(comment) > part_archive.DIRECTORY_HEADER_BYTES:
                    with self.assertRaises(ValueError):
                        part_archive.unpack(target, len(self.data), self.fetch)
                else:
                    self.assertTrue(part_archive.unpack(target, len(self.data), self.fetch))
                    self.assertEqual((target / "part.json").read_bytes(), b"{}")
                self.assertTrue(all(end <= recording or start >= index for start, end in self.reads), self.reads)
                self.assertLessEqual(len(self.reads), 3, self.reads)

    def test_a_zip64_directory_still_finds_the_logs_before_the_recording(self):
        """Force a real ZIP64 end record and locator without allocating a large archive."""
        bundle = b"x" * 5000
        with mock.patch.object(zipfile, "ZIP64_LIMIT", 1000):
            self.pack({"part.json": b"{}", "result.xcresult/Data/1": bundle})
        self.assertIn(b"PK\x06\x06", self.data)
        target = self.folder / "zip64"
        self.assertTrue(part_archive.unpack(target, len(self.data), self.fetch))
        self.assertEqual((target / "part.json").read_bytes(), b"{}")
        start = self.data.index(bundle)
        self.assertTrue(all(b <= start or a >= start + len(bundle) for a, b in self.reads), self.reads)

    def test_an_archive_of_logs_alone_needs_no_recording(self):
        """Keep the old relative names and handle long deflated files and non-ASCII text."""
        self.pack({"part.log": b"one\n" * 100_000, "probe/résultats.txt": b"", "part.json": b"{}"})
        target = self.folder / "logs"
        self.assertFalse(part_archive.unpack(target, len(self.data), self.fetch))
        self.assertEqual((target / "part.log").read_bytes(), b"one\n" * 100_000)
        self.assertEqual((target / "probe/résultats.txt").stat().st_size, 0)

    def test_reading_the_last_log_does_not_download_the_zip_index_again(self):
        """An Xcode bundle's thousands of file names can take much longer to transfer than the logs."""
        files = {f"result.xcresult/Data/{number}": b"x" for number in range(300)}
        self.pack({**files, "part.log": b"done", "part.json": b"{}"})
        part_archive.unpack(self.folder / "logs", len(self.data), self.fetch)
        # The first central directory entry comes right after the last log.
        index = self.data.index(b"PK\x01\x02")
        self.assertEqual(sum(start <= index < stop for start, stop in self.reads), 1, self.reads)

    def test_a_streamed_zip_with_data_descriptors_and_a_zip64_header(self):
        """An uploader may not know a member's length when it writes the local header."""
        class Stream(io.BytesIO):
            """A ZIP writer cannot go back to update the sizes once it has sent them."""

            def seek(self, *args):
                """Make zipfile write the final sizes after the data instead."""
                raise io.UnsupportedOperation("stream")

        stream = Stream()
        with zipfile.ZipFile(stream, "w", zipfile.ZIP_DEFLATED) as archive:
            with archive.open("part.log", "w", force_zip64=True) as log:
                log.write(b"log of the job")
            archive.writestr("result.xcresult/Data/1", b"recording")
            archive.writestr("part.json", b"{}")
        self.data = stream.getvalue()
        target = self.folder / "streamed"
        self.assertTrue(part_archive.unpack(target, len(self.data), self.fetch))
        self.assertEqual((target / "part.log").read_bytes(), b"log of the job")
        self.assertEqual((target / "part.json").read_bytes(), b"{}")

    def test_the_recordings_crc_is_only_checked_when_requested(self):
        """Damage in a recording cannot lose the verdict. A recording we do bring must be intact."""
        self.pack({"part.json": b"{}", "result.xcresult/data": b"intact"})
        self.data = self.data.replace(b"intact", b"broken")
        self.assertTrue(part_archive.unpack(self.folder / "logs", len(self.data), self.fetch))
        with self.assertRaisesRegex(ValueError, "CRC"):
            part_archive.unpack(self.folder / "bad", len(self.data), self.fetch, recordings=True)

    def test_a_short_read_or_a_server_ignoring_range_is_an_error(self):
        """A server that disregards a range cannot silently substitute a whole ZIP."""
        self.pack({"part.json": b"{}", "result.xcresult/data": b"x" * 100_000})
        for name, read in (("short", lambda a, b: self.data[a:b-1]), ("whole", lambda a, b: self.data)):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "bytes"):
                part_archive.unpack(self.folder / name, len(self.data), read)

    def test_an_unsafe_member_cannot_escape_the_results_folder(self):
        """Reject unsafe paths even when they look like logs or like something inside a result bundle."""
        for index, member in enumerate(("../outside.log", "a/../../outside.log", "/outside.log", r"..\outside.log",
                                        "result.xcresult/../../outside.log")):
            self.pack({member: b"unsafe"})
            with self.subTest(member=member), self.assertRaisesRegex(ValueError, "path"):
                part_archive.unpack(self.folder / str(index), len(self.data), self.fetch, recordings=".xcresult" in member)
            self.assertFalse((self.folder / "outside.log").exists())


if __name__ == "__main__":
    unittest.main()
