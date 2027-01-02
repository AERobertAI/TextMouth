---
id: FMT65
title: Word documents from before Word 6, which are plain files (.doc)
kind: format
status: done
priority: P3
platform: both
assignee:
created: 2026-12-26
updated: 2027-01-02
found-by: orchestrator
branch:
merged:
reason: Done, by the triage of January 1, 2027; see the comment.
related:
docs:
labels:
---

## Description

Word 1 and 2 for Windows, Word 4 to 5.1 for the Mac and Word for DOS saved plain files, not compound ones. Both apps refuse them: "This file could not be read as a Word 97-2003 document. It may be damaged, or another kind of file."

Two steps, the first useful by itself:

1. The refusal says what the file is and what a person can do, such as opening it in LibreOffice and saving it as .docx. The first bytes tell the versions apart (antiword's `wordlib.c`): `31 BE 00 00 00 AB` for DOS, `9B A5 21 00` for Word 1 and `DB A5 2D 00` for Word 2 for Windows, `FE 37 00 1C` and `FE 37 00 23` for Word 4 and 5 for the Mac.
2. Read their text and paragraphs with a reader of TextMouth's own, on both apps, if a sound description of the format is found. Copy no code.

Files of this kind are more than 30 years old and rare. Nobody has asked for them yet.

## Comments

### 2026-12-27, readers-rest, at 4803725aa (fix/0617-readers-rest), 3 lines

Step 1 is done on `fix/0617-readers-rest` (f6a5a2731, both apps, all languages): a file that can't be read and begins with one of the signatures above is refused with "This document was saved by a version of Word from the early 1990s or before, which TextMouth can't read. Open it in a program that can, such as LibreOffice, save a copy as a .docx file, then import that copy." (`DocumentReadFailure.olderWord`). The years stand for the versions, since Word 6 for DOS and Windows Write begin with the same bytes as Word for DOS.

A file damaged inside its first bytes is still called damaged, such as the sample `doc6/libreoffice-ww5-ooo37322-1-WW2.doc`. Step 2, reading such files, is open.

### 2027-01-02, orchestrator, at dc97f93ab5 (main), 2 lines

A document from Word's first years is refused with a sentence that says what it is and what to do (f6a5a2731, `DocumentReadFailure.olderWord`, both apps, tested).
Reading such files isn't worth a reader of our own: they are more than 30 years old, and nobody has asked.

### 2027-01-02, orchestrator, 1 line

Closed as done: Done, by the triage of January 1, 2027; see the comment.
