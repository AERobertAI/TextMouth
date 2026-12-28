# Column names before table cells
<!-- id: table-column-names-page; keys: FR25, FR58, column headers, header row, read tables aloud, Year: 1851; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
With the switch "Say column names before cells" on, a table's row reads "Name: Ada, Year: 1851" in place of "Ada, 1851".
How a book reads its tables with the switch off is in [Text caches](text-caches.md#how-a-book-reads-table-cells).

## The column names switch
<!-- id: column-names-switch; keys: FR58, FR25, namesSpreadsheetColumns, ReadingProgress, bookColumnNamesProgress, Tables and Spreadsheets, TableReading; src: TextMouth/Models/FollowedReading.swift, TextMouth/Models/SpreadsheetReading.swift, TextMouth/Models/BookTableReading.swift, TextMouth/ViewModels/LibraryViewModel+FollowedReadings.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouthProductionTests/SpreadsheetSwitchTests.swift, TextMouthProductionTests/BookTableNamesSwitchTests.swift -->

One switch is for spreadsheets and for the tables of every other book.
- Owner: the preference `SpreadsheetPreferences.namesColumns`, off at first and mirrored in config.json, says how a new book is read (`tableReading(ofNew:in:)`).
  Its names in the code and in config.json are from when only spreadsheets had it.
  Each book keeps its own reading in `Book.tableReading`, `.columnNames` or `.commas`, and `BookFormat.mayNameColumns` lists the formats.
- Who may write it: a change of the switch starts `LibraryViewModel.followColumnNamesSwitch`, which has `readTextAgain` read the library's spreadsheets one after another, and then the other books (`BookTableReading`).
  Each kind has its own `ReadingProgress`, the switch as last followed and the books still to do, so a quit leaves the rest to the next launch.
  A library that followed the switch before other books had it has no progress for them, and its first launch reads them without a word.
  The library is compared with the switch only when the switch changes.
  The reading travels by sync, so two devices with the switch set apart would otherwise read the same books again at every launch.
- An edited text is never replaced, whether this device's switch asks or another device's (`TextRereadChoice.leavesEditedText(of:)`), and a protected book stays as it is.
  A book in an Edit Text session, or one that can't be read now, waits for the next launch.
  A damaged or missing file is tried at one more launch and at no later one.
- What the two kinds came to is said in one announcement, spreadsheets first.
- Redo Text Extraction and a page loaded again from the web read a book as a new one is while the switch is on, and keep the book's names while it is off.

## The books that have such a table
<!-- id: column-names-header-search; keys: TableHeaderSearch, mayFindHeader, NoColumnNames, unconcerned, launch time, large library; src: TextMouth/Parsers/TableHeaderSearch.swift, TextMouth/Models/BookTableReading.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouthModuleTests/TableHeaderSearchTests.swift -->

Most books have no table with a header, and reading a whole library again for the few that do would take minutes.
- `BookTableReading.mayChange(_:access:)` asks `TableHeaderSearch` first, which looks through the bytes of the book's file for what declares one: `<th`, `<thead`, `tblHeader`, `table-header-rows` and the like, or a Markdown table's second line.
- It says yes too often rather than too seldom.
  A Word document with any table that Word made has `tblLook`.
  A KFX book, a Word 97-2003 document, a Pages or a Keynote file, and a text in UTF-16 are read again without a look.
- A book read again whose tables name nothing stays as it is, byte for byte (`MarkdownCacheService.NoColumnNames`), and the listener isn't told of it.
- A file only in the cloud is never downloaded for this.
  Its book waits, silently unless its record says that it has a table.

## The rows that are a header
<!-- id: column-names-declared-headers; keys: th, thead, scope, tblHeader, trhdr, sprmTTableHeader, repeat header rows, firstRow; src: TextMouth/Parsers/HTMLTableNames.swift, TextMouth/Parsers/DTBookTableNames.swift, TextMouth/Parsers/KFXWalk.swift, TextMouth/Parsers/DOCXParser+Styles.swift, TextMouth/Parsers/ODTContentReader.swift, TextMouth/Parsers/RTFDocumentModel.swift, TextMouth/Parsers/SlideDeck.swift, TextMouth/Parsers/IWork/IWorkDocumentReader.swift, TextMouthModuleTests/HTMLTableNamesTests.swift, TextMouthModuleTests/DocumentTableNamesTests.swift -->

Only a header that the file declares names columns, since many tables of web pages and ebooks are layout.
- HTML, EPUB, Kindle's MOBI and KF8, FictionBook, web archives and DAISY: the rows of a `thead`, or without one the rows of `th` cells (`MarkupTableNames`).
  A row of `th` cells further down is a header of its own only when two of them hold letters and no `thead` gave the names.
  A table with `role="presentation"` has none.
- A DTBook is parsed twice where names are asked for, since its converter writes a cell before it has seen the row's end (`DTBookTableNames`).
- KFX: a table's head, where every row has as many cells.
- Markdown: every table's header row, read from the bars at each parse (`ContentMarkdown.TableLines.headerNames`).
- `.docx`: the rows marked to repeat (`w:tblHeader`).
  Without them, the first row where the table's look says Header Row and that can be seen: the table's style gives its first row a look (`DOCXStyles.headerStyles`), or it is the only row all in bold.
  Word ticks Header Row by itself in every new table, also where no row is one.
- Rich text (`\trhdr`), OpenDocument text (`table:table-header-rows`), Word 2003 XML (`w:tblHeader`) and Word 97-2003 (`sprmTTableHeader`): the rows marked so.
  A table of the last two, and one of rich text without its cells' edges, has names only where every row has as many cells.
- PowerPoint's Header Row (`firstRow`), OpenDocument slides' header rows or first-row style, and the header rows that Pages and Keynote count.
  Merged cells of Pages and Keynote aren't read, so a cell over two columns names the first.
- Without names: braille books, e-mails, `.ppt` decks, and the tables in a document's headers and footers.
- A spreadsheet's rule is its own: the first row in which two cells or more say something (`SheetRowLines`).

## What is said before a cell
<!-- id: column-names-label-rules; keys: TableColumnNames, HeaderCell, TableGrid, colspan, gridSpan, cellx, note number, maximumLength; src: TextMouth/Parsers/TableColumnNames.swift, TextMouth/Parsers/HTMLTableNames.swift, TextMouth/Parsers/PublicationSemantics.swift, TextMouth/Parsers/ContentMarkdown.swift, TextMouth/Parsers/SheetRows.swift, TextMouth/Parsers/DAISYParser.swift, TextMouthModuleTests/TableColumnNamesTests.swift, TextMouthModuleTests/HTMLTableNamesTests.swift, TextMouthModuleTests/DocumentTableNamesTests.swift -->

`TableColumnNames` decides it for all formats but spreadsheets, which share `label(of:)`, the words around a name.
- The name is the words of the header cells over all of the cell's columns, from the top down: under "Population" over "2010" and "2020", "Population 2010: 64".
  A cell over both columns reads "Population: 80".
- A colon and a space follow it, or only a space after a name that ends in a colon or a question mark.
- A header cell across the whole table is its title and names nothing, and so does the header of a table of one column.
  So are the header's first rows with words in their first cell alone, above one that names that column and more.
  Right below a header of `th` rows without a `thead`, such a row is a heading over the rows below, unless a cell of the header reaches into it.
- The number of a page, and the number or letter of a note (`PublicationSemantics.isNoteLink`), in a header cell are no part of the name, though the header's own row reads them.
- A name of more than 200 UTF-16 units isn't said, nor any of a header of more than 8 rows.
- The header's rows, a row of one `th` cell and a repeated header read as they are.
  A cell without words says no name, nor does one that stands apart, such as a list or an inner table, which has names of its own.
- The SMIL files of a DAISY 2.02 book may point at single cells or at sentences in them, and each is a paragraph of its own.
  The one with a cell's first words begins with its column's name (`DAISY202CellNames`).
  A row that they point at as a whole has no names, nor has what is left of a table after one of its cells was read.
- `TableGrid` gives each cell its columns where cells span columns and rows, by HTML's rule.
  Word and rich text say at which borders a cell begins and ends, and the header's borders make the columns (`TableColumnNames.columns(of:headerRows:slack:)`).
  A border moved in one row makes none where no row has more cells than the header.
- `TableExtraction.takesNames(_:)` holds all the names of a text to 64 MB, so a crafted table can't ask for hundreds of times its size.
  A table whose names don't fit reads without them.

## Column names in content.md
<!-- id: column-names-in-content-md; keys: ColumnNameMark, TableLines, markedNames, headerNames, marker comment, older version, Edit Text; src: TextMouth/Parsers/ContentMarkdown.swift, TextMouth/Parsers/ColumnNameMark.swift, TextMouth/Parsers/MarkdownParser.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Models/Sync/BookSharedValues.swift, TextMouthModuleTests/ColumnNameMarkTests.swift, TextMouthProductionTests/BookTableNamesTests.swift -->

A text says itself how its tables read, in the lines it begins with, and they win over the book's record (`ContentMarkdown.TableLines`).
- The first line is the one for commas, so an older TextMouth reads such a text with commas.
  The second says where the names are.
- `<!-- TextMouth: column names -->`: a mark stands beside each cell that has a name (`ColumnNameMark`).
  - In a Markdown table the mark holds the name, `<!-- table column: Year -->` at the cell's start, and the reading says it.
    The table itself stays as it was, so an export or a page shows no names.
  - In a row written as a paragraph the name is part of the words, and `<!-- table column name ends: 6 -->` after it tells how long it is.
- `<!-- TextMouth: column names from header rows -->`: a Markdown file's own text, unchanged, whose header rows are asked at each parse.
- A comment of that form in a text without the second line is only a comment.
- The readers that write HTML of their own for `HTMLToMarkdownConverter` give a name as an attribute that is another at every launch, so no file's markup can have it (`ColumnNameMark.element(_:)`).
- Slides, Pages and Keynote say nothing in their text without names, as before (`BookFormat.leavesTableCommasUnsaid`).
- A text that was edited until it lost all its first lines reads as its book's record says.
- Search takes the reading text, names and all.
  The exports take content.md without its marks (`ContentMarkdown.withoutColumnNameMarks(_:)`), so a row that is a paragraph has its names and a table has none.
- The synced value is `tableColumnNames` for a book that is no spreadsheet.
  TextMouth 0.6.17 and older don't know it and keep it, where the spreadsheets' own value would make them read the book again without names.

## Places in a text with column names
<!-- id: column-names-places; keys: TableCellMap, TableCellPlace, Chapter.columnNames, bookmarks, resume position, PlaceRelocator; src: TextMouth/Parsers/TableCellMap.swift, TextMouth/Parsers/DocumentContent.swift, TextMouth/Models/PlaceRelocator.swift, TextMouth/Parsers/SheetRows.swift, TextMouthModuleTests/BookTableCellMapTests.swift, TextMouthProductionTests/SpreadsheetColumnNamesTests.swift -->

Places go with their cells, by where each cell begins in both texts and never by the words around them.
- `Chapter.columnNames` holds where the names stand in a chapter's reading text, so the text without them is known exactly, whichever of the two is the new one.
  `TableCellMap` takes each place to the same character of the same cell, and `PlaceRelocator` asks it before any diff.
- A place at a cell's first word goes to its name, and a place in a name goes back to the cell's first word, so nothing unheard is passed over.
- A spreadsheet's extraction keeps its rows both ways instead (`TableExtraction.sheetRows`).
- A place that another device saved in the other reading is found the same way.
  Only then, in a text without names, is the book's file read once more for the map (`MarkdownCacheService.tableCells(of:in:)`).
- A text whose places can't be moved is not replaced (`BatchWrite.movePlaces`).
- [Formatted text](../formatted-text.md) shows no names in a table's cells, and counts none when it lines a chapter up with the book's own page.
