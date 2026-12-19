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
<!-- id: phone-book-actions-timer; keys: FR54, FR55, Book Actions, Sleep Timer, Reset Timer, skips, focusTarget, playRow; src: TextMouth/Phone/PhoneReaderState.swift, TextMouth/Models/BookContentMode.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhoneControlDescription.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Phone/PhoneSleepTimerWatcher.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Platform/iOS/Views/Reader/PhoneControl.swift, TextMouth/Phone/PhoneSession.swift, TextMouth/Platform/iOS/App/MagicTapWindow.swift, TextMouthProductionTests/PhoneReaderControlsTests.swift, TextMouthProductionTests/PhoneReaderModelTests.swift; status: incomplete; issues: FU67 -->

- Play's row is Skip backward, Play, Skip forward (`PhoneReaderControl.playRow`), left to right and in VoiceOver's order.
  - Play is adjustable (`PhoneControlAdjustment.move`: up moves forward by the navigation unit, down back) and offers no actions.
  - The skips are hidden from VoiceOver only while Settings' "Hide skip buttons from VoiceOver" is on, which it is not by default (`isHiddenFromVoiceOver(hidingSkips:)`, `voiceOverOrder`).
    They stay for touch, Voice Control, Switch Control, and the shortcuts.
- Previous Heading and Next Heading are gone for everyone, since Play adjusted by the heading unit makes their moves.
- Book Actions (`PhoneReaderControl.bookActions`) is a menu button at the end of the last row of the grid, holding `bookActionItems`: Search in Book, Sleep Timer, Voice, Book Info, and Export this book.
  - `PhoneReaderControls` gives Book Info a hint from `PhoneReaderState.hasReadOnlyBookInfo`, "Show book information" for an item in its feed and "Edit book metadata" otherwise, but each menu item is a `UIAction` made from its label alone, so VoiceOver never says the hint.
  - `PhoneControl.setMenuItems` makes the items as the menu opens, and each opens its sheet; the menu is the iPhone's counterpart of the Mac's toolbar.
  - Focus returns to Book Actions as the sheet closes, since the item's own button isn't on screen.
  - Speak Info and Speak Full Info (FR86) end the menu for every book, after FR84's Edit Text… and Edit Manifest… (`PhoneBookEditCommand.menuItems(for:)`), and are the button's custom actions (`PhoneControlAction.spokenInfo`), which go to `PhoneReaderModel.speakInfo(_:now:)`.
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
  - `MagicTapWindow.motionEnded` takes the shake wherever a book is open and the app is in front; UIKit tells no app in the background, and nothing polls the motion sensors.
  - Settings' "Shake to restart the timer" turns it off, and it is on by default.
- Book content's height is Settings' Short, Medium, or Tall (`PhoneBookContentHeight`: 6, 12, or 18 lines, Medium by default), never more than `PhoneReaderControls.bookContentShareOfScreen` of the screen, so Play shows below it.
- Show text as (FR78) is the last control, `PhoneReaderControl.showTextAs`, in the grid's last row, a row of its own after the moves to another book (below), so no other control moved to make room.
  Its value is `BookContentWording.value(for:)` of `PhoneReaderState.textShownAs` (Plain text for an audiobook), its hint `showTextAsHint`.
  - `PhoneReaderModel.showTextTheNextWay` sets `SettingsViewModel.bookContentMode` to `BookContentMode.next` and says the new name a moment later, since VoiceOver reads nothing after an activation; an audiobook's stays plain, and it says "Plain text".
  - `PhoneReaderControl.screen(timerRuns:textHidden:)` leaves Book content out while the text is hidden, and the button stays, so VoiceOver stays on it.
  - `PhoneReaderControls.textShown` turns formatted into plain while the book loads or is locked: the web view would show nothing, and a locked book's password panel needs no empty page under it.
- Go to Spoken Passage (`PhoneBookActionCommand.goToSpokenPassage`), offered for a text book, follows Export this book in Book Actions as the first command that opens no sheet (`PhoneReaderView.bookActionsMenu`), and goes to `ReaderViewModel.goToSpokenPassage`, as the Mac's Navigate menu does.
  `PhoneReaderModel.goToSpokenPassage` waits `PhoneFocusPolicy.screenChangedDelay` (0.35 seconds) first, for the same book: a layout change asked for while the menu closes loses to the system's return of focus to the menu's button (`PhoneFocusRequests`).
  In plain text or Hidden it says "Go to Spoken Passage works in formatted text."
- The magic tap, VoiceOver's two-finger double tap, reaches `PhoneSession.performMagicTap` (FR78), from `MagicTapWindow` and `TextMouthAppDelegate`, after the recording screen and the audio editor have had their turn.
  - With nothing audible (`audible`, the reader heard now, the one listened to behind the book on screen first), a loaded reader on screen, and Play from VoiceOver's place on, it plays from the paragraph VoiceOver is on (`ReaderViewModel.playFromVoiceOverPlace()`).
    It plays by Listen from Here's way in (`PhoneReaderModel.listen`), so the book counts as opened.
  - At any other time it is `togglePlayPauseFromAnywhere()`: it pauses what is audible, or plays the book on screen or the book in reach.
  - Only the gesture asks, since it is made wherever VoiceOver is; the remote commands, the lock screen, and the Library's Play button play as before.
- Go To's value is the page at the place and the time there (`goToValue`: "Page 112 of 300, 1:02:03"), read when VoiceOver asks and never announced as it changes.

## Moves to another book
<!-- id: phone-reader-book-moves; keys: FR88, Next in Folder, Previous in Folder, Next in Reading List, PhoneBookMove, gridRows, readFromReadingList, noteMoveBegan; src: TextMouth/Phone/PhoneReaderState.swift, TextMouth/Phone/PhoneReaderControls.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouth/Phone/PhoneReaderSnapshot.swift, TextMouth/Phone/PhoneSession.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/ViewModels/ReaderViewModel+BookMoves.swift, TextMouthProductionTests/PhoneReaderControlsTests.swift, TextMouthProductionTests/PhoneListeningFlowTests.swift, TextMouthiOSUITests/ListeningFlowUITests.swift -->

- The grid under Play is `PhoneReaderControl.gridRows(readFromReadingList:)`, row by row:
  - Where Am I?, Navigation unit, Speed;
  - Add bookmark, Bookmarks, Headings;
  - Go To, Return, Book Actions;
  - Previous in Folder, Next in Folder;
  - Previous in Reading List, Next in Reading List, only for a book read from the Reading List;
  - Show text as.
- `grid(readFromReadingList:)` is the rows' concatenation, so VoiceOver's order is the same at the largest text sizes, where `PhoneReaderView` draws one control to a row.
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
  - `reopenBookHeard(readingListRequests:)` asks after the system's media services were reset, when `PhoneAudioSession` has the book heard closed and opened again.
  - A book the session refuses leaves no request behind.
- `leaveReader()`, Back, closes a book that has not played, moved, or been read, as one opened by mistake.
  Two such books stay open:
  - one about to play (`isAboutToPlay(_:)`): a press of Play waits for its load, or a request to play it waits, as after "Starting: Dune";
  - one a running sleep timer goes with (`ReaderViewModel.carriesSleepTimerOnAMove`), since closing the reader that owns the phone's one timer stops it without a word.
- A feed's or folder's Open the next book in, and the global one, change nothing here: for a reader that cannot switch its window, `NextBookWindowRule.action` always answers `.openANewWindow`, which is the notification, and the session shows the book in place.
- `PhoneListeningFlowTests` cover each of these on the Mac's test host, with a load a test can hold for the cases that turn on a book still loading.
