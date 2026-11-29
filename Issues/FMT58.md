---
id: FMT58
title: RAR archives (3, 4, and 5), passwords included, ported from rardecode
kind: format
status: done
priority: P2
platform: both
assignee:
created: 2026-11-26
updated: 2026-11-29
found-by: the user, November 26
branch:
merged: ed7df22d8
reason:
related: FR41
docs:
labels: release-0-7-0
---

## Description

research/RARDECODE-2026-11-26.md: rardecode (BSD 2-clause, Go) is the only option that opens encrypted RAR 3/4 and 5; libarchive's RAR readers refuse encryption. Its commit messages cite UnRAR's source, so it was written with UnRAR in view (question 4 of humanQuestions/2026-11-26.md). Recommended: its choice B, RAR 3, 4, and 5 with the standard filters and passwords, about 3,100 lines of Swift and 95 to 185 KB in each app; PPMd and the VM only if real books need them; a corpus from libarchive's and SharpCompress's encrypted samples. The user put RAR in 0.7.0, with the sheets and decks formats.

## Comments

### 2026-11-28, orchestrator, 1 line

User, Nov 28: wait on RAR for now; when it starts, port rardecode to Swift as planned, combining it with bitplane/rars as a reference for what rardecode lacks (RAR 1.5, BLAKE2sp, the wrong-password signal) and using rars' freely licensed sample archives as the test corpus (not SFXSRC.EXE). Never link the rars crate. Research: research/RARS-2026-11-28.md.

### 2026-11-29, orchestrator, 1 line

User, Nov 29 (question 43): yes, ship UnRAR's licence paragraph rather than drop RAR if a source derives from UnRAR, with a lawyer's read before 0.7.0.

### 2026-11-29, orchestrator, 1 line

User, Nov 29: start the Swift port today (read, decompress, passwords), lean, clean, and safe. Fable agents rarcore (formats/rar: container, crypto, BLAKE2sp, RAR 5, import and password flow) and rarlegacy (formats/rar-legacy: PPMd, RAR 3 VM and filters, RAR 2.9/2.x/1.5 LZ) build it; Opus and Sonnet agents then wait on GitHub, test, and fix.

### 2026-11-29, orchestrator, 1 line

User, Nov 29: question 3 ("Comic Book Archive (CBZ)" naming CBR too): no change for now. Questions 1 and 2 became the two new feature issues filed today (protected collections; large RAR collections).

### 2026-11-29, orchestrator, 1 line

Closed as done: merged in ed7df22d8.
