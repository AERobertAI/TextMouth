---
id: FMT39
title: FLAC export with chapters and tags
kind: format
status: open
priority: P2
platform: mac
assignee:
created: 2026-10-17
updated: 2026-11-16
found-by: the research of 2026-10-17
branch:
merged:
reason:
related:
docs:
labels:
---

## Description

**FMT39 — FLAC export with chapters and tags.** Difficulty M · Impact 2 · afconvert writes FLAC (verified) but no tags, so write the Vorbis comment block ourselves (title, artist, and CHAPTERnnn and CHAPTERnnnNAME, the convention ffmpeg reads, verified on the sample) into the file's metadata, and add FLAC to the editor's and Export's formats. About 200 lines in all, half of it the comment block, plus tests. Sample: flac-chapters/three-tones.flac.

## Comments

### 2026-11-16, issuelib, 1 line

Moved from TODO-2026-09-04.md, line 5872 of the version this import read, where it was an open item; the description is its text as it was.

### 2026-12-25, audio-export, at d87682cc4 (feature/0614-audio-export), 5 lines

Built on feature/0614-audio-export; the tests have not run yet.

The FFmpeg built in has no encoders, so it can't write FLAC. `FLACEncoder` takes the frames from Core Audio and writes the blocks before them: STREAMINFO with the length and the MD5, and a Vorbis comment (`FLACTag`) with title, artist, narrator, series, number, and CHAPTERnnn with CHAPTERnnnNAME, at most 999.
FLAC is in the audio editor's Export and in the Export dialog's Convert audio to, on the Mac and the iPhone. Samples are 16 or 24 bits; Core Audio's encoder refuses 32.
Saving a FLAC book in place still makes it Apple Lossless, as before.
