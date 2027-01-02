# Exports: braille
<!-- id: exports-braille; keys: BRF, PEF, braille export, UEB equations, print pages; src: TextMouth/Services/Export/BrailleExportWriters.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
The document that these writers read is in [Exports: the text's formats](exports-writers.md), and the translator in [Braille tables and the translator](imports-braille-tables.md).

## Braille writers
<!-- id: braille-writers; keys: BRF, PEF, braille export, BANA, six-dot cells, liblouis, UEBMathTranslator, braille pages; src: TextMouth/Services/Export/BrailleExportWriters.swift, TextMouth/Services/BrailleDocumentWriter.swift, TextMouth/Services/BrailleLayout.swift, TextMouth/Services/BrailleFileWriter.swift, TextMouth/Parsers/BrailleEmphasis.swift, TextMouth/Parsers/BrailleFileCode.swift, TextMouth/Parsers/UEBMathTranslator.swift, TextMouth/Views/Export/BrailleExportOptionsView.swift, TextMouth/Views/Export/TextExportWriter.swift, TextMouth/Export/BrailleExportBlocks.swift, TextMouth/Export/BraillePrintBlock.swift -->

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
    Or it frames them with pef(pages:metadata:format:), PEF 2008-1 XML in one volume of the options' cells and lines (PEFExportWriter.metadata(of:): a urn:uuid identifier and only what the library knows, since an invented "en" or day would come back as the book's own).
    Both write six-dot cells only (sixDotCells(of:)), so the eight-dot cell liblouis writes for the backslash of an escape becomes ⠳ and TextMouth reads its own files.
    Any other eight-dot cell is refused, never written as its six-dot part: sixDotCell(of:) throws EightDotCell, whose sentence names the print character the table writes with it (BrailleDocumentWriter finds it by translating each distinct character of the block alone).
    BrailleExportWriting turns it into a TextExportError.
    No table writes an emphasis indicator in eight dots (all 328 of macOS 26's were measured), so emphasis adds no such failure.
    Before translating, BrailleDocumentWriter.printForBraille(_:) writes an eight-dot braille pattern already in the print as its six-dot part and removes Unicode's noncharacters.
    With a UEB table equations are written [as mathematics](#equations-in-ueb).
    The PEF escapes its head's text with an escaped(_:) of its own (see [Known duplication](../known-duplication.md)).

## Equations in UEB
<!-- id: braille-ueb-equations; keys: UEBMathTranslator, BrailleMathSpan, ICEB, GTM, mathCutLength, canWrapMath, FR130; src: TextMouth/Parsers/UEBMathTranslator.swift, TextMouth/Services/BrailleDocumentWriter.swift, TextMouth/Services/BrailleLayout.swift, TextMouth/Export/BrailleExportBlocks.swift, TextMouth/Export/BraillePrintBlock.swift, TextMouthModuleTests/UEBMathTranslatorTests.swift, TextMouthProductionTests/BrailleExportUEBMathTests.swift -->

With a UEB table an equation is written by ICEB's Guidelines for Technical Material (GTM, FR130), also in a title and in a table's cell.

- `BraillePrintBlock.equations` holds each equation's MathML and its place in the block's print (`BrailleMathSpan`).
  Whatever changes the print moves these places: a list item's number (`prefixed(with:)`) and the lines of a poem (`linesApart(in:)`).
- `UEBMathTranslator.translation(_:contracted:)` gives the equation's words, each with its cells and the places where a line may end, by rank.
  It gives nil for an equation it can't transcribe whole, such as a matrix, which keeps its reading in words.
- Liblouis must not translate these cells again.
  So `BrailleDocumentWriter.prepare` puts a marker, `o⣿ok`, in the place of each word, and `restore` puts the cells back.
  Before a straight inch mark the marker ends in a digit, `o⣿1`, so that the table doesn't take the mark for a quotation mark.
- A block with a changed marker, or with a part too long for a line, is translated once more, in words.
- `BrailleLayout` keeps an equals sign with what follows it, and divides a long equation outside its groups rather than inside one (GTM 1.4.2).

## American emphasis in braille
<!-- id: braille-american-emphasis; keys: DR11, EBAE, try_ebae_emphasis, mark_ebae_words, omitAmericanLayoutEmphasis, passage; src: TextMouthBraille/TextMouthBrailleLibrary.c, TextMouth/Services/BrailleTranslator.swift, TextMouth/Services/BrailleDocumentWriter.swift, TextMouthProductionTests/BrailleEmphasisRoundTripTests.swift -->

Liblouis misreads EBAE's italic and bold, so the helper writes them itself after liblouis's plain cells (DR11, `try_ebae_emphasis`).

- `mark_ebae_words` puts the signs on whole words.
  They stay only if the record then reads back as its print, and as the plain cells do; otherwise the record is plain.
- `BrailleTranslator` joins adjacent paragraphs that are wholly in one style into one passage, checked by another reading.
  It drops the signs of every piece of a long paragraph when one piece fell back.
- `BrailleDocumentWriter.omitAmericanLayoutEmphasis` leaves out what sets nothing apart: a centered heading in one style, judged over all its parts when a print page cuts it, and a list of single words in one style.
- A paragraph that a print page cuts in two (PG15) is two records, so one part can fall back while the other keeps its signs.

## American and British braille, mended
<!-- id: braille-mended-cells; keys: mend_cells, mend_addresses, mend_stammers, print_rules, letter sign, EBAE export, British export, B169; src: TextMouthBraille/TextMouthBrailleLibrary.c, TextMouthProductionTests/BrailleExportSignsTests.swift -->

`print_rules` tells the two codes apart by translating a short text.
`mend_cells` corrects liblouis's cells (B169), including [dashes and apostrophes](braille-reading-passes.md#dashes-and-apostrophes-in-american-and-british-braille).
`mend_ueb_cells` fixes "ing" and the closing single quote in UEB, and `directed_quote` opens or closes a typed ".
Other languages have [rules and signs of our own](#braille-rules-of-our-own).

- A letter sign keeps "5a" from reading as "51".
  `is_ending` exempts "4th", and British braille also exempts capitals and the s of "1930s".
  After a hyphen or slash each code has its own rules (`letter_sign`, "300-cab" and "40-acre").
  `letters_like_a_word` adds the sign by an apostrophe so "ha'af" stays "ha'af" (B334).
- Stammered words, "w-will", and words spelled aloud, "s-t-o-p" (`mend_stammers`, B219): liblouis gives their letters letter signs and their words whole-word signs, "w-w", and the rules have neither (EBAE's Rule II.13, British 8.13).
  A word drawn out, "so-o-o", is written in its letters too (B324).
- The pound sign in American braille: liblouis writes the number sign for it.
- The marks . , ; : ! ? inside a word in American braille: each has its own cell, as in "a.m." and "p.12", where liblouis writes those of computer braille or a decimal point.
  The leading period of ".NET" has its own cell.
  `mend_addresses` puts ".cat" and "=it" in computer braille to distinguish them from italic "cat" and "kit".
- A web address or a file name keeps EBAE's computer braille, without the marks beside it, and has British computer code in British braille, whose digits and marks are its own (`mend_addresses`).
- What print must be before liblouis has it is put right first (`settle_print`): ellipses, fractions, dashes, "æ" and "œ", and which ’ is an apostrophe (`settle_quotes`).
  A braille cell put into the print passes through liblouis unchanged, and so the signs that it lacks are written:
  - `put_sign`: § and ¶ in American braille, whose × is "times" or "by" and whose − is "minus"; and the British signs × ÷ + = −, with a space before them and none after.
  - `put_level`, for UEB too: raised and lowered characters (B276).
    UEB has its own signs, British braille ⠬ and ⠡ with lowered digits, and American braille parentheses.
  - `put_note_number`: in American and British braille raised figures after a word or a mark are a note's number, ⠔⠔⠼⠁, and after one letter, a unit, or a number an index (`is_note_number`).
  - A number that is a year, the end of a range, or an amount of money is no base of a power (`is_year_or_amount`), so a note follows it.
  - `parts_letters`: the apostrophe of "O'Dowd" and "O'Connor" in British braille, whose tables write "O'dOwd" and the sign of "con" (B346).

## Braille rules of our own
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
- In 23 other tables @ has six dots except in computer braille.
  `mend_computer_addresses` writes the ASCII characters of an eight-dot address in the six-dot code its indicators name, American or British (B349).
- Persian print is settled before liblouis has it (`settle_persian`): Latin words get the sign that sets them off, and a half-space (U+200C) becomes a blank or nothing.
  `BrailleTranslator.prepared` takes out characters that nobody sees, but not a Persian text's half-space before a letter.
- Taiwan's phonetic letters are joined into syllables, whose cells have no sign of their own in the tables (`settle_zhuyin`).
- Contracted Hungarian alone has rules for reading: two short words in one cell each aren't read inside a word, and `mend_hungarian_endings` gives an ending the vowel that its word asks for (B317).

## Braille layout and options
<!-- id: braille-layout-options; keys: BrailleLayout, BraillePageFormat, BraillePrintPageNumber, showsPrintPages, stanza, BrailleFileCode, replacedTable, BrailleTablePicker; src: TextMouth/Services/BrailleLayout.swift, TextMouth/Export/BraillePrintBlock.swift, TextMouth/Services/BraillePrintPageNumber.swift, TextMouth/Services/BrailleDocumentWriter.swift, TextMouth/Views/Export/BrailleExportOptionsView.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Views/Export/BookExportSheet.swift -->

- Layout: BrailleLayout is pure Swift over translated cells: BANA's margins, each list set apart by blank lines (setListsApart), pagination (Paginator), and the cuts of a word or UEB equation too long for a line (`cutLength`, `mathCutLength`).
- Line breaks: a block's print keeps them as line feeds, and BrailleDocumentWriter makes a block of each line before it translates (BraillePrintBlock.linesApart(in:)).
  A paragraph's lines are list items of depth 1 with the number of their stanza, by which setListsApart parts one stanza from the next (Braille Formats 2016, §13.3.1 and §13.4.1a).
  A list item's later lines go on with it (isContinuation).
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
