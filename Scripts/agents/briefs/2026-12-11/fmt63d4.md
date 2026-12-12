# FMT63 D4: talking books' chapter names on the iPhone (Opus)

Slug: `fmt63d4`. Issue: FMT63 (`issuelib show FMT63`, with its comments). Phase D4 of `research/FORMATS-DEC7-2026-12-07.md` (about 300 lines, estimate).
Branch: make `feature/daisy-names-iphone` from **d14852d27** (`git switch -c feature/daisy-names-iphone d14852d27`).

## Why tonight

0.6.7's changelog says "The iPhone doesn't name chapters yet." with no reason. The user's rule of December 11 (in the shared brief) holds a release while a feature's iPhone half is only not built yet. This branch closes that gap, or proves a platform reason the changelog can give.

## Where things stand

- D2 (merged a03df4600) names a talking book's placeholder chapters (empty, a number, or a label and a number) from 3 to 10 seconds of their audio at a Mac import: `ChapterNaming.swift`, `ChapterNameTranscriber.swift`, `FileImportService+ChapterNaming.swift`, the step `ImportStep.namingChapters`, Cancel keeping the book's own names, and "Named 15 of 17 chapters from the audio."
- `FileImportService.systemChapterNames` returns nil on the iPhone: "The iPhone names none, whatever it imports, until naming is timed there (FMT63, D4)".
- The iPhone has no Transcribe Audio today (DR27). The Mac's transcription code is `TranscriptionEngine.swift`, `TranscriptionAvailability.swift`, and `TranscriptionModelInstaller.swift`.
- D2's check left notes for D3 in FMT63's last comments; they are not yours, but don't make them worse.

## Items (one commit each, with tests)

1. **Find what the iPhone can use.** Read Apple's documentation of the recognizer the Mac's `SystemChapterNameTranscriber` uses (Speech framework, iOS 26 and later; the SDK headers in Xcode are the primary source) and say: is it on iOS 27, does it run offline, how are its language models installed there, and may an app use it while in the background. If iOS can't do it, stop after this item and report the reason for the changelog, with the sources.
2. **Name chapters at an iPhone import** with that recognizer, as the Mac does, behind the same `ChapterNameTranscriber` protocol, sharing every line of logic it can (no copy of `ChapterNaming`).
   - The import's progress shows the step and its Cancel, and VoiceOver hears the same closing line as on the Mac.
   - When the model for the book's language isn't installed, the iPhone names nothing and logs a line, as the Mac does; don't download a model during an import unless the Mac does.
   - If the app goes to the background mid-import, the step ends cleanly and the book keeps its own names (or uses the continued processing task the iPhone's spoken-audio export uses, if that is simpler and safe; say which).
3. **Tests in the iPhone bundle:** give the transcriber's words and times through its protocol, as D2's tests do; no test loads a speech model, plays sound, or uses a microphone. Share D2's tests with the iPhone bundle where they need no Mac-only API (`project.yml`'s iPhone test list; `doclib find "iPhone unit"`).
4. **Timing:** the plan said "after timing it on an iPhone". Nothing on this Mac starts a simulator; if GitHub's iPhone simulator has the recognizer's model, time one short naming there in a hand-sent run, and otherwise say it is untimed and what a person should try on a phone.

## Neighbours

- `fr79f3` works in the folder import (`PublicationFolder`, `LibraryViewModel` import sources, `FileImportService` folder code); `b61` changes size sums in `DAISYParser.swift` near line 237. Claim your files on the board and keep out of theirs.
- Interface lines: any new or changed line is an `InterfaceText.line`, translated into all 24 languages in your branch.

## Read first

`AGENTS.md`; `Scripts/agents/briefs/2026-12-11/common.md` (the shared brief, with the usage override: keep working until the API refuses you); `docs/architecture/state/imports-daisy.md` ("Naming a talking book's chapters at import", `doclib show daisy-chapter-naming-import`); `docs/user/transcribing.md`'s naming section; the research page's D2 and D4.

## Stop

Merge main with `--no-ff`; run `make typecheck-tests REF=<tip>`, `make typecheck-ios`, `make typecheck-ios-tests`, `make lint-tests`, `make lint-l10n`, and the tools tests; request one last train with `--areas import,transcripts,phone --classes <D2's naming classes and yours> --ios-size`; wait with one background `wait-for-result.py`, fix, and repeat until it passes. Report as the shared brief says, at most 50 lines, including what the iPhone now does, the sources for item 1, and the docs each page needs.
