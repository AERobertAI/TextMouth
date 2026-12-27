---
id: FMT49
title: Tagged PDF export with an outline
kind: format
status: done
priority: P2
platform: mac
assignee:
created: 2026-10-17
updated: 2026-12-26
found-by: the user
branch:
merged: 516ad0c53
reason:
related: FMT18
docs:
labels:
---

## Description

**FMT49 — Tagged PDF export with an outline.** Difficulty L · Impact 2 · The user's wish (any supported format). After FMT18. AppKit's PDF has no structure, but Core Graphics' `CGPDFContextBeginTag` writes one (verified: H1 and P tags, MarkInfo marked): lay out pages with Core Text, tag headings and paragraphs, set the language and title, and add an outline of the headings with PDFKit. About 400 lines plus tests; for sighted sharing and printing, since a blind reader prefers EPUB, HTML, or DOCX.

## Comments

### 2026-11-16, issuelib, 1 line

Moved from TODO-2026-09-04.md, line 5882 of the version this import read, where it was an open item; the description is its text as it was.

### 2026-12-26, pdf-check, at 450c8f0bd (feature/0615-tagged-pdf-check), 10 lines

Checked a second time for 0.6.15 (macOS 27.2.1), on the Mac and in code the iPhone shares: the iPhone has this export too, though the issue says Mac.

- **TextMouth's own tagging stays.** Core Graphics' older tags, all that macOS 14 and iOS 26 have, lose the words beside a link and everything after a page's end; the newer ones (macOS 27 and iOS 27 only) write a picture's description where no reader looks. `Scripts/agents/probes/pdf-tags-probe.m` measures it again on a later system.
- **Cured:** in Preview, whatever of a paragraph or a link followed a page's end was not read, and a long table's later pages came out in pieces; each page's part of a table now begins with the header row. Also: words of text from the right run together, words cut in two in narrow columns and at soft hyphens, a full disk reported as a fault of the PDF, photos ten times too large, a paragraph's time growing with the square of its length, and the iPhone's memory estimate.
- **Not built, with what each would cost:**
  - Hindi, Bengali, Tamil, and most scripts of India and Southeast Asia are misread by Apple's PDF engine in any PDF Core Text draws. Drawing the letters as shapes with unseen text over them gave every word right for text from the left: about 50 lines and a test, and larger files. The user's page says to choose EPUB or Word.
  - Links inside the book are dropped before any writer sees them: about 40 lines here, and a change to the walk that all formats share. The outline covers the headings.
  - The language of a passage in another language: the book's text does not record it, for any format.
  - A drawn file of another shape, on some later system, is refused with "Choose EPUB or Word instead": reading a cross-reference stream too is about 110 lines.
- **Not heard yet:** VoiceOver itself in Preview or on an iPhone. What Apple's engine hands on was read by program.

### 2026-12-26, orchestrator, 1 line

Closed as done: merged in 516ad0c53.
