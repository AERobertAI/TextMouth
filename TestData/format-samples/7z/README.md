# 7z samples (FMT60)

Archives and raw streams for the 7z reader's tests.
TextMouth never runs 7-Zip: each file is copied unchanged from libarchive's own tests, which 7-Zip wrote, or made here by `Scripts/make-7z-samples.py` with macOS's `/usr/bin/tar` (libarchive's writer) or Python's `lzma` module.
`SevenZipCorpusTests` unpacks every member and checks its size and CRC32 against the archive's own record; `SevenZipDecoderTests` checks each raw stream against `raw/streams.tsv`.
Each row's size and SHA-256 are in `../samples.tsv`.

- libarchive: <https://github.com/libarchive/libarchive>, `libarchive/test/test_read_format_7zip_*.7z.uu` of version 3.7.7, uudecoded, BSD-2-Clause; the passwords are the ones its test sources name.
- Made here: CC0-1.0.

| File | Source | Licence | Password | Holds |
|---|---|---|---|---|
| `libarchive-copy.7z` | libarchive `test_read_format_7zip_copy.7z.uu` | BSD-2-Clause (libarchive) | none | stored (Copy), one file |
| `libarchive-copy_2.7z` | libarchive `test_read_format_7zip_copy_2.7z.uu` | BSD-2-Clause (libarchive) | none | stored, several files and folders |
| `libarchive-lzma1.7z` | libarchive `test_read_format_7zip_lzma1.7z.uu` | BSD-2-Clause (libarchive) | none | LZMA |
| `libarchive-lzma1_2.7z` | libarchive `test_read_format_7zip_lzma1_2.7z.uu` | BSD-2-Clause (libarchive) | none | LZMA, several files |
| `libarchive-lzma2.7z` | libarchive `test_read_format_7zip_lzma2.7z.uu` | BSD-2-Clause (libarchive) | none | LZMA2 |
| `libarchive-lzma1_lzma2.7z` | libarchive `test_read_format_7zip_lzma1_lzma2.7z.uu` | BSD-2-Clause (libarchive) | none | LZMA and LZMA2 folders in one archive |
| `libarchive-bzip2.7z` | libarchive `test_read_format_7zip_bzip2.7z.uu` | BSD-2-Clause (libarchive) | none | BZip2 |
| `libarchive-deflate.7z` | libarchive `test_read_format_7zip_deflate.7z.uu` | BSD-2-Clause (libarchive) | none | Deflate |
| `libarchive-ppmd.7z` | libarchive `test_read_format_7zip_ppmd.7z.uu` | BSD-2-Clause (libarchive) | none | PPMd, a 102,400-byte file |
| `libarchive-delta_lzma1.7z` | libarchive `test_read_format_7zip_delta_lzma1.7z.uu` | BSD-2-Clause (libarchive) | none | delta filter (distance 1) and LZMA |
| `libarchive-delta4_lzma2.7z` | libarchive `test_read_format_7zip_delta4_lzma2.7z.uu` | BSD-2-Clause (libarchive) | none | delta filter (distance 4) and LZMA2 |
| `libarchive-bcj_lzma1.7z` | libarchive `test_read_format_7zip_bcj_lzma1.7z.uu` | BSD-2-Clause (libarchive) | none | BCJ (x86) filter and LZMA: an x86 executable |
| `libarchive-bcj_lzma2.7z` | libarchive `test_read_format_7zip_bcj_lzma2.7z.uu` | BSD-2-Clause (libarchive) | none | BCJ and LZMA2 |
| `libarchive-bcj_copy.7z` | libarchive `test_read_format_7zip_bcj_copy.7z.uu` | BSD-2-Clause (libarchive) | none | BCJ over stored bytes |
| `libarchive-bcj2_lzma1_1.7z` | libarchive `test_read_format_7zip_bcj2_lzma1_1.7z.uu` | BSD-2-Clause (libarchive) | none | BCJ2 over three LZMA streams |
| `libarchive-bcj2_lzma2_2.7z` | libarchive `test_read_format_7zip_bcj2_lzma2_2.7z.uu` | BSD-2-Clause (libarchive) | none | BCJ2 with LZMA2 |
| `libarchive-bcj2_copy_1.7z` | libarchive `test_read_format_7zip_bcj2_copy_1.7z.uu` | BSD-2-Clause (libarchive) | none | BCJ2 over stored streams |
| `libarchive-bcj2_deflate.7z` | libarchive `test_read_format_7zip_bcj2_deflate.7z.uu` | BSD-2-Clause (libarchive) | none | BCJ2 over Deflate |
| `libarchive-bcj2_bzip2.7z` | libarchive `test_read_format_7zip_bcj2_bzip2.7z.uu` | BSD-2-Clause (libarchive) | none | BCJ2 over BZip2 |
| `libarchive-lzma2_arm.7z` | libarchive `test_read_format_7zip_lzma2_arm.7z.uu` | BSD-2-Clause (libarchive) | none | ARM filter and LZMA2 |
| `libarchive-lzma2_arm64.7z` | libarchive `test_read_format_7zip_lzma2_arm64.7z.uu` | BSD-2-Clause (libarchive) | none | ARM64 filter and LZMA2 |
| `libarchive-deflate_arm64.7z` | libarchive `test_read_format_7zip_deflate_arm64.7z.uu` | BSD-2-Clause (libarchive) | none | ARM64 filter and Deflate |
| `libarchive-encryption.7z` | libarchive `test_read_format_7zip_encryption.7z.uu` | BSD-2-Clause (libarchive) | 12345678 | one file encrypted with 7zAES |
| `libarchive-encryption_header.7z` | libarchive `test_read_format_7zip_encryption_header.7z.uu` | BSD-2-Clause (libarchive) | 12345678 | encrypted header and file |
| `libarchive-encryption_partially.7z` | libarchive `test_read_format_7zip_encryption_partially.7z.uu` | BSD-2-Clause (libarchive) | 12345678 | one plain file and one encrypted |
| `libarchive-empty_archive.7z` | libarchive `test_read_format_7zip_empty_archive.7z.uu` | BSD-2-Clause (libarchive) | none | no members and no header |
| `libarchive-empty_file.7z` | libarchive `test_read_format_7zip_empty_file.7z.uu` | BSD-2-Clause (libarchive) | none | one empty file |
| `libarchive-extract_second.7z` | libarchive `test_read_format_7zip_extract_second.7z.uu` | BSD-2-Clause (libarchive) | none | solid: the second file is read after the first is passed over |
| `libarchive-symbolic_name.7z` | libarchive `test_read_format_7zip_symbolic_name.7z.uu` | BSD-2-Clause (libarchive) | none | a file and a symbolic link to it |
| `libarchive-win_attrib.7z` | libarchive `test_read_format_7zip_win_attrib.7z.uu` | BSD-2-Clause (libarchive) | none | folders and files by Windows attributes |
| `libarchive-packinfo_digests.7z` | libarchive `test_read_format_7zip_packinfo_digests.7z.uu` | BSD-2-Clause (libarchive) | none | CRC32s kept for the packed streams, which are passed over |
| `libarchive-zstd.7z` | libarchive `test_read_format_7zip_zstd.7z.uu` | BSD-2-Clause (libarchive) | none | Zstandard (7-Zip-zstd's method 04 F7 11 01): four files, each a folder of its own |
| `libarchive-malformed.7z` | libarchive `test_read_format_7zip_malformed.7z.uu` | BSD-2-Clause (libarchive) | none | damaged on purpose (a fuzzing find) |
| `libarchive-malformed2.7z` | libarchive `test_read_format_7zip_malformed2.7z.uu` | BSD-2-Clause (libarchive) | none | damaged on purpose (a fuzzing find) |
| `tar-copy.7z` | made here | CC0-1.0 | none | solid, copy: alpha.txt 5,000 bytes, beta.txt 40,000, empty.txt, sub/gamma.bin 3,000, sub/delta.txt 720 ("Line one", "Line two" forty times), and the folder sub |
| `tar-deflate.7z` | made here | CC0-1.0 | none | solid, deflate: alpha.txt 5,000 bytes, beta.txt 40,000, empty.txt, sub/gamma.bin 3,000, sub/delta.txt 720 ("Line one", "Line two" forty times), and the folder sub |
| `tar-bzip2.7z` | made here | CC0-1.0 | none | solid, bzip2: alpha.txt 5,000 bytes, beta.txt 40,000, empty.txt, sub/gamma.bin 3,000, sub/delta.txt 720 ("Line one", "Line two" forty times), and the folder sub |
| `tar-lzma1.7z` | made here | CC0-1.0 | none | solid, lzma1: alpha.txt 5,000 bytes, beta.txt 40,000, empty.txt, sub/gamma.bin 3,000, sub/delta.txt 720 ("Line one", "Line two" forty times), and the folder sub |
| `tar-lzma2.7z` | made here | CC0-1.0 | none | solid, lzma2: alpha.txt 5,000 bytes, beta.txt 40,000, empty.txt, sub/gamma.bin 3,000, sub/delta.txt 720 ("Line one", "Line two" forty times), and the folder sub |
| `tar-ppmd.7z` | made here | CC0-1.0 | none | solid, ppmd: alpha.txt 5,000 bytes, beta.txt 40,000, empty.txt, sub/gamma.bin 3,000, sub/delta.txt 720 ("Line one", "Line two" forty times), and the folder sub |
| `harbour-notices.cb7` | made here | CC0-1.0 | none | the .cbz sample as a 7z comic: page-002.png, ComicInfo.xml, page-001.png in that order, LZMA2, solid |
| `two-books.7z` | made here | CC0-1.0 | none | a batch: Books/first.txt, Books/second.md, and Books/notes.dat, which is no book |
| `raw/arm-lzma2.bin` | made here | CC0-1.0 | none | a raw stream (raw/streams.tsv says of what) |
| `raw/delta3-lzma2.bin` | made here | CC0-1.0 | none | a raw stream (raw/streams.tsv says of what) |
| `raw/lzma-far-match.bin` | made here | CC0-1.0 | none | a raw stream (raw/streams.tsv says of what) |
| `raw/lzma-lc0-lp2-pb0.bin` | made here | CC0-1.0 | none | a raw stream (raw/streams.tsv says of what) |
| `raw/lzma-lc1-lp3-pb4.bin` | made here | CC0-1.0 | none | a raw stream (raw/streams.tsv says of what) |
| `raw/lzma-text.bin` | made here | CC0-1.0 | none | a raw stream (raw/streams.tsv says of what) |
| `raw/lzma2-every-chunk.bin` | made here | CC0-1.0 | none | a raw stream (raw/streams.tsv says of what) |
| `raw/lzma2-stored-first.bin` | made here | CC0-1.0 | none | a raw stream (raw/streams.tsv says of what) |
| `raw/streams.tsv` | made here | CC0-1.0 | none | the list of the raw streams |
| `raw/x86-lzma2.bin` | made here | CC0-1.0 | none | a raw stream (raw/streams.tsv says of what) |
