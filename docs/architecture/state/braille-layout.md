# Braille: a page's layout
<!-- id: braille-layout-page; keys: BraillePageAnalyzer, headings, paragraphs, page numbers, running heads; src: TextMouth/Parsers/BraillePageAnalyzer.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
What BraillePageAnalyzer finds in a braille file's rows; how the file is read before that, and translated after it, is in [Braille files](imports-braille.md).

## Finding the blocks of a braille file
<!-- id: braille-blocks; keys: BraillePageAnalyzer, running head, page number, print page change, chapter row, heading level, block structure; src: TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouthProductionTests/BraillePageAnalyzerTests.swift -->

BraillePageAnalyzer.structure(of:), pure and bounded, finds the blocks.
A BRL is unformatted: each row that is not blank is a paragraph.
For a BRF or PEF, `leftMargins()` measures the two sides of the sheets separately.
Blank cells before the leftmost rows count as a margin when most of those rows continue a full line.
If the other side starts in cell 1, this must happen on at least three pages to rule out a long quotation.
With no margin a PEF gives the line width in `cols`.
Otherwise a page number on the final row gives the width when one page in ten has one.
Failing that, the analyzer uses the longest line, leaving out the longest lines of up to one page in twenty (`longestLine(ofPages:)`), or the centered headings.
A PEF's cols is the page's width, so three page numbers or more in another column count before it (`minNumbersOfColumn`).
It takes each page's braille page number, print page number, and print-page change lines out of its rows (BraillePageNumbers, with where the page begins: its first block, and the cell of that block's braille its first row begins at, firstCellOffset, PG12).
BraillePageNumbers.braillePageLabel reads the braille page number as print through BraillePageAnalyzer.printLabel(of:), cell by cell, and falls back to the number the page's place implies (see Braille page numbers and print page numbers, below).
The cells are letters, then the number sign with its digits (a to j for 1 to 9 and 0), then letters, a capital sign or a letter sign standing where one is needed, as "⠼⠁⠃" reads 12 and "⠏⠼⠁" reads p1.
The label is nil for a word with a second number, a cell outside these, an indicator with no letter after it, or no digit, and the page is then labelled by its place among the pages kept.
BraillePageNumbers.hasText says whether the page holds text.
`BraillePageNumbers.printPageLabel` reads the print number at the top, including its continuation letters or a range, for [the reader's choice of names](reader.md#book-pages-how-others-observe-them).
A print page change further down the page adds no break.
Which number is which depends on the book's layout (below).
The analyzer reads centered runs of rows first, so a title of several lines is one level-1 heading, then rows at cell 5 and cell 7 as level-2 and level-3 headings, and the rest as paragraphs, with the runovers of paragraphs and list items, whose stretches it then judges (Lists, below).
It drops the blank rows at a page's top, except in a book of block-style paragraphs.
Blank rows at a page's foot don't end a paragraph that begins in cell 3, stops within a sentence, and goes on in cell 1 of the next page (`goesOnOverBlankFoot`): its last row has to be full, or a print page to end there (BF 2016, §1.11.4).
It also applies three rules of layout.
- Running heads (see Running heads, below): extractNumbers(fromPage:width:dropsTopBlankRows:runningHeads:) takes the head's row out of the page's text, and takes its left number word as the braille page number when the page's last row held none.
- Print-page change lines: a Roman numeral word (isRomanNumeralWord: a letter sign or a capital sign, then one to maxNumberWordLength of i, v, x, l, c, d, and m) ends a change line like a number word, so ------;IX is left out of the text.
  A numeral with no sign does so only on a line that is full from margin to margin (§1.11.3).
  So is a whole line of dots 3-6, where a page without a number begins (BF 2016, §1.11.6a; `isUnnumberedChangeLine`), in a book that shows print pages and with text still to come on the braille page.
  Elsewhere such cells are hyphens, and stay.
- Chapter rows: a centered run of at most maxRunOnHeadingRows (3) rows of text that no blank row follows and that runs straight into an indented row (indent 2, cell 3) is a level-1 heading (runsOnIntoIndentedText(_:)), as a transcriber writes "Chapter 1" on the line above its text.
  A rule row (isRule(_:in:): at least minRuleCells (4) of one cell among dots 2, 5, 2-5, 3-6, 4-5-6, and all six) is never part of a heading's text, and a run of rules alone makes no heading.
  British books end a section with a row of ⠂ or ⠒.

Three more rules join rows, or part them, that a listener hears together or apart (FU88):
- Guide dots (`notingGuideDots(of:in:)`, not in British braille): the row of ⠐ between a title and its page number, or between columns, is left out, and an entry that ends in its page number is a list item.
- Paragraphs set in from the left (`setInParagraph(from:)`): rows of one indent are one paragraph only when no row but the last had room for the next one's first word and one ends within a sentence.
- Continuation signs (`CellText.isContinued`: ⠐ or ⠐⠐ in UEB, ⠐ in British computer code and verse): the next row goes on the word, or after a space where the sign stands for one.

## Lists
<!-- id: braille-lists; keys: ListStretch, list item, ItemMark, runover, nested list, verse, hasRunover, DR08; src: TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouth/Parsers/BrailleBookReader+Pages.swift, TextMouthProductionTests/BraillePageAnalyzerTests.swift, TextMouthProductionTests/BrailleBookPageTests.swift -->

`ListStretch` holds the paragraphs read since the last break (a blank row, a heading, or the book's start) and judges them as one list at the next break; each paragraph of a list becomes a `.listItem` of its depth, its text and its place among the blocks unchanged (DR08).

- The margins: an item begins in cell 1 and runs over in cell 3 (Braille Formats 2016, 8.3.1), and an item of a list inside it begins two cells further in.
  Where a transcriber lays such lists out, every item runs over in one cell, two right of where the deepest item begins (8.5.1b), and `nestedRunover` keeps that cell.
  Every paragraph has to begin where such an item does, no deeper than one level under the one before, and to run over there or nowhere.
- Verse has the same margins (13.3), and no paragraph may turn into an item, so the items have to say what they are.
  Either each one in cell 1 has an `ItemMark` (a bullet ⠸⠲, or a number with a period or a closing parenthesis), or one at least runs over and none ends in punctuation.
- A row in cell 1 goes on the paragraph above, as a BANA paragraph's does, unless it begins with the next number or bullet, or an item has run over as a list's does and the row could have fitted on the one above.
- Whether a row could have fitted on the one above counts the room that a page number left there (`Row.room`: 1.11.2, 1.15.1g).
  After the line of a new print page the row above says nothing, so a row in the cell the item ran over in goes on it (`Row.followsChangeLine`).
- A row that numbers the first part of the open paragraph's own section, "1.2.1" under "1.2", begins that part (`numbersPart(_:ofSection:)`): the section's title fills the row above it.
- At a page's top nothing shows whether a blank row came before, so a paragraph there that is no item ends the list, while one that is an item goes on with it.
- Limits: items of one row with no marks read as one paragraph, a list right after a full page joins the paragraph before it, and a stanza with no punctuation at its lines' ends and a line that runs over reads as a list.
  Among 22,662 paragraphs of books that TextMouth's own writer laid out, none read as an item.
- In the Markdown an item is a bullet at its depth, at most one level under the item written above it and ten deep, so that no indented line is a code block; its own bullet is left out, and its number stays in its text.
- A BRL has no layout and so no lists, and an eBraille book's lists come from its HTML.

## Words divided between two lines
<!-- id: braille-divided-words; keys: BrailleDividedWords, BrailleDivision, endsInWordHyphen, Vocabulary, holdsRelative, numberReading, hyphen, DR07; src: TextMouth/Parsers/BrailleDividedWords.swift, TextMouth/Parsers/BrailleCells.swift, TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouth/Parsers/BrailleBookReader+Pages.swift, TextMouthProductionTests/BrailleDividedWordsTests.swift -->

`BrailleStructure.divisions` holds, for each row that ends in a word's hyphen and goes on in the same block, the block and the cell the next row begins at, over a page break too.
`BrailleCells.endsInWordHyphen(_:)` tells that hyphen ⠤ from each code's dashes and minus sign.
The cells don't say whether a hyphen is the line's or the print's, so `BrailleDividedWords` asks the book, the strongest evidence first (DR07):

- a next row that begins with a contraction found only inside a word, "ing" or "ble", goes on the word;
- the word elsewhere in the book and not its hyphenated form joins the halves, and the other way round only the space goes; with both, nothing changes;
- with neither, the word's nearest relative in the book is asked the same (`Vocabulary.holdsRelative(of:)`: the longest shared beginning, six letters or more).

Anything else is left as it is read, a hyphen and a space, and so are one-letter halves and a hanging hyphen ("five- or six-pointed").
That one is told by an "or" or an "and" on the next row with a hyphenated word after it.
A web or mail address keeps its hyphen and loses only the space, since nobody adds a hyphen to divide one, unless the book has the word whole.
In three novels laid out in lines of 40 cells, 87 to 95 in 100 of each one's divided words were joined, and none wrongly.

- Each divided word is also translated whole, after the blocks and the pieces, since a half may read as something else alone ("ac-" is "according").
- `numberReading(of:whole:)` joins a number without evidence: after its own hyphen ("1960-/62") only the space goes, and after a comma, with a hyphen added and no number sign, as EBAE and British braille divide one, the number is the one its cells make together.
- The halves are found in the print by counting its hyphens, and a block whose print has another number of them is left as it is.
- Capitals and emphasis go on over the division, and the pages that begin inside a joined word move with it (`making(_:in:places:)`).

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
  One with no sign, as UEB writes it (BF 2016, Sample 2-12), may be a word, such as "I" or "fix", so `findRomanPrintPages` takes it only from its page sequence:
    - beside the numeral one lower or higher on the page before or after, or in UEB before page 1;
    - after the next continuation letter for the same number, a to z and then aa to zz; or
    - in a pair, "i-ii".
  A print page number may have 14 cells, for a pair, a chapter's number or continuation letters (`isPrintNumberWord`); a braille page number has 8 at most.
  A page whose one row of text ends in a number, with blank rows below it, has a print page number and no braille one.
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
- This reading came with the braille page reader's version "1.2.0"; a book that ends every page with its braille page number and has no Roman numeral at the end of line 1 reads byte for byte as before.
  `BrailleBookReader.marksItsPages` counts a page as numbered by `hasBraillePageNumber`, written or implied.

## Running heads
<!-- id: running-heads; keys: page header, running title, page number word, repeated heading, volume number; src: TextMouth/Parsers/BraillePageAnalyzer.swift, TextMouthProductionTests/BraillePageAnalyzerTests.swift -->

Running heads: pageHead(ofRows:width:) reads the first row with text on a page as a head only when it has a number word at either end (a print page number at its right, ending the line, or a braille page number at its left).
A print page number is a number word that ends a full-width row, and the head's text is the row less the number words at its two ends.
A braille page number at the left is isLeftPageNumber: at most one letter cell, the number sign, and one to four digit cells, so a list item's number sign, digit, and period is none.
A row with neither, a print page change line, or a number word alone with no text is no head.
With no number at its left, the head is set in by at least three cells (BF 2016, §1.8.2) or begins in cell 1 and holds a number, so a paragraph's opening that repeats beside a print page number stays.
The analyzer's runningHeads(width:) counts the heads by headKey(of:), the head's cells with each number (a number sign and the digit cells after it) taken out.
So heads that differ only by a part or volume number are one head and repeat across parts ("life of pi. part1" and "life of pi. part2").
A key left empty by the numbers (a head of numbers alone) names no head, and a key counts as a running head at BraillePageAnalyzer.minHeadRepeats (3) pages.
The analyzer's extractNumbers matches each page's head by the same key.
A plain row of text with no number word is never a head, however often it repeats.
