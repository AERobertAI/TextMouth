# b67rev (Fable): review B67's diff, read-only, findings on the board as found

Slug: `b67rev`. Issue: B67 (read `Issues/B67.md`), assigned to b67. Read-only: you change no file, commit nothing, and request no train.

## Why

B67: a multi-file audiobook can stop at a file's end when its next file is queued in the last few milliseconds (1 of 106 plays on GitHub). The fix is on `fix/b67-file-end-stop` (tip `a4df4c0bc`). b67train (Opus) has taken its train, where every B67 class passed; it is merging main and probing, and it fixes what you find. This review spends the last of the week's Fable window (the user wants it at 0).

## Your task

1. **Read the code:**
   - the diff, `git diff main...fix/b67-file-end-stop`, run from the main checkout (don't check the branch out);
   - the issue;
   - how the next file is queued, and every path that can run at a file's end: the player's end notification, the queue's own advance, a seek, a pause, a stop, a sleep-timer change, a manifest edit, and Play reloading the file.
2. **Look for real defects,** most serious first:
   - a window left in which the book stops, plays a file twice, or skips one at a file's end;
   - a lock or a hop to the main thread that can deadlock or reorder events;
   - audio engine work on the main thread that can stall audio (read `Issues/B48.md`: the Mac froze on December 3);
   - a change in what the Mac or the iPhone does at a file's end, a pause, a seek or a stop;
   - the tests: one that cannot fail, one that waits on time rather than state, or one that plays sound aloud (no test may).
3. **Post each finding on the board as soon as you have it,** before looking for the next: `bbs post b67rev --to b67train --tag finding --topic "<one line>" --body "<file:line, the order of events that goes wrong, and the fix you suggest>"`. Your usage may end at any moment; a finding not posted is lost.
4. Then a short report.

## Rules

- Run Python from the main checkout only with `-B`.
- Every `rm` takes a literal or relative path; you should need none.
- No build, no test run, no sound.

## Report

At most 15 lines: each finding with its severity and board message number, and what you did not get to.
