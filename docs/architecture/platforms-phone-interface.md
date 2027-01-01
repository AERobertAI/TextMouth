# The iPhone interface: announcements, text, sheets, and search
<!-- id: phone-interface; keys: iPhone interface, VoiceOver, sheets, phone policies; src:  -->

Part of [TextMouth's architecture](../../ARCHITECTURE.md).

## The announcement priorities on iOS
<!-- id: announcement-priorities-ios; keys: UIAccessibility.post, announcement, speech priority, interrupt, queued speech; src: TextMouth/Services/VoiceOverAnnouncer.swift, TextMouth/Platform/iOS/Services/NSAccessibilityPriorityLevel+iOS.swift, TextMouth/Phone/PhoneAnnouncer.swift, TextMouth/Phone/VoiceOverAnnouncer+Collecting.swift, TextMouth/Phone/PhoneMoveFeedback.swift, TextMouthProductionTests/VoiceOverAnnouncerTests.swift -->

- Apple's header (`UIAccessibilityConstants.h`) says the default priority interrupts existing speech but can itself be interrupted.
  It says the low priority is queued and spoken after other speech has finished.
  - The first draft had these reversed, so every shared high or medium word cut off what VoiceOver was saying.
- `VoiceOverAnnouncer.postThroughAccessibility` now maps the shared priorities on iOS this way:
  - High uses the default and can interrupt.
  - Medium and low wait behind speech.
- iOS's own high priority cannot be interrupted once started.
  The shared announcer never posts it.
  `PhoneAnnouncer.important` posts it by a path of its own (`VoiceOverAnnouncer.postToVoiceOver`).
  - In a process hosting tests, `important` goes through the announcer's poster at high priority, so a test reads it.
- `PhoneAnnouncer` is what the phone's own code says to VoiceOver:
  - `say` posts at low, after a delay of 0.15 seconds, so the words follow VoiceOver's own speech about what just changed.
  - `joined` runs several messages into one announcement.
    It adds a full stop to a message that ends in no sentence mark, so the voice pauses, and it returns a lone message as it is.
  - `say(inOrder:)` says a run of messages as one announcement, because a run posted one by one would cut each other off.
  - `combined` joins announcements posted together into one, at the highest priority among them.
  - `important` interrupts at once.
- `VoiceOverAnnouncer.collectingAnnouncements(during:)` returns what a synchronous call announced, instead of posting it.
  A move uses it to sort what it says (`PhoneMoveFeedback`) before anything is heard.
- Words that should follow VoiceOver's speech go through `say`: the sheets' farewell words and a folder's arrival words.
- `ImportProgress.announceUnasked(_:)` posts progress and results at low priority on the iPhone and medium on the Mac.
  Even a low-priority announcement can be cut off by another or by VoiceOver landing on a screen after a sheet closes.
  `AnnouncementResults` serializes results across screens because a completion identifies speech by its words alone.
  A repeated request counts once while current, including an import waiting for the listener.
  A confirmation from a closed screen cannot silence the same words on a later visit.
  It retries an interrupted sentence only while current and drops a result after a minute.
  An import's words never expire: they wait until the listener is back and no book plays or recording runs (FU52, [Telling how an import ended](state/imports.md#telling-how-an-import-ended)).
  Progress and results check playback and recording before posting (`VoiceOverAnnouncer.audioIsBusy`), and a book that Where Am I? paused and will play on counts as playing.
  The start and quarter announcements get no retry.

## Book content: PhonePassagePolicy
<!-- id: phone-passage-policy; keys: page turn, Read All, causesPageTurn, Follow in Braille, Move VoiceOver to the spoken paragraph, Cover chapter, accessibilityScroll; src: TextMouth/Phone/PhonePassagePolicy.swift, TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift, TextMouth/Platform/iOS/Views/Reader/PhoneBookTextView.swift, TextMouth/ViewModels/ReaderViewModel+Playback.swift, TextMouthProductionTests/PhonePassagePolicyTests.swift, TextMouth/ViewModels/ReaderViewModel+Transcript.swift, TextMouth/Phone/PhoneReaderSnapshot.swift, TextMouthiOSTests/PhoneBookTextViewTests.swift -->

- The Mac's tests cover the plain type `PhonePassagePolicy`.
- `placeToShow(chapter:offset:chapterCount:hasWords:)` takes the passage from the reading place if its chapter has words (`ReaderViewModel.hasSpeakableText`).
  - At a silent chapter, such as a Project Gutenberg EPUB's cover image, it finds the next chapter with words, as Play does (`ReaderViewModel.nextSpeakableChapterIndex`).
  - With none ahead, it returns nil and Book content keeps its stand-in.
  - The Mac's Book content still shows nothing at such a chapter.
    Whether the Mac should do the same is an open question to the user.
- `passage(in:at:maximumLength:transcriptStart:)` begins at the sentence holding the place.
  - If 20,000 UTF-16 units would fall short, the passage starts at the place itself, or shows the chapter's ending for a place past the last word.
  - `Paging.turn` fits the next passage against the edge of the one shown and reads chapter texts lazily, skipping silent chapters.
  - It keeps just the chapter and range of each page, so reversing a turn returns the exact passage, even after a short page.
    `PhoneBookTextView.showPlace` starts a fresh run when the text follows the book again.
  - Breaks that would fill a page by themselves go with the words beside them.
    `Page.visibleText` leaves excess padding out of the text view and keeps the chapter indices for the highlight, the page's time and Listen from Here.
  - The Sentences rotor finds the sentence before as a skip back does (`ReaderViewModel.previousStart(in:before:by:)`), past a paragraph break too.
- `turnEffect(isPlaying:)` says what a page turn does.
  A page turn comes from the three-finger swipe or from VoiceOver's Read All.
  - Paused, it is `movesPlaceAndText`: the place moves to the new page, then the text shows it.
    Stopping Read All therefore leaves the place where the reading got to.
  - Playing, it is `movesTextOnly`: the book plays on where it is, and only the text moves.
- Read All works through the page-turn trait.
  - `PhoneBookTextView` adds `causesPageTurn` to its traits.
  - At the end of the passage, VoiceOver calls `accessibilityScroll(.next)` and reads on from the next passage.
  - At the book's end the scroll returns false, which ends the reading.
- `changesPassage(on:hasFocus:isPlaying:followsInBraille:)` decides when the text changes.
  A focused text view must not change under a reader, in speech or in braille.
  - A move made while the book plays does not swap the text under a reader who has focus on it, unless Move VoiceOver to the spoken paragraph (once Follow in Braille) is on; both kinds of text read it from `FormattedTextFollowPolicy.movesVoiceOverPreference`.
    Paused, a move always shows.
  - The ten-second tick follows the book only while it plays and Book content has no focus, or Move VoiceOver to the spoken paragraph is on.
  - A pause, and a text replaced while the book is open (edited, read again, or a transcript made, cleaned up, or deleted: `PhoneReaderSnapshot.textDigest`), change it only without focus.
    Until focus leaves, the pages and places are those of the text VoiceOver is in (`PhoneBookTextView.shownContent`).
    A text with no file of its own, as an unlocked book's, has an empty digest: its arrival still differs from the wait for the password.
  - The book loading, focus leaving, and the listener's own request always change it.
- An audiobook with a transcript shows the transcript, as on the Mac (`ReaderViewModel.shownText`).
  - Read All and Previous use `transcriptSentenceStart` to keep timed entries together where they fit.
    Through one long timed entry the page advances and the time stays the same.
  - Its place counts time, so a page turned and Listen from Here go to the time the sentence there was heard (`ReaderViewModel.cursor(atTextOffset:chapterIndex:of:in:)`).

### Book content as one element
<!-- id: phone-book-content-element; keys: one element, highlight, followInterval, tickPlan, height, SpokenSentencePolicy, touch scrolling; src: TextMouth/Platform/iOS/Views/Reader/PhoneBookTextView.swift, TextMouth/Phone/PhonePassagePolicy.swift, TextMouth/Services/SpokenSentencePolicy.swift, TextMouth/Phone/PhoneReaderControls.swift -->

- Book content is one accessibility element (FR48), so a swipe passes the whole text; its rotor still moves by line, word, and character.
  - Its timer ticks each second (`followInterval`), and `tickPlan` says what a tick does: it asks for the 10-second refresh when due, and it moves the highlight when the place has moved.
  - The highlight is the sentence at the place (`SpokenSentencePolicy.spokenSentence`), as a background color only: nothing is posted to VoiceOver and no focus moves.
  - `SpokenSentencePolicy.highlightFollows`: it moves, and the text scrolls to it, only while Book content has no focus (or Move VoiceOver to the spoken paragraph is on) and not for 5 quiet seconds (`SpokenSentencePolicy.touchQuietInterval`) after a finger scroll; the refresh waits then too.
  - `SpokenSentencePolicy` (`Services/SpokenSentencePolicy.swift`) holds `highlightFollows`, `isTouchScrolling`, `touchQuietInterval`, and `spokenSentence`, which the formatted text shares on both apps ([The formatted Book content](formatted-text.md)).
    They live outside `TextMouth/Phone/` because the Mac compiles that folder but must never reach it (`IOSBranchTests`).
  - While Show text as says Formatted text, `PhoneFormattedText` takes the plain text's place and height: the plain text is not drawn, so `PhonePassagePolicy`'s refresh and tick do not run.
  - The height is twelve lines at the text size, at most 55% of the reader's scrolling column (`PhoneReaderControls.bookContentHeight`), so Play stays on the first screen and a finger has something outside the text to scroll by.

## PhoneEscapePolicy
<!-- id: phone-escape-policy; keys: two-finger scrub, escape gesture, import question, navigation Back, search field; src: TextMouth/Phone/PhoneEscapePolicy.swift, TextMouth/Platform/iOS/Views/PhoneSheetButton.swift, TextMouth/Platform/iOS/App/MagicTapWindow.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/Views/Import/PhoneImportQuestionSheet.swift, TextMouthProductionTests/PhoneEscapePolicyTests.swift -->

- VoiceOver's escape gesture is the two-finger scrub.
  - The system already pops a pushed screen (the reader, a folder) through the navigation stack's Back.
  - It closes a sheet unless the sheet turned off its interactive dismissal.
- `phoneSheetEscape` takes one action for the scrub and a hardware keyboard's Escape.
  When leaving needs a question or stops work, put the modifier on the whole `NavigationStack` so a scrub on a toolbar button reaches it too.
  A view in the background, `PhoneSheetEscapeHost`, gives `MagicTapWindow` the action without taking keyboard or VoiceOver focus.
  The window holds these views weakly and asks only one in the front controller after its presentation has finished.
  A sheet or an alert above it keeps the key.
  Shared buttons use `phoneCancelButton` on the iPhone to keep Command-Period without a second binding for Escape.
  The reader's password panel uses the same rule even though it covers the reader without opening a sheet.
  Its modal trait is added before `phoneSheetEscape`: SwiftUI gives a trait added after it to the empty `PhoneSheetEscapeHost` too, and a snapshot of the screen in XCUITest then holds neither panel nor reader (B145).
  A choice sheet cancels without making a selection.
  Add from URL, Add Feed and Import OPML can cancel their work first even while a swipe cannot dismiss the sheet.
  The audio writer's progress sheet waits for the writer to finish.
  The same check protects the [screen's other keys](state/preferences-shortcuts.md#a-hardware-keyboard-on-iphone).
- The import question turns it off (`interactiveDismissDisabled(true)`), so only an answer settles it.
  A scrub on the question must leave it open.
- New from Text asks before Escape or a scrub discards nonblank text.
  Record keeps its close question and waits for a take that is starting, ending or being saved.
  The audio editor asks to close, and its markers sheet cancels an edit to a name before closing.
  Export gives both inputs to `escape()`, which stops the work even when its Close button would let it run.
- The Library handles Edit Mode first, then follows `PhoneEscapePolicy`.
  It returns one of three outcomes:
  - `clearSearch`, if the search field holds text, wherever the screen is.
    The field is emptied and focus goes to it.
  - `goBack`, if the screen is a folder's and no search is in progress.
  - `nothing`, at the top of the Library, which has nowhere to go back to.
- `PhoneLibraryView` attaches it as `.accessibilityAction(.escape)`.

## Error alert, Speech Stopped, preview pause
<!-- id: error-alert-speech-stopped-preview; keys: retry, refusal, Speech Stopped, Preview Voice, voice preview, pause sound; src: TextMouth/Phone/PhoneErrorAlertPlan.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderErrorAlert.swift, TextMouth/Platform/iOS/Views/Reader/PhoneSpeechRefusalSheet.swift, TextMouth/Phone/PhoneSpeechRefusalPresentation.swift, TextMouth/Models/SpeechRefusalReport.swift, TextMouth/Phone/PhonePreviewPause.swift, TextMouth/Services/VoicePreview.swift, TextMouth/Phone/PhoneSession.swift -->

- `PhoneErrorAlertPlan` decides what the error alert over the reader shows and does.
  It is the Mac's `ReaderViewModel.ErrorAlert`, with the Mac's buttons.
  - An error that can be retried gets "Retry", or "Try Again" for a chapter that could not be got from the cloud, and "Cancel".
  - An error that cannot be retried gets "OK" alone.
  - Every button closes the alert and forgets the error in the reader.
  - Retry then calls `retryAudioPlayback()` on the next turn of the main queue.
    A retry that fails again can then present a fresh alert, instead of having the closing alert clear its message.
  - `returnsFocusToPlay(errorAlertNow:)` is true only when no alert is showing once the alert has closed, so focus is never taken from a fresh alert.
  - `PhoneReaderErrorAlert` presents the alert from the session's snapshot (`snapshot.errorAlert`), which changes only when the alert comes or goes.
- The Speech Stopped sheet is `PhoneSpeechRefusalSheet`, over the Mac's `SpeechRefusalReport` and `SpeechRefusalWording`.
  - The summary is the Mac's, and names no device: "The speech engine refused to speak the text here, twice, so speech stopped.
    Play tries again from the same place."
  - The report's device heading is "This iPhone", and its system line starts "iOS:".
    `SpeechRefusalWording.deviceHeading(onPhone:)` and `systemLine(version:onPhone:)` choose between the devices, so the Mac's tests reach both.
  - The sheet has no Show Logs in Finder.
    VoiceOver's order is the heading with what happened, the Details text area, Copy Details, and Close in the toolbar.
  - `PhoneSpeechRefusalPresentation.shows` decides when it shows.
    A screen presents one sheet or alert at a time, so the report waits while a panel sheet, the error alert, or another alert is over the reader.
    It shows as the last of them closes.
- Preview Voice pauses a playing book.
  `PhonePreviewPause.pause` pauses each reader that plays, and returns a closure that plays on the readers it paused, or nil if none was playing.
  - The closure leaves alone a book that plays by then, because a second Play would only restart it.
  - `PhoneSession.pauseBookForPreview` gives it both readers, once each.
    It pauses without the pause sound, since the preview is about to speak.
  - `VoicePreview` asks `audioMayStart` first.
    It pauses the book only at the first of a run of previews, and resumes it once, when the last preview ends, is cancelled, is refused by the speech engine, or is stopped.
  - Settings and Book Settings both use it.

## PhoneFieldScrollView: a scrolling panel with a text field
<!-- id: phone-field-scroll-view; keys: ScrollView, keyboard freeze, List of one row, text field, FB22832280, KeyboardChainTests, KeyboardFreezeProbeTests, B145; src: TextMouth/Platform/iOS/Views/PhoneFieldScrollView.swift, TextMouth/Views/Protection/UnlockBookPanel.swift, TextMouth/Views/AudioEditor/AudioEditorCommandViews.swift, TextMouthiOSTests/KeyboardChainTests.swift, TextMouthiOSTests/KeyboardFreezeProbeTests.swift, Scripts/test/scroll_fields.py -->

A text field in a SwiftUI `ScrollView` can freeze the app for good as its keyboard opens, from iOS 26.2 on (B145, Apple's FB22832280).
As the keyboard opens, UIKit holds Core Animation's lock and asks each view around the field for its next responder; a `ScrollView` waits there for SwiftUI's lock, which the thread drawing SwiftUI's animations may hold while it waits for Core Animation's.

- On the iPhone the password panel and the audio editor's one-field questions (Go to Time, Insert Silence, Insert Chapter Marker) scroll in `PhoneFieldScrollView`, a plain list of one row, since a `List` or a `Form` answers at once.
  That ends the freeze, measured on GitHub's iOS 27.2 simulator (run 51002118131) with SwiftUI's lock taken at each new size of the keyboard's suggestion bar.
  A `ScrollView` froze at its first one in each of three tests, and the password panel met 114 without freezing.
  After VoiceOver lands on a control inside the row, the list scrolls that control into view above the keyboard.
  The panel listens to `UIAccessibility.elementFocusedNotification` and changes neither the keyboard's focus nor VoiceOver's.
- `make lint-tests` refuses a text field in a `ScrollView` in the iPhone's code, and `KeyboardChainTests` checks that the containers it lets pass never wait.
  It also fails when a `ScrollView` is no longer seen to wait, up to iOS 27.2, the newest one known to freeze.
- `KeyboardFreezeProbeTests` opens the password panel, a `List`, and a `Form` over and over, and, in three tests that should freeze, a `ScrollView`.
  At each new size of the keyboard's suggestion bar it takes SwiftUI's lock, and it counts how often UIKit then climbs from the field to the app.
  The audio editor's questions are `KeyboardChainTests`' alone: their keyboard never gave the bar a new size.
  It runs only for a request sent by hand with `"keyboard_probe"`, the seconds for each test (10 to 230).
  A freeze ends the test host, so it reads as a crashed test; the probe's lines begin with `KEYBOARDPROBE`.

## PhoneTextStyle: the phone's text at full contrast
<!-- id: phone-text-style; keys: contrast, accessibility audit, Dynamic Type, secondary gray, tint, PhoneTextColor; src: TextMouth/Platform/iOS/Views/PhoneTextStyle.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryRowViews.swift, TextMouthiOSTests/PhoneValueRowTests.swift -->

- `TextMouth/Platform/iOS/Views/PhoneTextStyle.swift` holds the colors of the phone's words in one place.
  - The reason is Apple's accessibility audit.
    It finds iOS's secondary gray only "nearly" enough contrast, and the tint a button draws its words in no better.
  - So the phone draws every word in the primary label color, and tells the kinds apart by font, weight, and position.
  - The Library did this first for its rows (`PhoneRowLines`).
    Settings, Headings, Go To, Sleep Timer, Bookmarks, Add to Library, Book Settings, and the choice sheet use the same style now, with no word changed.
- `PhoneTextColor` names three colors:
  - `secondary`, for captions, details, values, and section headings: the words a design would draw in gray.
  - `primary`, for the words of a button or of a row that is one, which iOS would draw in the tint.
    It is kept apart from `secondary` because a tint fails the audit on its own account, whatever is decided about gray.
  - `disabled`, for words that do nothing now.
    It is `Color.secondary`, the system's gray, so that a dimmed button or row still looks dimmed.
    Whether the audit lets a disabled control's text pass is unverified.
- Two view modifiers apply them: `phoneSecondaryText()` and `phonePrimaryText()`.
  Each draws the color while the control is enabled, and `disabled` while it is not, by reading the `isEnabled` environment value.
  - They name a color outright and not a hierarchical style, because inside a button the hierarchical styles take the button's tint.

### PhoneActionButton and PhoneValueRow
<!-- id: phone-action-button-value-row; keys: LabeledContent, ButtonRole, accessibility text size, VStack, stacking; src: TextMouth/Phone/PhoneBookInfoSave.swift, TextMouth/Views/Library/BookSettingsSheet.swift, TextMouth/Platform/iOS/Views/Library/PhoneBookDetailsEditor.swift, TextMouth/Platform/iOS/Views/PhoneTextStyle.swift, TextMouthiOSTests/PhoneValueRowTests.swift -->

- `BookFact` draws each detail in Book Settings as one `PhoneValueRow`, with the spoken value when it differs from the displayed one.
- `PhoneActionButton` is a `Button` whose plain words take `phonePrimaryText()`.
  Use it in place of `Button(title, action:)`.
  VoiceOver reads the same label.
  It takes an optional `ButtonRole`.
- `PhoneMenuRowLabel` is the label of every `Menu` that is a row of a list.
  A menu takes presses on its label alone, and VoiceOver presses the middle of the row, so the label is as wide as the row.
- `PhoneValueRow` shows a name and its value in place of `LabeledContent(name, value:)`, whose value iOS draws in gray.
  The name takes `primary` and the value `secondary`.
  - At the accessibility text sizes (`typeSize.isAccessibilitySize`) the value goes under the name, in a `VStack`.
    Side by side, the name broke in the middle of a word beside its value at the largest size ("Fade out duration" in Settings).
  - `PhoneValueRowTests` (`TextMouthiOSTests`, 3 tests) pins the stacking.
    It asks a hosting controller how tall the row is at a width of 300 points and compares that with the name's height, the 4-point gap, and the value's.
    At all five accessibility sizes the row must be the stacked height, to within 1.5 points, and at the seven ordinary sizes it must be shorter.
    Un-stacking the row fails it, and so does always stacking it.
    It was not run against an un-stacked row, and that `LabeledContent` lays out side by side outside a Form is inferred.

### Where the contrast choice stands
<!-- id: where-contrast-choice-stands; keys: humanQuestions, low vision, false positive, audit result, undo; src: TextMouth/Platform/iOS/Views/PhoneTextStyle.swift -->

- The spec has no section on contrast, so `PhoneTextStyle` cites its words on text sizes by their section names, and no longer by numbers: "The layout" of the reader ("At large text sizes, the grid becomes one column and the screen scrolls") and "A book's row" ("What's visible").
- Full contrast for all of the phone's text follows the recommended answer to question 2 of section 6 in `humanQuestions/2026-11-08.md`.
  The user has not answered.
  Until they do, the work follows the recommendation: yes, for people with low vision.
- To undo it, make one line say `static let secondary = Color.secondary` in `PhoneTextColor`.
  Button words stay at full contrast, since `primary` is a separate line.
- The contrast result: the audit's findings of contrast fell from about 50 to 2 on the sheets tested.
  Both remaining ones are on the first section header under the bar ("Voice" in Settings, "New Timer" in Sleep Timer).
  They are false positives, proven from the screenshots: the pixels over each header's frame are black (0, 0, 0) on (235 to 242, 235 to 242, 240 to 247), about 17 to 1.
  Nothing switched off cleared them (the header trait, sliders, switches, steppers, the field).
  The audit accepts them by the header's label and the contrast kind only (see [The audit and its accepted findings](../developer/testing-iphone-audit.md)).

## PhoneSheetButton: where a sheet's buttons go
<!-- id: phone-sheet-button; keys: toolbar, topBarTrailing, cancellationAction, confirmationAction, ToolbarContent, button order; src: TextMouth/Platform/iOS/Views/PhoneSheetButton.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderSheetContent.swift, TextMouth/Platform/iOS/Views/PhoneTextStyle.swift, TextMouth/Platform/iOS/Views/PhoneChoiceSheet.swift, TextMouth/Platform/iOS/Views/Library/PhoneBookDetailsEditor.swift, TextMouth/Platform/iOS/Views/Library/PhoneFolderSheetForm.swift, TextMouth/Platform/iOS/Views/Library/PhoneFolderDeleteSheet.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift, TextMouth/Platform/iOS/Views/Reader/PhoneSpeechRefusalSheet.swift, TextMouth/Platform/iOS/Views/Reader/PhoneGoToSheet.swift, TextMouth/Platform/iOS/Views/Reader/PhoneHeadingsSheet.swift, TextMouth/Platform/iOS/Views/Reader/PhoneSleepTimerSheet.swift, TextMouth/Views/Library/BookSettingsSheet.swift, TextMouth/Platform/iOS/Views/Reader/PhoneBookmarksSheet.swift -->

- `TextMouth/Platform/iOS/Views/PhoneSheetButton.swift` holds `PhoneSheetButtonPlacement` and `PhoneSheetButton`.
  Every sheet's Cancel, Close, Done, Save, and Back to Book comes from it, and no sheet places one itself.
  - The sheets: Book Settings, Edit Details, the choice sheet, both folder sheets (the form and Delete Folder), the stand-in sheet for a panel not built yet (`PhoneUnbuiltSheet`), Speech Stopped, Go To, Headings, Sleep Timer, Bookmarks, and Add to Library.
- `PhoneSheetButtonPlacement.placement` is the one place the placement is decided.
  It is `.topBarTrailing`.
  Changing it back is one line.
- A `PhoneSheetButton` is a `ToolbarContent`, used in a `.toolbar` in place of a `ToolbarItem` with a `Button`.
  It takes:
  - `title`, the button's words, drawn at full contrast through `PhoneActionButton`;
  - `label`, what VoiceOver and braille call it when that is not the title, and the title if none is given;
  - `hint`, which is none by default;
  - `isEnabled`, which is true by default, and a button that is not enabled is dimmed;
  - the `action`.
- The order is the title, then Cancel (or Close, or Done), then the confirming button.
  VoiceOver reads the title, then Cancel, then the confirm button, as the spec orders them.
  - A sheet lists its Cancel before its confirm button in its toolbar, and the trailing placement keeps that order.
  - The two folder sheets had Cancel before the title.
    They follow the spec now.
- Why not the system's places, `.cancellationAction` and `.confirmationAction`:
  - In the simulator's tests (iPhone 17, iOS 26), Book Information's and the choice sheet's Cancel were reported missing, though Go To's, in `.topBarTrailing`, was found.
  - A probe test put the buttons back in `.cancellationAction` and read the sheet's tree.
    The probe was removed in 0.4.3, with its test and its launch variable.
    `PhoneSheetButton.swift`'s comment keeps the history, and it is accurate.
    The buttons were never missing.
    They were ordinary buttons labeled "Cancel" and "Save", with no identifier, drawn as text pills 66 and 51 points wide, and not as an xmark or "Close".
  - What was wrong was their order.
    Those places are the bar's leading side, so the accessibility tree read "Cancel, Save, Book Information", with the buttons before the title.
    The tests read a sheet from its title on, so they found no Cancel after it.
    The earlier reports of a missing Cancel were an order problem.
  - Limit: the probe gave the buttons explicit labels, so the unlabeled case was not observed.
    This is written in the helper's comment.
- `PhoneSheetButtonPlacement` has no probe: no launch variable changes the placement, and `placement` is a computed property, `.topBarTrailing`, since `ToolbarItemPlacement` is not `Sendable` and a stored one is not concurrency-safe.
- This probe read the simulator's element tree.
  To check what a listener hears, use the [VoiceOver tests on GitHub](../developer/testing-voiceover.md).
- A `PhoneSliderRow` is one element as a whole, with its name, value and hint: a labeled row hidden beside its slider
  [stays a stop of its own](state/voiceover-behavior.md#lists-sliders-and-speed).

### Search in Book on the iPhone
<!-- id: search-in-book-iphone-link; keys: Search in Book; src: TextMouth/Platform/iOS/Views/Reader/PhoneSearchSheet.swift -->

Search in Book on the iPhone is in [The iPhone reader](platforms-phone-reader.md#search-in-book).

## The Export sheet
<!-- id: the-export-sheet; keys: PhoneExportSheet, PhoneExportOffer, PhoneBrailleExportRows, PhoneExportQuestion, PhoneExportFolder, Export this book, FR31, fileImporter; src: TextMouth/Platform/iOS/Views/Export/PhoneExportSheet.swift, TextMouth/Platform/iOS/Views/Export/PhoneBrailleExportRows.swift, TextMouth/Phone/PhoneExportOffer.swift, TextMouth/Phone/PhoneExportFolder.swift, TextMouth/Phone/PhoneExportQuestion.swift, TextMouth/Phone/PhoneLibraryOffer.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderSheetContent.swift, TextMouthiOSTests/PhoneExportSheetTests.swift, TextMouthiOSUITests/ExportUITests.swift -->

Export on the iPhone (FR31, phase 1) is the shared `BookExportModel` under a sheet of its own; the model's hooks, the delivery, and the memory check are in [Exports on the iPhone](state/exports-iphone.md).

- The Library opens Export from a book, a folder or the books checked in Edit Mode.
  In the reader, Export this book is in Book Actions.
- `PhoneExportSheet` is a `NavigationStack` over one `List`, its buttons placed by `PhoneSheetButton`.
  What it offers and says at each stage is decided in plain types the Mac's host tests: `PhoneExportOffer.kinds` (every kind), `Stage`, `content(stage:kindCount:)`, the `Bar`, the Stop row, the spoken audio and braille rows, `shareButton`, the card, and `folderRow(folderName:)`.
  The bar is Cancel, or Stop while exporting, or Close, then Export, called Share… while the list's first row, Share or save (FR72), says Share; Close takes Stop's place while the spoken audio file is made for a folder, and Export is dimmed while another export runs.
  Every word is the Mac's (`BookExportWording`), except the memory sentence (`PhoneExportWording`).
- When the choices load, [VoiceOver starts](state/voiceover-landing.md#where-voiceover-lands) on the first kind of file.
  Edit Mode leaves the opening to iOS.
  Closing a list of choices or the folder picker returns to its row.
  Closing the share sheet returns to the result for an export made for sharing, or to Share… for files already saved.
- When Close replaces Stop in the bar, the sheet asks for the Stop row.
  With VoiceOver on, the words saying the sheet can close wait for a landing on that row.
  If a focused row disappears, the request checks again which row has taken its place.
  A short export can finish while VoiceOver is on its way to the progress row.
- The folder row, drawn only for Save to a Folder, opens `fileImporter` for a folder, and `onCancellation` returns focus to the row, since a cancel never reaches `onCompletion`.
  `PhoneExportFolder.keep(_:in:)` keeps the choice (see [Exports on the iPhone](state/exports-iphone.md)).
- While an export runs the sheet has `interactiveDismissDisabled`.
  While the spoken audio file is made for a folder it may be dismissed, and then goes on as a card in the Library (see [Exports on the iPhone](state/exports-iphone.md)).
  The accessibility escape action, on the whole sheet and not the list, presses Stop while an export runs and otherwise closes the sheet.
  Every options choice (braille's and spoken audio's) is presented from the sheet's list, never from a row, since a row that scrolls away takes its presenter with it.
  The sheet stays open after an export ends and shows the model's `finishedWords`.
- `PhoneBrailleExportRows` draws the braille rows while BRF or PEF is chosen, over the writer's options through `TextExportOptionsEditing.brailleOptions`.
  The braille code is one choice row over the Braille setting's grouped list given `BrailleTableCatalog.exportCodes`, so print-only tables are offered.
  The cells and lines are steppers, each one adjustable element that says its value.
- `PhoneExportQuestion` is the iPhone's `ExportDeepChapterAlert`: an alert whose message says what each button does, since an iOS alert's buttons have no hints, with Export as Written the default and Cancel Export the cancel role.
- Tests:
  - on the Mac's host, `PhoneExportOfferTests`, `PhoneExportFolderTests`, `PhoneExportQuestionTests`, and `PhoneExportModelTests`;
  - in the iPhone's unit bundle, `PhoneExportSheetTests` and `PhoneBrailleExportOptionsTests`;
  - on GitHub, `ExportUITests` (see [Testing the iPhone app](../developer/testing-iphone.md)).

## What is left
<!-- id: what-left; keys: phase 1, typecheck-ios, hand check, bundle identifier, open items; src: TextMouth/Platform/PlatformApplication.swift, Makefile, Scripts/ios/typecheck.py, Scripts/ios/mac-projection.py, project.yml -->

- These are not done: the rotors on Play, Book content's language, and the Files drop folder.
  [The audit and its accepted findings](../developer/testing-iphone-audit.md) lists the audit findings that are still open.
- Phase 1 left these places empty or approximate, and the first run has not settled them:
  - physical keyboard behavior with Quick Nav and Full Keyboard Access (see [Hardware keyboard routing](state/preferences-shortcuts.md#a-hardware-keyboard-on-iphone)),
  - the window passed through shared code, which is nil on iOS, since `PlatformApplication` names no key or main window.
- The iOS app has a bundle identifier of its own, `com.textmouth.TextMouth.iOS`, so the question phase 0 left open is settled.
- Check gestures and speech on a phone where the GitHub tests cannot reproduce them.
- A change to shared code has a second check.
  Compile it for iOS with `make typecheck-ios`, and show it leaves the Mac as it was with `make mac-projection`, besides the hosted test suite, which tests the Mac only.
  Use the separate [test type-checks](../developer/testing-iphone.md) for the test bundles.
  Count the AppKit uses left by compiling, not by searching for `import AppKit`: SwiftUI brings AppKit's names in, and a file that imports it without using it shows no census error, so check strict mode or list the bare imports before calling the census done.

## What the iPhone's import refuses
<!-- id: iphone-import-refusals; keys: PhoneImportRefusal, undecodedSound, PhoneImportWording, tracksLeftOut, refuseConversion, copy protection; src: TextMouth/Phone/Parsers/PhoneImportRefusal.swift, TextMouth/Phone/PhoneImportRefusal+App.swift, TextMouth/Phone/PhoneImportWording.swift, TextMouth/Services/FileImportService+AudioConversion.swift -->

- `PhoneImportRefusal` gives the iPhone's reason and the next step.
  - `.missingTracks` explains [which files to choose together](state/imports.md#files-chosen-together-on-the-iphone).
    A WavPack correction file chosen alone has an error of its own on both apps (`LoneWavPackCorrection`).
  - `.indexFile` names Import Folder… for [a book's index](state/imports-index-files.md#what-choosing-an-index-file-does).
  - No audio is refused for its format: the iPhone converts in the app what only FFmpeg reads (FMT54), what the Mac hands to afconvert (FMT55, see [The audio the Mac hands to afconvert](state/imports-audio-ffmpeg.md#the-audio-the-mac-hands-to-afconvert)), and what TextMouth's own readers decode.
    `refuseConversion` throws only `FFmpegAudioConverter.Failure.copyProtected`, the Mac's own sentence, for a copy-protected file, under the conversion's step, before any file is converted.
  - `.undecodedSound` for a file of a format the Mac hands to afconvert whose codec FFmpeg does not decode, thrown by `FFmpegAudioConverter.convert`: the sentence every undecoded sound has, then the next step, naming the track.
  - `.macBrailleTable` for a braille book that needs one of a Mac's own tables that the iPhone's pack has no table of the same file name for, thrown by BrailleBookReader.markdown before anything is read.
    The iPhone reads other braille books itself, a Mac's `mac:<file>` with the pack's table of that name (see [The translator on the iPhone](state/imports-braille-tables.md#the-translator-on-the-iphone)).
- A folder, ZIP, or playlist leaves out a file named like one only FFmpeg reads whose bytes are of none, with the Mac's notice (`FFmpegImportWording.tracksLeftOutNotice`), and converts the rest.
  The iPhone's converter is never missing, so it leaves out no file for that.

## The index recovery sheet
<!-- id: phone-index-recovery-sheet; keys: Recovery Options, Last attempt, Continue Reading; src: TextMouth/Phone/PhoneIndexRecovery.swift, TextMouth/Platform/iOS/App/PhoneRootView.swift, TextMouth/Views/Library/LibraryIndexRecoveryViews.swift, TextMouth/Phone/PhoneAppModel.swift -->

`PhoneIndexRecoveryPresenter` presents the shared sheet over the root.
The phone names files without paths and omits Quit and Show Saved Copy in Finder.
iOS chooses opening focus.
A failed retry focuses Last attempt, a success the result.
Rebuild asks again because someone moving by buttons can miss the warning.
Continue Reading, a scrub or a swipe down leaves the Library banner available.
`indexRecoverySheetClosed` releases a waiting reader only after dismissal so its title and focus cannot interrupt recovery.

## Pasting a web address
<!-- id: phone-pasting-web-address; keys: Command-V, clipboard, Paste Web Address; src: TextMouth/Platform/iOS/App/MagicTapWindow.swift, TextMouth/Platform/iOS/App/PhoneShortcuts.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddFromURLSheet.swift -->

`MagicTapWindow` answers UIKit's Paste for the front Library list outside Edit Mode.
An editing field keeps Paste.
Checking availability reads no clipboard data.
Only a press asks for providers, and `rootIsInFront` guards [the reply](state/web-sources.md#a-web-address-becomes-a-book) against a sheet over the list.

## Library selection, history and views
<!-- id: phone-library-selection; keys: Edit Mode, Go Forward, view editor; src: TextMouth/Phone/PhoneLibraryEdit.swift, TextMouth/Phone/PhoneRoute.swift, TextMouth/Phone/PhoneLibraryChoices.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryEditBar.swift, TextMouth/Platform/iOS/Views/Settings/PhoneLibraryViews.swift, TextMouth/ViewModels/LibraryViewsSettingsActions.swift -->

`PhoneFolderHistory` follows folder pushes and pops only.
Going forward checks both ID and path so another folder at the same path cannot inherit a visit.
A reader or Search Library above the list leaves the checks intact.
`PhoneLibraryEdit` checks the selection again when a command runs, including the destination of a move and the reach of sync at removal.
Reading progress alone cannot invalidate a selection.
Export is offered for any checked books, those in the cloud too, since its sheet dims what isn't downloaded and names the books (B187).
It checks the selection once more before it writes or shares, through `BookExportModel`'s `checkSelection`.
A sync command runs only if `checkedCloudCommand` finds the same kind for the same books after the menu has closed.
`PhoneLibraryEdit.announceResult` says a command's result through `AnnouncementResults`, which says it again when it is cut off; over a playing book it says it once.
VoiceOver is on nothing for most of a second after a menu closes, and its landing cuts off or drops an answer, so both ways wait until it stands still (`VoiceOverAnnouncer.onceLanded`, B232).
`PhoneViewTarget` compares the definition and stored sort before using a menu command.
`PhoneViewDraft` also checks the target at save so an outdated editor cannot overwrite a newer choice.
