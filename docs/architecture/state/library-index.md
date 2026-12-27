# The library index
<!-- id: library-index; keys: library.json, folders, sort order, persistence; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## The library
<!-- id: library; keys: library model, sort settings, autosave, debounce, ObservableObject; src: TextMouth/Models/Library.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/Services/LibraryPersistenceService.swift -->

The library: every book's row, the folders, each location's sort, and the reading list (see [The reading list](library-index-reading-feeds.md)).

### Who owns the library and its sort keys
<!-- id: who-owns-library-sort-keys; keys: sort settings key, reserved folder names, folder name, view sort, FolderSortSetting; src: TextMouth/Models/Library.swift, TextMouth/Models/LibrarySortState.swift, TextMouth/Models/LibraryViewDefinition.swift, TextMouth/Models/BookFolder.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibraryViewsSettingsActions.swift -->

Owner: LibraryViewModel.library, published on the main actor.
It is the live copy; library.json, with each feed's own index (see [Feed items](library-index-reading-feeds.md)), is its saved form.
Each location's sort is kept in folderSortSettings under the location's key (LibraryLocation.sortSettingsKey).
The key is a folder's path in Folders, and in every other category a reserved key (LibraryCategory.sortSettingsKey: __allItems__, __unopened__, __recent__, and __readingList__, under which nothing is saved).
No folder may take a reserved key as its name (BookFolder.reservedNames, made from those keys and the former No Folder category's __noFolder__).
The Feeds view and each view the listener made (LibraryViewDefinition.sortSettingsKey) keep their sorts under "/views/" and the view's stored identity (LibraryViewDefinition.sortSettingsKeyPrefix), as "/views/Feeds" or "/views/" and a UUID.
A folder path never begins with "/", so no folder can take such a key and BookFolder.reservedNames needs no more names.
And renaming, moving, deleting, and repairing folders never touch these keys, which are not valid library paths.
The Library tab's commands write them through LibraryViewsSettingsActions: Duplicate copies the sort shown to the copy's key, Delete removes the deleted view's key, and Restore Default removes the restored view's key, or, for Unopened, writes its shipped sort under __unopened__.
The editor's Sort By and Order save under the same key as the Sort menu.
An older TextMouth keeps these keys, reading every key of folderSortSettings and writing them back.

### Who may write the library
<!-- id: who-may-write-library; keys: save queue, debounce, atomic write, library index, checkpoint journal, flush, autosave, OnDiskMemory; src: TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/SavedFile+App.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/LibraryLoadResult.swift, TextMouth/Services/DataDirectoryMigrator.swift, TextMouth/Services/ConflictCopies.swift -->

Who may write it: LibraryViewModel and its extensions, on the main actor.
Each change is followed by save(), which hands a snapshot to LibraryPersistenceService.save(_:).
That waits half a second on the service's serial queue, and only the newest snapshot is written, so an older snapshot never lands after a newer one.
A reading checkpoint goes through saveReadingCheckpoint(_:of:writingWithin:) instead, which lets its snapshot wait up to five minutes (readingCheckpointDelay), since the book's record holds the checkpoint meanwhile.
Any ordinary save writes it sooner, and writePendingIndexSoon() brings it forward when a reader closes (unregisterOpenBook) and when a record cannot take its checkpoint, being only in the cloud or failing to be written.
Until an index write holds every checkpoint, ReadingCheckpointJournal names the books whose records are ahead in reading-checkpoints.json, noting each before its record is written.
And launch's repair gives each book it names its record's newer position and last-opened date (booksWithCheckpointsAhead() and adoptNewerRecordedPositions). flushPendingSave() writes a waiting snapshot before the app quits.
The save queue writes changed [feed indexes](library-index-reading-feeds.md) first, then the library’s own books as compact JSON with sorted keys.
`SavedFile.OnDiskMemory` remembers the bytes read or written in this directory.
A save can skip an index that still exists and already holds those bytes.
Success settles earlier failures and clears the journal once no newer snapshot or skipped feed needs it.
A failed write forgets the bytes so even an undo writes again.

In a custom Mac folder, `writeLibraryFileIfChanged` looks before each write whether the file is still the one it read or wrote last.
It goes by the file’s size, inode and times, and where these differ by its bytes, read with downloads off.
A move supplies the bytes it staged, since the file at the new path may already have changed.
An unexpected version is kept [beside the index](../../user/data-directory-files.md#when-another-mac-saves) after the save, even a partial one; one that can’t be read is linked to before the save.
None of this can stop the save: where no copy can be kept, the log says so.
A save with nothing new writes nothing, so an open TextMouth without changes of its own leaves the other Mac’s index alone.
The look and the write are separate operations, so another writer can still slip between them.
`saveAndWait` and the quit flush wait for this disk work.

### How others observe the library
<!-- id: how-others-observe-library; keys: ObservableObject, Published, sort setting, sort order, FolderSortSetting, Sort menu, manual order; src: TextMouth/Models/Library.swift, TextMouth/Models/LibrarySortState.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+SortAndOrder.swift, TextMouth/ViewModels/LibraryBookUpdates.swift -->

How others observe it: SwiftUI views observe LibraryViewModel.
A reader takes a copy of its book when it opens and reports back through LibraryViewModel.
It calls updateLiveReadingPosition (live reading positions, below, which change nothing in the library), persistReadingPosition (the row and the package record at once, library.json within five minutes), and updateContentIndex.
Every change of library is offered first to LibraryViewModel.listCache (the lists Library windows show, below), then to LibraryViewModel.bookUpdates, which keeps the copies of open readers current (a reader's copy of its book, below).
No timer republishes the library: nothing a Library window shows depends on the clock, and a value that ever does should use a TimelineView rather than a tick that redraws every window.
Every window, menu, and list reads a location's sort through Library.sortState(at:), from Library.sortSetting(at:) (Models/LibrarySortState.swift).
At the Reading List, which shows an order of its own (LibraryLocation.keepsItsOwnOrder), that is always FolderSortSetting.readingListOrder, shown as manual order, and userChangedSort(_:at:) saves nothing there.
Anywhere else it is the first of these that exists:
- the setting saved under the location's key;
- in Unopened alone, which took No Folder's place, the setting saved under No Folder's key, __noFolder__, unless its field is manual order, which was the arrangement of the root's books alone;
- and the category's default (title ascending; last opened descending in Recently Opened; date added descending in Unopened, FolderSortSetting.unopenedDefault, since no unopened book has been opened).

Nothing is written under __noFolder__ again, so a sort chosen in Unopened, saved under __unopened__, takes that one's place for good.
Outside the Reading List, userChangedSort(_:at:) saves only a sort that LibrarySortState.applying(_:) changed.
Choosing the field shown again returns the sort unchanged (A11), so nothing is saved, and only LibrarySortChange.reverseDirection, the menu's Sort Ascending or Sort Descending, reverses a direction.

### A book's row in memory
<!-- id: book-row-memory; keys: copy-on-write, add a field, new field, Book fields, Mirror, memory size, Boxed; src: TextMouth/Models/Book.swift, TextMouth/Base/Boxed.swift, TextMouthProductionTests/BookBoxTests.swift, TextMouthProductionTests/OnDiskContractTests.swift, TextMouthModuleTests/UncheckedConcurrencyPolicyTests.swift -->

A book's row in memory (audit C13): struct Book keeps its whole API, but its stored fields live in one private final class, Book.Storage.
Every copy of a Book shares that box until one copy is written.
Each setter and `_modify` calls makeUnique() first, which copies the box with Storage.copy() when isKnownUniquelyReferenced says it is shared.
Copying 1,500 books copies 1,500 references, not each one's 55 fields, which also makes the Release app about 0.9 MB smaller.
BookInfo's metadata and state, and BookContentIndex's transcript and textCacheFingerprint, are `@Boxed` too.
Don't box a field that a loop reads: a debug build copies the whole value.
Writing a field of a shared book copies its box once; nothing writes every book of a copy often (the launch refresh, renumbering and a folder rename write only the books they change).
Storage is `@unchecked Sendable` because a shared box is never written (UncheckedConcurrencyPolicyTests pins it).

- Book's hand-written `Codable` and `==` use every field in order, including `id`.
  `hash(into:)` uses only `id`.
  The encoder uses encodeIfPresent for exactly the optional fields, so library.json and each record are byte for byte what the synthesized versions wrote (OnDiskContractTests).
- Adding a field to Book: add it to Storage with its default and to Storage.copy(), give Book an accessor (get, set and `_modify`, each calling makeUnique()), and add it to CodingKeys, init(from:), encode(to:), `==`, and the initializers.
  BookBoxTests fails when a field is missing from `==` (testEqualityComparesEveryField, whose edit list testTheEditsNameEveryField pins to the fields) or from copy() (testCopyOnWriteKeepsEveryOtherField), and OnDiskContractTests fails when the contract does not name it.
  The tests read the fields through Book.reflectedFields (in BookBoxTests.swift), which looks inside the box.

## Live reading positions
<!-- id: live-reading-positions; keys: playback position, time remaining, summary bar, LiveReadingPosition, ObservableObject, checkpoint; src: TextMouth/ViewModels/LiveReadingPositions.swift, TextMouth/ViewModels/TimeRemainingTally.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/Views/Library/LibrarySubviews.swift -->

Live reading positions: where readers are in their books between checkpoints, for the rows and the summary bar.

- Owner: LibraryViewModel.livePositions, a LiveReadingPositions on the main actor, holding one LiveReadingPosition for each book, kept for the session.
- Who may write it: readers, about once a second while they play, through LibraryViewModel.updateLiveReadingPosition; a book no longer in the library changes nothing.
  When openBookIDs changes, a book no reader has open drops its entry (keepOnly), its reader having saved its position to the library as it closed.
- How others observe it: a book's row (BookRow) observes its own book's entry, so a live position redraws that row alone, and the summary bar (TimeRemainingBar) observes the store; the library model publishes nothing.
  The store keeps liveBookIDs, the books whose entries hold a live position, which entries a reader's report adds to and keepOnly removes from, and estimatedTimeRemaining(of:wpm:defaultAudioSpeed:) answers a book with none from the book itself, without copying it.
  The bar adds the list up through a TimeRemainingTally (the audit's C7), a @State of the bar.
  Its sum(of:wpm:defaultAudioSpeed:livePositions:places:fromReadingList:) estimates every book once, at the positions the list shows, and keeps each book's time left, in the list's order.
  A redraw then takes the kept figures and estimates again only the books in liveBookIDs, so the total is the one a full addition gives, to the last bit.
  What is kept is good for the same array of books, told by its storage (which the tally holds, so it is never another array's), at the same speeds, the global ones and [a place's own](voices.md#a-places-own-voice-speed-and-pitch); a change of any, or of the library, makes it afresh.
  The static function of that name adds a list from nothing, for a folder's facts and the phone's summary.
  A live position carries no anchor, the words around the place, which only a checkpoint takes (makeCurrentReadingPosition(withAnchor:)).
  A live position is shown in place of the row's own only while it is the newer (ReadingPosition.lastUpdated), so a checkpoint, or a position another window saved, takes over at once.

## Lists Library windows show
<!-- id: lists-library-windows-show; keys: list cache, sorted list, search results, derived list, Recently Opened, Unopened, Move Book Up, drag to reorder; src: TextMouth/ViewModels/LibraryListCache.swift, TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift, TextMouth/ViewModels/LibraryViewModel+SortAndOrder.swift, TextMouth/ViewModels/LibraryViewModel+ReadingList.swift, TextMouth/Models/LibraryBookSorter.swift, TextMouth/Models/LibrarySortState.swift, TextMouth/Models/Library.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/ViewModels/LibraryViewModel.swift -->

The lists Library windows show: each location's books in its sort, narrowed by a search, and the book counts of folder trees.

- Owner: LibraryViewModel.listCache, a LibraryListCache on the main actor, which derives each list once and keeps it, at most LibraryListCache.entryLimit lists, until a change it depends on.
  It publishes nothing, so a window may derive and store a list while SwiftUI draws.
- Who may write it: the library itself, which offers every change of library to listCache.libraryDidChange(from:to:) before anything reads it.
  A change of membership (which books there are, their order in the library, their folders, and their feed links), or of the reading list's books or their order (LibraryListCache.readingListMayDiffer, which its options never change) drops every list.
  So does a change of a field a sort or a search reads (the title, the author, the metadata language whose articles a title may be read without, epubLanguage, the dates added and last opened, the manual order, and the book's file).
  Any other change, such as a word count or a voice setting, keeps every list's order and refreshes only its books' values.
  A reading checkpoint stamps the book's last-opened date, so it sorts the lists again.
  Folder trees are counted in one pass whenever the lists are dropped, from the library's own books, and the sizes a File Size sort reads are measured once per book, until its file changes.
  A list's key (LibraryListCache.Key) holds, for a feed's folder in Folders, the feed whose items it lists, so the list is derived again when that changes although no book did.
  So does the Leading articles setting it was sorted and searched by (LibraryListCache.Key.articles, read once for each derivation by LibraryViewModel.leadingArticles), so a change of the setting derives each list again without dropping the lists kept.
  And the lists kept for the old choice stay until entryLimit makes the cache start over.
- How others observe it: LibraryViewModel.bookByID(_:), which a reader asks for each live position it publishes, goes through listCache.book(withID:in:), the index of each book by ID that the cache keeps for each revision of the list (bookIndex(of:)), not a scan of every book.
  An index that does not point at the book it names falls back to the scan, so a wrong index can slow the answer but never change it.
  A Library window reads its list through displayedBooks(at:matching:) and bookCount(inFolderTree:) as often as it draws: the first read after the lists were dropped derives its list again, and the first after any other change refreshes the list's books.
  Before sorting, a location lists LibraryViewModel.booksForCategory's books:
  - a folder's in Folders, with its feed's items for a feed's folder (feedItems(listedIn:));
  - every book of the library's own in All Items (Library.libraryBooks);
  - in Unopened every book of its own never opened, from every folder (LibraryViewModel.booksForCategory(.unopened, folderPath:), the books Book.isUnopened names, those whose lastOpened is nil, as a record's BookState.isNew says too);
  - in Recently Opened the ten rows opened last, books and feed items alike, of each feed's items only the one opened last, which takes one of the ten places (LibraryBookSorter.recent(_:limit:));
  - and at the Reading List the list's books in its order (readingListBooks), which displayedBooks(at:matching:) never sorts, a search narrowing that order.

  A feed's items are listed nowhere else (see [Feed items](library-index-reading-feeds.md)).
  Opening a book stamps its lastOpened, which the lists depend on, so the book leaves Unopened as the list is derived again.
  LibraryLocation.manualOrderFolder is nil in All Items, Unopened, Recently Opened, and the Reading List, whose books come from many folders that share no one order.
  What dragging and Move Book Up and Move Book Down rearrange is LibraryLocation.reorderTarget(sortedBy:), a LibraryReorderTarget: a folder's manual order in Folders, the root included, while the list shows it, or the reading list at the Reading List, always.
  LibraryViewModel.moveBook(_:direction:in:) and reorderBooks(in:from:to:) take a move or a drag there, and each move made from the Library menu, the keyboard, or a row's context menu is announced alike (ManualBookOrder.MoveResult.announcement).
  A row's Move Up and Move Down VoiceOver actions go through LibraryView's moveSayingPlace(_:direction:), which moves through moveBook(_:direction:in:) as well and announces the book's new place instead (MoveResult.placeAnnouncement, MoveResult.count being the order's length as the list shows it).
  Or, when the list changed after the row offered the move, ManualBookOrder.cannotMoveAnnouncement.

## Titles as the lists read them
<!-- id: titles-as-lists-read-them; keys: leading articles, articles setting, title sort, MARC 21, nonfiling, letter navigation, rotor, inverted title; src: TextMouth/Models/LeadingArticles.swift, TextMouth/Models/LeadingArticleWording.swift, TextMouth/Models/TitleTyping.swift, TextMouth/Models/LibraryBookSorter.swift, TextMouth/Models/LibrarySortState.swift, TextMouth/Models/LibraryViewFilterEvaluator.swift, TextMouth/ViewModels/LibraryListCache.swift, TextMouth/ViewModels/LibraryViewModel+SortAndOrder.swift, TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift -->

Titles as the lists read them (the Leading articles setting): what a leading article does to a list's sort, rows, search, and letter navigation.

- Owner: LeadingArticles (Models/LeadingArticles.swift), the choice and what each choice does with a title: sortKey(of:language:), shownTitle(_:language:), and rowTitle(of:), which is nil for a list that shows titles as written.
  FilingTitle reads a title as a library files it (MARC 21's nonfiling characters).
  And ArticleLanguage lists the articles of English and of ten other languages (MARC 21 Appendix F), finds the language a book's metadata names, and gives a book English's articles, or its language's with English's "the" alone.
  LibraryBookSorter.SortKeys reads each book's titleKey once, and LibraryBookSorter.titleOrder compares by it for the Title sort and for every tie broken by title, and by the titles as written when two keys are the same, so "Hobbit" and "The Hobbit" never tie.
  LibraryListCache keeps each title's inverted form (rowTitle(of:articles:), by the title and the book's language, at most invertedTitleLimit), and the rows letter navigation compares typed letters with (typedRows(of:)), each title folded once.
  LibraryViewModel.rowTitle(of:articles:), booksRotorEntries(of:articles:), and typedRows(of:) are its windows' ways to them.
- Who may write it: nobody while TextMouth runs: FilingTitle, ArticleLanguage, and the cache's records are made from the titles and the setting.
  Both apps write the local choice (see [Preferences](preferences.md)).
- How others observe it: every sort and search takes the setting as a parameter (articles:), read by LibraryViewModel.leadingArticles from the preferences store each time it is asked on both devices.
  A list's titles are read with the articles of English and of the book's epubLanguage, a feed's with English's alone (a feed names no language), and a folder's name with none.
  A search finds a book by its title as written, its author, or, while the setting shows titles inverted, its title as the row shows it (LibraryViewModel.book(_:isFoundBy:shownTitle:)).
  The Reading List is never sorted; a folder's manual order breaks the tie of books it has not numbered by title, so ManualBookOrder.orderedBooks, which Move Book Up and Down, a drag, and Continue to Next Book all follow, takes the setting too.
  TitleFolding folds typed letters and titles for comparison (case, accents, width, and apostrophes), counting its folds (foldCount) for the test that a key folds no title; a title's forms are folded once, when its row is made (TypedForms), and a key folds only the letters typed.
  LibraryListCache.typedRows(of:) keeps the rows of the last list asked for while the list revision and the books' IDs and order are the same, so a key typed in a Library of thousands of titles scans rows made before.
  A new list revision, which a renamed book or a change of its language causes, drops them (typedRowBuildCount counts the books' rows made).
  The rows follow no setting, so changing it makes none again.

## Index-write suspension
<!-- id: index-write-suspension; keys: unreadable library.json, quarantine, recovery banner, Try Again, Rebuild Library Index, Recovery Options, damaged index; src: TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/LibraryIndexQuarantine.swift, TextMouth/ViewModels/LibraryViewModel+IndexRecovery.swift, TextMouth/Views/Library/LibraryIndexRecoveryViews.swift -->

- Owner: LibraryPersistenceService.
  The flag lives on its save queue, beside the waiting snapshot.
- Who may write it: load() suspends index writes when library.json exists but cannot be read, after LibraryIndexQuarantine has preserved its bytes as library.json.unreadable- followed by the date and time.
  Only resumeIndexWrites() (Try Again, once the index reads) and replaceUnreadableIndex(with:) (Rebuild Library Index, which first preserves whatever is there) end it.
  LibraryViewModel+IndexRecovery drives both.
  Unknown formats stay as unreadable rows from 0.2.1 on.
  Older builds can suspend writes for the whole index when they meet one.
- Both apps offer Recovery Options… while `LibraryViewModel.indexRecovery` is set.
  See [The index recovery sheet](../platforms-phone-interface.md#the-index-recovery-sheet).
  `recoveredArrangement` prefers the session, then salvages the list, sort settings and folder rows separately.
  It takes the [rows this TextMouth cannot read](#rows-this-textmouth-cannot-read) from the index first, since no session changes one, and each feed's index gives its own.
  A folder row preserves the feed's link and listening options.
  `takeArrangementFromSync` matches folder IDs by path and supplies a missing list from this device's projection, including at launch without an index.
  That list lacks feed items, reported by `restoredFromSyncSentence`.
  An ID without a book survives until the next list change.
  Snapshots taken meanwhile are dropped, never kept for later, and no feed's index is written either, since each is written with library.json (see [Feed items](library-index-reading-feeds.md)). areIndexWritesSuspended makes data-directory moves refuse.
  Package records are still written, so reading positions are not lost.

## Rows this TextMouth cannot read
<!-- id: rows-this-textmouth-cannot-read; keys: downgrade, forward compatibility, newer TextMouth, unknown book format, preserved rows, V03; src: TextMouth/Models/Library.swift, TextMouth/Base/JSONValue.swift, TextMouth/Models/LibraryFeedShelf.swift, TextMouth/Services/Feeds/FeedIndex.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/ViewModels/LibraryViewModel+IndexRecovery.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/Views/Settings/StorageSettingsView.swift -->

Rows this TextMouth cannot read: the books a later TextMouth wrote, kept as they are (V03).

- Owner: Library.unreadableRows, an array of UnreadableLibraryRow (Models/Library.swift).
  The JSON object of a row of library.json that does not decode as a Book, kept as a JSONValue (Base/JSONValue.swift, any JSON value, bounded in depth by JSONValue.maximumDepth), with its id, tmbDirectoryName, and folderPath when they read.
  Library decodes its books one at a time (UnreadableLibraryRow.decodeRows(from:)): an element that decodes is a book and any other is kept, each in the file's order; an element that cannot be read even as a JSONValue still makes the library unreadable.
  FeedShelf.unreadableRows keeps the same for each feed's index, by feed ID, since FeedIndex reads its rows the same way (a feed with kept rows keeps its index: indexedFeedIDs), and Library.unreadableRowCount counts both.
  A FolderSortSetting whose sort field this version does not know keeps the name (unknownSortField), reads as the default field, and writes the name back until a field is chosen.
  KeptRowPackages (Library.keptRowPackages) says which packages the kept rows own.
  By folderPath and tmbDirectoryName when both read, by tmbDirectoryName alone in any folder when only that reads, compared as the library compares folders on a volume that ignores case, and in precomposed form, so that it can only own more, never less.
- Who may write it: the decoding of Library and FeedIndex, once, when an index is read; nothing changes a kept row.
  Every save writes the kept rows back after the books, unchanged, and a library that replaces the one loaded carries them over; Rebuild Library Index writes them back too (LibraryViewModel+IndexRecovery).
  A library without any is encoded exactly as before.
  Every walk of the packages asks keptRowPackages and leaves an owned package alone.
  The walks are orphan adoption and the startup repair (FileImportService, libraryFolderPath(ofPackageAt:libraryDirectory:)), Rebuild Directory, and the scan of a feed's folder (FeedIndex's rowsFromPackages(of:in:excluding:keptRows:)).
  A part of the index that is not a list of books, or whose folders are in a layout this version cannot read, still makes the whole index unreadable (index-write suspension, above).
  Delete Folder leaves a kept row's package, and every folder that holds one, where they are (`FileImportService.removeLibraryFolder`).
  Delete Feed, and the return of a gone feed's downloads, leave the feed's own folder while its index holds a kept row (`removeFeedFolder` in LibraryViewModel+DeleteFeed).
  Renaming or moving a folder leaves a kept row's package in the folder of the old name, which the row still names.
  The gaps:
  - a kept row's book does not go along with a renamed or moved folder, and a data-directory move does not rebase its filePath, which the newer TextMouth's launch repairs from the package (`repairStaleFilePaths`);
  - a library.json cut short, or one that is not JSON, gives no kept rows, so only its preserved copy has them, and orphan adoption could adopt their packages.
- How others observe it: LibraryPersistenceService logs LIBRARY_ROWS_KEPT once when library.json is read with kept rows, naming none; LibraryViewModel.booksNeedingNewerTextMouth gives Storage settings its sentence (StorageLocationWording.booksNeedingNewerTextMouth(_:)).
  A kept row is never shown, counted as a book, opened, or searched.

## The on-disk contract
<!-- id: disk-contract; keys: raw values, compatibility, config.json, library row keys, older build, pinned, schema version; src: TextMouthProductionTests/OnDiskContractTests.swift, Scripts/test/areas.conf -->

The on-disk contract (V02): what 0.2.0 writes, pinned so that a change is a deliberate step.

- Owner: OnDiskContractTests (TextMouthProductionTests/OnDiskContractTests.swift, in the analysis area of Scripts/test/areas.conf).
  It compares each value against a literal, never against the code's own constant, so a rename fails even when every other test passes.
  It pins:
  - every BookFormat, SkipUnit, LibrarySortField, and LibraryCategory raw value;
  - the shortcut action names, with their former names;
  - the keys of config.json, of a fully populated library row and package record, and of the records of a user's places;
  - the file and folder names a package and the data directory keep;
  - and the versions that say how a file was written.

  Among the keys of the row and the record are textEncodingSource, the optional note of who decided a text book's encoding, which an older TextMouth drops, and brailleTableOrigin, the optional note of whether a braille book's table was guessed, in the row, the record, and the removal marker alike.
  The record alone has movedToLibrary ([Package records](package-records.md)).
  Each assertion's message says what a change forces: an older build's refusal, a re-read of the library, or a re-index.
  What other tests pin already, as the text cache format and the metadata reader's version, is not pinned again.

A missing package can follow an interrupted move only on confirmed absence.
`FileImportService` matches both package name and book ID, preferring the newest record and breaking ties by folder path.
It checks the record time again before changing the row's location.

See [Recently Deleted](../launch.md#recently-deleted) for iPhone removal receipts.

## Retirement markers
<!-- id: retirement-markers; keys: tombstone, retired package, orphan adoption, reinstate, braille table, text encoding; src: TextMouth/Models/RemovedFromLibraryMarker.swift, TextMouth/Models/LenientFields.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/FileImportService+Packages.swift -->

Retirement markers: books removed with Remove from Library Only.

- Owner: the marker file in the package, removedFromLibrary.json (RemovedFromLibraryMarker), together with LibraryPersistenceService's set of retired packages on its metadata queue.
- Who may write it: LibraryPersistenceService.retirePackage(of:) writes the marker first.
  [A package that another row names too](shared-packages.md#what-a-removal-takes) gets no marker, and its record becomes that book's.
  Only once it is on disk does it cancel the writes queued for the book, remember the package, and delete bookInfo.json, a courtesy to older versions of TextMouth. reinstatePackage(of:) deletes the marker when the package is deliberately taken back, by importing it again or adopting it.
  The marker also carries:
  - a braille book's table (RemovedFromLibraryMarker.brailleTable, nil for any other book and absent from a marker written before braille books),
  - and, for a Mac table, the version of this Mac's tables it was read with (RemovedFromLibraryMarker.brailleTableVersion),
  - and who chose the table (RemovedFromLibraryMarker.brailleTableOrigin, brfguess, an @LenientOptional that never makes the marker unreadable, nil and absent for every other book).

  A book added back is therefore still said to be guessed and is not guessed again.
  That is because the removal deletes bookInfo.json, which holds it, and a book rebuilt from the marker (FileImportService.reconstructedBook(inPackage:marker:folderPath:dateAdded:)) would otherwise be read again with the default table.
  It also carries a text book's guessed or chosen encoding (RemovedFromLibraryMarker.textEncoding, FMT16) and who decided it (textEncodingSource, an @LenientOptional, encodingchoice), nil for a book with none and absent from a marker written before them.
  FileImportService.reconstructedBook gives them back to a book of a format that reads text files, since the book would otherwise be read by the Windows-1252 fallback and its text would change.
  So that a book added back reads as it did, it also carries brailleFileCode, htmlReading, tableReading, marginReading, webSource, editedText, textCacheFingerprint, and details (its series, number, and narrator).
  The marker keeps no source path, so a book added back from it has the Text Encoding pop-up only when the marker recorded an encoding or a decision (Book.offersTextEncodingChoice; Text files in other encodings, in [Imports](imports-text-encodings.md)).
- How others observe it:
  - every package record write checks the set and drops writes into a retired package;
  - orphan adoption skips a package whose marker names its record's book;
  - launch's repair and Rebuild Directory remove retired books from an index saved before their removal, through RemovedFromLibraryMarker.removeRetiredBooks(from:sparing:), which takes each out through Library.removeBook(id:), so it leaves the reading list too (FR09);
  - the repair spares, unread, a book whose marker is only in the cloud, which a read would download.

## Duplicate books
<!-- id: duplicate-books; keys: duplicate finder, Scan for Duplicates, pagination, VoiceOver announcement, ISBN, skippedInCloud, library changed; src: TextMouth/Views/Settings/DuplicateFinderView.swift, TextMouth/Views/Settings/StorageSettingsView.swift, TextMouth/Base/CountWording.swift, TextMouth/Models/RemovalWording.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/Services/VoiceOverAnnouncer.swift, TextMouth/ViewModels/DuplicateFinderModel.swift, TextMouth/Parsers/EPUBMetadata.swift -->

Duplicate books: what Find Duplicate Books, in Storage settings, groups and removes.

- `DuplicateFinderModel` owns one sheet's criteria, ISBNs, groups and selection on both apps.
  The Mac pages the groups, the phone uses one form.

  The criteria combine: DuplicateFinderEngine.findDuplicates puts a book in a group only when every checked criterion has a value for it, and books share a group only when every value matches.
  A book without an author is left out while author is checked.
  DuplicateGroup.matchDescription names the criteria with ListFormatter, and its matchKey gives the values shared, a title and author matched together as "Title by Author"; the two make one heading.
- Who may write it: the sheet's checkboxes and its Scan for Duplicates, which runs the engine over the library's own books, never a feed's items (LibraryViewModel.booksForDuplicateScan, FR11).
  The iPhone always asks and uses Recently Deleted.
- What a removal checks first, asked or not: the last scan still lists every book selected, the groups that would keep none are those the question or the list showed, and no book of their groups has another file, or another value of a criterion, since the scan.
  `confirm` also refuses when sync went on or off while the question was open.
  A refusal removes nothing, says `RemovalText.libraryChanged`, and scans again.
- ISBNs (`DuplicateISBNCache`): one that an EPUB's row lacks is read while the sheet is open, from the book's record when that is of the same file, or else from the file, off Swift's own threads (`OffMainWork`).
  A file in the cloud is not downloaded, and counts as skipped (`skippedInCloud`).
  A kept ISBN counts only while the row has the file it was read from, and `syncDidUpdateContent` clears the row's own when a sync replaces the file.
  Two match by `ISBN.canonical(_:)`, the 13 digits of either form; a placeholder (`isPlaceholder(_:)`) matches nothing, and any other text only itself (B179).
- How others observe it: DuplicateFinderWording makes each row's label and the scan-result phrase (scanResult(groupCount:), through CountWording).
  Both apps' rows take the copy as the library has it now, with its reading notes (current(_:in:), readingNotes): the reading list, New or Now Reading, the cloud state and the progress.
  The results carry the phrase as their accessibility label, and VoiceOverAnnouncer announces it after a scan the user asks for (runScan()), not after the rescan that follows a removal (runScan(afterRemoval: true)), whose outcome is announced instead.
  On the Mac that rescan keeps the page now holding the group that headed the page shown (DuplicateGroupPages.page(keeping:of:orElse:)).
  The groups are shown a page at a time (DuplicateGroupPages, REV13): whole groups in the scan's order, listing at most rowsPerPage (40) books, or one larger group alone.
  While there is more than one page, DuplicateGroupPager shows DuplicateFinderWording.pageLine(groups:of:), with Previous Groups and Next Groups, which announce it as they turn the page.
  The list is made anew for each page, so it opens at its top.

## Quit and recovery saves
<!-- id: quit-recovery-saves; keys: quit, terminate, flush, shared library, iCloud, Rebuild Library Index, merge, save on exit; src: TextMouth/App/UnsavedChangesTermination.swift, TextMouth/Services/PlaybackMemoryGuard.swift, TextMouth/ViewModels/ReaderViewModel.swift, TextMouth/Models/Library.swift, TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift, TextMouth/ViewModels/LibraryViewModel+IndexRecovery.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/FileImportService.swift, TextMouth/Services/LibraryLoadResult.swift -->

Quit and recovery saves: what is saved at a quit, and what a recovery keeps.

- Owner: UnsavedChangesTerminationGuard.flushPendingWrites (App/UnsavedChangesTermination.swift), which first calls PlaybackMemoryGuard.saveEveryOpenReaderPosition(), every open reader being reported to the guard as it opens, whether or not the guard watches memory.
  And the library's flush that follows writes those places with the rest.
  Each reader answers savePositionIfMoved() (ReaderViewModel), which keeps its last saved chapter and offset and writes only when the cursor moved or playback published a live place since.
  So a reader at rest dates nothing and writes no library index over a newer one saved by another Mac on a shared library.
  A reader without that knowledge saves as before (the protocol's default).
- Who may write it: Library is Equatable, its synthesized == comparing every stored field.
  And library(after:current:) and library(afterMoving:from:current:) take the library a folder edit or a data-directory move made off the main actor whole only when the library is unchanged since its snapshot.
  Otherwise they merge into the library as it is now, so a Reading List change, a feed shelf change, or a kept row made meanwhile is kept.
  LibraryViewModel.saveReadingCheckpoint journals the book while an unreadable index is protected, as with a readable one, and none is journaled while the data directory is unavailable.
  Rebuild Library Index decodes the index a load would read now, library.json or the legacy index, first, and when it decodes, writes and preserves nothing and fails with LibraryIndexRecoveryError.indexReadableAgain.
  FileImportService.adoptLibraryFolders(library:libraryDirectory:includingFoldersOnDisk:) makes rows for every folder books name.
  And with includingFoldersOnDisk false, as the startup repair of a library whose index records the folders asks, only for the folders books lie in and their ancestors, the disk unwalked.
