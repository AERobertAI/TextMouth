# The formatted Book content
<!-- id: formatted-text; keys: FR78, Formatted Text, web view, WKWebView, generated view, rendered view; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Services/FormattedText/FormattedChapterWriter.swift, TextMouth/Views/Reader/FormattedTextLockdown.swift -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).
The formatted Book content (FR78) shows a text book's chapter as a page in a locked-down web view (WebKit's WKWebView), in Book content's place on both apps: a Mac reader window and the iPhone's reader.
It is a view of the reading text, which speech reads, so it never changes what is spoken.
The design is `research/RENDERED-VIEW-2026-12-06.md` and the plan `research/RENDERED-VIEW-BUILD-2026-12-07.md`; phases 0 and 1 are built.
What the person sees is in [Reader windows](../user/reader-windows.md#formatted-text-and-show-text-as) and [The reader on the iPhone](../user/reader-on-iphone.md#show-text-as).

## The choice of text
<!-- id: formatted-text-choice; keys: BookContentMode, Show Text As, Option-Command-R, textShown, bookContentMode, ReaderBookContent, audiobook; src: TextMouth/Models/BookContentMode.swift, TextMouth/Models/BookContentWording.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhoneReaderModel.swift -->

- `BookContentMode` is plain, formatted, or hidden.
  `SettingsViewModel.bookContentMode` holds the choice for every reader on a device, in the preference `bookContentMode`, which `ConfigService.AppConfig.Portability.localStoreKeys` keeps out of config.json: a Mac and an iPhone choose apart.
- An audiobook shows plain text whatever the choice (`shown(forAudiobook:)`).
  The Mac's switching key and the iPhone's button still answer, saying "Plain text".
- The Mac's `ReaderBookContent` (`ReaderView.swift`) draws the text shown and answers the four commands, each posted as a notification that `ReaderViewModel.acceptsCommand` routes to the reader of the window it came from.
  `ViewCommands` (`MenuCommands.swift`) is the View menu's Show Text As, disabled unless the focused window sets `readerShowsBookText`.
- The iPhone's `PhoneReaderView.bookText` draws the same three, and `PhoneReaderControls.textShown` shows plain text in place of formatted while the book loads or is locked.
  `PhoneReaderModel.showTextTheNextWay` is the button: `BookContentMode.next` cycles plain, formatted, hidden.
  While the text is hidden, `PhoneReaderControl.screen(timerRuns:textHidden:)` leaves Book content out and the button stays.
- A switch moves VoiceOver into the new text only if it was in the old one, and focus in a text that is hidden goes to Play, so focus never stays on a view that has gone.
- Speech never waits for the page: the reader tells the coordinator its place on `ReaderViewModel.spokenPlace` at each refresh.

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

## The lockdown
<!-- id: formatted-text-lockdown; keys: FormattedTextLockdown, content rule list, textmouth-page, scheme handler, WKContentRuleList, Content-Security-Policy, nonPersistent, FORMATTED_RULES_FAILED; src: TextMouth/Views/Reader/FormattedTextLockdown.swift, TextMouthProductionTests/FormattedTextLockdownTests.swift -->

- The page is served from memory by `FormattedTextSchemeHandler` under `textmouth-page:`, at one address.
  No file URL and no network address is ever loaded.
- The content rules block every load, then let that scheme through (`ignore-previous-rules`).
  They are compiled once for the app's life, before any page loads (`FormattedTextLockdown.ruleList`).
- The page's own policy allows nothing but its inline style.
  Its scripts never run (`allowsContentJavaScript` is off); TextMouth's script runs in a content world of its own, through a message handler added to that world alone.
- The data store is non-persistent: no cookies, storage, or cache.
- A link, a form, a redirect, and a new window are refused (`allowsNavigation`); web links are phase 4.
- Closed on failure: if the rules don't compile, no page loads, the view says "Formatted text can't be shown.", and the log says `FORMATTED_RULES_FAILED`.
  The rules are fixed text, so a failure is a bug, which a page loaded without them would hide.

## Following the speech
<!-- id: formatted-text-follow; keys: FormattedTextFollowPolicy, SpokenSentencePolicy, aria-current, CSS Custom Highlight, tm-sentence, maximumWindowLength, scroll; src: TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift, TextMouth/Services/SpokenSentencePolicy.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouthProductionTests/FormattedTextFollowTests.swift; status: planned; issues: FR78 -->

- The rule under all of them: nothing moves the text under VoiceOver.
  While focus is in the view it neither scrolls nor loads another chapter or window; the highlights still move, since they change nothing VoiceOver reads.
  There is no live region and no timer: the reader's own refresh drives each paint.
- The page paints two ranges with CSS Custom Highlight, the sentence and the word, and moves `aria-current="location"` to the sentence's block, the one change it makes to the page.
  The two look different without color, with a light, a dark, and a higher-contrast form.
- `FormattedTextFollowPolicy` holds the formatted text's rules on both apps.
  `SpokenSentencePolicy`, outside `TextMouth/Phone/`, holds the four shared with the iPhone's plain text: `highlightFollows`, `isTouchScrolling`, `touchQuietInterval` (5 seconds after a person's own scroll), and `spokenSentence`.
  It was moved there because the Mac must never reach into `Phone/` (`IOSBranchTests`).
- The sentence is sought only inside the block that holds the place.
  Otherwise a heading with no full stop would run on into the next paragraph, and text with no full stop (Chinese, Japanese, Hindi, Thai) would be rescanned to the chapter's end at every block.
- A chapter longer than `maximumWindowLength` (200,000 units) shows a window of whole paragraphs around the place (`VisibleTextWindowPolicy.bounds`), and loads another only when focus is outside the view.
  The size is an estimate from the design's probe; phase 0's measurements on GitHub (`FORMATTED_MEASURE`) loaded 1,000,000 units in about 170 ms with 49 MB in the web process, and 3,400,000 in about 520 ms with 131 MB.
- If the script finds a block whose text is not as long as the map says, the coordinator logs `FORMATTED_MAP_MISMATCH`: the highlights stop rather than paint the wrong words, and the view says "Formatted text can't follow the speech in this chapter."
- Planned (FR78): the setting that moves VoiceOver to the spoken paragraph, the one that plays from VoiceOver's place (`noteVoiceOverFocus` and `goToSpokenPassage` are its hooks), Previous part and Next part for long chapters, and a setting for how much of the book the page shows.

## Reloads and failures
<!-- id: formatted-text-reloads; keys: webViewWebContentProcessDidTerminate, FORMATTED_LOAD_FAILED, FORMATTED_SCRIPT_FAILED, dropPage, isLatest, web process, background; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouthProductionTests/FormattedTextScriptTests.swift -->

- The coordinator keeps one page: `shown` (chapter and window), the document, and whether its map held (`isReady`).
  A load that a later load replaced is cancelled and reports nothing (`isLatest`).
- A load that fails is a bug, since the page comes from memory: it logs `FORMATTED_LOAD_FAILED` and the view says "Formatted text can't be shown."
- When the page's web process ends (WebKit ends one that takes too much memory, and the iPhone's system ends one in the background), the coordinator loads the page again, and the view says it can't be shown only if the reloaded page's process ends again before it is ready.
  An end in the background only puts the reload off until the app is active, since it is the system's doing, never the page's.
- A script call that fails logs `FORMATTED_SCRIPT_FAILED`.
- The platform's view owns the line shown under the web view, and the coordinator publishes it as `problem` (`cannotFollow` or `cannotShow`).
  The messages are text in the view, not announcements.
- The coordinator lives as long as the view shows, so a switch to plain text ends the web view and its process; a new web process starts at each switch.

## Focus and VoiceOver
<!-- id: formatted-text-focus; keys: focusIsInView, focusBlock, ReaderControlsFocus, PhoneFormattedFocusWatcher, FORMATTED_FOCUS, blockAtPoint, double tap, Control-Tab; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift, TextMouth/ViewModels/ReaderViewModel+Commands.swift, TextMouth/Models/BookContentMode.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouthProductionTests/FormattedTextCommandsTests.swift; status: incomplete; issues: FR78 -->

- The coordinator moves focus only for a command of the person's: `focusSpokenBlock` (a switch that came from VoiceOver in the plain text), `focusLastOrSpokenBlock` (Control-Tab into the page), and `goToSpokenPassage`.
  A focused block is a block with `tabindex` that the script's `focusBlock` focuses; on the Mac, VoiceOver's cursor follows keyboard focus while VoiceOver Utility's "Synchronize keyboard focus and VoiceOver cursor" is on, as it is by default.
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
  `PhoneReaderModel.goToSpokenPassage` waits 0.35 seconds so the closing Book Actions menu doesn't take focus back, and only for the same book.
- Pressing a paragraph while the book is paused plays from its start: on the Mac a double click or VoiceOver's press, on the iPhone every click with VoiceOver on and a second tap within 0.4 seconds (an estimate) without it.
  On the iPhone it plays through `PhoneReaderModel.listen`, Listen from Here's way in, so the book counts as opened.
- Each iPhone reader has its own view and coordinator (`.id` of the reader), so a book that takes the screen's place never gets the last book's page.
- Unverified on a real iPhone with VoiceOver, so left to hand checks:
  - that `UIAccessibility.focusedElement` is readable inside web content, so the view holds still under VoiceOver, and that VoiceOver follows the page's `focus()` after a layout change, as Go to Spoken Passage needs;
  - what VoiceOver's double tap on a paragraph sends the page, the two-finger double tap in the text, and the swipes from the text to Play.
- On the Mac the view knows only where the keyboard is, so with "Synchronize keyboard focus and VoiceOver cursor" off it may scroll under VoiceOver, and Control-Tab after VoiceOver was moved to Play by hand goes to Play again, since the web view keeps the keyboard; neither is checked by hand.
- Control-Tab into the plain text moves VoiceOver only (`@AccessibilityFocusState`); with VoiceOver off it does nothing there, since the plain text is no Tab stop.
