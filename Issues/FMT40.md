---
id: FMT40
title: eBraille (.ebrl)
kind: format
status: open
priority: P2
platform: mac
assignee: formats
created: 2026-10-17
updated: 2026-12-06
found-by: the research of 2026-10-17
branch: research/formats-dec7
merged:
reason:
related: FMT20, FMT21
docs:
labels:
---

## Description

**FMT40 — eBraille (.ebrl).** Difficulty M · Impact 2 · The DAISY Consortium's eBraille 1.0 (August 2025): an EPUB-like ZIP of XHTML whose text is Unicode braille, with headings, lists, and tables as HTML, reflowable to any line length; HumanWare's displays began reading it in January 2026, and BARD still serves BRF. Read the package with ZIPFoundation and SwiftSoup, and its braille as FMT20 and FMT21 do. About 250 lines plus tests. Sample: none (no clearly free file).

## Comments

### 2026-11-16, issuelib, 1 line

Moved from TODO-2026-09-04.md, line 5873 of the version this import read, where it was an open item; the description is its text as it was.

### 2026-12-06, orchestrator, 3 lines

User, December 6, 2026: "Somewhat smaller but I would like support for the new E-Braille package format for braille books", this week.
Samples named in the user's paste (unverified): APH's Treasure Island (`https://media.aph.org/app/uploads/2025/03/Treasure-Island-braille.ebrl`) and the NFB's Braille Monitor, both listed on the DAISY Consortium's eBraille page (`https://daisy.org/activities/standards/ebraille/`); the specification is at `https://daisy.github.io/ebraille/published/1.0/`.
The rendered view (FR78) could show an eBraille package's own XHTML.
