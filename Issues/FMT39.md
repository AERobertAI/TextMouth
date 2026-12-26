---
id: FMT39
title: FLAC export with chapters and tags
kind: format
status: done
priority: P2
platform: mac
assignee: audio-export
created: 2026-10-17
updated: 2026-12-26
found-by: the research of 2026-10-17
branch:
merged: 9c006aea8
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

### 2026-12-25, audio-export, at dfa3f6d9c (feature/0614-audio-export), 5 lines

Measured on macOS 27 with the app's own `FLACEncoder` and `flac -t` as the judge: 16 files of one to eight channels, 8,000 to 192,000 Hz, 16 and 24 bits, up to 700 seconds. Every sample is right, the checksums agree, and AVFoundation reads the chapters.

The first version was wrong, and is cured: with more than two channels Core Audio wrote silence of the right length until the converter got a channel map, and it writes nothing for a sound shorter than 4,608 samples, which the encoder now fills with silence.

Found beside it, not changed: AVFoundation gives a FLAC file's TITLE and ARTIST no common names, and `AudioPlaybackService.commonTags` reads only those. So a FLAC file imported into TextMouth has no title or author from its tags (its narrator and series are read). Seen on the files written here; not tried on a FLAC file of another program.

### 2026-12-25, audio-export, at 8321cf990 (feature/0614-audio-export), 1 line

The gap found beside it is B302, cured on this branch. Tried with files written by metaflac and by FFmpeg: they read as TextMouth's own do, so the import was at fault, not the writer. AVFoundation reads the comments, but leaves them out of its common metadata, all the import asked for; it now looks title, author, album, genre, and date up by the comments' own names. The tests have not run yet.

### 2026-12-26, orchestrator, 1 line

Closed as done: merged in 9c006aea8.
