# Web links and a text of its own in the formatted text
<!-- id: formatted-text-phase-4; keys: FR78 phase 4, web links, feed notes, show notes, formatted text; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Services/FormattedText/FormattedTextLinkPolicy.swift, TextMouth/Services/FormattedText/FormattedNotes.swift -->

Part of [The formatted Book content](formatted-text.md), which holds the lockdown these sections work under, the writers, and the focus rules.
Phase 4 of FR78 made a web link in a book's text a link of the page, and gave the feed sheets' text the same page; phase 5 added the links within a book's own document, and Go Back from them.
What the person sees is in [Reader windows](../user/reader-windows.md#web-links-in-formatted-text), [The reader on the iPhone](../user/reader-on-iphone.md#web-links-in-formatted-text), and [Feed commands](../user/feed-commands.md#feed-settings-and-show-description-as-formatted-text).

## Web links
<!-- id: formatted-text-links; keys: FormattedTextLinkPolicy, WebLinkOpener, linkQuestion, linkPressed, openAskedLink, mailto, linkfocus, VOPROBE formatted-links; src: TextMouth/Services/FormattedText/FormattedTextLinkPolicy.swift, TextMouth/Views/Reader/FormattedTextLinks.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/Services/FormattedText/FormattedMarkdownWriter.swift, TextMouth/Models/BookContentWording.swift, TextMouthProductionTests/FormattedTextLinkTests.swift, TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift -->

- `FormattedTextLinkPolicy.webLink(to:)` is the one rule of what a web link is: an `http` or `https` address with a host, or a `mailto` address with an `@` in its addressee.
  Every other destination is nil and stays text: none, a relative address, a file, a script, `data`, the app's own scheme, one with a control or format character, a host over 253 characters, an addressee over 254.
- The rule is applied twice, so nothing the page holds is trusted.
  `FormattedMarkdownWriter` wraps a web or mail link's words in an `a` with the checked address (`url.absoluteString`, escaped), keeping the block's text, id and map entry.
  `linkPressed(_:)` reads the address of a pressed link again.
- The question names what is opened.
  For a web address it is the host as sent: `encodedHost`, lowercase, so a name in another script is its ASCII form ("xn--…"), which cannot pass for a name it only looks like, and never the user name and password an address may put before its host.
  For a mail link it is the addressee, checked after its percent escapes are undone: a `%0A` or a `%E2%80%AE` (a right-to-left override) would otherwise put a line break or a turned-around word into the question.
  The words are `BookContentWording.openWebLinkQuestion(host:)` and `openMailLinkQuestion(address:)`.
- `webView(_:decidePolicyFor:)` cancels every navigation but the view's own load, so the view never goes anywhere, and hands the address of a `.linkActivated` one to `linkPressed(_:)`.
  A press while a question is shown is passed over.
  With the setting on (`Links.asksFirst`) the link becomes `linkQuestion`; with it off, `Links.open` opens it at once.
- The alert is `formattedTextLinkQuestion(of:)`, on both apps: Cancel comes first and has Return and Escape, and Open has no key.
  The Mac's is [`alertWithSafeKeys`](state/windows-sheets.md#escape-in-mac-sheets), whose action holds the link.
  The iPhone's is a `UIAlertController` (`ask(onPhoneAbout:)`), whose Cancel is both its cancel action and its preferred one: SwiftUI's alert sometimes stayed up on Return.
  It comes up only while its page is on the screen in front, a button acts only while the question is still about its link, and it closes with the page.
  So Open opens the link the alert was shown for (`openAskedLink(_:)`), and `endLinkQuestion()` ends the question for Cancel, Escape, or the alert going away.
  On the Mac, SwiftUI sets `isPresented` to false as a button is pressed, in an order it does not document; before the check's fix Open read `linkQuestion` back and could open nothing.
- The repeat guard (`isRepeatedPress`, 1 second, a guess) applies only while the question is off: the second click of a double click on a link just opened is passed over.
  Before the check's fix it applied after Cancel too, so a press soon after Cancel was thrown away without a word.
- `Links` is the seam: `asksFirst` and `open`.
  A reader's coordinator reads the setting from its `SettingsViewModel` (`follow`), and the feed sheets from the preference (`FormattedTextLinkPolicy.asksFirstKey`).
  `WebLinkOpener.open` is `NSWorkspace.shared.open` or `UIApplication.shared.open`.
  In a process that hosts a test bundle it opens nothing and logs `FORMATTED_LINK_NOT_OPENED`, with no address; tests hand in a recorder.
- The script posts `linkfocus` after `focus` when focus is on a link, which sets `linkHasFocus`, so Return is the page's and presses the link (see [Parts of a long chapter](formatted-text.md#parts-of-a-long-chapter)).
  A click on a link inside a block presses the link and never plays from the block.
- The iPhone's VoiceOver run on GitHub (run 48279232577, iPhone 17, iOS 27.2), made while the alert was SwiftUI's, double-tapped a link and read the question:
  - `VOPROBE formatted-links moveForward 4 0.53 s: spoke "the harbour site Link"`;
  - `VOPROBE formatted-links question shown true, titled "Open example.com in your browser?"`;
  - `VOPROBE formatted-links moveForward 1 0.79 s: spoke "Open example.com in your browser?"`, then `moveForward 2 0.56 s: spoke "Cancel Button"`;
  - after a double tap on Cancel, `question closed true, TextMouth in front true`.
- After Cancel in the iPhone's question, `cancelLinkQuestion()` gives the page's focus back to the link while VoiceOver runs (`focus(.link)`, as Go Back does).
  By itself VoiceOver came back to the words before the link, in 4 of 4 tries; with this it was on the link in 10 of 10, and said it within 0.3 seconds (GitHub's iPhone simulator, iOS 27.2).
  VoiceOver is outside the text while the alert is up, so `follow()` holds the page while `linkQuestion` is set, and for five seconds after (`endLinkQuestion`).
  The page tells each pressed link's number (`link`), its place among the page's links, on TextMouth's own pages too; a load forgets it (`askedLink`).
- Nobody has heard the Mac's links.
  That a right click on a Mac link shows no menu is the check's reading of WebKit, not run.

## Links within the book
<!-- id: formatted-text-book-links; keys: bookLinkPressed, LinkReturn, returnToLink, hasFormattedLinkReturn, pressedLink, Go Back, footnote link, contents page; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/ViewModels/ReaderViewModel+Bookmarks.swift, TextMouth/ViewModels/ReaderViewModel.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouthProductionTests/FormattedTextOwnMarkupTests.swift, TextMouth/Services/FormattedText/FormattedMarkdownWriter.swift, TextMouth/Services/FormattedText/FormattedChapterWriter.swift, TextMouth/Models/BookContentWording.swift, TextMouthProductionTests/MarkdownFootnoteTests.swift -->

Phase 5: a link of a book's own document ([A book's own document](formatted-text-own.md)) keeps its place in the book, as `textmouth-page://book/own/<path>#<place>`.
- The view cancels the link's navigation like any other; `linkPressed(_:)` hands an address in the book (`bookPath(of:)`) and its fragment to `bookLinkPressed(path:anchor:)`, and every other address to the web link rules above.
- The script posts `link` with the pressed link's number before the navigation, so the coordinator knows which link it was (`pressedLink`, if the navigation comes within 2 seconds).
- A place in the document shown is the page's to find (`goToAnchor`): by id or name, it is scrolled to, and focus goes to the block that holds it or the first after it.
  Where words right in the body make all of it a block, focus goes to the block inside it that has the place's first words.
  `#`, and `#top` where nothing has that name, are the page's beginning, as in HTML.
  A place on another page of the book, or in a part of the document read as another chapter, is shown there (`turnPage`, `showChapter`), and one the document does not hold goes nowhere.
- Another file is shown as the chapter read from it (`chapterIndex(forDocument:of:)`), with focus at the place once it is set up; a file that is no one chapter's (a picture, a document outside the reading order, one several chapters share) goes nowhere.
- On TextMouth's page, `FormattedMarkdownWriter` writes each Markdown mark as a `doc-noteref` link with the same localized name as an EPUB footnote (`BookContentWording.footnoteLink`).
  The raised number is outside the text map and `selectedWords` omits it when exporting a selection.
  The script posts the pressed link's index, cancels navigation and posts the note number (`note`).
  The coordinator looks up that number in `FormattedChapter.notes` and focuses the note's words, even on another page or in another chapter.
- Speech never moves, and the view holds still after the move as after the person's own scroll (`lastScroll`).
  With Play from VoiceOver's place on, Play then starts at the paragraph VoiceOver landed on, as anywhere in the formatted text.
- `LinkReturn` keeps the chapter, the link's index on the page, the text shown then (`window`), and the offset of the focused block or the start of that text.
  Go Back can then return to the right mark even when several lead to one note.
  It shows that very window again: a part of a long chapter cut around the link holds other links, so the index would name another.
  `linkReturnChanged` sets `ReaderViewModel.hasFormattedLinkReturn`.
- Go Back and the Return button (`goBack` and `returnToSavedPosition`) try the link first (`returnToFormattedLink`).
  `returnToLink` shows the link's chapter again if another is shown, and puts focus on the link (`focusLink`), or on that block when the link's number is not known.
  Speech does not move, and nothing is announced: VoiceOver reads the link.
- Only the latest jump returns: a jump that moves speech (`savePositionForReturn`) forgets the link, and Go Back returns speech as before.
  After a return to a link, Go Back returns speech to where its last jump began, if it has one.
- The Mac's toolbar shows the Return button while either return is held; the iPhone's Return to Previous Position, always in the grid, goes through the same `goBack`.
- After a press that finds no place, VoiceOver says so (`sayLinkLeadsNowhere`, B351).

## A text of its own
<!-- id: formatted-text-notes; keys: FormattedNotes, FormattedNotesArea, showText, focusFirstBlock, isBookContent, descriptionNotes, FEED_NOTES_KEYS, show notes; src: TextMouth/Services/FormattedText/FormattedNotes.swift, TextMouth/Views/Reader/FormattedNotesArea.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift, TextMouth/Views/Feeds/FeedInfoSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedInfoSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedItemDescriptionSheet.swift, TextMouthProductionTests/FeedShowNotesFormattedTests.swift -->

- A feed's description (Feed Settings) and an item's text (Show Description…) are shown by `FormattedNotesArea` on both apps, in place of the read-only text areas.
  It is the reader's web view and coordinator with no reader and no book.
- `FormattedNotes.Source` holds the notes' Markdown (`FeedText.markdown`), their plain text, and the name VoiceOver gives the web area ("Description of …", `FeedWording.descriptionTextLabel`), from `Feed.descriptionNotes` and `FeedItemDescription.notes`.
  `FormattedNotes.load` reads it off the main actor with the walk every book's Markdown is read by (`parseChapterWithStructure`).
  It shows the plain text, with no structure, when the Markdown is missing, reads as nothing, or does not parse.
- The page is written by `FormattedMarkdownWriter` from the walk's reading text and structure alone, so no feed HTML reaches it: the walk leaves HTML out, and a link's words stay in their block and in the map.
- `showText(_:structure:name:)` gives the coordinator a reader whose chapter is the text, with no place: nothing is highlighted, no block is current, and pressing a paragraph plays nothing.
  A text too long for one window gets the part buttons as a chapter does.
- `FormattedNotesArea` writes the page again whenever its notes change (a feed refreshed under an open Feed Settings).
  With `takesFocus`, which Show Description… sets, it asks once for focus `focusDelay` (0.2 seconds) after the text appears.
  `focusFirstBlock()` then lands on the first paragraph once the page is ready, and is dropped by B57's rules if the person moved; the text area took focus sooner.
- The iPhone's notes are `PhoneFormattedTextView(isBookContent: false)`: the reader's watcher of where VoiceOver is, with no registration as Book content in `PhoneFocusRegistry` and no count of the book as read.
  Its `takeKeyboardFocus` asks for [VoiceOver to land on the web view](state/voiceover-landing.md#where-voiceover-lands).
  A landing on a paragraph inside the view counts, so the app leaves the paragraph alone.
  A copy of the view without the watcher pulled VoiceOver back after the person had moved on; the check removed it, and no test can show that off a device.
- Return and Escape in Show Description…, by the code: the sheet's Close is the default action, and Escape is a `SilentKeyEquivalent`.
  The app's key monitor leaves Return to the page while a link has focus (`pageTakesReturn`), so Return asks about the link, and presses Close anywhere else.
  A hosted test window is never key, so the tests assert the keys with the keyboard outside the text.
  From the text they only print `FEED_NOTES_KEYS from_text taken=… closed=…`, which the check's run reported as `taken=true closed=true`; nobody has pressed the keys in the text by hand.
