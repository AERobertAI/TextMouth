# Where VoiceOver lands as windows, screens and sheets open
<!-- id: voiceover-landing-state; keys: VoiceOver, first control, opening, closing, focus; src: TextMouth/Services/VoiceOverArrival.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## Where VoiceOver lands
<!-- id: voiceover-arrival; keys: B104, VoiceOverArrival, VoiceOverLanding, VoiceOverWait, focus return, sheet dismissal, window focus, retry; src: TextMouth/Services/VoiceOverArrival.swift, TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Platform/iOS/Views/VoiceOverFocus+iOS.swift, TextMouth/Platform/iOS/App/MagicTapWindow.swift, TextMouth/Phone/PhoneListFocus.swift, TextMouth/Platform/iOS/Views/PhoneListFocus+iOS.swift, TextMouth/Platform/iOS/Views/PhoneFocusRegistry.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Views/AudioEditor/AudioEditorFilterSheet.swift, TextMouth/Views/Reader/HeadingNavigatorView.swift, TextMouth/Views/Reader/SleepTimerView.swift -->

Both apps use `VoiceOverArrival` when a window, screen or sheet has a control for VoiceOver to start on or return to.
`VoiceOverLanding` watches one arrival per window on the Mac and one at a time on the iPhone.
A new arrival replaces the preceding one in that place.

- Wait for VoiceOver to land on its own.
  If it reaches the control, leave it there.
  If it lands elsewhere, ask it to move once.
  If VoiceOver was already in the window when the control appeared, act on its known position at once.
  On the Mac, ask at once too if what it stood on has gone, as the field of a bookmark's note has after Save (B240).
  With no landing, the usual limit is 1.5 seconds.
- On the iPhone, returns to reader controls and list rows and moves to a replacement row wait at most 350 milliseconds.
  The Library asks for its bar buttons as the sheet closes if VoiceOver is elsewhere.
  A row keeps its focus binding while the app listens, since clearing it could move VoiceOver off the row.
  Only a request clears the binding and sets it again a turn later.
  When a sheet opens on a row below the screen, the list can scroll the row into view before asking.
- If no landing on the control follows the request within 1.2 seconds on the Mac or 2 seconds on the iPhone, check focus again.
  Ask once more if still needed, then stop.
  The first landing elsewhere counts as the system's own even if it comes after an early request.
  A repeated landing there or a late title alone leaves the retry in place.
  A landing on another control ends the arrival.
- The debug log gets a VOICEOVER_NOT_FOLLOWED line as the second request is made, and another if VoiceOver isn't on the control as long after it (B240).
  See [Log tags: VoiceOver](logs.md#log-tags-voiceover).
- An import's question on the iPhone comes up right after another sheet or an alert, and VoiceOver can land twice: on the message, then on the title as the sheet finishes appearing.
  A landing on the message ends that arrival only once the first 1.5 seconds are over.
  The request comes 0.35 seconds after a landing on the title, as a request made at once was sometimes followed in silence.
- AppKit can give each landing on the same segment of a control a different object.
  Those objects compare equal, so the apps compare their `hash` values instead of object identities when deciding whether the listener moved.
  Different elements can share a hash.
- A click in the Mac window ends the wait, or a key that is not a shortcut, as does the window losing key status.
  AppKit calls the monitors of one event in an order that changes from launch to launch, and the monitor of shortcuts keeps the keys it uses from the others.
  So that monitor alone hears keys, and tells `VoiceOverLanding` of them: of each before it is read (`keyComes`), and of those that no shortcut took, or that press the button VoiceOver is on (`listenerActed`).
  The iPhone stops on a touch or key press it receives, a scroll event, a text change in a field or text view, or a move through one of the app's rotors.
  It also stops when the scene becomes inactive or VoiceOver turns off.
  It checks that the same window and presentation are still in front before moving.
  A gesture that VoiceOver handles itself may leave only a landing for the app to see.

## What VoiceOver says after a sheet closes
<!-- id: voiceover-sheet-confirmations; keys: SheetConfirmations, afterSheetCloses, delayed confirmation, B320; src: TextMouth/Services/VoiceOverAnnouncer.swift, TextMouth/Phone/PhoneLibraryRows.swift, TextMouth/Platform/iOS/Views/Library/PhoneLibraryView.swift, TextMouth/Phone/PhoneBookInfoSave.swift, TextMouth/Platform/iOS/Views/Library/PhoneBookDetailsEditor.swift, TextMouth/Platform/iOS/Views/Reader/PhoneReaderView.swift, TextMouth/Platform/macOS/Views/KeptCopiesSheet.swift, TextMouth/Platform/iOS/Views/Settings/PhoneSettingsView.swift -->

While [the announcer](../shared-helpers.md#voiceoverannouncer) waits for VoiceOver to land, the listener may close the window or leave the screen that asked.
`SheetConfirmations` checks for that change before speaking and on each iPhone retry.
Returning to the screen cannot revive an old confirmation.
Failures, omissions and removals still speak.

- On the iPhone, New Folder confirms in the Library or Move sheet that asked.
  Sort confirms while the same Library screen still shows that order.
  Edit Details confirms a save while the Book Settings that opened it is still on screen.
- Kept Copies on the Mac and Export Interface Text on the iPhone remember the visit before asking where to save.
- Subscriptions, items left by Move, Move to Library… and Delete Download all use the delay.
  Unsubscribe, Delete Episode, Delete Feed and the downloads section's Cancel use `afterSheetCloses` too.
  Cancel first returns focus to the list (REV13 items 1 and 3).

## What each app adds as VoiceOver lands
<!-- id: voiceover-arrival-by-app; keys: VoiceOverLanding, text field, keyboard, FR109, systemFocusOnArrival, KeptCopiesSheet; src: TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Platform/iOS/Views/VoiceOverFocus+iOS.swift, TextMouth/Services/KeyboardShortcutManager.swift, TextMouth/Platform/iOS/Views/PhoneChoiceSheet.swift, TextMouth/Platform/iOS/Services/PhoneImportCopier.swift, TextMouth/Platform/macOS/Views/KeptCopiesSheet.swift -->

On the Mac, a marked control that takes the keyboard gets it as VoiceOver is brought there ([below](#where-the-keyboard-leads-voiceover-on-the-mac)), or 0.5 seconds after VoiceOver has landed on it by itself.
VoiceOver drops what it was about to say when the keyboard moves while it is still arriving.
In the focus bench, Bookmarks and Search in Book were silent in all 80 openings in which the keyboard moved 0.1 to 0.15 seconds after the sheet came.
A move 0.1 seconds after the landing cut off a deleted bookmark's next row in 5 of 10, which VoiceOver then said again from its start.
A key or click before then gives the control the keyboard at once.
The shortcut monitor asks for this before it reads a key, so a letter typed as the sheet opens goes into the field, not to a shortcut of the window beneath.
If the listener moves VoiceOver elsewhere first, the keyboard stays where it is.
With VoiceOver off, the keyboard comes 0.15 seconds after the control.
A view gives its own way to take the keyboard, such as setting its focus state, and a marked view without one takes it through AppKit.
On the iPhone the same closure runs 0.15 seconds after the control appears, as the shared views always did.
A field that has the keyboard keeps it, since taking it again would select what was typed.
SwiftUI puts a text field's accessibility identifier on the field's cell, and AppKit puts a control's on the control, so `VoiceOverLanding` looks for the mark on both.

On the Mac, only a reader in front asks for Play, and only once VoiceOver has landed in its window.
In the focus bench on GitHub's Macs, VoiceOver followed all 305 requests made after its own landing and none of the 17 made before it.
The keyboard brings it there ([below](#where-the-keyboard-leads-voiceover-on-the-mac)).
With the keyboard on Play, the window remembers Play when a sheet closes (`windowRemembers`); without it VoiceOver went to Where Am I? there.
On the listener's own way to Play the app leaves the keyboard alone.
Before VoiceOver has come, a click, a key that is no shortcut's, Control-Tab into the text, or a keyboard taken elsewhere, as by Go to Percent's field, ends the wait.
Another shortcut, such as Space to play, leaves VoiceOver on its way to Play.
Until B241 the request went through SwiftUI's focus state, which gives Play the keyboard too, but had VoiceOver say "Play button 1 updated item" in 77 of 79 openings.
Nothing gives Play the keyboard without VoiceOver, or as a key is pressed while the book opens: that key is the reader's shortcut.
Space plays or pauses once wherever the keyboard is, since `KeyboardShortcutManager` takes the key before any button.
When Headings, the Sleep Timer, Bookmarks, Search in Book or [Book Settings](book-settings.md) closes, the reader tries to return VoiceOver to the control it left, or to Play if that control has gone.
`KeptCopiesSheet` asks to return VoiceOver to the Kept Copies button in Book Settings on close (`VoiceOverFocus(returnsVoiceOverOnClose: true)`), and asks nothing as it opens.
After a deletion there the words about it wait for VoiceOver's landing on the next copy (`afterArrival` of `markedElementAppeared`), at medium priority, so that they don't cut that copy's name off.
They are said even if the window closes meanwhile (`Course.goesWithWindow`), since the copy is gone.
After the last copy is deleted the button is gone, and VoiceOver is asked to go to the sheet's marked control, the voice or the audio speed (not measured with VoiceOver yet).
In Formatted Text, which has VoiceOver back by itself, nothing is asked ([how it is known](#voiceover-in-a-web-page)).
On the iPhone, `systemFocusOnArrival` leaves a sheet's opening to iOS, and only Edit Mode's Move and Export set it.
A list of choices (`PhoneChoiceSheet`) starts on the current one, scrolled into view first, and on iOS's own place when there is none.
Closing Add to Library asks for its button only if that button opened the sheet, nothing was chosen in it, the Library still shows, and no alert or question waits (FR109).
Another sheet that a shortcut opened while VoiceOver was on that button returns it nowhere (`PhoneLibraryFocus.sheetReturn`).
The audio editor's Filter sheet has a target only on the Mac, so iOS chooses where to start on the iPhone.

## Where the keyboard leads VoiceOver on the Mac
<!-- id: voiceover-keyboard-leads; keys: B240, B241, keyboardMayLead, bringKeyboard, enteredFromBeneath, window beneath, keyboardMover, Play button; src: TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouthProductionTests/VoiceOverLandingTests.swift -->

On the Mac the app brings VoiceOver to a control by the keyboard, not by a request, in three cases (`keyboardMayLead`).
VoiceOver follows the keyboard there and says the control as it comes, and a request is made only if it hasn't come 1.2 seconds after the keyboard moved, as is to be expected with its cursor tracking off (not measured).
Known limit: with VoiceOver's own Cursor Tracking off, the Library's Continue Listening is reached only by hand (1 of 20; 0.6.11: 0 of 19).

- In a sheet that VoiceOver entered from beneath, for as long as the sheet is open.
  It comes over the window under the sheet once the listener has moved it from Play to another control, where it sets the keyboard too.
  Then it ignored the app's requests in 49 of 49 sheets as they opened, though told its window (run 51522990301), and Current Heading's in 34 of 34 (run 51602777650).
  Why isn't known: the app posts the same notices for Play and for the button beside it.
  Without the wait below VoiceOver came without a word in 14 of 18 sheets; with it, it said the control once and whole in 210 of 211, and Current Heading's row in 39 of 40.
  In the two that failed, another program had taken VoiceOver before (all in run 51637923677).
- To Play (the window's marked control, `isMarked`), as a book opens or Control-Tab comes from the text, unless Play has the keyboard already.
  VoiceOver said "Play button" once in 34 of 34 (run 51637923677).
  Where the keyboard came to Play after a request instead, VoiceOver broke the words off and began again in 142 of 142 (run 51602777650).
- To a control that takes the keyboard anyway: a text field, a bookmark's row, and Current Heading's row.
  Where the keyboard came 0.5 seconds after a request instead, VoiceOver began Current Heading's row again in 5 of 5, and broke the name of Search in Book's field off in 11 of 30 (runs 51637923677 and 51655231354).
  Headings and the Sleep Timer take no keyboard as they open, and nothing broke off what VoiceOver said there after a request.

While VoiceOver is still coming into the window, the keyboard waits 0.5 seconds after its first landing there (`comingIn`); once VoiceOver is in it, as for Current Heading, it moves at once.
Any key or click in that time, a shortcut's too, leaves VoiceOver where it is; a field that takes the keyboard gets it with that key.
Play doesn't wait as a book opens.
Control-Tab out of the text does wait 0.5 seconds after the key.
Where Play got the keyboard in the turn in which Formatted Text lost it, VoiceOver went to the book's title 0.02 to 0.06 seconds later, and followed no request 1.2 seconds after that, 12 of 12.
With the wait it landed nowhere in between, and followed the keyboard to Play, 10 of 10 (both in `final-lead-order`).
In that half second a click or Control-Tab again ends the way to Play, and another key doesn't, unless it takes the keyboard elsewhere (`keyGoesOn`).
The listener counts as out of the text then (`isLeavingText`), so Control-Tab again goes back in, and a sheet that closes gives VoiceOver back to Play.
[Out of Plain Text](#out-of-plain-text-to-play) the same holds, until VoiceOver lands or the arrival ends (`isInside`).

VoiceOver hears only of a keyboard that moves, so where the control has it already, the window takes it for one turn of the main queue.
A slider doesn't say that it has the keyboard, so for a view its window is asked too (`hasKeyboard`): VoiceOver said an audiobook's speed in Book Settings after 0.9 seconds then (15 of 16; once after 2.5), and after 2.4 seconds without (58 of 58).
A key in that turn gives the control the keyboard first, and what it does there stands.
A field that is typed in keeps the keyboard, or its text would be selected, and is asked for.
A LongList keeps it, since it tells of its rows itself: after a Delete VoiceOver was on the next bookmark after 0.33 seconds without that turn and 0.43 with it, 20 of 20 in both (`final-keys` and `final-lead-long`).
A control that can't have the keyboard, such as a text, a progress bar or a dimmed button, is asked for in such a sheet after VoiceOver is told its window, as at every second request.
That doesn't help yet: in 22 of 22 sheets that start on a text VoiceOver stayed on Close (run 51602777650).
The window names the control as its focused element once the app has moved the keyboard there, so only a landing counts as VoiceOver's arrival then.

## Out of Plain Text to Play
<!-- id: voiceover-out-of-plain-text; keys: B249, B303, hidesText, HiddenPlace, accessibilityHidden, longestHiding, showHiddenPlaceSoon, Control-Tab; src: TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouthProductionTests/VoiceOverLandingTests.swift, TextMouthProductionTests/ReaderBookContentTests.swift -->

Plain Text never has the keyboard, so Play mostly has it already, and VoiceOver is asked for Play at once.
While it could see the text it stayed there, 35 of 35 in three ways to ask, so the text is hidden from it (`accessibilityHidden`) as it is asked (`hidesText`, B249).
So it was on Play after 0.3 to 0.4 seconds and said it once and whole, 54 of 54 (part `tabs-1`).
The text is back 0.5 seconds after VoiceOver's landing on Play, or on another control that the listener went on to, and VoiceOver said nothing of its return.
A second request that VoiceOver hasn't followed yet doesn't bring it back: it waits for the landing (`showHiddenPlaceSoon`, B303).
It is back at once with a click, Control-Tab into it again, a sheet, another window or another book, and after 1.5 seconds at the latest, by a timer that nothing cancels (`HiddenPlace`).
Each window hides its own text.
Where the keyboard was on another control, VoiceOver follows it to Play, 12 of 12, and nothing is hidden.

## Out of an open panel into Plain Text
<!-- id: voiceover-out-of-open-panel; keys: B355, hidesPanel, jumpPanelIsHidden, bringVoiceOverToPlainText, HiddenPlace, Control-Tab; src: TextMouth/Views/Reader/ReaderView.swift, TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouthProductionTests/GoToPageTests.swift, TextMouthProductionTests/VoiceOverLandingTests.swift -->

Control-Tab takes VoiceOver from the field of the percent, page or time panel into Plain Text, and the panel stays open.
A request alone did nothing: VoiceOver was in the field again 0.3 seconds later, 40 of 40, whether the keyboard had left it or not.
Nor did a second request 0.6 seconds later, one half a second after the keyboard had left, or word that the field had gone: 0 of 15 (part `tab-out-2`).

So the panel is hidden from VoiceOver as it is asked (`hidesPanel`, `jumpPanelIsHidden`), in the way of a text on the way to Play, and the keyboard leaves the field.
VoiceOver was in the text 0.5 seconds after the key and said it, 14 of 15; at the one other it had just called TextMouth "not responding".
A second Control-Tab led on to Play, 8 of 8, and Escape closed the panel and left VoiceOver in the text, 5 of 5.

## Back from the percent, page and time panels
<!-- id: voiceover-back-from-panels; keys: B291, B354, comeBack, WayBack, closePanel, jump-panel, wayToStay, keyboardIsInside; src: TextMouth/Views/Reader/ReaderView.swift, TextMouth/Views/Reader/ReaderJumpPanels.swift, TextMouth/Platform/macOS/Views/VoiceOverFocus.swift -->

The three panels (`JumpFieldPanel`) are drawn in the reader's own window, so no sheet's rule gives VoiceOver back.
As the panel's field goes, VoiceOver takes itself to the window's toolbar: 101 of 101 on GitHub's Mac.

- `BookInfoBar` keeps a way back (`WayBack`) from the moment a panel is asked for: into the book's text if VoiceOver is in it, or else to the element it is on, such as the panel's button, or Play as Go to Page's key is pressed.
- `closePanel(saying:)` goes that way as the panel closes: in Formatted Text to a paragraph (`returnIntoText(saying:)`, or `focusLastOrSpokenBlock()` without a jump), elsewhere by `comeBack(from:into:in:)` or `comeBack(from:to:in:)`.
  They ask at once, before VoiceOver leaves by itself: into Plain Text it followed in 34 of 34 after a key, and in 12 of 12 after its own press of Jump or Cancel.
  A turn after such a press SwiftUI has taken the panel away, and VoiceOver had gone to the window's title in 24 of 24.
  Asked after its landing on the toolbar it followed too, but had begun the window's title in 22 of 33.
  SwiftUI answers a press with no when it is asked for its elements in the middle of it, though the button has worked: a test expects that (`pressButton(named:in:saysYes:)`).
- A listener who has taken VoiceOver out of the open panel stays where they are (B354), by `wayToStay`.
  Where the keyboard has gone along, as to a button, nothing is asked.
  A text can't have the keyboard, which stays in the panel's field and takes VoiceOver along as that goes.
  So `closePanel` asks at once for what VoiceOver is on (`isOutside(_:in:)`, `keyboardIsInside(_:in:)`).
  VoiceOver stayed on the text in 4 of 4, by Escape and by Return, on the group "Playback controls" in 6 of 6, and elsewhere in 23 of 23; 0.6.15 lost the text in 3 of 3 and the group in 2 of 2 (`panel-outside`, `panel-outside-4`).
- VoiceOver lands on a text field's cell, and there alone SwiftUI puts the field's identifier, so `voiceOverLanded(on:)` notes that one too.

## Where a jump has led
<!-- id: voiceover-says-where-a-jump-led; keys: B343, plainTextSentence, sayingFirst, whenArrived, sentenceStay, onJump, collectingAnnouncements, Jumped to page; src: TextMouth/Views/Reader/ReaderView.swift, TextMouth/Views/Reader/ReaderJumpPanels.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouthProductionTests/GoToPageTests.swift -->

"Jumped to page 6." was cut off by VoiceOver's own way out of the closing panel in 73 of 84 jumps to another chapter.
So the panel keeps back what a jump announces (`VoiceOverAnnouncer.collectingAnnouncements(during:)`) and hands it to the way back (`onJump`, `WayBack`), which has it said with the landing:

- On a control: after the control's name, at medium priority, 0.15 seconds after the landing (`VoiceOverLanding.whenArrived(in:_:)`).
- In Formatted Text: as the page takes the focus, once it is loaded, and the paragraph follows (`goToSpokenPassage(at:asASheetCloses:sayingFirst:)`).
- In Plain Text: before the area's name (`plainTextSentence`), which VoiceOver says as it lands, until two seconds later (`sentenceStay`).
  An announcement would be cut off by that name, or cut the text off.
- Where the listener has gone elsewhere, or VoiceOver doesn't come, it is announced at once.

At VoiceOver's fastest rate the sentence was then whole in 79 of 79 jumps (`jumps`): 30 of 30 after the name of Play or the page button, 20 of 20 in Plain Text, and 29 of 29 in Formatted Text.
There the paragraph was whole too, and came before the sentence in 5.

## VoiceOver in a web page
<!-- id: voiceover-in-web-page; keys: B287, VoiceOverPageLandings, pageTookFocus, leftInPage, wrong element, holdsListener, focusin, Skip Forward; src: TextMouth/Services/VoiceOverArrival.swift, TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift, TextMouthProductionTests/VoiceOverLandingTests.swift -->

AppKit has no element for a paragraph of Formatted Text.
As VoiceOver lands on one, it names any other element of the app, or tells of no landing (14 of 68 that the app asked for).
Its notice holds only that element and the name of the assistive technology, so nothing in it says that the element is wrong.
Where it was in the book's own window, such as "Heading 15 of 24", VoiceOver counted as out of the text: skips, headings and Go to Page left it behind, 70 of 70 (B287).

So `VoiceOverLanding` judges a landing by when it comes (`VoiceOverPageLandings`).
It is in the page, and VoiceOver counts as there from the start:

- up to 0.5 seconds after the app has given the page the keyboard for one of its paragraphs (`voiceOverComes(into:)`), and so are others up to 0.2 seconds after it;
- once, up to 0.25 seconds after the page's `focusin`, since VoiceOver's own keys take the page's focus along (`pageTookFocus`); the message may come after the landing too;
- in the same way after the page got the keyboard, which WebKit gives it as VoiceOver comes back from a control that had it (`FormattedTextWebView`);
- as in the first case, when the window comes back to the front and VoiceOver was in the page as it went (`leftInPage`).
  WebKit may send a `focusin` then wherever VoiceOver is, so that alone counts for nothing in the first 0.5 seconds.

Any other landing is where AppKit says.
So with VoiceOver on Skip Forward and the keyboard still in the page, a press of that button leaves it there.
By this rule VoiceOver went along with 99 of 99 skips and 50 of 50 moves by heading (`inside-1`, `inside-2`).
Replayed over three runs, this told all of 182 landings in a page from 113 in a sheet over it, with WebKit's taking of the keyboard for the `focusin`, which the logs didn't hold.
On the group "Playback controls", which leaves the keyboard in the page, VoiceOver stayed at a skip by the key, 14 of 14 (`inside-2`).

VoiceOver's own way from a control back into the paragraph that it left brought no `focusin`, 28 of 28, and no landing in 16 of them (`inside-1`).
The keyboard came back each time, 0.4 to 0.6 seconds before VoiceOver was on the paragraph.
Since `FormattedTextWebView` tells of it, a skip after that takes VoiceOver along, 14 of 14, and 0 of 14 without (`inside-2`).

Known limits, where the landing is judged by AppKit's element, and the buttons of the title bar alone stand for the page:

- VoiceOver's own keys took it to a chapter's heading without moving the page's focus, 1 of 1;
- on the way back from a control a landing told as VoiceOver goes from the page on to its paragraph, 12 of 28, is no longer in the time after the keyboard;
- by the code, from a group or a text beside the page, which leave the keyboard in the page, nothing tells of the way back.

## A field that a press draws on the Mac
<!-- id: field-drawn-by-a-press; keys: B251, onAppear, FocusState, FocusState lost, accessibilityPerformPress, performClick, Edit Note, Rename; src: TextMouth/Views/Reader/BookmarkPanelView.swift, TextMouth/Views/AudioEditor/AudioEditorMarkersSheet.swift, TextMouthProductionTests/AccessibilityTestSupport.swift -->

A field that comes into an open window with the press of a button, such as a bookmark's note after Edit Note, is its marked control.
If it asks for the keyboard itself in `onAppear`, `task` or `onChange`, it doesn't get it where the button was pressed through accessibility, as VoiceOver does (B251).
After Edit Note the keyboard went to another bookmark's button and VoiceOver landed nowhere, 5 of 5 (run 51685744115).
A small copy of the panel in a window that is never shown gave (macOS 27.2):

| The field asks | Pressed through accessibility | Clicked |
|---|---|---|
| in `onAppear` | 0 of 24 | 26 of 26 |
| in `task`, or in `onChange` | 0 of 6 | 6 of 6 |
| in the button's own action, a turn of the main queue later, or 0.15 seconds later | 9 of 9 | 9 of 9 |
| in `onChange` or the action, and was there before | 6 of 6 | 6 of 6 |
| as the marked control | 27 of 27 | 29 of 29 |
| in `onAppear`, in a row of a `List` | 14 of 14 | 14 of 14 |

`defaultFocus` never brought it, 0 of 3 each.
The cure isn't measured with VoiceOver yet.
Tests press through accessibility with `pressButton(named:in:)`; a click doesn't show the fault.

## The one list of Headings, Bookmarks and Search in Book
<!-- id: reader-long-lists; keys: B221, FU105, LongList, rows of their own height, freeze with VoiceOver, updateFocusResponder, rows VoiceOver is given, LazyVStack; src: TextMouth/Platform/macOS/Views/LongList.swift, TextMouth/Views/Reader/HeadingNavigatorView.swift, TextMouth/Views/Reader/BookmarkPanelView.swift, TextMouth/Views/Reader/BookSearchView.swift, TextMouthProductionTests/LongListTests.swift, TextMouth/Platform/iOS/Views/VoiceOverFocus+iOS.swift, TextMouth/Platform/iOS/Views/Reader/PhoneHeadingsSheet.swift, TextMouth/Platform/iOS/Views/Reader/PhoneBookmarksSheet.swift, TextMouthiOSTests/PhoneLongListTests.swift -->

On the Mac the Headings, Bookmarks and Search in Book sheets show a LongList, however few their rows are (FU105).
SwiftUI's own rows, which short lists had until 0.6.12, came anew after a Delete, and VoiceOver began the next bookmark twice, 25 of 25; in a LongList it said it once, 12 of 12 (B240, run 51685744115).
At an accessibility client's first question, SwiftUI makes an element for every row it keeps, and for each control it searches the whole window for the keyboard's focus (AccessibilityNode.updateFocusResponder).
So the time grows with the square of the rows: 2,912 headings took 66 seconds, and 400 bookmarks of three buttons each 4.9.
A LazyVStack is no cure, since VoiceOver loses its place with each row that leaves the view, nor is a List, a table to VoiceOver.

A LongList draws only the rows in view, each as high as its words need.
A row is measured as it comes into view, and one that never did is taken to be as high as the first ones were on average.
While others are measured, the row at the top of the view stays where it is, or the row that the list scrolls to (`LongListElementsView.settle(_:at:)`).
When a scroll bar that always shows narrows the view during layout, the rows are drawn anew for the width beside it (`LongListElementsView.layout`).
LongListElementsView has a light LongListElement for every row, kept by the row's ID for as long as the row is listed, which makes its words when first asked.
VoiceOver is given the elements of 100 rows to each side of the one it is on, of the rows in view, and of the list's first and last row, so that a jump to either end arrives (LongListRule.rowsGiven).
It gets more before it comes to the last of them, and the list scrolls to the row it comes to: the app hears each landing (VoiceOverLanding).
VoiceOver isn't told of more rows, as it would ask about each of them at once; it finds them as it goes on.
So its Item Chooser and its search know those rows alone, while the list's rotor goes through all of them.

VoiceOver lands in the list as in any sheet: the landing row's button carries voiceOverFocusID, and as it opens the list scrolls that row to its middle.
A later request, as after a Delete, leaves the list where it is, so that the next bookmark comes under the pointer.
On its way there it has ten rows to each side, and the others a second after its landing (LongListRule.arrivalReach).
VoiceOver asks about every row it has before it lands and again as it begins to speak: with 3,000 rows it landed after 6.5 seconds, and with 203 the second round broke off what it said.
Where the level filter takes the row the list was at, its place is the row before it, the heading that one was under.
In the focus bench, with a made-up book of 3,000 headings and 1,000 bookmarks, VoiceOver was on the current heading after 0.8 seconds, or 0.9 from another control than Play, and on the nearest bookmark after 0.6.
It said each whole, in 56 of 56 openings, and after each of five Deletes it was on the next bookmark 0.6 seconds later (runs 51049178711, 51064648355 and 51079975657); the list before froze in 6 of 6 openings.
The same rows as SwiftUI buttons, only those near the place, were right in 28 of 28 openings, but after about 3 seconds, and 2.8 after a Delete.
VoiceOver names the Heading Levels rotor after 0.4 seconds, and has read all 3,000 after 5.7.
AppKit's own scrolling to an element (AXScrollToShowDescendant) goes the wrong way for an NSAccessibilityElement on macOS 27.2: it takes the element's place on the screen for one in the scroll view.
AXScrollToVisible on a row answers that it worked and does nothing (FU101).
VoiceOver never asked for either in the focus bench.
On the iPhone both sheets are Lists.
A List makes only the rows near the screen as long as every row is one kind of view, known by its ForEach.
An `if` around the landing row, or an .id on each row, had it make all 3,000 rows twice as the sheet opened.
So voiceOverLandingRow gives every row the same modifiers, and the ForEach names the row that scrollTo looks for.
With the same book, 7 of 7 openings were right and said whole, after 1.6 seconds in Headings and 1.4 in Bookmarks on GitHub's simulator (run 51144044294), and before after 3.0 and 3.2.

## The keyboard in that list
<!-- id: long-list-keyboard; keys: B248, FU105, Tab to Edit Note and Delete, Control-Return, keyboardStop, takeKeyboard, canBecomeKeyView; src: TextMouth/Platform/macOS/Views/LongList.swift, TextMouthProductionTests/LongListTests.swift, TextMouthProductionTests/BookmarkKeyboardAccessTests.swift -->

The view behind the rows takes the list's keys, and the keyboard comes in at the row VoiceOver is on.
With Keyboard Navigation on, Tab goes from a row to the buttons beside it and then out of the list, and Shift-Tab back; without it the list is one stop.
The arrows and the Page keys always go to a row's own button, so that Return never deletes a bookmark that somebody only came to.
Return and Space press the button that the keyboard is on, and Control-Return opens its menu from macOS 15 on.
VoiceOver sets the keyboard to each row on its way there (AXFocused), though not as the sheet opens, and the list takes it, as SwiftUI's own buttons do.
The list tells VoiceOver of the row then, and as a key or the app moves the keyboard ([why](#current-heading-a-landing-asked-for-again)).
It does so for the buttons beside a row too: after a step back to the Delete of the bookmark before, the next bookmark would else be the one VoiceOver was told of last, and it wouldn't follow the keyboard there (B248).
So Return, Space and the arrows act on VoiceOver's row, and a press on a bookmark's group does what its row's button does.
The run loop opens the menu VoiceOver asks for: a menu opened in a block of the main queue holds up all other blocks, speech among them, until a choice is made.
A window that opens doesn't begin in the list (canBecomeKeyView): AppKit takes a list scrolled far down for the topmost control, and VoiceOver would begin there before the app brings it to its row.

## Current Heading, a landing asked for again
<!-- id: current-heading-landing; keys: FR119, Current Heading, LongListLanding.request, scrollsEachTime, Control-C in Headings, sayMarkedElementAgain; src: TextMouth/Views/Reader/HeadingNavigatorView.swift, TextMouth/Platform/macOS/Views/LongList.swift, TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Platform/iOS/Views/Reader/PhoneHeadingsSheet.swift, TextMouthProductionTests/LongListTests.swift -->

The button (FR119) counts up `LongListLanding.request`, the list brings the row to its middle, and the keyboard leads VoiceOver to it ([Where the keyboard leads](#where-the-keyboard-leads-voiceover-on-the-mac)).
VoiceOver says nothing of a move to the row it is on, so markedElementAppeared then has the row's name announced.
VoiceOver doesn't follow to the long list's row that it was told of last.
While the list told it nothing of its own moves, Current Heading brought it back to the heading that the keyboard had come to as the sheet opened only by the second request, after 1.8 seconds.
The window's turn changed nothing there (26 of 26), and naming the row it was on just before left 20 of 32 so slow.
Now the list tells it of each row before it lands there, as SwiftUI does of its own controls: it came after 0.1 to 0.3 seconds, 27 of 27, and said the rows it moved through once, 117 of 117 (run 51685744115).
An element that is marked, or no longer is, keeps one shape (InitialVoiceOverFocusModifier), so it stays the element VoiceOver may be on.
On the iPhone `PhoneListFocus.focus(_:named:state:)` asks for the row, and says its name if VoiceOver ends on the element it began on.
