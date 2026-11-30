---
id: FMT60
title: 7z archives and .cb7 comics, passwords included, with TextMouth's own reader
kind: format
status: done
priority: P2
platform: both
assignee:
created: 2026-11-29
updated: 2026-11-29
found-by: orchestrator
branch:
merged: ca477330e
reason:
related:
docs:
labels: release-0-7-0
---

## Description

User, Nov 26 (FR41 comment): "0.6.x finishes passwords, 7z included": 7z with TextMouth's own reader and its password scheme. Not built yet.

Notes (Nov 29): 7-Zip's LZMA SDK and 7zFormat.txt are public domain, so the format is licence-clean (unlike RAR). Much can be shared: PPMd variant H from the RAR port (formats/rar-legacy), zlib for Deflate, CommonCrypto for AES-256 and SHA-256 (the key is SHA-256 iterated over salt and UTF-16LE password), the password flow of FR41 and the stand-in idea of the RAR import. New: LZMA/LZMA2 raw streams, BCJ/BCJ2 and delta filters, BZip2 if wanted, the 7z header (possibly LZMA-packed and AES-encrypted names). Also .cb7 comics.

## Comments

### 2026-11-29, orchestrator, 1 line

User, Nov 29 (questions 6-8): Deflate64/Zstandard refused for now, Zstandard wanted later; .cb7 unlock to plain ZIP kept; rename the RAR-named shared types once both are on main.

### 2026-11-29, orchestrator, 1 line

Closed as done: merged in ca477330e.
