---
id: DOC05
title: Describe the re-run of lost jobs, and split testing-github.md before it passes its size limit
kind: docs
status: open
priority: P3
platform: both
assignee:
created: 2026-11-30
updated: 2026-11-30
found-by: x27review
branch:
merged:
reason:
related: TL26
docs:
labels:
---

## Description

Since TL26, a train or suite re-runs once the jobs GitHub gave no runner: `github_run.rerun_lost_jobs`, now switched on by `overwrite: true` on every artifact upload. Describe it in `docs/developer/testing-github.md`, with what the summary says ("Jobs lost to GitHub's runner shortage and re-run once").

That page has 12 bytes left under the 40,000-byte limit, so split it first, for example a page of its own for the iPhone jobs.

Watch the first re-run. An open upstream bug (actions/download-artifact#491) can hand the join an older artifact of the same name, so check that the result came from attempt 2. If it bites, the redesign is a name per attempt. Found by x27review.

## Comments
