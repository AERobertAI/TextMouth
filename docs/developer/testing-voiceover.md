# VoiceOver tests on GitHub
<!-- id: voiceover-tests-on-github; keys: TL50, XCUIVoiceOverService, voiceOverService, voiceover_probe, VOPROBE, currentSpeech, moveForward; src: Scripts/agents/runner_voiceover_probe.py, research/VOICEOVER-TESTS-2026-12-07.md -->

Part of [TextMouth's documentation](../../README.md).

Xcode 27's `XCUIDevice.shared.voiceOverService` turns VoiceOver on and off, moves it (`moveForward`, `moveBackward`, `moveIn`, `moveOut`), and gives back the words it spoke (`currentSpeech`).
It works on GitHub's runners, so a test can check what VoiceOver reads and that its focus stays put, which FR78's page needs.

## Never on this Mac
<!-- id: voiceover-tests-never-on-this-mac; keys: probe request key, TEXTMOUTH_VOICEOVER_PROBE, skip, teardown; src: Scripts/agents/runner_voiceover_probe.py, Scripts/agents/run-ios-ui-tests.py, TextMouthiOSUITests/VoiceOverProbeUITests.swift, TextMouthiOSUITests/VoiceOverProbeTeardown.swift, Scripts/agents/tests/test_run_ios_ui_tests.py -->

Turning VoiceOver on takes over the user's own VoiceOver, so only a request sent by hand with `"voiceover_probe": true` asks for these tests, and ordinary suites leave the key unset.
Each test skips unless `TEXTMOUTH_VOICEOVER_PROBE` is 1.
`run-ios-ui-tests.py` hands that variable to the test runner on a GitHub runner only, and a Python test fails if any other tracked file names the key or the variable.
A test also leaves VoiceOver alone when it is on already, and turns it off in a teardown added before it turns it on.

## A run that settles its question
<!-- id: runs-that-settle; keys: tries, repeats, cases, rare fault, focus bench, plan of a run; src: Scripts/agents/runner_voiceover_probe.py -->

The user's rule for every slow run, VoiceOver's above all: don't wait an hour for one or two tries of each case.
Before a run is sent, its plan says:
- **The cases:** one repeats the user's exact steps, and the others change one thing at a time.
- **The tries of each case,** and how rare a fault they would still miss.
  The numbers are the orchestrator's: 30 tries without a failure rule out one in ten, and 60 one in twenty.
  A fault that belongs to a window or a launch is counted in windows or launches.
- **What it does when a case fails:** the rest of its time goes to that case and its nearest neighbours.
- **Its time:** a job's whole limit, or several jobs that each say something alone.
  The bench's first build takes about 9 minutes and a window about 35 seconds, or up to a minute with several sheets.
  A bench stopped at its job's limit keeps no record, so it ends by itself before that.
- **That each case can be heard:** compare the words a new case waits for with the log of an earlier run in the same place.
  A case whose words VoiceOver never says there measures nothing, and the run still ends as `PASSED`.
- **The book each window opens:** the bench's reader is the book read last, so windows with another book come after all others.

Every commit the run builds is compiled on the Mac first, a bench-only one too: `python3 -I Scripts/ios/typecheck.py --platform macos --ref COMMIT` (`make typecheck-mac` checks only HEAD).

The report gives tries and failures for each case, and what stays open.

## The time that VoiceOver takes
<!-- id: voiceover-tests-time; keys: speaking rate, fastest, Play button, typeKey, 1.16 seconds, moves, usual rate; src: -->

Most of a Mac test's time goes into VoiceOver's speech and XCTest's waits, and two changes shorten both.
They were measured in run 51637923677, and are in the VoiceOver bench, which is not on main yet.

- **The fastest rate.**
  "Play button" takes 0.33 s and not 1.16.
  The bench raises the rate as a listener does: with VO, Command and Shift held down, Right Arrow until VoiceOver says "Rate", then Up Arrow until it says nothing new.
  The length of "Play button" in the report tells whether that worked.
- **Quicker moves.**
  A move takes 0.4 s and not 1.2, since XCTest waits twice for a key that VoiceOver keeps for itself, and the bench cuts those waits short.
  The last move before a step that is measured keeps its 1.2 s, so that VoiceOver has been on the control as long as in earlier runs.

The usual rate is still needed:
- to prove that a phrase is said to its end, since a longer phrase can be broken off for longer, and most listeners don't use the fastest rate;
- to compare with a run that was measured at the usual rate.

In a [list of parts](testing-github-list.md), the parts at the usual rate come before the fast ones, until a result has shown that the rate is put back between two parts.

## Testing where VoiceOver lands
<!-- id: testing-voiceover-arrival; keys: B104, VoiceOverArrivalTests, VoiceOverLandingTests, PhoneValueRowTests, focus, retry, silent landing; src: TextMouthProductionTests/VoiceOverArrivalTests.swift, TextMouthProductionTests/VoiceOverLandingTests.swift, TextMouthProductionTests/SheetKeysTests.swift, TextMouthProductionTests/BookSettingsSheetTests.swift, TextMouthProductionTests/KeptCopiesSheetTests.swift, TextMouthiOSTests/PhoneValueRowTests.swift, TextMouth/Services/VoiceOverArrival.swift, TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, Scripts/test/areas.conf, project.yml -->

A landing tells the app where VoiceOver went.
It does not prove that VoiceOver spoke.
A silent landing on the requested control ends the wait just as a spoken one does.

The [arrival rules](../architecture/state/voiceover-landing.md#where-voiceover-lands) can be tested without turning VoiceOver on.

- `VoiceOverArrivalTests` runs on both platforms and tries every order of up to six events.
  A clock and a recorder check when the app asks, including when the first system landing comes after the request.
  A repeat on the same control must leave a retry possible.
  A move to a different control after that landing must cancel it.
- On the Mac, `VoiceOverLandingTests` uses windows that never appear.
  It checks Play in a background reader, a return to a sheet's opener and repeated landings on the same segment through different AppKit objects.
  The Mac's `accessibility` area includes both classes.
- `SheetKeysTests` checks the return from Bookmarks and Search in Book to the reader's speed label.
  An offscreen window never loses the keyboard, so the test posts `NSWindow.didResignKeyNotification` to end the previous page's claim on landings.
  It records `arrivalCount(of:)` before hosting each panel and waits for an increase.
  A positive count alone can belong to an earlier arrival, before this panel has registered where to return.
  Separate cases start with that earlier arrival or with a previous reader's page in front.
  Each checks the landing on the speed label and then in the sheet before testing the return.
- `BookSettingsSheetTests` and `KeptCopiesSheetTests` find the sheet after it opens, when the current arrival may already have been counted.
  Waiting for another increase could time out.
  Before pressing Done they check that the sheet has asked `VoiceOverLanding` for a return and its parent has registered it for this closing.
  When AppKit reuses a sheet, the previous request can survive after the parent has used its registration.
- On the iPhone, `PhoneValueRowTests` checks that the right sheet is in front, that Back cannot pass for a list row and that a paragraph counts as a landing in its web view.

On a GitHub runner, check the words separately from the destination.
Listen before moving VoiceOver to check its place, since the move itself can interrupt speech.
Record a missing, repeated or cut-off reading even if the final control is right.

## What works on a runner
<!-- id: voiceover-tests-what-works; keys: VoiceOverProbeUITests, VoiceOverMacProbeUITests, Navigation Style, XCTDaemonErrorDomain, FR78; src: TextMouthiOSUITests/VoiceOverProbeUITests.swift, TextMouthiOSUITests/VoiceOverProbeRecord.swift, Scripts/agents/probes/VoiceOverMacProbeUITests.swift, Scripts/agents/probes/voiceover-mac/VoiceOverMacProbe.yml, Scripts/agents/probes/voiceover-service-probe.swift -->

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
- **`currentSpeech` repeats VoiceOver's last words at every call, and VoiceOver says nothing for it.**
  Twenty equal answers in two seconds are one phrase, and whether VoiceOver said it twice they can't tell.
  `phrases` puts equal answers together, and `TEXTMOUTH_UI_LOG` ([building for the iPhone](building-ios.md)) hands a test the app's lines on where VoiceOver landed, with their times.
- **An iPhone test turns VoiceOver on before the app starts, as a listener has it, and moves from the controls to what it checks.**
  Turned on later, VoiceOver lists the screen anew and finds what it would have passed over, as it did with the formatted text (B357).
- **VoiceOver reads a web page before XCTest asks it for anything.**
  iOS decides once for each kind of element in a process whether a web text's value is its own words: yes where a test tool asks first, no where VoiceOver does.
  Where XCTest had asked first, VoiceOver said every paragraph twice and left out the headings' levels, whatever the app did (B356).
- **Go to a button in a web page by VoiceOver's moves, not by a tap.**
  VoiceOver's landing scrolls the page, and XCTest can take the button's place from before that: once in fourteen presses the tap fell 38 points beside it, on nothing.
  The double tap that followed pressed a button VoiceOver wasn't on, and VoiceOver ended up below the text.
- The simulator's VoiceOver takes no key for a faster rate: with Control, Option, Command and Shift held, nine presses of an arrow were never answered, in three launches.
  In both launches that then typed a plain L, the app went to the Library, as Command-L does.
  So send no such keys, and read what a key reached the app as (`TEXTMOUTH_UI_KEYS`).
- **On the Mac about one key press in a hundred reaches the app twice**, 0.1 to 0.9 s apart, both with one timestamp and from `testmanagerd`: the system hands the test tool's press over twice.
  A sheet that closes as soon as it opens may be that.
  The bench leaves such an opening out, and the app has no guard against it, since no real keyboard has shown it.
- Every call is written as it returns, on a line that begins `VOPROBE` in `ios-ui.log` or the Mac job's log, and is bounded by a budget, so a call that never returns still leaves its record.

The Mac probe above opens the Library, so it cannot check what VoiceOver says on Play in a reader.
The research page holds the runs and the times.

## The formatted text tests
<!-- id: voiceover-tests-formatted-text; keys: FormattedTextVoiceOverUITests, formatted-hold, formatted-follow, Current location, B58, currentLocationWords, wordsWhereVoiceOverIs, requireSound; src: TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift, TextMouthiOSUITests/VoiceOverProbeRecord.swift, TextMouthiOSUITests/TextMouthUITestCase.swift, Scripts/agents/runner_voiceover_probe.py -->

`FormattedTextVoiceOverUITests` has FR78 phase 2's two tests on the iPhone's formatted text, phase 3's test of its structure, B58's pause test, two tests of the way to the text, and three of a long page's cost.
They follow the probe's rules above, and the two of phase 2 and the pause test press Play, which sounds, so they also need the runner's leave to sound; a run asks for both by hand: `"classes": ["FormattedTextVoiceOverUITests"]` and `"voiceover_probe": true`, through `github_run.run_remotely`.
Each test writes its calls on `VOPROBE` lines of `ios-ui.log`, which the result keeps even where a test never ends, with its own name: `formatted-hold`, `formatted-follow`, `formatted-pause`, `formatted-way`, `formatted-structure`, or `formatted-size`.
Phase 4's test of a web link is a class of its own, `FormattedTextLinksVoiceOverUITests` (`formatted-links`), which a run can ask for alone and repeat.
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
- `testVoiceOverFindsTheTextOfABookJustOpened` and `testVoiceOverFindsTheTextOfABookOpenedFromTheLibrary` (the way tests, B357): VoiceOver, on before the app starts, moves back from Play to the text's last three paragraphs, and forward to Play again.
- `testVoiceOverReadsTheBooksListsAndTable` (the structure test): the book is a Markdown file of a bulleted list holding emphasis, a task list, a list numbered from 3, a table with a header row, a quotation, and code, each after a paragraph that says what follows.
  The book is never played, so the test makes no sound, and its mark, set before VoiceOver is turned on, never changes.
  VoiceOver moves forward from the reader's top, at most 50 moves, until the last paragraph, and every move's words are a `VOPROBE formatted-structure` line.
  The test asserts only that VoiceOver reached every part and the end; the words are for a person to read.
  What the run on GitHub (52087074811) heard is in [the page](../architecture/formatted-text.md#what-voiceover-says-in-the-structure).
  The service has no rotor, so VoiceOver's list and table commands are not tried.
- `testADoubleTapOnALinkAsksUnderVoiceOver` (the links test): the book is one Markdown file with one web link, "the harbour site", to example.com.
  VoiceOver moves forward to the link, at most 30 moves, and a double tap on the link asks the question; VoiceOver moves to Cancel, and a double tap on Cancel closes it.
  The service has no press, so the test tries the element's own double tap, which with VoiceOver on presses what VoiceOver is on.
  Open is never pressed, and the book never plays, so the test makes no sound and needs only the probe's leave.
  It asserts that the question appeared with its title, that it closed, and that TextMouth stayed in front.
  Run 48279232577 (iPhone 17, iOS 27.2) passed, and what VoiceOver said is in [the page](../architecture/formatted-text-links.md#web-links).
  In that run, before the cure, VoiceOver was on the word before the link after Cancel; the test only records where it is.
- `testVoiceOversTimeInAUsualChapter`, `testVoiceOversTimeInTheLongestPageShownToday`, and `testVoiceOversTimeInALongBooksPage` (the size tests) time how long a page takes to show and VoiceOver to move from paragraph to paragraph in it.
  They assert only that VoiceOver got through the moves; the times are for a person to read.
- `currentSpeech` gives only the last thing VoiceOver said, and after a pause that may be "Current location", which names no element.
  So a test finds VoiceOver's place by moving: a move answered by "Current location" alone is read again by a move back and a move forward (`wordsWhereVoiceOverIs`), twice at most.
- The service moves VoiceOver and reads its words, and has no call for a double tap or the two-finger double tap, so a paragraph's press, a part button's press, and Play from VoiceOver's place stay hand checks; the links test uses the element's own double tap instead.

## Folder Settings and Feed Settings
<!-- id: folder-settings-voiceover-tests; keys: FR87, focus, Done, Back, Feed Info; src: TextMouthiOSUITests/PhoneFolderSettingsVoiceOverUITests.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift -->

`PhoneFolderSettingsVoiceOverUITests` needs the probe and sound permissions because it turns on VoiceOver and types during setup.
Both tests check the bottom button before the row, so a failure at Done can leave the row untested.
Check that Done returns VoiceOver to the button or row that opened the sheet.
A landing on Back alone does not establish where VoiceOver ended up.
The log prefixes are `VOPROBE folder-settings` and `VOPROBE feed-settings`.

## How an import ends, under VoiceOver
<!-- id: import-end-voiceover; keys: ImportEndUITests, VOPROBE, VoiceOverUITestSupport, pressUnderVoiceOver, currentSpeech, announcementDidFinishNotification; src: TextMouthiOSUITests/ImportEndUITests.swift, TextMouthiOSUITests/VoiceOverUITestSupport.swift -->

- `ImportEndUITests` has three tests that turn VoiceOver on, by the probe's rules, with `"classes": ["ImportEndUITests"]`, `"voiceover_probe": true`, and leave to sound for the third, which types.
  Their lines begin `VOPROBE import-finished`, `VOPROBE import-alert`, and `VOPROBE import-answered`.
  - `testVoiceOverHearsThatAnArchiveFinished` checks that the last words after a cold launch include the archive's finish.
  - `testVoiceOverHearsTheAlertAndThenTheQuestion`: the alert's words, OK pressed, then the question's.
  - `testVoiceOverHearsTheEndAfterTheAnswer` checks for "Finished importing" in the last words after Keep Both.
- In `VoiceOverUITestSupport.swift`, `pressUnderVoiceOver` taps, then double taps only if the tap did not activate the control.
  `listen` samples what VoiceOver says without further input, and names the seconds since it began.
- `currentSpeech` gives announcements back too, as the last thing VoiceOver was given to say: words it was cut off in count as said.
  Only the app gets `UIAccessibility.announcementDidFinishNotification`, so these tests cannot establish whether VoiceOver finished or retried the announcement.

## The keys a menu names, under VoiceOver
<!-- id: menu-keys-voiceover-test; keys: ShortcutKeyNamesUITests, menu-keys, VOPROBE, FR22, FR111, hardware keyboard, Book Actions; src: TextMouthiOSUITests/ShortcutKeyNamesUITests.swift, TextMouthiOSUITests/VoiceOverUITestSupport.swift -->

Two tests of `ShortcutKeyNamesUITests` turn VoiceOver on, by the probe's rules, with `"classes": ["ShortcutKeyNamesUITests"]` and `"voiceover_probe": true`:
- `testVoiceOverSaysAnItemsNameThenItsKeys` opens the reader's Book Actions, walks VoiceOver through the menu both ways, and expects each name, then its keys, once; its lines begin `VOPROBE menu-keys`.
- `testVoiceOverSaysTheKeysOfTheEditorsButtonsLast` walks VoiceOver through the audio editor from its top and checks 12 buttons: each name, what it does, then its keys, or none for a dimmed button and a command with no key; its lines begin `VOPROBE editor-keys`.
  XCUITest can't read a hint, so only this test hears one.

The service has no rotor, so what VoiceOver says for a VoiceOver action's keys stays a hand check.
The class's other tests read the items' labels without VoiceOver.

## Recovery, storage and reader commands
<!-- id: recovery-storage-voiceover-tests; keys: index-recovery, VOPROBE, timers, presets, drafts; src: TextMouthiOSUITests/LibraryRecoveryVoiceOverUITests.swift, TextMouthiOSUITests/PhoneLibraryStorageVoiceOverUITests.swift, TextMouthiOSUITests/PhoneTimerAndMoveVoiceOverUITests.swift, TextMouthiOSUITests/PhoneChoicesVoiceOverUITests.swift, TextMouthiOSUITests/TextDraftUITests.swift, TextMouthiOSUITests/ProtectedImportUITests.swift, TextMouthiOSUITests/CleanUpTranscriptUITests.swift -->

- `LibraryRecoveryVoiceOverUITests` records where iOS starts focus without requiring a particular control.
  For VoiceOver at launch, launch once first with it off so a slow first start cannot exhaust the wait.
  After each step the test listens for four seconds, then moves forward and back to check focus.
  Look for `VOPROBE index-recovery` after Try Again, Continue Reading and Rebuild Library Index.
- `PhoneLibraryStorageVoiceOverUITests` follows duplicate selection, files not imported, preset edits and Redo Text Extraction through their questions, checking the return to the screen and the result.
- `PhoneTimerAndMoveVoiceOverUITests` checks adding and removing steps, then in a separate test follows Move to Library back to Book Actions and the feed row.
  Its comparison takes the first 64 characters because the service truncates announcements.
  After Move it listens for 24 seconds: each of the two sentences waits for the end of what VoiceOver says before it.
- `PhoneChoicesVoiceOverUITests` checks that a list of choices starts VoiceOver on the current one, also far down a long list, and returns it to the setting with its new value.
  It checks that Cancel in Add to Library returns to that button too (FR109).
  Its four tests named `testMeasure…` record where VoiceOver lands once a command is chosen from a menu, without requiring a place, and require that what the command did is heard.
  They choose one that does no harm, since nothing else closes an open menu here: with VoiceOver on, Escape leaves it open.
- `PhoneHeadingsVoiceOverUITests` checks that Control-C in Headings brings VoiceOver to the heading being read, and has its name said again when VoiceOver is there already (FR119).
- `CleanUpTranscriptUITests.testVoiceOverGoesToWhyACleanupFailed` checks that VoiceOver goes to why a cleanup failed and stays there (FR96, `VOPROBE cleanup-failure`).
- `TextDraftUITests` listens for the unsaved text question.
  `ProtectedImportUITests` checks the password refusal and that focus stays in the locked reader's question.
