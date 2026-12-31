---
id: DOC09
title: The workflow comment overstates the number of static Mac test exclusions
kind: docs
status: open
priority: P3
platform: mac
assignee:
created: 2026-12-31
updated: 2026-12-31
found-by: audit-tools
branch:
merged:
reason:
related:
docs:
labels: audit-2026-12-31
---

## Description

`.github/workflows/check.yml:19` says 103. `Scripts/agents/runner-skips.conf` and the current inventory have 23 named methods and one class with a single method, 24 in 11 classes. `docs/developer/testing-github.md:209` describes the selectors correctly. Separate static exclusions from dynamic skips. This is documentation only.

Reviewed on `c205fd725`. See board 12526.

## Comments
