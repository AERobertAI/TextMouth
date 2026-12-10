---
id: DOC07
title: testing-iphone.md gives a stale count of the Mac test files the iPhone shares
kind: docs
status: done
priority: P3
platform: iphone
assignee:
created: 2026-12-10
updated: 2026-12-10
found-by: fu49check
branch:
merged: f36294265
reason:
related: FU49
docs:
labels:
---

## Description

Found by fu49check on December 10, 2026: `docs/developer/testing-iphone.md` says the iPhone's unit bundle compiles "189" Mac test files. `project.yml` lists 296 on main, and 298 with FU49.

Wanted: the page says how to count them (for example, the shared files listed under `TextMouthIOSTests` in `project.yml`) rather than a number that goes stale, or gives the current number with the date it was counted.

## Comments

### 2026-12-10, orchestrator, 1 line

Closed as done: merged in f36294265.
