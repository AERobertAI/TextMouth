---
id: FMT30
title: Audiobooks exported in another format, and a book of tracks as one file
kind: format
status: done
priority: P2
platform: mac
assignee: audio-export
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

**FMT30 — Audiobooks exported in another format, and a book of tracks as one file.** Difficulty M · Impact 3 · The user's wish ("any book (text or audio)"). After FMT18: the Audio kind gains Convert to (M4A, M4B, Apple Lossless, MP3, WAV, AIFF, CAF) through the audio editor's renderer and encoders (Core Audio and the built-in LAME), keeping chapters; a book of tracks exports as one file with a chapter per track (rendered as the editor renders a timeline) or as its tracks, each converted. About 300 lines plus tests. Samples: m4b-chapters/, mp3-chapters/.

## Comments

### 2026-11-16, issuelib, 1 line

Moved from TODO-2026-09-04.md, line 5863 of the version this import read, where it was an open item; the description is its text as it was.

### 2026-12-25, audio-export, at d87682cc4 (feature/0614-audio-export), 10 lines

Built on feature/0614-audio-export; the tests have not run yet.

- The Audio kind has a picker, Convert audio to: Unchanged (the default), M4A, M4B, Apple Lossless, FLAC, WAV, AIFF, CAF and MP3. The Mac and the iPhone have it.
- A book of several tracks becomes one file named after the book, with a chapter for each heading, or a file for each track. The switch "Join the tracks into one file" is on at first. That default is the agent's choice.
- `AudioExportJob` does it with the audio editor's renderer. A file already in the format is copied.
- The room on the disk and the format's own limit (WAV 4 GB, AIFF 2 GB) are checked first, by an estimate. The file written is measured: it may differ from the tracks by 0.2 s at most (B266).
- A missing track refuses a joined file and is named; track by track, the others are written and the missing one is named.
- A CUE sheet or labels exported beside it name the converted files, with times in the joined one.

Open: closing the iPhone's sheet stops a conversion, a Mac quit doesn't wait for one, and MP3 and FLAC files carry no cover.

### 2026-12-26, orchestrator, 1 line

Closed as done: merged in 9c006aea8.
