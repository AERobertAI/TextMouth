# Kept texts, re-reads, and edited text
<!-- id: text-caches-rereads-edits; keys: kept text, re-read, edit; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## Kept reading text
<!-- id: kept-reading-text; keys: parse cache, large book, opening speed, machine-local, Caches folder, reading text file, performance; src: TextMouth/Services/ReadingTextCache.swift, TextMouth/Search/ContentFileIdentity.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/ViewModels/ReaderViewModel.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+Feeds.swift, TextMouth/Models/CloudStorageContract.swift, TextMouth/Services/BookTextEditing.swift -->

Kept reading text (ReadingTextCache, PERF22): this Mac's copy of a large text book's reading text (each chapter's title, text, and headings as parsed), at `MachineLocalPaths.readingTextCache/<book ID>.readingtext`, for a content.md of at least 1 MiB.
The file is a prefix ("TMRT", the layout version, the header length), a JSON header (the producer, the ReadingTextKey, the chapter entries, each with its title, UTF-8 length, headings, pages, and pictures), then the UTF-8 chapter texts.
The layout is ReadingTextCache.formatVersion, 3 since each chapter's pictures (PictureLine), 2 with each chapter's pages (PG01); a file of an older layout is never read, and is removed as unusable.
- Who may write it: BookContentAnalysisService.loadExistingCache, only when given the cache (only ReaderViewModel.readContent passes it), after parsing a content.md its record vouches for, in the background (storeInBackground: a partial file renamed into place).
  MarkdownCacheService.writeCache, LibraryViewModel.removeDeletedBook, BookTextEditSessions, when it takes an edit, and LibraryViewModel.settleFeedFileRemovals(_:failures:), with which every removal of a feed item's file ends (FR11's branches A2 and B), remove a book's file.
  ReadingTextCache.removeExpired removes files unused for a day (by modification time, which each use refreshes), at startLibrary and after each store.
- How others observe it: used instead of parsing when the fingerprints verify, the saved index validates and was measured from the same content.md, and the key matches.
  The key is the record's content.md digest, its ContentFileIdentity of size, modification time, inode, and status-change time, and the book title, together with the producer (BookContentIndex.currentVersion and the build identity) and the layout.
  The chapters must pass alignmentFailure(with:countingWords: false).
  Otherwise the book is parsed; a damaged or mismatched file is logged as READING_TEXT_CACHE_REJECTED and removed. content.md is read only for a digest or a parse.

## Reading a book again in another encoding
<!-- id: reading-book-again-another-encoding; keys: change encoding, re-extract, wrong characters, TextRereads, re-read; src: TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouth/Services/TranscriptInstallation.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/Models/BookTextEditWording.swift, TextMouth/Views/Settings/StorageSettingsView.swift -->

Reading a book again in another encoding (encodingchoice): the one-book form of Redo Text Extraction that the listener asks for from Book Information's Text Encoding pop-up (the sheet and its model, in [Windows](windows-sheets.md); the decoding, in [Imports](imports-text-encodings.md)).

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

- Other kinds of re-read: readTextAgain(bookID:choosing:access:) takes a TextRereadChoice: .textEncoding, .brailleFileCode, .brailleTable, .brailleFileCodeAndTable, .htmlReading, .tableReading (FR58), .marginReading (DR15, DR16), and .reloadedFile (Reload from Web).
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
  Changes to a web page's reading, spreadsheet column names, any of the three Documents settings or a scan's text share the first sentence without "in another encoding".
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

## Edited text
<!-- id: edited-text; keys: external editor, hand edit, kept copy, text editor, word processor, backup copy, Edit With; src: TextMouth/Services/BookTextEditing.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/Models/BookTextEditWording.swift, TextMouth/Services/TranscriptEdit.swift, TextMouth/Services/TranscriptEditAlignment.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/LibraryIndexQuarantine.swift, TextMouth/Services/SavedFile+App.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Services/FileImportService+Packages.swift, TextMouth/ViewModels/LibraryViewModel+TextEdits.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/LibraryBookUpdates.swift, TextMouth/ViewModels/ReaderViewModel.swift, TextMouth/ViewModels/ReaderViewModel+EditedText.swift, TextMouth/ViewModels/ReaderViewModel+LibraryUpdates.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/App/MenuCommands.swift, TextMouth/Models/Book.swift, TextMouth/Services/TranscriptTextLoader.swift, TextMouth/Services/TranscriptStore.swift, TextMouth/Services/TranscriptTextBuilder.swift, TextMouth/Models/PlaceRelocator.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Models/BookInfo.swift, TextMouth/Services/FileImportService.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/Services/FileEventWatcher.swift -->

Edited text (FR05): a text book's content.md, or a transcribed audiobook's, an episode's in its feed included, since a transcript is the listener's own work and stays in the episode's package when its download goes, never a feed article's (BookTextEditor.canEditText(of:isTranscribed:), FR11).
The user edits it in an editor of their own (Edit Text in Default Editor and Edit Text With…).
- Owner: BookTextEditSessions.shared, one session for each book being edited.
  Its baseline is BookTextBaseline: the fingerprints of the source, a text book's own file or a transcribed audiobook's transcript.json, as BookTextEditSessions.sourceURL(of:) names it, and of content.md, taken when the edit began, or when TextMouth last took or rebuilt the text.
  A session also holds the edit the last check refused, and a copy a rebuild under way kept.
  BookTextEditor.shared, on the main actor, starts sessions, for a text book or an audiobook whose package holds a transcript (looked for off the main thread), and for no book that is being read again in another encoding (LibraryViewModel.readingAgainRefusal(of:), asked again after its dialogs).
  It watches each content.md with the app's shared FileEventWatcher (see [The config.json mirror](preferences.md#the-configjson-mirror)), which checks 0.75 seconds after the last change, follows a file an editor's save replaces, and listens to no file only in the cloud, and says what happened.
  A session ends when its book leaves the library (a check that finds no row, as for a feed episode whose download was deleted, announces BookTextEditWording.stoppedBookGone once: endBecauseBookIsGone).
  It also ends when Replace Existing puts a new copy in its place (ST04, in [Imports](imports-duplicates.md)).
  The book keeps its ID, so no check finds it gone, but the text being edited went with the old copy: BookTextEditor.endBecauseBookWasReplaced(_:title:) announces BookTextEditWording.stoppedBookReplaced once.
  It also ends when its transcript is replaced or deleted (BookTextEditor.pauseEditing(of:), which lets a check running finish, takes an edit saved but not yet checked through BookTextEditSessions.settlePendingEdit(of:), and ends the session).
  A change that fails calls resumeEditing(of:), which begins the session again from a fresh baseline.
  It also ends when the listener has its file read again in another encoding (LibraryViewModel.readTextAgain pauses the session the same way; see Reading a book again in another encoding, above).
  So a re-read that is refused begins it again and one that goes ahead leaves it ended, with BookTextEditWording.stoppedBookReadAgain in the announcement.
  It also ends when TextMouth quits.
  The record of an edit taken, for a text book, is Book.editedText (B12-OCT): an EditedText, the digest of the content.md the edit left and when it was taken.
  The check that takes the edit sets it (LibraryPersistenceService.saveContentAnalysis(…editedText:)).
  The package record keeps it (BookInfo.state.editedText), so a library rebuilt from its records still keeps the user's text.
  It is an analysis-owned field, which Book.applyContentAnalysis drops once an analysis records a content.md digest other than the edit's, as when Redo Text Extraction wrote the source's text or another edit was taken.

### Who may write edited text
<!-- id: edited-text-writers; keys: edit check, settlePendingEdit, TEXT_EDIT_KEPT, keepCopy, held edit; src: TextMouth/Services/BookTextEditing.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/TranscriptEdit.swift, TextMouth/ViewModels/LibraryViewModel+TextEdits.swift -->

- Who may write it: the user's editor.
  Checks run on the sessions' serial queue, as storage work (StorageBoundary.perform(.contentAnalysis)): when content.md settles, when TextMouth becomes active, and before a reader reads the book.
  A check takes an edit when content.md changed and the source did not: it parses it, saves the new index with new fingerprints at the current cache format (LibraryPersistenceService.saveContentAnalysis), and drops the book's kept reading text.
  A transcribed audiobook's edit is taken into its transcript instead (TranscriptStore.takeEdit): TranscriptEditing.apply lays the parsed chapters over the transcript's sentences (TranscriptEditAlignment).
  Each sentence takes the words that stand for it and keeps its time, a changed one drops its words' timings (TranscriptSentence.rewrite(as:)), and one whose every word went is removed.
  The file transcript.json is written with editedAt, and the audio index's layer is saved with that transcript.json as its source and the user's content.md, with only its time lines refreshed, as its cache, so no load writes the text again over the edit.
  A transcript.json that changed meanwhile refuses the edit (`.transcriptChanged`), a save that lands during the exchange is kept (`installText`), and a layer the index or the record refuses undoes only the edit's own writes.
  Before any sentence is aligned, TranscriptEditing.checkOutsideSentences refuses what the transcript has nowhere to keep.
  That is a chapter heading that is not the one the text builder writes from the audio's chapter title (TranscriptTextBuilder.headingTitle(of:number:)), renamed, removed, or added (TranscriptEditError.headingChanged).
  It is also words besides the heading in a chapter without sentences (wordsWithoutSentences).
  An edit it can't take (a BookTextEditRefusal; failed covers an audiobook whose audio changed since it was transcribed) is first kept beside content.md as content.md.edited- and the time.
  The copy is made by keepCopy(of:bytes:), through SavedFile.preserveUnusable and LibraryIndexQuarantine under TextMouthPaths.keptTextCopyMarker.
  An earlier copy of the same bytes is used again.
  A chapter that nests quotes, lists, or emphasis past the reader's limit is one such refusal, since the exports cannot walk it.
  The check parses through MarkdownCacheService.parseMultiChapterMarkdownNamingRefusal, which throws a RefusedChapter in place of keeping the chapter raw as a read does, and BookTextEditing refuses with .nestedTooDeeply(chapter:limit:).
  BookTextEditWording names the chapter by its number: "Text not updated: chapter 3 of the edited text of TITLE nests quotes, lists, or emphasis more than 128 levels deep, which TextMouth can't read safely."
  Its second sentence says to flatten it in the editor and save again, or undo the change, and that until then the book keeps the text it had.
  A text with no chapter markers says "the edited text of TITLE", and the held book's reason says "its chapter 3 nests", or "it nests".
  - While an edit not taken stands beside an unchanged source, nothing replaces content.md.
    ReaderViewModel.readContent asks settlePendingEdit(of:), which answers readTaken, readAsUsual, or hold.
    The answer hold throws BookTextEditPending for a text book, which the reader shows in place of the book (loadHeldByTextEdit) until an edit is taken, and leaves out only an audiobook's transcript text, its audio loading and playing as ever.
    For an audiobook the reader keeps the reason (ReaderViewModel.transcriptWithheld, TranscriptTextWithheld.editHeld(_:keptCopy:)), which Search in Book says (see [The reader](reader-navigation.md); BookTextEditWording.heldReason(_:forAudiobook:)).
  - MarkdownCacheService.writeCache, the one path every rebuild of a text book's content.md takes, calls permitTextRebuild(of:writing:) before it replaces the file.
    That keeps any other text it would replace (TEXT_EDIT_KEPT) and refuses over an edit not taken (TEXT_EDIT_HELD), so the cache batch and Redo Text Extraction skip that book.
    Redo counts the books it left so and those it couldn't read (`BookTally`), and Storage settings say how many (`textReextractionOutcome(skippedInCloud:heldByEdits:unread:)`, shortening spoken titles over 60 characters).
    BookTextEditSessions.textRebuilt(_:writing:fingerprint:) then makes the written text the session's baseline.
    TranscriptTextLoader.writeText calls it too, for the text of a transcript it writes again (its sessions argument: the app's for the loader's rebuild, none for an install, which pauses the session first), so TextMouth's own rewrite is never taken for the listener's edit.
    For a book no session watches, it keeps the text content.md holds beside it before the rebuild (keepTextSavedWithoutSession(of:replacedBy:), TEXT_EDIT_KEPT), including when the source file was gone or refused.
    It does so when that isn't what the book's record says TextMouth last wrote or took there, and also when it is an edit taken (Book.editedText, B12-OCT), which only Redo Text Extraction replaces.
    It refuses the rebuild when no copy can be made.
  - A finished edit is kept by automatic re-reads (B12-OCT): BookTextEditSessions.holdsTakenEdit(_:access:) is true when the book records an edit taken (Book.editedText) and content.md still has exactly that edit's digest.
    It reads nothing of a book that records no edit, and counts a content.md only in the cloud, missing, or unreadable as not matching.
    Then no automatic generation replaces the text: MarkdownCacheService.writeCache throws EditedTextKept before it reads the source, and logs one TEXT_EDIT_KEPT line naming the title only.
    It does so unless replacingEditedText is set, which only Redo Text Extraction (updateTextCache's force) and a re-read in another encoding (readTextAgain) set.
    The launch batch's committedTextCache indexes the text as it is and commits it with the current cache format once (keptText), so the batch does not visit the book at every launch, and a reader that meets EditedTextKept reads content.md as it is.
    Redo Text Extraction reads the file over the edit after keepTextSavedWithoutSession has kept the text as content.md.edited- and the time, and refuses the rebuild when no copy can be made; TextMouth deletes no copy itself.
    A re-read in another encoding keeps the copy itself first (keptUnwrittenText, above) and refuses when it can't (TextEncodingWording.editNotKeptRefusal(bookTitle:)).

### Edits saved while no session watched
<!-- id: edited-text-launch; keys: launch batch, TEXT_EDIT_ADOPTED, statistics pass, kept copies, saved while closed; src: TextMouth/Services/BookTextEditing.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/FileImportService.swift -->

  - Launch's cache batch takes an edit saved while no session watched, as while TextMouth was closed.
    For a book whose content.md no longer matches its row's fingerprints, and which no earlier run committed, it checks content.md as a session's save is checked.
    It checks against the fingerprints the book's record keeps (BookTextEditSessions.settleEditSavedWhileClosed, recordedTextCacheFingerprint(of:access:)).
    An edit beside an unchanged source is taken when it parses, logged as TEXT_EDIT_ADOPTED and announced to no one; any other is kept beside content.md, and the cache is rebuilt from the source.
  - The statistics pass skips books being edited (commitStatistics).
  - FileImportService.isPackageContentName (TextMouthPaths.isKeptTextCopy) keeps the copies out of the candidates for the book's own file.

### How readers see an edit
<!-- id: edited-text-readers; keys: text replaced, cursor follows, Text updated, announcement, unsessioned edit; src: TextMouth/ViewModels/LibraryViewModel+TextEdits.swift, TextMouth/ViewModels/ReaderViewModel+EditedText.swift, TextMouth/ViewModels/LibraryBookUpdates.swift, TextMouth/Models/BookTextEditWording.swift -->

- How others observe it: LibraryViewModel.commitTextEdit applies the analysis to the row and sends what the edit holds (BookTextEdit.text).
  It sends LibraryBookUpdates.textReplaced for a text book's DocumentContent, and transcriptReplaced for an audiobook's TranscriptText, which ReaderViewModel.showTranscript(_:) shows as the book plays on.
  Readers show a text book's new text (ReaderViewModel+EditedText), the cursor at the same words (PlaceRelocator.relocate(_:from:to:), with the places, in [Moving places at every load and Edit Text edit](package-records-places-and-files.md)), playing on if they were.
  A reader still loading shows it once loaded, and a reader held over an edit opens the book with it.
  VoiceOver hears "Text updated" (a feed episode's first edit taken in a session adds where its transcript stays: BookTextEditWording.updatedInFeed, with BookTextEditor.announcedFeedNotes keeping the episodes told of).
  It also hears why an edit wasn't taken, with the copy's name, once for each saved version, and where a rebuild kept replaced text, once for each copy.
  Each is heard only while TextMouth is active, or as soon as it becomes so.
  An edit saved while TextMouth isn't running has no session: a text book's is taken by the next launch's batch, or kept beside content.md by whatever rebuilds the text first, as a reader that opens the book before the batch reaches it does.
  A transcribed audiobook's edit is rebuilt over once TranscriptTextLoader has kept it beside content.md (see [Transcripts](package-records-places-and-files.md)).

### The iPhone's editor
<!-- id: edited-text-iphone-editor; keys: PhoneFileEditorHub, PhoneEditCheckResults, Edit Text…, Edit Manifest…, put back, FR84; src: TextMouth/Phone/PhoneFileEditor.swift, TextMouth/Phone/PhoneBookTextEditing.swift, TextMouth/Phone/PhoneBookManifestEditing.swift, TextMouth/Platform/iOS/Services/BookTextEditor+iOS.swift, TextMouth/Platform/iOS/Views/Editor/PhoneFileEditorPresentations.swift -->

The iPhone edits content.md, manifest.json, interface_text.json, and the [transcript cleanup's rules](transcript-cleanup.md#clean-up-transcript-on-the-iphone) in one screen (FR84).
- Owner: `PhoneFileEditorHub.shared` holds the one `PhoneFileEditorModel` on screen; a `PhoneFileEditorDocument` gives its text, save, and close.
- The sessions are the Mac's: `PhoneBookTextEditing` begins one from `LibraryViewModel.textEditBaseline(of:access:)`, and `PhoneBookManifestEditing` one from `BookManifestFile.prepare`.
  Save writes the file as a person's editor would and has the session check it, so the take, the commit, and the refreshes are the code above.
- A save waits for its own check: `PhoneEditCheckResults` queues a marker behind it on the sessions' queue and the main queue, then reads what the report recorded.
- A refused save stays in the file while the editor is open.
  As the editor closes, the bytes last taken are written back, only while the file still holds the refused bytes (by digest), so a rebuild's text is kept.
- A session `pauseEditing(of:)` ended begins again at the next Save; a replaced book refuses it with `BookTextEditWording.stoppedBookReplaced`.
- The iPhone's `BookManifestEditor.handle(_:for:in:)` gives the library an edit found outside the editor, as the Mac's does (FR18).
- `PhoneFileEditorDrafts` keeps unsaved changes in `MachineLocalPaths.editorDrafts`, never synced; a save taken or Discard removes them, and a failed write logs `EDITOR_DRAFT_NOT_KEPT`.
- Clearing the model starts dismissal, while the editor still covers the control that opened it.
  Once the cover has gone, `PhoneFileEditorHub.screenDismissed()` notifies the opener to [return VoiceOver](voiceover-landing.md#where-voiceover-lands) and queues any words from Save.
- `PhoneFileEditorLimits` holds the largest text and the text system, which `PhoneFileEditorMemoryTests` measures.

## Kept Copies on the Mac and the iPhone
<!-- id: phone-restore-text; keys: Kept Copies, Put Back, KeptCopiesModel, KeptCopiesSheet, KeptCopiesRow, pauseEditing; src: TextMouth/Phone/KeptCopiesModel.swift, TextMouth/Phone/PhoneBookTextEditing.swift, TextMouth/Phone/PhoneKeptCopy.swift, TextMouth/Platform/iOS/Views/Library/PhoneKeptCopies.swift, TextMouth/Platform/macOS/Views/KeptCopiesSheet.swift, TextMouth/Views/Library/KeptCopiesRow.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift -->

Both apps' lists stand on `KeptCopiesModel`.
On the Mac, `View.offeringKeptCopies(of:in:)` opens `KeptCopiesSheet` from the three Book Information sheets, whose row is `KeptCopiesRow`; it asks to return VoiceOver on close (`VoiceOverFocus(returnsVoiceOverOnClose: true)`) and asks nothing as it opens.
On the Mac, Put Back pauses an Edit Text session open in another app and resumes it (`BookTextEditor.pauseEditing`).
On the iPhone, on return from a share or a completed change, the refreshed list asks for the same copy, a neighbor if that copy has gone, or the title if the list is empty.
Closing the list returns to Kept Copies in Book Information if that row remains.
The row presents the list, so the row stays as it is while the list shows, even after the last copy is deleted.
`KeptCopiesUITests` puts a copy back and deletes the rest through the list.

`PhoneKeptCopy` excludes the active source and checks the selected file's identity again at use.
`PhoneBookTextEditing` takes Put Back through the edit session so transcript checks and reader relocation still run.
Before the atomic write it preserves the exact previous bytes, checking the session and those bytes both before and after preservation.
A newer save stops the replacement.
See [Copies that stay on one device](library-sync-store.md#copies-that-stay-on-one-device).
