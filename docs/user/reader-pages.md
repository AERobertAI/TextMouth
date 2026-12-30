# Pages in a reader
<!-- id: reader-pages-page; keys: page numbers, page labels, printed page, page break, PageBreak; src: TextMouth/Parsers/BookPages.swift, TextMouth/Models/ReaderPageWording.swift, TextMouth/ViewModels/ReaderViewModel+Pages.swift -->

Part of [TextMouth's documentation](../../README.md).

The reader window itself and its menus are in [Reader windows](reader-windows.md).
On the iPhone, Go To takes a page too, and its Settings have a Pages section (see [Go To's value](reader-on-iphone.md#go-tos-value)).

## Pages
<!-- id: reader-pages; keys: page labels, roman numerals, printed page numbers, PageBreak, page list; src: TextMouth/Parsers/BookPages.swift, TextMouth/Models/PageReaderVersions.swift, TextMouth/Base/WordRange.swift, TextMouth/Models/TextAnchorFinder.swift, TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift -->

A book can have pages numbered as its source numbers them, such as 12, xii, or A-3 ([What TextMouth reads](reads-pages-and-limits.md) says which books have them).
In a [DAISY audiobook](reads-pages-and-limits.md#pages-in-daisy-books), a page begins where the book marks it in the recording.
In text it begins at its first whole word.
The page mark adds no words or sound to what you hear.
In a braille book, [the choice of braille or print numbers](settings-braille.md#use-print-page-numbers-in-braille-books) also applies to the page shown on screen and to search results.
In Chinese, Japanese, Thai, Lao, Khmer and Burmese, TextMouth uses the device's dictionaries to find word breaks without spaces.
These breaks also guide skips by time, voice changes, the word highlighted in formatted text and the estimate of your place when an edit removes the words around it.

## A page break inside a heading
<!-- id: reader-page-break-inside-heading; keys: pagebreak, epub:type, page-list, Part 9Two, heading text; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/Parsers/HTMLReadingText.swift -->

In an EPUB or HTML book, the number of a page break inside a heading is no part of the heading, as it is no part of the text.
A heading written "Part 9Two", with the page break's number between the words, is the heading "Part Two" in the text, in Show Headings, and for Next Heading, and page 9 begins where the heading does.

## Page as a navigation unit
<!-- id: reader-page-as-navigation-unit; keys: SkipUnit, skip unit, navigation unit, cycle units, one page; src: TextMouth/ViewModels/ReaderViewModel+Pages.swift, TextMouth/ViewModels/SettingsViewModel.swift, TextMouth/Models/ReaderPageWording.swift -->

Page is a navigation unit, between Paragraph and Heading in the list of units.
With Page chosen, Skip Forward and Skip Backward move by page, and Cycle Forward Navigation Unit and Cycle Backward Navigation Unit stop at it.
A book without pages has none to move by: the cycle passes Page over there, and Skip Forward or Skip Backward with Page chosen says "This book has no pages." and moves nothing.
Neither has a book of only one page, which has no other page to go to: there the pickers leave Page out, and a skip by Page says "This book has only one page." and moves nothing.

## Navigation unit pickers in a book without pages
<!-- id: reader-navigation-unit-pickers-book-without; keys: navigationUnitChoices, skip unit pickers, Playback tab, playback bar; src: TextMouth/ViewModels/ReaderViewModel+Pages.swift, TextMouth/Views/Reader/PlaybackControlsView.swift -->

For a book without pages, the playback bar's navigation unit pickers, the one VoiceOver calls Navigation unit or the two called Forward navigation unit and Backward navigation unit, leave Page out of their lists.
The exception is Page when it is the unit in force: it stays in the list so that the picker shows its value.
The four skip unit pickers in the Playback tab of Settings (see [Settings](settings.md)) list Page for every book.

## Skip by page
<!-- id: reader-skip-page; keys: nextPage, previousPage, Return button, previous reading position; src: TextMouth/ViewModels/ReaderViewModel+Pages.swift, TextMouth/Parsers/BookPages.swift, TextMouth/Models/ReaderPageWording.swift -->

With Page chosen, Skip Forward moves to the start of the next page and says its label, as in "Page 13", and Skip Backward moves to the start of the page being read, or to the start of the one before it when the reading position is within 10 characters of that start, and says its label.
In a recording, those 10 characters count as one second.
Within five seconds of a move, Skip Backward goes to the page before the one that move landed on, although a playing book has read on.
On the last page Skip Forward does nothing, and at the start of the first page, or before it, Skip Backward does nothing.
Pages that begin at one place are one stop, and the label said is the last of them.
A page that begins in a section you skip, or after the book's last word, is passed over.
Each move keeps the place it began at for the toolbar's Return button, which VoiceOver calls "Return to previous reading position".

## Go to Page
<!-- id: reader-go-page; keys: goToPage, jump to page, page panel, repeated label; src: TextMouth/ViewModels/ReaderViewModel+Pages.swift, TextMouth/Models/ReaderPageWording.swift, TextMouth/Views/Reader/ReaderJumpPanels.swift, TextMouth/Models/KeyboardShortcut.swift -->

Go to Page… (Option-Command-G) opens a panel below the status row with one field, labelled "Page", whose hint says how many pages the book has and what to type, as in "This book has 300 pages, from i to 300.
Type a page as the book numbers it, such as 12 or xii."
(a book of one page names it: "This book's only page is 1.")
The field starts at the label of the page being read, empty before the first page, and has the keyboard.
Return, or Jump, goes to the start of the page typed and says "Jumped to page 12."; Escape, or Cancel, closes the panel.
On the page you are on already, Return takes you back to its start and says the same.
If you came from Formatted Text, VoiceOver goes back into it: after a jump to the page's first paragraph, and after Cancel to the paragraph you came from.
If you came from Plain Text, it goes back to the text, which begins at your place in the book.
If you came from a control such as Play, it goes back to that.
And if you've taken VoiceOver out of the open panel, it stays where it is when the panel closes.
From anywhere else, such as Play or the page's button in the status row, it goes back there.
Capitals and spaces around the page don't matter: "XII" is page xii.
A label that more than one page has, such as "2" on the plates and in the text, goes to the first such page after the page being read, or to the first in the book when none comes after it, and the jump says which of them it reached, counting from the first in book order:

- "Jumped to page 2, the second page labelled 2.", or
- "Jumped to page 2, the first page labelled 2." after the wrap.

The count is in words up to the tenth and in figures after, as in "the 11th page labelled 2".
So on a label that several pages share, each Return goes on to the next of them.

## Where Go to Page puts the cursor
<!-- id: reader-where-go-page-puts-cursor; keys: jumpAnnouncement, page has no words, skipped section, cursor is on page; src: TextMouth/Models/ReaderPageWording.swift, TextMouth/ViewModels/ReaderViewModel+Pages.swift -->

When the cursor does not land on the page asked for, Go to Page says where it is, and why when the book's pages say, in place of "Jumped to page 7.", so that its words agree with the status row:

- A page with no words of its own, which begins where the page after it does: "Page 7 has no words, so the cursor is on page 8."
  A last page that begins after the book's last word is reached at that word, on the page before it: "Page 9 has no words, so the cursor is on page 8."
  When no page comes before, as in a book whose only page begins after its last word, the cursor is before the page: "Page 1 has no words, so the cursor is before page 1."
- A page whose every word is in a skipped section, when the book is playing, since speech goes on with the next words it reads: "Page 40 is in a skipped section, so the cursor is on page 52."
  With the book stopped, the cursor stays on such a page, as on any other, and the jump says "Jumped to page 40."
- No reason in the pages, as when a text substitution deletes every word of the page: "The cursor is on page 52."
- A page of a label that other pages carry too is named as which of them it is, and so is the page the cursor is on, as in:
  - "The first page labelled 3 has no words, so the cursor is on the second page labelled 3.",
  - "Page 5 has no words, so the cursor is on the second page labelled 2.",
  - "The second page labelled 2 has no words, so the cursor is on page 3.", and
  - "The second page labelled 2 is in a skipped section, so the cursor is on page 3."

- A skip by Page says the label of the page the cursor reaches, as before.

## Go to Page refuses what is not a page
<!-- id: reader-go-page-refuses-what-not; keys: invalid page, page not found, Type a page number, typed page; src: TextMouth/Models/ReaderPageWording.swift, TextMouth/ViewModels/ReaderViewModel+Pages.swift -->

Go to Page… refuses what is not a page, under the field and aloud, and leaves the panel open: "Type a page number." for an empty field; "There is no page 400 in this book.
Its pages run from i to 300." for a page the book does not have; and, for a book of one page, "There is no page 400 in this book.
Its only page is 1."

## Go to Page in a book without pages
<!-- id: reader-go-page-book-without-pages; keys: pageCommandHasPages, dimmed, disabled menu item, one page, still loading; src: TextMouth/ViewModels/ReaderViewModel+Pages.swift, TextMouth/App/MenuCommands.swift, TextMouth/Models/ReaderPageWording.swift -->

In a book without pages, the Navigate menu dims Go to Page…, and its key says "This book has no pages." and does nothing.
In a book of only one page the menu dims it too, its key says "This book has only one page." and does nothing, and Where Am I? leaves the page out.
While a book is still loading, Go to Page… and Skip Forward or Skip Backward with Page chosen do nothing and say nothing, since the book may have pages.

## The page button in the status row
<!-- id: reader-page-button-status-row; keys: page button, Page 12 of 300, pageButtonHint, status row, showsPageInReader; src: TextMouth/Models/ReaderPageWording.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/Views/Reader/ReaderJumpPanels.swift, TextMouth/Parsers/BookPages.swift -->

The status row has a button beside the percent that shows the page being read, as in "Page 12 of 300", or "Before page i" before the first page; VoiceOver reads the same words as its label.
The N of "of N" is the largest page label that is a whole number, so a book numbered i to xiv and then 1 to 300 says "of 300", and a book with no such label counts its pages.
Pressing the button opens Go to Page's panel, and its hint says what a press does: "Opens jump to page controls", "Hides jump to page controls" while that panel is open, and "Switches to jump to page controls" while the percent or time panel is.
The button is drawn in a book of more than one page while "Show the page on the reader screen" is on (see [Settings](settings.md)), since a book of one page would say "Page 1 of 1" wherever you are; Go to Page… opens the panel either way.
A page the book names "Page 12" is page 12, so the button never says "Page Page 12".

## Where Am I? and the page
<!-- id: reader-where-am-i-page; keys: Where Am I, Full Summary, Before page, summary, saysPageInWhereAmI; src: TextMouth/ViewModels/ReaderViewModel+WhereAmI.swift, TextMouth/Models/ReaderPageWording.swift, TextMouth/Parsers/BookPages.swift -->

Where Am I? says the page right after the heading number, as in "Dune.
The Battle.
Heading 26 of 412.
Page 112 of 300.
30 percent.
3 hours remaining."; Where Am I?
Full Summary says it in the same place, and before the first page both say "Before page" and its label, as in "Before page i".
"Say the page in Where Am I?"
(see [Settings](settings.md)) turns it off.

## One page at a time in formatted text
<!-- id: reader-formatted-scope; keys: Show Text By, Show text by, Chapter, Page, Next page, Previous page, printed page, View menu; src: TextMouth/App/MenuCommands.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Models/BookContentMode.swift, TextMouth/Models/BookContentWording.swift, TextMouth/ViewModels/ReaderViewModel+Pages.swift, TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift -->

Formatted text shows a chapter at once until you choose Page.
You can choose while formatted text shows a book with more than one page number:
- on the Mac in the View menu's Show Text By submenu, after Show Text As; it has no key;
- on the iPhone with Show text by, the last button on the screen, which VoiceOver reads as "Show text by, Chapter, button"; each double tap changes it between Chapter and Page, and says the new one.

The choice is that book's own.
Syncing takes it to your other devices, where a book that is open takes it when you open it again.
A TextMouth older than 0.6.13 shows the chapter and keeps your choice.

With Page, the text holds one page of the book, as the book numbers its pages.
- A Next page button ends the text and a Previous page button begins it, except at the book's end and start.
  They go on from one chapter into the next.
- They change only the text: the speech goes on where it was, and the text comes back to it by the rules for Next part.
  To move the speech by page, use Skip Forward and Skip Backward with Page chosen, or Go to Page….
- After Next page or Previous page VoiceOver is on the new page's first paragraph.
  Go to Page and a skip by page, made from inside the text, take it there too (see [Following the speech](reader-windows.md#formatted-text-following-the-speech)).
- The page turns with the speech, but never while VoiceOver or the keyboard is in the text.
  Go to Spoken Passage brings the text to the speech at any time.
- A link to another page, such as a footnote's, shows that page, and Go Back returns to the link.
- What comes before the first page number, and a chapter without one, shows as a page of its own.

What to expect at a page's edge:
- A paragraph, a list, or a table stops where the page does and goes on on the next one, and a numbered list keeps its numbers.
- A page that runs from one chapter into the next shows in two parts.
- A table that runs over a page shows its header row again on the next one.
  In a book's own pages only the page where the table begins has it, so VoiceOver names no column headers on the next.
- If a page or part of a chapter begins or ends inside an [equation](what-textmouth-reads.md#equations), TextMouth's page shows just the part of its reading that fits, as ordinary text.
- In a book's own pages, what stands between two pages and isn't read aloud, such as a picture or the printed page number, is on both.
- A page of more than 200,000 characters, in a book that numbers only a few, shows in parts of its own, and Next page goes through them.
