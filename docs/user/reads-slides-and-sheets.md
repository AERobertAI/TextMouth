# What TextMouth reads: slides, sheets, and iWork documents
<!-- id: reads-slides-sheets; keys: PowerPoint, Excel, OpenDocument, spreadsheet, CSV, TSV, Keynote, Numbers; src: TextMouth/Parsers/SlideBookWriter.swift, TextMouth/Parsers/SheetBookWriter.swift, TextMouth/Parsers/SheetModel.swift, TextMouth/Parsers/SlideDeck.swift, TextMouth/Parsers/DelimitedTextReader.swift, TextMouth/Parsers/IWork/IWorkDocumentReader.swift, TextMouth/Parsers/IWork/IWorkBytes.swift -->

Part of [TextMouth's documentation](../../README.md).
Every format TextMouth reads, with how well each is tested, is in [the list of formats](formats-list.md).
These readers are TextMouth's own, so they read the same on the Mac and the iPhone, with no Office or iWork app and no helper process.
The file's bytes say what it is, never its name: a deck saved under a spreadsheet's extension is still read as a deck.

## Slide decks
<!-- id: slide-decks; keys: PowerPoint, .pptx, .ppsx, .odp, .fodp, .ppt, speaker notes, hidden slide; src: TextMouth/Parsers/SlideBookWriter.swift, TextMouth/Parsers/SlideDeckReader.swift, TextMouth/Parsers/SlideDeck.swift, TextMouth/Parsers/PPTXDeckReader.swift, TextMouth/Parsers/ODPDeckReader.swift, TextMouth/Parsers/LegacyPowerPointDeck.swift, TextMouth/Parsers/LegacyPowerPointSlides.swift -->

- Read: PowerPoint presentations, shows, and templates (.pptx, .ppsx, .potx, and the macro-enabled .pptm, .ppsm, .potm), OpenDocument presentations (.odp, .otp, and flat .fodp), and PowerPoint 97-2003 presentations (.ppt, .pps, .pot).
  No macro ever runs.
- Each slide that is shown is a heading of level 1 with its number and title, "Slide 12: Tide Windows", or "Slide 12" when it has no title.
  A title that begins with the slide's number itself, such as "12 - Tide Windows", is read as it stands.
  "Slide" is in the language TextMouth has when it reads the file.
- The numbers are those PowerPoint shows, also in a deck that begins at another number than 1; an OpenDocument deck always counts from 1.
- A hidden slide is not read, and keeps its number.
- Each slide is a page, labelled with its number in the deck, so Go to Page 12 is slide 12 and the page announcements say where in the deck you are.
- A slide's text follows its heading: paragraphs, and bullets and numbers at their levels.
  In a PowerPoint file, a bullet or number that comes from the slide's layout or master counts as the slide's own.
  In an OpenDocument or PowerPoint 97-2003 file, a number is shown as a bullet.
  Any other list has the numbers the deck gives it: Formatted Text shows them, and they are not spoken, as in every other book.
- A table is read a row at a time, each row one paragraph of its cells joined by ", ".
- A picture is read by its description, or else its title; one with neither, or only its file's name, reads "Image, no description.", and pictures side by side share one note (see [Where a description shows](describing-pictures.md#where-a-description-shows)).
  One marked decorative, in a described group, or shown three times or more is silent, except in a flat .fodp file, where an ornament is noted every time; in an old .ppt, a recording's still picture is noted as a picture.
  The "Pictures read" setting applies to it.
  In a PowerPoint file, a chart without a description is read by its own title, whatever the setting, or as "Image, no description." when it has none.
  In an OpenDocument or PowerPoint 97-2003 file, it is noted as a picture.
  The note Office adds to a description it wrote itself ("Description automatically generated") is left out.
- The text of a diagram (SmartArt) is read where the slide holds it.
- With "Read headers and footers" on, in [Settings](settings.md#documents), a slide's date and footer follow its text as one line, the date first, as in "Footer: Friday, Harbour Office".
  A line that repeats is read on the first slide that has it, and again only after another one; the slide's number stays in the heading.
  A slide's comments are not read.
- The speaker's notes follow the slide's text, after the line "Speaker notes:", so Next Heading skips them.
- A deck of more than 10,000 slides is refused, as is a damaged one: a deck read in part is never taken for the whole.
- A PowerPoint deck saved with a password is added locked, as a Word document is.
  An OpenDocument or PowerPoint 97-2003 one is refused (see [Documents protected by a password](import-progress-and-errors.md#documents-protected-by-a-password)).
- A PowerPoint 97-2003 file is read whole, with its pictures, up to 256 MB, and its text counts toward the 64 MB limit.

## Spreadsheets and delimited text
<!-- id: spreadsheets-delimited-text; keys: Excel, .xlsx, .xls, .ods, CSV, TSV, rows, merged cells; src: TextMouth/Parsers/SheetBookWriter.swift, TextMouth/Parsers/SheetModel.swift, TextMouth/Parsers/SheetCellFormatter.swift, TextMouth/Parsers/SpreadsheetReader.swift, TextMouth/Parsers/XLSXReader.swift, TextMouth/Parsers/ODSReader.swift, TextMouth/Parsers/LegacyExcelSheets.swift, TextMouth/Parsers/DelimitedTextReader.swift, TextMouth/Parsers/SheetRows.swift -->

- Read: Excel workbooks and templates (.xlsx, .xltx, and the macro-enabled .xlsm, .xltm), OpenDocument spreadsheets (.ods, .ots, and flat .fods), Excel 97-2003 workbooks (.xls, .xlt), and comma-separated and tab-separated values (.csv, .tsv).
- Each sheet is a heading of level 1, its name; a sheet with no words is left out with its heading, and a .csv or .tsv has no heading.
- Each row is one paragraph, its cells joined by ", ", the header row first as the sheet has it.
- An empty cell between two others keeps its place ("Pens, , 12"); empty cells at a row's end and rows with no words are dropped.
- With "Say column names before cells" on, in [Settings](settings.md#spreadsheets), each cell follows its column's name ("Item: Pens, Count: 12"), and an empty cell says nothing.
  The names are the first row in which two or more cells say something.
  That row, and a title above it, is read as its cells alone.
- A cell's line breaks and runs of spaces are one space.
- Hidden sheets, hidden rows, and hidden columns are not read, and a merged range's words are read once, where its first cell is.
- A number is read as the sheet shows it: a price has its decimals and currency sign, a share its percent sign, and a date or time kept as a number is read as a date or time in full, with its month in words.
  The decimal point, the grouping, and the date's words are those of the interface language.
- A number the sheet gives no format is read with every digit typed, so an account number of 16 digits is read whole, also where Excel shows "4.11111E+15".
  Only a worked-out fraction, such as a third, is cut, to ten digits.
- A formula is read as the value last calculated for it, and is never worked out.
- A true or false cell is read as "true" or "false" in the interface language, whatever language the workbook was saved in.
  An OpenDocument cell whose own number format gives it other words, such as "Yes" and "No", is read with those.
- Delimited text keeps each cell as written: nothing is read as a number or a date.
  The delimiter (comma, semicolon, tab, or pipe) is found in the file, whatever its name, and a first line `sep=;` names it without being read aloud.
- The limits for one workbook: 10,000 rows for a sheet, 1,000 cells for a row, 1,000 sheets, and 32,767 characters for a cell.
  A sheet cut at the row limit ends with the sentence "TextMouth read only the first 10,000 rows of this sheet." read aloud, so the last row read is not taken for the last row there is.
  An Excel 97-2003 sheet is cut at 2,000,000 values, with the same sentence.
- An Excel workbook saved with a password is added locked; an OpenDocument or Excel 97-2003 one is refused.
- A workbook or file that cannot be read is refused with a sentence that says it may be damaged or another kind of file.
- A .csv or .tsv kept beside audio tracks, in a ZIP or a folder, is not taken for a book of its own.

## Pages, Keynote, and Numbers
<!-- id: pages-keynote-numbers; keys: iWork, .pages, .key, .numbers, Apple, slides, tables, footnotes; src: TextMouth/Parsers/IWork/IWorkPackage.swift, TextMouth/Parsers/IWork/IWorkDocumentReader.swift, TextMouth/Parsers/IWork/IWorkContentReader.swift, TextMouth/Parsers/IWork/IWorkBytes.swift, TextMouth/Parsers/RefusedFormatAdvice.swift, research/IWORK-READING-2026-11-28.md -->

- Read: documents of 2013 and later, from their own files, with no Apple app.
- Pages: the body in order, with its Title, Subtitle, and Heading 1 to 6 as headings, each table where it stands, footnotes after the text, and floating text boxes last.
  Pages keeps no page numbers in its file, so a Pages book has no pages.
  Its headers, footers, and comments are read as you choose in [Settings](settings.md#documents), as in a [Word document](what-textmouth-reads.md#headers-footers-and-comments).
- Keynote: a heading and a page for each slide, headed as a slide deck's are ("Slide 3: Tide Windows"), then what is on the slide, then the presenter notes after "Speaker notes:".
  A slide skipped in the show is not read and keeps its number.
- Numbers: a heading for each sheet, a smaller one for each table that shows its name, and a paragraph for each row, its cells joined by ", ", or after their columns' names, as in other spreadsheets.
  Hidden sheets, rows, and columns are left out, a formula is read as its last result, and a checkbox as "true" or "false" in the interface language.
  Numbers, prices, and shares are read as in other spreadsheets, and a duration with its units, as in "1h 30m".
- A picture in any of the three is read as its description, or as "Image, no description." when it has none, and the [Pictures read setting](describing-pictures.md#the-pictures-read-setting) applies to it; charts without a description stay silent.
- A table is cut at 100,000 rows or 1,000 columns, and a table cut at the row limit ends with a sentence that says so.
- A document is titled by its file's name, since these files name no title or author.
- TextMouth refuses a document if it or the archive inside it holds more than 200,000 files.
  Folders do not count.
- A password-protected document is refused as a protected one.
- A Pages '09 file is read from the PDF of its pages that it carries; Keynote '09 and Numbers '09 files, a package kept as a folder, and a damaged file are refused with the advice to export from the app (see [Import progress and errors](import-progress-and-errors.md)).
