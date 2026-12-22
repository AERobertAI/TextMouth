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
<!-- id: voiceover-arrival-by-app; keys: B104, VoiceOverLanding, text field, keyboard, window beneath, 1 updated item, FR109, systemFocusOnArrival; src: TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Platform/iOS/Views/VoiceOverFocus+iOS.swift, TextMouth/Services/KeyboardShortcutManager.swift, TextMouth/Platform/iOS/Views/PhoneChoiceSheet.swift, TextMouth/Platform/iOS/Services/PhoneImportCopier.swift -->

On the Mac, a marked control that takes the keyboard gets it 0.5 seconds after VoiceOver has landed on it.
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

When VoiceOver is seen in the window beneath a sheet, each of that sheet's requests first tells VoiceOver which window it is in, as does any second request of an arrival.
Opened with VoiceOver on another control than Play, Headings and the Sleep Timer had VoiceOver land on the book's window first, and then came to their control in 2 of 16 openings; told, in 16 of 16.

On the Mac, only a reader in front asks for Play, and only once VoiceOver has landed in its window.
In the focus bench on GitHub's Macs, VoiceOver followed all 305 requests made after its own landing and none of the 17 made before it.
The request goes through SwiftUI's focus state, so that the window remembers Play when a sheet closes.
VoiceOver then says "Play button 1 updated item", and keyboard focus stays where it is.
When Headings or the Sleep Timer closes, the reader tries to return VoiceOver to the control it left, or to Play if that control has gone.
On the iPhone, `systemFocusOnArrival` leaves a sheet's opening to iOS, and only Edit Mode's Move and Export set it.
A list of choices (`PhoneChoiceSheet`) starts on the current one, scrolled into view first, and on iOS's own place when there is none.
Closing Add to Library asks for its button only if that button opened the sheet, nothing was chosen in it, the Library still shows, and no alert or question waits (FR109).
Another sheet that a shortcut opened while VoiceOver was on that button returns it nowhere (`PhoneLibraryFocus.sheetReturn`).
The audio editor's Filter sheet has a target only on the Mac, so iOS chooses where to start on the iPhone.
