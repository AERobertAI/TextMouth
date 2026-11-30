# Braille page numbers and print page indicators: the rules, a BARD book, and the reader (November 30, 2026)

Issue B25, branch `fix/braille-page-numbers`, agent `braillepages`.
Every rule below was read in the document it cites, on November 30, 2026; none is from memory.
The checker (`braillepagesfix`) read each cited section again in its source the same day: all said what is written here except one citation, corrected in section 2.1 (Volumes), and BF 2011's own section numbers are given where they differ from BF 2016's.
The BARD book is the user's private sample: only its page-number cells and counts are given here.

## 1. Sources

- **BF 2016**: BANA, "Braille Formats: Principles of Print-to-Braille Transcription, 2016", sections 1 and 2 and Appendix E, at `brailleauthority.org/formats/2016manual-web/` (`section01.html`, `section02.html`, `appendix-e.html`).
- **BF 2011**: the 2011 edition of the same, section 1, at `brailleauthority.org/formats/2011manual-web/formats01.html`.
- **EBAE**: BANA, "English Braille American Edition", Rule III (Format), as NLS published it at `loc.gov/nls/bds/bana/ruleIII.pdf`, read from the Internet Archive's copy of December 5, 2009.
- **NLS manual**: Library of Congress, "Instruction Manual for Braille Transcribing", fifth edition, 2009 (the course for EBAE transcribers), lessons 17 and 19, read from the copy at `nfb.org/images/nfb/documents/pdf/nls-5th-ed-electronicversion.pdf`.

BF 1997 is not on BANA's site and was not read; the NLS manual's summary of its textbook pagination (17.7b) agrees with BF 2011 and BF 2016.
NLS's Specification 800 (press braille for NLS) could not be fetched and was not read.

## 2. Two layouts

There are two layouts, and a book is in one of them.

### 2.1 Print pages shown (BF 2011, BF 2016; "textbook style" in the NLS manual)

- **Print page number**: at the end of line 1, ending at the right margin, three or more blank cells after the text or running head (BF 2016 §1.11.1, §1.11.2; BF 2011 §1.10.1, §1.10.2; NLS manual 17.7b).
- **A print page that begins inside a braille page**: a page change indicator, a line of unspaced dots 3-6 from the left margin that ends with the new page's number at the right margin, with no space between (BF 2016 §1.11.3).
- **No print numbers in the print book**: a row of dots 3-6 across the line marks each print page change, and braille page numbering goes on (BF 2016 §1.11.6).
- **Continuation letters**: a print page that goes on over more braille pages repeats its number on line 1 of each, with an unspaced `a` before it on the first such page, `b` on the second, then `aa`, `bb` past `z`; no grade 1 indicator (BF 2016 §1.11.7).
- **Other forms of a print page number**: combined (`1-5`, `i-v`, §1.11.8; facing pages `44-45`, §1.12.1), letter and number (`IV49`, `77S`, `R1`, §1.13.1), Roman or Arabic in front matter (§2.7.1c).
- **Braille page number**: at the right margin of the last line, at least three blank cells before it, on every page (BF 2016 §1.15.1, a and g; BF 2011 §1.14.1).
- **Preliminary pages**: transcriber-generated pages are `t1`, `t2`, … with no print page number (BF 2016 §1.15.1b, §2.2.1); print front matter pages are `p1`, `p2`, … and carry their print page number too (§1.15.1c, §2.7.1).
- **Volumes**: the main text of each volume begins with braille page 1 (BF 2016 §1.15.1d, §2.12.1b), and each volume's title page is `t1` (§2.2.1b; Sample 2-9, the title page of any volume, ends with `t1`).
  §2.2.1c, cited here before the check, says something else: each title of a series bound together begins again at `t1`.
  So braille page numbers repeat from volume to volume; print page numbers do not.
- **Two-sided braille (interpoint)**: "Some agencies suppress the even braille page number" (BF 2016 §1.15.1f; Appendix E §E.3.4: the agency "may choose to omit the braille page number for left-hand pages").
  Every page is still counted: a blank page has "either an actual or implied braille page number" (§E.3.5).
  The print page number stays on all pages (§E.3.3), and the first page of text in a volume is a right-hand page (§E.3.1).
- **Repeated or left-out numbers**: BF 2011 §1.14.2 writes dots 5-6 unspaced before a repeated braille page number and dot 5 before the number after a left-out one, before the `p` of a front matter number; BF 2016 §1.15.2 only asks for a transcriber's note.
- **Running head**: one line, on line 1, centered in the cells left of the print page number (BF 2016 §1.8.2).

### 2.2 No print pages shown (EBAE; "literary style" in the NLS manual)

- **Where**: "consecutive page numbers are placed so that they end at the right margin of line 1 on every page" (NLS manual 17.7a), at "the top, right-hand corner" (17.7b); print page numbers are not shown at all (17.7).
- **Text pages**: Arabic numbers that begin at 1 on the first page of text in volume 1 and run on "throughout all volumes" (EBAE Rule III §16; NLS manual 19.3a).
- **Preliminary pages, EBAE**: in each volume the title page "should be counted as Roman numeral i but should not carry a braille number", and the pages after it before the text are numbered "consecutively in uncapitalized Roman numerals" (EBAE Rule III §16).
- **Preliminary pages, NLS manual 2009**: `p1`, `p2`, … at the end of line 1, the title page `p1` in every volume (19.2a).
- **Two-sided braille**: the agency says where the numbers go (NLS manual 17.7); no rule read here fixes it.
- **Repeated or left-out numbers**: the same two signs, dots 5-6 and dot 5 (NLS manual 17.7c, 17.7d).
- **Running head**: on line 1 of every page, three blank cells before the page number (NLS manual 17.1d).

## 3. What the BARD book shows

Fourteen volumes, 3,142 file pages of 25 lines, laid out 38 cells wide, EBAE.

- **Layout**: section 2.2's. Every page number ends line 1 at cell 38. No last line holds a page number (0 of 3,142), and there is no page change indicator and no running head.
- **Text pages**: 1,533 Arabic numbers, the odd numbers from 1 to 3,065, each two file pages after the one before it, with no break in any volume.
  So only the odd pages carry a number; the page between two of them is the even page, whose number is left off.
- **Across volumes**: the numbers run on (EBAE Rule III §16): volume 1 ends at 189, volume 2 runs 191 to 415 with one more page of text after it (416), volume 3 begins at 417.
  The even page that ends a volume is in the file when it has text and absent when blank.
- **Preliminary pages**: EBAE's. Volume 1 has 34: the title page with no number, then `iii`, `v`, … `xxxiii` (16 numbers, letter sign and lowercase letters, `;III`) on every second page.
  Each later volume has a title page, a second page, `iii`, and a blank page before the text.
- **One slip**: volume 3's first text page (417) ends its number at cell 37.
- **Today's labels**: 34 too high through volume 1, 36 in volume 2, and 64 by volume 14.

## 4. What the analyzer did before this branch

`BraillePageAnalyzer.Book.extractNumbers` read section 2.1 only: a number word at the right of the last row is the braille page number, and one at the right of the first row the print page number.
A page label is the braille page number (`BraillePageNumbers.braillePageLabel`), or the page's place among the book's pages when it has none.

So, on a book in section 2.2's layout:

1. every braille page number was filed as a print page number, and no page had a label of its own;
2. the labels were plain counts, which also counted the preliminary pages of every volume: the drift B25 reports;
3. a Roman numeral page number was not a number word, and stayed in the text.

And in either layout an even page whose number is left off had no number, so its label was a count among real numbers.

## 5. The design, as built

1. **Which layout** (`BraillePageAnalyzer.TopLineTally`): a book numbers its braille pages on line 1 when its line-1 numbers count its pages and almost no page is numbered anywhere else.
   "Count its pages" means that of the numbers that follow one of their own kind, at most one in eight is not as much greater as there are pages between the two (a number repeated or left out).
   "Anywhere else" is a last line, the left end of line 1, or a numbered page change indicator: at most one page in eight, for the stray row of text that ends in a number.
   The one in eight is judgment, not rule: the BARD book has no stray of either kind (1,533 of 1,533 neighbours count its pages; 0 of 1,561 numbered pages is numbered elsewhere), and the repository's samples number no page on line 1.
   A book of several volumes is judged whole.
   Print page numbers cannot pass both: where a print page takes several braille pages, its later pages carry continuation letters, which are another kind, and where each fits one braille page, the last lines carry the braille page numbers.
   One page with a number proves nothing, and reads as before.
2. **One reading of line 1** (`Book.pageNumberAtRight(ofFirstRow:width:)`): the same word comes off the first row in both layouts, and is filed as the braille page number in a top-line book and the print page number in any other.
   The running heads and the tally read line 1 through the same function.
   A Roman numeral (in its canonical form, under 400, after a letter sign or one or two capital signs) is a page number there, in both layouts.
3. **Left-off numbers** (`BraillePageNumbers.fillImpliedLabels(in:)`), three cases and no other:
   - a page between two numbers of one kind that differ by exactly the pages between them takes the number its place gives it (§E.3.5);
   - in a book that has shown that pattern, the page straight after a numbered page is its other side;
   - pages before a kind's first number are filled only when counting back lands on a start a rule gives: 1 (EBAE Rule III §16, BF 2016 §1.15.1d, NLS manual 19.2a), or the one page where the text goes on from the last text page of the volume before (EBAE Rule III §16): the next page, or in a two-sided book the next odd one, since a volume's text begins on a right-hand page (§E.3.1) and every page is counted (§E.3.5).

   Between a number and one of another kind, the gap is named only when one reading explains all of it: the other side of the leaf, then pages counted back to a start; or, where that side is missing from the file, pages counted back alone.
   A gap neither explains keeps no number, and neither does a gap between two numbers of one kind that do not agree: a guess could name a page wrongly.
4. **Labels** (`braillePageLabel`): the written number read as print, else the implied one.
   A Roman numeral reads as itself (`iii`).
   A repetition or omission sign before a number is passed over.
5. **The record**: each `BraillePageNumbers` keeps the braille page number as written, the implied one, the print page number of line 1, and the page change numbers.
   `content.md` keeps one label for each page, as before, so a change of the label in use reaches a book at its next reading from the file.
6. **Version**: the braille page reader is at 1.2.0, so each braille book is read again once.

On the BARD book: 3,129 pages are shown, 1,561 with the number they write and 1,568 with an implied one, and none is labelled by a count.
The text pages run 1 to 3,065 through the 14 volumes, each volume's preliminary pages begin at `i`, and page 417's slip is mended by counting back from 419.
Its 29 Roman numerals left the text, and five titles that stood beside one are headings now; nothing else in its text changed.

What changes for a book already in the library:
- a top-line book gains its real numbers;
- a book with Roman numerals at line 1's end loses them from its text;
- a two-sided book's unnumbered sides gain their numbers.

A book whose last lines hold its braille page numbers on every page reads byte for byte as before; the repository's three BRF samples and its PEF sample do.

## 6. For the user

**Question 1. Which number names a page of a braille book, in Go to Page and the page labels: the braille page number or the print page number?**

Recommended, and built: **the braille page number**, as you chose on October 21.

- Every braille book has it, and it names exactly one braille page; a print page covers several braille pages (`12`, `a12`, `b12`).
- It is the number on the embossed copy, and the only number a literary-style book such as this one has.
- Its weakness: in a BF 2016 book of several volumes it begins again at 1 in each volume, so "page 12" is in every volume, where print page numbers run through the book.

**Question 2. Should a later setting offer print pages for books that show them?**

Recommended: yes, as its own feature, not built here.
A print page begins at a page change indicator in the middle of a braille page, so it needs markers at those lines, not only another label.
The analyzer already keeps each page's print numbers.
`content.md` keeps one label a page, so the setting would raise the reader's version and each braille book would be read again once, with no action from you.

**Question 3. A page with no number where none can be worked out keeps its place among the pages as its label, as before. Leave it so?**

Recommended: yes for now. In this book it happens on no page.
