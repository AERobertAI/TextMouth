---
id: FMT62
title: Zstandard: .tar.zst, .tzst and .zst files, and 7z's Zstandard coder
kind: format
status: done
priority: P2
platform: both
assignee: zstd2
created: 2026-11-29
updated: 2026-11-30
found-by: orchestrator
branch: formats/zstd-wiring
merged: 23f1bae56
reason:
related: FMT61, FMT60
docs:
labels:
---

## Description

User, Nov 29: Zstandard "would be good to add later" (question 6). That evening they asked whether it should come with tar, and it was started beside FMT61.

**Phase 1, the decoder alone** (branch `formats/zstd`, agent zstd, Opus; tip 3ba33dd8a at handoff):
- TextMouth's own Swift decoder from RFC 8878 and zstd's BSD-licensed educational decoder, in `TextMouth/Parsers/Zstandard/`: 1,540 lines.
- About 42 KB per app at -Osize; 327 MB/s on mixed text.
- All of zstd's golden decompression files decode, and its golden error files are refused.
- A window over the caller's limit is refused before anything is allocated.
- Not read: frames that need a dictionary, the pre-1.0 formats, and windows over the cap.

**Phase 2, after FMT61 is on main:**
1. The spoken sentences, in 24 languages.
2. tar's stream seam for `.tar.zst`, `.tzst` and a single `.zst`, with the archive caps (1 GB on the Mac, 256 MB on the iPhone), and the document types.
3. A 7z coder for the 7-Zip-zstd fork's method 0x04F71101 (confirm the ID first); `libarchive-zstd.7z` becomes a decode test.
4. zstd's licence in both apps' credits (its text is in `Vendor/package-licenses/zstd`).
5. Import tests, and `--ios-size` on the last train.
6. Docs: `imports-zstd.md`, a testing section, `ARCHITECTURE.md`, and the third-party code page.

## Comments

### 2026-11-29, orchestrator, 1 line

zstdcheck (Fable, Nov 29) for phase 2: (1) a streaming caller holds a frame's last block before checksumMismatch can be thrown, so the importer must not commit a member until read(from:) returns its empty array; (2) streaming has no cap on decoded size (only the one-shot decode has outputLimit), so the archive entry limits must bound it; (3) the BSD notice ships in the same branch as the first caller, held by the licence tests; (4) fold zstdLittleEndian and ForwardBits (about 40 lines) into the shared readers. Phase 1 tip after the check: 8c3b38152.

### 2026-11-29, orchestrator, 1 line

Phase 1 merged 8b8b2d609 on Nov 29 (full suite 15471 tests, 177 skipped, 0 failures; iPhone 3883, 2 skipped, 0 failures). Its licence ships in both apps. Phase 2 (brief zstd2.md) starts once FMT61 is on main.

### 2026-11-30, zstd2, 1 line

zstd2 (Opus, Nov 30): phase 2 built on formats/zstd-wiring at edcfb8557, train requested 01:11 with --ios-size, handed off to the Fable checker. Built: ZstandardStream in tar's seam (windows held to 1 GB on the Mac, 256 MB on the iPhone; decoded size bounded by the stream limit; a bad checksum at the end refused at listing, so nothing is imported); .zst/.tzst read, out of RefusedFormatAdvice, document types in both apps; 7z method 04 F7 11 01 (confirmed by DOC/Methods.txt and libarchive's reader) as SevenZipZstdStream, held to its coder's size; ZstdError's words, two new lines (zstd.needsDictionary, zstd.oldFormat) in 24 languages; one shared little-endian reader (checker note 4); zstd's licence in BundledLicenseIOSTests. Not type-checked here: the resource guard named a disk shortfall; light probes of every archive parser with OwnArchive.swift passed for the Mac and iPhone SDKs, and 62 stream, corpus, and decoder tests passed in a scratch runner.

### 2026-11-30, orchestrator, 1 line

Closed as done: merged in 23f1bae56.
