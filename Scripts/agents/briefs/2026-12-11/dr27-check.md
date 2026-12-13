# dr27check (Opus): take over DR27's train, check it, and fix what you find

Slug: `dr27check`. Issue: DR27 (P2, iPhone).
**Your branch:** `git switch -c feature/dr27-iphone-transcribe-check 2089c03bf`, then `git merge --no-ff main`.
2089c03bf is dr27's tip. Its train tests 567314cfd; the one commit after that is an issue comment.
Main is now 0.6.8 (689856ef9 or later), with FU54's merge 74184ca4f. DR27 merges after 0.6.8.

## Why

dr27, a Fable builder, gave the iPhone Transcribe Audio…, Retranscribe Audio…, Delete Transcript…, the offer after an import, and Attach Transcript…. Its report is `build/orchestrator/dec11/dr27-report.md` in the main checkout: read it first, including its handoff note.
- **Built and type-checked, but no test has run yet.** Its train request (`dr27`, at 567314cf, areas transcripts, phone and settings, 478 classes, `--ios-size`) is queued. The result goes to `build/orchestrator/train/results/dr27.md`.
- **Clean Up isn't built**, for a reason the report gives. It is now FR96, which the user decides on (question 34).
- **The user is blind.** What VoiceOver says, its order and its focus are the design.

## Your task

1. **Review DR27 as a checker while its train runs**, and fix what you find, each fix with a test that fails without it:
   - **Sharing.** The iPhone uses the Mac's `TranscriptionJobCenter`, `TranscriptionService`, `TranscriptStore`, models and words, and nothing that could be shared was copied.
   - **The continued-processing task.** It works as the export's does (`PhoneExportBackgroundTask.swift`). Check expiry and Cancel in the Live Activity, and the card's words. Nothing half-made is ever saved.
   - **VoiceOver.** The start and the end are said once each. Focus moves only after the person's own step. Each control is one element whose label says what it is.
   - **Two file pickers.** dr27 added a second `fileImporter`, at the root. Two importers in one view hierarchy may leave only one working. Prove that both open, the import's and Attach Transcript's, or join them into one.
   - **.srt.** It has no type the system declares. Check what the picker lets a person choose, and whether TextMouth must declare an imported type, without changing the Mac.
   - **Timing.** dr27's hub tests rest on a scripted recognizer that pauses 100 ms a sentence, so a fast runner could finish before a cancel.
     Make them wait on a gate the test opens, not on time: under the user's rule, a test that passes only on a retry is a bug.
   - **`TranscribedBooks.shared`** now rebuilds every `PhoneLibraryRows`. Measure its cost on a generated library of a thousand books, never the user's. Keep the one test that writes to it isolated.
   - **Lean code:** report duplication and slow paths, with sizes.
2. **dr27's leftovers.** Fix these on your branch, and translate every new or changed line into all 24 languages:
   - a .vtt picked alone still says "from the Book menu" on the iPhone;
   - Search in Book for an audiobook with no transcript gives the iPhone no advice to transcribe;
   - FU54's caption in Settings, Transcription, speaks only of chapter naming, but the section now serves Transcribe Audio too.
3. **The docs' marker.** `docs/user/transcribing.md`'s "On the iPhone" cites DR27 for Clean Up. Point it at FR96, so `doclib check` passes once DR27 closes.
4. **dr27's train.** When its result comes, fix every failure on your branch.
   dr27 names the likely ones: its two new classes, `ScreenOrderUITests`, `PhoneLibraryRowsTests`, `PhoneSettingsModelTests`, `LargeTextUITests`, and the iPhone size line.
5. **Your own train:** `python3 -I Scripts/agents/build-train.py request --agent dr27check --branch feature/dr27-iphone-transcribe-check --areas transcripts,phone,settings --classes <dr27's classes and yours> --ios-size --note "DR27 check"`. Wait for it with `Scripts/agents/wait_train.py`, fix, and report its exact Executed lines.
6. **dr27's four questions for the user** stay questions, but check each one's facts.

## Rules for this branch

- **Tonight from 23:00 or 02:00**, `make check` runs on this Mac for the release, and your type-checks wait for the heavy lock: keep reading and writing meanwhile.
  When it starts, the shared type-check work folders are cleared to make room, so your next type-check builds from the start.
- **The disk is at 10 to 11 GB free**, the type-checks' line. If a type-check says the disk is short, tell the orchestrator on the board, and delete nothing that isn't yours.
- **No test** plays sound, records from a microphone, reaches the network, or traps. Transcription tests use the scripted recognizer, never real speech recognition.
- **Nothing on this Mac** starts an iPhone simulator or turns VoiceOver on.

## Checks

- `make typecheck-ios`, `make typecheck-ios-tests` and `make typecheck-tests`;
- `make lint-tests` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check and the tools tests.

## Read first

- `AGENTS.md` (the user's standing rules, and how a task agent works).
- `Scripts/agents/briefs/2026-12-11/common.md` (its usage paragraph was for last night; the week reset at 07:00 on December 12).
- `Scripts/agents/briefs/2026-12-11/dr27.md`, dr27's own brief.
- `Issues/DR27.md`, `Issues/FU54.md` and `Issues/FR96.md`.
- `docs/user/transcribing.md` and `docs/architecture/state/transcription.md`.

## Report

At most 30 lines:
- READY or not, at a named tip;
- each finding, with its severity, its fix commit, and the test that proves it;
- the trains' exact Executed lines and the iPhone app's size;
- the checks' results;
- what the changelog should say for both apps, and why the iPhone lacks Clean Up;
- anything left, with any decision of yours marked as yours.
