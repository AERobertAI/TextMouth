# Testing the iPhone app
<!-- id: testing-iphone-app; keys: iPhone tests, iOS tests, simulator tests, interface tests; src: -->

Part of [TextMouth's documentation](../../README.md).

The iPhone app is tested in two places: on the Mac's test host, for everything that does not need iOS, and in the iOS simulator, for what only iOS compiles.
See [The two apps and the platform folders](../architecture/platforms.md) for how the code is divided, and [Building TextMouth](building.md) for how the simulator is built.

Tests that act as a person does find what tests of the parts miss.

## The phone area
<!-- id: phone-area; keys: phone tests, Mac test host, areas.conf, test-area, iOS branches; src: Scripts/test/areas.conf, Scripts/test/run-area.py, Makefile, TextMouth/Phone/PhoneSession.swift, TextMouth/Phone/PhoneLaunchRequest.swift, TextMouth/Phone/PhoneBookSearch.swift, TextMouth/Phone/PhoneFocusRequests.swift, TextMouth/Phone/PhoneLifeCycle+Reopening.swift, TextMouthProductionTests/PhoneSessionTests.swift, TextMouthProductionTests/PhoneLaunchRequestTests.swift, TextMouthProductionTests/PhoneBookSearchTests.swift, TextMouthProductionTests/PhoneFocusRequestsTests.swift, TextMouthProductionTests/TranscriptSearchTests.swift, TextMouthProductionTests/PhoneLifeCycleReopeningTests.swift, TextMouthProductionTests/PhoneReaderModelTests.swift, TextMouthProductionTests/PhoneReaderControlsTests.swift, TextMouthProductionTests/PhoneErrorAlertPlanTests.swift, TextMouthProductionTests/PhonePreviewPauseTests.swift, TextMouthProductionTests/PhoneSpeechRefusalPresentationTests.swift, TextMouthProductionTests/IOSBranchTests.swift, TextMouthProductionTests/IOSInfoPlistTests.swift, TextMouthProductionTests/PhoneFontPolicyTests.swift, TextMouthProductionTests/PublicationIndexFileImportTests.swift, TextMouth/Phone/PhoneImportWording.swift -->

- The `phone` area of `Scripts/test/areas.conf` holds the iPhone app's tests as far as the Mac's test host can reach it.
  It has 101 classes of TextMouthProductionTests: the session, the models, the routes, the words, the policies, `IOSInfoPlistTests`, the iOS branches of shared code (`IOSBranchTests`), and the scan for fixed-size fonts (`PhoneFontPolicyTests`).
- Most of the iPhone's logic is in plain types under `TextMouth/Phone/` that import no UIKit, so this area decides nearly every rule: `PhoneSessionTests`, `PhonePassagePolicyTests`, `PhoneEscapePolicyTests`, `PhoneScreenHoldsTests`, `PhoneLaunchRequestTests`, and the rest.
- Three classes are for the error alert, Speech Stopped, and the preview's pause: `PhoneErrorAlertPlanTests`, `PhonePreviewPauseTests`, and `PhoneSpeechRefusalPresentationTests`.
  `Scripts/test/areas.conf` lists them in `phone` only.
- `PublicationIndexFileImportTests` (12 tests, also in the `import` area) holds the iPhone's refusal of a book's index file (FR79, F2): each kind is refused with the sentence that names Import Folder…, and a DAISY package document, a web page named `index.html`, and a folder import as before.
  `testTheRouteAsksAboutIndexFilesFirstAndTheIPhoneSaysSo` pins that the iPhone's types are named only in an `#if os(iOS)` branch.
- Search in Book (0.4.4) is tested in the hosted suite by:
  - `PhoneBookSearchTests` (14 tests):
    - the words,
    - that the shared words are the Mac's own,
    - the one-second typing pause,
    - a text result's row (a percent) and a transcript's (a time),
    - a result with no heading,
    - the Mac's row wording, Match Case's words and the search it starts,
    - an empty source, and
    - the model searching, saying the count once, saying "No matches" and an invalid pattern, and saying nothing when cancelled.
  - `PhoneFocusRequestsTests` (6 tests):
    - an undisturbed request posts once;
    - a landing on any kind of reader control cancels the waiting request, with every control kind tried so that one whose landing fails to cancel is named;
    - a landing elsewhere (Back, the title) cancels nothing;
    - a landing cancels every request waiting;
    - a request made after a landing stands;
    - a landing with nothing waiting is harmless.
  - Additions to
    - `PhoneReaderModelTests` (an untranscribed audiobook says why without telling anyone to transcribe, the Mac's words still name the command, a text book's jump),
    - `PhoneReaderControlsTests` (the control's words, and `testTheGridRowsKeepOrderAndPairs`),
    - `PhoneFoundationTypesTests`,
    - `PhoneLaunchRequestTests` (the third variable, the reads and the debug-only type),
    - `PhoneSessionTests` (four tests of `closeBook(id:)`), and
    - `TranscriptSearchTests` (`goToSearchResult` takes the transcript's move for a transcript and the other move for any other book).

    The Mac's pinned sentences in `TranscriptSearchTests` still call with the defaults.
  - These classes run in the full suite, and `PhoneBookSearchTests` and `PhoneFocusRequestsTests` are in the `phone` area too.
- `PhoneLaunchRequestTests` is inside `#if DEBUG`, with the type it tests, so a Release test run does not have it.
  `PhoneSessionTests` pins the reopen keys that go with the crash guard (`testTheReopenKeysGoWithTheCrashGuardWhenTheSessionIsMade`, `testTheVerdictLeavesTheKeysOfABookOpenedSince`, and `testTheReopenKeysStandWhenNoCrashGuardIsFound`).
  `PhoneLifeCycleReopeningTests` checks from the life cycle that the crashed book's key is gone after the verdict (see The crash guard in [The two apps and the platform folders](../architecture/platforms.md)).

### Running the phone area
<!-- id: running-phone-area; keys: make test-area, run-area.py, train request, os(iOS), Mac build; src: Scripts/test/run-area.py, Scripts/test/areas.conf, Makefile -->

- It runs like any area: `make test-area AREAS="phone"`, `Scripts/test/run-area.py phone`, or a train request with `--areas phone` (see [Reusable test tools](testing-tools.md)).
- It tests the Mac's build.
  A rule written under `#if os(iOS)` that has no plain type behind it is not reached here.

## The two iOS test targets
<!-- id: two-ios-test-targets; keys: iOS test bundles, UI tests, interface tests, accessibility audit, Search in Book; src: TextMouthProductionTests/ReadingListImportRuleTests.swift, TextMouthiOSTests/PhoneAddToLibraryRequestTests.swift, project.yml, TextMouthiOSTests/PhoneControlButtonTests.swift, TextMouthiOSTests/PhoneControlTextSizeTests.swift, TextMouthiOSTests/IOSRuntimeTests.swift, TextMouthiOSTests/PhoneValueRowTests.swift, TextMouthiOSTests/PhoneTextFieldScalingTests.swift, Scripts/agents/ios_ui_tests.py, TextMouthiOSUITests/ReaderUITests.swift, TextMouthiOSUITests/LibraryUITests.swift, TextMouthiOSUITests/ScreenOrderUITests.swift, TextMouthiOSUITests/LargeTextUITests.swift, TextMouthiOSUITests/SearchUITests.swift, TextMouthiOSUITests/PlaybackUITests.swift, TextMouthiOSUITests/TextMouthUITestCase.swift, TextMouth/Phone/PhoneLaunchRequest.swift, TextMouth/Platform/iOS/Views/PhoneSheetButton.swift, TextMouth/Platform/iOS/Views/PhoneTextStyle.swift, TextMouthProductionTests/PhoneLaunchRequestTests.swift, Scripts/agents/run-ios-ui-tests.py, Scripts/agents/tests/test_run_ios_ui_tests.py, .github/workflows/tests.yml, Scripts/agents/project_sources.py -->

- Only the committed `TextMouthiOS` scheme runs both bundles in the iOS simulator.
  GitHub runs them, each in an `xcodebuild` run of its own (see [Tests on GitHub Actions](testing-github.md)), so this Mac needs no simulator to run them.
- `TextMouthiOSTests` is a unit-test bundle hosted in the iPhone app.
  Its 4,539 tests include 172 in its own folder, among them `PhoneControlTextSizeTests` at every text size, and the Mac tests `Scripts/agents/project_sources.py` finds in `project.yml`.
  Neither the Mac's nor the iPhone's tests play, speak, or record anything (`test_run_ios_ui_tests.py` fails if a file the target compiles names an audio framework, a player, or a recorder), so they need no sound variable.
  Writing speech or decoding audio into memory plays nothing, so a file an allowance names (`ALLOWANCES`: the speech writers, `SPEECH_WRITE_FILES`, and the pitch tests' reader) may use the audio names it lists; a player, engine, session, recorder, `prepareGraph`, or `SpeechService` fails every file.
  The check reads names (`SOUND_PATTERN` in `Scripts/agents/ios_ui_tests.py`): it counts `speak (utterance)` and a trailing closure's `engine.play { }` as calls, but not a bare name before a brace (`if timer.plays {`) or a call whose name starts with another word (`startSpeaking(`).
  A bare `record(` (the feed store's and the log's), `continuation.resume(`, `resumeIndexWrites(`, and a method's own declaration (the silent player's `func play(contentsOf:volume:) {}`) are not sound; its body is still read, and a call of it still counts.
  Neither is a call on a `…Wording` type (`PhoneReaderWording.playHint(movingBy:)`), which only returns the text a control says; the same name on anything else still counts.
  What it does catch is the model types a unit test would reach one through (`ReaderViewModel`, `PhoneAppModel`), so add a pattern for those words if a unit test ever takes a bare model.
  The one exception is a helper `func makeReader() -> ReaderViewModel`, the only place `ReaderViewModel` may appear, since the stopped reader the Go To, Search, and Sleep Timer sheets need is built there (Q11).
  The scanner reads the first such helper, cut out by its braces, with the whole rule but that one name, so a call in it that plays, speaks, or resumes is still refused.
  - `PhoneControlButtonTests` (12 tests) tests the reader's UIKit control: its words, its traits, that it is one element, its actions, and its smallest height of 44 points.
  - `ReadingListImportRuleTests` checks both apps and `PhoneAddToLibraryRequestTests` checks the folder and list choice across the picker.
  - `IOSRuntimeTests` (4 tests) tests the iOS runtime: that a hosting process runs in a sandbox, that a UI test's launch request does too, that without the request the home is the app's container, and that the library lives in Application Support.
    The two tests that read `PhoneLaunchRequest` are inside `#if DEBUG`, as the type is, so a Release test run has 2 of the 4.
  - `BrailleLibraryTests` (15 tests) call the braille library in the iPhone app with the bundled tables, and `BrailleBatchLimitsTests` (7) pin that the iPhone's batches read their limits, tables folder, and clock from `BrailleTranslator.tool`, as the Mac's do.
    `InProcessEngineTests` (24 tests) and the braille tests the iPhone shares with the Mac run on both platforms, fenced only where they differ; `BrailleDamagedInputTests` (4) run on GitHub only.
  - `PhoneTextFieldScalingTests` (8 tests, A11Y-GOTO) checks that the fields in Go To, Search, Search Library, Sleep Timer and Book Information at least double at the largest text size, and a feed item's Book Information has no text input or switch.
    One test fails when SwiftUI turns on UIKit's `adjustsFontForContentSizeCategory`, when [the text fields' accepted finding](testing-iphone-audit.md#the-text-fields-accepted-finding) can go.
  - `PhoneValueRowTests` (3 tests) measures `PhoneValueRow` at the 12 Dynamic Type sizes: stacked at the 5 accessibility sizes, side by side at the 7 others (see PhoneTextStyle in [The two apps and the platform folders](../architecture/platforms-phone-interface.md)).
    A third test checks that SwiftUI still has 5 and 7.

### TextMouthiOSUITests
<!-- id: ios-ui-tests-bundle; keys: XCUITest, UI tests, ImportEndUITests, ReaderUITests, LibraryUITests, VoiceOver probes; src: TextMouthiOSUITests/ReaderUITests.swift, TextMouthiOSUITests/LibraryUITests.swift, TextMouthiOSUITests/ScreenOrderUITests.swift, TextMouthiOSUITests/LargeTextUITests.swift, TextMouthiOSUITests/SearchUITests.swift, TextMouthiOSUITests/PlaybackUITests.swift, TextMouthiOSUITests/ImportEndUITests.swift, TextMouthiOSUITests/TextMouthUITestCase.swift -->

- `TextMouthiOSUITests` is an XCUITest bundle that drives the app from outside, in the simulator.
  Of its 114 tests in 31 classes, those that play, type, or move the audio editor's cursor need permission to make sound, and five classes turn VoiceOver on (see In the simulator, below).
  - Each test launches the app with a library of its own and, usually, a public-domain book sent to it: Alice's Adventures in Wonderland, Project Gutenberg #11, from `TestData/alice.epub` (see PhoneLaunchRequest in [The two apps and the platform folders](../architecture/platforms.md)).
  - `ReaderUITests` (7 tests): the reader's order, its first values, Book content as one element and the main area, Show text as's three ways (see [Tests of the formatted Book content](testing-formatted-text.md)), Book Actions' menu, 44-point controls, and its audit.
  - `LibraryUITests` (4 tests): the Library's words and order, empty and with a book, and the audit of each.
  - `ScreenOrderUITests` (13 tests) checks order and audits in Add to Library, Transcribe Audio, Settings, Feeds, Bookmarks, Headings, Go To, Sleep Timer, Voice, Book Information and the navigation unit picker, while `BookInfoRereadUITests` (2 tests) checks the rows that read a book again.
  - `LargeTextUITests` (5 tests): see [LargeTextUITests](testing-iphone-audit.md#largetextuitests).
  - `SearchUITests` (8 tests, 7 typed, see [SearchUITests](testing-iphone-audit.md#searchuitests)), and `LibrarySearchUITests` (4 tests, 3 typed): Search Library's button, its screen's order, a result opening its book and Back returning, Match Case, and the audit.
  - `PlaybackUITests` (7 tests): see [PlaybackUITests](testing-iphone-audit.md#playbackuitests).
  - `BrailleUITests` (1 test, DR34): a BRF sent to the app opens in the reader on its print, translated in the app, with nothing pressed or typed.
  - `ImportEndUITests` (4 tests, B85): an archive of two books and a damaged one shows its alert and then its question; the other three turn VoiceOver on (see [How an import ends, under VoiceOver](testing-voiceover.md#how-an-import-ends-under-voiceover)).
  - What iOS shows for a button in `.cancellationAction` is in `PhoneSheetButton.swift` and in [The two apps and the platform folders](../architecture/platforms-phone-interface.md).
  - They read what VoiceOver would be given: each element's label, value, and traits, in the order of the accessibility tree, as a depth-first walk of one snapshot.
  - No wait lasts longer than 60 seconds.
- To run them, use the `TextMouthiOS` scheme with the build rules in [Building TextMouth](building.md): the iPhone 17 simulator, the one build folder, `Scripts/agents/run_locked.py`, and a new result-bundle name for each pass.
  A test run has the shape `xcodebuild test -project TextMouth.xcodeproj -scheme TextMouthiOS -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData-ios.noindex`, and `-only-testing:TextMouthiOSTests` or `-only-testing:TextMouthiOSUITests` runs one bundle.

## Tests of feeds and the reader's round 2
<!-- id: iphone-feed-reader-tests; keys: FR53, FR54, FR55, PhoneFeedRowsTests, PhoneFeedsHubTests, FeedUITests, FeedInfoUITests, stand-in server; src: TextMouthProductionTests/PhoneFeedRowsTests.swift, TextMouthProductionTests/PhoneFeedCommandsTests.swift, TextMouthProductionTests/PhoneFeedInfoTests.swift, TextMouthProductionTests/PhoneFeedInfoWordingTests.swift, TextMouthProductionTests/PhoneFeedFocusTests.swift, TextMouthProductionTests/PhoneFolderSheetModelTests.swift, TextMouthiOSTests/PhoneFeedsHubTests.swift, TextMouthiOSUITests/FeedUITests.swift, TextMouthiOSUITests/FeedInfoUITests.swift, TextMouthiOSUITests/FeedUITestSupport.swift, TextMouthProductionTests/PhoneReaderControlsTests.swift, TextMouthProductionTests/PhoneReaderModelTests.swift -->

Feeds on the iPhone (FR53, see [Feeds on the iPhone](../architecture/platforms-phone-feeds.md)):
- `PhoneFeedRowsTests` (19 tests, the Mac's host): the rows, the commands offered, the Mac's words reused, "this iPhone" in every sentence that names the device, and Delete Feed…'s question naming Move to Library….
- `PhoneFeedFocusTests` (4 tests, shared with the iPhone's unit bundle): the focus request of a command that takes its row away, Move to Library…'s wait for its sheet to close, and a cancelled sheet forgetting the request.
- `PhoneFeedCommandsTests` (11 tests, the Mac's host): the OPML seam, a refresh asked for said twice and one nobody asked for never, and Move to Library… through the phone's folder sheet model.
  The seam's cases are a chosen file, a damaged one, one that is no list, an empty one, one too large (sparse, 64 MB, never read whole), a cancelled picker, a file of feeds subscribed to already, and what an export holds and says.
- `PhoneFeedInfoTests` (3 tests, the Mac's host): the folder row, and what each control does to `FeedInfoModel`.
  `PhoneFeedInfoWordingTests` (5 tests, shared with the iPhone's unit bundle) checks the global switches, a feed's choices, the wording for its items, the folder row and punctuation after Unsubscribe.
  `PhoneFolderSheetModelTests` has Move to Library…'s words and its move.
- The feed test world (`FeedTestWorld`) builds a library in the Mac host's data directory, so the classes that use it stay in the Mac's host.
- `PhoneFeedsHubTests` (15 tests, `TextMouthiOSTests`): that Add Feed… opens its sheet once the Add to Library sheet has closed, with the feed's folder going in the folder the Library showed.
  It also has the iPhone's halves of Refresh All Feeds Now, Import OPML…, and Export OPML… (the refusals in the Mac's words, a cancelled and a failed picker, an export's words through `PhoneAnnouncer`), each closing of Move to Library…'s sheet, and the debug-only stand-in server.
- No unit test runs the SwiftUI views themselves: the pickers' bindings in `PhoneFeedCommandRows`, `PhoneOPMLImportSheet`, `PhoneFeedInfoSheet`, and `PhoneSettingRows` are read only by the interface tests.
- `FeedUITests` (2 tests, `TextMouthiOSUITests`): the Add Feed sheet's order and audit, and a subscription to the stand-in feed that lists its two episodes, downloads one, opens it in the reader, and plays.
- `FeedInfoUITests` (4 tests, `TextMouthiOSUITests`), each after a subscription to the stand-in feed where it needs one:
  - Feed Info's order, audit, folders and each detail's static text role with the value spoken once;
  - Move to Library… from a downloaded episode's row, which then says In Library;
  - a downloaded episode's read-only Book Information, opened from the reader;
  - the three commands that end Settings' Feeds section, with Export OPML…'s alert while there is nothing to export.
  - Feed Info's audit accepts only the bar's title and Done, and its order is read by drags of a quarter of the screen, which carry no momentum.
  - No test opens the system's file picker or exporter, which belong to another process.
  - The app answers `https://feeds.textmouth.test/atlas.xml` and serves every episode as the silent file the launch names in `TEXTMOUTH_UI_FEED_EPISODE`, so no test reaches the network.
  - The test that types and plays runs only where sound is allowed (see In the simulator, below).

The reader's round 2 (FR54, FR55):
- `PhoneReaderControlsTests`: the order, the skips hidden or not, Play's adjustment, and the timer's actions.
- `PhoneReaderModelTests`: Reset Timer, Cancel Timer, the shake, and focus.
- `SleepTimerServiceTests` (`endedByItselfAt`), and `PhoneSettingsDefaultsTests` and `PhoneSettingsModelTests` (the three rows).

## Tests of New from Text…
<!-- id: iphone-new-from-text-tests; keys: FR85, PhoneNewFromTextTests, PhoneNewFromTextImportTests, NewFromTextUITests, New Book from Text; src: TextMouthProductionTests/PhoneNewFromTextTests.swift, TextMouthProductionTests/PhoneNewFromTextImportTests.swift, TextMouthiOSUITests/NewFromTextUITests.swift -->

New from Text… on the iPhone (FR85) is tested in three classes:
- `PhoneNewFromTextTests` (13 tests, the Mac's host and `TextMouthiOSTests`): the screen's default Title and Author, the refusals in the Mac's words, a paste, the screen opening once, Cancel, Add to Library, and New from Text… third in the Add to Library sheet's list.
  Two more check the Reading List's answer, which the screen keeps and every way the sheet adds a book carries.
- `PhoneNewFromTextImportTests` (4 tests, the Mac's host only, since the index sandbox is the Mac's): the book made from the screen:
  - has the typed title, author, and text, and is the same book the Mac's path makes;
  - takes the Mac's names for a blank title and an untouched author; and
  - brings the Mac's duplicate question for text the library holds.
- `NewFromTextUITests` (3 tests, `TextMouthiOSUITests`): the sheet's choice and place, the screen's fields in the Mac's order with the audit, and typed text becoming a book in the Library.
  The last types, so it runs only on GitHub's runner (see In the simulator, below).
- `ScreenOrderUITests`'s audit of the Add to Library sheet accepts the findings the new row and its summary share with the other rows.

## Tests of the Text screen
<!-- id: iphone-text-screen-tests; keys: DR32, PhoneTextRulesUITests, PhoneTextRulesVoiceOverUITests, text rules, Reset to Defaults; src: TextMouthiOSUITests/PhoneTextRulesUITests.swift, TextMouthiOSUITests/PhoneTextRulesVoiceOverUITests.swift -->

- `PhoneTextRulesUITests` (5 tests, `TextMouthiOSUITests`): the screen's audit and the Mac's order, a rule's editor left by Cancel unchanged, Reset to Defaults' question and its Cancel, a rule turned off from its menu with the counts following, and a rule added by typing.
- `PhoneTextRulesVoiceOverUITests` (1 test) turns VoiceOver on, so it follows the probe's rules (see [What works on a runner](testing-voiceover.md#what-works-on-a-runner)): after Reset to Defaults, VoiceOver is back on its button and the new count is heard.

## Tests of recording and the audio editor
<!-- id: iphone-recording-editor-tests; keys: FR53, R1, E1, scrollToTheRun, writeSilentWAV, stand-in microphone, RecordingUITests, AudioEditorUITests; src: TextMouthProductionTests/AudioEngineRecordingBackendTests.swift, TextMouthProductionTests/RecordingSystemPauseTests.swift, TextMouthProductionTests/PhoneRecordingEventPolicyTests.swift, TextMouthProductionTests/PhoneAudioEditorTests.swift, TextMouthProductionTests/PhoneAudioEditorHubTests.swift, TextMouthiOSTests/PhoneRecordingTests.swift, TextMouthiOSUITests/RecordingUITests.swift, TextMouthiOSUITests/AudioEditorUITests.swift, TextMouthiOSUITests/TextMouthUITestCase.swift -->

Recording and editing audio on the iPhone (FR53, see [Recording and the audio editor on the iPhone](../architecture/platforms-phone-recording-editing.md)):
- What a take does is tested on the Mac's host with stand-ins for the microphone, which deliver buffers the test made.
  `AudioEngineRecordingBackendTests` covers the backend and its writer and the free-space floor, `RecordingSystemPauseTests` calls, a lost microphone, and a media-services reset, and `RecordingMarkerTests` markers and chapters.
  `PhoneRecordingEventPolicyTests`, `PhoneRecordingInputsTests`, and `PhoneRecordingSourceTests` cover the policy, the Microphone list, and the source.
- `PhoneAudioEditorTests` (the step, VoiceOver's words, the rotors, the buttons) and `PhoneAudioEditorHubTests` (opening, the questions, closing, punch-ins the system interrupts) are the editor's, on the same host.
- `PhoneRecordingTests` (`TextMouthiOSTests`) tests what only the iPhone compiles of the screen's opening and closing, counting the audio session's holds in place of touching it.
- `RecordingUITests` reads the New Recording screen's order, labels, values, and audit, and `AudioEditorUITests` the editor's order, a cut, the question about unsaved edits, Go to Time, and an export into a folder the launch names.
  Neither presses Record, Pause, Resume, Stop, Add Marker, or Punch In, so no microphone opens and iOS's permission question never appears; the editor's tests that move the cursor play half a second and run only where sound is allowed (`requireSound`).
  `writeSilentWAV(named:seconds:)` makes the audiobook they edit, and removes it as the test ends.

### Scrolling to a run of rows
<!-- id: scroll-to-the-run; keys: scrollToTheRun, swipeThroughTheList, repeatUntil, lazy list, momentum, waitUntilStill, elementsInOrder, isHittable; src: TextMouthiOSUITests/LanguagePickerUITests.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouthiOSUITests/TextMouthUITestCase.swift, TextMouthiOSUITests/BrailleSettingsUITests.swift, TextMouthiOSUITests/SyncSettingsUITests.swift, TextMouthiOSUITests/LargeTextUITests.swift -->

`LanguagePickerUITests` starts Settings at Interface Language in an opted-in Debug sandbox.
It reads each language change in one accessibility snapshot and checks Arabic direction at Back and Times.
`scrollToTheRun(from:through:in:)` scrolls a list until the rows from `first` through `last` are on the screen together, so that one snapshot (`elementsInOrder`) holds each row between them.
A list makes its rows lazily, and one swipe that stops as soon as `first` can be touched can leave the rows under it unmade, since where a swipe's momentum ends moves with anything above that changes height.
- It swipes up, at most twenty times, until `first` exists and is hittable, then drags a quarter of the screen at a time, at most ten times, from 70% of the height to 45% with a short press before it, so the list isn't flung on, until `last` can be touched too.
- It waits for the screen to be still (`waitUntilStill`) after each move, and fails with the screen's tree when the run never shows whole, naming the two elements by their queries.
- Use it before reading an order across rows in a long list (`BrailleSettingsUITests`, `SyncSettingsUITests`); a bare swipe up there can miss the rows between.

To reach one row, `swipeThroughTheList(of:towardTheEnd:until:)` swipes until its condition holds or a swipe moves nothing (the list's end), at most twenty times, waiting for a still screen after each; it returns the count.
A swipe moves nothing only when no labeled element's label or frame changed (`waitUntilStill` returns the still screen's), so a list still settling never ends it early.
Never swipe a fixed number of times to a row: the rows above it, the text size, and where momentum ends all move it, so the sleep timer switch's row at the largest text (`LargeTextUITests`) takes 10 swipes in some runs and 11 in others.

Every other search that swipes or taps until an element shows uses `repeatUntil(_:atMost:step:)` of `TextMouthUITestCase`, or `repeatUntilOrStopped` when its step can give up, as when the sheet it swipes is gone.
Each asks its condition before each step and once after the last, never again once it holds, and returns whether it held.
Never write `for _ in 0..<n where !found { swipe }`: it skips its body once `found` holds but still asks on every turn left, and each ask queries the app (0.2 to 1.5 seconds on GitHub's simulator).
Gate B1b's Arabic language test spent about 100 seconds on such asks and ran past its 5 minutes (Q64); `make lint-tests` flags the loop.

## In the simulator, sound tests run on GitHub only
<!-- id: simulator-sound-tests-run-github; keys: UI sound, no audio on the Mac, keyboard clicks, GitHub runner, requireSound; src: TextMouthiOSUITests/TextMouthUITestCase.swift, Scripts/agents/run-ios-ui-tests.py, Scripts/agents/tests/test_run_ios_ui_tests.py, project.yml, .github/workflows/tests.yml, TestData/alice.epub -->

The rule:

- The interface tests press Play and type, as a person does.
  That makes sound, since the simulator plays through the Mac's speakers and the keyboard clicks, so such a test runs only where nobody listens: on a GitHub runner.
- A test that makes sound runs only when the environment variable `TEXTMOUTH_UI_SOUND` is 1.
  `Scripts/agents/run-ios-ui-tests.py` is the one place that sets it (as `TEST_RUNNER_TEXTMOUTH_UI_SOUND`, which `xcodebuild` hands to the test runner without the prefix), and it runs only on the runner.
  Anywhere `GITHUB_ACTIONS` is not `true`, it stops at once with exit status 2, before it reads a request, writes a file, or starts a simulator.
  Never run it on this Mac; to run the interface tests, ask a GitHub run for them.
  The workflow, the other scripts, and the Mac never set it: `test_run_ios_ui_tests.py` fails if another tracked file names it, if the workflow sets it, or if a test file presses Play or types by hand.
- `TextMouthUITestCase` decides in one place.
  `requireSound(_:)` skips the test, saying why, unless the variable is 1.
  The helpers that make sound (`pressPlay`, `pressPause`, `startSleepTimer`, `type`) call it first themselves, so a test that forgot still makes no sound on this Mac.
- `openReaderSheet(_:titled:waitingFor:under:)` opens a reader sheet from its control, and looks for a control that isn't on the reader under the Book Actions menu (`under`), which it opens first: Sleep Timer, Voice, Book Info, and Export this book are items of it (FR51).
  The Sleep Timer is on the reader only while a timer runs, so a test asks that it exists then and not before, and `PlaybackUITests.value(of:)` reads "" for a control that has left.
  A test that makes sound calls `requireSound` before it launches anything, so a skip is quick.
- On this Mac those tests skip.
  Do not set the variable in a shell here.
  Nothing records audio anywhere.
- The unit tests (`TextMouthiOSTests`) make no sound and have no sound variable.
  They run in the same xcodebuild run as the interface tests, on GitHub; no agent runs a simulator on this Mac.
- A test that needs a book is sent one at launch (`TEXTMOUTH_OPEN_AT_LAUNCH`) and finds Play unpressed.
- Never play Ogg through Apple's frameworks, here or on the runner; the tests use the EPUB `TestData/alice.epub`.
- No test may trap, hang, or use a microphone, and every wait has a limit.
- No ordinary test turns VoiceOver on.
  XCUITest's element queries stand in for it for labels, values, traits, and order, and the audit for missing labels, hit areas, and Dynamic Type.
  VoiceOver itself runs only in [the probes sent by hand on GitHub](testing-voiceover.md).
  What else sounds or needs VoiceOver is checked only on a phone, with the spec's hand-check list.

## A new simulator's first minutes
<!-- id: simulator-first-minutes; keys: SETTLE_MINUTES, SIMULATOR_BOOT, RUNNER_LOAD, TL51, HANDOFF, RESULT_BUNDLES, ios-unit-result, voice_classes; src: Scripts/agents/run-ios-ui-tests.py, Scripts/agents/ios_ui_tests.py, Scripts/agents/ios-class-times.json -->

On the iOS 27.2 runtime a new simulator spends the minutes after its boot on iOS's own first-run work, which keeps the runner's three cores busy.
Every interface test of the kept trains that stalled for the runner began 10.7 to 20.9 minutes after the boot (trains 1201-0330 and 1201-0515: the app's main thread waited on a stuck voice service, the keyboard drew 80 times slower, the app's accessibility never loaded).
Left out are the tests a run's time limit cut off, and train 1130-2350's third job, whose app hung at every launch, from 11.9 to 34.8 minutes, before fbba55d94 bounded the first launch's wait for the voice service.
So `Scripts/agents/run-ios-ui-tests.py` makes its `xcodebuild` runs on GitHub in this order: the unit tests, which need nothing of XCTest's accessibility, then, 23 minutes after the boot (`SETTLE_MINUTES`), the late runs: the unit tests that write with the system's voices and the interface tests.
Those are the classes of the files `SPEECH_WRITE_FILES` names (`ios_ui_tests.voice_classes`): their voice lookups wait on the same stuck service, and in a merge suite one began 9.6 minutes after the boot and waited 6.6 minutes, past its 5-minute allowance (TL38).
When a job has both late kinds, the voice tests are a run of their own, and the interface run follows a handoff (TL51).
xcodebuild leaves the voice tests' host app running, and the first interface test's launch has to end it.
It once could not ("Failed to get background assertion for target app", train 1206-2321).
`hand_off` sends `simctl terminate`, then waits up to 30 s (`HANDOFF_SECONDS`) until the simulator's process list (`launchctl list` inside it) holds no process of the app.
It writes one `HANDOFF` line: how long the app took to end, or that it was not running, or that it was still there and the interface run began anyway.
The wait has not been seen to find the app on a runner: in the first train that logged a handoff (1207-0156) the app was already gone.
The wait never takes the time the late runs need (their classes' recorded times times 1.25, and 4 minutes for each run's start-up), so a job whose interface tests fill its step waits less.
Each run has its own limit (`DEFAULT_LIMIT_MINUTES`, 35) within what the step leaves it, so a unit run slowed by the first minutes takes nothing from the late run's.
A run with interface tests splits the iPhone's work as finely as a phone-only run (`plan_shards.asks_interface_tests`), and a full suite's Mac tests then take one shard.
By the classes' measured times (`ios-class-times.json`, from trains 1213-0129 to 1213-0535, and for the seven classes added since, trains 1212-2111 to 1213-1651; B70) a full suite's interface tests need about 5,100 seconds, so the plan takes 9 jobs, the most (`MAX_SHARDS_INTERFACE`).
Each job's interface run then needs 14 to 17 minutes, and the 55-minute step holds the whole wait with 11 minutes or more to spare; with 8 jobs, two kept 9.8.
The jobs past the 5 macOS jobs a free account runs at once queue for a free slot and end last (TL70); that is accepted, since the step's limit cannot rise without a push of main (the workflow guard) and a job cut off at its limit costs a whole train.
`ScreenOrderUITests`, recorded at 194 seconds, takes 466 to 727.
The second run's start-up costs 2 to 2.7 minutes.
`ios-ui.log` says when the boot began and ended (`SIMULATOR_BOOT`), how long the late run waited (`SETTLE`), and the runner's one-minute load each minute after the boot (`RUNNER_LOAD`).
The interface run writes `ios-ui-result.xcresult` and the unit runs `ios-unit-result.xcresult`, which a failed job uploads as `ios-ui-result-bundle` and `ios-unit-result-bundle` (3 days).
With a run of its own for the voice tests, the early and voice runs write `ios-unit-early.xcresult` and `ios-unit-voice.xcresult`, which `xcresulttool merge` joins into `ios-unit-result.xcresult`.
A `RESULT_BUNDLES` line says what the merge held, or why the first bundle stands alone (the two stay beside it, not uploaded).
A test past its time allowance is failed in the summary even when it printed "passed" after, as is any test in xcodebuild's closing `Failing tests:` list.
Each run's `-only-testing` names come from one reading of each bundle's sources (`ios_ui_tests.bundles_of`): read again for each class, a job's 70 to 75 classes took 5 to 6.4 minutes after the boot (train 1201-0330).

## SpringBoard's crash and the second try
<!-- id: springboard-crash-second-try; keys: TL49, RETRIED, Critical process SpringBoard crashed, DiagnosticReports, RERUN_SPRINGBOARD, SPRINGBOARD_REPORT, ios-ui-rerun.xcresult, install progress; src: Scripts/agents/run-ios-ui-tests.py, Scripts/agents/merge_ios_shards.py, Scripts/agents/merge_shards.py, Scripts/agents/build-train.py, Scripts/agents/run_suite.py -->

On GitHub the simulator's SpringBoard can crash in Apple's own code for an app install's progress, before TextMouth runs, and XCTest then fails the running test with "Critical process SpringBoard crashed" (TL49).
No fix is published, so `Scripts/agents/run-ios-ui-tests.py` gives such a test one more run, by name, after all the runs, when all of these hold:
- the crash is the test's first failure message, so a test that had failed on its own is not tried again;
- every SpringBoard report the runner wrote in `~/Library/Logs/DiagnosticReports` since the job began shows that crash: the crashed thread on the queue `com.apple.launchservices.clientprogress`, inside `applicationInstallsDidStart:`;
- there are at least as many reports as such tests (the script waits up to 3 minutes for them: TL49's report came 90 seconds after its crash);
- no run was stopped at its time limit, and the request has no `test_iterations`, since a flaky hunt counts every failure; and
- the step still has the time one test run needs.

A pass is a `RETRIED Class.test (Bundle) passed on try 2 of 2: why` line in `ios-ui-summary.txt`, and the job passes when nothing else failed.
Anything else fails the test as before: a second failure, a skip, or no result is one `FAILED` line that ends with what the first try was.
The job's status clears only when every run that ended badly failed by tests that then passed, so an error of xcodebuild's own still fails it.
`ios-ui.log` holds a `SPRINGBOARD_REPORT` line for each report, a `SECOND_TRY none:` line when there was no second try (the summary's `Reason:` says why too), and the second run's output after a `RERUN_SPRINGBOARD` line.
The second run's result bundle, `ios-ui-rerun.xcresult`, is not uploaded: the workflow keeps only the first runs' bundles.

## Type-checks and tests
<!-- id: type-checks-tests; keys: typecheck-tests, typecheck-ios, typecheck-mac, swiftc, SwiftPM, heavy-work lock, build train; src: Makefile, Scripts/ios/typecheck.py, Scripts/agents/run_locked.py, Scripts/agents/heavy_lock.py, project.yml, TextMouthProductionTests/PhoneSettingsVoicePreviewTests.swift, TextMouthProductionTests/PhoneVoiceModelTests.swift -->

- `make typecheck-ios` and `make typecheck-mac` build the app's sources alone, in a package of their own.
  They compile no test file.
- `make typecheck-tests` compiles the Mac's hosted tests too.
  It builds the app and `TextMouthProductionTests` (the folder of that name and the files of `TextMouthTests/Sources/Tests` that `project.yml` lists for it) with SwiftPM and `swift build --target TextMouthProductionTests`.
  It links each test bundle, so one that does not link fails the run, and runs nothing.
  Run it, once for a batch and after committing, before asking the build train for a build.
  `make typecheck-tests REF=<commit>` checks that commit from any worktree.
  It takes the heavy-work lock itself, so never wrap it in `run_locked.py`.
  A run takes about four minutes when most test files compile again, six from a cold start, and seconds when nothing changed, after the wait for the lock.
  Its errors read as the train's do (file, line, message), and its summary is in `build/typecheck/results/` of the main checkout.
- `TextMouthiOSUITests` can be type-checked on this Mac without the iOS runtime, because Xcode's iPhone Simulator SDK and its XCTest are enough (`xcrun --sdk iphonesimulator --show-sdk-path`).
  It touches nothing and builds no app.
  Run it under the heavy-work lock:
  - `python3 -I Scripts/agents/run_locked.py NAME xcrun swiftc -typecheck -sdk $P/SDKs/iPhoneSimulator.sdk -target arm64-apple-ios26.0-simulator -F $P/Library/Frameworks -I $P/usr/lib -swift-version 5 TextMouthiOSUITests/*.swift`, with
  - `P=/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer`.

  It would have found the unterminated string of run 42947183810 in seconds.
  `make typecheck-ios` does not cover these files, nor `TextMouthiOSTests`: it builds the app's sources alone.
- `make typecheck-ios-tests` compiles `TextMouthiOSTests` for iOS, with the Mac test files it shares (see [Mac tests the iPhone shares](testing-iphone-shared.md)), and the interface bundle `TextMouthiOSUITests`, so the `swiftc` step above is not needed when it runs.
- So, apart from those two targets and that command, a compile error in a test file is found only by a build that builds the tests.
  - For `TextMouthProductionTests`, `make typecheck-tests` finds it before a train does, and the build train finds it otherwise.
  - For `TextMouthiOSTests` and `TextMouthiOSUITests`, `make typecheck-ios-tests` does.
- After changing a test file, run `make typecheck-tests` before requesting a train for it.
  Do not take a clean `make typecheck-mac` or `make typecheck-ios` as a sign that its tests compile.

The Mac test files the iPhone's unit bundle shares, their fences, the census, and the planner are in [Mac tests the iPhone shares](testing-iphone-shared.md).
