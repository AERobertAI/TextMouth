# Tests of the formatted Book content
<!-- id: formatted-text-tests; keys: formatted area, FORMATTED_MEASURE, FORMATTED_AX, FORMATTED_UI, web view tests, FU42, ReaderUITests; src: Scripts/test/areas.conf, TextMouthProductionTests/FormattedTextHostSupport.swift, TextMouthProductionTests/FormattedTextMeasurementTests.swift, TextMouthProductionTests/FormattedTextAccessibilityTreeTests.swift, TextMouthProductionTests/FormattedTextCommandsTests.swift, TextMouthiOSUITests/ReaderUITests.swift, Scripts/agents/runner-skips.conf; status: incomplete; issues: FU42 -->

Part of [TextMouth's documentation](../../README.md).
The formatted Book content (FR78) is described in [The formatted Book content](../architecture/formatted-text.md); the general rules for tests are in [Testing](testing.md).

- The area `formatted` holds these classes:
  - `FormattedChapterWriterTests`, the writer's map on every book of `TestData/`;
  - `FormattedTextLockdownTests`, `FormattedTextFollowTests`, and `FormattedTextScriptTests`;
  - `BookContentModeTests`, `ReaderBookContentTests`, and `FormattedTextCommandsTests`;
  - `FormattedTextMeasurementTests` and `FormattedTextAccessibilityTreeTests`.
- The iPhone's half runs in the area `phone`, in `PhoneReaderControlsTests`, `PhoneReaderModelTests`, `PhoneFocusRequestsTests`, and `PhoneAudioEditorTests` (Go to Spoken Passage in Book Actions), and in the interface test `ReaderUITests`.
- The tests that load a page host a real web view in a window (`FormattedTextHostSupport.swift`), and fail rather than wait out their time when a page can't be shown.
- Some tests print lines that are not log lines, for reading in a train's result:
  - `FORMATTED_MEASURE`, a line for each of four page sizes (20,000 to 3,400,000 units): the write and load times, a highlight update's median, 95th percentile, and worst time, and the web process's memory.
    `FormattedTextMeasurementTests` runs on GitHub only, so no page of millions of characters loads on this Mac.
    It asserts that each size loads, that its map holds, and that the highlight updates change nothing else in the page, but no time, since a busy runner moves the numbers.
  - `FORMATTED_AX`, from the accessibility tree tests: how many elements and web areas the tree held, and after how many seconds.
  - `FORMATTED_UI texts=N firstLength=L`, from `ReaderUITests.testShowTextAsGoesThroughItsThreeWays`, which checks the web view's first words against the plain text and reaches Play with each of Show text as's three choices.
    Its teardown puts Plain text back, since the choice is kept between launches.
- The two tree tests skip unless the test host holds the Accessibility permission.
  The host xcodebuild starts holds it neither on this Mac nor on GitHub's runner, so they are left out there too (see [Tests left out](testing-github.md#tests-left-out)).
  The tree is tested on no machine until FU42 reads it in a Mac UI test.
- Control-Tab in both directions (`FormattedTextCommandsTests`) runs on GitHub only, since it posts a screen change to VoiceOver.
- `FORMATTED_FOCUS` on the iPhone is logged by no test: the hand test reads it.
- The log lines the app writes (`FORMATTED_RULES_FAILED` and the rest) are in [Logs](../architecture/state/logs.md#log-tags-the-formatted-book-content).
