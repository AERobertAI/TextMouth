# Exporting braille files
<!-- id: export-braille-files; keys: BRF, PEF, liblouis, embosser, braille display; src: TextMouth/Services/Export/BrailleExportWriters.swift, TextMouth/Views/Export/BrailleExportOptionsView.swift -->

Part of [TextMouth's documentation](../../README.md).

## BRF and PEF
<!-- id: export-brf-pef; keys: BANA Braille Formats 2016, six-dot, North American Braille ASCII, form feed, Unicode braille; src: TextMouth/Services/Export/BrailleExportWriters.swift, TextMouthBraille/TextMouthBrailleLibrary.c -->

BRF and PEF translate the book's text to braille with liblouis, in the language, code, and contraction of the options below, and lay it out in pages as BANA's Braille Formats (2016) says.
Both hold six-dot cells only.
A BRF writes each cell as a character, North American Braille ASCII unless you choose other braille file characters below, with a form feed between its pages, for braille displays and embossers.
In American (EBAE) and British braille, TextMouth mends what liblouis writes against their rules.
Letters after a number have their letter sign, so that "5a" isn't read as "51".
A double dash in American braille keeps all four cells, as in "d——d".
Each letter of a range such as "A–Z." has a sign of its own in American braille.
Older exports can read "A—As." there, so export the book again from print to tell them apart.
After a dash, American braille now tells the two letters "ch" from the word "child".
Before a dash it spells out "his" and "was", whose shorter signs there would read as quotation marks.
In capitals, "AS'LL" and "MORE'S" keep their words as they do in lowercase.
In British braille three typed hyphens make one dash, so "them---eh" comes back without an extra "com".
The dash in "his --there" keeps its two cells even with a space on only one side.
The letters i and o beside a dash stay lowercase, as does the s in "CD's—it".
In American braille the pound sign, § and ¶, and the marks inside a word such as "a.m.", have their own cells.
In Unified English Braille a typed quotation mark is written as the opening or the closing one, as its place shows, also after a dash or before a comma.
American and British braille also tell opening from closing quotation marks after dots and before a note's number.
Six-dot Italian braille keeps quotation marks, accented capitals and dashes.
Contracted British braille keeps its short forms inside longer words, as in "greatest", where its rules let it.
It spells out "as" in "as'll", which older exports wrote the same way as "z'll".
Web addresses and file names are in each code's own computer braille, and "æ" and "œ" are two letters each.
Raised and lowered figures, as in "m²" and "H₂O", have their signs in Unified English Braille and British braille, and are in parentheses in American braille: "H(2)O".
In Unified English Braille, contracted or not, an [equation](what-textmouth-reads.md#equations) is written in mathematical braille, with the signs for its fractions, roots and powers.
A matrix, or an equation with a sign that TextMouth can't write this way, stays on one line as in Plain Text, such as `(1, 0; 0, 1)`.
A note's number stands after an asterisk in American and British braille, as their rules say.
Print shows a note and a power alike, so TextMouth goes by what stands before it: "the end²", "1945²", and "£500²" have a note, and "m²" and "12²" a power.
American braille writes "times", "by", and "minus" for × and −, and British braille has a sign for each sign of arithmetic, with a space before it.
A book exported before version 0.6.13 keeps its old braille, and one before 0.6.14 has codes in place of most raised and lowered figures, so export it again to get this.
A PEF is XML that holds the same pages as Unicode braille, for embossers; its head has a unique identifier and, as far as the library knows them, the book's [details](editing-book-details.md#the-fields) but its series.

## The braille options
<!-- id: export-braille-options; keys: Cells per line, Lines per page, Print page numbers, Line ends, Braille file characters, CR LF, stepper; src: TextMouth/Views/Export/BrailleExportOptionsView.swift, TextMouth/Models/BookExportWording+App.swift -->

While BRF or PEF is chosen, options sit under the Convert to pop-up (see [Exporting books](exporting-books.md)), in the order below.
They start from the Braille setting (see [Settings: the Braille tab](settings-braille.md)), at 40 cells by 25 lines with both kinds of page numbers on and, for a BRF, CR LF line ends and the braille file characters of the Braille tab.
The dialog keeps them until it closes, and they are dimmed while an export runs.
Each is read as its label, its value, and its hint:

- "Language", with the values of the Braille tab and of the tables that only write braille (see Pop-ups from the Braille tab, below).
  Its hint is "The language of the braille code the book is written in."
- "Braille code", with the values of the Braille tab and of the tables that only write braille (see Pop-ups from the Braille tab, below).
  Its hint is "The braille code the book is written in."
- "Contraction", with the values of the Braille tab and of the tables that only write braille (see Pop-ups from the Braille tab, below).
  Its hint is "Whether that code's braille is contracted."
- "Cells per line", a stepper from 18 to 80, with a value such as "40 cells".
  Its hint is "How many braille cells each line holds, from 18 to 80."
- "Lines per page", a stepper from 4 to 50, with a value such as "25 lines".
  Its hint is "How many lines each braille page holds, from 4 to 50."
- "Braille page numbers", a checkbox.
  Its hint is "Whether each page's last line carries its braille page number."
- "Print page numbers", a checkbox.
  Its hint is "Whether the braille shows where each page of the printed book begins, for a book that has page numbers."
  It is checked until you uncheck it, and does nothing for a book without page numbers.
- "Line ends", for BRF only, a pop-up with "CR LF" and "LF".
  Its hint is "CR LF suits most braille displays and embossers."
  A PEF always ends a row with a line feed.
- "Braille file characters", for BRF only, after "Line ends", a pop-up that chooses how the file writes each braille cell as a character:
  - "North American Braille ASCII",
  - "Eurobraille, six-dot (German-speaking countries)",
  - or "Unicode braille patterns", starting from the Braille tab's choice (Unicode braille patterns is never that choice).
  Its hint is "How the BRF writes each braille cell.
  Most braille displays and embossers read North American Braille ASCII; those set up for German read Eurobraille.
  To share with a reader elsewhere, export a PEF."
  VoiceOver says its value first, as in "North American Braille ASCII, Braille file characters, pop-up button".
  A PEF always holds Unicode braille, so it has no such choice.

## Pop-ups from the Braille tab
<!-- id: export-braille-tab-pop-ups; keys: Mac tables, table check, refusal, print-only tables, direction forward; src: TextMouth/Views/Export/BrailleExportOptionsView.swift, TextMouth/Parsers/BrailleTableCatalog.swift, TextMouthProductionTests/BrailleTablePrintOnlyTests.swift -->

The three pop-ups are the Braille tab's own, so they offer this Mac's tables too, check a Mac table the first time it is chosen, and speak a refusal as the Braille tab does (see [Settings: the Braille tab](settings-braille.md)).
They offer more than the Braille tab does: the tables that only write braille.
An export only ever writes braille, so it can use them, and they are one more choice in the Export dialog alone.

- Which tables: the Mac app's own four English tables, VoiceOver's tables on this Mac, and the tables of VoiceOver's that only write braille, which the Mac judges by the newer liblouis (see [Tables that only write braille](settings-braille.md#tables-that-only-write-braille)).
  When one of them would be listed with the same words as a table that reads back, only the one that reads back is listed.
- Their names say nothing of direction: a table that only writes braille is named as the others are, by its code, its contraction, and its language.
- The options start from the Braille tab's choice.
  When that choice is one of these tables, the pop-ups show it, and an export writes with it.
  A table an iPhone chose, whose name has no "mac:" in front, such as fr-bfu-g2.ctb, shows as this Mac's table of that name, and the export writes with it.
- The iPhone's Export sheet offers them too: its pack carries print-only tables, German, Chinese, Korean, Czech, Thai, Vietnamese, Hebrew, and Persian among them (see [Exporting on the iPhone](exporting-on-iphone.md)).

## When the Settings table can't be used
<!-- id: export-braille-table-unusable; keys: Unified English Braille, Grade 2, fallback table, display name; src: TextMouth/Views/Export/BrailleExportOptionsView.swift -->

When the table chosen in Settings cannot be used here, the options start from Unified English Braille, contracted (Grade 2), and say so under the pop-ups until you choose another table:

"TextMouth can't use the braille table chosen in Settings, “French braille”, so this export starts from Unified English Braille, contracted (Grade 2)."
The table cannot be used when this Mac no longer has it, when it is this Mac's copy of one of TextMouth's own four tables, or when a check earlier in the session refused it, but not as too slow, or because it could not run, which the next check measures again.
The sentence names the table by its display name, or by its file name when this Mac does not offer it.

## Export while a table is being checked
<!-- id: export-while-table-being-checked; keys: Export hint, table check wait, Stop; src: TextMouth/Views/Export/BrailleExportOptionsView.swift, TextMouth/ViewModels/BookExportModel.swift -->

An export started while a table just chosen here is being checked waits for the check, and Stop is offered meanwhile: Stop, or closing the dialog, ends the export before it writes anything.
While the check runs, the Export button's hint is "Exports the checked items once the braille table just chosen is checked."
The export then writes with the table the pop-ups show once the check has passed, or the one they went back to.

## Eight-dot braille characters
<!-- id: export-eight-dot-braille; keys: eight-dot cell, six-dot, @ sign, email address; src: TextMouth/Services/Export/BrailleExportWriters.swift, TextMouthBraille/TextMouthBrailleLibrary.c -->

Braille characters already in a book's text are written as themselves with nearly every table, and eight-dot ones as their six-dot part.
If a table still writes an ordinary character as an eight-dot cell, the export stops and names the character.
When no one character is to blame, the sentence names the cell's dots.

An address with @ or a capital, such as "Reader@example.org", no longer stops a book's export in Welsh, uncontracted Korean, most of India's languages and several other codes.
TextMouth uses the six-dot signs of the computer code the table chose for the address.
If you add the file back to TextMouth, some tables read the address in the book's own alphabet.

## The braille layout
<!-- id: export-braille-layout; keys: heading cells, paragraph indent, list indent, page number, blank lines, poem, line breaks; src: TextMouth/Services/Export/BrailleExportWriters.swift, TextMouth/Services/BrailleLayout.swift, TextMouth/Export/BraillePrintBlock.swift -->

The layout:

- Headings 1 and 2 are centered, with a blank line before and after.
  Heading 3 starts at cell 5, and headings 4 to 6 at cell 7, each with a blank line before.
  A heading is never the last text on a page, unless it ends the book.
- A paragraph starts in cell 3 and runs over in cell 1.
- The lines of a poem, an address, or any other paragraph with line breaks start in cell 1 and run over in cell 3.
  A blank line comes before them and after them, and between two stanzas.
- A list item starts in cell 1 and runs over in cell 3, and each level of a nested list starts two cells further in.
  A blank line comes before a list and after it, and none between its items; a list right after a heading in cell 5 or 7 has none before it.
  An item that runs over starts on a page with room for its first two lines.
  An ordered list's items begin with their number and a period.
  After a line break in an item, the next line starts where the item runs over.
- When "Braille page numbers" is checked, a page's last line carries its braille page number at the right, so a page holds one line of text fewer than "Lines per page" says.

## The pages of the printed book
<!-- id: export-braille-print-pages; keys: print page numbers, page change, dots 3-6, continuation letter, BANA 1.11, Roman numerals, combined pages; src: TextMouth/Services/BraillePrintPageNumber.swift, TextMouth/Services/BrailleLayout.swift, TextMouth/Export/BrailleExportBlocks.swift -->

When "Print page numbers" is checked and the book has page numbers, the braille shows them as section 1.11 of Braille Formats (2016) says:

- The number of the printed page stands at the right end of line 1, with at least three blank cells before it.
- A printed page that begins further down has a line of dots 3-6 across the braille page, which ends in its number.
  That line is never the last text on a braille page.
- A printed page that goes on to more braille pages has a letter before its number there: "a" on the first, "b" on the second.
  After "z" come "aa" to "zz", and the braille pages after those show no number.
- Printed pages with no text, such as a picture's, are told with the next that has some, as in "4-5".
- A page whose name is no number, such as "Cover", has the line of dots 3-6 alone.
- Roman numerals, a chapter's number before the page's as in "6-12", and a letter after the number are written by the same rules.
- A page that begins in the middle of a word begins after that word.

A book you imported from a braille file has no print page numbers in its export, since the pages TextMouth knows of it are mostly braille pages.
Nor has a book in which TextMouth knows of one page only, such as a Word document that holds no page breaks.

## Quotes, code, tables, and links in braille
<!-- id: export-braille-blocks; keys: quote, code block, table rows, thematic break, link text; src: TextMouth/Services/Export/BrailleExportWriters.swift -->

A quote is written as the text of its blocks, a code block as a paragraph for each of its lines that has text, and a table as a paragraph for each row, its cells apart by semicolons.
A thematic break writes nothing.
The address of a link is not written, only its text.
Italic and bold are written as emphasis, as the next section says, except in a table's cells, a code block, a numbered item's number, and the book's title, which are plain.

## Italic and bold in braille
<!-- id: export-braille-emphasis; keys: emphasis signs, UEB, EBAE, passage, sample test, plain paragraph, byte for byte; src: TextMouth/Services/Export/BrailleExportWriters.swift -->

Italic and bold in the book's text are written as the braille code's emphasis signs, where the table carries them.
TextMouth's braille helper tests each table it uses, by writing a sample with each kind of emphasis and reading it back, and a table whose signs do not read back exactly as written writes plain braille.
Unified English Braille, contracted or not, carries them.
English Braille, American Edition (EBAE), contracted or not, carries them too, by signs that TextMouth writes itself, as BANA's rules say:

- A sign stands before each emphasized word.
  Four words or more have a double sign before the first and a single one before the last, over several short paragraphs too.
- TextMouth reads each paragraph back before it keeps the signs.
  If any word would come back changed, the whole paragraph is written plain.
  For example, "cat" keeps its italics, but an italic "doc" on its own would read as the file ending ".doc".
- TextMouth writes ".cat", ".git_config" and "=it" in computer braille so they keep their punctuation.
- Emphasis on a part of a word is not written, nor on a single letter that has a letter sign.
- Neither is emphasis that sets nothing apart: a centered heading, a list of single words, or a whole quotation, all in one style.

Most of this Mac's other tables write plain braille, since liblouis cannot read their emphasis back, and the export of a book with emphasis is then the export of the same book without it, byte for byte.
TextMouth reads UEB and EBAE braille back with its emphasis, as italic and bold in the book's text, and a word before UEB's emphasis end sign comes back whole (see [What TextMouth reads](reads-daisy-and-braille.md)).

## A character the table lacks
<!-- id: export-braille-missing-characters; keys: Chinese, Cyrillic, emoji, escape notation, typeset hyphen, U+2010, B336; src: TextMouth/Services/Export/BrailleExportWriters.swift, TextMouthBraille/TextMouthBrailleLibrary.c -->

A character the table lacks, such as Chinese, Cyrillic, or an emoji, is written in liblouis's escape notation, its code, as '\x2610' for a ballot box, and TextMouth reads it back as that notation.
So is one that the Swedish, Sami, or Lithuanian table would write with its eight-dot sign for any character it lacks: an emoji fails no export.
A few tables, such as the Danish, write a question mark instead.
The hyphens, dashes and quotation marks of typeset books are written as the typed ones where a table lacks them, such as the hyphen of "well‐known" in American and German braille.

## A word longer than a line
<!-- id: export-braille-long-words; keys: hyphen, slash, line break; src: TextMouth/Services/Export/BrailleExportWriters.swift -->

A word longer than a line is cut after a hyphen or slash where it can be, and never inside a number.
The cut adds no hyphen or continuation indicator yet.

## Reading TextMouth's braille back
<!-- id: export-braille-read-back; keys: heading levels, import of braille, levels 1 and 2; src: TextMouth/Services/Export/BrailleExportWriters.swift -->

TextMouth reads its own braille back with fewer heading levels than it wrote: levels 1 and 2 are both centered, so they read back as level 1; level 3, at cell 5, as level 2; and levels 4 to 6, at cell 7, as level 3 (see [What TextMouth reads](reads-daisy-and-braille.md)).
The lines of a stanza read back as one paragraph unless one of them runs over.
An equation in mathematical braille may read back wrongly, as the tables know only some of its signs.

## Stop during a braille translation
<!-- id: export-braille-stop; keys: translation, Stop; src: TextMouth/Services/Export/BrailleExportWriters.swift, TextMouth/Services/BrailleTranslator.swift, TextMouth/Services/InProcessEngine.swift -->

On the Mac and the iPhone you can press Stop even while a book is being translated.
The iPhone can take a few seconds to stop.
TextMouth leaves out the unfinished file.
