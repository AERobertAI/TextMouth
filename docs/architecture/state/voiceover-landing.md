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

## What each app adds as VoiceOver lands
<!-- id: voiceover-arrival-by-app; keys: VoiceOverLanding, text field, keyboard, FR109, systemFocusOnArrival; src: TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Platform/iOS/Views/VoiceOverFocus+iOS.swift, TextMouth/Services/KeyboardShortcutManager.swift, TextMouth/Platform/iOS/Views/PhoneChoiceSheet.swift, TextMouth/Platform/iOS/Services/PhoneImportCopier.swift -->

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
When Headings or the Sleep Timer closes, the reader tries to return VoiceOver to the control it left, or to Play if that control has gone.
In Formatted Text AppKit names a title bar button as VoiceOver's element; the web view stands for it, and nothing is asked.
On the iPhone, `systemFocusOnArrival` leaves a sheet's opening to iOS, and only Edit Mode's Move and Export set it.
A list of choices (`PhoneChoiceSheet`) starts on the current one, scrolled into view first, and on iOS's own place when there is none.
Closing Add to Library asks for its button only if that button opened the sheet, nothing was chosen in it, the Library still shows, and no alert or question waits (FR109).
Another sheet that a shortcut opened while VoiceOver was on that button returns it nowhere (`PhoneLibraryFocus.sheetReturn`).
The audio editor's Filter sheet has a target only on the Mac, so iOS chooses where to start on the iPhone.

## Where the keyboard leads VoiceOver on the Mac
<!-- id: voiceover-keyboard-leads; keys: B240, B241, keyboardMayLead, bringKeyboard, enteredFromBeneath, window beneath, keyboardMover, Play button; src: TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouthProductionTests/VoiceOverLandingTests.swift -->

On the Mac the app brings VoiceOver to a control by the keyboard, not by a request, in three cases (`keyboardMayLead`).
VoiceOver follows the keyboard there and says the control as it comes, and a request is made only if it hasn't come 1.2 seconds after the keyboard moved, as is to be expected with its cursor tracking off (not measured).

- In a sheet that VoiceOver entered from beneath, for as long as the sheet is open.
  It comes over the window under the sheet once the listener has moved it from Play to another control, where it sets the keyboard too.
  Then it ignored the app's requests in 49 of 49 sheets as they opened, though told its window (run 51522990301), and Current Heading's in 34 of 34 (run 51602777650).
  Why isn't known: the app posts the same notices for Play and for the button beside it.
  Without the wait below VoiceOver came without a word in 14 of 18 sheets; with it, it said the control once and whole in 210 of 211, and Current Heading's row in 39 of 40.
  In the two that failed, another program had taken VoiceOver before (all in run 51637923677).
- To Play, as a book opens or Control-Tab comes from the text, unless Play has the keyboard already.
  VoiceOver said "Play button" once in 34 of 34 (run 51637923677).
  Where the keyboard came to Play after a request instead, VoiceOver broke the words off and began again in 142 of 142 (run 51602777650).
- To a control that takes the keyboard anyway: a text field, a bookmark's row, and Current Heading's row.
  Where the keyboard came 0.5 seconds after a request instead, VoiceOver began Current Heading's row again in 5 of 5, and broke the name of Search in Book's field off in 11 of 30 (runs 51637923677 and 51655231354).
  Headings and the Sleep Timer take no keyboard as they open, and nothing broke off what VoiceOver said there after a request.

In a short list of bookmarks the keyboard leads VoiceOver to a row only as the sheet opens ([after a Delete](#the-next-bookmark-after-a-delete-add-save-or-cancel)).

While VoiceOver is still coming into the window, the keyboard waits 0.5 seconds after its first landing there (`comingIn`); once VoiceOver is in it, as for Current Heading, it moves at once.
Any key or click in that time, a shortcut's too, leaves VoiceOver where it is; a field that takes the keyboard gets it with that key.
Play doesn't wait as a book opens.
Control-Tab out of the text does wait 0.5 seconds after the key.
Where Play got the keyboard in the turn in which Formatted Text lost it, VoiceOver went to the book's title 0.02 to 0.06 seconds later, and followed no request 1.2 seconds after that, 12 of 12.
With the wait it landed nowhere in between, and followed the keyboard to Play, 10 of 10 (both in `final-lead-order`).
Out of Plain Text the same code runs, not measured.
In that half second a click or Control-Tab again ends the way to Play, and another key doesn't, unless it takes the keyboard elsewhere (`keyGoesOn`).
The listener counts as out of the text then (`isLeavingText`), so Control-Tab again goes back in, from Plain Text too, and a sheet that closes gives VoiceOver back to Play.
Out of Plain Text this holds until VoiceOver lands or the arrival ends (`isInside`).

VoiceOver hears only of a keyboard that moves, so where the control has it already, the window takes it for one turn of the main queue.
A key in that turn gives the control the keyboard first, and what it does there stands.
A field that is typed in keeps the keyboard, or its text would be selected, and is asked for.
A long list keeps it, since it tells of its rows itself: after a Delete VoiceOver was on the next bookmark after 0.33 seconds without that turn and 0.43 with it, 20 of 20 in both (`final-keys` and `final-lead-long`).
A control that can't have the keyboard, such as a text, a progress bar or a dimmed button, is asked for in such a sheet after VoiceOver is told its window, as at every second request.
That doesn't help yet: in 22 of 22 sheets that start on a text VoiceOver stayed on Close (run 51602777650).
The window names the control as its focused element once the app has moved the keyboard there, so only a landing counts as VoiceOver's arrival then.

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

## The next bookmark after a Delete, Add, Save or Cancel
<!-- id: bookmark-asked-then-keyboard; keys: B240, keyboardFollows, BookmarkPanelFocusRequest, next bookmark said twice; src: TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Views/Reader/BookmarkPanelView.swift, TextMouthProductionTests/VoiceOverLandingTests.swift, TextMouthProductionTests/BookmarkKeyboardAccessTests.swift -->

After a Delete, Add, Save or Cancel in SwiftUI's own list of bookmarks VoiceOver is asked, and the keyboard follows 0.5 seconds after its landing (`keyboardFollows`).
What VoiceOver was on goes there, and it falls back on the window.
Led by the keyboard, it began the next bookmark twice after 25 of 25 Deletes.
Asked first, it began again as the keyboard came in 15 of 16, and in 0.6.11 wherever it had come by the first request, 17 of 17.
So right before the keyboard comes, VoiceOver is told of the bookmark once more: it doesn't follow the keyboard to the element that it was told of last.
Then it said the bookmark once and whole after 16 of 16 Deletes, in lists of 5 and of 60.
Its price is a slower Down Arrow from there in the list of 60: VoiceOver followed after 0.7 to 1.1 seconds instead of 0.5 to 0.8, and once not within 1.4.
Why isn't known (all in run 51685744115; Add, Save and Cancel weren't measured there).
A key pressed before the keyboard has come is lost to the row: SwiftUI moves the keyboard by `@FocusState` only in a later turn (a small program without VoiceOver).

## Lists with very many rows
<!-- id: reader-long-lists; keys: B221, B222, LongList, thousands of headings, freeze with VoiceOver, updateFocusResponder, rows VoiceOver is given, LazyVStack; src: TextMouth/Platform/macOS/Views/LongList.swift, TextMouth/Views/Reader/HeadingNavigatorView.swift, TextMouth/Views/Reader/BookmarkPanelView.swift, TextMouth/Views/Reader/BookSearchView.swift, TextMouthProductionTests/LongListTests.swift, TextMouth/Platform/iOS/Views/VoiceOverFocus+iOS.swift, TextMouth/Platform/iOS/Views/Reader/PhoneHeadingsSheet.swift, TextMouth/Platform/iOS/Views/Reader/PhoneBookmarksSheet.swift, TextMouthiOSTests/PhoneLongListTests.swift -->

On the Mac, the Headings and Search in Book sheets keep all their rows alive in a VStack while the rows hold at most 250 controls together, and show a LongList beyond that (LongListRule).
Bookmarks is always a LongList: SwiftUI makes its own rows anew after a Delete, and VoiceOver then began the next bookmark twice, 25 of 25 (B240, run 51685744115).
At an accessibility client's first question, SwiftUI makes an element for every row it keeps, and for each control it searches the whole window for the keyboard's focus (AccessibilityNode.updateFocusResponder).
So the time grows with the square of the rows: 2,912 headings took 66 seconds, and 400 bookmarks of three buttons each 4.9.
A LazyVStack is no cure, since VoiceOver loses its place with each row that leaves the view, nor is a List, a table to VoiceOver.

A LongList draws only the rows in view, all of one height.
LongListElementsView has a light LongListElement for every row, kept by the row's ID for as long as the row is listed, which makes its words when first asked.
VoiceOver is given the elements of 100 rows to each side of the one it is on, of the rows in view, and of the list's first and last row, so that a jump to either end arrives (LongListRule.rowsGiven).
It gets more before it comes to the last of them, and the list scrolls to the row it comes to: the app hears each landing (VoiceOverLanding).
VoiceOver isn't told of more rows, as it would ask about each of them at once; it finds them as it goes on.
So its Item Chooser and its search know those rows alone, while the list's rotor goes through all of them.

VoiceOver lands in the list as in any sheet: the landing row's button carries voiceOverFocusID, and as it opens the list scrolls that row to its middle.
A later request, as after a Delete, leaves the list where it is, so that the next bookmark comes under the pointer.
On its way there it has ten rows to each side, and the others a second after its landing (LongListRule.arrivalReach).
VoiceOver asks about every row it has before it lands and again as it begins to speak: with 3,000 rows it landed after 6.5 seconds, and with 203 the second round broke off what it said.
The keyboard has the list as one stop, the view behind the rows takes its keys, and it comes in at the row VoiceOver is on.
VoiceOver sets the keyboard to each row on its way there (AXFocused), though not as the sheet opens, and the list takes it, as SwiftUI's own buttons do.
The list tells VoiceOver of the row then, and as a key or the app moves the keyboard ([why](#current-heading-a-landing-asked-for-again)).
So Return, Space and the arrows act on VoiceOver's row, and a press on a bookmark's group does what its row's button does.
Return and Space press that row, or the button beside it that VoiceOver is on, and Control-Return opens its menu from macOS 15 on, the keyboard's own way to those buttons.
Where the level filter takes the row the list was at, its place is the row before it, the heading that one was under.
The run loop opens the menu VoiceOver asks for: a menu opened in a block of the main queue holds up all other blocks, speech among them, until a choice is made.
A window that opens doesn't begin in the list (canBecomeKeyView): AppKit takes a list scrolled far down for the topmost control, and VoiceOver would begin there before the app brings it to its row.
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

## Current Heading, a landing asked for again
<!-- id: current-heading-landing; keys: FR119, Current Heading, LongListLanding.request, scrollsEachTime, Control-C in Headings, sayMarkedElementAgain; src: TextMouth/Views/Reader/HeadingNavigatorView.swift, TextMouth/Platform/macOS/Views/LongList.swift, TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Platform/iOS/Views/Reader/PhoneHeadingsSheet.swift, TextMouthProductionTests/LongListTests.swift -->

The button (FR119) counts up `LongListLanding.request`, the list brings the row to its middle, and the keyboard leads VoiceOver to it ([Where the keyboard leads](#where-the-keyboard-leads-voiceover-on-the-mac)).
VoiceOver says nothing of a move to the row it is on, so markedElementAppeared then has the row's name announced.
VoiceOver doesn't follow to the long list's row that it was told of last.
While the list told it nothing of its own moves, Current Heading brought it back to the heading that the keyboard had come to as the sheet opened only by the second request, after 1.8 seconds.
The window's turn changed nothing there (26 of 26), and naming the row it was on just before left 20 of 32 so slow.
Now the list tells it of each row before it lands there, as SwiftUI does of its own controls: it came after 0.1 to 0.3 seconds, 27 of 27, and said the rows it moved through once, 117 of 117 (run 51685744115).
A bookmark's Edit Note and Delete take no keyboard, so it is told of neither: gone back to them from the next row, it follows Delete to that row only by the second request, and Down Arrow not at all (by the code, not measured).
In a short list the marked row and the others have one shape (InitialVoiceOverFocusModifier): a row that is marked, or no longer is, stays the element VoiceOver may be on.
A short list scrolls with a ScrollViewReader and gives the row's landing the new count.
On the iPhone `PhoneListFocus.focus(_:named:state:)` asks for the row, and says its name if VoiceOver ends on the element it began on.
