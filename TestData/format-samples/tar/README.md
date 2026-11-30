# tar samples (FMT61, FMT62)

Tar archives, compressed tar archives, and files compressed alone, for the tar reader's tests.
TextMouth runs no tar, gzip, bzip2, xz, or zstd program: each file is copied from libarchive's own tests, which other tar writers made, or made here by `Scripts/make-tar-samples.py` with Python's standard library alone (`tarfile`, `gzip`, `bz2`, `lzma`, `zlib`, `wave`, and Python 3.14's `compression.zstd`), and by hand where no module writes the form.
`TarCorpusTests` lists and unpacks every libarchive sample; `TarArchiveTests`, `CompressedStreamTests`, `TarImportTests`, and `ZstdImportTests` read the others.
Each row's size and SHA-256 are in `../samples.tsv`.

- libarchive: <https://github.com/libarchive/libarchive>, `libarchive/test/*.uu` of version 3.7.7, uudecoded, BSD-2-Clause.
- Made here: CC0-1.0. The comic's pages are those of `../cbz/harbour-notices.cbz`; the tracks are sine tones, never speech.

| File | Source | Licence | Holds |
|---|---|---|---|
| `appended.tar` | made here | CC0-1.0 | ustar: notes.txt twice ("old", then "new", as an archive appended to holds it) and other.txt |
| `arm.bin.xz` | made here | CC0-1.0 | 16,000 bytes of ARM branches compressed by xz behind the ARM filter with a start offset of 64 |
| `arm64.bin.xz` | made here | CC0-1.0 | 16,000 bytes of ARM64 branches behind the ARM64 filter (made by hand: no Python module writes it) |
| `base256.tar` | made here | CC0-1.0 | GNU tar: big-size.txt (5 bytes, "HELLO"), its size in base 256 as GNU tar writes sizes past 8 GB |
| `books-changed.tar.gz` | made here | CC0-1.0 | books.tar.gz with first.txt's word "first" in capitals, the same sizes: what a changed file decodes to |
| `books.tar.bz2` | made here | CC0-1.0 | a tar archive compressed by bzip2: Books/first.txt and Books/second.md, two books, and Books/readme.dat, which is none |
| `books.tar.gz` | made here | CC0-1.0 | a tar archive compressed by gzip: Books/first.txt and Books/second.md, two books, and Books/readme.dat, which is none |
| `books.tar.xz` | made here | CC0-1.0 | a tar archive compressed by xz (CRC64): Books/first.txt and Books/second.md, two books, and Books/readme.dat, which is none |
| `books.tar.zst` | made here | CC0-1.0 | a tar archive compressed by zstd (level 3, its size and a checksum in the frame): Books/first.txt and Books/second.md, two books, and Books/readme.dat, which is none |
| `check-crc32.txt.xz` | made here | CC0-1.0 | the same text compressed by xz, with check crc32 |
| `check-none.txt.xz` | made here | CC0-1.0 | the same text compressed by xz, with check none |
| `check-sha256.txt.xz` | made here | CC0-1.0 | the same text compressed by xz, with check sha256 |
| `delta.bin.xz` | made here | CC0-1.0 | 20,000 bytes of a sampled ramp compressed by xz behind the delta filter (distance 4) |
| `escape.tar` | made here | CC0-1.0 | ustar: inside.txt, and ../escape.txt, a name that climbs out |
| `fields.txt.gz` | made here | CC0-1.0 | the same text as a gzip member with FTEXT, FHCRC, FEXTRA, FNAME (fields.txt), and FCOMMENT |
| `gnu.tar` | made here | CC0-1.0 | GNU tar: a long name (L, 9 bytes), a symbolic link to a long target (K), after.txt (5 bytes), and an old GNU sparse member (S) whose map goes on in a block of its own, which is left out |
| `harbour-notices.cbt` | made here | CC0-1.0 | the .cbz sample's two pages and ComicInfo.xml as a tar archive, page 2 before page 1 |
| `libarchive-test_compat_bzip2_1.tbz` | libarchive `test_compat_bzip2_1.tbz.uu` | BSD-2-Clause (libarchive) | bzip2: a tar archive compressed by bzip2 |
| `libarchive-test_compat_bzip2_2.tbz` | libarchive `test_compat_bzip2_2.tbz.uu` | BSD-2-Clause (libarchive) | bzip2: a tar archive compressed by bzip2, followed by garbage |
| `libarchive-test_compat_gtar_1.tar` | libarchive `test_compat_gtar_1.tar.uu` | BSD-2-Clause (libarchive) | GNU tar: a long name and a long symbolic link target (L and K records) |
| `libarchive-test_compat_gtar_2.tar` | libarchive `test_compat_gtar_2.tar.uu` | BSD-2-Clause (libarchive) | GNU tar: a base-256 uid and an octal gid with no NUL |
| `libarchive-test_compat_gzip_1.tgz` | libarchive `test_compat_gzip_1.tgz.uu` | BSD-2-Clause (libarchive) | gzip: a tar archive compressed by gzip |
| `libarchive-test_compat_gzip_2.tgz` | libarchive `test_compat_gzip_2.tgz.uu` | BSD-2-Clause (libarchive) | gzip: a tar archive compressed by gzip, followed by garbage |
| `libarchive-test_compat_perl_archive_tar.tar` | libarchive `test_compat_perl_archive_tar.tar.uu` | BSD-2-Clause (libarchive) | Perl's Archive::Tar: one file, file1 |
| `libarchive-test_compat_plexus_archiver_tar.tar` | libarchive `test_compat_plexus_archiver_tar.tar.uu` | BSD-2-Clause (libarchive) | plexus-archiver 2.6.2: uid and gid fields of spaces only |
| `libarchive-test_compat_solaris_tar_acl.tar` | libarchive `test_compat_solaris_tar_acl.tar.uu` | BSD-2-Clause (libarchive) | Solaris tar: ACL records (type A) before a file |
| `libarchive-test_compat_star_acl_posix1e.tar` | libarchive `test_compat_star_acl_posix1e.tar.uu` | BSD-2-Clause (libarchive) | star: pax ACL records (SCHILY.acl) |
| `libarchive-test_compat_tar_directory_1.tar` | libarchive `test_compat_tar_directory_1.tar.uu` | BSD-2-Clause (libarchive) | old tar: a folder by its trailing slash with a size of 1 and no bytes, and a ustar folder |
| `libarchive-test_compat_tar_hardlink_1.tar` | libarchive `test_compat_tar_hardlink_1.tar.uu` | BSD-2-Clause (libarchive) | old tar: a file, then a hard link to it that gives a size but no bytes |
| `libarchive-test_compat_xz_1.txz` | libarchive `test_compat_xz_1.txz.uu` | BSD-2-Clause (libarchive) | xz: a tar archive compressed by xz |
| `libarchive-test_compat_zstd_1.tar.zst` | libarchive `test_compat_zstd_1.tar.zst.uu` | BSD-2-Clause (libarchive) | Zstandard: a tar archive compressed by zstd |
| `libarchive-test_read_format_tar_concatenated.tar` | libarchive `test_read_format_tar_concatenated.tar.uu` | BSD-2-Clause (libarchive) | two tar archives one after the other: only the first is read |
| `libarchive-test_read_format_tar_empty_filename.tar` | libarchive `test_read_format_tar_empty_filename.tar.uu` | BSD-2-Clause (libarchive) | ustar: a folder with an empty name |
| `libarchive-test_read_format_tar_invalid_pax_size.tar` | libarchive `test_read_format_tar_invalid_pax_size.tar.uu` | BSD-2-Clause (libarchive) | pax: a size record of a large negative value (a fuzzing find) |
| `pax.tar` | made here | CC0-1.0 | pax: a global header; a UTF-8 name of 160 characters (14 bytes); a symbolic link to a long target; sized.txt with a pax size record (10 bytes); and a pax GNU sparse member, which is left out |
| `sized.txt.xz` | made here | CC0-1.0 | the same text as an xz stream of two blocks whose headers declare both their sizes (made by hand) |
| `sparc.bin.xz` | made here | CC0-1.0 | bytes compressed by xz behind the SPARC filter, which is refused by name |
| `story.txt.bz2` | made here | CC0-1.0 | the same text compressed by bzip2 |
| `story.txt.gz` | made here | CC0-1.0 | one text file (3,001 bytes) compressed by gzip, its name in FNAME |
| `story.txt.xz` | made here | CC0-1.0 | the same text compressed by xz, with a CRC64 check |
| `story.txt.zst` | made here | CC0-1.0 | the same text compressed by zstd (level 19, its size and a checksum in the frame) |
| `tracks.tar.gz` | made here | CC0-1.0 | two half-second tones (440 and 660 Hz WAVE), an audiobook's tracks |
| `tracks.tzst` | made here | CC0-1.0 | the same tracks compressed by zstd as a stream, as tar --zstd writes: no size in the frame, a checksum |
| `two-members.tar.gz` | made here | CC0-1.0 | the books archive as two gzip members (RFC 1952: "a series of members") |
| `two-streams.tar.bz2` | made here | CC0-1.0 | the books archive as two bzip2 streams, as pbzip2 writes |
| `two-streams.tar.xz` | made here | CC0-1.0 | the books archive as two xz streams (CRC64, then CRC32), with stream padding between and after |
| `two-frames.tar.zst` | made here | CC0-1.0 | the books archive as two Zstandard frames, each after a skippable frame holding its size, as pzstd writes |
| `ustar.tar` | made here | CC0-1.0 | ustar: a folder, first.txt (40 bytes), second.md (37), an empty file, a symbolic and a hard link, a FIFO, a character and a block device, and deep.txt (11 bytes) under a name the prefix field continues |
| `v7.tar` | made here | CC0-1.0 | v7: a folder by its trailing slash, with a size of 1 and no bytes, and old.txt (7 bytes) |
| `x86-offset.bin.xz` | made here | CC0-1.0 | the same behind the BCJ x86 filter with a start offset of 256 |
| `x86.bin.xz` | made here | CC0-1.0 | 24,000 bytes of CALLs and JMPs compressed by xz behind the BCJ x86 filter |
