# Windows: the Library's sheets and Speak Info
<!-- id: windows-sheets-state; keys: sheet, Book Info, Speak Info, folder sheet, pop-up; src: TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/ViewModels/LibraryInfoSpeaker.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## The library's folder sheets
<!-- id: library-folder-book-info-sheets; keys: create folder, folder dialog, Get Info, Return button, make folder, Book Info window; src: TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/Views/Feeds/AddFeedSheet.swift, TextMouth/Views/Feeds/FeedInfoSheet.swift, TextMouth/Views/Feeds/OPMLImportSheet.swift, TextMouthProductionTests/LibraryFolderPickerTests.swift, TextMouth/Base/AsyncBridge.swift, TextMouth/Views/Library/BookSettingsSheet.swift, TextMouth/Views/Library/LibraryBookInfoLoader.swift, TextMouth/Views/Library/LibraryView.swift, TextMouthProductionTests/FeedUIAddFeedTests.swift, TextMouthProductionTests/FeedUIOPMLTests.swift, TextMouthProductionTests/FeedUICommandsTests.swift, TextMouthProductionTests/FeedUITestSupport.swift -->

The Library window opens sheets for folder edits, and [Book Settings](book-settings.md).
New Folder and Move Folder check that the index still lists the chosen parent at confirmation.

- Owner: the window's views.
  Views/Library/LibrarySheetViews.swift holds:
  - the folder sheets (NewFolderSheet, MoveFolderSheet, RenameFolderSheet, MoveFolderToParentSheet, and DeleteFolderMoveContentsSheet, for Delete Folder's Move Contents)
  - what Book Settings shows is read by LibraryBookInfoReader (Views/Library/LibraryBookInfoLoader.swift), off the main thread,
    - which for an audiobook reads the tags through AsyncBridge.waitForResult(reading:timeLimit:abandoned:of:) with its audioTagsTimeLimit property (AsyncBridge.audioTagsTimeLimit, 30 seconds, which tests shorten) and its abandonedReads (AsyncBridge.AbandonedReads.session),
    - and when the read passes the limit, or an earlier read of the same file did, shows Book.storedAudioMetadata with isCloudOnly false,
    - so the sheet says nothing of a download;
  - OperationFailureNotice, whose run(_:isWorking:failureMessage:) clears the sheet's failure as an edit that moves books starts, keeps the sheet working until the edit answers, then shows any failure, which message(after:) announces once;
    - an edit still running after workDelay (1 second) has VoiceOver say what the sheet shows beside its spinner, after the words it is speaking (noticeOfWork(saying:), which the iPhone's PhoneFolderSheetModel uses too);
  - and LibraryFolderPicker, the folder chooser the Move sheet, Add Feed, Feed Settings, and Import OPML share.

  MoveToFolderSheetPresentation uses .sheet(item:) with a MoveToFolderRequest naming the books.
  LibraryView uses .sheet(item:) with folderToRename or folderToMove for Rename Folder… and Move Folder….
  A sheet's content never reads @State captured in its owner's body (B11): the Move sheet was once built from the state the body last captured, before the books were set, so its first presentation from a button-style action, the edit bar's Move or a row's Move to Folder…, was empty.
  MoveFolderSheet logs MOVE_SHEET_SHOWN as it appears, with counts only (see [Logs](logs.md)).

### Escape in Mac sheets
<!-- id: mac-sheet-escape; keys: Escape, cancelAction, SilentKeyEquivalent, Done, Return; src: TextMouth/Platform/macOS/Views/SilentKeyEquivalent.swift, TextMouth/Views/Feeds/OPMLImportSheet.swift, TextMouth/Views/Settings/CompareLibrariesSheet.swift, TextMouth/Views/Transcription/TranscriptionSheet.swift, TextMouth/Views/Transcription/TranscriptCleanupSheet.swift, TextMouth/Services/LibrarySessionLease.swift, TextMouth/ViewModels/LibraryViewModel+ConflictCopies.swift, TextMouthProductionTests/ExportDeepChapterExportTests.swift, TextMouthProductionTests/FeedUIOPMLTests.swift, Scripts/test/a11y-lint.py -->

Give Cancel, Close or Done the sheet's Escape key with `.keyboardShortcut(.cancelAction)`.
If the button already takes Return, put `SilentKeyEquivalent` in its background so Escape reaches the same action.
A text field keeps Escape from it; a sheet whose Cancel does more than close needs `escapeInFieldsPressesCancel()` at its root.
Keep that second key with the button so it disappears when the sheet changes what it offers.
In an ordinary window, also keep the buttons' keys from the shortcuts ([The keys a window keeps for its buttons](key-presses.md#the-keys-a-window-keeps-for-its-buttons)).
Compare Libraries gives Escape to Stop while comparing, then to Done.
Transcribe Audio and Clean Up Transcript give it to Cancel while available, then to OK or Close on an error.

For an AppKit alert, add the safe response last with `addEscapeButton(withTitle:)`.
If it comes earlier, pass its button to `reserveEscape(for:)` after adding every button.
Both remove bare Escape from other buttons, even if the listener's Interface Text calls Discard "Cancel".
If the safe button comes first, a silent key equivalent in the alert's accessory view lets it keep Return.
A SwiftUI view asks through `View.alertWithSafeKeys(_:isPresented:cancel:answer:isDestructive:action:)`, an AppKit alert whose Cancel, first, takes both Return and Escape (B183).
SwiftUI's own alert gives a button one key, so there Escape would press nothing, which `make lint-a11y` refuses (`alert-escape`).
For a required choice such as Continue or Quit, pass `nil` to leave both buttons without Escape.

The `sheet-escape` rule in `make lint-a11y` checks new Mac presentations and views named `…Sheet`, following a named view into its own file.
It follows the helpers used by `body` and checks each alternative of an `if` or `switch`.
One Cancel in a footer can serve the whole stack.
A shortcut that can be `nil` needs evidence of a second handler.
A test still needs to press Escape in each state, including after the work finishes.
The audio editor's progress sheet closes itself when its writer finishes and has no button to press.

### How the folder sheets take keys, and how they are tested
<!-- id: folder-sheets-keys-tests; keys: Return key, Cancel New Folder, isMakingFolder, createTakesReturn, hosted tests, key helpers; src: TextMouth/Views/Library/LibrarySheetViews.swift, TextMouth/Views/Feeds/FeedInfoSheet.swift, TextMouthProductionTests/FeedUICommandsTests.swift, TextMouthProductionTests/AccessibilityTestSupport.swift -->

- Who may write it: the sheets' own controls.
  The picker's Create takes the Return key (keyboardShortcut(.defaultAction)) while its New Folder fields are shown, and its optional isMakingFolder binding tells an owner with a Return-key button of its own to stand that button down meanwhile, as the Move sheet does with Move.
  Add Feed and Import OPML pass the binding too, each holding the state the picker keeps current, and withdraw Subscribe's and Import's shortcut while the fields are shown, so no button takes Return until a name is typed and Create can act (measured in hosted windows, not in the live app).
  Add Feed resets that state in `onDisappear` when a page naming several feeds replaces the address step, so Subscribe takes Return back at the choice step.
  Add Feed and Import OPML disable the picker while working, so Escape returns to the sheet's Cancel even if the fields are still open.
  Once Import OPML shows its summary, the picker's disabled fields leave Return and Escape to Done.
  Feed Settings passes `isMakingFolder` so Done gives Escape to Cancel New Folder while the fields are open.
  If the feed disappears, the picker goes with it and Done takes Escape back.
  Done never takes Return, so Create can take it even from a number field, which commits its number when focus leaves it.
  `FeedUIAddFeedTests`, `FeedUIOPMLTests` and `FeedUICommandsTests` pass `makingFolder: true` to open the sheets with the fields already showing.
  The synchronous tests of a subscription or import use `startTurningTheRunLoop` so the engine's main actor work can run while they wait.
  The fields' Cancel is Cancel New Folder (cancelNewFolderTitle, cancelNewFolderHint), so VoiceOver tells it from the sheet's Cancel, which closes the whole sheet.
  It takes Escape (`keyboardShortcut(.cancelAction)`) while the fields are editable, closes them, clears the name, keeps the place chosen, and announces `LibraryFolderPicker.newFolderCancelledAnnouncement(pickerLabel:chosen:)` ("New Folder cancelled.
  Destination folder: Reports."); its Create announces LibraryFolderPicker.newFolderCreatedAnnouncement(name:pickerLabel:chosen:) ("Folder Q3 created.
  Destination folder: Reports/Q3.") at once, the new folder chosen in the pop-up.
  And the New Folder sheet's Create has the window say NewFolderSheet.createdAnnouncement(name:parentPath:) ("Folder Q3 created in Reports.", or "in Library Root.") once the sheet has closed (VoiceOverAnnouncer.announceAfterSheetCloses).
  A second Escape presses Cancel in Move, Add Feed and Import OPML, or Done in Feed Settings.
  The name field takes the keyboard as the fields appear (focusNameField(), from onAppear, on the next turn of the run loop), so VoiceOver, which follows the keyboard, lands there.
  The property createTakesReturn, true unless an owner says otherwise, lets an owner hand Return to a button of its own.
  Add Feed passes !searchFocused, so while the Search field has the keyboard, Search alone is the default button and Return never makes a folder, as it did on main before.
- How others observe it: a failure is read as text labelled as an error, and the sheet stays open with the input.
  Measured in hosted windows (LibraryFolderPickerTests): a Return offered as a key equivalent (performKeyEquivalent) reaches the default button alone and a focused field's onSubmit stays silent, while the key-down path alone (sendEvent) runs onSubmit, so one press does one thing.
  The key and typing helpers of these tests live in TextMouthProductionTests/AccessibilityTestSupport.swift (#1241).
  So do handleQueuedCallbacks(), which returns once the main queue has run what was queued before it, and control(labelled:in:), which finds a hosted control by its label and lists the labels there are when it finds none.
  The helper startTurningTheRunLoop(_:) is in FeedUITestSupport.swift.
  The legacy scenario files (TextMouthProductionTests/LegacyScenarioHarness.swift and the files beside it) have no canImport(TextMouth) conditionals, and dataFileURL(_:) in TestDataFiles.swift builds the TestData path for them (requireFile(_:) is its throwing form).

## The Folder Settings and Add to Library sheets
<!-- id: folder-settings-add-library-sheets; keys: listening options, New from Text, Import Folder, Open Book, plus button, feed options, folder options; src: TextMouth/Views/Library/FolderSettingsSheet.swift, TextMouth/Platform/iOS/Views/Library/PhoneFolderSettingsSheet.swift, TextMouth/Platform/iOS/Services/PhoneFeedsHub.swift, TextMouth/Views/Library/LibraryFolderSettingsTarget.swift, TextMouth/Views/Library/AddToLibrarySheet.swift, TextMouth/Views/Library/AddToLibraryHost.swift, TextMouth/Models/FolderSettingsWording.swift, TextMouth/Models/AddToLibraryChoice.swift, TextMouth/Models/AddToLibraryWording.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/App/MenuCommands.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouth/Models/SettingsPolicy.swift, TextMouth/Services/KeyboardShortcutManager.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/Views/Feeds/FeedInfoSheet.swift -->

The Folder Settings sheet and the Add to Library sheet (FR19, FR20): what a Library window's toolbar opens, besides the folder edits.
On the Mac, `FeedInfoValue` gives each detail in Folder Settings, Feed Settings and Book Settings a single static text label, name then spoken value.
Show Description uses it for the web address.

- Owner: the window's views (Views/Library/LibraryView.swift).
  Its placeSettings, a LibraryPlaceSettings in @State, is the sheet that shows: a plain folder's, with its FolderSettingsModel, or the Reading List's (FR23).
  The model keeps only the folder's ID, the library, the feed folders, the reading speed, and the preferences.
  It reads the rest from the library each time it is asked, so a rename or a choice made in another window shows.
  It reads the global When book ends and Open the next book in from the preferences (SettingsPolicy.endOfBookBehavior and SettingsPolicy.nextBookWindow, storedValue(in:)).
  Its addToLibrary, an AddToLibraryHost in @StateObject, owns an AddToLibraryModel (isPresented, and the choice made while the sheet closes) and a KeyboardShortcutManager of its own, made with installsEventMonitor false so that it reads the preferences store as the app's does and takes no key press.
  It has a manager of its own because the app's manager, read from the environment, broke existing tests, and the keys the sheet shows may lag a change made in Settings until the next window.
- Who may write it: the toolbar's Feed Settings or Folder Settings button and the Library menu's Folder or Feed Settings call LibraryView.openFolderSettings(_:).
  That menu command is ShortcutAction.folderOrFeedSettings, with no default key, posting showFolderOrFeedSettings, which LibraryFolderSettingsSupport hears for the window that takes commands.
  LibraryFolderSettingsTarget.of(category:folderPath:folders:feedID:feedTitle:) gives what the window shows:
  - .readingList at the Reading List, which opens ReadingListSettingsSheet;
  - nil in every other category but Folders, and at the top of the library;
  - .feed(feedID:title:) for a folder some feed's downloads go to, which opens Feed Settings the way Command-I does;
  - and .folder(folderID:name:) for any other.

  With no target the window says "Open a folder first to see its settings".
  The Add to Library button calls AddToLibraryHost.present(); a choice's button calls AddToLibraryModel.choose(_:), which closes the sheet and remembers the choice, and Cancel or Escape forgets it.
  The choice runs in the sheet's onDismiss (AddToLibraryModel.sheetDidDismiss(), exactly once), since a sheet or file panel it opens would be refused while this one was still closing.
  AddToLibraryRunner.run(_:sourceWindow:) posts what its menu command posts (openBookFile, importDAISYFolder, newFromText, or addFeed, which alone carries the window as sourceWindow, as the old Add Feed button did) or shows the Record window for New Recording….
  A choice is a case of AddToLibraryChoice (allCases is the sheet's order), and its title, key, and scope come from its ShortcutAction; it is enabled while that action's scope admits a Library window (ShortcutScope.admitsMenuCommand(in:)).
- How others observe it: FolderSettingsSheet shows:
  - the folder's name as a heading,
  - the facts (FolderSettingsWording.facts(of:parentPath:), made of LibraryInfoWording's phrases, which Speak Info says too) as FeedInfoValue rows, each one element, "Label, value",
  - the "Listening" heading with the three controls (ListeningOptionsWording, and NextBookWindowPicker for "Open the next book in", dimmed while the folder's books do not go on to another book),
  - `PlaybackScopeControls` ([a place's own voice](voices.md#a-places-own-voice-speed-and-pitch)), and Done, on Return and Escape (SilentKeyEquivalent);
  - once the folder is gone it says "This folder is no longer in the library."
  The phone shares `PhoneListeningOptions` between folders and feeds.
  It writes each choice immediately and leaves the Mac's reader window preference alone.
  On the iPhone, `PhoneFolderSettingsSheet` uses the same `FolderSettingsModel` (without "Open the next book in"), and `PhoneFeedsHub.feedInfoClosings` tells `PhoneLibraryView` that Feed Settings has closed.

  AddToLibrarySheet draws each choice as one button labelled with its title and its key in words (AddToLibraryWording.label(_:key:)), its summary under it and spoken as its hint, or, dimmed, with "Not available in this window." after the summary; the first takes VoiceOver's initial focus.
  A window with no books and no Continue button starts VoiceOver on the Add to Library button (LibraryFocusTarget.importButton, whose name was kept).
  On the iPhone the button calls `PhoneImportCopier.showAddToLibrary(at:returning:)`, a choice `choseInAddToLibrary()`, and the sheet's closing `addToLibraryClosed()`, which [returns VoiceOver](voiceover-landing.md#what-each-app-adds-as-voiceover-lands).

### New from Text on the iPhone
<!-- id: phone-new-from-text; keys: FR85, PhoneNewFromTextHub, PhoneNewFromTextModel, PhoneNewFromTextSheet, New Book from Text, createBookFromText, clipboardText; src: TextMouth/Models/TextDraft.swift, TextMouth/Phone/PhoneNewFromText.swift, TextMouth/Platform/iOS/Views/Import/PhoneNewFromTextSheet.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift, TextMouth/Platform/iOS/App/PhoneImportPresentations.swift, TextMouth/Views/Library/TextInputView.swift, TextMouthProductionTests/PhoneNewFromTextTests.swift, TextMouthProductionTests/PhoneNewFromTextImportTests.swift, TextMouthiOSUITests/NewFromTextUITests.swift -->

The iPhone's New Book from Text screen (FR85) is a view of its own over the Mac's rules and words (`TextImportPolicy`, `TextInputWording`).
Text, Files and URL imports carry the folder and Reading List choice made when adding began.
`PhoneAddToLibraryRequest` keeps both across the Files picker.
`BookImportSheetHub` gives New from Text and Add from URL the choice once, after Add to Library closes.

- Both apps use `NewFromTextHub` and `NewFromTextModel`, one hub per Library window on the Mac.
  `TextDraftStore` writes `Text Drafts/ID.draft` as JSON with the fields, folder, Reading List choice, version, ID and modification date.
  Edits wait half a second, with a flush at backgrounding or quit.
  `TextDraftRecovery` waits for the library before restoring destinations, falling back to the root for a missing folder.
  A failed import reopens the editor.
- Who may write it: the Add to Library sheet's row calls `request(folderPath:addsToReadingList:)` and closes; that sheet's `onDismiss` calls `showRequested(in:from:)`, as for Add from URL….
  The texts that Not Now left are offered first (`TextDraftRecovery.offerAgain(before:from:in:otherwise:)`), and the empty screen opens after another Not Now, or at once when none is left.
  On the Mac it opens at once too while a question or a returned text is up in any Library window, since the offer would wait behind it and the command would seem to do nothing.
  Add to Library calls `add(_:)`, which closes the screen and keeps its fields; `PhoneNewFromTextPresentation`'s `onDismiss` calls `screenClosed(in:)`, which hands them to `LibraryViewModel.createBookFromText`.
  The book is made only once the screen has gone, because a text's import ends within a moment and its "Finished importing …" would be said while VoiceOver is still leaving the screen.
- Both apps read the clipboard through `TextImportPolicy.clipboardContents()`: text, empty, or refused.
  On iOS it asks `hasStrings` first, since reading is what brings iOS's paste question; text it holds and will not give (Don't Allow Paste) is refused, with a sentence of its own, not reported as an empty clipboard.
- The question before typed text is discarded (`NewFromTextModel.discardTitle`) moves no focus, and on the Mac both Return and Escape press its Cancel.
- The text area keeps iOS's own value, its text: the Mac's count of characters as the value would stand in place of the text for VoiceOver and braille.
- Tests: `PhoneNewFromTextTests` (the fields, the refusals, the hub, the row's place; shared with `TextMouthiOSTests`), `PhoneNewFromTextImportTests` (the book, on both hosts), `NewFromTextUITests` (the order, the audit, and a typed book, on GitHub), and `TextDraftUITests` (text that comes back).

## Speak Info
<!-- id: speak-info; keys: spoken summary, announce info, read info aloud, double press, say book info, VoiceOver speech; src: TextMouth/ViewModels/LibraryInfoSpeaker.swift, TextMouth/Models/SummaryPress.swift, TextMouth/Views/Library/LibraryInfoRow.swift, TextMouth/Models/LibraryInfoWording.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouth/App/MenuCommands.swift, TextMouthProductionTests/LibraryInfoSpeakerTests.swift, TextMouthProductionTests/LibraryInfoWordingTests.swift, TextMouthProductionTests/FullSummaryActionTests.swift, TextMouth/Services/KeyboardShortcutManager.swift, TextMouth/Services/SpeechMarkupGuard.swift, TextMouth/Services/SpeechService.swift, TextMouth/Views/Feeds/LibraryFeedFolders.swift, TextMouth/Views/Library/BookSettingsSheet.swift -->

Speak Info (FR07): the selected row's information, spoken in a Library window, brief or full, and Command-I for every kind of row.

- Owner: LibraryInfoSpeaker (ViewModels/LibraryInfoSpeaker.swift), on the main actor, one in each LibraryView's @State, never observed, since it draws nothing:
  - the announcement speaking (its summary, brief or full, the row it describes, by LibraryInfoRow.id, and its utterance),
  - and a synthesizer of its own, made at the first press by the factory passed to init(makingSynthesizersWith:) (LibraryInfoSpeaker.makeSynthesizer unless a test passes another, behind LibraryInfoSynthesizing, which tests replace with a recorder that plays nothing).

  It speaks in the voice and at the speed of the global settings, with prefersAssistiveTechnologySettings off, its text guarded by SpeechMarkupGuard, as Where Am I? speaks in a reader.
  Its press(_:about:voice:wordsPerMinute:now:subject:) follows SummaryPress, as Where Am I? does (FR12's branch C).
  A brief press stops a summary speaking, a full press switches the same row's brief summary to the full one and stops the full one, and a press about another row speaks that row's summary in place of the one speaking.
  No press depends on when the last came.
  LibraryInfoSpeechDelegate hands each finish and each cancel over with its utterance (ReportedUtterance), at once when the synthesizer calls it on the main thread, as it does, and otherwise on the next turn of the main queue.
  The end of an announcement stopped or replaced since changes nothing, and a cancel of the one speaking that nobody asked for, as the engine's refusal of its text makes, ends it and replaces the synthesizer, which would never speak again (SPEAK_INFO_CANCEL_UNEXPECTED).
  A summary that takes the place of one still speaking speaks on a fresh synthesizer too (replaceSynthesizer()).
- Who may write it: ShortcutAction.speakInfo (Shift-Command-I) and speakFullInfo (Shift-Command-I twice; a letter alone is the Library list's, in [Letter navigation in the Library list](windows.md)).
  They work by default in every window but an audio editor's (ShortcutScope.app), which the Works in pop-up can change, though only a Library window acts on them.
  They are listed under Information after Where Am I? and Where Am I?
  Full Summary, and Library > Speak Info and Speak Full Info, which post speakInfo and speakFullInfo for the Library window that takes the command (WindowCommandRouting, through LibraryView's takesCommand(_:)).
  Shift-Command-I holds Command, so KeyboardShortcutManager takes it from a focused text field too, as it takes Command-I, while a plain I is the field's.
  An action the user gave Shift-Command-I keeps it, Speak Info then having no key until that action lets it go ([Keyboard shortcuts](preferences-shortcuts.md)).
  Command-I posts showBookInfo, which LibraryView routes by LibraryInfoRow.infoCommand(feedInFolder:): Book Settings for a book, Feed Settings for a feed's row or a feed's folder, and the speaker's full summary for any other folder, which has no sheet; with nothing selected it does nothing.
  Book Settings' menu item, which carries no shortcut, is the Navigate menu's, which a Library window hides; Command-I reaches every window but an audio editor's, where it is the editor's Audio Info, through KeyboardShortcutManager.

### How Speak Info picks and says a row
<!-- id: speak-info-row-wording; keys: LibraryInfoRow.selected, LibraryInfoSubject, BookInfoFacts, FolderInfoFacts, FeedInfoFacts, LibraryInfoWording; src: TextMouth/Views/Library/LibraryInfoRow.swift, TextMouth/Models/LibraryInfoWording.swift -->

- How others observe it: LibraryInfoRow.selected (Views/Library/LibraryInfoRow.swift) resolves the row both commands act on.
  The first selected row in the list's order, a folder's, of the folders the Folders section shows (LibraryFeedFolders.folderRows, [The feed reader's interface](feeds-interface.md)), then a feed's, then a book's, since the List selects a folder's or a feed's row by its ID as it does a book's.
  Or else the edit selection's first book.
  LibraryInfoSubject's initializer, in the same file, gathers that row's facts at the press, as the list shows them then:
  - a book's (BookInfoFacts) with
    - its reader's live position where that is newer,
    - its cloud note and kept state as its row has them,
    - the encoding its file was guessed to be in, or the listener chose, in words, when its record names one (BookInfoFacts.textEncoding, from Book.textEncodingDescription, which only the full summary says, from the row alone; Text files in other encodings, in [Imports](imports-text-encodings.md)),
    - and its file size, measured as the File Size sort measures it, only for the full summary and never for a book in the cloud;
  - for an episode or article in its feed, its feed's title (BookInfoFacts.feedTitle, from LibraryViewModel.feedTitle(of:)), which LibraryInfoWording.placeNote(of:) says in place of a folder, "In The Digital Antiquarian, a feed";
  - for a book in the reading list, its place there (BookInfoFacts.readingListPlace, said after the place note: [The reading list](library-index-reading-feeds.md));
  - a folder's (FolderInfoFacts) with the books and unopened books of its whole tree, the feeds the Feeds section lists inside it, its own subfolders, and the time left in all its books;
  - a feed's (FeedInfoFacts) with its counts and last check as its row shows them, its folder, and its address;
  - and a feed's folder as its feed.

  LibraryInfoWording (Models/LibraryInfoWording.swift) makes every sentence from those facts ([LibraryInfoWording](../shared-helpers-values.md)).

## Which audiobooks play a folder of tracks
<!-- id: track-folder-books; keys: manifest.json, track folder cache, Edit Manifest menu, multi-file audiobook, folder of mp3s, cached list; src: TextMouth/ViewModels/TrackFolderBooks.swift, TextMouth/ViewModels/TranscribedBooks.swift, TextMouth/Views/Transcription/TranscriptionPresentation.swift, TextMouth/Services/BookManifestEditing.swift -->

TrackFolderBooks (ViewModels/TrackFolderBooks.swift) records which audiobooks play a folder of tracks, refreshed off the main thread at the moments TranscribedBooks refreshes; the Edit Manifest commands read it.
