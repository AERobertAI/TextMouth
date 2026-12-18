# B50: an iPhone sheet's farewell of two sentences starts the book when VoiceOver finishes, not at the 4-second limit (Gemini 4 Neon)

Slug: `gemini-b50`. Issue: B50 (`issuelib show B50`), assigned to you.
Branch: `fix/b50-farewell-joined-words-gemini`, made for you from local `main`.

**The problem.** `PhoneSheetFarewell.say(_:thenRun:)` (`TextMouth/Platform/iOS/Views/Reader/PhoneReaderSheetContent.swift`) has VoiceOver say its sentences as one announcement:
- `PhoneAnnouncer.say(inOrder:)` joins them.
- It then waits only for the last sentence: `PhoneAnnouncementWait.run(start, after: last, ...)`.
- `heard(_:)` compares VoiceOver's finished words with `==`.

So with two or more sentences, VoiceOver's finished words are the joined ones and never match. The book starts only at the limit (`PhoneSleepTimerModel.longestWaitBeforePlaying`, 4 seconds). One example: the sleep timer's sheet closing with "Sleep timer cancelled." after other sentences.

## Items (one commit each, with its tests)

1. **The fix.** Compute the announced words once (`PhoneAnnouncer.joined(words)`), and pass the same value to the announcement and to the wait. Look for every other caller of `PhoneAnnouncementWait.run` or `say(inOrder:)` that waits for words it didn't announce, and fix those the same way.
2. **Tests,** in the iPhone's unit bundle, each failing with the fix undone. Say how you checked: a scratch harness, or by reading.
   - A two-sentence farewell starts the book when the joined words finish, not at the limit.
   - A one-sentence farewell still starts the book when its words finish.
   - A farewell whose words never finish still starts the book at the limit.

## Read first

`AGENTS.md`; `common.md`; `outside.md`; `issuelib show B50`; `PhoneReaderSheetContent.swift`; `PhoneAnnouncer` and `PhoneAnnouncementWait` (find them with `doclib find "announcement wait"` or `grep -rn`).

## Stop

Merge main with `--no-ff`; `make lint-tests`; both type-checks directly with `--wait 40` (`--platform ios --tests`, then `--platform macos --tests`); one train with `--areas phone,speech` and your classes; then end your turn as `outside.md` says. Report in at most 30 lines, with the documentation wording (edit no Markdown) and a changelog sentence for the iPhone.
