# Shared helpers
<!-- id: shared-helpers; keys: utilities, reuse, duplication, shared code; src: -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).

These small types each own one rule that several parts of the app follow; use them rather than writing the rule again.

## LibraryWindowRouter
<!-- id: librarywindowrouter; keys: multiple windows, window routing, app-wide command, Library window, scene; src: TextMouth/Services/LibraryWindowRouter.swift -->

LibraryWindowRouter (Services/LibraryWindowRouter.swift): decides which window takes each app-wide action.

## WindowCommandRouting
<!-- id: windowcommandrouting; keys: NotificationCenter, shortcut notification, focused window, multi-window; src: TextMouth/Views/Library/LibraryView.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/ViewModels/ReaderViewModel+Commands.swift -->

`WindowCommandRouting` sends a shortcut to the window that received the key and a menu command to the key window.
Library windows ask through `LibraryView.takesCommand(_:)`.
The reader's `onWindowCommand` checks the window when the command arrives, since it can attach after the view subscribes.
Readers and audio editors count their own sheets as their window and accept commands while waiting to attach.
Book Info in a reader requires the reader window itself when a shortcut names its source, and a menu command requires the reader to be key once attached.

## LibraryBookUpdates
<!-- id: librarybookupdates; keys: observer, book changed, files moving, reader refresh, notification; src: TextMouth/ViewModels/LibraryBookUpdates.swift -->

LibraryBookUpdates (ViewModels/LibraryBookUpdates.swift): how open readers learn that the library changed their book or is moving its files.

## ReaderRequestStore
<!-- id: readerrequeststore; keys: pending request, claim once, expiry, search jump; src: TextMouth/Services/ReaderRequestStore.swift, TextMouth/Services/ReaderAutoplayRequests.swift, TextMouth/Services/ReadingListOpenRequests.swift -->

ReaderRequestStore (Services/ReaderRequestStore.swift): the one store of requests that wait for a book's reader: Continue to Next Book's (ReaderAutoplayRequests) and the reading list's (ReadingListOpenRequests).
Each is one for a book, claimed once, thrown away after 30 seconds unless the book's reader holds it while the book downloads, and dropped when the open it waits for is refused (ReaderOpenRefusal).

## LiveReadingPositions
<!-- id: livereadingpositions; keys: playback position, save position, cursor, library write; src: TextMouth/ViewModels/LiveReadingPositions.swift -->

LiveReadingPositions (ViewModels/LiveReadingPositions.swift): where readers are between checkpoints.
A live position goes there, never into the library, which takes a reader's position only at its checkpoints.

## ReaderSnapshot and SheetOverOneReader
<!-- id: readersnapshot-sheetoveronereader; keys: redraw, ObservableObject, SwiftUI, Equatable sheet, performance; src: TextMouth/Views/Reader/ReaderSnapshot.swift -->

ReaderSnapshot and SheetOverOneReader (Views/Reader/ReaderSnapshot.swift): what a view shows of its reader, republished only when it changes, and sheets that compare equal while they show the same reader.
A view over a playing reader observes a snapshot, never the whole reader.

## TextCacheFingerprint
<!-- id: textcachefingerprint; keys: cache validity, stale cache, file size, modification date, Codable; src: TextMouth/Parsers/TextCacheFingerprint.swift -->

TextCacheFingerprint (Parsers/TextCacheFingerprint.swift): what a text cache was written from, checked by size and date before any file is read.

## Chapter marker in content.md
<!-- id: chapter-marker-content-md; keys: chapter heading, heading line, cache writer, transcript text; src: TextMouth/Services/MarkdownCacheService.swift -->

MarkdownCacheService.chapterMarker(title:) (Services/MarkdownCacheService.swift): the line that starts a chapter in content.md, which EPUB extraction and a transcript's text both write.

## MarkdownLiteral
<!-- id: markdownliteral; keys: escaping, literal text, Markdown injection; src: TextMouth/Parsers/MarkdownLiteral.swift, TextMouth/Parsers/MarkdownEmphasis.swift, TextMouth/Parsers/PlainTextParser.swift, TextMouth/Parsers/HTMLToMarkdownConverter.swift, TextMouth/Export/MarkdownExportWriter.swift, TextMouth/Services/TranscriptTextBuilder.swift -->

MarkdownLiteral (Parsers/MarkdownLiteral.swift): the one place text is written as literal Markdown.
MarkdownLiteral.escaped(_:) puts a backslash before every ASCII punctuation character, the form every content.md writer uses so that TextMouth's reader reads exactly a book's characters.
The writers that use it are PlainTextParser, HTMLToMarkdownConverter, the DOCX and DAISY converters, and the braille reader through MarkdownEmphasis.
MarkdownLiteral.minimallyEscaped(_:smartPunctuation:) puts one only where a Markdown reader needs it, and guardingLineStart(_:) adds the one a line's start needs.
With smartPunctuation, which TextMouth's own reader needs, quotes and doubled hyphens or periods are escaped too.
The export's Markdown (MarkdownExportWriter) writes without it, and a transcript's content.md (TranscriptTextBuilder.markdown) with it.
MarkdownEmphasis.markdown(_:styles:literal:) takes the writer for each stretch between delimiters, MarkdownLiteral.escaped unless the caller gives its own.

## Soft hyphens left out of a book's words
<!-- id: soft-hyphens-left-out-book; keys: shy entity, line break, braille dots 3-6, speech hyphen, discretionary hyphen; src: TextMouth/Parsers/ParserUtilities.swift, TextMouthProductionTests/SoftHyphenEffectTests.swift -->

ParserUtilities.removingSoftHyphens(_:) (Parsers/ParserUtilities.swift): the one place a soft hyphen (U+00AD) is left out of a book's words.
The Kindle readers call it, for a KF8 book's markup and its contents' labels, and for a MOBI 6 book's markup, labels, and plain text (see [Imports: Kindle books](state/imports-kindle.md)).
The EPUB reader does not call it.
A publisher puts soft hyphens inside words to say where a line may break.

- The spellings it catches, in the text it is given, which is markup that SwiftSoup decodes afterwards:
  - the character itself, U+00AD;
  - `&shy;` in lower case, and `&shy` with no semicolon when no ASCII letter or digit follows it, which SwiftSoup decodes too;
  - `&#173;` and `&#xAD;`, with `x` in either case, with or without the semicolon, and with any number of leading zeros.
    The number's value is judged, capped while its digits are read, and not its length.
- The spellings it leaves alone, since the parser keeps them as text: `&SHY;` and `&Shy;` (HTML has no such entity), `&shy1` and `&shyx` (a letter or digit follows), and any other number.
- A text with no soft hyphen costs one scan and no copy.
- Measured, a soft hyphen left in a word:
  - hid the word from Search in Book: `hyphenation` did not find `hy\u{AD}phenation`, literal or as a regular expression (`SoftHyphenEffectTests`);
  - became a visible hyphen in braille, dots 3-6, with the rest of the word unchanged where no contraction spans the cut, in UEB grades 1 and 2 (`SoftHyphenEffectTests`); a cut inside a contraction was not measured;
  - was spoken as the hyphen it is taken for: the speech engine rendered exactly the frames a hyphen-minus gives, 2.2% and 5.8% more than the same words whole, in two sentences with compact Samantha (`Scripts/agents/probes/speech-soft-hyphen-probe.swift`, with its results at the end of the file).
    Nothing was played.
- Known gap: `&shy` directly followed by `=`, `-`, `_`, `#`, or `&` is removed by the helper, while SwiftSoup would keep it as text (`a&shy=b` becomes `a=b`).
  The check found 43 such strings in 60,000 random ones, and no real book writes this.
- Not decided: the EPUB reader keeps soft hyphens, and they do the same there.
  The EPUB samples hold none.

## SentenceMarks
<!-- id: sentence-marks; keys: end of a sentence, full stop, 。, closing quotation mark, isSentenceTerminal, isClosingMark, endsSentence, B96; src: TextMouth/Base/SentenceMarks.swift, TextMouthModuleTests/SentenceMarkTests.swift -->

`SentenceMarks.swift` (in `TextMouth/Base/`) is the one list of what ends a sentence, in any script: `isSentenceTerminal`, `isClosingMark`, `endsSentence`, and `endsSentence(before:)`, which also asks what follows, so that "3.5" and "example.org" run on.
Moving by sentence, the iPhone's Book content, podcast transcripts, caption books, and page pictures ask it.
Ask it too, rather than listing marks again.

## TranscriptText
<!-- id: transcripttext; keys: sentence index, time to place, transcript lookup; src: TextMouth/Parsers/TranscriptTextIndex.swift -->

TranscriptText (Parsers/TranscriptTextIndex.swift): a transcribed audiobook's text with its timing, sentence by sentence: the sentence heard at a time, the place in the text for a time and the time for a place, and so the reader's audio cursor converted both ways.
Search in Book, Where Am I?, and anything else that follows the narration in the text should use it rather than converting time again.

## TranscriptSentence.rewrite
<!-- id: transcriptsentence-rewrite; keys: edit transcript, word timings, clean up, retime; src: TextMouth/Parsers/Transcript.swift, TextMouth/Services/TranscriptEdit.swift, TextMouth/Services/TranscriptCleanup.swift -->

TranscriptSentence.rewrite(as:) (Parsers/Transcript.swift): a transcript's sentence given new text, keeping its time in the audio and dropping its words' timings, which no longer fit.
An edit in the user's editor (TranscriptEditing.apply) and a cleanup (TranscriptCleanup) both rewrite sentences through it.

## TranscriptAccuracy
<!-- id: transcriptaccuracy; keys: word error rate, WER, read-aloud match; src: TextMouthProductionTests/TranscriptAccuracy.swift, TextMouth/Services/TranscriptEditAlignment.swift -->

TranscriptAccuracy (TextMouthProductionTests/TranscriptAccuracy.swift, in the test target only): a transcript aligned word by word with the text that was read aloud:
- its words compared as the edit alignment compares them (TranscriptEditAlignment.key(of:)), with every apostrophe read as one;
- the differences sorted into the kinds of mistake a recognizer makes;
- its confidence weighed against them;
- and the corrections that would have been right in every place they apply.
It is in the app rather than the tests so that later work, such as learning rules from the user's own edits, can use it.

## RowNoteBadge
<!-- id: rownotebadge; keys: hidden image, row accessory, VoiceOver label, capsule; src: TextMouth/Views/Library/BookCloudNote.swift -->

RowNoteBadge (Views/Library/BookCloudNote.swift): the outlined badge a library row's notes are drawn in, its cloud notes and its transcription note, with a picture hidden from VoiceOver, which only repeats the words.

## PersistenceFailureCenter
<!-- id: persistencefailurecenter; keys: save failure, error alert, write error, disk full; src: TextMouth/Services/PersistenceFailureCenter.swift -->

PersistenceFailureCenter (Services/PersistenceFailureCenter.swift): where every failed save is reported and settled.

## ImportStaging
<!-- id: importstaging; keys: atomic publish, package build, temporary folder, half-written package; src: TextMouth/Services/ImportStaging.swift, TextMouth/Base/SavedFile.swift -->

ImportStaging (Services/ImportStaging.swift): builds a package out of sight, puts its files on the disk (`SavedFile.flushAllToDisk`), and publishes it with one rename.
So a power cut never leaves a package's name over files whose bytes were never written (B174).

## Managed package names in a row
<!-- id: managed-package-names-row; keys: package name, package directory, symbolic link, book folder; src: TextMouth/Services/FileImportService.swift, TextMouth/Models/Book.swift, TextMouth/ViewModels/LibraryViewModel+AudioEditing.swift, TextMouth/Services/Feeds/FeedItemPackage.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Models/Library.swift, TextMouth/ViewModels/LibraryListCache.swift, TextMouth/ViewModels/LibraryViewModel+Feeds.swift -->

FileImportService.namesManagedPackage(_:) (Services/FileImportService.swift): whether a row names a package the library manages, by the package's name and folder.
It is the one check that the deletion guard, the first launch's move of feed downloads, Move to Library…, and the return of a gone feed's downloads share.
Book.FileLocation.packageDirectory(inDataDirectory:) (Models/Book.swift): where a row's package is, the one package rule, which Book.packageDirectory(inDataDirectory:) and the audio editor's AudioBookPlace follow.
FileImportService.isManagedPackageName(_:) and isSymbolicLink(_:) are the check's parts, which a feed item's own check shares (FeedItemPackage.isPackageName(_:) and packageForRemoval(of:in:)).
TextMouthPaths.bookInfoFileName and contentMarkdownFileName name a package's record and text.
`Library.firstIndexByID` gives the list cache, feed lookups and book moves the first place each book ID holds in the library.
`Library.adoptFileLocations` keeps a feed's index even when Move to Library takes its only download.

## Audio edit history store and package
<!-- id: audio-edit-history-store-package; keys: audio editor, undo history, revision log, mutex; src: TextMouth/Services/AudioEditing/AudioEditHistoryStore.swift, TextMouth/Services/AudioEditing/AudioEditPackage.swift -->

AudioEditHistoryStore and AudioEditPackage (Services/AudioEditing/):
- the one way to change a book's audio edit history, under one lock for the whole process;
- and where a package keeps that history, its originals, and its takes, with the one check that a path a history records stays inside the package.

## Data directory migrator and location
<!-- id: data-directory-migrator-location; keys: move library, copy and rename, symlink, relocate, storage move; src: TextMouth/Services/DataDirectoryMigrator.swift -->

DataDirectoryMigrator and DataDirectoryLocation (Services/DataDirectoryMigrator.swift): copy a whole data directory out of sight and publish it with one rename, and take a location as the real folder its links lead to.
SaveTemporaryNames, in the same file, says which names are a save's temporary file, so the copy leaves them out ([Copying and publishing](state/data-directory.md)).

## StorageBoundary and StorageGeneration
<!-- id: storageboundary-storagegeneration; keys: write fence, move publication, stale writes; src: TextMouth/Services/StorageGeneration.swift -->

StorageBoundary and StorageGeneration (Services/StorageGeneration.swift): where the data directory is now, and the boundary that keeps the work writing into it from running across a move's publication.

## Storage destination assessment and wording
<!-- id: storage-destination-assessment-wording; keys: choose folder, iCloud, volume, free space, storage settings; src: TextMouth/Services/StorageDestinationAssessment.swift -->

StorageDestinationAssessment, StorageChoice, and StorageWording (Services/StorageDestinationAssessment.swift): what a folder chosen for the library can become, judged from metadata alone, and the words that offer it.

## Data directory move progress and wording
<!-- id: data-directory-move-progress-wording; keys: move sheet, VoiceOver progress, observable, percent done; src: TextMouth/ViewModels/DataDirectoryMoveProgress.swift -->

DataDirectoryMoveProgress and DataDirectoryMoveWording (ViewModels/DataDirectoryMoveProgress.swift): a move under way, with its Cancel, as every Library window's sheet, Storage settings, and VoiceOver present it.

## OffMainWork
<!-- id: offmainwork; keys: background queue, blocking IO, DispatchQueue, network drive, hang; src: TextMouth/Services/OffMainWork.swift -->

`OffMainWork` runs a blocking operation, such as copying a folder on a network drive, on a dispatch queue.
`run` and `runThrowing` use a global background queue unless the caller supplies one.
`detachedQueue()` gives each call its own serial queue at the caller's priority (`callerQoS`), which the session lease also uses when it removes its file.

## Archive extraction, budget, and reader
<!-- id: archive-extraction-budget-reader; keys: zip bomb, entry limit, size budget, entry name, code page 437, UTF-8 flag, B188; src: TextMouth/Parsers/ArchiveEntryReader.swift, TextMouth/Archives/ArchiveBudget.swift, TextMouth/Services/ArchiveExtraction.swift, TextMouth/Archives/ArchiveEntry.swift, TextMouth/Archives/ZipCentralDirectory.swift, TextMouth/Archives/ArchiveEntryLimits.swift, TextMouthModuleTests/ArchiveEntryNameTests.swift, TextMouth/Parsers/FileImportError.swift -->

`ArchiveExtractor` and `ArchiveBudget` bound ZIP extraction and check for cancellation.
`ArchiveEntryReader` reads one entry and `IndexedArchive` finds many.
Its `stream` copies a track a megabyte at a time and holds it to the size the archive records, which the budget and the free-disk check have admitted (B190).
So `ArchiveEntryLimits.audio` (256 MB) binds only a password-protected archive's track, held in memory while the archive is made plain.
In every reader that compares checksums, `ArchiveEntry.matches(_:)` holds the bytes read to the one the archive stores, and a stored 0 passes, which a writer that never filled it in leaves (B191).
An extraction that can't read a file whole, or whose listing ends before one, names it (`FileImportError.damagedFile(file:reason:)`).
A broken directory, a file past the archive's count, and damage in a protected collection name none (`FileImportError.unreadableArchive`).
ZIPFoundation 0.9.21 checks where links resolve, including through earlier links.

One rule reads an entry's name (`ZipCentralDirectory.name(from:isMarkedUTF8:extra:)`, B188), as the first of these that fits:
- UTF-8, when the entry's flag says so;
- the Info-ZIP Unicode path field, when it goes with the stored name;
- UTF-8, when the bytes are valid UTF-8, since the Mac's "zip" and "ditto" write it without the flag;
- DOS code page 437, which ZIPFoundation takes for every unmarked name.

So list an archive with `Archive.entries`, whose `ArchiveEntry` pairs ZIPFoundation's entry with its name, or look files up in an `IndexedArchive`, which tries the former name last.
The checksum of a BARD braille ZIP is still made from the former names (`formerPath`), so a library's books keep theirs.

## PackageGuard
<!-- id: packageguard; keys: FU44, PackageLimits, PackageGuardRefusal, zip bomb, entry count, declared size, ArchiveEntryOverflow, contentHash; status: incomplete; issues: FU48; src: TextMouth/Archives/ZipCentralDirectory.swift, TextMouth/Archives/PackageGuard.swift, TextMouth/Parsers/ArchiveEntryReader.swift, TextMouth/Parsers/EPUBParser.swift, TextMouth/Parsers/PublicationFolder.swift, TextMouth/Parsers/EBraillePackage.swift, TextMouth/Parsers/DAISYParser.swift, TextMouth/Parsers/KFXPackage.swift, TextMouth/Archives/ZipDecryptor.swift, TextMouth/Base/ClampedArithmetic.swift, TextMouth/Services/BookContentAnalysisService.swift, TextMouthProductionTests/PackageGuardTests.swift, TextMouthProductionTests/ZIP64SizeTests.swift -->

`PackageGuard` checks a ZIP book read in place (FU44).
- `PackageGuard.admit(_:limits:)` walks the directory without inflating entries.
  It throws `PackageGuardRefusal` past 20,000 entries or 2,000,000,000 declared bytes (`PackageLimits.standard`, whose 2 GB is taken from `ArchiveLimits.otherArchiveExpansion`, the limit of an archive of books without audio).
  Tests lower the limits with `PackageLimits.$current`.
- `EPUBParser.openArchive(at:)` checks EPUB and eBraille, and `PublicationFolder.contentHash(ofPackedFileAt:)` checks a packed folder.
- A file claiming 10 bytes could inflate to the reader's 64 MB limit.
  For EPUB texts and pictures, eBraille and the checksum, `ArchiveEntryReader.read(_:in:limit:holdingToDeclaredSize:)` throws `ArchiveEntryOverflow` past the declared size.
  DAISY's `ArchiveFileProvider` does the same with `holdingToDeclaredSizes`.
- Both `PackageGuardWording` refusals end "Get a fresh copy of the book, then import it again." in the interface language, with English in the debug log.
- For ZIP64 sizes past `Int64` (B61), DAISY's `byteCount(of:)` clamps at `Int64.max`.
  BARD and eBraille's `totalByteCount(of:)` sums with `clampedPlus`.
  ZIPFoundation 0.9.21 refuses a compressed size past that limit with `invalidEntrySize`.
  `ArchiveEntryReader` checks first and throws the same error for either size (`ArchiveEntry.recordsSizePastInt64`).
  `KFXPackage` skips the entry.
  `ZipDecryptor.admit` adds the offset, 30-byte header and compressed size with `clampedPlus` and refuses an end at or past 2^64.
- ZIPFoundation stops listing at the first unreadable entry.
  Since `Archive.remove` keeps only listed entries, `EPUBParser.writeMetadata` refuses a short listing first (see [EPUBPackageEditor](shared-helpers-parsers.md#epubpackageeditor)).
  `ArchiveListing.refuseShortListing` checks a suspect count against the directory, accepting a complete list even when the count is too high.
  `UnlockedSources.refuseIfLocked` rejects uncounted entries.
  KFX sets and iWork's inner `Index.zip` skip that scan and pass `lookingPastCount: true`.
  `ZipDecryptor.writePlainArchive` checks protected collections and `FileImportService` checks a single book before Import Locked.
- `ZipCentralDirectory` looks for the end record in the last 65,557 bytes, and then back to the file's start a megabyte at a time.
  `hasEndRecord(inFileAt:)`, which a rewrite of the file asks, looks only in the last 65,557.
  So a book with more bytes after its end record than a comment can hold is read, but a save of its Book Information is refused (B77).
  A rewrite keeps nothing after the record, and nothing tells whether those bytes are padding or, say, a second archive that was joined on and cut short.
  Fewer bytes than that may be a comment's, so the save goes ahead without them.
  A short listing throws `ArchiveBudgetError.tooManyEntries` when a 16-bit count wraps, `EncryptedArchiveError` when the first left-out entry is encrypted, `FileImportError.unreadableArchive` for a broken directory, or the reader's damage error.
  Pass `wholeArchive: false` where a damaged archive opens as far as it goes: an EPUB, and a library book's formatted text.
  Only `BookContentAnalysisService.load` sets `ArchiveListing.isEnforced` to false for a library book missing `content.md`.
  It also relaxes `ArchiveEntryReader.readDocumentPart`'s check of nonzero checksums in DAISY, DOCX and iWork.
- DAISY and BARD ZIPs lack the package guard, and unpacked folders meet it only after packing (FU48).

## FileNameLength
<!-- id: file-name-length; keys: APFS, HFS+, combining marks, UTF-16, package names; src: TextMouth/Services/FileNameLength.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Services/Web/WebFetcher.swift, TextMouthProductionTests/FileNameLengthTests.swift, TextMouthProductionTests/TMBNameTests.swift, TextMouthProductionTests/WebContentTypeTests.swift, TextMouth/Services/BookExportService.swift -->

`TextMouthPaths.tmbName` and `WebFetcher.fileName` use `FileNameLength` to keep the whole name within 255 UTF-8 bytes as written and 255 UTF-16 units as Foundation passes it to the file system.
`BookExportService.safeFileName(_:fallback:)` cuts an exported name to 180 of each (`maximumStemLength`), which leaves room for a track's number, a suffix and the extension (B83).
Foundation decomposes as HFS+ did, leaving U+2000–U+2FFF, U+F900–U+FAFF and U+2F800–U+2FAFF whole.
`fileNamePrefix(within:)` cuts at whole characters.
`droppingMarksAFileNameRefuses()` keeps at most 31 consecutive combining marks, counted after full decomposition as on APFS.

## ImportScratchSpace
<!-- id: importscratchspace; keys: temporary folder, staging, import temp, caches; src: TextMouth/Services/ImportScratchSpace.swift -->

ImportScratchSpace (Services/ImportScratchSpace.swift): where imports stage packages and extract archives, on this Mac or beside the library.

## SettingsPolicy
<!-- id: settingspolicy; keys: validated preferences, defaults, clamp, range, setting limits; src: TextMouth/Models/SettingsPolicy.swift -->

SettingsPolicy (Models/SettingsPolicy.swift): the table of every validated preference.

## StoredPreference and PreferenceObserver
<!-- id: storedpreference-preferenceobserver; keys: UserDefaults, preference key, KVO, settings change; src: TextMouth/Base/StoredPreference.swift -->

StoredPreference and PreferenceObserver (Base/StoredPreference.swift): one definition of each preference's key and stored form, and notice of its changes.

## Key names and accessible key display
<!-- id: key-names-accessible-key-display; keys: keyboard shortcut, key name, spoken shortcut; src: TextMouth/Models/KeyboardShortcut.swift -->

KeyBinding.keyNames and KeyBinding.accessibleDisplayString (Models/KeyboardShortcut.swift): the one table of named keys, with each key's words, what the screen shows, and config.json's name, and a shortcut in words, single or double.
The Shortcuts tab, its announcements, the audio editor's hints, and config.json all read them.
Say or write a key through them rather than naming it again.

## VoiceOverAnnouncer
<!-- id: voiceoverannouncer; keys: accessibility post, speech after sheet closes, VoiceOver speech, PhoneAnnouncementWait, whenDone; src: TextMouth/Services/VoiceOverAnnouncer.swift, TextMouth/Base/TextMouthRuntime.swift, TextMouth/Phone/PhoneLibraryRows.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Phone/PhoneBookInfoKind.swift, TextMouth/Platform/iOS/Views/Library/PhoneBookInfoSheet.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift -->

Test hosts record announcements (`TextMouthRuntime.hostsTestBundle`).
Only the iPhone app running VoiceOver registers a wait before posting (`whenDone(saying:_:)` returns true).
Otherwise it returns false without a callback.
`PhoneAnnouncementWait` matches the exact text and reports completion, counting timeouts as success.
Imports wait 5 seconds plus 0.15 per character, up to 60 seconds.
[Reader sheets](platforms-phone-reader.md#going-to-a-result-and-the-phones-words) set their own limit.
`announceAfterSheetCloses` and `AnnouncementAfterSheet` wait 0.6 seconds (`afterSheetDelay`) for VoiceOver to land.
`SheetConfirmations` drops a confirmation when its window or screen closes, even across a reopening or an iPhone retry.
The iPhone's New Folder confirms in the Library or Move sheet that asked.
Sort confirms only while the same Library screen still shows that order.
Book Information confirms a save while the Library or reader that opened it is still on screen.
Kept Copies on the Mac and Export Interface Text on the iPhone capture the visit before asking where to save.
Failures and removals still speak.
Subscriptions, items left by Move, Move to Library… and Delete Download all use the delay.
Unsubscribe, Delete Episode, Delete Feed and the downloads section's Cancel use `afterSheetCloses` too.
Cancel first returns focus to the list (REV13 items 1 and 3).

## VoiceOver actions and sliders on macOS 27
<!-- id: voiceover-actions-sliders; keys: voiceOverActions, VoiceOverAction, HintedSlider, custom actions, role description, macOS 27, AXIncrement; src: TextMouth/Views/VoiceOverActions.swift, TextMouth/Views/HintedSlider.swift -->

SwiftUI on macOS 27 changes what VoiceOver meets in two places, and each has a helper.
- `View.voiceOverActions(_:)` offers a view's custom actions from a list of `VoiceOverAction`s, in the order VoiceOver should list them.
  SwiftUI 27 hands VoiceOver a view's actions last first, however they are defined (`accessibilityAction(named:)` chained, or `accessibilityActions`), so a marker's Delete came first.
  The helper defines them in reverse on macOS 27 only; earlier macOS and the iPhone define them in order (`VoiceOverActionsTests`).
  Every Mac list uses it, including the Library row's, where Reload from Web follows the audio commands.
- `HintedSlider` is AppKit's slider on the Mac and SwiftUI's on the iPhone.
  SwiftUI 27's own slider speaks any hint (`accessibilityHint` or `help`) as its role description, so VoiceOver never said "slider".
  AppKit's keeps its role and says the hint as a hint.
  It moves one step for VoiceOver's increment, the arrow keys, and a set value; the audiobook speed slider and Export's Rate and Pitch use it.
- The paused reader's selectable text gives VoiceOver one plain text on macOS 27, where it came twice; VoiceOver cannot select within it there.

## Sheet focus marker
<!-- id: sheet-focus-marker; keys: focus state, accessibility focus, FocusState, defaultFocus; src: TextMouth/Views/Transcription/TranscriptionSheet.swift -->

focusing(_:first:_:) (Views/Transcription/TranscriptionSheet.swift): marks a sheet's control that takes keyboard focus while the sheet's focus is on it, and that VoiceOver moves to once when it becomes the sheet's first control.
The Transcribe Audio sheet and the Clean Up sheet both mark theirs with it.

## VoiceCatalog
<!-- id: voicecatalog; keys: AVSpeechSynthesisVoice, voice list, voice picker; src: TextMouth/Services/VoiceCatalog.swift -->

VoiceCatalog (Services/VoiceCatalog.swift): the installed voices, listed once off the main thread and again when the system's voices change.
Offer its list rather than asking the system for the voices.
To find one voice, ask `VoiceLookup` (the same file), never `AVSpeechSynthesisVoice(identifier:)` or `(language:)`, which wait on the calling thread for a speech service that may never answer.
`ThreadOfItsOwn.run(within:...)` runs such work on a thread of its own, which the caller waits for a limited time.

## SpeechMarkupGuard
<!-- id: speechmarkupguard; keys: SSML, angle brackets, UTF-16 offset; src: TextMouth/Services/SpeechMarkupGuard.swift -->

SpeechMarkupGuard (Services/SpeechMarkupGuard.swift): makes tag-shaped text, and the NUL character, harmless to the speech engine at the same UTF-16 length, so an offset into the guarded text is an offset into the original.
Every utterance made from a book's text, or quoting a book, as Where Am I? and Speak Info do, goes through it.
SpeechMarkupGuard.neutralizedStrictly(_:) silences every bracket, tag-shaped or not, and neutralized(_:strictlyWithin:) does so within a range of a text, for the rest of a chunk the engine refused; neither touches the ampersand.

## TextMouthRuntime
<!-- id: textmouthruntime; keys: test isolation, data directory, XCTest, user data; src: TextMouth/Base/TextMouthRuntime.swift -->

TextMouthRuntime (Base/TextMouthRuntime.swift): the one switch that keeps hosted tests away from the user's data, and the sandbox it gives each test process instead, deleted when the process is done with it.

## ViewBodyCounter
<!-- id: viewbodycounter; keys: redraw count, body evaluation, SwiftUI, view invalidation, performance tests; src: TextMouth/Views/ViewBodyCounter.swift -->

`ViewBodyCounter` counts how often each view's body runs in Debug builds and [the Mac release candidate](../developer/building-release.md#the-release-candidate-on-github).

## DatalessFiles
<!-- id: datalessfiles; keys: iCloud, file provider, evicted file, cloud-only; src: TextMouth/Base/DatalessFiles.swift -->

DatalessFiles (Base/DatalessFiles.swift): whether a file's content is only in the cloud, and running work that must never download with dataless files left there.

## LibraryIndexQuarantine
<!-- id: libraryindexquarantine; keys: corrupt file, copy aside, backup, library.json, recovery, undecodable; src: TextMouth/Services/LibraryIndexQuarantine.swift, TextMouth/Services/SavedFile+App.swift -->

LibraryIndexQuarantine (Services/LibraryIndexQuarantine.swift): keeps a file beside itself, never changing the original, under a name marker of the caller's own: .unreadable- for the stores and transcript.json and .edited- for Edit Text's copies of content.md.
It uses an earlier copy of the same bytes again.
SavedFile.preserveUnusable reaches it with dataless files left in the cloud.

## SavedFile
<!-- id: savedfile; keys: atomic write, unchanged bytes, skip write, cloud sync, read-only file, permissions; src: TextMouth/Services/SavedFile+App.swift, TextMouth/Base/SavedFile.swift -->

SavedFile (Services/SavedFile+App.swift): reads a small file that TextMouth reads whole and replaces whole, one another Mac writes too or one of this Mac's own, with dataless files left in the cloud.
It tells a missing file, one only in the cloud, and one that can't be read apart, and preserves one that can't be used before anything replaces it.
SavedFile.write(_:to:) (Base/SavedFile.swift) takes the place of Data's .atomic write for TextMouth's own files: the owner can read the new file even where they couldn't read the old one (B333).
Only an export to a place the listener chose uses .atomic itself.
SavedFile.renameReplacing(_:_:) (Base/SavedFile.swift) is the one rename(2) helper, which puts a file in place of another in one step: the log writer's rotation, the reading-text cache, and a filtered audio render's result use it.
SavedFile.moveReplacing(_:_:) puts one of TextMouth's own files in place of another, read-only or not, and keeps the old one's creation date and tags (B340); never for a place that the listener chose, where a file they protected stays as it is.
SavedFile.flushToDisk(_:) and flushAllToDisk(at:) put a file, or every file of a package, on the disk before it takes the place of the library's only copy (B174).
SavedFile.OnDiskMemory is the one memory of what this process last read or wrote of some files in one data directory (holds(_:for:at:), remember(_:for:), write(_:for:using:), forget(_:), startOver(unlessIn:)), so a save writes a file only when its freshly encoded bytes differ.
The file library.json and each feed's index use it (see [The library index](state/library-index.md)).
A write goes through write(_:for:using:), which runs it and remembers the bytes only when it succeeds.
When it throws, it forgets what was remembered of the file, since a rename on a network volume can land and still report failure, so the file's state is unknown.
A later save, an undo to the older bytes included, then writes instead of being skipped as unchanged.
OnDiskMemory.remember(_:for:) is for bytes just read, or known to be what the file holds.
The caller must encode the same content to the same bytes, with sorted keys and a fixed row order, and confine the value to the queue it reads and writes on, since it does no locking of its own.

## MachineLocalPaths
<!-- id: machinelocalpaths; keys: not synced, iCloud, local folder, working copy; src: TextMouth/Base/MachineLocalPaths.swift, TextMouth/Services/AudioEditing/AudioEditComposition.swift, TextMouth/Services/AudioEditing/AudioEditCaches.swift, TextMouth/Services/Feeds/FeedStore.swift, TextMouth/Services/RecordingTake.swift, TextMouth/Services/FormattedText/FormattedBookSource.swift -->

MachineLocalPaths (Base/MachineLocalPaths.swift): this Mac's own folders, which never sync:
- its Logs folder;
- the working copies;
- import staging;
- archive extraction;
- unsaved books from New from Text (`MachineLocalPaths.textDrafts` in `Models/TextDraft.swift`);
- the takes being recorded (MachineLocalPaths.recordings, in Services/RecordingTake.swift);
- the feeds' downloads waiting to be imported (MachineLocalPaths.feedDownloads, in Services/Feeds/FeedStore.swift);
- the Reread Journals (MachineLocalPaths.rereadJournals): a book's files kept until a re-read's record is written;
- the notes of a running conversion (`MachineLocalPaths.conversionJournals`);
- the notes of books being read (`MachineLocalPaths.readingNotes`);
- the new readings of scans that wait for the listener's choice (`MachineLocalPaths.heldTextReadings`);
- and, in its Caches folder:
  - the kept reading text;
  - the feeds' fetch details and resume data;
  - the braille tables unpacked from the pack at first use (MachineLocalPaths.brailleTables, a folder for each liblouis version);
  - audio editing's scratch folders (AudioEditScratch, in Services/AudioEditing/AudioEditComposition.swift);
  - each EPUB's chapter-to-document map for the formatted text (FormattedDocumentMapCache, in Services/FormattedText/FormattedBookSource.swift, under MachineLocalPaths.formattedDocumentMaps);
  - and the audio editor's clips (AudioEditCaches.clipsRoot, in Services/AudioEditing/AudioEditCaches.swift).

## NetworkReachability
<!-- id: networkreachability; keys: offline, expensive network, data limits, constrained; src: TextMouth/Feeds/NetworkReachability.swift -->

NetworkReachability (Feeds/NetworkReachability.swift): whether this Mac is online, from one NWPathMonitor, or a test's answer.

## MaintenanceFileAccess
<!-- id: maintenancefileaccess; keys: launch maintenance, cloud file check, no download, startup scan, dataless; src: TextMouth/Services/MaintenanceFileAccess.swift -->

MaintenanceFileAccess (Services/MaintenanceFileAccess.swift): how maintenance asks whether a book's files are in the cloud, and reads them without downloading.

## DiagnosticLog
<!-- id: diagnosticlog; keys: logging, privacy, no titles, log level, redaction; src: TextMouth/Base/DiagnosticLog.swift -->

DiagnosticLog (Base/DiagnosticLog.swift): what a log line may say, and which lines are written.
DiagnosticLog.milliseconds(sinceUptime:) is the whole milliseconds since a moment in seconds of system uptime (`ProcessInfo.systemUptime`), for a line that says how long something waited or took: the speech engine's starts and the remote commands (B48).
It is `package`, since app files call it.
SpeechService and the iPhone's PhoneAudioSession keep a helper of their own, each on another clock (nanoseconds of uptime, a `Date`).

## LogWriter and the log destination
<!-- id: logwriter-log-destination; keys: rotation, Logs folder, log location, logging setting; src: TextMouth/Services/LogWriter.swift, TextMouth/Services/TextMouthPaths.swift -->

LogWriter and TextMouthPaths.logDestination (Services/LogWriter.swift, Services/TextMouthPaths.swift): the one writer of log files, and the one place that decides each line's folder.

## BookTextSearch
<!-- id: booktextsearch; keys: regular expression, canonical equivalence, find; src: TextMouth/Search/BookTextSearch.swift, TextMouth/Base/BuildIdentity.swift, TextMouth/Services/ReadingTextCache.swift, TextMouth/Search/LibrarySearchText.swift -->

BookTextSearch (Search/BookTextSearch.swift): the one matcher of Search in Book and Search Library (BookTextSearch.Matcher), the one context function (contextSnippet, 30 characters each side), and TextSearchOptions (matchCase, isRegularExpression).
The matcher is NSString's range(of:options:range:) with .caseInsensitive, or none for Match Case, never .literal, so canonically equivalent spellings match; or an NSRegularExpression, case-insensitive unless case must match.
Matcher.regexMatch(at:in:) is one attempt anchored at a place ([.anchored, .withTransparentBounds, .withoutAnchoringBounds]), which the reader uses to check where a library search's match is.
BuildIdentity.cacheProducer (Base/BuildIdentity.swift) is the description of the build, version, build number, commit, and date, that ReadingTextCache and LibrarySearchTextStore both key on.

## Safe file and folder deletion
<!-- id: safe-file-folder-deletion; keys: FolderContents.removeIfEmpty, rmdir, isGone, removeWithFiles, shared package, ejected disk, B253; src: TextMouth/Base/FolderContents.swift, TextMouth/Services/MaintenanceFileAccess.swift, TextMouth/ViewModels/RecentlyDeletedBooks.swift -->

- `FolderContents.removeIfEmpty(_:)` is the one way to remove a folder that should be empty: rmdir(2), which refuses any other.
  Never list a folder and then remove it with `FileManager.removeItem`: a listing that fails looks like an empty one, and a file may arrive in between (B253).
- What can't be read is not missing: before deleting what goes with a missing file, ask `MaintenanceFileAccess.live.isGone(_:)`.
  Nothing inside the data directory is gone while that folder itself isn't there, as on a disk that was ejected.
- Two rows can name one package, so a book's files go only through `LibraryViewModel.removeWithFiles` ([Books that share a package](state/shared-packages.md)).

XMLEscaping, MarkdownNesting, and AsyncBridge are in [Shared helpers: values and wording](shared-helpers-values.md#xmlescaping).
