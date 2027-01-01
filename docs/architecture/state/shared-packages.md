# Books that share a package
<!-- id: shared-packages; keys: two rows, same files, shared folder, owner, heir, B321, B322; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
The guide tells it in [Two books that use the same files](../../user/removing-books.md#two-books-that-use-the-same-files).

## How two rows come to one package
<!-- id: shared-package-origin; keys: separateSharedTMBPackages, tmbName, ownTMBName, legacy package name, textmouth-split; src: TextMouth/Services/FileImportService.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouthProductionTests/SharedPackageMigrationTests.swift -->

A package's name once held only the book's title, author and time, so two books imported together could get one package.
Now it ends with the book's ID (`TextMouthPaths.tmbName(title:author:dateAdded:bookID:)`).

At launch `FileImportService.separateSharedTMBPackages` gives each such row a package of its own, and the row that the package's record names keeps the old one.
It leaves the package alone while a file is in the cloud, a kept row names it or its record can't be read.
It also skips packages reached through symbolic links below the library root, since a copy could still lead back to the original.

The books stay together if no record identifies the owner of an existing `content.md`, which can hold an edit that neither row has recorded yet.
An edit recorded in either the index or the package protects that text too.
For two volumes with distinct, nonempty source files, the edited volume can keep the package when its row and record agree on the edit and its bytes, and the other volume has no edit or places.
A traveling edit, even a note dropping one, keeps them together.
So does a sync pointer that can't be read, names another book, records a change in progress or still has files away.
The original stays intact, including its pointer.
The new package gets its own record before the move into place, and only if no other row claims that destination.
After a stop, launch checks the whole record and every copied file, including companions and the sync pointer, before using the copy.
The next sync can [hand it over](#with-sync-on).

So two rows can go on sharing a package, and every command below allows for it.
They may name the same file in it or two different ones.

## Who owns a package
<!-- id: shared-package-owners; keys: RemovalPackages, sharedKeys, needsFiles, wasShared, containsBook, kept rows, unreadable rows, symbolic link; src: TextMouth/Models/Library.swift, TextMouth/ViewModels/RecentlyDeletedBooks.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift, TextMouthProductionTests/RemovalOutcomeTests.swift -->

`LibraryPackageKey` pairs the folder and package names for launch and sync, excluding feed items and rows without a package.
`RemovalPackages` holds who owned what as a command began, since a row that has gone can't be asked again.

- Rows share a package when their paths resolve to one place, also through a link, by the volume's own rule for names (`FolderPathEquivalence.library`).
- A package that an unreadable or kept row names, or that holds another book's package, is protected: it stays whatever goes.
- `needsFiles(of:excluding:)` says whether the package has an owner besides the rows that this command takes.
- `containsBook(in:remaining:)` keeps a folder out of the Trash while a book that stays has its package in it by another path.
- It looks at names and links alone, and never opens or downloads a book.

While the index is being recovered it could lack an owner, so nothing is removed with its files then (`indexRecovery`).

## What a removal takes
<!-- id: shared-package-removal; keys: removeWithFiles, leaveSharedPackage, handOverPackage, RemovalSharing, stillHolds, filesStay, losesPlaces, offersDeletion; src: TextMouth/ViewModels/RecentlyDeletedBooks.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift, TextMouth/ViewModels/LibraryViewModel+RemovalPreparation.swift, TextMouth/Models/RemovalWording.swift, TextMouth/Phone/PhoneLibraryEdit.swift, TextMouthProductionTests/PhoneLibraryEditTests.swift -->

Every removal of a book with its files goes through `removeWithFiles(_:shared:removed:fromSync:pending:delete:)`, on both apps, and one that a sync brings does too.
What a listener is asked first is in [Removing books](removals.md).

- While another row needs the files, only the row goes.
  `LibraryPersistenceService.leaveSharedPackage(of:)` drops the saves queued for the book and any later one, and writes no marker.
  `handOverPackage(of:packages:)` then writes the other book's record at once, since `bookInfo.json` may still name the book that has gone, and passes on the mark of an edited text.
- The last owner takes the files, to the Trash or to Recently Deleted.
  The index without the earlier owners is saved first; if it can't be, the files stay.
- Remove from Library Only shares both steps, and marks only the last owner's package as [retired](library-index.md#retirement-markers).

`RemovalSharing` is what the question promised: the books that go on this device alone (`local`), those whose files stay (`staying`), and those that lose their place because the files move with another row (`earlier`).
A removal that had to wait asks `stillHolds(for:in:)`, and doesn't go when it would now take more than its question said.
`RemovalText` has the sentences (`filesStay(title:)`, `losesPlaces(_:)`, `staysLocal(_:)`), and `filesAreShared` for the report.
When every file stays, the Mac offers only Remove from Library Only (`RemovalChoiceWording.offersDeletion`).

`packageRemovalRefusal(_:)` refuses a book for the work on it, never for sharing its files.

### With sync on
<!-- id: shared-package-sync; keys: SyncCenter.removing, removal receipt, 0.6.12, staysLocal, applySync, handOver, heir, booksInPackage; src: TextMouth/ViewModels/RecentlyDeletedBooks.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouth/ViewModels/LibraryViewModel+Cloud.swift, TextMouth/Services/Sync/SyncCenter.swift, TextMouth/Services/Sync/StoreUpdate.swift, TextMouthProductionTests/SyncCenterTests.swift, TextMouthProductionTests/SyncChangedContentTests.swift, TextMouthProductionTests/StoreUpdateTests.swift, TextMouthProductionTests/SyncLibraryHostTests.swift -->

A Mac on 0.6.12 deletes the whole package for a removal that comes by sync.
So `SyncCenter.removing(_:from:shared:fromSync:perform:)` writes no [removal receipt](library-sync-removals.md#book-removal-receipts) for any owner of a package that was shared as the command began, the last one included.
Such a book goes from this device alone, and sync may bring its row back.

`applySync` checks every book that a sync removes before it hands over a package, since a handover can change the next owner's edit mark, and with it the row.

The package's pointer (`.storeCopy.json`) names one of its books, and only that one takes part in the sync (B328).

- Once that book has gone, the next sync hands the pointer to the book that takes the record too (`heir`, `StoreFetch.handOver`).
- If TextMouth was quit while a version of the former book came in, the rest of that version comes first.
- What the package holds beyond the next book's version goes up as a change of that book.
  Where another device may have made it, each device keeps the file it replaces.

Every book of the package counts wherever its files could go or change (`Library.booksInPackage(of:)`, B342).

- Remove Download, the removal of unopened downloads, and another device's version ask about each of them, so the files stay while one is open, in use or kept.
- Remove Download proves the copy of the book that the pointer names, whichever was chosen (`SyncCenter.removeBookDownload`).
  Each book of the package is then In Cloud, and freed on purpose.
- A version leaves a file that another book opens, unless it has something at that name.
- A download names a file only in the row of the book that the pointer names (`SyncCenter.fetchBook`).

## When the shared file changes
<!-- id: shared-package-changes; keys: rowsSharingContent, haveSharingBooksFollow, publishConvertedTracks, isPackageNamed, DUPLICATE_REPLACED_SHARED, B321; src: TextMouth/ViewModels/RecentlyDeletedBooks.swift, TextMouth/ViewModels/LibraryViewModel+OggConversion.swift, TextMouth/ViewModels/LibraryViewModel+AudioEditing.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouthProductionTests/OggBookCommitTests.swift, TextMouthProductionTests/AudioEditSaveTests.swift -->

`rowsSharingContent(of:)` finds the other rows that name the same file of the same package.

- Once an audiobook's file is converted, or saved by the audio editor, those rows take its name and index, and after an edit its checksum (`haveSharingBooksFollow(_:toFile:index:editedHash:)`), before the old file goes.
- `publishConvertedTracks(_:)` tells the other book's reader the new names of a folder's tracks before the old ones go.
- A new file that a sync brings goes into each of those rows that has its format (`syncDidUpdateContent(bookID:content:outcome:)`).
- Replace Existing, and a web book's reload, leave a package that another row names where it is (`isPackageNamed(like:)`, `DUPLICATE_REPLACED_SHARED` in the log): the two books have a package each from then on.
  The new package gets the pointer, also where that names the other book, and the next sync makes it this book's (`StoreFetch.handOver`, FU128).
  The duplicate's question says beforehand that the files stay (`replacedCopySentence(movesToTrash:filesStay:)`).
