# The iPhone reader's controls: Book Actions, the timer, and the skips
<!-- id: phone-reader-controls; keys: iPhone reader, controls, VoiceOver order, FR54, FR55; src: TextMouth/Phone/PhoneReaderState.swift -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).
The rest of the iPhone interface is in [The iPhone interface: announcements, text, sheets, and search](platforms-phone-interface.md); what VoiceOver reads here is in [The reader on the iPhone](../user/reader-on-iphone.md).

## Speak Info and Speak Full Info on the iPhone
<!-- id: phone-speak-info; keys: FR86, PhoneSpeakInfo, LibraryInfoSpeaker, offeredCommands, spokenInfo, infoSubject, VoiceOver off, audioMayStart; src: TextMouth/Phone/PhoneSpeakInfo.swift, TextMouth/Phone/PhoneLibraryOffer.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/ViewModels/ReaderViewModel+SpeakInfo.swift, TextMouth/ViewModels/LibraryInfoSpeaker.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/App/TextMouthAppDelegate.swift, TextMouthProductionTests/PhoneSpeakInfoTests.swift, TextMouthProductionTests/PhoneSpeakInfoVoiceTests.swift, TextMouthiOSUITests/SpeakInfoUITests.swift -->

`PhoneSpeakInfo` says the Mac's summaries (`LibraryInfoWording`) on the iPhone; it writes no sentence of its own.

- **The facts** are the Mac's.
  - A Library row's come from `PhoneSpeakInfo.subject(of:detail:in:wordsPerMinute:defaultAudioSpeed:now:)`, which finds the row's book, folder, or feed in the library at the press and hands it to the Mac's `LibraryInfoSubject` initializer.
    A feed item's row is worded from its own label and hint, which are what the Mac's `FeedItemInfoFacts` takes from its row.
  - The reader's come from `ReaderViewModel.infoSubject(_:now:)`, which the Mac's `speakInfo(_:now:)` words too.
  - `onPhone(_:)` clears `isKeptOnThisMac` and `isOpenInWindow`, whose sentences name what only the Mac has.
- **The offers.**
  `PhoneRowValue.offeredCommands` is a row's own `commands` and then `PhoneLibraryOffer.speakInfoCommands`, so `bookCommands` and `folderCommands` stay as they were.
  `PhoneLibraryView.performing(on:_:)` takes the two commands before a row's own performer sees them.
- **How it is said** depends on `voiceOverRuns`, which the app delegate sets to `UIAccessibility.isVoiceOverRunning` at launch.
  - On: one `PhoneAnnouncer.say`, at low priority, so it waits behind VoiceOver's reading of the Book Actions button as its menu closes.
  - Off: `LibraryInfoSpeaker.press`, the Mac Library's speaker, after `audioMayStart` (`PhoneAudioSession.audioMayStart()`) agrees; a press that stops a summary asks nothing.
  - Until the app delegate sets it, `voiceOverRuns` answers true, so a test host that never sets it announces, which it records, and can't speak aloud.
- `PhoneSpeakInfo.shared` serves the Library and the reader, so a summary asked for in one replaces a summary the other is speaking.

## Book Actions, the timer control, and the skips
<!-- id: phone-book-actions-timer; keys: FR54, FR55, Book Actions, Sleep Timer, Reset Timer, skips, focusTarget, Q91; src: TextMouth/Phone/PhoneReaderState.swift, TextMouth/Models/BookContentMode.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhoneControlDescription.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Phone/PhoneSleepTimerWatcher.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Platform/iOS/Views/Reader/PhoneControl.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderSheetContent.swift, TextMouthiOSTests/PhoneMediaCommandsTests.swift, TextMouthiOSUITests/ReaderUITests.swift, TextMouth/Phone/PhoneSession.swift, TextMouth/Platform/iOS/App/MagicTapWindow.swift, TextMouthProductionTests/PhoneReaderControlsTests.swift, TextMouthProductionTests/PhoneReaderModelTests.swift, TextMouth/Phone/PhoneSyncSettingsModel.swift, TextMouth/Platform/iOS/App/PhoneShortcuts.swift; -->

- Play's row is Skip backward, Play, Skip forward (`PhoneReaderControl.playRow`), left to right and in VoiceOver's order.
  - Play is adjustable (`PhoneControlAdjustment.move`: up moves forward by the navigation unit, down back) and offers no actions.
  - `PhoneSkipPair` gives Play, the skip buttons and remote commands a unit per direction.
    The second pair is available through actions, a touch and hold or Shift with a skip shortcut.
    See [The iPhone's Library and skip settings](state/preferences.md#the-iphones-library-and-skip-settings).
  - The skips are hidden from VoiceOver only while Settings' "Hide skip buttons from VoiceOver" is on, which it is not by default (`isHiddenFromVoiceOver(hidingSkips:)`, `voiceOverOrder`).
    They stay for touch, Voice Control, Switch Control, and the shortcuts.
- Previous Heading and Next Heading are gone for everyone, since Play adjusted by the heading unit makes their moves.
- Book Actions (`PhoneReaderControl.bookActions`) ends the grid.
  `PhoneControl.setMenuItems` builds its menu as it opens, with shortcuts as subtitles while a keyboard is connected.
  - At a press, `PhoneBookMenu` takes the original book's current row by ID or says `LibrarySearchWording.bookGone` with its title (Q91).
    Book Settings and Export keep that row in `PhoneReaderSheetContent.Subject`, with a selection only from its own reader.
    Search in Book, Sleep Timer and Go to Spoken Passage reopen the book if necessary and wait for its load.
  - Focus returns to Book Actions as the sheet closes, since the item's own button isn't on screen.
  - A feed item offers Move to Library, keeping the reader open.
  - `PhoneReaderView.bookActionsMenu` takes the keyboard handlers for [Search Library](state/reader-navigation.md#search-library-on-the-iphone), Release Media Controls and Sync Now at opening.
    A change of reader still permits Search Library and Sync Now, while Release checks that the original reader still holds the controls.
    `PhoneSyncSettingsModel.readerSyncRefusal` keeps Sync Now out of the menu during index recovery or while removals await confirmation.
    If a hold begins under an open menu, the press reports the hold and sends nothing.
  - `PhoneProgressCommand` reads the latest progress after dismissal.
  - Speak Info and Speak Full Info (FR86) end the menu and are also the button's custom actions (`PhoneControlAction.spokenInfo`).
    `PhoneReaderModel.speakInfo` describes the menu's book for a menu item and the book on screen for a rotor action.
    The case is spelled `spokenInfo`, not `speakInfo`, because the iPhone unit bundle's sound rule refuses any call spelled `speak…(` in a shared test file, and a case with a value is written as a call.
- While a sleep timer runs, the Sleep Timer shows under Play (`PhoneReaderControl.screen(timerRuns:)`), its value the time left, redrawn each second for sight alone.
  `PhoneSleepTimerWatcher` republishes only when the timer starts or ends.
  - Its custom actions are Reset Timer and Cancel Timer (`PhoneControlAction.resetSleepTimer`, `.cancelSleepTimer`), and a double tap with none picked opens the Sleep Timer sheet.
  - `PhoneReaderModel.perform(_:)` is the one place an action is tied to what it does, so the Mac's test host checks it.
  - Reset Timer starts the timer again at its full length and plays the book; the Mac's "Timer reset" words come a moment later, since VoiceOver reads nothing after an action.
    A restart stops the timer for an instant, so the watcher skips its move to Play when a timer runs again by then, and focus stays on the control.
  - Cancel Timer says the Mac's cancel words once, and focus goes to Play.
  - `focusTarget(returningTo:timerRuns:)` sends focus to Play whenever the control it names has left the screen, as when a timer ends under VoiceOver's focus.
- A shake restarts a timer that ended by itself (`PhoneShakeRestart`, FR55): within 60 seconds of `SleepTimerService.endedByItselfAt`, which an expiry, a heading end, and a chapter end set, a new timer clears, and a cancel never sets.
  - The timer goes on with the book it paused: the one behind the screen's when there is one, else the screen's (`PhoneReaderModel.heardReader`).
  - `MagicTapWindow.motionEnded` takes the shake wherever a book is open and the app is in front; UIKit tells no app in the background, and nothing polls the motion sensors.
  - Settings' "Shake to restart the timer" turns it off, and it is on by default.

### Where VoiceOver starts and returns in the reader
<!-- id: phone-reader-focus; keys: PhoneFocusRegistry, Play, VoiceOver focus, dismissal, keyboard opener, unlock; src: TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Platform/iOS/Views/PhoneFocusRegistry.swift, TextMouth/Platform/iOS/App/PhoneShortcuts.swift, TextMouth/Platform/iOS/Views/VoiceOverFocus+iOS.swift -->

`PhoneReaderView` uses [the rules for both apps](state/voiceover-landing.md#where-voiceover-lands) to bring VoiceOver to Play.
It checks that the same book is open and the controls are available before asking.
A download, a password prompt or a load failure has its own destination.
When the book becomes available after a download or an unlock, the reader asks for Play.
When the reader opens directly on Play with VoiceOver on, the title waits for a confirmed landing.
A newer arrival drops that pending title.

`PhoneFocusRegistry` holds the reader's controls weakly so a return can find the current view.
Closing a sheet normally returns to the control that opened it.
A keyboard shortcut remembers the element VoiceOver was on instead.
A new error alert or a Speech Stopped report set aside for another sheet can suppress a return to Play.

### Book content and the magic tap
<!-- id: phone-magic-tap-and-content; keys: Go to Spoken Passage, Show text as; src: TextMouth/Phone/PhoneReaderState.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Phone/PhoneSession.swift, TextMouth/Platform/iOS/App/MagicTapWindow.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Platform/iOS/Views/VoiceOverFocus+iOS.swift -->

- Book content's height is Settings' Short, Medium, or Tall (`PhoneBookContentHeight`: 6, 12, or 18 lines, Medium by default), never more than `PhoneReaderControls.bookContentShareOfScreen` of the screen, so Play shows below it.
- Show text as (FR78) is the last control, `PhoneReaderControl.showTextAs`, in the grid's last row, a row of its own after the moves to another book (below), so no other control moved to make room.
  Its value is `BookContentWording.value(for:)` of `PhoneReaderState.textShownAs` (Plain text for an audiobook), its hint `showTextAsHint`.
  - `PhoneReaderModel.showTextTheNextWay` sets `SettingsViewModel.bookContentMode` to `BookContentMode.next` and says the new name a moment later, since VoiceOver reads nothing after an activation; an audiobook's stays plain, and it says "Plain text".
  - `PhoneReaderControl.screen(timerRuns:textHidden:)` leaves Book content out while the text is hidden, and the button stays, so VoiceOver stays on it.
  - `PhoneReaderControls.textShown` turns formatted into plain while the book loads or is locked: the web view would show nothing, and a locked book's password panel needs no empty page under it.
- Go to Spoken Passage (`PhoneBookActionCommand.goToSpokenPassage`), offered for a text book, follows Export this book in Book Actions as the first command that opens no sheet (`PhoneReaderView.bookActionsMenu`), and goes to `ReaderViewModel.goToSpokenPassage`, as the Mac's Navigate menu does.
  With VoiceOver on, `VoiceOverLanding.afterMenu` waits for the system to return focus after Book Actions closes, or for the opening wait to expire.
  Otherwise the menu could take focus back from the text.
  A keyboard shortcut skips the menu wait.
  `PhoneReaderModel.goToSpokenPassage` checks that the same reader is still open before moving the page.
  In plain text or Hidden it says "Go to Spoken Passage works in formatted text."
- The magic tap, VoiceOver's two-finger double tap, reaches `PhoneSession.performMagicTap` (FR78), from `MagicTapWindow` and `TextMouthAppDelegate`, after the recording screen and the audio editor have had their turn.
  - With nothing audible (`audible`, the reader heard now, the one listened to behind the book on screen first), a loaded reader on screen, and Play from VoiceOver's place on, it plays from the paragraph VoiceOver is on (`ReaderViewModel.playFromVoiceOverPlace()`).
    It plays by Listen from Here's way in (`PhoneReaderModel.listen`), so the book counts as opened.
  - At any other time it is `togglePlayPauseFromAnywhere()`: it pauses what is audible, or plays the book on screen or the book in reach.
  - Only the gesture asks, since it is made wherever VoiceOver is; the remote commands, the lock screen, and the Library's Play button play as before.
- Go To's value is the page at the place and the time there (`goToValue`: "Page 112 of 300, 1:02:03"), read when VoiceOver asks and never announced as it changes.

## Moves to another book
<!-- id: phone-reader-book-moves; keys: FR88, Next in Folder, Previous in Folder, Next in Reading List, PhoneBookMove, gridRows, readFromReadingList, noteMoveBegan; src: TextMouth/Phone/PhoneReaderState.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Phone/PhoneReaderSnapshot.swift, TextMouth/Phone/PhoneSession.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/ViewModels/ReaderViewModel+BookMoves.swift, TextMouthProductionTests/PhoneReaderControlsTests.swift, TextMouthProductionTests/PhoneListeningFlowTests.swift, TextMouthiOSUITests/ListeningFlowUITests.swift -->

- The grid under Play is `PhoneReaderControl.gridRows(readFromReadingList:offersTextBy:)`, row by row:
  - Where Am I?, Navigation unit, Speed;
  - Add bookmark, Bookmarks, Headings;
  - Go To, Return, Book Actions;
  - Previous in Folder, Next in Folder;
  - Previous in Reading List, Next in Reading List, only for a book read from the Reading List;
  - Show text as;
  - Show text by, only while the text is formatted and the book has pages to show one at a time (FR95).
- `grid(readFromReadingList:offersTextBy:)` is the rows' concatenation, so VoiceOver's order is the same at the largest text sizes, where `PhoneReaderView` draws one control to a row.
- The folder's pair is there for every book, so its two buttons never change place or name.
  The list's pair comes and goes with `PhoneReaderSnapshot.isReadFromReadingList`, where the Mac's Navigate menu dims its two commands.
  A book that leaves the list while VoiceOver is on one of that pair is the one case where a move's button goes from under VoiceOver's focus.
- Each of the four is a `PhoneBookMove` (`PhoneReaderControl.bookMove`), a route and a direction.
  Its label is the Mac command's title (`ShortcutAction`), it has no hint, and the list's two say `ReadingListReaderWording.place` as their value.
- `PhoneReaderModel.go(_:)` runs the Mac's command, `ReaderViewModel.goThroughFolder(_:)` or `goThroughReadingList(_:)`.
  - What the command says at once ("Starting: Dune", "Opening: Dune", or why nothing moved) is collected and posted once, `PhoneAnnouncer.delay` later, as every answer of the model is.
  - A command that began a move raised `ReaderViewModel.pendingMoveGeneration`, and `go` then calls `PhoneSession.noteMoveBegan()`, which drops a press of Play that waited for the book's load.
    Otherwise a load that ended before the next book was asked for, half a second after the command, would play the book being left over VoiceOver's words.
    A command that found no book began no move, and the press still plays the book.
- `PhoneReaderView` keeps its controls from one reader to the next, so VoiceOver's focus stays on the button pressed.
  What the session does with the book asked for is under The session's move to another book in place, below.
- `PhoneReaderControlsTests` pin the rows, the words, and which button makes which command; `PhoneListeningFlowTests` run the moves over real readers; `ListeningFlowUITests` read the screen of a book opened from the Reading List.

## The session's move to another book in place
<!-- id: phone-session-move-in-place; keys: FR88, goOn, previousBookID, openBookWindow, Reading List, leaveReader, reopenBookHeard, isAboutToPlay; src: TextMouth/Phone/PhoneSession.swift, TextMouth/ViewModels/ReaderViewModel+FolderNavigation.swift, TextMouth/Services/ReaderAutoplayRequests.swift, TextMouth/Services/ReadingListOpenRequests.swift, TextMouth/Phone/PhoneLifeCycle+Reopening.swift, TextMouth/Platform/iOS/Services/PhoneAudioSession.swift, TextMouthProductionTests/PhoneListeningFlowTests.swift, TextMouthProductionTests/PhoneSessionTests.swift -->

- An iPhone reader has no window switcher, so every move from one book to another ends in a notification, which `PhoneSession` hears as the Mac's `LibraryWindowRouter` does: `.continueToNextBook` for a book that plays, and `.openBookWindow` for one that only opens.
  Both name the book moved from, under `Notification.ContinueToNextBookKey.previousBookID` (`Notification.previousBookID`).
  - A command's `.openBookWindow` carries it since FR88 (`ReaderViewModel.postOpenOfBookMovedTo(_:)`); the Mac's router reads the book to open and nothing else, which `LibraryWindowRouterTests` pins.
  - An open that names no book moved from, as an import's does, opens over the book on screen (`open(_:)`).
- `goOn(to:after:)` puts the book asked for in the place of the book moved from, on screen or behind the screen.
  - The new reader is made first and given its Now Playing item, then the old one closes, which saves its place: the old reader was paused by the command, or had ended, so the two are never heard together.
  - A book that is already the one on screen stays; one that goes on behind the screen comes forward when the book on screen asked for it.
  - The new reader claims the request to play, if one waits, as its load ends, and a request to be read from the Reading List as it is made, so the list's two buttons never leave the screen during a move through the list.
- A book is opened from the Reading List in one way, `open(_:readFromReadingList:readingListRequests:)`.
  - A row at the Reading List asks by the Mac's rule (`ReadingListOpenRequests.marksOpens(in:libraryIsMoving:)`, through `open(_:shownAt:readingListRequests:)`).
  - The reopening at launch asks for a book that was read from the list when the app left.
  - A Play from the lock screen or a headset that wakes the ended app (`togglePlayPauseFromAnywhere()`) asks too, for a book that was read from the list when the app left.
  - `reopenBookHeard(readingListRequests:)` asks after the system's media services were reset, when `PhoneAudioSession` has the book heard closed and opened again.
  - A book the session refuses leaves no request behind.
- `leaveReader()`, Back, closes a book that has not played, moved, or been read, as one opened by mistake.
  Two such books stay open:
  - one about to play (`isAboutToPlay(_:)`): a press of Play waits for its load, or a request to play it waits, as after "Starting: Dune";
  - one a running sleep timer goes with (`ReaderViewModel.carriesSleepTimerOnAMove`), with no book open behind it, since closing the reader that owns the phone's one timer stops it without a word.
- `leaveReader()` also closes a book that has ended and waits only for its reader to go, unless something is left to hear in it (`ReaderViewModel.hasNothingLeftToHear`):
  - an episode whose download is due (`FeedCenter.downloadIsDue(ofBook:)`, B206), which the sweep then deletes, while VoiceOver follows the episode to the row it takes (`PhoneFeedFocusRequest.heir(in:)`);
  - a book that the Reading List is to drop (`LibraryViewModel.finishedBooksAwaitingRelease`, B216).
- iOS often ends the app with its readers open, so the books still to leave the Reading List are kept for the next launch (`phone.finishedInReadingList`).
  `releaseFinishedBooksLeftOpen()` drops there each one that the launch doesn't open again.
- After such a closing, Play from anywhere goes on with the list's next book (`nextInReadingList`), since the finished one, off the list, would follow its own end rule.
- A feed's or folder's Open the next book in, and the global one, change nothing here: for a reader that cannot switch its window, `NextBookWindowRule.action` always answers `.openANewWindow`, which is the notification, and the session shows the book in place.
- `PhoneListeningFlowTests` cover each of these on the Mac's test host, with a load a test can hold for the cases that turn on a book still loading.

### The sleep timer and the other open book
<!-- id: phone-session-sleep-timer; keys: B68, B148, B414, WaitingPlay, settleSleepTimer, claimPlayback, fade, interruption; src: TextMouth/Phone/PhoneSession.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Platform/iOS/Views/Reader/PhoneSleepTimerSheet.swift, TextMouth/ViewModels/ReaderViewModel+SleepTimerHandOver.swift, TextMouth/ViewModels/ReaderViewModel+Playback.swift, TextMouth/ViewModels/ReaderViewModel+WhereAmI.swift, TextMouth/Services/SleepTimerService.swift, TextMouth/Services/ReaderAutoplayRequests.swift, TextMouth/Phone/PhoneAudioEventPolicy.swift, TextMouth/Platform/iOS/Services/PhoneAudioSession.swift, TextMouthProductionTests/PhoneSessionTests.swift, TextMouthProductionTests/WhereAmIAnnouncementEndTests.swift, TextMouthiOSTests/PhoneSheetFarewellTests.swift -->

The listener sets a timer for their listening, not for one book, so the phone's one timer goes with the book heard (B68).

- A book's start takes the timer from the other reader before anything sounds (`ReaderViewModel.claimPlayback()`).
  A timer that fades out ends there instead, and VoiceOver hears `SleepTimerHandOverWording.fadeEndedByTheMove`.
  Remote Play calls `ReaderViewModel.pauseOtherReadersForPlayback` before the old book's pause ends the fade, so the same announcement runs once.
- A reader that closes while the other stays leaves its timer to that one (`close(_:leavingTimerTo:)`), halted unless that book plays.
- `PhoneSession.play()` is the timer's own play, for its sheet, Reset Timer, and a shake.
  A book still to load (`ReaderViewModel.isYetToLoad`) plays once it has loaded (B148).
  Until then `settleSleepTimer(of:)` leaves the timer with the book behind, or halts it with none behind.
  It does the same for a finished book, whose Play may only say so, and for one the system lets start nothing, as during a call.
- `PhoneReaderModel.actionForCurrentTimer` remembers `SleepTimerService.generation` while VoiceOver speaks.
  `canPlayForSleepTimer` checks the same timer still runs for this reader and has yet to fade.
  On a locked iPhone, the AirPods restart speaks in the book's voice.
  `playHeldByWhereAmI` keeps the generation through the end sound, as it does on the Mac for a timer set during Where Am I.
  If the listener pressed Play separately, that request stands even after cancellation or replacement.
  A book paused for the announcement resumes.
- A play that waits for a load is a `WaitingPlay` (`playWhenLoaded`), the listener's own or the timer's (`goesWithTimer`).
  - It lapses after 20 minutes (`ReaderAutoplayRequest.longestWaitForABook`) or when a timer runs out or begins to fade after it.
    A timer's Play also lapses when its generation changes, even for a new timer of the same length.
  - It is dropped as a download ends without the book (`ReaderCloudPhase.endsTheOpening`), as another book is opened or moved to, as a recording begins (`dropWaitingPlays()`), and on Back from the password panel.
    Back from a book that loads keeps it (`isAboutToPlay(_:)`).
- An interruption during a fade pauses the book, which ends the timer, and its end doesn't play the book on (`PhoneAudioEventPolicy.respond(to:bookCountsAsPlaying:readerID:isFadingToSleep:)`).
- After a reset of the media services the timer goes on with the reopened book, halted until it plays (`reopenBookHeard(readingListRequests:)`).

## Shortcuts and Go To during loading
<!-- id: phone-reader-loading-commands; keys: B447, B452, loading, Jump, Go To, K, shortcuts; src: TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Platform/iOS/App/PhoneShortcuts.swift, TextMouth/Phone/PhoneGoToModel.swift, TextMouth/Platform/iOS/Views/Reader/PhoneGoToSheet.swift, TextMouthProductionTests/PhoneGoToModelTests.swift, TextMouthiOSTests/PhoneMediaCommandsTests.swift -->

While an unlocked local book loads, `readerHandler` accepts `PhoneShortcuts.common` and `.goToPage`.
Play / Pause toggles the session's waiting Play.
Speak Import Progress, Speak Download Progress and Sync Now need no book text.

Go To opens with blank fields when the place is still unknown.
`PhoneGoToModel` remembers the reader ID and the field submitted, whose text stays in the sheet.
The sheet retries once on the main queue after `isLoading` changes to false.
The sheet validates a field that opened blank even when it stays blank.
Zero percent or a time of 0:00 requests the beginning of the book.
An edit, Cancel or dismissal withdraws the jump.

## Search in Book
<!-- id: search-book; keys: reader controls, control grid, VoiceOver order, openSearch, gridRows; src: TextMouth/Phone/PhoneReaderState.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Phone/PhoneBookSearch.swift, TextMouth/Phone/PhoneLaunchRequest.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/ViewModels/ReaderViewModel+Bookmarks.swift, TextMouthProductionTests/PhoneReaderControlsTests.swift -->

- `PhoneReaderControl.searchInBook` is the first item of Book Actions (`PhoneReaderControl.bookActionItems`), not a control of the grid.
  Its label is "Search in Book", the Mac's command (`ShortcutAction.searchInBook.title`), and its hint is "Opens a search of the book's text."
  (`PhoneBookSearchVocabulary`).
  It opens `PhoneReaderSheet.search`.
- `PhoneReaderModel.openSearch()` decides whether it opens, and returns true only when the book has text to search (`ReaderViewModel.canSearchText`).
  - While the book loads, it says "Loading TITLE" with medium priority and opens nothing.
  - For an audiobook with no transcript text, it says why, in the Mac's words (`ReaderViewModel.announceNoTextToSearch`), and opens nothing.
  - For a text book that failed to load, it says nothing: that screen shows the failure in place of the controls.
- The grid's rows are listed under Moves to another book, in [The iPhone reader's controls](platforms-phone-reader.md).
  `testTheGridRowsKeepOrderAndPairs` pins their order, at most three to a row, Add bookmark, Bookmarks, and Headings together, each pair of moves in a row of its own, and Show text as last.

### The search sheet and its typing pause
<!-- id: search-sheet-typing-pause; keys: debounce, typing pause, Braille Screen Input, BookSearchModel, status line, regular expression; src: TextMouth/Platform/iOS/Views/Reader/PhoneSearchSheet.swift, TextMouth/Phone/PhoneBookSearch.swift, TextMouth/ViewModels/BookSearchModel.swift, TextMouth/Views/Reader/BookSearchView.swift, TextMouth/Search/BookSearchWording.swift, TextMouth/Search/BookSearchEngine.swift, TextMouth/Models/BookSearchTiming.swift, TextMouthProductionTests/PhoneBookSearchTests.swift, TextMouthProductionTests/BookSearchModelTests.swift -->

- The sheet is `PhoneSearchSheet` (`Platform/iOS/Views/Reader/`), thin over `PhoneBookSearchSource` and over the Mac's `BookSearchModel` and `BookSearchEngine`.
  - VoiceOver's order is the title, Back to Book, the field, the status line, the Match Case switch, the regular-expression switch, Display for a text book, a "Search results" heading, and then the results.
    In a transcript a typed time puts the sentence heard then first, followed by the text matches in book order.
    Match Case is bound to `BookSearchModel.matchCase`, with the Mac's label and hint (`BookSearchWording.matchCaseLabel`, `matchCaseHint`).
  - The Mac's words are shared through `BookSearchWording` (`Search/BookSearchWording.swift`): the field's label "Search text" and its two hints, the switch's label "Use regular expression" and its hint, the "Search results" label, and Back to Book's hint "Close search and return to the book".
    The Mac's sheet reads them from there too, with the values unchanged.
  - Only what the phone adds is in `PhoneBookSearchVocabulary`: the button's hint, a result row's hint "Goes to this result."
    (the Mac's "Activate to navigate to this result" names a gesture), and the typing pause.
  - Both apps show `BookSearchDisplayPicker` for a text book and keep its choice in `BookSearchModel.displayMode` until the sheet closes.
    There is no clear-search button.
  - The sheet marks Search text as its [opening control](state/voiceover-landing.md#where-voiceover-lands).
    The field asks for the keyboard once, as soon as the sheet is in the window, even with VoiceOver off.
    Waiting until the animation ends can start the keyboard while VoiceOver is already moving from the title to the field.
  - The field turns off capital letters and correction, so the listener's text goes in as typed.
- A search waits for typing to pause for one second (`PhoneBookSearchVocabulary.typingPause`), as the Library's search does, so that a listener typing with a braille display or Braille Screen Input is not told "No matches" between letters.
  The Mac waits a quarter second.
  - `BookSearchModel` has a `debounceInterval` parameter for it, `init(corpus:debounceInterval:announce:)`.
    `BookSearchModel.debounceInterval` is the default, 250 milliseconds, so the Mac's one call passes none and behaves as before.
  - `PhoneBookSearchSource.makeModel(typingPause:announce:)` takes the phone's second unless a test gives a shorter pause.
  - `testNothingIsSaidUntilTypingHasPausedForASecond` holds the second itself, and that no result, no count and no other status comes before it has passed.
  - Each completed search says its status once, with low priority (`PhoneAnnouncer`), so typing is never cut off.
    The status line holds the same words for anyone who flicks to it.

### Going to a result, and the phone's words
<!-- id: going-result-phone-words; keys: transcript jump, Return place, farewell, noTextToSearch, announceNoTextToSearch, isTranscribable; src: TextMouth/Services/VoiceOverAnnouncer.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderSheetContent.swift, TextMouthiOSTests/PhoneSheetFarewellTests.swift, TextMouth/ViewModels/ReaderViewModel+Bookmarks.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Views/Reader/BookSearchView.swift, TextMouth/Search/BookSearchWording.swift, TextMouth/Platform/iOS/Views/Reader/PhoneSearchSheet.swift, TextMouthProductionTests/PhoneReaderModelTests.swift -->

- A result goes to its place with `ReaderViewModel.goToSearchResult(chapterIndex:characterOffset:inTranscript:)`, which the Mac's sheet now calls too, so one place decides the move.
  A transcript's result moves the audio to the start of the sentence holding the match, and any other book's moves the place to the match.
  - The Return place is kept, the sheet closes, and the session counts the book as opened (`PhoneReaderModel.noteJumped`).
  - What the jump says is collected and said after the sheet has closed (`PhoneSheetFarewell`).
    A transcript jump says "Moved to TIME, HEADING."
    (`BookSearchWording.movedTo(time:location:)`), and a text book's jump says nothing beyond what the reader says, as on the Mac.
    It plays on from the result if Auto-play after navigation is on.
  - Back to Book, and the sheet disappearing any other way, stop a search still running (`cancelSearch()`), so nothing is said for a sheet that is gone.
- `PhoneSheetFarewell.say` joins a sheet's sentences into one announcement.
  When playback is waiting, `PhoneAnnouncementWait` watches for VoiceOver to finish those exact words.
  The book it is asked to start, after the Sleep Timer or a Magic Tap, starts at that finish or at an interruption, or after `PhoneSleepTimerModel.longestWaitBeforePlaying` (four seconds), whichever comes first.
  Without VoiceOver, or with nothing to say, it starts at once.
- For an audiobook with no transcript text to search, `openSearch()` keeps the sheet closed and says why through `ReaderViewModel.announceNoTextToSearch(hasTranscript:isPhone:)`, with `isPhone` true.
  - One with no transcript hears "TITLE has no transcript to search.", and then "Transcribe it first, with Transcribe Audio in Book Actions."
    The Mac's words name Transcribe Audio alone, and on both apps a book outside a package of its own (`LibraryAudioCommand.isTranscribable`) is told of no command.
  - A stale transcript hears its reason and "Transcribe it again, then search the new transcript." on both apps.
  - An edited transcript whose text is held back hears the edit's reason and what was kept of it (`TranscriptTextWithheld.editHeld`).
  - Two tests in `PhoneReaderModelTests` pin the words of both apps.

### Closing one reader, and where tests are
<!-- id: closing-one-reader-where-tests; keys: closeBook, Remove from Library, Now Playing, leaveReader, testing; src: TextMouth/Phone/PhoneSession.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouthProductionTests/PhoneSessionTests.swift, TextMouth/Phone/PhoneAppModel.swift, TextMouth/ViewModels/LibraryViewModel+Feeds.swift -->

- `PhoneSession.closeBook(id:)` closes only that book's reader.
  A book on screen with another behind it hands the screen to the one behind, as Back does (`leaveReader`), and a book that is not open does nothing.
  The Library's Remove and the feeds' deletions ask for it through `LibraryViewModel.readerCloser`, so another open book plays on.
  `PhoneAppModel` sets that closer over the session's, since the reader's screen must go with its reader.
  - `PhoneSessionTests` pin four cases: the book behind, the book on screen, the only book, and a book not open.
  - The on-screen case also checks which reader Now Playing follows, but with only two readers it passes with or without the hand-over, so it does not prove it.
    A third reader would.
- How the session shows the next book in place, and which books Back leaves open, is under The session's move to another book in place, in [The iPhone reader's controls](platforms-phone-reader.md).
- The tests are in [Testing the iPhone app](../developer/testing-iphone.md).
