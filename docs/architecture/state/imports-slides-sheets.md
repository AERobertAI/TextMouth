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
- `SlideDeckLimits` and `SlideReadingBudget` (in `SlideDeck.swift`) hold the deck to 10,000 slides and to the document's byte limit.
- `OfficePartPaths` resolves a relationship's target inside a package and gives no part for one that climbs out.
- The legacy reader keeps the compound file's records apart from their meaning: `LegacyPowerPointRecords` and `LegacyPowerPointText` read them, `LegacyPowerPointDeck` builds the deck, and `LegacyPowerPointSlides` applies the .pptx reader's rules.
- `PageReaderVersions` has a `.slides` version, raised when a reader or the writer changes what a deck's book holds.

## Sheet readers
<!-- id: sheet-readers; keys: SheetBookWriter, SheetCellFormatter, SheetLimits, XLSX, ODS, BIFF, DelimitedTextReader, 1904; src: TextMouth/Parsers/SpreadsheetReader.swift, TextMouth/Parsers/SheetBookWriter.swift, TextMouth/Parsers/SheetModel.swift, TextMouth/Parsers/SheetCellFormatter.swift, TextMouth/Parsers/SheetNumberFormat.swift, TextMouth/Parsers/XLSXReader.swift, TextMouth/Parsers/ODSReader.swift, TextMouth/Parsers/LegacyExcelSheets.swift, TextMouth/Parsers/LegacyExcelWorkbook.swift, TextMouth/Parsers/DelimitedTextReader.swift -->

- `SpreadsheetReader` picks `XLSXReader`, `ODSReader`, or `LegacyExcelSheets` by the bytes; `DelimitedTextReader` is called for `.csv` and `.tsv` text decoded by `TextFileDecoder`.
- Every reader feeds rows to one `SheetBookWriter` (`beginSheet`, `addRow` while `wantsMoreRows`, `endSheet`, `finish`), which writes Markdown literals, so no cell is markup, and never holds a row.
- `SheetLimits.current` holds the limits (a `@TaskLocal`, bound smaller in tests); the cut-sheet sentence is `SheetBookWording.rowLimitNotice`.
- `SheetCellFormatter` and `SheetNumberFormat` write a number by its format code in the interface language's locale, with `SheetEpoch` for the 1900 or 1904 date system; every reader uses them, so one workbook reads the same saved as .xls, .xlsx, or .ods.
- A `.xls` is read by `LegacyExcelWorkbookReader` from BIFF records (`LegacyExcelRecords`), with its own password handling in `LegacyExcelEncryption`.
- `LegacyOfficeNames` reads the title and author of a legacy Excel or PowerPoint file from its summary stream.

## The compound file reader
<!-- id: compound-file-reader; keys: OLE, CFB, OLEBytes, OLEDamage, Word 97-2003, SummaryInformation; src: TextMouth/Parsers/CompoundFile.swift, TextMouth/Parsers/LegacyOfficeNames.swift -->

- `CompoundFile` (with `OLEBytes` and `OLEDamage`, in `Parsers/CompoundFile.swift`) is the one reader of Microsoft's compound file container, shared by the Word 97-2003, Excel 97-2003, and PowerPoint 97-2003 readers.
- Every number and range is read bounds-checked, so a hostile file throws `OLEDamage` and never traps.
- A compound file that holds an encrypted package is a password-protected Word, Excel, or PowerPoint file; see [Password-protected books](protected-books.md).

## The iWork readers
<!-- id: iwork-readers; keys: Pages, Keynote, Numbers, IWA, Snappy, protobuf, IWorkLabels, IWorkLimits; src: TextMouth/Services/Import/IWork/IWorkDocumentReader.swift, TextMouth/Services/Import/IWork/IWorkPackage.swift, TextMouth/Services/Import/IWork/IWorkBytes.swift, TextMouth/Services/Import/IWork/IWorkObjectStore.swift, TextMouth/Services/Import/IWork/IWorkContentReader.swift, TextMouth/Services/Import/IWork/IWorkDocumentWalk.swift, TextMouth/Services/Import/IWork/IWorkTableReader.swift, research/IWORK-READING-2026-11-28.md -->

- The format is Apple's and unpublished; [the research](../../../research/IWORK-READING-2026-11-28.md) records the field numbers read and how they were checked.
- Layers, bottom up:
  - `IWorkBytes`: `IWorkSnappy`, `IWorkWire`, `IWorkMessage`, and `IWorkLimits`;
  - `IWorkPackage`: the ZIP or `Index.zip`, and the password and '09 tests;
  - `IWorkObjectStore`: objects by identifier, with `IWorkWorkMeter` bounding the cost of following references;
  - `IWorkContentReader` and `IWorkDocumentWalk`: texts, headings, slides;
  - `IWorkTableReader`: tiles and cell records;
  - `IWorkDocumentReader`: the entry point, and the HTML and Markdown it writes.
- `IWorkLabels` carries every word the reader adds ("Slide N", "Notes:", the cut-table sentences, checkbox values, the locale); the app supplies `IWorkWording.labels`, and tests supply their own, so the reader names no interface text.
- `IWorkLimits.current` (a `@TaskLocal`) holds the limits: 1,000 columns, 100,000 rows, and 64,000,000 bytes of output.
- A file that cannot be read throws `IWorkUnreadableError`, and `RefusedFormatAdvice` keeps the Pages, Keynote, and Numbers sentences for it.
- An iWork '09 Pages file with a PDF is read by the PDF reader instead; `PageReaderVersions` has only a `.iworkKeynote` version, since Pages and Numbers write no pages.
