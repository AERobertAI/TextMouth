# Imports: braille files
<!-- id: imports-braille-files; keys: Braille Ready Format, Portable Embosser Format, embosser, braille book, Unicode braille, braille import; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
eBraille books, imported as braille books, are in [eBraille books](imports-ebraille.md).

## Braille files
<!-- id: braille-files; keys: embosser file, braille book, braille import, liblouis, fingerprint; src: TextMouth/Parsers/BrailleBookReader.swift, TextMouth/Parsers/BrailleFileReader.swift, TextMouth/Services/BrailleTranslator.swift, TextMouth/Services/FileImportService.swift -->

Braille files (FMT20, FMT21): BRF, BRL, and PEF books, which become Markdown through liblouis, are indexed, and are fingerprinted as a Word document is.
Exports writes braille too (see [Exports](exports-braille.md#braille-writers)); the Braille setting is under [Preferences](preferences.md).

### The format
<!-- id: format; keys: UTType, UTI, document types, file extensions, XML root; src: TextMouth/Models/Book.swift, TextMouth/Parsers/XMLDocumentSniffer.swift, TextMouth/Services/FileImportService.swift, TextMouth/Resources/Info.plist, TextMouthProductionTests/DocumentTypeDeclarationTests.swift -->

The format: BookFormat.braille (raw value "braille", displayName "Braille", extensions brf, brl, and pef) is written into library.json and bookInfo.json and never changed, and a build from before it cannot decode the index (Index-write suspension, in [The library index](library-index.md)).
BookFormat.detect(from:) names a .brf, .brl, .pef, or .bopf by its extension, and a loose .xml by XMLDocumentSniffer, whose pef root gives braille.
Its extensions also name bopf, a BARD braille book's package file, and a folder or ZIP of such a book is braille too (BARD braille books, below).
Info.plist makes BRF, BRL, and PEF document types at Alternate rank and imports the types com.textmouth.brf and com.textmouth.brl (conforming to public.plain-text) and org.daisy.pef (public.xml).
FileImportService.supportedTypes offers them in Open Book with whatever type the system gives a .pef, which macOS takes for a Pentax raw photo, and the reading tells the two apart.

### Reading a braille file
<!-- id: reading-braille-file; keys: read braille book, BRF parser, PEF parser, braille page, heading detection, 32 MB limit, Markdown cache; src: TextMouth/Parsers/BrailleBookReader.swift, TextMouth/Parsers/BrailleBookReader+Pages.swift, TextMouth/Parsers/BrailleFileReader.swift, TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouth/Parsers/BrailleFileCode.swift, TextMouth/Models/BrailleFileCodeRecord.swift, TextMouth/Services/BrailleTranslator.swift, TextMouth/Parsers/BrailleEmphasis.swift, TextMouth/Parsers/MarkdownEmphasis.swift, TextMouth/Parsers/MarkdownLiteral.swift, TextMouth/Parsers/BookParser.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouth/Parsers/DocumentByteLimit.swift, TextMouth/Models/PageReaderVersions.swift, TextMouthModuleTests/BrailleFileReaderTests.swift, TextMouthProductionTests/BraillePageAnalyzerTests.swift, TextMouthProductionTests/BrailleBookPageTests.swift, TextMouthProductionTests/BrailleImportTests.swift -->

Reading: BookParser.parse(url:format:brailleTable:brailleTableVersion:brailleFileCode:encodingPolicy:), through BrailleBookReader.parse, and MarkdownCacheService.extractCache both read through BrailleBookReader.markdown(of:table:recordedVersion:fileCode:includesPages:).
So the direct parse and the cache read the same text.
For a BRF or BRL the book's braille file code is resolved first, by BrailleFileCode.code(forStored:) (nil or empty is North American Braille ASCII), and an id this TextMouth does not know is refused by name, BrailleFileError.unknownFileCode, before the file is read; a PEF ignores the code.
The cache passes the row's code when the read decides the code (an import, a re-read with other braille file characters) and Book.recordedBrailleFileCode() otherwise.
A book that records none is read through Book.brailleFileCodeForReading(), which asks BrailleFileReader.certainCode(ofFileAt:) and gives unicode only when the file's first character is a braille pattern.
So a Unicode book whose code an earlier TextMouth dropped heals at its next rebuild.
The three rebuild paths of MarkdownCacheService and BookContentAnalysisService use it.

1. requireSizeWithinLimit(of:) refuses a file over maximumFileBytes, 32 MB, by the size of its target (a link is sized by what it points to), before a byte is read (BrailleFileError.fileTooLarge).
2. BrailleFileReader.read(_:as:) reads the file, held to DocumentByteLimit too, into BrailleFilePages: one buffer of cell bytes with 32-bit offsets for its rows and pages, at most maxPages (100,000) pages and maxRows (4,000,000) rows (tooManyPages and tooManyRows).
   BrailleBookReader.kind(of:) gives .brl for brl, .pef for pef and xml, and .brf for any other.
   A BRF or BRL goes through one TextScanner for every braille file code, read by BrailleFileReader.read(_:as:code:) and pages(fromText:kind:code:).
   A seven-bit code is a table lookup for each byte, SevenBitBrailleTable, aliases and either case included, and Unicode braille patterns are three bytes each, with the space as a blank cell.
   A line ends at CR LF, LF, or CR.
   A tab is a blank cell.
   A form feed between braille text ends a BRF page and marks its pages (BrailleFilePages.marksItsPages), while a BRF with none, a form feed only at its start or end being none, is cut into pieces of 25 rows (linesPerUnmarkedPage) only so that its layout can be read.
   A UTF-8 byte order mark and a final Ctrl-Z are dropped.
   A PEF goes through an XMLParser (PEFCollector, with no external entities).
   Both stop at the first refusal (BrailleFileError, each case with its conditions in BrailleFileReader.swift; utf16Text, for a byte order mark, is checked first).
   The words of the refusals are in [Adding books](../../user/import-progress-and-errors.md).
   BrailleFileReader.certainCode(of:) reads the first 64 KB (detectionByteCount) and gives unicode when the first character after the blank lines is a braille pattern, and nothing else, since the seven-bit codes' bytes are the same printable characters.
3. BraillePageAnalyzer.structure(of:) finds the blocks ([Braille: a page's layout](braille-layout.md)).

### Translating a braille file and marking its pages
<!-- id: braille-translating-pages; keys: markdown, emphasis, includesPages, page marker, PagedTranslation, form feed, Markdown literal; src: TextMouth/Parsers/BrailleBookReader.swift, TextMouth/Parsers/BrailleBookReader+Pages.swift, TextMouth/Services/BrailleTranslator.swift, TextMouth/Parsers/BrailleEmphasis.swift, TextMouth/Parsers/MarkdownEmphasis.swift, TextMouth/Parsers/MarkdownLiteral.swift, TextMouthProductionTests/BrailleBookPageTests.swift, TextMouthProductionTests/BrailleImportTests.swift, TextMouth/Parsers/BrailleDividedWords.swift -->

4. BrailleTranslator.translate turns each block's cells into print ([The translator and the helper](imports-braille-tables.md)).
   BrailleBookReader.markdown(of:table:recordedVersion:) then trims each translation, writes a heading as an ATX heading of its level, a list's item as a bullet ([Lists](braille-layout.md#lists)), and every other block as a paragraph.
   Each is a Markdown literal (MarkdownLiteral.escaped), so text that looks like Markdown reads as written.
   It joins the blocks with a blank line.
   It writes the emphasis the helper read from the braille's indicators as Markdown's own (markdownLine(of:)).
   BrailleEmphasis.markdownStyle maps italic, underline, script, and the transcriber typefaces to Markdown's italic, bold to its bold, and both to both, through MarkdownEmphasis.markdown, whose delimiters CommonMark always pairs, so none is spoken.
   Keeping emphasis changes no word by itself, since Markdown's delimiters are never text (BrailleImportTests pins it), and the helper's pass for EBAE's signs ([The reading passes](braille-reading-passes.md)) keeps every word liblouis reads alone.
   What does change words, where liblouis misreads them, is the pass for UEB's emphasis terminators and, before the EBAE pass, the fixes for EBAE's numbers and words.
   [Words divided between two lines](braille-layout.md#words-divided-between-two-lines) are joined in the print.
   No change to the reading raises the cache version: braille's page reader version does, below, and has each book read again once at the next launch (V07, in [The page reader's version](page-markers.md#the-page-readers-version)).
   Only a book with no page reader stamp, or one that notes a failure, is then compared with its file and keeps a copy of a text that differs (PG16); the saved places move with the text in every case.
   A book with no blocks or no print text throws FileImportError.noTextToRead.
5. With includesPages, which only MarkdownCacheService asks for (it is false otherwise, so the direct parse reads the text alone), each braille page of a file that marks its pages is a page marker (BrailleBookReader+Pages.swift, PG12).
   BrailleBookReader.marksItsPages(_:_:) says which files do: a PEF by its page elements, a BRF by the form feeds between its braille text, or, in a BRF with none, braille page numbers that end more than half of its 25-row pieces.
   That shows the cut matches its layout, since the pieces are otherwise no pages an embosser counts and naming them would invent pages.
   A BRL has none.
   BrailleBookReader.pageStarts(of:) leaves out a page with neither text nor a braille page number, such as the blank back of a two-sided page or the empty page a form feed leaves at a file's start or end.
   It labels the others by BraillePageNumbers.braillePageLabel or, without one, by their place among the pages kept, so a book without numbers reads from 1 up to the number of pages kept.
   BrailleBookReader.PagedTranslation puts the markers between block lines, writing the markers that share a place at once and looking each page's cut up, so many pages cost linear time.
   A page that begins a block, or begins inside a heading, is a marker of its own before it.
   One that begins inside a paragraph splits the paragraph's Markdown into lines there, each its own literal with its own emphasis, the marker after the words of the line before, so the lines read as one paragraph; one that begins inside a list's item does the same.
   One that begins at an item of a list already begun stands in the item, after its bullet, since a marker at the margin would end the list.
   Every block is still translated whole, so pages change no word.
   Each paragraph a page begins inside is also sent in pieces cut at those pages' first cells, in the same run of the helper.
   In UEB a piece that begins inside a passage (capitals, grade 1, numbers) begins with that passage's sign, so that it reads as the whole does.
   BrailleBookReader.places(ofCutsIn:pieces:) finds each page in the whole paragraph's print, from the start and then from the end, or else places it at the last place found before it, never after its first word.
   That happens, for example, at a dash between blanks, which liblouis spaces otherwise at the end of a piece.
   Nothing is logged then.
   A BRL has no pages, and its book is read again with the other braille books when braille gains its page reader (PageReaderVersions, in [The page reader's version](page-markers.md#the-page-readers-version)).

### The table
<!-- id: table; keys: braille table setting, stored value, liblouis table, Braille Code pop-up, mac prefix, table choice; src: TextMouth/Parsers/BrailleTableCatalog.swift, TextMouth/Models/Book.swift, TextMouth/Models/BookInfo.swift, TextMouth/Models/RemovedFromLibraryMarker.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/Phone/Parsers/PhoneImportRefusal.swift, TextMouth/ViewModels/BrailleCodeChoiceModel.swift -->

The table: Book.brailleTable, a stored value (BrailleTableSource) such as "en-ueb-g2.ctb" for a bundled table or "mac:fr-bfu-g2.ctb" for one of this Mac's, which names the "mac:" prefix in one place, in the row and in BookMetadata.brailleTable, is the table the book was imported with.
FileImportService.importFileWithReport stamps the table that FileImportService.brailleReading(ofImported:) decides: BraillePreferences.importTable(), the Braille setting at that import.
When the guess applies ([The guess of English Braille, American Edition](imports-braille-tables.md)), it stamps the bundled contracted EBAE table instead.
Every later reading uses the stamped table, the cache's rebuild included, so a change of the setting never moves a book's text under its places.
Only the listener's own choice changes it later: Book Settings' Braille Code pop-up reads the book again with another table (TextRereadChoice.brailleTable, in [Text caches](text-caches-rereads-edits.md)), which Replace Existing then carries to a new copy of the same bytes.
Nil reads as BrailleTableCatalog.defaultTableID.
On the iPhone the same reading runs inside the app (see [The translator on the iPhone](imports-braille-tables.md#the-translator-on-the-iphone)): BrailleBookReader.markdown first refuses a stored "mac:" table whose file name the iPhone's pack lacks (PhoneImportRefusal.refuseMacBrailleTable).
It reads any other with the pack's table of that name.
The iPhone's setting is chosen in its Settings, and its Book Settings has the Braille Code row, which lists only the pack's tables (BrailleTableCatalog.offeredTables has no Mac table there).
A stored "mac:" table the pack lacks is the row's last item, selected, worded by BrailleTableCatalog.description(ofUnreadStored:hasMacTables:), with BrailleCodeChoiceModel.macOwnTableNote under it; a table chosen there is stored by its bare name, which a Mac reads too.
A platform never rewrites a stored value it reads (see [Stored values on each platform](braille-table-pack.md#stored-values-on-each-platform)).
The record keeps it (see [Package records](package-records.md)), and so does the removal marker (Retirement markers, in [The library index](library-index.md)).

### The file code
<!-- id: file-code; keys: braille file characters, Braille ASCII, Eurobraille, Unicode braille, character set, braille encoding; src: TextMouth/Parsers/BrailleFileCode.swift, TextMouth/Models/BrailleFileCodeRecord.swift, TextMouth/Models/Book.swift, TextMouth/Models/BookInfo.swift, TextMouth/Models/RemovedFromLibraryMarker.swift, TextMouth/Models/TextEncodingChoice.swift, TextMouth/Parsers/BrailleTableCatalog.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/ViewModels/BrailleFileCodeChoiceModel.swift, TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouthProductionTests/BrailleFileCodeTests.swift, TextMouthProductionTests/BrailleFileCodeRecordTests.swift -->

The file code: Book.brailleFileCode, a stored id (BrailleFileCode.id: ascii-na, ascii-eurobraille, or unicode), kept in the row, in BookMetadata, and in the removal marker, for a BRF or BRL book (Book.offersBrailleFileCodeChoice: not a PEF, never a feed's item).
FileImportService.brailleFileCode(ofImported:) gives it at an import: the code the file's bytes say for certain (certainCode(ofFileAt:)), else BraillePreferences.importFileCode(), the Braille setting's.
That setting reads only the two seven-bit codes (BrailleFileCode.importChoices) and is North American Braille ASCII otherwise, by an explicit id, North American's included, so a later change of the setting never moves a book's text.
A PEF records none.
A value of nil is a book that records no code.
The record decides apart from the row.
The standing rule is the record's code when it names one, else the row's (BrailleFileCodeRecord.standing(row:recorded:)), and a re-read with other characters is the one save that decides anew (decidingBrailleFileCode, beside decidingTextEncoding; see [Package records](package-records.md)).
Book Settings changes it through BookRereadPopUp and BrailleFileCodeChoiceModel, which share the Text Encoding pop-up's re-read, LibraryViewModel.readTextAgain(bookID:choosing:access:) for a TextRereadChoice (see [the re-read rows](book-settings.md#the-re-read-rows-on-both-apps)).
Replace Existing keeps it, unless the copy's bytes are certainly Unicode (DuplicateReplacement.brailleFileCodeToReadAgain(replacing:with:), in [Reading the new copy again](imports-duplicates.md)).
BraillePageAnalyzer.printLabel(of:) reads a page number's cells through SevenBitBrailleTable.northAmerican by name, whatever the book's code, since the cells are what count, so a Eurobraille book's pages get the same labels.

### The version
<!-- id: version; keys: liblouis version, table version, rebuild refusal, property list, system update; src: TextMouth/Parsers/BrailleTableCatalog.swift, TextMouth/Parsers/BrailleBookReader.swift, TextMouth/Parsers/BookParser.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Models/Book.swift, TextMouthProductionTests/MacBrailleTableBookTests.swift -->

The version: Book.brailleTableVersion, kept the same three ways, is the liblouis version the book's table was read with on the platform that read it (BrailleTableCatalog.versionToRecord(forTable:), from liblouisVersionRead(forTable:)).
- A table read from this Mac's folder, a "mac:" value or a bare one only VoiceOver has, records the Mac's version (the OpenSourceVersion of the property list beside the Mac's tables).
- Any other table the iPhone reads records BrailleTableCatalog.bundledLiblouisVersion, a "mac:" value the iPhone reads with its own table included.
- Nil for a table both apps carry (tablesOfEveryPack), for a bundled table on the Mac, when the Mac's tables name none, and for a British table, whoever's it is (BrailleTable.ebaeTableID), since its books are read with [EBAE's table](braille-reading-passes.md#contracted-british-braille).

A rebuild reads through BrailleBookReader.requireUnchangedTable(_:recordedVersion:), which BookParser.parse and MarkdownCacheService.extractCache reach through markdown(of:table:recordedVersion:).
It compares the recorded version with the one this platform reads the table with now, and throws Failure.changedTable when they differ, or when the Mac's names none; the old content.md stays.
Failure.changedTable is worded by the platform that reads: the iPhone's sentence names this iPhone and its own liblouis, never "This Mac's".
A book with no recorded version is not refused.
Book.bookInfo(replacing:) keeps the stored record's version only when the row names the same table as the record, so a book read again from one of this Mac's tables to a bundled one records no version, and never keeps the Mac table's, which would have refused its later rebuilds.

### Names
<!-- id: names; keys: title page, braille title, metadata refresh, Unknown author, reader stamp; src: TextMouth/Parsers/BrailleTitlePage.swift, TextMouth/Parsers/BrailleFileReader.swift, TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/FileImportService+Packages.swift, TextMouth/ViewModels/LibraryViewModel+MetadataRefresh.swift, TextMouthProductionTests/BraillePageAnalyzerTests.swift, TextMouthProductionTests/MetadataRefreshTests.swift -->

`BrailleFileReader.pefCredits(of:)` reads the first 65,536 bytes of a PEF for `dc:title`, each `dc:creator` and the other Dublin Core fields (`DublinCoreDetails`).
A BRL names neither, so the book keeps its file's name and the unknown author, and a BRF names them on its title page (BrailleTitlePage).
BraillePageAnalyzer.centeredRowsOfFirstPage(of:) gives the centered rows of the first page with anything on it, as Unicode braille, an empty string between two stretches that rows of another kind (blank, a rule, or not centered) part, and whether a centered rule row stands there (hasRule).
BrailleTitlePage.names(inRows:hasRule:) reads at most maxRowsLooked (8) rows of the first two stretches:
- a row that begins with "by", other than the first row, is the author's, and failing that the first row of the first stretch that has "by" inside it is a "Title by Author" row, so "Stand by Me" above "by Stephen King" is a title of its own;
- the rows before it and the words before "by" are the title (at most maxTitleRows, 3, else the first row alone), and the words after it, or the next row when "by" ends its row, are the author.

"By" is read in braille, where it is two cells spelled (⠃⠽, with or without a capital sign) in UEB and EBAE alike, and one sign, ⠴, in EBAE, alone or written against a capital sign (⠴⠠⠽⠁⠝⠝).
With no "by" the first row is the title only when the page has minRowsOfTitlePage (3) centered rows and a rule row, so a page of a part title, a chapter heading, and an epigraph names nothing and a chapter exported alone keeps its file's name.
BrailleTitlePage.names(ofFileAt:table:fileCode:) translates what the page names, together, in one run of the helper with the book's table, and cleaned(_:) refuses a name with no letter or digit or longer than maxPrintLength (200); reading a title page never fails an import.
ImportedFileMetadata.read takes brailleReading, the book's table and file characters, from the launch refresh (LibraryViewModel+MetadataRefresh) and, at an import, takes the reading the import decided once (FileImportService.brailleReading(ofImported:)).
(the setting's table or the guessed one, and the file's own characters).
So a guessed book's title page is read with the table the book is.
Where a caller gives none, ImportedFileMetadata.read decides the same way itself, and adding a book back from its removal marker passes the marker's table and characters (a marker with no table, the setting's), so it runs no guess.
Braille books share [one metadata reader version](package-records.md#metadata-reader-version).
When the PEF or BARD reader gains a field, BRF and BRL rows also get one refresh.

### The reader version
<!-- id: reader-version; keys: page reader version, launch re-read, version bump, re-read once, stamp; src: TextMouth/Models/PageReaderVersions.swift, TextMouthProductionTests/PagesUpgradeTests.swift, TextMouthProductionTests/OnDiskContractTests.swift, TextMouth/Parsers/BritishBraille.swift -->

PageReaderVersions.current(for:) names "1.6.2" for braille, after "1.6.1" (0.6.21), "1.6.0" (0.6.16), "1.5.1" and "1.5.0" (0.6.14), "1.4.0" in 0.6.13, "1.3.0" in 0.6.11, "1.2.0" in 0.6.3, "1.1.2" in 0.5.11, "1.1.1" in 0.4.9, "1.1.0" in 0.4.8, and "1.0.0" before.
The running heads, the Roman change lines, and the chapter rows change what a braille book's pages and text are, so every braille book is read again once at the launch re-read, and once more for 1.1.1 (the heads keyed without their numbers).
1.1.2 reads every braille book once more, for the stray long lines a width leaves out (FMT56).
1.2.0 reads every braille book once more, for the braille page numbers of a book with no print pages, its Roman numerals, and its left-off numbers (B25, [Braille page numbers and print page numbers](braille-layout.md#braille-page-numbers-and-print-page-numbers)).
1.3.0 reads every braille book once more, for lists (DR08), divided words (DR07), EBAE's numbers (B147), and contracted British books (B155), eBraille's nested lists included.
Of 33,383 places in three British novels, where one word in five changes, four in five land on their own word and none more than 20 words from it.
1.4.0 reads every braille book once more, for divided words in doubt (FU85), continued lines, contents pages and paragraphs set in (FU88), and more of UEB's and EBAE's signs (B219, B226, FU99).
1.5.0 reads every braille book once more:
- raised and lowered numbers in British braille, and British signs of arithmetic and words beside a slash (B276, B277);
- in contracted American and British braille, longer words that hold a short form (B282), and the hyphen of "-John", which isn't "com" (B324);
- American braille's combined bold and italic (DR10), and print page numbers in Roman numerals or for two pages (PG15).

A book with none of those reads byte for byte as before (PagesUpgradeTests, OnDiskContractTests.testThePageReaderVersions).
1.5.1 reads better in three tables alone (`tablesReadBetter`):
- contracted Hungarian, for its short words and endings (B317);
- contracted American, and contracted British, which is read with American's table, for stammers and for the word after a letter sign's hyphen or dash (B338).

For any other table, including the default contracted UEB, 1.5.0 counts as 1.5.1 (`brailleTableReader`).
1.6.0 keeps each braille page's print number with its [page marker](page-markers.md) (FR68).
For a book from 1.5.1, `changeToldByText(of:)` skips the source when its text has no pages or it is eBraille, which already uses print pages when it has them.
1.6.1 joins a sentence over a blank row at a page's foot, finds a PEF's page numbers where its lines end before its page, and in UEB reads "home,*" (contracted) and "said—"But" (uncontracted).
It reads a book from 1.6.0 again only when the text has a page after a paragraph that stops within a sentence, or when a PEF has pages.
1.6.2 discounts a blank left margin and reads punctuation before a note in contracted American and British braille, the full stop in "Omaha." and a mark before signs such as $ and @ in contracted UEB.
It checks the stored text for the old readings or a run of broken paragraphs before reading the file again.
It always reads six-dot Italian again for words such as "così" and "disse".
The braille helper's EBAE fixes ([The EBAE fix pass](braille-reading-passes.md#the-ebae-fix-pass)) ride on these bumps and raise no version of their own.

### Suggesting English Braille, American Edition
<!-- id: suggesting-english-braille-american; keys: EBAE detection, wrong table, suggestion, hint text, announcement; src: TextMouth/Parsers/BrailleCodeDetector.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/ViewModels/BrailleCodeChoiceModel.swift, TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/Services/OffMainWork.swift, TextMouth/Services/VoiceOverAnnouncer.swift, TextMouthProductionTests/BrailleCodeBookInfoTests.swift -->

The suggestion of English Braille, American Edition: BrailleCodeDetector (Parsers/BrailleCodeDetector.swift) tells from a braille book's cells alone whether a book read as UEB is written in EBAE, which nothing else checks.
So a BRF of an old transcription reads "to the sea" as "!the sea" with no error.
It counts the words (runs of cells between blanks) that show EBAE's signs:
- ⠖ (dots 2-3-5, "to") or ⠴ (dots 3-5-6, "by") joined to a letter or a capital sign after it, counted at each place; and
- a capital sign after a letter in the middle of a word, then n or y, EBAE's "ation" and "ally", which UEB dropped (BANA's Overview of Changes from EBAE to UEB), counted once for each distinct word (at most maxDistinctInsideWords, 5,000).
  That is because a name with a capital inside it, "McNeil", repeats and EBAE's words are many.

Count.looksLikeEBAE is true at minimumWords (10) of them and one in wordsPerHit (100) words.
BrailleCodeChoiceModel.load() asks it off the main actor (looksLikeEBAE(_:), through OffMainWork, for a book read with a UEB table, whose file is on this Mac, never downloading it), and keeps showsEBAESigns.
The suggestion is LibraryInfoWording's BrailleCodeWording.suggestsEnglishBrailleAmericanEdition, shown only while the book's table is UEB (system "ueb"), and Book Settings (BookRereadRow) draws it as a secondary Text under the Braille Code pop-up.
Its words are two sentences: "This braille looks like English Braille, American Edition." and "Choose its Braille Code in Book Settings."
The suggestion changes nothing by itself, and load() announces the sentence once as it appears (announceSuggestionOnce(), through VoiceOverAnnouncer, guarded by hasAnnouncedSuggestion so a second load() says nothing), since the sheet shows it late.
VoiceOver also reads it as the item after the pop-up.
The detector also runs at import, by a stricter rule ([The guess of English Braille, American Edition](imports-braille-tables.md)).

### BARD braille books
<!-- id: bard-braille-books-reader; keys: BARD, .bopf, braille package, volumes, spine, brl:brailleCode, volume heading, FMT56; src: TextMouth/Parsers/BardBraillePackage.swift, TextMouth/Parsers/DAISYParser+OPFParser.swift, TextMouth/Parsers/DAISYParser+PackageInventory.swift, TextMouth/Parsers/BrailleFileReader.swift, TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouth/Parsers/BrailleBookReader+Pages.swift, TextMouth/Services/FileImportService.swift, TextMouth/Models/Book.swift, TextMouth/Services/FileImportService+IndexFiles.swift, Scripts/ios/sync-info-plist.py, TextMouthProductionTests/BardBrailleTests.swift -->

BardBraillePackage reads a BARD braille book (FMT56): a `.bopf` package, an Open eBook package of the form of DAISY 3's OPF, and the BRF volumes it lists.
The package file is parsed by DAISYOPFParser, which also keeps the Dublin Core description, publisher, date, language, identifier, and subjects, and every `meta` by its lowercase name (`metas`).
The files are reached through the DAISY file providers (ZIP, folder, or a package file with its folder), which answer `byteCount(of:)`, so a volume's size is known before it is read.
- Finding one: `isPackage(at:)` is true for a `.bopf` file, a folder whose package files are all `.bopf`, and a ZIP that `holdsPackage(inArchivePaths:)`.
  - That is: no TextMouth package in it, and every package or navigation file in it a `.bopf` (so a DAISY book, which has its own, is not one), standing in one folder or at the top level, as `DAISYParser.isDAISYZip` asks of a DAISY book's.
  - BookFormat.detect(from:) tests it before the DAISY checks and gives `.braille`, and BookFormat.braille's extensions name bopf.
- Opening: `open(at:)` takes the package file chosen, else the shallowest in the folder or ZIP, ignoring hidden paths (`isHiddenPackagePath`: a part that begins with a dot, or `__MACOSX`).
  Two at the shallowest depth throw `DAISYParserError.malformedXML` naming one, "it is one of N package files at the same level, so no one book is meant", which PackageDamage words as a damaged book.
- The volumes are the manifest items of a BRF or BRL media type or name, in the spine's order, or, when the spine names none, the manifest's.
  Each path is found as the package spells it, else in any letter case, and listed once; a package that lists none is refused, "it lists no braille volume".
- `readPages(code:)` reads every volume as a BRF in North American Braille ASCII (`brailleFileCode(ofImported:)` says so for a package), through `BrailleFileReader.pages(fromText:kind:code:)`.
  - A listed volume that is missing, an empty one, and one that is not braille in the code are each refused by name, as above.
  - The sizes are added from `byteCount(of:)` and held to `BrailleBookReader.maximumFileBytes` before any volume is read, and the bytes read are held to it again.
  - `BrailleFilePages.append(volume:number:)` joins the volumes, recording `volumeStarts` and `volumeNumbers`, the place in the spine; the line width is the first volume's, and the pages are marked only if every volume's are.
- The width is measured, never taken from the package:
  - `BraillePageAnalyzer.structure(of:)` lays each volume out alone, at `commonWidth(ofVolumesIn:)`, the width most volumes measure, the longer on a tie, and returns each volume with text as a `BrailleVolumeStart`.
  - `brl:lineLength`, and the page count `brl:pages` (which leaves out each volume's empty last page), are only compared with what was read, and a difference is logged (BARD_BRAILLE_WIDTH, BARD_BRAILLE_PAGES).
  - For every BRF, `longestLine(ofPages:)` leaves out the longest line on each of the longest 1 in 20 pages (`count / 20`) when it takes the longest line, the width of a book with no numbered last rows, so a stray long line cannot widen the page.
- `PagedTranslation` writes `# Volume N` (`volumeHeading(number:)`, English and never translated) after the marker of the volume's first page, so Go to Page lands on it, and writes every other heading at `min(level + 1, 6)`.
- The table comes from `brl:brailleCode` and `brl:contractionLevel` (`tableID(brailleCode:contractionLevel:)`): EBAE at level 2 is `BrailleTableGuess.ebaeTableID` (en_US.tbl), EBAE at 1 en-us-g1.ctb, UEB at 2 en-ueb-g2.ctb, UEB at 1 en-ueb-g1.ctb.
  `FileImportService.brailleReading(ofImported:)` stamps it with no origin, so it is never a guess; for any other code, or a table the catalog lacks, the book is read as a plain BRF is.
- The package supplies the title and each author in order, skipping "Unknown".
  Publisher, date, language (unless `und`) and identifier go into the row's EPUB metadata.
- `contentHash()` is made by `DAISYPackageInventory.contentHash(entryDigest:files:)`, so a ZIP and its folder have one checksum and the second added is a duplicate.
- The [iOS plist](../platforms.md#the-ios-infoplist) and `FileImportService.supportedTypes` offer `.bopf` so the picker and Open In can explain how to bring the volumes along.
  `indexFileAction` directs a loose package file to Import Folder…
  A BARD ZIP or folder uses the shared reader.
- Tests: BardBrailleTests, in the import and braille areas, builds a package of TextMouth's own text, and a private test reads a sample kept out of the repository, skipped where there is none.
