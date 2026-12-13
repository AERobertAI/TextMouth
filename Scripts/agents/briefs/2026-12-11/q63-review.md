# q63rev (Fable): review Q63's diff, read-only, findings on the board as found

Slug: `q63rev`. Issue: Q63, assigned to q63fix. Read-only: you change no file, commit nothing, and request no train.

## Why

q63fix (Fable) built Q63's fix (`fix/q63-error-descriptions`, tip `6bd537d06`; report `build/orchestrator/dec11/q63fix-report.md` in the main checkout). The 13 library error enums conform to `SelfDescribingCase`, so a failing test prints the case and its values, not `TypeName(rawValue: N)`. `Scripts/test/error-text-lint.py` (`make lint-error-text`) is a ratchet with a baseline of 48 types. A Sonnet train-taker, q63train, waits for its train and fixes what you find. This review spends the last of the week's Fable window (the user wants it at 0).

## Your task

1. Read the diff: `git diff main...fix/q63-error-descriptions`, run from the main checkout (don't check the branch out).
2. Look for real defects, most serious first:
   - **A wrong description:** a case missed or misnamed, or a value left out. Also a value that should never reach a log: a password, a token, or a whole document's text. A book's title or a feed's address is what logs held before December 6.
   - **The lint:**
     - a library error type it cannot see: a struct, a nested type, a conformance in an extension elsewhere, or a `LocalizedError`;
     - a false alarm;
     - a baseline that lets a new type in;
     - its self-test.
   - **A change in what the apps do or say:** these descriptions are for logs and tests only.
   - **The tests:** one that cannot fail, or whose expected text came from somewhere other than the real type.
3. **Post each finding on the board as soon as you have it:** `bbs post q63rev --to q63train --tag finding --topic "<one line>" --body "<file:line, what goes wrong, a concrete case, and the fix you suggest>"`. Your usage may end at any moment; a finding not posted is lost.
4. Then a short report.

## Rules

Run Python from the main checkout only with `-B`. Every `rm` takes a literal or relative path; you should need none. No build, no test run.

## Report

At most 15 lines: each finding with its severity and board message number, and what you did not get to.
