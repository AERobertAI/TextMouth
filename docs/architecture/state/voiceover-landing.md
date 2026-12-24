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
- A key press or click in the Mac window ends the wait, as does the window losing key status.
  The iPhone stops on a touch or key press it receives, a scroll event, a text change in a field or text view, or a move through one of the app's rotors.
  It also stops when the scene becomes inactive or VoiceOver turns off.
  It checks that the same window and presentation are still in front before moving.
  A gesture that VoiceOver handles itself may leave only a landing for the app to see.

## What each app adds as VoiceOver lands
<!-- id: voiceover-arrival-by-app; keys: B240, B241, VoiceOverLanding, text field, keyboard, window beneath, FR109, systemFocusOnArrival; src: TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Platform/iOS/Views/VoiceOverFocus+iOS.swift, TextMouth/Services/KeyboardShortcutManager.swift, TextMouth/Platform/iOS/Views/PhoneChoiceSheet.swift, TextMouth/Platform/iOS/Services/PhoneImportCopier.swift -->

On the Mac, a marked control that takes the keyboard, other than Play, gets it 0.5 seconds after VoiceOver has landed on it.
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

When VoiceOver is seen in the window beneath a sheet, that sheet's first request moves the keyboard to the control instead (`keyboardMover`), and VoiceOver follows it.
VoiceOver comes into a sheet that way once the listener has moved it from Play to another control, where it sets the keyboard too.
In B240's focus bench (run 51522990301) it then ignored the app's requests in 49 of 49 sheets, though told its window.
It followed the keyboard to the control in 163 of 163 (run 51542881366), but without a word: 4 of 4 were silent for the 10 seconds waited (run 51576289082).
So once VoiceOver has landed there behind the keyboard, the app asks for the control it is on, and VoiceOver says it: once in 44 of 44, 0.40 seconds after the landing.
Why VoiceOver ignores the requests isn't known: the app posts the same notices for Play and for the button beside it.
A control that can't have the keyboard, such as a text, a progress bar or a dimmed button, is asked for at once instead, after VoiceOver is told its window, as at every second request; whether VoiceOver then comes isn't measured.
The window names the control as its focused element once the app has moved the keyboard there, so in such a sheet only a landing counts as VoiceOver's arrival.

On the Mac, only a reader in front asks for Play, and only once VoiceOver has landed in its window.
In the focus bench on GitHub's Macs, VoiceOver followed all 305 requests made after its own landing and none of the 17 made before it.
Play gets the keyboard as VoiceOver lands on it, and the window so remembers Play when a sheet closes (`windowRemembers`); without it VoiceOver went to Where Am I? there.
On the listener's own way to Play the app leaves the keyboard alone, as it does when a key or click has taken it to the text or a field since the request.
Until B241 the request went through SwiftUI's focus state, which gives Play the keyboard too, but had VoiceOver say "Play button 1 updated item" in 77 of 79 openings.
The keyboard must not come later: 0.5 seconds after the landing it broke off "Play button" after 0.56 seconds, and VoiceOver spoke again, in all 58 openings whose speech the log held (run 51576289082).
With 0.6.11's way it came 0.01 seconds after the landing, and VoiceOver said "Play button" to its end in 22 of 23; with the app's own request that moment isn't measured yet.
Nothing gives Play the keyboard without VoiceOver, or as a key is pressed while the book opens: that key is the reader's shortcut.
Space plays or pauses once wherever the keyboard is, since `KeyboardShortcutManager` takes the key before any button.
When Headings or the Sleep Timer closes, the reader tries to return VoiceOver to the control it left, or to Play if that control has gone.
On the iPhone, `systemFocusOnArrival` leaves a sheet's opening to iOS, and only Edit Mode's Move and Export set it.
A list of choices (`PhoneChoiceSheet`) starts on the current one, scrolled into view first, and on iOS's own place when there is none.
Closing Add to Library asks for its button only if that button opened the sheet, nothing was chosen in it, the Library still shows, and no alert or question waits (FR109).
Another sheet that a shortcut opened while VoiceOver was on that button returns it nowhere (`PhoneLibraryFocus.sheetReturn`).
The audio editor's Filter sheet has a target only on the Mac, so iOS chooses where to start on the iPhone.

## Lists with very many rows
<!-- id: reader-long-lists; keys: B221, B222, LongList, thousands of headings, freeze with VoiceOver, updateFocusResponder, rows VoiceOver is given, LazyVStack; src: TextMouth/Platform/macOS/Views/LongList.swift, TextMouth/Views/Reader/HeadingNavigatorView.swift, TextMouth/Views/Reader/BookmarkPanelView.swift, TextMouth/Views/Reader/BookSearchView.swift, TextMouthProductionTests/LongListTests.swift, TextMouth/Platform/iOS/Views/VoiceOverFocus+iOS.swift, TextMouth/Platform/iOS/Views/Reader/PhoneHeadingsSheet.swift, TextMouth/Platform/iOS/Views/Reader/PhoneBookmarksSheet.swift, TextMouthiOSTests/PhoneLongListTests.swift -->

On the Mac, the Headings, Bookmarks and Search in Book sheets keep all their rows alive in a VStack while the rows hold at most 250 controls together, and show a LongList beyond that (LongListRule).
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
Where the app moves the keyboard to a row (`keyboardMover`), it also tells VoiceOver, since the list takes the keyboard without telling it.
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

The button (FR119) counts up `LongListLanding.request`, the list brings the row to its middle and VoiceOver to it, and the keyboard follows.
VoiceOver says nothing of a move to the row it is on, so markedElementAppeared then has the row's name announced.
In a short list the marked row and the others have one shape (InitialVoiceOverFocusModifier): a row that is marked, or no longer is, stays the element VoiceOver may be on.
A short list scrolls with a ScrollViewReader and gives the row's landing the new count.
On the iPhone `PhoneListFocus.focus(_:named:state:)` asks for the row, and says its name if VoiceOver ends on the element it began on.
