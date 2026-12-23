---
id: FMT26
title: FictionBook (.fb2, .fb2.zip)
kind: format
status: done
priority: P2
platform: both
assignee: fb2
created: 2026-10-17
updated: 2026-12-23
found-by: the research of 2026-10-17
branch: formats/fb2-fodt
merged: dfe1e685a
reason:
related:
docs:
labels:
---

## Description

**FMT26 — FictionBook (.fb2, .fb2.zip).** Difficulty M · Impact 2 · XML books, common among Russian-language public-domain e-books: a title-info description, nested sections whose titles give the heading levels, epigraphs, poems, notes, and base64 images. Read with `XMLParser`, honouring the prolog's encoding (windows-1251 is common), and .fb2.zip through ZIPFoundation. About 250 lines plus tests; no library. Samples: fb2/ (UTF-8, windows-1251, and a .fb2.zip).

## Comments

### 2026-11-16, issuelib, 1 line

Moved from TODO-2026-09-04.md, line 5859 of the version this import read, where it was an open item; the description is its text as it was.

### 2026-12-21, fb2, 9 lines

Built on `formats/fb2-fodt`, for both apps (the `platform` above says Mac only).

- `FictionBookContentReader` reads the XML into sections of HTML, and `FictionBookParser` makes chapters of them as the Kindle readers do. The format's saved name is `fictionBook`.
- A titled section that lies in no titled one begins a chapter; nested sections give the heading levels. The notes are the last chapter, and their marks aren't read.
- Title, author, language, publisher, year and ISBN are kept as an EPUB's are. The library has no field for a series, so the opening chapter names it below the title ("Harbour Tales, 2").
- A `.fb2.zip` opens as an archive of one book. An audiobook's tracks with an `.fb2` beside them stay one audiobook.
- Tests: `FictionBookReaderTests` (host-free) and `FictionBookImportTests`, with a new sample, `fb2/tariff-office.fb2`.

Left out: Describe Pictures, which reads EPUBs only (FR70); a FictionBook named `.xml`; and `.fbz`.

### 2026-12-23, orchestrator, 1 line

Closed as done: merged in dfe1e685a.
