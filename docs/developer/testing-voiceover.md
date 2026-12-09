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
<!-- id: voiceover-tests-what-works; keys: VoiceOverProbeUITests, VoiceOverMacProbeUITests, Navigation Style, XCTDaemonErrorDomain, FR78; src: TextMouthiOSUITests/VoiceOverProbeUITests.swift, TextMouthiOSUITests/VoiceOverProbeRecord.swift, Scripts/agents/probes/VoiceOverMacProbeUITests.swift, Scripts/agents/probes/voiceover-mac/VoiceOverMacProbe.yml, Scripts/agents/probes/voiceover-service-probe.swift; status: incomplete; issues: FR78 -->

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

Not done: a Mac test with a book open, so that VoiceOver starts in the book, and the rest of FR78's focus tests.
The research page holds the runs and the times.

## The formatted text tests
<!-- id: voiceover-tests-formatted-text; keys: FormattedTextVoiceOverUITests, formatted-hold, formatted-follow, Current location, B58, currentLocationWords, wordsWhereVoiceOverIs, requireSound; src: TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift, TextMouthiOSUITests/VoiceOverProbeRecord.swift, TextMouthiOSUITests/TextMouthUITestCase.swift, Scripts/agents/runner_voiceover_probe.py; status: incomplete; issues: B58, FU46 -->

`FormattedTextVoiceOverUITests` has FR78 phase 2's two tests on the iPhone's formatted text, phase 3's test of its structure, and phase 4's test of a web link.
They follow the probe's rules above, and the two of phase 2 press Play, which sounds, so they also need the runner's leave to sound; a run asks for both by hand: `"classes": ["FormattedTextVoiceOverUITests"]` and `"voiceover_probe": true`, through `github_run.run_remotely`.
Each test writes its calls as `VOPROBE formatted-hold`, `VOPROBE formatted-follow`, `VOPROBE formatted-structure`, or `VOPROBE formatted-links` lines in `ios-ui.log`, which the result keeps whether the test passes, fails, or never ends.

- `testVoiceOverStaysOnItsParagraphWhileTheBookPlays` (the hold test): the book is a chapter of twenty short paragraphs, each begun by a mark no other holds.
  With the settings as they start, VoiceOver is put on a paragraph far enough on that speech does not reach it, the book plays for 10 seconds, and VoiceOver is still on it.
  Each paragraph's words are its text.
- `testMoveVoiceOverFollowsTheSpeechInTheTextAndNotOutsideIt` (the follow test): with Move VoiceOver to the spoken paragraph on, VoiceOver, once in the text, goes to later paragraphs without being moved.
  Put on Skip forward: Sentence, a control outside the text, it stays there while the book plays on (question 46: nothing brings it back).
  The setting is turned on as an iPhone that had Follow in Braille on has it, by the old preference at launch, so the carried value is tested too.
- `testVoiceOverReadsTheBooksListsAndTable` (the structure test): the book is a Markdown file of a bulleted list holding emphasis, a task list, a list numbered from 3, a table with a header row, a quotation, and code, each after a paragraph that says what follows.
  The book is never played, so the test makes no sound, and VoiceOver has no "Current location" to say.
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
- `currentSpeech` gives only the last thing VoiceOver said, and while a book plays that may be "Current location", which names no element.
  So a test finds VoiceOver's place by moving: a move answered by "Current location" alone is read again by a move back and a move forward (`wordsWhereVoiceOverIs`), twice at most.
- B58: the page's moves of `aria-current` make the iPhone's VoiceOver say "Current location" about once a paragraph, so the hold test's last assertion, that VoiceOver said nothing meanwhile, fails by name until the choice is made (question 83).
  The follow test passed on the second run, GitHub run 48164826408, after the tests stopped taking those words for a move.
  The first run, 48143715145, failed both on the unasked words.
- The service moves VoiceOver and reads its words, and has no call for a double tap or the two-finger double tap, so a paragraph's press, a part button's press, and Play from VoiceOver's place stay hand checks; the links test uses the element's own double tap instead.
