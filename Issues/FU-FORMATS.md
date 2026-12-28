---
id: FU-FORMATS
title: Smaller leftovers of the November 15 format branches
kind: follow-up
status: open
priority: P2
platform: both
assignee: phoneformats
created: 2026-11-15
updated: 2026-11-18
found-by: orchestrator
branch: phone/own-lossless
merged:
reason:
related:
docs:
labels:
---

## Description

**FU-FORMATS — Smaller leftovers of the November 15 format branches.** `pageimages`: pictures over 24 megapixels, and WebP and GIF pages, are refused rather than scaled or read; `mp3render`: the edits preview still decodes through the composition, not the per-stretch readers the render now uses; the iPhone refuses TTA, WavPack, and Monkey's Audio at import (`PhoneImportRefusal.refuseConversion`; its Info.plist declares none), though their readers compile into it, so the own readers could let it take them. Each item's report is in `build/orchestrator/nov15/`.

## Comments

### 2026-11-16, issuelib, 1 line

Moved from TODO-2026-09-04.md, line 5442 of the version this import read, where it was an open item; the description is its text as it was.

### 2026-11-18, phoneformats, 1 line

Item 3 done on phone/own-lossless (0b224037b): the iPhone imports TTA, WavPack, and Monkey's Audio through the shared own-reader path, its refusal lifted for them only, document type offered. Train 1118-0431: Mac 3133 run, 11 skipped, 0 failures; iPhone 2528 run, 1 skipped, 0 failures; app 16,079,041 -> 16,095,505 bytes. Items 1 and 2 remain.

### 2026-12-26, neon-triage, at efb3a92ad (main), 1 line

Compared with the code on December 26, 2026 (0.6.14 and what has joined for 0.6.15), and not checked by anyone else. Done: item 3 — iPhone imports True Audio (`.tta`), WavPack (`.wv`), and Monkey's Audio (`.ape`) through the shared own-reader path (commit `6a43a9503`). Left: item 1 (pictures over 24 MP, WebP, and GIF pages in `pageimages`) and item 2 (`mp3render` edits preview still decoding through the composition).

### 2026-12-27, orchestrator, at 5c296cd56 (main), 5 lines

Looked through again on December 27, 2026, with the leftovers of the document formats (joined for 0.6.17).

- Item 1: pictures of up to 100 megapixels are read, at a scale that the device can hold, and WebP and GIF pages inside a comic or a ZIP of pictures are read too. Only a WebP or GIF file opened by itself is still refused.
- Item 2 is as it was: the preview of changes in the audio editor decodes through the composition (`AVMutableComposition`), not through the readers that the export uses.
- Item 3 is done.
