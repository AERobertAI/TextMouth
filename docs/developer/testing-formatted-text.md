# Tests of the formatted Book content
<!-- id: formatted-text-tests; keys: formatted area, FORMATTED_MEASURE, FORMATTED_AX, FORMATTED_UI, web view tests, FU42, ReaderUITests; src: Scripts/test/areas.conf, TextMouthProductionTests/FormattedTextHostSupport.swift, TextMouthProductionTests/FormattedTextTestSupport.swift, TextMouthProductionTests/FormattedTextMeasurementTests.swift, TextMouthProductionTests/FormattedTextAccessibilityTreeTests.swift, TextMouthProductionTests/FormattedTextCommandsTests.swift, TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift, TextMouthiOSUITests/ReaderUITests.swift, Scripts/agents/runner-skips.conf; status: incomplete; issues: FU42 -->

Part of [TextMouth's documentation](../../README.md).
The formatted Book content (FR78) is described in [The formatted Book content](../architecture/formatted-text.md); the general rules for tests are in [Testing](testing.md).

- The area `formatted` holds these classes:
  - `FormattedChapterWriterTests`, the writer's map on every book of `TestData/`;
  - `FormattedMarkdownWriterTests`, the book's structure (see below);
  - `FormattedTextLockdownTests`, `FormattedTextFollowTests`, `FormattedTextScriptTests`, and `FormattedTextFollowingTests`;
  - `BookContentModeTests`, `ReaderBookContentTests`, and `FormattedTextCommandsTests`;
  - `FormattedTextMeasurementTests` and `FormattedTextAccessibilityTreeTests`;
  - `FormattedTextLinkTests` and `FeedShowNotesFormattedTests`, phase 4's (see below); the second is in the area `feeds` too.
- The iPhone's half runs in the area `phone`, in `PhoneReaderControlsTests`, `PhoneReaderModelTests`, `PhoneFocusRequestsTests`, and `PhoneAudioEditorTests` (Go to Spoken Passage in Book Actions), and in the interface test `ReaderUITests`.
- `FormattedTextFixtures` (`FormattedTextTestSupport.swift`) is what these tests share: a chapter built piece by piece so every offset is known, and the English labels.
  `blockTexts(in:)` reads each block's text back from the markup without a web view, passing over the tags inside a block.
  `assertInvariant` holds that each block's text is the reading text at its offsets, and that nothing a person would see or hear lies outside the blocks.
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
- `FormattedTextVoiceOverUITests` turns VoiceOver on, so no train or suite runs it: [VoiceOver tests on GitHub](testing-voiceover.md#the-formatted-text-tests) says how it is run by hand.
- `FORMATTED_FOCUS` on the iPhone is logged by no test: the hand test reads it.
- The log lines the app writes (`FORMATTED_RULES_FAILED` and the rest) are in [Logs](../architecture/state/logs.md#log-tags-the-formatted-book-content).

## Tests of the following settings, parts, and B57
<!-- id: formatted-text-tests-following; keys: FormattedTextFollowingTests, FormattedTextFollowTests, pendingFocusStands, B57, parts, ReaderBookContentTests, PhoneSessionTests; src: TextMouthProductionTests/FormattedTextFollowingTests.swift, TextMouthProductionTests/FormattedTextFollowTests.swift, TextMouthProductionTests/FormattedTextScriptTests.swift, TextMouthProductionTests/FormattedTextCommandsTests.swift, TextMouthProductionTests/BookContentModeTests.swift, TextMouthProductionTests/ReaderBookContentTests.swift, TextMouthProductionTests/PhoneSettingsDefaultsTests.swift, TextMouthProductionTests/PhoneSessionTests.swift -->

The classes of the area `formatted` that phase 2 added or grew:

- `FormattedTextFollowTests` holds the pure rules: the parts that tile a chapter (a paragraph longer than a part is cut between words, and a chapter one character over the limit gets a short last part), the held part, `pendingFocusStands`, and the iPhone's VoiceOver presence.
- `FormattedTextFollowingTests` drives the coordinator in a hosted web view with made-up places and choices, for phase 2.
  "VoiceOver" there is the page's own focus, which the tests' host reports as `focusIsInView`, and no test turns VoiceOver on.
  The last test holds a load open with a gate on purpose, so a timeout in it is a real failure.
  They cover:
  - Highlight each word off paints the sentence alone;
  - VoiceOver moves with the speech only while it is in the text, and into the next chapter;
  - Play from VoiceOver's place plays from its paragraph;
  - Next part and Previous part show the neighboring text, and Return presses the part button with focus;
  - a part is held like a scroll, and then the view goes back to the speech;
  - a part's focus is dropped when the person moved elsewhere (B57).
- `FormattedTextScriptTests` and `FormattedTextCommandsTests` hold B57: a focus that waits is dropped when focus moved elsewhere, given when nothing moved, and replaced by a newer request; the keyboard holder is named only outside the text.
- `BookContentModeTests` pins the settings: their defaults (on, off, off), which are published, what config.json carries (the first and last, not Move VoiceOver to the spoken paragraph), and the iPhone's carry of Follow in Braille's value.
  `PhoneSettingsDefaultsTests` pins that carry from the preference side.
- `FormattedChapterWriterTests` checks that a window has the part buttons its edges need and the map is as before.
- `ReaderBookContentTests.testPlayFromVoiceOversPlaceGoesThroughTheReader` runs on GitHub only, since it makes a real reader; it catches the play, so the reader never speaks.
  `PhoneSessionTests` checks that with no formatted text on screen the two-finger double tap plays or pauses as before.

## Tests of the paragraph marked as current
<!-- id: formatted-text-tests-current-mark; keys: B58, aria-current, marksSpokenBlock, restingChanged, currentBlocks, hostFormattedReader, run loop, B22; src: TextMouthProductionTests/FormattedTextFollowTests.swift, TextMouthProductionTests/FormattedTextScriptTests.swift, TextMouthProductionTests/FormattedTextHostSupport.swift, TextMouthProductionTests/ReaderBookContentTests.swift, TextMouthProductionTests/RunLoopWaiting.swift -->

The page marks the spoken paragraph only while the book rests ([Following the speech](../architecture/formatted-text.md#following-the-speech)), and five Mac tests hold that at each layer:

- `FormattedTextFollowTests.testTheSpokenParagraphIsMarkedOnlyWhileTheBookRests`: the rule, `marksSpokenBlock(isPaused:willPlayOn:)`.
  The file stays out of the iPhone's unit bundle, since it calls `playStart(`, which that bundle's no-sound check refuses; the iPhone runs the same rule, and its VoiceOver tests hear it ([the pause test](testing-voiceover.md#the-formatted-text-tests)).
- `FormattedTextScriptTests`, with a stand-in reader: no paragraph marked while the book plays, the one speech stopped in marked at a pause and kept through another refresh, and the mark gone at Play and moved with a place moved while paused.
  A book Where Am I? holds is left unmarked until `restingChanged()` finds it left paused.
- `ReaderBookContentTests`, with a real reader, on GitHub only (B53): Where Am I?'s flags set by hand reach the mark, and so do the reader's own pause and play, with speech marked as under way and as paused on the speech service, without its synthesizer, so nothing is heard.
- `currentBlocks(becoming:within:)` (`FormattedTextHostSupport.swift`) asks the page every 20 ms until the marked blocks are the ones wanted, for at most 10 seconds scaled for the machine.
- An async test never waits on the run loop: its body runs as a job of the main actor, where a run-loop wait never lets the main queue run, and the page's readiness comes through it.
  So `hostFormattedReader()` waits with `eventually(timeout:)`, which sleeps between looks ([the waits](testing.md#tests-in-spanish)).

## Tests of the book's structure
<!-- id: formatted-text-tests-structure; keys: FormattedMarkdownWriterTests, FormattedTextFixtures, assertInvariant, blockTexts, FR78 phase 3, FORMATTED_WALK_MISMATCH; src: TextMouthProductionTests/FormattedMarkdownWriterTests.swift, TextMouthProductionTests/FormattedTextTestSupport.swift, TextMouthProductionTests/FormattedChapterWriterTests.swift, TextMouthProductionTests/LogContentPolicyTests.swift, Scripts/test/areas.conf -->

`FormattedMarkdownWriterTests` (26 tests, in the areas `formatted` and `reader-text`) holds FR78's phase 3; see [the page](../architecture/formatted-text.md#the-books-structure).
Most of it checks markup as text, with no web view; the last tests load a page through the coordinator in a hosted web view, with made-up chapters, so no reader is made and nothing speaks.

- The observer changes nothing: every chapter of every text book in `TestData/` reads the same with the observer as without (text, headings, pages, pictures), its structure fits the reader's chapter whole and in a window, and the invariant holds.
  A made-up Markdown with every structure, markers among it, does the same.
  `FormattedTextFixtures.assertInvariant` came from `FormattedChapterWriterTests`, where six of its assertions moved unchanged.
- Each structure's markup is compared with exact strings:
  - nested lists, a numbered list that starts elsewhere or is cut by a window, an item with nothing to show, and a task list;
  - a table with header and empty cells, and a cell that spans two columns;
  - emphasis, code, and links inside a line, a code block, quotations, headings and pictures, raw HTML and markers, and page breaks at the top and inside a list.
  The strings were derived by reading cmark's source; the likeliest to be off are the two-column cell and the task list.
- Depth: a hundred quotations, one inside another, are written, and a chapter past the reader's limit is refused and has no structure.
- A structure that does not fit its chapter writes nothing.
- The read from content.md:
  - the structure is used only when its walk gives the reader's text (another text, or a chapter the file lacks, is a mismatch);
  - a missing file, a file with other text, and a cancelled read give none;
  - a book with a password, an audiobook, and a book without a package give no source.
- Through the coordinator: it holds no document until the structure is read, the page follows speech into a table's cell, a newer page cancels the read it replaces, and the replaced page's focus is not taken while the structure is read.
- `FORMATTED_WALK_MISMATCH` is pinned in `LogContentPolicyTests`.
- The VoiceOver test of the structure is the one in [VoiceOver tests on GitHub](testing-voiceover.md#the-formatted-text-tests), run by hand.

## Tests of web links and the feed notes
<!-- id: formatted-text-tests-links; keys: FormattedTextLinkTests, FeedShowNotesFormattedTests, FormattedTextHost, FEED_NOTES_KEYS, withHostedView awaiting, FR78 phase 4, FORMATTED_LINK_NOT_OPENED; src: TextMouthProductionTests/FormattedTextLinkTests.swift, TextMouthProductionTests/FeedShowNotesFormattedTests.swift, TextMouthProductionTests/FormattedTextHostSupport.swift, TextMouthProductionTests/FeedUICommandsTests.swift, TextMouthProductionTests/AccessibilityTestSupport.swift, TextMouthProductionTests/LogContentPolicyTests.swift, TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift, Scripts/test/areas.conf; status: incomplete; issues: FU46 -->

FR78's phase 4; see [Web links and a text of its own](../architecture/formatted-text-links.md).
Nothing here opens a browser or a mail app, and nothing speaks.

- `FormattedTextLinkTests` (18 tests) holds the rules and the page:
  - the policy: what is a web link and what the question names (a host in lowercase, never the name before an `@`, an addressee checked after its escapes are undone), and every other destination as text;
  - the writer: a link is an `a` around its own words inside its block, the map is as without it, emphasis stays inside, and an address that tries to close its attribute cannot;
  - the setting: on by default, kept under its key, and carried by config.json;
  - the coordinator: a press asks and opens only on Open, with the question off it opens at once and a double click opens once, and an address that is no web link is passed over;
  - in a hosted web view: a pressed link in the page asks and goes nowhere, a right click on a link shows no menu, and focus on a link makes Return the page's.
- The check added three:
  - `testAPressSoonAfterCancelAsksAgain`;
  - `testOpenOpensTheAskedLinkAfterTheQuestionEnded`, where Open opens the link the alert was shown for, though the question ended first;
  - `testALinkHasNoMenuOfItsOwn`, the script's cancelled `contextmenu`; on the iPhone only the style sheet's rule text can be read.
- `FormattedTextHost` hands the coordinator a recorder for `Links` (`opened`, and `asksBeforeOpeningLinks`), and has `showText`.
  Its `script(_:_:)` runs a function body in the script's world, in place of the copy each test file had.
  `WebLinkOpener.open` opens nothing in a test's process and logs `FORMATTED_LINK_NOT_OPENED`, pinned in `LogContentPolicyTests`.
- `FeedShowNotesFormattedTests` (9 tests) holds the notes:
  - read from their Markdown with its structure, or as plain text when the Markdown is empty;
  - no feed HTML in the page, and Show Description's and Feed Info's sources;
  - a page with no place and no highlight, and a pressed link that asks;
  - focus taken once on the first paragraph, or left where the person moved it.
- `FeedUICommandsTests` hosts the real sheets.
  A hosted description is written by the view's own `.task`, so its test awaits it with `withHostedView(_:size:awaiting:_:)`, which suspends between layouts (see [the hosted test sandbox](../architecture/state/hosted-test-sandbox.md#a-hosted-views-work-during-a-wait)).
- Return and Escape in Show Description…: a hosted window is never key, so the test presses both with the keyboard outside the text.
  From the text it only prints `FEED_NOTES_KEYS from_text taken=… closed=… holds_focus=…`, a line for a person to read in a train's result, and asserts nothing; that the keys close the sheet from the text is a hand check.
- Left out of every train, as before (FU42): `FormattedTextAccessibilityTreeTests` and `FormattedTextScriptTests.testAnAccessibilityPressOnAParagraphPlaysFromIt`.
- The iPhone's VoiceOver test of a link is in [VoiceOver tests on GitHub](testing-voiceover.md#the-formatted-text-tests); no test can show off a device that the iPhone's notes leave VoiceOver where the person moved it (FU46).
