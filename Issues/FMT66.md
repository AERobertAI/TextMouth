---
id: FMT66
title: A Markdown file's footnotes are read as written, with their brackets, and lead nowhere
kind: format
status: done
priority: P3
platform: both
assignee:
created: 2026-12-28
updated: 2026-12-30
found-by: tools-0619
branch:
merged: 9426ca753a
reason:
related: FU42, FR78
docs:
labels:
---

## Description

A Markdown file's footnotes are read as they are written. A line such as `A line with a note.[^1]` shows and reads its mark, and the note itself, `[^1]: The note's own words.`, stands as a paragraph with its mark in front. A listener hears the brackets and the caret, and can't go from the mark to the note and back.

Found by the accessibility tree of the iPhone's Formatted Text on GitHub (FU42, sample `TestData/FormattedTreeSample.md`): the page's elements are "A line with a note.[^1]" and "[^1]: The note’s own words.". Word documents, EPUBs and web pages have notes that TextMouth reads as notes; Markdown files have none of that.

**Wanted:** a footnote's mark in a Markdown file reads as the notes of other formats do ("note 1"), leads to its note and back in Formatted Text and by the reader's commands for notes, and the note's paragraph begins without the brackets. The syntax is the one of GitHub, Pandoc and MultiMarkdown: `[^label]` in the text, `[^label]:` at a line's start, with further lines indented. Text Edit must keep what the listener wrote. Both apps share the reader, so both get it.

## Comments

### 2026-12-30, orchestrator, 1 line

Closed as done: merged in 9426ca753a.
