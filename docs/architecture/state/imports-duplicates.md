# Imports: duplicates
<!-- id: imports-duplicates; keys: duplicate book, duplicate question, duplicate dialog, Keep Both, Replace Existing, ImportDecision; src: -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## Import questions
<!-- id: import-questions; keys: question sheet, modal dialog, duplicate dialog, delete original, transcribe offer, focus, queue of questions; src: TextMouth/Models/ImportDecision.swift, TextMouth/Models/ImportDecisionQueue.swift, TextMouth/ViewModels/TranscriptionOffers.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/ViewModels/DataDirectoryMoveProgress.swift, TextMouth/Views/Library/ImportDecisionPresenter.swift, TextMouth/Views/Library/ImportDecisionSheet.swift, TextMouth/Views/ContentView.swift, TextMouth/Models/RemovalWording.swift, TextMouth/Views/Transcription/TranscriptionPresentation.swift, TextMouth/Services/DuplicateReplacement.swift -->

Import questions.

- Owner: LibraryViewModel.importDecisions, an ImportDecisionQueue of the questions imports are waiting to ask (the cases of ImportDecision.Kind), asked one at a time in the order they arose.
  Each ImportDecision holds everything its answer acts on, captured when its import finished (a duplicate's new copy and the copy it matched, an original file, a ZIP archive's books and folder, or an audiobook's ID, title, and length).
  It holds the ImportRequest its import was made with too: the Library window it started in (ImportOrigin), whether to open the book afterwards, and the cancellation its batch shares.
- Who may write it: LibraryViewModel+Import and LibraryViewModel+Duplicates. ask(_:) queues a question behind those waiting, and a question an answer raises about the same file, such as whether to delete the original of a duplicate just kept, is asked next.
  An offer to transcribe (ImportDecision.Kind.transcriptionOffer, FR05) is queued after an import's own questions, for each audiobook it added, when TranscriptionOffers.offersTranscription(of:) allows it:
  - an audiobook in a package of its own,
  - Offer to transcribe after importing an audiobook on,
  - and a Mac that can transcribe.

  Its Transcribe sends LibraryViewModel.acceptedTranscriptionOffers to the Library window that asked (LibraryTranscriptionSupport), which opens the Transcribe Audio sheet, starting at once when it can.
  A second press can never answer the next question, since answerImportDecision(_:with:) acts only on the question being asked, named by its ID.
  An answer that fails, such as a folder name the library refuses, keeps the question open with the reason.
  While the data directory moves (dataDirectoryMove is set), it refuses every answer with DataDirectoryMoveWording.importAnswerRefusal, shown in the sheet and spoken, and the question stays until the move ends, since a window asking one when a move begins keeps that sheet instead of the move's.
  `cancelImports()` withdraws pending and later questions of the cancelled batch.
  A recording or a book made with New from Text keeps its own request and questions.
  For cancelled requests, `withdraw` discards the new duplicate, keeps the original file and drops any transcription offer.
  A ZIP archive's books stay where they are, and `tellOfJoiningTheReadingList(_:afterQuestion:)` reports those of them on the reading list.
- An import [for a command in Terminal](../terminal.md#importing-from-terminal) asks there, and never joins this queue.
- How others observe it: each Library window's ImportDecisionPresenter watches the queue, and exactly one window asks the question at its front (ImportDecisionQueue.askingWindow).
  It is the window its import started in while that is open, or else the first open Library window, the question waiting while none is open.
  That window shows ImportDecisionSheet, whose words, the screen's and VoiceOver's alike, come from ImportDecisionWording, with a title that gives the question's place when there is more than one, as in "Duplicate Book Found, 2 of 5".
  The choice that removes nothing comes first; Return and Escape press the marked choices, and Replace Existing and deleting an original file are never on a key.
  A duplicate's question says what Replace Existing keeps (ST04).
  ImportDecisionWording.duplicateMessage adds, after the choice, replacingKeepsSentence(existing:new:), which chooses by ReplacementKeeps and never promises what DuplicateReplacement.carriedBook drops:
  - replacingKeepsTextSentence or replacingKeepsAudioSentence for two copies of one kind;
  - `replacingWithNarrationSentence` or `replacingRecordingSentence` for a text and its narration in either order (`DuplicateBook.isNarratedPair`, FU83 and FU111), and
  - replacingAcrossKindsSentence for any other two copies of which one is an audiobook (BookFormat.isAudio) and the other is not, which says "played from its recording" and "read aloud from its text" rather than "not an audiobook", so that it is true of a DAISY book too.

  Then replacedCopySentence(movesToTrash:filesStay:) follows the Trash setting (RemovalPreferences.movesToTrash):
  - with the Trash on it says that the files go to the Trash but putting them back won't return that copy to the library, since the package's record names the book the new copy now is, which no launch adopts a second time (adoptOrphanedTMBPackages);
  - with it off it is RemovalMode.deletePermanently's files clause; and
  - whatever the setting, it says that the files stay when another book uses them (allFilesStay(removing:)), as removeReplacedPackage(of:) then leaves them.

  The hint (`ImportDecisionChoiceWording.replaceExisting(keeping:)`) promises to move places between a text and its narration in both directions.
  The words say what Replace Existing does (replacing a duplicate, below).

### Import questions on the Mac
<!-- id: import-questions-mac; keys: ImportDecisionPresenter, importPasswordSheet, passwordWindow, two Library windows, sheets take turns, New from Text, readerOpener; src: TextMouth/Views/Library/ImportDecisionPresenter.swift, TextMouth/Views/ContentView.swift, TextMouth/ViewModels/LibraryViewModel+ProtectedImport.swift, TextMouth/ViewModels/LibraryViewModel+CollectionQuestions.swift -->

- A question in another window waits without taking focus or being announced.
- The password sheet, which also asks an archive's questions, comes up in the Library window where the import started, or else in the one in front (`placePasswordSheet(chosenIn:)`).
  It stays there, with what is typed in it, until its last question is answered.
  Only a listener who starts another import in another window, and is still there, has it come along.
- A Library window's three sheets, New from Text, a password, and an import question, wait for each other, since SwiftUI would take down the one that is up to show another.
  The one that is up stays until it closes, and of those that wait New from Text goes first, then the password.
- A book opened from Finder opens through `LibraryViewModel.readerOpener` once it is in the library and its questions are answered.

### Import questions on the iPhone
<!-- id: import-questions-iphone; keys: alertAndQuestionsTakeTurns, isScreenCovered, isLibraryCovered; src: TextMouth/ViewModels/LibraryViewModel.swift, TextMouth/Views/Library/ImportDecisionPresenter.swift -->

- The iPhone serializes alerts and import questions (`alertAndQuestionsTakeTurns`) because iOS can drop one or both if presented together.
  `presentWaiting()` waits for activation and an uncovered screen (`ListenerPlace.isLibraryCovered`).
  When both are waiting, it offers a question first, with password and collection requests ahead of other decisions.

## Typed books and recordings
<!-- id: import-authored-books; keys: AUTHORED_PACKAGE_LEFT, listOnceSaved, commitOnceSaved; src: TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Models/TextDraft.swift, TextMouth/ViewModels/RecordingWindowModel.swift -->

For a recording or typed book, `listOnceSaved` requires a durable index before the caller can discard the take or draft.
On failure TextMouth tries to remove the new package and logs `AUTHORED_PACKAGE_LEFT` with the path and reason if cleanup fails.

## Unanswered duplicates
<!-- id: unanswered-duplicates; keys: duplicate dialog, pending question, hidden marker file, orphaned package, grace period, abandoned import, iCloud, Recently Deleted; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Services/FileImportService+Packages.swift, TextMouth/Services/FileImportService.swift, TextMouth/Models/ImportDecision.swift, TextMouth/Services/RecentlyDeleted.swift, TextMouth/Phone/RecentlyDeletedWording.swift, TextMouthProductionTests/ImportDecisionFlowTests.swift, TextMouthProductionTests/TMBPackageImportTests.swift, TextMouthProductionTests/PhoneLibraryEditTests.swift -->

Unanswered duplicates: a duplicate's question lives only in memory, and the new copy's package is published before it is asked.
`ImportProgress.endHoldingAnnouncement(_:chapterNaming:)` returns the finish and chapter naming, and `addBookCheckingDuplicate(_:originalURL:warning:request:finishedWords:)` keeps them in the pending duplicate's `finishedWords`.
`finishKeeping` adds them to `importWordsToTell`, after what the answer kept, and they are told in one announcement once no question is left.
Discarding the copy drops the words.

- Owner: DuplicateQuestionMarker (Services/DuplicateReplacement.swift), the empty hidden file .awaitingDuplicateAnswer at the top of the new copy's package, written before the question is queued.
  Keep Both takes it off before the copy joins the library, and Replace Existing after the copy's record is written and before the index names it, and puts it back when the replacement is not committed.
  Either keeps the question, saying why (DuplicateCopyWording.markerStays), when the marker cannot come off.
- Who may write it: no walk of the library adopts a marked package.
  The walk adoptOrphanedTMBPackages passes it over before reading its record and records it in an optional collector, UnansweredDuplicates.
  A package whose folder or marker is only in the cloud, where another Mac may still be asking, counts as a cloud skip instead.
  Only the launch repair gives the collector (LibraryViewModel.adoptOrphanedPackages).
  Then `setAsideUnanswered` moves only copies this library is no longer asking about and logs DUPLICATE_UNANSWERED.
  The marker must be an empty regular file more than a day old by its modification date (`unansweredQuestionGrace`), since another Mac may be asking.
  The Mac uses the Trash whatever the Trash setting says.
  The iPhone puts the copy in `RecentlyDeleted` without a deadline, since nobody chose to delete it.
  Recover clears the marker before returning the package to the library.
  A rebuild, the provisional library, and a repair run again while a question waits discard nothing.
  A package imported with the marker still on it, as a copy that Cancel or the discard sent to the Trash and Open Book or Finder opens again, has it removed beside the removal marker.
- One alert names up to three titles moved and gives the count for more.
  The Mac uses `DuplicateCopyWording.unansweredTrashedTitle` and the iPhone gives the Recover command in `RecentlyDeletedWording.unansweredCopies`.
  Keep Both and Replace Existing say why they cannot keep a copy through DuplicateCopyWording:
  - libraryUnreachable(bookTitle:) while the data directory is unavailable, checked first, and
  - copyGone(bookTitle:) when the package is gone, so the original is never deleted by then.

  A marker that stays is logged as DUPLICATE_KEEP_FAILED with the system's reason.
  `ImportDecisionFlowTests` covers the Trash and `PhoneLibraryEditTests` covers recovery on the phone.

## Replacing a duplicate
<!-- id: replacing-duplicate; keys: duplicate dialog, swap copies, same ID, reimport, duplicate book; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Models/ImportDecision.swift -->

Replacing a duplicate (ST04): what Replace Existing does with the two copies of a duplicate's question.
The new copy, which its import has already published in a package of its own, takes the place in the library of the copy the library holds, as that same book.

### What the new copy keeps
<!-- id: what-new-copy-keeps; keys: bookmarks, settings per book, metadata edits, chapters, audiobook, carry over, relocate; src: TextMouth/Parsers/TranscriptTextIndex.swift, TextMouthProductionTests/NarratedPlacesTests.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouth/Services/NarratedPlaces.swift, TextMouth/Models/Book.swift, TextMouth/Models/Book+OwnSettings.swift, TextMouth/Models/PlaceRelocator.swift, TextMouth/Models/PlaceClock.swift, TextMouth/Models/TrackPlaces.swift, TextMouth/Archives/ZipCentralDirectory.swift -->

Owner: the library's row of the replaced copy, which the new copy takes over under the same ID.
DuplicateReplacement (Services/DuplicateReplacement.swift) decides what the new copy keeps (carriedBook(replacing:with:places:location:)):
- the ID, so that what the app keeps by ID stays, such as the place on the reading list;
- the folder, the place in the folder's manual order, the date added, and when it was last opened and played;
- the old row's unknown keys, those a later TextMouth added ([Keys a later TextMouth adds](package-records.md)), though not the old package record's;
- the metadata the user edited by hand (Book.HandEdits, keepHandEditedMetadata(of:)); and,
- for two books of one kind (areSameKind: both audiobooks, or both read from their text, a DAISY book among them, since BookFormat.isAudio tells them apart), the book's own settings (Book.hasOwnSettings, takeOwnSettings(of:)) and its places (carriedPlaces).

A text book's places are moved from the old text to the new one by the words they were saved by where the two texts differ (PlaceRelocator.relocate(_:from:to:)).
They move so only from an old text that is the text they were saved in, the content.md TextMouth last wrote or took, whose digest the record keeps (holdsTextOfPlaces, as Edit Text moves places only then).
From a save no edit took, or when the old text cannot be read, they are found in the new text by their words alone (PlaceRelocator.relocate(_:within:)), and a place nothing finds stays as it was saved.
PLACES_RELOCATED is logged when any moved.
An audiobook's places count time in its recording (P08) and follow the new chapter list (movedAudioPlaces(_:from:to:)):
- the same list leaves them, though a skipped heading follows its track or group when only the headings changed (`TrackPlaces.updatingSkips`);
- a book of tracks, one track to a chapter with every old track among the new copy's, moves each place to its track at the same time into it, a skipped heading with it (TrackPlaces.moved);
- any other list moves each place through time on the recording (PlaceClock) to the new chapter that holds the time where its old chapter starts plus its offset's time, never held to that chapter's end, and its skipped headings wait, naming no heading, since another chapter list does not keep them.

An old track whose accented name was misread before B188 first gets its right name (`rightPaths(of:)`), so its places and its transcript follow it.

A recording and a text keep the ID, the place in the library and the hand-edited metadata.
They also keep the saved places if both came from the same file or the recording has its publisher's timed words (`NarratedPlaces.canFollow`).
For a recording in place of text, each place goes to the time where the recording reads its words, or near them (FU83).
In [a passage nobody recorded](../reading-a-book.md#passages-without-a-recording) it stays at its word.
For text in place of a recording, `movedToText` first checks the words saved before the book became a recording, when the time still matches (`AudioEditPlaces.Mark.text`, B272).
It then checks the place's own words and the sentence at the saved time, using the same sentence lookup as Where Am I and one `PlaceRelocator` for the book.
A time without a match goes to the same share of the text.
Bookmarks that coincide move apart to word starts that leave each character whole.
A bookmark at the end stays there, and an ambiguous heading waits without skipping a section.
If the recording loses its timed words after the question promised to keep places and nothing else proves a match, `finishReplacing` undoes the preparation (FU111).
The listener is told which could only be put near (`NarratedPlaces.PutNear`), and when the places can't be worked out (`NarratedPlaces.NotMoved`), nothing is replaced.
Everything else is the new copy's: its file and text, what reading them measured, its title and author where the user edited neither, and where it came from.
The new copy's package record keeps the import's own ID until the library commits the new row, so a stop before then never leaves two records naming one book.

### The steps of a replacement
<!-- id: steps-replacement; keys: rollback, undo replace, kept text copy, old package, hidden folder, half-deleted; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/ViewModels/LibraryViewModel+TextEncoding.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/ImportStaging.swift, TextMouth/Services/StorageGeneration.swift, TextMouth/Models/FeedBookUse.swift, TextMouth/Services/AudioEditing/AudioEditActivity.swift, TextMouth/Services/TranscriptTextLoader.swift, TextMouth/Services/ReadingTextCache.swift, TextMouth/Services/BookTextEditing.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Models/BookTextEditWording.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/ViewModels/ContentAnalysisSummaryBuffer.swift, TextMouth/ViewModels/TranscribedBooks.swift -->

Who may write it: LibraryViewModel.replaceExisting(with:of:), which answerImportDecision(_:with:) reaches for Replace Existing, on the main actor, in this order.
It finds the library's copy that matches now (duplicateMatch(for:)), which an earlier answer may have changed since the question arose, and adds the new copy as Keep Both does (keep(_:of:)) when none matches.
It refuses (replacementRefusal(of:), a DuplicateReplacement.Refusal)
- while another operation holds the library's storage work (StorageBoundary.shared.heldFor: .storageBusy, as a folder edit does while it moves packages off the main thread, when the replacement would carry nothing from a package moved meanwhile and write its record into the old package's new place);
- while the copy is being transcribed or exported, uses a deletion of a feed's download refuses too (.inUse, FeedBookUse.refusal(of:doing:retry:), whose clause names the action);
- while its audio is edited in the audio editor or saved from it (.audioBeingEdited, AudioEditActivity.isBeingEdited);
- while its text is being read again in another encoding (.readingAgain, which carries that re-read's own sentence, LibraryViewModel.readingAgainRefusal(of:));
- while it is open in a reader (.inUse again), asked last of what the library knows: the iPhone, where nothing on screen closes a played book, closes its reader once nothing else refuses, and the place is saved (`refusalOnceReaderCloses(of:)`, B192);
- and when the old package or a file carried over is only in the cloud (.filesInCloud), which a replacement never downloads.
  While sync is on, `OldPackage.pointerForReplacement` also refuses a pointer that cannot say which files are away, or lists anything away besides the book's own content (B125, FU76).
  The pointer is read again once the old files are copied.
  One that names another book is handed on, and the next sync makes it this book's (FU128).
  Replace Existing and Reload from Web supply the file or tracks Remove Download took away, but the new copy's first backup would drop a missing transcript, edit or original from every device.

Reading a book again in another encoding is in [Kept texts and re-reads](text-caches-rereads-edits.md).

It flushes the analyses of the old copy that wait in the buffer (analysisSummaries.flush()); one still on its way names the old package, which the new row's is not, so it never lands on the new row (applyAnalysisSummaries).
DuplicateReplacement.prepare(replacing:with:) then reads everything carried over before it writes anything, and writes it into the new copy's package, which it moves into the old copy's folder:
- the copies Edit Text kept (TextMouthPaths.isKeptTextCopy);
- the old text, kept beside the new text as content.md.edited- (BookTextEditSessions.keepCopy(of:bytes:)) when the two differ and it holds text TextMouth did not write (TextNotKept is thrown when no copy can be made), that is:
  - an edit on record (Book.editedText) or a content.md whose digest is not the one written (DuplicateReplacement.holdsUnwrittenText(_:of:hasher:), which a re-read in another encoding asks too), or
  - for an audiobook, a save its transcript's layer does not account for or the text of an edited transcript that stays behind;
- the transcript, with the one kept before its cleanup;
- the picture descriptions, first of all, so that the new text is written with them before the places are moved to it (`copyWithDescriptions`);
- the kept originals (B125, below);
- the places; and
- while sync is on, the sync's pointer (`.storeCopy.json`, `StoreFetch.carryPointer`), so the new copy is uploaded as the book's next version and an undo removes it with the rest.
  If the pointer changed while originals were being copied or cannot be written into the new package, the replacement stops.
  After a partial download, the first backup hashes all the new copy's own files, even tracks whose names, sizes and dates match the ones that were here.

The transcript is kept only when the new copy's audio is proven to be the audio transcribed (fitted(_:to:index:sourceMatches:access:)), and nothing is hashed, since this runs on the main thread:
- a book of one file whose content hash (Book.md5Hash) is the digest the transcript recorded for its file, whatever its name (the transcript's file is then renamed to the new copy's);
- the same source imported again (the two copies' content hashes equal, an archive's own or a folder's), with every file the transcript names at the same path, once a misread name is put right, and of the same size, since extracting an archive gives every file a new date; or
- each file the same by path, size, and date (TranscriptTextLoader.audioCheck with no hasher).

A file only in the cloud proves nothing, and a transcript of a later layout goes into the new package as it is.

### Originals the new copy takes over
<!-- id: replacement-originals; keys: B125, convertedOriginals, original-take.caf, audioEdits, Export, originalAdditions; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/Services/AudioEditing/AudioEditPackage.swift, TextMouth/Services/ImportAudioConverter.swift, TextMouth/Models/BookOrigin.swift -->

`OldPackage.originals(in:for:)` lists what is copied: `.convertedOriginals`, `audioEdits/originals` and `original-take.caf`.
- The old copy's `edits.json` never comes along, so no edit history names these files and `AudioOriginalSweep` leaves them.
- Where the new copy holds the same files by path and digest, nothing is copied; where it holds others, the old ones go into a subfolder named by a UUID, which Export walks.
- A package has one place for an original take, so a different take stops the replacement and the question offers Keep Both.
- A link, an unreadable folder or a file only in the cloud stops it before the old package is touched.

The originals are copied first, off the main thread, and each is noted in `originalAdditions` before its copy begins, so a copy that stops partway is undone with the rest.

### If a replacement fails
<!-- id: replacement-rollback; keys: digest, content index, concurrent save; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift -->

The rollback checks the replacement's own write digest separately for text, index and record.
After the final record write it must compare with that committed record's digest.
Otherwise restoring an earlier snapshot could undo a later edit.

### Committing a replacement
<!-- id: committing-replacement; keys: IndexNotSaved, commit order, Trash, hidden name, DUPLICATE_REPLACED, removeReplacedPackage, Edit Text session; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/ImportStaging.swift, TextMouth/Services/ReadingTextCache.swift, TextMouth/Models/BookTextEditWording.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/ViewModels/TranscribedBooks.swift -->

A failure while writing undoes what was written (Preparation.undo()), putting the package back as the import published it.
Then commitReplacement(of:by:) commits the new copy, each step on disk before the next:

- whatever waits to be written for the old copy goes into its own package (LibraryPersistenceService.writePendingBookInfoNow(bookID:)),
- then the new row's record under the kept ID (saveBookInfoThrowing()),
- then the library's index naming it (LibraryPersistenceService.saveAndWait(_:)).

A failure of the last throws IndexNotSaved, and the caller undoes the preparation and writes the new copy's record under the import's own ID again.
Only then does the library hold the new row, at the old row's place, and these follow:

- the old row's queued writes are forgotten (LibraryPersistenceService.forgetDeletedBook) with the reading text this Mac kept for it (ReadingTextCache);
- the old copy's Edit Text session ends saying so (endEditingSessions(of:): BookTextEditor.endBecauseBookWasReplaced(_:title:), BookTextEditWording.stoppedBookReplaced) and its Edit Manifest session ends quietly;
- the transcript is noted (TranscribedBooks); and
- DUPLICATE_REPLACED is logged.

Then removeReplacedPackage(of:) removes the old package, unless [another row names it](shared-packages.md#when-the-shared-file-changes), by DuplicateReplacement.removeReplacedPackage(of:movesToTrash:):

- to the Trash in one move under its own name, or,
- with the Trash off, renamed first to a staged package's hidden name in its own folder (ImportStaging.freshName()) and deleted with everything in it (ImportStaging.removeStagedPackage(at:), which gives back the write permission a read-only item took away).

The rename comes first since a deletion can stop partway and a half-deleted package under its own name would be a broken book.
What cannot be deleted stays hidden, and the next import into that folder removes it (ImportStaging.removeAbandoned(in:)).
The replacement stands whatever happens then: a package that cannot be removed stays in its folder, and the library's alert says so (DuplicateReplacement.oldCopyLeftMessage).
When the old text was kept, VoiceOver says where, after the answer's own words (`DuplicateReplacement.keptTextAnnouncement(title:)`, whose second sentence is `KeptCopyWording.kept`, which a re-read in another encoding says too).
The new row then finishes as a kept book does (finishKeeping(_:from:of:offeringTranscription:)): a book already on the reading list keeps its place there, and an audiobook is offered for transcription only when its transcript was not kept.
A refusal, or a failure before the commit ("Could not replace duplicate" and the reason, or TextNotKept's or IndexNotSaved's sentence), is an OperationOutcome.failure: the question stays open and the library's copy is as it was.

### Replacing off the main actor
<!-- id: replacing-off-main-actor; keys: background thread, async, beachball, progress indicator, iPhone, responsiveness; src: TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/Services/DuplicateReplacement.swift, TextMouth/Models/ImportDecision.swift, TextMouth/Models/ImportDecisionQueue.swift, TextMouth/Views/Library/ImportDecisionPresenter.swift, TextMouth/Views/Library/ImportDecisionSheet.swift, TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/Platform/iOS/Services/PhoneImportCopier.swift, TextMouth/Services/OffMainWork.swift, TextMouth/ViewModels/DataDirectoryMoveProgress.swift -->

Off the main actor: the sheets, Mac and iPhone, answer through LibraryViewModel.answerImportDecisionOffMain(_:with:prepare:) (ImportDecisionPresenter, PhoneImportCopier), which acts as answerImportDecision(_:with:) does for every answer but Replace Existing of a duplicate.
For that one, replaceExistingOffMain refuses and starts as replaceExisting does (refusalToKeep, startReplacing), then:

- marks the question as being answered (ImportDecisionQueue.beginAnswering, endAnswering; another answer meanwhile does nothing and says DuplicateCopyWording.answerUnderWay),
- marks the book as being read again (textRereads.begin(_:for: .replacement), so a quit, Edit Text, and the readers wait), and
- awaits DuplicateReplacement.prepare through OffMainWork inside the storage boundary (the replacementPreparer, which a test replaces).
It touches the new copy's package and the old copy's files, never the library's rows.
Back on the main actor it re-checks, in this order, and puts the new copy back as its import published it (putBack, Preparation.undo()) at the first that fails:

- the question is still the one asked (else nothing is answered);
- no data-directory move is under way (DataDirectoryMoveWording.importAnswerRefusal);
- the library's copy is still the row the work was made from (DuplicateCopyWording.changedWhileReplacing(bookTitle:)); and
- replacementRefusal(of:) is clear.
Then finishReplacing commits.
The sheet dims its choices and shows a SheetWorkIndicator with DuplicateCopyWording.replacing(bookTitle:), which VoiceOver hears once if the work lasts OperationFailureNotice.workDelay (1 second).
Both apps' sheets go through OperationFailureNotice.run(_:saying:); the iPhone's says it behind VoiceOver's own words (PhoneAnnouncer.say).

### Reading the new copy again
<!-- id: reading-new-copy-again; keys: charset, code page, braille code, reread, BOM; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/Parsers/TextEncodingGuesser.swift -->

What the new copy is read again in (DuplicateReplacement.readingToCarry(replacing:with:), a CopyReading, read by readCopyAgain):
- the Braille File Characters of the old copy for the same bytes (brailleFileCodeToReadAgain);
- its braille table for the same bytes (brailleTableToReadAgain(replacing:with:): both are braille books, the content hashes are equal, and the table that stands for the old copy, the row's, is not the new copy's, nil being the default table);
- both in one re-read when both apply (.brailleFileCodeAndTable); or,
- for a plain text, Markdown, or HTML book, the old copy's chosen encoding (textEncodingToReadAgain(replacing:with:)), when the old record isChosen, and either:
  - the files are the same bytes, or
  - bytesMayBeReadInChoice(_:of:) holds, that is:
    - the new bytes' import rests on a guess or the Windows-1252 fallback and not on a byte order mark, unmarked Unicode, valid UTF-8, or a declaration,
    - TextEncodingGuesser.guessSevenBit finds nothing in them, and
    - they read strictly in the choice.
- An HTML book or web archive is also read as the old copy's row records (htmlReadingToReadAgain(replacing:with:)), in the encoding's re-read when both apply.

Other bytes keep their import's reading and the replacement goes ahead.
A reading that fails refuses the replacement by name as Refusal.copyNotReadAgain, in the re-read's own words (a table this Mac no longer offers, a choice the same bytes can't be read in), and leaves the question open.

### How others observe a replacement
<!-- id: how-others-observe-replacement; keys: index rebuild, recovery, sheet error, reading list, cloud library, VoiceOver error; src: TextMouth/Services/DuplicateReplacement.swift, TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/ViewModels/ContentAnalysisSummaryBuffer.swift, TextMouth/Models/TrackPlaces.swift, TextMouth/Models/ImportDecision.swift, TextMouth/Views/Library/ImportDecisionSheet.swift, TextMouth/Views/Library/ImportDecisionPresenter.swift, TextMouth/Platform/iOS/Services/PhoneImportCopier.swift, TextMouth/Models/FeedBookUse.swift, TextMouth/Models/BookTextEditWording.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/Services/ImportStaging.swift, TextMouth/Services/FileImportService.swift, TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/Models/ReadingList.swift -->

How others observe it: the question's sheet shows a refusal or failure above its buttons (OperationFailureNotice, which VoiceOver reads as "Error: " and the sentence, and announces once).
ReadingList.replace(_:with:) is no longer called by the app, since the new row keeps the old row's ID and so its place on the list.
The old package's record names a listed book, so the launch's repair that adopts packages missing from the index (FileImportService.adoptOrphanedTMBPackages(library:libraryDirectory:access:skips:)) leaves it as it is, unadopted and unwritten, with one ORPHAN_ID_LISTED line.
It does so whether Finder put it back from the Trash, a stop left it beside its replacement, or a failed removal kept it.
So no two rows share an ID, no index recovery rewrites a record, and in a cloud library whose library.json arrives after its packages no new ID is written over the index's.
Of two such packages that no row listed before the walk, as an index rebuilt from the packages finds an old copy put back beside its replacement, the one whose record was written later becomes the book, whichever the folder lists first.
That one is the replacement, whose record Replace Existing wrote after the old copy's last one.
Folder-path fixes wait for the walk's end, so the other package is never written.

## Verifying files before skipping or deleting
<!-- id: verifying-files-before-skipping-deleting; keys: BookFileReading, lookForFile, lookAtFiles, CHECKSUM_CORRECTED, originalStamp, compareFiles, booksLeftOut, deviceMark; src: TextMouth/ViewModels/LibraryViewModel+Duplicates.swift, TextMouth/ViewModels/LibraryViewModel+Import.swift, TextMouth/Services/MaintenanceFileAccess.swift, TextMouth/Services/FileImportService.swift, TextMouth/Base/FolderContents.swift, TextMouth/ViewModels/DuplicateFinderModel.swift, TextMouth/Services/ImportStaging.swift, TextMouth/Services/ImportScratchSpace.swift, TextMouth/Models/ImportDecision.swift -->

- A row's checksum says which books may be the same, never that they are: `LibraryViewModel.lookForFile(withChecksum:)` reads the book's own files (`BookFileReading`) and answers `.held`, `.none` or `.unproven`.
  A row whose checksum is certainly another file's gets its own (`correctChecksum(of:to:)`, log tag `CHECKSUM_CORRECTED`).
- The first save that changes an audiobook's checksum keeps the import's in `Book.audioImportHash`, in its row and package record (FU126).
  Sync sends the pair as `audioChecksums`, a `bookValue` with the backup's stamp.
  An older reader would drop an extra field in the content entry and send the result back.
  `duplicateMatch(for:)` asks about the original even from a different folder, giving a copy with matching current bytes precedence.
  This extra checksum can never justify skipping a file or deleting an original.
- The sync leaves out a new book whose checksum a row here has; `lookAtFiles(withChecksums:)` then reads that row's files, once for each checksum in a launch, and a corrected row lets the book come with the next sync.
- A track save combines the archive's checksum with the names and checksums of the tracks that hold edits, in name order.
  The editor already read those tracks, so it need not read a whole book again or open an unrelated file such as a cover.
  When an earlier edit has no recorded checksum and its file can't be read, the row keeps its last checksum for the sync check.
  Sync can then offer the edited copy on the device with the original at the first backup (FU126).
  Saving after undoing all the edits restores the archive's checksum.
  For older saves the sync check still counts saved edits (`countsAudioEdits`) and keeps the archive's checksum for the import question.
  A device that already backed up the edited tracks under the archive's checksum can send a correction for that manifest alone, dated with the old backup.
- `ImportRequest.importing(_:)` stamps the original as its import begins: the numbers of its volume and file, its size, and its time (`OriginalFileStamp`, B265).
  `deleteOriginalFile(at:unchangedSince:and:using:)` deletes nothing whose stamp differs or can't be read, at a retry either.
  It looks at every volume of an archive before the first goes, and all stay when one has changed, is locked, or is missing (FU122).
  One that the system refuses only as it goes leaves those before it gone, and the retry removes the rest.
- `importSupportedFiles` asks it through `match:` before it skips a file; `ZipImportResult.skippedUnproven` keeps the archive.
  A verified copy goes along by its ID (`skippedBookIDs`), and must still be listed when the archive's books are inserted, or the archive stays (B312).
- `ZipImportResult.skippedUnproven` is also set for a `.tmb` package skipped by its ID or checksum, and for a DAISY or BARD book, whose checksum covers its main file and only the names and sizes of the others (B261).
- An archive stays, too, when a file beside a book in it wasn't taken in whole, such as a transcript with passages left out (`ImportedBook.leftOutCompanion`, `partialTranscriptNotice`, B268).
- `mayLetOriginalGo(_:)` says whether After Importing a Book deletes the original or asks, so that the listener is told of one that stays.
- An audiobook's folder is read through `FolderContents.allRegularFilePaths(in:)`, which throws where a folder inside can't be listed.
- Find Duplicate Books (`DuplicateFinderModel.compareFiles`) reads the files of the books whose rows match, and asks for their sizes and times again before anything is removed.
- `ImportStaging.freshName()` ends its UUID with the device's mark (`ImportScratchSpace.deviceMark`); `removeAbandoned(in:)` leaves another device's for a day.
- `FileImportService.booksLeftOut(besideDAISYBook:in:under:isItsOwn:)` is the one place that says what lies beside a DAISY book or an audiobook; an audio ZIP, a DAISY ZIP that is copied whole and a DAISY folder in a batch each say which files are the book's own.
  The importer takes the first navigation file an archive lists, not the one at its top level.
