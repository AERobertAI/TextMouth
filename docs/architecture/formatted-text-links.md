# Web links and a text of its own in the formatted text
<!-- id: formatted-text-phase-4; keys: FR78 phase 4, web links, feed notes, show notes, formatted text; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Services/FormattedText/FormattedTextLinkPolicy.swift, TextMouth/Services/FormattedText/FormattedNotes.swift -->

Part of [The formatted Book content](formatted-text.md), which holds the lockdown these sections work under, the writers, and the focus rules.
Phase 4 of FR78 made a web link in a book's text a link of the page, and gave the feed sheets' text the same page.
What the person sees is in [Reader windows](../user/reader-windows.md#web-links-in-formatted-text), [The reader on the iPhone](../user/reader-on-iphone.md#web-links-in-formatted-text), and [Feed commands](../user/feed-commands.md#feed-info-and-show-description-as-formatted-text).

## Web links
<!-- id: formatted-text-links; keys: FormattedTextLinkPolicy, WebLinkOpener, linkQuestion, linkPressed, openAskedLink, mailto, linkfocus, VOPROBE formatted-links; src: TextMouth/Services/FormattedText/FormattedTextLinkPolicy.swift, TextMouth/Views/Reader/FormattedTextLinks.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/Services/FormattedText/FormattedMarkdownWriter.swift, TextMouth/Models/BookContentWording.swift, TextMouthProductionTests/FormattedTextLinkTests.swift, TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift; status: incomplete; issues: FU46 -->

- `FormattedTextLinkPolicy.webLink(to:)` is the one rule of what a web link is: an `http` or `https` address with a host, or a `mailto` address with an `@` in its addressee.
  Every other destination is nil and stays text: none, a relative address, a file, a script, `data`, the app's own scheme, one with a control or format character, a host over 253 characters, an addressee over 254.
- The rule is applied twice, so nothing the page holds is trusted.
  `FormattedMarkdownWriter` writes only a web link as an `a` with its address as the rule reads it (`url.absoluteString`, escaped), around its own text inside its block; the block's text, id, and map entry are as without it.
  `linkPressed(_:)` reads the address of a pressed link again.
- The question names what is opened.
  For a web address it is the host as sent: `encodedHost`, lowercase, so a name in another script is its ASCII form ("xn--…"), which cannot pass for a name it only looks like, and never the user name and password an address may put before its host.
  For a mail link it is the addressee, checked after its percent escapes are undone: a `%0A` or a `%E2%80%AE` (a right-to-left override) would otherwise put a line break or a turned-around word into the question.
  The words are `BookContentWording.openWebLinkQuestion(host:)` and `openMailLinkQuestion(address:)`.
- `webView(_:decidePolicyFor:)` cancels every navigation but the view's own load, so the view never goes anywhere, and hands the address of a `.linkActivated` one to `linkPressed(_:)`.
  A press while a question is shown is passed over.
  With the setting on (`Links.asksFirst`) the link becomes `linkQuestion`; with it off, `Links.open` opens it at once.
- The alert is `formattedTextLinkQuestion(of:)`, on both apps: Cancel first and the default button (Return), Escape cancels, and Open has no key.
  Its `presenting:` hands Open the link the alert was shown for (`openAskedLink(_:)`), and `endLinkQuestion()` ends the question for Cancel, Escape, or the alert going away.
  SwiftUI sets `isPresented` to false as a button is pressed, in an order it does not document; before the check's fix Open read `linkQuestion` back and could open nothing.
- The repeat guard (`isRepeatedPress`, 1 second, a guess) applies only while the question is off: the second click of a double click on a link just opened is passed over.
  Before the check's fix it applied after Cancel too, so a press soon after Cancel was thrown away without a word.
- `Links` is the seam: `asksFirst` and `open`.
  A reader's coordinator reads the setting from its `SettingsViewModel` (`follow`), and the feed sheets from the preference (`FormattedTextLinkPolicy.asksFirstKey`).
  `WebLinkOpener.open` is `NSWorkspace.shared.open` or `UIApplication.shared.open`.
  In a process that hosts a test bundle it opens nothing and logs `FORMATTED_LINK_NOT_OPENED`, with no address; tests hand in a recorder.
- The script posts `linkfocus` after `focus` when focus is on a link, which sets `linkHasFocus`, so Return is the page's and presses the link (see [Parts of a long chapter](formatted-text.md#parts-of-a-long-chapter)).
  A click on a link inside a block presses the link and never plays from the block.
- The iPhone's VoiceOver run on GitHub (run 48279232577, iPhone 17, iOS 27.2) double-tapped a link and read the question:
  - `VOPROBE formatted-links moveForward 4 0.53 s: spoke "the harbour site Link"`;
  - `VOPROBE formatted-links question shown true, titled "Open example.com in your browser?"`;
  - `VOPROBE formatted-links moveForward 1 0.79 s: spoke "Open example.com in your browser?"`, then `moveForward 2 0.56 s: spoke "Cancel Button"`;
  - after a double tap on Cancel, `question closed true, TextMouth in front true`.
- Left (FU46): after Cancel, VoiceOver is back in the text but on the word before the link.
  The run's lines: `currentSpeech after Cancel 0.01 s: spoke "Read"`, then `moveBackward to read VoiceOver's place 1 0.52 s: spoke "Links sample opens here."`
  Nobody has heard the Mac's links.
  That a right click on a Mac link shows no menu is the check's reading of WebKit, not run.

## A text of its own
<!-- id: formatted-text-notes; keys: FormattedNotes, FormattedNotesArea, showText, focusFirstBlock, isBookContent, descriptionNotes, FEED_NOTES_KEYS, show notes; src: TextMouth/Services/FormattedText/FormattedNotes.swift, TextMouth/Views/Reader/FormattedNotesArea.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift, TextMouth/Views/Feeds/FeedInfoSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedInfoSheet.swift, TextMouth/Platform/iOS/Views/Feeds/PhoneFeedItemDescriptionSheet.swift, TextMouthProductionTests/FeedShowNotesFormattedTests.swift; status: incomplete; issues: FU46 -->

- A feed's description (Feed Info) and an item's text (Show Description…) are shown by `FormattedNotesArea` on both apps, in place of the read-only text areas.
  It is the reader's web view and coordinator with no reader and no book.
- `FormattedNotes.Source` holds the notes' Markdown (`FeedText.markdown`), their plain text, and the name VoiceOver gives the web area ("Description of …", `FeedWording.descriptionTextLabel`), from `Feed.descriptionNotes` and `FeedItemDescription.notes`.
  `FormattedNotes.load` reads it off the main actor with the walk every book's Markdown is read by (`parseChapterWithStructure`).
  It shows the plain text, with no structure, when the Markdown is missing, reads as nothing, or does not parse.
- The page is written by `FormattedMarkdownWriter` from the walk's reading text and structure alone, so no feed HTML reaches it: the walk leaves HTML out, and a link's words stay in their block and in the map.
- `showText(_:structure:name:)` gives the coordinator a reader whose chapter is the text, with no place: nothing is highlighted, no block is current, and pressing a paragraph plays nothing.
  A text too long for one window gets the part buttons as a chapter does.
- `FormattedNotesArea` writes the page again whenever its notes change (a feed refreshed under an open Feed Info).
  With `takesFocus`, which Show Description… sets, it asks once for focus `focusDelay` (0.2 seconds) after the text appears.
  `focusFirstBlock()` then lands on the first paragraph once the page is ready, and is dropped by B57's rules if the person moved; the text area took focus sooner.
- The iPhone's notes are `PhoneFormattedTextView(isBookContent: false)`: the reader's watcher of where VoiceOver is, with no registration as Book content in `PhoneFocusRegistry` and no count of the book as read.
  Its `takeKeyboardFocus` posts a screen change to the web view.
  A copy of the view without the watcher pulled VoiceOver back after the person had moved on; the check removed it, and no test can show that off a device (FU46).
- Return and Escape in Show Description…, by the code: the sheet's Close is the default action, and Escape is a `SilentKeyEquivalent`.
  The app's key monitor leaves Return to the page while a link has focus (`pageTakesReturn`), so Return asks about the link, and presses Close anywhere else.
  A hosted test window is never key, so the tests assert the keys with the keyboard outside the text.
  From the text they only print `FEED_NOTES_KEYS from_text taken=… closed=…`, which the check's run reported as `taken=true closed=true`; nobody has pressed the keys in the text by hand.
