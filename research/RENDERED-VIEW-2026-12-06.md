# A rendered page in the reader (FR78): research and design

[The build plan](RENDERED-VIEW-BUILD-2026-12-07.md) supersedes this design wherever the answers of December 6 changed it.
Research, December 6, 2026, for FR78: the book shown as an HTML page in the reader, in place of the text area.
No code is written yet; where this design and the code differ later, the code wins.
Line numbers are those of main at 65b13cce2.
Each claim used from the ChatGPT answer in the user's request was checked against a primary source, listed at the end; what could not be checked is listed before them.
Every figure marked "estimate" is one.

## What the user asked

- An HTML rendering of the current book or page, "optionally instead of the speech view", replacing the reader's text area, which "is not very useful with VO".
- It "should definitely be togglable / collapsable".
- The reader controls visually at the bottom, and in a group of their own for VoiceOver.
- The current line and word highlighted, differently, "and maybe have a special VO only label somehow".
- Text books only, and perhaps podcast show notes and feed descriptions later.

## Summary of the recommendations

1. One page view for both apps: a `WKWebView` in a SwiftUI representable, showing the current chapter, or a window of it when the chapter is huge.
2. Phase 1 writes the page from content.md, for every text format, as a second output of the same walk that makes the reading text, so each text node's place in that text is exact by construction.
3. The book's own markup (EPUB, HTML, DAISY 2.02, web archives) follows in phase 3, lined up with the reading text by the word alignment the app already has, for pictures, tables, MathML, and footnotes.
4. The spoken sentence and word are painted with the CSS Custom Highlight API, two styles that differ without color, and no DOM change, so VoiceOver's view of the page never changes as speech moves.
5. Nothing moves VoiceOver's cursor by itself: the page scrolls or changes only while focus is outside it, as the iPhone's Book content does, and Go to Spoken Passage moves focus on request.
6. The spoken paragraph carries `aria-current="location"`; there is no live region, which would talk over TextMouth's voice.
7. The Mac keeps its layout and its Playback controls group, with Text, Page, or Hidden in Book content's place; the iPhone gets the page as a screen of its own, keeping FR48's few swipe stops.
8. Locked down: the page's scripts off, TextMouth's script in its own content world, every load but the book's own scheme blocked, no stored website data, and web links opened in the browser only after a confirmation.
9. Later users: feed show notes and descriptions (phase 4), eBraille (FMT40), and Add from URL's script render (FR67 phase 4).
10. About 2,100 lines over five phases, the script included (estimate); WebKit is a system framework, so the apps grow by the glue alone.

## Today's reader on the Mac

- The window stacks the location header, the info bar, Book content, and the playback controls (`ReaderView.swift:53-95`).
- Book content is a `ScrollView` labelled "Book content" holding one `Text` of up to 20,000 characters around the place (`ReaderView.swift:393-422`, `ReaderViewModel.swift:2091`).
- That window of text is replaced when the place nears its edge (`VisibleTextWindowPolicy`, `ReaderViewModel.swift:14`).
- It never scrolls to the place and highlights nothing; the user docs say the text "begins up to about 10,000 characters before it" (DR09).
- VoiceOver meets one static text: no headings, lists, links, or tables inside, and no selection while the book plays (`ReaderView.swift:407-416`).
- A constantly replaced selectable text was "the most likely trigger for the huge VoiceOver/AppKit memory spike during live playback" (`ReaderView.swift:408-412`), a warning for any view whose content churns under VoiceOver.
- On macOS 27 the paused text needs an `accessibilityRepresentation`, or VoiceOver reads it twice (`ReaderView.swift:425-448`).
- The playback controls are already a group, "Playback controls" (`PlaybackControlsView.swift:141`, label at line 261).

## Today's reader on the iPhone

- Book content is a `UITextView` that is one VoiceOver element, so one swipe passes the whole passage (FR48; `PhoneBookTextView.swift:124`).
- The spoken sentence has a yellow background at 35% (`PhoneBookTextView.swift:101`), moved once a second and scrolled to only when it leaves the view (`PhoneBookTextView.swift:249-285`, `PhonePassagePolicy.swift:39-48`).
- The highlight and the passage hold still while VoiceOver's focus is in the text, unless Follow in Braille is on, and for 5 seconds after a touch scroll; nothing is posted to VoiceOver (`PhoneBookTextView.swift:13-22`).
- It offers Listen from Here, page turns, and a Sentences rotor (`PhoneBookTextView.swift:406-499`).
- The screen reads Book content, the play row, then the grid (`PhoneReaderState.swift:50-75`); a container around the column would hide the UIKit views from VoiceOver (`PhoneReaderView.swift:133-134`).
- So the iPhone's text already serves VoiceOver; FR78's main gain is on the Mac, and for sighted readers on both.

## How the place reaches the screen

- Direct speech reports each word (`SpeechService.swift:2972-3004`); the engine path publishes a moved offset every 0.1 s (`SpeechService.swift:2623-2636`).
- The reader keeps the word's start, mapped back through the substitutions' offset map (`ReaderViewModel.swift:1168-1177`).
- The display refreshes at most once per 0.12 s, on the leading edge (`ReaderViewModel.swift:816`, `schedulePlaybackUIRefresh` at line 2119).
- An audiobook's place is its time at 10 characters a second (`ReaderViewModel.swift:814`), so the page serves text books only, as the user said.
- Sentence bounds come from `ReaderViewModel.sentenceStart` and `nextSentenceStart` (`ReaderViewModel+Navigation.swift:546-566`), which the iPhone uses (`PhonePassagePolicy.swift:126`); word bounds from `FineWords.forEachWord` (`FineWords.swift:79`).

## Two routes to the HTML

The generated route writes HTML from the chapter's Markdown in content.md, the text TextMouth reads aloud.
- `PlainTextExtractor` makes the reading text by one walk of cmark's tree, counting UTF-16 units as bytes arrive (`MarkdownParser.swift:131-586`).
- The writer is a second sink of that walk, not a second walk: it receives each run of text with its offset and each block's start and end.
- So the walk's fine rules (a cell's space, block separators, the carriage-return rule at lines 360-381, marker lines, depth limits) cannot drift between the text and the page.
- Raw HTML reads as nothing but markers (`MarkdownParser.swift:531-585`), so the writer drops it too: no markup from a book reaches the page.
- The reader may take its text from `ReadingTextCache` without parsing, so the page parses its one chapter again on demand, off the main actor, and checks that the walk's text equals the reader's chapter text.
- A mismatch is a bug: it is logged and the page says it cannot follow the speech, rather than follow it wrongly.

The original route serves the book's own document unchanged.
- TextMouth's script collects the DOM's text nodes, and Swift lines their words up with the chapter's by `FineWords` and `PatienceDiff` (`PatienceDiff.swift:55`), which already move saved places to a rebuilt text (T06, `PlaceRelocator.swift:3-7`).
- Words that do not line up get no highlight.
- A chapter that lines up poorly, as after Edit Text, is shown by the generated route, with the alignment's score in the debug log, so a regression shows in tests rather than hiding.

## What each route loses

The generated route loses what content.md has already lost (`HTMLToMarkdownConverter.swift:237-395`):
- table structure from HTML and EPUB books, where a row became a paragraph; Markdown books keep real tables, which cmark parses;
- named anchors, so links within the book have no targets, and footnotes stand where the converter put them;
- MathML, SVG, and figure markup, read as their text;
- the publisher's CSS;
- pictures, except where their bytes are still reachable, in EPUB and DAISY (`research/PICTURES-IN-EVERY-FORMAT-2026-11-30.md`);
- eBraille's own braille cells, since content.md holds the print.

The original route loses:
- what TextMouth adds or changes, such as picture descriptions and Edit Text's edits, which get no highlight;
- every format with no HTML inside.

## The route for each format

- EPUB: original from phase 3, generated until then.
- HTML books: original, with their links; their pictures are gone either way, since only the one file is kept.
- Web archives: original, serving the archive's own subresources.
  `WebArchiveReader` avoids WebKit today because the archive is untrusted and WebKit "would load the page's resources" (`WebArchiveReader.swift:10-16`); the lockdown below answers that.
- DAISY 2.02: original, since its text is XHTML; DAISY 3: generated, since DTBook is not HTML.
- eBraille: original in a later phase; its content documents must be XHTML ([eBraille 1.0](https://daisy.github.io/ebraille/published/1.0/)).
- Markdown, plain text, Word, RTF, ODT, Pages, PDF, MOBI, FB2, BRF, PEF, and the rest: generated.

## How much to render

- The unit is one chapter: most chapters hold tens of kilobytes of text and lay out in well under a second (estimate).
- A chapter can hold several megabytes, as a plain text book read as one chapter does, and VoiceOver walks every element of a page.
- So the page holds a window of whole blocks around the place, up to 200,000 characters (estimate: about three hours of speech at 180 words a minute).
- The window moves when the place passes three quarters of it, under the same focus rule as a new chapter.
- Links at its ends, "Previous part" and "Next part", move it by hand.
- A whole book in one page would cost layout time and memory for no gain.
- One printed page at a time works only for books with pages, and would change the page every minute or two; the chapter marks its page breaks instead (question 3).
- Memory: the Add from URL design puts a web content process at 100 to 300 MB, a figure it gives without a source; none was measured here, and the page exists only while shown.
- If the web content process ends, `webViewWebContentProcessDidTerminate` (macOS 10.11, iOS 9, SDK header) tells the app, which reloads the page.

## The offset map

- The writer returns the HTML and, for each text node in document order, its start and length in the chapter's reading text.
- Gaps between nodes are the walk's own separators: a blank line between blocks, a cell's space, a hard break's line feed.
- The map reaches TextMouth's script as a call argument after the load, so it never enters the document.
- The script pairs the map with the DOM's text nodes and checks every length; a mismatch is reported to Swift as a bug.
- To keep lengths exact, the writer puts no white space between tags and escapes only `&`, `<`, and `>`.
  It writes a carriage return as `&#13;`, since the HTML parser normalizes carriage returns to line feeds, which can change the length ([WHATWG](https://html.spec.whatwg.org/multipage/parsing.html#preprocessing-the-input-stream)).
- `XMLEscaping` drops the characters XML forbids (`XMLEscaping.swift:11-20`), which would shift every later offset; an HTML mode of it that keeps every character avoids a second escaper.
- Pictures become an image marked decorative, with their words (the alternative text or description that TextMouth reads) as a caption, so the words are highlighted as they are spoken and not read twice.
- Page markers become labelled page breaks with ids, outside the map; each block also gets an id, for Go to Spoken Passage and Go to Page.
- Each update sends four numbers, the sentence's and the word's bounds, and the script finds their nodes by binary search.

## Highlights

- The CSS Custom Highlight API paints ranges that "do not affect the underlying DOM structure" ([W3C](https://www.w3.org/TR/css-highlight-api-1/)), so no node or attribute changes as the word moves.
- WebKit added it in Safari 17.2 ([WebKit](https://webkit.org/blog/14787/webkit-features-in-safari-17-2/)); the Mac's target, 14.0 (`project.yml:4-5`), allows an older WebKit, so the script checks for `CSS.highlights` and paints nothing without it.
- `::highlight()` takes only properties "that do not affect layout": color, background color, text decoration, and text shadow ([CSS Pseudo-Elements 4](https://www.w3.org/TR/css-pseudo-4/)).
- So the sentence gets a light background, and the word a darker one with a thick underline, which tells them apart without color.
- The style sheet has light, dark, and higher-contrast forms, chosen by media queries ([Media Queries 5](https://www.w3.org/TR/mediaqueries-5/)).
- The specification says user agents "should make custom highlights available to assistive technologies" ([CSS WG draft](https://drafts.csswg.org/css-highlight-api-1/)); whether VoiceOver then says anything is a hand test.
- The other way, wrapping the spoken word in a span, changes the DOM several times a second under VoiceOver, the churn `ReaderView.swift:408-412` warns about.

## Scrolling and updates

- The page scrolls only when the sentence leaves the view, bringing its block to the nearest edge ([CSSOM View](https://drafts.csswg.org/cssom-view/#dom-element-scrollintoview)), and never within 5 seconds of the reader's own scroll, as on the iPhone.
- At most one script call goes per display refresh, 8 a second, and none when neither range moved; at 180 words a minute that is about 3 a second (estimate).
- Each call is one `callAsyncJavaScript` round trip and an asynchronous repaint ([CSS WG draft](https://drafts.csswg.org/css-highlight-api-1/), section 5.1), with no layout, well under a millisecond (estimate, measured in phase 0).
- During playback the page sends Swift nothing; its messages are the load check, link activations, and Listen from Here.

## What VoiceOver meets

- On the Mac a web view is a web area, whose role description in WebKit is "HTML content" ([WebKit](https://github.com/WebKit/WebKit/blob/main/Source/WebCore/platform/LocalizedStrings.cpp)).
- Its name is the document's `<title>` ([WebKit test](https://github.com/WebKit/WebKit/blob/main/LayoutTests/accessibility/mac/document-title-used-for-description-expected.txt)), so the page names its chapter there.
- An `aria-label` on the `html` element names it too ([WebKit test](https://github.com/WebKit/WebKit/blob/main/LayoutTests/accessibility/mac/html-with-aria-label-expected.txt)).
- VoiceOver starts interacting with it with VO-Shift-Down and stops with VO-Shift-Up ([Apple](https://support.apple.com/guide/voiceover/interaction-commands-cpvokys07/10/mac/27)).
- Inside, the rotor (VO-U) goes to the page's headings and links ([Apple](https://support.apple.com/guide/voiceover/voiceover-rotor-mchlp2719/10/mac/27)), and VO-A reads on from the cursor ([Apple](https://support.apple.com/guide/voiceover/web-commands-vo27972/10/mac/27)).
- On the iPhone each element is a swipe stop, and the rotor moves by headings, links, in-page links, landmarks, lines, and words ([Apple](https://support.apple.com/en-us/111796)).
- VoiceOver reads MathML on the web and can send it to a braille display in Nemeth or UEB ([Apple, an older guide](https://help.apple.com/ipod-touch/7/en.lproj/iphb89056596.html)).
- The gain over today's Mac text is structure to move by and text that stays put while the book plays.

## The spoken passage for VoiceOver

The user asked for "a special VO only label"; the choices weighed:
- The page's name: the document's title names the chapter, as above.
- `aria-current="location"` on the spoken block: "the current location within an environment or context", one element at a time ([WAI-ARIA 1.2](https://www.w3.org/TR/wai-aria-1.2/#aria-current)).
  It changes once a paragraph, not once a word; whether VoiceOver re-reads a block whose attribute changes under its cursor is a hand test.
- A visually hidden "Spoken now" element moved before the spoken block: rejected, since inserting nodes under VoiceOver's cursor is the churn to avoid.
- A live region: rejected; a polite one speaks "at the next graceful opportunity" ([WAI-ARIA 1.2](https://www.w3.org/TR/wai-aria-1.2/#aria-live)), over TextMouth's own voice, and TextMouth cannot tell when VoiceOver will speak (`research/SPEECH-MESSAGES-2026-12-03.md`).
- A custom rotor: not proposed, since its targets would be WebKit's elements, which TextMouth does not create.
- A command, Go to Spoken Passage, that focuses the spoken block, which has `tabindex="-1"` ([HTML](https://html.spec.whatwg.org/multipage/interaction.html#the-tabindex-attribute)).
  VoiceOver's cursor and keyboard focus are synchronized by default ([Apple](https://support.apple.com/guide/voiceover/cursor-tracking-and-wrapping-vo15534/10/mac/27)), so the cursor follows.

Recommended: the title, `aria-current`, and the command; Where Am I (W) stays the way to hear the place without entering the page.

## Never moving VoiceOver's cursor

- TextMouth never moves focus into or within the page by itself: not when a sentence is spoken, a chapter ends, or the window moves.
- While focus is in the page it holds still, neither scrolling nor changing chapter; the highlight still moves, since it changes nothing VoiceOver reads.
- The Mac can tell whether keyboard focus is in the web view, which by default is where VoiceOver's cursor is (Apple's cursor tracking page, above).
- The iPhone can watch `UIAccessibility.elementFocusedNotification` (iOS 9, `UIAccessibilityConstants.h:183`) and ask whether the focused element lies in the web view.
- When focus leaves the page it catches up: it scrolls to the sentence, or loads the chapter being spoken.
- A Follow in Braille switch, as on the iPhone, would let the page move under focus for braille readers who want it (question 9).

## Braille

- A display shows what VoiceOver's cursor is on, with several items by default, and pans along it ([Apple](https://support.apple.com/guide/voiceover/use-braille-displays-with-voiceover-vo15607/10/mac/27)).
- In the page that is a heading, a paragraph, or a cell, not a 20,000-character text.
- Since the page holds still under focus, the line under the reader's fingers never changes while the book plays.
- VoiceOver shows uncontracted braille unless contracted braille is chosen (same page); the page changes nothing there.
- Whether a display marks a highlight or `aria-current` in any way is unknown, and a hand test.
- eBraille's text is Unicode braille cells by recommendation ([eBraille 1.0](https://daisy.github.io/ebraille/published/1.0/)); how VoiceOver passes those characters to a display is unverified (question 16).

## Focus in and out, and on a switch

- Switching to Page while focus is in Book content puts focus in the page, on the spoken block; switching back puts it in the text area.
- With focus elsewhere, such as on Play, it stays there.
- A switch never leaves focus on a view that has gone, which drops VoiceOver to the window's top.
- On the iPhone the page screen opens with VoiceOver on the spoken block, and closing it returns focus to the control that opened it, as Book Actions' sheets do (`docs/user/reader-on-iphone.md`).
- `WKPreferences.tabFocusesLinks` is set off, so Tab passes links unless Option is held (SDK header); whether Tab leaves a web view in a SwiftUI window is a hand test.

## Keys inside the page

- The shortcut manager's local monitor sees each key first and counts only `NSTextView` and `NSTextField` as typing (`KeyboardShortcutManager.swift:576`, `795`), so Space, K, J, L, F, B, and W keep their reader meanings in the page.
- So Space plays and pauses instead of scrolling; arrow keys, Page Up, and Page Down still scroll, since no reader shortcut takes them alone.
- Command-plus and Command-minus stay speed (`KeyboardShortcut.swift:2196`), so the page has no zoom key.
- Forms in a book's own document are hidden by TextMouth's style sheet, so no field in the page takes the typing a letter shortcut would steal.
- VoiceOver's single-key Quick Nav (VO-Q) also uses letters, such as B ([Apple](https://support.apple.com/guide/voiceover/quick-nav-vo27943/10/mac/27)); which program gets B then was not tested.

## The Mac window

- Book content becomes Text, Page, or Hidden, in the same place between the info bar and the playback controls, so the window's VoiceOver order stays: header, info bar, content, Playback controls.
- Hidden leaves only the header, the bar, and the controls, a shorter window for a VoiceOver user who never reads the text area (question 2).
- The page has no wrapping group, so VoiceOver enters it in one step; if the hand test finds it unnamed, a labelled group is the fallback.
- The minimum window, 600 by 400 points (`BookReaderWindowView.swift:208`), fits the page as it fits the text.
- Sighted readers can select and copy in the page, as in the paused text area today.
- DR09, the text area that never scrolls to the place, stays open for Text; Page answers it.

## The iPhone screen

- In Book content's place, the page would turn one swipe stop into one per paragraph before Play, the crowding FR48 removed.
- So the page is a screen of its own, opened from Book Actions, with Skip backward, Play, Skip forward, and Done in a bar at the bottom (question 4).
- The bar is one VoiceOver group, as `UIAccessibilityContainerType.semanticGroup` allows (iOS 13, `UIAccessibilityConstants.h:234`).
- A four-finger tap near the bottom of the screen selects the last item on the screen, the bar's last control ([Apple](https://support.apple.com/guide/iphone/learn-voiceover-gestures-iph3e2e2281/ios)).
- The two-finger double tap already plays and pauses anywhere (`MagicTapWindow.swift:11`, `TextMouthAppDelegate.swift:116`).
- The page's font is WebKit's `-apple-system-body`, part of iOS Dynamic Type ([WebKit](https://webkit.org/blog/3709/using-the-system-font-in-web-content/)); whether it follows a size change at once is a hand test.

## Commands, setting, and memory

- A Book Content submenu in the View menu, with Text, Page, and Hidden as checked items.
- One key switches between Text and Page; Option-Command-R is free in every scope (`KeyboardShortcut.swift:1085-1096` and the defaults from line 2172), but many newer commands have no key (question 10).
- Go to Spoken Passage in the Navigate menu, with no key by default (question 11).
- The choice is one setting for all books, offered in Settings too (question 5).
- For an audiobook the items are disabled, and Book content shows as today.

## Security

- The page's scripts never run: `allowsContentJavaScript` is off, and WebKit still runs the app's own user scripts and calls (`WKWebpagePreferences.h`, macOS 11 and iOS 14).
- TextMouth's script runs in its own `WKContentWorld` ([Apple](https://developer.apple.com/documentation/webkit/wkcontentworld)), and its messages arrive through a handler added for that world alone.
- A `WKContentRuleList` blocks every load with a first rule on `.*`, and its second rule, `ignore-previous-rules`, lets the page's own scheme through, since rules apply in order ([WebKit](https://webkit.org/blog/3476/content-blockers-first-look/)).
  Whether rules match a custom scheme's URLs is a hosted test.
- No file URL is loaded: a `WKURLSchemeHandler` for `textmouth-page:` serves the generated page and the book's own files, from its package or its ZIP in memory, under `ArchiveEntryLimits.standard` (`ArchiveEntryReader.swift:27`), and refuses any path that leaves the book.
- WebKit raises an exception when a handler answers a task it has stopped (`WKURLSchemeTask.h`), so the handler tracks stopped tasks, and the test of that path runs only on GitHub, as crash probes must.
- A non-persistent data store keeps no cookies or storage ([Apple](https://developer.apple.com/documentation/webkit/wkwebsitedatastore/nonpersistent())).
- A link to a place in the page moves the page, a link to another of the book's documents loads it (phase 3), and an http, https, or mailto link opens the browser after a confirmation that names the host.
- Every other scheme, form submission, new window, and dropped file is refused by the navigation delegate.
- The web content process runs apart from the app and is "tightly sandboxed" ([WebKit](https://docs.webkit.org/Deep%20Dive/Architecture/WebKit2.html)), so even a picture from an untrusted book is decoded outside TextMouth.
- The Web Inspector stays off in Release builds (`isInspectable`, macOS 13.3 and iOS 16.4).
- The fetch rules of `research/ADD-FROM-URL-2026-11-29.md` are not repeated here; its script render (section 4) can share this configuration, with scripts on only where the user turned them on.
- eBraille forbids scripts in its content documents ([eBraille 1.0](https://daisy.github.io/ebraille/published/1.0/)), which fits this lockdown.

## Later users of the page

- Feed Info and Show Description… show a feed's or an item's text in a read-only text view (`FeedInfoSheet.swift:377`, `600`).
- `FeedText` also keeps the text as Markdown (`FeedItem.swift:450-458`), so the generated route renders it with no new sanitizer and no feed HTML in the page.
- Links in show notes then work, under the same confirmation; no place, highlight, or map is needed there (phase 4).
- eBraille (FMT40) suits the original route; cells or print is question 16.
- Add from URL's script render (FR67 phase 4), and the "Read with WebKit" wish from its questions, can reuse the configuration and the scheme handler.
- A PDF's own page layout would be PDFKit's job, not this page's.

## Platforms, size, and modules

- One implementation for both apps: `WKWebView` in an `NSViewRepresentable` and a `UIViewRepresentable` sharing one coordinator, one script, and the policies.
- SwiftUI's `WebView` and `WebPage` need macOS 26 and iOS 26 ([Apple](https://developer.apple.com/documentation/webkit/webkit-for-swiftui), [WWDC25](https://developer.apple.com/videos/play/wwdc2025/231/)); the Mac's target is 14.0, so `WKWebView` is needed anyway, and one path is less code than two.
- `WebPage`'s asynchronous scheme handler would remove the stopped-task trap, a reason to move once the Mac's target reaches 26.
- The WebKit calls of the lockdown and of an update type-check at macOS 14.0 and iOS 26.0 against the 27.2 SDKs, in a probe outside the repository.
- Size: the glue is about 2,100 lines, the script included, and about 150 KB of binary per app (estimates), far under the iPhone's 30 MB limit.
- The writer goes in `TextMouth/Parsers/`, which on `exp/modules` builds into `TextMouthParsers`, with no WebKit (`research/CLI-AND-MODULES-2026-12-03.md`).
- The web view, scheme handler, and script stay in the app with the views; the follow, window, and link policies are plain types both apps' tests reach, as `PhonePassagePolicy` is.

## Tests without a web view

- The writer's invariant for every chapter of every book in `TestData/` and for crafted Markdown: each node's text equals the reading text at its offset, and the walk's text equals `parseChapter`'s.
- Crafted cases: empty table cells, hard breaks, code blocks, carriage-return entities, emoji and other surrogate pairs, combining marks, right-to-left text, markers inside headings, depth limits, and text that spells HTML.
- Escaping: no book text opens a tag or an attribute, and the HTML parsed back with SwiftSoup gives the same node texts.
- The link policy, the scheme handler's path checks, the window choice, and the follow rules, as pure functions.
- The original route's alignment on the EPUB books in `TestData/`, with a floor on its score.
- The rule list's JSON, compiled by `WKContentRuleListStore`, which needs no web view.

## Hosted and iPhone interface tests

- A hosted Mac test loads a generated page in a `WKWebView` without a window and checks through TextMouth's script that the page's own inline script did not run, the map check passed, a remote image did not load, and `CSS.highlights` holds two ranges after an update.
- One web view serves the whole test class, since each costs a web content process, unmeasured, on an 8 GB Mac.
- The iPhone interface tests on GitHub open the page screen, find a heading of the chapter among the web view's elements, press Play and Done, and check where focus returns.
- No automated test can check what VoiceOver says, what a display shows, or whether VoiceOver's cursor stays put.

## Hand tests with VoiceOver and braille

On the Mac, with VoiceOver on and a braille display connected:
1. In a book with headings, with focus in Book content, choose Page: VoiceOver lands on the spoken paragraph; note what it calls the page.
2. Move by headings with the rotor and by paragraphs: each paragraph reads once, whole, on the display too.
3. Play, then read another paragraph with VoiceOver: the cursor and the display's line stay put while speech goes on.
4. Note whether VoiceOver says anything as the highlight or `aria-current` moves, and what it says on the spoken paragraph.
5. Let a chapter end with focus in the page: the page stays; leave it, and it moves to the new chapter.
6. From another paragraph, use Go to Spoken Passage: VoiceOver reads the spoken one.
7. Press Space, K, J, L, and W in the page: each does what it does elsewhere in the reader.
8. Activate a web link: a confirmation names the host, and Cancel leaves focus on the link.
9. Choose Text: focus returns to Book content, not the window's top.

On the iPhone, with VoiceOver: open the page from Book Actions, swipe through a few paragraphs, play with a two-finger double tap, reach the bar with a four-finger tap near the bottom, close with Done, and check focus returns to Book Actions.
Each test runs once more with VoiceOver off, for sight: the two highlights differ without color, in light and dark mode.

## Phases

Line counts are estimates and leave out tests; each phase translates its new lines into the 24 languages before its merge.
- Phase 0, VoiceOver first (about 500 lines): the writer with its invariant tests, and a Mac page behind a Settings switch marked as a preview, with the highlight, the focus rule, and the page's scripts and loads already off.
  The user gets a build to try with VoiceOver and a braille display before anything else is built; the hand tests decide phases 1 and 2, and the memory, load time, and update cost are measured.
- Phase 1, the Mac page (about 700 lines): Text, Page, and Hidden, the commands and setting, Go to Spoken Passage, `aria-current`, the window for huge chapters, the full lockdown, and web links with the confirmation.
  The user gets the page in every Mac reader for every text format.
- Phase 2, the iPhone screen (about 300 lines): the screen, its bar, VoiceOver focus from `UIAccessibility`, the reload after a process ends.
  The user gets the same page on the iPhone.
- Phase 3, the book's own markup (about 450 lines): EPUB, HTML, DAISY 2.02, and web archives, with the chapter-to-document map kept in this Mac's Caches folder as `ReadingTextCache` is, never in the package, plus the alignment and the book's internal links.
  XHTML is served as XHTML; a document that fails to parse falls back to the generated page with a line in the debug log.
  The user gets pictures, real tables, MathML, and footnote links.
- Phase 4, show notes (about 150 lines): Feed Info and Show Description… on both apps.
- Later: eBraille (FMT40), DAISY 3, a Mac Follow in Braille if wanted, and Add from URL's render.

## Questions on the page and its layout

1. On the Mac, should the page take Book content's place in the window, chosen from a menu, rather than appear in a second area beside the text?
   Recommended: in its place.
   Why: the window's VoiceOver order and the controls at the bottom stay as they are, and nothing is shown twice.
2. Should Book content offer Hidden beside Text and Page, leaving only the header, the info bar, and the controls?
   Recommended: yes.
   Why: a VoiceOver user who never reads the text area gets a shorter window to move through, for about 30 lines (estimate).
3. Should the page show the whole chapter, with its page breaks marked, or one printed page at a time in books that have pages?
   Recommended: the chapter.
   Why: a printed page changes every minute or two, each change moves the page under VoiceOver, and most books have no printed pages.
4. On the iPhone, should the page be a screen of its own, opened from Book Actions, rather than replace Book content?
   Recommended: a screen of its own.
   Why: in Book content's place it would put a swipe stop per paragraph before Play, the crowding FR48 removed.
5. Should the choice of Text, Page, or Hidden hold for all books, rather than be kept for each book?
   Recommended: for all books.
   Why: one setting is predictable and needs no new field in every book's records.
6. For EPUB and HTML books, should the page show the book's own markup when its text lines up with what TextMouth reads, and TextMouth's page otherwise?
   Recommended: yes, from phase 3.
   Why: only the book's own markup has its pictures, tables, MathML, and footnote links.
7. In the book's own markup, should the publisher's style sheets apply, or TextMouth's style alone?
   Recommended: TextMouth's style alone, at first.
   Why: a publisher's style can hide text that TextMouth reads aloud, and hidden text is gone for VoiceOver too.

## Questions on following speech and later work

8. Should both the sentence and the word be highlighted, the sentence with a light background and the word with a darker one and a thick underline?
   Recommended: yes, with a setting to turn the word's highlight off.
   Why: the word moves several times a second, which some sighted readers find distracting.
9. Should the Mac page hold still while VoiceOver's focus is in it, as the iPhone's Book content does, with a Follow in Braille switch on the Mac to let it move?
   Recommended: hold still, and add the switch only if you want it.
   Why: text that moves under VoiceOver's cursor is the problem the page is meant to end.
10. Should switching between Text and Page have a key, such as Option-Command-R, which TextMouth does not use today?
   Recommended: yes, Option-Command-R.
   Why: VoiceOver users switch from the keyboard, and a submenu takes several keys to reach.
11. Should Go to Spoken Passage, which moves VoiceOver to the paragraph being spoken, have a key by default?
   Recommended: no key, set in Shortcuts if wanted.
   Why: many newer commands have none, and Where Am I (W) already says the place.
12. Should the spoken paragraph carry `aria-current`, so VoiceOver can say it is the current one when you reach it, with no live region ever?
   Recommended: yes, if the hand test shows VoiceOver stays quiet as it moves; no live region.
   Why: a live region would talk over TextMouth's voice.
13. Should a link within the book move only the page and VoiceOver, leaving speech where it is, and should a web link ask before opening the browser?
   Recommended: yes to both.
   Why: reading a footnote should not move the book's place, and a book is third-party content.
14. Should activating a paragraph while the book is paused play from there, as Listen from Here does in the iPhone's Book content?
   Recommended: yes.
   Why: it is the one way from the page back to speech, and it matches the iPhone.
15. Should feed show notes and descriptions use the page, in a later phase?
   Recommended: yes, phase 4.
   Why: their links become usable, and the generated route needs no new HTML cleaning.
16. Should an eBraille book's page show its braille cells or the print TextMouth reads?
   Recommended: print first, cells later as a choice.
   Why: print is what is spoken and highlighted, and how VoiceOver shows braille characters on a display is unverified.

## What could not be verified

- What VoiceOver says on reaching an app's web view, and whether keyboard focus enters the web view when VoiceOver's cursor does.
- Whether VoiceOver speaks or shows anything when a custom highlight or `aria-current` changes.
- How a braille display shows a highlight, `aria-current`, or Unicode braille characters.
- Whether Tab leaves a `WKWebView` in a SwiftUI window, and where the iPhone's VoiceOver focus inside a web view is reported.
- Whether content rules match a custom scheme's URLs, and whether a scheme handler's response headers can carry a Content Security Policy.
- The web content process's memory, the load time of a 200,000-character page, and the cost of one update.
- Whether `-apple-system-body` follows a Dynamic Type change at once, and which program gets a letter when Quick Nav is on.

## Sources

- Apple, VoiceOver on the Mac:
  - [cursor tracking](https://support.apple.com/guide/voiceover/cursor-tracking-and-wrapping-vo15534/10/mac/27), [interaction](https://support.apple.com/guide/voiceover/interaction-commands-cpvokys07/10/mac/27);
  - [web commands](https://support.apple.com/guide/voiceover/web-commands-vo27972/10/mac/27), [rotor](https://support.apple.com/guide/voiceover/voiceover-rotor-mchlp2719/10/mac/27);
  - [Quick Nav](https://support.apple.com/guide/voiceover/quick-nav-vo27943/10/mac/27), [braille](https://support.apple.com/guide/voiceover/use-braille-displays-with-voiceover-vo15607/10/mac/27).
- Apple, iPhone: [gestures](https://support.apple.com/guide/iphone/learn-voiceover-gestures-iph3e2e2281/ios), [rotor](https://support.apple.com/en-us/111796), [math, an older guide](https://help.apple.com/ipod-touch/7/en.lproj/iphb89056596.html).
- Apple, WebKit:
  - [WKContentWorld](https://developer.apple.com/documentation/webkit/wkcontentworld), [WKURLSchemeHandler](https://developer.apple.com/documentation/webkit/wkurlschemehandler);
  - [allowsContentJavaScript](https://developer.apple.com/documentation/webkit/wkwebpagepreferences/allowscontentjavascript), [nonPersistent()](https://developer.apple.com/documentation/webkit/wkwebsitedatastore/nonpersistent());
  - [WebKit for SwiftUI](https://developer.apple.com/documentation/webkit/webkit-for-swiftui), [WWDC25 session 231](https://developer.apple.com/videos/play/wwdc2025/231/).
- The macOS 27.2 and iOS 27.2 SDKs' WebKit and UIKit headers and the `_WebKit_SwiftUI` interface, read on this Mac.
- W3C and WHATWG:
  - [CSS Custom Highlight API](https://www.w3.org/TR/css-highlight-api-1/) and [its draft](https://drafts.csswg.org/css-highlight-api-1/), [CSS Pseudo-Elements 4](https://www.w3.org/TR/css-pseudo-4/);
  - [Media Queries 5](https://www.w3.org/TR/mediaqueries-5/), [CSSOM View](https://drafts.csswg.org/cssom-view/#dom-element-scrollintoview), [WAI-ARIA 1.2](https://www.w3.org/TR/wai-aria-1.2/);
  - [HTML parsing](https://html.spec.whatwg.org/multipage/parsing.html#preprocessing-the-input-stream), [tabindex](https://html.spec.whatwg.org/multipage/interaction.html#the-tabindex-attribute).
- WebKit:
  - [Safari 17.2](https://webkit.org/blog/14787/webkit-features-in-safari-17-2/), [content blockers](https://webkit.org/blog/3476/content-blockers-first-look/), [system font](https://webkit.org/blog/3709/using-the-system-font-in-web-content/);
  - [process architecture](https://docs.webkit.org/Deep%20Dive/Architecture/WebKit2.html), [LocalizedStrings.cpp](https://github.com/WebKit/WebKit/blob/main/Source/WebCore/platform/LocalizedStrings.cpp), and the web area tests linked above.
- DAISY: [eBraille 1.0](https://daisy.github.io/ebraille/published/1.0/).
