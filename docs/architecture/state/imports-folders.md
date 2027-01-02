# Imports: folders
<!-- id: imports-folders; keys: Import Folder, folder import, unpacked book, folder of tracks; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
What every import does is in [Imports](imports.md).

## A folder of tracks
<!-- id: folder-tracks; keys: audiobook folder, folder import, no book error, loose audio files; src: TextMouth/Services/FileImportService.swift -->

A folder of tracks (FR17): importFileWithReport sends a folder of tracks that no format reads to importAudioFolderWithReport, which shares publishTracks with the ZIP import.
A folder with no unpacked book (see the next section), no DAISY book, and no tracks throws FolderWithoutBookError.

## A book kept unpacked in a folder
<!-- id: book-kept-unpacked-folder; keys: unzipped EPUB, PublicationFolder, packed file, working copy, Import Folder, Guide.epub, FR79, F1; src: TextMouth/Archives/PackageGuard.swift, TextMouth/Parsers/PublicationFolder.swift, TextMouth/Parsers/BookFormat.swift, TextMouth/Parsers/ContentChecksum.swift, TextMouth/Base/FolderContents.swift, TextMouth/Services/FileImportService.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouthProductionTests/PublicationFolderTests.swift, TextMouthProductionTests/PublicationFolderImportTests.swift -->

A book kept unpacked in a folder (FR79, F1): an EPUB, a Word, PowerPoint, or Excel file, or an OpenDocument file, unzipped.
`PublicationFolder.detect(at:)` tells the kind from the marker files at the folder's top and its `META-INF`, never from its name, in the order eBraille, EPUB, DAISY 2.02, DAISY 3 (an OPF of EPUB's namespace is EPUB's), Office Open XML, OpenDocument.
A DAISY book and an NLS BARD braille book are none of these and keep their routes.
- Every reader of these formats reads one file, so `FileImportService.importPublicationFolder` packs the folder into the file it came from, in an `ArchiveExtractionDirectory` a `defer` removes on every path.
  It imports that file as `importFileWithReport` imports any file, standing in for the folder.
  `BookFormat.detect(from:)` asks `PublicationFolder` before its DAISY checks, so TextMouthParsers holds the type.
- Before the checksum (`readingSource`), `PublicationFolder.inventory(of:)` checks the count and size of the files against `PackageGuard` as `FolderContents.allRegularFilePaths` lists them (FU48).
  At `copying`, the packer lists and checks them again, giving the current total to `requireRoom(forWriting:onVolumeOf:)` before creating the archive.
  A full disk fails the copying step.
  Cancel is read before each file of the listing, checksum and packing.
- The packer writes `mimetype` first and stored, stores a file whose format is compressed already (pictures, audio, video, fonts), and deflates the rest.
  It follows no symbolic link, and leaves out hidden files except `_rels/.rels`.
- The book is known by the folder's checksum (`ContentChecksum.folderHash`, from each file's MD5 and path), so the same folder again is a duplicate.
  `PublicationFolder.contentHash(ofPackedFileAt:)` makes it again from the packed file's entries, so the book's `.tmb` package checks out against its record.
  It throws now: `PackageGuardRefusal` past the entry or size limit (`PackageGuard`), `ArchiveEntryOverflow` for an entry that holds more than its record says, and `ImportCancelled` at Cancel, checked before each entry.
  An entry it cannot read, and a file it cannot open as a ZIP archive, are still nil; its caller, `content(at:of:hasChecksum:)`, `try`s it.
- The import sets `isFromFolder`, so the folder is never deleted or offered for deletion (see the section below).
  A folder named like a single-file format ("Guide.epub") that holds no such book is refused as a folder with no book (`canBeKeptAsFolder`), not failed at reading.
- `LibraryViewModel.importSources` keeps a folder with several package files as one book when `detect` says it is one.
  The import queue reads the folder's markers before trying any loose package file as DAISY.
- A file that stands for such a folder, chosen on its own, imports the folder on the Mac and is refused on the iPhone (F2, see [Imports: a book's index file](imports-index-files.md)).
- The iPhone's Import Folder… runs this code on its own copy of the folder (see [A folder chosen on the iPhone](imports.md#a-folder-chosen-on-the-iphone)).
- Not built: a ZIP holding an unpacked book (F3).
- Left: a folder with only a package document, or only a `mimetype`, with the EPUB reader's "missing META-INF/container.xml" sentence.
  An alias is packed as a small file, and a folder name over 250 bytes fails in the system's words.

## A folder of several books
<!-- id: folder-of-several-books; keys: folderBooks, importFolderBooks, FolderChoice, talking book folder, loose book, F3, F4; src: TextMouth/Services/FileImportService+FolderBooks.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift; status: incomplete; issues: FR136 -->

`FileImportService.folderBooks(in:)` looks through a folder chosen to import, and returns nil when it is imported as one item: one book, a folder of tracks, or a folder with no book beneath.
`FileImportService.importBooks(inFolder:…)` looks, asks and imports on the import queue, for `LibraryViewModel.importsFolderOfBooks` and for [a command in Terminal](../terminal.md#importing-from-terminal).
- It asks only with an unpacked book to import and single files or archives beside it, in the app by `CollectionQuestion`.
- `importFolderBooks` runs the batch through `importSupportedFiles`, so duplicates, progress, Cancel, and the closing words are a ZIP's.
- Archives are not part of the batch: each is queued as its own import, before the folder's import counts as over, when the iPhone may sweep its copy.
- A subfolder is treated as if chosen alone; links, hidden items, and packages are never entered.
- A loose book (`PublicationIndexFile.looseBook`) is packed from its own files (`PublicationFolder.members`), and its names are kept from the rest of the walk.
- `importFolderItem` imports a DAISY book whose files hold audio as an audiobook (`talkingBookInventory`).

## Copying tracks, and room for them
<!-- id: copying-tracks-room-them; keys: free space, reserve, APFS clone, copy on write, playlist, M3U, CUE sheet, OriginalFileStamp; src: TextMouth/Services/FileImportService.swift, TextMouth/Services/FileImportService+CueSheets.swift, TextMouth/Archives/ArchiveBudget.swift, TextMouth/Services/ImportFailure.swift, TextMouth/Base/FileStamp.swift, TextMouth/Parsers/ContentChecksum.swift, TextMouth/Models/OriginalFileDeletionWording.swift, TextMouth/Services/SpeechExport/SpeechExportSpace.swift, TextMouth/ViewModels/LibraryViewModel+OggConversion.swift, TextMouthProductionTests/ImportFinishedAfterDuplicateTests.swift -->

`ImportRun.reading` takes an `OriginalFileStamp` before reading a local file or after reading a cloud placeholder.
The playlist or CUE sheet gets a stamp when parsed, and `trackHash` stamps each file as `ContentChecksum.folderHash` reads it.
After copying tracks or extracting an archive, `checkSources` compares identity, size and modification time before publication.
A changed file stops the import with `OriginalFileChanged`.
If a source has disappeared, `checkUnchanged` leaves the copy alone since it may be the only one.

A folder of tracks and a playlist copy their tracks through FileImportService.copyTracks(_:into:), which first asks requireRoom(forCopying:onVolumeOf:).
The check is the rule of the archives (ArchiveLimits.current, so its freeSpace and freeSpaceReserve, which tests replace), applied to the sum of the tracks' sizes (the reserve is 1 GB) before the first byte is copied.
It throws CocoaError.fileWriteOutOfSpace, which ImportFailure words as a full disk.
- A track the copy will clone counts as empty (ArchiveLimits.copyIsClone, from volumeClonesCopy(from:to:): the source and the destination on one volume that supports cloning, and the source not still in the cloud),
- a file whose size cannot be read counts as empty, and
- a disk whose free space cannot be told is not checked.
The manifest and a later Ogg conversion's output are not counted, so the check is a lower bound, and the space is measured where the package is staged, not where it publishes.
The same rule is written out again in ArchiveBudget's admission of an archive, SpeechExportSpace, and LibraryViewModel+OggConversion's check, and a shared helper is a known follow-up.

## A folder with a DAISY book beneath it
<!-- id: folder-daisy-book-beneath-it; keys: nested DAISY, __MACOSX, symlink, Finder metadata, enumerator, subfolder; src: TextMouth/Services/FileImportService.swift, TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/AudioBookParser.swift, TextMouth/Services/MaintenanceFileAccess.swift, TextMouth/Models/ImportProgressWording.swift -->

A folder with a DAISY book in a folder beneath it, at any depth, is no folder of tracks, since such a folder is no book and its tracks belong to the books beneath it.
`isFolderOfTracks` asks `holdsBookBeneath` with `isDAISYBookFolder`: a DAISY book's folder that is no part of an unpacked book, whose package folder has a package file too.
An unpacked book beneath changes nothing, and `ownTrackPaths` leaves its files out of the tracks, their narration included.
The search runs only once the folder is known to hold tracks of its own, and passes over hidden items, Finder's __MACOSX folder, and symbolic links.
Every walk of tracks (`AudioBookParser.audioFiles`, `filesHeld`, and `holdsBookBeneath`) calls `skipFinderMetadataFolder`, which skips only a real folder of that name.
`NSDirectoryEnumerator.skipDescendants()` on a file or a symbolic link skips the contents of the next folder listed beside it, so only a real folder is skipped, and `MaintenanceFileAccess`'s walk of a package skips only folders for the same reason.
A book folder that is itself a symbolic link still scans as an error: `isFolderOfTracks` is false and `filesHeld` is 0.
Whether an item is a folder has two answers: `URL.isFolder` follows a link, as for a folder the listener picks, and `FolderContents.isFolder(_:)`, which the walks ask, doesn't.
The error's words (`ImportProgressWording.noBookInFolder`) list the files the folder holds at any depth, and do not say the books are inside it.

## A folder's original is never deleted
<!-- id: folder-original-never-deleted; keys: delete original, keep original, folder import, cover, lyrics, Move to Trash; src: TextMouth/Services/FileImportService.swift -->

A folder's original is never deleted.
ImportedBook.isFromFolder is set for both folder branches, the DAISY book's and importAudioFolderWithReport's, so mayDeleteOriginal is false for a folder of tracks too.
It holds files the import did not copy (a cover, lyrics, a Bonus folder), and is never deleted or offered for deletion.
FileImportService.deleteOriginalFile(at:) refuses a folder too, or a link to one (fileExists(atPath:isDirectory:) follows links), whatever its caller decided: it removes nothing, sends nothing to the Trash, and does not throw, since nothing failed; it writes one ORIGINAL_KEPT line.

## The library folder an import goes into
<!-- id: import-goes-with-its-folder; keys: renamed folder, moved folder, deleted folder, formerFolders, folderNow, moveAstrayBooks, waiting import; src: TextMouth/ViewModels/LibraryViewModel+FolderManagement.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/ViewModels/LibraryViewModel+BookOperations.swift -->

An import holds the path of the library folder it was chosen for, and may wait for hours behind others.
- `LibraryViewModel.formerFolders` notes the ID of each folder that is renamed, moved or deleted, by the path it had.
- `folderNow(at:)` gives the folder's path now, or that of the nearest folder above one that is gone.
  Each import asks as its turn comes, and so does an archive's question before it makes a folder.
- An import under way as its folder changes still puts its book at the old path, which no list shows.
  `moveAstrayBooks()` moves it after the folder: `followFolder(of:)` calls it as such a book joins the library, and `performLibraryTransition` once it has let the storage work go.
