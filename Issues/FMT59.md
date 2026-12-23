---
id: FMT59
title: Flat OpenDocument text (.fodt)
kind: format
status: done
priority: P2
platform: both
assignee: fb2
created: 2026-11-29
updated: 2026-12-23
found-by: orchestrator
branch: formats/fb2-fodt
merged: dfe1e685a
reason:
related:
docs:
labels:
---

## Description

User, Nov 29 (question 41): yes, a small follow-up; the flat spreadsheet and presentation forms are read already.

## Comments

### 2026-12-21, fb2, 5 lines

Built on `formats/fb2-fodt`, for both apps.

- `ODTDocumentReader` reads a flat file as it reads a package's parts, through the same limits. The file's first bytes, not its name, tell the two apart.
- A flat file without a text body, such as a flat spreadsheet under this name, is refused as an unreadable OpenDocument text.
- Tests: `FlatODTReaderTests` (host-free) and `FlatODTImportTests`.

### 2026-12-23, orchestrator, 1 line

Closed as done: merged in dfe1e685a.
