# Text caches and content indexes
<!-- id: text-caches-content-indexes; keys: cache, content.md, reading text, Markdown cache, fingerprint, index; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## content.md, the text cache
<!-- id: content-md-text-cache; keys: Markdown cache, regenerate, cache version, update queue, hidden elements, slow import, outdated cache, Markdown footnotes; src: TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/TextCacheUpdateQueue.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Parsers/EPUBParser.swift, TextMouth/Parsers/EPUBParser+Navigation.swift, TextMouth/Parsers/PublicationSemantics.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Models/SemanticVersion.swift, TextMouth/Services/BookTextEditing.swift, TextMouth/Parsers/MarkdownFootnotes.swift, TextMouthProductionTests/MarkdownFootnoteTests.swift -->

content.md: each text book's text cache, its text as Markdown.
A transcribed audiobook's content.md is its transcript's text instead (see [Transcripts](package-records-places-and-files.md)).
An eBraille book's `EBrailleReader.markdown(of:table:)` writes both its cache and its direct parse, through `BrailleBookReader.markdown` (see [eBraille books](imports-ebraille.md)).
- Owner: MarkdownCacheService.
  The format's version is MarkdownCacheService.currentCacheVersion ("3.0.7"), and a book whose recorded cacheFormatVersion is older (SemanticVersion.isOutdated, which judges the metadata reader's version the same way; see [Metadata reader version](package-records.md)) is extracted again.
- Who may write it: MarkdownCacheService, which writes a new cache only after extraction succeeds and replaces the old one atomically (writeCache), and, through Edit Text, the user's own editor (see [Edited text](edited-text.md)).
  Before it replaces the content.md of a book being edited, writeCache asks BookTextEditSessions (permitTextRebuild(of:writing:)), and afterwards tells it what it wrote (textRebuilt(_:writing:fingerprint:)).
  MarkdownCacheService.generateCacheContent runs inside BookContentAnalysisService.load: when an import reads its new book, when a reader opens a book whose cache is missing or outdated, and when a stale cache is rebuilt.
  MarkdownCacheService.generateReportedCacheAnalyzeAndStamp runs for startup maintenance (extractMissingContentCaches, through TextCacheUpdateQueue), for Redo Text Extraction in Storage settings, and for the legacy migration.
  TextCacheUpdateQueue runs ordinary EPUBs on two utility workers and everything else one at a time.
  Each update first waits for the edit sessions' queue, so that a shortening for Edit Text ends, with its record, before the pass looks at the book.
  It then takes the book's place from the library's row (`LibraryViewModel.atItsPlaceNow(_:)`), which follows a book moved to another folder since the batch began, and passes over one that has left the library.
  Maintenance leaves a book whose files are in the cloud as it is (see [Maintenance in a cloud library](cloud-state.md)).
  The extraction a cache is written from parses each EPUB document once: EPUBParser converts a document to Markdown from the DOM its contents scan parsed, and again only when a contents page later in the book names a new destination in it.
  It asks whether an element is hidden only in markup that holds the word (PublicationSemantics.mayCarryHiddenAttribute(_:)).
  HTMLToMarkdownConverter wraps emphasis and links in time that grows with what they wrap, not with what was converted before them.
- `BookContentAnalysisService.load` reads it into `DocumentContent`, splitting it over substrings of the cache, one copy per chapter (`MarkdownCacheService.splitChapters(_:)`).
  A Markdown book keeps the author's labels and definitions in `content.md`.
  `MarkdownFootnotes` uses cmark to distinguish references in prose from code and links.
  In a temporary copy for reading and export, empty links mark the references and the first nonempty definition of each cited note begins a numbered item.
  No generated address is saved.

## Which HTML words count
<!-- id: html-words-reading-flow; keys: ruby, fallback text, media player, headings, page lists, EPUB navigation; src: TextMouth/Parsers/PublicationSemantics.swift, TextMouth/Parsers/HTMLReadingText.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Parsers/EPUBMediaOverlayText.swift, TextMouth/Parsers/EPUBParser+Navigation.swift, TextMouthProductionTests/ParserContentFidelityTests.swift, TextMouthProductionTests/EPUBHeadingRecoveryTests.swift, TextMouthModuleTests/EPUBMediaOverlayTests.swift -->

The direct HTML reader, the Markdown converter and a narrated EPUB's timed text share the exclusions in `PublicationSemantics`.
They skip `script`, `style`, `template`, `noscript`, `audio` and `video` with all their children.
Inside `ruby` they keep the base text and skip `rt`, `rp` and `rtc`.
Otherwise a repeated pronunciation can shift every following heading and add words that a recording never spoke.

An EPUB's contents and page list can supply destinations even when hidden from the printed page.
An entry inside one of the skipped elements supplies neither a label nor a destination.
[Formatted Text](../formatted-text-own.md#lining-the-words-up) uses the same exclusions to align a spoken word with the page.
These rules apply on extraction and leave the existing text cache version unchanged.
Older books are [read again through the page reader's version](page-markers.md#reading-again-for-pictures-texts-and-unread-words).

## Encoding a text file is read in
<!-- id: encoding-text-file-read; keys: character set, charset, mojibake, wrong characters, decoding failure, code page, UTF-8; src: TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouth/Parsers/BookParser.swift, TextMouth/Parsers/TextFileDecoder.swift, TextMouth/Models/Book.swift, TextMouth/Models/TextEncodingRecord.swift, TextMouth/Models/BookInfo.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift -->

The encoding a text file is read in (FMT16): the content.md of a book that reads its file's text (`BookFormat.usesTextFileDecoder`: plain text, Markdown, HTML, CSV, and captions) is built from that file, whose bytes may name no encoding.
Every build of it reads the file in the encoding the book recorded when it was imported, or that the listener chose (encodingchoice), so a rebuild never moves the text under the book's saved places (the guess and the choice, in [Imports](imports-text-encodings.md)).
- Owner: the book, as Book.textEncodingRecord on its row (Book.textEncoding and textEncodingSource: the encoding, and who decided it) and BookMetadata.textEncodingRecord in its package record (Book.recordedTextEncodingRecord() gives the row's, else the record's).
  It is set by the import that guessed it, and again by the listener's re-read in another encoding.
  It is empty (TextEncodingRecord.unrecorded) for a book whose bytes named their encoding or that Windows-1252 reads right, and for every book imported before guesses were recorded.
- Who may write it: MarkdownCacheService.generateReportedCacheAnalyzeAndStamp, from the guess an import with guessingEncoding made (GeneratedCache.guessedEncoding) or, for a row that lost the encoding, from the record.
  LibraryViewModel.readTextAgain also writes it: it records the listener's choice, or the guess Automatic makes, with the text it reads (see [Reading a book again in another encoding](text-caches-rereads-edits.md)).
  No rebuild or migration guesses.
- How others observe it: MarkdownCacheService.encodingPolicy(of:decidingEncoding:) turns the book into the policy of a read.
  It is .guess for an import or an Automatic re-read (decidingEncoding set and no encoding or decision on the row), otherwise book.recordedTextEncodingRecord().policy.
  That policy is .chosen(identifier) for an encoding the listener chose, the recorded encoding (TextFileDecoder.EncodingPolicy.forBook(recording:)) for a guess, or the Windows-1252 fallback for a book with none.
  The two places that read a text file for a book both ask it: writeCache, which every generation passes through (the import, startup maintenance, Redo Text Extraction, the legacy migration, and the reader's regeneration), and extractedText(for:includesPages:).
  The launch's re-read for pages compares content.md with the text extractedText(for:includesPages:) reads, so the compare reads the file as the generation that wrote content.md did.
  When BookContentAnalysisService.load cannot write a cache for a book that has none, it parses the file straight (BookParser.parse(url:format:...encodingPolicy:)) with the same recorded policy, so the direct parse and the cache never start from different text.
  That direct parse runs under `TableExtraction` with the reading the book records, so every format reads its tables as content.md does; a Markdown book's reaches `MarkdownDocParser.parse` as `tables`.
  A book with no recorded encoding is read by the fallback, as every book was before guesses, so no rebuild changes a book already in the library.
  A recorded encoding that the bytes are not valid in, as a file changed since is, leaves them to the fallback too, and so does a book that lost the encoding from its row and its record both, as an older TextMouth's saves leave it: its next rebuild reads Windows-1252.
  A chosen encoding that the bytes are not valid in, as a file changed since is, is refused instead (TextEncodingError.invalidForChosenEncoding), never read by the fallback.

## Markdown parsed and refused for nesting
<!-- id: markdown-parsed-refused-nesting; keys: nested lists, deep nesting, parse limit, block quotes, recursion, too many levels; src: TextMouth/Services/MarkdownCacheService.swift, TextMouth/Parsers/MarkdownParser.swift, TextMouth/Parsers/ContentMarkdown.swift, TextMouth/Parsers/MarkdownNesting.swift, TextMouth/Parsers/RawChapterLines.swift, TextMouthModuleTests/MarkdownNestingTests.swift, TextMouthProductionTests/MarkdownNestingCacheTests.swift -->

Markdown parsed from content.md and Markdown refused for nesting: MarkdownCacheService has two parses of a cached Markdown file, both through MarkdownDocParser.parseChapter, which refuses past the nesting limit (MarkdownNesting, in [Shared helpers](../shared-helpers-values.md#markdownnesting)).
MarkdownCacheService.parseMultiChapterMarkdown, which Edit Text, rebuilds, the pages' re-read, and the exports commit text from, never drops a chapter that is refused and never reads it for a shorter text.
The chapter keeps its words as written as its text (`RawChapterLines.readingText`, B16: content.md's marker comments and backslash escapes left out).
One line is logged for the whole parse, MARKDOWN_NESTING_KEPT_RAW, counting the chapters kept raw of all the chapters and naming no title or word (see [Logs](logs.md)).
MarkdownCacheService.parseMultiChapterMarkdownRefusing, which writeCache calls for a text about to be written to content.md, throws the first refusal instead.
MarkdownCacheService.parseMultiChapterMarkdownNamingRefusal does the same for Edit Text and throws a RefusedChapter, which carries the refused chapter's number, so the refusal can name it ([Edited text](edited-text.md)).
So an import of a file nested too deeply is refused with the guard's sentence before anything is written, no content.md is left behind, and a refused rebuild keeps the old cache.
A third read, ContentMarkdown.chapterWithStructure, parses one chapter of a cached file again for the formatted Book content, with the same split and the same guard, and writes nothing.
A chapter the guard refuses throws, and the reader keeps it as written, with no structure to show (see [the page](../formatted-text.md#reading-the-structure)).
Tests: MarkdownNestingTests and MarkdownNestingCacheTests (the import area of Scripts/test/areas.conf).

## The content index
<!-- id: content-index; keys: table of contents, outline, stale index, golden digests, audiobook layout, chapter list; src: TextMouth/Parsers/BookContentIndex.swift, TextMouth/Parsers/DocumentContent.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouth/Models/BookInfo.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouthProductionTests/TextPipelineGoldenTests.swift, TextMouthProductionTests/TextPipelineFixtures.swift, TextMouth/Parsers/WordTally.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouthProductionTests/StoredWordCountTests.swift -->

The content index (BookContentIndex): chapter starts and lengths, word counts, headings with their offsets, totals, and, for audiobooks, the media layout and timing, with every clip of a chapter that plays several.
For a transcribed audiobook it also holds its transcript text's layer (BookContentIndex.transcript; see [Transcripts](package-records-places-and-files.md)).
A segmented audiobook's sections restored from the index (restoredAudioSegments()) hold their clips alone: a section's heading level and the headings that begin with it live in its chapter's headings, and its name clips only in the book's manifest.json.
- Owner: the package record, as its contentIndex.json (BookInfo.contentIndex), beside bookInfo.json.
  Its version is BookContentIndex.currentVersion ("1.0.0"). library.json keeps only the totals and contentIndexVersion, so launch never decodes every heading in the library.
- Who may write it: BookContentAnalysisService builds it (BookContentIndex.build) from parsed content, its words counted by `Chapter.wordCount(of:)`.
  That counts one for each run between white space, and by the average length of a word in the scripts that write no spaces (Chinese, Japanese, Thai, Lao, Khmer, and Burmese; `WordTally`).
  It is saved only through LibraryPersistenceService (saveContentAnalysis or saveBookInfo(for:contentIndex:)).
- How others observe it: BookContentAnalysisService.load uses a saved index only when it passes validationFailure(for:audioBaseURL:) and, for a text book, alignmentFailure(with:countingWords:) against the parsed chapters.
  One that fails is logged as CONTENT_INDEX_REJECTED and replaced by a fresh index.
  The reader takes headings, chapter offsets, and totals from the index inside its DocumentContent.
- Which version to change: a change to source extraction changes MarkdownCacheService.currentCacheVersion.
  A change only to how the reading text or the index is derived changes BookContentIndex.currentVersion instead, so existing Markdown is indexed again without converting every source.
  A change to how words are counted raises `WordTally.rule`, which the index keeps as `wordRule`: a load then counts the words again and saves them, and nothing else of the book is read anew.
  The launch's statistics pass does so beforehand for text books that hold few words for their length (`mayHoldOldWordCount(_:)`); a book kept only in the cloud waits for its download.
  Reading a Markdown table's rows as paragraphs, with one space between cells, changed neither version.
  The content.md is unchanged, and the change only adds breaks and spaces, so the saved index of every book it affects, a DOCX or Markdown book holding a Markdown table, no longer lines up with its reading text, fails the alignment check once (CONTENT_INDEX_REJECTED), and is rebuilt from the cache.
  Commas between cells changed neither either: a book keeps its reading through `Book.tableReading` and the content.md marker.
- What guards the output: TextPipelineGoldenTests hold the digests of what the text pipeline produced on main before the performance work, for TestData's books (its two untracked DAISY audio ZIPs only where a checkout has them), synthetic books, and generated EPUBs.
  The digests cover every content.md an import writes, the reading each book opens to (titles, text, headings, and word counts), and the converters' own output.
  A change meant to keep the output must leave them passing.
  A deliberate change of output, which changes one of the versions above, records the new digests, which each failure names, once the new output has been checked.
  TextPipelineBefore (TextMouthProductionTests/TextPipelineFixtures.swift) keeps the code each change replaced, for these tests and the benchmarks to compare with.

## How a book reads table cells
<!-- id: table-reading-commas; keys: B26, tableReading, table commas, TableExtraction, cellSeparator, TableRowMarkdown; src: TextMouth/Parsers/ContentMarkdown.swift, TextMouth/Parsers/MarkdownParser.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Models/Book.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/Feeds/FeedEpisodeImporter.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouthProductionTests/MarkdownTableReadingTests.swift, TextMouthProductionTests/TableCellPictureTests.swift, TextMouthProductionTests/TableCellPictureRereadTests.swift -->

- New imports, new feed articles, Reload from Web and Storage's Redo Text Extraction opt into `TableExtraction`.
  Automatic rebuilds follow `Book.tableReading`, else the lines content.md begins with.
  Rich text and OpenDocument always have commas (`BookFormat.alwaysReadsTableCommas`, FR125), and a book that never recorded them still doesn't, so no other device reads it again.
  A recorded reading holds even when content.md has lost those lines, and a Markdown file's own marker decides nothing (B92).
  With another reading, spreadsheets and all other books say [column names before cells](table-column-names.md).
  Replace Existing takes the new copy's reading.
- `TableExtraction.marked` puts the lines of `ContentMarkdown.TableLines` in front when conversion encountered a table or a source supporting pipe tables contains a pipe.
  They travel with the text in a place snapshot and change the cache digest.
  `TableReading.recorded(in:)` recovers the choice from them.
- `TableRowMarkdown` joins cells with words using `SheetBookWriter.cellSeparator`, a comma and a space.
  A page or destination at the start of a cell follows the separator.
  Blocks needing their own lines stand apart except in a heading label.
  A picture without a description that stands alone in its cell is a paragraph of its own after its row, and before the blocks of a cell that stands apart.
  It reads as the undescribed-picture note (FR62), unless it is decorative or an ornament, until Describe Pictures gives it words (B171).
  Markdown pipe tables also skip blank cells.
- When Redo must move places and the previous content.md is only in the cloud, it skips that book and counts it; a later Redo reads it again.

## Checking a book for equations
<!-- id: text-cache-equations; keys: FR83, maintenance, equationReaders, pageReaderVersion, EPUB spine, DTBook, KFX, Office; src: TextMouth/Models/PageReaderVersions.swift, TextMouth/Parsers/EquationSource.swift, TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/OfficePartPaths.swift, TextMouth/Parsers/PPTXDeckReader.swift, TextMouth/Parsers/KFXParser.swift, TextMouthModuleTests/EquationTests.swift, TextMouthProductionTests/TableCellPictureRereadTests.swift -->

An earlier reader could leave no trace of an equation.
Each affected format advances its [page reader version](page-markers.md#the-page-readers-version) one step, leaving the cache format alone.
`changeToldByText(of:)` first gives earlier changes their own tests.
If one already needs a new reading, the source check would be wasted.

Otherwise `EquationSource.contains(in:format:)` checks the source once on the maintenance queue.
It follows the EPUB spine, the DTBook selection, Word's document, notes, comments and linked margins, and the presentation's slide list and related text parts.
An unused OpenDocument object is no reason to read the book again.
An HTML comment or script mentioning math is no reason either.
The Kindle check distinguishes a KFX container named .azw from a MOBI book.

A match asks for the usual reread, with its checks for edits and its relocation of places, bookmarks and notes by their words.
Without a match the stamp alone advances, so the next launch has no search to do.
A missing or unreadable part alone never asks to replace a cache.

## Text cache fingerprints
<!-- id: text-cache-fingerprints; keys: change detection, mtime, iCloud placeholder, evicted file, file size; src: TextMouth/Parsers/TextCacheFingerprint.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/BookTextEditing.swift -->

Text cache fingerprints (TextCacheFingerprint): for the source and for content.md, the size, the modification time, and the MD5 digest, as they were when the cache was written.
Times are kept in nanoseconds but compared to the microsecond (FileStamp.hasSameModificationTime(as:)), since a sync service can give a file back with its time moved by a fraction of a microsecond.
An RTFD, being a folder, is stamped by the regular files in it (FileStamp(of:): their total size and latest modification time) and digested by its checksum (FileImportService.contentChecksum(of:format:)).
Both come from the walk its import used (regularFilePaths(in:)), which passes over hidden items and symbolic links.
Browsing the folder changes neither, and changing, adding, or removing a file in it changes both.
- Owner: the package record (state.textCacheFingerprint, also copied into the index), mirrored on the library row.
- Who may write it: MarkdownCacheService records them when it writes a cache, and BookTextEditSessions when it takes an edit.
  BookContentAnalysisService fingerprints a current cache written before fingerprints existed, once, the first time the cache passes every check; that result is saved by the usual save.
- How others observe it: BookContentAnalysisService.loadExistingCache compares the files' sizes and dates with the record before it trusts the cache or its index, and reads a file for its digest only when the size is unchanged but the date is not.
  A changed file is logged as CACHE_STALE and the cache is rebuilt from the source.
  Startup maintenance compares the sizes the library row recorded with the files, two stat calls a book, to find stale caches without reading anything.
  It reads for its digest only a content.md of the recorded size with another date (hasRedatedTextCache), which may hold an edit saved while TextMouth was closed (see [Edited text](edited-text.md)).
  One only touched keeps its digest, and the row records its new stamps, so the next launch reads nothing.
  A package's record is checked by completedTextCacheIndex when recovering an interrupted batch.
  A dataless file, whose content is only in the cloud, is never judged by the size and date it reports, since an evicted iCloud Drive file can report 0 bytes, and never read for its digest (FileStampComparison.dataless).
