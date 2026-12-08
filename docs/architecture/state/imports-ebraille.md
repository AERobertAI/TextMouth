# Imports: eBraille books
<!-- id: imports-ebraille; keys: eBraille, .ebrl, braille book, FMT40; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## The eBraille reader
<!-- id: ebraille-reader; keys: FMT40, liblouis, UEB, EBAE, grade guess, braille EPUB, Treasure Island, contraction share; src: TextMouth/Parsers/EBraillePackage.swift, TextMouth/Parsers/EBrailleReader.swift, TextMouth/Parsers/EBrailleTableChoice.swift, TextMouth/Parsers/PublicationFolder.swift, TextMouth/Parsers/BookFormat.swift, TextMouthProductionTests/EBrailleReaderTests.swift, TextMouthProductionTests/EBraillePackageTests.swift, TextMouthProductionTests/EBrailleTableChoiceTests.swift; status: planned; issues: FMT40, FU40 -->

The reader is built (E1) and nothing calls it: no import, `BookFormat`, document type, or Book Information knows an eBraille book, so a user cannot open one (E2 wires them).
Only the tests, the Mac's, call it.
An eBraille 1.0 book is a braille book whose text is Unicode braille in the HTML of an EPUB 3 container: a `.ebrl` ZIP, or the same files in a folder with `package.opf` and `index.html` at its root.

- `EBraillePackage` opens the ZIP or folder through the DAISY file providers (`DAISYFileProvider`) and the EPUB reader's package parsing (`EPUBParser.parseOPF`), as `BardBraillePackage` does for NLS books.
  `isPackage(at:)` is true for a `.ebrl` file that opens as a package, or a folder, `.epub`, or `.zip` whose package document says `dc:format` eBraille.
  It gives the metadata, the `a11y:brailleSystem` values, and the content documents in reading order, without the navigation document (only `index.html` beside the package file, or the item with the `nav` property, counts as it).
  Checking a folder lists its whole tree first, so E2 decides when the check runs.
- `EBrailleReader.read(at:)` walks the content documents into the blocks of a braille book (`BrailleBlock`: headings by `h1` to `h6`, paragraphs, list items) and its pages: print pages where `doc-pagebreak` elements mark them, else the braille pages of `<?braille-page ?>` instructions.
  A picture reads as its `alt`, running heads are read as paragraphs, and a cell of eight dots refuses the book.
  `markdown(of:table:)` then back-translates the blocks as a BRF's are (`BrailleTranslation`), and the Markdown cache and the direct parse are meant to share it.
- `EBrailleTableChoice.choose` picks the table from the book's braille systems.
  A value naming a table by code and grade wins.
  A value with no grade is guessed and marked `BrailleTableOrigin.guessed`: an English code by the share of words made of one-cell word signs (above 2% is contracted), any other code as its least contracted table.
  A book naming no table TextMouth has is refused as an unknown table.
  A book naming no system is read with the Braille setting's table.
- `PublicationFolder` recognizes an eBraille folder (`package.opf` whose `dc:format` begins "eBraille") so no other kind takes it, and imports nothing from it: the import refuses it with the words for a folder with no book, which are untrue of it.
- Not built: the import (E2); naming an untitled print page by its `aria-label` or braille number; leaving running heads out of the text; and choosing among a non-English code's tables by the book's language.
  The eBraille tests are not in the iPhone bundle, so the iPhone's refusal of a Mac-only table is untested (FU40).
