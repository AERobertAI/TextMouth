# What TextMouth reads: pages, tables, and limits
<!-- id: reads-pages-limits; keys: page navigation, Go to Page, page break, doc-pagebreak, tables, 64 MB; src: TextMouth/Parsers/BookPages.swift, TextMouth/Models/ReaderPageWording.swift, TextMouth/Models/PageReaderVersions.swift -->

Part of [TextMouth's documentation](../../README.md).
Every format TextMouth reads, with how well each is tested, is in [the list of formats](formats-list.md).
Both apps use the same readers and limits for pages and tables.

## Pages
<!-- id: pages; keys: Page unit, Go to Page, page labels, re-read, page reader version; src: TextMouth/Parsers/BookPages.swift, TextMouth/Models/PageReaderVersions.swift, TextMouth/Models/ReaderPageWording.swift -->

- Pages, which the Page navigation unit and Go to Page… move by (see [Pages in a reader](reader-pages.md)), are numbered as each format numbers them.
- A slide is a page, numbered by its place in the deck with hidden slides counted; a Pages, Numbers, spreadsheet, or CSV book has no pages (see [Slides, sheets, and iWork documents](reads-slides-and-sheets.md)).
- A book already in your library gains pages when its text is read again (see [A book's package](book-packages.md)).

### Pages in EPUB books
<!-- id: pages-epub-books; keys: page-list, pagebreak, doc-pagebreak, pagenum, aria-label, epub:type; src: TextMouth/Parsers/EPUBParser+Navigation.swift, TextMouth/Parsers/EPUBParser.swift, TextMouth/Parsers/PublicationSemantics.swift -->

- In an EPUB, pages are the book's page list or, when it has none, its page-break marks.
- A page list that gives none of its pages a number, such as one whose only entry is named by its link ("pagenum_000000"), counts as none, and a mark named only "Page" names no page.
- A page any book names "Page 12" is page 12, and a page number printed at its mark is not read aloud.
- A mark's own text is not read aloud when it is no more than its page's label, the print page's number and perhaps a caption of up to 32 characters.
- Any longer or other text in a mark is read, after its page marker.
- A mark with no aria-label or title that holds more than that begins no page.

### Pages in HTML files and web archives
<!-- id: pages-html-files-web-archives; keys: pagebreak role, heading page number, page marker; src: TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Parsers/MarkdownPageMarker.swift -->

- In HTML files, and in Safari web archives read as HTML files, pages are the page-break marks.
- In an EPUB and in an HTML book alike, a page break's number inside a heading is left out of the heading's name too (see [Pages in a reader](reader-pages.md)).

### Pages in PDF files
<!-- id: pages-pdf-files; keys: PDF page label, PDFPage, blank page, roman page; src: TextMouth/Parsers/PDFTextParser.swift -->

- In a PDF, every page is a page, with the page labels the PDF gives, such as i, ii, 1, 2, and A-1, or its number when it gives none.
- A page with no text is still a page.

### Pages in Word documents
<!-- id: pages-word-documents; keys: .docx, page break, pageBreakBefore, sectPr, lastRenderedPageBreak, page number format; src: TextMouth/Parsers/DOCXParser+Sections.swift, TextMouth/Parsers/DOCXParser+Converter.swift -->

- In Word documents, templates, and macro documents, pages are the page breaks the author wrote, paragraphs set to start a page, sections that start a page, and the page breaks Word recorded when it last laid the document out.
- Pages are numbered from 1.
- A page that holds only a picture counts (from version 0.6.13), unless the picture is marked as decoration; so a cover is page 1, as in Word.
  The picture's description is read there, or [the note that it has none](describing-pictures.md#where-a-description-shows).
  In a book already in your library, each page after such a cover then has a number one higher than before.
  The pages of a later section that states its own first number keep their numbers.
- A section can restart the number and set its format (decimal, lower or upper case roman numerals, or lower or upper case letters; any other format counts as decimal).
- A document Word never laid out, such as one another program made, holds only its author's page breaks, so TextMouth shows fewer pages than Word would.

### Pages in DAISY books
<!-- id: pages-daisy-books; keys: pagenum, page-front, page-normal, page-special, DTBook, SMIL, pageList, page reader 1.0.1; src: TextMouth/Parsers/DAISYParser+TextExtraction.swift, TextMouth/Parsers/DAISYParser.swift, TextMouth/Models/PageReaderVersions.swift, TextMouth/Parsers/DAISYParser+Audio.swift, TextMouth/Parsers/DAISYParser+NCXParser.swift, TextMouth/Services/BookContentAnalysisService.swift -->

- In a DAISY audiobook, [Go to Page](reader-pages.md#go-to-page) takes you to the printed page in the recording, even when the book has no text.
  On the Mac use Option-Command-G, or on the iPhone open Go To and choose Page.
  Type the label the book gives, such as 84, iv or Plate A.
  You can skip by page and hear the page in Where Am I?
- The pages come from ncc.html in DAISY 2.02 and the NCX page list in DAISY 3.
  A silent mark takes you to the next recorded phrase.
  A broken link gives no page, and the other pages still work.
- TextMouth checks older imports for pages at launch or when you open the book, without moving your place.
  If the book's files lack the page list, it looks for the original ZIP or .daisy file where you imported it from on this device.
  It adds the pages only if the audio file names and the start and end times of the passages match.
  It leaves files in the cloud until you download them.
  The check at launch runs in the background and leaves a book alone while you edit or convert its audio.
  If the book's package is read-only, you can still use the pages when you open the book.
  TextMouth waits until it can write to the package to save them.
- In a DAISY text book, the page numbers the book gives are not read aloud as "[Page 12]".
- A DAISY 3 book of several DTBook files numbers a page that holds no words by its place in the whole book: 1, 2, then 3, 4.
- The first launch of version 0.4.7 reads every DAISY book again, once, as the DAISY page reader changed (version 1.0.1), and your place follows its words.
  Only a DAISY 3 book of several DTBook files, with a page that holds no words after an earlier page or with files that were read out of order, ends with another text; every other DAISY book reads byte for byte as before.
- A DAISY 2.02 page entry's own number or caption, as "12" under the label "Page 12", is not read either.
- Any longer or other text a DAISY 2.02 page entry points at is read, and so are a picture's description and a chapter's heading that says only that number.

### Pages in rich text
<!-- id: pages-rich-text; keys: pagebb, sbknone, sbkcol, section break, break limit; src: TextMouth/Parsers/RTFInterpreter.swift, TextMouth/Parsers/RTFBlockBuilder.swift, TextMouth/Parsers/RTFDocumentReader.swift -->

- In rich text and rich text with attachments, a page begins at each \page, each paragraph set to start a page (\pagebb, directly or by its style), and each section that starts a page (a \sect followed by a section of the kinds that start one, which is the default, but not \sbknone or \sbkcol).
- Pages are numbered from 1, and a page begins at its first letter or digit, so a break with no words after it begins none.
- A paragraph set to start a page before any words begins the first page, which is page 1 already.
- A document with 100,000 or more breaks has no pages, and the text is read as before.

### Pages in Word 97-2003 documents
<!-- id: pages-word-97-2003-documents; keys: page break before, section break, new page, even page, odd page, continuous; src: TextMouth/Parsers/WordDocumentSections.swift, TextMouth/Parsers/WordDocumentHTMLWriter.swift -->

- In Word 97-2003 documents and templates, pages are the page breaks the author wrote, a paragraph set to start a page ("Page break before"), directly or by its style, outside a table, and a section that starts a page.
- A section starts a page if its break is of the kind that starts a new, even, or odd page, which a section that says nothing is.
  A continuous section break or a new column does not.
- Pages are numbered from 1, and a page begins at its first letter or digit.
- TextMouth reads no layout of Word's own, so a .doc shows fewer pages than Word would.

### Pages in OpenDocument text
<!-- id: pages-opendocument-text; keys: master page, break-before, break-after, soft-page-break; src: TextMouth/Parsers/ODTContentReader.swift, TextMouth/Parsers/ODTStyles.swift -->

- In OpenDocument text, pages are the page breaks the author wrote (a paragraph or table style that breaks before or after it), a paragraph or table that names a master page, and the soft page breaks that the program which last laid the document out recorded.
- Pages are numbered from 1, with no restarts or formats, and a page begins at its first letter or digit.
- A page cannot begin inside a table or a text box.
- A document that no program laid out holds only its author's breaks, so it shows fewer pages than the author's program would.

### Pages in Word 2003 XML
<!-- id: pages-word-2003-xml; keys: w:br, pageBreakBefore, sectPr, WordML; src: TextMouth/Parsers/WordMLReader.swift, TextMouth/Parsers/WordMLDocumentReader.swift -->

- In Word 2003 XML, pages are the page breaks the author wrote, paragraphs set to start a page, and sections that start a page, numbered from 1.

### Pages in Word 6 and Word 95 documents
<!-- id: pages-word-6-word-95; keys: continuous section break; src: TextMouth/Parsers/WordDocumentSections.swift -->

- In Word 6 and Word 95 documents, a page break, a section that starts a page, and a paragraph set to start a page begin pages, as in a Word 97-2003 document.
- A continuous section break begins none.

### Pages in braille files
<!-- id: pages-braille-files; keys: braille page number, form feed, print page, preliminary page, p1; src: TextMouth/Parsers/BrailleBookReader+Pages.swift, TextMouth/Parsers/BraillePageAnalyzer.swift -->

- In BRF and PEF braille files, every braille page is a page, the pages an embosser or a braille display counts.
- A page is named by its braille page number read as print, as ⠼⠁⠃ reads 12 and ⠏⠼⠁, a preliminary page, reads p1, and a Roman numeral reads as itself, iii.
  Go to Page and the page labels use it by default.
- The braille page number stands where the book's layout puts it: at the end of the top line in a book that shows no print pages, as BARD books do (EBAE Rule III §16), and at the end of the last line in a book that shows them (Braille Formats 2016, section 1.15.1).
- A page whose number the book left off, as the even pages of a two-sided book, is named by the number its place gives it, but only where the numbers around it leave no doubt.
  Otherwise it is named by its place among the book's pages, the first being 1, as is a page with no braille page number that TextMouth can read.
- A book of several volumes may number its pages on from one volume to the next, as BARD books do, or begin again in each volume; a page is named as its book numbers it.
- [Use print page numbers in braille books](settings-braille.md#use-print-page-numbers-in-braille-books) names each page by the print number at its top if it has one.
  A change of print page further down does not start another braille page.
- A page that begins in the middle of a paragraph begins at its first word there.
- A page with neither words nor a number, such as the blank back of a two-sided page or the empty page a form feed leaves at a file's start or end, is not a page.
- A BRF without form feeds, which TextMouth cuts every 25 lines only to read its layout, has pages only when braille page numbers end most of those 25-line pieces.
- A form feed only at a file's start or end counts as none.
- A BRL file has no pages.
- In a BARD braille book, each volume's heading follows the marker of the volume's first page, so going to that page lands on the heading (see [DAISY and braille books](reads-daisy-and-braille.md)).

### Pages in plain text
<!-- id: pages-plain-text; keys: form feed, FF, blank page, page limit; src: TextMouth/Parsers/MarkdownPageMarker.swift, TextMouth/Parsers/PlainTextParser.swift -->

- In plain text, each form feed between the words begins a page, numbered from 1, at the first line after it that is read.
- A form feed before the first words or after the last begins none, so a text without one between words has no pages.
- Two form feeds in a row make a blank page, which counts in the numbering and begins where the page after it does.
- A text has at most 100,000 pages, the most a book may have.
  A form feed past them begins none, and the text is read as before.
- A Safari web archive whose page is plain text has no pages.

### Pages in SSML and Markdown
<!-- id: pages-ssml-markdown; keys: page lines, Markdown page marker, SSML; src: TextMouth/Parsers/MarkdownPageMarker.swift, TextMouth/Parsers/MarkdownMarker.swift -->

- SSML files have no pages.
- A Markdown file has pages only where it holds page lines (see [Editing a book's text](editing-book-text.md)).

### Pages in MOBI books
<!-- id: pages-mobi-books; keys: APNX, .apnx, page file, Kindle page numbers, printed pages; src: TextMouth/Phone/PhoneGoToModel.swift, TextMouth/App/MenuCommands.swift, TextMouth/Parsers/KF8Layout.swift, TextMouth/Base/StringUTF16Offsets.swift, TextMouth/Base/WordRange.swift, TextMouth/Parsers/MOBIMarkup.swift, TextMouth/Parsers/KindlePageFile.swift, TextMouth/Parsers/MOBIParser.swift, TextMouth/Parsers/MOBIBook.swift; -->

- A Kindle book in the MOBI format keeps its printed page numbers in a separate .apnx file beside the book or in the matching .sdr folder.
- A .mobi, .prc, .azw, or .azw3 book imported with its .apnx file has those page numbers, and Go to Page uses them.
  A KF8 book's own page breaks are then not pages, since the .apnx file is its page list.
- [Go to Page](reader-pages.md#go-to-page) takes you to where a page of the .apnx file begins.
  If the page falls inside a word, the jump takes you to the word's start.
  This includes [words without spaces between them](reader-pages.md#pages).
  If two pages fall at the same place, as in a long web address, only the first label remains.
- In KF8 a page before a document's first words starts with them.
  A page after its last words starts with the next document's first words if there is another document.
  A page where calibre cut a paragraph in two leaves the paragraph whole.
- The .apnx file is kept with the book in the library, so Redo Text Extraction keeps the pages.
  On the Mac, after Remove from Library Only, opening the package again brings the book back with its printed pages.
  Sync carries the page file and updates it even if only the pages changed.
  A book an older version backed up with its page file downloads as the book.
- On the Mac, choosing the book alone finds a downloaded .apnx file beside it.
  Choose both files to have TextMouth open a page file still in iCloud.
  If the book is in Downloads, Documents, or Desktop, macOS may ask once whether TextMouth may open files there; if you don't allow it, the book has no pages.
- On the iPhone, choose the book and its .apnx file together in Files.
  A book chosen alone can't reach its .apnx file, since Files lets TextMouth open only the files you pick.
- An .apnx file chosen without its book is refused: "Unsupported file format: .apnx".
- With an .apnx file that is damaged, or whose pages all fall outside the book, the book reads as it does without one.
  An alert after the import names a file that couldn't be read, including an empty page list.
- An .apnx file counts places in one half of a book that holds both MOBI 6 and KF8: TextMouth reads the KF8 half, so an .apnx file made for the MOBI 6 half is passed over.
- A KFX book doesn't read an .apnx file: its pages are its own print page list.

### Pages in KF8 books
<!-- id: pages-kf8-books; keys: pagebreak, EPUB page breaks, hybrid, MOBI 6 half; src: TextMouth/Parsers/KF8Book.swift, TextMouth/Parsers/MOBIParser.swift -->

- In Kindle books in the KF8 format, pages are the page breaks the book kept from the EPUB it was made from, when it has them.
- KF8 keeps no page list, so a book that has page breaks in its text has pages, and one without them has none, unless it is imported with its .apnx file ([Pages in MOBI books](#pages-in-mobi-books)).
- A book that holds both MOBI 6 and KF8 has pages from its KF8 half only.

### Pages in KFX books
<!-- id: pages-kfx-books; keys: print page list, machine-made pages, approximate pages; src: TextMouth/Parsers/KFXNavigation.swift, TextMouth/Parsers/KFXTargets.swift -->

- In Kindle books in the KFX format, pages are the book's print page list, when it has one and a person made it.
- A KFX book with no print page list, or with only a machine's approximate one, has no pages.

## Tables
<!-- id: tables; keys: table row, cell, pause after a row, td, tr, row at a time; src: TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Parsers/ContentMarkdown.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Parsers/MarkdownParser.swift -->

- In EPUB, HTML, Word, rich text, OpenDocument, web archive, DAISY and Markdown books, TextMouth reads a table one row at a time, with a pause after each row.
- In books you add from 0.6.9 on and new feed articles, a comma and a space separate the cells.
  A row with Name and Date reads "Name, Date".
  An empty cell, or one holding only a no-break space, adds nothing.
  A picture alone in a cell is a paragraph of its own after its row, read as [any picture is](describing-pictures.md#where-a-description-shows).
  A heading, list, quotation, code block or table in a cell stands apart, except in a heading's label.
  In Word, rich text and OpenDocument, a cell's headings, lists and paragraphs are read on one line, and only a table in it stands apart.
- Rich text and OpenDocument books already in the library get the commas when 0.6.15 reads them again.
  All others read their tables as before: cells one space apart, or, in Word 97-2003, Word 2003 XML and web archive books, each cell on its own line.
  To change them, choose [Redo Text Extraction…](settings-storage.md#redo-text-extraction) under Library Maintenance in Storage settings, on the Mac or the iPhone.
  Use it on the device where you want to read the tables again.
  It also reads the other text books on that device, so check the warning about any text you edited.
- Update every device, since an older version reads a new Markdown or Word book's tables with spaces.

### Column names before cells
<!-- id: tables-column-names; keys: header row, th, thead, two header rows, merged header, Repeat Header Rows, Population 2010, FR25; src: TextMouth/Parsers/TableColumnNames.swift, TextMouth/Parsers/HTMLTableNames.swift, TextMouth/Parsers/ContentMarkdown.swift, TextMouth/Models/BookTableReading.swift, TextMouth/Models/SpreadsheetReading.swift -->

With "Say column names before cells" on, in [Settings](settings.md#tables-and-spreadsheets), each cell follows its column's name.
A row that reads "Ada, 1851" then reads "Name: Ada, Year: 1851".

- Only a header that the book marks gives names, since many tables in web pages and ebooks only arrange a page.
  A table without one reads as with the switch off.
- These mark a header:
  - header cells or a table head, in EPUB, HTML, Kindle, FictionBook, web archive and DAISY books;
  - Repeat Header Rows, in Word documents, and the same setting in rich text and OpenDocument text;
  - Word's Header Row, in a .docx, where the first row also looks different, by the table's style or as the only row all in bold;
  - Header Row in PowerPoint, and its like in OpenDocument presentations;
  - the header rows of a table in Pages and Keynote;
  - the first row of every table in a Markdown file.
- The header row itself is read as its cells alone.
- A cell in a column without a name has none before it, and an empty cell says nothing.
- A name over several columns is said in each of them.
  Of two header rows the upper is said first, as in "Population 2010: 64" under "Population" and "2010".
- A title over the whole table is not said before the cells, nor is a name longer than 200 characters, nor the number or letter of a note in the header.
- A table in a Word 97-2003, Word 2003 XML or KFX file has them only where every row has as many cells.
- Braille books, saved mail and PowerPoint 97-2003 files have no column names, nor do the tables in a document's headers and footers.

## The 64 MB limit
<!-- id: 64-mb-limit; keys: DocumentTooLargeError, ArchiveEntryLimits, 512 MB, byte limit, too large; src: TextMouth/Parsers/DocumentByteLimit.swift, TextMouth/Parsers/ArchiveEntryReader.swift, TextMouth/Parsers/MOBIParser.swift, TextMouth/Archives/ArchiveEntryLimits.swift, TextMouth/Parsers/DAISYParser.swift -->

- A presentation, workbook, or iWork document is held to the same text limit, and a PowerPoint 97-2003 file may be up to 256 MB, since its pictures are read with it.
- A rich text, Word 97-2003, OpenDocument, or Word 2003 XML document, a web archive, an SSML file, a DTBook on its own, a FictionBook, or a Kindle book that holds more than 64 MB is refused, since that is the most TextMouth reads from one document.
- For a Kindle book in the MOBI or KF8 format the limit is on its text.
  A hybrid file that holds its pictures twice can be larger than 64 MB, and is read, up to 512 MB in all.
  A KFX book's pictures count toward the 64 MB; the parts in a .kfx-zip may hold 64 MB each, and 256 MB in all.
- Each text file of a DAISY book, in a ZIP or in a folder, may hold up to 64 MB.
  If one is larger, the message names the file and gives the limit.
  An audio file may be of any size: a folder has no limit, and a ZIP that holds audio may unpack to 8 GB in all.
  In a ZIP that a password protects, an audio file may hold up to 256 MB.
  If the book stays locked in the library, TextMouth can unlock up to 512 MB in all.
  If a track is too large, unpack the ZIP first and import the folder.
- For an .rtfd the limit is on its text file, TXT.rtf, alone: attached files are [named, not opened](what-textmouth-reads.md#rich-text-word-6-to-word-2003-opendocument-text-and-word-2003-xml), and do not count toward it.

## How the Library window names a format
<!-- id: how-library-window-names-format; keys: Format column, displayName, Kindle Book, Rich Text, Word Document; src: TextMouth/Models/Book.swift -->

- In the Library window, a book's row names its format:
  - "Rich Text" for an .rtf.
  - "Rich Text with Attachments" for an .rtfd.
  - "Word 97-2003 Document" for a .doc or .dot.
  - "OpenDocument Text" for an .odt, .ott, or .fodt.
  - "Word 2003 XML", "Web Archive", and "SSML" for those formats.
  - "FictionBook" for an .fb2.
  - "Email" for an .eml or .mbox.
  - "Kindle Book (MOBI)" for a .mobi, .prc, .azw, or .azw3.
  - "Kindle Book (KFX)" for a .kfx, .kfx-zip, or .azw8.
  - "Braille" for a BRF, BRL, or PEF.
  - "WebVTT", "SubRip", "LRC", and "TTML" for a caption file.
  - "Presentation" for a PowerPoint or OpenDocument deck, "Spreadsheet" for an Excel or OpenDocument workbook, and "CSV" for a .csv or .tsv.
  - "Pages Document", "Keynote Presentation", and "Numbers Spreadsheet" for those files.
- A Word template or macro document says "Word Document", and a DTBook says "DAISY".
