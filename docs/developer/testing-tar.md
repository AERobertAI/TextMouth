# Tests of the tar and Zstandard readers
<!-- id: tar-zstd-reader-tests; keys: FMT61, FMT62, tar, zstd, gzip, bzip2, xz, hostile bytes; src: Scripts/test/areas.conf, TextMouthProductionTests/TarArchiveTests.swift, TextMouthProductionTests/CompressedStreamTests.swift, TextMouthProductionTests/TarImportTests.swift, TextMouthProductionTests/TarHostileBytesTests.swift, TextMouthProductionTests/TarCorpusTests.swift, TextMouthProductionTests/TarTestSupport.swift -->

Part of [TextMouth's documentation](../../README.md).
The readers are described in [Imports: tar archives and compressed files](../architecture/state/imports-tar.md) and [Imports: Zstandard](../architecture/state/imports-zstd.md).

## The tar area
<!-- id: tar-area-tests; keys: tar area, run-area, TarSamples, TarArchiveTests, CompressedStreamTests, TarImportTests, TarCorpusTests; src: Scripts/test/areas.conf, TextMouthProductionTests/TarArchiveTests.swift, TextMouthProductionTests/CompressedStreamTests.swift, TextMouthProductionTests/TarImportTests.swift, TextMouthProductionTests/TarCorpusTests.swift, TextMouthProductionTests/TarTestSupport.swift -->

- The classes are in the `tar` area of `Scripts/test/areas.conf`.
  Run it with `python3 Scripts/test/run-area.py tar`, and ask for it by `--areas tar` in a train.
- `TarArchiveTests` holds the archive reader: ustar, pax, GNU, and v7 headers, base-256 sizes, the checksums, the zero block, the last of two members of one name, the limits, and what a file's first bytes and name say it is.
- `CompressedStreamTests` holds the seam: gzip, bzip2, xz, and Zstandard decode the same text in bounded pieces.
  It also holds every xz check kind and filter, every gzip header field, a block's declared sizes, and damage and truncation in each compression.
  The last cases are garbage after a stream, the dictionary cap, and the stream limit.
  Zstandard's own cases are a stream cut short and bytes after the last frame (garbage and zeros are refused, a skippable frame is not).
  They also cover a window past each app's cap (512 MB passes on the Mac and is refused on the iPhone; zstd's 2 GB window is refused on both), and a stream past its limit, refused before it is decoded whole.
- `TarCorpusTests` lists and unpacks every sample from libarchive's tests and checks that the compressed samples keep their members' checksums.
- `ZstdImportTests` (in the `zstd` area) is the app's half for Zstandard: the sentences, and the paths below.
  A `.tar.zst` of books (one frame, two frames after skippable ones, and the short name), a `.tzst` of tracks as one audiobook, and a `.txt.zst` alone as its book.
  A refused file adds nothing to the library: a wrong last checksum, a dictionary, a window past the Mac's cap, and an old format, each in its own words.
  A 7z archive of Zstandard members, one held to its declared size and its frames' checks, an encrypted folder decoded through the AES padding, and the memory the coder reserves.
- `TarImportTests` is the app's half, on the stand-in and the import paths: a .cbt comic, a compressed tar of books, of tracks, and one large enough to ask the Large Archive question, a name that climbs out, a file compressed alone, and a compressed file or tar inside a ZIP batch.
- `TarTestSupport` has `TarSamples`, which reads `TestData/format-samples/tar` and opens archives from bytes.
- TextMouth runs no tar, gzip, bzip2, or xz program: the samples are libarchive's (BSD) or made by `Scripts/make-tar-samples.py` with Python's standard library, and by hand where no module writes the form (a v7 header, an xz block with its sizes or the ARM64 filter).
  Run it as `python3 -I -B Scripts/make-tar-samples.py LIBARCHIVE_TESTS`, with a folder holding libarchive 3.7.7's `test_*.uu` files; it prints the rows for `samples.tsv`.
  The folder's README names every sample's source and licence.

## The zstd area
<!-- id: zstd-area-tests; keys: zstd area, ZstdSampleTests, ZstdFrameTests, ZstdImportTests, golden files, streams.tsv; src: Scripts/test/areas.conf, TextMouthProductionTests/ZstdSampleTests.swift, TextMouthProductionTests/ZstdFrameTests.swift, TextMouthProductionTests/ZstdEntropyTests.swift, TextMouthProductionTests/ZstdTestSupport.swift, TextMouthProductionTests/ZstdImportTests.swift, Scripts/make-zstd-samples.py, Scripts/make-tar-samples.py, TestData/format-samples/zstd/streams.tsv -->

- The classes are in the `zstd` area: the decoder, and `ZstdImportTests`, which reads Zstandard files through tar's paths and in 7z (see [The tar area](#the-tar-area)).
- `ZstdEntropyTests` holds the backward bitstream, the FSE and Huffman tables, and XXH64's published values.
- `ZstdFrameTests` holds frames and blocks: raw, RLE, and compressed blocks, the literals and sequences sections, repeated offsets, windows and limits, a dictionary, content sizes and checksums, and truncation at every block boundary.
  It also holds a stream of known size (`decodedSize`): it needs no larger window and may not pass its size, and it ends with the frame of its last byte (`hasReachedKnownEnd`).
- `ZstdSampleTests` decodes every sample in pieces of 1 byte up to the whole file and checks the size and SHA-256 that `streams.tsv` records, or the refusal it names.
  It includes zstd's golden decompression files and requires zstd's golden error files to be refused.
  `testDecodingSpeedOn100MBOfMixedText` reports a speed and checks nothing, since the hosted tests are built without optimization.
- The samples are zstd's own test files (BSD) or are made by `Scripts/make-zstd-samples.py` with Python 3.14's `compression.zstd`.
  Run it as `python3.14 -I -B Scripts/make-zstd-samples.py ZSTD_TESTS`, with a folder holding the three golden folders of zstd 1.5.7's tests.
- The tar folder has four Zstandard samples: `books.tar.zst`, `two-frames.tar.zst`, `tracks.tzst`, and `story.txt.zst`.
  `Scripts/make-tar-samples.py` makes them, run as `python3.14`, whose `compression.zstd` writes them.
  libarchive's `libarchive-test_compat_zstd_1.tar.zst` is read by `TarCorpusTests`, and its `libarchive-zstd.7z` is decoded by `SevenZipCorpusTests`.
  The folder's README names each sample's source.

## Hostile bytes
<!-- id: tar-zstd-hostile-bytes; keys: skipUnlessGitHubRunner, TarHostileBytesTests, ZstdHostileBytesTests, SevenZipHostileBytesTests, trap, fuzz; src: TextMouthProductionTests/TarHostileBytesTests.swift, TextMouthProductionTests/ZstdHostileBytesTests.swift, TextMouthProductionTests/SevenZipHostileBytesTests.swift, TextMouthProductionTests/HostedTestIsolationSupport.swift -->

- `TarHostileBytesTests`, `ZstdHostileBytesTests`, and `SevenZipHostileBytesTests` cut the samples at every length, change their bytes, and feed random bytes through every decoder and header reader, from a seeded generator, so each run is the same.
  The tar tests take Zstandard's starts (a frame with a checksum and a 2 MB window, and a skippable frame first), and the 7z tests chain the Zstandard coder alone and after BCJ.
  A reader must throw or return, and never trap, hang, or allocate what a file merely declares.
- Each test starts with `TestMachine.skipUnlessGitHubRunner`, so it runs on GitHub's runners only: an input that found a trap would end the test host, and on the Mac that is a crash report on the screen (see [A test that may crash the host](testing.md)).
  On the Mac they report as skipped.
