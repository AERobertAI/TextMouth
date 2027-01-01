# Kept texts and re-reads
<!-- id: text-caches-rereads-edits; keys: kept text, re-read; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## Kept reading text
<!-- id: kept-reading-text; keys: parse cache, large book, opening speed, machine-local, Caches folder, reading text file, performance; src: TextMouth/Services/ReadingTextCache.swift, TextMouth/Search/ContentFileIdentity.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/ViewModels/ReaderViewModel.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+Feeds.swift, TextMouth/Models/CloudStorageContract.swift, TextMouth/Services/BookTextEditing.swift, TextMouthProductionTests/ReadingTextCacheTests.swift -->

Kept reading text (ReadingTextCache, PERF22): this Mac's copy of a large text book's reading text (each chapter's title, text, and headings as parsed), at `MachineLocalPaths.readingTextCache/<book ID>.readingtext`, for a content.md of at least 1 MiB.
The file is a prefix ("TMRT", the layout version, the header length), a JSON header (the producer, the ReadingTextKey and the chapter entries), then the UTF-8 chapter texts.
The file ends with the SHA-256 of all before it; a copy that doesn't match is removed and the book parsed again.
Each entry gives the title, UTF-8 length, headings, pages and pictures.
Version 6 adds [equation marks](page-markers.md#the-comment-after-an-equation) only to chapters that have them (FR129).
Earlier layouts added column names (5, FR25), a braille page's optional print name (4, FR68), pictures (3) and pages (2, PG01).
An older file is discarded and the book parsed again.
- Who may write it: BookContentAnalysisService.loadExistingCache, only when given the cache (only ReaderViewModel.readContent passes it), after parsing a content.md its record vouches for, in the background (storeInBackground: a partial file renamed into place).
  MarkdownCacheService.writeCache, LibraryViewModel.removeDeletedBook, BookTextEditSessions, when it takes an edit, and LibraryViewModel.settleFeedFileRemovals(_:failures:), with which every removal of a feed item's file ends (FR11's branches A2 and B), remove a book's file.
  ReadingTextCache.removeExpired removes files unused for a day (by modification time, which each use refreshes), at startLibrary and after each store.
- How others observe it: used instead of parsing when the fingerprints verify, the saved index validates and was measured from the same content.md, and the key matches.
  The key is the record's content.md digest, its ContentFileIdentity of size, modification time, inode, and status-change time, and the book title, together with the producer (BookContentIndex.currentVersion and the build identity) and the layout.
  Before restoring a chapter, both the ordinary cache and [the sealed copy](protected-books.md) check each picture against the chapter's UTF-16 length.
  Check that the offset lies within the text before subtracting it from the length.
  A picture must span at least one unit and fit in the remainder.
  Adding a damaged offset and length could overflow before the chapter could be rejected.
  The chapters must pass `alignmentFailure(with:countingWords:)` with word counting off.
  Otherwise the book is parsed; a damaged or mismatched file is logged as READING_TEXT_CACHE_REJECTED and removed. content.md is read only for a digest or a parse.

## Reading a book again in another encoding
<!-- id: reading-book-again-another-encoding; keys: change encoding, re-extract, wrong characters, TextRereads, re-read; src: TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouth/Services/TranscriptInstallation.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/Models/BookTextEditWording.swift, TextMouth/Views/Settings/StorageSettingsView.swift -->

Reading a book again in another encoding (encodingchoice) is the one-book form of Redo Text Extraction, which the listener asks for from Book Settings' Text Encoding pop-up.
[Book Settings](book-settings.md#the-text-encoding-pop-up) has the sheet and its model, [Imports](imports-text-encodings.md) the decoding.

### Owner and the steps of a re-read
<!-- id: owner-steps-re-read; keys: re-read steps, rollback, restore content.md, main thread; src: TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/StorageGeneration.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/Models/BookTextEditWording.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/Services/TranscriptInstallation.swift, TextMouth/ViewModels/BookExportModel.swift, TextMouth/Models/LibraryCloudWording.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouth/Services/BookTextEditing.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/ViewModels/LibraryBookUpdates.swift, TextMouth/Models/Book.swift -->

- Owner: LibraryViewModel.booksBeingReadAgain (ViewModels/LibraryViewModel.swift), a Set of book IDs on the main actor, not published: the books whose text is being read again, from the moment the listener confirms until the library row has the new reading.

#### The steps of a re-read
<!-- id: re-read-steps; keys: readTextAgain, rereadText, rereadFiles, validatedChoice, rollback, announcement; src: TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/Services/TranscriptInstallation.swift, TextMouth/Models/BookTextEditWording.swift, TextMouth/Services/LibraryPersistenceService.swift -->

- Who may write it: LibraryViewModel.readTextAgain(bookID:choosing:quietly:access:) (ViewModels/LibraryViewModel+TextEncoding.swift), on the main actor, in this order.
  1. It refuses a book that has left the library (TextEncodingWording.bookGoneRefusal) and one that no longer offers the choice (failedRefusal).
     It then refuses whatever textEncodingChangeRefusal(of:) says, which the pop-up asked too before it confirmed:
     - another operation holding the storage work (StorageBoundary.shared.heldFor, worded by StorageBusyError, as Replace Existing words it),
     - the library's text being read again (isExtracting: the launch's batch, Redo Text Extraction),
     - the book being read again already, and
     - the book being exported (BookExportModel.booksBeingExported).
  2. It adds the book to booksBeingReadAgain, which a defer removes again however the work ends.
  3. A book being edited with Edit Text is no refusal.
     BookTextEditor.pauseEditing(of:) lets a check running finish, takes an edit saved and not yet checked, and ends the session, since the session watches the content.md that is about to be replaced and would take the new reading for an edit.
     A re-read that is refused afterwards begins the session again from a fresh baseline (resumeEditing(of:)), so the listener's later saves are still taken; one that goes ahead leaves it ended, and the one announcement says so (BookTextEditWording.stoppedBookReadAgain).
  4. rereadText(of:as:access:isOpenInReader:) does the work off the main actor (OffMainWork), in one piece of storage work (StorageBoundary.shared.perform(.textExtraction)).
     So a folder edit or a data-directory move that begins meanwhile waits for it, and the book's package never moves between content.md's write and the record's commit.
     It rebases the book to the data directory in use now, refuses a book with a file only in the cloud (LibraryCloudWording.notDownloaded(titles:)) before it reads anything, and reads through the access, so nothing is downloaded.
  5. rereadFiles(of:as:access:isOpenInReader:) goes in this order:
     - (a) for a choice, validatedChoice(of:for:) reads the file strictly in each identifier of the option's name before anything is written, and gives the record of the first that reads every byte, as chosen, or the not-valid refusal naming the encoding, "Nothing was changed.";
     - (b) keptUnwrittenText(of:access:) keeps content.md beside the new text when it holds text TextMouth did not write, an edit on record (Book.editedText) or a save no edit took (DuplicateReplacement.holdsUnwrittenText(_:of:hasher:), which Replace Existing asks too).
       The copy is named as BookTextEditSessions.keepCopy(of:bytes:) names the copies Edit Text keeps, and the step throws UnwrittenTextNotKept when it can't;
     - (c) MarkdownCacheService.generateReportedCacheAnalyzeAndStamp(for:replacingEditedText: true, decidingEncoding:) reads the file again with the record set on the book, a choice's, or an empty one with guessing on for Automatic.
       It moves the book's places with the text (T06, in [Package records](package-records-places-and-files.md));
     - (d) the record Automatic keeps is the guess it made, if any, with the source automatic (TextEncodingRecord(identifier: updated.textEncoding, source: .automatic)), so a choice made before it leaves the row and the record alike;
     - (e) after access.requireOnThisMac(book, reading: .all) has checked that no file went to the cloud meanwhile, LibraryPersistenceService.saveContentAnalysis(…textEncoding:) commits the analysis, the moved places, and the encoding in one write of the book's record.
       The encoding is committed as a decision that replaces the record's (Book.bookInfo(replacing:contentIndex:revisionFloor:decidingTextEncoding:), in [Package records](package-records.md)).
  6. If anything after content.md's write throws, or the record takes nothing (CommitDropped: its file was replaced or moved), PackageFileBeforeInstall (Services/TranscriptInstallation.swift) puts the old content.md back, its bytes and its dates.
     A transcript's install uses it to put back what it wrote.
     The old content.md goes back since the record still describes it and no later load should take the new reading for text changed by hand.
     Committing the record first would not do, because the record's fingerprint of content.md exists only after the write.
     A put-back that fails logs a line with the tag TEXT_ENCODING_CHANGED.
  7. The result, a TextReread (readAgain, with a TextCacheUpdate, the reading for VoiceOver, and the copy kept, or refused, with the sentence), returns to the main actor.
     LibraryViewModel.applyTextCacheUpdate(_:atOnce: true) gives the row the analysis whether or not a reader has the book open, after flushing the summaries waiting for it (analysisSummaries.flush()) so none lands over it.
     It tells a reader that has the book open through LibraryBookUpdates.textReplaced.
     Which readers have it open is asked at the commit, from the work's thread (audioEditActivity.isOpenInReader, as the batch asks it), so a reader opened during the read is given the new text too.
     The batch's updateProgress calls the same method without atOnce.
  8. The announcement (TextEncodingWording.readAgainAnnouncement(bookTitle:reading:keptCopy:stoppedEditing:)) is spoken once for the whole, and returned as the outcome, which the pop-up's sheet shows only when it is a failure.
     One TEXT_ENCODING_CHANGED line goes to the storage log (textEncodingLogLine(title:record:keptCopy:)).
     It holds the title, then "read again as IDENTIFIER, chosen", "read again automatically, as IDENTIFIER, guessed", or "read again automatically, with no encoding to record", and "; its earlier text was kept as COPY NAME" when a copy was kept.
     It holds no text of the book.

### Braille file characters and tables
<!-- id: braille-file-characters-tables; keys: liblouis, braille tables, BRF code, table choice; src: TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/Parsers/BrailleTableCatalog.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/ViewModels/ContentAnalysisSummaryBuffer.swift, TextMouth/Models/Book.swift -->

- Other kinds of re-read: readTextAgain(bookID:choosing:access:) takes a TextRereadChoice: .textEncoding, .brailleFileCode, .brailleTable, .brailleFileCodeAndTable, .htmlReading, .tableReading (FR58, FR25), .marginReading (DR15, DR16), and .reloadedFile (Reload from Web).
  The .brailleFileCode choice is a BRF or BRL book's file characters.
  The .brailleTable choice is a braille book's braille code (FMT21), from the Braille Code pop-up, on any braille book that is not a feed's item (Book.offersBrailleTableChoice).
  The .brailleFileCodeAndTable choice is both in one re-read, which Replace Existing uses when the listener chose both for the old copy.
  Each is offered by isOffered(to:), refused by what textEncodingChangeRefusal(of:) says, and run through the same steps 1 to 8.
  A table is set on the book (settingBrailleTable(_:on:): the row's table and its version, BrailleTableCatalog.versionToRecord(forTable:)) before the file is read.
  LibraryPersistenceService.saveContentAnalysis(…brailleTable:) commits the table and its version with the analysis and the moved places, as a decision that replaces the record's (BrailleTableDecision).
  ContentAnalysisSummary carries the table and its version to the row, committed and recovered, and Book.LibraryFields carries them to an open reader, so it follows a re-read.
  Book.bookInfo(replacing:) keeps the stored record's table version only when the row names the same table, so a book read again from one of this Mac's tables to a bundled one keeps none of the Mac table's.
  The announcement says "“Ledger” is now read as THE TABLE'S WORDS."
  (BrailleTableCatalog.description(ofTableID:)), and one BRAILLE_TABLE_CHANGED line goes to the storage log (brailleTableLogLine(title:table:keptCopy:)), after BRAILLE_FILE_CODE_CHANGED for the file characters, in that order for the two in one (rereadLogLines(title:choice:update:keptCopy:)).
  Both name the title and the stored value, and no text of the book.

### Refusals while a re-read runs
<!-- id: refusals-while-re-read-runs; keys: busy, concurrent, error message, blocked; src: TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift -->

- How others observe it: readingAgainRefusal(of:) says "TextMouth is reading “TITLE” again in another encoding.
  Try again when that finishes."
  (TextEncodingWording.readingAgainRefusal(bookTitle:)) for a book in booksBeingReadAgain, or, with no ID, for any, and names the work under way.
  TextRereads.begin(_:for:) records a TextRereadWork for each book (TextRereads.works, forgotten once the book leaves bookIDs).
  It is .encoding, .brailleFileCode, .brailleCode, .replacement, .webPage, .tableReading, .marginReading, .travelingEdit for a text edited on another device, .scannedPages for one chosen after a scan was read again, or .passwordRemoval.
  Its refusal(bookTitle:) is the encoding's sentence, "TextMouth is reading “TITLE” again with other braille file characters.
  Try again when that finishes.", "TextMouth is reading “TITLE” again with another braille code.
  Try again when that finishes.", or, for Replace Existing, "TextMouth is replacing “TITLE” with the new copy.
  Try again when that finishes."; a book marked by setting bookIDs directly, with no work, is worded by its format as before.
  Changes to a web page's reading, column names before table cells, any of the three Documents settings or a scan's text share the first sentence without "in another encoding".
  Remove the password says "TextMouth is removing the password from “TITLE”.
  Try again when that finishes."
  The quit panel's sentence names no kind, so it is true of each.
  Four entry points ask it, so each waits in the same words and none leaves a content.md from one run beside the record of another:
  - a second re-read (textEncodingChangeRefusal(of:));
  - Edit Text (BookTextEditor.edit(_:choosingApp:in:from:), which announces it and opens nothing, before it looks at the book and again after its dialogs, since a re-read may begin while they are open);
  - Redo Text Extraction (redoAllTextExtraction starts no pass, and redoAllTextExtractionReturningOutcome returns the failure, which Storage settings' status line shows and VoiceOver announces; it said nothing before); and
  - Replace Existing (replacementRefusal(of:), as DuplicateReplacement.Refusal.readingAgain, whose sentence is said as it is).

### A quit while a re-read runs
<!-- id: quit-while-re-read-runs; keys: shut down, Command Q, shutdown, delay quit, background task, beginHold; src: TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/App/QuitHold.swift, TextMouth/Phone/PhoneAppModel.swift, TextMouth/Services/RereadJournal.swift, TextMouth/Services/TranscriptInstallation.swift -->

- A quit (0.4.4): TextRereads.quitWork is a QuitHold.Work (kind "text re-reads") that a quit waits for, until every re-read has written its text and its record, for 10 seconds at most (TextRereads.longestQuitWait).
  The whole quit is in [Launch](../launch.md).
  - A quit the person asks for is cancelled while it waits, and TextMouth asks to quit again afterwards.
    It says "TextMouth is finishing up before it quits: reading a book's text again.
    It quits when that is done." in a panel and through VoiceOver, or "reading the text of 3 books again" when several run.
  - A second Command-Q or the Dock's Quit meanwhile is cancelled too and says the same words again, so it no longer quits at once and cuts the re-read off.
- The iPhone has no quit to wait in: TextRereads.beginHold takes one hold, a background task (PhoneAppModel sets it to PhoneLifeCycle.beginHold), from the first book being read again until none is.
  A background task ends after a time iOS chooses, and iOS may then end the app.
- A stop between content.md's write and the record's: RereadJournal keeps content.md and contentIndex.json as they were, bytes and times, in MachineLocalPaths.rereadJournals.
  It is there from before the re-read replaces content.md until the record is written or everything is put back.
  LibraryViewModel.settleStoppedRereads(access:) runs first in updateContentCachesAndStatistics, before any pass or reader looks at a book's text.
  For each journal a stop left (RereadJournal.leftovers, never one of a re-read under way), recover(_:access:) asks the record: when its fingerprint of content.md is that of the content.md there, the book is whole and only the journal goes.
  A single reread and a batch both record the digest they intend to install in `Record.batchDigest`.
  An absent file or a matching write permits rollback of text and index.
  Different bytes or an old journal without that digest leave the current text in place and preserve the earlier text beside it.
  A journal stays when the text or the record is only in the cloud, and when its book is not in the library that opened.
  A batch journals local text before replacing it and rolls back on a failed record save.
  `RereadJournal.leftovers()` orders interrupted writes newest first so each recovery sees the text the next write replaced.
  One REREAD_JOURNAL line in the storage log names the title.
  A book whose two files can't be kept so is not read again (TextEncodingWording.failedRefusal).

## A scan read beside its text
<!-- id: scan-read-beside-its-text; keys: Read Again, Use Better Pages, Leave As It Is, poorer pages, ScanQuestion, offeredReaders; src: TextMouth/Services/HeldTextReading.swift, TextMouth/ViewModels/LibraryViewModel+ScanReadings.swift, TextMouth/ViewModels/ReaderViewModel+ScanQuestion.swift, TextMouth/ViewModels/TextExtractionProgress.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Parsers/PDFTextParser.swift -->

A scan's new reading can wait beside the text its book keeps (B225, FU98).
- Owner: `HeldTextReadings`, one JSON file a book in `MachineLocalPaths.heldTextReadings`, with both texts to choose from and the digests of the file read and the text compared with.
  It stays on the device: a book's text doesn't sync, so each device asks for its own.
- Who writes it: Redo Text Extraction (`TextSource.fileAskingFirst`) and Read Again (`readScanAgain(_:access:)`), when every page was read and some have less text.
  `settle(_:with:access:)` writes the text chosen as any re-read is, whole or not at all, and only over the very text the reading was made beside.
- When it goes: with the answer, with new text committed, with the deleted book, and once the book's file or content.md no longer fits it (`BookTextEditSessions.textCacheVerification(of:access:)`).
  The launch's sweep takes those of books that left the library (`sweepLeftoverTexts(of:access:then:)`).
- Who asks: the reader once as it opens a silent book (`lookForScanQuestion()`), and Storage settings once the listener is in its window (`TextExtractionProgress.askAboutPoorerPages(in:rowsAppeared:)`).
  Leave As It Is and Change Nothing stamp the book with the page reader of now, unless its file was replaced, which the next launch reads.
