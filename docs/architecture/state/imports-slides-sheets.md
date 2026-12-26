# Imports: slides, sheets, and iWork
<!-- id: imports-slides-sheets; keys: slide deck, spreadsheet, CSV, PowerPoint, Excel, Keynote, Numbers, Pages; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
What a listener hears is in [Slides, sheets, and iWork documents](../../user/reads-slides-and-sheets.md).
Every reader here is TextMouth's own and runs on the Mac and on iOS; none starts a helper process.
`BookFormat` has the cases `.slides`, `.spreadsheet`, `.csv`, `.iworkPages`, `.iworkKeynote`, and `.iworkNumbers`, one case for every kind of deck and of workbook, since the file's bytes pick the reader.
Every one asks `ImportCancellation.throwIfCancelled()` and holds its parts to `DocumentByteLimit`.

## Slide readers
<!-- id: slide-readers; keys: SlideDeck, SlideBookWriter, PPTX, ODP, PowerPoint 97-2003, hidden slide, speaker notes, SlideReadingBudget; src: TextMouth/Parsers/SlideDeckReader.swift, TextMouth/Parsers/SlideDeck.swift, TextMouth/Parsers/SlideBookWriter.swift, TextMouth/Parsers/PPTXDeckReader.swift, TextMouth/Parsers/ODPDeckReader.swift, TextMouth/Parsers/LegacyPowerPointSlides.swift, TextMouth/Parsers/LegacyPowerPointDeck.swift, TextMouth/Parsers/OfficePartPaths.swift -->

- `SlideDeckReader` picks the reader by the file's bytes: `PPTXDeckReader` for an Office Open XML package, `ODPDeckReader` for an OpenDocument ZIP or a flat file, and `LegacyPowerPointSlides` for a compound file.
  Each fills one `SlideDeck`, and `SlideBookWriter` is the only place that decides what is heard of it (headings, pages, notes, tables, picture descriptions).
  Change the writer, never a reader, to change the wording of a deck.
- `PPTXTextInheritance` finds a paragraph's bullet where PowerPoint does: the paragraph, its shape, the layout's placeholder, the master's, then the master's text styles.
  Each part names one parent, so the search has at most four steps, and a part that can't be read loses only its bullets.
  `PPTXListCounter` counts the numbers of one shape.
- `SlideDeckLimits` and `SlideReadingBudget` (in `SlideDeck.swift`) hold the deck to 10,000 slides and to the document's byte limit.
- `OfficePartPaths` resolves a relationship's target inside a package and gives no part for one that climbs out.
- The legacy reader keeps the compound file's records apart from their meaning: `LegacyPowerPointRecords` and `LegacyPowerPointText` read them, `LegacyPowerPointDeck` builds the deck, and `LegacyPowerPointSlides` applies the .pptx reader's rules.
  A bullet is the paragraph's own, or its main master's for its kind of text and level, or the document's (`PPTMasterStyles`); a title master is followed to its main master.
  Automatic numbers (the PowerPoint 2000 records) are not read, so such an item has a bullet.
- `SlideWording.heading(number:title:)` words the heading for every slide reader, Keynote's too, and `SlideDeckLimits.firstNumber(_:)` says where a deck's numbers begin.
- `PageReaderVersions` has a `.slides` version, raised when a reader or the writer changes what a deck's book holds.

## Sheet readers
<!-- id: sheet-readers; keys: SheetBookWriter, SheetCellFormatter, SheetLimits, XLSX, ODS, BIFF, DelimitedTextReader, 1904; src: TextMouth/Parsers/SpreadsheetReader.swift, TextMouth/Parsers/SheetBookWriter.swift, TextMouth/Parsers/SheetModel.swift, TextMouth/Parsers/SheetCellFormatter.swift, TextMouth/Parsers/SheetNumberFormat.swift, TextMouth/Parsers/XLSXReader.swift, TextMouth/Parsers/ODSReader.swift, TextMouth/Parsers/LegacyExcelSheets.swift, TextMouth/Parsers/LegacyExcelWorkbook.swift, TextMouth/Parsers/DelimitedTextReader.swift -->

- `SpreadsheetReader` picks `XLSXReader`, `ODSReader`, or `LegacyExcelSheets` by the bytes; `DelimitedTextReader` is called for `.csv` and `.tsv` text decoded by `TextFileDecoder`.
- Every reader feeds rows to one `SheetBookWriter` (`beginSheet`, `addRow` while `wantsMoreRows`, `endSheet`, `finish`), which writes Markdown literals, so no cell is markup, and never holds a row.
- `SheetLimits.current` holds the limits (a `@TaskLocal`, bound smaller in tests); the cut-sheet sentence is `SheetBookWording.rowLimitNotice`.
- `SheetCellFormatter` and `SheetNumberFormat` write a number by its format code in the interface language's locale, with `SheetEpoch` for the 1900 or 1904 date system; every reader uses them, Numbers' too, so one workbook reads the same saved as .xls, .xlsx, .ods, or .numbers.
  A `Double` holds 15 digits at most, so a reader that has the number's own digits passes them as `exactly`.
- A `.xls` is read by `LegacyExcelWorkbookReader` from BIFF records (`LegacyExcelRecords`), with its own password handling in `LegacyExcelEncryption`.
- `LegacyOfficeNames` reads the title and author of a legacy Excel or PowerPoint file from its summary stream.

## The column names switch
<!-- id: column-names-switch; keys: FR58, namesSpreadsheetColumns, ColumnNamesProgress, SheetRowLines, SheetCellMap, TableReading; src: TextMouth/Models/FollowedReading.swift, TextMouth/Models/SpreadsheetReading.swift, TextMouth/ViewModels/LibraryViewModel+FollowedReadings.swift, TextMouth/Parsers/SheetRows.swift, TextMouth/Parsers/SheetCellMap.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouthProductionTests/SpreadsheetSwitchTests.swift, TextMouthProductionTests/SpreadsheetColumnNamesTests.swift -->

"Say column names before cells" reads each cell of a spreadsheet after its column's name.
- Owner: the preference `SpreadsheetPreferences.namesColumns`, off at first and mirrored in config.json, says how a new spreadsheet is read (`tableReading(ofNew:in:)`).
  Each book keeps its own reading in `Book.tableReading`, `.columnNames` or `.commas`.
- `SheetRowLines` writes every reader's rows, and `SheetRow` holds one row both ways, `alone` and `named`.
- Who may write it: a change of the switch starts `LibraryViewModel.followColumnNamesSwitch`, which has `readTextAgain` read the library's spreadsheets one after another.
  `ColumnNamesProgress` holds the switch as last followed and the books still to do, so a quit leaves the rest to the next launch.
  The library is compared with the switch only when the switch changes.
  The reading travels by sync, so two devices with the switch set apart would otherwise read the same books again at every launch.
- An edited text is never replaced, whether this device's switch asks or another device's (`TextRereadChoice.leavesEditedText(of:)`), and a protected book stays as it is.
  A book in an Edit Text session, or one that can't be read now, waits for the next launch.
  A damaged or missing file is tried at one more launch and at no later one.
- Places go with their cells.
  The extraction that writes the new text keeps its rows (`TableExtraction.sheetRows`), and `SheetCellMap` takes each place to the same character of the same cell.
  A place that another device saved in the other reading is found the same way.

## The switches for headers, footers, and comments
<!-- id: document-margin-switches; keys: DR15, DR16, MarginReading, MarginTracker, FollowedReading, readsHeadersAndFooters, readsDocumentComments; src: TextMouth/Models/FollowedReading.swift, TextMouth/Models/DocumentReading.swift, TextMouth/ViewModels/LibraryViewModel+FollowedReadings.swift, TextMouth/Parsers/MarginReading.swift, TextMouth/Parsers/MarginLines.swift, TextMouth/Parsers/BookFormat.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouthProductionTests/DocumentSwitchTests.swift -->

"Read headers and footers" and "Read comments" are followed as the column names switch is: `FollowedReading` is what the two have in common, and `follow` in `LibraryViewModel+FollowedReadings.swift` is the one pass that reads a library again for either.

- Owner: `DocumentPreferences` holds the two switches and `progress`, and each book keeps its own reading in `Book.marginReading`.
  Nil means neither was ever asked for; `.neither` is written once they were and are off again.
- `BookFormat.margins` says what a format's reader can read of the two, and every reading is held to it, so the comments switch reads no slides again.
- The readers take the reading from `MarginReading.current`, a task-local that `MarkdownCacheService` binds for one file.
  `.neither` is its default and leaves a reader's text byte for byte what it was, which the golden samples (`TestData/golden`) hold.
- `MarginText` is one header or footer, told from another by its words without the page's number, and `MarginTracker` says which are read where.
- Places go by their words (`PlaceRelocator`), since only whole paragraphs come and go.

## The compound file reader
<!-- id: compound-file-reader; keys: OLE, CFB, OLEBytes, OLEDamage, Word 97-2003, SummaryInformation; src: TextMouth/Parsers/CompoundFile.swift, TextMouth/Parsers/LegacyOfficeNames.swift -->

- `CompoundFile` (with `OLEBytes` and `OLEDamage`, in `Parsers/CompoundFile.swift`) is the one reader of Microsoft's compound file container, shared by the Word 97-2003, Excel 97-2003, and PowerPoint 97-2003 readers.
- Every number and range is read bounds-checked, so a hostile file throws `OLEDamage` and never traps.
- A compound file that holds an encrypted package is a password-protected Word, Excel, or PowerPoint file; see [Password-protected books](protected-books.md).

## The iWork readers
<!-- id: iwork-readers; keys: Pages, Keynote, Numbers, IWA, Snappy, protobuf, IWorkLabels, IWorkLimits; src: TextMouth/Parsers/IWork/IWorkDocumentReader.swift, TextMouth/Parsers/IWork/IWorkPackage.swift, TextMouth/Parsers/IWork/IWorkBytes.swift, TextMouth/Parsers/IWork/IWorkObjectStore.swift, TextMouth/Parsers/IWork/IWorkContentReader.swift, TextMouth/Parsers/IWork/IWorkDocumentWalk.swift, TextMouth/Parsers/IWork/IWorkTableReader.swift, research/IWORK-READING-2026-11-28.md -->

- The format is Apple's and unpublished; [the research](../../../research/IWORK-READING-2026-11-28.md) records the field numbers read and how they were checked.
- Layers, bottom up:
  - `IWorkBytes`: `IWorkSnappy`, `IWorkWire`, `IWorkMessage`, and `IWorkLimits`;
  - `IWorkPackage`: the ZIP or `Index.zip`, and the password and '09 tests;
  - `IWorkObjectStore`: objects by identifier, with `IWorkWorkMeter` bounding the cost of following references;
  - `IWorkContentReader` and `IWorkDocumentWalk`: texts, headings, slides;
  - `IWorkTableReader`: tiles and cell records;
  - `IWorkDocumentReader`: the entry point, the HTML of a Pages or Numbers document, and the `SlideDeck` of a Keynote one, which `SlideBookWriter` writes.
- `IWorkLabels` carries every word the reader adds (the cut-table sentences, checkbox values, the locale); the app supplies `IWorkWording.labels`, and tests supply their own, so the reader names no interface text.
- `IWorkLimits.current` (a `@TaskLocal`) holds the limits: 1,000 columns, 100,000 rows, and 64,000,000 bytes of output.
- A file that cannot be read throws `IWorkUnreadableError`, and `RefusedFormatAdvice` keeps the Pages, Keynote, and Numbers sentences for it.
- An iWork '09 Pages file with a PDF is read by the PDF reader instead.
- Pages, Numbers, and the other spreadsheets write no pages, and have a version in `PageReaderVersions` only so that their books are read again when a reader changes.
