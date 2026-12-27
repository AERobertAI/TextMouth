# Imports: eBraille books
<!-- id: imports-ebraille; keys: eBraille, .ebrl, braille book, FMT40; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## The eBraille reader
<!-- id: ebraille-reader; keys: FMT40, liblouis, UEB, EBAE, grade guess, braille EPUB, Treasure Island, contraction share; src: TextMouth/Parsers/ArchiveEntryReader.swift, TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/EBraillePackage.swift, TextMouth/Parsers/EBrailleReader.swift, TextMouth/Parsers/EBrailleTableChoice.swift, TextMouthProductionTests/EBrailleReaderTests.swift, TextMouthProductionTests/EBraillePackageTests.swift, TextMouthProductionTests/EBrailleTableChoiceTests.swift, TextMouthiOSTests/EBrailleMacTableRefusalTests.swift; status: planned; issues: FMT40 -->

An eBraille 1.0 book is a braille book whose text is Unicode braille in the HTML of an EPUB 3 container: a `.ebrl` ZIP, or the same files in a folder with `package.opf` and `index.html` at its root.
The reader (E1) and the import that calls it (E2) are built on the Mac and the iPhone.

- `EBraillePackage` opens the ZIP or folder through the DAISY file providers (`DAISYFileProvider`) and the EPUB reader's package parsing (`EPUBParser.parseOPF`), as `BardBraillePackage` does for NLS books.
  `isPackage(at:)` is gone: the import asks `BrailleBookReader.isEBrailleSource(_:)`, which reads nothing, since a file named `.ebrl` or like an EPUB (`isNamedLikeAnEPUB`) may be one.
  A `.epub` is a braille book only when `namesEBraille(at:)` finds `dc:format` naming eBraille in its package document (`BookFormat.promotingEBraille(_:at:)`).
  `namesEBraille(formats:)` is the one test of those texts, and the unpacked folder's `MarkerFacts` uses it.
  It gives the metadata, the `a11y:brailleSystem` values, and the content documents in reading order, without the navigation document (only `index.html` beside the package file, or the item with the `nav` property, counts as it).
  Checking a folder lists its whole tree first.
  `EBraillePackage.FileIndex` shares the ZIP provider's index or builds the same `PackagePathIndex` once for a folder (FU48).
  It gives the spelling listed for the file, preferring an exact match and then the first file in any letter case.
  `openPackageDocument(at:forImport:)` is the one way every read of a package begins, so each opens the archive once and lists it once.
- `EBrailleReader.read(at:)` walks the content documents into the blocks of a braille book (`BrailleBlock`: headings by `h1` to `h6`, paragraphs, list items) and its pages: print pages where `doc-pagebreak` elements mark them, else the braille pages of `<?braille-page ?>` instructions.
  A picture reads as its `alt`, running heads are read as paragraphs, and a cell of eight dots refuses the book.
  `markdown(of:table:)` then back-translates the blocks as a BRF's are (`BrailleTranslation`), each list's item at its depth; the Markdown cache and the direct parse both use it (`BrailleBookReader.markdown` hands a `.ebrl` to it).
- `EBrailleTableChoice.choose` picks the table from the book's braille systems.
  A value naming a table by code and grade wins.
  A value with no grade is guessed and marked `BrailleTableOrigin.guessed`: an English code by the share of words made of one-cell word signs (above 2% is contracted), any other code as its least contracted table.
  A book naming no system is read with the Braille setting's table.
  A book naming codes with no table TextMouth has is refused (see the import's refusals).
- Not built: naming an untitled print page by its `aria-label` or braille number; leaving running heads out of the text; choosing among a non-English code's tables by the book's language; and the braille display showing the book's own cells (E3), since it shows VoiceOver's braille of the print.
  The iPhone's refusal of a Mac-only table is tested by `EBrailleMacTableRefusalTests`, and the four eBraille classes run on both apps ([the eBraille classes](../../developer/testing-iphone-shared.md#the-ebraille-classes-the-iphone-shares)).

## The eBraille import
<!-- id: ebraille-import; keys: FMT40, .ebrl, org.daisy.ebraille, dc:format, usesFileCode, checksum, EBrailleRefusal, EBrailleWording; src: TextMouth/Parsers/BookFormat.swift, TextMouth/Parsers/BrailleBookReader.swift, TextMouth/Parsers/PublicationFolder.swift, TextMouth/Parsers/PublicationIndexFile.swift, TextMouth/Parsers/EBraillePackage.swift, TextMouth/Parsers/EBrailleReader.swift, TextMouth/Parsers/BrailleTableOrigin.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+WebSource.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/ViewModels/BrailleCodeChoiceModel.swift, TextMouth/Resources/Info.plist, TextMouth/Platform/iOS/Info.plist, TextMouthProductionTests/EBrailleImportTests.swift; status: incomplete; issues: FU48, FR79 -->

An eBraille book is a `.braille` book.
`BookFormat.braille` lists `ebrl` among its extensions, and the type `org.daisy.ebraille` (extension `ebrl`, conforming to `public.zip-archive`; the specification gives no identifier, so it is ours) is declared in the Mac's `Info.plist` and copied to the iPhone's by `Scripts/ios/sync-info-plist.py`.
`FileImportService.supportedTypes` offers it, so Open Book… and Files show it.

- Three sources import:
  - a `.ebrl` file;
  - an `.epub` whose own `dc:format` names eBraille (`EBraillePackage.namesEBraille(at:)`, through `BookFormat.promotingEBraille`), kept in the library as `.ebrl` (`FileImportService.stagedFileName`) so one extension (`BrailleBookReader.isEBraille`) tells every eBraille book's file;
  - an eBraille folder, which Import Folder… packs into one `.ebrl` file (`PublicationFolder.Kind.eBraille` has `bookFormat` braille).
- `BookFormat.detect(from:)` never opens an EPUB, so a caller that must know a file's kind promotes one itself (`BookFormat.promotingEBraille`): the import, and a web book's reload.
  Nothing else decides: a damaged `.epub` is not an eBraille book however its content reads.
- A reload from the web decides a copy's kind as the import does (`copyIsOfBooksKind`, in `LibraryViewModel+WebSource.swift`), so an `.epub` whose `dc:format` names eBraille is braille.
  A web book kept as `.ebrl` reloads from such an `.epub`, and is still refused a copy that is a plain `.epub`; an EPUB book is refused an eBraille copy (see [Reload from Web](web-sources.md#reload-from-web)).
- A folder named like a single file ("Guide.epub", "Guide.ebrl") that holds no such book is refused as a folder with no book (`canBeKeptAsFolder`), not failed at reading.
- On the Mac, an eBraille folder's `package.opf` or `index.html` chosen with Open Book… imports the folder (FR79, F2), and a `package.opf` that names eBraille is no longer taken for DAISY.
  `PublicationIndexFile.role(ofFileAt:)` tells `index.html` by the link section 8.2 of eBraille 1.0 requires, `rel="publication"` with the package's media type, read with SwiftSoup.
  The iPhone refuses either file and names Import Folder… (see [Imports: a book's index file](imports-index-files.md)).
- Title, author, language, and the rest of the metadata come from the package document, as for a BARD book.
- The table is chosen at import (`FileImportService.brailleReading(ofImportedBook:)`, `EBrailleReader.importTable`), not by the Braille setting's file code.
  A guess is recorded as `.guessed`, and Book Information's Braille Code says "guessed" with a note to choose another grade (`LibraryInfoWording`, `BrailleCodeChoiceModel`).
  The note for a BRF differs, since a BRF's guess is of the code, not the grade.
- `BrailleBookReader.usesFileCode` is false for a PEF and an eBraille book: they have no braille file characters, so no file-characters choice is offered or recorded for them.
- The checksum: a publication folder is never a loose DAISY package (`daisyPackage(of:format:)` answers nil), since an eBraille folder's `package.opf` looks like DAISY 3 and its duplicate checksum would not match the book's own.
- Refusals (`EBrailleRefusal`, `EBrailleWording`, four sentences of their own, translated): a file that is no ZIP archive, a book with no package document, a braille code with no table, and a book holding no braille.
  A missing reading order and a missing file use the usual sentences of any book.
  Eight-dot braille is refused too, and nothing stays in the library.
  The iPhone refuses a book that needs one of the Mac's own tables, as it does a BRF.
- Guards (FU44): nothing is extracted to disk; links and hidden files are dropped when packing; reads are capped (64 MB per entry, 32 MB per text), and each file read is held to the size its entry records; free space is checked before packing.
  The package guard refuses a package of too many entries or too much once unpacked, before anything is read (`PackageGuard`, [Shared helpers](../shared-helpers.md#packageguard)).
  The EPUB reader's `openArchive(at:)` calls it, so an eBraille book and an EPUB share it; so does the checksum of a packed folder, `PublicationFolder.contentHash(ofPackedFileAt:)`, which throws now, holds each entry to its recorded size, and stops at Cancel.
- Cancel: `open(at:)` checks between the archive's open and the package document's read and again after it, `EBrailleReader.structure(of:)` before each content document, and `pageListTitles()` before the navigation document is read.
  `namesEBraille(at:)` and `readMetadata(from:)` ignore it on purpose: if they honoured it, a cancelled import would read an eBraille `.epub` as an EPUB.
  `readMetadata(from:)` reads the package document alone, since the import has read and walked the book before it asks.
- Opens (the builder's count, not measured): a `.ebrl` opens in full twice, for the table choice and the cache, plus one metadata-only read; it was four full opens.
  A `.epub` saved from eBraille gets one metadata-only read to tell it is eBraille.
- Left (FU48): a gradeless book is walked twice, at import start and in the cache build.
  Carrying the reading through `publishReadableBook` and `MarkdownCacheService` would avoid that (about five files, not measured).
  The guard's walk repeats `ArchiveBudget`'s by about 8 lines, and `EBraillePackage`'s package reading repeats `ArchiveEntryReader`'s by about 15.
