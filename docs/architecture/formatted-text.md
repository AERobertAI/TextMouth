# The formatted Book content
<!-- id: formatted-text; keys: FR78, Formatted Text, web view, WKWebView, generated view, rendered view; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Services/FormattedText/FormattedChapterWriter.swift, TextMouth/Views/Reader/FormattedTextLockdown.swift -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).
The formatted Book content (FR78) shows a text book's chapter as a page in a locked-down web view (WebKit's WKWebView), in Book content's place on both apps: a Mac reader window and the iPhone's reader.
It is a view of the reading text, which speech reads, so it never changes what is spoken.
The design is `research/RENDERED-VIEW-2026-12-06.md` and the plan `research/RENDERED-VIEW-BUILD-2026-12-07.md`; phases 0 to 5 are built.
Phase 4's web links, and the feed sheets' text shown the same way, are in [Web links and a text of its own](formatted-text-links.md).
Phase 5's chapters shown as the book's own document, with its pictures and style, are in [A book's own document](formatted-text-own.md); this page describes TextMouth's own page of a chapter.
What the person sees is in [Reader windows](../user/reader-windows.md#formatted-text-and-show-text-as) and [The reader on the iPhone](../user/reader-on-iphone.md#show-text-as), and the settings and parts of phase 2 are in [Settings](../user/settings.md#formatted-text-following-the-speech).

## The choice of text
<!-- id: formatted-text-choice; keys: BookContentMode, Show Text As, Option-Command-R, textShown, bookContentMode, ReaderBookContent, audiobook; src: TextMouth/Models/BookContentMode.swift, TextMouth/Models/BookContentWording.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhoneReaderModel.swift -->

- `BookContentMode` is plain, formatted, or hidden.
  `SettingsViewModel.bookContentMode` holds the choice for every reader on a device, in the preference `bookContentMode`, which `ConfigService.AppConfig.Portability.localStoreKeys` keeps out of config.json: a Mac and an iPhone choose apart.
- An audiobook shows plain text whatever the choice (`shown(forAudiobook:)`).
  The Mac's switching key and the iPhone's button still answer, saying "Plain text".
- The Mac's `ReaderBookContent` (`ReaderView.swift`) draws the text shown and answers the four commands, each posted as a notification that `ReaderViewModel.acceptsCommand` routes to the reader of the window it came from.
  `ViewCommands` (`MenuCommands.swift`) is the View menu's Show Text As, disabled unless the focused window sets `readerShowsBookText`, and while a panel or an alert has the keyboard.
- The iPhone's `PhoneReaderView.bookText` draws the same three, and `PhoneReaderControls.textShown` shows plain text in place of formatted while the book loads or is locked.
  `PhoneReaderModel.showTextTheNextWay` is the button: `BookContentMode.next` cycles plain, formatted, hidden.
  While the text is hidden, `PhoneReaderControl.screen(timerRuns:textHidden:)` leaves Book content out and the button stays.
- A switch moves VoiceOver into the new text only if it was in the old one, and focus in a text that is hidden goes to Play, so focus never stays on a view that has gone.
- Speech never waits for the page: the reader tells the coordinator its place on `ReaderViewModel.spokenPlace` at each refresh.
- How much shows at once is `FormattedTextScope` (chapter or page), a book's own choice (FR95).
  `Book.formattedTextScope` is the text its row and its package's record keep, so a later version's value stays as it is and shows a chapter (`FormattedTextScope(kept:)`).
  It syncs as one of `BookSharedValues.rowValues`, for which `SyncApplier.applyRowValues` reads no file again.
  `ReaderViewModel.formattedTextScope` is nil for a book without several pages, which offers no choice.
  The Mac's Show Text By posts `showBookContentBy`, and the iPhone's button calls `PhoneReaderModel.showTextByTheNextScope()`; both end in `ReaderViewModel.showFormattedText(by:)`.

## The writer and its map
<!-- id: formatted-text-writer; keys: FormattedChapterWriter, FormattedChapter, FormattedBlock, blockID, lengthKeepingHTML, pre-wrap, page break, lang; src: TextMouth/Services/FormattedText/FormattedChapterWriter.swift, TextMouth/Base/XMLEscaping.swift, TextMouthProductionTests/FormattedChapterWriterTests.swift -->

- `FormattedChapterWriter.write` writes a chapter, or a window of it, from the chapter's reading text with its headings, pages, and pictures, so it serves every text format and a book with a password.
  It reads no file of the book.
- A blank line ends a block: a `p` that keeps its white space, a heading where a `Heading` of the chapter starts at its first character and spells its text, or a `figure` whose caption is a picture's words.
  A block with nothing to see or hear (`XMLEscaping.showsNothing`) is left out.
- The invariant: each block's text in the page is the reading text at the block's offsets, unit for unit.
  So the writer puts no white space between tags, and escapes with `XMLEscaping.lengthKeepingHTML`, which leaves nothing out, as `XMLEscaping.text` leaves out what XML forbids.
  It writes a carriage return as `&#13;`, since the HTML parser turns a raw one into a line feed and a carriage return with its line feed into one character, and NUL, which the parser drops, as U+FFFD.
  A test holds it on every book of `TestData/`.
- The map is each block's start and length, sent to the script after the load and never put in the page.
  A page break is a labelled `span` whose visible number is hidden from assistive technology and stands outside the map.
- `lang`: each paragraph and heading carries the language the book's file names (`ExportBookDetails.languageTag`, a well-formed tag only), and each page break the interface's.
  A book that names none claims none, and a picture's words and the page itself never do.
  Without it VoiceOver would read every book in the default voice.
- Every block has an id and `tabindex="-1"`, so the script can focus it.
- `FormattedChapterWriter.Frame` is what every document shares, whichever writer makes its blocks: the window and its text, the two languages, the page breaks' markup, the escaping, and the document's ends with the part buttons.
- `FormattedBlock.Kind` is paragraph, heading, picture, code (a `pre` holding a `code`), and cell (a `th` or `td`).
  Only the second writer makes the last two (see [The book's structure](#the-books-structure)).
- `FormattedChapterWriter.write` is the plain route: paragraphs, headings, pictures, and page breaks, for a chapter shown without its structure (see Reading the structure).

## The book's structure
<!-- id: formatted-text-structure; keys: FormattedMarkdownWriter, MarkdownStructure, MarkdownWalkObserver, lists, tables, checkbox, task list, horizontal rule; src: TextMouth/Services/FormattedText/FormattedMarkdownWriter.swift, TextMouth/Parsers/MarkdownStructure.swift, TextMouth/Parsers/MarkdownParser.swift, TextMouth/Parsers/MarkdownTree.swift, TextMouth/Services/FormattedText/FormattedChapterWriter.swift, TextMouthProductionTests/FormattedMarkdownWriterTests.swift; status: incomplete; issues: FU45 -->

- The reading walk (`PlainTextExtractor`, in `MarkdownParser.swift`) tells an observer (`MarkdownWalkObserver`) each element it opens and closes and each run of the book's text with its offsets in the reading text.
  The observer only listens, so the reading text, headings, pages, and pictures are the same with one as without (`parseChapterWithStructure`; a test holds it on every book of `TestData/`).
  `MarkdownStructureRecorder` keeps the steps as a `MarkdownStructure`, its offsets moved back by the white space the walk trims from the start of a chapter.
- `FormattedMarkdownWriter` is the second writer.
  It takes every character it shows from the reading text at the structure's offsets and adds only tags, so the invariant above holds.
  A first pass plans the window's blocks and which elements hold any of them, and a second writes the body; each keeps its own stack, so a tree of any depth the walk read is written on any thread's stack.
- The elements are `ul` and `ol` with `li`, `table` with `thead`, `tbody`, `th scope="col"` in the header row and `td` in the body, `blockquote`, `pre` with `code`, and `em`, `strong`, `del`, and `code` inside a line.
  A cell that spans says so (`colspan`, `rowspan`), and a cell that another cell's span covers is not written.
- The blocks of the map are the paragraphs, headings, code, and the table's cells that hold words.
  A list's item and a quotation only hold blocks, so the spoken paragraph, Go to Spoken Passage, and Play from VoiceOver's place land on the same words as in the plain route.
  A cell is the block, so the sentence highlight stops at the cell's edge, and the one space the walk writes between two cells stands between two blocks.
  A paragraph that is one picture is a `figure`, and a paragraph that a heading of the chapter names, whole, is that heading, as in the plain route.
- A numbered list shows its own numbers.
  Markdown gives a list its first number alone, so `HTMLToMarkdownConverter` writes a list that counts backwards or jumps in parts, each a list straight after the last one, its numbers followed by ")" where the last one's had ".".
  `NumberedListParts` says which lists are parts of one, and the writer makes them one `ol`, so that VoiceOver should not name a list before each item of a countdown (not yet heard).
  An item says its number (`value`) only where the page would give it another: the list starts elsewhere than 1 or jumps, or items before it were left out, as a window that cuts the list leaves them out, or an item with nothing to show, as in `2.` alone, which once made every later number one short.
- A task item gets a disabled checkbox, checked or not, which nobody can change and which has no name, so VoiceOver should say its state and then the item's words once, as their paragraph; that is not yet heard (FU45).
  Named by the words, the box made VoiceOver say them twice.
  By the check's reading of the style sheet, the box stands on its own line above the words and the bullet stays, which is visual only (FU45).
- Not shown:
  - a horizontal rule, a dividing line between scenes, since it holds no text and the walk has no element for it (question 84, built as not shown);
  - raw HTML, which the reading text leaves out too;
  - a link that is no web link, which is its text (`case .link` of `FormattedMarkdownWriter.Body.begin`; the web links are in [Web links](formatted-text-links.md#web-links)).
    A book's own document keeps its links within the book ([Links within the book](formatted-text-links.md#links-within-the-book)).
- A page break before a block stands before it at the top of the document, and at the start of the block's own element inside a list, a quotation, or a table, which may hold nothing between their parts.
- A window that cuts a table loses its header row, since the map forbids words outside the window (FU45).
  A paragraph that a heading names is a heading only when the window shows it whole.
- `write` answers nil for a structure that does not fit the chapter (text outside every block, runs out of order or past the end, an element left open), a bug of the observer, which the caller logs and shows plain.
- `MarkdownNode` gained `isCheckedTask` and `tableCellSpan` for the elements (see [swift-cmark](../developer/third-party-code.md#swift-cmark-the-markdown-parser)).

## Reading the structure
<!-- id: formatted-text-structure-read; keys: FormattedChapterStructure, deferred first write, loadTask, readStructure, knownStructure, chapterWithStructure, FORMATTED_WALK_MISMATCH, content.md; src: TextMouth/Services/FormattedText/FormattedChapterStructure.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Parsers/ContentMarkdown.swift, TextMouthProductionTests/FormattedMarkdownWriterTests.swift -->

- The structure comes from the book's content.md, since the reader holds only the reading text.
  `FormattedChapterStructure.load` reads the file without downloading it from the cloud, decodes it, and parses only the chapter wanted (`ContentMarkdown.chapterWithStructure`, the same split and parse as the reader's), on a detached task, so the main actor never waits on it.
  It is used only when the walk's text is, unit for unit, the text the reader holds for the chapter (`outcome`).
- The coordinator's first write is deferred.
  `load` writes the page at once when the structure is at hand or the reader supplies none, and otherwise waits for the read.
  Until it is back the coordinator holds no document (`chapter` is nil) and is not ready, so a chapter is never shown plain and then again with its structure, which would move the text under VoiceOver.
  The web view still shows the old page meanwhile, which is why a focus message is taken only from a page that is ready (see Focus and VoiceOver).
- `readStructure` keeps the last structure with its chapter and text, so a chapter's parts and a reload are written without another read; a chapter whose text was replaced is read anew (`knownStructure`).
- The structure is not shown in four cases, and the last two are bugs, which log `FORMATTED_WALK_MISMATCH` with the chapter's number and two lengths and never a word of the book (see [Logs](state/logs.md#log-tags-the-formatted-book-content)):
  - by rule, silently: an audiobook, a book with a password (no content.md is ever written for one), and a book without a package give no source, so nothing is read;
  - by rule, silently: a chapter the reader refused for nesting and keeps as written, and a content.md that is missing, only in the cloud, or unreadable;
  - a walk whose text differs from the reader's, or a file with no such chapter (`walked` -1);
  - a structure that does not fit the chapter (`write` is nil), logged with `walked=-1` and forgotten, so the chapter's other parts do not log again.
- Then the chapter shows as the plain route writes it: paragraphs, headings, pictures, and page breaks.
- `dropPage()` cancels `loadTask`, so a structure read that a newer page replaced stops, after the file is read and after it is decoded.
  Each read decodes and copies all of content.md, so on a very large book chapters passed over quickly would otherwise leave reads running behind the page shown.
  A parse already begun is not cancelled.
- Each Mac reader window and each iPhone reader has its own coordinator, so each reads for itself.

## What VoiceOver says in the structure
<!-- id: formatted-text-structure-voiceover; keys: List start, List end, Table start, Column header, Row header, VOPROBE formatted-structure, corner cell, XCUIVoiceOverService; src: TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift, TextMouth/Services/FormattedText/FormattedMarkdownWriter.swift; status: incomplete; issues: FU45 -->

- GitHub's iPhone simulator ran the check's hand test (`testVoiceOverReadsTheBooksListsAndTable`, run 48226300051, iPhone 17, iOS 27.2) through a sample book with "next element" (see [Testing VoiceOver](../developer/testing-voiceover.md#the-formatted-text-tests)).
  Xcode's VoiceOver service has no rotor, so VoiceOver's own list and table commands were not tried.
- A bulleted list: "• List start", "Apples in a bowl", "•", "Pears on a shelf List end".
  A list numbered from 3: "3 List start", "Third step", "4", "Fourth step List end".
  The bullet or number is a stop of its own before each item's words.
- A table: "Name Row header Column header Row 1 Column 1 Table start 3 rows", "Port Column header Column 2", "Ada Row 2 Column 1", "Port 22 Column 2".
  The corner cell says "Row header Column header" with its name, which is WebKit's reading of `th scope="col"`; no other cell gets extra words (FU45).
- A quotation and code say only their words: "A quoted line.", "let a = 1".
- The run came before the box lost its name, and its checklist lines said each item's words twice.
  The fixed box is described from the code: the next hand run should hear each item once (FU45).
- The run played no book, so it made no sound and said no "Current location" (B58).

## The lockdown
<!-- id: formatted-text-lockdown; keys: FormattedTextLockdown, content rule list, textmouth-page, scheme handler, WKContentRuleList, Content-Security-Policy, nonPersistent, FORMATTED_RULES_FAILED; src: TextMouth/Views/Reader/FormattedTextLockdown.swift, TextMouthProductionTests/FormattedTextLockdownTests.swift -->

- The page is served from memory by `FormattedTextSchemeHandler` under `textmouth-page:`, at one address.
  No file URL and no network address is ever loaded.
  A book's own document and its files are served from the book, by a path that cannot leave it, under a policy of their own ([The second policy](formatted-text-own.md#the-second-policy-and-the-scripts-part)).
- The content rules block every load, then let that scheme through (`ignore-previous-rules`).
  They are compiled once for the app's life, before any page loads (`FormattedTextLockdown.ruleList`).
- The page's own policy allows nothing but its inline style.
  Its scripts never run (`allowsContentJavaScript` is off); TextMouth's script runs in a content world of its own, through a message handler added to that world alone.
- The data store is non-persistent: no cookies, storage, or cache.
- A link, a form, a redirect, and a new window are refused (`allowsNavigation`), and so is a pressed web link: the view goes nowhere, and the link is asked about and opened outside the app (see [Web links](formatted-text-links.md#web-links)).
- A link has no menu.
  The script cancels a link's `contextmenu` on the Mac, and the style sheet gives `a` `-webkit-touch-callout:none` for the iPhone, so no menu offers Open Link or Download Linked File without the question, and there is no Copy Link.
  The Mac's half is the check's reading of WebKit, not run (FU46).
- Closed on failure: if the rules don't compile, no page loads, the view says "Formatted text can't be shown.", and the log says `FORMATTED_RULES_FAILED`.
  The rules are fixed text, so a failure is a bug, which a page loaded without them would hide.

## Following the speech
<!-- id: formatted-text-follow; keys: FormattedTextFollowPolicy, SpokenSentencePolicy, aria-current, CSS Custom Highlight, tm-sentence, maximumWindowLength, scroll, Current location; src: TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift, TextMouth/Base/WordRange.swift, TextMouth/Services/SpokenSentencePolicy.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouthProductionTests/FormattedTextFollowTests.swift -->

- The rule under all of them: nothing moves the text under VoiceOver.
  While focus is in the view it neither scrolls nor loads another chapter or window; the highlights still move, since they change nothing VoiceOver reads.
  The one exception is the person's own choice, Move VoiceOver to the spoken paragraph (next section): `mayMove(focusIsInView:movesVoiceOver:secondsSinceScroll:)` then lets the view move, and VoiceOver goes with it.
  Five quiet seconds after the person's own scroll still hold it.
  There is no timer: the reader's own refresh drives each paint.
- The page paints two ranges with CSS Custom Highlight, the sentence and the word, and marks the sentence's block with `aria-current="location"` only while the book rests (below).
  The two look different without color, with a light, a dark, and a higher-contrast form.
  With Highlight each word off, `Ranges.painted(highlightingEachWord:)` leaves the word out.
  The coordinator keeps the full ranges as `painted`, since the sentence's cache reads them, the `Following` it painted by as `paintedFollowing`, and the mark it sent as `paintedMark`.
  So a change of the setting (`settingsChanged()`) or of whether the book rests paints again at once, at the same place.
- The page has no live region, but on the iPhone VoiceOver says "Current location" by itself, wherever it is, each time the page sets `aria-current` on a paragraph; it says nothing as the mark is taken away, and does not read it on the paragraph (GitHub run 48932039809).
  A mark that went with the speech had it speak about every 6 seconds while a book played (B58).
  So the page marks the paragraph only while the book rests: paused or stopped, and not held by Where Am I?, whose end plays it on (`FormattedTextFollowPolicy.marksSpokenBlock`, question 83's answer a).
  VoiceOver then says it once at a pause and nothing while the book plays; a place moved to another paragraph while the book rests moves the mark too, which no run has listened to.
  The coordinator hands the rule to `textmouth.show` as `mark`, and the script changes the attribute only when the block marked changes.
  A paused book's reader sends no refresh of its place, so a pause or a play reaches the page by the refresh the reader sends at each change of its play state.
  Where Am I?'s hold reaches it by `restingChanged()`, a main-queue turn after each write of `isWhereAmISpeaking`.
  The hold's other flags are plain properties, so a hold that ends with no such write, as when the speech refuses the resume (`WHERE_AM_I_RESUME_REJECTED`), leaves the paragraph unmarked until the reader's next refresh.
  The Mac's VoiceOver is not heard, and keeping the mark or removing it is the user's choice (question 83).
- `FormattedTextFollowPolicy` holds the formatted text's rules on both apps.
  `SpokenSentencePolicy`, outside `TextMouth/Phone/`, holds the four shared with the iPhone's plain text: `highlightFollows`, `isTouchScrolling`, `touchQuietInterval` (5 seconds after a person's own scroll), and `spokenSentence`.
  It was moved there because the Mac must never reach into `Phone/` (`IOSBranchTests`).
- The sentence is sought only inside the block that holds the place, and the word comes from `String.wordRange(at:within:)`, so scripts without spaces highlight word by word using the dictionaries warmed at `.utility` priority for prepared chapters.
  Otherwise a table cell whose words end with no mark would run on into the next cell, since no blank line stands between the cells of a row (elsewhere a blank line ends a sentence, B158).
- A chapter longer than `maximumWindowLength` (200,000 units) shows a window of whole paragraphs around the place (`VisibleTextWindowPolicy.bounds`), and loads another only when focus is outside the view, or the person asks for a part (see Parts of a long chapter).
  The size is an estimate from the design's probe; phase 0's measurements on GitHub (`FORMATTED_MEASURE`) loaded 1,000,000 units in about 170 ms with 49 MB in the web process, and 3,400,000 in about 520 ms with 131 MB.
  VoiceOver's speed on a page that large is unmeasured, so the window stays at 200,000.
- If the script finds a block whose text is not as long as the map says, the coordinator logs `FORMATTED_MAP_MISMATCH`: the highlights stop rather than paint the wrong words, and the view says "Formatted text can't follow the speech in this chapter."

## The three settings and Play from VoiceOver's place
<!-- id: formatted-text-following-settings; keys: Following, movesVoiceOverPreference, carriedKey, playStart, movesVoiceOver, playFromVoiceOverPlace, performMagicTap, highlightsEachWord; src: TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/ViewModels/ReaderViewModel+Commands.swift, TextMouth/Services/ConfigService.swift, TextMouth/Phone/PhoneSession.swift, TextMouthProductionTests/FormattedTextFollowingTests.swift -->

- `FormattedTextFollowPolicy.Following` holds the three choices, which `SettingsViewModel.formattedTextFollowing` builds and the coordinator reads at each step through `Reader.following`.
  - `highlightsEachWord` (on) and `playsFromVoiceOverPlace` (off) are portable: config.json holds them (`ConfigService.AppConfig`), and the Mac's Playback tab and the iPhone's Reading section set them.
    Only the first is published to open readers, since the second is read when Play is pressed.
  - Move VoiceOver to the spoken paragraph (off) is `FormattedTextFollowPolicy.movesVoiceOverPreference`, in `Portability.localStoreKeys`: each device keeps its own, and config.json has no field for it.
    On the iPhone it took the place of Follow in Braille, so until it is written it reads that key's value (`carriedKey`, `phoneFollowInBraille`, which nothing writes now).
    The iPhone's plain text reads it too, as it read Follow in Braille (`PhonePassagePolicy`, through `SpokenSentencePolicy.highlightFollows`' `followsInBraille`).
- `movesVoiceOver(to:from:settingIsOn:focusIsInView:)` moves VoiceOver only when the setting is on, VoiceOver is in the view, and speech has come to another block than the one it was last seen in (`lastSpokenBlock`).
  So VoiceOver is never brought in from outside, a person who reads elsewhere in a paused book is left there, and no timer brings it back (question 46).
  The move is the page's own `focusBlock`; the view is never given the keyboard.
  A refresh that brings the same place again moves nothing (`followedPlace`).
- `playStart` is where Play from VoiceOver's place starts: the start of the block VoiceOver is on.
  It is nil, which plays as Play always does, when the setting is off, VoiceOver is not in the view or on no block (a block is known only from a ready page, see Focus and VoiceOver), or its block holds the place speech stopped at.
  `FormattedTextCoordinator.playFromVoiceOverPlace()` asks it only while the book is paused, and plays through the reader's `play`, which keeps the old place for Return and Go Back; on the iPhone that is `PhoneReaderModel.listen`, so the book counts as opened.
- Only the keys and gestures made wherever VoiceOver is ask (question 81).
  On the Mac they are the Play / Pause key and menu command (`togglePlayPauseFromVoiceOverPlace`, from the `.togglePlayback` sink), on the iPhone VoiceOver's two-finger double tap (`PhoneSession.performMagicTap`).
  `ReaderViewModel.playFromVoiceOverPlace()` refuses while Where Am I? is under way, so Play / Pause ends that as always.
  The Play button, media keys, remote commands, and the lock screen play as before, since they are pressed with VoiceOver elsewhere.
  `performMagicTap` asks only when nothing is audible; with something audible the tap pauses it, as `togglePlayPauseFromAnywhere` does.
- On the Mac, "VoiceOver is in the view" is the keyboard being there, so both settings share the Mac's limit under Focus and VoiceOver.

## Parts of a long chapter
<!-- id: formatted-text-parts; keys: Previous part, Next part, PartDirection, part message, partButtonHasFocus, takesReturn, previousPartID, nextPartID; src: TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift, TextMouth/Services/FormattedText/FormattedChapterWriter.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift, TextMouth/Services/KeyboardShortcutManager.swift, TextMouthProductionTests/FormattedTextFollowingTests.swift -->

- A window that does not begin its chapter starts with a button `tm-previous-part`, and one that does not end it ends with `tm-next-part` (`FormattedChapterWriter`, labelled by `BookContentWording.previousPart` and `nextPart`).
  They are buttons of the page outside the map, so VoiceOver's press, a click, a tap, and Return all press them.
- The script posts a `part` message at a click, with block -1 for Previous part and 1 for Next part, one of its seven kinds of message (`activate`, `click`, `focus`, `linkfocus`, `blur`, `scroll`, `part`).
  A `focus` message with no block, once the page is ready, is focus on a part button, which the coordinator keeps as `partButtonHasFocus`.
- `FormattedTextFollowPolicy.part(_:of:from:)` gives the window to show: the text just after, or before, the window shown, up to `maximumWindowLength`, its far edge cut on a paragraph where it can be, with not a character between the two left out or shown twice.
  It is nil at the chapter's end, so parts tile the whole chapter, even when that leaves a short last part.
- `showPart` sets the scroll time, so the part is held as a person's own scroll is: while focus is in it, and for 5 seconds without.
  It then puts focus on the new part's first block after Next part, and on its last after Previous part, so reading backward carries on (question 80; the plan had the first for both).
- Return: Open Selected Book has Return in every reader, and the app's key monitor takes it first, so `KeyboardShortcutManager.handleKeyEvent` leaves a Return to the page when `FormattedTextView.takesReturn(firstResponder)` holds, that is, while `pageTakesReturn` holds.
  It holds while `partButtonHasFocus` or `linkHasFocus` (a web link has focus, which Return presses; see [Web links](formatted-text-links.md#web-links)).
  Space is Play / Pause everywhere in the reader, so a keyboard-only person presses a part button with Return or VO-Space.
  A Return with no part button focused still opens the selected book.

## One page at a time
<!-- id: formatted-text-one-page; keys: FormattedTextScope, scopeChanged, shownPages, neighbor, breaks, Next page, Previous page, whole book; src: TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Services/FormattedText/FormattedTextAlignment.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/Models/BookContentMode.swift, TextMouthProductionTests/FormattedTextFollowTests.swift, TextMouthProductionTests/FormattedMarkdownWriterTests.swift -->

- `FormattedTextCoordinator.Reader.pages` gives the book's page breaks while the listener has pages shown one at a time, and nil otherwise.
  With nil, every rule is the chapter's.
  With breaks, `FormattedTextFollowPolicy.window`, `part`, and `step` run on the page in place of the chapter, and a page longer than `maximumWindowLength` has parts that end where it does.
- A page is a stretch of the reading text from its break to the next, never past its chapter.
  The chapter's structure is read once and kept (`readStructure`), and the writers cut a paragraph, a list, or a table at the window's edge as they do for a part.
  Writing a page takes 0.3 ms in a chapter of 200,000 characters and 1.6 ms in one of 3.4 million, on a Mac.
  `FormattedTextFollowPolicy.breaks(of:inChapter:writtenIn:ofLength:)` keeps the next page's number off this one.
- `showPart` serves Previous page and Next page, which are the part buttons with other words, and goes on into the nearest chapter that shows anything (`neighbor`).
  Both put focus on the page's first paragraph, as the user chose; Previous part puts it on the last.
- `scopeChanged()` shows the new amount around the paragraph focus is on, or around the spoken place, and moves no focus.
- `contentChanged()` shows a book's new pages when it was read again (`shownPages`), by the rules speech turns pages by.
- [A book's own document](formatted-text-own.md#one-page-of-a-document) is loaded whole for each page, and the script hides what is not on it.
- The whole book is not offered.
  A book's own documents have style sheets and ids of their own, so they can't be one page.
  A book that TextMouth writes itself could be one, and the tests that measure what that costs are in [its tests](../developer/testing-formatted-text.md#tests-of-one-page-at-a-time).

## Reloads and failures
<!-- id: formatted-text-reloads; keys: webViewWebContentProcessDidTerminate, FORMATTED_LOAD_FAILED, FORMATTED_SCRIPT_FAILED, dropPage, isLatest, web process, background; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouthProductionTests/FormattedTextScriptTests.swift -->

- The coordinator keeps one page: `shown` (chapter and window), the document, and whether its map held (`isReady`).
  A load that a later load replaced is cancelled and reports nothing (`isLatest`), and `dropPage()` also cancels the structure read it was waiting on (see Reading the structure).
  While that read is under way the coordinator holds no document, and is not ready.
- A load of TextMouth's page that fails is a bug, since the page comes from memory: it logs `FORMATTED_LOAD_FAILED` and the view says "Formatted text can't be shown."
  A book's own document that fails to load gives way to TextMouth's page of the chapter ([Loading a chapter's own document](formatted-text-own.md#loading-a-chapters-own-document)).
- When the page's web process ends (WebKit ends one that takes too much memory, and the iPhone's system ends one in the background), the coordinator loads the page again, and the view says it can't be shown only if the reloaded page's process ends again before it is ready.
  A book's own document gives way to TextMouth's lighter page of the chapter first.
  An end in the background only puts the reload off until the app is active, since it is the system's doing, never the page's.
- A script call that fails logs `FORMATTED_SCRIPT_FAILED`.
- The platform's view owns the line shown under the web view, and the coordinator publishes it as `problem` (`cannotFollow` or `cannotShow`).
  The messages are text in the view, not announcements.
- The coordinator lives as long as the view shows, so a switch to plain text ends the web view and its process; a new web process starts at each switch.

## Focus and VoiceOver
<!-- id: formatted-text-focus; keys: focusIsInView, focusBlock, ReaderControlsFocus, PhoneFormattedFocusWatcher, FORMATTED_FOCUS, commandMoved, double tap, Control-Tab; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift, TextMouth/ViewModels/ReaderViewModel+Commands.swift, TextMouth/Models/BookContentMode.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouthProductionTests/FormattedTextCommandsTests.swift; status: incomplete; issues: FU56 -->

- A focus message names a block only from a page that is ready (`noteFocus`): until then the view may still show the page a load replaces, whose blocks number another text, and Play from VoiceOver's place and Control-Tab would go to a paragraph the person never visited.
  Two old-page messages are still taken: "activate", in the short window before WebKit commits the new page (dropped while the structure is read), and "part", which moves the new chapter's window; gating "part" would drop a quick second Next part.
- The coordinator moves focus only for a command of the person's: `focusLastOrSpokenBlock` (Control-Tab into the page, falling back to `focusSpokenBlock`), `goToSpokenPassage`, `commandMoved(to:)`, and Previous part and Next part.
  With Move VoiceOver on, it also moves focus to the block speech reaches.
  A focused block is a block with `tabindex` that the script's `focusBlock` focuses; on the Mac, VoiceOver's cursor follows keyboard focus while VoiceOver Utility's "Synchronize keyboard focus and VoiceOver cursor" is on, as it is by default.
- `commandMoved(to:)` hears of a skip or a heading jump (`takeVoiceOverAlong`), and `landingDelay` after the last one shows the place and focuses it, if `holdsListener` still finds VoiceOver in the text.
  On the Mac VoiceOver's own keys can leave the keyboard in the page, so an element of the book's window that VoiceOver landed on outside the page counts too (`FormattedTextView.voiceOverIsOutside` says why no other window's does).
- On the Mac, "in the view" is the window's first responder being the web view or a view inside it (`FormattedTextView.holdsFocus`).
  `BookContentMode.move(focusIsInContent:)` decides Control-Tab: to Play from the page, into the page or the plain text from anywhere else, and a spoken "Book content is hidden." with no text.
- `ReaderControlsFocus.place` gives the keyboard up first (AppKit's makeFirstResponder with no view), then focuses Play: SwiftUI draws Play, and a web view left as first responder would count as holding focus and never follow again.
  The reader's keys still work, since the app's key monitor takes them whatever the first responder is.
  Control-Tab and Control-Shift-Tab are `KeyBinding.dialogKeys`, so a sheet keeps them.
- Go to Spoken Passage (`ReaderViewModel.goToSpokenPassage`) moves the view even with focus in it, since the command is the person's own, and in plain text or hidden says where it works.
- The iPhone's VoiceOver moves no keyboard focus.
  `PhoneFormattedFocusWatcher` reads where VoiceOver is from the frame of the element it focused, and from the page's own `focusin`.
  There are three answers: in the text, outside it (also while a sheet covers the reader), and unknown, in which the view holds still.
  `FORMATTED_FOCUS` logs the block, with `by=point` when it was read from a frame.
  [Go to Spoken Passage](platforms-phone-reader.md#book-content-and-the-magic-tap) lets Book Actions finish closing before it moves the page.
- Pressing a paragraph while the book is paused plays from its start: on the Mac a double click or VoiceOver's press, on the iPhone every click with VoiceOver on and a second tap within 0.4 seconds (an estimate) without it.
  On the iPhone it plays through `PhoneReaderModel.listen`, Listen from Here's way in, so the book counts as opened.
- A focus asked for while a page loads waits in `focusWhenReady`, with the view outside the text that held the keyboard when it was asked (B57).
  When the page settles, `pendingFocusStands` gives it only if the window is still the key window and no other view took the keyboard in between; a keyboard that went from a view to no view moved nowhere, since the text a switch replaced gives it up as it goes.
  `FormattedTextView.keyboardHolder(outside:)` and `windowIsActive` answer on the Mac.
  Control-Tab to the controls (`ReaderBookContent.moveFocusToControls`) drops it by `focusWentElsewhere()`, and so does VoiceOver's landing outside the text on the iPhone, which has no keyboard holder, but for the system's own as the old page goes or a sheet closes (`voiceOverLandedOutside()`).
  `owesFocus` counts a waiting focus as focus in the text, so Control-Tab pressed twice during a load goes in and out.
- On the Mac, the keyboard check cannot see a move between SwiftUI controls that share a hosting view.
- Each iPhone reader has its own view and coordinator (`.id` of the reader), so a book that takes the screen's place never gets the last book's page.
- `FormattedTextVoiceOverUITests` ran on GitHub's iPhone simulator with Xcode's VoiceOver service (see [Testing VoiceOver](../developer/testing-voiceover.md#the-formatted-text-tests)).
  VoiceOver stayed on its paragraph for 10 seconds of playing, and its moves into and out of the text reached the app, so the view followed and then stopped.
  The service cannot press a paragraph or a part button or make the two-finger double tap, so these are unverified on a real iPhone with VoiceOver, and left to hand checks:
  - a double tap on a paragraph and on Next part, and the two-finger double tap in the text with Play from VoiceOver's place on;
  - that VoiceOver lands on the new part when a part is shown, and the swipes from the text to Play in a long chapter.
- On the Mac the view knows only where the keyboard is, so with "Synchronize keyboard focus and VoiceOver cursor" off it may scroll under VoiceOver, and Control-Tab after VoiceOver was moved to Play by hand goes to Play again, since the web view keeps the keyboard.
  So may Move VoiceOver pull VoiceOver back into the text, and Play from VoiceOver's place play from a paragraph VoiceOver has left; none of these is checked by hand.
- Control-Tab into the plain text moves VoiceOver only (`VoiceOverLanding.move(toElement:in:)`); its last landing tells whether it is there (`isInside`).
  With VoiceOver off it does nothing.
  Switching from Formatted to Plain Text takes VoiceOver along only if it was in the text, and hiding Formatted Text puts it on Play; from Plain Text macOS decides.
