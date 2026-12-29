# Password-protected books
<!-- id: protected-books; keys: password, protected book, locked, unlock, FR41, B27, Keychain; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
A book whose own file has a password opens through the person's password, from memory, and leaves no plain copy of its text on disk.

## What opens, and what does not
<!-- id: protected-books-formats; keys: ZipCrypto, WinZip AES, PDF, Word, 7z, RAR, Argon2id, AES-GCM; status: incomplete; issues: FR41, FU138; src: TextMouth/Archives/ZipDecryptor.swift, TextMouth/Parsers/OfficeCryptoDecryptor.swift, TextMouth/Parsers/OpenDocumentDecryptor.swift, TextMouth/Parsers/Argon2id.swift, TextMouth/Parsers/UnlockedSources.swift -->

- Opens:
  - a ZIP-based book (EPUB, DAISY, comic archive, KFX, DOCX, ODT) with ZipCrypto or WinZip AES encryption on its entries;
  - a RAR or 7z archive, or a .cbr or .cb7 comic, with a password on its files or headers;
  - a PDF with a user password;
  - a Word document saved with a password (Standard or Agile encryption);
  - a Word 97-2003 document (RC4 or RC4 CryptoAPI, `LegacyWordEncryption`, sharing Excel's RC4);
  - and an OpenDocument file encrypted by its own manifest (`OpenDocumentDecryptor`: per-entry AES-CBC or Blowfish with PBKDF2, or LibreOffice 24.2+ wholesome `encrypted-package` with AES-GCM and Argon2id up to 256 MiB, 16 lanes, and 10 passes).
    Both open into memory, and Remove Password writes the plain or inner package.
- Refused with words that say a password is why: Word 6 and 95, Word's XOR obfuscation, OpenDocument schemes TextMouth does not know or Argon2id parameters past its limits; and a protected ZIP whose contents pass 4 GB (`EncryptedArchiveError`, which names the files it could not read; a follow-up).
- A protected ZIP, RAR, or 7z collection (several books, or tracks) is asked for once and then imported as a plain one (see Protected and large collections, below).
- Not built: protecting a book that has none, a sealed copy of the text, hiding a title the format encrypts, and an audiobook that stays protected: a protected collection's tracks are kept plain, and a True Audio file with a password is refused.
- A PowerPoint or Excel file in a ZIP package with its entries encrypted opens as other ZIP-based books do, and one saved with a password (an encrypted package in a compound file) is unlocked as a Word document is; the readers are in [Slides, sheets, and iWork imports](imports-slides-sheets.md).
- DRM is not a password and is refused where each format is read.

## Finding a protected book
<!-- id: protected-books-detection; keys: ProtectionDetector, central directory, isLocked, isLockedForDisplay, caches; src: TextMouth/Archives/EncryptedArchive.swift, TextMouth/Parsers/EPUBParser.swift, TextMouth/Parsers/UnlockedSources.swift, TextMouth/Models/Book+Protection.swift, TextMouth/Archives/ZipCentralDirectory.swift -->

- A record keeps no marker and no secret: `ProtectionDetector` looks at the file (a ZIP's central directory, a PDF's lock, a compound file's encrypted-package stream), so an older TextMouth reads every record as before.
- The ZIP password scan checks for Cancel at entry boundaries about every 256 KiB of the central directory, and before each further megabyte of a search for the end record.
  `EPUBParser` clears the cancellation flag for this scan so an EPUB finishes as promised.
  An eBraille book uses the same scan but has its own cancellation checks.
- Each answer is kept by path, size, and date in this Mac's caches (`ProtectionLooks.json`), so a library is looked at once.
  A list reads the kept answer (`Book.isLockedForDisplay`) and never waits on a file; a background pass at launch (`lookForProtectedBooks`) fills it in and redraws the list.
- A file only in the cloud is never looked at, since any read downloads it; the reader asks again once it is here.
- Every filter that looks at a book asks its cheap questions first and the protection question last.

## Unlocking
<!-- id: protected-books-unlock; keys: UnlockedSources, UnlockBookPanel, remember, CredentialStore, wrong password; src: TextMouth/Parsers/UnlockedSources.swift, TextMouth/ViewModels/ReaderViewModel+Unlock.swift, TextMouth/Views/Protection/UnlockBookPanel.swift, TextMouth/Services/Protection/CredentialStore.swift -->

- A reader of a locked book tries remembered passwords (the book's own first, then the others, newest first) before it shows `UnlockBookPanel` in place of the book.
  On the iPhone the panel scrolls in [PhoneFieldScrollView](../platforms-phone-interface.md#phonefieldscrollview-a-scrolling-panel-with-a-text-field) (B145).
- A wrong password is spoken and shown, and the field takes focus again, emptied.
  Every outcome has its own sentence, and the attempt is announced as it begins.
- Unlocking is for now: the plain bytes (or the PDF's password) are held in memory by `UnlockedSources`, by file path, with one hold for each window; the last window to close lets go.
  Every ZIP reader and the PDF parser open through `UnlockedSources`, so they read the plain form unchanged.
- The Keychain item is one for each book, named by the book's checksum, service "TextMouth Book Password".
  Listing items asks for attributes only, since a password item does not allow its data with every match.
  On the Mac the login keychain ignores "this device only"; the item stays this Mac's because it is not synced.
  The data-protection keychain needs a signed build with an access group and is not used.
  Hosted tests always get an in-memory store (`CredentialStores`), and no test calls the Keychain.
- The Keychain is written on one queue, `CredentialStores.writes`, in the order asked, never on the main thread.
  A quit waits for it, two seconds at most (`waitForWrites(until:)`).
- A password typed as a book was added with Remember off, or one the Keychain refused, is kept in memory until the book is first opened (`keepUntilOpened(_:forBook:)`).
- A RAR or 7z archive is `ProtectionScheme.ownArchive`, found by `ProtectionDetector` from its headers (see [Imports: 7z archives](imports-7z.md)).
  Its stored value is still "rar", the one the files already on disk (`ProtectionLooks.json`) hold, though the scheme now stands for every archive of TextMouth's own reader; a tar archive keeps no password, so none has this scheme.
  `UnlockedSources` holds its stand-in ZIP in memory, as it holds a protected ZIP's plain form, and tries the password as typed and then in each Unicode form (`ArchiveStandIn.plainArchive`).
  RAR 3 and 4 cannot tell a wrong password from damage, so they say so (`UnlockFailure.wrongPasswordOrDamaged`).
  For a comic, the Unlock panel reports a size limit as such and a missing volume as a split comic, since the library keeps only single-file comics.
  For a RAR or 7z collection or comic, `ArchiveKeyBudget` counts password work across all the files opened to try remembered passwords and the extraction that follows.
  The limit ends automatic attempts and each password the listener types gets its own allowance.
  Remove Password writes the stand-in (see [Imports: RAR archives](imports-rar.md)).
- Passwords are `Secret`s: they print "redacted", are never logged or written to a file or record, and are wiped where they are held.
  A copy of a `Secret` keeps its own bytes until it is wiped too.

## Adding a protected book
<!-- id: protected-books-import; keys: Import Locked, import question, publishLockedBook, waitingProtectedImports, waitingReaders; src: TextMouth/Services/FileImportService+Protected.swift, TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift -->

- A protected book chosen by itself is asked about before it is added (`ImportPasswordRequest.Moment.beforeAdding`), in a panel with Unlock and Import Locked.
  Of several files, a folder or an archive, the protected books come in locked, and one question about all of them follows when no import and no other import question is left (`askAboutLockedArrivals()`).
  It names up to three, counts the books its passwords opened, and leaves out a book deleted meanwhile.
  It has no Cancel, since the books are in already: Escape is Import Locked.
  A password is tried against each book still waiting, remembered under the checksum the import will know the book by, and a password that fits only some says so.
  With only one protected file, `ImportPasswordRequest.heading` names the book, by its file's name.
  A later selection waits in `waitingProtectedImports` until the question on screen ends.
  The iPhone's sheet then closes and another opens.
  The Mac's sheet turns to the next question, and VoiceOver hears how the last one ended and what the next one asks in one announcement (`tellQuestionEnded(saying:)`).
- A reader that an import opens waits for the question about its own book (`openWaitingReaders()`), since its window would cover the question, and Cancel Import takes both back.
  On the Mac the question after an import is said only to a listener in the Library, once VoiceOver has landed (`tellQuestionOnceLanded(after:)`).
  A wrong password leaves the form open, and leaving the foreground masks a visible password.
- Either way the book is added by `publishLockedBook`: nothing is read, its record holds an empty index, and its title is its file's name until it is unlocked and refreshed.
  The detector's answer about the staged file moves with it to the package (`ProtectionDetector.didMoveFile(from:to:)`), so the book's first row says "Locked".

## Protected and large collections
<!-- id: protected-large-collections; keys: FR65, FR66, CollectionArchive, CollectionQuestions, LargeCollectionHandling, ArchiveOutput, large RAR, Large Archive; src: TextMouth/Services/Import/CollectionArchive.swift, TextMouth/Services/FileImportService+Collections.swift, TextMouth/ViewModels/LibraryViewModel+CollectionQuestions.swift, TextMouth/Models/CollectionWording.swift, TextMouth/Archives/ArchiveOutput.swift, TextMouth/Archives/ZipDecryptor.swift, TextMouth/Services/ArchiveExtraction.swift, TextMouth/Services/Protection/CredentialStore.swift -->

A ZIP, RAR, 7z, or tar archive of books or tracks (a collection) is made ready by `CollectionArchive`, and then `FileImportService.importCollection` detects and imports it as it does a plain ZIP: a DAISY book, a BARD package, a batch of books, or tracks for one audiobook.
`CollectionArchive.Form` is what the import reads: `.zip(URL)` (the file, a RAR stand-in, or a protected ZIP's plain copy) or `.largeArchive`.
- The import asks through `CollectionQuestions` on its own thread and waits; the library answers with panels (`LibraryCollectionQuestions`), and a test answers itself.
  With no questions object a protected archive is refused in words and a large RAR imports as its contents suggest.
- A protected ZIP is tried against every remembered password first (`CredentialStore.candidates`), then asked for in one panel that stays up between attempts.
  A password typed with Remember on is kept under the archive's checksum.
  The plain copy is written to an extraction directory by `ZipDecryptor.writePlainArchive`, an entry at a time, through an `ArchiveOutput` (the same writers fill memory or a file).
  Both the password check and the copy report a file over 256 MB as too large because each file must fit in memory.
  It holds at most `ZipDecryptor.largestFileArchive`, 4 GB (no ZIP64) and 10,000 entries; a larger protected ZIP is not opened, and extracting it straight to disk is the follow-up (FR66 comments).
- A protected RAR or 7z goes the same way, through the stand-in's writer in place of the plain copy.
- A RAR, 7z, or tar archive that does not fit a stand-in (`ArchiveStandIn.fits`: past 4 GB or 65,535 members) is never copied.
  The person is asked "Large Archive" (`LargeCollectionHandling`: `separateBooks` or `oneAudiobook`, the one the contents suggest being the default button), and `extract(ownArchive:into:budget:)` of `ArchiveExtraction` unpacks it once into the directory the books or tracks are read from.
  The import limits (`ArchiveBudget`) still apply, and a member that fails its checksum refuses the archive.
- Cancel at any question, or while a typed password is tried, ends the import without a word (`CollectionImportDeclined`).

## What a protected book never writes
<!-- id: protected-books-no-copies; keys: content.md, contentIndex.json, anchors, skipped headings, Edit Text, sync backup, cache; src: TextMouth/Services/BookContentAnalysisService.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/Sync/StoreBackup.swift -->

- No content.md, no reading text, no content index in the record, no words around a saved place, no skipped section (its label and ID hold the heading's words), no Edit Text copy, and no write of the book's metadata into its file.
- Every pass that rebuilds text skips the book silently: the launch re-reads, cache rebuilds, Redo Text Extraction, the metadata refresh, the anchor backfill, and the statistics pass.
  The backstops are `generateReportedCacheContent`, `saveContentAnalysis`, `saveBookInfo(for:contentIndex:)`, and `updateContentIndex`.
- The sync backup leaves out a protected book's `content.md`, content index and `.editedText.json`.
  Of the files whose names start with `content.md.`, only [the book's own file](library-sync-store.md#a-book-whose-own-file-has-such-a-name) can go into the backup.
  If an older backup left that file out, the upgraded device can still send its protected copy after another one removed the password.
  A device with the plain file keeps it and saves the protected one as a [kept download](library-sync-store.md#a-local-edit-during-a-download).
- A duplicate is judged by the checksum of the file as it is, so the same book without its password is not a duplicate of it.

## Removing a password
<!-- id: protected-books-removal; keys: Remove the password, ProtectionRemoval, unprotecting; src: TextMouth/Services/Protection/ProtectionRemoval.swift, TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift, TextMouth/ViewModels/ReaderViewModel+Unlock.swift, TextMouth/Views/Protection/UnlockBookPanel.swift -->

- The panel's checkbox, the Mac's Book menu, and the iPhone's Book Settings over the reader all call `LibraryViewModel.removePassword(of:then:)`.
  The last two ask first (`removePasswordQuestion(of:isAsked:)`); the checkbox is an answer of its own.
- The book's own file is rewritten, never into a second copy: a hidden copy beside it, then one rename.
  A failed write deletes its copy, and the launch deletes one a crash left.
  A book without a package is refused, since its file is the person's own.
- PDFKit says that it wrote a PDF on a disk without room and leaves one that nothing opens, so `ProtectionRemoval.isWhole(_:copyOf:)` opens the copy and counts its pages before the rename.
- `UnlockedSources` notes the file's size and date as it unlocks it, and a file that changed since (another Mac shares the library) is not rewritten from the older plain bytes.
- The library holds the plain form itself and marks the book `TextRereadWork.passwordRemoval`, so a window may close meanwhile, while Replace Existing, a sync, and quitting wait.
- Every window of the book hears `LibraryBookEvent.passwordRemoved`: it lets go of the plain form, and one that still asks for the password opens the book.
- A ZIP-based book and a Word document are written from the plain bytes in memory, and so is a RAR or 7z comic: a .cbr or .cb7 becomes a plain ZIP under the same name; a PDF is written with empty passwords, which keeps its outline and labels.
- The row then takes the new file's checksum, its metadata reader's version is cleared (so the next refresh reads the real title and author), and the password kept for the old file is forgotten.
- With library sync the plain file travels as the book's next version, and the other device opens it without a password once it has it.
  `syncDidUpdateContent` looks at the file again there, so the row stops saying "Locked".
