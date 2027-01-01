# Mac tests the iPhone shares
<!-- id: mac-tests-iphone-shares; keys: shared test files, fence, os(macOS), RunLoopWaiting, unit bundle; src: project.yml, Scripts/agents/tests/test_run_ios_ui_tests.py, TextMouthProductionTests/RunLoopWaiting.swift, TextMouthProductionTests/ToneMeasurement.swift, TextMouthProductionTests/ToneWriting.swift, TextMouthProductionTests/AudioPitchTapReading.swift, TextMouthProductionTests/AudioTestFixtures.swift, TextMouthProductionTests/BrailleFileCodeTests.swift, TextMouthProductionTests/SoftHyphenEffectTests.swift, TextMouthProductionTests/LeadingArticlesSortTests.swift, TextMouthProductionTests/TextEncodingCatalogTests.swift, TextMouthProductionTests/EPUBStructureFailureTests.swift, TextMouthProductionTests/FolderDuplicateRepairTests.swift, TextMouthProductionTests/PhoneLaunchRequestTests.swift, TextMouthProductionTests/LanguagePackTests.swift, TextMouthProductionTests/SpeechRenderCompletenessTests.swift, TextMouthProductionTests/RealSpeechTestSupport.swift -->

Part of [TextMouth's documentation](../../README.md).
The iPhone app's own tests are in [Testing the iPhone app](testing-iphone.md).

A Mac test file the iPhone can run is listed by path in the `sources` of `TextMouthiOSTests` in `project.yml`, so one file serves both bundles and the Mac suite compiles and runs the same classes.
Its helpers are listed beside it (`DOCXTestPackages`, `CollectionTestSupport`, `ImportDecisionTestSupport`, `LibraryIndexTestSupport`, `ImportRefusalTestSupport`, `DamagedFileTestSupport`, `RunLoopWaiting.swift`, `ToneMeasurement.swift`, `ToneWriting.swift`, and `AudioPitchTapReading.swift`).
`RunLoopWaiting.swift` (`spinMainRunLoop(for:)`, `eventually(within:_:)`), `ToneMeasurement.swift` (`zeroCrossings`, `toneFrequency`, `peak`, `[checked:]`), and `ToneWriting.swift` (tones as WAVE files) are split out of `AudioTestFixtures`, which imports AVFoundation and so cannot be shared.
A test that makes sound is never shared: the check in `test_run_ios_ui_tests.py` fails on one, and has a break test with a shared file that plays; [Speech render completeness tests](testing-goldens.md#speech-render-completeness-tests), which only write speech, are shared.

- **A fence** is `#if os(macOS)` around a test the iPhone really differs on, so the Mac still runs it.
  Eight tests are fenced, in `LeadingArticlesSortTests`, `TextEncodingCatalogTests`, `EPUBStructureFailureTests`, `FolderDuplicateRepairTests`, and `PhoneLaunchRequestTests`.
  Each difference and its reason is under Where the iPhone differs in [The two apps and the platform folders](../architecture/platforms.md).
  `BundledLicenseTests` is left Mac-only.
- **The export classes** (FR31): the Mac's writer and walker tests are shared, so the iPhone shows its writers make the Mac's files:
  - `HTMLExportWriterTests`, `MarkdownExportWriterTests`, `RTFExportWriterTests`, and `EPUBExportWriterTests` with its navigation and round-trip classes;
  - `ExportDocumentWalker*Tests`, `ExportDeepChapterWalkerTests`, `BrailleExportWriterTests`, `BrailleExportSignsTests` (the American and British cells that are mended, B169), and `BookExportDeliveryTests`, which runs the iPhone's coordinated copy on both;
  - their helpers, `MarkdownMarkerSupport`, `WordsInOrderSupport`, `EPUBRoundTripSupport`, `DeepMarkdown`, and `StackProbe`;
  - `PhoneExportFolderTests`, `PhoneExportMemoryCheckTests`, `PhoneExportOfferTests`, `PhoneExportQuestionTests`, and `PhoneExportSpeechTests` (the spoken audio rows, the bar, the card, the task's mirror, Share…) are shared too;
  - the speech export's own suites and the session's tests (`SpeechExportDialogTests`) are Mac-only: their fakes make audio buffers, and the iPhone's unit bundle takes a file that names `AVAudio` or `AVSpeech` only when an allowance names it (above);
  - the Mac-only parts of a shared class are fenced with `#if os(macOS)` (the braille tests' Mac-table halves).
  - Not shared, because they build a library with `makeIntegrationWorld`: `PhoneExportModelTests`, `BookExportServiceTests`, `BookExportConversionTests`, `BookExportConvertToTests`, and `BookExportNestingTests`.
  - The iPhone's own: `PhoneExportSheetTests` (the real sheet hosted over a book, no export run), `PhoneBrailleExportOptionsTests`, and `PhoneExportPeakMemoryTests`.
- **The peak-memory test** exports a large fixture through each writer and logs a `PHONE_EXPORT_PEAK writer=… fixture=… text=… peak=… factor=… figure=…` line for each, and one `writer=engine fixed=…` line for the braille engine's tables.
  It runs only on GitHub's runner and fails past twice a writer's figure (see The memory check in [Exports on the iPhone](../architecture/state/exports-iphone.md)); read the lines in the run's log before raising a figure.
- **`ExportUITests`** (on GitHub): the sheet's order and audit, with the spoken audio rows read and audited; the Library row's Export…; Convert to, an export, and Share…; and the largest text size, with the braille choices opened while the Braille code row is scrolled away.
  Two tests convert an audiobook's audio: to the format chosen, and its two tracks apart with joining off.
  The system's folder picker can't be driven, so a test that writes launches with `TEXTMOUTH_EXPORT_TO`, an absolute path the sheet uses as its folder.
  The variable is read in Debug builds alone (`#if DEBUG`), as `TEXTMOUTH_UI_TEST` is.
- **The FFmpeg classes** (the helper's protocol and hostile-file ones too), `InProcessEngineTests`, and `RunningClockTests` are shared, so each shows that the iPhone makes the Mac's streams, books, and sentences.
- **The interface text:** `InterfaceTextShippedPackTests` is shared, so GitHub checks that the iPhone app's pack gives the catalog's text and that the app ships no table of Apple's ([what the apps ship](localization.md#what-the-apps-ship)).
- **Search Library:** `LibrarySearchModelTests` and `PhoneLibrarySearchTests` are shared, with the engine's, the prefilter's, the specials', and the text store's classes, so GitHub shows that the iPhone's screen lists what the Mac's window lists.
  `PhoneLibrarySearchMemoryTests` is the iPhone's own: it measures a search of 150 generated books on GitHub's simulator and logs `PHONE_LIBRARY_SEARCH_PEAK` lines.
  In train 1212-2111, preparing peaked at 14.4 and 19.8 MB against the test's 416 MB bound, and prepared searches at 16 to 64 KB against its 16 MB bound.
  `LibrarySearchJumpTests` and `LibrarySearchPreparerTests` stay on the Mac: they stand on `IntegrationWorld` and the Mac's run-loop helpers.
- **The own readers:** `OwnAudioImportTests` and `OwnAudioSampleSupport` are shared, and name no audio framework, which the iPhone bundle forbids.
  The reads that need one (`AVAudioFile`, afinfo) are in `OwnAudioConvertedFileSupport.swift`, Mac-only, so the iPhone checks a converted file's length with `AudioMediaProbe`, within 1 ms of its frames over its rate; the Mac also checks its codec, depth, and samples.
  `OwnAudioMemoryWatchTests` script the floor.
  `FFmpegInAppTests` is the iPhone's own (see [FFmpeg in the iPhone app](testing-formats.md#ffmpeg-in-the-iphone-app)).

## Book Settings' re-read rows
<!-- id: book-info-reread-tests-iphone; keys: BookInfoRereadModelTests, PhoneBookRereadTests, BrailleSampleInAnotherCode, Text Encoding, Braille Code, FR33, FR89; src: TextMouthProductionTests/BookInfoRereadModelTests.swift, TextMouthiOSTests/PhoneBookRereadTests.swift, TextMouthProductionTests/BrailleSampleInAnotherCode.swift, TextMouthiOSUITests/ScreenOrderUITests.swift, project.yml -->

- `BookInfoRereadModelTests` (shared, in the `braille` and `phone` areas) drives the model both sheets share:
  - which books have which rows;
  - each row's choice asked about, cancelled, refused, and read again, with the reading position and a bookmark kept at their words;
  - the iPhone's lists of choices;
  - a Mac's own table where there is none (`hasMacTables: false`, so the Mac's host tests it too);
  - a choice from another device (`syncApplySharedValue`);
  - the hold while a book is read again;
  - the wait after a row's list closes, which is the app's own (`PhoneBookRereadChoices.waitAfterListCloses`);
  - and a re-read stopped half-way (`RereadJournal.stopForTesting`, which stands for iOS ending the app): stopped before its record, the next launch's `settleStoppedRereads` puts the text and its index back, bytes and dates, with the places where they stood; stopped after it, the new reading stays.
  It makes its own packages and sets `RereadSettle.afterConfirmation` to nothing.
- `BrailleSampleInAnotherCode.swift` holds `copyOfBrailleSample(_:writtenIn:)`, moved out of `BrailleFileCodeImportTests` so both bundles write a sample in another code one way.
- `PhoneBookRereadTests` (3 tests, the iPhone's own): the row lists only the pack's tables; a Mac's value the pack has selects the pack's row; a Mac's own table is named, refused by the reader, and replaced by a chosen table.
- `BookInfoRereadUITests` has two tests of the rows, since with them `ScreenOrderUITests` took its job past the runner's time limit: a text file sent to the app is read again as Windows-1252 through the row, its list, and the alert, and a BRF's two rows and lists are read.
  A third turns "Say column names before cells" on and off in Settings, and a table's row follows in the reader (FR25).
  None runs the accessibility audit.

## The eBraille classes the iPhone shares
<!-- id: ebraille-classes-iphone-shares; keys: FU40, eBraille, .ebrl, Mac-only braille table, PhoneImportRefusal, braille unit tests; src: project.yml, TextMouthProductionTests/EBrailleImportTests.swift, TextMouthProductionTests/EBraillePackageTests.swift, TextMouthProductionTests/EBrailleReaderTests.swift, TextMouthProductionTests/EBrailleTableChoiceTests.swift, TextMouthProductionTests/EBrailleFixtures.swift, TextMouthProductionTests/DAISYPackageFixtures.swift, TextMouthProductionTests/PublicationFolderFixtures.swift, TextMouthiOSTests/EBrailleMacTableRefusalTests.swift, TextMouth/Phone/Parsers/PhoneImportRefusal.swift -->

- `EBrailleImportTests`, `EBraillePackageTests`, `EBrailleReaderTests`, and `EBrailleTableChoiceTests` are shared, so GitHub shows that the iPhone reads an eBraille book as the Mac does.
  Their helpers are listed beside them in `project.yml`: `EBrailleFixtures`, `DAISYPackageFixtures`, and `PublicationFolderFixtures`.
  None of the four is fenced.
  Each test makes its book from invented words and braille the app's own forward translation wrote.
- `EBrailleMacTableRefusalTests` (4 tests) is the iPhone's own, since `PhoneImportRefusal.refuseMacBrailleTable(_:)` exists only on iOS.
  - A book that names no braille system is read with the Braille setting's table.
    When that is a table only the Mac ships, the import is refused in the iPhone's words, which name the book and the table's file and say to add it on a Mac, and nothing is left in the library.
    The Mac's own sentences about "this Mac" must not appear.
  - A book that names its own braille system is read with that table, whatever the setting.
  - A book read again (`BrailleBookReader.markdown`, `EBrailleReader.parse`) with a Mac-only table is refused the same way, with or without a recorded liblouis version; the sentence with no file name begins "This file".
  - A Mac table whose file name the iPhone's pack has is read as the pack's table, and gives the same text as that table by its own name.
- The refusal itself and the iPhone's pack are described under [The eBraille reader](../architecture/state/imports-ebraille.md#the-ebraille-reader).

## The folder classes the iPhone shares
<!-- id: folder-classes-iphone-shares; keys: Import Folder, unpacked book, PublicationFolderFixtures, scratch copy, makeLibraryForImports; src: project.yml, TextMouthProductionTests/PublicationFolderTests.swift, TextMouthProductionTests/PublicationFolderImportTests.swift, TextMouthProductionTests/PublicationFolderFixtures.swift, TextMouthProductionTests/PhoneImportCopyTests.swift, TextMouthProductionTests/DAISYPackageImportTests.swift, TextMouthProductionTests/ImportDecisionTestSupport.swift -->

- `PublicationFolderTests` and `PublicationFolderImportTests` are shared whole, with no fence: they check that the iPhone recognizes and imports an unpacked book as the Mac does.
- `PhoneImportCopyTests` covers the iPhone's way in on both hosts, up to the copy of the chosen folder.
  `testAChosenFolderIsImportedFromItsCopyAlone`, on iOS alone, removes the folder after the copying and imports the copy.
- `DAISYPackageImportTests` is on the Mac alone: it tests the Mac's open panel and menu item, and makes its sound files with `AudioTestFixtures`, which names AVFoundation.
  Its tests of books without sound need neither, and aren't shared.

## Type-checking and planning shared files
<!-- id: shared-tests-type-checks-planner; keys: census, typecheck-ios-tests, typecheck-tests-census, planner, SECONDS_PER_TEST; src: Makefile, Scripts/ios/typecheck.py, Scripts/agents/ios_ui_tests.py -->

- **The type-checks:** `make typecheck-ios-tests` compiles the unit bundle and its shared files for iOS, and takes the lock itself.
  A change to a shared test file needs [a compile on both platforms](testing-github-list.md#an-agents-parts).
  `make typecheck-tests-census` is the slow count of which Mac tests compile for the iPhone, written to `census.md` under `build/typecheck/results/`.
  At its last run, 190 of 816 test classes compiled and named no sound, 552 could with work, and 74 had 5 or more errors of their own.
  The main reasons are a file that does not compile (mostly Mac view and window helpers), AppKit, sound, and a Mac-only type (`NSWindow`, `Process`).
- **On GitHub,** a request naming the phone area runs both iPhone bundles.
  A class only the iPhone has can be named alone; a shared class stays in the request's `classes` for the Mac and is added to the iPhone's, so it runs on both.
- **The planner** counts a unit test as 0.05 seconds (`SECONDS_PER_TEST` in `Scripts/agents/ios_ui_tests.py`) and an interface test as 25, from a run in which about 1,979 unit tests took 71 seconds, so a shared class is dealt out by its size and not as one second.

## Tests of New from Text…
<!-- id: iphone-new-from-text-tests; keys: FR85, PhoneNewFromTextTests, PhoneNewFromTextImportTests, NewFromTextUITests, New Book from Text; src: TextMouthProductionTests/PhoneNewFromTextTests.swift, TextMouthProductionTests/PhoneNewFromTextImportTests.swift, TextMouthiOSUITests/NewFromTextUITests.swift, TextMouthiOSUITests/TextDraftUITests.swift, TextMouthiOSUITests/ProtectedImportUITests.swift -->

The two hosts share the model and import tests.
- `PhoneNewFromTextTests` (the Mac's host and `TextMouthiOSTests`): the screen's default Title and Author, the refusals in the Mac's words, a paste, the screen opening once, Cancel, Add to Library, and New from Text… third in the Add to Library sheet's list.
  Tests also check the Reading List's answer, which the screen keeps and every way the sheet adds a book carries, and which texts New from Text offers again after Not Now.
- `PhoneNewFromTextImportTests` (both hosts, including a refused index and draft retention through duplicate confirmation): the book made from the screen:
  - has the typed title, author, and text, and is the same book the Mac's path makes;
  - takes the Mac's names for a blank title and an untouched author; and
  - brings the Mac's duplicate question for text the library holds.
- `NewFromTextUITests` (`TextMouthiOSUITests`): the screen's fields in the Mac's order with the audit, and typed text becoming a book in the Library.
  A swipe down must keep typed text, and Cancel asks before it goes.
- `TextDraftUITests` covers Continue, Not Now and the offer New from Text makes after it, waiting for index recovery and hearing the question.
- `ProtectedImportTests` (the Mac's host) covers the order of password questions, and of a Library window's sheets, and `ProtectedImportUITests` covers Import Locked, password masking, wrong answers and VoiceOver staying inside the question.
  It also reaches every control at the largest text with the keyboard up, and hears where VoiceOver lands in a locked book's question and after a refused password.
- `ScreenOrderUITests` checks the row's place in the Add to Library sheet, and its audit accepts the findings the row and its summary share with the other rows.

## Recovery on each test host
<!-- id: shared-book-recovery-tests; keys: Recently Deleted, Put Back; src: TextMouthProductionTests/PhoneLibraryEditTests.swift, TextMouthProductionTests/PhoneBookTextEditingTests.swift, TextMouthiOSUITests/ProtectedImportUITests.swift, TextMouthiOSUITests/TextDraftUITests.swift -->

`PhoneLibraryEditTests` interrupts package moves, changes folder ownership and exercises recovery with missing and cloud-only files.
On the Mac host, `PhoneBookTextEditingTests` checks that Put Back preserves current text, respects an audio edit and rejects transcript chapter changes.

## Tests of the Text screen
<!-- id: iphone-text-screen-tests; keys: DR32, PhoneTextRulesUITests, PhoneTextRulesVoiceOverUITests, text rules, Reset to Defaults; src: TextMouthiOSUITests/PhoneTextRulesUITests.swift, TextMouthiOSUITests/PhoneTextRulesVoiceOverUITests.swift -->

- `PhoneTextRulesUITests` (`TextMouthiOSUITests`): the screen's audit and the Mac's order, a rule's editor left by Cancel unchanged, and Reset to Defaults' question and its Cancel.
  A rule is turned off from its menu with the counts following, another is added by typing, and a pattern keeps the quotes and hyphens typed.
- `PhoneTextRulesVoiceOverUITests` (1 test) turns VoiceOver on, so it follows the probe's rules (see [What works on a runner](testing-voiceover.md#what-works-on-a-runner)): after Reset to Defaults, VoiceOver is back on its button and the new count is heard.

## Tests of recording and the audio editor
<!-- id: iphone-recording-editor-tests; keys: FR53, R1, E1, scrollToTheRun, writeSilentWAV, stand-in microphone, RecordingUITests, AudioEditorUITests; src: TextMouthProductionTests/AudioEngineRecordingBackendTests.swift, TextMouthProductionTests/RecordingSystemPauseTests.swift, TextMouthProductionTests/RecordingMarkerFileTests.swift, TextMouthProductionTests/RecordingMarkerTests.swift, TextMouthProductionTests/RecordingServiceTests.swift, TextMouthProductionTests/RecordingWindowTests.swift, TextMouthProductionTests/PhoneRecordingEventPolicyTests.swift, TextMouthProductionTests/PhoneAudioEditorTests.swift, TextMouthProductionTests/PhoneAudioEditorHubTests.swift, TextMouthiOSTests/PhoneRecordingTests.swift, TextMouthiOSUITests/RecordingUITests.swift, TextMouthiOSUITests/AudioEditorUITests.swift, TextMouthiOSUITests/TextMouthUITestCase.swift -->

Recording and editing audio on the iPhone (FR53, see [Recording and the audio editor on the iPhone](../architecture/platforms-phone-recording-editing.md)):
- What a take does is tested on the Mac's host with stand-ins for the microphone, which deliver buffers the test made.
  `AudioEngineRecordingBackendTests` covers the backend and its writer and the free-space floor, `RecordingSystemPauseTests` calls, a lost microphone, and a media-services reset, and `RecordingMarkerTests` markers and chapters.
  `RecordingServiceTests` interrupts punch-ins during startup, and `RecordingWindowTests` changes the microphone list before capture reports a loss.
  `PhoneRecordingEventPolicyTests`, `PhoneRecordingInputsTests`, and `PhoneRecordingSourceTests` cover the policy, the Microphone list, and the source.
- `PhoneAudioEditorTests` (the step, VoiceOver's words, the rotors, the buttons) and `PhoneAudioEditorHubTests` (opening, the questions, closing, punch-ins the system interrupts) are the editor's, on the same host.
- Both bundles run `RecordingMarkerFileTests` on temporary files, checking appends, interrupted writes, older recordings and repairs before recovery.
- `PhoneRecordingTests` (`TextMouthiOSTests`) tests what only the iPhone compiles of the screen's opening and closing, counting the audio session's holds in place of touching it.
- `RecordingUITests` reads the New Recording screen's order, labels, values, and audit, and `AudioEditorUITests` the editor's order, a cut, the question about unsaved edits, Go to Time, a marker's renaming cancelled, and an export into a folder the launch names.
  Neither presses Record, Pause, Resume, Stop, Add Marker, or Punch In, so no microphone opens and iOS's permission question never appears; the editor's tests that move the cursor play half a second and run only where sound is allowed (`requireSound`).
  `writeSilentWAV(named:seconds:)` makes the audiobook they edit, and removes it as the test ends.

### Scrolling to a run of rows
<!-- id: scroll-to-the-run; keys: scrollToTheRun, swipeThroughTheList, repeatUntil, lazy list, momentum, waitUntilStill, elementsInOrder, isHittable; src: TextMouthiOSUITests/LanguagePickerUITests.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift, TextMouthiOSUITests/TextMouthUITestCase.swift, TextMouthiOSUITests/BrailleSettingsUITests.swift, TextMouthiOSUITests/SyncSettingsUITests.swift, TextMouthiOSUITests/LargeTextUITests.swift -->

`LanguagePickerUITests` starts Settings at Interface Language in an opted-in Debug sandbox.
It reads each language change in one accessibility snapshot and checks Arabic direction at Back and Times.
The five seconds for a switch start at the choice tap, after any scrolling, and cover the sheet closing and the new title, row and value appearing together.
The test prints the elapsed time even when its first look finds the new words.
`scrollToTheRun(from:through:in:)` scrolls a list until the rows from `first` through `last` are on the screen together, so that one snapshot (`elementsInOrder`) holds each row between them.
A list makes its rows lazily, and one swipe that stops as soon as `first` can be touched can leave the rows under it unmade, since where a swipe's momentum ends moves with anything above that changes height.
- It swipes up (`swipeThroughTheList`) until `first` exists and is hittable or the list ends, then drags a quarter of the screen at a time, at most ten times, from 70% of the height to 45% with a short press before it, so the list isn't flung on, until `last` can be touched too.
- It waits for the screen to be still (`waitUntilStill`) before it goes from swipes to drags, and after each drag, and fails with the screen's tree when the run never shows whole, naming the two elements by their queries.
- Use it before reading an order across rows in a long list (`BrailleSettingsUITests`, `SyncSettingsUITests`); a bare swipe up there can miss the rows between.

To reach one row, `swipeThroughTheList(of:towardTheEnd:until:)` swipes until its condition holds or a swipe moves nothing (the list's end), at most twenty times; it returns the count.
Both count only once the screen is still (`waitUntilStill`: no labeled element's label or frame changed), so a list still settling never ends it early.
Between two swipes it looks once, since XCUITest waits for each swipe's momentum to end.
`scrollThroughTheList(of:)` goes to the list's end so, and back up with a tap on the clock.
Never swipe a fixed number of times to a row: the rows above it, the text size, and where momentum ends all move it, so the sleep timer switch's row at the largest text (`LargeTextUITests`) takes 10 swipes in some runs and 11 in others.

XCUITest counts a row of `PhoneSliderRow` or `PhoneStepperRow` among the other elements, so ask for `app.otherElements[name]`.
`app.sliders[name]` finds nothing, shown or not, since the slider inside has no name; a `HintedSlider` is a slider to it.
It also lists the words drawn inside such a row, where VoiceOver never stops, so only a VoiceOver test can count a row's stops.

Every other search that swipes or taps until an element shows uses `repeatUntil(_:atMost:step:)` of `TextMouthUITestCase`, or `repeatUntilOrStopped` when its step can give up, as when the sheet it swipes is gone.
Each asks its condition before each step and once after the last, never again once it holds, and returns whether it held.
Never write `for _ in 0..<n where !found { swipe }`: it skips its body once `found` holds but still asks on every turn left, and each ask queries the app (0.2 to 1.5 seconds on GitHub's simulator).
Gate B1b's Arabic language test spent about 100 seconds on such asks and ran past its 5 minutes (Q64); `make lint-tests` flags the loop.
