---
id: FMT37
title: LRC and TTML timed text
kind: format
status: done
priority: P2
platform: both
assignee: timedtext
created: 2026-10-17
updated: 2026-12-23
found-by: the research of 2026-10-17
branch: formats/lrc-ttml
merged: dfe1e685a
reason:
related: FMT23
docs:
labels:
---

## Description

**FMT37 — LRC and TTML timed text.** Difficulty M · Impact 2 · After FMT23, two more readers for its cue model: LRC (lyrics; [mm:ss.xx] lines, enhanced <mm:ss.xx> word times, offsets; about 80 lines) and TTML or IMSC (W3C XML; clock, offset, frame, and tick times, agents for speakers; about 150 lines). Samples: lrc/ (simple and enhanced), ttml/.

## Comments

### 2026-11-16, issuelib, 1 line

Moved from TODO-2026-09-04.md, line 5870 of the version this import read, where it was an open item; the description is its text as it was.

### 2026-12-21, timedtext, 7 lines

Built on formats/lrc-ttml for both apps, not merged.

- LRC (.lrc): line times, any number before a line; the enhanced form's word times; the offset; the title and artist. An untimed line goes on from the line before it, and the last line lasts 5 seconds.
- TTML (.ttml, .dfxp, .itt; IMSC's text profile): clock, offset, frame, sub-frame and tick times, SMPTE labels with dropped frames, elements that play together or one after another, agents as speakers. A time the standard doesn't allow, such as Apple Music's `1:02.5`, passes its caption over.
- Beside a track, or chosen in Attach Transcript…, a file becomes the track's transcript. WebVTT is preferred, then SubRip, TTML, and LRC.
- Alone, it becomes a book without the times: each LRC line is a paragraph, and TTML's captions run on as WebVTT's do. The library saves the formats `lrc` and `ttml`, so TextMouth 0.2.1 to 0.6.10 opens the library without such a book.
- Not read: TTML in an .xml file, and IMSC's image profile. Nothing uses a transcript's word times yet.

### 2026-12-23, orchestrator, 1 line

Closed as done: merged in dfe1e685a.
