# VoiceOver's own words in tests on GitHub: a probe (TL50)

Task agent `voprobe`, December 6 to 7, 2026, on branch `tools/voiceover-probe` from main at 0b6c9bb0f.
FR78's page must never move VoiceOver's focus unless the user moves it, and the user asked for tests that prove it.
TL50 asked whether Xcode 27.2's `XCUIDevice.shared.voiceOverService` turns VoiceOver on, moves it, and gives back its words on GitHub's runners.
Nothing here ran on the development Mac: every call to the service ran on GitHub, behind the guards under How the probe is kept out of every other run.

## The answer

- **The iPhone simulator: yes.**
  In runs 47746225434, 47756269117, and 47767674184 VoiceOver started in the iPhone 17 simulator (iOS 27.2) on the `xcode-27` image, moved through the reader, and gave back the words it spoke for each element, hints and all.
  FR78's model test passed in runs 47756269117 and 47767674184: while the book played and the reader changed, VoiceOver stayed on the button it was put on.
- **The Mac: yes, from a UI-testing bundle; never from a plain program.**
  testmanagerd refused every call of a program run outside a test runner ("Not authorized for performing UI testing actions"), in all three runs.
  In run 47767674184 a UI-testing bundle turned VoiceOver on over the Mac app's Library window and got its words, though each move took about 7.5 s and the first two timed out.

## The service

The declarations are in `XCUIVoiceOverService.h`, `XCUIVoiceOverOutput.h`, and `XCUIVoiceOverServiceError.h`, under `$(xcode-select -p)/Platforms/MacOSX.platform/Developer/Library/Frameworks/XCUIAutomation.framework/Headers/` (and the iPhoneSimulator platform's copy).

- It is main-actor bound and available from iOS 27 and macOS 27 (also tvOS, watchOS, and visionOS 27); `moveIn()` and `moveOut()` only on iOS and macOS.
- `enable()`, `disable()`, and `isEnabled`; `moveForward()`, `moveBackward()`, `currentSpeech()`, `moveIn()`, and `moveOut()` each return an `Output` whose `utterance` is what VoiceOver spoke.
- Its own errors are `failedToStart` (1), `notRunning` (2), `noSpeech` (3), and `failedToStop` (4); the probe met two others, from the layers beneath it (below).
- The calls go through testmanagerd, the daemon that runs UI tests, which is why the Mac's plain program could reach the service and still be refused.

## The iPhone simulator

`VoiceOverProbeUITests` opens Alice in the reader, turns VoiceOver on, moves it forward eight times, then calls `currentSpeech()` and moves backward, in, and out once each.

- **Times.**
  `enable()` took 7.50 to 8.60 s in the three runs, and `disable()` 5.13 to 5.20 s.
  The first move took 1.33 to 2.12 s, the others 0.51 to 0.61 s, and `currentSpeech()` 0.00 to 0.02 s.
  The test took 45.8 to 49.7 s, about 26 s of it the app's launch into the reader.
- **Words.**
  Each element's label, value, traits, and hint, as VoiceOver speaks them.
  For example: "Play Button adjustable Moves back or forward by sentence. Swipe up or down with one finger to adjust the value."
  The reader's order was the book's title (a heading), the vertical scroll bar, Book content, Skip backward, Play, Skip forward, Where Am I?, and Navigation unit, the same in every run.
  Book content's words are the whole of its visible text, 1,495 characters here, ending "Plays from here. Use the rotor to access Sentences".
- **`currentSpeech()`** came back at once with the last move's words.
  Apple's page says it returns "the speech for the currently focused element"; the 0.00 s suggests the last phrase VoiceOver spoke rather than a new reading (my reading of the timing).
  So a test that asks it after the screen changed learns whether VoiceOver said something new; a move away and back says where the focus is.
- **`moveIn()` and `moveOut()`** failed with `AXVoiceOverAutomationErrorDomain` 3: "moveIn() requires VoiceOver Navigation Style to be set to Groups."
  The probe did not change that setting.

## FR78's model test

`testVoiceOverStaysOnItsControlWhileTheBookPlays` presses Play first (with VoiceOver on, a tap would move VoiceOver's focus itself), then turns VoiceOver on and moves it forward until its words begin "Skip forward: Sentence".
It reads Where Am I?'s value through the accessibility tree, which leaves VoiceOver where it is, before and after 12 seconds of playing.
Then `currentSpeech()` must still give the button's words, and one move forward must reach Where Am I?, the element after it.

It passed in runs 47756269117 (53.2 s) and 47767674184 (60.9 s), the second with the teardown both platforms share:
- `enable()` took 6.63 s and 7.50 s, and six moves reached "Skip forward: Sentence Button"; the fifth said "Pause Button", so the book was playing;
- Where Am I? went from "36 seconds remaining in this heading" to "24 seconds" in the first run, and from 32 to 20 in the second;
- `currentSpeech()` gave "Skip forward: Sentence Button" again, and the next move gave Where Am I? with its new time.

The book played with sound on the runner, as the iPhone tests may there (`TEXTMOUTH_UI_SOUND`): the iPhone app has no way to write its speech to memory instead.

## The Mac

`probes/voiceover-service-probe.swift` is a plain program: the same walk as the iPhone's, with TextEdit open on a short text for VoiceOver to read.
`runner_voiceover_probe.py` compiles it against XCUIAutomation, with run paths to the platform's public and private frameworks and Xcode's shared ones, and runs it on the Mac job's first shard.

- **Runs 47746225434, 47756269117, and 47767674184.**
  It compiled in 12 to 27 s and ran on macOS 27.0.1 with TextEdit frontmost, so the runner has a window session.
  Every call, `enable()` first, failed in 0.00 s with `XCTDaemonErrorDomain` 41: "Not authorized for performing UI testing actions."
  VoiceOver never started.
- **Automation mode was not the cause.**
  `automationmodetool` said "Automation Mode is disabled. This device DOES NOT REQUIRE user authentication to enable Automation Mode."
  In run 47756269117 `sudo -n automationmodetool enable-automationmode-without-authentication` succeeded and changed neither the status nor the refusal: it lets UI testing turn Automation Mode on without a password (its manual page), and turns nothing on itself.
  On the development Mac the same tool says the mode needs a password, so a UI-testing bundle that ran there would ask for one.

## The Mac's UI-testing bundle

`probes/VoiceOverMacProbeUITests.swift` walks VoiceOver as the iPhone's test does, from a UI-testing bundle in a project of its own, `probes/voiceover-mac/VoiceOverMacProbe.yml`, which `runner_voiceover_probe.py` generates with XcodeGen on the runner.
The script builds the Mac app (Debug, signing off) and hands the test its path; the test launches it with `XCUIApplication(url:)`, since the bundle names no target application.

- **Run 47767674184.**
  The app built in 214 s; the bundle's build and test took 119.7 s, the test 96.9 s.
  The app opened its Library window, "Library: All Folders (Title Ascending)", with no books.
  `enable()` took 4.17 s, after which `isEnabled` and `NSWorkspace.isVoiceOverEnabled` were both true; `disable()` took 2.22 s.
- **Moves are slow and rough.**
  The first two moves forward timed out after 10.01 s ("Timed out while moving VoiceOver forward.", `com.apple.dt.XCTest.XCTFuture` 1000).
  The other six took 7.35 to 9.15 s each, against 0.5 s on the iPhone: five said "table No selection.", and one failed with `noSpeech`.
  So forward moves stopped at the empty Library's table; one move backward said "Folders View Library view pop up button".
- **`moveIn()` and `moveOut()` work on the Mac**: "Interact with the title of pop up button" and "Stop interacting with the title of pop up button", 7.5 s each.
- **`currentSpeech()`** came back at once with the last words, as on the iPhone.

## Tests that are possible now

- **iPhone, in the simulator:** tests that VoiceOver's focus stays put while the screen changes, as FR78's model test does, and tests of the words and order VoiceOver gives, hints included.
  A test costs about 50 s: 26 s to open the reader, 7 to 9 s to start VoiceOver, 0.5 s a move, and 5 s to stop it.
  `moveIn()` and `moveOut()` need VoiceOver's Navigation Style set to Groups, which the service does not set.
- **Mac:** the same kinds of test, from a UI-testing bundle in a project of its own, against a Mac app the run builds (3.6 minutes here).
  At 7.5 s a move, with the first moves timing out, a test should keep its walk short and let VoiceOver settle after `enable()` (my reading of one run).
  The empty Library stopped forward moves at its table, so a focus test would open a fixture book in the reader first.
- **Both** run only on GitHub, for a request that asks for them; the development Mac never runs them.

## How the probe is kept out of every other run

- The tests skip unless `TEXTMOUTH_VOICEOVER_PROBE` is 1, which the runner scripts hand the test runner only for a request sent by hand with `"voiceover_probe": true`; the Mac's program refuses without it and without `GITHUB_ACTIONS` being "true".
- No train, suite, scheme, or Makefile sets the key or the variable: a test of `test_run_ios_ui_tests.py` fails for any tracked file that names either outside the probe's own files and the documents.
- The Mac's bundle is in no project of the development Mac: its project, `probes/voiceover-mac/VoiceOverMacProbe.yml`, is generated on the runner, and names no app, since Xcode's own Mac scheme takes in a UI-testing bundle that names the app and `make test` runs that scheme whole.
- A VoiceOver that is on already is left alone, and VoiceOver is turned off in a teardown block added before it is turned on (`VoiceOverProbeTeardown.swift`).
- Every call is bounded by the service's own time-outs, a budget of 210 s (tests) or 150 s (program) past which no call is made, 300 s for one test, and 240 s for the program.

To run it: `github_run.run_remotely` with `{"classes": ["VoiceOverProbeUITests"], "voiceover_probe": true, "shards": 1}`, then read the `VOPROBE` lines of `ios-ui.log` in the results and of the Mac test job's log (`gh api repos/AERobertAI/TextMouth/actions/jobs/<id>/logs`).

## Sources

- Apple, [XCUIVoiceOverService](https://developer.apple.com/documentation/xcuiautomation/xcuivoiceoverservice), and the three headers named above in Xcode 27.2.
- The runs: [47746225434](https://github.com/AERobertAI/TextMouth/actions/runs/47746225434), [47756269117](https://github.com/AERobertAI/TextMouth/actions/runs/47756269117), [47767674184](https://github.com/AERobertAI/TextMouth/actions/runs/47767674184).
- Apple Developer Forums threads [829549](https://developer.apple.com/forums/thread/829549) and [831640](https://developer.apple.com/forums/thread/831640): no VoiceOver output in Xcode 27's betas, from someone running macOS 26.5; the runner runs macOS 27.0.1.
