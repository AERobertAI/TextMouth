# The reader on the iPhone
<!-- id: reader-on-iphone; keys: iPhone reader, Book content, Book Actions, Sleep Timer, Go To, skip buttons, long press, VoiceOver order; src: TextMouth/Phone/PhoneReaderState.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhonePassagePolicy.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift -->

Part of [TextMouth's documentation](../../README.md).
The Mac's reader windows are in [Reader windows](reader-windows.md); this page says how the iPhone's reader is laid out and what VoiceOver reads there.

## What VoiceOver passes, in order
<!-- id: iphone-reader-order; keys: swipe order, controls, Book Actions, skips hidden, timer under Play; src: TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Platform/iOS/App/PhoneShortcuts.swift, TextMouth/Phone/PhoneReaderState.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Platform/iOS/Views/Reader/PhoneHeadingsSheet.swift, TextMouth/Phone/PhoneHeadingsModel.swift -->

VoiceOver goes to Play once the book's controls are ready.
Headings opens on the current heading or, if absent, the first.
Current Heading, after Back to Book, returns the list and VoiceOver to it, as does Control-C on a keyboard.
Choose [Skip Section](reader-book-end.md#sections-you-skip) in a row's Actions rotor or context menu.
VoiceOver says "Skipped" on that heading and each subheading.
Include Section on any of them restores and names the whole section.
If you used the Headings button, closing the sheet takes you back to it.

If you start at Back and swipe past the title, VoiceOver passes these, one swipe each:

- Only while the book's audio [is being converted](reader-speech-problems.md#audio-that-must-be-converted-before-it-plays): Converting Audio, with the percentage, and Cancel.
- Book content.
- Skip backward, Play, and Skip forward.
- The Sleep Timer, only while a timer runs: its value is the time left.
- Where Am I?, Navigation unit, and Speed.
- Add bookmark, Bookmarks, and Headings.
- Go To, Return, and Book Actions.
- Previous in Folder and Next in Folder.
- Previous in Reading List and Next in Reading List, only for a book opened from the Reading List.
- Show text as, and after it Show text by while formatted text shows a book with page numbers.
- Only while the file of the book isn't on this iPhone: "This book's file isn't on this iPhone" and what follows from it (see [A text book without its file](syncing-your-library.md#a-text-book-without-its-file)).

Swipe up on Play for Skip forward or down for Skip backward.
Each has its own unit, so you can go forward 30 seconds and back 10, or move by heading in either direction.
The lock screen, Control Center, and AirPods use the same two units.
In Settings, under Navigation, "Navigation unit for text books" and "Navigation unit for audiobooks" each open a sheet with Skip Forward and Skip Backward, then a heading "Second skip" with a second Skip Forward and Skip Backward, 30 seconds each until you choose, and Done.
The second pair applies to every book of that kind, and has no choice per book.
A skip button's VoiceOver actions include the second step, and touching and holding the button opens a menu with it.
On a keyboard, add Shift to a skip shortcut for the second step, unless that combination already has a shortcut of its own.
When you change a step while VoiceOver is on its button, it says the new step, and for the second pair it begins "Second skip".
Settings has a switch, Hide skip buttons from VoiceOver, which is off; turn it on and VoiceOver passes over the skips, which stay for touch, Voice Control, and Switch Control.

## Moving to another book
<!-- id: iphone-reader-moving-to-another-book; keys: Next in Folder, Previous in Folder, Next in Reading List, Previous in Reading List, Starting, Opening, in place; src: TextMouth/Phone/PhoneReaderState.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Phone/PhoneSession.swift, TextMouth/ViewModels/ReaderViewModel+BookMoves.swift, TextMouth/ViewModels/ReaderViewModel+SleepTimerHandOver.swift -->

Previous in Folder and Next in Folder are the Mac's commands of those names, and go to the same book, by the same rules (see [Next in Folder and Previous in Folder](reader-book-end.md#next-in-folder-and-previous-in-folder)).
A book opened from the Reading List also has Previous in Reading List and Next in Reading List, whose value says where the book stands, as in "Next in Reading List, Reading list, book 3 of 12, button" (see [The Reading List](reader-book-end.md#the-reading-list)).

- The book moved to shows on the same screen in place of the book you leave, and VoiceOver's focus stays on the button you pressed, so pressing it again goes one further.
- If you open another book during a phone call, neither book starts when the call ends.
  Press Play when you're ready.
- VoiceOver says which book, once: "Starting: Dune" from a book that was playing, which then plays, or "Opening: Dune" from one that wasn't.
- With no book that way nothing changes, and VoiceOver says why, as in "No more books in folder." or "No next book in the reading list."
- The book you leave is saved at its place and closed, and its row in the Library shows that place.
  If its Bookmarks, Headings, Go To, or Search in Book is open as the next book starts, the sheet closes; a bookmark's note stays open until you finish it.
- A running sleep timer goes on with the move, as on the Mac, and with a book you open from the Library once it plays.
  If you leave that book unplayed, the timer stays with the book still open.
  A timer that already fades the sound out ends as the other book plays, and VoiceOver says so.
- Back, pressed before the book moved to has played or been moved in, closes that book too, and the Continue row names the book you left.
  Two books stay open through Back all the same: one about to play, since VoiceOver said that it is starting or you pressed Play while it loads, and one that a running sleep timer went to, when no other book is open, since closing it would stop the timer.
- A press of Play made while a book still loads, downloads, or asks for its password plays the book once it is ready, up to 20 minutes later.
  The press is dropped when you open or move to another book first, when the download fails or you cancel it, when you start a recording, and when a sleep timer runs out or begins to fade out.
  Back from the password question drops it too.

The iPhone has no Open the next book in, and the Mac's choices, the Playback tab's and a feed's or folder's own, have no effect there.
An iPhone app shows one reader's screen and has no windows to choose between, so the next book always shows in place.

## Book content
<!-- id: iphone-reader-book-content; keys: text area, highlight, follow, scroll; src: TextMouth/Phone/PhonePassagePolicy.swift, TextMouth/Platform/iOS/Views/Reader/PhoneBookTextView.swift, TextMouth/ViewModels/ReaderViewModel+Transcript.swift -->

Book content is one element holding the passage at the reading place, so one swipe passes the whole text.
The passage begins with the sentence just spoken, and with a heading only while the place is in it.
VoiceOver's rotor moves through it by line, word, and character, and its Sentences rotor by the rules of [Skip by sentence](reader-windows.md#skip-by-sentence-by-paragraph-and-by-seconds).
It is the main area of the screen, about twelve lines by default (see [Book content height](reader-settings-on-iphone.md#under-reading)) and never more than 55% of the height, so Play is on the first screen at any text size.
For an audiobook it holds the transcript, once there is one, from the sentence being heard.

- With the book paused, a double tap on the text plays from where a braille display's routing key or the Sentences rotor last put you in it, or else from its start.
- A three-finger swipe turns a page, and with the book paused the place moves with it.
  In a transcript, both go to the time the sentence there was heard.
- The sentence being spoken has a yellow background, for sight; it changes nothing VoiceOver reads and moves no focus.
- While the book plays, the highlight moves with the speech once a second and the text scrolls to keep it in view.
  It holds still while VoiceOver's focus is in the text, unless Move VoiceOver to the spoken paragraph is on (see [the reader's settings](reader-settings-on-iphone.md)), and for 5 seconds after you scroll the text with a finger.
- While the book plays, a new passage replaces the text about every 10 seconds, under the same rules.
- A text changed while the book is open, as by Edit Text… or a cleanup of its transcript, shows at once, or, while VoiceOver's focus is in the text, as soon as it leaves.


## Book Actions and the Sleep Timer
<!-- id: iphone-reader-book-actions; keys: menu, Search in Book, Voice, Book Info, Export, Speak Info, Edit Text…, focus; src: TextMouth/Phone/PhoneImportWording.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhoneControlDescription.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Phone/PhoneReaderState.swift, TextMouth/Platform/iOS/Views/Reader/PhoneSearchSheet.swift, TextMouth/Models/BookSearchTiming.swift -->

- Book Actions is a menu: double tap it, then choose Search in Book, Sleep Timer, Book Settings, or Export this book.
  Each opens its sheet, and when the sheet closes, VoiceOver's focus returns to Book Actions.
- Speak Info and Speak Full Info are the menu's last two items, for every book, and are also actions of the Book Actions button: swipe up or down on it to one of them, then double tap.
  Each says the book's summary and opens nothing.
  With VoiceOver on, it speaks behind VoiceOver's own speech while the book goes on playing; with VoiceOver off, it speaks in TextMouth's voice, with the book paused until the summary ends (see Speak Info on the iPhone in [Letter keys and Speak Info](library-typing-and-speak-info.md)).
- Search in Book opens on the Search text field.
  In a transcribed audiobook you can [type a time](reader-search.md#search-in-book) such as 1:03:45 or 63:45 to find the sentence spoken then.
  It comes before matches for the text you typed.
  After the status line are two switches, Match Case and Use regular expression.
  Both start off, and each change searches again.
  In a text book, Display after them chooses whether each result says its place as a percentage, a time or, where the book has several pages, a page.
  It starts at Percentage each time you open the sheet.
- VoiceOver's rotor lists the headings in Headings, the results in Search in Book and the bookmarks in Bookmarks.
  Turn it to Heading Levels, Search Results or Bookmarks, then swipe up or down.
- An empty Bookmarks list says how to add one: with Add Bookmark, or, with a hardware keyboard, "Command + B adds a bookmark at the current position."
  The key works there too, and adds the bookmark at once, without a note.
- A bookmark's actions and menu have Edit Note and Delete.
  A bookmark with a note is removed only after a question, here and with Remove bookmark in the reader.
  Remove takes only the bookmark the question named: if it changed meanwhile, as when a sync brings another note, VoiceOver says "Bookmark 3 changed.
  Nothing was removed."
- In a text book, Go to Spoken Passage follows Export this book and opens no sheet: it takes VoiceOver to the paragraph being spoken (see Show text as, below).
- [Move to Library…](feeds-on-iphone.md#move-to-library) appears for an episode or article downloaded in its feed.
  The book stays open.
  When the sheet closes, VoiceOver returns to Book Actions; after a move it says where the episode went.
- Edit Audio… follows Export this book, for the audiobooks whose Library row offers it.
  It closes the reader and opens the editor, and when the editor closes you are in the Library with VoiceOver's focus on the book's row; a book that was playing stays paused.
  See [Editing audio](editing-audio.md).
- [The transcript commands](transcribing.md#on-the-iphone) follow for an audiobook, [Describe Pictures…](describing-pictures.md) for books whose pictures TextMouth can use, and [Reload from Web](book-information.md#web-address-and-reading) for a book added from a web address.
- Edit Text… is for a transcribed audiobook or an unprotected text book other than a feed's article, and Edit Manifest… is for an audiobook of tracks.
  Each opens the editor over the reader (see The editor, below), and when it closes, VoiceOver's focus returns to Book Actions.
- [Protect with Password… or Change Password…](book-passwords.md) follows the editing commands.
- [Search Library…](search-library.md#on-the-iphone) searches all your unprotected books or just the folder or view you came from.
- [Release Media Controls](reader-media-and-sleep-timer.md#stop-and-release-media-controls) stops the book and lets other apps take the controls, and appears only while this book holds them.
- [Sync Now](syncing-on-iphone.md#sync-now) syncs without leaving the book when sync is on and no removals are held for you to check.
- Just before Speak Info, [Speak Import Progress](import-progress-and-errors.md#cancel-and-speaking-the-overlay) appears while files are being copied or imported, and Speak Download Progress while a feed download runs.
  VoiceOver reads the latest progress after the menu closes.

### The sleep timer on the iPhone
<!-- id: iphone-reader-sleep-timer; keys: Sleep Timer, Reset Timer, Cancel Timer, shake, still loading, phone call; src: TextMouth/Phone/PhoneSession.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Phone/PhoneShakeRestart.swift, TextMouth/Phone/PhoneSleepTimerWatcher.swift, TextMouth/Phone/PhoneAudioEventPolicy.swift, TextMouth/Platform/iOS/Views/Reader/PhoneSleepTimerSheet.swift -->

- When setting the Sleep Timer starts the book, playback waits for VoiceOver to finish the announcement, up to four seconds.
  If you interrupt the announcement, playback starts then.
- A timer set in a book that still loads, downloads, or asks for its password plays the book once it is ready, as a press of Play does there (see Moving to another book, above).
  Until then the timer goes on with the book you hear, or stands still when you hear none.
  If it runs out or you cancel it first, the new book doesn't start.
- While a timer runs, the Sleep Timer shows after Skip forward with the time left.
  Double tap it to open the Sleep Timer sheet, or choose one of its actions first:
  - Reset Timer starts it again at its full length and plays the book, and VoiceOver's focus stays on the control;
  - Cancel Timer stops it, and focus goes to Play.
- When a timer ends by itself, focus goes to Play, not to the top of the screen.
- Within a minute after a timer ends by itself, shaking the iPhone starts the same timer again and plays the book.
  It plays the book the timer paused, even with another book open over it.
  This works anywhere a book is open while TextMouth is in front, and Settings' Shake to restart the timer switch, which is on, turns it off.
  A timer you cancelled is not restarted by a shake.
- If a call, an alarm, or Siri comes while a timer fades the book out, the timer is over and the book stays paused afterwards.
- If you play another book while the first fades out, VoiceOver says the timer was cancelled.
  You hear this even when you press Play on your headphones or ask Siri to play.

## The editor
<!-- id: iphone-file-editor; keys: Edit Text…, Edit Manifest…, Edit Interface Text…, Edit Rules…, Save, Cancel, Discard your changes?, too large; src: TextMouth/Phone/PhoneFileEditor.swift, TextMouth/Phone/PhoneFileEditorWording.swift, TextMouth/Phone/PhoneBookTextEditing.swift, TextMouth/Phone/PhoneBookManifestEditing.swift, TextMouth/Phone/PhoneInterfaceTextEditing.swift, TextMouth/Platform/iOS/Views/Editor/PhoneFileEditorView.swift, TextMouth/Platform/iOS/Views/Editor/PhoneFileEditorPresentations.swift, TextMouth/Phone/PhoneCleanupRulesEditing.swift -->

The Mac reads back what you save in another app.
On the iPhone the same four commands open TextMouth's full-screen editor.
Find Edit Text… and Edit Manifest… after Export… in Book Actions or on the book's Library row.
Edit Interface Text… is in Settings and Edit Rules… in Clean Up Transcript.
When the editor closes, VoiceOver returns to the menu, row or button that opened it.
- VoiceOver passes, in order: the title, which names what you edit ("Text of" or "Manifest of" and the book's title, "Interface Text", or "Cleanup Rules"); Cancel; Save; a note, when there is one; and the text, a text field labeled "Text".
- The field uses straight quotes and plain hyphens for JSON, with autocorrection and automatic capitals off.
- Opening the editor pauses playback until you press Play.
  If you open it during a call, the book stays paused when the call ends.
- Edit Text… can [remove needless backslashes](editing-book-text.md#the-text-is-markdown) before showing a book's text.
  If you save it unchanged, the editor closes without saying "Text updated".
- The first time you edit text or a manifest, the note explains the file and what Save does, as on the Mac.
- Save checks the text as the Mac checks a file you save.
  A text it takes closes the editor, and VoiceOver then says what the Mac says: "Text updated", "Manifest updated", or the count of your own lines in use.
  If you go on typing while TextMouth is still taking the text, the editor stays open on the newer text, and the note above it, which VoiceOver says once, is "Some changes are not saved."
  A text it can't take stays in the editor as you left it: the reason, in the Mac's words, takes the note's place above the text, and VoiceOver says it once.
- The editor keeps a draft on your iPhone within about 10 seconds of an edit and when TextMouth goes into the background.
  When you reopen the same text, a note above your draft says the changes were never saved.
  If the saved text has changed, or TextMouth can't tell, it also warns that Save will replace it.
  If the draft is too large, or the saved text can't be opened, Share… offers a copy of the draft.
  Done and Escape keep that draft.
  A successful save or a confirmed Discard removes the draft.
  If a draft can't be kept, VoiceOver says why once, the note shows it, and the debug log has EDITOR_DRAFT_NOT_KEPT (see [The diagnostic logs](library-logs.md)).
  An erased book's draft is in [Recently Deleted](settings-storage.md#recently-deleted-on-the-iphone).
- Cancel closes the editor.
  With changes, it first asks "Discard your changes?", with Discard and Cancel; the two-finger scrub is Cancel.
- The editor keeps a refused edit.
  If the text or manifest still holds it, TextMouth tries to restore the last version it took, at once and, if needed, again at close.
  For a book's text, the message says whether it [kept a copy](editing-book-text.md#on-the-iphone).
- A text larger than 8 MB is not opened: VoiceOver says its size and the largest the editor takes.
  For interface text it shows [one language](settings.md#your-own-words-for-the-interface) instead.
- What Edit Text… and Edit Manifest… do to a book is on [Editing a book's text](editing-book-text.md) and [Editing an imported book's manifest](audiobook-manifest.md#editing-an-imported-books-manifest).
  Edit Interface Text… is on [Your own words for the interface](settings.md#your-own-words-for-the-interface), and Edit Rules… on [Transcribing an audiobook](transcribing.md#on-the-iphone).
- Only the Mac offers Edit Text With… and Edit Manifest With… to choose another editor.

## Show text as
<!-- id: iphone-reader-show-text-as; keys: Formatted text, Plain text, Hidden, web view, paragraph, Go to Spoken Passage, page language; src: TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Models/BookContentMode.swift, TextMouth/Models/BookContentWording.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift -->

Show text as is after the buttons that move to another book, and is the last button on the screen unless Show text by follows it.
VoiceOver reads it as "Show text as, Plain text, button", and each double tap changes the value to the next of three: Plain text, Formatted text, Hidden, and back to Plain text.
Its choice is kept on this iPhone, not synced, and it is the same for every book.
Show text by, after it, has formatted text show one page of a book at a time (see [One page at a time](reader-pages.md#one-page-at-a-time-in-formatted-text)).
Plain text, until you choose, is the text described under Book content above.

- Formatted text takes Book content's place, at the same height.
  VoiceOver reads it as a web page named Book content: one element to a paragraph, and each heading on the headings rotor.
  Lists, tables, and checklists are described in the next section.
  A page break reads as "Page 12, page break".
  The sentence being spoken has a light background and the word a darker one with an underline, so they differ without color, in light and dark mode and with Increase Contrast.
  They move with the speech, and the text scrolls to keep them in view.
  While VoiceOver is in the text, and for 5 seconds after you scroll it, the text holds still: it neither scrolls nor loads another chapter or another part of this one, and the highlights move on only while the speech stays in the part shown.
- Hidden removes Book content from the screen, so Play's row comes first.
  Nothing else moves, and VoiceOver stays on Show text as.
- When the book names its language, each paragraph and heading says it, so VoiceOver reads the book in a voice for that language.
  A book that names none says none, and VoiceOver reads it as it reads any text that names no language.
- With the book paused, double tapping a paragraph plays from its start.
  Without VoiceOver, tap a paragraph twice within 0.4 seconds.
- Go to Spoken Passage, in Book Actions, scrolls the text to the paragraph being spoken and puts VoiceOver on it.
  In plain text or Hidden it says "Go to Spoken Passage works in formatted text."
  With VoiceOver in the text, a skip or heading key and Go to Page [take it along](reader-windows.md#formatted-text-following-the-speech).
  While the book plays, a skip to another place in the same paragraph brings VoiceOver back to that paragraph if you had swiped on.
- An audiobook has no text to format: Show text as stays, and pressing it says "Plain text".
- While a book is loading, or locked behind a password, the plain text's words stand in place of formatted text.
- If the page can't be shown, it says "Formatted text can't be shown." under Book content, and if its highlight can't follow the speech in a chapter, "Formatted text can't follow the speech in this chapter."
  The book goes on playing, and Plain text shows it as before.

## The formatted text's structure
<!-- id: iphone-formatted-text-structure; keys: lists, numbered list, tables, header cells, checklist, emphasis, quotation, code; src: TextMouth/Services/FormattedText/FormattedMarkdownWriter.swift, TextMouth/Services/FormattedText/FormattedChapterStructure.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift, TextMouthiOSUITests/FormattedTextTreeUITests.swift -->

Formatted text shows how the chapter is laid out as well as its paragraphs, headings, and page breaks.
The words are the same as in Plain text, and so are the speech and the highlight that follows it.

- Lists keep their nesting and numbers, including skips, reverse order and starts partway through a chapter.
  Web pages, EPUBs and PowerPoint slides keep letters and Roman numerals too.
- A table shows its cells without the commas that [new books](reads-pages-and-limits.md#tables) speak between them, and without [column names before cells](reads-pages-and-limits.md#column-names-before-cells).
  Its first row is the headers of its columns, which each cell below belongs to.
  A part of a long chapter that begins inside a table shows them again.
  A cell that takes more than one column or row covers them, and a cell with no words is empty.
  The speech and the highlight go from cell to cell, one at a time, and the highlight stops at a cell's edge.
- Emphasis is italic, strong emphasis is bold, struck-through text is struck through, and code inside a line, and code on lines of its own, are in a fixed-width font.
  Code on lines of its own keeps its line breaks and spaces.
- A quotation is set in from a line at its side, and a quotation inside a quotation is set in again.
- A checklist item has a check box, checked or not, dimmed, which you can't change.
  VoiceOver says the item's words once, and then that the box is dimmed and whether it is checked.
  VoiceOver's list of form controls shows the boxes without their words.
- A dividing line between scenes (a horizontal rule in the book's Markdown) is not shown.
  HTML written into the book's Markdown is not shown either, and it is not read aloud.
  TextMouth's page has links for Markdown footnotes, web and mail addresses, and shows only the words of other links.
- A book with a password, a chapter that is nested too deeply for TextMouth to read the structure of, and a book whose saved text can't be read just then show paragraphs, headings, and page breaks.
  An audiobook has no text to format.
- For a long chapter the page takes a moment longer to appear, since the chapter's structure is read first, and the page you were on, if any, stays until the new one replaces it.

What VoiceOver said, going forward one element at a time through a test book in the simulator:
- A bulleted list: "• List start", "Apples in a bowl", "•", "Pears on a shelf List end".
  The bullet is a stop of its own before each item's words.
- A list numbered from 3: "3 List start", "Third step", "4", "Fourth step List end".
  The number is a stop of its own, as the bullet is.
- A table: "Name Row header Column header Row 1 Column 1 Table start 3 rows", then "Port Column header Column 2", "Ada Row 2 Column 1", and "Port 22 Column 2".
- A checklist: "• List start", "Pack the tent dimmed Checkbox checked 1 of 2", "•", "Buy the stove dimmed Checkbox unchecked 2 of 2".
- A quotation and a line of code: "A quoted line." and "let a = 1".

Limits today:
- VoiceOver's own commands for lists and tables, such as the rotor's, have not been tried: Xcode's VoiceOver service has none.
- VoiceOver says "Row header Column header" as well as its name on a table's first cell, the one in the first row and column, however TextMouth marks that cell.
  No other cell has extra words.

### Equations
<!-- id: iphone-formatted-equations; keys: VoiceOver, MathML, fraction; src: TextMouth/Services/FormattedText/FormattedMarkdownWriter.swift, TextMouth/Views/Reader/FormattedTextScript.swift -->

TextMouth's page keeps the parts of a complete [equation](what-textmouth-reads.md#equations) for VoiceOver to explore.
The highlight follows the equation as a whole, even when the voice is reading just the top of a fraction.

### Markdown footnotes
<!-- id: iphone-markdown-footnotes; keys: Footnote 1, Return to previous reading position, Go To; src: TextMouth/Services/FormattedText/FormattedMarkdownWriter.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouthiOSUITests/FormattedTextTreeUITests.swift -->

Double-tap a [Markdown footnote](reads-text-files.md#footnotes-in-markdown) link, such as "Footnote 1", to move the text and VoiceOver to the note.
Speech keeps its place.
Return, after Go To, brings you back to the very link you pressed.
VoiceOver calls the button "Return to previous reading position".
On a hardware keyboard, press Command-Left Bracket.

## Web links in formatted text
<!-- id: iphone-formatted-text-links; keys: web link, mail link, Open, Cancel, Ask before opening web links, mail app, Copy Link, touch and hold; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextLinks.swift, TextMouth/Services/FormattedText/FormattedTextLinkPolicy.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift, TextMouth/Models/BookContentWording.swift, TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift -->

A link in a chapter to a web address (http or https) or to a mail address (mailto) is a link in the formatted text.
A link within the book can also take you to a Markdown footnote or to another place in the book's own pages (see the next section).
A link changes nothing about the speech or the highlight.

- VoiceOver reads a web or mail link's words and then "Link".
  A double tap on it asks "Open example.com in your browser?", naming only the site; a mail link asks "Write to someone@example.com in your mail app?"
- The question has two buttons, Cancel and Open.
  Cancel comes first and is the default; Open opens the link in your browser or mail app.
  After Cancel, VoiceOver is back on the link.
- A site in another script is named in its ASCII form, such as "xn--…", which VoiceOver reads as letters, so a name that only looks like another cannot pass for it.
  A web address's user name and password are never named.
- Ask before opening web links, under Reading in Settings, is after Play from VoiceOver's place and on by default.
  Off, a link opens at once, and a double tap on it opens it once.
  It covers the feed sheets too.
- A link has no touch-and-hold menu, so it has no Copy Link: a double tap, which asks, is its one way out of the page.

Limits today:
- VoiceOver's return to the link after Cancel was heard in the simulator, not yet on a phone.

## A book's own pages in formatted text
<!-- id: iphone-formatted-own; keys: book's own style, pictures, footnotes, Use the book's style, Return, Dark Mode, text size, pinch zoom; src: TextMouth/Views/Reader/FormattedTextLockdown.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/Services/FormattedText/FormattedBookSource.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Phone/PhoneSettingsModel.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift; status: incomplete; issues: FU55 -->

Formatted text shows a chapter of an EPUB, an HTML book, a DAISY 2.02 book, or a web archive as the book's own page when its words match the chapter's, as on the Mac (see [Reader windows](reader-windows.md#a-books-own-pages-in-formatted-text)).
The page has the book's pictures, tables, math, and footnote links, in the publisher's style.
The words read aloud and the highlight are as in plain text.
- A picture with no description is called "Picture"; one the book marks as decoration is passed over.
- VoiceOver can read the words TextMouth speaks even if the book marked them as hidden from screen readers.
  The final word of a chapter stays on the page even if the book puts part of it in italics.
- A footnote's link says "Footnote 3".
- A link to another place in the book, such as a contents page's entry or a footnote, moves the text and VoiceOver there, and the speech stays where it was.
  Return, after Go To ("Return to previous reading position"), or Command-Left Bracket on a hardware keyboard, brings the text and VoiceOver back to the link.
- A link to a place the book doesn't have changes nothing, and VoiceOver says "This link's destination isn't in the book's text."
- The book's text follows the iPhone's text size, unless the book's style fixes the size of its text.
- Pinch zoom stays available even when the book tries to prevent zooming.
- For a DAISY 2.02 book with several documents, TextMouth follows the book's reading order and shows its own page if it cannot tell which document goes with the chapter.
  A heading with no file of its own does not keep the other chapters from showing their pages.
- Use the book's style, under Reading in Settings, turns the publisher's fonts, colors, and layout off, and the text then takes the iPhone's text size in any book.
  In Dark Mode the book's page keeps the book's colors, which are usually dark text on a light page; with the switch off, the text takes the system's colors, as TextMouth's own page does.
- TextMouth's own page shows instead for a chapter whose words don't match its page well enough, a chapter with no words, such as a cover, a chapter longer than about 200,000 characters, and a page larger than 2 MB, missing, or only in iCloud.

Limits today (FU55):
- Hearing the book's page with VoiceOver and checking its layout on an iPhone still need a reader's help.

## Following the speech, and a long chapter's parts
<!-- id: iphone-formatted-text-following; keys: Move VoiceOver to the spoken paragraph, Play from VoiceOver's place, two-finger double tap, magic tap, Previous part, Next part, Current location, B58; src: TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift, TextMouth/Services/FormattedText/FormattedChapterWriter.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Phone/PhoneSession.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift; status: incomplete; issues: FU56 -->

In the formatted text, three settings under Reading in Settings decide how it follows the speech (see [the reader's settings](reader-settings-on-iphone.md)).
By default the text holds still while VoiceOver is in it, and nothing but the highlight follows the speech.

While the book is paused or stopped, the formatted text marks the paragraph where the speech stopped as the current location; while it plays, no paragraph is marked.
So when you pause, VoiceOver says "Current location" once by itself, wherever it is, and it says nothing of the kind while the book plays.
It does not say it when you reach that paragraph.
Where Am I? on a playing book adds no mark, since the book plays on as the announcement ends.

- With Move VoiceOver to the spoken paragraph on, the text does not hold still for the speech: it scrolls, or loads the chapter or part the speech has reached, and VoiceOver goes with it to each new paragraph.
  Your own scroll still holds it for 5 seconds.
  It never brings VoiceOver into the text from outside it, and once VoiceOver leaves the text nothing brings it back.
- With Play from VoiceOver's place on, the book paused, and VoiceOver on a paragraph of the formatted text, VoiceOver's two-finger double tap plays from the start of that paragraph.
  On the paragraph where the speech stopped, it plays on from where it stopped.
  So it does after a swipe to a heading, or to a paragraph with a link, picture, page number or line break in it: the iPhone doesn't tell TextMouth of those, but a double tap there plays from it.
  With the setting on, a paragraph with words in italics or bold is one item for VoiceOver, not several.
  Anywhere else it plays or pauses as it always does, and while the book plays it pauses it.
  The Play button, the lock screen, and a headphone's button play as before, from where the speech stopped.

A chapter of more than 200,000 characters shows one part of it at a time, whole paragraphs where it can, and every part of it can be reached.
A part that does not begin the chapter starts with a button, Previous part, and one that does not end it ends with Next part.
VoiceOver reads each as "Previous part, button", and a double tap shows the part before or after.
After Next part, VoiceOver is on the new part's first paragraph.
After Previous part, it is on the new part's last paragraph, so you read on backward.
The text then holds still, as it does for your own scroll, while VoiceOver is in the part and for 5 seconds after, and goes back to the speech after that.

Today's limits:
- The "Current location" at a pause was heard in the simulator, not yet on a phone.
  A skip or Go To in a paused book moves the mark too; whether VoiceOver says it again then has not been heard.
- A test in the simulator cannot press a paragraph or a part button or make the two-finger double tap, so these are still to be checked on a phone:
  - a double tap on a paragraph playing from it;
  - a two-finger double tap from inside the text with Play from VoiceOver's place on;
  - a double tap on Next part putting VoiceOver on the new part's first paragraph;
  - how many swipes it takes to go from the text to Play in a long chapter.

## Go To's value
<!-- id: iphone-reader-go-to-value; keys: page, time, Go To; src: TextMouth/Phone/PhoneReaderControls.swift -->

Go To reads the place it would start from, as the sheet's fields do: the page and then the time, as in "Page 112 of 300, 1:02:03".
A book of fewer than two pages leaves the page out, and a book still loading has no value.
VoiceOver reads it when you reach Go To and doesn't announce it as the place moves.
In the Go To sheet, Percent through the book and the time field take your region's decimal mark, the Arabic one, or a point, and the full-width colons and points of a Chinese or Japanese keyboard.
Percent through the book also accepts a percent sign before or after the number.
Pitch uses the same mark in Settings' Default pitch, Book Settings and Export.

## Changing the voice
<!-- id: iphone-reader-voice-change; keys: voice, Voice sheet, speech restarts; src: TextMouth/Services/SpeechService.swift -->

A voice chosen while the book plays or is paused takes effect at once: speech goes on from the start of the word you were at, in the new voice, and if the book was paused, Play starts there.
The place it reads can be a tenth of a second old, so the new voice may say the word just begun once more.

## An audiobook's speed and pitch
<!-- id: iphone-audiobook-speed-pitch; keys: Audio Settings, Audio speed, Audio pitch, Book Actions, Reset to Normal Speed and Pitch, Save to Global Settings, FR81; src: TextMouth/Views/Library/BookSettingsSheet.swift, TextMouth/ViewModels/BookSettingsModel.swift, TextMouth/Phone/PhoneSettingsModel.swift, TextMouth/Services/AudioPitch.swift -->

An audiobook's [Book Settings](book-information.md) begins with its speed and pitch, under the heading Audio.
The controls are the Mac's, with the same words (see [Reader windows](reader-windows.md#a-books-own-settings)):
- Audio speed, which VoiceOver reads as "Audio speed, 1.25 times speed", and Audio pitch under it, "Audio pitch, 1.25 times pitch", each a slider that moves by 0.05 times, the pitch from 0.5 to 2 times.
  The pitch changes the sound of the recording without changing its speed, and its costs are in [Speed and pitch](reads-audiobooks.md#speed-and-pitch).
- [Pause between headings](book-information.md#pause-between-headings), the same slider as in a text book.
- When this book ends, a row that opens its choices.
- Save to Global Settings, which makes the book's speed and pitch the defaults of every audiobook without its own, and Reset.
  Its words are Reset to Normal Speed and Pitch while both defaults are normal, and Reset to Global Settings once either is another.
- A slider says its new value once, as VoiceOver reads it, and the sheet adds nothing to it.
  Save to Global Settings and Reset say what they did.
- The reader's own Speed control, which VoiceOver reads as "Audio speed, 1.25 times speed", moves the speed only; the pitch is set in Book Settings.
  It says whose speed it moves where the book's feed, its folder, or the Reading List has [one of its own](own-voice-and-speed.md#changing-them-while-you-read).

The defaults are in Settings, under Audiobooks, after End of Book (see [Settings](settings.md#audiobooks)).
An audiobook's pitch never reaches the voice that speaks Where Am I?.
