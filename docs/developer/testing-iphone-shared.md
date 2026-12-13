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
  `BundledLicenseTests` and `UncheckedConcurrencyPolicyTests` (it scans the repository) are left Mac-only.
- **The export classes** (FR31): the Mac's writer and walker tests are shared, so the iPhone shows its writers make the Mac's files:
  - `HTMLExportWriterTests`, `MarkdownExportWriterTests`, `RTFExportWriterTests`, and `EPUBExportWriterTests` with its navigation and round-trip classes;
  - `ExportDocumentWalker*Tests`, `ExportDeepChapterWalkerTests`, `BrailleExportWriterTests`, and `BookExportDeliveryTests`, which runs the iPhone's coordinated copy on both;
  - their helpers, `MarkdownMarkerSupport`, `WordsInOrderSupport`, `EPUBRoundTripSupport`, `DeepMarkdown`, and `StackProbe`;
  - `PhoneExportFolderTests`, `PhoneExportMemoryCheckTests`, `PhoneExportOfferTests`, `PhoneExportQuestionTests`, and `PhoneExportSpeechTests` (the spoken audio rows, the bar, the card, the task's mirror, Share…) are shared too;
  - the speech export's own suites and the session's tests (`SpeechExportDialogTests`) are Mac-only: their fakes make audio buffers, and the iPhone's unit bundle takes a file that names `AVAudio` or `AVSpeech` only when an allowance names it (above);
  - the Mac-only parts of a shared class are fenced with `#if os(macOS)` (the RTF tests' textutil reads, the braille tests' Mac-table halves).
  - Not shared, because they build a library with `makeIntegrationWorld`: `PhoneExportModelTests`, `BookExportServiceTests`, `BookExportConversionTests`, `BookExportConvertToTests`, and `BookExportNestingTests`.
  - The iPhone's own: `PhoneExportSheetTests` (the real sheet hosted over a book, no export run), `PhoneBrailleExportOptionsTests`, and `PhoneExportPeakMemoryTests`.
- **The peak-memory test** exports a large fixture through each writer and logs a `PHONE_EXPORT_PEAK writer=… fixture=… text=… peak=… factor=… figure=…` line for each, and one `writer=engine fixed=…` line for the braille engine's tables.
  It runs only on GitHub's runner and fails past twice a writer's figure (see The memory check in [Exports on the iPhone](../architecture/state/exports-iphone.md)); read the lines in the run's log before raising a figure.
- **`ExportUITests`** (4 tests, on GitHub): the sheet's order and audit, with the spoken audio rows read and audited; the Library row's Export…; Convert to, an export, and Share…; and the largest text size, with the braille choices opened while the Braille code row is scrolled away.
  The system's folder picker can't be driven, so the one test that writes launches with `TEXTMOUTH_EXPORT_TO`, an absolute path the sheet uses as its folder.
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

## Book Information's re-read rows
<!-- id: book-info-reread-tests-iphone; keys: BookInfoRereadModelTests, PhoneBookRereadTests, BrailleSampleInAnotherCode, Text Encoding, Braille Code, FR33, FR89; src: TextMouthProductionTests/BookInfoRereadModelTests.swift, TextMouthiOSTests/PhoneBookRereadTests.swift, TextMouthProductionTests/BrailleSampleInAnotherCode.swift, TextMouthiOSUITests/ScreenOrderUITests.swift, project.yml -->

- `BookInfoRereadModelTests` (21 tests, shared, in the `braille` and `phone` areas) drives the model both sheets share:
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
- `BookInfoRereadUITests` has two tests of the rows, each about two minutes (in `ScreenOrderUITests` they pushed its job past the runner's time limit): a text file sent to the app is read again as Windows-1252 through the row, its list, and the alert, and a BRF's two rows and lists are read.
  Neither runs the accessibility audit.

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

## Type-checking and planning shared files
<!-- id: shared-tests-type-checks-planner; keys: census, typecheck-ios-tests, typecheck-tests-census, planner, SECONDS_PER_TEST; src: Makefile, Scripts/ios/typecheck.py, Scripts/agents/ios_ui_tests.py -->

- **The type-checks:** `make typecheck-ios-tests` compiles the unit bundle and its shared files for iOS, and takes the lock itself.
  Run it with `make typecheck-tests` before a train request that changes a shared test file.
  `make typecheck-tests-census` is the slow count of which Mac tests compile for the iPhone, written to `census.md` under `build/typecheck/results/`.
  At its last run, 190 of 816 test classes compiled and named no sound, 552 could with work, and 74 had 5 or more errors of their own.
  The main reasons are a file that does not compile (mostly Mac view and window helpers), AppKit, sound, and a Mac-only type (`NSWindow`, `Process`).
- **On GitHub,** a request naming the phone area runs both iPhone bundles.
  A class only the iPhone has can be named alone; a shared class stays in the request's `classes` for the Mac and is added to the iPhone's, so it runs on both.
- **The planner** counts a unit test as 0.05 seconds (`SECONDS_PER_TEST` in `Scripts/agents/ios_ui_tests.py`) and an interface test as 25, from a run in which about 1,979 unit tests took 71 seconds, so a shared class is dealt out by its size and not as one second.
