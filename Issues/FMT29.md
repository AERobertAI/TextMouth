---
id: FMT29
title: DOCX and ODT export with real heading styles
kind: format
status: done
priority: P2
platform: mac
assignee: heading-export
created: 2026-10-17
updated: 2026-12-26
found-by: the user
branch:
merged: 9c006aea8
reason:
related: FMT18
docs:
labels:
---

## Description

**FMT29 — DOCX and ODT export with real heading styles.** Difficulty M · Impact 3 · The user's wish. After FMT18. Apple's writers make documents with no navigable headings (verified: no Heading1 style or outline level in DOCX, no text:h in ODT, no \outlinelevel in RTF), so write both with ZIPFoundation: DOCX with styles.xml defining Heading1 to 6 (w:outlineLvl) and core properties, ODT with the mimetype stored first and text:h with outline levels. The prototypes read back with their headings in pandoc and textutil, and TextMouth's own DOCX reader can read the DOCX back in a round-trip test; neither was opened in Word or LibreOffice. About 300 lines plus tests.

## Comments

### 2026-11-16, issuelib, 1 line

Moved from TODO-2026-09-04.md, line 5862 of the version this import read, where it was an open item; the description is its text as it was.

### 2026-12-25, heading-export, at 3d61b9c0d (feature/0614-heading-export), 8 lines

Built on feature/0614-heading-export, for the Mac and the iPhone: "Word (.docx)" and "OpenDocument Text (.odt)" in Convert to.

- **What it writes:** headings 1 to 6 as the styles "Heading 1" to "Heading 6" with their outline levels, the word processor's own lists with the book's numbers, tables with their header row, links, emphasis, quotes, code, and right-to-left text; the title, the author, the language, and the date in the properties. A picture is its alternative text, as in RTF and .doc. Pages are left out, as PG15 says.
- **Compared with the way there was before** (RTF through Apple's converter) on 104 sample texts, both read by textutil and pandoc: no word is missing. The old files had no heading and no list; the new ones have 458 headings and 78 lists in the .docx.
- **Checked:** every XML part of 208 files against ECMA-376's and OpenDocument 1.2's schemas; relations and content types; TextMouth's own readers get the headings with their levels and the text back; 8 MB of text take no more memory than the book itself does (about 145 MB, as HTML and RTF).
- **Not checked:** the files in Word, Pages, or LibreOffice, and with VoiceOver there.
- **Limits by the agent's judgment, not by a rule of Word's:** a link longer than 2,083 characters is written as its words, and past 2,000 numbered lists, or a number over 32,767, the number is plain text.
- **Seen while reading back, not changed:** TextMouth's own reader of OpenDocument and RTF drops link addresses and reads each table cell as a paragraph. TextEdit shows a bullet for every numbered item of a .docx, also of one that Word made.

### 2026-12-26, orchestrator, 1 line

Closed as done: merged in 9c006aea8.
