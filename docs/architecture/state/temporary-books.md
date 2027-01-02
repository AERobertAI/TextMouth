# Temporary books
<!-- id: temporary-books; keys: FR131, temporary book, open without adding; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
What a book's package and record hold is in [Package records](package-records.md).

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

## An open temporary book
<!-- id: temporary-book-sessions; keys: FR131, TemporaryBookSessions, TemporaryBookQuitReview, Changed mark, close question, quit, leftovers, window guard; src: TextMouth/Services/TemporaryBookSessions.swift, TextMouth/Models/TemporaryBookWork.swift, TextMouth/Models/TemporaryBookWording.swift, TextMouth/Services/LibraryHome.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/ViewModels/ReaderViewModel.swift, TextMouth/Views/Reader/BookReaderWindowView.swift, TextMouth/Platform/macOS/Views/Reader/TemporaryBookCloseReview.swift, TextMouth/Platform/macOS/App/AppDelegate.swift, TextMouth/Phone/PhoneSession.swift, TextMouth/Platform/iOS/App/PhoneTemporaryBookPresentations.swift, TextMouthProductionTests/TemporaryBookSessionTests.swift, TextMouthProductionTests/TemporaryBookChangeTests.swift, TextMouthProductionTests/TemporaryBookPhoneTests.swift; status: incomplete; issues: FR131 -->

`TemporaryBookSessions` holds each open temporary book by its ID, with its owner and its one-book library.
`LibraryViewModel.openTemporaryBook(from:)` imports, registers and asks `readerOpener` for the reader.
No menu, key or setting leads there yet.

Whoever shows a reader asks the registry first which library holds the book.
On the Mac `ReaderWindowContent` gives that library to the reader and, as the environment object, to every sheet.
On the iPhone `PhoneSession` finds the row through `owner(of:)`, and the reader's menu and sheets use `reader.libraryViewModel`.
The window's and the screen's title begin "Temporary Book".
A reader of such a book credits no listening, counts no finished book and is never the book to continue with or to open again.

- **A change** is what `TemporaryBookWork` compares: bookmarks with their notes, details, an edited text and the book's settings.
  The place, the checksum and where a bookmark lies are left out.
  The registry follows the library's values, and a book once changed stays changed.
  An empty file named Changed in the book's folder says so after a crash; an editor that leaves no trace in the row calls `noteChanged(_:)`.
- **Closing** asks by `TemporaryBookClosing`, which config.json alone keeps as temporaryBookClosing: "Delete Silently", "Ask When Changed" (the default) or "Always Ask".
  No control of Settings changes it yet, and the user pages don't name it.
  On the Mac `TemporaryBookWindowGuard` stands in front of the window's delegate and answers `windowShouldClose`.
  A quit asks the same about each such book (`TemporaryBookQuitReview.holdQuit(then:)`).
  A book saved there stays open, one answered with Delete goes as the app ends, and Cancel or a failed save keeps TextMouth open with every book.
  When the system ends the session, a book with an unanswered question stays on the disk.
  On the iPhone a paused book closes with Back and a playing one goes on.
  A book with a question then waits in `PhoneSession.temporaryBookQuestions`, and Cancel opens it again.
- **A start** clears the folders of earlier runs (`LibraryHome.removeLeftovers`), except changed books, links and what this run made.
  Then the changed books come back: `TemporaryBook.reopen(at:)` checks each folder as a new home and its package as an import's, and `takeBack(_:)` registers it as changed.
  The Mac opens a reader for each, and the iPhone asks about each, where Cancel opens the book.
  The Mac counts its starts in the folder's file named Reopening, and after two without a clean end the book stays on the disk unopened.
  A folder that is no book stays as it is, and a process that hosts tests opens none by itself.

## Saving a temporary book to the library
<!-- id: temporary-book-save; keys: FR131, Save to Library, TemporaryBookSaveDialogs, Keep Both, listOnceSaved, finishSaved, saver, cut-off save; src: TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Services/TemporaryBookSessions.swift, TextMouth/Services/FileImportService+Packages.swift, TextMouth/Platform/macOS/Views/Reader/TemporaryBookCloseReview.swift, TextMouth/Phone/PhoneSession.swift, TextMouth/Platform/iOS/App/PhoneTemporaryBookPresentations.swift, TextMouthProductionTests/TemporaryBookSaveTests.swift; issues: FR131 -->

`LibraryViewModel.saveTemporaryBook(_:)` makes the book the library's, and `TemporaryBookSessions.save(_:)` calls it once for a book.
A second call, as from a window that closes or a quit, waits for the save under way, and the book has its mark until that ends.
If the library has a copy of the same file, `TemporaryBookSaveDialogs` asks first whether to keep both, over the book's window or the iPhone's screen.
The library's own import of a package copies the private one with the same ID, and never takes back a package that the library kept.
`listOnceSaved(_:)` writes the index before the row shows.
The open reader then turns to the library's book (`ReaderViewModel.turn(to:)`), as it follows a book that the library moved.
So speech, the sleep timer, the media keys, a selection, VoiceOver's place and the window go on as they are, a recording from the library's file.
From then on listening counts for the statistics, and everything that the reader saves goes into the library's row.
The private copy loses its mark (`finishSaved(_:in:)`) and goes when that reader has closed, which may still read a picture from it.
A failure at any step leaves the book temporary and the library without it, and the same dialogs say why.

- **A save that was cut off** leaves the book in one place.
  If the library has it at the next start, what was done meanwhile goes into the library's row, and the private copy goes (`bringBackTemporaryBooks(_:)`).
  If not, a copy without a row is removed (`removeUnfinishedSave(of:)`), and the temporary book comes back.
- **It is offered** once the library that started has set `TemporaryBookSessions.shared.saver`: as a button at the end of the Mac reader's toolbar, the first command of the iPhone's Book Actions, and a button of the question.
  From the toolbar and the menu the book stays open, and the Mac's button stays too, dimmed.
  From the question the book closes.

## What a temporary book can't do yet
<!-- id: temporary-book-gates; keys: FR131, Edit Text, audio editor, transcript, Describe Pictures, password, Keychain, interim gate; src: TextMouth/Services/BookTextEditing.swift, TextMouth/Models/LibraryAudioCommand.swift, TextMouth/ViewModels/LibraryViewModel+Pictures.swift, TextMouth/Models/Book+Protection.swift, TextMouth/ViewModels/ReaderViewModel+Unlock.swift; status: incomplete; issues: FR131 -->

Edit Text, the audio editor, the transcript commands, Describe Pictures and a password of one's own are not offered for a temporary book yet.
They save through the library's own writer, which takes nothing for a book in a home of its own.
`BookTextEditSessions.canEditText`, `LibraryAudioCommand.isTranscribable`, `LibraryViewModel.canDescribePictures` and `BookPasswordRequest` say no until each has a way through that home.

Its password panel offers neither to remember the password nor to take it off.
A locked temporary book is never remembered in the Keychain, and it leaves the password typed for the library's book of the same file where it waits (`ReaderViewModel.openWithRememberedPassword`).

## Tests of an open temporary book
<!-- id: temporary-book-session-tests; keys: FR131, TemporaryBookSessionTests, TemporaryBookChangeTests, TemporaryBookSaveTests, random lives, model; src: TextMouthProductionTests/TemporaryBookSessionTests.swift, TextMouthProductionTests/TemporaryBookChangeTests.swift, TextMouthProductionTests/TemporaryBookSaveTests.swift, TextMouthProductionTests/TemporaryBookPhoneTests.swift, TextMouthProductionTests/TemporaryBookWindowGuardTests.swift -->

`TemporaryBookSessionTests` covers the registry, the reader's statistics, passwords and the gates, and `TemporaryBookPhoneTests` the iPhone's session.
`TemporaryBookChangeTests` covers changes, a quit's answers, leftovers, coming back, and random lives against a model, on the iPhone too.
`TemporaryBookSaveTests` saves with failures and ends at random points against a model, and `TemporaryBookWindowGuardTests` tries the Mac's guard and the quit with a test's answers in place of the alert.
On the iPhone `TemporaryBookUITests` opens a book through the launch variable `TEXTMOUTH_UI_TEMPORARY_BOOK`, which a test's sandbox alone reads (`PhoneLaunchRequest.temporaryBook`): the tests' way in while a listener has none.
