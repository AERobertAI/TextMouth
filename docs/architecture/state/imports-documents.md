# Imports: the document formats, web archives, SSML, DTBooks
<!-- id: imports-documents; keys: RTF, Word 97-2003, wordml, webarchive, SSML, DTBook, .doc; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## Document formats, web archives, SSML, DTBooks
<!-- id: documents-web-archives-ssml; keys: .doc, .rtf, .odt, .webarchive, .ssml, DTBook, Word 97-2003, Document import; src: TextMouth/Parsers/DocumentHTMLReader.swift, TextMouth/Parsers/DocumentReadFailure.swift, TextMouth/Parsers/OwnDocumentReaders.swift, TextMouth/Parsers/BookParser.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Parsers/TextCacheFingerprint.swift -->

The documents of the own readers, web archives, SSML files, and DTBooks (FMT13, FMT01, FMT03, FMT07, FMT04): text books that become Markdown, are indexed, and are fingerprinted as a Word document is.
TextMouth reads rtf, rtfd, odt, wordml, and Word 6 to Word 2003 itself, in both apps ([Imports: rich text and Word documents](imports-rtf-and-word.md)).

### The formats
<!-- id: document-formats; keys: BookFormat, detect(from:), .xml sniffer, Word template, .dotx, .docm, document types, PEF; src: TextMouth/Models/Book.swift, TextMouth/Parsers/DOCXParser.swift, TextMouth/Parsers/XMLDocumentSniffer.swift, TextMouth/Services/FileImportService.swift, TextMouth/Resources/Info.plist -->

The formats: BookFormat gained rtf, rtfd, doc, odt, wordml, webarchive, and ssml.
Their raw values are written into library.json and bookInfo.json and never changed, and a build that does not know one cannot decode the index (Index-write suspension, in [The library index](library-index.md)).
A build with V03 keeps such a row as it was read (Rows this TextMouth cannot read, there).
A Word template or macro document (.dotx, .docm, .dotm) is a docx, which DOCXParser reads by opening only the XML parts it needs, so word/vbaProject.bin is never opened; a .dot is a doc, an .ott or .fodt an odt, and a DTBook a daisy.
BookFormat.detect(from:) names an .xml file by XMLDocumentSniffer.bookFormat(ofFileAt:), which parses the first 64 KB (scanLength) only as far as the root element:
- dtbook, in any namespace, gives daisy;
- FictionBook in any namespace gives `fictionBook`.
- wordDocument in Word 2003's namespace gives wordml;
- pef in PEF 2008-1's namespace gives braille (FMT20);
- tt in one of TTML's namespaces gives ttml, and speak in SSML's namespace or in none gives ssml (B156);
- anything else gives nil.

FileImportService.supportedTypes offers the matching types in Open Book, and Info.plist makes each a document type at Alternate rank (org.w3.ssml is imported there).

### The path through DocumentHTMLReader
<!-- id: path-through-document-reader; keys: HTML to Markdown, encrypted Word, password protected, page breaks; src: TextMouth/Parsers/DocumentHTMLReader.swift, TextMouth/Parsers/DocumentSourceCheck.swift, TextMouth/Parsers/OwnDocumentReaders.swift, TextMouth/Parsers/XMLDocumentSniffer.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Parsers/BookParser.swift, TextMouth/Services/MarkdownCacheService.swift -->

The path of the five formats (rtf, rtfd, doc, odt, and wordml) runs through DocumentHTMLReader, whose parse(url:bookFormat:) serves BookParser and whose extract(from:bookFormat:) serves MarkdownCacheService.extractCache.

1. DocumentSourceCheck, through reading(of:bookFormat:): the file's first bytes decide how it is read, in this order.
   An .rtfd is read as one.
   A file that begins with {\rtf is rtf, whatever its name (beginsAsRTF).
   A file that begins as an HTML page goes to TextMouth's own HTML reader (beginsAsHTML).
   An XML file with Word 2003's root is wordml (XMLDocumentSniffer).
   Any other file is read as its book's format.
   A Word 97-2003 document whose File Information Block says it is encrypted (isEncryptedWordDocument), and an OpenDocument package whose META-INF/manifest.xml holds an encryption-data element (isEncryptedOpenDocument), throw PasswordProtectedDocument.
2. OwnDocumentReaders.html(of:as:includesPages:) makes the HTML, with its headings, lists, and pages already in the markup.
3. HTMLToMarkdownConverter writes the Markdown.

### Names
<!-- id: document-names; keys: title and author, document metadata, Author meta, launch refresh, hand-edited title, file name as title, Extraction; src: TextMouth/Parsers/DocumentHTMLReader.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/FileImportService.swift -->

Names: one reading makes the Markdown and the title and author (DocumentHTMLReader.Extraction: the title element and the Author meta of the reader's HTML head, with white space collapsed and the control characters that some Word documents hold removed).
MarkdownCacheService.extractCache returns them, and importFileWithReport adopts them (adoptingDocumentNames, through publishReadableBook and readableContent); a regeneration never does, since the book's title and author may have been edited by hand.
Until then ImportedFileMetadata.read(readingDocumentNames: false) lists the book by its file's name.
The launch refresh reads with the default, true, which costs one reading of the document.

### Cancel
<!-- id: document-cancel; keys: Cancel button, cancel import, kill child process, ZIP batch, no alert, cancellation checks, Redo Text Extraction; src: TextMouth/Parsers/PackageSAXParser.swift, TextMouth/Parsers/DAISYParser+TextExtraction.swift, TextMouth/Services/ArchiveExtraction.swift, TextMouth/Base/ImportCancellation.swift, TextMouth/Base/AsyncBridge.swift, TextMouth/Parsers/DocumentReadFailure.swift, TextMouth/Services/ImportFailure.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/Parsers/DocumentHTMLReader.swift, TextMouth/Parsers/RTFInterpreter.swift, TextMouth/Parsers/DOCXParser.swift, TextMouth/Parsers/OfficeXMLReader.swift, TextMouth/Parsers/MOBIParser.swift, TextMouth/Parsers/KFXWalk.swift, TextMouth/Parsers/WordDocumentReader.swift, TextMouth/Parsers/WordDocumentProperties.swift, TextMouth/Parsers/DOCXParser+Converter.swift -->

Cancel: SerialImportQueue.enqueue binds the queue's cancellation as ImportCancellation.current around each import.
A conversion that runs a helper program (audio, braille) reads it on the import's thread and ends its child when ImportCancellation.cancel() runs the handlers that whileRunning(_:then:) registered.
`ImportRun.perform` logs `IMPORT_CANCELLED` and passes `ImportCancelled` on.
For a single file, `presentImportError` calls `endCancelledImport()` without an alert.
A ZIP batch returns `.afterBooks` with that book left out.
A conversion outside an import (the reader, startup maintenance, Redo Text Extraction) finds no current cancellation, and no import's Cancel stops it.
A document reader starts no child, so Cancel reaches it only through ImportCancellation.throwIfCancelled() (Base/ImportCancellation.swift), which throws ImportCancelled, and does nothing outside an import.
The readers that ask it:

- RTF (before the read and every RTFInterpreter.tokensBetweenCancellationChecks, 4,096 tokens),
- `PackageSAXParser.stopIfCancelled(_:every:)`, which reads `ImportCancellation.current` itself, in DOCX and ComicInfo every 1,024 start tags and in DTBook every 256 starts and ends,
- OfficeXMLReader.stopIfCancelled() for the OpenDocument and Word 2003 XML readers (at every start tag and every run of text),
- the Word 97-2003 reader (WordDocumentReader, at the start, between the pages of formatting, and every 4,096 characters written; WordDocumentProperties between pages of runs),
- MOBIParser (before each section),
- KFXWalk (with its counter of work), and
- DocumentHTMLReader between the steps after a document's own reading.

### Web archives, SSML, and DTBooks
<!-- id: web-archives-ssml-dtbooks; keys: .webarchive, Safari web archive, .ssml, speech markup, DTBook, DAISY XML, dtbook.xml, text encoding; src: TextMouth/Parsers/WebArchiveReader.swift, TextMouth/Parsers/SSMLReader.swift, TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/DAISYParser+DTBookHeadParser.swift, TextMouth/Parsers/XMLDocumentSniffer.swift, TextMouth/Parsers/BookParser.swift, TextMouth/Parsers/TextFileDecoder.swift -->

Web archives, SSML, and DTBooks: WebArchiveReader.mainPage(of:) reads the property list's WebMainResource alone (WebResourceData, WebResourceMIMEType, WebResourceTextEncodingName).
A type of text/html, application/xhtml+xml, or none is a page for the HTML path, text/plain a text page for the plain-text path (MainPage.parsed(title:) and markdown(), in BookParser.swift), and any other type throws Failure.notAPage.
WebSubresources, WebSubframeArchives, and every address are never read, and WebKit is not used.
The archive's encoding name wins when the bytes read in it, ISO Latin 1 and ASCII as Windows-1252, by the one rule TextFileDecoder.decodedText(_:in:) gives every labelled encoding.
SSMLReader.html(from:) is a PackageSAXParser that
- wants the root speak,
- writes a paragraph for each p or paragraph,
- keeps words apart at break, voice, audio, s, and sentence,
- writes emphasis as em,
- speaks a sub's alias in place of its text,
- drops desc, meta, metadata, and lexicon, and
- never reads an audio's src.

The file is never handed to the speech engine as SSML, since AVSpeechUtterance(ssmlRepresentation:) ignores the book's rate and crashed on an emphasis element.
- A DTBook on its own goes to DAISYParser through SingleFileProvider, which lists that file alone, held to the byte limit;
- Without an OPF, `DAISYDTBookHeadParser` takes the title from `dc:Title` or `doctitle`, and the authors from all `dc:Creator` entries or, failing those, all `docauthor` elements.
- findDTBookXML finds a DTBook inside a package by the same sniffer, whatever its encoding, prolog, or name, and when no file is one it throws the first damaged .xml file's error.

### Office Math and MathML
<!-- id: imports-equation-tree; keys: FR83, OMML, m:oMath, MathML, equations, EPUB, HTML, alttext; src: TextMouth/Parsers/Equation.swift, TextMouth/Parsers/EquationReader.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Parsers/HTMLReadingText.swift, TextMouth/Parsers/EPUBMediaOverlayText.swift, TextMouthModuleTests/EquationTests.swift, TextMouth/Parsers/EquationSpeech.swift, TextMouthProductionTests/EquationSpeechTests.swift -->

`EquationReader` reduces each element on its closing tag to an `Equation` with a reading, a form for grouping operands and MathML built from the supported parts.
The source markup never goes straight to a page.
Word can give a whole term in one run, so an exponent on `2x` needs parentheses, just as it does on a MathML row holding 2 and x separately.
Two or three slanted letters in a run are a product, longer ones and upright ones a name.
An invisible function application parts the name from the argument, and a fraction with no bar is a stack.
LaTeX sets the power of a group on its closing bracket, so a sign or bracket keeps its `core` under its indices.
The forms `product` and `differential` need no brackets over a fraction bar, and the second none in a derivative's denominator.
A group at a brace is `braced` until its label comes, which is neither a power nor an index.
Only digits, primes and the degree sign become raised or lowered characters, as most voices leave out the others (FR83).
A table takes the fences beside it in its row.
If a cell after the first begins with a relation, the table holds aligned equations and the cells of each line run on.
At import the interface language supplies the written words between an operator and its two limits.

The stack stops at 48 levels and the work at 2,048 nodes, including the tokens cut from Word runs.
The input text and the reading each have 16 KiB, the resulting MathML and a standalone XML source each 64 KiB.
On overflow or an unreadable expression, a bounded `alttext` can stand in for the whole as text.
Without one, an unfamiliar wrapper can still give its children's words.

In HTML and EPUB, `HTMLToMarkdownConverter` takes the whole `math` element once, as a block only for `display="block"`.
`HTMLReadingText` gives headings the same reading, and `EPUBMediaOverlayText` keeps it in the text timed to a narration.
Neither walk reads a second notation from an annotation.
The [equation comment](page-markers.md#the-comment-after-an-equation) holds the structure beside the reading.

For speech, `EquationXML` reads the saved MathML under the same bounds and keeps the operands in their frames.
`EquationSpeech.words(_:language:)` takes the words from that tree in the voice's language (FR129).
A fraction is one translated phrase so a language can put the denominator first.
An unfamiliar sign stays literal, and an unreadable tree leaves the whole reading as written.

### The byte limit
<!-- id: document-byte-limit; keys: 64 MB, size limit, too large, empty file, symbolic link, text file limit, No Text to Read; src: TextMouth/Parsers/DocumentByteLimit.swift, TextMouth/Parsers/ArchiveEntryReader.swift, TextMouth/Parsers/DocumentReadFailure.swift, TextMouth/Parsers/WebArchiveReader.swift, TextMouth/Parsers/SSMLReader.swift, TextMouth/Parsers/DocumentHTMLReader.swift, TextMouth/Parsers/DAISYParser.swift -->

The byte limit: DocumentByteLimit is 64 MB (ArchiveEntryLimits.standard.text, narrowed by tests through its task-local current).
The document readers hold their files to it, and DocumentByteLimit.contents(of:) serves WebArchiveReader, SSMLReader, the web-page branch of DocumentHTMLReader, and SingleFileProvider:
- a symbolic link is sized by its target,
- an empty file is FileImportError.noTextToRead, and
- DocumentTooLargeError names the limit.

### An RTFD is a folder
<!-- id: rtfd-folder; keys: .rtfd, RTFD bundle, content checksum, attachment, original kept, keep original, DAISY ZIP with audio, duplicate check; src: TextMouth/Services/FileImportService.swift, TextMouth/Services/FileImportService+Packages.swift, TextMouth/Parsers/TextCacheFingerprint.swift, TextMouth/Models/ImportDecision.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift -->

An RTFD is the one text book whose file is a folder.
The test isRTFDFolder(_:) names it.
Its checksum is contentChecksum(of:format:), the MD5 of its regular files' sorted relative paths and their MD5s (regularFilePaths(in:) passes over hidden items and symbolic links).
FileStamp(of:) and FingerprintHasher.md5 use the same walk, so a text cache's fingerprints notice a changed attachment (see [Text caches and content indexes](text-caches.md)).
- The package checks (inspectContent, holdsSameContent, reconstructedBook, and contentHash(of:bookID:)) treat it as a document, not a folder of tracks;
- stageContent(of:format:package:in:) copies a text document that is a symbolic link as its target and removes every link inside a staged RTFD;
- importCandidates lists an .rtfd folder in a ZIP as one book; and
- md5Hash(of:) refuses a folder rather than crash.

ImportedBook.isFromFolder is set, so mayDeleteOriginal is false, and when importDeleteBehavior is not keepOriginal, importWarning(for:) tells the reader ImportedBook.originalKeptNotice once, which also keeps the book from opening after the import.
ImportedBook.tookOnlyPartOfOriginal, set by importDAISYAudioZipWithReport, is another cause mayDeleteOriginal honors: a ZIP's DAISY book with audio imports as its audio and the words timed to it, and any other text stays in the ZIP.
`ImportedBook.lacksSound` is the third (B165): the decoder refused some of the sound and the package keeps no original, or a track was left out.
`ImportRun.lacksSound` collects it, and `ZipImportResult.lacksSound` keeps an archive.
What an import leaves in an archive is ArchiveLeftovers, found by name without extracting a DAISY archive.
The original is kept only when something is left, and the notice is ArchiveLeftoversWording.originalKept(bookTitle:leftovers:).
ArchiveLeftovers has holdsText, for a DTBook or a text document a SMIL file names other than the navigation file, and otherBooks, the names of the books outside the DAISY folder.
An audiobook of an archive's tracks has it too (B268): otherBooks then names each book beside the tracks, and a transcript that wasn't attached.
`trackList` names the spreadsheet that arranged the tracks (FR59), which keeps the archive as any other file does.

### Refusals
<!-- id: document-refusals; keys: blank document, empty document, No Text to Read, unsupported XML, FileImportError, checkingFormat, docx blank; src: TextMouth/Services/FileImportService.swift, TextMouth/Parsers/XMLDocumentSniffer.swift -->

Refusals: formatsRefusedWhenBlank and refusesBlankText(_:) make readableContent throw noTextToRead.
The set holds rtf, rtfd, doc, docx, odt, wordml, braille, webarchive, ssml, the plain three, the four caption formats, slides, spreadsheet, and csv.
The format docx, which also covers .dotx, .docm, and .dotm, is in formatsRefusedWhenBlank since a Word document of only empty paragraphs converts without error.
The test refusesBlankText(_:) holds for those, and for a daisy book whose file is an .xml, a DTBook on its own.
A DAISY package whose DTBook holds no words still imports.
An .xml file that no format claims throws FileImportError.unsupportedXML, or noTextToRead when XMLDocumentSniffer.holdsNoText(fileAt:) finds it empty or blank, both at the checkingFormat step, before anything is copied.
