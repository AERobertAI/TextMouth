---
id: FMT51
title: TextMouth's own contracted braille translator
kind: format
status: wontfix
priority: P2
platform: mac
assignee:
created: 2026-10-17
updated: 2026-12-26
found-by: the user
branch:
merged:
reason: It was to be built only if liblouis were ruled out. TextMouth has liblouis on the Mac and on the iPhone (FR40).
related:
docs:
labels:
---

## Description

**FMT51 — TextMouth's own contracted braille translator.** Difficulty XL · Impact 3 · The user's wish taken literally ("writing the encoder and a decoder"), only if question 5 rules out liblouis. A table-driven translator and back-translator for UEB Grade 2 from the ICEB's rulebook (contractions and their position rules, shortforms, bridging, lower signs, typeforms): liblouis's UEB Grade 2 table alone is about 150 KB of rules (2,037 rule lines in Apple's copy). Months of work for less than liblouis gives.

## Comments

### 2026-11-16, issuelib, 1 line

Moved from TODO-2026-09-04.md, line 5884 of the version this import read, where it was an open item; the description is its text as it was.

### 2026-12-26, orchestrator, 1 line

Closed as wontfix: It was to be built only if liblouis were ruled out. TextMouth has liblouis on the Mac and on the iPhone (FR40).
