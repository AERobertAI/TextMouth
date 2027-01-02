# Package records
<!-- id: package-records; keys: package, tmb, per-book state; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## The book record files
<!-- id: book-record-files; keys: package record, BookState, Codable, JSON file, storage, package folder, StoredBookRecord.toReplace, damaged record; src: TextMouth/Models/BookInfo.swift, TextMouth/Models/Book.swift, TextMouth/Models/TextEncodingRecord.swift, TextMouth/Models/LenientFields.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/Feeds/FeedEpisodeImporter.swift, TextMouth/Services/SavedFile+App.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/ViewModels/ContentAnalysisSummaryBuffer.swift -->

bookInfo.json and contentIndex.json: each package's record of its book (BookInfo), in two files.
bookInfo.json holds the metadata, the reading state, and the bookmarks, about a kilobyte, pretty-printed with sorted keys.
Beside it, contentIndex.json holds the content index alone, compact with sorted keys, since it can run to hundreds of kilobytes and changes only when the book is imported or analyzed.

- Owner: LibraryPersistenceService's metadata queue, for every save the running library makes.
  The record is built from a Book by Book.bookInfo(replacing:contentIndex:revisionFloor:).
  A braille book's table (BookMetadata.brailleTable, FMT21) and, for a Mac table, the liblouis version of this Mac's tables it was read with (BookMetadata.brailleTableVersion) are the row's, else the stored record's, so a row that lost either never erases it.
  Who chose the table (BookMetadata.brailleTableOrigin, brfguess, "guessed" or absent, an @LenientOptional) goes with it, but by the row's table.
  The row's origin is used when the row holds a table, so a choice in Book Settings, which clears the origin, replaces a guess the record holds.
  The stored record's origin is used only when the row holds none (The guess of English Braille, American Edition, in [Imports](imports-braille-tables.md)).
  A text book's guessed or chosen encoding (BookMetadata.textEncoding, FMT16) and who decided it (BookMetadata.textEncodingSource, encodingchoice) are kept as one (TextEncodingRecord), by a rule of their own.
  A decision the stored record holds is a re-read's, which LibraryViewModel.readTextAgain writes with the new text, through saveContentAnalysis(…textEncoding:), before the library row takes it, so only a write that decides anew (decidingTextEncoding, which only that save passes) replaces it.
  Any other save, a reading checkpoint among them, whether the row it writes lags behind the re-read or not and with or without a content index, writes the stored record's encoding and source back as they are, and never the old encoding beside the new text.
  Crash recovery followed the same rule already (ContentAnalysisSummary.apply(to:), below).
  Over a stored record that names no decision, only a guess or nothing, a row that holds either writes its own, its nil encoding included, and only a row that holds neither takes the stored record's.
  Both are @LenientOptional properties (Models/LenientFields.swift).
  A value that cannot be read decodes as none, logged as a repair, without failing the record around it, and a nil one is left out of the file.
  So the record of a book with neither is exactly as it was (Text files in other encodings, in [Imports](imports-text-encodings.md)).
- Who may write it: saveBookInfo(for:) and saveBookInfo(for:contentIndex:), which hold each book's newest snapshot for half a second and write only it; saveContentAnalysis (below); and flushPendingSave().
  A save of a book's state writes over the package's record (BookInfo.saveRecord(to:)).
  A record carrying an index writes contentIndex.json first, so bookInfo.json never names an index that is not on disk yet.
  One without leaves contentIndex.json as it is, so a reading checkpoint writes about a kilobyte.
  The record such a save replaces is read through `StoredBookRecord.toReplace(in:)`, bookInfo.json and whether the package keeps an index, never reading contentIndex.json (B262).
  A damaged one is set aside first, once for the same bytes, as `bookInfo.json.edited-<time>` (`PackageFileNames.isKeptMetadataCopy`), so it isn't synced, goes along into a new download's package, and is listed under Kept Copies; one that is empty or only zeros leaves no copy.
  One that is there and can't be read now fails the save, which is told and tried again, and nothing is written over it; one that is only in the cloud is left alone as below.
  A package written whole, by an import or a repair that separates a shared package, replaces both files (BookInfo.save(to:)), removing contentIndex.json when the record has no index; an import writes its new package's record so and reads it back (FileImportService.writeVerifiedRecord).
  Folder moves, migrations, and data-directory moves write records directly with Book.saveBookInfoThrowing, under the same revision rules but outside the queue's order.
  A move writes each staged copy's record as a save of its book does (saveBookInfoThrowing(contentIndex:inPackageAt:)), so the contentIndex.json it copied stays as it was, byte for byte.
  A record that is only in the cloud, or whose package or removal marker is, is neither read nor written by the queue, since reading it would download it.
  The book's saves go to library.json alone until the record is on this Mac again, with one BOOK_RECORD_IN_CLOUD line, and an analysis result for it is dropped.
- How others observe it: BookInfo.load(from:) reads bookInfo.json with the index from contentIndex.json.
  An index an older version kept inside bookInfo.json wins, and the next save moves it into its own file, while an older version reading a record written since finds no index and builds one once.
  A missing or damaged contentIndex.json leaves the record without an index, which the book's next load builds afresh, and a read refused because either file is only in the cloud is passed up rather than downloading it.
  Content analysis reads the saved index and fingerprints from the record (Book.storedBookInfo()), and saveContentAnalysis reads it back as a Book (Book(record:filePath:folderPath:tmbDirectoryName:home:)) to merge an analysis into.
  Orphan adoption, which also builds the provisional library while the index cannot be read, and importing a .tmb package (FileImportService.bookFromPackageInfo) rebuild library rows from records with that initializer too.
  Each leaves out the feed link its record may hold (Book.placedInLibraryFolder(), FR11), since a package in the Library folder is a book of the library's own.
  A feed's index rebuilds its rows the same way, keeping the link (see [Feed records](feeds.md)).

## A separate home for one book
<!-- id: temporary-library-home; keys: FR131, temporary book, library.json, checkpoints, backup, cache, delete private folder; src: TextMouth/Services/LibraryHome.swift, TextMouth/Base/MachineLocalPaths.swift, TextMouth/Models/Book.swift, TextMouth/Models/Library.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibraryViewModel+Bookmarks.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/DataDirectoryMigrator.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Services/Sync/StoreBackup.swift, TextMouthProductionTests/TemporaryLibraryTests.swift, TextMouthProductionTests/TemporaryBookHomeTests.swift -->

On Mac and iPhone, a `LibraryHome` tells the model and its books where their changes belong.
The default, `LibraryHome.shared`, follows the listener's data folder when it moves.
The home travels with a copy of a book or library in memory.
The model puts its home on an empty replacement before `libraryPublisher` sends it to readers, and never takes a private library in place of the listener's.
It adds no field to the listener's index or package records.
A function that takes only a book's ID also takes its home, without a default, so the compiler finds a caller that forgets it.

For a temporary book, pass the same result of `try LibraryHome.temporary()` to `LibraryViewModel(home:)` and the book's initializer.
The new home is a folder named with a UUID under `MachineLocalPaths.temporaryBooks` in Application Support, which only the owner may enter.
Creation fails if the folder overlaps the data folder, leads elsewhere, allows other users access or cannot be kept local and excluded from backups.
The source goes in `Book.tmb` inside that folder.
The book's pictures and audio follow the package.
Working copies and caches named by book ID go beside it, so even two books with the same ID have separate files.
So do the notes of work that a stop can interrupt, which only the home's own model settles or clears.

The private model starts no library maintenance or sync, makes no folder, moves no book, forgets no password and keeps no book on all devices.
Its serial queue saves bookmarks and the reading place in the package record, with no separate index or checkpoint journal.
A queued save holds the book after the model has gone away.
`LibraryHome.waitForSaves()` waits for that queue, and throws if the latest save failed.
The editors of text, audio, transcripts and manifests, a reread, and an audio conversion still save through `LibraryPersistenceService` alone, which refuses a private book: each needs a way through the home before a reader offers it for one.

`LibraryHome.remove()` waits for the last save too, and takes the home off the disk with the book, its caches and all that an import left there.
Nothing tells it a path: it takes the one folder that `temporary()` made for this home, known by its `FileIdentity`, and leaves anything else that has the name by then.
It renames the folder first, to `.removing-` and a UUID, so nothing can take its place between the look and the removal.
A folder with such a name is what a stop left of a removal, and nobody's book.
No link in it is followed, and the listener's own home never goes.

`LibraryPersistenceService` checks ownership before replacing any waiting work.
It refuses a private library, even an empty one, and private rows alone, which would empty the listener's index.
One private row that strays among the listener's books is left out of the index, the feeds, the sync and the search.
The rest is saved, since the listener would not hear of a refused save, and the debug log says that a row strayed.
A repair goes by the names of packages, so it refuses such a library as a whole.
`tmouth` writes into no private home.
`SyncEngine.record` checks before comparing with the baseline, since an empty library could otherwise mean removing every book.
`TemporaryLibraryTests` compares both index and journal, the sync baseline and the listener's package files byte for byte.
`TemporaryBookHomeTests` tries the removal on homes with links in them and on exchanged folders.

## Importing into a separate home
<!-- id: temporary-book-import; keys: FR131, SeveralBooksFound, claim, unclaimed book, private import, ImportRun.home, independent copy; src: TextMouth/Services/TemporaryBook.swift, TextMouth/Services/LibraryHome.swift, TextMouth/Services/ImportFailure.swift, TextMouth/Services/ImportStaging.swift, TextMouth/Services/ArchiveExtraction.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/FileImportService+Packages.swift, TextMouth/Services/FileImportService+Collections.swift, TextMouth/Services/Protection/SealedBook.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/ViewModels/ImportProgress.swift, TextMouthProductionTests/TemporaryBookImportTests.swift, TextMouthProductionTests/TemporaryBookHomeTests.swift, TextMouthProductionTests/TemporaryBookTestSupport.swift -->

`LibraryViewModel.importTemporaryBook(from:)` is the one way in, on Mac and iPhone, for a command that opens a file or a folder without adding it to the library.
It runs on the import queue with the import's progress and Cancel, and gives back a `TemporaryBook`, the owner of the finished book, or why there is none.

It is the library's own import with another destination, `ImportRun.home`, which `TemporaryBook.make` sets for the import's thread.
`ImportStaging` builds the package inside that home and publishes it there with one rename, and archives are unpacked there, so a failed or cancelled import leaves nothing once the home is gone.
Meanwhile the book's own home is `LibraryHome.staged(at:)`, whose paths lead into the staged package.
Code of the import that goes to a folder of the listener's has to ask `ImportRun.home` first.

- The source is only read, "After Importing a Book" isn't asked, and the import history doesn't hear of it.
- The book is always a new copy with an ID of its own, whatever the library holds, since much that the process keeps goes by the ID alone.
- Nobody is asked anything: the import's guess of a braille code or a text encoding stands, and a protected archive is refused.
  A protected file becomes a locked book, and no remembered password is tried.
  Once it is unlocked, a file that TextMouth protected is unpacked inside the home to be read (`SealedBook.read`).
- Several books in an archive or a folder make none: `SeveralBooksFound` names them.
  `WebSource.archiveMember` chooses one of an archive's by its path there.
- Twice the source's size, with a package's hidden files, has to be free on the home's volume.
- Of a `.tmb` package only the plain files come along, with their places, bookmarks and edits (`ImportStaging.copyPlainFiles(of:)`).
  Links, the sync's `.storeCopy.json`, a removal marker, the feed and the web address stay behind.
  The copy's record gets the new ID before the text is read, since a reading asks only the book's own record (`Book.ownStoredRecord`).
- The import runs in the log's private scope (`DiagnosticLog.protectedBookID`), so no line names the file, the title or the folder.

Until somebody claims the book, ending or losing its `TemporaryBook` removes the home.
`claim()` gives one reader the model of this one book, once, and from then on only `end()` removes the home.
Removals take their turn on a queue that `TemporaryBook.waitForRemovals()` waits for.

`TemporaryBookImportTests` compares each kind of item with its import into the library.
It also compares the item, the library and the private folder before and after an import that ends, fails or is cancelled.
`TemporaryBookHomeTests` covers the owner's states.

## Revisions
<!-- id: revisions; keys: revision counter, revisionFloor, record version, monotonic; src: TextMouth/Models/BookInfo.swift, TextMouth/Models/Book.swift, TextMouth/Services/LibraryPersistenceService.swift -->

Revisions.

- Owner: BookState.revision, in each record.
- Who may write it: every write stores one more than the record it replaces, and never less than one more than the highest revision this process has written for the book, so a book's revisions only rise, across restarts too.
- How others observe it: no decision rests on a revision.
  Whether an analysis still applies is decided by the book's content (below).

## Analysis-owned fields
<!-- id: analysis-owned-fields; keys: word count, extraction progress, analysis result, text extraction; src: TextMouth/Models/Book.swift, TextMouth/Models/TextEncodingRecord.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/ContentAnalysisSummaryBuffer.swift, TextMouth/ViewModels/TextExtractionProgress.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/Views/ContentView.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/Views/Settings/PhoneLibraryStorageRows.swift -->

Analysis-owned fields.

- Owner: the content analysis.
  Book.ContentAnalysisFields travel together with the content index.
  They are the word and character counts, the audio duration, the content index version, the cache format version, the text cache fingerprint, the record of an edit taken (Book.editedText, B12-OCT), and the page reader that wrote content.md (Book.pageReaderVersion, PG09).
  The cache and its fingerprint are described in [Text caches and content indexes](text-caches.md), the page reader in [Page markers and the page reader's version](page-markers.md), and the edit taken in [Edited text](edited-text.md).
  Book.applyContentAnalysis drops editedText once an analysis records a content.md digest other than the edit's, and leaves pageReaderVersion as it is, since only a generation says which page reader wrote the text.
- Who may write it: LibraryPersistenceService.saveContentAnalysis merges a finished analysis into the book's latest durable state, on the metadata queue: the snapshot still waiting there, or else the record on disk.
  Only the analysis fields and the index change, and, when the caller passes one (textEncoding, which a re-read in another encoding does), the book's encoding and who decided it.
  A result is dropped, with one CONTENT_ANALYSIS_DROPPED log line, when that state describes other content: another MD5 hash, format, or file path, or another book's record.
  So is one measured from another content.md than the record describes and the file holds (isOvertaken); a reader's queued save then keeps the place alone.
  A save that carries no index keeps the stored index and its fields, so neither kind of write undoes the other.
  The reader commits a fresh index of its own through LibraryViewModel.updateContentIndex.
- How others observe it: a library row takes the committed fields and keeps its own reading state, settings, and metadata.
  The text cache batch and the statistics pass hand each finished book's fields to LibraryViewModel.analysisSummaries (ContentAnalysisSummaryBuffer).
  It gives the rows all that arrived in one change of library and one save, at most half a second after the first of them (flushInterval), when a pass ends, and when TextMouth quits.
  A summary a crash loses is recovered from the book's record by the next launch's batch.
  A summary also carries the encoding the book's record keeps for a text file, and who decided it (ContentAnalysisSummary.textEncoding and textEncodingSource, FMT16 and encodingchoice).
  A row that holds no encoding and no decision takes them, and so does a row whose record holds the listener's own decision.
  A re-read writes that decision into the record with its new text before the row takes it, so a row a stop left behind catches up when its analysis is recovered.
  A row that holds a guess of its own otherwise keeps it; a recovered summary takes the pair only from the book's own record (Text files in other encodings, in [Imports](imports-text-encodings.md)).
  `LibraryViewModel.textExtraction` owns the batch's progress separately to limit redraws.
  On the iPhone, `PhoneTextExtractionProgress` observes that progress in the Library and in Storage for both launch updates and manual extraction.
  `TextExtractionProgress.redo` also runs manual extraction for both apps, holding background time on the phone and keeping the result in `lastRedo` across Settings presentations.

## Metadata reader version
<!-- id: metadata-reader-version; keys: EPUB author, Unknown author, launch refresh, outdated metadata; src: TextMouth/Services/FileImportService.swift, TextMouth/Models/Book.swift, TextMouth/Models/BookInfo.swift, TextMouth/Models/BookDetails.swift, TextMouth/Parsers/NamedDetails.swift, TextMouth/Models/SemanticVersion.swift, TextMouth/Parsers/EPUBParser.swift, TextMouth/Parsers/BrailleFileReader.swift, TextMouth/ViewModels/LibraryViewModel+MetadataRefresh.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/ReaderViewModel+LibraryUpdates.swift, TextMouth/Services/StorageGeneration.swift, TextMouth/Services/MaintenanceFileAccess.swift -->

The metadata reader's version: which reader last read a book's file for its title and author.

- Owner: ImportedFileMetadata.readerVersion(for:), the version of the reader every import uses, by format, so that a better reader of one format reads only that format's books again.
  `ImportedFileMetadata.read` uses each format's own reader for documents, comics, audio and e-books.
  For braille it reads [the PEF head or BRF title page](imports-braille.md#names) and the package metadata of BARD braille books and eBraille.
  It never reads a plain text, Markdown, HTML, web archive, or SSML file (readsFile(of:)).
  The version is stamped on the row as Book.metadataReaderVersion and, with the book's next save, in its record (BookMetadata.metadataReaderVersion), so a library rebuilt from its records reads again only the books saved before that.
  SemanticVersion.isOutdated(stored:current:) judges it as it judges the text cache's format version, so a stamp a newer TextMouth left in a shared library is never undone.
- Who may write it: an import stamps the row it makes (importFileWithReport).
  The launch's metadata refresh (LibraryViewModel.refreshOutdatedMetadata, in LibraryViewModel+MetadataRefresh.swift) reads the file of every row an older reader stamped, or none, but a feed item's (FR11), whose title and author come from its feed.
  It reads off the main thread with the same reader, each read as storage work a data-directory move waits for (StorageWork.metadataRefresh), and stamps every row read.
  Each file is read with an empty fallback title (ImportedFileMetadata.read(from:format:fallbackTitle:)), so a file that names no title names none.
  What it names for the fields the refresh may replace goes into a MetadataReading (Book.MetadataField.refreshable: the title, the author, the publication fields and the details below), an author only when it names someone.
  The values a row takes are decided on the main actor, of the row as it is then, so a field edited by hand while the pass ran stays (refreshedValues(of:from:)).
  A row takes no field its record of hand edits names (hand edits, below).
  A row whose record has been kept since its import (Book.HandEdits.sinceImport) takes every other refreshable field whose value differs.
  On an older row the reader leaves the title, any known author, and an EPUB's publisher and date alone, since each may be an unrecorded edit.
  It fills a missing language or ISBN, and another format's missing publisher or date, which no editor offered before FR133.
  The details (`MetadataField.details`, from the series to the contributors) are taken on every row unless typed by hand, since their edits were recorded from the first; the number goes with its series.
  The row can take a whole list of authors or narrators even when its first name or its line hasn't changed.
  After refreshing the other fields, `applyMetadataReadings` checks that the list begins with the row's author or makes the row's narrator line, that the field wasn't edited by hand, and that the stored details are readable.
  The refresh records no edit of its own, and a row with a field replaced has its record written as any edit of it would.
  A book whose files are in the cloud is left unstamped and counted in the pass's CloudSkips (MaintenancePass.metadataRefresh; see [Maintenance in a cloud library](cloud-state.md)).
  A book whose format keeps no metadata in its file, or whose content is an RTFD's folder, is stamped without a look.
  A folder of tracks is read only for the details that the row lacks.
- How others observe it: updateContentCachesAndStatistics runs the refresh first, then the text cache batch, then the statistics.
  The rows take what was read in one change of the library and one save (applyMetadataReadings), and one METADATA_REFRESH line in the debug log counts the books read, the fields replaced, and the rows they were replaced on (metadataRefreshLogLine(read:replaced:rows:)).
  A reader follows a new author as it follows any edit (ReaderViewModel+LibraryUpdates).

## A book's details and its lists of names
<!-- id: book-details-lists; keys: BookDetails, NamedDetails, coauthors, narrators, contributors, epubISBN, older versions, SealedBook; src: TextMouth/Models/BookDetails.swift, TextMouth/Parsers/NamedDetails.swift, TextMouth/Models/Book.swift, TextMouth/Models/Sync/BookSharedValues.swift, TextMouth/Services/Protection/BookProtection.swift -->

- `Book.author` keeps the first author, for sorting and for older versions, and `BookDetails.authors` the whole list, first name included, when there are several.
  `Book.authorNames` takes the field first, so an edit there can change or clear the credit without reviving a name from the stored list.
- The narrator field keeps the narrators as one line, joined by commas, and `BookDetails.narrators` the separate names.
  The names count only while they make exactly that line, so an older version can still edit it.
- No list leaves room for a later reading of the file; an empty one says that the other names were removed.
- Translators, editors, and subjects are text with a name to a line, and a contributor is a line with the role after a tab.
  calibre's own entry (`bkp`) stays in the list for the file, and `NamedDetails.creditedContributors` leaves it out of Book Settings and exports.
- Publisher, publication date, language, and ISBN stand in the row's `epub…` fields for every kind of book.
- An older version writes back the keys it doesn't know, within the details too (V04).
- Sync sends each field as [a shared value](library-sync.md#a-books-data-and-its-shared-values) of its own, the first author apart.
  The lists are `coauthors`, without the first author, and `narrators`.
  An older version has one field for all authors: a name that the line typed there holds leaves the list (`Book.furtherAuthors`).
  The ISBN travels only once it was edited by hand, so that the number of an imported edition makes no duplicate elsewhere.
- A protected book's row keeps the title and the first author, and protecting a book retires the other details' shared values; the sealed record brings them back.
- The EPUB reader and both writers use [the same author credits](../shared-helpers-parsers.md#xmlelementindex).

## Hand edits
<!-- id: hand-edits; keys: manual edit, user-edited fields, edit flags, metadata override; src: TextMouth/Models/Book.swift, TextMouth/Models/BookInfo.swift, TextMouth/Models/LenientFields.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/FileImportService+Packages.swift, TextMouth/Services/FileImportService+Recording.swift, TextMouth/Services/Feeds/FeedEpisodeImporter.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+MetadataRefresh.swift, TextMouth/ViewModels/ReaderViewModel+Bookmarks.swift, TextMouth/Views/Reader/MetadataEditorView.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/Views/Library/LibraryBookInfoLoader.swift, TextMouth/Views/Library/BookSettingsSheet.swift, TextMouth/Views/Feeds/FeedInfoSheet.swift -->

Hand edits (FR06): which of a book's metadata fields the user edited by hand.

- Owner: Book.handEdits, a Book.HandEdits (Models/Book.swift, under Hand Edits), on the row and, as BookMetadata.handEdits, in bookInfo.json.
  It holds the Book.MetadataFields edited (title, author, the publication fields, audioAlbum, audioGenre, and audioYear), kept in MetadataField.allCases order, each once, so a record is always written as the same bytes.
  An edit of one of the details (`MetadataField.details`) is noted in `Book.details` (`BookDetails`), beside its value.
  It also holds sinceImport, whether the record has been kept since the book's import, so that it names every hand edit.
  A nil record means nothing was recorded: every row saved before the record existed, and every book since that the file import did not make, until an editor's save begins its record.
  library.json decodes it leniently (LenientFields.optionalValue), a record that can't be read counting as none.
  A field name a later TextMouth writes is kept and written back, though 0.6.9 and earlier drop one they don't know (B119), and a record without sinceImport reads as begun by an edit.
  The record passes both ways between the row and bookInfo.json (makeBookInfo() and Book(record:filePath:folderPath:tmbDirectoryName:home:)), and Book.EditableMetadata carries it, so a reader's copy takes the row's through libraryFields.
- Who may write it: LibraryViewModel.updateBookMetadata(_:of:contentHash:), the one save every metadata editor goes through.
  The editors that call it are those of Edit Details… in [Book Settings](book-settings.md): on the Mac SimpleDetailsEditor, for a plain text, Markdown, or HTML book, EPUBMetadataEditor, and AudioMetadataEditor, and on the iPhone PhoneBookDetailsEditor's three.
  The EPUB editor is the library's and the reader's (ReaderViewModel.saveEPUBMetadata(_:openedAs:writeToFile:writer:)), through LibraryViewModel.saveEPUBMetadata(_:openedAs:for:writingToFile:writer:).
  The audio editor is the library's directly and the reader's through saveAudioMetadata(_:openedAs:).
  It takes a Book.MetadataEdit: the values of the fields the editor shows, as it opened with them and as they were saved.
  Its changes (MetadataEdit.changes) are the fields saved with a value other than the one the editor opened with, a field it opened without counting as opened empty, and each is saved without the blanks and line breaks around it.
  A field is a change only when the typed text differs from what the editor opened with and so does the trimmed text, so blanks over an empty field are no change and mark nothing, "Press " saves as "Press", and a value an older version saved with blanks, left alone, is not rewritten.
  The trimming is in changes and not in the edit's init, which would have made every such untouched field a change.
  An editor shows a value nothing knew as empty (Book.storedEPUBMetadata and storedAudioMetadata, which Book Settings shows for a book only in the cloud), so such a field saved empty is no change and stays nil, and the book's file gives its value once the book is downloaded.
  Book.applyMetadataEdit(_:) applies the changes alone to the row as it is at the save, and marks exactly those through Book.markEditedByHand(_:), which begins a record with sinceImport false on a row without one; nothing removes a field.
  Every other field keeps the row's value, so a change another window or the launch metadata refresh made while the editor was open is neither put back nor marked, and the row's record keeps every field it gained meanwhile.
  A save with no change and no new content hash writes nothing.
  Every editor keeps what it opened with in @State, since whoever shows it may make it again with newer values, as Book Settings does when the library changes the book.
  EPUBMetadataEditor and AudioMetadataEditor each pass the values the editor opened with to Save alongside the edits.
  SimpleBookDetails, in both apps' editors, trims what is typed as Save does (values(title:author:details:)), from which edit(from:title:author:details:) makes the edit, or nil for a blank title.
  LibraryViewModel.saveEPUBMetadata, asked to write the library's copy of the EPUB file, writes it with the row as the edit leaves it laid over the editor's metadata (mergingEditableEPUBMetadata(_:)), and passes the written file's hash as contentHash.
  The save returns the row as saved, whose record the reader's copy takes.
  The reader's saves then show the saved row over the edit, and its audio save of a book no longer in the library changes nothing and says so (MetadataEditorWording.notInLibrary(title:), the sentence every metadata editor's save says when the book has left the library).
  HandEdits.noneSinceImport is the record FileImportService.importFileWithReport begins on every book it makes (each single-file format, a DAISY book's folder, package file, or navigation file, a text-only DAISY archive, and each book of a ZIP batch), beside the metadata reader version it stamps.
  It does so since that reader read its title and author in the very file the launch refresh reads again.
  New from Text (importText), recordings (importRecording), a feed's downloads (FeedEpisodeImporter), and archives of audio tracks or of a DAISY audio book (stagedAudioBook) begin none, and a package keeps what its record carries (bookFromPackageInfo, orphan adoption; reconstructedBook has none).
  An episode's or article's Book Settings while it is in its feed (Book.hasReadOnlyBookInfo, FR11's branch C) has no Edit Details….
  Each detail of a book (BookInfoDetail) is drawn by BookFact as one element, with a spoken value where it differs, as a duration does; on the Mac its value can be selected.
  LibraryViewModel.feedTitle(of:) names the feed, for Book Settings and Speak Info.
### How hand edits are shown
<!-- id: hand-edits-shown; keys: edited by hand, accessibility label, recorded field, metadata editor label; src: TextMouth/Views/Reader/MetadataEditorView.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/Views/Library/LibraryView.swift -->

- How others observe it: the launch metadata refresh never replaces a recorded field (the metadata reader's version, above).
  MetadataEditorWording.fieldLabel(_:for:in:) (Views/Reader/MetadataEditorView.swift) adds MetadataEditorWording.editedByHand, "edited by hand", to the accessibility label of a recorded field's control, as in "Book title, edited by hand".
  BookDetailsEditor passes the recorded fields to the editors in `editedByHand`, from the book as BookSettingsModel has it: the reader's copy while one is open, which every save of the row brings up to date, or else the library's row.

## The reading state of a record and its row
<!-- id: reading-state-record-row; keys: stale row, cloud library, two Macs, later place, movedToLibrary, Replace Existing, positionClock, takeNewerRecordedState; src: TextMouth/Models/Book+ReadingState.swift, TextMouth/Models/Book.swift, TextMouth/Models/BookInfo.swift, TextMouth/ViewModels/ReaderViewModel.swift, TextMouth/ViewModels/ReaderViewModel+SavedPlaces.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/ViewModels/LibraryViewModel+FeedItemMove.swift, TextMouthProductionTests/StaleRowGuardTests.swift -->

A library in the cloud shared by two Macs can leave a Mac's library row behind its book's record, which the other Mac wrote.
`Book.ReadingState` (Models/Book+ReadingState.swift) is a view of fields `Book` already keeps, so it adds nothing to a file: the place, the playback times, the bookmarks, the skipped headings (their three lists), and the book's own settings.
`Book.readingState(standingAgainst:)` is the one rule that weighs a row against its record:
- The record's state stands only when its place was saved later than the row's, compared to the second (`ReadingPosition.isSavedLater(than:)`, since both files keep the date to the second); a tie keeps the row's, and a place beats none.
  Going back is a later place too.
- The bookmarks, skipped headings, playback times, and settings go with the later place as one, not merged: a union of bookmarks would bring back each one deleted where the book was read last, since nothing marks a deletion yet.
  A bookmark or setting changed, without moving, on the Mac whose place is the earlier gives way to the other Mac's.
- The last-opened date is the later of the two.
- On one Mac the record is written from the row, so the row's state stands, as it always did.

It runs at every write of the record (`Book.bookInfo(replacing:contentIndex:revisionFloor:…)`), so a row that lags never writes its older state over the record's, and when a reader opens the book (`ReaderViewModel.takeNewerRecordedState(_:)`, from `LoadedContent.recordedState`).
Only the first load of a reader, the opening (`hasOpened`), weighs the record: a later load, as after an edit of the text, keeps this reader's own saves.
A place saved without moving keeps the date it was saved with, so opening a book never makes an old place the later one, and `close()` saves only a place that moved (`savePositionIfMoved()`), as a quit does.
`savePosition()` never puts the place of a reader at rest over a later one in the library's row, such as one the sync brought (B197).
A moved place is dated by `positionClock`, but never earlier than a second after the place it moves on from, so a clock set back cannot date a move before the last save.
A place that moves only because its book changed (its text read again or edited, its tracks reordered, its audio cut) says nothing of the listener, so it must never win over later reading (`ReadingPosition.dateOnceMoved`, B197).
One with its words keeps its date; one without, such as an audiobook's, takes the next second, which wins over its own older copies and loses to any reading after it.
A live place published while nothing plays and the cursor rests at the saved place is no move.

`BookMetadata.movedToLibrary` is the time Move to Library… made a feed's download the library's own.
It is record-only, like the transcript note: the move's write passes it, and every other write keeps the stored record's.
The launch's move of downloads into their feeds refuses a book whose record holds it, whatever a feed's record says, and a book whose record is only in the cloud waits for a later launch (`FEED_DOWNLOAD_MOVE_REFUSED`, see [Feed items](library-index-reading-feeds.md)).
Replace Existing reads the old record's note before the old package goes and writes it into the new record.
A move made before the note existed carries none, and none is added.


## Keys a later TextMouth adds
<!-- id: unknown-keys-kept; keys: V04, UnknownKeys, StoredKeyScan, JSONValue, forward compatibility, downgrade, unknown member; src: TextMouth/Base/UnknownKeys.swift, TextMouth/Base/StoredKeyScan.swift, TextMouth/Base/JSONValue.swift, TextMouth/Models/Book.swift, TextMouth/Models/BookInfo.swift, TextMouth/Services/ConfigService.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouthProductionTests/UnknownKeysTests.swift -->

A key a later TextMouth adds is read with its object, held beside its fields as UnknownKeys, and written back as it was, so saving in an older TextMouth loses nothing (V04).
- It keeps them for a library row (Book and every record in it), a package record (BookInfo's top level, metadata, state, and the transcript note), config.json's top level, library.json's sections, folders and reading list, reading_stats.json's top level, and a feed index's rows.
- A known key always wins: unknown members are written first, then the type's own fields.
- An object changed in place keeps its keys; one made anew (a reading position at another place, fingerprints of rewritten files) starts with none, since a later version's note would describe the old object.
  A position saved again at its place keeps its keys (ReadingPosition.keepingUnknownKeys(ofSamePlaceIn:)), so a later TextMouth must treat its own keys as possibly stale.
- Unknown keys take part in == (a change only in one must be noticed by a save) and not in hashing; FeedBookLink's == stays feed and item.
- Values are JSONValue: exact above Int64.max, not kept to the last place past UInt64 or past 17 fraction places; keys are written sorted.
- Each hand-written encoder is held to the bytes and field list of a plain struct's, so a file with no unknown keys is written exactly as before.
- Merges carry them (bookInfo(replacing:), the standing reading state, Move to Library's note, config's save and merge); Replace Existing keeps the old row's, not the old package record's.
- StoredKeyScan looks through a file's bytes first for a name its schema lacks, and only a file that may hold one is decoded key by key (about 5 ms for 2.4 MB, against 14 ms on a 22 ms decode); it answers "may hold" whenever unsure.
- Not kept: feed records (Feeds/ID.json), substitutions.json, config.json's keyboard-shortcut and sound-assignment maps, and removedFromLibrary.json.
- UnknownKeysTests loads TestData/stored-v0.4.11 (files written by v0.4.11's own writers) and saves them byte for byte; a setting added since goes in its settingsAddedSince0411.
