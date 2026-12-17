# R07, R86, R96: three lean fixes in Book and ReaderViewModel (Sonnet)

Slug: `lean1`. Issues: R07, R86, R96 (`issuelib show R07 R86 R96`), assigned to you. Each is a draft of the lean audit, `research/LEAN-AUDIT-2026-11-28.md` (drafts L01, L83, L94).
Branch: make `refactor/lean1-hash-heading-commands` from **70462b1f4** (`git switch -c refactor/lean1-hash-heading-commands 70462b1f4`).

## Items (one commit each, with its test)

1. **R07.** `Book.hash(into:)` (`TextMouth/Models/Book.swift`, about lines 1114-1170) combines about 52 fields. Make it `hasher.combine(storage.id)`, with a comment that `==` compares the id among its fields, so equal books still hash equal. Keep `==` as it is. Before changing it, read every `Set<Book>`, `[Book: …]` and `Hashable` use of `Book` (and SwiftUI `onChange(of:)` on a book), and say in the report that none relies on two books with one id hashing apart. `BookBoxTests` and `UnknownKeysTests` assert that equal books hash equal; add a test that two books with one id and different fields hash alike, and that a book still finds itself in a set after a field changes.
2. **R86.** `timeEstimateForHeading` (`ReaderViewModel.swift`, about lines 1131-1157) works out the heading's span again; use `estimatedCharsInHeading(heading)` (`ReaderViewModel+WhereAmI.swift`, about lines 776-787), keeping the content guard and the audio and text formulas. A test that both give the same span for a book's headings, including its last heading and a heading with no text.
3. **R96.** `setupNotifications` (`ReaderViewModel.swift`, about lines 1339-1499, guard at 1281-1288) repeats the same guarded sink for 22 commands. Add `onTargetedCommand(_ names: Notification.Name..., perform:)` that merges the publishers (so the Where Am I and Speak Info pairs fit) and replace the 22 blocks with one-line calls. Leave `didBecomeActive`, `restartSleepTimer`, the settings sinks, and `continueToNextBook` alone. Every command must still reach only the window it targets: name the existing routing tests in your train, and add one that a command for another window does nothing here.

Line numbers are from the audit of November 28; check them. `ReaderViewModel` is shared with the iPhone: `make typecheck-ios` must stay at 0 errors.

## Neighbours

No other agent works in `Book.swift` or `ReaderViewModel.swift` tonight. Claim them.

## Read first

`AGENTS.md`; `common.md` (with the usage override: keep working until the API refuses you); the three drafts in the audit.

## Stop

Merge main with `--no-ff`; `make typecheck-tests REF=<tip>`, `make typecheck-ios`, `make typecheck-ios-tests`, `make lint-tests`, the tools tests; one last train with `--areas reader-text,headings,windows,library,phone --classes BookBoxTests,UnknownKeysTests,ContentAnalysisMergeTests,<your classes>`; wait, fix, repeat until your classes pass. Report as `common.md` says, at most 40 lines, with the lines saved by each item.
