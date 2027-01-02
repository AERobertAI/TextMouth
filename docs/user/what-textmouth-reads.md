# What TextMouth reads: EPUB, FictionBook, and word-processor documents
<!-- id: reads-documents; keys: supported formats, file types, own readers, import; src: TextMouth/Models/Book.swift, TextMouth/Parsers/BookParser.swift, TextMouth/Parsers/OwnDocumentReaders.swift -->

Part of [TextMouth's documentation](../../README.md).
Every format TextMouth reads, with how well each is tested, is in [the list of formats](formats-list.md).

## EPUB files
<!-- id: epub-files; keys: ZIP member, letter case, XML entity, external entity, title author headings; src: TextMouth/Parsers/EPUBParser.swift, TextMouth/Parsers/ArchiveEntryReader.swift, TextMouth/Parsers/XMLInputGuard.swift -->

- If an EPUB gives a text alternative for a picture or another chapter TextMouth can't read, you hear the text in the chapter's place.
  A text that several pictures share is read once.
  An EPUB already in your library gains it at the next launch, with your places on the same words.
  A text you changed by hand stays until you use [Redo Text Extraction…](settings-storage.md#redo-text-extraction), which saves yours in Kept Copies.
- A member the book names in another letter case than its ZIP spells it, as a badly made book may, is found all the same: the exact spelling is looked for first.
- An EPUB never brings in the text of a file on your Mac: an XML entity that names a file, which a crafted book could use to put one into its title, author, or headings, reads as nothing, and the book still reads.

## Pronunciation notes and fallback text in EPUB and HTML
<!-- id: pronunciation-notes-fallback-text; keys: ruby, rt, rp, rtc, noscript, template, video, audio; src: TextMouth/Parsers/PublicationSemantics.swift, TextMouth/Parsers/HTMLReadingText.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Parsers/EPUBParser+Navigation.swift, TextMouth/Parsers/EPUBMediaOverlayText.swift, TextMouth/Views/Reader/FormattedTextScript.swift -->

A pronunciation printed above a word is called ruby.
TextMouth reads the word once and leaves out the pronunciation and its parentheses.
On the book's own page in Formatted Text, the pronunciation stays on the page but is hidden from VoiceOver.

Speech and search also skip templates and the messages a web page offers when a browser can't run scripts or play a recording.
A heading or link inside one of those messages won't turn up in an EPUB's contents.

An EPUB, web page, Kindle or DAISY book added before 0.6.22 that still has these words is read again by itself when TextMouth next starts.
Your reading position, bookmarks and skipped sections stay at the same words.
A text you changed stays as it is, and so does one that would lose more than these words.
For such a book use [Redo Text Extraction…](settings-storage.md#redo-text-extraction), which saves any text you edited in Kept Copies before replacing it.

## EPUB books with a recorded narration
<!-- id: narrated-epub; keys: Media Overlays, read-along, publisher's narration, SMIL, transcript, Replace Existing, FMT46; src: TextMouth/Parsers/EPUBMediaOverlays.swift, TextMouth/Parsers/EPUBMediaOverlayText.swift, TextMouth/Services/FileImportService+MediaOverlays.swift, TextMouth/Services/NarrationTranscript.swift -->

- An EPUB with its publisher's recorded narration (Media Overlays, as in a read-along book) imports as an audiobook, on the Mac and the iPhone.
  It has the book's own headings, and the book's text follows the recording as a transcript does, without speech recognition.
  If a chapter's text is missing, TextMouth can follow the recording in the replacement text when the same passages are marked.
- Book Settings can have your own voice read it instead of the narrator (see [Narrator or Text](reads-transcripts-and-feeds.md#narrator-or-text)).
- A pause of up to 5 seconds between two phrases is heard, and a longer one is skipped, since it may be a part of the recording that the book leaves out on purpose.
- A narration that plays its recording out of order is played in the book's order.
- A recording that reads less than half of the book, and leaves out more than 5,000 letters, isn't used, and the book imports as text.
  An alert says "“Harbour Pilots” was imported as text, because its recorded narration reads less than half of it."
- A recording that is missing, or can't be used, leaves the book as text too.
  The alert says "“Harbour Pilots” was imported as text, because its recorded narration couldn't be used." and, when there is more to say, why.
- When the recording is used and leaves out much of the text, the alert says "“Harbour Pilots” was imported as an audiobook of its recorded narration, which leaves out some of the text."
  Your own voice reads that text in its place (see [What the narrator left out](reads-transcripts-and-feeds.md#what-the-narrator-left-out)).
- The audiobook has no pictures and no page numbers.
  They stay in the EPUB file, which is [always kept](adding-books.md#the-original-file-after-an-import).
- A narrated book already in your library as text stays text until you import it again and choose Replace Existing.
  Your place and your bookmarks then [move into the recording](duplicate-books.md#places-moved-from-a-text-into-its-recording).
- Reload from Web never turns a text book into an audiobook, or the reverse.

## FictionBook files
<!-- id: fictionbook-files; keys: .fb2, .fb2.zip, FictionBook, series, notes, verse, blurb, windows-1251; src: TextMouth/Parsers/FictionBookParser.swift, TextMouth/Parsers/FictionBookContentReader.swift, TextMouth/Parsers/MOBIParser.swift, TextMouth/Services/FileImportService.swift -->

- TextMouth reads a FictionBook (.fb2 or .xml) on the Mac and iPhone.
  You can also open a zipped FictionBook (.fb2.zip or .fbz) directly.
- Its title, author, and first series (with its number) come from the book's own description and appear in Book Settings.
- A titled section is a chapter, and the titles in it are headings one level lower.
  A book with no titled section gets a chapter for each section.
- Epigraphs and citations are quotations, verse keeps its lines, and a table is a table.
- Notes are a chapter of their own at the end, under the title the file gives them, or else its own name for them, often the bare word "notes".
  The marks that point to a note, and the number it stands under, aren't read.
- A picture is read as its description, or its title if it has none; one with neither, or only its file's name, reads "Image, no description."
  See [Where a description shows](describing-pictures.md#where-a-description-shows).
  Choose [Describe Pictures…](describing-pictures.md) to have TextMouth describe pictures stored in the book.
  If you added the book before 0.6.13, use Redo Text Extraction to hear where pictures lack a description.
  The cover and the book's blurb aren't read.
- A book whose letters are valid UTF-8 is read as UTF-8, whatever encoding its first line names.
- It has no page numbers.
- A wrong or missing closing tag is put right when it is clear what it was meant to end, and no word is lost.
  When it isn't, the book is [refused](import-errors-formats.md#xml-parts-textmouth-cant-safely-read), with what is wrong.
  If a part lacks its end, TextMouth uses the next group of chapters to tell where the next part starts.
  For a book already in your library with later parts one level too deep, use Redo Text Extraction.
- FictionBook 3 isn't read.

## Word documents and Word templates
<!-- id: word-documents-word-templates; keys: .docx, .dotx, .docm, .dotm, macro, vbaProject.bin, Office Open XML; src: TextMouth/Parsers/DOCXParser.swift, TextMouth/Models/Book.swift -->

- This covers Word documents (.docx) and Word templates and macro documents (.dotx, .docm, .dotm), which are read the same way and listed as Word documents.
- No part of a macro project is read, and no macro ever runs.
- The main text and the notes are found by the document's own links, also where a program gave those parts other names than Word does.
- A line ended with Shift-Return stays a line of its own.
- A Word [equation](#equations) stays in its sentence or on a line of its own, with any number beside it.

## Soft hyphens
<!-- id: reading-soft-hyphens; keys: soft hyphen, word break, discretionary hyphen, B382; src: TextMouth/ViewModels/ChapterSpeechCache.swift, TextMouthProductionTests/SoftHyphenEffectTests.swift -->

A soft hyphen tells a printer where a word can break at the end of a line.
Even if the book puts one between "time" and "table", the voice reads "timetable" as one word.
This works in every format on the Mac and iPhone, including books already in your library.
Your place and bookmarks stay where they were.

## Equations
<!-- id: reads-equations; keys: fractions, powers, indices, square root, MathML, Office Math, OMML, LibreOffice Math; src: TextMouth/Parsers/Equation.swift, TextMouth/Parsers/EquationReader.swift, TextMouth/Parsers/EquationSource.swift, TextMouth/Models/PageReaderVersions.swift, TextMouth/Parsers/EquationSpeech.swift -->

When TextMouth reads aloud or exports spoken audio, an English voice says "a minus three" for `a − 3`.
TextMouth uses the voice's language and leaves the signs as written if it isn't one of TextMouth's [25 languages](settings.md) or you've edited the equation.
In Plain Text and in text and braille exports, the equation keeps its signs on one line.
Only an export in Unified English Braille [has mathematical braille](exporting-braille.md#brf-and-pef) instead.

For example, a half is `1/2`, the square root of x plus one is `√(x + 1)` and the cube root of x is `√[3](x)`.
The parentheses in `(a + b)/(c + d)` tell you which terms go together.
A product above the line and a derivative need none, as in `2πr/T` and `dy/dx`.
Digits in a power or an index are small, as in "x²" and "H₂O".
Other powers and indices follow `^` or `_`, as in `x^n`, `x^(n + 1)` and `x_i`.
In a matrix a comma ends a cell and a semicolon a row, as in `(1, 0; 0, 1)`.
The lines of a calculation also have a semicolon between them.
Where a brace has a label, the label follows its terms after a colon, as in `(1 + 1 + 1: three times)`.
The written words in a sum such as `∑ from i = 1 to n` take the language of the interface when TextMouth reads the file.

If TextMouth can't make out a MathML equation, it uses the author's alternative text when there is one.
An equation saved only as a picture follows the Pictures read setting.
[Formatted Text](reader-windows.md#what-the-formatted-text-shows-of-the-books-structure) shows it as in print, and with VoiceOver you can explore its parts, such as a fraction's numerator and denominator.
On the Mac, the line on a braille display then shows only the equation's letters.
Press VO-Shift-Down Arrow on the equation to go into it, and the display shows all of it, with the braille signs for its fractions, roots and powers.
You can [keep the parts of an equation in an EPUB or HTML file](exporting-books.md#where-the-text-comes-from).

For a book already in your library, TextMouth checks for equations when it updates the book's text.
It keeps your place and bookmarks with their words and leaves text you edited alone.

## Rich text, Word 6 to Word 2003, OpenDocument text, and Word 2003 XML
<!-- id: rich-text-word-6-word; keys: RTF, RTFD, .doc, .odt, WordML, TXT.rtf, re-read, launch; src: TextMouth/Parsers/OwnDocumentReaders.swift, TextMouth/Parsers/RTFDocumentReader.swift, TextMouth/Parsers/RTFInterpreter.swift, TextMouth/Parsers/WordDocumentReader.swift, TextMouth/Parsers/ODTDocumentReader.swift, TextMouth/Parsers/WordMLDocumentReader.swift, TextMouth/Models/PageReaderVersions.swift -->

- Rich text (.rtf), rich text with attachments (.rtfd), Word 6 to Word 2003 documents and templates (.doc, .dot), OpenDocument text, its templates, and flat files (.odt, .ott, .fodt), and Word 2003 XML (.xml, see [XML files](reads-daisy-and-braille.md)), which TextMouth reads with code of its own.
  TextMouth reads them the same on the Mac as on iOS.
- Word 6 and Word 95 documents are described below.
- A Word 97-2003 document or an OpenDocument text with a password is added locked and asks for it, as a .docx does ([Documents protected by a password](import-progress-and-errors.md#documents-protected-by-a-password), which also says which kinds are refused).
- Each becomes a text book like any other, so it reopens, searches, and keeps its place, bookmarks, and skipped headings.
- An .rtfd is a package that the Finder shows as one file, and it imports as one book: TextMouth reads the text file in it, TXT.rtf, and what is attached to it, each at its place (since 0.6.14):
  - A picture is read as a picture in a Word document is; rich text keeps no description of it, so it reads "Image, no description.", and the Pictures read setting applies.
  - Any other file is named and not read, as in "Attached file: report.pdf.".
    To hear such a file, add it to the library by itself.
  - Before 0.6.14, attachments were left out.
    At the first launch of 0.6.14 every rich text with attachments book is read again once; your place follows its words, and text you changed with Edit Text is kept.
- No helper process runs.
- A rich text or Word 97-2003 book already in your library was read again once, at the first launch of version 0.3.1, so that it gained its headings and pages.
- Every rich text, rich text with attachments, Word 97-2003, Word, OpenDocument text, and Word 2003 XML book is read again once more, at the first launch of version 0.4.0, for what the readers now find.
  See What every document reader reads, below, [Pages](reads-pages-and-limits.md), and [A book's package](book-packages.md).
  Your place follows its words, and text you changed with Edit Text is kept as it is.
- At the first launch of version 0.4.1 every .doc book is read again once more, for Word 6 and Word 95 documents and for symbols, and every .docx and .wordml book once more, for hidden text, in the same way.
- At the first launch of version 0.4.2 every .docx and .wordml book is read again once more, for the symbols they now read (see Other limits of each, below), in the same way.

### How headings are found
<!-- id: how-headings-are-found; keys: heading style, outline level, outlineLvl, Title, Subtitle, based on; src: TextMouth/Parsers/RTFStyleSheet.swift, TextMouth/Parsers/WordDocumentStyles.swift, TextMouth/Parsers/ODTStyles.swift, TextMouth/Parsers/WordMLStyles.swift, TextMouth/Parsers/DOCXParser+Styles.swift -->

- Headings are the document's own:
  - In rich text, a paragraph in a style named "heading 1" to "heading 9" (in any capitals), "Title" (level 1), or "Subtitle" (level 2), or with an outline level of 1 to 9, is a heading.
  - In a Word 97-2003 document, a heading is a paragraph in the built-in styles Heading 1 to Heading 9, Title, or Subtitle, or with an outline level of 1 to 9.
  - In OpenDocument text, a heading is one the document marks as one with its outline level, a paragraph whose style gives an outline level, or a paragraph in the style Title (level 1), Subtitle (level 2), or Heading, which Writer's headings and titles are based on.
  - In Word 2003 XML, a heading is a paragraph in a style named "heading 1" to "heading 9", "Title" (level 1), or "Subtitle" (level 2), or with an outline level.
- In all four, a style that says nothing takes what the style it is based on says, and an outline level, in the paragraph or in its style, wins over a style's name.
- An outline level that says body text makes the paragraph none, even in a style based on a heading.
- Levels deeper than 6 are level 6.
- A heading carries no emphasis, since its style makes the whole line bold.
- The document's own headings are all you hear as headings.
  A heading that a document gives only by direct formatting, such as a bold line of large letters in the normal style, is a heading only in a document that names none.

### Headings guessed from font size and bold
<!-- id: headings-guessed-from-font-size; keys: font size, bold, heading guess, body size, RTFSizeHeadings; src: TextMouth/Parsers/RTFSizeHeadings.swift, TextMouth/Parsers/WordDocumentHeadingGuess.swift, TextMouth/Parsers/OfficeBlockWriter.swift -->

- A document that names no heading by a style or an outline level has its headings guessed from font sizes and bold, in all four of these formats.
- The body size is the commonest size, counted by characters.
- A paragraph of 1 to 120 characters, not a single letter, that is larger than the body is a heading, and so is one that is bold throughout at the body's size, unless more than half of the body is bold.
- A heading's level comes from its size's rank, the largest size being level 1, in at most six levels, and a heading found from bold follows the larger sizes.
- Text in a table or a list is never a heading.
- A document that names even one heading keeps exactly the headings it names.

### Emphasis, lists, tables, pictures, and fields
<!-- id: emphasis-lists-tables-pictures-fields; keys: bold, italic, bullet, numbering, field result, HYPERLINK, TOC; src: TextMouth/Parsers/RTFBlockBuilder.swift, TextMouth/Parsers/RTFListTable.swift, TextMouth/Parsers/WordDocumentLists.swift, TextMouth/Parsers/WordDocumentHTMLWriter.swift, TextMouth/Parsers/WordDocumentPictures.swift, TextMouth/Parsers/PictureMarkdown.swift -->

- Bold and italic text keeps its emphasis, as in the other text formats, and the marks that show it are never spoken.
- A list is a list, and the number or bullet it shows is not read as one of its words.
- In rich text, a paragraph in a list, or one that begins with a bullet and a tab, is an item, numbered or bulleted as the list says.
- In rich text and OpenDocument text, as in a Word document, an item keeps its own number, which formatted text and exports show.
  A list goes on with its numbers after other text where the document does.
- In a Word 97-2003 document, a paragraph that begins with a bullet character and a space is a bulleted item (a dash or an asterisk counts only before a tab).
  A paragraph that Word numbers or bullets through its own list definitions is a real list item too, numbered or bulleted as the list says, with its number in the book's stored text, so an export shows it.
- As in every format, the number is not read aloud, and a numbered heading reads its words alone.
- A table is a table, read a row at a time (see [Tables](reads-pages-and-limits.md)).
  In rich text and OpenDocument text, as in a Word document, a nested table's rows are read between the words of the row around it.
  In Word 97-2003 and Word 2003 XML documents, its words stay in the cell around it.
- In rich text, OpenDocument text, or a Word document, the cells after one that is several columns wide stand under their own headings.
- In rich text and OpenDocument text, as in a Word document, a link to a web or mail address is a link in formatted text and exports.
  Only its words are read aloud.
- A line drawn between two parts of a rich text, OpenDocument text, or Word document is in its exports, and is neither read nor shown.
- A picture, chart, or shape is read as its description, or its title if it has no description (see What every document reader reads, below).
  An embedded object in rich text or a Word 97-2003 document is silent.
- A field is read for its result, as Word shows it, and never for its instruction: the result of a table of contents or a link is read, and its code (TOC, HYPERLINK, PAGE, MERGEFORMAT) is not.

### What every document reader reads
<!-- id: what-every-document-reader-reads; keys: hidden text, vanish, tracked changes, footnotes, text box, comments; src: TextMouth/Parsers/DOCXParser+Converter.swift, TextMouth/Parsers/DOCXParser+Styles.swift, TextMouth/Parsers/WordDocumentNotes.swift, TextMouth/Parsers/ODTContentReader.swift, TextMouth/Parsers/WordMLReader.swift -->

Rich text, Word 97-2003, Word, OpenDocument text, and Word 2003 XML documents follow one policy: TextMouth reads what a person reading the document sees in its ordinary view, in reading order.

- Hidden text is not read.
- Text that is hidden only on the web is read, since it shows in print and in the normal view.
- A hidden paragraph mark alone joins nothing: the paragraphs stay separate, so a heading run into its paragraph stays a heading.
- In a Word document (.docx), whether text is hidden follows Word's rule for a property that styles toggle, from Microsoft's and ECMA's documents and not from trying Word.
  The run's own setting decides alone.
  Otherwise the document defaults, a table style, a paragraph style, and a character style are settled together, a table style and a paragraph style resetting the state to what they say and a character style toggling it, so a hiding character style inside a hiding paragraph style shows its text.
- A table style's conditional formatting (its first row, say) is not applied.
- A row marked hidden hides nothing of its own, in a .docx or in Word 2003 XML: Word shows a row that has any visible part, so the words in it are read unless their own formatting hides them.
- A paragraph whose every word is hidden is no paragraph and no heading, and a page break inside hidden text begins no page.
- A tracked deletion is not read, and a tracked insertion is.
  Text a tracked change moved is read once, in its new place.
- Footnotes and endnotes follow the main text, in the order the file keeps them, with no invented heading and without their reference marks, a custom mark included.
- In a Word 97-2003 document the symbol an author typed in place of a number is read, since the file does not say how long it is.
- A note is read only if a person would see its reference: a note whose reference is hidden or deleted is left out.
- You can choose whether to hear [headers, footers, and comments](#headers-footers-and-comments).
- A text box, or a shape that holds text, is read.
- Word, Word 2003 XML, OpenDocument text, and rich text read a box right after the paragraph that holds its anchor, so a sentence stays whole around it.
- A Word 97-2003 document keeps its text boxes in a story of their own, and they are read after the notes.
- A Word text box that the file writes twice, once for newer programs and once for older, is read once.
- A field's instruction, such as TOC, HYPERLINK, PAGE, or MERGEFORMAT, is never read, and a field's result is.
- In Word (.docx, Word 97-2003, and Word 2003 XML) and rich text documents, a picture is read as its description, as in an EPUB book or a web page, and the Pictures read setting applies to it.
  One in the line of text is read where it stands, and a floating one right after its paragraph.
  A picture with no description, or only its file's name, reads "Image, no description."; pictures side by side share one note, and a Word page holding only such a picture still counts as a page.
  One marked decorative or hidden, a shape whose own words are read, or a file shown three times or more is silent (see [Where a description shows](describing-pictures.md#where-a-description-shows)).
  TextMouth skips Word's labels "Title:" and "Description:" and the note Office adds after an automatic description in English and other recognized languages.
  In OpenDocument text, TextMouth reads a formula as an [equation](#equations) when the document holds its MathML.
  Otherwise it follows the picture rules, as a chart does, with the title standing in for a missing description.
  In a flat .fodt file, an ornament is noted every time.
- The marks that show bold, italic, and strikethrough are never spoken.

### Headers, footers, and comments
<!-- id: headers-footers-comments; keys: Read headers and footers, Read comments, page header, running head, date, annotation, reviewer, print header; src: TextMouth/Parsers/IWork/IWorkDocumentReader.swift, TextMouth/Parsers/PDFTextParser.swift, TextMouth/Parsers/MarginReading.swift, TextMouth/Parsers/MarginLines.swift, TextMouth/Parsers/BookFormat.swift, TextMouth/Parsers/DOCXParser+Margins.swift, TextMouth/Parsers/WordDocumentMargins.swift, TextMouth/Parsers/WordMLReader.swift, TextMouth/Parsers/ODTMasterPages.swift, TextMouth/Parsers/RTFMargins.swift, TextMouth/Parsers/IWork/IWorkMargins.swift, TextMouthModuleTests/OfficeMarginTests.swift -->

Under Documents in [Settings](settings.md#documents), "Read headers and footers" and "Read comments" start off.
Both work in Word (.docx), Word 97-2003, Word 2003 XML, OpenDocument text, rich text with or without attachments, and Pages documents from 2013 on.

- Turn on "Read headers and footers" to hear each one where it begins or changes.
  You might hear "Header: Harbour Report, page 3" and "Footer: Draft for the board" before the words of a chapter.
  TextMouth says "Header" and "Footer" in the language it used when it read the file.
- A header repeated on every page is read once.
  If the first page, left pages, and right pages have different headers, you hear all three where the section begins.
  A chapter name that Word copies from a heading onto each page is left out.
- A date is read as the file saved it.
  A page number is the page where you hear the header or footer, or the number saved in the file if the book has no pages.
  A number by itself reads as "Page 3" where the section begins, unless another line already names the page.
  TextMouth leaves out numbers it can't tell.
- Turn on "Read comments" to hear them after the text and notes, in document order.
  Each begins with "Comment by Oda Brandt:" or just "Comment:" if the file gives no name.
  A comment attached to hidden or deleted text is left out when the file identifies it.
- You can also hear print headers and footers in [Excel and OpenDocument spreadsheets](reads-slides-and-sheets.md#spreadsheets-and-delimited-text) and the dates, headers, and footers saved in [PowerPoint and OpenDocument presentations](reads-slides-and-sheets.md#slide-decks).
  Slide numbers have their own switch, "Read slide numbers", on by default.
  The comments switch doesn't apply to slides or sheets.

In [PDFs](reads-text-files.md#pdf-files), including the previews in Pages ’09 files, TextMouth can leave out a running head or page number that repeats at the same edge on at least three pages.
You may still hear one that looks like part of the text, or one read by text recognition.
The switches leave Word 6 and Word 95 documents alone.
The running heads of a braille book are [left out](reads-daisy-and-braille.md) whatever the setting.

### Other limits of each
<!-- id: other-limits-each; keys: symbol font, w:sym, Wingdings, Symbol encoding, fontTable, .fodt, .sxw; src: TextMouth/Parsers/WordSymbolFontEncodings.swift, TextMouth/Parsers/AdobeSymbolEncoding.swift, TextMouth/Parsers/WordDocumentFonts.swift, TextMouth/Parsers/DOCXParser+Converter.swift, TextMouth/Parsers/ODTDocumentReader.swift -->

- In rich text, the title and author come from the document's own information group.
- In Word 97-2003, a document whose main text holds no words at all, such as one whose text is all in a text box or a header, is read from every part of it after the main text, in the order the file keeps them, so it is not an empty book.
  Its title and author come from the document's summary information.
  Word's fast-saved formatting, which a document that was saved quickly keeps in its pieces, is read.
- Symbols, in Word 6, Word 95, and Word 97-2003 documents, are read by their font, since the file stores a symbol as an opening parenthesis with the font and the code of the character it shows:
  - In the font Symbol (and MT Symbol and SymbolPS) the code is the Adobe Symbol encoding, so Greek letters, mathematical signs, and bullets read as themselves.
  - In WordPerfect's WP TypographicSymbols the codes read as the curly quotation marks, bullet, section sign, inverted question mark, and em dash.
  - In WP MathA they read as the degree sign, bullet, and micro sign, and in WP Greek Courier and Century as the micro sign.
  - Real documents settled these codes one by one.
  - In a picture font (Wingdings, Webdings, Zapf Dingbats, Monotype Sorts, any other WordPerfect font, or any font of the symbol character set), or for a code no table settles, a symbol reads as a space, so the words on either side do not run together.
  - In an ordinary text font, a symbol reads as the character of its code page.
- Text typed in a symbol font, which Word 97 stores as a private-use character, is read the same way.
  In an ordinary text font it is read through the Symbol table as textutil read it, so a letter that stands for mu or pi reads as one, and a checkbox set in Arial reads as a Greek theta.
- A bullet made by a symbol, at a paragraph's start, makes the paragraph a list item, and a paragraph of only a picture symbol, such as a checkbox, is not written.
- Symbols in Word documents (.docx) and Word 2003 XML are read from version 0.4.2, by the same rules:
  - A symbol is a w:sym element, which names a font and a character code.
    It reads as the character that font shows for the code.
  - The font of a run is the run's own, else its character style's, else its paragraph style's, else its table style's, else the document defaults'.
    Each style is followed through the style it is based on.
  - A .docx also reads word/fontTable.xml, which says which fonts hold pictures.
    If that part is missing or damaged, only that knowledge is lost and the book is still read.
  - Text typed in a symbol font, stored as a private-use character, is read through the font in the same way.
    When no font is named anywhere, such characters stay as they are.
  - A symbol in a hidden run, or in a deleted or moved-from run, is not read.
    A symbol in a footnote is read, except in a note's custom mark.
  - A code that is not four hexadecimal digits, or that no table settles, reads as a space.
  - Not read: a font a theme names alone, and the complex-script and East Asian fonts of a run.
  - A font that only the conditional formatting of a table style names (a header row's, say) is not read.
- A flat .fodt file holds in one XML file what an .odt keeps in several, and is read the same way.
  Its first bytes tell it from an .odt, not its name, and damage anywhere in it makes it unreadable.
- OpenOffice 1.x .sxw files are not read.
- In OpenDocument text, the title and author come from the document's own information, so an .odt's author is read.
- In an .odt, a damaged styles or information part loses only itself, and the body is read.
  Only the content part, or the ZIP, makes the document unreadable.

### Code pages of rich text
<!-- id: code-pages-rich-text; keys: ansicpg, Mac Roman, code page 437, code page 850, Shift-JIS, double-byte; src: TextMouth/Parsers/RTFEncodings.swift, TextMouth/Parsers/RTFInterpreter.swift, TextMouth/Parsers/RTFDocumentReader.swift -->

- Rich text is read in the code page the file names: Windows-1252 for \ansi, Mac Roman for \mac, code page 437 for \pc and 850 for \pca, any other that \ansicpg gives, and the code page of a font's character set for the text set in that font.
- A character that takes two bytes, as in Shift-JIS (Japanese), GBK (Simplified Chinese), Big5 (Traditional Chinese), and Korean, is read whole, and Unicode characters written \u are read as themselves.
- A byte that is not valid in its code page is read as Windows-1252, so no word is lost.
- A file that begins {\rtf with no version number is read.

### The content decides, not the extension
<!-- id: content-decides-not-extension; keys: sniffing, wrong extension, Save as RTF, .doc is HTML, XMLDocumentSniffer; src: TextMouth/Parsers/DocumentSourceCheck.swift, TextMouth/Parsers/XMLDocumentSniffer.swift, TextMouth/Parsers/OwnDocumentReaders.swift -->

- A file whose content is rich text is read as rich text whatever its name, so a .doc that Word saved with "Save as RTF" is read as rich text.
- A .doc that is really a web page is read as what it is, by TextMouth's own HTML reader.
- A .doc that is really Word 2003 XML is read as that, by TextMouth's own Word 2003 XML reader.
- A file named .rtf or .doc that is none of these is refused (see [Import progress and errors](import-progress-and-errors.md)).

## Word 6 and Word 95 documents
<!-- id: word-6-word-95-documents; keys: .doc, .dot, WinWord 6, compound file, own reader, older than Word 6, two Word versions; src: TextMouth/Parsers/WordDocumentReader.swift, TextMouth/Parsers/WordDocumentStructure.swift, TextMouth/Parsers/CompoundFile.swift, TextMouth/Parsers/WordDocumentLegacyText.swift -->

- TextMouth reads Word 6 and Word 95 documents (.doc and .dot) with code of its own since version 0.4.1, the same on the Mac as on iOS, as it reads a Word 97-2003 one.
- The format has no published description, so the layout was worked out from real files.
- A compound Word file that gives a version number earlier than Word 6 is refused as unreadable (see [Import progress and errors](import-progress-and-errors.md)).
- A file that identifies itself as Word 6 in one place and Word 97 or later in another is read by the Word 97-2003 layout, or by the older one when that does not fit.
- TextMouth tells a Word 6 or Word 95 document from a Word 97-2003 one by the file's own bytes, not its name.
- Each becomes a text book like any other, so it reopens, searches, and keeps its place, bookmarks, and skipped headings.
- No helper process runs.

### Word 6 and Word 95 headings
<!-- id: word-6-word-95-headings; keys: heading styles, outline levels, font size guess; src: TextMouth/Parsers/WordDocumentStyles.swift, TextMouth/Parsers/WordDocumentHeadingGuess.swift -->

- Headings are the document's own heading styles (Heading 1 to 9, Title, Subtitle, and outline levels), and a document that names even one keeps exactly the headings it names.
- A document that names none gets its headings guessed from font sizes and bold, as in the other Word formats.
- Text in a table or a list is never a heading, not even one that is larger or bold.

### Word 6 and Word 95 text and code pages
<!-- id: word-6-word-95-text; keys: code page, Cyrillic, Greek, Central European, double-byte, Far East, Symbol font; src: TextMouth/Parsers/WordDocumentLegacyCodePages.swift, TextMouth/Parsers/WordDocumentLegacyText.swift -->

- The text is read in the code page of each run, in this order:
  - The run's own mark (Macintosh text in a Windows document, and the reverse).
  - The character set of the run's font (a Cyrillic, Greek, or Central European font).
  - The document's default, which is the foreign code page whose fonts hold over half the accented characters, else the language's.
- Far East documents are read as double-byte text, a document at a time.
- Text in the Symbol font is read as Greek letters and mathematical signs.

### Word 6 and Word 95 emphasis, notes, tables, and lists
<!-- id: word-6-word-95-emphasis; keys: bold, italic, hidden text, tracked deletion, footnote, list numbering; src: TextMouth/Parsers/WordDocumentNotes.swift, TextMouth/Parsers/WordDocumentLegacyNumbering.swift, TextMouth/Parsers/WordDocumentLists.swift, TextMouth/Parsers/WordDocumentLegacySprm.swift -->

- Bold and italic keep their emphasis and the marks that show it are never spoken.
- Hidden text and tracked deletions are not read, and a note is read only if its reference is shown.
- Footnotes, endnotes, and text boxes follow the main text.
- A table is a table.
- A paragraph that Word numbers or bullets, by itself or by its style, is a real list item, with its number silent.
  A numbered heading stays a heading, and its number is silent too.
- A field's result is read and its instruction never.

### What Word 6 and Word 95 reading leaves out
<!-- id: what-word-6-word-95; keys: headers, footers, comments, pictures, Wingdings, custom note mark; src: TextMouth/Parsers/WordDocumentLegacyText.swift, TextMouth/Parsers/WordDocumentNotes.swift, TextMouth/Parsers/WordDocumentFonts.swift -->

- Headers, footers, comments, and pictures are not read, whatever the [settings for them](#headers-footers-and-comments) say.
- Text typed in Wingdings reads as the letters of its bytes.
- A custom note mark (an asterisk, say) is read as typed.

### Word documents from before Word 6
<!-- id: word-1-word-2-documents; keys: WinWord 1, WinWord 2, Word for DOS, Word 5 for the Mac, refused, LibreOffice; src: TextMouth/Parsers/WordDocumentReader.swift, TextMouth/Parsers/DocumentReadFailure.swift -->

- TextMouth can't read a document of Word for DOS, Word 1 or 2 for Windows, or Word 4 or 5 for the Mac.
  It says so, and that another program can save it as a .docx file, which TextMouth reads (see [Import progress and errors](import-progress-and-errors.md#documents-textmouths-own-readers-cant-read)).

### Word 6 and Word 95 file type
<!-- id: word-6-word-95-file; keys: file type, bytes, not the name, Word 97-2003; src: TextMouth/Parsers/WordDocumentStructure.swift, TextMouth/Parsers/DocumentSourceCheck.swift -->

- The content decides, not the extension, as for a Word 97-2003 document.
