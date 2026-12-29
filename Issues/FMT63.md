---
id: FMT63
title: Audio-only DAISY books: chapter names transcribed from their audio, at import
kind: format
status: done
priority: P2
platform: both
assignee: fmt63d4
created: 2026-12-06
updated: 2026-12-29
found-by: orchestrator
branch: feature/daisy-names-iphone
merged: d59d18a8bb
reason:
related: FR80
docs:
labels:
---

## Description

User, December 6, 2026: "support for ... talking only audio DAISY books (for these mainly allowing the transcribing of the chapter names specifically maybe when first importing)".
TextMouth already reads DAISY 2.02 and 3, with their SMIL audio (`TextMouth/Parsers/DAISYParser*.swift`); what an audio-only book shows for its chapters is to be measured first.
Samples named in the user's paste (unverified): A Light Man (`https://dl.daisy.org/samples/202toc-only/light-man.zip`) and Climbing the Highest Mountain (`https://dl.daisy.org/samples/202toc-only/mountains_skip.zip`), both "TOC only" DAISY 2.02, from the DAISY Consortium's sample files page (`https://daisy.org/info-help/document-archive/sample-files/`).
Transcription runs on the device (`TextMouth/Services/TranscriptionEngine.swift`); FR80 has the facts about Apple's cloud model.

## Comments

### 2026-12-06, formats, 4 lines

Researched in `research/FORMATS-DEC7-2026-12-07.md` (formats, 48034fe48): both "TOC only" samples import from a ZIP as audiobooks named by their NCC (17 and 8 sections, measured in a harness), but levels are flattened to one and a DAISY folder imports as text without its audio.
Transcribing each heading's own SMIL clip on this Mac took 0.04 to 0.12 s a chapter (first about 0.6 s), through the lock, nothing played; it returned the heading alone in 8 of 8 one-clip headings, and 16 of 17 first clips once widened to 3 s.
Phases D1 (levels, name clips, 350 lines), D2 (names at import for number-only names, stored in manifest.json beside the book's own, 600), D3 (redo and undo commands, 300), D4 (iPhone, 300); all estimates.
Questions 4 to 7 of that page wait on the user.

### 2026-12-08, orchestrator, 1 line

D1 merged 3394cfaea on December 8: DAISY talking books keep their heading levels, and each heading gets a name clip. Open: questions 49-51; D2 (names at import), D3 and D4.

### 2026-12-09, orchestrator, 1 line

D2 merged a03df4600 on December 9: at a Mac import, a talking book's placeholder chapter names (empty, a number, or a label and a number) are named from 3 to 10 seconds of their audio with the installed speech model; manifest.json gains bookTitle; Cancel keeps the book with its own names; the iPhone names nothing. fmt63d2check fixed eight (lone Roman numerals, No One, dates and times, labels after the number, Cancel during a conversion, MP2/Ogg/AC-3, a 30-second limit on each wait, crashes from absurd clip times). For D3, from the check: BookManifestEditing.renameTrack leaves nameClip.file on the old audio file after a conversion; keep the book's language in manifest.json; naming after the conversion would name MP2 and Ogg books; a language written as a word (English) gives no locale. Questions 87 and 88.

### 2026-12-09, orchestrator, 1 line

D2's docs merged 8f859d723 on December 9 (reads-audiobooks.md#a-daisy-audio-book-in-a-zip, transcribing.md#naming-chapters-at-import).

### 2026-12-11, fmt63d4, 4 lines

D4 on feature/daisy-names-iphone: the iPhone names a talking book's placeholder chapters at import as the Mac does (the same ChapterNaming, step, Cancel, and closing line), from a speech model already on the phone: an import downloads none, and without one it names nothing and logs CHAPTER_NAMING: skipped.
Apple's iOS 27.2 SDK and WWDC25 session 277 say nothing of the recognizer in an app in the background, so the naming stops as the app leaves the screen (ChapterNamingStop, following PhoneLifeCycle): the book keeps its own names, and VoiceOver hears "Naming the chapters stopped when TextMouth left the screen. The book keeps its own chapter names." (24 languages).
Tests: ChapterNamingStepTests (new) and D2's ChapterNamingProgressTests and ChapterNameRulesTests run in the iPhone's unit bundle too; DAISYChapterNamingTests stays the Mac's (its audio is written with AVFoundation).
A naming's time on a phone is not measured yet: the train's iPhone run writes whether GitHub's simulator has a recognizer to time (CHAPTER_NAMING_PROBE); a person can time the step on a phone with the English model installed.

### 2026-12-12, orchestrator, 1 line

D4 merged db21dd876 on December 12: the iPhone names a talking book's placeholder chapter names at import through the Mac's ChapterNaming, from a speech model already on the phone (none downloaded), and stops when TextMouth leaves the screen, the book keeping its own names. Nothing on the iPhone can download a model yet: FU54, which holds 0.6.8. fmt63d4check made the recognizer swappable in tests and covered the stop after the last chapter. FU52 (saying a stopped naming on return) waits on question 23. FMT63 stays open for D3 (redo and undo of names, with fmt63d2check's follow-ups).

### 2026-12-26, neon-triage, at efb3a92ad (main), 1 line

Compared with the code on December 26, 2026 (0.6.14 and what has joined for 0.6.15), and not checked by anyone else. Done: D1 (DAISY heading levels and name clips, commit `3394cfaea`), D2 (Mac import chapter naming in `TextMouth/Services/ChapterNaming.swift` and `ChapterNameTranscriber.swift`, commit `a03df4600`, docs `8f859d723`), and D4 (iPhone import chapter naming via `TextMouth/Phone/PhoneChapterNamingLifeCycle.swift`, commit `db21dd876`). Left: D3 (redo and undo of chapter names, plus `fmt63d2check`'s follow-ups: updating `nameClip.file` on track rename, keeping book language in `manifest.json`, naming after conversion for MP2/Ogg, language-word-to-locale).

### 2026-12-28, chapter-names, at cd89d782f (feature/0619-chapter-names), 5 lines

D3 is on feature/0619-chapter-names (compiles for Mac and iPhone; its tests have not run yet).

- Book Settings has Name Chapters from the Speech and Use the Book's Own Chapter Names for a talking book in the library.
- Audio that the import converts is named after the conversion; a renamed track takes its name clip; the manifest keeps the book's language; a language written in words has a locale.
- Unverified: the tests, both buttons on a device with VoiceOver, a real recognizer naming afterwards, and two devices syncing the names.

### 2026-12-28, orchestrator, at f9b5e062d (main), 1 line

D3 is joined on 0.6.19's branch (58d7662ba): Book Settings of a talking book, on the Mac and the iPhone, names the chapters from the speech and puts the book's own names back. The names travel by sync. An open reader keeps its section, since sections that share one file are now each themselves when only names change, and a look at a manifest takes changed names alone. An import converts a book's audio before it names the chapters, so books of MP2 or Ogg are named too. 147 test classes ran on this Mac (2,925 tests, and three classes again after a cure of two tests' waiting). Left before this can close: the iPhone's new interface test at GitHub (wave-0619-names-phone). Not verified: VoiceOver on the new rows, a real speech model on a long book, two real devices, and the translations by native speakers.

### 2026-12-29, orchestrator, 1 line

Closed as done: merged in d59d18a8bb.
