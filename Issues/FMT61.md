---
id: FMT61
title: tar, .tar.gz, .tgz, .tar.bz2, .tar.xz, and single .gz/.bz2/.xz files; .cbt comics
kind: format
status: done
priority: P2
platform: both
assignee:
created: 2026-11-29
updated: 2026-11-30
found-by: orchestrator
branch:
merged: 5cc7734b9
reason:
related:
docs:
labels:
---

## Description

User, Nov 29: support tar and gzip as another container and compression format, after 7z (FMT60) is done.

Plan: TextMouth's own tar reader (ustar, pax and GNU long names; 512-byte headers; links and devices skipped), behind the `OwnArchive` protocol that formats/7z adds, so tar takes the RAR/7z paths (stand-in, batch, tracks, FR66's large-collection path). Decompression from the system on both apps: gzip by zlib (`inflateInit2` with gzip framing, multi-member), bzip2 by libbz2 (already used by packs and 7z), xz by the Compression framework's LZMA or 7z's LZMA2 decoder (an xz block is LZMA2). A compressed tar is solid, so it is read once into the stand-in, not per page. A single compressed file (book.epub.gz, notes.txt.xz) is unpacked and imported as what it holds. No passwords in these formats. Hostile-input rules as rar-shared.md: capped header sizes, sizes checked, names that escape refused, CRC32 of gzip and xz checked. Estimated 500 to 800 lines of Swift plus tests; fixtures made with Python's tarfile/gzip/bz2/lzma modules.

## Comments

### 2026-11-30, orchestrator, 1 line

Closed as done: merged in 5cc7734b9.
