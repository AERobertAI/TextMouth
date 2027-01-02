# Testing the iPhone app
<!-- id: testing-iphone-app; keys: iPhone tests, iOS tests, simulator tests, interface tests; src: -->

Part of [TextMouth's documentation](../../README.md).

The iPhone app is tested in two places: on the Mac's test host, for everything that does not need iOS, and in the iOS simulator, for what only iOS compiles.
See [The two apps and the platform folders](../architecture/platforms.md) for how the code is divided, and [Building TextMouthiOS for the simulator](building-ios.md#building-textmouthios-for-the-simulator) for the builds.
How the tests run on GitHub, in how many jobs, is in [The iPhone's test jobs on GitHub](testing-iphone-jobs.md).

Tests that act as a person does find what tests of the parts miss.

## The phone area
<!-- id: phone-area; keys: phone tests, Mac test host, areas.conf, test-area, iOS branches; src: Scripts/test/areas.conf, Scripts/test/run-area.py, Makefile, TextMouth/Phone/PhoneSession.swift, TextMouth/Phone/PhoneLaunchRequest.swift, TextMouth/Phone/PhoneBookSearch.swift, TextMouth/Phone/PhoneLifeCycle+Reopening.swift, TextMouthProductionTests/PhoneSessionTests.swift, TextMouthProductionTests/PhoneLaunchRequestTests.swift, TextMouthProductionTests/PhoneBookSearchTests.swift, TextMouthProductionTests/TranscriptSearchTests.swift, TextMouthProductionTests/PhoneLifeCycleReopeningTests.swift, TextMouthProductionTests/PhoneReaderModelTests.swift, TextMouthProductionTests/PhoneReaderControlsTests.swift, TextMouthProductionTests/PhoneErrorAlertPlanTests.swift, TextMouthProductionTests/PhonePreviewPauseTests.swift, TextMouthProductionTests/PhoneSpeechRefusalPresentationTests.swift, TextMouthProductionTests/IOSBranchTests.swift, TextMouthProductionTests/IOSInfoPlistTests.swift, Scripts/test/source_rules.py, TextMouthProductionTests/PublicationIndexFileImportTests.swift, TextMouth/Phone/PhoneImportWording.swift -->

- The `phone` area of `Scripts/test/areas.conf` holds the iPhone app's tests as far as the Mac's test host can reach it.
  It covers the session, models, routes, wording and policies.
  It also includes `IOSInfoPlistTests` and `IOSBranchTests` for the iOS branches of shared code (fixed-size fonts moved to `Scripts/test/source_rules.py`).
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
<!-- id: running-phone-area; keys: make test-area, run-area.py, os(iOS), Mac build; src: Scripts/test/run-area.py, Scripts/test/areas.conf, Makefile -->

- `make test-area AREAS="phone"` and `Scripts/test/run-area.py phone` both run the area.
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
  - `PhoneTextFieldScalingTests` (A11Y-GOTO) checks that the fields in Go To, Search, Search Library, Sleep Timer and Edit Details at least double at the largest text size, and that a feed item's Book Settings has no text field.
    One test fails when SwiftUI turns on UIKit's `adjustsFontForContentSizeCategory`, when [the text fields' accepted finding](testing-iphone-audit.md#the-text-fields-accepted-finding) can go.
  - `PhoneValueRowTests` measures `PhoneValueRow` at the 12 Dynamic Type sizes: stacked at the 5 accessibility sizes, side by side at the 7 others (see PhoneTextStyle in [The two apps and the platform folders](../architecture/platforms-phone-interface.md)).
    A third test checks that SwiftUI still has 5 and 7.
    Its other tests are about lists of choices and where VoiceOver lands: a list's rows must grow with the text, and a current choice far down must be on the screen at the largest size.
  - `KeyboardChainTests` and the opt-in `KeyboardFreezeProbeTests` are about [the keyboard's freeze](../architecture/platforms-phone-interface.md#phonefieldscrollview-a-scrolling-panel-with-a-text-field) (B145).
    Where `KeyboardChainTests` pretends that VoiceOver reached a control, its frame comes from `convert(_:to: screen.coordinateSpace)`: `UIAccessibility.convertToScreenCoordinates` gave the bounds back unconverted in this test host.

### TextMouthiOSUITests
<!-- id: ios-ui-tests-bundle; keys: XCUITest, UI tests, ImportEndUITests, ReaderUITests, LibraryUITests, VoiceOver probes; src: TextMouthiOSUITests/ListeningFlowUITests.swift, TextMouthiOSUITests/PhoneFolderSettingsVoiceOverUITests.swift, TextMouthiOSUITests/ReaderUITests.swift, TextMouthiOSUITests/LibraryUITests.swift, TextMouthiOSUITests/ScreenOrderUITests.swift, TextMouthiOSUITests/LargeTextUITests.swift, TextMouthiOSUITests/SearchUITests.swift, TextMouthiOSUITests/PlaybackUITests.swift, TextMouthiOSUITests/ImportEndUITests.swift, TextMouthiOSUITests/TextMouthUITestCase.swift, TextMouthiOSUITests/CleanUpTranscriptUITests.swift, TextMouthiOSUITests/FileEditorUITests.swift -->

- `TextMouthiOSUITests` is an XCUITest bundle that drives the app from outside, in the simulator.
  The tests that play, type, or move the audio editor's cursor need permission to make sound, and some classes have tests that turn VoiceOver on (see [VoiceOver tests on GitHub](testing-voiceover.md)).
  - Most tests launch the app with a library of their own and, usually, a public-domain book sent to it: Alice's Adventures in Wonderland, Project Gutenberg #11, from `TestData/alice.epub` (see PhoneLaunchRequest in [The two apps and the platform folders](../architecture/platforms.md)).
    Some take the app over from the test before, and some run without animations ([launches](#launches-animations-and-waits)).
  - `ReaderUITests`: the reader's order, its first values, Book content as one element and the main area, Show text as's three ways (see [Tests of the formatted Book content](testing-formatted-text.md)), Book Actions' menu, 44-point controls, and its audit.
    A book whose file is gone says so in a line after the last control, and every control stays (FR115).
  - `LibraryUITests` covers order, audits, the card of a book being converted, and recovery from an unreadable index.
  - `ScreenOrderUITests` checks order and audits in Add to Library, Transcribe Audio, Settings, Feeds, Bookmarks, Headings, Go To, Sleep Timer and the navigation unit picker.
  - `BookSettingsUITests` checks Book Settings: its order from the top, from the reader and the Library, what Edit Details… saves and drops, and the largest text.
    `BookInfoRereadUITests` checks the rows that read a book again, and the switch for column names.
  - `FileEditorUITests` checks the editor of a book's text and of your own interface lines, and the drafts an editor left.
    Two open the system's share sheet and cancel it, choosing no destination, one of them under VoiceOver on iOS 27.
  - `KeptCopiesUITests` (1 test, typed) puts a kept text back and deletes the copies, from a list that must stay open until Done.
  - `ScreenOpeningUITests` opens and leaves the screens no other test opens: Shortcuts with a command's own screen, Original audio, the menu of a view, "Search in", Export for checked books, and the list of shortcuts a hardware keyboard's Command-slash shows.
    Its other tests press Escape, which closes the front sheet alone and asks before it discards typed text, and the keys that the empty Bookmarks list and Add to Library name (B200).
    Some keys do nothing until the app's main menu has a command for them, as Command-Comma (FR123) and Command-Period (B332).
    Press such a key once with no field in use too: a command of the window alone passes only while one has the keyboard.
    `testEveryDefaultKeyReachesTheApp` presses every other default key with Command or Control of the iPhone's screens, over the list of shortcuts, and names those that the app never hears of.
    A new screen needs a test here, or in a class of its own, before it is called done.
    A launch's first Command key goes through `typeCommandKey(_:in:)`.
    Before one that the system has too, such as Command-A, -B or -C, call `pressFirstCommandKey(in:)` right after the launch: iOS learns the app's keys only then, up to 0.8 seconds late, and [its home screen takes such a key](testing-iphone-jobs.md#which-process-took-a-key) until it has.
  - `CleanUpTranscriptUITests` (FR96) has Clean Up Transcript (Experimental)… over the reader: its order and audit, its rules, Escape from each, a typed rule applied and undone, and a cleanup that fails.
  - `LargeTextUITests`: see [LargeTextUITests](testing-iphone-audit.md#largetextuitests).
  - `SearchUITests` (see [SearchUITests](testing-iphone-audit.md#searchuitests)), and `LibrarySearchUITests` (4 tests, 3 typed): Search Library's button, its screen's order, a result opening its book and Back returning, Match Case, and the audit.
  - `PlaybackUITests`: see [PlaybackUITests](testing-iphone-audit.md#playbackuitests).
  - `BrailleUITests` (1 test, DR34): a BRF sent to the app opens in the reader on its print, translated in the app, with nothing pressed or typed.
  - `ListeningFlowUITests` checks Folder Settings at standard and maximum text sizes, Reading List Options and the reader's moves.
    [Folder focus tests](testing-voiceover.md#folder-settings-and-feed-settings) check the return from Done under VoiceOver.
  - `ImportEndUITests` (B85, B274): an archive of two books and a damaged one shows its alert and then its question.
    A sent file that failed is tried again, kept, and removed, and an import that a closing stopped is offered again.
    Three more tests turn VoiceOver on (see [How an import ends, under VoiceOver](testing-voiceover.md#how-an-import-ends-under-voiceover)).
  - What iOS shows for a button in `.cancellationAction` is in `PhoneSheetButton.swift` and in [The two apps and the platform folders](../architecture/platforms-phone-interface.md).
  - They read what VoiceOver would be given: each element's label, value, and traits, in the order of the accessibility tree, as a depth-first walk of one snapshot.
    XCTest refuses to look an element up by a text of more than 128 characters, so a long sentence is compared with the labels of all of them (`allElementsBoundByIndex.map(\.label)`).
  - No wait lasts longer than 60 seconds.
- To run them, use the `TextMouthiOS` scheme with [the build rules](building-ios.md#running-under-the-lock-and-no-clean-builds): the iPhone 17 simulator, the one build folder, `Scripts/agents/run_locked.py`, and a new result-bundle name for each pass.
  A test run has the shape `xcodebuild test -project TextMouth.xcodeproj -scheme TextMouthiOS -destination 'platform=iOS Simulator,name=iPhone 17' -derivedDataPath build/DerivedData-ios.noindex`, and `-only-testing:TextMouthiOSTests` or `-only-testing:TextMouthiOSUITests` runs one bundle.

### Launches, animations, and waits
<!-- id: ios-ui-tests-launches; keys: appToRead, handBack, showsAnimations, withoutAnimations, openBookActions, settingsAt, TL93, faster tests; src: TextMouthiOSUITests/TextMouthUITestCase.swift, TextMouth/Phone/PhoneLaunchRequest.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouthProductionTests/PhoneLaunchRequestTests.swift, TextMouthiOSUITests/SpanishUITests.swift, TextMouthiOSUITests/SyncSettingsUITests.swift -->

These keep the interface tests short (TL93).

- **One launch for several tests.**
  The 164 launches in one whole suite on GitHub took 10.4 seconds each on average.
  A test that changes nothing the app keeps and needs no fresh start can begin with `appToRead(on: .reader)` or `appToRead(on: .emptyLibrary)`.
  It closes what it opened and calls `handBack(_:on:)`, which checks that a control on the first screen can be pressed again.
  Only the same class can take the app back on the same screen.
  The Spanish tests recognize the reader by Acciones del libro.
  A failure or a fresh launch clears the handoff.
- **Start Settings near the row under test.**
  For example, `appToRead(on: .emptyLibrary, settingsAt: .sync)` opens the empty library and asks Settings to start near Set Up Sync when the test opens it.
  The tests sharing that launch must ask for the same section because the running app keeps its launch environment.
  A debug build reads the `PhoneSettingsSection` case name in `TEXTMOUTH_UI_SETTINGS_SECTION` only when `PhoneLaunchRequest.runsInSandbox` is true.
  The form scrolls once on entry, so going back from a screen leaves the list in place.
  Keep the search for the row and the swipes in case the form has yet to lay it out.
  Tests that read all of Settings in order or at the largest text size start at the top.
- **No animations where a test looks only at settled screens.**
  Its class overrides `showsAnimations` with false, or the test launches with `environment: Self.withoutAnimations`.
  In such a class a test that needs them launches with `environment: Self.withAnimations`.
  Keep animations when testing one screen replacing another, Escape, Discard, keyboard focus, scrolling or VoiceOver.
- **Open Book Actions with `openBookActions`.**
  In five suites XCUITest waited a minute for an open menu to settle 36 times in 309 first taps and never in 131 later taps.
  With animations the helper gives the first tap to the reader's title, which has no action.
  The status bar above it would scroll the list to the top.
  Even after the title, five launches in a later suite waited a minute on the next command.
  These tests need animated dismissals or scrolling, so they set `holdFirstBookMenu` before launch.
  Book Actions opens on touch-down, so after the title the helper holds it for 1.5 seconds while the menu opens.
  Other tests, later menus and launches without animations keep their ordinary tap.
  VoiceOver tests keep their own sequence of touches.
  The long press on a text rule could cost two minutes even after earlier taps, so the test of the menu and the resulting counts runs without animations.
- **Waits that look first.**
  XCUITest's own waits sleep a second before they look.
  Where a test touches something next or waits again, it asks with `appears(within:)` and `disappears(within:)`, which look at once.
  What stood behind a sheet or an alert that is closing may not be back yet, and `disappears(within:)` would take it for gone: there a test uses XCUITest's own wait, best after a button of the screen underneath can be pressed again.

### Book Actions during an automatic change of book
<!-- id: iphone-book-actions-advance; keys: Q91, Book Actions, automatic advance, TEXTMOUTH_UI_BOOK_ACTIONS; src: TextMouthiOSUITests/ReaderUITests.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Phone/PhoneSession.swift -->

`ReaderUITests.testBookActionsDuringAutomaticAdvance` opens Book Actions in one of two imported books.
Once a command can be pressed, the test signals the Debug app through `TEXTMOUTH_UI_BOOK_ACTIONS`, a folder the simulator shares with the test.
The app posts `.continueToNextBook` without requesting playback and reports when the other book has loaded.
Look for `Q91` in `ios-ui.log` or the attachment named "Q91 Book Actions".
The test checks the chosen row at each press and identifies the book in Edit Text, Book Settings, Export and Protect with Password.
Search in Book and Sleep Timer must return to the chosen book when closed.
Search Library must open after the reader that supplied its menu has closed.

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
  - Feed Settings' order, audit, folders and each detail's static text role with the value spoken once;
  - Move to Library… from the episode row and from Book Actions, checking In Library and that the reader stays open,
  - a downloaded episode's Book Settings, opened from the reader, without Edit Details…;
  - the three commands that end Settings' Feeds section, with Export OPML…'s alert while there is nothing to export.
  - Feed Settings' audit accepts only the bar's title and Done, and its order is read by drags of a quarter of the screen, which carry no momentum.
  - No test opens the system's file picker or exporter, which belong to another process.
  - The app answers `https://feeds.textmouth.test/atlas.xml` and serves every episode as the silent file the launch names in `TEXTMOUTH_UI_FEED_EPISODE`, so no test reaches the network.
  - The test that types and plays runs only where sound is allowed (see In the simulator, below).
- `ScreenOpeningUITests` adds the same server's `hours.html` through Add from URL and looks for Reload from Web on the Library row and in Book Actions (FU37).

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
- `openReaderSheet(_:titled:waitingFor:under:)` opens a reader sheet from its control, and looks for a control that isn't on the reader under the Book Actions menu (`under`), which it opens first: Sleep Timer, Book Settings, and Export this book are items of it (FR51).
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

## Type-checks and tests
<!-- id: type-checks-tests; keys: typecheck-tests, typecheck-ios, typecheck-mac, swiftc, SwiftPM, heavy-work lock; src: Makefile, Scripts/ios/typecheck.py, Scripts/agents/run_locked.py, Scripts/agents/heavy_lock.py, project.yml, TextMouthProductionTests/VoicePreviewTests.swift, TextMouthProductionTests/VoiceOptionTests.swift -->

- `make typecheck-ios` and `make typecheck-mac` build the app's sources alone, in a package of their own.
  They compile no test file.
- `make typecheck-tests` compiles the Mac's hosted tests too.
  It builds the app and `TextMouthProductionTests` (the folder of that name and the files of `TextMouthTests/Sources/Tests` that `project.yml` lists for it) with SwiftPM and `swift build --target TextMouthProductionTests`.
  It links each test bundle, so one that does not link fails the run, and runs nothing.
  `make typecheck-tests REF=<commit>` checks that commit from any worktree.
  It takes the heavy-work lock itself, so never wrap it in `run_locked.py`.
  A run takes about four minutes when most test files compile again, six from a cold start, and seconds when nothing changed, after the wait for the lock.
  The summary in `build/typecheck/results/` of the main checkout gives the file, line and message for each error.
- `TextMouthiOSUITests` can be type-checked on this Mac without the iOS runtime, because Xcode's iPhone Simulator SDK and its XCTest are enough (`xcrun --sdk iphonesimulator --show-sdk-path`).
  It touches nothing and builds no app.
  Run it under the heavy-work lock:
  - `python3 -I Scripts/agents/run_locked.py NAME xcrun swiftc -typecheck -sdk $P/SDKs/iPhoneSimulator.sdk -target arm64-apple-ios26.0-simulator -F $P/Library/Frameworks -I $P/usr/lib -swift-version 5 TextMouthiOSUITests/*.swift`, with
  - `P=/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer`.

  It would have found the unterminated string of run 42947183810 in seconds.
  `make typecheck-ios` does not cover these files, nor `TextMouthiOSTests`: it builds the app's sources alone.
- `make typecheck-ios-tests` compiles `TextMouthiOSTests` for iOS, with the Mac test files it shares (see [Mac tests the iPhone shares](testing-iphone-shared.md)), and the interface bundle `TextMouthiOSUITests`, so the `swiftc` step above is not needed when it runs.
- A clean `make typecheck-mac` or `make typecheck-ios` says nothing about tests.
  Agents use [the quick check](testing-github-list.md#an-agents-parts) on every platform that builds the changed tests.

The Mac test files the iPhone's unit bundle shares, their fences, the census, and the planner are in [Mac tests the iPhone shares](testing-iphone-shared.md).
