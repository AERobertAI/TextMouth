# A book's package
<!-- id: book-package; keys: .tmb, package, book folder, bundle; src: TextMouth/Services/TextMouthPaths.swift, TextMouth/Services/FileImportService+Packages.swift -->

Part of [TextMouth's documentation](../../README.md).

## The Library folder and its packages
<!-- id: library-folder-packages; keys: .tmb, package, book folder, library folders; src: TextMouth/Services/FileNameLength.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Services/FileImportService+Packages.swift -->

Library: your books.
The iPhone keeps its books in the same packages, in its own data folder (see [Where TextMouth keeps your library](where-your-library-lives.md)).
Its folders are the library's folders, and each book is a package: a folder named after the book's title, author, date added, and identifier, ending in .tmb.
In the folder name, TextMouth shortens a long title or author to fit and keeps at most 31 accents on one letter.
The title and author you read in the Library stay as they are.
A package holds:

## The book's own file
<!-- id: book-own-file; keys: original file, audiobook tracks, DAISY audio, manifest.json; src: TextMouth/Services/FileImportService+Packages.swift -->

The book's own file keeps its name until you [give it a password](book-passwords.md).
Then a .cbz holds it, and `.reading.sealed` can hold its encrypted text.
`.without-sealed-text` turns off that copy.
An audiobook of tracks keeps them in a folder.
One from a DAISY audio ZIP also has a manifest.json listing its sections and the stretches each plays.
A Kindle book added with its [.apnx page file](reads-pages-and-limits.md#pages-in-mobi-books) keeps that file beside it.

## .convertedOriginals, the originals of converted audio
<!-- id: convertedoriginals-originals-converted; keys: Keep originals, converted audio, Export originals; src: TextMouth/Services/ImportAudioConverter.swift, TextMouth/Models/ConvertedOriginalWording.swift, TextMouth/Services/FileImportService+AudioConversion.swift, TextMouth/ViewModels/LibraryViewModel+OggConversion.swift -->

.convertedOriginals: a hidden folder, present only in an audiobook whose audio TextMouth converted while Keep originals of converted audio was on, or [converted in the library](helper-programs.md#converting-audio-already-in-the-library) with part of its sound lost.
It holds each original as it was, under its path from the book's folder of tracks, or by its own name for a single file.
A copy that replaced such an audiobook has the folder too (see [Duplicate books](duplicate-books.md#what-else-the-new-copy-keeps)).
Nothing in TextMouth opens these files; Export copies them out (see [Exporting books](exporting-books.md)).

## bookInfo.json, the book's record
<!-- id: bookinfo-json-book-record; keys: book record, metadata, bookmarks, per-book settings, publisher, ISBN, marginReading; src: TextMouth/Models/BookInfo.swift, TextMouth/Models/Book.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Parsers/MarginReading.swift -->

bookInfo.json: the book's record, with its metadata (for an EPUB, its publisher, publication date, ISBN, language, identifier, and EPUB version, read at import or, for a book imported before TextMouth kept them, the first time a reader opens it;

- for a braille book, the braille table it is read with, such as en-ueb-g2.ctb, or "mac:" and the file name of one of this Mac's tables, such as mac:fr-bfu-g2.ctb, with the liblouis version of this Mac's tables, such as 3.34.0, when it is one of them, all of which its row in library.json holds too),
- how to read tables, `tableReading` set to "commas" for the new reading, or to "columnNames" with column names before cells, also kept in the library row and removedFromLibrary.json, and kept by an older TextMouth that doesn't know it,
- which [Documents settings](settings.md#documents) the book uses, in `marginReading`.
  With no choice recorded, TextMouth skips headers, footers, and comments and includes slide numbers when it rebuilds the text.
- which of its metadata fields you edited by hand, reading position, bookmarks, and per-book settings, written within half a second of each change, and every 30 seconds while the book plays.

It can rebuild a book's library entry if library.json is lost.
From 0.5.0 on, TextMouth keeps a key a later TextMouth added to a book's record when it saves the book again.
While a record is only in the cloud, TextMouth neither reads nor writes it, and the book's changes are saved in library.json alone, without waiting, until the record is on this Mac again.
A downloaded episode's or article's record also names its feed and item, as its row in the feed's index does.

### A text book's encoding
<!-- id: text-book-encoding; keys: text encoding, charset, Text Encoding pop-up, textEncoding; src: TextMouth/Models/TextEncodingRecord.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift -->

A plain text, Markdown, HTML, CSV, TSV, WebVTT, SubRip, or LRC book can have an encoding that TextMouth guessed when it was added, or that you chose in Book Settings (see [What TextMouth reads](reads-text-files.md)).
It keeps the encoding in its row and in its record, by name, such as windows-1251, koi8-r, macintosh, or utf-8.
Every later reading of the book's text, a rebuild of content.md included, uses it.
A choice is recorded as chosen, in a second key beside it, textEncodingSource, whose value is "chosen", or "automatic" when you chose Automatic.
A chosen encoding is read whatever the file's bytes say of themselves, and a guessed one only where they name no encoding.

### A braille book's file characters
<!-- id: braille-book-file-characters; keys: BRF, BRL, Braille ASCII, Eurobraille, Unicode braille patterns, ascii-na; src: TextMouth/Models/Book.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/Services/MarkdownCacheService.swift -->

A BRF or BRL braille book keeps the braille file characters its file is read with in its row and in its record, as brailleFileCode, by the code's id:

- "ascii-na" for North American Braille ASCII,
- "ascii-eurobraille" for Eurobraille, six-dot,
- or "unicode" for Unicode braille patterns (see [What TextMouth reads](reads-daisy-and-braille.md)).

An import records it explicitly, North American's too, and a read of the file again with other characters records the new ones; a PEF records none.
The key is left out when there is none, and a book without it is read as North American Braille ASCII, or as Unicode braille patterns when its first character is a braille pattern.
Every later reading of the book's text, a rebuild of content.md included, uses it.
A TextMouth older than the one that records it ignores the key and drops it at its next save.
When it rebuilds such a book's text, as Redo Text Extraction or a new cache version does, it reads a Eurobraille book as North American Braille ASCII, which gives wrong numbers and punctuation, or refuses a Unicode one and keeps its old text.
Open a library that holds books you set to Eurobraille or Unicode braille patterns only with the TextMouth that set them, or a later one.

### A braille book's guessed code
<!-- id: braille-book-guessed-code; keys: guessed braille code, braille table, Book Information; src: TextMouth/Models/Book.swift, TextMouth/ViewModels/BrailleCodeChoiceModel.swift -->

A braille book whose code TextMouth guessed when the book was added (see [What TextMouth reads](reads-daisy-and-braille.md)) keeps that in its row and in its record, as brailleTableOrigin, whose value is "guessed".
The key is left out for every other book, for books added before TextMouth could guess, and once you choose a code in Book Settings or keep the guess, so those books are written exactly as before.
A TextMouth older than the one that records it ignores the key and drops it at its next save, and the book is then read with the same code but no longer said to be guessed.

### Older TextMouths and the encoding keys
<!-- id: older-textmouths-encoding-keys; keys: older version, downgrade, compatibility, Windows-1252; src: TextMouth/Models/Book.swift, TextMouth/Models/TextEncodingRecord.swift -->

A TextMouth older than 0.2.2, 0.1.1 included, does not know the encoding's key or the note's, and drops both from the row and the record when it saves them.
TextMouth 0.2.2 knows the encoding but not the note, and drops the note, so a choice becomes a guess of the same encoding: the book is read as before, unless the choice overrode valid UTF-8, a byte-order mark, or an HTML file's declaration, and Book Settings says "guessed".
Once the row and the record have both lost the encoding, nothing can bring it back, so the next time that book's text is rebuilt (content.md, below) it may be read as Windows-1252 again, as it was before TextMouth guessed.
Open a library that holds such books with TextMouth 0.2.2 or later, and one that holds a book you chose an encoding for with TextMouth 0.2.3 or later.

## contentIndex.json, the chapter index
<!-- id: contentindex-json-chapter-index; keys: chapters, headings, word counts, audiobook timing, DAISY, 1.1.0; src: TextMouth/Models/BookInfo.swift, TextMouth/Parsers/BookContentIndex.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/Sync/StoreBackup.swift -->

contentIndex.json: the index of the book's chapters and headings, with their word counts and, for an audiobook, its timing, written when the book is imported or its content is analyzed again, so saving the book's place never rewrites it.
Version 1.1.0 of the index records where each [printed page](reads-pages-and-limits.md#pages-in-daisy-books) starts in a DAISY audiobook.
An older TextMouth can rebuild the index without the pages.
The [manifest](audiobook-manifest.md#the-older-keys) keeps them with the recording.
If two Macs use the same library in a cloud folder, TextMouth reads the pages from the manifest and leaves a working 1.0.0 index in place.
With [Sync](syncing-your-library.md), the manifest travels with the book and each device keeps its own index.
Earlier versions of TextMouth kept the index inside bookInfo.json: TextMouth moves it out the next time it saves such a book, and an earlier version that opens a book saved since finds no index there and analyzes the book once more.

## content.md, the text cache
<!-- id: library-content-md-text-cache; keys: text cache, Markdown, rebuild, Redo Text Extraction; src: TextMouth/Services/MarkdownCacheService.swift, TextMouth/Models/PageReaderVersions.swift, TextMouth/Services/BookTextEditing.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift -->

content.md: the text cache, the book's text as Markdown, so a text book opens without parsing its source again.
This is the file [Edit Text](editing-book-text.md#the-text-is-markdown) opens and can shorten by removing backslashes.
For the new table reading it begins with `<!-- TextMouth: table commas -->` and a blank line, and a second such line says that its tables have column names.
TextMouth rebuilds it when the source file changes or when a newer version of TextMouth reads that format better, but these automatic rebuilds keep text you changed with Edit Text.
Redo Text Extraction, a button in Storage settings on the Mac and the iPhone, rebuilds it on request for every text book (see [Editing a book's text](editing-book-text.md) for what it does to that text).
If TextMouth needs to move your places and content.md is only in the cloud, it skips that book until the file is on this Mac and you run the command again.
A choice in a book's Text Encoding pop-up in Book Settings rebuilds it for that book alone, in the encoding chosen (see [Book Settings](book-information.md)).

### Pages and page markers
<!-- id: pages-page-markers; keys: page break, page label, page number, pagebreak; src: TextMouth/Parsers/MarkdownPageMarker.swift, TextMouth/Parsers/EPUBParser+Navigation.swift, TextMouth/Parsers/DAISYParser+TextExtraction.swift, TextMouth/Models/PageReaderVersions.swift -->

A line such as `<!-- page: 12 -->` in it marks where a page begins (see [Editing a book's text](editing-book-text.md)).
Books already in your library gain their pages at the next launch after an update gives their format pages: TextMouth reads each one's file again, once, and your places follow their words.
Books open in a reader are read first, and each such reader then quietly shows the book's new text with its pages, its cursor on the same words; speech that was playing starts again from the cursor.
An EPUB's page-break element keeps its words: its own text is skipped only when it is no more than its page's label, the page's number and perhaps a caption of up to 32 characters, and any longer or other text in it is read, after its page marker.
An element with no aria-label or title that holds more than that begins no page.
DAISY 2.02 follows the same rule for what a page entry points at.
A Word 6 or Word 95 document, read by version 0.4.1 or later, with a table of contents or a link got every page, with the words kept apart at each break, where it got only its first page before.

### How the launch that adds pages treats your text
<!-- id: how-launch-that-adds-pages; keys: page upgrade, changed text kept, copy of old text; src: TextMouth/Services/RereadFailure.swift, TextMouth/Services/RereadJournal.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Models/PageReaderVersions.swift, TextMouth/Services/BookTextEditing.swift, TextMouth/Services/MarkdownCacheService.swift -->

First it compares the whole of the book's content.md with what the book's file gives.
A book whose text you changed with Edit Text keeps that text, without pages, until Redo Text Extraction, and so does one whose content.md was changed in another editor since TextMouth last wrote it.
Any other book whose content.md differs from what its file gives,

- even only in a heading, a heading's level, or a chapter's title, as an edit made before version 0.2.0 recorded edits may,
- or in a chapter that an EPUB lost by naming its file in another letter case than its ZIP spells it,

is read again with its pages too, once TextMouth has kept a copy of its text beside it as content.md.edited- followed by a date and time (below).
If no copy can be made, the book keeps its text, without pages, and every automatic rebuild keeps it, as it keeps text you changed with Edit Text.
If the file is missing from its folder or TextMouth recognizes damage or copy protection, the book keeps its existing text and pages.
TextMouth checks again when it detects a change to the file or has a new way to read it.
It retries at each launch after a temporary problem such as a disconnected drive, a full disk, or an empty file.
A page of a scanned PDF that text recognition can't read again, or reads with clearly fewer words, keeps the words it had, and the next launch tries the book once more.
It also retries when it can't read a DAISY or BARD book made up of several files in a folder.
Files only in the cloud wait until they're on the device.
If an automatic update or Redo Text Extraction stops halfway through saving a book's text, the next launch restores its earlier text unless you've edited it since.
The debug log records a PAGES_REPLACED_TEXT line naming each copy kept, a PAGES_SKIPPED_CHANGED_TEXT line for each book that keeps its text, and one PAGES_UPGRADE_SUMMARY line counting the books given pages, replaced keeping a copy, kept as changed, skipped, and failed.

### Rich text and Word books read again
<!-- id: rich-text-word-books-read; keys: .doc, .docx, RTF, OpenDocument, page reader version; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift -->

A rich text, rich text with attachments, or Word 97-2003 book was read again once at the first launch of version 0.3.1, when TextMouth's own reader replaced Apple's textutil for it, and gained the headings and pages that reader finds.
At the first launch of version 0.4.0, every rich text, rich text with attachments, Word 97-2003, Word, OpenDocument text, and Word 2003 XML book is read again once more, for what the readers now find:

- hidden text and tracked deletions left out,
- footnotes, endnotes, and text boxes read,
- and, for an OpenDocument or Word 2003 XML book, the document's own headings and its pages.

Each is kept or replaced by the rules above, so your place follows its words and text you changed with Edit Text is kept.
At the first launch of version 0.4.1,

- every .doc book is read again once more (its page reader line is 1.3.0), for Word 6 and Word 95 documents, which TextMouth now reads itself, and for the symbols of Word documents,
- and every .docx and .wordml book is read again once more (1.2.0), for the hidden text it now finds: a table style's and the document defaults' hiding in a .docx, and the words of a hidden row in Word 2003 XML.

Each is kept or replaced by the same rules, so your place follows its words and text you changed with Edit Text is kept.
The first launch of version 0.6.11 reads a .docx book again only where its Chinese or Japanese lines would run together.
The first launch of version 0.6.13 reads every book of these formats again once more, for [the descriptions of its pictures](describing-pictures.md#where-a-description-shows).
The first launch of version 0.6.15 reads every rich text and OpenDocument text book again once more, for its links, tables, and list numbers.
It also compares each .docx book whose text has a link, a numbered list, or a table with the book's file.
The text is written anew only where it now reads otherwise: at a link that ran together with the word beside it, a list that began at 1 again after other text, or a cell under the wrong heading.

### New books, Edit Text, and transcribed audiobooks
<!-- id: new-books-edit-text-transcribed; keys: new book, your own editor, transcript text; src: TextMouth/Services/BookTextEditing.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/Services/TranscriptTextLoader.swift -->

A book you add, or whose text is rebuilt for another reason, gains its pages as its text is read.
Edit Text opens it in your own editor on the Mac, and in TextMouth's own editor on the iPhone, and TextMouth takes what you save while it's open (see [Editing a book's text](editing-book-text.md)).
A transcribed audiobook's content.md holds its transcript's text instead (see transcript.json, below).

### Braille, plain text, EPUB, and HTML books read again
<!-- id: braille-plain-text-epub-html; keys: read again, page number, heading names, braille emphasis; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift -->

The first launch of version 0.2.2 reads every braille, plain text, EPUB, and HTML book again, once, in the way just described.
Braille and plain text books gain their pages.
An EPUB or HTML book loses the number of a page break from the name of any heading that held one.
A book whose pages TextMouth has read already is read again without the comparison above, and keeps no copy of its old text.
A book's places follow its words in every case.
The first launch of version 0.6.11 reads every plain text book again once more, for [its paragraphs and headings](reads-text-files.md#html-markdown-and-plain-text-files).

### Braille books read again
<!-- id: braille-books-read-again; keys: braille page reader, 1.5.1, divided words, lists, numbers, capitals, British braille, copy of old text; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift -->

At the first launch with a newer braille page reader, TextMouth checks which books need reading again.

- 1.2.0 names a book's pages by the braille page numbers it shows where its layout puts them, and gives a page whose number the book left off the number its place gives it;
- 1.3.0 reads
  - [lists, and words divided at a line's end](reads-daisy-and-braille.md#lists-and-divided-words),
  - numbers in [English Braille, American Edition](reads-daisy-and-braille.md#english-braille-american-edition-words), and
  - [contracted British braille](reads-daisy-and-braille.md#contracted-british-braille);
- 1.4.0 reads capitals over a hyphen or apostrophe, spelled and stammered words, contents pages as lists without their dots, mixed numbers, raised and lowered numbers in UEB, uncontracted British braille, and British times and web addresses;
- 1.5.0 reads raised and lowered numbers, signs of arithmetic, and words beside a slash in British braille, and in contracted American and British braille longer words that hold a short form, such as "aftermath" and "armchair", and the hyphen before a name, as in "-John", which read as "com";
- 1.5.1 reads short words and endings in contracted Hungarian braille, such as "kicsi", and in contracted American and British braille stammered words, such as "Fr-Frieda", and the word after a letter and a dash, as in "vitamin C—that".

- 1.6.0 keeps [print page numbers](settings-braille.md#use-print-page-numbers-in-braille-books) alongside braille page numbers.

A BRF or PEF with pages is read again once to pick up the print numbers.
An eBraille book or a book without pages that needs no new words skips that reading.
TextMouth keeps text you have edited, so an earlier edit without print numbers keeps its braille names.
Switching page names never reads a book again.
A book's places follow their words, and in a contracted British book last read before 1.3.0, where one word in five changes, a place may land a few words off.
A book read again keeps no copy of its old text, unless that text is from before version 0.2.2 and differs from the new.

### DAISY books read again
<!-- id: daisy-books-read-again; keys: DTBook, DAISY 3, page entries; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/Parsers/DAISYParser+TextExtraction.swift -->

The first launch of version 0.4.7 reads every DAISY book again, once, in the way just described: only a DAISY 3 book of several DTBook files, with a page that holds no words, ends with another text (see [What TextMouth reads](reads-pages-and-limits.md)).
The first launch of version 0.6.11 reads them all once more, for [a DAISY 3 book's words, list numbers, producer's notes, pictures, links, and captions](reads-daisy-and-braille.md#daisy-books), a DAISY 2.02 book's line breaks and sentence numbers, and a picture alone in a table cell.
The first launch of version 0.6.18 compares a DAISY 2.02 book's text with its file, for [words, paragraphs, table rows](reads-daisy-and-braille.md#daisy-books), and [headings](reads-pages-and-limits.md#pages-in-daisy-books) that read differently now.
It compares a DAISY 3 book only where its text has a space between Chinese or Japanese characters.
A text that comes out the same is left as it is.

### Pictures and comics read again
<!-- id: pictures-comics-read-again; keys: comic, CBZ, picture of a page, text recognition, lost lines; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift -->

The first launch of version 0.6.11 reads every picture of a page and every comic book archive again, once, in the way just described.
A comic's words then come in the order of its story, and [lines that text recognition had lost](reads-text-files.md#pictures-of-pages-and-comic-book-archives) are there.
A page that comes out worse than before keeps the words it had, and the next launch tries it once more.
It also reads again each EPUB, HTML, and Kindle book whose tables are read with commas, since a picture alone in a table cell had been left out of its text.
A scanned PDF gains those lines only when you [let TextMouth read its pages again](reads-text-files.md#pdf-files).

### Slides, sheets, and iWork documents read again
<!-- id: slides-sheets-iwork-read-again; keys: PowerPoint, Keynote, Pages, Numbers, spreadsheet, picture without a description, numbered list; src: TextMouth/Models/PageReaderVersions.swift -->

The first launch of version 0.6.13 reads every slide deck, spreadsheet, and Pages, Keynote, or Numbers document again, once, in the way just described.
The headings of slides then have their numbers, long numbers have every digit, and pictures [their descriptions](describing-pictures.md#where-a-description-shows).
That launch reads an EPUB, HTML, Kindle, or DAISY book again only where its text has a picture without a description, a picture above its caption in a table, or a numbered list; a Kindle book with a page file is always read again.
The next change to list labels reads an EPUB or DAISY book again only if its file gives a list letters or Roman numerals.
A web page, a Kindle book, a .doc document, or a PowerPoint presentation is read again if it has a numbered list, and an older PowerPoint file if it has bullets.
For a PowerPoint text box saved as plain paragraphs, use Redo Text Extraction to pick up a list style set for the whole presentation.

### Kindle books read again
<!-- id: kindle-books-read-again; keys: MOBI, KF8, .apnx, AZW3, Kindle pages; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Parsers/MOBIParser.swift -->

When you first open version 0.6.9 on the Mac or the iPhone, TextMouth reads your .mobi, .prc, .azw and .azw3 books again once, even those without a page file.
This corrects [where Kindle pages begin](reads-pages-and-limits.md#pages-in-mobi-books).
A book whose text you changed with Edit Text keeps that text, and its pages stay where they were.
TextMouth waits for books stored only in the cloud to be on the device.
A KFX book (.kfx, .kfx-zip or .azw8) keeps its own page list and isn't read again for this change.

## content.md.edited- copies of text
<!-- id: content-md-edited-copies-text; keys: kept copy, backup of text, edited text, Edit Text; src: TextMouth/Services/BookTextEditing.swift, TextMouth/Models/BookTextEditWording.swift, TextMouth/Services/TextMouthPaths.swift -->

content.md.edited- followed by a date and time: a copy of text in content.md that Edit Text couldn't take, or that TextMouth replaced,

- reading the text again from the book's own file (Redo Text Extraction, Replace Existing, a reload from the web, and a choice in Book Settings of how the book is read do this over text you changed with Edit Text, after keeping it here,
- and so does the launch that gives books their pages, over text that differs from the book's file but that no record of Edit Text names)
- or, for a transcribed audiobook, writing it again from the transcript.

Delete Transcript leaves these copies.
Open [Kept Copies](kept-copies.md) in Book Settings to export (on the iPhone, share), put back, or delete a copy.
It also lists a damaged or replaced record, index, or transcript, which TextMouth keeps as bookInfo.json.edited-, contentIndex.json.edited-, or transcript.json.edited- followed by a date and time.

## .editedText.json, an edit on its way to your other devices
<!-- id: editedtext-json-traveling-edit; keys: Edit Text, library sync, edited text, hidden file; src: TextMouth/Services/Sync/EditedTextTravel.swift -->

Sync sends a text book's edits to [your other devices](syncing-your-library.md#when-a-book-changes-later) in .editedText.json.
It holds the whole text you saved with Edit Text, the date and time TextMouth took it, and the digests of the 50 edits before it.
Stopping sync leaves this file in the book's package.
When you replace the edit with the book's own text, as with Redo Text Extraction, the file records when you did so instead.
An audiobook's edit travels in transcript.json instead.

## transcript.json, an audiobook's transcript
<!-- id: transcript-json-audiobook-transcript; keys: speech recognition, word timings, confidence, Transcribe Audio; src: TextMouth/Parsers/Transcript.swift, TextMouth/Services/TranscriptStore.swift, TextMouth/Services/TranscriptTextLoader.swift, TextMouth/Services/TranscriptInstallation.swift -->

transcript.json: an audiobook's transcript, present once the book has been transcribed:

- the language,
- the recognizer and its model,
- the version of TextMouth,
- the date,
- the date of your last edit of it, once you have edited it,
- its last cleanup, once it has been cleaned up (when, whose rules, their version and date, and how many corrections),
- for each audio file, its fingerprint (its size, modification time, and digest) and every sentence heard in it, with each word's start and end in milliseconds and the recognizer's confidence,
- and, since 0.6.19, the passages that a narrator [left out](reads-transcripts-and-feeds.md#what-the-narrator-left-out), each with its place in the recording.

TextMouth writes the book's content.md from it, a heading for each chapter and a paragraph for every few sentences.
An unrecorded heading that opens a chapter with the chapter's own title appears once.
Before each paragraph stands [a line with the time it starts at](editing-book-text.md#times-in-a-transcripts-text), which is never spoken.
TextMouth writes content.md again from it when the book next opens if content.md is missing or holds text TextMouth didn't write or take, which it first keeps beside content.md as content.md.edited- followed by a date and time, or if a newer version of TextMouth writes it differently.
The transcript itself changes only when the book is transcribed again, Edit Text takes an edit of its text, or a cleanup is applied or undone, and Delete Transcript deletes it.
- One whose audio file has changed since it was made is kept, but its text is no longer shown;
- one written by a later version of TextMouth, as on another Mac sharing the library, is left as it is, unread;
- and one that can't be read is kept beside itself as transcript.json.unreadable- followed by a date and time.

## descriptions.json, a book's picture descriptions
<!-- id: descriptions-json-picture-descriptions; keys: Describe Pictures, picture description, alt text, FR42; src: TextMouth/Services/Pictures/PictureDescriptionStore.swift, TextMouth/Parsers/PictureDescription.swift, TextMouth/Services/TextMouthPaths.swift -->

descriptions.json: the descriptions the computer wrote for the book's pictures, present once Describe Pictures has run on it (see [Describing pictures](describing-pictures.md)).
Each picture is found again by its bytes, so a rebuilt text keeps its descriptions.
It travels with the package, as transcript.json does.
The book's own file is never changed, and an author's description is never copied here.
When describing a book again replaces descriptions, the file from before is kept as descriptions.json.before-describing, one at a time.
Descriptions that can't be read are kept as descriptions.json.unreadable- followed by a date and time.
Sync carries neither copy.

## transcript.json.before-cleanup
<!-- id: transcript-json-before-cleanup; keys: Undo Cleanup, Clean Up Transcript, previous transcript; src: TextMouth/Services/TranscriptCleanupStore.swift -->

transcript.json.before-cleanup: the transcript as it was before its last cleanup, which Undo Cleanup puts back and removes.
The next cleanup replaces it, and Delete Transcript deletes it.

## podcastChapters.json, an episode's chapters
<!-- id: podcastchapters-json-episode-chapters; keys: podcast chapters, .podcastChapters.unedited.json, set aside, feed episode; src: TextMouth/Services/Feeds/FeedEpisodeImporter.swift, TextMouth/ViewModels/LibraryViewModel+AudioEditing.swift -->

podcastChapters.json: the chapters that came with a downloaded episode.
While the episode holds saved edits of its audio, they wait as the hidden .podcastChapters.unedited.json (see [Podcast chapters when edits are saved](editing-audio.md#podcast-chapters-when-edits-are-saved)).

## origin.json, a recording's origin
<!-- id: origin-json-recording-origin; keys: recording details, microphone, original take, original audio policy; src: TextMouth/Models/BookOrigin.swift, TextMouth/Models/AudioOriginalPolicy.swift -->

origin.json: only in a recording's package:

- when the recording started,
- how long it lasts,
- the microphone it was recorded from,
- and, until the book's audio is first edited, whether its original take is kept, with when the book's audio was last made from it, which the original audio policy counts from;
- after that, audioEdits/edits.json (below) records the take instead.

Earlier versions of TextMouth leave it alone.

## original-take.caf, a recording's original take
<!-- id: original-take-caf-recording-original; keys: lossless, CAF, original audio policy, unedited recording; src: TextMouth/Models/BookOrigin.swift, TextMouth/Models/AudioOriginalPolicy.swift, TextMouth/Services/FileImportService+Recording.swift -->

original-take.caf: a recording's original take, lossless, for as long as the original audio policy keeps it (see [Editing audio](editing-audio.md)).

## audioEdits, the audio editor's folder
<!-- id: audioedits-audio-editor-folder; keys: edit history, punch-in, markers, original audio, takes; src: TextMouth/Services/AudioEditing/AudioEditPackage.swift, TextMouth/Services/AudioEditing/AudioEditHistoryStore.swift, TextMouth/Models/AudioEditList.swift -->

audioEdits: present once a book's audio has been edited, or a marker dropped in its editor:

- edits.json, the edit history of each of its audio files, with the editor's markers, and the book's own original policy;
- places.json, how to find [your place and bookmarks after an edit](syncing-your-library.md#your-place-when-a-recording-changes).
- originals, the original audio of an imported book's files, for as long as the policy keeps it, or, when Replace Existing brought it from an earlier copy, as long as the book;
- takes, the new takes of punch-ins and the audio pasted or recorded at the cursor, as Apple Lossless when that loses nothing;
- and takes-set-aside, copies of the takes whose edit history you started over, or was missing or unreadable.

A history that can't be read is kept beside itself as edits.json.unreadable- followed by a date and time, and one whose edits no longer fit the audio as edits.json.set-aside- followed by its track and the time, when you choose Start Over.
TextMouth deletes none of these by itself; [Kept Copies](kept-copies.md) lists them.
A history written by a later version of TextMouth is left alone.
TextMouth doesn't follow a link in the place of this folder or of anything above in it: the book's audio can't be edited until the link is gone.
Earlier versions of TextMouth leave the folder alone.

## removedFromLibrary.json
<!-- id: removedfromlibrary-json; keys: Remove from Library Only, add back, kept package; src: TextMouth/Models/RemovedFromLibraryMarker.swift, TextMouth/Services/FileImportService+Packages.swift, TextMouth/Services/DuplicateReplacement.swift -->

removedFromLibrary.json: present only when you chose Remove from Library Only.
It keeps the package on disk without the book returning to the library.
When you add a book back, TextMouth can recognize its original unpacked folder again, even if you choose a copy from another location.
Older removal records lack the checksum that makes this possible.
For a braille book it also keeps its braille table, and the liblouis version of this Mac's tables when it is one of them, so the book reads as before when it is added back, and a braille book whose code was guessed keeps that too, so it is still said to be guessed.
A text book whose encoding was guessed or chosen keeps that encoding, and who decided it, too, for the same reason, and a BRF or BRL book keeps its braille file characters.
A book added back from such a package keeps the text its package holds: when reading the book's file would write other text over content.md, TextMouth first keeps content.md as content.md.edited- followed by a date and time, and says "The text of Harbour Pilots was read again from its own file.
A copy of the text was saved in Book Settings under Kept Copies."
A marker written before markers carried an edit record gets the same, and a package of a book edited with Edit Text imports with its edit kept.
When no copy can be kept, adding the book back stops with "Harbour Pilots was not added back: no copy of the text its package held could be kept first, so TextMouth left the text as it was."

## .storeCopy.json, a book's pointer to the sync folder
<!-- id: storecopy-json; keys: placeholder, pointer, In Cloud, library sync, sync folder; src: TextMouth/Services/SyncPlaceholder.swift, TextMouth/Models/Sync/SyncInterfaces.swift -->

.storeCopy.json is written by [sync](syncing-your-library.md) and stays in the package when you stop syncing.
It names the book's copy in the sync folder and which of its files are on this device.
A book another device added, and this one hasn't downloaded, is a package of only its record and this pointer, and shows In Cloud.
So does a book whose package, or any of its files, someone deleted in Finder.
For a book backed up before, it also says which version of the book the files are, so a later change to the package uploads only what changed, and another device's change is taken over the files here without writing over a change made here and not yet uploaded.
A new copy made by Replace Existing keeps it.
Its leading dot keeps it out of export and out of the files a book is said to have.

## storeCopy.edited- files kept beside the book
<!-- id: storecopy-edited-kept-files; keys: kept copy, changed on two devices, conflict, earlier download, digest, com.textmouth.keptCopy; src: TextMouth/Services/Sync/StoreFetch.swift, TextMouth/Services/Sync/StoreUpdate.swift, TextMouth/Parsers/PackageFileNames.swift, TextMouth/Services/KeptCopyNote.swift -->

storeCopy.edited- followed by 64 letters and digits: a book file, picture descriptions, or a transcript that a sync kept when another took its place, as after the book [changed on two devices at once](syncing-your-library.md#when-a-book-changes-later).
It is the whole file, without its extension.
To open it, export it from [Kept Copies](kept-copies.md), which gives it its old name and extension.
The name is noted on the file as the extended attribute `com.textmouth.keptCopy`.
It stays on this device until you delete it.
Open [Kept Copies](kept-copies.md) in Book Settings to export (on the iPhone, share) or delete it.

## .import- folders, imports in progress
<!-- id: import-folders-imports-progress; keys: import staging, interrupted import, leftover folder; src: TextMouth/Services/ImportStaging.swift -->

A folder whose name starts with .import- is an import in progress.
Imports build their packages here only while the data directory is on another drive than this Mac's own folders (see [Folders of this Mac's own](this-macs-folders.md)), and otherwise in this Mac's Import Staging folder.
Nothing else in TextMouth treats such a folder as a book.
The next import into the same library folder removes one that an interrupted import, or an earlier version, left behind, and each import that builds in this Mac's folder clears what interrupted imports left there.
If another Mac that shares the library made it, it stays until nothing in it has changed for a day, since that Mac may still be at work.

## .awaitingDuplicateAnswer
<!-- id: awaitingduplicateanswer; keys: duplicate question, Keep Both, Replace Existing; src: TextMouth/Services/DuplicateReplacement.swift -->

A hidden file named .awaitingDuplicateAnswer marks the package of a duplicate's new copy while its question, Keep Both or Replace Existing, waits for an answer (see [Duplicate books and Replace Existing](duplicate-books.md)).
Keep Both and Replace Existing take it off, and no walk of the library adopts a package that holds it; a package copied into the library with the mark still on is imported without it.
