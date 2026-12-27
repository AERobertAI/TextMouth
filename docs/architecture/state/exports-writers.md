# Exports: the text's formats
<!-- id: exports-writers; keys: Convert to, HTML, RTF, Word, EPUB, BRF, PEF, Markdown; src: TextMouth/Views/Export/TextExportWriter.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
The dialog, the job that writes the files, and every other kind of export are in [Exports](exports.md).

## Text export and its writers
<!-- id: text-export-writers; keys: Convert to picker, text writers, conversion, writer options, export formats, iOS Word writer; src: TextMouth/ViewModels/BookExportModel.swift, TextMouth/Services/BookExportService.swift, TextMouth/Views/Export/TextExportWriter.swift, TextMouth/Views/Export/BookExportSheet.swift -->

Text export (FMT18, FMT19, FMT22): what the Convert to picker, beside Text as Markdown, makes of a text book's content.md in place of its Markdown (T3: Markdown is written too, and no export copies content.md).
What each format keeps and leaves out is in [Exporting books](../../user/exporting-books.md).

- Owner: BookExportModel keeps the Convert to choice of each kind whose text a writer can convert (conversionIDs: a writer's id, or TextExportWriters.markdownID until another is chosen).
  BookExportKind.convertsText is true for .markdown alone.
  BookExportModel keeps each writer's options too (optionsStates, one TextExportOptionsState for each writer chosen, kept for the dialog's life).
  BookExportSheet draws the picker beside the checked checkbox, with the chosen writer's options view under it.
  TextMouth/Export/ holds the writers and what they read:

### The document, the walker, and the first writers
<!-- id: document-walker-first-writers; keys: ExportDocument, MarkdownTree, chapter markers, HTML export, RTF export, Word export, page breaks, BCP 47; src: TextMouth/Export/ExportDocument.swift, TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Export/TextExportFileWriter.swift, TextMouth/Export/HTMLExportWriter.swift, TextMouth/Export/RTFExportWriter.swift, TextMouth/Platform/macOS/Services/Export/WordDocExportWriter.swift, TextMouth/Export/XHTMLMarkup.swift, TextMouth/Base/XMLEscaping.swift, TextMouth/Parsers/MarkdownMarker.swift -->

- ExportDocument, the model every writer reads.
  For a writer that asks (EPUB, since 0.4.1) it also says where each chapter begins (chapterStarts, ExportChapterStart).
  It says where each page begins (ExportPageBreak: the block case .pageBreak between blocks, ExportRun.pageBreak inside text, and ExportTable.cellPages for a page that starts in a table cell, ExportCellPage).
  It says the places the book's contents point at (ExportNavigationTarget: .navigationTarget between blocks and ExportRun.navigationTarget inside text).
  The target is a heading annotation of content.md that a converted book carries for a contents entry naming a styled paragraph, an anchor, or a deeper entry of a Kindle book.
  ExportContentsItem is one entry of the contents, a heading or a target.
  All three are read where the reader reads them.
- ExportDocumentWalker, the one walk of content.md, which reads cmark-gfm's own tree (MarkdownTree), since Markdown stays the base.
  It joins the parts of a numbered list that counts backwards or jumps (NumberedListParts) into one ExportList, whose items keep their numbers (ExportListItem.number).
  HTML and EPUB write them as `value`, Word and OpenDocument as numbering of their own, RTF and braille as words (`ExportList.numbers`), and Markdown writes the parts again.
  It splits the text into chapters at the markers exactly as the reader does, so text before the first marker is left out, as the reader leaves it out.
  ExportWalkOptions says what the walk keeps besides the words, and a writer asks for it in TextExportFileWriter.walkOptions:
  - .plain keeps nothing more (Markdown, RTF, Word, and OpenDocument);
  - .pages the page markers (HTML, BRF, and PEF, PG15);
  - .bookStructure the chapters, page markers, navigation targets, and pictures (EPUB).

  The decoding of a marker line is MarkdownMarker (Parsers/MarkdownMarker.swift), shared with the reader and the exporters; the walk keeps the words that follow a marker on the same line.
  A target in a table cell is a place before the table; a page that starts in a cell stays in it.
  The walk holds the reader's nesting limit, 128 quotes or lists and 272 levels of tree ([MarkdownNesting](../shared-helpers-values.md#markdownnesting)), and runs on MarkupGuard.onLargeStack, since content.md is untrusted: Edit Text and a file's own text can put any depth in it.
  A chapter that nests past it throws ExportWalkError.nestedTooDeeply(chapter:limit:), naming the chapter by its number, or none for a text with no chapter markers.
  BookExportWording.nestedTooDeeply(chapter:limit:) words it: "Chapter 1 of this book nests quotes, lists, or emphasis more than 128 levels deep, which TextMouth can't export safely.
  Choose Edit Text, flatten the nesting, and save; then export again."
  A walk with no decider, where nobody can be asked, names it after the file like any writer's failure, writes nothing for the book, and exports the others (BookExportNestingTests).
  A walk with one asks it what to do with the chapter (see [Exports: a chapter nested too deeply](exports-deep-chapter.md)).
- TextExportWriter, the writer protocol, with the TextExportWriters.all registry, the TextExportConversion erasure, and the dialog's options state (TextExportOptionsState).
- HTMLExportWriter with XMLEscaping, RTFExportWriter, and WordDocExportWriter, which is Apple's .docFormat from TextMouth's RTF.
  HTMLExportWriter and EPUBExportWriter write their blocks through XHTMLMarkup (Export/XHTMLMarkup.swift), so a heading, a list, or a table is written once.
  They write their contents lists through ExportContentsList (the same file): one list for each item, a heading that rises out of a skipped level joining its sibling's list and an entry above the outermost level lowering it.
  Both write a page's start through XHTMLMarkup.pageBreakMarkup(_:): an empty `span` with the role `doc-pagebreak`, named by the page's label, and in an EPUB its `epub:type` too.
  ExportBookDetails.languageTag accepts a language only if it is a well-formed BCP 47 tag, for HTML, PEF, and EPUB; knownLanguage leaves out "und" too, for Word and OpenDocument.

### Word (.docx) and OpenDocument
<!-- id: docx-odt-writers; keys: DOCXExportWriter, DOCXBody, ODTExportWriter, ODTBody, WordProcessorLook, outlineLvl, startOverride, list-header; status: incomplete; issues: FR47; src: TextMouth/Export/DOCXExportWriter.swift, TextMouth/Export/DOCXBody.swift, TextMouth/Export/ODTExportWriter.swift, TextMouth/Export/ODTBody.swift, TextMouth/Export/WordProcessorLook.swift, TextMouth/Export/ExportTextDirection.swift, TextMouthModuleTests/DOCXExportWriterTests.swift, TextMouthModuleTests/ODTExportWriterTests.swift -->

TextMouth writes both formats itself (FMT29), on both platforms, since Apple's writers make a heading only larger bold text.

- DOCXExportWriter and ODTExportWriter write the package's parts and the styles; DOCXBody and ODTBody make the text, one piece at a time.
  WordProcessorBlocks hands out the pieces: a block, one item of a list, one row of a table, or at most 4,096 characters of a longer code block or plain paragraph.
  Both bodies are iterators and structs, so ExportZIPFile can go through the text twice, and they collect what the other parts must declare: links and numberings in a .docx, automatic styles in an .odt.
- WordProcessorLook holds the sizes and indents that RTF shares with them, so a book looks alike in all three.
- Headings: styles named "heading 1" to "heading 6" with `w:outlineLvl` in a .docx, and `text:h` with `text:outline-level` in an .odt.
- Lists, .docx: each ordered list, and each part of one whose numbers jump, has a `w:num` of its own that begins again with `w:startOverride`.
  Past 2,000 of them, or a first number above 32,767, an item's number is text: caution, since Word's notes name no limit.
- Lists, .odt: an item whose number isn't the next has `text:start-value`.
  An item can't hold a table, so the open lists end before it and go on in a `text:list-header`, which has no number.
- Tables: Word joins two that meet and wants a paragraph at the document's end, so DOCXBody writes an empty one there.
- An item's number or bullet stands on its first paragraph or heading, else on an empty paragraph (`ExportListItem.markedBlocks`).
- Direction: the book's language decides, and in a book with none each paragraph's first letter (ExportTextDirection, which the EPUB's direction uses too).
  A .docx marks right-to-left words with `w:rtl` as well, and those alone (ExportTextDirection.Stretches): the standard leaves open what the mark does to other letters.
- A page's start and a contents place write nothing, and a picture is its alternative text.
- The .doc is still Apple's writer's, on the Mac alone; a writer of TextMouth's own is FR47.

### The ZIP file of an export
<!-- id: export-zip-file; keys: ExportZIPFile, FailureWording, verify, CRC, two passes, chunk, disk full, afterEachFile; src: TextMouth/Export/ExportZIPFile.swift, TextMouthModuleTests/ExportZIPFileTests.swift -->

EPUB, Word, and OpenDocument exports are written through ExportZIPFile.write(to:date:wording:cancellation:afterEachFile:addFiles:).

- It refuses a name that is taken, and writes the parts to a file beside it, named by a new UUID.
- It opens that ZIP again in verify(_:holds:cancellation:), which checks the entries, their order, and each one's checksum: ZIPFoundation's extract returns it and leaves its caller to compare.
- Then the file takes its name, by an exclusive rename, or by an exclusive copy on a volume that has no such rename, so a file that came there meanwhile stays.
  Any failure, or Stop, removes only the file it wrote itself.
- Archive.ArchiveError and Data.DataError become a sentence of the writer's FailureWording: not written whole, a full disk, or the system's own words for a read-only volume or a missing permission.
- add(_:opening:pieces:closing:) writes a long part without holding it whole.
  A ZIP names a part's size ahead of its bytes, so the pieces are made twice, once to be counted.
  A chunk shorter than ZIPFoundation asks for ends the part, so chunks are filled up from piece to piece.
- `afterEachFile` exists only so a test can stop or fail the export after a given file.

### The EPUB package
<!-- id: epub-package; keys: EPUB export, OPF, nav document, EPUB 3, ZIP, right to left, accessibility metadata, file splitting; src: TextMouth/Export/EPUBExportWriter.swift, TextMouth/Export/EPUBPackageBuilder.swift, TextMouth/Export/XHTMLMarkup.swift, TextMouth/Views/Export/TextExportWriter.swift -->

- EPUBExportWriter (FMT28, 0.4.1), registered after ODTExportWriter and before BRFExportWriter in TextExportWriters.all.
  An existing test pins the first choices.
  The order is html, rtf, docx, doc, odt, epub, pdf, brf, pef; iOS lacks doc alone.
  It asks for .bookStructure and writes the package through EPUBPackageBuilder:
  - `mimetype`, stored and first, and META-INF/container.xml.
  - OEBPS/images/picture-N for each picture kept, stored ([below](#an-epubs-pictures)).
  - OEBPS/chapter-N.xhtml for each chapter:
    - A long chapter continues in another file past maximumFileBytes, 256,000 by default, ending the file where a heading begins when it can, else past four times that.
    - A chapter of only page markers joins the next file, or the previous one at the end.
  - OEBPS/nav.xhtml: the contents nested by level from ExportContentsList, and the hidden page list.
  - OEBPS/content.opf:
    - The identifier: urn:uuid and the book's library identity in lower case, or a new UUID for a book without one.
    - The title and creator.
    - The language: "und" and dir="auto" on every block when the book names none or says "und".
    - The modified date.
    - The accessibility metadata, which the summary follows by the entries written.
    - The words the writer writes itself (the contents and page-list headings, the accessibility summary) are in the interface language at the time of the export, marked with `lang` and `xml:lang` of EPUBPackageBuilder.ownLanguage, which is the app's first preferred localization, or "en".
      The book's own `dc:language` is the book's, never the interface's.
    - page-progression-direction="rtl" with dir="rtl" for a right-to-left language or script (ExportTextDirection.isRightToLeft(language:): the script subtag when there is one, else the language, ku, sd, ks, and ug being assumed neither way).

### An EPUB's pictures
<!-- id: epub-pictures-writer; keys: ExportPictureFinder, keepsPictures, BookExportPictures, pictureLosses, alternativeText, isStill, 64 MB, DR22; src: TextMouth/Export/ExportPicture.swift, TextMouth/Services/Export/BookExportPictures.swift, TextMouth/Parsers/KindlePictures.swift, TextMouth/Export/ExportDocumentWalker.swift, TextMouth/Export/EPUBPackageBuilder.swift, TextMouth/Services/BookExportService.swift, TextMouthProductionTests/BookExportPictureTests.swift, TextMouthProductionTests/EPUBExportPictureTests.swift, TextMouthProductionTests/ExportPictureTests.swift, TextMouthProductionTests/KindlePictureTests.swift -->

A walk with `keepsPictures` gives each picture that its `ExportPictureFinder` has a run of its own (`ExportRun.picture`), whose text is the alternative text, in a table's cell too (`ExportTable.pictureCells`); any other picture is those words.

- `BookExportPictures` is the finder `BookExportService` makes for a writer that keeps pictures.
  It finds each source that content.md names in the book's own file, an EPUB or, through `KindlePictures`, a KF8 book, so nothing new is stored and no book is read again.
- The file is opened at the first picture named and never downloaded.
  Each picture is read once to be checked and again to be written, so one at a time is in memory.
- A source is relative to its chapter's document, which content.md doesn't name.
  One that names a single file from every folder of documents is that file.
  One that names several is read from its chapter's document ([Each chapter's document](../formatted-text-own.md#each-chapters-document)), while the text still has the book's chapters; no picture is guessed.
- `ExportPictureKind` tells JPEG, PNG, GIF, and WebP by their first bytes, never by a name.
- `EPUBPackageBuilder` writes the pictures before the chapters, so one that can't be read any longer is its words there, and costs the book nothing else.
- The metadata has `alternativeText` only when every picture has words that say what it shows, and "Image, no description." says nothing (`isUndescribed`); its hazard is "none" only when every picture is sure to be still (`isStill`).
- What was left out is `BookExportOutcome.pictureLosses`: `BookExportWording.picturesLeftOut(_:)` names it at the end, `didEverything` is false, and BOOK_EXPORT_PICTURES logs why.
- Once Stop is pressed no picture is read, and the check of the written file looks for it before each entry.

### EPUB links and targets
<!-- id: epub-links-targets; keys: EPUBCheck, RSC-020, URL escaping, navigation target, Untitled, contents entry, anchor; src: TextMouth/Export/EPUBExportWriter.swift, TextMouth/Export/EPUBLinkAddress.swift -->

- EPUBExportWriter, links and targets:
  - EPUBLinkAddress.url(from:) percent-encodes a link's address for EPUBCheck's RSC-020: ASCII hexadecimal digits only, a port up to 65535, a host of letters, digits, dots, and hyphens.
  - It answers nil for an address that is not a URL, when the link's words are written without the link.
  - A navigation target becomes an empty target with an id and a contents entry at its level.
    The reader reads that entry back at its depth in the contents, so levels 3 to 6 alone under a chapter come back as 2, and one in a table cell comes back a few words early.
  - A chapter that opens with text gets an entry named for the chapter or the book.
  - A heading of only forbidden or zero-width characters is a target, named "Untitled".

### EPUB writing and checking
<!-- id: epub-writing-checking; keys: ExportZIPFile, failureWording, write failure, EPUBCheck, Apple Books; src: TextMouth/Export/EPUBExportWriter.swift, TextMouthProductionTests/EPUBCheckRunner.swift -->

- EPUBExportWriter writes and checks the file through [ExportZIPFile](#the-zip-file-of-an-export), with sentences of its own (failureWording).
- Nothing is checked in Apple Books or by VoiceOver.
  EPUBCheck 5.2.1 reports nothing on the exports of the test books.

### The Markdown writer, and adding a writer
<!-- id: markdown-writer-adding-writer; keys: Markdown export, md, escaping, backslash, content.md, new writer, picker order; src: TextMouth/Export/MarkdownExportWriter.swift, TextMouth/Views/Export/TextExportWriter.swift, TextMouth/Parsers/MarkdownLiteral.swift, TextMouth/Parsers/MarkdownEmphasis.swift -->

- MarkdownExportWriter is the Markdown choice, listed first by TextExportWriters.markdownID and not in TextExportWriters.all (its id is "md").
  It writes headings, paragraphs, lists, quotes, code, breaks, and tables, with emphasis (MarkdownEmphasis.markdown(_:styles:literal:), given MarkdownLiteral.minimallyEscaped as its literal writer) and web and mail links, and no title heading.
  So the file is the book's text as content.md holds it, without its marker lines.
  It writes only the backslashes Markdown needs (MarkdownLiteral.minimallyEscaped, and guardingLineStart for each line's start, which also guards a line that would read as a table's delimiter row, and an exclamation mark that ends the words before a link is escaped).
  The file content.md, TextMouth's own cache, escapes every ASCII punctuation character so that its reader reads exactly a book's characters, and stays as it is.
  No export copies it.
- Adding a writer: one new file plus one line in TextExportWriters.all, where the picker's order is the array's order.
  Scripts/agents/briefs/2026-10-19/export/interface-for-braille.md describes the interface.

### Braille writers
<!-- id: braille-writers; keys: BRF, PEF, braille export, BANA, six-dot cells, liblouis, embosser, braille pages; src: TextMouth/Services/Export/BrailleExportWriters.swift, TextMouth/Services/BrailleDocumentWriter.swift, TextMouth/Services/BrailleLayout.swift, TextMouth/Services/BrailleFileWriter.swift, TextMouth/Parsers/BrailleEmphasis.swift, TextMouth/Parsers/BrailleFileCode.swift, TextMouth/Views/Export/BrailleExportOptionsView.swift, TextMouth/Views/Export/TextExportWriter.swift, TextMouth/Export/BrailleExportBlocks.swift, TextMouth/Export/BraillePrintBlock.swift -->

- Braille (FMT22): BRFExportWriter and PEFExportWriter (Services/Export/BrailleExportWriters.swift), last in TextExportWriters.all, write a book as braille.
  What the files hold and the layout's rules are in [Exporting books](../../user/exporting-braille.md); the translator and its helper are under Braille files in [Imports](imports-braille-tables.md).
  The table catalog, with the export list that adds the tables that only write braille, is in [Braille table pack](braille-table-pack.md).
  - BrailleExportBlocks.printBlocks(of:includesPages:) turns an ExportDocument into BraillePrintBlocks, each with its emphasis.
    A block's print keeps its runs' italic (isEmphasis) and bold (isStrong) as flags on each scalar (EmphasizedText(runs:)), and a link's address is not written.
    The text of a table's cells, a code block's lines, an ordered item's number, and the title carries no emphasis.
    The title heading comes first, as level 1, when the document has one;
    - a heading keeps its level;
    - a paragraph is a paragraph;
    - a list item is a list item at its depth, an ordered list's beginning with its number and a period;
    - a quote is the text of its blocks;
    - a code block is a paragraph for each of its lines that has text;
    - a table is a paragraph for each row, its cells joined by semicolons;
    - a thematic break is nothing.
  - Pages (PG15): each block has the labels of the pages that begin before its text (BraillePrintBlock.pagesBefore).
    A page that begins between two words of a block cuts it in two, the second marked isContinuation; one inside a word begins after it, but for Chinese and kana, which have no spaces.
    The blocks have none when BrailleExportOptions.showsPrintPages is off, when the book has one page alone (BrailleExportBlocks.printBlocks), or when it came from a braille file (ExportBookDetails.isMadeFromBraille), whose pages are mostly braille pages.
  - Writing: BrailleExportWriting.write checks the cancellation.
    It binds BookExportCancellation.childProcesses, the ImportCancellation that Stop sets with the export's own flag, as ImportCancellation.current around the translation.
    So Stop kills the braille helper at once instead of waiting for a translation that can run for up to a minute on a long book (TODO 3985).
    It asks BrailleDocumentWriter for the file's bytes (its translator's hidden files go in the scratch folder that holds the target), checks again, and writes them with .withoutOverwriting.
    A BrailleTranslator.Failure becomes a TextExportError with its sentence.
    BrailleDocumentWriter translates the blocks' text, with its emphasis, to braille (BrailleTranslator, print to braille, with the options' table).
    Liblouis writes the table's emphasis indicators for the classes the helper finds liblouis reads back exactly (the helper, in [Imports](imports-braille-tables.md)), UEB's.
    EBAE's are the helper's own ([below](#american-emphasis-in-braille)), and most of this Mac's other tables write plain braille, byte for byte as without emphasis.
    BrailleDocumentWriter lays the cells out with BrailleLayout.pages(of:format:).
    It frames the pages with BrailleFileWriter: brf(pages:lineEnd:code:).
    Each row's cells are written in the options' braille file code (BrailleFileCode: a byte of North American Braille ASCII or of Eurobraille, which are ASCII only, or Unicode braille patterns in UTF-8 with no byte order mark and the blank cell as U+2800).
    The line end goes after each row, and one form feed between pages.
    Or it frames them with pef(pages:metadata:format:), PEF 2008-1 XML in one volume of the options' cells and lines (PEFExportWriter.metadata(of:): the title, the author or none, the language or "en", a urn:uuid identifier, and the day).
    Both write six-dot cells only (sixDotCells(of:)), so the eight-dot cell liblouis writes for the backslash of an escape becomes ⠳ and TextMouth reads its own files.
    Any other eight-dot cell is refused, never written as its six-dot part: sixDotCell(of:) throws EightDotCell, whose sentence names the print character the table writes with it (BrailleDocumentWriter finds it by translating each distinct character of the block alone).
    BrailleExportWriting turns it into a TextExportError.
    No table writes an emphasis indicator in eight dots (all 328 of macOS 26's were measured), so emphasis adds no such failure.
    Before translating, BrailleDocumentWriter.printForBraille(_:) writes an eight-dot braille pattern already in the print as its six-dot part and removes Unicode's noncharacters.
    The PEF escapes its head's text with an escaped(_:) of its own (see [Known duplication](../known-duplication.md)).

### American emphasis in braille
<!-- id: braille-american-emphasis; keys: DR11, EBAE, try_ebae_emphasis, mark_ebae_words, omitAmericanLayoutEmphasis, passage; src: TextMouthBraille/TextMouthBrailleLibrary.c, TextMouth/Services/BrailleTranslator.swift, TextMouth/Services/BrailleDocumentWriter.swift, TextMouthProductionTests/BrailleEmphasisRoundTripTests.swift -->

Liblouis misreads EBAE's italic and bold, so the helper writes them itself after liblouis's plain cells (DR11, `try_ebae_emphasis`).

- `mark_ebae_words` puts the signs on whole words.
  They stay only if the record then reads back as its print, and as the plain cells do; otherwise the record is plain.
- `BrailleTranslator` joins adjacent paragraphs that are wholly in one style into one passage, checked by another reading.
  It drops the signs of every piece of a long paragraph when one piece fell back.
- `BrailleDocumentWriter.omitAmericanLayoutEmphasis` leaves out what sets nothing apart: a centered heading in one style, judged over all its parts when a print page cuts it, and a list of single words in one style.
- A paragraph that a print page cuts in two (PG15) is two records, so one part can fall back while the other keeps its signs.

### American and British braille, mended
<!-- id: braille-mended-cells; keys: mend_cells, mend_addresses, mend_stammers, print_rules, letter sign, EBAE export, British export, B169; src: TextMouthBraille/TextMouthBrailleLibrary.c, TextMouthProductionTests/BrailleExportSignsTests.swift -->

liblouis breaks some rules of American (EBAE) and British braille, so the helper puts its cells right after it has written them (`mend_cells`, B169).
`print_rules` tells the two codes' tables by what they write for a short text.
UEB's have cures of their own for "ing" and the closing single quotation mark (`mend_ueb_cells`), and other languages' tables have [rules and signs of our own](#braille-rules-of-our-own).

- The letter sign, after which the word is spelled out: letters right after a number have it, since "5a" came out as "51".
  An ending such as "4th" has none (`is_ending`), nor in British braille the s of "1930s" or a capital.
  After a hyphen or a slash each code's own rules say which letters have it, as in "300-cab" but not in "40-acre"; the file's comments cite them.
  Letters beside an apostrophe have it where they would read as a word, "ha'af" as "ha'after" (`letters_like_a_word`, B334).
  Both letters of "A–Z." have it (`is_range_letter`, EBAE II §12a(4)), where a full stop once left the last one to read as "As.".
  The s of "BBC's—a" belongs to the abbreviation, so it starts no range.
  In British braille the sign keeps a lowercase i or o beside a dash distinct from the words I and O (5.6.2).
  American braille spells out the letters "ch" after a dash where the single cell would mean "child" (EBAE XI §36).
  In British braille `put_word_beside_apostrophe` spells out rare forms such as "as'll" (8.2.3), whose contraction would read "z'll".
  It ends capitals with ⠠⠄ before the apostrophe in "YOU's" and "CD's—it" to keep the s lowercase (5.2.2–3, 5.2.12).
  EBAE XI §36b applies to words in capitals too, so the American table spells out "AS'LL" and "MORE'S".
- Stammered words, "w-will", and words spelled aloud, "s-t-o-p" (`mend_stammers`, B219): liblouis gives their letters letter signs and their words whole-word signs, "w-w", and the rules have neither (EBAE's Rule II.13, British 8.13).
  A word drawn out, "so-o-o", is written in its letters too (B324).
- A double dash in American braille keeps all four cells, as in "d——d" and "d----d" (EBAE I §5b, §6).
  `settle_print` writes three typed hyphens as a short dash in British braille so the third cannot read as "com".
  When the American table drops a space that stood before a dash, `put_word` spells out "his" or "was" beside it (EBAE XIII §39).
  In "his --there" the British table writes the second hyphen twice, once with "his" and once at the hyphen.
  `put_word` keeps only the second copy.
- The pound sign in American braille: liblouis writes the number sign for it.
- The marks . , ; : ! ? inside a word in American braille: each has its own cell, as in "a.m." and "p.12", where liblouis writes those of computer braille or a decimal point.
  A leading period before a capital has its own cell, as in ".NET".
  Before lowercase letters it could read as "dis", so `mend_addresses` uses computer braille for ".cat" and "=it" to distinguish them from italic "cat" and "kit".
  Surrounding punctuation stays in literary braille even within a word such as "(.exe)-test".
- A web address or a file name keeps EBAE's computer braille, without the marks beside it, and has British computer code in British braille, whose digits and marks are its own (`mend_addresses`).
- What print must be before liblouis has it is put right first (`settle_print`): ellipses, fractions, dashes, "æ" and "œ", and which ’ is an apostrophe (`settle_quotes`).
  A braille cell put into the print passes through liblouis unchanged, and so the signs that it lacks are written:
  - `put_sign`: § and ¶ in American braille, whose × is "times" or "by" and whose − is "minus"; and the British signs × ÷ + = −, with a space before them and none after.
  - `put_level`, for UEB too: raised and lowered characters (B276).
    UEB has its own signs, British braille ⠬ and ⠡ with lowered digits, and American braille parentheses.
  - `put_note_number`: in American and British braille raised figures after a word or a mark are a note's number, ⠔⠔⠼⠁, and after one letter, a unit, or a number an index (`is_note_number`).
  - A number that is a year, the end of a range, or an amount of money is no base of a power (`is_year_or_amount`), so a note follows it.
  - `parts_letters`: the apostrophe of "O'Dowd" and "O'Connor" in British braille, whose tables write "O'dOwd" and the sign of "con" (B346).

### Braille rules of our own
<!-- id: braille-added-rules; keys: add_rules, lou_compileString, computer_signs, settle_persian, settle_zhuyin, Hungarian, half-space, six dots; src: TextMouthBraille/TextMouthBrailleLibrary.c, TextMouth/Services/BrailleTranslator.swift, TextMouthProductionTests/BrailleExportSignsTests.swift -->

- `add_rules` gives a table rules of our own as it loads for writing, so that the vendored tables and macOS's stay as they are.
  A table that is read has none of them: liblouis would take each cell for a sign, and read Welsh "llyfr" as "£ly6r".
  - Every table: a braille cell in the print is written as itself (B283).
  - Contracted British: the 33 shortforms keep their cells inside longer words, "greatest" and "afterwards", but where rule 8.7.3 or the rule book's own list of words (Appendix III, "acrosses") spells them (B282).
    The two platforms' tables differed there.
    And "sheart" begins with the cells of its own letters, "d-disheartened": the table has an f there, a typing error that liblouis 3.40.0 has too (B324).
  - Contracted American: "hafnium", and "Ch 5" without a period (B277).
  - Contracted Korean: "com" of an English word after a dash or a nonbreaking hyphen, spelled out (B324).
  - Tables that write some marks of print with eight dots, or Bashkir's own capitals: the six-dot cells that the same table, or liblouis 3.39's, has for them elsewhere (B316).
  - Persian, Cantonese, Taiwanese and Ethiopic: signs from the rule books of each, which the file's comments name (B317).
- A table whose sign for an unknown character has eight dots, as the Swedish, Sami, and Lithuanian ones have, gets the character's code instead (`spell_unknown_characters`, B316).
  So does each character that the tables of Persian, Ethiopic and Chinese write in eight dots (`computer_signs`, B317), but Latin letters have the six-dot alphabet (`put_latin_letter`).
- Persian print is settled before liblouis has it (`settle_persian`): Latin words get the sign that sets them off, and a half-space (U+200C) becomes a blank or nothing.
  `BrailleTranslator.prepared` takes out characters that nobody sees, but not a Persian text's half-space before a letter.
- Taiwan's phonetic letters are joined into syllables, whose cells have no sign of their own in the tables (`settle_zhuyin`).
- Contracted Hungarian alone has rules for reading: two short words in one cell each aren't read inside a word, and `mend_hungarian_endings` gives an ending the vowel that its word asks for (B317).

### Braille layout and options
<!-- id: braille-layout-options; keys: BrailleLayout, BraillePageFormat, BraillePrintPageNumber, showsPrintPages, BrailleLineEnd, BrailleFileCode, replacedTable, BrailleTablePicker; src: TextMouth/Services/BrailleLayout.swift, TextMouth/Services/BraillePrintPageNumber.swift, TextMouth/Services/BrailleDocumentWriter.swift, TextMouth/Views/Export/BrailleExportOptionsView.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Views/Export/BookExportSheet.swift -->

- Layout: BrailleLayout is pure Swift over translated cells: BANA's margins, each list set apart by blank lines (setListsApart), pagination (Paginator), and the cuts of a word too long for a line (cutLength(of:room:)).
- Print pages (PG15): BrailleLayoutBlock carries the pages that begin with a block, and Paginator shows them by Braille Formats 2016, §1.11, whose sections the code cites.
  The number ends line 1, which LineFiller fills that much shorter; a page that begins further down has a line of dots 3-6; and a page that goes on has a letter before its number, up to "zz", the last the rule names.
  BraillePrintPageNumber turns a label into cells, all labels of a book at once, since "6-12" beside "6-11" is page 12 of chapter 6 and "44-45" beside "46" is two pages.
  A label it doesn't know has no number, and its page the line of dots 3-6 alone.
- Options: BrailleExportOptions (a BraillePageFormat with the cells per line, 18 to 80, the lines per page, 4 to 50, and whether pages are numbered; whether print pages are shown; the table; the BRF's BrailleLineEnd, and the BRF's fileCode, a BrailleFileCode) is the two writers' Options.
  It is started by BrailleExportOptions.standard() from BraillePreferences.importTable() and, for the file code, the Braille setting's, BraillePreferences.importFileCode() (never Unicode braille patterns, which the Export dialog offers but the setting does not).
  Or it is started from the default table, with replacedTable set, when that is one of this Mac's tables (BrailleTableCatalog.readsFromMacFolder).
  That is when this Mac does not offer it for export or a kept verdict refused it this session (BrailleDocumentWriter.exportCannotStart(from:); a too-slow refusal and a check that could not be made are not kept).
  On the iPhone, which has no folder of the Mac's tables, a Settings table that no export list can use, because the translator would refuse it (BrailleTableCatalog.bundledID(forStored:) finds none in the pack), is replaced by the default the same way, with the Mac's sentence.
  The options view then says BrailleExportWording.startsFromDefault(replacing:) until another table is chosen.
  BrailleExportOptionsView draws them under the picker, with the words in BrailleExportWording and no line ends or braille file characters for a PEF.
  A BRF's two own pop-ups, drawn by one menuPopUp builder, come last, the braille file characters (BrailleFileCode.all) after the line ends, so every other control keeps its place in the reading order.
  Its language, code, and contraction pop-ups are BrailleTablePickers, which the Braille tab of Settings draws too, each with hints of its own (see [Preferences](preferences.md)).
  The export's pop-ups are given BrailleTableCatalog.exportCodes, which add the tables that only write braille, and the Braille tab's are given offeredCodes, which do not (see [Braille table pack](braille-table-pack.md#the-catalogs-lists)).
  A Mac table chosen there is checked off the main thread (The check of this Mac's tables, in [Imports](imports-braille-tables.md)) through BrailleTableChoiceChecks.shared.
  BookExportModel.export waits on it in its exporting phase (finished(unless:), ended at once by Stop or the dialog closing).
  So the export writes with the table the pop-ups show.
  BookExportSheet gives the Export button BookExportWording.exportWaitsHint meanwhile.

### How the dialog and the job use the writers
<!-- id: how-dialog-job-use-writers; keys: BookExportConversion, converted files, failure sentence, picker choices, export tests, EPUBCheck tests, Word export failure; src: TextMouth/Services/BookExportService.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Models/BookExportWording+App.swift, TextMouth/Views/Export/BookExportSheet.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Export/TextExportFileWriter.swift, TextMouth/Platform/macOS/Services/Export/WordDocExportWriter.swift, Scripts/test/areas.conf, TextMouthProductionTests/EPUBExportWriterTests.swift, TextMouthProductionTests/EPUBExportWriterNavigationTests.swift, TextMouthProductionTests/EPUBLinkAddressTests.swift, TextMouthProductionTests/ExportContentsListTests.swift, TextMouthProductionTests/ExportDocumentWalkerStructureTests.swift, TextMouthProductionTests/EPUBExportRoundTripTests.swift, TextMouthProductionTests/EPUBExportRealBooksTests.swift, TextMouthProductionTests/EPUBCheckTests.swift, TextMouthProductionTests/MarkdownExportWriterTests.swift -->

- Who may write it: BookExportService ([Exports](exports.md)), off the main thread and one book at a time.
  BookExportService.plan(_:kinds:conversions:in:fileExists:) plans a converted kind's files as .converted sources (BookExportFile.Source), each named with the writer's extension in place of the Markdown's and made unique like any other name.
  BookExportConversion says how a file is made instead of copied, in four cases: `.text` (a writer and its options), `.speech` (FMT43), `.timedText` (captions, FMT23), and `.chapterList` (headings, FMT24, and bookmarks, FMT06).
  It gives the files' extension, the kinds it applies to, and the name the picker says.
  BookExportConversion.markdown, the Markdown writer with no options, is what the offer's Markdown files are converted by.
  BookExportService.files(of:for:conversions:) converts a copied or an already converted file, so that choosing another writer replaces the Markdown the offer lists.
  BookExportService.writeConverted reads content.md as the reader does (MarkdownCacheService.cacheText), walks it, and has the writer write it to a scratch file, which is moved into place as every exported file is.
  A writer that cannot write a book throws a TextExportError, whose sentence the export names after the file, as in "Couldn't export FILE NAME: SENTENCE" (BookExportWording.failureSentence), and the other books still export.
  WordDocExportWriter.failureSentence is the Word writer's, for a book Apple's reader or writer refuses.
  The sentence is in the interface language; BookExportFailure.logReason is its English, which BOOK_EXPORT_FAILED writes, so the debug log stays English.
- How others observe it: the checkbox's words follow the picker (BookExportWording.name(of:convertedTo:), hint(for:convertedTo:), and choiceLabel(kind:bookCount:availableItemCount:fileCount:byteCount:inCloudCount:convertedTo:)).
  BookExportWording.choiceLabel gives no size while a writer is chosen, since a converted file's size is known only once it is written.
  The picker lists BookExportConversionChoice values: Markdown (BookExportWording.markdownChoiceName and markdownChoiceHint, which is also the Text as Markdown checkbox's hint while Markdown is chosen: hint(for:)), then each writer's name and hint.
- Tests:
  - the export area of Scripts/test/areas.conf (`python3 Scripts/test/run-area.py export`), with the dialog's sheet in the sheets area and the braille writers also in the braille area.
  - The host-free bundle has the Word and OpenDocument writers' tests, which read every file back with TextMouth's own readers, ExportZIPFileTests, and ExportPageMarkersTests (the pages in the walk, HTML, and the braille blocks).
    BraillePrintPageNumberTests and BrailleLayoutPrintPageTests hold Braille Formats' own examples.
  - The EPUB writer's tests are:
    - ExportPictureTests, EPUBExportPictureTests, BookExportPictureTests, and KindlePictureTests (the pictures: the walk, the package, the finder, and a KF8 book's records),
    - EPUBExportWriterTests (the package, with the clock fixed so the bytes are the same each run, the failures, and, in EPUBExportWriterNavigationTests, its contents and page list),
    - EPUBLinkAddressTests,
    - ExportContentsListTests (the structure of skipped levels, and 300 seeded random sequences),
    - ExportDocumentWalkerStructureTests,
    - ExportDocumentWalkerNestingTests, MarkdownDepthLimitTests, and BookExportNestingTests (the nesting limit, each walk at its edge, and the refusal's sentence; the two that measure a walk's stack run on GitHub only, see [A test that may crash the host](../../developer/testing.md)),
    - EPUBExportRoundTripTests and EPUBExportRealBooksTests (17 real books exported and imported again with EPUBParser.prepareBook, each with its table reading, comparing words, the word before each page and headings), and
    - EPUBCheckTests, which runs `epubcheck` where /opt/homebrew/bin/epubcheck exists, skips where it does not, and fails when it ran and gave no summary.
  - MarkdownMinimalEscapingTests reads every string of one or two characters over a, 1, é, a space, and the 32 ASCII punctuation characters, and every three-character string over the punctuation, a, and a space.
    It reads them back through MarkdownTree as a paragraph, a heading, and a list item, in the plain form and with smart punctuation.
  - MarkdownExportWriterTests writes each kind of block and run, and walks the file back to the blocks it was written from.
