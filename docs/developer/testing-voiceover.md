# VoiceOver tests on GitHub
<!-- id: voiceover-tests-on-github; keys: TL50, XCUIVoiceOverService, voiceOverService, voiceover_probe, VOPROBE, currentSpeech, moveForward; src: Scripts/agents/runner_voiceover_probe.py, research/VOICEOVER-TESTS-2026-12-07.md -->

Part of [TextMouth's documentation](../../README.md).

Xcode 27's `XCUIDevice.shared.voiceOverService` turns VoiceOver on and off, moves it (`moveForward`, `moveBackward`, `moveIn`, `moveOut`), and gives back the words it spoke (`currentSpeech`).
It works on GitHub's runners, so a test can check what VoiceOver reads and that its focus stays put, which FR78's page needs.

## Never on this Mac
<!-- id: voiceover-tests-never-on-this-mac; keys: probe request key, TEXTMOUTH_VOICEOVER_PROBE, skip, teardown; src: Scripts/agents/runner_voiceover_probe.py, Scripts/agents/run-ios-ui-tests.py, TextMouthiOSUITests/VoiceOverProbeUITests.swift, TextMouthiOSUITests/VoiceOverProbeTeardown.swift, Scripts/agents/tests/test_run_ios_ui_tests.py -->

Turning VoiceOver on takes over the user's own VoiceOver, so only a request sent by hand with `"voiceover_probe": true` asks for these tests, and no train or suite sets the key.
Each test skips unless `TEXTMOUTH_VOICEOVER_PROBE` is 1.
`run-ios-ui-tests.py` hands that variable to the test runner on a GitHub runner only, and a Python test fails if any other tracked file names the key or the variable.
A test also leaves VoiceOver alone when it is on already, and turns it off in a teardown added before it turns it on.

## What works on a runner
<!-- id: voiceover-tests-what-works; keys: VoiceOverProbeUITests, VoiceOverMacProbeUITests, Navigation Style, XCTDaemonErrorDomain, FR78; src: TextMouthiOSUITests/VoiceOverProbeUITests.swift, TextMouthiOSUITests/VoiceOverProbeRecord.swift, Scripts/agents/probes/VoiceOverMacProbeUITests.swift, Scripts/agents/probes/voiceover-mac/VoiceOverMacProbe.yml, Scripts/agents/probes/voiceover-service-probe.swift; status: incomplete; issues: FU42 -->

- On the iPhone (the simulator, iOS 27.2), `VoiceOverProbeUITests` has two tests.
  VoiceOver starts in 7.5 to 8.6 s, a move takes about 0.5 s (the first 1.3 to 2.1 s), `currentSpeech` is immediate, and the words come with their hints ("Play Button adjustable ...").
  `moveIn` fails unless VoiceOver's Navigation Style is Groups, which no test sets, so the tests move forward and back only.
- The second test is FR78's model.
  VoiceOver is put on "Skip forward: Sentence" while the book plays aloud (as `TEXTMOUTH_UI_SOUND` allows on a runner).
  12 s later its words are the same and the next move reaches the element after it, while Where Am I? has changed.
- On the Mac a plain program is refused ("Not authorized for performing UI testing actions", `XCTDaemonErrorDomain` 41), even after `automationmodetool enable-automationmode-without-authentication`.
  Only a UI-testing bundle works: `VoiceOverMacProbeUITests`, in a project of its own that XcodeGen generates on the runner, over the Mac app's first window.
  VoiceOver starts in 4.2 s and speaks, but a move takes 7 to 9 s, the first two timed out at 10 s, and the moves stop at the Library's empty table.
  `moveIn` and `moveOut` work there.
- Every call is written as it returns, on a line that begins `VOPROBE` in `ios-ui.log` or the Mac job's log, and is bounded by a budget, so a call that never returns still leaves its record.

Not done: a Mac test with a book open, so that VoiceOver starts in the book, and the rest of Formatted Text's focus tests.
The research page holds the runs and the times.

## The formatted text tests
<!-- id: voiceover-tests-formatted-text; keys: FormattedTextVoiceOverUITests, formatted-hold, formatted-follow, Current location, B58, currentLocationWords, wordsWhereVoiceOverIs, requireSound; src: TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift, TextMouthiOSUITests/VoiceOverProbeRecord.swift, TextMouthiOSUITests/TextMouthUITestCase.swift, Scripts/agents/runner_voiceover_probe.py; status: incomplete; issues: FU46 -->

`FormattedTextVoiceOverUITests` has FR78 phase 2's two tests on the iPhone's formatted text, phase 3's test of its structure, phase 4's test of a web link, and B58's pause test.
They follow the probe's rules above, and the two of phase 2 and the pause test press Play, which sounds, so they also need the runner's leave to sound; a run asks for both by hand: `"classes": ["FormattedTextVoiceOverUITests"]` and `"voiceover_probe": true`, through `github_run.run_remotely`.
Each test writes its calls as `VOPROBE formatted-hold`, `VOPROBE formatted-follow`, `VOPROBE formatted-pause`, `VOPROBE formatted-structure`, or `VOPROBE formatted-links` lines in `ios-ui.log`, which the result keeps whether the test passes, fails, or never ends.
The tests that play fail by name on any "Current location" VoiceOver says while the book plays (`currentLocationLines`).
The page marks a paragraph only while the book rests, since a mark that went with the speech made VoiceOver say it once a paragraph ([Following the speech](../architecture/formatted-text.md#following-the-speech)).

- `testVoiceOverStaysOnItsParagraphWhileTheBookPlays` (the hold test): the book is a chapter of twenty short paragraphs, each begun by a mark no other holds.
  With the settings as they start, VoiceOver is put on a paragraph far enough on that speech does not reach it, the book plays for 10 seconds, and VoiceOver is still on it and has said nothing new.
  Each paragraph's words are its text.
- `testThePausedBooksParagraphIsMarkedAndThePlayingBooksIsNot` (the pause test): the book is twenty one-line paragraphs, each begun by its mark.
  With the book playing, a second after VoiceOver is on, the test presses Pause as a VoiceOver user does, a tap and then, unless the tap pressed it, a double tap, waiting for the button's new name (`pressUnderVoiceOver`), and listens 3 seconds to what VoiceOver says by itself.
  It walks VoiceOver back to the first paragraph, and asserts that VoiceOver heard the mark, by itself or on a paragraph, and read at most one paragraph as the current location.
  It then presses Play and asserts that from the press on VoiceOver says no "Current location", and nothing at all in 10 seconds on the Play / Pause button.
  Run 48932039809 (iPhone 17, iOS 27.2) passed: VoiceOver said "Current location" once by itself within half a second of Pause, on the button, on none of the 20 paragraphs, and nothing as the mark went at Play.
- `testMoveVoiceOverFollowsTheSpeechInTheTextAndNotOutsideIt` (the follow test): with Move VoiceOver to the spoken paragraph on, VoiceOver, once in the text, goes to later paragraphs without being moved.
  Put on Skip forward: Sentence, a control outside the text, it stays there while the book plays on (question 46: nothing brings it back).
  The setting is turned on as an iPhone that had Follow in Braille on has it, by the old preference at launch, so the carried value is tested too.
- `testVoiceOverReadsTheBooksListsAndTable` (the structure test): the book is a Markdown file of a bulleted list holding emphasis, a task list, a list numbered from 3, a table with a header row, a quotation, and code, each after a paragraph that says what follows.
  The book is never played, so the test makes no sound, and its mark, set before VoiceOver is turned on, never changes.
  VoiceOver moves forward from the reader's top, at most 50 moves, until the last paragraph, and every move's words are a `VOPROBE formatted-structure` line.
  The test asserts only that VoiceOver reached every part and the end; the words are for a person to read.
  What the run on GitHub (48226300051) heard is in [the page](../architecture/formatted-text.md#what-voiceover-says-in-the-structure), and the run came before the checklist's box lost its name, so the next run should hear each item once.
  The service has no rotor, so VoiceOver's list and table commands are not tried.
- `testADoubleTapOnALinkAsksUnderVoiceOver` (the links test): the book is one Markdown file with one web link, "the harbour site", to example.com.
  VoiceOver moves forward to the link, at most 30 moves, and a double tap on the link asks the question; VoiceOver moves to Cancel, and a double tap on Cancel closes it.
  The service has no press, so the test tries the element's own double tap, which with VoiceOver on presses what VoiceOver is on.
  Open is never pressed, and the book never plays, so the test makes no sound and needs only the probe's leave.
  It asserts that the question appeared with its title, that it closed, and that TextMouth stayed in front.
  Run 48279232577 (iPhone 17, iOS 27.2) passed, and what VoiceOver said is in [the page](../architecture/formatted-text-links.md#web-links).
  After Cancel VoiceOver was on the word before the link, and the test only records that (FU46).
- `currentSpeech` gives only the last thing VoiceOver said, and after a pause that may be "Current location", which names no element.
  So a test finds VoiceOver's place by moving: a move answered by "Current location" alone is read again by a move back and a move forward (`wordsWhereVoiceOverIs`), twice at most.
- The service moves VoiceOver and reads its words, and has no call for a double tap or the two-finger double tap, so a paragraph's press, a part button's press, and Play from VoiceOver's place stay hand checks; the links test uses the element's own double tap instead.

## Folder Settings and Feed Settings
<!-- id: folder-settings-voiceover-tests; keys: FR87, focus, Done, Back, Feed Info; src: TextMouthiOSUITests/PhoneFolderSettingsVoiceOverUITests.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift; status: incomplete; issues: B104 -->

`PhoneFolderSettingsVoiceOverUITests` needs the probe and sound permissions because it turns on VoiceOver and types during setup.
Both tests check the bottom button before the row, so a failure at Done can leave the row untested.
After Done from the bottom button, VoiceOver can land on Back (B104).
The log prefixes are `VOPROBE folder-settings` and `VOPROBE feed-settings`.

## How an import ends, under VoiceOver
<!-- id: import-end-voiceover; keys: ImportEndUITests, VOPROBE, VoiceOverUITestSupport, pressUnderVoiceOver, currentSpeech, announcementDidFinishNotification; src: TextMouthiOSUITests/ImportEndUITests.swift, TextMouthiOSUITests/VoiceOverUITestSupport.swift -->

- `ImportEndUITests` has three tests that turn VoiceOver on, by the probe's rules, with `"classes": ["ImportEndUITests"]`, `"voiceover_probe": true`, and leave to sound for the third, which types.
  Their lines begin `VOPROBE import-finished`, `VOPROBE import-alert`, and `VOPROBE import-answered`.
  - `testVoiceOverHearsThatAnArchiveFinished` checks that the last words after a cold launch include the archive's finish.
  - `testVoiceOverHearsTheAlertAndThenTheQuestion`: the alert's words, OK pressed, then the question's.
  - `testVoiceOverHearsTheEndAfterTheAnswer` checks for "Finished importing" in the last words after Keep Both.
- In `VoiceOverUITestSupport.swift`, `pressUnderVoiceOver` taps, then double taps only if the tap did not activate the control.
  `listen` samples what VoiceOver says without further input.
- `currentSpeech` gives announcements back too, as the last thing VoiceOver was given to say: words it was cut off in count as said.
  Only the app gets `UIAccessibility.announcementDidFinishNotification`, so these tests cannot establish whether VoiceOver finished or retried the announcement.

## Recovery, storage and reader commands
<!-- id: recovery-storage-voiceover-tests; keys: index-recovery, VOPROBE, timers, presets, drafts; src: TextMouthiOSUITests/LibraryRecoveryVoiceOverUITests.swift, TextMouthiOSUITests/PhoneLibraryStorageVoiceOverUITests.swift, TextMouthiOSUITests/PhoneTimerAndMoveVoiceOverUITests.swift, TextMouthiOSUITests/TextDraftUITests.swift, TextMouthiOSUITests/ProtectedImportUITests.swift -->

- `LibraryRecoveryVoiceOverUITests` records where iOS starts focus without requiring a particular control.
  For VoiceOver at launch, launch once first with it off so a slow first start cannot exhaust the wait.
  After each step the test listens for four seconds, then moves forward and back to check focus.
  Look for `VOPROBE index-recovery` after Try Again, Continue Reading and Rebuild Library Index.
- `PhoneLibraryStorageVoiceOverUITests` follows duplicate selection, preset edits and Redo Text Extraction through their questions, checking the return to the screen and the result.
- `PhoneTimerAndMoveVoiceOverUITests` checks adding and removing steps, then in a separate test follows Move to Library back to Book Actions and the feed row.
  Its comparison takes the first 64 characters because the service truncates announcements.
- `TextDraftUITests` listens for the unsaved text question.
  `ProtectedImportUITests` checks the password refusal and that focus stays in the locked reader's question.
