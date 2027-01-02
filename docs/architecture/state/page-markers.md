# Page markers and the page reader's version
<!-- id: page-markers-page; keys: page break, page label, PG01, PG09, re-read once, launch re-read; src: TextMouth/Parsers/MarkdownPageMarker.swift, TextMouth/Models/PageReaderVersions.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
The file that holds the markers, content.md, is in [Text caches and content indexes](text-caches.md).

## Page markers in content.md
<!-- id: page-markers-content-md; keys: page break, page label, Go to Page, print page, pagination, comment marker; src: TextMouth/Parsers/MarkdownPageMarker.swift, TextMouth/Parsers/MarkdownMarkerWriter.swift, TextMouth/Parsers/MarkdownParser.swift, TextMouth/Parsers/BookPages.swift, TextMouth/Parsers/DocumentContent.swift, TextMouth/Parsers/EPUBParser.swift, TextMouth/Parsers/EPUBParser+Navigation.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Parsers/HTMLReadingText.swift, TextMouth/Parsers/PDFTextParser.swift, TextMouth/Parsers/PageImageText.swift, TextMouth/Parsers/DOCXParser+Converter.swift, TextMouth/Parsers/DOCXParser+Sections.swift, TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/DAISYParser+TextExtraction.swift, TextMouth/Parsers/DocumentHTMLReader.swift, TextMouth/Parsers/PageBreakMarkup.swift, TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouth/Parsers/BrailleBookReader+Pages.swift, TextMouth/Parsers/PlainTextParser.swift, TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Parsers/RTFDocumentReader.swift, TextMouth/Parsers/WordDocumentReader.swift -->

Pictures and comic book archives write a marker for every picture and TIFF page (PageImageText, page reader 1.1.0).
Page markers in content.md (PG01): `<!-- page: LABEL -->`, an inert HTML comment that names a page of the book and adds no reading text, so writing, moving, or deleting one moves no saved place.
- Owner: content.md, in the one form of MarkdownPageMarker (Parsers/MarkdownPageMarker.swift).
  A braille page can have a second comment immediately after it, as in `<!-- page: 12 --><!-- print page: a7 -->` (FR68).
  `MarkdownMarker.printPage` adds a name at the same offset, never another page.
  `MarkdownMarker.leading(of:)` skips an invalid second name so the page and the words after it survive in the reader and the export.
  Its label is the page's name as its source gives it, trimmed, with each inner run of white space made one space and cut to maximumLabelLength (32) Characters.
  A leading word "Page" is taken off when a name follows it (MarkdownPageMarker.withoutPagePrefix: "Page 12", "page xii", "PAGE: 3", and "Page12" are the pages 12, xii, 3, and 12, since the reader says "Page" itself; "Pages 4" and "Pageant" stay).
  It is taken off in decode as in the writer, so a content.md written with "Page 12" reads as page 12.
  A label that names no page takes the page's 1-based ordinal (MarkdownPageMarker.namesNoPage, asked after the word is taken off: nothing left, a lone period, or only the word "Page" in any capitals, which a generator writes as aria-label="Page " when it has no number for the page).
  A marker's markdown writes each %, <, >, control, line separator, and paragraph separator as % and two uppercase hexadecimal digits, and the second of two hyphens too, since CommonMark ends or refuses a comment at "--".
  MarkdownPageMarker.decode accepts only that exact form and refuses a comment with a raw <, >, or -- in its label, so a comment the source itself carried stays invisible (research/PAGES-RESEARCH-2026-10-21.md, section 2.2).
  MarkdownPageMarker.isNoMoreThanLabel(_:label:) is the one rule for whether text found where a page begins is no more than that page's label, so that the marker stands in for it (ST02).
  Text is no more than the label when it is empty, or at most maximumLabelLength Characters with no label to compare it with.
  With one, it has to be the label itself, setting aside case, spaces, and a last period (`comparisonKey(_:)`), or the same number in the other numbering, as "V" under "5" (`areNumberingTwins(_:_:)`).
  Any other text is words, never dropped.
  EPUB's page-break elements (HTMLToMarkdownConverter.readsOwnText(ofPageBreak:page:)) and DAISY 2.02's page entries (DAISY202NCCParser.isPageNumber(_:labels:)) both ask it, and an element with no aria-label or title is a page by its text only when the text could be a label.
  An aria-label or title that names no page is passed over for the next one (HTMLToMarkdownConverter.attributeLabel).
  An element whose attributes say only "Page" is a page by its text only when the text is a page number (MarkdownPageMarker.isPageNumber: ASCII digits or a canonical Roman numeral).
  Its other words stay words, since readsOwnText compares them with the attributes' own text (attributeText), so "Page " over "Chapter One" begins no page and is read.
  The converter keeps each page's label as its source spelled it (HTMLToMarkdownConverter.PageStart, and HTMLPageTargets.sourceLabels for a page list's), and an element's text that is no more than either form is not read.
  So "Page 12" under "Page 12" stays unread, a number under "Page 12" is the page's own and is not read, and a caption "Page 12" under a label of "12" alone is read (stable020's rule).
  A heading that holds such an element leaves its number out of its label as the body text does.
  HTMLToMarkdownConverter.destinationMarkers(inside:) returns the page-break elements whose text is not read (EnclosedDestinations.unreadPageBreaks) with the markers it writes before the heading.
  HTMLReadingText.label(of:leavingOut:) skips them, so `Part <page 9>Two` is the heading "Part Two" with page 9 written before it.
  An element that holds words other than its page's number keeps them, and a read without pages (includesPages: false) writes the label as cache format 3.0.7 did.
  A PDF's label is the one PDFKit gives, except that PDFTextParser.plainNumberLabel(_:ordinal:) writes a page's own number as plain digits when PDFKit grouped it for the locale, as it does for a PDF that names no labels ("1,000", "1.000", "1 000"), so that the N of "Page 1000 of N" counts it.
  Any other label stays, and so does "1.100" on page 100, which only looks grouped.
  A PDF page marker ends with one blank line.
  An outline heading added ahead of the print has a second blank line before it.
  When a scan keeps an earlier page, `PageImageText.pdfPageTexts(in:)` removes only the blank lines that separate the marker and page body from their neighbours.
  The heading keeps its own blank line so the same page has the same bytes in `content.md` on a fresh reading and a reread.

### Who may write page markers
<!-- id: page-markers-writers; keys: marker writer, RunMemo, block placement, hard break, CommonMark comment; src: TextMouth/Parsers/MarkdownMarkerWriter.swift, TextMouth/Parsers/MarkdownPageMarker.swift -->

- Who may write it: the converters, only through MarkdownMarkerWriter.write (Parsers/MarkdownMarkerWriter.swift), which places heading annotations too.
  A caller that writes many markers in a row (the DTBook converter, and the HTML converter for the trailing markers of a run) passes a MarkdownMarkerWriter.RunMemo, remembering: &memo, which keeps where the last marker went, so the next goes just after it while nothing else has been written.
  The Markdown's length is the memo's, and the marker before the offset is the one remembered.
  Anything else is placed from the line as ever and forgets the memo.
  Placing from the line is linear in the line, so 5,000 markers after a 2 MB line took 15.7 seconds and 80 seconds or more in a DTBook.
  With the memo the same take under half a second, and the scan back to the line's last line feed stops at the first scalar only a word can hold, which the marker just written supplies.
  The output is byte for byte the writer's without a memo (compared on millions of random sequences).
  CommonMark opens an HTML block at "<!--", in a list item or quote too, and the block swallows the rest of the line, so a marker never begins a line that words follow: inside running text it stands where the page begins.
  At a block boundary it is a block of its own.
  At the opening of a list item or quote it is a block of its own inside it.
  At the opening of a heading it is written in the heading.
  After a hard break it is written at the end of the line before; and on a line indented four columns or more it is a block of its own at the margin.

### Which converters write page markers
<!-- id: page-markers-converters; keys: converters, form feed pages, page limit, page list, includesPages; src: TextMouth/Parsers/EPUBParser.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Parsers/PDFTextParser.swift, TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/DocumentHTMLReader.swift, TextMouth/Parsers/BrailleBookReader+Pages.swift, TextMouth/Parsers/PlainTextParser.swift -->

  These converters write them:

  - EPUBParser (the page list, else the page-break elements; see EPUBParser.readPageList and givenPageLabel).
    A page list entry whose text is only the id it links to or carries gives no label unless the id is a page number, an NCX pageTarget's value standing in, and a list that labels none of its pages is passed over, for the NCX's and then the page-break elements.
  - HTMLToMarkdownConverter,
  - PDFTextParser,
  - DOCXParser (DOCXPageTracker),
  - DAISYParser,
  - RTFDocumentReader and WordDocumentReader (the page-break spans of their own HTML; see Own readers of rich text and Word 97-2003, in [Imports](imports-rtf-and-word.md)),
  - BrailleBookReader (the braille pages of a file that marks them, a PEF's or a BRF's, BrailleBookReader+Pages.swift, PG12: Braille files, in [Imports](imports-braille.md)), and
  - PlainTextParser (the pages of form feeds, PG13).

  PlainTextParser.pagedBlocks(in:) finds a form feed's page: a form feed (U+000C) ends a line as it always did, so the reading text is the same with pages and without them.
  A form feed also begins a page at the first line after it that is read, a heading or a paragraph's line, not an empty line and not the underline a setext heading took.
  Several form feeds before one line begin a page each there, a blank page kept in its order; one with no words before it or none after it begins none.
  A book has at most MarkdownPageMarker.maximumPagesPerBook (100,000) pages, page 1 among them, the limit the document readers keep (PageBreakMarkup.maximumPages).
  Past it a form feed begins no page, though it still ends its line, so the text is unchanged, and a megabyte of form feeds between two words cannot write a million pages.
  Page 1 stands at the book's start and the markers are labelled 1, 2, 3 on from it, a block of their own before the block a page begins and, inside a paragraph, at the end of the line before.
  A text whose form feeds begin no page, and a read without pages (includesPages: false; the direct parse reads no pages either), write what cache format 3.0.7 wrote.
  Every extraction takes includesPages: true for every cache the app writes (MarkdownCacheService.writeCache).
  With includesPages: false it writes what cache format 3.0.7 wrote, which the tests that pin a parser's exact Markdown read with, and which PG09 compares a content.md with to find text changed by hand (`MarkdownCacheService.extractedText(for:includesPages:kindleHalf:)`).
  The user's editor may delete, rename, or add one (see [Edited text](edited-text.md)).

### How page markers are read
<!-- id: page-markers-observed; keys: PageBreak, BookPages, exports, HTML block, splitChapters; src: TextMouth/Parsers/MarkdownParser.swift, TextMouth/Parsers/MarkdownStructure.swift, TextMouth/Parsers/DocumentContent.swift, TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Services/MarkdownCacheService.swift -->

- MarkdownParser turns each marker into a PageBreak in Chapter.pages at the first whole word it stands before or in.
  `String.firstWordStarts(at:checking:)` handles ordered places in one pass, checking Cancel, moving forward over spaces and back to a word's start by the same rule as a single move.
  DocumentContent gathers the chapters' into BookPages (a book's pages, in [The reader](reader.md)).
  The exports leave markers out (ExportDocumentWalker, which every export writer reads, the Markdown writer included).
  An HTML block that begins with one or more complete markers of ours and then holds words (CommonMark swallows the rest of such a line, and an Edit Text change can make one) is read as its markers followed by the Markdown of the rest (PlainTextExtractor.readHTMLBlock, ST05).
  The rest's words, emphasis, and offsets are read in place.
  MarkdownParser.isReadingRestOfMarkerLine bounds it to one level, so a second marker-led block inside the rest reads as before.
  MarkdownCacheService.splitChapters does the same for a chapter line with words after it (chapterMarkerFollowedByWords, ST05b): the marker begins its chapter and the words are the chapter's first line.
- The walk also tells an observer (MarkdownWalkObserver) of its elements and of each run of the book's text, for the formatted Book content's lists, tables, emphasis, code, and quotations (FR78 phase 3, `MarkdownStructure`).
  A marker, a thematic break, and the separators the walk writes between blocks and cells are no run, and the observer changes nothing the walk writes, so Chapter.pages and the reading text are the same with or without one (see [the page](../formatted-text.md#the-books-structure)).

## The comment after an equation
<!-- id: equation-comment; keys: FR83, FU139, math marker, MathML, alttext, Edit Text; src: TextMouth/Parsers/Equation.swift, TextMouth/Parsers/EquationReader.swift, TextMouth/Parsers/ContentMarkdown.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/Sync/EditedTextTravel.swift, TextMouth/Parsers/MarkdownMarker.swift, TextMouth/Parsers/MarkdownParser.swift, TextMouth/Parsers/MarkdownStructure.swift, TextMouth/Parsers/MarkdownNesting.swift, TextMouth/Parsers/PictureMarkdown.swift, TextMouth/Parsers/RawChapterLines.swift, TextMouthModuleTests/EquationTests.swift, TextMouthProductionTests/EquationPageTests.swift, TextMouthProductionTests/EditedTextTravelTests.swift, TextMouth/Parsers/DocumentContent.swift, TextMouth/ViewModels/ChapterSpeechCache.swift, TextMouth/Parsers/EquationSpeech.swift -->

In memory the [equation reader](imports-documents.md#office-math-and-mathml) puts `<!-- math: BASE64 -->` immediately after the escaped reading.
The comment holds the generated MathML, including the reading as `alttext`.
Base64 keeps an operator such as two minus signs from ending an HTML comment.
The reading stands on its own in braille and for a reader that ignores the comment.

For a fresh `content.md`, `Equation.storedText(from:)` numbers distinct payloads from 1 in order of first use across the book.
Each occurrence gets a short comment such as `<!-- math: 12 -->`.
One blank line separates the book from the lines that follow, one per number, such as `<!-- math 12: BASE64 -->`.
The cache writer and the launch comparison use those same bytes, including for the digest.
Sync takes an edit from `ContentMarkdown.exactText(of:)` so the numbered text on the other device matches the saved digest.
Describe Pictures weaves into the listener's exact text and keeps its numbering when it writes an edit.

`ContentMarkdown.cacheText(from:at:tables:)` calls `Equation.workingText(from:)` before splitting chapters.
The first line for a number whose Base64 decodes to data beginning with `<math` supplies its payload.
The reader removes a definition with its preceding line break, keeping that break if words follow on the same line.
An escaped mark or an example in a code span or block stays literal.
Unused lines and marks without a matching line are silent.
`DocumentByteLimit` bounds the payloads a book can expand from copied marks.

`MarkdownNode.endingEquation` looks for the comment immediately after a text node.
It checks the size, reads the MathML again through the bounded reader and compares the saved reading with the final UTF-8 bytes of the node's literal text.
Using the saved reading keeps the limits' words in the language of the import.
Earlier words can share the node.
After an edit that breaks the match, the comment stays silent and the words are ordinary text.

The Markdown walk records the UTF-16 end of each reading and the still encoded payload in `Chapter.equations`.
[Speech preparation](../reading-a-book.md#play-preparing-and-starting-speech) decodes it and makes the same byte comparison at that end.
Only an intact reading outside the omitted ranges gets spoken words.

## The page reader's version
<!-- id: page-reader-version; keys: version bump, upgrade pages, stale pages, format version, pages re-read, wasted re-read; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/Models/Book.swift, TextMouth/Models/BookInfo.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/RereadFailure.swift, TextMouth/Parsers/ReaderRefusal.swift, TextMouth/Parsers/PDFExtractionDiagnostics.swift, TextMouth/Parsers/PDFTextParser.swift, TextMouth/Parsers/PageImageReader.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/BookTextEditing.swift, TextMouth/Parsers/TextFileDecoder.swift, TextMouth/Parsers/WebArchiveReader.swift, TextMouth/Parsers/PlainTextParser.swift, TextMouth/ViewModels/LibraryBookUpdates.swift, TextMouth/Services/AudioEditing/AudioEditActivity.swift, TextMouth/Services/StorageGeneration.swift, TextMouth/ViewModels/ReaderViewModel+EditedText.swift, TextMouthProductionTests/TextPipelineGoldenTests.swift, TextMouthProductionTests/TableCellPictureRereadTests.swift -->

The page reader's version (PG09): which page reader wrote a book's content.md.
- Owner: the package record and the library row, as Book.pageReaderVersion (BookInfo.state.pageReaderVersion), an analysis-owned field (Book.ContentAnalysisFields, in [Package records](package-records.md)) that is nil until a generation stamps it.
  PageReaderVersions.current(for:) gives each format's version, and its comments say what each bump changed and which books it read again.
  EPUB is at "1.0.8" and HTML at "1.0.10".
  HTML was split from EPUB at 1.0.4: the text decoder then began to read unmarked UTF-16 and UTF-32 in every script, and an HTML file that declares ISO-2022-JP, unless the book recorded its encoding (TextFileDecoder.unmarkedUnicode(in:latinOnly:) and Evidence).
  That changes the text of HTML books and of no EPUB.
  [Braille](imports-braille.md#the-reader-version) is at "1.6.2", pictures and comics at "1.1.0", [PDF](#checking-a-printed-pdf) at "1.1.1", DAISY at "1.0.7", and KFX at "1.0.1".
  Plain text at "1.1.1" reads a "1.1.0" book again only if a line could be a numbered Chinese, Japanese or Korean chapter heading (`PlainTextParser.hasNumberedChapter(in:)`).
  DOCX is at "1.6.3", RTFD at "1.5.1", RTF and WordML at "1.4.1", ODT at "1.3.3" (B506, which reads only a document whose table hides something), and DOC at "1.4.2", which reads a "1.4.1" book again only for a numbered list in its text (B378).
  Only a picture description ending in a known localized Office note needs the source for FU118, also in slide decks and iWork books.
  Slide decks are at "1.1.2"; "1.1.1" (FU127) needs the file only of a legacy PowerPoint deck with bullets in its stored text, for the automatic numbers of its lists.
  The preceding RTF, RTFD and ODT versions keep links, tables and list numbers (FR125), so each earlier book is read again once.
  DOCX's "1.6.0" (B344, B345) compares a book whose text has a link, a numbered list, or a table (`wordTextMayChange(_:)`) with its file (`pageUpgradeCheck(of:access:)`), and writes only a changed text.
  Its "1.6.3" (B459) looks at the files of "1.6.2" books alone: one that names its parts otherwise than Word is compared in the same way, and a shorter text from a damaged file is not taken.
  DAISY's "1.0.5" (B365) compares a DAISY 2.02 book from "1.0.2" on in the same way, since a space of SwiftSoup's printer looks like one of the author's (`mayHaveSplitWords(_:in:)`).
  A book whose file can't be opened goes to the ordinary reading, which says whether to try again.
  MOBI is at "1.1.7".
  EPUB, HTML, DAISY, KFX, MOBI, DOCX, ODT and slides share the [check for equations](text-caches.md#checking-a-book-for-equations) at their current versions.
  TextMouth reads a book from before "1.1.2" again (B73, B81), and one from before "1.1.4" with a page file in its package (B82).
  EPUB's "1.0.4", HTML's "1.0.6" and MOBI's "1.1.3" only keep a picture alone in its table cell (B171), so a book that records no table read with commas counts as current with the version before (`cellPictureReaders`).
  The version after each, and DAISY's "1.0.3", leave a row whole at a picture above its caption (B195), say that a picture has no description (FR62, FU116), and give a numbered list its own numbers (FU113).
  A book one version behind those is read again only where its stored text has such a row, such a picture, or a numbered list (`toldByText`, `changeToldByText(of:)`); the others are stamped.
  For the next change, letters and Roman numerals (FU127), a numbered list in the stored text of a book of `decimalReaders` asks for the source.
  An EPUB or a DAISY 2.02 book is read again only if one of its documents letters a list (`mayLetterLists(in:)`); a web page, a Kindle book, or a PowerPoint XML deck with a numbered list always is.
  The same versions of EPUB, HTML, MOBI and DAISY also check for a space between Chinese or Japanese characters on one saved line, since only the original tells a space from a line break (FU96).
  HTML's "1.0.8" also searches the saved page again for an Article only book still at "1.0.5", the version that shipped with the first article finder (FU36).
  The stored text cannot show whether that finder skipped the search or chose a different article.
  A PDF's changed labels leave its reading text alone, so a PDF already in the library keeps its old labels until Redo Text Extraction.
  Markdown at "1.0.0" distinguishes places saved before [the first reading of footnotes](#markdowns-first-reader-stamp).
  A format without pages has nil, and its books are never read again for them, unless a change of its reader gives it a version, as Pages, Numbers and the spreadsheets have.
  These and Keynote are at "1.1.1" for Arabic and Persian digits in numeric cells.
  This change of digits only needs files in regions that use those digits and where the stored paragraphs hold Latin digits.
  Spreadsheets are at "1.1.2", which reads a "1.1.1" book again only if it is an OpenDocument sheet with a hidden group (`SpreadsheetReader.hasHiddenGroups(in:)`).
  A format that gains pages later adds a case of its own, which reads again only its own books (V07), as braille did (PG12) and plain text did for its form feeds (PG13).
  A braille book due only for print names keeps its text when it has no pages or is eBraille.
  A plain text book with no form feed between words is read again once with identical text.
  WebArchiveReader.MainPage.markdown() asks PlainTextParser for no pages, since a web archive has no page reader version to bring older books up to date.

### Reading again for pictures' texts and unread words
<!-- id: reread-picture-texts-quiet-words; keys: FU148, B482, ruby, film stand-in, quietReaders, PAGES_LONGER_TEXT_KEPT; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift -->

EPUB's "1.0.8" reads a "1.0.7" book again if its package names a text for a file in the reading order (B482).
It, HTML's "1.0.10", MOBI's "1.1.7" and DAISY's "1.0.7" also read again a book whose own pages hold words in ruby notes or in film, sound or script stand-ins (`quietReaders`, FU148); the others only take the new stamp.
A new text that loses more than those words is not taken, and `PAGES_LONGER_TEXT_KEPT` is logged.

### Checking a printed PDF
<!-- id: checking-printed-pdf; keys: T10, PDF, running heads, 1.1.1, revisedPrint, checksPrintedPDF, scan offer; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/Parsers/PDFTextParser.swift, TextMouth/Services/BookTextEditing.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/TextCacheUpdateQueue.swift, TextMouth/Services/RereadJournal.swift, TextMouth/Services/PlaceSnapshots.swift, TextMouth/Models/PlaceRelocator.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouthProductionTests/PlaceRelocatorTests.swift, TextMouth/ViewModels/ReaderViewModel+EditedText.swift, TextMouthProductionTests/PagesUpgradeTests.swift -->

PDF reader 1.1.1 changes [the order of the print](../shared-helpers-parsers.md#printed-pdf-pages).
Only a successful 1.1.0 reading due for this change alone gets the comparison (`PageReaderVersions.checksPrintedPDF`).
The 1.0.0 reader keeps the [offer to read a scan again](text-caches-rereads-edits.md#a-scan-read-beside-its-text) on opening, and a failed page keeps its retry rules.

`pageUpgradeCheck` verifies the source and the saved text, including the digest of a text with the same size and date.
`PDFTextParser.revisedPrint` requires the same page count and the letters and digits of the saved body in order in the print on each page.
A blank page, a picture or any doubt about the print leaves the saved reading in place.
The comparison runs without text recognition.
Only changed text goes to the writer, which checks both digests again and [moves the saved places](package-records-places-and-files.md#moving-places-when-a-rebuild-writes-the-text) before replacing the file.
When the batch keeps the old reading, `BookTextEditSessions.settleKeptText` checks the recorded digests before stamping it.
A save to either file during the comparison leaves the check for a later launch.

`PlaceSnapshot.movingPrintedPDFPlaces` keeps the old reading for a guess, a lost word, a move to another page or a change of skipped sections.
An unchanged word needs a neighbour in common unless it stands alone in both readings.
Either half of a joined word can carry a mark.
If the word moved too, `PlaceRelocator.rejoinedPDFLetter` keeps the marked letter when the marked fragment and just one of its neighbours spell the replacement exactly on that page.
If a place changed while the PDF waited, the save queue refuses the write and the batch restores the old text.

The batch gives open books priority (`openBooksFirst`) and `TextCacheUpdateQueue` reads PDFs one at a time.
An open reader takes the new text and the moves together, after loading if necessary (`showEditedText`).
If the app stops between the text and the record, [the journal](text-caches-rereads-edits.md#a-quit-while-a-re-read-runs) protects the previous reading.

### Markdown's first reader stamp
<!-- id: markdown-first-reader-stamp; keys: FMT66, markdownNoteChange, readMarkdownNotes, editedText, anchors; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/LibraryViewModel+TextAnchors.swift, TextMouth/Services/BookTextEditing.swift, TextMouth/Services/PlaceSnapshots.swift, TextMouthProductionTests/TableCellPictureRereadTests.swift -->

- For a Markdown book without a stamp, the launch recovers missing anchors in the reading that counted the brackets.
  Where `content.md` may hold a definition, `PageReaderVersions.markdownNoteChange` compares the chapter texts with and without footnotes.
- `readMarkdownNotes` keeps the file in place, including an edit already taken or a copy from before fingerprints.
  It reuses a sound index when the words are unchanged.
  Otherwise it saves the new index, the places moved from the old reading and the stamp together.
- A save while the app was closed goes through the edit check even if the new bytes kept the old size and date.
  The check reads a saved copy, when available, with the brackets and commits the edit with the new stamp.

### When a book records a page reader's version
<!-- id: page-reader-version-write; keys: failed-once, pages-unread, unread-kept, refusalStamp, text recognition; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/RereadFailure.swift, TextMouth/Parsers/PDFExtractionDiagnostics.swift, TextMouth/Parsers/PageImageReader.swift, TextMouth/Services/BookTextEditing.swift -->

Each generation records its format's current version (MarkdownCacheService.GeneratedCache.pageReaderVersion, committed with the analysis through LibraryPersistenceService.saveContentAnalysis(…pageReaderVersion:)).
- When the reading of the pages failed or timed out, the generation records a note after the version instead (PageReaderVersions.stamp(for:pageRunFailed:previous:), PG16): "1.0.0+failed-once", which the next launch reads again, then "1.0.0+failed", which no launch reads again.
  This can happen to a scanned PDF or a book of pictures (B56, B225).
  The launch's batch also stamps a book whose content.md it keeps, through BookTextEditSessions.settleKeptText.
  A book whose file is refused, or gone from its folder, is stamped (`PageReaderVersions.refusalStamp(for:)`, or `Book.refusedReadingNote(stampedBefore:)` when it has no `content.md` here).
  With text, the stamp keeps the failed source's fingerprint (even for DAISY, DOCX and iWork ZIP checksum errors), and without text it depends on cache and page reader versions, source absence or size and modification time, and reading choices.
  `RereadFailure` leaves temporary errors, empty files and refusals of a loose DAISY or braille package's entry file unstamped for the next launch.
  Scanned PDFs, pictures and comics are taken page by page (B56, B225): a page on which text recognition fails, or which it reads with more than a twentieth fewer letters than content.md has of it, keeps its text there, and the others take the new reading.
  `PageImageText.lettersMissed(by:of:)` is the one rule, and a page read in another script than the Latin for the first time has fewer letters and stands (B224).
  When such a page failed, or lacks 20 letters or more, the generation notes a failed run, as above: "1.1.0+failed-once", then "1.1.0+failed".
  Each page left unread when recognition stops (B252) keeps any words it had, and "+pages-unread" warns the reader and schedules another try each launch.
  Fresh words after a stop (`TextRecognitionStop.worksAgain`), even from checking an earlier page when only the last failed (`PDFExtractionDiagnostics.checkLastPageStop`), limit retries to one.
  After an edit or a retry that still misses a page, even for a different reason, "+unread-kept" keeps the warning and the reader names Redo Text Extraction (`MissingBookFiles.pagesNeedRedo`).
  A content.md that isn't this reader's text of the file as it is now, an edited one for instance, lends a page nothing: when recognition fails on a page with words there, nothing is written, and a package opened with its text keeps that text.
  Redo Text Extraction writes nothing when a page would keep its text: the listener chooses the text where every page was read (B225), and otherwise the book is named among those that couldn't be read again.
  A fix that lets a reader take a file it refused must raise that reader's version.
  An analysis that carries none leaves the record's own (Book.applyContentAnalysis): an analysis says nothing about which page reader wrote content.md.

### How the page reader's version is read
<!-- id: page-reader-version-read; keys: isDueForPages, launch re-read, pageUpgradeCheck, PAGES_UPGRADE_SUMMARY, V05; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/Services/RereadFailure.swift, TextMouth/Parsers/ReaderRefusal.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouth/Services/BookTextEditing.swift -->

- How others observe it: PageReaderVersions.isDueForPages(_:) is true for a book whose version is behind its format's (PageReaderVersions.isOutdated) while the launch re-read is on.
  A note is read apart from the version: "+failed-once" and "+pages-unread" are behind, unless a newer page reader wrote them.
  It is on since PG16 (PageReaderVersions.launchRereadIsOn).
  Then booksNeedingCacheUpdate chooses the book, and BookContentAnalysisService.recoveredTextCache does not recover a record that predates its format's page reader.
  A row whose cache format is behind its record's, which a stop before library.json was written leaves, takes the record first, moved places included.
  The book is then read again at the next launch.
  Except for [a printed PDF](#checking-a-printed-pdf), a book whose stamp notes success (`PageReaderVersions.notesSuccess`) and whose content.md is as its record describes it is read again without the comparison below (V05).
  So is a picture or comic book whose content.md is as its record describes it, whatever its stamp notes, and a PDF whose stamp notes one failure: comparing them would read every page twice more (`PageReaderVersions.vouchesForText(of:)`).
  A spreadsheet, Pages, or Numbers book with no stamp is read again without the compare too: those formats came after edits were recorded.
  A build that records every edit wrote it, and compared, it would differ from what the newer reader writes, so the first bump of a format's page reader would keep a copy of every book of the format (EPUB at 1.0.1, 1.0.2, and 1.0.3, and HTML at those and 1.0.4, keep none).
  A book with no stamp, as every braille and plain text book has when its format gains its reader (V07), or whose stamp notes a failure, is compared as ever, so a braille book whose reading changed meanwhile keeps a copy.
  For a book behind only in its pages (isBehindOnlyInPages) that holds no edit taken, the batch compares the whole content.md, byte for byte, with the book's file read again (pageUpgradeCheck), before it looks for an edit saved while TextMouth was closed.
  It knows the file's text as it is written and as Edit Text shortens it (MarkdownLiteral.forEditing).
  A content.md that is the file's text without pages is read again with them.
  The file's text with pages, which a batch stopped before its commit leaves, only has its record stamped.
  Any other text, which nothing can tell from an edit made before B12-OCT, is copied beside content.md as `content.md.edited-<UTC time>` (PageUpgradeCopies, through BookTextEditSessions.keepCopy), logging PAGES_REPLACED_TEXT, and read again with pages, its places relocated.
  When no copy can be made, it is kept, recorded as edited (Book.editedText, B12-OCT) and stamped, logging PAGES_SKIPPED_CHANGED_TEXT.
  `leftUnread` logs `TEXT_CACHE_FAILED` with the reason and the launch's retry decision.
  A read with pages that failed never matches: a content.md changed since its record is then left unstamped for the next launch (PAGES_DEFERRED).
  A changed source, or a content.md changed since its record that is not the text with pages, is left to the stale-cache and FR05 checks.
  A book a reader has open gets its new text handed over (ST01): the batch reads open books first (LibraryViewModel.openBooksFirst(_:open:)).
  The batch's updateTextCache returns a TextCacheUpdate: its summary and, for a book open in a reader (asked of the worker through AudioEditActivity.isOpenInReader), its textForOpenReader, the text parsed and indexed as it was written.
  The batch's updateProgress, through applyTextCacheUpdate(_:atOnce:) (which a re-read in another encoding calls too; see [Reading a book again in another encoding](text-caches-rereads-edits.md)), applies the analysis to the row on the main actor and calls LibraryBookUpdates.textReplaced.
  The reader then shows the text with its pages in place of the one it loaded, its cursor on the same words (the edited-text path, ReaderViewModel+EditedText).
  Every other book's update keeps no text. pageUpgradeCheck rebases the book to the data directory's current place itself (StorageBoundary.rebasedToCurrent), as the queue does for each book it hands over, so the check is right for any caller.
  The batch ends with one PAGES_UPGRADE_SUMMARY line counting the books given pages, replaced keeping a copy, kept as changed, skipped (in the cloud, missing), and failed.
  TextPipelineGoldenTests pins that includesPages: false still writes the content.md recorded before pages for the golden books that gained them.
  The review that kept the re-read off until PG16 is restated in the comment on launchRereadIsOn; the re-read's tests switch it off with _setLaunchRereadForTesting(_:) to check that the batch then chooses nothing.
