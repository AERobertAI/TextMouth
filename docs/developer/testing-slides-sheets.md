# Tests of the slide, sheet, and iWork readers
<!-- id: slide-sheet-iwork-tests; keys: PPTX, XLSX, ODS, CSV, Keynote, Numbers, hostile file, samples; src: Scripts/make-slide-samples.py, Scripts/make-sheet-samples.py, Scripts/make-legacy-office-samples.py, Scripts/make-iwork-samples.py, TestData/format-samples/samples.tsv, Scripts/test/areas.conf, Scripts/make-xml-book-samples.py -->

Part of [TextMouth's documentation](../../README.md).
The readers are described in [Imports: slides, sheets, and iWork](../architecture/state/imports-slides-sheets.md).

- The test classes are in the `readers` area of `Scripts/test/areas.conf`, and `SheetSampleImportTests` beside them.
- The slide classes are `PPTXDeckReaderTests`, `ODPDeckReaderTests`, `LegacyPowerPointDeckTests`, `LegacyPowerPointSlidesTests`, `SlideBookWriterTests`, and `SlideImportTests`.
- The sheet classes are `XLSXReaderTests`, `ODSReaderTests`, `LegacyExcelWorkbookTests`, `LegacyExcelSheetsTests`, `DelimitedTextReaderTests`, `SheetBookWriterTests`, `SheetCellFormatterTests`, and `SheetHostileReaderTests`.
- The iWork classes are `IWorkBytesTests`, `IWorkTextTests`, `IWorkTableTests`, `IWorkSampleTests`, and `IWorkHostileFileTests`, with `IWorkTestSupport` building documents.
- The FictionBook and flat OpenDocument classes are `FictionBookReaderTests`, `FictionBookImportTests`, `FlatODTReaderTests`, and `FlatODTImportTests`.
  `Scripts/make-xml-book-samples.py` makes their samples.
- A narrated EPUB's classes are `EPUBMediaOverlayTests`, `MediaOverlayImportTests`, and `NarrationTranscriptTests`, and timed text's are `LRCReaderTests` and `TTMLReaderTests`.
- The samples in `TestData/format-samples/` are made by `Scripts/make-slide-samples.py`, `make-sheet-samples.py`, `make-legacy-office-samples.py`, and `make-iwork-samples.py`, and `samples.tsv` says where each came from.
- Tests bind smaller limits with `SheetLimits.$current` and `IWorkLimits.$current` instead of building huge files.
