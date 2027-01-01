# Search Library: the window and its search texts
<!-- id: search-library-state; keys: Search Library, libsearch, search window, search text; src: TextMouth/Platform/macOS/Views/LibrarySearch/LibrarySearchWindowController.swift, TextMouth/Search/LibrarySearchText.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## The Search Library window
<!-- id: search-library-window; keys: search all books, full-text search, results list, jump to match, Find in Library, library-wide search, all-books search; src: TextMouth/Platform/macOS/Views/LibrarySearch/LibrarySearchWindowController.swift, TextMouth/Platform/macOS/Views/LibrarySearch/LibrarySearchWindowView.swift, TextMouth/ViewModels/LibrarySearchModel.swift, TextMouth/Models/LibrarySearchWording.swift, TextMouth/Search/LibrarySearchEngine.swift, TextMouth/Search/LibrarySearchPrefilter.swift, TextMouth/Search/LibrarySearchSpecials.swift, TextMouth/Search/BookTextSearch.swift, TextMouth/App/MenuCommands.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouth/Platform/macOS/Services/MenuVisibilityManager.swift, TextMouth/Services/KeyboardShortcutManager.swift, TextMouth/Models/LibraryBookSorter.swift, TextMouth/Services/LibrarySearchJumpRequests.swift, TextMouth/Views/Reader/BookSearchView.swift, TextMouth/Services/VoiceOverAnnouncer.swift, TextMouthProductionTests/LibrarySearchModelTests.swift, TextMouthProductionTests/LibrarySearchEngineTests.swift, TextMouthProductionTests/LibrarySearchPrefilterTests.swift, TextMouthProductionTests/LibrarySearchSpecialsTests.swift -->

The Search Library window (libsearch): the one window that searches the text of every book; the user's page is [Search Library](../../user/search-library.md), the design research/LIBRARY-SEARCH-RESEARCH-2026-11-13.md in the repository's root.

- Owner: LibrarySearchWindowController.shared (Platform/macOS/Views/LibrarySearch/LibrarySearchWindowController.swift, on the main actor).
  An AppKit window, identifier "library-search" (windowIdentifier), titled LibrarySearchWording.windowTitle, hosting LibrarySearchWindowView, with a frame saved as LibrarySearchWindow.
  It holds the model, a LibrarySearchModel (ViewModels/LibrarySearchModel.swift), which outlives the window, so closing it keeps the query, options and results; attach(_:) gives it the library, once, as each Library window appears, and listens for .searchLibrary.
  The model owns the query, matchCase and useRegex (each change restarts the search after debounceInterval, 300 ms), the status, the groups of results, and the limits (shownPerBook 20, shownInAll 1,000; LibrarySearchLimits.library keeps 100 matches a book and counts to 1,000).
- Who may write it: the model alone: restartSearch() cancels the running search and starts a newer one, searches running one at a time on one queue, a generation number keeping a stale search's results from landing.
  LibrarySearchEngine.search (Search/LibrarySearchEngine.swift) reports each book from its threads into a locked LibrarySearchInbox, which the model takes every publishInterval, 150 ms, adding books in the title order (LibraryBookSorter) whatever order they finished in.
  Cancelling is asked before each book and chapter, inside each lookup (a regular expression through .reportProgress), while a book waits at the preparing gate, and once its content.md is read, so only a parse already under way runs to its end.
  The engine decides every match with BookTextSearch.Matcher over whole chapters, after LibrarySearchPrefilter (with LibrarySearchSpecials) has passed over the chapters that cannot hold one.
  An ASCII anchor taken from the query, matched by bytes, or a few non-ASCII characters Foundation matches against ASCII, which a sweep of all 1,111,936 scalars found, or a soft hyphen, which the matcher leaves out.
  If the anchor includes a hyphen, any of `typesetHyphens` in the chapter lets the chapter through to the matcher.
  A regular expression, a query holding a line end, and a query with no ASCII anchor have no prefilter.
  A chapter the prefilter cannot pass over is searched whole, never line by line, because Foundation's case-insensitive search does not answer a range as it answers the same text inside a longer one.
  The model's showAllMatches(in:) lists up to 500 of a book's matches (Search in Book's limit) and takes the book's own count only when it saw every match.
  Its open(_:) makes the LibrarySearchJumpRequest ([Library search requests](reader-navigation.md)) and posts .openBookWindow, as opening from the Library does.
  A book that left the library is told with LibrarySearchWording.bookGone(title:).

### The Search Library window's controls and tests
<!-- id: search-library-controls-tests; keys: LibrarySearchWording, rotors, status line, Edit Find menu, searchLibrary; src: TextMouth/Models/LibrarySearchWording.swift, TextMouth/App/MenuCommands.swift, TextMouth/Platform/macOS/Views/LibrarySearch/LibrarySearchWindowController.swift -->

- How others observe it: the window's controls are all in LibrarySearchWording:
  - the field's label "Search the library", hint, and prompt,
  - the Match Case checkbox with Search in Book's own words (BookSearchWording.matchCaseLabel and matchCaseHint),
  - Regular Expression, Search in and Include feeds,
  - Close (Escape),
  - a progress bar and Stop (Command-Period) while a search runs,
  - and the results, a List labelled "Results" with the Books and Matches rotors (LibrarySearchRotors, beside ListRotor, which the other lists of both apps share and whose entries are made only when someone turns to it),
    - each book's heading a header
    - and each row one element whose label is the context, then where, then "in TITLE" (LibrarySearchWording.matchLabel(context:location:bookTitle:)), its default action opening the match.

  The status line is plain text read in place and announced once, as a search ends (announce, through VoiceOverAnnouncer from the window); its sentences are LibrarySearchWording's.
  The menu bar and the shortcut manager treat the window as neither a Library nor a reader window (MenuVisibilityManager, KeyboardShortcutManager.isLibrarySearchWindow), so no Library or reader menu shows while it is in front, and Return and Space act in its list.
  The command is Edit > Find > Search Library… (EditCommands in App/MenuCommands.swift: CommandGroup(after: .textEditing), a Find submenu, since the Library menu shows only while a Library window is in front).
  `ShortcutAction.searchLibrary` is a key equivalent in the Library group and works in every window (Option-Command-F by default).
- Tests:
  - LibrarySearchModelTests,
  - LibrarySearchEngineTests,
  - LibrarySearchPrefilterTests,
  - and LibrarySearchSpecialsTests (whose sweep checks, on whichever macOS runs it, that each ASCII query Foundation finds in a scalar is made of what the scalar stands for), in the reader-text area of Scripts/test/areas.conf.

## Scope, feed items and audio times
<!-- id: search-library-scope-timing; keys: Include feeds, Search in, audio chapters; src: TextMouth/ViewModels/LibrarySearchScope.swift, TextMouth/ViewModels/LibrarySearchModel.swift, TextMouth/Services/LibrarySearchAudioPlaces.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibrarySearchView.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Phone/PhoneLibraryRows.swift, TextMouth/Phone/PhoneAppModel.swift -->

`LibrarySearchModel` clears results on a scope or feed switch change.
On the iPhone only the visible `PhoneLibraryView` saves its folder or view in `LibraryViewModel.shownLocation` when pushing a search or a reader.
The path publisher delivers the new path before replacing the old one, so the covered Library screens can tell which was visible.
This gives [a search started from the reader](reader-navigation.md#search-library-on-the-iphone) the same Search In choices as the Library it came from.
`refreshShownPlace` compares folder path or view name so a book leaving Unopened doesn't lose the row under VoiceOver.
The next request reads current membership.
`LibrarySearchSelection` tests a feed item's folder by the feed's path and filters downloads out unless requested.
Search and a view's folder conditions use `feedFolderPathsByFeedID()` to look up all feeds in one index of folders without sorting the feeds.
Cache cleanup uses all searchable IDs so a narrow search cannot evict other books.

`LibrarySearchAudioPlaceReader` checks the index against the text and tracks anew even for cached timing.
`TextCacheFingerprint.verify` can settle a date change to the text by digest.
A local track must match size and date, while a cloud-only track is trusted.
Opening the book can verify and refresh a track's date.
Searching only withholds times until then.
`BookSearchTiming` supplies the same times as Search in Book.

## Texts from the cloud, on request
<!-- id: search-library-cloud; keys: FR44, DR06, LibrarySearchCloud, includeCloudText, cloudAction, Offer, StorePointer; src: TextMouth/Services/LibrarySearchBook+Book.swift, TextMouth/ViewModels/LibrarySearchModel.swift, TextMouth/Search/LibrarySearchFileAccess.swift, TextMouthProductionTests/LibrarySearchModelTests.swift, TextMouth/Search/LibrarySearchEngine.swift, TextMouth/Parsers/SealedFile.swift -->

- `LibrarySearchCloud.offer(for:skipped:files:stopped:)` makes the offer from the books the engine itself skipped (`LibrarySearchTally.cloudOrders`), and `cloudAction` is the button's words in both apps.
- `includeCloudText()` checks the sizes, or fetches: `width` (3) books at a time, each text at most `maximumBytes` (32 MB), one parse at a time.
  Only the manifest and the content.md blob are read, checked against the pointer before and after, and no package, pointer or reading date is written.
- `stopSearch()` cancels a batch too, and `stopTitle` is then Cancel, in the window, on the iPhone's screen, and for its Command-Period (`MagicTapWindow`).
- A known lock counts as locked even in the cloud, so the offer never includes that book.
  `LibrarySearchTextStore.lookUp` drops an earlier search copy when the book is known to be protected, including by its own [wrapper name](protected-books.md#the-file-an-older-textmouth-sees).
  It checks the source itself only for a local reading or a pointer to a downloaded search copy.
  With neither, the tally uses only the lock already known.
- `LibrarySearchCloud.expire(_:days:now:store:)` removes the texts with the sweep of unopened downloads, by the date they arrived.

## Search Library's search texts
<!-- id: search-library-search-texts; keys: full-text search, find in library, search index, warm-up, searchable text, disk cache; src: TextMouth/Search/LibrarySearchText.swift, TextMouth/Search/LibrarySearchEngine.swift, TextMouth/Search/LibrarySearchPreparer.swift, TextMouth/Models/CloudStorageContract.swift, TextMouth/Base/BuildIdentity.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/LibrarySearchModel.swift, TextMouth/Services/MaintenanceFileAccess.swift, TextMouth/Archives/ArchiveBudget.swift, TextMouth/Models/LibrarySearchWording.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouthProductionTests/LibrarySearchTextStoreTests.swift, TextMouthProductionTests/LibrarySearchPreparerTests.swift, TextMouthProductionTests/LibrarySearchEngineTests.swift -->

Search Library's search texts (libsearch): this Mac's copy of each book's reading text, laid out to be searched; the design, with its measurements, is research/LIBRARY-SEARCH-RESEARCH-2026-11-13.md (in the repository's root).
- Owner: LibrarySearchTextStore (Search/LibrarySearchText.swift), a struct over MachineLocalPaths.librarySearchText, ~/Library/Caches/com.textmouth.TextMouth/Search Text, one file named `<book ID>.searchtext` for each book with a content.md.
  A file is the prefix "TMLS", the layout (LibrarySearchTextStore.formatVersion, 1), and the header's length, a JSON header (the producer, the LibrarySearchTextKey, each chapter's title, UTF-8 and UTF-16 lengths, and headings), then the chapters' UTF-8 texts one after another.
  It is not in the data directory, so a cloud library never uploads it, a move never copies it, and the File Size sort never counts it.
  Under hosted tests the folder is in the test sandbox.
- What it is made from: the reader's own parse of content.md, never the raw file (MarkdownCacheService.parseMultiChapterMarkdown, which splits the chapters and takes each one's plain text).
  That is because the reader shows neither the Markdown marks nor our own markers, and an offset into content.md is not an offset into the reader's text.
- `LibrarySearchTextStore.prepare` parses and stores one search text.
  It checks protection again after writing, in case the book changed meanwhile.
  It stores through store(_:for:key:), which writes a partial file, synchronizes it to the disk, and renames it into place.
  Two callers: a search (LibrarySearchEngine.search, from LibrarySearchModel) for a book it finds missing or unusable, in parallel with DispatchQueue.concurrentPerform and never in Swift's concurrency pool, and the background preparer (below).
  A book whose package or content.md is only in the cloud is counted and not read (MaintenanceFileAccess.isInCloud, reads with dataless files left in the cloud), so nothing is downloaded without the listener's word (below).
  A parse is let in only while the content.md being parsed adds up to at most 32 MB for a search on the Mac, 16 MB for a search on the iPhone and for the preparer (LibrarySearchPreparingGate), a larger book alone, since parsing holds 5 to 22 times the text; a gate wait checks for cancel every 20 ms.
- When a file is used (open(bookID:key:)): only for exactly its key, which is the content.md's ContentFileIdentity (size, modification and status-change times, inode, taken before the read) and the book's title, and its producer.
  The producer is LibrarySearchTextStore.currentProducer: the layout, BookContentIndex.currentVersion, BuildIdentity.current.cacheProducer (the version, build number, commit, and date, as ReadingTextCache keys on), and parserFingerprint, a digest of the parser's reading of a fixed sample.
  Each new installation therefore reads nothing an earlier one stored (the content index's version was never raised for a parser change, and ST05 changed how a line led by a marker reads); the sample stays for development builds, which carry no commit or date.
  A file for another key, layout, or producer is removed.
  A synced book without a content.md here is looked up by its pointer's identity instead (LibrarySearchFileAccess.placeholder(of:), LibrarySearchBook.searchPointer()), so a text downloaded for a search is found again until another version arrives.
  When it opens, every length in the header is checked against the file (none below zero, no UTF-16 length above its UTF-8 length, headings within their chapters, the lengths adding up to the file's size exactly): a file that fails is removed and the book made again, never read past its end.
- Room: a file is kept only while the volume keeps ArchiveLimits.standard.freeSpaceReserve (1 GB) free after it (LibrarySearchTextSpace, which asks for the free space at most every 5 seconds, counting purgeable space as imports do).
  Otherwise a search works from its parse and keeps nothing, and the preparer ends before a parse it could not keep.
  LibrarySearchTextStore.removeFiles(notFor:now:partialFileAge:) sweeps the files of books no longer in the library, of another data directory's books, and the partial files a quit or a crash left more than 10 minutes ago.
  A finished search and a finished pass each sweep.
- The preparer: LibrarySearchPreparer (Search/LibrarySearchPreparer.swift) walks LibrarySearchModel.searchableBooks(in:) (every book of the library's own with a package, feed items left out, in title order), two lanes at a time (laneCount).
  It runs at background priority, which it enforces, so a pass started from the main thread never runs at it.
  It never reads a book in the cloud, ends before a parse the disk has no room for, ends in Low Power Mode, pauses for every search (pause(), resume()), and logs one LIBRARY_SEARCH_PREPARATION line when a pass ends, with counts only (see [Logs](logs.md)).
  LibrarySearchPreparation (never in a process hosting tests: preparesInThisProcess) is its coordinator.
  On the iPhone it prepares only while the Search Library screen shows (onlyWhileSearchShows): no pass starts at launch, one starts as the screen opens, and searchWindowClosed() stops it.
  LibraryViewModel.startupMaintenanceDidEnd() (after the passes that rebuild books' texts; see [Launch](../launch.md)) calls libraryIsReady(books:moves:), whose first call counts and starts a pass.
  A data-directory move (dataDirectoryMove) stops the pass and starts a fresh one when it ends.
  A power-state change stops it or restarts it; searchWindowOpened() raises its priority and starts a pass if none runs; searchWindowClosed() lowers it.
- How others observe it: nothing reads a search text but the engine.
  The Search Library window's status says "Preparing 120 of 737 books…" while a search must prepare books on its way (LibrarySearchWording.preparing(_:of:)), which the background pass makes rare.
  Cost, measured on the user's library (737 books, 676.3 MB, read only, under the heavy-work lock): 650.2 MB in 737 files.
  Preparing every book from an empty store took 8.2 s as the first search (50.6 s of processor time, a 527 MB footprint) and 50.5 s as the background pass (200 MB).
  A pass over the unchanged library 0.44 to 0.55 s.
- Tests: LibrarySearchTextStoreTests, LibrarySearchPreparerTests (which holds the preparer's and the coordinator's), and LibrarySearchEngineTests, in the reader-text area of Scripts/test/areas.conf (`python3 Scripts/test/run-area.py reader-text`).
