# fr85rev (Fable): review FR85's diff, read-only, findings on the board as found

Slug: `fr85rev`. Issue: FR85 (iPhone), assigned to fr85. Read-only: you change no file, commit nothing, and request no train.

## Why

fr85 (Fable) built FR85, New from Text… on the iPhone (`feature/fr85-iphone-new-from-text`, tip `981c5f762`; report `build/orchestrator/dec11/fr85-report.md` in the main checkout). Its train is queued; a Sonnet train-taker, fr85train, waits for it and fixes. The Fable window is nearly spent (the user wants it spent to 0), so a review that only reports fits what is left, and fr85train fixes what you find.

## Your task

1. Read the diff: `git diff main...feature/fr85-iphone-new-from-text`, run from the main checkout (read it there; don't check the branch out).
2. Look for real defects, most serious first:
   - the book made from the text: its title, author, encoding, the staged package, the duplicate question, and that it matches the Mac's book from the same text;
   - VoiceOver: the first focus, the order, labels and hints, and what is said after Add to Library (the Mac says "Finished importing …" only when an import ran long; the iPhone always does);
   - the clipboard: iOS's paste question, a refusal, and an empty clipboard;
   - the shared code: anything that changes what the Mac does;
   - the tests: a test that cannot fail, or one that waits on time rather than state.
3. **Post each finding on the board as soon as you have it,** before looking for the next: `bbs post fr85rev --to fr85train --tag finding --topic "<one line>" --body "<file:line, what goes wrong, a concrete input that shows it, and the fix you suggest>"`. Your usage may end at any moment; a finding not posted is lost.
4. Then a short report.

## Rules

- Run Python from the main checkout only with `-B`. Every `rm` takes a literal or relative path; you should need none.
- Nothing on this Mac starts an iPhone simulator or turns VoiceOver on, and no test runs here.

## Read first

`AGENTS.md`, `Issues/FR85.md`, `Scripts/agents/briefs/2026-12-11/fr85.md`, and the builder's report.

## Report

At most 20 lines: each finding with its severity and board message number, and what you did not get to.
