# q63fix (Fable): library errors describe themselves, so a test failure prints the reason

Slug: `q63fix`. Issue: Q63 (read it and its comment of December 13: the cause and the fix are found).
**Your branch:** `git switch -c fix/q63-error-descriptions main`. Merge main with `--no-ff` before your train.

## Why

The libraries are built without Swift's reflection metadata (TL28), so XCTest prints a thrown error that has no description of its own as `TypeName(rawValue: <address>)`, and a failure's words are lost (make check, December 13: two Vision failures whose reason was only in the system log). `ReflectionPrintGuard` catches interpolations written inside a library, not XCTest's own printing.

## Your task

1. `PDFTextRecognitionError` (`TextMouth/Parsers/PDFTextRecognizer.swift:19`) conforms to `SelfDescribingCase` (`TextMouth/Base/SelfDescribingCase.swift`), describing `unavailable("reason")` and `failed("reason")`. Test beside `testRecognitionErrorReasonIsItsWords` (`TextMouthModuleTests/PDFTextRecognizerTests.swift`): `String(describing: error as any Error)` for each case; check that it fails without the conformance (say how you checked).
2. The other library error enums q63probe listed in board message #8562: for each, check whether it already describes itself (an extension may conform); give the rest the same conformance, each with a test of its description. No behavior changes, no new interface words: these descriptions are for logs and tests, never shown.
3. If a rule can stop the gap coming back (for example a check in the tools tests that every `Error` enum in a library conforms to `SelfDescribingCase` or `CustomStringConvertible`), add it, with its own test.

## How a Fable agent works this week (the user's rule, November 28)

Build until the type-checks are clean, request one train, write a handoff note in your report, and stop without waiting. If your usage runs out first, commit what compiles and say where you stopped.
- **Train:** `python3 -I -B Scripts/agents/build-train.py request --agent q63fix --branch fix/q63-error-descriptions --areas <the areas of your classes, from Scripts/test/areas.conf> --classes <your classes> --note "Q63"` (no app size change expected; add `--mac-size` if a library's size could move).
- Type-checks run one at a time under the heavy lock; the disk is tight. When the orchestrator posts a notice asking agents to hold type-checks, hold until its "make check ended" notice.
- Run Python from the main checkout only with `-B`. Every `rm` takes a literal or relative path. No test plays sound on this Mac; nothing here starts an iPhone simulator.

## Checks

The three type-checks (`make typecheck-ios`, `make typecheck-ios-tests`, `make typecheck-tests`), `make lint-tests`, `make lint-docs`, `doclib check`, and the tools tests.

## Report

At most 15 lines: the commits, the enums changed and those already fine, the tests, the checks, the train request, the handoff note.
