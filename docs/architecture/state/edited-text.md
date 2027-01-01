# Edited text and Kept Copies
<!-- id: edited-text-page; keys: Edit Text, content.md, Kept Copies, Put Back, iPhone editor; src: TextMouth/Services/BookTextEditing.swift, TextMouth/Phone/PhoneBookTextEditing.swift, TextMouth/Phone/KeptCopiesModel.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
How TextMouth takes the text that a listener edits, and keeps what an edit or a new reading replaces.
Reading a book again is in [Kept texts and re-reads](text-caches-rereads-edits.md).

## Edited text
<!-- id: edited-text; keys: external editor, hand edit, kept copy, text editor, word processor, backup copy, Edit With; src: TextMouth/Services/BookTextEditing.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift, TextMouth/Models/BookTextEditWording.swift, TextMouth/Services/TranscriptEdit.swift, TextMouth/Services/TranscriptEditAlignment.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/LibraryIndexQuarantine.swift, TextMouth/Services/SavedFile+App.swift, TextMouth/Services/TextMouthPaths.swift, TextMouth/Services/FileImportService+Packages.swift, TextMouth/ViewModels/LibraryViewModel+TextEdits.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/ViewModels/LibraryBookUpdates.swift, TextMouth/ViewModels/ReaderViewModel.swift, TextMouth/ViewModels/ReaderViewModel+EditedText.swift, TextMouth/ViewModels/ReaderViewModel+LibraryUpdates.swift, TextMouth/Views/Reader/ReaderBookCommands.swift, TextMouth/App/MenuCommands.swift, TextMouth/Models/Book.swift, TextMouth/Services/TranscriptTextLoader.swift, TextMouth/Services/TranscriptStore.swift, TextMouth/Services/TranscriptTextBuilder.swift, TextMouth/Models/PlaceRelocator.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Models/BookInfo.swift, TextMouth/Services/FileImportService.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/Services/FileEventWatcher.swift, TextMouth/Platform/macOS/Services/PackageFileEditing.swift -->

Edited text (FR05): a text book's content.md, or a transcribed audiobook's, an episode's in its feed included, since a transcript is the listener's own work and stays in the episode's package when its download goes, never a feed article's (BookTextEditor.canEditText(of:isTranscribed:), FR11).
The Mac opens the package's `content.md` in the listener's editor.
The iPhone shows the same file in TextMouth's editor.
- Owner: BookTextEditSessions.shared, one session for each book being edited.
  Its baseline is BookTextBaseline: the fingerprints of the source, a text book's own file or a transcribed audiobook's transcript.json, as BookTextEditSessions.sourceURL(of:) names it, and of content.md, taken when the edit began, or when TextMouth last took or rebuilt the text.
  Edit Text and Edit Manifest skip reading only a regular APFS file whose size and precise fractional date match (`FileFingerprint.rulesOutEdit(with:at:)`).
  For whole seconds, clamped or uncertain dates and RTFD folders they compare digests, including the source when checking an edit to content.md.
  A session also holds the edit the last check refused, and a copy a rebuild under way kept.
  For a text book, the check releases the decoded Markdown after parsing and the old copy's bytes before comparing words.
  It keeps the submitted bytes for a refusal or for the next edit's copy.
  BookTextEditor.shared, on the main actor, starts sessions, for a text book or an audiobook whose package holds a transcript (looked for off the main thread), and for no book that is being read again in another encoding (LibraryViewModel.readingAgainRefusal(of:), asked again after its dialogs).
  It watches each content.md with the app's shared FileEventWatcher (see [The config.json mirror](preferences.md#the-configjson-mirror)), which checks 0.75 seconds after the last change, follows a file an editor's save replaces, and listens to no file only in the cloud, and says what happened.
  A session ends when its book leaves the library (a check that finds no row, as for a feed episode whose download was deleted, announces BookTextEditWording.stoppedBookGone once: endBecauseBookIsGone).
  It also ends when Replace Existing puts a new copy in its place (ST04, in [Imports](imports-duplicates.md)).
  The book keeps its ID, so no check finds it gone, but the text being edited went with the old copy: BookTextEditor.endBecauseBookWasReplaced(_:title:) announces BookTextEditWording.stoppedBookReplaced once.
  On the Mac, `PackageFileEditing` observes activation until both the last watch and the last waiting announcement are gone.
  It also ends when its transcript is replaced or deleted (BookTextEditor.pauseEditing(of:), which lets a check running finish, takes an edit saved but not yet checked through BookTextEditSessions.settlePendingEdit(of:), and ends the session).
  A change that fails calls resumeEditing(of:), which begins the session again from a fresh baseline.
  It also ends when the listener has its file read again in another encoding (LibraryViewModel.readTextAgain pauses the session the same way; see Reading a book again in another encoding, above).
  So a re-read that is refused begins it again and one that goes ahead leaves it ended, with BookTextEditWording.stoppedBookReadAgain in the announcement.
  It also ends when TextMouth quits.
  The record of an edit taken, for a text book, is Book.editedText (B12-OCT): an EditedText, the digest of the content.md the edit left and when it was taken.
  It also says whether [a sync brought it](library-sync.md#a-books-data-and-its-shared-values) (`isFromAnotherDevice`), and names the edits it was written over (`writtenOver`, the last 50).
  The check that takes the edit sets it (LibraryPersistenceService.saveContentAnalysis(…editedText:)).
  The package record keeps it (BookInfo.state.editedText), so a library rebuilt from its records still keeps the user's text.
  It is an analysis-owned field, which Book.applyContentAnalysis drops once an analysis records a content.md digest other than the edit's, as when Redo Text Extraction wrote the source's text or another edit was taken.

### Backslashes in Edit Text
<!-- id: edited-text-backslashes; keys: punctuation, escapes, V06, RereadJournal, TEXT_EDIT_KEPT; src: TextMouth/ViewModels/LibraryViewModel+TextEdits.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Parsers/MarkdownLiteral.swift, TextMouth/Parsers/ContentMarkdown.swift, TextMouth/Parsers/MarkupScanner.swift, TextMouth/Parsers/PictureMarkdown.swift, TextMouth/Services/TranscriptEdit.swift, TextMouth/Services/RereadJournal.swift, TextMouth/Services/LibraryPersistenceService.swift, TextMouth/Services/HeldTextReading.swift, TextMouth/Services/ReadingTextCache.swift, TextMouth/Services/Sync/EditedTextTravel.swift, TextMouth/Services/Sync/StoreBackup.swift, TextMouth/Services/Sync/StoreUpdate.swift -->

Before reading the baseline on either platform, `LibraryViewModel.textEditBaseline` asks `MarkdownCacheService.shortenForEditing` to remove needless escapes in the book's own `content.md`.
The write and the baseline read run together on the edit sessions' queue, so another opening cannot take a spelling the first is about to put back.
Only an unedited text book with no session qualifies, and the file's bytes must match the package record's digest.
A scan awaiting a choice keeps its digest until the listener answers.
`MarkdownLiteral.forEditing` compares the two readings chapter by chapter, including the structure and the exact bytes of the reading text.
A difference leaves the file alone and names the reason in `TEXT_EDIT_KEPT`.

- `BatchWrite` journals the old text and index before `TranscriptStore.installText` exchanges the files and checks the displaced bytes.
  On a failed commit the rollback checks the digest too, since another save may have kept the size and date.
  After a stop, `RereadJournal` restores the earlier files before launch looks for edits, unless the record already matches or a later save stands.
- `LibraryPersistenceService.saveCacheSpelling` changes only the cache fingerprint in the existing analysis and index.
  A rebuild would fingerprint the source anew and could hide a change to it.
  The row takes the summary alone, so an open reader keeps its text and place.
  The next load cannot reuse the earlier `ReadingTextCache` entry.
- No edit or dropped edit travels by sync.
  A first backup may include the shorter text, but this change alone needs no new manifest and `StoreUpdatePlan` leaves each device's text in place.

### Who may write edited text
<!-- id: edited-text-writers; keys: edit check, settlePendingEdit, TEXT_EDIT_KEPT, keepCopy, held edit; src: TextMouth/Services/BookTextEditing.swift, TextMouth/Services/MarkdownCacheService.swift, TextMouth/Services/TranscriptEdit.swift, TextMouth/ViewModels/LibraryViewModel+TextEdits.swift -->

- Who may write it: the user's editor.
  Checks run on the sessions' serial queue, as storage work (StorageBoundary.perform(.contentAnalysis)): when content.md settles, when TextMouth becomes active, and before a reader reads the book.
  A check takes an edit when content.md changed and the source did not: it parses it, saves the new index with new fingerprints at the current cache format (LibraryPersistenceService.saveContentAnalysis), and drops the book's kept reading text.
  A transcribed audiobook's edit is taken into its transcript instead (TranscriptStore.takeEdit): TranscriptEditing.apply lays the parsed chapters over the transcript's sentences (TranscriptEditAlignment).
  Each sentence, and each [passage nobody recorded](imports-daisy.md#paragraphs-that-no-clip-reads), takes the words that stand for it and keeps its time, a changed one drops its words' timings (TranscriptSentence.rewrite(as:)), and one whose every word went is removed.
  The file transcript.json is written with editedAt, and the audio index's layer is saved with that transcript.json as its source and the user's content.md, with only its time lines refreshed, as its cache, so no load writes the text again over the edit.
  A transcript.json that changed meanwhile refuses the edit (`.transcriptChanged`), a save that lands during the exchange is kept (`installText`), and a layer the index or the record refuses undoes only the edit's own writes.
  Before any sentence is aligned, TranscriptEditing.checkOutsideSentences refuses what the transcript has nowhere to keep.
  That is a chapter heading that is not the one the text builder writes from the audio's chapter title (TranscriptTextBuilder.headingTitle(of:number:)), renamed, removed, or added (TranscriptEditError.headingChanged).
  It is also words besides the heading in a chapter without sentences (wordsWithoutSentences).
  An edit it can't take (a BookTextEditRefusal; failed covers an audiobook whose audio changed since it was transcribed) is first kept beside content.md as content.md.edited- and the time.
  The copy is made by keepCopy(of:bytes:), through SavedFile.preserveUnusable and LibraryIndexQuarantine under TextMouthPaths.keptTextCopyMarker.
  An earlier copy of the same bytes is used again.
  A chapter that nests quotes, lists, or emphasis past the reader's limit is one such refusal, since the exports cannot walk it.
  The check parses through MarkdownCacheService.parseMultiChapterMarkdownNamingRefusal, which throws a RefusedChapter in place of keeping the chapter raw as a read does, and BookTextEditing refuses with .nestedTooDeeply(chapter:limit:).
  BookTextEditWording names the chapter by its number: "Text not updated: chapter 3 of the edited text of TITLE nests quotes, lists, or emphasis more than 128 levels deep, which TextMouth can't read safely."
  Its second sentence says to flatten it in the editor and save again, or undo the change, and that until then the book keeps the text it had.
  A text with no chapter markers says "the edited text of TITLE", and the held book's reason says "its chapter 3 nests", or "it nests".
  - While an edit not taken stands beside an unchanged source, nothing replaces content.md.
    ReaderViewModel.readContent asks settlePendingEdit(of:), which answers readTaken, readAsUsual, or hold.
    The answer hold throws BookTextEditPending for a text book, which the reader shows in place of the book (loadHeldByTextEdit) until an edit is taken, and leaves out only an audiobook's transcript text, its audio loading and playing as ever.
    For an audiobook the reader keeps the reason (ReaderViewModel.transcriptWithheld, TranscriptTextWithheld.editHeld(_:keptCopy:)), which Search in Book says (see [The reader](reader-navigation.md); BookTextEditWording.heldReason(_:forAudiobook:)).
  - MarkdownCacheService.writeCache, the one path every rebuild of a text book's content.md takes, calls permitTextRebuild(of:writing:) before it replaces the file.
    That keeps any other text it would replace (TEXT_EDIT_KEPT) and refuses over an edit not taken (TEXT_EDIT_HELD), so the cache batch and Redo Text Extraction skip that book.
    Redo counts the books it left so and those it couldn't read (`BookTally`), and Storage settings say how many (`textReextractionOutcome(skippedInCloud:heldByEdits:unread:)`, shortening spoken titles over 60 characters).
    BookTextEditSessions.textRebuilt(_:writing:fingerprint:) then makes the written text the session's baseline.
    TranscriptTextLoader.writeText calls it too, for the text of a transcript it writes again (its sessions argument: the app's for the loader's rebuild, none for an install, which pauses the session first), so TextMouth's own rewrite is never taken for the listener's edit.
    For a book no session watches, it keeps the text content.md holds beside it before the rebuild (keepTextSavedWithoutSession(of:replacedBy:), TEXT_EDIT_KEPT), including when the source file was gone or refused.
    It does so when that isn't what the book's record says TextMouth last wrote or took there, and also when it is an edit taken (Book.editedText, B12-OCT), which only Redo Text Extraction replaces.
    It refuses the rebuild when no copy can be made.
  - A finished edit is kept by automatic re-reads (B12-OCT): BookTextEditSessions.holdsTakenEdit(_:access:) is true when the book records an edit taken (Book.editedText) and content.md still has exactly that edit's digest.
    It reads nothing of a book that records no edit, and counts a content.md only in the cloud, missing, or unreadable as not matching.
    Then no automatic generation replaces the text: MarkdownCacheService.writeCache throws EditedTextKept before it reads the source, and logs one TEXT_EDIT_KEPT line naming the title only.
    It does so unless replacingEditedText is set, which only Redo Text Extraction (updateTextCache's force) and a re-read in another encoding (readTextAgain) set.
    The launch batch's committedTextCache indexes the text as it is and commits it with the current cache format once (keptText), so the batch does not visit the book at every launch, and a reader that meets EditedTextKept reads content.md as it is.
    Redo Text Extraction reads the file over the edit after keepTextSavedWithoutSession has kept the text as content.md.edited- and the time, and refuses the rebuild when no copy can be made; TextMouth deletes no copy itself.
    A re-read in another encoding keeps the copy itself first (keptUnwrittenText, above) and refuses when it can't (TextEncodingWording.editNotKeptRefusal(bookTitle:)).

### Edits saved while no session watched
<!-- id: edited-text-launch; keys: launch batch, TEXT_EDIT_ADOPTED, statistics pass, kept copies, saved while closed; src: TextMouth/Services/BookTextEditing.swift, TextMouth/ViewModels/LibraryViewModel+Migration.swift, TextMouth/Services/FileImportService.swift -->

  - Launch's cache batch takes an edit saved while no session watched, as while TextMouth was closed.
    For a book whose content.md no longer matches its row's fingerprints, and which no earlier run committed, it checks content.md as a session's save is checked.
    It checks against the fingerprints the book's record keeps (BookTextEditSessions.settleEditSavedWhileClosed, recordedTextCacheFingerprint(of:access:)).
    An edit beside an unchanged source is taken when it parses, logged as TEXT_EDIT_ADOPTED and announced to no one; any other is kept beside content.md, and the cache is rebuilt from the source.
  - The statistics pass skips books being edited (commitStatistics).
  - FileImportService.isPackageContentName (TextMouthPaths.isKeptTextCopy) keeps the copies out of the candidates for the book's own file.

### How readers see an edit
<!-- id: edited-text-readers; keys: text replaced, cursor follows, Text updated, announcement, unsessioned edit; src: TextMouth/ViewModels/LibraryViewModel+TextEdits.swift, TextMouth/ViewModels/ReaderViewModel+EditedText.swift, TextMouth/ViewModels/LibraryBookUpdates.swift, TextMouth/Models/BookTextEditWording.swift -->

- How others observe it: LibraryViewModel.commitTextEdit applies the analysis to the row and sends what the edit holds (BookTextEdit.text).
  It sends LibraryBookUpdates.textReplaced for a text book's DocumentContent, and transcriptReplaced for an audiobook's TranscriptText, which ReaderViewModel.showTranscript(_:) shows as the book plays on.
  Readers show a text book's new text (ReaderViewModel+EditedText), the cursor at the same words (PlaceRelocator.relocate(_:from:to:), with the places, in [Moving places at every load and Edit Text edit](package-records-places-and-files.md)), playing on if they were.
  A reader still loading shows it once loaded, and a reader held over an edit opens the book with it.
  VoiceOver hears "Text updated" (a feed episode's first edit taken in a session adds where its transcript stays: BookTextEditWording.updatedInFeed, with BookTextEditor.announcedFeedNotes keeping the episodes told of).
  It also hears why an edit wasn't taken, with the copy's name, once for each saved version, and where a rebuild kept replaced text, once for each copy.
  Each is heard only while TextMouth is active, or as soon as it becomes so.
  An edit saved while TextMouth isn't running has no session: a text book's is taken by the next launch's batch, or kept beside content.md by whatever rebuilds the text first, as a reader that opens the book before the batch reaches it does.
  A transcribed audiobook's edit is rebuilt over once TranscriptTextLoader has kept it beside content.md (see [Transcripts](package-records-places-and-files.md)).

### The iPhone's editor
<!-- id: edited-text-iphone-editor; keys: PhoneFileEditorHub, PhoneEditCheckResults, Edit Text…, Edit Manifest…, put back, FR84; src: TextMouth/Phone/PhoneAppModel.swift, TextMouth/Phone/PhoneInterfaceTextEditing.swift, TextMouth/Phone/PhoneFileEditor.swift, TextMouth/Phone/PhoneBookTextEditing.swift, TextMouth/Phone/PhoneBookManifestEditing.swift, TextMouth/Platform/iOS/Services/BookTextEditor+iOS.swift, TextMouth/Platform/iOS/Views/Editor/PhoneFileEditorPresentations.swift, TextMouthiOSTests/PhoneFileEditorMemoryTests.swift -->

The iPhone edits content.md, manifest.json, interface_text.json, and the [transcript cleanup's rules](transcript-cleanup.md#clean-up-transcript-on-the-iphone) in one screen (FR84).
- Owner: `PhoneFileEditorHub.shared` holds the one `PhoneFileEditorModel` on screen; a `PhoneFileEditorDocument` gives its text, save, and close.
- `PhoneBookTextEditing` starts a session from `LibraryViewModel.textEditBaseline`, and `PhoneBookManifestEditing` from `BookManifestFile.prepare`.
  Only an opening within the editor's size limit, with no unsaved changes kept for the book, can [shorten the Markdown](#backslashes-in-edit-text).
  Put Back and a resumed Save compare with the bytes already in the package.
  Save writes the file as a person's editor would and has the session check it, so the take, the commit, and the refreshes are the code above.
- Save first keeps the submitted text as the draft and the previous bytes under Kept Copies (`PhoneBookTextEditing.SaveRecovery`), a file of this save's own that goes once the edit is taken or the old text is back (B75).
  It leaves a content.md that changed since the session read it, and typing that went on meanwhile keeps the editor open.
- A change is any difference in the text's bytes, so an accent stored in another way counts as one too.
- When the Clean Up Transcript sheet goes away under its open rules, the rules' text is kept as a draft (`PhoneFileEditorModel.leaveKeepingDraft()`), also during a save.
- A save waits for its own check: `PhoneEditCheckResults` queues a marker behind it on the sessions' queue and the main queue, then reads what the report recorded.
- A refused save stays in the editor.
  TextMouth tries to restore the previous file at once and, if needed, again at close, only while its digest still matches the refused save.
- A session `pauseEditing(of:)` ended begins again at the next Save; a replaced book refuses it with `BookTextEditWording.stoppedBookReplaced`.
- The iPhone's `BookManifestEditor.handle(_:for:in:)` gives the library an edit found outside the editor, as the Mac's does (FR18).
- `PhoneFileEditorDrafts` keeps unsaved changes in `MachineLocalPaths.editorDrafts`, never synced, each beside the digest of the saved text it was begun on.
  The editor keeps the restored digest until Save succeeds so a later background save of the draft cannot hide an intervening change to the original.
  A different digest's file goes before the text is written, so an interrupted write never leaves a draft beside another's digest.
  A draft without a digest opens with a warning, and stays without one until a save.
  A successful save or Discard removes the draft.
  A failed write logs `EDITOR_DRAFT_NOT_KEPT`, and the note says so too, unless it was the copy made before a save that succeeded.
- A draft over the size limit or not UTF-8, and one whose saved text can't be opened, is only shared as a copy or discarded (`PhoneFileEditorDrafts.Restoration.copyOnly`).
  Both check the file's identity first, so an old screen can't take a newer draft.
- Recently Deleted lists the drafts of books that neither the library nor a receipt has (`RecentlyDeletedBooks.drafts(in:)`), and none while either can't be read.
- Clearing the model starts dismissal, while the editor still covers the control that opened it.
  Once the cover has gone, `PhoneFileEditorHub.screenDismissed()` notifies the opener to [return VoiceOver](voiceover-landing.md#where-voiceover-lands) and queues any words from Save.
  Leaving that screen ends a pending save confirmation.
  A count of ignored interface lines or a note about where a feed transcript stays still speaks.
- `PhoneFileEditorLimits` holds the largest text and the text system, which `PhoneFileEditorMemoryTests` measures.
  The test lets the editing turn's temporary objects go before Save, with the view still on screen, and records the memory held then and the peak of each step of the save.

## Kept Copies on the Mac and the iPhone
<!-- id: phone-restore-text; keys: Kept Copies, Put Back, KeptCopiesModel, KeptCopiesSheet, pauseEditing; src: TextMouth/Phone/KeptCopiesModel.swift, TextMouth/Phone/PhoneBookTextEditing.swift, TextMouth/Phone/PhoneKeptCopy.swift, TextMouth/Platform/iOS/Views/Library/PhoneKeptCopies.swift, TextMouth/Platform/macOS/Views/KeptCopiesSheet.swift, TextMouth/Views/Library/BookSettingsSheet.swift, TextMouth/Platform/macOS/Services/BookTextEditor.swift -->

Both apps' lists stand on `KeptCopiesModel`.
Book Settings opens either list (`BookSettingsSheet`) and counts the copies again once it closes.
On the Mac, `KeptCopiesSheet` asks to return VoiceOver on close (`VoiceOverFocus(returnsVoiceOverOnClose: true)`) and asks nothing as it opens.
After a deletion it marks the next copy's row, the one before, or Done (`KeptCopiesModel.returnRow`), and says the deletion once VoiceOver is there (B326).
On the Mac, Put Back pauses an Edit Text session open in another app and resumes it (`BookTextEditor.pauseEditing`).
On the iPhone, on return from a share or a completed change, the refreshed list asks for the same copy, a neighbor if that copy has gone, or the title if the list is empty.
Closing the list returns to Kept Copies in Book Settings if that row remains.
The row presents the list, so the row stays as it is while the list shows, even after the last copy is deleted.
`KeptCopiesUITests` puts a copy back and deletes the rest through the list.

`PhoneKeptCopy` excludes the active source and checks the selected file's identity again at use.
`PhoneBookTextEditing` takes Put Back through the edit session so transcript checks and reader relocation still run.
Before the atomic write it preserves the exact previous bytes, checking the session and those bytes both before and after preservation.
A newer save stops the replacement.
See [Copies that stay on one device](library-sync-store.md#copies-that-stay-on-one-device).
