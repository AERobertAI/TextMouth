# fu54check (Opus): check and fix FU54, the iPhone's speech model download

Slug: `fu54check`. Issue: FU54 (P1, iPhone; it holds 0.6.8 under the user's parity rule).
**Your branch:** `git switch -c feature/fu54-iphone-speech-model-check 53e93a549`.
- That is fu54's tip on `feature/fu54-iphone-speech-model`.
- If fu54 adds commits after this, merge them into your branch with `--no-ff`.

## What fu54 built

`Scripts/agents/briefs/2026-12-11/fu54.md` is its brief, and its report is `build/orchestrator/dec11/fu54-report.md` in the main checkout.
- **The download:** `TextMouth/Phone/PhoneSpeechModelDownload.swift`.
- **The section:** `TextMouth/Platform/iOS/Views/Settings/PhoneTranscriptionSettingsSection.swift`, a Transcription section in the iPhone's Settings that shows the speech model's state, with Download and Cancel Download.
- **Wording and setting:** `PhoneSettingsWording`, `PhoneSettingsModel`, and four new lines translated into 24 languages.
- **Tests:** `PhoneSpeechModelDownloadTests`.
- **Docs:** `docs/user/transcribing.md`, `docs/user/settings.md`, and `docs/architecture/state/transcription.md`.

## Why it matters tonight

FMT63 D4, merged today, lets the iPhone name a talking book's placeholder chapters from their audio. It does so only with Apple's speech model for the book's language on the phone, and before FU54 nothing on the iPhone could download one.
0.6.8 is released tonight after `make check`, once FU54 is merged, so a clean, checked branch is the goal.
- Your train request rides the train after FR78 phase 5's and FU53's merges, with the orchestrator's merge request for your tip, at about 17:00 by the orchestrator's estimate.
- Fix everything before you request it, so that train can be FU54's merge gate.

## Your task

Review fu54's own commits, then fix what you find on your branch, with tests. Look at least at:
1. **The download against Apple's API.** Read the iOS 27 SDK headers for `AssetInventory`, `AssetInstallationRequest`, `SpeechTranscriber` (`supportedLocales`, `installedLocales`) and `reserve`.
   - Is installed, needs download, downloading, cancelled and failed each read right?
   - Does Cancel stop the download and install nothing?
   - What happens when TextMouth leaves the screen mid-download, or the phone has no network or too little space?
   - Is "about 140 MB" true for each language, or only for English?
2. **Shared, not copied.** Compare it with the Mac's download in `TranscriptionSheetModel` and `TranscriptionModelInstaller.swift`, and the Mac's `TranscriptionSettingsSection`.
   - Whatever the iPhone copies instead of sharing, make it shared (`project.yml`'s iPhone sources, `#available(iOS 26.0, macOS 26.0, *)`), or report the duplication with its size.
   - The Mac's behaviour must not change.
3. **Which language.** The naming hears the book's own language (`docs/user/transcribing.md`, "Naming chapters at import"), and the section downloads the chosen Transcription language's model.
   - Do the section's footer and the docs say that truly?
   - Is the Transcription language one setting shared with the Mac, and does it sync? If so, what does that mean for the iPhone?
4. **VoiceOver.** The picker, the state, Download, the progress and Cancel Download are each one element with a label that says what it is.
   - Progress is announced as on the Mac, and not on every percent.
   - Nothing moves VoiceOver's focus unasked.
   - Read the SwiftUI code as VoiceOver would meet it.
5. **The 4 new lines in 24 languages.** Check the meaning in a sample, at least German, French, Spanish, Japanese and Arabic. Is each line said as the Mac says the same thing?
6. **Tests.** Would each one fail if its rule broke? Prove it by reading.
   - If GitHub's test branch is free, also run a break-proof run (one scratch commit, the iPhone's unit tests of your classes) and post on the board before you send it.
   - No test downloads, plays sound or traps.
7. **Docs** against the code, and `doclib affected` for anything missed.

## Checks

- `make typecheck-tests`, `make typecheck-ios-tests` and `make typecheck-ios`;
- `make lint-tests` and `make lint-docs`;
- `doclib lint --against main` and `doclib check`;
- the l10n check AGENTS.md names.
- **Train.** One train, after your fixes: `python3 -I Scripts/agents/build-train.py request --agent fu54check --branch feature/fu54-iphone-speech-model-check --areas phone --classes <the classes> --ios-size --note "FU54 check"`. It is held until the merges before it are on main, then leaves.
- Comment FU54 with what you found and fixed (`issuelib comment`). The orchestrator closes it at the merge.

## Read first

- `AGENTS.md`.
- `Scripts/agents/briefs/2026-12-11/common.md`. Its usage paragraph was for last night: the weekly window reset at 07:00 on December 12, so work at a normal pace.
- `Issues/FU54.md`, `Issues/DR27.md`, fu54's brief and report.
- The FMT63 D4 reports: `build/orchestrator/dec11/fmt63d4-report.md` and `fmt63d4check-report.md`.
- `docs/agents/writing-docs.md`.

## Report

At most 30 lines:
- each finding: its severity, whether you fixed it, and its commit;
- the train's exact "Executed" lines for both apps, and the iPhone app's size;
- the checks' results;
- duplication with its size;
- the translations you checked;
- READY or not, and your final tip;
- for the changelog, one plain sentence that says where the iPhone downloads a model and what it downloads.
