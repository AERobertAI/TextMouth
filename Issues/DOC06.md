---
id: DOC06
title: Three older docs errors: the iPhone's interface test count, Go to View's default, Reload from Web in Book Actions
kind: docs
status: done
priority: P3
platform: both
assignee:
created: 2026-12-08
updated: 2026-12-27
found-by: docscheck
branch:
merged: 87c8dc50d
reason:
related:
docs:
labels:
---

## Description

Three errors in pages older than the 0.6.6 docs, which docscheck found while checking them on December 8 (not fixed there, being outside its pages):
- `docs/developer/testing-iphone.md` says the iPhone's interface tests number 37; docscheck counted 67 in 17 files, and three of its class counts are off.
- `docs/architecture/state/preferences-shortcuts.md` leaves Go to View out of the list of actions that work in readers by default.
- `docs/user/reader-on-iphone.md` doesn't mention Reload from Web in Book Actions.

Each to be checked against the code on main before it is changed.

## Comments

### 2026-12-26, neon-triage, at efb3a92ad (main), 1 line

Compared with the code on December 26, 2026 (0.6.14 and what has joined for 0.6.15), and not checked by anyone else. Done: `docs/developer/testing-iphone.md` no longer states the stale count of 37 interface tests (updated in commits `ac1c45cb7` and `1ef9ced3b`), and `docs/user/reader-on-iphone.md` mentions Reload from Web in Book Actions (commit `772d33bc6`). Left: `docs/architecture/state/preferences-shortcuts.md` still omits Go to View from the list of actions that work in readers by default.

### 2026-12-27, orchestrator, 1 line

Closed as done: merged in 87c8dc50d.
