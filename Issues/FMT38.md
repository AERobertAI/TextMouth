---
id: FMT38
title: OPML folders
kind: format
status: done
priority: P2
platform: mac
assignee:
created: 2026-10-17
updated: 2026-12-27
found-by: the research of 2026-10-17
branch:
merged: 87c8dc50d
reason:
related:
docs:
labels:
---

## Description

**FMT38 — OPML folders.** Difficulty M · Impact 2 · OPML import and export already work, flat and without duplicates; folder outlines, which Overcast, Pocket Casts, and Apple write, are dropped. Keep them as the feed folder each feed goes into, and write them on export (question 14); this needs a group on each feed. About 200 lines plus tests. Sample: opml/subscriptions.opml (nested folders, duplicates, capitals, a link outline, accents, CJK).

## Comments

### 2026-11-16, issuelib, 1 line

Moved from TODO-2026-09-04.md, line 5871 of the version this import read, where it was an open item; the description is its text as it was.

### 2026-12-27, orchestrator, 1 line

Closed as done: merged in 87c8dc50d.
