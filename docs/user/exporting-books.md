# Exporting books
<!-- id: exporting-books; keys: Export…, BookExportSheet, copy out of the library, Convert to; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Views/Export/BookExportSheet.swift -->

Part of [TextMouth's documentation](../../README.md).

## What the Export dialog lists
<!-- id: export-dialog-kinds; keys: export kinds, checkbox, Original file, Keep originals of converted audio, .rtfd, transcript.json; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Views/Export/BookExportSheet.swift -->

The iPhone has an Export sheet of its own, for one book or for a folder's books (see [Exporting on the iPhone](exporting-on-iphone.md)).
The Export dialog on the Mac lists what the books hold: a checkbox for each kind, labelled with its size and with its number of files when there are several, or, for several books, with how many of them hold it, as in "Original file, 1.2 MB", "Audio, 12 files, 340 MB", or "Audio, 2 books, 680 MB".
The kinds are
- Audio, an audiobook's file or its tracks, as they are or in [another format](exporting-audio.md);
- Headings, an audiobook's headings as one file, with a Convert headings to pop-up that chooses CUE sheet (the first choice) or Audacity labels; listed only for a book of more than one heading;
- Bookmarks, an audiobook's bookmarks as one Audacity label file; listed only for a book with bookmarks;
- Original file, a text book's own file (an .rtfd, which is a folder, is copied whole, and its size is that of the files inside it) or,
  - for an audiobook whose import kept the originals of the audio it converted (Keep originals of converted audio, in [Settings: the Storage tab](settings-storage.md)), those files as they were before:
    - one file under its own name, or, for a book of tracks, a folder named like "Moby-Dick - Original Files", each original under its path inside the book's folder of tracks;
- Text as Markdown, the book's text with its headings, lists, and emphasis (the Convert to menu, below, can make it a web page, a word processor's document, an e-book, a PDF, or braille instead);
- Text as plain text, each chapter's words under its title, before any substitution rules;
- Text as spoken audio, for one text book at a time, its text spoken by its voice into one audio file (see [Exporting text as spoken audio](exporting-spoken-audio.md));
- Original recording, a recording as it was made, before any edits;
- Original audio (before edits), an edited audiobook's audio as it was before its first edit, which TextMouth keeps while the Original audio setting does:
  - one file named after the book, as in "Moby-Dick - Original Audio.mp3", or, for a book of tracks, the edited tracks' originals in a folder of that name;
- and Transcript, with a Convert transcript to pop-up of its own (see [Exporting captions](exporting-captions.md)):
  - JSON and Markdown, the first choice, copies its transcript.json as it is and, for an audiobook, its text as Markdown, written as Text as Markdown is (below);
  - Markdown with times and Plain text with times write the transcript's text with the time each paragraph starts at, and Plain Text its words alone;
  - a text writer writes the transcript's text;
  - WebVTT and SubRip write captions.

Kinds that none of the books hold aren't listed.
VoiceOver starts on the first checkbox, and the first kind that can be exported is checked.

## Headings and bookmarks as CUE sheets and labels
<!-- id: export-headings-bookmarks; keys: CUE sheet, Audacity labels, Convert headings to, Headings as CUE sheet, Bookmarks as Audacity labels, chapter list; src: TextMouth/Export/ChapterListWriters.swift, TextMouth/Models/BookExportWording+App.swift, TextMouth/Export/BookExportWording.swift, TextMouth/Services/BookExportService.swift -->

- The Headings checkbox is labelled with the format chosen, as in "Headings as CUE sheet", and says no size, since the file is written at export.
  Its hint, for each choice:
  - "Each heading's title and start, as a CUE sheet naming the audio as Audio exports it."
  - "Each heading's title and start, as Audacity labels, for a book with one audio file."
- The Bookmarks hint is "Each bookmark's name and place, as Audacity labels, for a book with one audio file."
  Bookmarks have one format, so there is no pop-up for them.
- The files are named "Title.cue" (or "Title.txt" for labels) for the headings, and "Title - Bookmarks.txt" for the bookmarks.
- A CUE sheet names the book's audio as Audio exports it, a FILE line for each file, and a track for each heading, with the book's title and author.
  It is UTF-8 with a byte-order mark and CRLF line ends, and a quotation mark in a title becomes an apostrophe, since the format can't hold one.
  TextMouth reads such a sheet back as the same headings.
- Exported together with Audio, the sheet names the files under the names they were saved with, any added number included.
  In those names a double quotation mark becomes an apostrophe, and a backslash a hyphen.
  If one of them wasn't exported, or changed before the sheet was written, there is no sheet, and the end says why: "An audio file this CUE sheet needs wasn't exported."
- Audacity labels mark one audio file, so they are written only for a book whose audio is one file.
  For a book of several files the export of them fails with "Audacity labels mark one audio file, and this book's audio is in N files."
- A bookmark with no name is called "Bookmark" and its number.
- A book whose headings TextMouth has not read yet fails with this sentence:
  "TextMouth hasn't read this book's headings yet.
  Open the book once, then export again."

## Share or save
<!-- id: exporting-share-or-save; keys: Share…, Share or save, sharing picker, AirDrop, Mail, Messages, Save to a Folder; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/Views/Export/BookExportModePicker.swift, TextMouth/Platform/macOS/Views/Export/BookExportSharePicker.swift -->

The dialog's first control is a pop-up named "Share or save": Share, the choice until you make another, or Save to a Folder.
Its hint is "Share opens the share sheet after exporting.
Save to a Folder writes into a folder.", and TextMouth remembers the choice for the next export.
With Share there is no folder to choose, and Export is called "Share…", hinted "Exports the checked items, then opens the share sheet."
Once the files are made, VoiceOver says how it went, as in "Exported 3 items to the share sheet.", and the Mac's sharing picker opens from that button, offering the Mac's sharing services, such as AirDrop, Mail, and Messages.
The files are made in a temporary folder of TextMouth's own, and removed once the service you chose is done with them, or once you close the picker or the dialog.
Share… is dimmed until then; the dialog then closes, unless something couldn't be exported.

## Where the files go
<!-- id: export-where-files-go; keys: Choose Folder…, New Folder, scratch folder, numbered names, never replaced, DAISY; src: TextMouth/Services/BookExportService.swift, TextMouth/ViewModels/BookExportModel.swift -->

With Save to a Folder, the files go to your Documents folder, or to the folder you last exported to since TextMouth opened.
Choose Folder… chooses another, and its New Folder button makes one; TextMouth's own data directory is refused.
One book's items go straight into the folder, except its tracks, or a DAISY book's loose files, which go into a folder named after the book: tracks are numbered in the order the book plays them and named for their chapters, as in "01 - The Harbour.mp3".
Several books get a folder each.
A name already in use gets a number, as in "Moby-Dick - Text 2.md", so nothing is ever replaced.
A very long name is shortened to make room for the number.
A long title is cut at a whole letter, and a letter keeps at most 31 accents, so that any disk takes the name.
Each file, whether copied, plain text, or converted, is made first in a scratch folder, on the same disk as the folder you chose when the Mac provides one there, and moved into that folder only once it is whole, never over a file that is already there.
So an export never replaces or removes a file that was already in the folder, and the folder never holds a half-written file, even after Stop or a failure.

## Export, Cancel, and Stop
<!-- id: export-cancel-stop; keys: Exporting 3 of 40 items, progress bar, Close button, stopped export; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Views/Export/BookExportSheet.swift -->

Return presses Export (Share… while the choice is Share), and Escape presses Cancel, or Stop while the export runs, which ends the export: the files finished so far stay in the folder, and the file being made is not kept.
VoiceOver reads Export's hint as "Exports the checked items to the folder." and Stop's as "Stops the export.
The file being made is not kept."
A progress bar says how far it has got, as in "Exporting 3 of 40 items…"; while one book's text is converted, it names the chapter it has reached, as in "Exporting chapter 3 of 12…".
With several books it counts the items, and the bar still moves inside a long one.
Nothing is announced as it goes; VoiceOver and a braille display read the progress when you move to it.
After the last chapter it says "Writing the file…", and the bar stands still meanwhile, which for braille includes its translation.
At the end VoiceOver says how it went, as in "Exported 3 items to Documents.", and the dialog closes, unless the export was stopped or left something out: then it stays open, saying what couldn't be exported and why, and Cancel becomes Close.
Something you checked that has gone since the dialog opened is counted among what couldn't be exported, with the reason "This item is no longer available to export.", and the rest is exported.
[Pictures left out of an EPUB](#pictures-in-an-epub) count too, as in "Left 2 pictures out of Moby-Dick - Text.epub: map.tif and chart.bmp."

## Books in the cloud
<!-- id: export-books-in-cloud; keys: not downloaded, Download Now, iCloud, Dropbox; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Services/BookExportService.swift -->

Nothing is downloaded.
A kind whose files are only in the cloud, in a library in the cloud or a synced one, says "in the cloud" and can't be checked, and the books it leaves out are named, as in "Moby-Dick isn't downloaded.
Download it first: select it in the library, then choose Download Now."
An audiobook with even one of its tracks in the cloud counts as in the cloud, its headings and bookmarks too, since the other tracks alone would be a book with holes.
When one book's file is gone and nothing can download it, as with sync off, the dialog doesn't list the file and says "This book's file isn't on this Mac."
A text book's text needs no file: it is exported from the text TextMouth saved.

## Converting a book's text
<!-- id: converting-book-text; keys: Convert to, text formats, Markdown HTML RTF Word OpenDocument EPUB PDF BRF PEF; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/ViewModels/BookExportModel.swift -->

### The Convert to pop-up
<!-- id: export-convert-to-pop-up; keys: Convert to, hints, format choices, Word (.docx), Word 97-2003 (.doc), OpenDocument Text (.odt); src: TextMouth/Models/BookExportWording+App.swift, TextMouth/Export/BookExportWording.swift, TextMouth/Views/Export/BookExportSheet.swift -->

While Text as Markdown is checked, a pop-up named "Convert to" sits beside it, and VoiceOver reaches it right after the checkbox.
Its label is "Convert to", its value is the choice made, and its hint is that choice's hint.
The choices are Markdown, HTML, RTF, "Word (.docx)", "Word 97-2003 (.doc)", "OpenDocument Text (.odt)", EPUB, PDF, BRF, and PEF, and their hints are:

- Markdown: "The book's text as Markdown, with its headings, lists, and emphasis."
  The Text as Markdown checkbox has the same hint while Markdown is chosen.
- HTML: "A web page of the book's text, with a contents list linking each heading."
- RTF: "Rich text, with each heading at its outline level, for Word, Pages, and TextEdit."
- Word (.docx): "Word document, with each heading at its outline level, for Word, Pages, and other word processors."
- Word 97-2003 (.doc): "Word 97-2003 document, with each heading at its outline level, for Word, Pages, and other word processors."
- OpenDocument Text (.odt): "OpenDocument text, with each heading at its outline level, for LibreOffice and other word processors."
- EPUB: "An e-book with the book's headings, contents, and any page numbers, for Apple Books and other reading apps.
  A book imported from an EPUB keeps its pictures."
- PDF: "A tagged PDF for printing and sharing.
  Screen readers find its headings, lists, tables, links, and picture descriptions, and its headings are its outline."
- BRF: "Braille Ready Format: pages of braille, for braille displays and embossers."
- PEF: "Portable Embosser Format: pages of Unicode braille in XML, for embossers."

### What a dialog starts on and keeps
<!-- id: export-convert-choice-kept; keys: default format, remembered choice, Markdown default; src: TextMouth/ViewModels/BookExportModel.swift, TextMouth/Views/Export/BookExportSheet.swift -->

Every Export dialog starts on Markdown, so an export that leaves the menu alone gives the Markdown file, named like "Moby-Dick - Text.md", and a dialog keeps the choice made in it until it closes.
Only a text book's Text as Markdown checkbox has this menu, Convert to.
An audiobook's Transcript has Convert transcript to, which starts on JSON and Markdown and gives its transcript.json byte for byte and its text as Markdown; its other choices are in [Exporting captions](exporting-captions.md).

### The checkbox's name when a format is chosen
<!-- id: export-text-checkbox-name; keys: Text as HTML, no size, checkbox label; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/Views/Export/BookExportSheet.swift -->

While a format other than Markdown is chosen, the checkbox is named for the choice, as in "Text as HTML" or "Text as Word (.docx)", and "Text as HTML, 2 books" for several books.
It then gives no size, since a converted file's size is known only once it is written; with Markdown chosen it keeps its size.
Its hint is "The book's text as HTML, made from its Markdown.", with the format's name in place of HTML.

### File names of converted text
<!-- id: file-names-converted-text; keys: Text.html, Text.rtf, Text.docx, Text.doc, Text.odt, Text.epub, Text.brf, Text.pef; src: TextMouth/Models/BookExportWording+App.swift, TextMouth/Services/BookExportService.swift -->

Each book gets its own file, named like the Markdown's but with the format's ending, as in
- "Moby-Dick - Text.html",
- "Moby-Dick - Text.rtf",
- "Moby-Dick - Text.docx",
- "Moby-Dick - Text.doc",
- "Moby-Dick - Text.odt",
- "Moby-Dick - Text.epub",
- "Moby-Dick - Text.brf",
- or "Moby-Dick - Text.pef",
- and numbered when the name is in use, as in "Moby-Dick - Text 2.html".

### Converting several books
<!-- id: converting-several-books; keys: Couldn't export, one at a time, failure sentence, translator; src: TextMouth/Services/BookExportService.swift, TextMouth/Models/BookExportWording+App.swift -->

TextMouth converts the books one at a time, and the dialog's progress bar and Stop work as in any export.
Stop ends a braille export at once, even while its translation runs.
A book that cannot be converted is named in the sentence VoiceOver says at the end, with why, and the other books still export.
When Word's writer cannot make a book, the sentence is "Couldn't export Moby-Dick - Text.doc: The book's text could not be made into a Word 97-2003 document."
When the braille translation fails, the sentence is the translator's, as in "Couldn't export Moby-Dick - Text.brf: TextMouth could not translate this braille."
(see [Import errors: braille files](import-errors-braille.md) for its other sentences).

## What a converted file holds
<!-- id: what-converted-file-holds; keys: content.md, walk of content.md, converted text; src: TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Export/TextExportFileWriter.swift -->

### Where the text comes from
<!-- id: where-text-comes-from; keys: content.md, Edit Text, substitution rules, one base, Markdown footnotes; src: TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Export/TextExportFileWriter.swift, TextMouth/Parsers/MarkdownFootnotes.swift, TextMouthProductionTests/MarkdownFootnoteTests.swift -->

The text is the book's content.md, the Markdown TextMouth reads, with any edits you made in Edit Text (see [Editing a book's text](editing-book-text.md)), before any substitution rules.
TextMouth writes each format from that text, including Markdown itself.
In Markdown, HTML, EPUB and Word (.docx), a [Markdown footnote](reads-text-files.md#footnotes-in-markdown) becomes a numbered item where you wrote the note.
The file has the note once, even if several marks led to it.
The marks and their links are left out.

### A chapter nested too deeply
<!-- id: export-nested-too-deeply; keys: nesting limit, Export as Written, Cancel Export, quotes, lists, emphasis, flatten, Edit Text; src: TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Export/ExportDeepChapter.swift, TextMouth/Models/BookExportDeepChapterWording.swift, TextMouth/Models/BookExportWording+App.swift, TextMouth/Parsers/RawChapterLines.swift, TextMouth/Platform/macOS/Views/Export/ExportDeepChapterAlert.swift, TextMouth/Export/MarkdownNestingWording.swift -->

A chapter whose text nests quotes, lists, or emphasis more than 128 levels deep can't be exported with its structure, to any text format but Plain Text.
No real book comes near it: the deepest nests 12 levels.
The count includes the lines of a code block, and counts every two columns of indentation as a level, so a code line of 129 ">" marks, or of 258 spaces before "- ", counts too.
Edit Text refuses such a change ([Editing a book's text](editing-book-text.md)).

When the export reaches such a chapter, it stops and asks, in an alert over the Export dialog.
VoiceOver reads the alert's title, its message, and each button's hint as it opens.
- The title is "Chapter 2 of Deep Notes nests too deeply", or "The text of Deep Notes nests too deeply" for a book whose text has no chapter markers.
  The chapter is named by its number, never by its title.
- The message says "Chapter 2 of Deep Notes nests quotes, lists, or emphasis more than 128 levels deep, which TextMouth can't export with its structure." and what each button does.
- **Export as Written**, which Return presses, writes that chapter as plain paragraphs of its lines, with its quote and list marks kept as characters, and exports everything else as usual.
- **Export Every Such Chapter as Written** does the same for every such chapter of this export without asking again.
  It is offered only while more chapters, or more text files, follow.
- **Cancel Export**, which Escape presses, stops the whole export: nothing more is written, and files already written stay.
  It ends as Stop does, so the book's text file is not written either.
  Stop, or closing the dialog, while the alert is open answers it so.

At the end, TextMouth names each book it exported with such a chapter, even if you chose for all of them at once.
For example, "In 1 book (Deep Notes), deeply nested text was saved as plain paragraphs with its formatting marks."
A book with a blank title is called "Untitled", as in the name of its exported file.
If you stop, you hear about the files already finished.

What as written means:
- The lines between two blank lines are one paragraph, joined by line breaks, so a book whose source was hard-wrapped does not become a paragraph for each line.
- Each line is trimmed of the spaces and tabs at its ends, and blank lines are dropped.
- The backslashes TextMouth's importers write before punctuation are taken out, so the words read as they were.
- TextMouth's own page and heading markers are no words: a page marker keeps its place where the format keeps pages, and its comment is not written.
  Another HTML comment stays as words.
- Nothing nests: a chapter of a thousand ">" marks is one paragraph holding them.

The Plain Text export never asks: it writes a deep chapter's words as written, without TextMouth's marker comments or its backslashes.
It names those books at the end too.
The reader shows and speaks such a chapter the same way.
A place saved in one before TextMouth kept the words of its places may land on other words.
An export that can't ask, with no one to ask, says "Couldn't export Deep Notes - Text.md: Chapter 1 of this book nests quotes, lists, or emphasis more than 128 levels deep, which TextMouth can't export safely.
Choose Edit Text, flatten the nesting, and save; then export again." for that book, and writes the others.

### What every format leaves out
<!-- id: what-every-format-leaves-out; keys: chapter markers, page lines, raw HTML, alt text; src: TextMouth/Export/ExportDocumentWalker.swift -->

The words of every format leave out content.md's chapter-marker lines, its page lines, its navigation annotations, and any raw HTML.
The marker lines do serve some formats: an EPUB makes its chapters and pages of them, a web page marks where each page begins, and braille shows the numbers of the printed book's pages (see [The pages of the printed book](exporting-braille.md#the-pages-of-the-printed-book)).
Word, OpenDocument, and RTF files say nothing of pages.
A picture becomes its alternative text, as plain words, except where an EPUB keeps it ([Pictures in an EPUB](#pictures-in-an-epub)) or a PDF does ([PDF](#pdf)).
When the export keeps a table, the cells carry no added commas or column names.
TextMouth reads commas between them when you import the file as a new book.

### Headings and the book's title
<!-- id: headings-book-title; keys: level-1 heading, chapter title, untitled chapter; src: TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Export/TextExportFileWriter.swift -->

A chapter with no heading of its own gets its title as a level-1 heading, as the reader's heading list shows it.
The book's title becomes a level-1 heading, written first, only when the text has no level-1 heading, and never in the Markdown.

### Titles, authors, and links
<!-- id: titles-authors-links; keys: http https mailto, percent-encoded, EPUB checker, metadata; src: TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Export/EPUBLinkAddress.swift -->

Each file but a BRF and the Markdown carries the book's title, and its author when the library has one (a BRF has no place for them, and the Markdown is only the book's text).
In Markdown, HTML, RTF, Word (.docx), OpenDocument, EPUB, and PDF, only http, https, and mailto addresses become links; any other link is plain text.
An EPUB, a Word (.docx), an OpenDocument file, and a PDF write the address so that an EPUB checker accepts it (a character outside ASCII is percent-encoded), and a link it cannot write that way, one with a port past 65535, say, or a host with letters outside ASCII, is written as its words alone.
So is a link in a .docx with an address longer than 2,083 characters.

### How Markdown is written
<!-- id: how-markdown-written; keys: backslash escapes, emphasis, Markdown writer; src: TextMouth/Export/MarkdownExportWriter.swift -->

Markdown is written from the walk of content.md, not copied from it: headings, paragraphs, lists, quotes, code, tables, and web and mail links, with emphasis and strong emphasis kept.
It has a backslash only where Markdown needs one:
- before `*`, `` ` ``, `[`, `]`, `|`, `~`, and `<`,
- before an underscore outside a word, an ampersand that would begin a character reference, a number sign that would close a heading, and a backslash that precedes punctuation or ends a line,
- and before the first character of a line that would begin a heading, a list, a quote, or a numbered item.

A numbered list that counts backwards or skips numbers is written as several lists, since Markdown takes only a list's first number, and every other one has ")" after its numbers in place of ".".
A lettered or Roman list keeps its style in a comment on the first item of each part.
Other Markdown readers may show digits.

A comma, period, colon, question mark, quotation mark, or apostrophe has none, so a sentence stands in the file as it reads, where content.md may put a backslash before each of them.
The Transcript's Markdown is written the same way.

### HTML
<!-- id: export-html; keys: XHTML, contents list, navigation landmark, lang attribute, doc-pagebreak, page numbers; src: TextMouth/Export/HTMLExportWriter.swift, TextMouth/Export/XHTMLMarkup.swift -->

HTML is a web page (XHTML), and it carries the book's language when the book has one.
When the text has headings, the page has a contents list, a navigation landmark named "Contents", that links each heading; the list leaves out the book's own title heading.
A book that skips heading levels (a level 1, then 3, then 2) has one nested list for them, the 3 and the 2 beside each other under the 1.
The page carries the book's language only when it is a well-formed language tag, and so do the PEF, EPUB, Word (.docx), and OpenDocument files.
Where a page of the book begins, the web page has an empty element with the role `doc-pagebreak`, named by the page's number.
It shows nothing on the screen; TextMouth reads it back as a page, and other programs that know the role can.

### RTF
<!-- id: export-rtf; keys: outline levels, heading sizes, bullet and tab, TextEdit Pages; src: TextMouth/Export/RTFExportWriter.swift -->

RTF headings are bold and larger, from 22 point at level 1 down to 13 point at level 6, and carry outline levels, so TextMouth reads them back as headings at the same levels.
A list is a run of paragraphs, each starting with a bullet or a number and a tab.
A table of more than 63 columns becomes a paragraph for each row, its cells apart by tabs.

### Word (.docx) and OpenDocument Text (.odt)
<!-- id: export-docx-odt; keys: docx, odt, heading styles, outline levels, navigation pane, Navigator, LibreOffice, header row; src: TextMouth/Export/DOCXExportWriter.swift, TextMouth/Export/DOCXBody.swift, TextMouth/Export/ODTExportWriter.swift, TextMouth/Export/ODTBody.swift, TextMouth/Export/WordProcessorLook.swift, TextMouth/Export/ExportZIPFile.swift -->

TextMouth writes both itself, on the Mac and on the iPhone.
A heading is a real one, in the style "Heading 1" to "Heading 6" at its outline level, which is what a word processor's list of headings and a screen reader's heading commands go by.
The document's properties hold the book's title, its author when the library has one, its language, and the date of the export, and the text is marked with the language too.

- A list is the word processor's own, with the book's numbers, and a list inside another is one level deeper.
  TextEdit shows its own marks instead: a bullet for each item of a Word document, even one that Word made, and in an OpenDocument one a count from 1.
  The RTF export has the numbers as text, which TextEdit shows as they are.
- A table is a table, and its first row is marked as the header row when the book marks it.
  One of more than 63 columns is a paragraph for each row, its cells apart by tabs.
- An OpenDocument list can't hold a table, so there the list ends before the table and goes on after it, with the numbers it would have had.
- A quote is set in, code is in Courier New, and a break between two parts of the text is a line across the page.
- Text in a right-to-left language runs from the right.
  In a book that names no language, each paragraph goes by its first letter.
- The finished file is read back before it takes its place.
  One that isn't whole is removed, and the export says "The document could not be written.", with the reason where the system gives one: a full disk, or the system's own words.

### Word 97-2003 (.doc)
<!-- id: export-word-97-2003; keys: doc, navigation pane, outline levels, compound file, lists, tables; src: TextMouth/Export/WordDocExportWriter.swift, TextMouth/Parsers/CompoundFileWriter.swift, TextMouth/Views/Export/TextExportWriter.swift -->

TextMouth writes Word 97-2003 (.doc) itself, on both the Mac and the iPhone, from the same walk of the book that Word (.docx) uses.
Each heading uses Word's built-in "Heading 1" to "Heading 9" style at its outline level, so Word's navigation pane and screen readers list it.
It holds bold, italic, code font, block quotes, thematic breaks, right-to-left text, and every Unicode character in one piece.
It writes native Word lists with the book's numbers, native Word tables with their header row (tab-separated paragraphs past 63 columns), and the book's title and author in the document's summary properties.
Against Word (.docx), it leaves out clickable link addresses (keeping the links' words) and the book's language tag.

### How an EPUB is made
<!-- id: export-epub-how-made; keys: EPUB 3 writer, walk of content.md, chapters and pages; src: TextMouth/Export/EPUBExportWriter.swift, TextMouth/Export/EPUBPackageBuilder.swift -->

EPUB is an EPUB 3 e-book, made by TextMouth's own writer from the same walk of content.md that the other converted formats are written from, with the chapters and the pages kept as well as the words (see EPUB 3, below).
It is written for a reader who navigates by headings and pages, and states only what is true of the file.

### PDF
<!-- id: export-pdf; keys: tagged PDF, PDF/UA, outline, structure tree, alternative text, artifact, Letter page; src: TextMouth/Export/PDFExportWriter.swift, TextMouth/Export/PDFPageComposer.swift, TextMouth/Export/PDFFileRewriter.swift, TextMouth/Export/PDFStructure.swift -->

PDF is a tagged PDF of Letter pages with an inch of margin, in the look of the Word export, for printing and for sharing with people who want pages.
A screen reader reads it by its tags, not by where the ink is, so the order is the book's:

- headings at the book's levels, and the same headings as the outline, which Preview shows as the table of contents;
- paragraphs, each one element even where a page ends inside it, block quotes, and code with its line ends;
- lists with each item's mark and body, and tables whose first row's cells head their columns, on every page a table goes on to;
- links tied to their words;
- pictures with their descriptions, for a book whose pictures an EPUB export keeps too.

Nothing is said for what only decorates: a picture without a description, a table's rules, a thematic break, and each page's number.
The file names the book's language, so a screen reader can choose its voice by it, and asks for the book's title to be shown in the title bar.
Text written from right to left, a hard line break, and code carry their exact words in reading order, and a ligature copies out as its letters.

The file says it is a PDF/UA-1 file only when that is true of the book: it has a title and a language, every picture has a description, and its headings begin at level 1 and never go down two levels at once.
A book that does not meet that is tagged the same, with its headings at the levels it gives them.

What a PDF leaves out:

- the book's own page numbers, since a PDF's pages are its own;
- the language of a passage in another language than the book's, which the book's text does not record;
- links inside the book, such as a note's, which no converted format keeps.

In Hindi, Bengali, Tamil, Burmese, Khmer, and most other scripts of India and Southeast Asia (not Thai), the pages look right, but Preview, and so VoiceOver in it, reads some words with letters in another order or missing.
Choose EPUB or Word for a book in one of them.

If the pages cannot be given their tags, the export writes no file, since TextMouth makes no untagged PDF, and says "The PDF could not be written with its tags for screen readers.
Choose EPUB or Word instead."
For reading with a screen reader or in braille, EPUB, HTML, and Word keep the same structure and reflow; a PDF's lines and pages are fixed.

## EPUB 3
<!-- id: epub-3; keys: EPUB 3, e-book export, XHTML chapters; src: TextMouth/Export/EPUBExportWriter.swift, TextMouth/Export/EPUBPackageBuilder.swift -->

### Files in an EPUB package
<!-- id: epub-package-files; keys: mimetype, container.xml, nav.xhtml, content.opf, 256,000 bytes, ZIP order; src: TextMouth/Export/EPUBExportWriter.swift, TextMouth/Export/EPUBPackageBuilder.swift -->

The package holds, in the order the ZIP does, `mimetype` (stored, first), the container file, the book's pictures, if it keeps any, in a folder named `images`, a file of XHTML for each chapter, the navigation document (`nav.xhtml`), and the package document (`content.opf`).
A chapter that passes about 256,000 bytes goes on in another file, which begins where a heading does once the first is past that size, or after four times as much where there is none.

### Pictures in an EPUB
<!-- id: epub-pictures; keys: alternative text, JPEG, PNG, GIF, SVG left out, not downloaded, azw3, FU135; src: TextMouth/Services/Export/BookExportPictures.swift, TextMouth/Export/ExportPicture.swift, TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Parsers/KindlePictures.swift, TextMouth/Models/BookExportWording+App.swift -->

An EPUB made from a book you imported as an EPUB, or as a newer Kindle book (an .azw3, or a .mobi that holds the newer format too), keeps the book's pictures where they stand, in tables too.
They are read from the file you imported, which the book's package keeps.

- A picture's alternative text is the words TextMouth has for it: the author's, yours, or those Describe Pictures wrote, which still begin "Image, described by the computer:".
  TextMouth's note ("Image, no description.") is not exported as alternative text; a picture without words has an empty alternative text, which tells a screen reader to pass over it.
- JPEG, PNG, GIF, and WebP pictures are kept, up to 64 MB each.
- A picture of another kind, such as SVG, TIFF, or BMP, and one that is damaged or missing, is left out.
  Its words stay as text, and the end of the export names it: three names at most, then how many more.
- Nothing is downloaded.
  When the book's own file isn't on this device, the EPUB has no pictures, and the end says "Left the pictures out of Moby-Dick - Text.epub: the book's own file isn't downloaded."
- Pictures can't be exported yet from other kinds of books, such as Word documents, web pages, KFX books, and older Kindle books.
  Their words stay as text, and the end says "Left the pictures out of Moby-Dick - Text.epub: TextMouth can't export pictures from this kind of book yet."
- These are left out and not named: a picture on the web in a book that keeps its others, a drawing inside a page's own markup, a cover wrapped in SVG, and the pictures of a PDF, since its text doesn't name them.

### The navigation document
<!-- id: epub-navigation-document; keys: nav.xhtml, page list, toc landmark, Pages; src: TextMouth/Export/EPUBPackageBuilder.swift -->

The navigation document has a contents list (a navigation landmark named "Contents") nested by the headings' levels, which links
- every heading, every chapter, and every place the book's own contents point at,
- and, for a book with pages, a page list (named "Pages", hidden from the page as EPUB intends) that links every page and is read by the reading system's page navigation.

A page whose label would be empty is named by its number.

### Headings in an EPUB
<!-- id: epub-headings; keys: Untitled, empty book, zero-width characters; src: TextMouth/Export/EPUBPackageBuilder.swift, TextMouth/Export/EPUBExportWriter.swift -->

A heading is a real heading at its level.
A chapter that begins with words before any heading gets a contents entry named for the chapter, or the book, and no heading added;
- a chapter with a title and no blocks leaves the contents,
- and a heading made only of characters XML forbids, or of zero-width ones, is written as a target with no heading and listed as "Untitled".

An empty book is one empty chapter, which is valid, though TextMouth's own reader says it has nothing to read.

### The package document
<!-- id: epub-package-document; keys: content.opf, identifier, accessibility metadata, right-to-left, dc:language; src: TextMouth/Export/EPUBPackageBuilder.swift, TextMouth/Export/XHTMLMarkup.swift -->

The package document names
- the book's identifier (its library identity, so exporting a book twice gives one identifier), title, author, and series (with its number when written as digits with points between them),
- its language where the book has one ("und", undetermined, where it does not, and then the chapters carry no language and each block takes its direction from its words),
- and the date of the export.

A book in a right-to-left language or script, such as Hebrew, Arabic, Persian, Urdu, or a language written in Arabic letters, gets right-to-left text and page progression.
The accessibility metadata says
- textual, and visual too for a book that keeps pictures,
- sufficient as text, unless a picture has no words that say what it shows, and alternative text only when every picture has them,
- no hazards, or, when a picture may move (a GIF, a WebP, or an animated PNG), that they are unknown,
- a table of contents and a reading order always,
- structural navigation only when the book has headings of its own,
- and page navigation and page break markers only when it has pages,
- with a summary in plain words, as in "This book was exported from TextMouth as text only.
  Its headings are real headings, and the contents list links them.
  It has a page list, and the start of each page is marked in the text.
  It has no pictures, sound, or video, and the text of a picture's description is kept as text."
  With pictures it says "text and pictures", and whether every picture has alternative text.

It claims conformance to no standard.

### What an EPUB leaves out
<!-- id: epub-leaves-out; keys: cover, styles, table cell pages; src: TextMouth/Export/EPUBExportWriter.swift, TextMouth/Export/EPUBPackageBuilder.swift -->

It holds no styles, raw HTML, heading annotations as headings, or cover, and no character that XML forbids.
A page that begins in a table cell stays in the cell; a contents place in a cell moves to just before the table.

### Checking the EPUB file as it is written
<!-- id: epub-checked-as-written; keys: CRC, read back, disk may be full, scratch file; src: TextMouth/Export/EPUBExportWriter.swift, TextMouth/Export/EPUBPackageBuilder.swift -->

The file is written to a scratch file and opened again before it is moved into place: every part must read back whole with the checksum the ZIP stores for it, else the file is removed and the export fails with "The EPUB file could not be written."
A failed write says "The EPUB file could not be written, because the disk may be full.", or, for a volume that is read-only or a permission that is missing, "The EPUB file could not be written: " and the system's words.

### What an EPUB reads back as
<!-- id: epub-reads-back-as; keys: round trip, import of own export, heading rows; src: TextMouth/Export/EPUBExportWriter.swift, TextMouth/Parsers/EPUBParser.swift -->

What an EPUB reads back as, when TextMouth imports its own export: the words, the pages with the same word before each, and the headings at the same levels are the same.
These differ:
- a contents place that is not a heading reads back as a heading row at its depth in the contents, not at its level;
- one in a table cell reads back a few words early;
- of several chapters that hold only page markers, only the first title is kept;
- and a chapter that begins with words, or a long book with no headings that was split into files, gains heading rows (named for the chapter or the book, then "Chapter 2", "Chapter 3", and so on).
