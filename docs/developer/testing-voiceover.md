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
