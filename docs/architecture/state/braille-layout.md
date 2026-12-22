# Braille: a page's layout
<!-- id: braille-layout-page; keys: BraillePageAnalyzer, headings, paragraphs, page numbers, running heads; src: TextMouth/Parsers/BraillePageAnalyzer.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
What BraillePageAnalyzer finds in a braille file's rows; how the file is read before that, and translated after it, is in [Braille files](imports-braille.md).

## Finding the blocks of a braille file
<!-- id: braille-blocks; keys: BraillePageAnalyzer, running head, page number, print page change, chapter row, heading level, block structure; src: TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouthProductionTests/BraillePageAnalyzerTests.swift -->

3. BraillePageAnalyzer.structure(of:), pure and bounded, finds the blocks.
   A BRL is unformatted: each row that is not blank is a paragraph.
   Otherwise it takes the line width from a PEF's cols, else from the rows that end in page numbers, else from the longest line, which leaves out the longest lines of up to one page in twenty (`longestLine(ofPages:)`), or the centered headings.
   It takes each page's braille page number, print page number, and print-page change lines out of its rows (BraillePageNumbers, with where the page begins: its first block, and the cell of that block's braille its first row begins at, firstCellOffset, PG12).
   BraillePageNumbers.braillePageLabel reads the braille page number as print through BraillePageAnalyzer.printLabel(of:), cell by cell, and falls back to the number the page's place implies (see Braille page numbers and print page numbers, below).
   The cells are letters, then the number sign with its digits (a to j for 1 to 9 and 0), then letters, a capital sign or a letter sign standing where one is needed, as "⠼⠁⠃" reads 12 and "⠏⠼⠁" reads p1.
   The label is nil for a word with a second number, a cell outside these, an indicator with no letter after it, or no digit, and the page is then labelled by its place among the pages kept.
   BraillePageNumbers.hasText says whether the page holds text.
   The print page numbers are kept for a later move by print page, and a page is a braille page whatever print pages it holds.
   Which number is which depends on the book's layout (below).
   The analyzer reads centered runs of rows first, so a title of several lines is one level-1 heading, then rows at cell 5 and cell 7 as level-2 and level-3 headings, and the rest as paragraphs, with the runovers of paragraphs and list items.
   It drops the blank rows at a page's top, except in a book of block-style paragraphs.
   It also applies three rules of layout.
   (a) Running heads (see Running heads, below): extractNumbers(fromPage:width:dropsTopBlankRows:runningHeads:) takes the head's row out of the page's text, and takes its left number word as the braille page number when the page's last row held none.
   (b) Print-page change lines: a Roman numeral word (isRomanNumeralWord: a letter sign or a capital sign, then one to maxNumberWordLength of i, v, x, l, c, d, and m) ends a change line like a number word, so ------;IX is left out of the text.
   (c) Chapter rows: a centered run of at most maxRunOnHeadingRows (3) rows of text that no blank row follows and that runs straight into an indented row (indent 2, cell 3) is a level-1 heading (runsOnIntoIndentedText(_:)), as a transcriber writes "Chapter 1" on the line above its text.
   A rule row (isRule(_:in:): at least minRuleCells (4) of one cell among dots 5, 2-5, 3-6, 4-5-6, and all six) is never part of a heading's text, and a run of rules alone makes no heading.

## Braille page numbers and print page numbers
<!-- id: braille-page-numbers; keys: B25, TopLineTally, fillImpliedLabels, pageNumberAtRight, two-sided, interpoint, Roman numeral, BF 2016; src: TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouth/Parsers/BrailleBookReader+Pages.swift, TextMouth/Models/PageReaderVersions.swift, research/BRAILLE-PAGE-NUMBERS-2026-11-30.md -->

The rules are cited as `research/BRAILLE-PAGE-NUMBERS-2026-11-30.md` cites them (BF 2016 is BANA's Braille Formats 2016, BF 2011 its 2011 edition, EBAE English Braille American Edition Rule III, NLS manual the 2009 Instruction Manual for Braille Transcribing); its section 2 has every rule.
A book is in one of two layouts, and the analyzer reads both numbers where that layout puts them.

- **Print pages shown** (BF 2016 §1.11.1, §1.15.1; BF 2011 §1.10.1, §1.14.1; NLS manual 17.7b): the print page number ends line 1 at the right margin, and the braille page number ends the last line.
  A print page that begins inside a braille page has a page change indicator (BF 2016 §1.11.3).
- **No print pages shown** (EBAE Rule III §16; NLS manual 17.7a, 19.3a): the braille page number ends line 1 on every page, and the text pages run on across volumes.
- The analyzer's `TopLineTally` decides which layout a book is in, judging a book of several volumes whole.
  A book numbers its braille pages on line 1 when its line-1 numbers count its pages and almost no page is numbered anywhere else.
  The one-in-eight tolerance in each test is a judgment, not a rule (research §5.1).
- `Book.pageNumberAtRight(ofFirstRow:width:)` is the one reading of line 1 for both layouts and for the running heads.
  The word it takes is filed as the braille page number in a book that numbers its pages on line 1, and as the print page number in any other.
  A canonical Roman numeral under 400, after a letter sign or one or two capital signs, is a page number there (as EBAE Rule III §16 numbers preliminary pages), and leaves the text.
- BRF, PEF, and a BARD package's volumes all go through that reading; a BARD book's volumes are laid out at one width and tallied together, so a short last volume does not decide for itself.
- `BraillePageNumbers.fillImpliedLabels(in:)` gives a page whose number was left off (BF 2016 §1.15.1f, Appendix E §E.3.4, §E.3.5; BF 2011 §1.14.2) its number in three cases only.
  - A page between two numbers of one kind that differ by exactly the pages between them.
  - In a book that has shown that pattern, the page straight after a numbered page, its other side.
  - Pages before a kind's first number, only when counting back lands on a start a rule gives: 1 (EBAE Rule III §16; BF 2016 §1.15.1d; NLS manual 19.2a), or the text's continuation from the volume before.
  A gap that one reading does not explain wholly, or two numbers of one kind that disagree, leaves the page with no number, since a guess could name a page wrongly.
- `BraillePageNumbers` keeps the braille page number as written, `impliedBraillePageLabel`, the print page number of line 1, and the page change numbers; the page's label is the written number read as print, else the implied one, else its place among the pages.
  A repetition or omission sign before a number is passed over (BF 2011 §1.14.2; NLS manual 17.7c, 17.7d).
- A page's print number is kept on its record, not named: Go to Page and the labels use the braille page number, which every braille book has (the user's standing choice, research §6).
  A setting for print pages is not built (research §6, question 2).
- The braille page reader's version is "1.2.0" (`PageReaderVersions.current(for:)`), so each braille book is read again once; a book that ends every page with its braille page number and has no Roman numeral at the end of line 1 reads byte for byte as before.
  `BrailleBookReader.marksItsPages` counts a page as numbered by `hasBraillePageNumber`, written or implied.

## Running heads
<!-- id: running-heads; keys: page header, running title, page number word, repeated heading, volume number; src: TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouthProductionTests/BraillePageAnalyzerTests.swift -->

Running heads: pageHead(ofRows:width:) reads the first row with text on a page as a head only when it has a number word at either end (a print page number at its right, ending the line, or a braille page number at its left).
A print page number is a number word that ends a full-width row, and the head's text is the row less the number words at its two ends.
A braille page number at the left is isLeftPageNumber: at most one letter cell, the number sign, and one to four digit cells, so a list item's number sign, digit, and period is none.
A row with neither, a print page change line, or a number word alone with no text is no head.
The analyzer's runningHeads(width:) counts the heads by headKey(of:), the head's cells with each number (a number sign and the digit cells after it) taken out.
So heads that differ only by a part or volume number are one head and repeat across parts ("life of pi. part1" and "life of pi. part2").
A key left empty by the numbers (a head of numbers alone) names no head, and a key counts as a running head at BraillePageAnalyzer.minHeadRepeats (3) pages.
The analyzer's extractNumbers matches each page's head by the same key.
A plain row of text with no number word is never a head, however often it repeats.
