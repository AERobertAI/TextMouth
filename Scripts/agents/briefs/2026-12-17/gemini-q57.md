# Q57: the iPhone's language picker interface tests take minutes each (Gemini 4 Neon)

Slug: `gemini-q57`. Issue: Q57 (`issuelib show Q57`), assigned to you.
Branch: `fix/q57-language-picker-speed-gemini`, made for you from local `main`.

`TextMouthiOSUITests/LanguagePickerUITests.swift` has two interface tests that run on GitHub's iPhone simulator in every train. On December 5 they took 100 to 300 seconds each, and one passed XCTest's 5-minute allowance. Tonight's trains (1217-2047, 1217-2247, 1218-0143) give `testArabicLaysTheScreenOutFromRightToLeft` 105 to 115 seconds and `testSpanishAndBackToSystem` 59 to 61 seconds. The issue's reading, not verified: the time goes to snapshots of the accessibility tree (swipes with `exists` and `isHittable` at each look, and `waitForLabel`'s whole-tree `elementsInOrder` after each swipe and a half-second sleep), not to the app.

## Items (one commit each)

1. **Find where the time goes,** from the code and the train logs: which loops run how many times, and what each look costs. Say it in your report with file:line. If you add timing lines to the test's log, keep them short and remove them before your last commit.
2. **Make both tests fast without dropping what they prove.** Each must still choose its language in the picker as a person would, see the screen change language (Arabic laid out from right to left; Spanish, then back to the system's language), and fail if that doesn't happen. Ways to look at: reach the row by its accessibility identifier or label with `waitForExistence` instead of swipes with snapshots; query only the elements needed instead of the whole tree; drop fixed sleeps in favor of waits for a condition. A longer allowance, a skip, or a test that proves less is not a fix.
3. **Make the tests fail with the picker broken** (say how you checked, e.g. a scratch commit that never applies the language, sent in the same train or not at all), so the speed didn't cost the tests their teeth.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show Q57`; `TextMouthiOSUITests/LanguagePickerUITests.swift` and the helpers it calls; `docs/developer/testing-tools.md` on the iPhone's interface tests.

## Builds tonight

Run the type-check directly with a 40-minute cap: `python3 -I Scripts/ios/typecheck.py --platform ios --tests --ref <tip> --agent gemini-q57 --wait 40`. If it gives up waiting for the lock, request the train anyway and say so. The interface tests run only on GitHub: never start a simulator on this Mac.

## Stop

Merge main with `--no-ff`; `make lint-tests`; the type-check above; one train with `--areas settings,phone --classes LanguagePickerUITests`; then end your turn as `outside.md` says. Report as `common.md` and `outside.md` say, in at most 30 lines: the two tests' times before (tonight's trains) and after (your train), where the time went, and documentation wording if any (edit no Markdown).
