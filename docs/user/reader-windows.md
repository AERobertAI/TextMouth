# Reader windows
<!-- id: reader-windows; keys: reader, book window, playback window, ReaderView, BookReaderWindowView; src: TextMouth/Views/Reader/BookReaderWindowView.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/ViewModels/ReaderViewModel.swift -->

Part of [TextMouth's documentation](../../README.md).

- [Searching in a reader](reader-search.md)
- [Pages in a reader](reader-pages.md)
- [Media keys and the sleep timer](reader-media-and-sleep-timer.md)
- [When a book ends, and your saved places](reader-book-end.md)
- [When speech or audio goes wrong](reader-speech-problems.md)

## A window for each book
<!-- id: reader-window-each-book; keys: one window per book, several books open, BookReaderWindowView, open book; src: TextMouth/Views/Reader/BookReaderWindowView.swift, TextMouth/ViewModels/ReaderViewModel.swift, TextMouth/Platform/macOS/Views/VoiceOverFocus.swift -->

On the Mac, each open book has its own window.
When a book opens in front, VoiceOver goes to Play.
If VoiceOver is already there, TextMouth leaves it there.
The [iPhone](reader-on-iphone.md) shows one reader at a time.

## Book content
<!-- id: reader-book-content; keys: text area, scroll area, braille display, maxDisplayChars, 20000 characters; src: TextMouth/Views/Reader/ReaderView.swift, TextMouth/ViewModels/ReaderViewModel.swift; status: incomplete; issues: DR09 -->

Above the playback controls, VoiceOver calls the scroll area Book content.
It holds up to 20,000 characters around your place in the chapter.
Interact with it to read with VoiceOver or a braille display, even while the book plays.
The part shown always holds the reading position, keeps whole paragraphs where it can, and never begins or ends inside a word, except in a language written without spaces.
The area doesn't scroll to the reading position, so in a long chapter the text begins up to about 10,000 characters before it.

## Formatted text, and Show Text As
<!-- id: reader-formatted-text; keys: Show Text As, Option-Command-R, Control-Tab, Go to Spoken Passage, View menu, Hidden, web view, can't be shown; src: TextMouth/Views/Reader/ReaderView.swift, TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift, TextMouth/App/MenuCommands.swift, TextMouth/Models/BookContentMode.swift, TextMouth/Models/BookContentWording.swift, TextMouth/ViewModels/ReaderViewModel+Commands.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift -->

Book content can show the chapter as a page that keeps its paragraphs, headings, and page breaks, and the lists, tables, emphasis, code, quotations, and checklists of its Markdown, in place of the plain text.
VoiceOver reads it as a web area named Book content, one element to a paragraph, with the headings on its rotor; a page break reads as "Page 12, page break".
Lists, tables, and the rest of the book's structure are described in the next section, and a book's own pages, with their pictures and style, in [A book's own pages in formatted text](#a-books-own-pages-in-formatted-text).
The sentence being spoken has a light background and the word a darker one with an underline, so they differ without color.
The page follows the speech, and moves VoiceOver only if you ask: while VoiceOver or the keyboard is in the page it neither scrolls nor loads another chapter or another part of this one, though the highlights move on while the speech stays in the part shown.
It also holds still for 5 seconds after you scroll it.
Three settings change this (see [Formatted text: following the speech](#formatted-text-following-the-speech), below).

The View menu's Show Text As submenu chooses the way, for every reader window and every book: Formatted Text, Plain Text, or Hidden.
It is disabled except in the reader window of a text book.
Plain Text, until you choose, is the scroll area described above.
Hidden shows no text, and the rest of the window stays: the book's title, the status row, and the playback controls.
The choice is kept on this Mac, and config.json doesn't carry it.
How much of the formatted text shows at once is another choice, of each book's own (see [One page at a time](reader-pages.md#one-page-at-a-time-in-formatted-text)).

- Option-Command-R, the action Switch Formatted and Plain Text, changes between Formatted Text and Plain Text, and from Hidden shows Formatted Text.
  VoiceOver says the new name, "Formatted text" or "Plain text".
- Switching between Formatted Text and Plain Text takes VoiceOver along only if it was in the text, and hiding the text from under VoiceOver puts it on Play.
- An audiobook has no text to format: its Book content stays plain, Show Text As is disabled, and Option-Command-R says "Plain text".
- Control-Tab and Control-Shift-Tab, the action Move Between Book Content and Playback Controls, move the keyboard and VoiceOver between the text and Play, as a browser's move between its tabs; with only two places to go, both do the same.
  From the text, formatted or plain, they go to Play; from anywhere else, into the text, and in formatted text to the paragraph you were last on there, or the one being spoken.
  With the text hidden they say "Book content is hidden." and move nothing.
  A sheet keeps Control-Tab for its own controls.
- Go to Spoken Passage, in the Navigate menu after Go to Page…, brings the page to the paragraph being spoken and puts the keyboard and VoiceOver on it, even while they are in the page.
  It has no key until you give it one in Settings, under Shortcuts.
  In plain text or Hidden, it says "Go to Spoken Passage works in formatted text."
- With the book paused, double clicking a paragraph, or pressing it with VoiceOver, plays from its start.
  Play from VoiceOver's place plays from VoiceOver's paragraph with the Play / Pause key (see below).
- When the book names its language, each paragraph and heading says it, so VoiceOver reads it in a voice for that language; a book that names none says none.
- If the page can't be shown, the view says "Formatted text can't be shown." and Plain Text shows the book as before.
  If its highlight can't follow the speech in a chapter, it says "Formatted text can't follow the speech in this chapter." and the book goes on playing.

Limits today:
- Control-Tab into the plain text moves VoiceOver only: with VoiceOver off, it does nothing there, since the Tab key never stops on the plain text.
- A switch of Show Text As, Control-Tab, or Go to Spoken Passage made while the page is still loading puts the keyboard in the text when the page is ready, unless you have moved on in between: with Control-Tab to the playback controls, to another window, or to a view outside the text.
  A move from one of the reader's own controls to another, with Tab or a click, is not noticed, and the keyboard still goes into the text.
  Control-Tab pressed twice during a load goes in, and then out again.

## What the formatted text shows of the book's structure
<!-- id: reader-formatted-text-structure; keys: lists, numbered list, tables, header cells, checklist, emphasis, quotation, code; src: TextMouth/Services/FormattedText/FormattedMarkdownWriter.swift, TextMouth/Services/FormattedText/FormattedChapterStructure.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextScript.swift; status: incomplete; issues: FU45 -->

Formatted text shows how the chapter is laid out as well as its paragraphs, headings, and page breaks.
The words are the same as in Plain Text, and so are the speech and the highlight that follows it.

- A list is shown as a list, and a list inside a list inside it.
  A numbered list keeps its own numbers, also one that starts past 1, counts backwards, or skips numbers, and even in a part of a long chapter that begins partway through the list.
- A table shows its cells without the commas that [new books](reads-pages-and-limits.md#tables) speak between them.
  Its first row is the headers of its columns, which each cell below belongs to.
  A cell that takes more than one column or row covers them, and a cell with no words is empty.
  The speech and the highlight go from cell to cell, one at a time, and the highlight stops at a cell's edge.
- Emphasis is italic, strong emphasis is bold, struck-through text is struck through, and code inside a line, and code on lines of its own, are in a fixed-width font.
  Code on lines of its own keeps its line breaks and spaces.
- A quotation is set in from a line at its side, and a quotation inside a quotation is set in again.
- A checklist item has a check box, checked or not, dimmed, which you can't change.
  The box has no name of its own, so VoiceOver should say whether it is checked and then the item's words, once.
  VoiceOver's list of form controls shows the boxes without their words.
- A dividing line between scenes (a horizontal rule in the book's Markdown) is not shown.
  HTML written into the book's Markdown is not shown either, and it is not read aloud.
  A link to a web or mail address is a link (see [Web links in formatted text](#web-links-in-formatted-text)); any other link is shown as its words, and only its words.
- A book with a password, a chapter that is nested too deeply for TextMouth to read the structure of, and a book whose saved text can't be read just then, as while it is only in the cloud, show paragraphs, headings, and page breaks.
  An audiobook has no text to format.
- For a long chapter the page takes a moment longer to appear, since the chapter's structure is read first, and the page you were on, if any, stays until the new one replaces it.
- VoiceOver on a Mac has not been heard on a list, a table, or a checklist, and VoiceOver's own commands for lists and tables have not been tried.
  The words VoiceOver said on the iPhone's simulator are in [The reader on the iPhone](reader-on-iphone.md#the-formatted-texts-structure).

Limits today (FU45):
- A part of a long chapter that begins inside a table has no header row, since the part holds only the words from its start.
- On the iPhone, VoiceOver says "Row header Column header" as well as its name on a table's first cell, the one in the first row and column, which is how the system's web engine reads that cell.
  No other cell has extra words, and it is not known what a Mac's VoiceOver says.
- A checklist item's box is on a line of its own, above the item's words, and the item keeps its bullet.

## Formatted text: following the speech
<!-- id: reader-formatted-text-following; keys: Move VoiceOver to the spoken paragraph, Play from VoiceOver's place, Highlight each word, Previous part, Next part, long chapter, Return, VO-Space; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift, TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift, TextMouth/Services/FormattedText/FormattedChapterWriter.swift, TextMouth/Services/KeyboardShortcutManager.swift, TextMouth/ViewModels/ReaderViewModel+Commands.swift -->

Three of the four checkboxes in the Playback tab's Formatted Text group decide how the formatted text follows the speech (see [Settings](settings.md#formatted-text-following-the-speech)).

- Highlight each word, on, paints the word as well as the sentence.
- Move VoiceOver to the spoken paragraph, off, lets the text move under VoiceOver while it is in the page, and takes VoiceOver to each paragraph the speech reaches.
  The page's own focus moves, and the keyboard is never taken from where it is: VoiceOver outside the page is not brought in, and once it leaves, it stays where you put it.
  Your own scroll still holds the page for 5 seconds.
- Play from VoiceOver's place, off, has the Play / Pause key, and Play / Pause in the Playback menu, play from the start of the paragraph VoiceOver is on, while the book is paused and VoiceOver is in the formatted text.
  Where speech stopped is the place if VoiceOver is on that paragraph, or not in the text.
  The Play button, the media keys, and the other ways to play start where the speech stopped.

Both settings read where the keyboard is, since the page knows no more of VoiceOver.
That is where VoiceOver is only while "Synchronize keyboard focus and VoiceOver cursor", in VoiceOver Utility's Navigation settings, is on, as it is by default.
With it off and VoiceOver moved away by its own keys, Move VoiceOver may pull it back, and Play / Pause may play from a paragraph VoiceOver has left.

Whatever the settings, some of your own commands take VoiceOver along while it is in the text, playing or paused:
- Skip Forward and Skip Backward by any unit, and Next and Previous Heading, take it to the paragraph they move the speech to, half a second after your last press, so several quick presses move it once.
- Go to Page… asked for from the text returns there after Jump, to the page's first paragraph.
- Go Back, Next and Previous Bookmark, and a choice in a list don't take it along, and neither does a skip button you press with VoiceOver.
- Known limit: where VoiceOver's own keys took it to a chapter's heading, or back into the text from something that isn't a control, such as the total time, TextMouth may take you to have left the text, and these commands leave VoiceOver there.

A chapter of more than 200,000 characters shows one part at a time, whole paragraphs where it can, and every part of it can be reached.
A part that does not begin the chapter starts with a Previous part button, and one that does not end it ends with a Next part button.
Return presses the one the keyboard is on, and so does VO-Space, which always works; Space alone is Play / Pause, as in the rest of the reader.
After Next part the keyboard and VoiceOver are on the new part's first paragraph, and after Previous part on its last, so you read on backward.
The part then holds still, as your own scroll does, while the keyboard is in it and for 5 seconds after, and goes back to the speech after that.
A chapter just over the limit can end in a short last part.

## Web links in formatted text
<!-- id: reader-formatted-text-links; keys: web link, mail link, Open, Cancel, Ask before opening web links, mail app, Copy Link, right-click; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextLinks.swift, TextMouth/Services/FormattedText/FormattedTextLinkPolicy.swift, TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift, TextMouth/Models/BookContentWording.swift, TextMouth/Views/Settings/SettingsView.swift; status: incomplete; issues: FU46 -->

A link in a chapter to a web address (http or https) or to a mail address (mailto) is a link in the formatted text.
In TextMouth's own page any other link stays its words; in a book's own pages a link to another place in the book moves the text there (see the next section).
A link changes nothing about the speech or the highlight, and the book's words are as before.

- Press a link with Return while the keyboard is on it, with VO-Space, or with a click.
  Return belongs to the page while a link has the keyboard, so it does not open the selected book then.
- A web link asks "Open example.com in your browser?", naming only the site.
  A mail link asks "Write to someone@example.com in your mail app?"
- The question has two buttons, Cancel and Open.
  Cancel comes first and is the default, so Return presses it, and so does Escape.
  Open has no key of its own; it opens the link in your browser or mail app, and the book stays as it was.
- A site in another script is named in its ASCII form, such as "xn--…", which VoiceOver reads as letters: it names the address as it is sent, so a name that only looks like another cannot pass for it.
  A web address's user name and password, if it has any, are never named.
- Ask before opening web links, in the Playback tab's Formatted Text group, is last there and on by default (see [Settings](settings.md#formatted-text-following-the-speech)).
  Off, a link opens at once, and a double click on it opens it once.
  The setting covers the feed sheets too (see [Feed Info and Show Description as formatted text](feed-commands.md#feed-info-and-show-description-as-formatted-text)).
- A link has no right-click menu, so it has no Open Link, no Download Linked File, and no Copy Link: pressing it, which asks, is its one way out of the page.

Limits today (FU46):
- VoiceOver on a Mac has not been heard on a link.
- Where VoiceOver lands after Cancel is not known on a Mac; on the iPhone it is back in the text, on the word before the link.

## A book's own pages in formatted text
<!-- id: reader-formatted-own; keys: book's own style, pictures, footnotes, Use the book's style, EPUB, DAISY, web archive, Picture; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Services/FormattedText/FormattedBookSource.swift, TextMouth/Services/FormattedText/FormattedTextAlignment.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/Models/BookContentWording.swift, TextMouth/Views/Settings/SettingsView.swift; status: incomplete; issues: FU55 -->

For an EPUB, an HTML book, a DAISY 2.02 book, or a web archive, formatted text shows each chapter as the book's own page when it can: its pictures, tables, math, and footnote links, in the publisher's fonts, colors, and layout.
The words read aloud are the same as in plain text, and the highlight follows them on the book's own words.
- A picture is named by its description; one the book gives no description is called "Picture", and one the book marks as decoration is passed over.
- A footnote's link says "Footnote 3", and goes to the note.
- A link to another place in the book, such as a contents page's entry or a footnote, moves the text and VoiceOver there, and the speech stays where it was.
  With Play from VoiceOver's place on, Play then reads from where VoiceOver landed.
  Go Back brings the text and VoiceOver back to the link (see [Go Back](#go-back)).
- A link to a web or mail address asks first, as in TextMouth's own page.
- Words the book's style would hide are shown when they are read aloud.
- VoiceOver can read the words TextMouth speaks even if the book marked them as hidden from screen readers.
- Form fields, buttons, sound, video, and frames in a book's page are not shown, and nothing in the page runs or loads from outside the book.
- Use the book's style, in the Playback tab's Formatted Text group and on by default, turns the publisher's fonts, colors, and layout off when you uncheck it: the page keeps its pictures and tables, in the system's font and colors.
  In Dark Mode the book's page keeps the book's colors, which are usually dark text on a light page.

TextMouth's own page of the chapter shows instead, with nothing said, when:
- the book's page doesn't match the chapter's words well enough: at least 85% of the chapter's words must be found in it, which a chapter whose text was edited may not reach;
- the chapter has no words, such as a cover page that is one picture;
- the chapter is longer than about 200,000 characters, so it keeps its Previous part and Next part buttons;
- the book's page is larger than 2 MB, is missing, or is only in the cloud;
- a web archive holds a page of plain text.
For a DAISY 2.02 book with several documents, TextMouth follows the book's reading order and shows its own page if it cannot tell which document goes with the chapter.
A DAISY 3 book, a braille book, and every other format show TextMouth's own page, as before.

Limits today (FU55):
- In a book whose chapters share one page, such as an HTML book, a web archive of several chapters, or a DAISY 2.02 book, a link to a place in another chapter, such as a footnote at the end of the book, does nothing.
- The first time an EPUB is shown this way, TextMouth reads the whole book to pair its chapters with its pages, as an import does, and keeps the pairing in the Caches folder (see [Folders of this Mac's own](this-macs-folders.md#formatted-documents-cache)).
- VoiceOver has not been heard in a book's own page.

## Books in a library in the cloud
<!-- id: reader-books-library-cloud; keys: iCloud, download before opening, cloud download, files only in the cloud; src: TextMouth/ViewModels/ReaderViewModel+CloudDownload.swift, TextMouth/Models/LibraryCloudWording.swift -->

In a library in the cloud, a book whose files are only in the cloud downloads in its reader window before it opens (see [Keeping your library in the cloud](cloud-library.md)).

## When the library changes an open book
<!-- id: reader-when-library-changes-open-book; keys: metadata edit, rename folder, move book, LibraryBookUpdates, revision, playing during a move; src: TextMouth/ViewModels/ReaderViewModel+LibraryUpdates.swift, TextMouth/ViewModels/LibraryBookUpdates.swift -->

An open book follows what the library does to it elsewhere: a new title or author, a move to another folder, or a renamed folder.
Nothing reloads and speech carries on; an audiobook playing while its files move stops for a moment and plays on from the same place, and one playing from its working copy in a library in the cloud doesn't stop at all.
Meanwhile the book counts as playing.
A Pause or Play/Pause, the sleep timer running out, a recording or another book starting, the AirPods leaving, a stop, or Release Media Controls during the move leaves it paused or stopped when the move is over, and Play then plays it from its place in the moved files.
Play pressed during the move waits in the same way: the book shows Playing, and the move's end plays it from its place in the moved files, unless a Pause or a stop comes first.
A sleep timer set to start playback, or Auto-play on navigate, leaves it to play on as the move ends, and Where Am I? pressed during the move lets it play on once the announcement has ended.
The data directory itself can't move while any book is open.

## The Playback menu
<!-- id: reader-playback-menu; keys: Play/Pause, skip, speed, navigation unit, copy position, menu bar; src: TextMouth/App/MenuCommands.swift, TextMouth/ViewModels/ReaderViewModel+Playback.swift, TextMouth/Models/KeyboardShortcut.swift -->

The Playback menu holds Play / Pause, Skip Forward and Skip Backward, Cycle Forward Navigation Unit and Cycle Backward Navigation Unit, Increase Speed and Decrease Speed, Where Am I? and Where Am I?
Full Summary, then, while the window's book holds the media controls (see [Release Media Controls](reader-media-and-sleep-timer.md#release-media-controls)), Release Media Controls, and last Copy Reading Position (Shift-Command-P) and [Search in Book](reader-search.md#search-in-book) (Command-F).

## Skip by sentence, by paragraph, and by seconds
<!-- id: reader-skip-sentence-paragraph; keys: Sentence, Paragraph, navigation unit, previous sentence, full stop, abbreviation, seconds, word count; src: TextMouth/ViewModels/ReaderViewModel+Navigation.swift, TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/Base/SentenceMarks.swift, TextMouth/Parsers/WordTally.swift -->

With Sentence or Paragraph as the navigation unit, Skip Forward goes to the start of the next one, and Skip Backward to the start of the one being read, or from its start to the one before.
A playing book reads on from where a move lands, so for two seconds Skip Backward counts from there: pressed again it goes one further back, and right after Skip Forward it goes to the one before.
By heading, page, or bookmark the same holds for five seconds, time enough to hear a name.
A skip out of the section says the heading there, or "Next section" or "Previous section" when no heading comes before the new place.

- A sentence ends at a full stop, question mark, or exclamation mark of any script, such as "。" or "؟", with the quotation mark or bracket that closes it.
- A period inside a number, a web address, or "U.S." ends none, and neither does the one-character ellipsis "…".
  A period before a space does, even after "Mr.".
- A blank line ends one too, as after a heading, a list's item, or a verse; a line break alone doesn't.
- Thai marks no sentence's end, so each paragraph counts as one sentence there.
- An audiobook has no words to go by, so its navigation unit pickers leave out Sentence and Paragraph.
  If you chose either for all books in Settings, an audiobook skips by 15 seconds instead, or by 30 with Shift, and your choice stays for the other books.
- A number of seconds passes about the words the voice reads in that time, at the book's speed.
  Chinese, Japanese, Thai, Lao, Khmer, and Burmese write no spaces between words, so TextMouth reckons theirs from the average length of a word, for reading times too.

## Speak Info
<!-- id: reader-windows-speak-info; keys: summary, Shift-Command-I, SummaryPress, announcement, press twice; src: TextMouth/ViewModels/ReaderViewModel+SpeakInfo.swift, TextMouth/Models/SummaryPress.swift, TextMouth/Models/LibraryInfoWording.swift -->

Speak Info, Shift-Command-I, speaks this window's book's brief summary in the same words the Library's Speak Info says for its row, and Shift-Command-I pressed twice quickly speaks its full summary.
In a reader it is a VoiceOver announcement, made while the book goes on playing, so with VoiceOver off it says nothing; it has no menu item here, since the Library menu is hidden in a reader.

## The Navigate menu
<!-- id: reader-navigate-menu; keys: menu bar, Go Forward, Show Headings, Show Sleep Timer, Book Info, jump history; src: TextMouth/App/MenuCommands.swift, TextMouth/Models/KeyboardShortcut.swift -->

The Navigate menu holds:

- Go to Library,
- Go Back, which in a reader returns to where the last jump began (see below),
- and Go Forward,
- Next Heading and Previous Heading,
- Go to Page… (see [Pages in a reader](reader-pages.md)),
- Go to Spoken Passage (see [Formatted text, and Show Text As](#formatted-text-and-show-text-as)),
- Next in Reading List and Previous in Reading List (see [The Reading List](reader-book-end.md#the-reading-list)),
- Next in Folder and Previous in Folder (see [Next in Folder and Previous in Folder](reader-book-end.md#next-in-folder-and-previous-in-folder)),
- Show Headings,
- Show Sleep Timer,
- and Book Info.

## Headings that begin at one place
<!-- id: reader-headings-that-begin-at-one; keys: nested headings, subheading, heading chain, outermost heading, Next Heading; src: TextMouth/ViewModels/ReaderViewModel+Navigation.swift -->

Next Heading, Previous Heading, and the subheading jumps say every heading that begins where they land, the outermost first: a season's first episode says "Heading: Season Two, King Nine Will Not Return".
Headings that begin at one place are one stop.

## The Bookmarks menu
<!-- id: reader-bookmarks-menu; keys: Add Bookmark, bookmark order, next bookmark, removed book, rotor; src: TextMouth/ViewModels/ReaderViewModel+Bookmarks.swift, TextMouth/App/MenuCommands.swift -->

The Bookmarks menu holds Toggle Bookmark, Show Bookmarks, and Next Bookmark and Previous Bookmark.
Next Bookmark and Previous Bookmark go in the order the bookmarks lie in the book, by chapter and then by place in the chapter, not in the order you made them, so with bookmark 1 in chapter 10 and bookmark 2 in chapter 3, Next Bookmark from chapter 1 lands on bookmark 2 first.
Each still says its own number, as in "Bookmark 2", and a press with nothing beyond the cursor neither moves nor speaks.
Add Bookmark and Toggle Bookmark say the number of the bookmark they made, as in "Bookmark 4 added", the number its row in Show Bookmarks has, and not how many bookmarks the book holds.
When the book has left the library while its reader stayed open, nothing is added or removed.
And VoiceOver says, once focus has settled, "Could not add the bookmark: “Moby-Dick” is no longer in the library." or "Could not remove the bookmark: “Moby-Dick” is no longer in the library."

## The reader's panels
<!-- id: reader-panels; keys: sheets, panels, headings list, bookmarks list, jump panels; src: TextMouth/Views/Reader/HeadingNavigatorView.swift, TextMouth/Views/Reader/BookmarkPanelView.swift, TextMouth/Views/Reader/ReaderJumpPanels.swift, TextMouth/Views/Reader/SleepTimerView.swift, TextMouth/Views/Reader/BookSearchView.swift, TextMouth/Platform/macOS/Views/LongList.swift -->

Close Headings, Bookmarks, Search in Book, or the Sleep Timer and VoiceOver returns where you left it, or to Play if that has gone.
In a sheet, Space presses the button VoiceOver is on and [playback keys do nothing](settings-shortcuts.md#keys-while-a-sheet-is-open).

Tab stops once at a list of headings, bookmarks, or results.
Up and Down Arrow, Page Up, Page Down, Home and End move through it.
Return or Space goes to the selected row.
With Keyboard Navigation on, Tab also stops at a bookmark's Edit Note and Delete.
On macOS 15 and later, Control-Return on a heading or bookmark opens its menu.
In a long list, VoiceOver's Item Chooser (VO-I) and search (VO-F) find only nearby rows.
Its rotors reach every row.

### Show Headings
<!-- id: reader-show-headings; keys: heading list, Actions menu, Skip Section, Include Section, Show levels, level filter; src: TextMouth/Views/Reader/HeadingNavigatorView.swift, TextMouth/ViewModels/ReaderViewModel+Navigation.swift -->

VoiceOver starts on the current heading, or the first if none is current.
Each row offers Go To and Skip Section or Include Section in its context menu and VoiceOver's Actions menu (VO-Command-Space).
Its hint says "Goes to this heading and closes the list."
Show levels appears for two or more levels and offers only those in the book.
With levels 1, 2 and 3 it offers Level 1, Levels 1 to 2, and All levels.
Current Heading brings the list and VoiceOver back to the heading being read.
Its key is Control-C in this list alone.
The list stays open and playback is unchanged.

### Show Bookmarks
<!-- id: reader-show-bookmarks; keys: bookmark list, rotor, added date, Add Bookmark key, no bookmarks; src: TextMouth/Views/Reader/BookmarkPanelView.swift, TextMouth/ViewModels/ReaderViewModel+Bookmarks.swift -->

In Show Bookmarks, a bookmark's row ends with the day it was added, as in "Bookmark 3, The Battle, Note: Check this, added DATE", which the Bookmarks rotor says too, and its hint says "Goes to this bookmark and closes the list."
With no bookmarks, the panel names the key that adds one, in words, as in "Command + B adds a bookmark at the current position.", or, while that command has no key, says "Add Bookmark adds one at the current position."

### Go to Percent and Go to Time
<!-- id: reader-go-percent-go-time; keys: jump to percent, jump to time, ReaderTimeWording, time left, clock, Time In, Duration; src: TextMouth/Models/ReaderTimeWording.swift, TextMouth/Views/Reader/ReaderJumpPanels.swift, TextMouth/Views/Reader/HeadingNavigatorView.swift, TextMouth/Models/TimeEntry.swift, TextMouth/Base/InterfaceText/InterfaceFormatting.swift -->

The status row's percent and time left are buttons, each opening a panel below it with one labelled field, Return to jump, and Escape to close it.
The percent opens Go to Percent, whose field, "Percent through the book", starts at the place's percent.
The time left opens Go to Time, whose field takes a time typed or pasted as 1:02:03, 62:03, 3723, or 12:04.3, and starts at the place's time, in whole seconds.
Both fields take your region's decimal mark, the one you chose under Number format in System Settings, the Arabic one, or a point, so in Germany you can type 47,5 or 47.5.
The digits of any script work, and so do the full-width colons and points of a Chinese or Japanese keyboard.
Go to Percent also accepts a percent sign at either end, as in 47,5 % or %47,5.
Where your region writes a decimal point, as in the United States or Mexico, a comma is refused: type 3723, not 3,723.
Where a point marks the thousands, as in Germany, 3.723 is refused too, and never read as less than four seconds.
For an audiobook the field is "Time in the recording": every time that names a place counts the recording's own time, whatever the speed, so a time from a chapter list, show notes, the audio editor, the Headings sheet, or Copy Reading Position lands where it says.
For a text book it is "Time at 500 words a minute", at the book's own speed.
A time less than a second before a heading lands on the heading.
A time past the end is refused, as in "Time exceeds the recording's length.
The recording lasts 9 hours, 41 minutes, 7 seconds.", shown under the field and spoken.
Return, or Jump, while the field still holds the value it started at closes the panel as Escape does and leaves the place exactly where it is, saying nothing.
The starting time drops the place's fraction of a second and the starting percent is rounded to a tenth, so jumping to either would move the place a little, and a finished book would no longer be finished.
In Show Headings, Time In gives each heading's time on the same clock, for an audiobook the same at every speed, so it can be typed into Go to Time.
And Duration gives each heading's length at the book's speed, to the next heading shown, the last to the very end of the book (a last chapter of exactly 25:03 shows 25:03).
The sheet follows a change of speed, or of the setting that names the speed, made while it is open.

### Copy Reading Position
<!-- id: reader-copy-reading-position; keys: Shift-Command-P, clipboard, position text, Finished; src: TextMouth/Models/ReaderTimeWording.swift, TextMouth/ViewModels/ReaderViewModel+WhereAmI.swift -->

Copy Reading Position adds the place's time, as in "at 2:13:05 of 9:41:07 in the recording", or for a text book "at 2:10:24 of 4:20:49 at 500 words a minute", which Go to Time takes back; a finished book copies "Finished" in place of its percent, time, and time left.

### A book's own settings
<!-- id: reader-book-own-settings; keys: per-book voice, per-book speed, Voice button, Audio Settings button, Audio pitch, Reset, default audio speed, FR81; src: TextMouth/Views/Reader/ReaderView.swift, TextMouth/ViewModels/ReaderViewModel+VoiceAndSpeed.swift, TextMouth/Models/BookGlobalDefaults.swift -->

A book's own settings open from the reader's toolbar.
For a text book the button is Voice, which VoiceOver calls Change voice for this book, and its sheet, Voice & Speed for This Book, holds the book's voice, speed, and pitch and what happens when the book ends.
There Save to Global Settings, which the playback bar offers too, makes the book's voice, speed, and pitch the defaults, and Reset to Global Settings removes all three from the book, saying "Using global voice, speed, and pitch settings".
Where the book's feed, its folder, or the Reading List has a voice and speed of its own, [the sheet differs](own-voice-and-speed.md#settings-for-one-book-there).
For an audiobook the button is Audio Settings, named the same on screen and by VoiceOver.
Its sheet, Audio Settings for This Book, holds two sliders, then what happens when the book ends, Save to Global Settings, and Reset while the book has settings of its own.
- Audio speed is one slider VoiceOver reads as "Audio speed, 1.25 times speed", which moves by 0.05 times.
- Audio pitch, under it, reads as "Audio pitch, 1.25 times pitch", from 0.5 to 2 times in steps of 0.05.
  Its hint is "Changes the pitch in steps of 0.05 times".
  It raises or lowers the recording without changing its speed, and 1 times plays the recording as it is.
  Its heading on screen is Audio Pitch.
- A pitch other than 1 has costs of its own, which [Speed and pitch](reads-audiobooks.md#speed-and-pitch) lists.
- An audiobook's pitch never reaches the voice: Where Am I? and the other words TextMouth speaks keep the voice's own pitch.

An audiobook with no speed of its own plays at the default audio speed, and one with no pitch of its own at the default audio pitch, both 1.0 times until others are saved; an open one takes a new default at once, and the sheet open in another window shows the new default its Reset goes to.
Both defaults are also set with sliders in the Playback tab of Settings (see [Settings](settings.md#audiobooks)).
Save to Global Settings makes the book's speed and pitch those defaults and says so: "Default audio settings: 1.5 times speed, 1.0 times pitch".
- VoiceOver calls it Save this book's audio speed and pitch as the global defaults.
- The playback bar offers it too while the book has settings of its own.
- Its hint is "Updates the default audio speed and pitch for every audiobook without settings of its own."
Reset removes the book's own speed and pitch together, and says where they went: "Audio settings reset to 1.5 times speed, 1.0 times pitch".
- Its words are Reset to Normal Speed and Pitch while both defaults are normal, which VoiceOver calls Reset to normal audio speed and pitch.
- Once either default is another, its words are Reset to Global Settings, which VoiceOver calls Reset this book's audio speed and pitch to the global defaults.
- Its hint names the speed and pitch it goes to, as in "Resets this book to 1.0 times speed, 1.0 times pitch".

## Go Back
<!-- id: reader-go-back; keys: Command-[, Return button, last jump, previous position, undo jump, link within the book; src: TextMouth/ViewModels/ReaderViewModel+Bookmarks.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/Views/Reader/BookSearchView.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift -->

Go Back (Command-[), in the Navigate menu, and the toolbar's Return button, which VoiceOver calls "Return to previous reading position" and which is there only while there is a place to return to, take a reader back to where its last jump began.
The jump may have been to a search result, a heading, a bookmark, a page, a percent, or a time.
VoiceOver says "Returned to previous position."
Only the last jump is remembered, and Go Back with no place to return to says "No previous position to return to."
A link in a book's own pages moves only the text: after one, Go Back brings the text and VoiceOver back to the link, which VoiceOver reads, and moves no speech.
A second Go Back then takes the speech back from its own last jump, if it made one.

## The Book menu
<!-- id: reader-book-menu; keys: Edit Text With, Retranscribe Audio, Clean Up Transcript, Delete Transcript, Edit Audio, Move to Library, Export; src: TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/Models/BookTextEditWording.swift, TextMouth/App/MenuCommands.swift -->

The Book menu holds:

- Edit Text in Default Editor and Edit Text With…, available for a text book and a transcribed audiobook, a feed's episode included, but not a feed's article,
- then Transcribe Audio…, available for an audiobook and named Retranscribe Audio… once it has a transcript,
- Attach Transcript…, available for the audiobooks Transcribe Audio… is available for (see [Transcribing an audiobook](transcribing.md)),
- Clean Up Transcript (Experimental)… and Delete Transcript…, for a transcribed one,
- [Describe Pictures…](describing-pictures.md), for an EPUB,
- Edit Audio…, for an audiobook other than a feed's episode (see [Editing audio](editing-audio.md)),
- Move to Library…, for an episode or article downloaded in its feed (see [Feed, episode, and article commands](feed-commands.md)),
- [Reload from Web](book-information.md#web-address-and-reading), for a book added from a web address,
- and last Remove Password…, for a book you unlocked with its password (see [Documents protected by a password](import-progress-and-errors.md#documents-protected-by-a-password)).

File menu, Export… exports the reader's book.

## Edit Manifest
<!-- id: reader-edit-manifest; keys: manifest.json, audiobook of tracks, Edit Manifest With, default editor; src: TextMouth/Models/BookManifestEditWording.swift, TextMouth/Services/BookManifestEditing.swift, TextMouth/ViewModels/ReaderViewModel+ManifestEdit.swift -->

Book menu: Edit Manifest in Default Editor and Edit Manifest With… open an audiobook of tracks' manifest.json in your editor (see [The audiobook manifest](audiobook-manifest.md#editing-an-imported-books-manifest)); they are unavailable for any other book.
