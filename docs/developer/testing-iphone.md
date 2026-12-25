# Testing the iPhone app
<!-- id: testing-iphone-app; keys: iPhone tests, iOS tests, simulator tests, interface tests; src: -->

Part of [TextMouth's documentation](../../README.md).

The iPhone app is tested in two places: on the Mac's test host, for everything that does not need iOS, and in the iOS simulator, for what only iOS compiles.
See [The two apps and the platform folders](../architecture/platforms.md) for how the code is divided, and [Building TextMouth](building.md) for how the simulator is built.

Tests that act as a person does find what tests of the parts miss.

## The phone area
<!-- id: phone-area; keys: phone tests, Mac test host, areas.conf, test-area, iOS branches; src: Scripts/test/areas.conf, Scripts/test/run-area.py, Makefile, TextMouth/Phone/PhoneSession.swift, TextMouth/Phone/PhoneLaunchRequest.swift, TextMouth/Phone/PhoneBookSearch.swift, TextMouth/Phone/PhoneLifeCycle+Reopening.swift, TextMouthProductionTests/PhoneSessionTests.swift, TextMouthProductionTests/PhoneLaunchRequestTests.swift, TextMouthProductionTests/PhoneBookSearchTests.swift, TextMouthProductionTests/TranscriptSearchTests.swift, TextMouthProductionTests/PhoneLifeCycleReopeningTests.swift, TextMouthProductionTests/PhoneReaderModelTests.swift, TextMouthProductionTests/PhoneReaderControlsTests.swift, TextMouthProductionTests/PhoneErrorAlertPlanTests.swift, TextMouthProductionTests/PhonePreviewPauseTests.swift, TextMouthProductionTests/PhoneSpeechRefusalPresentationTests.swift, TextMouthProductionTests/IOSBranchTests.swift, TextMouthProductionTests/IOSInfoPlistTests.swift, TextMouthProductionTests/PhoneFontPolicyTests.swift, TextMouthProductionTests/PublicationIndexFileImportTests.swift, TextMouth/Phone/PhoneImportWording.swift -->

- The `phone` area of `Scripts/test/areas.conf` holds the iPhone app's tests as far as the Mac's test host can reach it.
  It covers the session, models, routes, wording and policies.
  It also includes `IOSInfoPlistTests`, `IOSBranchTests` for the iOS branches of shared code and `PhoneFontPolicyTests` for fixed-size fonts.
- Most of the iPhone's logic is in plain types under `TextMouth/Phone/` that import no UIKit, so this area decides nearly every rule: `PhoneSessionTests`, `PhonePassagePolicyTests`, `PhoneEscapePolicyTests`, `PhoneScreenHoldsTests`, `PhoneLaunchRequestTests`, and the rest.
- Three classes are for the error alert, Speech Stopped, and the preview's pause: `PhoneErrorAlertPlanTests`, `PhonePreviewPauseTests`, and `PhoneSpeechRefusalPresentationTests`.
  `Scripts/test/areas.conf` lists them in `phone` only.
- `PublicationIndexFileImportTests` (12 tests, also in the `import` area) holds the iPhone's refusal of a book's index file (FR79, F2): each kind is refused with the sentence that names Import Folder…, and a DAISY package document, a web page named `index.html`, and a folder import as before.
  `testTheRouteAsksAboutIndexFilesFirstAndTheIPhoneSaysSo` pins that the iPhone's types are named only in an `#if os(iOS)` branch.
- Search in Book (0.4.4) is tested in the hosted suite by:
  - `PhoneBookSearchTests`:
    - the words,
    - that the shared words are the Mac's own,
    - the one-second typing pause,
    - a text result's row (a percent) and a transcript's (a time),
    - a result with no heading,
    - the Mac's row wording, Match Case's words and the search it starts,
    - an empty source, and
    - the model searching, saying the count once, saying "No matches" and an invalid pattern, and saying nothing when cancelled.
  - The [VoiceOver arrival tests](testing-voiceover.md#testing-where-voiceover-lands) cover the return from a sheet.
  - Additions to
    - `PhoneReaderModelTests` (an untranscribed audiobook says why without telling anyone to transcribe, the Mac's words still name the command, a text book's jump),
    - `PhoneReaderControlsTests` (the control's words, and `testTheGridRowsKeepOrderAndPairs`),
    - `PhoneFoundationTypesTests`,
    - `PhoneLaunchRequestTests` (the third variable, the reads and the debug-only type),
    - `PhoneSessionTests` (four tests of `closeBook(id:)`), and
    - `TranscriptSearchTests` (`goToSearchResult` takes the transcript's move for a transcript and the other move for any other book).

    The Mac's pinned sentences in `TranscriptSearchTests` still call with the defaults.
  - The `phone` area includes `PhoneBookSearchTests`.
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
  It has the tests of its own folder, among them `PhoneControlTextSizeTests` at every text size, and the Mac tests `Scripts/agents/project_sources.py` finds in `project.yml`.
  Neither the Mac's nor the iPhone's tests play, speak, or record anything (`test_run_ios_ui_tests.py` fails if a file the target compiles names an audio framework, a player, or a recorder), so they need no sound variable.
  Writing speech or decoding audio into memory plays nothing, so a file an allowance names (`ALLOWANCES`: the speech writers, `SPEECH_WRITE_FILES`, and the pitch tests' reader) may use the audio names it lists; a player, engine, session, recorder, `prepareGraph`, or `SpeechService` fails every file.
  The check reads names (`SOUND_PATTERN` in `Scripts/agents/ios_ui_tests.py`): it counts `speak (utterance)` and a trailing closure's `engine.play { }` as calls, but not a bare name before a brace (`if timer.plays {`) or a call whose name starts with another word (`startSpeaking(`).
  A bare `record(` (the feed store's and the log's), `continuation.resume(`, `resumeIndexWrites(`, and a method's own declaration (the silent player's `func play(contentsOf:volume:) {}`) are not sound; its body is still read, and a call of it still counts.
  Neither is a call on a `…Wording` type (`PhoneReaderWording.playHint(movingBy:)`), which only returns the text a control says; the same name on anything else still counts.
  What it does catch is the model types a unit test would reach one through (`ReaderViewModel`, `PhoneAppModel`), so add a pattern for those words if a unit test ever takes a bare model.
  The one exception is a helper `func makeReader() -> ReaderViewModel`, the only place `ReaderViewModel` may appear, since the stopped reader the Go To, Search, and Sleep Timer sheets need is built there (Q11).
  The scanner reads the first such helper, cut out by its braces, with the whole rule but that one name, so a call in it that plays, speaks, or resumes is still refused.
  - `PhoneControlButtonTests` tests the reader's UIKit control: its words, its traits, that it is one element, its actions, and its smallest height of 44 points.
  - `ReadingListImportRuleTests` checks both apps and `PhoneAddToLibraryRequestTests` checks the folder and list choice across the picker, and when Add to Library's closing asks VoiceOver to return.
  - `IOSRuntimeTests` (8 tests) tests the iOS runtime: that a hosting process runs in a sandbox, that a UI test's launch request does too, that without the request the home is the app's container, and that the library lives in Application Support.
    Four of them test the [hosted tests' preferences](testing.md#where-a-hosted-tests-preferences-are-kept): a plain name, writes that stay apart, and the end of earlier launches' stores.
    The two tests that read `PhoneLaunchRequest` are inside `#if DEBUG`, as the type is, so a Release test run has 6 of the 8.
  - `BrailleLibraryTests` call the braille library in the iPhone app with the bundled tables, and `BrailleBatchLimitsTests` pin that the iPhone's batches read their limits, tables folder, and clock from `BrailleTranslator.tool`, as the Mac's do.
    `InProcessEngineTests` and the braille tests the iPhone shares with the Mac run on both platforms, fenced only where they differ; `BrailleDamagedInputTests` run on GitHub only.
  - `PhoneTranscriptCleanupSheetTests` checks that VoiceOver is sent to why a cleanup failed, and that the app says the reason itself only where VoiceOver never landed (FR96).
  - `PhoneTextFieldScalingTests` (9 tests, A11Y-GOTO) checks that the fields in Go To, Search, Search Library, Sleep Timer and Book Information at least double at the largest text size, and a feed item's Book Information has no text input or switch.
    One test fails when SwiftUI turns on UIKit's `adjustsFontForContentSizeCategory`, when [the text fields' accepted finding](testing-iphone-audit.md#the-text-fields-accepted-finding) can go.
  - `PhoneValueRowTests` measures `PhoneValueRow` at the 12 Dynamic Type sizes: stacked at the 5 accessibility sizes, side by side at the 7 others (see PhoneTextStyle in [The two apps and the platform folders](../architecture/platforms-phone-interface.md)).
    A third test checks that SwiftUI still has 5 and 7.
    Its other tests are about lists of choices and where VoiceOver lands: a list's rows must grow with the text, and a current choice far down must be on the screen at the largest size.
  - `KeyboardChainTests` and the opt-in `KeyboardFreezeProbeTests` are about [the keyboard's freeze](../architecture/platforms-phone-interface.md#phonefieldscrollview-a-scrolling-panel-with-a-text-field) (B145).

### TextMouthiOSUITests
<!-- id: ios-ui-tests-bundle; keys: XCUITest, UI tests, ImportEndUITests, ReaderUITests, LibraryUITests, VoiceOver probes; src: TextMouthiOSUITests/ListeningFlowUITests.swift, TextMouthiOSUITests/PhoneFolderSettingsVoiceOverUITests.swift, TextMouthiOSUITests/ReaderUITests.swift, TextMouthiOSUITests/LibraryUITests.swift, TextMouthiOSUITests/ScreenOrderUITests.swift, TextMouthiOSUITests/LargeTextUITests.swift, TextMouthiOSUITests/SearchUITests.swift, TextMouthiOSUITests/PlaybackUITests.swift, TextMouthiOSUITests/ImportEndUITests.swift, TextMouthiOSUITests/TextMouthUITestCase.swift, TextMouthiOSUITests/CleanUpTranscriptUITests.swift -->

- `TextMouthiOSUITests` is an XCUITest bundle that drives the app from outside, in the simulator.
  The tests that play, type, or move the audio editor's cursor need permission to make sound, and some classes have tests that turn VoiceOver on (see [VoiceOver tests on GitHub](testing-voiceover.md)).
  - Each test launches the app with a library of its own and, usually, a public-domain book sent to it: Alice's Adventures in Wonderland, Project Gutenberg #11, from `TestData/alice.epub` (see PhoneLaunchRequest in [The two apps and the platform folders](../architecture/platforms.md)).
  - `ReaderUITests`: the reader's order, its first values, Book content as one element and the main area, Show text as's three ways (see [Tests of the formatted Book content](testing-formatted-text.md)), Book Actions' menu, 44-point controls, and its audit.
    A book whose file is gone says so in a line after the last control, and every control stays (FR115).
  - `LibraryUITests` covers order, audits, the card of a book being converted, and recovery from an unreadable index.
  - `ScreenOrderUITests` checks order and audits in Add to Library, Transcribe Audio, Settings, Feeds, Bookmarks, Headings, Go To, Sleep Timer, Voice, Book Information and the navigation unit picker, while `BookInfoRereadUITests` (2 tests) checks the rows that read a book again.
  - `KeptCopiesUITests` (1 test, typed) puts a kept text back and deletes the copies, from a list that must stay open until Done.
  - `ScreenOpeningUITests` opens and leaves the screens no other test opens: Shortcuts with a command's own screen, Original audio, the menu of a view, "Search in", Export for checked books, and the list of shortcuts a hardware keyboard's Command-slash shows.
    Its other tests press Escape, which closes the front sheet alone and asks before it discards typed text, and the keys that the empty Bookmarks list and Add to Library name (B200).
    A new screen needs a test here, or in a class of its own, before it is called done.
    A launch's first Command key goes through `typeCommandKey(_:in:)`: one that the system has too, such as Command-A, -B or -C, can otherwise go to the system instead of the app.
  - `CleanUpTranscriptUITests` (FR96) has Clean Up Transcript (Experimental)… over the reader: its order and audit, its rules, Escape from each, a typed rule applied and undone, and a cleanup that fails.
  - `LargeTextUITests`: see [LargeTextUITests](testing-iphone-audit.md#largetextuitests).
  - `SearchUITests` (see [SearchUITests](testing-iphone-audit.md#searchuitests)), and `LibrarySearchUITests` (4 tests, 3 typed): Search Library's button, its screen's order, a result opening its book and Back returning, Match Case, and the audit.
  - `PlaybackUITests`: see [PlaybackUITests](testing-iphone-audit.md#playbackuitests).
  - `BrailleUITests` (1 test, DR34): a BRF sent to the app opens in the reader on its print, translated in the app, with nothing pressed or typed.
  - `ListeningFlowUITests` checks Folder Settings at standard and maximum text sizes, Reading List Options and the reader's moves.
    [Folder focus tests](testing-voiceover.md#folder-settings-and-feed-settings) check the return from Done under VoiceOver.
  - `ImportEndUITests` (4 tests, B85): an archive of two books and a damaged one shows its alert and then its question; the other three turn VoiceOver on (see [How an import ends, under VoiceOver](testing-voiceover.md#how-an-import-ends-under-voiceover)).
  - What iOS shows for a button in `.cancellationAction` is in `PhoneSheetButton.swift` and in [The two apps and the platform folders](../architecture/platforms-phone-interface.md).
  - They read what VoiceOver would be given: each element's label, value, and traits, in the order of the accessibility tree, as a depth-first walk of one snapshot.
  - No wait lasts longer than 60 seconds.
- To run them, use the `TextMouthiOS` scheme with the build rules in [Building TextMouth](building.md): the iPhone 17 simulator, the one build folder, `Scripts/agents/run_locked.py`, and a new result-bundle name for each pass.
  A test run has the shape `xcodebuild test -project TextMouth.xcodeproj -scheme TextMouthiOS -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData-ios.noindex`, and `-only-testing:TextMouthiOSTests` or `-only-testing:TextMouthiOSUITests` runs one bundle.

## Storage and timer controls
<!-- id: phone-storage-timer-ui; keys: duplicate, presets, restart, focus; src: TextMouthiOSUITests/PhoneLibraryStorageUITests.swift, TextMouthiOSUITests/RestartGestureUITests.swift, TextMouthiOSUITests/FeedInfoUITests.swift -->

`PhoneLibraryStorageUITests` checks that removing a duplicate waits for confirmation and a typed filter preset survives until deleted from its menu.
`RestartGestureUITests` follows the switch, steps and resulting pattern.
For what is heard after each change, see [VoiceOver tests](testing-voiceover.md#recovery-storage-and-reader-commands).

## Tests of feeds and the reader's round 2
<!-- id: iphone-feed-reader-tests; keys: FR53, FR54, FR55, PhoneFeedRowsTests, PhoneFeedsHubTests, FeedUITests, FeedInfoUITests, stand-in server; src: TextMouthProductionTests/PhoneFeedRowsTests.swift, TextMouthProductionTests/PhoneFeedCommandsTests.swift, TextMouthProductionTests/PhoneFeedInfoTests.swift, TextMouthProductionTests/PhoneFeedInfoWordingTests.swift, TextMouthProductionTests/PhoneFeedFocusTests.swift, TextMouthProductionTests/PhoneFolderSheetModelTests.swift, TextMouthiOSTests/PhoneFeedsHubTests.swift, TextMouthiOSUITests/FeedUITests.swift, TextMouthiOSUITests/FeedInfoUITests.swift, TextMouthiOSUITests/FeedUITestSupport.swift, TextMouthProductionTests/PhoneReaderControlsTests.swift, TextMouthProductionTests/PhoneReaderModelTests.swift, TextMouthProductionTests/PhoneFeedDeletionTests.swift -->

Feeds on the iPhone (FR53, see [Feeds on the iPhone](../architecture/platforms-phone-feeds.md)):
- `PhoneFeedRowsTests` (the Mac's host): the rows, the commands offered, the Mac's words reused, "this iPhone" in every sentence that names the device, and Delete Feed…'s question naming Move to Library….
- `PhoneFeedFocusTests` (shared with the iPhone's unit bundle): the focus request of a command that takes its row away, Move to Library…'s wait for its sheet to close, a cancelled sheet forgetting the request, and VoiceOver staying with an episode whose download goes just after the return (B206).
- `PhoneFeedCommandsTests` (11 tests, the Mac's host): the OPML seam, a refresh asked for said twice and one nobody asked for never, and Move to Library… through the phone's folder sheet model.
  The seam's cases are a chosen file, a damaged one, one that is no list, an empty one, one too large (sparse, 64 MB, never read whole), a cancelled picker, a file of feeds subscribed to already, and what an export holds and says.
- `PhoneFeedDeletionTests` (the Mac's host, B162, B184, B206): each way of deleting an episode that a reader has open closes the reader, and each question says that the playing episode stops; one being transcribed or exported is refused.
  It also checks when an ended episode's reader closes by itself, and that a launch doesn't open an episode whose download is due.
- `PhoneFeedInfoTests` (3 tests, the Mac's host): the folder row, and what each control does to `FeedInfoModel`.
  `PhoneFeedInfoWordingTests` (7 tests, shared with the iPhone's unit bundle) checks the global switches, a feed's choices, the wording for its items, the folder row and punctuation after Unsubscribe.
  `PhoneFolderSheetModelTests` has Move to Library…'s words and its move.
- The feed test world (`FeedTestWorld`) builds a library in the Mac host's data directory, so the classes that use it stay in the Mac's host.
- `PhoneFeedsHubTests` (18 tests, `TextMouthiOSTests`): that Add Feed… opens its sheet once the Add to Library sheet has closed, with the feed's folder going in the folder the Library showed.
  It also has the iPhone's halves of Refresh All Feeds Now, Import OPML…, and Export OPML… (the refusals in the Mac's words, a cancelled and a failed picker, an export's words through `PhoneAnnouncer`), each closing of Move to Library…'s sheet, and the debug-only stand-in server.
- No unit test runs the SwiftUI views themselves: the pickers' bindings in `PhoneFeedCommandRows`, `PhoneOPMLImportSheet`, `PhoneFeedInfoSheet`, and `PhoneSettingRows` are read only by the interface tests.
- `FeedUITests` (`TextMouthiOSUITests`): the Add Feed sheet's order and audit, and a subscription to the stand-in feed that lists its two episodes, downloads one, opens it in the reader, and plays.
  Its third test presses Delete Download on the row of the episode playing behind the Library, which then plays nothing (B184).
- `FeedInfoUITests` (5 tests, `TextMouthiOSUITests`), each after a subscription to the stand-in feed where it needs one:
  - Feed Info's order, audit, folders and each detail's static text role with the value spoken once;
  - Move to Library… from the episode row and from Book Actions, checking In Library and that the reader stays open,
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

Tests of New from Text…, the Text screen, recording, and the audio editor are in [Shared iPhone tests](testing-iphone-shared.md#tests-of-new-from-text).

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
So `Scripts/agents/run-ios-ui-tests.py` makes its `xcodebuild` runs on GitHub in this order: the unit tests, which need nothing of XCTest's accessibility, then, once the simulator is calm, the late runs: the unit tests that write with the system's voices and the interface tests.
It is calm when the runner's one-minute load has stayed under 30 for a minute (`wait_until_calm`), no sooner than 5 minutes after the boot and at the latest after 23 (`SETTLE_MINUTES`).
The load falls once and for good: in 68 jobs it never passed 30 again before the tests began, and the rule would have ended the wait 3.4 minutes sooner on average.
Those are the classes of the files `SPEECH_WRITE_FILES` names (`ios_ui_tests.voice_classes`): their voice lookups wait on the same stuck service, and in a merge suite one began 9.6 minutes after the boot and waited 6.6 minutes, past its 5-minute allowance (TL38).
When a job has both late kinds, the voice tests are a run of their own, and the interface run follows a handoff (TL51).
xcodebuild leaves the voice tests' host app running, and the first interface test's launch has to end it.
It once could not ("Failed to get background assertion for target app", train 1206-2321).
`hand_off` sends `simctl terminate`, then waits up to 30 s (`HANDOFF_SECONDS`) until the simulator's process list (`launchctl list` inside it) holds no process of the app.
It writes one `HANDOFF` line: how long the app took to end, or that it was not running, or that it was still there and the interface run began anyway.
The wait has not been seen to find the app on a runner: in the first train that logged a handoff (1207-0156) the app was already gone.
The wait never takes the time the late runs need (their classes' recorded times times 1.25, and 4 minutes for each run's start-up), so a job whose interface tests fill its step waits less.
Each run has its own limit (`DEFAULT_LIMIT_MINUTES`, 40) within what the step leaves it, so a unit run slowed by the first minutes takes nothing from the late run's.
A run with interface tests splits the iPhone's work as finely as a phone-only run (`plan_shards.asks_interface_tests`).
With five iPhone jobs or more the Mac still takes every shard it asked for, since one machine can't run its whole suite in 80 minutes (train 1220-0559).
The planner uses measured times from `ios-class-times.json` and estimates new classes until measured.
Jobs past the 5 macOS jobs a free account runs at once wait for a free one and end last (TL70).
The late run's start-up and closing take 2.1 minutes in the middle, and 3.5 at the most (30 jobs).
`ios-ui.log` says when the boot began and ended (`SIMULATOR_BOOT`), how long the late run waited and why the wait ended (`SETTLE`), and the runner's one-minute load each minute after the boot (`RUNNER_LOAD`).
The interface run writes `ios-ui-result.xcresult` and the unit runs `ios-unit-result.xcresult`, which a failed job uploads as `ios-ui-result-bundle` and `ios-unit-result-bundle` (3 days).
With a run of its own for the voice tests, the early and voice runs write `ios-unit-early.xcresult` and `ios-unit-voice.xcresult`, which `xcresulttool merge` joins into `ios-unit-result.xcresult`.
A `RESULT_BUNDLES` line says what the merge held, or why the first bundle stands alone (the two stay beside it, not uploaded).
A test past its time allowance is failed in the summary even when it printed "passed" after, as is any test in xcodebuild's closing `Failing tests:` list.
Each run's `-only-testing` names come from one reading of each bundle's sources (`ios_ui_tests.bundles_of`): read again for each class, a job's 70 to 75 classes took 5 to 6.4 minutes after the boot (train 1201-0330).

## How many iPhone jobs
<!-- id: iphone-job-count; keys: MAX_SHARDS_INTERFACE, CALM_BY_MINUTES, INTERFACE_TIME_MARGIN, ios_shards, slice_for, TL93; src: Scripts/agents/ios_ui_tests.py, Scripts/agents/plan_shards.py, Scripts/agents/tests/test_plan_shards.py, Scripts/agents/ios-class-times.json -->

The planner splits interface work across five jobs at the most (`MAX_SHARDS_INTERFACE`), and a request may ask for up to eleven itself (`ios_shards`).
Interface tests are dealt to the jobs by themselves, the unit tests after them, because only what waits for a calm simulator decides when a job ends (`slice_for`).
Five jobs of the whole suite leave each simulator 11 minutes after its boot to become calm (`CALM_BY_MINUTES` in `test_plan_shards.py`), six leave 17, and seven 21.
Without its idle services the simulator was calm after 7.7 to 10.8 minutes (four jobs of run 51537469925).
A job that is not calm by then begins its interface tests anyway.
That start is no worse than before: the load at minute 11 was 22 to 39 in those four jobs, and the ten jobs of run 51380092372, with every service on, passed with peaks of 92 to 301 during their interface tests.
A job of five is stopped, and fails, when its interface tests take 1.25 to 1.3 times their recorded times; the slowest of 34 jobs took 1.15 times.
Send the classes that a stopped job did not run again as a new request.
Five jobs leave room for only about a minute of new interface tests.
When new ones make that test fail, raise the number of jobs, or the step's limit, which takes a push of main (the workflow guard).
A sixth job waits for one of the 5 machines, so the whole suite then takes two rounds.
The whole suite's last run in ten jobs took 38 to 47 minutes a job (run 51380092372).
Five jobs should take 37 to 45 each, an estimate until a whole run has measured it.

## The simulator's services that are off
<!-- id: simulator-idle-services; keys: ios_services, QUIET_SERVICES, BUSIEST, PosterBoard, launchd, disabled.plist, simslim; src: Scripts/agents/quiet_simulator.py, Scripts/agents/run-ios-ui-tests.py, Scripts/agents/tests/test_quiet_simulator.py -->

The simulator on GitHub boots with 14 of iOS's services switched off, so that it is calm sooner: wallpapers, widgets, push messages, Siri's suggestions, photo analysis, and others that no test uses.
`IDLE_SERVICES` in `Scripts/agents/quiet_simulator.py` lists them with what each does.
An app that begins to use one of them (a widget, a Shortcuts action, the photo picker, Health, push) needs its service taken off the list; `test_quiet_simulator.py` fails when the app imports such a framework.

- The services are written into the file from which the simulator's launchd reads what is off, before the boot.
  Apple does not document that file, so a new iOS may stop reading it.
- When the wait for a calm simulator is over, the script asks launchd which of them run, and changes nothing.
  Right after the boot launchd gave no answer in 30 seconds.
- The `QUIET_SERVICES` lines of `ios-ui.log` hold both steps.
  The first says only what was asked for; the second is the check:
  - `OFF`: launchd has loaded none of them.
  - `NOT OFF`: the services it names run.
  - `NOT PROVEN`: none runs, but the ones it names are loaded.
  - `NOT CHECKED`: launchd gave no answer, or no test of the job waits for a calm simulator.
- The check never fails the job: a service that still runs only makes the wait longer.
- `BUSIEST` lines name the programs that kept the runner busy before the wait, and after one that ended without a calm simulator.
- To learn whether a failure comes from a service that is off, send the same request with `"ios_services": "all"`.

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
