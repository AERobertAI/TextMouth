# What TextMouth reads: text, HTML, PDF, and web archive files
<!-- id: reads-text-files; keys: HTML, Markdown, TXT, PDF, Safari, SSML, encoding; src: TextMouth/Parsers/PlainTextParser.swift, TextMouth/Parsers/HTMLParser.swift, TextMouth/Parsers/MarkdownParser.swift, TextMouth/Parsers/PDFTextParser.swift -->

Part of [TextMouth's documentation](../../README.md).
Every format TextMouth reads, with how well each is tested, is in [the list of formats](formats-list.md).

## PDF files
<!-- id: pdf-files; keys: scanned image, OCR, Vision, text recognition, image-only page; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/ReaderViewModel+EditedText.swift, TextMouth/Parsers/PDFTextParser.swift, TextMouth/Parsers/PDFTextRecognizer.swift, TextMouth/Parsers/PDFRecognitionPlan.swift, TextMouth/Parsers/PDFPageImageScanner.swift, TextMouth/Parsers/VisionTextRecognition.swift -->

- TextMouth uses the PDF's outline and the size and position of the print to find headings.
  A heading such as “2.1 Fares” can keep its printed number even when the outline calls it “Fares”.
  The reader keeps the numbers of steps and the words inside angle brackets, such as `<return>`.
- On some pages, lines from different columns can run together.
  A footnote can interrupt a sentence that runs from one column to the next, and a page number can sound like part of a table.
  On a line that mixes right-to-left and left-to-right text, words can come in the wrong order.
- When an update checks the order of the print in a PDF already in your library, it leaves edits and text from recognition alone.
  It also checks [your saved places](reader-book-end.md#places-follow-their-words).
  If the text changes while you listen, speech stops and starts again at your place.
- A page that holds only a scanned image is read with the Mac's or iPhone's own text recognition, as [a picture of a page](#pictures-of-pages-and-comic-book-archives) is.
  So is a picture on a page with text of its own, unless that text already lies over it.
- When you open a scanned PDF that an earlier version of TextMouth read, TextMouth asks "Read This Book's Pages Again?"
  It may find more text.
  Read Again reads the pages in the background, which can take several minutes, and you can press Play at once.
  Your place and bookmarks stay with their words.
  Closing the book stops the reading and leaves the text as it was, and TextMouth asks again when you next open it.
  Leave As It Is, or Escape on the Mac, changes nothing, and TextMouth doesn't ask about that book again until it reads scans better still.
  - TextMouth checks up to 24 pages and counts the PDF as scanned when at least half of their letters came from text recognition.
  - TextMouth doesn't ask about a book that already plays, or one in the cloud, but when you open it later.
    It never asks about one with a password, or one whose text you edited.
  - The question can come even for a book that 0.6.13 read with the same text recognition.
- When some pages come back with clearly fewer words than before, TextMouth asks which text the book is to have, as [Redo Text Extraction](settings-storage.md#redo-text-extraction) does.
  If the book is playing, the question waits until you next open it.
  On the Mac, if the question opens behind another window, VoiceOver tells you which book to return to.
  A book with a page that can't be read keeps the text it had.

## When text recognition stops working
<!-- id: text-recognition-stops; keys: disk nearly full, Text recognition has stopped working, quit and open again, scanned pages left unread; src: TextMouth/Parsers/PDFTextRecognizer.swift, TextMouth/Parsers/VisionTextRecognition.swift -->

- When there is little free space, macOS can take away a running program's text recognition, and then no page reads until TextMouth is started again.
- TextMouth tries two more pages, then stops reading there and says that text recognition has stopped working, and to quit TextMouth and open it again.
  On the iPhone it says to close TextMouth in the App Switcher and open it again, since going to the Home Screen does not end it.
  When there is little free space, it adds that this can be why.
- A scanned PDF or comic you are adding is added with the pages read before that, and TextMouth reads the others the next time it starts.
  Until then its reader says "Some pages of this book haven't been read yet, because text recognition stopped working.", once as the book opens and on the screen.
  If recognition works again but still misses a page on the next try, the reader keeps the warning and tells you about Redo Text Extraction.
  If only the last page fails again, TextMouth checks one earlier page to tell whether recognition still works.
  If you edit the text first, TextMouth keeps your changes and leaves another try to Redo Text Extraction in Storage settings.
  A book with no page read is not added, nor is a Pages, Keynote, or Numbers document of iWork '09, whose pages no later start would read.
- A book already in the library keeps its words, and gains those of the pages that could be read.

## Pictures of pages and comic book archives
<!-- id: pictures-comic-archives; keys: photo, PNG, TIFF, CBZ, comic, manga, ComicInfo.xml, text recognition; src: TextMouth/Parsers/PageImageReader.swift, TextMouth/Parsers/PageImageDecoder.swift, TextMouth/Parsers/PageImageArchive.swift, TextMouth/Parsers/PageImageText.swift, TextMouth/Parsers/PageImageWording.swift, TextMouth/Parsers/VisionTextRecognition.swift, TextMouth/Parsers/ComicPage.swift, TextMouth/Parsers/ComicPageOrder.swift, TextMouth/Parsers/LostRows.swift, TextMouth/Parsers/RecognizedTextLine.swift -->

- A picture of a page (.png, .jpg, .jpeg, .heic, .heif, .tif, .tiff) is read with the Mac's or iPhone's own text recognition, and its words become the book.
  A TIFF of several pages gives a chapter for each page that has text.
- A comic book archive (.cbz, a ZIP of pictures) is read the same way, a chapter for each page, in the natural order of the file names ("page2" before "page10").
  Its ComicInfo.xml, when it has one, gives the title (or the series and number), the writer, which pages to leave out as deleted, the titles of cover pages, and bookmarks.
  A .cbr, which is a RAR archive, is read the same way, and asks for its password when it has one, as a RAR archive of books does (see RAR archives, below).
  A .cb7, which is a 7z archive, is read the same way, and asks for its password when it has one (see 7z archives, below).
  A .cbt, which is a tar archive, is read the same way (see Tar archives and compressed files, below).
- A comic book archive's page is read panel by panel, and in each panel balloon by balloon, from right to left when its ComicInfo.xml gives Manga as "YesAndRightToLeft", and otherwise from left to right.
  Panels without borders, panels only 2 or 3 pixels apart, and panels whose gap two balloons cross can come in the wrong order.
- A comic's page without balloons or captions, and any other picture, is read from top to bottom and left to right.
  It may be photographed askew: a price on a receipt still follows its own item.
- Lines whose letters touch, and small print, are read a second time, set apart, since text recognition loses most of them at first.
  On some devices it also loses long lines: those are read again in parts.
  Print so tight that every letter touches can still lose words, and nothing says so.
- Print in other scripts, such as Arabic, Chinese, Cyrillic, Hindi, Japanese, Korean and Thai, is read where your version of macOS or iOS can read it.
  You choose no language: a page, or a line, that isn't in the Latin alphabet is looked at once more for every script.
  Text recognition can't read Greek or Hebrew, or Chinese or Japanese set down the page, as in most manga.
- The first scanned page can take a minute or two on a Mac, while macOS prepares its text recognition, and again after an update of macOS or when the disk has been nearly full.
- Every picture, TIFF page, and archive picture is a page of the book.
- The book's title is the file's name, unless ComicInfo.xml gives one.
- Transparent pictures are laid on white, and on black when nothing is found on white; a photo's orientation is applied.
- A picture that declares more than 100 megapixels is refused before it is decoded, and a book holds at most 2,000 pages.
  The Mac decodes a page at up to 16 megapixels, and the iPhone at up to 4.
- A comic book archive reads each page from the archive without unpacking it, and refuses a page file of more than 64 MB.
- Pictures among other files in a ZIP of books, in an audiobook's tracks, or in a DAISY archive are not books, and a ZIP holding only pictures imports nothing: rename it to .cbz to read it as a comic.
- Pictures and comic book archives need TextMouth 0.5.0 or later: an earlier TextMouth opens a library holding one without that book.
- A picture or comic book archive of several pages counts them as it reads their text, as in "reading its text: 3 of 12 pages", and Cancel stops it before the next page.
  Cancel Import also stops it before the first page (see [Cancel and speaking the overlay](import-progress-and-errors.md#cancel-and-speaking-the-overlay)).
- A picture or archive with no text is refused with "No text was found in this picture." or "No text was found in the one picture of this comic book archive.", and one of several pages says "No text was found on any of the 3 pages of this picture."
- When some pages can't be read, the alert says so, as in "Text recognition could not read 1 of 12 pages: page 3 (its picture could not be decoded)."
- A picture that is too large is refused as in "This picture is 12,000 by 12,000 pixels, larger than the 100 megapixels TextMouth reads."
- A picture that is not one is refused with "This file could not be read as a picture.
  It may be damaged, or another kind of file."
- An archive that is not a comic is refused with "This file could not be read as a comic book archive.
  It may be damaged, or another kind of file."
- An archive with no pictures is refused with "This comic book archive holds no pictures TextMouth can read."
- The debug log notes a page file that could not be read as COMIC_ZIP_ERROR.

## RAR archives
<!-- id: rar-archives; keys: .rar, .cbr, RAR, password, volumes, .r00, part1, Large Archive; src: TextMouth/Archives/ArchiveStandIn.swift, TextMouth/Services/Import/CollectionArchive.swift, TextMouth/Archives/RAR/RARArchive.swift -->

TextMouth reads RAR archives (.rar) and .cbr comics, made by RAR 1.5 to 5.
  RAR 7 archives use RAR 5's format, but none has been tested yet.
- A .rar is imported as a ZIP of the same files is: each book in it is added, and the Library window's alert says what was found.
  A .cbr is read as a .cbz is, a chapter for each page.
- If you quit while TextMouth still has a temporary ZIP for a RAR, 7z or tar archive or comic, it removes that copy the next time you open the app.
  If a file name is empty or too long for the temporary ZIP, TextMouth tells you why it can't use the name.
- An archive in several volumes (.part1.rar, .part2.rar, or .rar with .r00, .r01) opens from its first volume when the others sit beside it in one folder.
  On the Mac, choose the first volume alone, or all of them.
  On the iPhone, choose all of them together in Files, or send them from another app: volumes sent one by one come together there.
  If you send a volume again and the iPhone adds “-1” to its name, TextMouth uses the new copy with the other volumes and leaves the earlier copy alone.
  If you renamed the parts to numbers such as Book 1.rar and Book 2.rar, choose them together, or use Try Again after sending all of them.
  If you sent Book 2.rar again, use Try Again on the new copy.
  If a password hides the part numbers, give the files their original names first.
  When one is missing, TextMouth names it and tells you to put all the parts in one folder and choose them together.
  When the volumes' names don't match their order, as after one was renamed, it says so, and tells you to give them their original names first.
  The iPhone copies the volumes before it reads them, so it needs free space for twice their size, and says so when there is too little.
- A file that is named like a volume of an archive but isn't part of it is imported by itself.
  If it can't be, the alert names it and says that the archive is complete without it.
- A comic (.cbr) split into several files isn't read: TextMouth says that it can only read a comic kept in one file.
  If TextMouth learns this only after you enter the password, the Unlock panel tells you then.
- An archive with a password, on its files or on its names too, is added locked and asks for its password when opened, as a protected ZIP does.
  A RAR 3 or 4 archive cannot tell a wrong password from damage, and says "Wrong password, or the archive is damaged."
  One that holds several books or tracks asks for its password once, as a protected ZIP archive does, and then imports as an unprotected one does (see [Documents protected by a password](import-progress-and-errors.md#documents-protected-by-a-password)).
- An archive that unpacks to more than 4 GB asks first, in a dialog titled Large Archive:
  "“NAME” unpacks to 5.2 GB.
  Import it as separate books, or its tracks as one audiobook?"
  Its buttons are Separate Books, One Audiobook, and Cancel (Escape).
  Return presses the one its contents suggest: One Audiobook for tracks, Separate Books otherwise.
  It is extracted straight into the library, and no copy of the archive is kept, so it needs room for its unpacked size only.
  The usual limits still hold: 8 GB with audio, 2 GB of books only, and 10,000 files.
- A file inside that is damaged is left out, and the archive's other books import.
  An archive that is damaged, cut short, or past those limits is refused in a sentence of its own, such as "The RAR archive is damaged or incomplete."
- A RAR 7 archive packed with a very large dictionary is too large to open: the limit is 1 GB on the Mac and 256 MB on the iPhone.

## 7z archives
<!-- id: sevenzip-archives; keys: .7z, .cb7, 7-Zip, LZMA, PPMd, 7zAES, Zstandard, 7-Zip-zstd; src: TextMouth/Archives/SevenZip/SevenZipArchive.swift, TextMouth/Archives/OwnArchive.swift, TextMouth/Services/Import/CollectionArchive.swift, TextMouth/Services/Protection/ProtectionRemoval.swift -->

TextMouth reads 7z archives (.7z) and .cb7 comics, with its own reader (see [Third-party code](../developer/third-party-code.md)).
- A .7z is imported as a ZIP or RAR archive of the same files is: each book in it is added, and the Library window's alert says what was found.
  A .cb7 is read as a .cbz is, a chapter for each page.
- It reads archives packed with LZMA, LZMA2, PPMd, Deflate, BZip2, Zstandard (the 7-Zip-zstd fork's method), or no compression, with the BCJ, BCJ2, ARM, ARM64, and delta filters, and with a packed header.
- An archive with a password, on its files or on its names too, is added locked and asks for its password when opened, as a protected ZIP does.
  7z holds no check of its password, so a wrong one says "Wrong password, or the archive is damaged."
  One that holds several books or tracks asks for its password once, and then imports as an unprotected one does (see [Documents protected by a password](import-progress-and-errors.md#documents-protected-by-a-password)).
- Remove the password from this book rewrites a .cb7 as a plain ZIP under the same name, as it does a .cbr.
- An archive that unpacks to more than 4 GB asks first in the Large Archive dialog, and its limits are a RAR archive's (see [RAR archives](#rar-archives)).
- A method TextMouth does not read is refused by name: "The 7z archive is packed with Deflate64, which TextMouth can't read."
  Deflate64 is among them; so are Shrink, Implode, Brotli, LZ4, and the PowerPC, IA-64, ARM Thumb, SPARC, and RISC-V filters.
  An archive laid out in another way is refused with "The 7z archive is packed in a way TextMouth can't read."
- An archive that is damaged or cut short is refused with "The 7z archive is damaged or incomplete."
  If the device can't read the file, TextMouth says it couldn't read the 7z archive and you can try again.
  A file whose bytes fail the archive's own checksum is not shown, and a Zstandard member whose frame fails its own checksum is damage too.
  A Zstandard member that needs a dictionary, or was packed by Zstandard 0.7 or older, is refused in the sentences of [tar's Zstandard files](#tar-archives-and-compressed-files).
- An archive too large is refused with "The 7z archive is too large for TextMouth to open."
  A dictionary, model, or Zstandard window that needs more than 1 GB of memory on the Mac, or 256 MB on the iPhone, is too large, all the steps of one folder counted together.
  The password's key-stretching is capped, too: an archive that asks for more than 2 to the 24th hashing rounds for one key is too large, and 7-Zip itself writes 2 to the 19th.

## Tar archives and compressed files
<!-- id: tar-archives; keys: .tar, .tgz, .tbz2, .txz, .tzst, .tar.zst, .zst, .cbt; src: TextMouth/Archives/Tar/TarArchive.swift, TextMouth/Archives/Tar/TarError.swift, TextMouth/Archives/OwnArchive.swift, TextMouth/Services/FileImportService.swift, TextMouth/Parsers/RefusedFormatAdvice.swift -->

TextMouth reads tar archives (.tar), tar archives compressed with gzip (.tar.gz, .tgz), bzip2 (.tar.bz2, .tbz2, .tbz), xz (.tar.xz, .txz), or Zstandard (.tar.zst, .tzst), and .cbt comics, with its own reader (see [Third-party code](../developer/third-party-code.md)).
- A tar archive is imported as a ZIP, RAR, or 7z archive of the same files is: each book in it is added, an audiobook's tracks become one audiobook, and the Library window's alert says what was found.
  A .cbt is read as a .cbz is, a chapter for each page.
- A tar archive has no password, so none is asked for.
  One that unpacks to more than 4 GB asks first in the Large Archive dialog, and its limits are a RAR archive's (see [RAR archives](#rar-archives)).
- A file compressed alone (.gz, .bz2, .xz, .zst) imports as the book inside it, named by the file's own name: "book.epub.gz" is the book "book.epub", whatever name the compressed stream stores.
  A compressed file or a tar archive inside a ZIP of books is unpacked as a ZIP inside it is.
- Links are listed but never followed, and devices, named pipes, sparse files, and members of a kind TextMouth does not know are left out.
  When an archive holds two members of one name, the last is the one read.
- A name that climbs out of the archive's folder is refused as it is in a ZIP.
- A compressed archive is checked as it is unpacked: gzip's and bzip2's checks, all four of xz's (none, CRC32, CRC64, and SHA-256), and each Zstandard frame's checksum, when it has one.
  A file that fails its check is not shown.
  A compressed archive is read to its last check before anything in it is listed, so one whose last check fails adds nothing to the library.
- An xz dictionary or a Zstandard window of more than 1 GB on the Mac or 256 MB on the iPhone is too large.
  So is a compressed archive that unpacks to more than 9 GB.
- Refusals have sentences of their own:
  - "The tar archive is damaged or incomplete.";
  - "The compressed file is damaged or incomplete.", for a gzip, bzip2, xz, or Zstandard file;
  - "The file is compressed with SPARC, which TextMouth can't read.", naming the filter of an xz file that uses one TextMouth does not read (PowerPC, IA-64, ARM-Thumb, and RISC-V are the others);
  - "The file needs a Zstandard dictionary, which TextMouth doesn't have.";
  - "The file is compressed with an early version of Zstandard, which TextMouth can't read.", for a file made by Zstandard 0.7 or older;
  - "The file is too large for TextMouth to open."
- Bytes after a Zstandard file's last frame make it damaged, zeros too, as the zstd tool refuses them; a skippable frame there is fine.
  A gzip or bzip2 file may carry garbage after a tar archive that ended properly.
- A Zstandard file of several frames, as pzstd writes, reads as one.

## HTML, Markdown, and plain text files
<!-- id: html-markdown-plain-text-files; keys: line endings, TXT, .md, .html, .htm, TextFileDecoder; src: TextMouth/Parsers/TextFileDecoder.swift, TextMouth/Parsers/PlainTextParser.swift, TextMouth/Parsers/HTMLParser.swift, TextMouth/Parsers/MarkdownParser.swift -->

- TextMouth reads HTML, Markdown, and plain text files, whatever their text encoding and line endings.
- A web page or EPUB can give an [equation](what-textmouth-reads.md#equations) in MathML.
  You get `x²` for x squared, or the author's alternative text if TextMouth can't read the equation.
- In plain text, lines with no empty line between them are one paragraph.
  When at least one line in 20 is wider than 200 columns, as in a file with a whole paragraph on each line, every line is a paragraph.
- A line of plain text is a heading when one to six # signs come before its words, or when a row of three or more = signs or three or more hyphens stands under it.
  A line of at most 80 characters is a heading too if it has no small letters and more than half its letters, at least three, are capitals.
  TextMouth also recognizes short numbered chapter lines such as 第一章, 第３話 and 제1장.
  The number can stand alone or have a title after a space, colon or dash.
- In Chinese and Japanese, a wrapped line goes on without a space, in Markdown too.
  A line shorter than ten characters keeps its space, since a verse or an address has such lines.
  In a web page, EPUB, FictionBook or DAISY book, lines can wrap inside a word even when short.
  TextMouth joins these too, keeping spaces the author typed and breaks the author marked.
  For a FictionBook or web archive already in your library, use Redo Text Extraction to join them.

### Footnotes in Markdown
<!-- id: markdown-footnotes; keys: footnote, [^label], numbered notes, Go Back, Return; src: TextMouth/Parsers/MarkdownFootnotes.swift, TextMouth/Services/FormattedText/FormattedMarkdownWriter.swift, TextMouthProductionTests/MarkdownFootnoteTests.swift -->

Write the mark where you refer to the note, as in `Keep the receipt.[^bill]`.
On a line of its own, write `[^bill]: The office needs the original.`
Indent further paragraphs of the note by four spaces.

- Plain Text and speech leave out the mark and read the note where you wrote it.
- Formatted Text numbers notes in the order you first refer to them.
  Each mark for the same note has the same number.
  Follow "Footnote 1" to the note and use [Go Back on the Mac](reader-windows.md#go-back) or [Return on the iPhone](reader-on-iphone.md#markdown-footnotes) to get back to that mark.
- A label can be a number or a word without spaces.
  Capital letters make no difference.
  A mark in code or inside a link stays as written.
  A mark without a note, a note without a mark, and a second definition of the same note stay in the text.

### Where a file's text encoding comes from
<!-- id: where-file-text-encoding-comes; keys: BOM, byte-order mark, ISO-2022-JP, meta charset, ISO Latin 1, strict UTF-8; src: TextMouth/Parsers/TextFileDecoder.swift, TextMouth/Parsers/TextEncodingByteGrammar.swift -->

- TextMouth takes a file's text encoding from the file where it can, using the first of these that applies:
  - A byte-order mark for UTF-8, UTF-16, or UTF-32.
  - UTF-16 or UTF-32 without a mark, found by the pattern of its bytes (since 0.4.3), as described in the next section.
  - For an HTML file that declares ISO-2022-JP (Japanese in 7-bit text) and holds its escape codes, that encoding, since such a file is valid UTF-8 too.
  - Bytes that are valid UTF-8.
  - For an HTML file, an encoding other than Unicode that its first 1,024 bytes declare, where ISO Latin 1 and ASCII are read as Windows-1252, as web browsers read them.

### UTF-16 and UTF-32 without a mark
<!-- id: utf-16-utf-32-without; keys: UTF-16LE, UTF-16BE, NUL bytes, no BOM, CJK, Devanagari; src: TextMouth/Parsers/UnmarkedUnicode.swift, TextMouth/Parsers/TextFileDecoder.swift, TextMouth/Parsers/TextEncodingByteGrammar.swift, TextMouth/Parsers/TextPlausibility.swift -->

- TextMouth recognizes UTF-32 in either byte order and UTF-16 in Latin letters by the pattern of zero bytes.
  In Greek, Cyrillic, Armenian, Hebrew, and Arabic it looks for a repeated byte from 16 bytes up.
  In other scripts it can often tell the order from 8 or more spaces, digits, or line ends among the letters.
- Since 0.6.14 TextMouth also looks for UTF-16 in the scripts of India and in Sinhala, Thai, Lao, Tibetan, Burmese, and Khmer.
  It looks for at least 8 letters or signs, mostly in one script.
  A few words without spaces, especially in Bengali, Gujarati, Kannada, or Sinhala, may still be missed.
- Since 0.6.14 it can recognize Chinese, Japanese, or Korean UTF-16 from 4 characters up, even without spaces.
  Punctuation such as “。” can help, as can spaces, digits, and line ends.
  Some short files still look like Shift JIS, GBK, or EUC text.
- If you hear the wrong letters, choose "UTF-16 (little-endian)" or "UTF-16 (big-endian)" under [Text Encoding in Book Settings](book-information.md#the-text-encoding-items).
  These choices also work for books you added before 0.6.14.
  For UTF-32, save the file as UTF-8 and add it again.
- A book that recorded its encoding when you added it is read again in that encoding, and only UTF-16 in Latin letters can overrule it.
  A web archive's page that names no encoding is read as it was before.
  Your own choice in Text Encoding overrules all of this.
- The first time 0.4.3 opens, every plain text and HTML book is read again once, and your place follows its words.
  A book whose file reads as it did before has the same text.
  A Markdown book is read the new way when it is added, or when its text is built again, as Redo Text Extraction does.

### A file that none of these settles
<!-- id: file-that-none-these-settles; keys: Windows-1252, mojibake, Open Book, Finder, ZIP, feed article; src: TextMouth/Parsers/TextEncodingGuesser.swift, TextMouth/Parsers/TextFileDecoder.swift, TextMouth/Services/FileImportService.swift -->

- A file that none of these settles, because it is neither UTF-8, UTF-16, nor UTF-32 and names no encoding, was always read as Windows-1252, so a file in an encoding that Windows-1252 does not match, such as Mac Roman, Cyrillic, or Japanese, had the wrong letters.
- Since version 0.2.2, TextMouth guesses its encoding when you add the file with Open Book…, from Finder, or in a ZIP of books, and a book whose encoding it guessed is read in that encoding from then on.
- Only a file you add yourself is guessed at: a feed's article is read as it always was.

### The encodings TextMouth guesses among
<!-- id: encodings-textmouth-guesses-among; keys: code pages, Shift JIS, KOI8-R, TextEncodingCatalog, Mac Roman, Speak Full Info; src: TextMouth/Parsers/TextEncodingCatalog.swift, TextMouth/Models/TextEncodingChoice.swift, TextMouth/Models/LibraryInfoWording.swift -->

- TextMouth guesses among the encodings below.
- Book Settings and Speak Full Info name the one it chose as written here, then "guessed", and one you chose the same way, then "chosen" (see [Book Settings](book-information.md)).
- Windows-1252 is not among them: a file is read as Windows-1252 when no guess can be trusted, though you can choose it.
- The two DOS code pages and Mac Central European, added in version 0.4.7, are taken only when macOS's own guess names one of them.
  TextMouth does not try them itself, so a book already in the library is not read differently; the Text Encoding pop-up in Book Settings offers all three for you to choose.
- The encodings, by script:
  - Western European: "Mac Roman (Western European)", "ISO 8859-15 (Western European)", "CP437 (US DOS)", and "CP850 (Western European DOS)".
  - Central European: "Windows-1250 (Central European)", "ISO 8859-2 (Central European)", and "Mac Central European".
  - Cyrillic: "Windows-1251 (Cyrillic)", "KOI8-R (Russian)", "KOI8-U (Ukrainian)", "CP866 (Russian DOS)", "ISO 8859-5 (Cyrillic)", and "Mac Cyrillic".
  - Greek: "Windows-1253 (Greek)" and "ISO 8859-7 (Greek)".
  - Turkish: "Windows-1254 (Turkish)" and "ISO 8859-9 (Turkish)".
  - Hebrew: "Windows-1255 (Hebrew)" and "ISO 8859-8 (Hebrew)".
  - Arabic: "Windows-1256 (Arabic)" and "ISO 8859-6 (Arabic)".
  - Baltic: "Windows-1257 (Baltic)" and "ISO 8859-13 (Baltic)".
  - Thai: "Windows-874 (Thai)".
  - Japanese: "Shift JIS (Japanese)", "EUC-JP (Japanese)", and "ISO 2022-JP (Japanese)".
    - ISO 2022-JP writes only 7-bit bytes, so it is valid UTF-8 too.
    - TextMouth looks for it, by its escape sequences, before it takes bytes for UTF-8.
  - Chinese: "GB 18030 (Simplified Chinese)", "GBK (Simplified Chinese)", "GB 2312 (Simplified Chinese)", and "Big5 (Traditional Chinese)".
  - Korean: "EUC-KR (Korean)".

### When TextMouth guesses
<!-- id: when-textmouth-guesses; keys: plausibility, capitals inside words, round trip, macOS guess, false positive; src: TextMouth/Parsers/TextEncodingGuesser.swift, TextMouth/Parsers/TextPlausibility.swift -->

- TextMouth guesses only when it can trust the guess more than Windows-1252, since a wrong guess turns text that was right into text that is not, which the book keeps, while a missed guess leaves a book as garbled as it was.
- You can mend either by choosing the book's encoding yourself (see Choosing the encoding, below).
- It examines the lines that hold a byte beyond plain ASCII, about 64 KB of them from the start, and takes a guess only when all of these hold:
  - The Windows-1252 reading shows that it is wrong:
    - It holds at least three characters that real writing almost never holds (symbols inside words, control characters, and the like), not all the same character.
    - Or it holds at least five capitals inside lowercase words.
    - Or a fifth or more of its letters beyond plain ASCII lie outside the alphabet of the one language that fits them best, where the other reading's letters fit one language.
  - Another encoding reads them clearly better, with almost nothing odd left.
    When other encodings read them as well but differently, the file stays Windows-1252, unless macOS's own guess names one of exactly two of them.
  - The whole file, not only the lines examined, reads in that encoding with no byte dropped or replaced, and writes back to exactly the same bytes.

### The same bytes give the same guess
<!-- id: same-bytes-give-same-guess; keys: deterministic, repeatable, same result; src: TextMouth/Parsers/TextEncodingGuesser.swift -->

- The same bytes always give the same guess.

### Files that stay Windows-1252
<!-- id: files-that-stay-windows-1252; keys: short texts, Hungarian, Croatian, Slovenian, Latvian, Hebrew, CP437, CP850; src: TextMouth/Parsers/TextEncodingGuesser.swift, TextMouth/Parsers/TextEncodingCatalog.swift -->

- Some files stay Windows-1252, as they were read before, until you choose their encoding (see Choosing the encoding, below):
  - Short texts, which show too little to guess from.
    A Cyrillic note of a line or two may stay garbled, though a paragraph of Cyrillic is read right.
  - Text in some languages: Hungarian, Croatian, Slovenian, and Latvian, and French saved in ISO 8859-15.
  - Short sentences in Mac Roman, in Spanish, Portuguese, Italian, Dutch, Danish, or German.
  - A file whose only accented letters are capitals inside program names, such as "zeigeÜbersicht", when it is not in Windows-1252: read right, those capitals look as odd as they do read wrong.
  - Hebrew text, which is guessed only when macOS's own guess names Hebrew, so a short Hebrew text may stay as it was.
  - A file in an encoding that is not listed above, or in CP437, CP850, or Mac Central European when macOS's own guess does not name it, since TextMouth does not try those three itself.

### A guess can be wrong
<!-- id: guess-can-be-wrong; keys: wrong letters, Book Information, Text Encoding pop-up, program code; src: TextMouth/Parsers/TextEncodingGuesser.swift, TextMouth/ViewModels/TextEncodingChoiceModel.swift -->

- A guess can still be wrong, most often for a text of only a few lines, and, rarely, for a Windows-1252 file of program code with several accented capitals inside its names, which can be read as Mac Roman.
- Book Settings names the encoding a book was read in, so a book whose letters read oddly can be checked there, and set right there with its Text Encoding pop-up (see Choosing the encoding, below).

### Books already in your library
<!-- id: books-already-your-library; keys: TextEncodingRecord, record, re-read, Redo Text Extraction, no record; src: TextMouth/Models/TextEncodingRecord.swift, TextMouth/Services/MarkdownCacheService.swift -->

- A book already in your library keeps its text.
- TextMouth records a guess with the book when the book is added, and an encoding you choose when you choose it, and reads the book in it every time its text is built again, after an update or with Redo Text Extraction.
- A book added before then, and a book whose file named its encoding or read right as Windows-1252, has no record and is read as it always was (see [A book's package](book-packages.md)).

### Choosing the encoding
<!-- id: choosing-text-encoding; keys: Text Encoding pop-up, Automatic, strict decoding, JIS X 0212, Big5-HKSCS, GB 18030, refusal; src: TextMouth/Models/TextEncodingChoice.swift, TextMouth/Parsers/TextFileDecoder.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/Models/LibraryInfoWording.swift -->

- The Text Encoding pop-up in Book Settings reads a book's file again in the encoding you choose, or, with Automatic, as TextMouth reads a file you add.
- Use it for a book whose letters read oddly, whether the guess was wrong or missed.
- Its items, and every sentence it says, are under Text Encoding in [Book Settings](book-information.md).
- A book you added from a file has it.
  Text you typed in with New from Text, a feed's article, and a book of another format do not.
- A chosen encoding is read whatever the file's bytes say of themselves: a byte-order mark, bytes that are valid UTF-8, and an HTML file's own declaration do not overrule it, since you choose it for a file that read wrong.
- It is read strictly: every byte must belong to a character of the encoding, and none is dropped or replaced.
  UTF-8 refuses a file that is not valid UTF-8, and an encoding of one byte to a character refuses a byte it leaves undefined, such as 0x98 in Windows-1251.
  Windows-1252 gives every byte a character, so it refuses nothing.
- A file that is not valid in the encoding chosen is refused, and nothing changes: not the book's text, its saved places, nor its record.
  The sentence names the book and the encoding (see Text Encoding in [Book Settings](book-information.md)).
- Limits, since macOS's own readers decide which characters an encoding defines:
  - Characters of JIS X 0212 in EUC-JP, which it writes with the byte 0x8F before two bytes, are refused, because macOS reads them as other characters.
  - The euro sign in Big5 and in EUC-KR is refused.
  - Big5-HKSCS characters, the Hong Kong additions to Big5, are refused.
  - A GB 18030 file that holds the replacement character itself, U+FFFD, is refused.
  - In Big5 as Windows writes it, the two bytes 0xA2 0xCC are read as 十 followed by a character from a private-use area, which a braille display shows.
- A book recorded as read in an encoding this TextMouth does not know, as a choice made on a Mac that knows more encodings, or in a later TextMouth, can be, is refused when its text is read.
  "The file “Moby-Dick.txt” is set to be read as “x-cp1999”, a text encoding this version of TextMouth can't read.
  Choose another in Book Settings."

## Caption files as books
<!-- id: caption-files-as-books; keys: WebVTT, SubRip, LRC, TTML, lyrics, subtitles, caption book, rolling captions; src: TextMouth/Parsers/TimedTextReader.swift, TextMouth/Parsers/BookFormat.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/TranscriptPairing.swift, TextMouth/Phone/PhoneImportCopy.swift, TextMouth/Parsers/LRCReader.swift, TextMouth/Parsers/TTMLReader.swift -->

- A WebVTT (.vtt), SubRip (.srt), LRC (.lrc), or TTML (.ttml, .dfxp, .itt, or .xml) file added on its own is a book, on the Mac and the iPhone.
  It is read as text: the words of its cues, without the times, in paragraphs.
  Each line of an LRC file is a paragraph, and one with several times, as a chorus has, stands at each of them.
  A file chosen with the audio it belongs to is that audio's transcript instead (see [A transcript chosen with its audio](adding-books.md#a-transcript-chosen-with-its-audio)).
- For rolling captions, TextMouth skips lines repeated from the previous display when it can tell they overlap.
  It splits long passages at sentence ends where possible.
  Japanese and Chinese words are not split by added spaces.
- In a .vtt or .srt file, TextMouth looks for Title and Language in the header before the captions.
  A title of up to 256 characters replaces the title taken from the file name.
  For example, talk.fr.vtt gives a book called talk in French unless the header supplies a different title or language.
- An LRC file's title and artist tags, and a TTML file's title and language, describe the book in the same way.
- The Text Encoding pop-up in Book Settings works as for other text files.
  A TTML book has none, since the file names its own encoding.
- A file without a single time is refused, as in "The LRC file holds no timed text TextMouth can use."
  A damaged TTML file is refused with "The file isn't a TTML transcript TextMouth can read."
- Not read: ruby (small print that repeats a word) in a TTML file, and one made of pictures.
- It can be searched and edited like any text book.
- Update TextMouth on every device first: an older version hides a caption book, and after going back to an older version, sync can drop it from the Reading List.
  See [Syncing your library](syncing-your-library.md).

## Safari web archives
<!-- id: safari-web-archives; keys: .webarchive, WebKit, main resource, subresources, property list; src: TextMouth/Parsers/WebArchiveReader.swift -->

- TextMouth reads Safari web archives (.webarchive).
- Only the archive's main page is read, as an HTML file is read (or a text file, for a text page), so its headings, lists, and tables read as in an HTML book.
- The archive's pictures, scripts, style sheets, and frames, and every address it names, are never read, decoded, or fetched, and WebKit is not used.

## SSML files
<!-- id: ssml-files; keys: .ssml, speak, sub alias, break, voice, lexicon, markup; src: TextMouth/Parsers/SSMLReader.swift -->

- TextMouth reads SSML files (.ssml, or .xml) as text: the markup is removed, and the paragraphs and sentences are kept.
- A sub element's alias is read in place of its written text: `<sub alias="World Wide Web Consortium">W3C</sub>` reads "World Wide Web Consortium".
- The text of desc, meta, metadata, and lexicon elements is left out.
- An audio element's sound file is never read or fetched, and only the text inside the element is read.
- A break, a change of voice, or a sentence's start keeps the words on either side of it apart.
- The file is never given to the speech engine as SSML, which would ignore the speed you set.
- Its words are spoken in your voice at your speed, whatever voice, speed, or pitch the markup asks for.

## New from Text
<!-- id: new-from-text; keys: paste, type text, clipboard, importText; src: TextMouth/Services/FileImportService.swift, TextMouth/App/MenuCommands.swift -->

- TextMouth reads text you type or paste with New from Text.
