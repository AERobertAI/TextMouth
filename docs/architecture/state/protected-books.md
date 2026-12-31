# Password-protected books
<!-- id: protected-books; keys: password, protected book, locked, unlock, FR41, B27, Keychain; src:  -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
A document can arrive with its own password, or TextMouth can protect the files in a book's package together.
Both kinds use the same reader, password questions and encrypted notes (see [Book passwords](../../user/book-passwords.md)).

## What opens, and what does not
<!-- id: protected-books-formats; keys: ZipCrypto, WinZip AES, PDF, Word, 7z, RAR, Argon2id, AES-GCM; status: incomplete; issues: FR41; src: TextMouth/Archives/ZipDecryptor.swift, TextMouth/Parsers/OfficeCryptoDecryptor.swift, TextMouth/Parsers/OpenDocumentDecryptor.swift, TextMouth/Parsers/Argon2id.swift, TextMouth/Parsers/UnlockedSources.swift -->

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
- TextMouth can protect a single downloaded text book, including a book made up of several files.
  A protected collection's audio tracks are kept plain and a True Audio file with a password is refused.
- A PowerPoint or Excel file in a ZIP package with its entries encrypted opens as other ZIP-based books do, and one saved with a password (an encrypted package in a compound file) is unlocked as a Word document is; the readers are in [Slides, sheets, and iWork imports](imports-slides-sheets.md).
- DRM is not a password and is refused where each format is read.

## Finding a protected book
<!-- id: protected-books-detection; keys: ProtectionDetector, central directory, isLocked, isLockedForDisplay, caches; src: TextMouth/Archives/EncryptedArchive.swift, TextMouth/Parsers/EPUBParser.swift, TextMouth/Parsers/UnlockedSources.swift, TextMouth/Models/Book+Protection.swift, TextMouth/Archives/ZipCentralDirectory.swift, TextMouthProductionTests/UnlockedSourcesTests.swift -->

- A book record holds neither the password nor a lock flag.
  `ProtectionDetector` checks the file itself, including a ZIP's central directory, a PDF's lock or a compound file's encrypted-package stream.
- The ZIP password scan checks for Cancel at entry boundaries about every 256 KiB of the central directory, and before each further megabyte of a search for the end record.
  `EPUBParser` clears the cancellation flag for this scan so an EPUB finishes as promised.
  An eBraille book uses the same scan but has its own cancellation checks.
- `ProtectionDetector` checks for a TextMouth file before dispatching on format, including when a row still names the original.
  `ProtectionLooks.json` keeps the answer by path, size, date, file number and format.
  A TextMouth file keeps the older ZIP answer with a separate `sealed` flag.
  A list reads the kept answer (`Book.isLockedForDisplay`) while a background pass at launch (`lookForProtectedBooks`) fills it in and redraws the list.
- The reader waits for a cloud file to arrive before checking it.
  [Search Library](search-library.md#texts-from-the-cloud-on-request) and [Terminal](../terminal.md) can also withhold saved words by the exact wrapper name while the file is away.

## Unlocking
<!-- id: protected-books-unlock; keys: UnlockedSources, UnlockBookPanel, remember, CredentialStore, wrong password; src: TextMouth/Parsers/UnlockedSources.swift, TextMouth/ViewModels/ReaderViewModel+Unlock.swift, TextMouth/Views/Protection/UnlockBookPanel.swift, TextMouth/Services/Protection/CredentialStore.swift -->

- A reader of a locked book tries remembered passwords (the book's own first, then the others, newest first) before it shows `UnlockBookPanel` in place of the book.
  On the iPhone the panel scrolls in [PhoneFieldScrollView](../platforms-phone-interface.md#phonefieldscrollview-a-scrolling-panel-with-a-text-field) (B145).
- A wrong password is spoken and shown as an error, with the attempt selected for replacement.
  Every outcome has its own sentence, and the attempt is announced as it begins.
- `UnlockedSources` holds the plain bytes, a PDF's password or an opened `SealedFile` by file path, with a hold for each reader.
  The last reader to close releases the entry and its reading key.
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
- `Secret` prints "redacted".
  Wiping a byte buffer cannot erase separate copies, including the Swift strings a field holds.

## Adding a protected book
<!-- id: protected-books-import; keys: Import Locked, import question, publishLockedBook, waitingProtectedImports, waitingReaders; src: TextMouth/Services/FileImportService+Protected.swift, TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift, TextMouthProductionTests/ProtectedImportTests.swift -->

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
  A wrong password stays selected, and leaving the foreground masks a visible password.
- Either way the book is added by `publishLockedBook`: nothing is read, its record holds an empty index, and its title is its file's name until it is unlocked and refreshed.
  The detector's answer about the staged file moves with it to the package (`ProtectionDetector.didMoveFile(from:to:)`), so the book's first row says "Locked".
- A TextMouth package whose book has a password comes in the same way, copied (`importPackageCopy`) or taken back after Remove from Library Only (`reinstate`), and is asked about afterwards (B387).
  A plain text of the book beside it goes (`discardDerivedReading(of:)`).
  Its marker's braille table, encoding and web reading count for the format the file had before it was protected (`SealedFile.libraryFormat(of:for:)`).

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

## Giving a book a password
<!-- id: protected-books-setting; keys: Protect with Password, Change Password, BookPasswordRequest, BookPasswordPanel, Current password, Keychain; src: TextMouth/Models/Book+Protection.swift, TextMouth/Views/Protection/BookPasswordPanel.swift, TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift, TextMouth/Services/Protection/CredentialStore.swift, TextMouthiOSUITests/ProtectBookUITests.swift -->

`BookPasswordRequest` fixes the selection at the command.
`protectionRefusal` checks for an audiobook, shared package, active work, pending scan, missing download or unsuitable file before the sheet offers a field.
The warning that a forgotten password cannot be recovered precedes the fields and is announced when they appear.
Changing the password takes the open reader's key or asks for Current password.
If the last reader closed meanwhile, the sheet adds that field and keeps both new entries.

After the file check, `setPassword` takes the latest row and reserves the book before leaving the main actor.
Publication holds the new key while open readers take theirs, preserves a later position and local voice settings, and forgets the old Keychain item.
A Keychain write failure after publication leaves the new password in force and the warning on screen.

## The file an older TextMouth sees
<!-- id: protected-books-envelope; keys: SealedFile, AES-GCM, PBKDF2, header, TMSEALED, ZIP64, CBZ, compatibility; src: TextMouth/Parsers/SealedFile.swift, TextMouth/Parsers/UnlockedSources.swift, TextMouth/Models/Book+Protection.swift, TextMouthModuleTests/SealedFileTests.swift -->

The package keeps its name.
The source becomes `UUID.format.cbz` and the row's format becomes `comic`.
`Book.originalReadingFormat` recovers the reader from the middle extension.
The one ZIP entry, `TMSEALED`, marks unsupported strong encryption.
An older ZIP reader finds a locked comic and refuses it.
The directory lists no book data and ends with ZIP64 records, including for small books.

The header begins with the marker, version and a random 16-byte file identity.
The password slot adds the derivation method, round count and 16-byte salt, then a CryptoKit AES-GCM box wrapping a random 256-bit file key.
Its authenticated data covers the preceding header bytes.
CommonCrypto derives the wrapping key from NFC UTF-8 with PBKDF2-HMAC-SHA256.
Writers use 600,000 rounds and readers check the range 600,000 through 2,000,000 and the attempt budget before derivation.

The file key seals 64 KiB chunks with AES-GCM.
Each nonce is four zero bytes and the little-endian 64-bit chunk number.
Each chunk authenticates the immutable header prefix, that number and the final flag.
The writer holds a full chunk until the next byte, so an exact multiple ends with a full final chunk and an empty file has one empty final chunk.
The reader checks the directory and end of file too.
An unsupported version or derivation is refused.
The header ends with the first 8 bytes of the SHA-256 of all its other bytes, which the reader compares before the derivation.
A header that fails it reports damage, so a slot that then cannot be opened means a wrong password.
The check needs no key and protects nothing: the slot's tag and each chunk's do.
Failed chunk or directory checks report damage.

Change Password writes a fresh file with a new identity, salt and file key, and seals the notes and any usable reading again.
An earlier copy still belongs to its earlier password.
The new file's directory lists the reading keys of the files before it (`SealedBook.earlierKeys`), never a file key.
They are read when a note doesn't open with today's key (`Book.earlierNoteKeys`), as a note that another device sealed before the new file reached it, and that note is sealed with today's key at its next save.
Remove Password leaves them in the plain record (`BookInfo.noteKeys`), where they protect nothing, and Protect with Password takes them into the next file.

## Replacing a package
<!-- id: protected-books-exchange; keys: BookProtection, SealedBook, PasswordChangeJournal, stopped save, swap, edited text, unknown fields; src: TextMouth/Services/Protection/BookProtection.swift, TextMouth/Services/Protection/SealedBook.swift, TextMouth/Services/ImportStaging.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift, TextMouthProductionTests/SealedBookTests.swift, TextMouth/Services/LibraryIndexQuarantine.swift, TextMouth/Models/BookInfo.swift -->

1. Flush deferred record writes and check the book, package, source and record agree.
   `SealedBook.inventory` includes hidden files and empty directories and refuses links, special files and missing downloads.
   The encrypted stream starts with a length and a JSON directory of at most 8 MiB, then the files in order.
   The original record carries private and unknown fields.
   `SealedBook.Additions` keeps fields a later app added to the row, record, metadata and state of this edition through another password change.
   Only the book with the same library ID gets them back.
   Keep Markdown that lacks a matching generated fingerprint or has an edit record, even if the next reader could rebuild the rest.
   A PDF's or a picture book's Markdown always goes inside, since it holds the pages an earlier recognition read better (`HeldTextReading.formats`); removal restores it as a reading, not as an edit.
   A feed's item is refused, since its feed deletes and fetches its file by its own rules.
   A different draft beside the wrapper gets its own Kept Copies name on change or removal, even when the book already holds an edit.
2. Prepare the replacement beside the book.
   Hash each input as it is written, reopen the encrypted file with the new password and compare the SHA-256 digest of the entire decoded stream.
   Unpacking checks each file on disk against its directory entry.
   Flush the new package and check the saved record.
3. Write and flush a device-local `Password Changes` record with the two source checksums, staging name and digest of the old inventory.
   Check the original again and exchange the directories.
   Compare the displaced package with that inventory before discarding it.
   A late change calls for a return swap.
   If that fails, keep both packages for recovery.
   After any other failure with a changed inventory, `apply` begins again, three attempts in all, since TextMouth's own launch passes and savers write into the package.
4. Flush confirmation before deleting the displaced package, so an interrupted deletion cannot look like a later edit.
   Write the replacement row to the index before retiring the journal.
   On removal the new plain record keeps any fields known only to the row in `BookInfo.passwordChangeRow`.
   A checkpoint preserves them while the index is pending and drops this copy on its next save after confirmation.
   `PasswordChangeJournal.recover` checks the installed record and source at launch and can return an unconfirmed swap.
   Ordinary staging cleanup skips unresolved exchanges.
   `supersedes` also checks late record retries after the journal has gone.

## The encrypted reading and notes
<!-- id: protected-books-sealed-text; keys: .reading.sealed, .without-sealed-text, SealedText, LZFSE, bookmark, readingKey, HKDF, equations; src: TextMouth/Services/Protection/SealedText.swift, TextMouth/Services/ReadingTextCache.swift, TextMouth/Parsers/UnlockedSources.swift, TextMouth/Services/Protection/BookProtection.swift, TextMouth/ViewModels/LibraryViewModel+Bookmarks.swift, TextMouth/Services/ImportScratchSpace.swift, TextMouthProductionTests/SealedTextTests.swift, TextMouthProductionTests/PhoneBookmarksModelTests.swift -->

The reading key comes from HKDF-SHA256 over the file key.
For a native password, `UnlockedSources` derives it only after the document opens, using the encrypted source's SHA-256 digest as salt.
`SealedText` compresses `ReadingTextCache.SealedReading` with LZFSE before sealing it with AES-GCM and a fresh nonce.
It includes chapters, headings, pages, pictures, equations and table column names.
The cache binds the format and reader versions and the book's reading choices as authenticated data.
The encoded reading and the saved file each have a 64 MiB limit.
Missing, stale or unreadable copies fall back to the book.

Reading a TextMouth file without a usable copy unpacks the files into an owner-only directory in this device's Import Staging.
TextMouth requests backup exclusion, discards the directory on return and sweeps abandoned directories after a stop.
The Storage preference defaults to on.
`.without-sealed-text` remembers a per-book exception while Storage is off.
Removing the password retires both the exception and `.reading.sealed`.

The row keeps each bookmark's identifier and position.
Its label can instead hold a record separator, `TM1:` and a base64 AES-GCM box with a fresh nonce, authenticated for that bookmark identifier.
The open reader recovers the label, anchor, passage, audio place and unknown fields.
In a book that never had a password even a label beginning with that marker is ordinary text.
A note that no key opens stays in the record as it is and is shown without words, and the listener hears so once at the opening (`ProtectionWording.notesFailed`).
In a TextMouth file it stops no new note, change or removal, and can be deleted; its note can't be edited.
A document with its own password keeps the earlier refusals, since its other password may open the note.
A plain book's label that begins with the marker is opened only if its record holds keys.
The identifiers bind the contents to a book and bookmark, without a history of earlier versions of the same note.

## What a protected book never writes
<!-- id: protected-books-no-copies; keys: content.md, contentIndex.json, anchors, skipped headings, Edit Text, sync backup, cache; src: TextMouth/Services/BookContentAnalysisService.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Models/Sync/SyncProjection.swift, TextMouth/Services/Protection/BookProtection.swift, TextMouth/Base/DiagnosticLog.swift, TextMouth/Services/ReadingStatsService.swift, TextMouth/Services/Sync/SyncEngine.swift, TextMouth/Models/Sync/SyncApplier.swift, TextMouth/ViewModels/LibraryViewModel+Sync.swift, TextMouth/ViewModels/LibraryViewModel+MetadataRefresh.swift -->

- The ordinary reading, search and formatted text caches and saved place snapshots are discarded.
  The protected row omits the content index, words around the reading position and skipped headings.
  A TextMouth file holds the previous record, including web details, private metadata and any original path.
  The current title, first author, package name, dates, counts and numeric places remain visible.
  The remaining authors stay in the sealed record.
- The launch re-reads, cache rebuilds, Redo Text Extraction, metadata refresh, anchor backfill and statistics pass skip the book silently.
  Before stamping a row, `applyMetadataReadings` checks the format and checksum against the original and skips protected books.
  The backstops are `generateReportedCacheContent`, `saveContentAnalysis`, `saveBookInfo(for:contentIndex:)`, and `updateContentIndex`.
  A reading that began before the password asks again before it writes, and takes back what it wrote (`MarkdownCacheService.refuseTextOfBookProtectedMeanwhile`).
- `StoreBackup` sends the TextMouth file, record, encrypted reading and exception marker when present.
  For native protection it excludes derived text, the traveling edit, picture descriptions and transcripts, preserving [the book's own file](library-sync-store.md#a-book-whose-own-file-has-such-a-name).
  If an older backup left that file out, the upgraded device can still send its protected copy after another one removed the password.
  A device with the plain file keeps it and saves the protected one as a [kept download](library-sync-store.md#a-local-edit-during-a-download).
- `SyncProjection.retirePrivateValues` replaces the position even when only its words changed.
  It clears a previously shared series, series number, narrator or list of coauthors at the same editing priority.
  When the checksum changed and the book is now protected, `SyncRowMerge` leaves the row alone until sync can start with the current file.
  `SyncApplier` takes a movement from an older peer without putting the old words, headings or publisher back in the wrapped row.
- A protected diagnostic scope logs an identifier and category, and the statistics service omits titles of protected books.
  Earlier exports, deleted copies, logs, provider versions and backups can outlive protection (see [what a password covers](../../user/book-passwords.md#what-a-password-covers)).
- Duplicate detection compares the files as stored, so the same book with and without a password has different checksums.

## Removing a password
<!-- id: protected-books-removal; keys: Remove the password, ProtectionRemoval, unprotecting; src: TextMouth/Services/Protection/ProtectionRemoval.swift, TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift, TextMouth/ViewModels/ReaderViewModel+Unlock.swift, TextMouth/Views/Protection/UnlockBookPanel.swift -->

- The panel's checkbox, the Mac's Book menu, and the iPhone's Book Settings over the reader all call `LibraryViewModel.removePassword(of:then:)`.
  The last two ask first (`removePasswordQuestion(of:isAsked:)`); the checkbox is an answer of its own.
- Both kinds use the [package exchange](#replacing-a-package), including the record with the opened notes.
  A book without a package is refused, since its file is the person's own.
  A TextMouth file gives back the original files and names, and keeps later notes, positions, edits and kept copies.
  Importing a separate exported file does not reconnect it to the earlier library's web source.
- PDFKit can report success on a full disk, so `ProtectionRemoval.isWhole(_:copyOf:)` opens the copy and counts its pages.
  Other native documents are checked against the digest of the unlocked bytes.
  The source stamp and SHA-256 digest guard against overwriting another copy that arrived since unlock.
- The library holds the plain form itself and marks the book `TextRereadWork.passwordRemoval`, so a window may close meanwhile, while Replace Existing, a sync, and quitting wait.
- Each open reader follows the replacement and releases its hold on the previous source.
- A ZIP-based book and a Word document are written from the plain bytes in memory, and so is a RAR or 7z comic: a .cbr or .cb7 becomes a plain ZIP under the same name; a PDF is written with empty passwords, which keeps its outline and labels.
- The row then takes the new file's checksum, its metadata reader's version is cleared (so the next refresh reads the real title and author), and the password kept for the old file is forgotten.
- With library sync the plain file travels as the book's next version, and the other device opens it without a password once it has it.
  `syncDidUpdateContent` looks at the file again there, so the row stops saying "Locked".
