---
id: FMT46
title: EPUB 3 with Media Overlays (read-along books)
kind: format
status: done
priority: P2
platform: both
assignee: overlays
created: 2026-10-17
updated: 2026-12-23
found-by: the research of 2026-10-17
branch: formats/media-overlays
merged: dfe1e685a
reason:
related:
docs:
labels:
---

## Description

**FMT46 — EPUB 3 with Media Overlays (read-along books).** Difficulty L · Impact 3 · Publisher narration synchronized to the text: SMIL par elements, each a text fragment and an audio clip. Import such an EPUB as an audiobook in SMIL order, with headings from nav.xhtml and a transcript built from the pars (each fragment's text and clip times), so it follows the narration as a transcribed audiobook does, on any macOS. The DAISY reader's SMIL code carries over, but its `parseTime` reads SMIL timecounts with h, min, or ms as 0 ("500ms" gives 0; `DAISYParser+Audio.swift`, line 129, verified), a fix this needs and DAISY 3 books may want now. About 500 lines plus tests. Risks: src paths that climb out of the package; Ogg audio inside goes through the converter. Sample: epub3-media-overlays/three-tones-read-along.epub (three pars in three clip-time forms).

## Comments

### 2026-11-16, issuelib, 1 line

Moved from TODO-2026-09-04.md, line 5879 of the version this import read, where it was an open item; the description is its text as it was.

### 2026-12-21, overlays, 1 line

On formats/media-overlays, for both apps: an EPUB whose package names Media Overlays imports as an audiobook of its narration, in the overlays' order, under the headings of its navigation, with the book's own words as its transcript (EPUBNarration, NarrationTranscript, FileImportService+MediaOverlays). A narration that reads less than half of the text, or that can't be used, leaves the book its text, with a notice that says why. The EPUB is kept, as the only copy of the pictures and layout. The SMIL times this issue names (ms, min, h) were already read right on main since 722bb105c; new here is that a time that is no place in a recording, such as nan or -5, is 0, for DAISY books too. Left: no choice between text and audiobook for such a book; a clip that starts past its file's end, or a section that starts earlier in a file than the one before it, still refuses the whole narration; an episode of a feed stays text.

### 2026-12-21, orchestrator, 1 line

The user's answer of December 21, 2026 (question 16): these books should work as DAISY books do, with a switch between narrator and text. The branch stays as built; the switch, for both kinds, is FR113.

### 2026-12-22, orchestrator, 5 lines

Checked by another agent, on the branch `formats/media-overlays-check`, which holds the first branch and its fixes: a chapter read in one go keeps its own name; phrases that overlap are heard once; pictures' descriptions that nobody reads count as left out; overlays that name no recording are no narration; a clip that ends past its file's end plays to that end, as the standard asks (EPUB Reading Systems 3.3, section 9.2.2); a damaged sound file is named.

Tried with the W3C's 21 Media Overlays test books, nine of them with their recordings, with the text and overlays of three LibriVox read-along books, and with Moby-Dick, whose narration of its first pages alone is rightly refused.

**Left:** a section that starts earlier in a file than the one before it still refuses the whole narration, though the standard allows it. Pictures, notes and print pages stay in the EPUB. A text copy's reading position and bookmarks aren't carried into the narration by Replace Existing.

### 2026-12-23, orchestrator, 1 line

Closed as done: merged in dfe1e685a.
