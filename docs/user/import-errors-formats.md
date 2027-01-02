# Import errors by format
<!-- id: import-errors-formats; keys: refusals, XML, markup, Kindle, KFX, web archives, SSML, playlists; src: TextMouth/Parsers/XMLInputGuard.swift, TextMouth/Parsers/MarkupGuard.swift, TextMouth/Parsers/MOBIError.swift, TextMouth/Parsers/KFXError.swift -->

Part of [Import progress and errors](import-progress-and-errors.md).

## XML parts TextMouth can't safely read
<!-- id: xml-parts-textmouth-cant-safely; keys: XXE, DOCTYPE, entities, UTF-7, too many attributes, DOCX_ZIP_ERROR, EPUB_ZIP_ERROR; src: TextMouth/Parsers/XMLInputGuard.swift, TextMouth/Parsers/ArchiveEntryReader.swift -->

- A Word document, an EPUB, a FictionBook, a DAISY book, or an SSML file with a part TextMouth can't safely read is refused, naming the part, in one of three sentences.
- Before TextMouth reads a part, it checks the part's raw bytes, which no real file in its collection fails.
- For an EPUB, the parts checked are its XML files, such as its container, package document, and navigation files.
  Its chapters are read as web pages.
- A FictionBook is one XML file.
  Damaged, it is refused with "This FictionBook is damaged or incomplete: ...", what is wrong, and "Get a fresh copy, then import it again."
  A wrong closing tag alone is put right where it is clear what it was meant to end, and a "&" or "<" that stands for itself, as in "AT&T", is read as itself.
- The three sentences are:
  - A part with a tag of more than 1,024 attributes is damaged, as in "The file “word/document.xml” in this document is damaged or incomplete: it has a tag with too many attributes for TextMouth to read safely.
    Get a fresh copy of the document, then import it again."
    - The container is "this document" for a Word document and "this book" for an EPUB or a DAISY book.
    - An SSML file says "This SSML file is damaged or incomplete: it has a tag with too many attributes for TextMouth to read safely."
    - A tag's length is not limited, only its attributes.
  - A part of the ZIP archive that cannot be unpacked is damaged in the same words (0.4.3), with the reason that its data cannot be read: "The file “word/document.xml” in this document is damaged or incomplete: its compressed data could not be decoded.
    Get a fresh copy of the document, then import it again."
    - The reason is "its compressed data could not be decoded" for a compressed part, and "its data could not be read" for a stored one.
    - A DAISY book or an EPUB says "in this book" and "Get a fresh copy of the book", with the same reasons.
    - A DAISY text or SMIL file that can't be unpacked stops the import.
    - The ZIP library's own error goes to the debug log, in a line that begins DOCX_ZIP_ERROR, DAISY_ZIP_ERROR, or EPUB_ZIP_ERROR, with the part's name inside the archive and no path on this Mac.
    - A write that fails while a DAISY file is copied, such as a full disk, is not called damage.
      It is reported as the error it is.
  - A part that defines entities of its own in its document type declaration (an internal subset, in square brackets) is refused: "TextMouth can't safely read the file “word/document.xml” in this document, because it defines entities of its own.
    Open the document in the program that made it, save it again, then import it again."
    - An EPUB or DAISY book says "this book" and "Open the book in the program that made it".
    - An SSML file says "TextMouth can't safely read this SSML file, because it defines entities of its own.
      Open it in a text editor, take the entity definitions out, save it, then import it again."
    - A document type that only names an external one, as DAISY and NCX files do, is read.
  - A part written in an encoding other than UTF-8, UTF-16, UTF-32, US-ASCII, ISO-8859, Windows-1250 to 1258, KOI8-R, KOI8-U, Macintosh, Shift_JIS, EUC-JP, EUC-KR, GB2312, GBK, GB18030, or Big5 (or an alias of them) is refused.
    "TextMouth can't safely read the file “word/document.xml” in this document, because it is written in the UTF-7 encoding.
    Save it as UTF-8, then import it again."
    - An SSML file says "TextMouth can't safely read this SSML file, because it is written in the UTF-7 encoding.
      Save it as UTF-8, then import it again."
- An OpenDocument or Word 2003 XML document is refused for any of these three with the one sentence of its kind, as in "This file could not be read as an OpenDocument text document.
  It may be damaged, or another kind of file.", and a PEF braille file with "This file could not be read as a PEF braille file.
  It may be damaged, or another kind of file."
- A Word 2003 XML or OpenDocument document that declares a document type at all is refused too.

## Markup TextMouth can't safely read
<!-- id: markup-textmouth-cant-safely-read; keys: MarkupGuard, nesting, 128 levels, 1,000 attributes, memory, far too long; src: TextMouth/Parsers/MarkupGuard.swift -->

- Before TextMouth reads the markup of an EPUB chapter, an HTML file, a DAISY book, a Kindle book, or a web archive's page, it looks through it once.
  A Word, rich text, or OpenDocument document passes through the same look, in the HTML its reader writes.
  Markup that would crash TextMouth or fill the Mac's memory is refused, with one of four sentences that never call the file damaged, since it may not be.
- Markup nested thousands of levels deep, a document of millions of tags, and a broken declaration used to be able to stop TextMouth.
  No real book tried is refused for any of them.
- The four sentences, as an alert gives them after "Could not import “x”.
  Reading its text failed: ":
  - Markup nested too deeply, more than 128 levels (a Markdown file's block quotes and lists count too, since 0.4.7: a .md or .txt file of five thousand ">" marks is refused with this sentence and nothing is added to the library).
    "This file's markup nests more than 128 levels deep, which TextMouth can't read safely.
    Get another copy of the file, or save it in another format, then import it again."
  - Too much markup in one document.
    TextMouth counts the tags and their attributes and stops past 1,000,000 units.
    "One document in this file has too much markup for TextMouth to read in memory.
    Divide the document into smaller files, then import them."
  - Too many attributes on one tag, more than 1,000: "One tag in this file has more than 1,000 attributes, which TextMouth can't read safely.
    Get another copy of the file, or save it in another format, then import it again."
  - Markup built so that reading it would take far too long: "This file's markup would take TextMouth far too long to read.
    Get another copy of the file, or save it in another format, then import it again."
- The deepest real book nests 12 levels, and the deepest web page tried 36.
  The biggest real document, a whole dictionary as one 32 MB HTML file, uses under half the memory limit.
  No real tag has more than 7 attributes.
- An EPUB with a chapter that is refused reads its other chapters, and the report of the book names the chapter that was left out, as in chapter 2 (“OEBPS/ch02.xhtml”) "has markup that could not be read".
  If it is the only chapter, the EPUB's own sentence about a chapter that could not be read says so, not one of the four.
- A broken declaration in the markup, such as `<?a>` or a torn `<?xml version="1.0"`, is read as nothing, with the words around it, and no sentence is spoken.
- A feed gives no sentence.
  A page that a feed address was looked for in, an article's web page, and a title or summary in a feed are passed over when they pass a limit.
  No feed is found on that page, an article's book holds the feed's own text, a title is kept as it was written, and the markup of an item that passes a limit reads as no text.
  Feed discovery reads a page nested up to 512 levels deep, deeper than a book, since it converts nothing.

## Rich text, web pages, and DAISY books that break off
<!-- id: files-that-break-off; keys: incomplete, truncated, cut file, rtf, html; src: TextMouth/Parsers/RTFInterpreter.swift, TextMouth/Parsers/ExtractionReport.swift -->

Rich text or a web page that breaks off comes in as far as it goes, and TextMouth says that it is incomplete.
It notices nearly every cut rich text file, but a web page only when it ends inside a tag.
A DAISY book names the damaged file.

## Documents past the 64 MB limit
<!-- id: documents-past-64-mb-limit; keys: size limit, too large, 64 MB, DocumentByteLimit; src: TextMouth/Parsers/DocumentByteLimit.swift, TextMouth/Parsers/FictionBookParser.swift -->

- A document, web archive, SSML file, DTBook, FictionBook, Kindle book, or saved email past the limit of 64 MB (see [What TextMouth reads](reads-pages-and-limits.md)) is refused with "This document holds more than 64 MB, the most TextMouth reads from one document."
- In a mailbox the limit is for each message with its attachments, and for the text of the whole mailbox.
- For a rich text document the 64 MB counts the rich text file, or an .rtfd's TXT.rtf alone, whatever its attachments hold.
- For a Word 97-2003 document it counts the Word file.
- A FictionBook and a flat .fodt file hold their pictures inside them, so those count too.

## Saved emails that can't be read
<!-- id: emails-that-cant-be-read; keys: eml, mbox, mailbox, damaged, message, attachment, headers too long, line too long; src: TextMouth/Parsers/EmailWording.swift, TextMouth/Parsers/EmailParser.swift, TextMouth/Parsers/EmailMailbox.swift, TextMouth/Parsers/EmailMIME.swift -->

- An email or a mailbox that is damaged or breaks off is refused with "This email file is damaged or incomplete.
  Get a fresh copy and import it again."
- One damaged message is enough to refuse its whole mailbox.
- A mailbox with a line past 1 MB is refused with "This mailbox file has a line longer than 1 MB, the most TextMouth reads in one line."
- An email file with more than 262 KB of headers in one message is refused with "This email file has a message whose headers, such as its subject and sender, are longer than 262 KB, the most TextMouth reads."
- An attached file is only named, never opened, so damage inside it doesn't matter.

## Web archives that can't be read
<!-- id: web-archives-that-cant-be; keys: .webarchive, not a web page, image/png; src: TextMouth/Parsers/WebArchiveReader.swift -->

- A web archive that can't be read as one is refused with "This file is not a web archive TextMouth can read.
  It may be damaged, or another kind of file."
- One whose main file is not a page or text says "This web archive holds a file of the type “image/png”, not a web page or text, so it has nothing to read.", naming the type the archive gives.

## SSML files that can't be read
<!-- id: ssml-files-that-cant-be; keys: SSML, speak element, damaged, line and column; src: TextMouth/Parsers/SSMLReader.swift -->

- An SSML file that begins with another element is refused with "This file is not SSML: it begins with the element “html”, not “speak”.", naming that element.
- One whose markup is broken is refused with "This SSML file is damaged or incomplete: " and how and where, as in "its markup breaks off early or has extra content after the end (line 1, column 27)."

## XML files of no known kind
<!-- id: xml-files-no-known-kind; keys: .xml, DTBook, Word 2003 XML, PEF, Checking its format; src: TextMouth/Services/FileImportService.swift, TextMouth/Parsers/XMLDocumentSniffer.swift -->

- TextMouth refuses an .xml book of an unknown kind before copying anything, at the step "Checking its format".
  The refusal says "TextMouth reads XML books in DTBook, FictionBook, Word 2003 XML, PEF, TTML and SSML formats only."

## Kindle books that can't be read
<!-- id: kindle-books-that-cant-be; keys: MOBI, AZW, AZW3, KF8, DRM, copy-protected, damaged; src: TextMouth/Parsers/MOBIError.swift, TextMouth/Parsers/MOBIParser.swift -->

- A Kindle book that can't be read is refused with a sentence that says why, as in "Reading its text failed: This Kindle book is copy-protected, and TextMouth can't read copy-protected books."
- The sentences are:
  - For a copy-protected book: "This Kindle book is copy-protected, and TextMouth can't read copy-protected books."
    This is checked first, so no part of such a book's text is read.
    A file that holds both MOBI 6 and KF8 is checked in both halves.
  - For a book whose text is compressed in a way TextMouth does not know: "This Kindle book is compressed in a way TextMouth can't read yet."
  - For a book that stops short or contradicts itself, as one whose download broke off does.
    The sentence says what is wrong, as in "This Kindle book is damaged or incomplete: its text records hold 4096 bytes of the 68150 it says the text has.
    Get a fresh copy, then import it again."
  - For a file named as a Kindle book that is not one: "This file is not a Kindle book that TextMouth can read."
  - For a book with no words in it: "This file has no text to read."
- A KF8 book (an .azw3) imports like any other Kindle book.
- A file that holds both MOBI 6 and KF8 whose KF8 half is damaged is read from its MOBI 6 half and imports.
  Only a copy-protected book is refused for it.

## KFX Kindle books that can't be read
<!-- id: kfx-kindle-books-that-cant; keys: KFX, KPF, Kindle Create, fixed layout, print replica, DRM, sidecar; src: TextMouth/Parsers/KFXError.swift, TextMouth/Parsers/KFXPackage.swift -->

- A KFX Kindle book that can't be read is refused with a sentence that says why.
- A copy-protected book, a damaged one, and a file named as a Kindle book that is not one get the sentences above.
- The others are:
  - For a book with no flowing text to read, such as a fixed-layout book, a print replica, a comic, a magazine, a children's book, a textbook, a notebook, or a book of only pictures: "This Kindle book has no flowing text, as in a comic or print replica, so TextMouth can't read it."
  - For a Kindle Create package (.kpf), the file an author makes before a book is published: "This file is a Kindle Create package, which TextMouth can't read yet."
  - For a file that holds only a part of a Kindle book, such as the metadata file that sits beside it: "This file holds only part of a Kindle book.
    Open the book's main .kfx file."
- A KFX book is told copy-protected if its file, a license file beside it, or any part of a book of several is protected, and TextMouth never tries to remove the protection.

## Playlists that can't be imported
<!-- id: playlists-that-cant-be-imported; keys: M3U refused, streaming playlist, HLS, web addresses, 4 MiB; src: TextMouth/Parsers/PlaylistImportWording.swift, TextMouth/Parsers/M3UPlaylist.swift -->

- A playlist that can't be imported is refused at the step "Reading the file", as in "It is a streaming playlist for web audio, which TextMouth does not import."
- The other reasons are:
  - On the Mac, "It lists only web addresses, and TextMouth imports only files on this Mac."
    On the iPhone, "It lists only web addresses.
    TextMouth needs audio files in the playlist’s folder."
  - "It names no audio file in its own folder that TextMouth can import.", followed, when entries were skipped, by "It skipped 3 entries: " and the entries, named as the notice in [Adding playlists, CUE sheets, and audio to convert](adding-audio.md) names them.
  - "The playlist “mix.m3u” is too large to read." for a playlist file of more than 4 MiB.
  - "The playlist “mix.xspf” is not a complete, valid playlist file." for an XSPF playlist that breaks off or is no XML, and "The playlist “mix.xspf” uses XML entities of its own, which TextMouth does not read."
  - "“names.pls” is a pronunciation lexicon, not a playlist.", followed by where Import Rules… is in Settings.
