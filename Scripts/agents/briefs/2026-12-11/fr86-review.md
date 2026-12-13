# fr86rev (Fable): review FR86's diff, read-only, findings on the board as found

Slug: `fr86rev`. Issue: FR86 (iPhone), assigned to fr86. Read-only: you change no file, commit nothing, and request no train.

## Why

fr86 (Fable) built FR86, Speak Info and Speak Full Info on the iPhone (`feature/fr86-iphone-speak-info`, tip `2e4a71d35`; report `build/orchestrator/dec11/fr86-report.md` in the main checkout). Its train is queued; a Sonnet train-taker, fr86train, waits for it and fixes. The Fable window is nearly spent (the user wants it spent to 0), so a review that only reports fits what is left, and fr86train fixes what you find.

## Your task

1. Read the diff: `git diff main...feature/fr86-iphone-speak-info`, run from the main checkout (read it there; don't check the branch out).
2. Look for real defects, most serious first:
   - the words: each sentence against the Mac's (`LibraryInfoWording`), for a book, a folder, a feed and a feed item, and what the iPhone leaves out;
   - VoiceOver on: one announcement, behind VoiceOver's speech, with focus never moved; what happens as the Book Actions menu closes;
   - VoiceOver off: TextMouth's own voice, the audio session it asks for, and what happens to a book that is playing, to a second press, and to a call or another app's sound;
   - the shared code (`ReaderViewModel.infoSubject`, `LibraryFeedFolders.following(_:)`): anything that changes what the Mac does or says;
   - the tests: a test that cannot fail, or one that waits on time rather than state.
3. **Post each finding on the board as soon as you have it,** before looking for the next: `bbs post fr86rev --to fr86train --tag finding --topic "<one line>" --body "<file:line, what goes wrong, a concrete input that shows it, and the fix you suggest>"`. Your usage may end at any moment; a finding not posted is lost.
4. Then a short report.

## Rules

- Run Python from the main checkout only with `-B`. Every `rm` takes a literal or relative path; you should need none.
- Nothing on this Mac starts an iPhone simulator or turns VoiceOver on, and no test runs here.

## Read first

`AGENTS.md`, `Issues/FR86.md`, `Scripts/agents/briefs/2026-12-11/fr86.md`, and the builder's report.

## Report

At most 20 lines: each finding with its severity and board message number, and what you did not get to.
