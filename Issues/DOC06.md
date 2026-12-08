---
id: DOC06
title: Three older docs errors: the iPhone's interface test count, Go to View's default, Reload from Web in Book Actions
kind: docs
status: open
priority: P3
platform: both
assignee:
created: 2026-12-08
updated: 2026-12-08
found-by: docscheck
branch:
merged:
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
