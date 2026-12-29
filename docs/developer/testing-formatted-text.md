# Tests of the formatted Book content
<!-- id: formatted-text-tests; keys: formatted area, FORMATTED_MEASURE, FORMATTED_AX, FORMATTED_UI, web view tests, FU42, ReaderUITests; src: Scripts/test/areas.conf, TextMouthProductionTests/FormattedTextHostSupport.swift, TextMouthProductionTests/FormattedTextTestSupport.swift, TextMouthProductionTests/FormattedTextMeasurementTests.swift, TextMouthProductionTests/FormattedTextAccessibilityTreeTests.swift, TextMouthProductionTests/FormattedTextCommandsTests.swift, TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift, TextMouthiOSUITests/ReaderUITests.swift, Scripts/agents/runner-skips.conf -->

Part of [TextMouth's documentation](../../README.md).
The formatted Book content (FR78) is described in [The formatted Book content](../architecture/formatted-text.md); the general rules for tests are in [Testing](testing.md).

- The area `formatted` holds these classes:
  - `FormattedChapterWriterTests`, the writer's map on every book of `TestData/`;
  - `FormattedMarkdownWriterTests`, the book's structure (see below);
  - `FormattedTextLockdownTests`, `FormattedTextFollowTests`, `FormattedTextScriptTests`, and `FormattedTextFollowingTests`;
  - `BookContentModeTests`, `ReaderBookContentTests`, and `FormattedTextCommandsTests`;
  - `FormattedTextMeasurementTests` and `FormattedTextAccessibilityTreeTests`;
  - `FormattedTextLinkTests` and `FeedShowNotesFormattedTests`, phase 4's (see below); the second is in the area `feeds` too.
  - `FormattedBookSourceTests`, `FormattedTextAlignmentTests`, and `FormattedTextOwnMarkupTests`, phase 5's (see below).
- The `phone` area includes `PhoneReaderControlsTests`, `PhoneAudioEditorTests` and `PhoneReaderModelTests`.
  `PhoneReaderModelTests` checks that Go to Spoken Passage waits for the menu to close and still belongs to the same book.
  See also [Testing where VoiceOver lands](testing-voiceover.md#testing-where-voiceover-lands) and the interface test `ReaderUITests`.
  Both apps run `FormattedTextAlignmentTests` and `FormattedBookSourceTests`.
  The Mac's `FormattedTextOwnMarkupTests` also host the reader's coordinator.
- `FormattedTextFixtures` (`FormattedTextTestSupport.swift`) is what these tests share: a chapter built piece by piece so every offset is known, and the English labels.
  `blockTexts(in:)` reads each block's text back from the markup without a web view, passing over the tags inside a block.
  `assertInvariant` holds that each block's text is the reading text at its offsets, and that nothing a person would see or hear lies outside the blocks.
- The tests that load a page host a real web view in a window (`FormattedTextHostSupport.swift`), and fail rather than wait out their time when a page can't be shown.
- Some tests print lines that are not log lines, for reading in the test log:
  - `FORMATTED_MEASURE`, a line for each of five page sizes (20,000 to 10,000,000 units): the write and load times, a highlight update's median, 95th percentile, and worst time, and the web process's memory.
    `FormattedTextMeasurementTests` runs on GitHub only, so no page of millions of characters loads on this Mac.
    It asserts that each size loads, that its map holds, and that the highlight updates change nothing else in the page, but no time, since a busy runner moves the numbers.
  - `FORMATTED_AX`, from the accessibility tree tests: how many elements and web areas the tree held, and after how many seconds.
  - `FORMATTED_UI texts=N firstLength=L`, from `ReaderUITests.testShowTextAsGoesThroughItsThreeWays`, which checks the web view's first words against the plain text and reaches Play with each of Show text as's three choices.
    Its teardown puts Plain text back, since the choice is kept between launches.
- The two tree tests skip unless the test host holds the Accessibility permission.
  The host xcodebuild starts holds it neither on this Mac nor on GitHub's runner, so they are left out there too (see [Tests left out](testing-github.md#tests-left-out)).
  Interface tests read the tree instead, of `TestData/FormattedTreeSample.md`: `FormattedTextTreeMacUITests` on GitHub's Mac, and `FormattedTextTreeUITests` on its iPhone.
  They check the headings with their levels, a link, a list, a table and a picture's description, in reading order; page breaks and the press on a paragraph are not among them.
- The first responder test for Control-Tab in `FormattedTextCommandsTests` runs only on GitHub because it can move VoiceOver.
- `FormattedTextVoiceOverUITests` turns VoiceOver on, so ordinary suites skip it.
  [VoiceOver tests on GitHub](testing-voiceover.md#the-formatted-text-tests) says how it is run by hand.
- `FORMATTED_FOCUS` on the iPhone is read by the VoiceOver tests alone.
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

## Tests of one page at a time
<!-- id: formatted-text-tests-pages; keys: FR95, FormattedTextPagesVoiceOverUITests, FORMATTED_MEASURE, formatted-size, formatted-page-turn, formatted-moves, markdown-corpus, TEXTMOUTH_UI_FORMATTED_WINDOW; src: TextMouthProductionTests/FormattedMarkdownWriterTests.swift, TextMouthProductionTests/FormattedTextFollowTests.swift, TextMouthProductionTests/FormattedTextFollowingTests.swift, TextMouthProductionTests/FormattedTextOwnMarkupTests.swift, TextMouthiOSUITests/FormattedTextPagesVoiceOverUITests.swift, TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift, TextMouthiOSUITests/ReaderUITests.swift -->

- `FormattedMarkdownWriterTests.testThePagesOfEveryDocumentTogetherHoldItsReadingText` cuts every document of `TestData/markdown-corpus/` but the three longest into its pages, and into made-up ones, and holds that together they show its reading text once.
- `FormattedTextOwnMarkupTests` holds the same for a book's own document in a real web view, and that lists keep their numbers and links find their page.
- `FormattedTextFollowTests` holds the rules, and `FormattedTextFollowingTests` the coordinator's: turns, the next chapter, a changed choice, a book read again, and where a skip lands.
  `PageNavigationTests` and `GoToPageTests` hold which commands take VoiceOver along, and `ReaderBookContentTests` that VoiceOver on a control isn't in the text.
- `ReaderUITests` chooses Page on the iPhone and turns one; no test opens the Mac's Show Text By in a real menu bar.
- `FormattedTextPagesVoiceOverUITests` and, in the same file, `FormattedTextSkipsVoiceOverUITests` turn VoiceOver on, so they run only when sent by hand: whether VoiceOver stays put as speech turns pages, and whether it goes along with Go to Page, Next page, Previous page, and skips.
  The Mac has no such test.
  After each command the log has, with the seconds since its last press, VoiceOver's words and the app's own lines on where it sent VoiceOver and where that landed.
  The test holds them to each other: VoiceOver stands where the app sent it, landed there once, and said that paragraph and no other.
  It was there already only if its words before the command were that paragraph's: then it lands nowhere and doesn't say the paragraph again, and a paused skip says the sentence.
  On a page that has just come in, a landing the app isn't told of is counted and is no failure, since VoiceOver says the paragraph.
  A try whose key reached the app twice (Q75) is left out and counted.
  With Play from VoiceOver's place on, each swipe must tell the app its paragraph; the two-finger double tap itself is a hand check.
  After a wrong try the next ones are still judged by where the speech is, so each failure in the list is one of its own.
  One more test (`formatted-way-pages`) turns the page by a skip's key while VoiceOver is on a control, and moves VoiceOver back from there to the new page's paragraph (B357).
- What a whole book in one page would cost is measured by two tests:
  - `FormattedTextMeasurementTests` (`FORMATTED_MEASURE`, above), in time and memory;
  - `FormattedTextVoiceOverUITests` (`VOPROBE formatted-size`), in VoiceOver's moves through 20,000, 200,000, and 1,000,000 characters.
    It raises the length of a page with `TEXTMOUTH_UI_FORMATTED_WINDOW`, which only a sandboxed launch of the iPhone's debug build reads.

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

`FormattedMarkdownWriterTests` (in the areas `formatted` and `reader-text`) holds FR78's phase 3; see [the page](../architecture/formatted-text.md#the-books-structure).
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
<!-- id: formatted-text-tests-links; keys: FormattedTextLinkTests, FeedShowNotesFormattedTests, FormattedTextHost, FEED_NOTES_KEYS, withHostedView awaiting, FR78 phase 4, FORMATTED_LINK_NOT_OPENED; src: TextMouthProductionTests/FormattedTextLinkTests.swift, TextMouthProductionTests/FeedShowNotesFormattedTests.swift, TextMouthProductionTests/FormattedTextHostSupport.swift, TextMouthProductionTests/FeedUICommandsTests.swift, TextMouthProductionTests/AccessibilityTestSupport.swift, TextMouthProductionTests/LogContentPolicyTests.swift, TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift, Scripts/test/areas.conf -->

FR78's phase 4; see [Web links and a text of its own](../architecture/formatted-text-links.md).
Nothing here opens a browser or a mail app, and nothing speaks.

- `FormattedTextLinkTests` holds the rules and the page:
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
  - no feed HTML in the page, and Show Description's and Feed Settings' sources;
  - a page with no place and no highlight, and a pressed link that asks;
  - focus taken once on the first paragraph, or left where the person moved it.
- `FeedUICommandsTests` hosts the real sheets.
  A hosted description is written by the view's own `.task`, so its test awaits it with `withHostedView(_:size:awaiting:_:)`, which suspends between layouts (see [the hosted test sandbox](../architecture/state/hosted-test-views.md#a-hosted-views-work-during-a-wait)).
- Return and Escape in Show Description…: a hosted window is never key, so the test presses both with the keyboard outside the text.
  From the text it only prints `FEED_NOTES_KEYS from_text taken=… closed=… holds_focus=…`, a line for a person to read in the test log, and asserts nothing; that the keys close the sheet from the text is a hand check.
- The runner skips two entries, `FormattedTextAccessibilityTreeTests` and `FormattedTextScriptTests.testAnAccessibilityPressOnAParagraphPlaysFromIt`.
- The iPhone's VoiceOver test of a link is in [VoiceOver tests on GitHub](testing-voiceover.md#the-formatted-text-tests); no test can show off a device that the iPhone's notes leave VoiceOver where the person moved it.

## Tests of a book's own document
<!-- id: formatted-text-tests-own; keys: FormattedBookSourceTests, FormattedTextAlignmentTests, FormattedTextOwnMarkupTests, FormattedOwnBookFixtures, FORMATTED_OWN_FIXTURE, loadWithoutPolicy, FR78 phase 5; src: TextMouthProductionTests/FormattedBookSourceTests.swift, TextMouthProductionTests/FormattedTextAlignmentTests.swift, TextMouthProductionTests/FormattedTextOwnMarkupTests.swift, TextMouthProductionTests/FormattedTextLockdownTests.swift, TextMouthProductionTests/FormattedTextHostSupport.swift, Scripts/test/areas.conf, project.yml -->

FR78's phase 5; see [A book's own document](../architecture/formatted-text-own.md).
Nothing here reads the user's library: every book is made by the test or is in `TestData/`.

- `FormattedOwnBookFixtures` (in `FormattedBookSourceTests.swift`) makes a small EPUB: a blank first document that makes no chapter, then two chapters.
  They hold a style sheet, a picture, a table, a footnote, a link to the other chapter, a web link, pictures that must never load, a script, and a picture whose error handler would run one.
  `page(ofHTML:)` collects a document's text and blocks with the HTML parser, as the page's script does in a web view, so a real book's alignment is tested without one.
- `FormattedTextAlignmentTests` (no web view, on both apps): the alignment and its scores, and a shared document's chapters lined up together.
  It also holds the path rule against `..`, escaped dots, slashes, and backslashes, and other schemes and hosts; the content types; the second policy's text; and the navigation rule for a document.
  And TextMouth's style sheet for one, whose text size rule is the iPhone's alone, and the map cache's key, read fresh.
- `FormattedBookSourceTests` checks each format's map and files, the document size before extraction, a folder that serves nothing outside it, DAISY 2.02 reading order, a web archive's page and its plain-text case, and `TestData/`'s books lined up with their own documents.
  That last test prints a `FORMATTED_OWN_FIXTURE` line for each book with documents (chapters, chapters shown, lowest score, slowest alignment), for whoever sets the floors.
  WebKit tests on both platforms check spoken words marked `aria-hidden` and a book element named `tm-wait`.
  Both platforms check that the publisher's viewport follows TextMouth's, and the iPhone checks that a book cannot turn off pinch zoom in the view's configuration.
- `FormattedTextOwnMarkupTests` hosts the EPUB, folder DAISY 2.02 books, and a shared document in a real web view:
  - the document shown and painted, its pictures named, its footnote link said, and nothing loaded but the book's files, its script never run;
  - the hidden-word rule against a class's rule, an id's important rule, and an element's own important style;
  - Use the book's style off and on, and `showsBookColors`;
  - links to another chapter and to a footnote, Go Back to each, and other links going nowhere;
  - TextMouth's page in place of a document that lines up poorly, is missing, or whose process ends twice, and for a chapter too long for one page, and a document's own refresh going nowhere;
  - a chapter of a shared document showing its own part alone, flat and in sections.
- `FormattedTextLockdownTests` gained two: a book's file read that holds its stopped task until the read ends, and `testWithoutItsPolicyAPageStillAsksNothingAndRunsNothing`.
  The second loads a page with no policy behind it (`FormattedTextPage.loadWithoutPolicy`), so the content rules and the script switch are each shown to hold alone: every other hosted page comes with its policy, which blocks the same loads and scripts first.
- Tested on no device: the iPhone's web view painting the book's own colors (only `showsBookColors` is tested, on the Mac), its layout at the viewport TextMouth names, and VoiceOver in a book's document.
