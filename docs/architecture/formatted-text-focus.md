# Focus and VoiceOver in the formatted text
<!-- id: formatted-text-focus-page; keys: FR78, keyboard focus, VoiceOver, Control-Tab, landing, skip; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift -->

Part of [The formatted Book content](formatted-text.md).
The rest of the app is in [Windows, screens and sheets: where VoiceOver lands](state/voiceover-landing.md).

## What moves the focus
<!-- id: formatted-text-focus; keys: focusBlock, noteFocus, commandMoved, landingDelay, isReadAtOnce, goToSpokenPassage, FORMATTED_FOCUS, anew; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/ViewModels/ReaderViewModel+Commands.swift, TextMouth/Phone/PhoneReaderModel.swift, TextMouthProductionTests/FormattedTextCommandsTests.swift; status: incomplete; issues: Q107 -->

- A focus message names a block only from a page that is ready (`noteFocus`): until then the view may still show the page a load replaces, whose blocks number another text, and Play from VoiceOver's place and Control-Tab would go to a paragraph the person never visited.
  Two old-page messages are still taken: "activate", in the short window before WebKit commits the new page (dropped while the structure is read), and "part", which moves the new chapter's window; gating "part" would drop a quick second Next part.
- The coordinator moves focus only for a command of the person's: `focusLastOrSpokenBlock` (Control-Tab into the page, falling back to `focusSpokenBlock`), `goToSpokenPassage`, `commandMoved(to:toHeading:)`, and Previous part and Next part.
  With Move VoiceOver on, it also moves focus to the block speech reaches.
  A focused block is a block with `tabindex` that the script's `focusBlock` focuses; on the Mac, VoiceOver's cursor follows keyboard focus while VoiceOver Utility's "Synchronize keyboard focus and VoiceOver cursor" is on, as it is by default.
- A block that has the page's focus already loses it first (`focusBlock(_:anew:)`) when the app doesn't know VoiceOver to be on it, or when the listener comes from outside the text, since a focus that doesn't change is told to no one.
  VoiceOver doesn't always follow.
- `commandMoved(to:toHeading:)` hears of a skip or a heading jump (`takeVoiceOverAlong`), and `landingDelay` after the last one shows the place and focuses it, if `holdsListener` still finds VoiceOver in the text.
  On the Mac a jump to a heading lands at once instead, and VoiceOver reads the heading (B367).
  So `jump(to:)` leaves TextMouth's own words out while `isReadAtOnce` holds, and says them only if VoiceOver has stayed where it was (`sayIfVoiceOverStays`).
  Only quick presses into a chapter that isn't shown wait, since each would load a page.
  On the Mac VoiceOver's own keys can leave the keyboard in the page, so a landing beside it counts (`FormattedTextView.voiceOverIsOutside`), unless AppKit [misnamed it](state/voiceover-landing.md#voiceover-in-a-web-page).
  A new landing first ends the wait of the one before (`endWaitForVoiceOver()`), whose timeout would say the new command's sentence.
- Go to Spoken Passage (`ReaderViewModel.goToSpokenPassage`) moves the view even with focus in it, and in plain text or hidden says where it works.
- Pressing a paragraph while the book is paused plays from its start: on the Mac a double click or VoiceOver's press, on the iPhone every click with VoiceOver on and a second tap within 0.4 seconds (an estimate) without it.
  On the iPhone it plays through `PhoneReaderModel.listen`, Listen from Here's way in, so the book counts as opened.

## On the Mac
<!-- id: formatted-text-focus-mac; keys: focusIsInView, holdsFocus, ReaderControlsFocus, BookContentMode.move, Control-Tab, dialogKeys, Synchronize keyboard focus; src: TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift, TextMouth/Models/BookContentMode.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift; status: incomplete; issues: Q107 -->

- On the Mac, "in the view" is the window's first responder being the web view or a view inside it (`FormattedTextView.holdsFocus`).
  `BookContentMode.move(focusIsInContent:)` decides Control-Tab: to Play from the page, into the page or the plain text from anywhere else, and a spoken "Book content is hidden." with no text.
- `ReaderControlsFocus.place` gives the keyboard up first (AppKit's makeFirstResponder with no view), then focuses Play: SwiftUI draws Play, and a web view left as first responder would count as holding focus and never follow again.
  The reader's keys still work, since the app's key monitor takes them whatever the first responder is.
  Control-Tab and Control-Shift-Tab are `KeyBinding.dialogKeys`, so a sheet keeps them.
- Control-Tab into the plain text moves VoiceOver only (`VoiceOverLanding.move(toElement:in:)`), and hides the text from it on the way out; its last landing tells if it is there (`isInside`).
  With VoiceOver off it does nothing.
  Go to Page, asked for from there, takes VoiceOver back as its panel closes ([how](state/voiceover-landing.md#back-from-the-percent-page-and-time-panels)).
  Switching between Formatted and Plain Text takes VoiceOver along only if it was in the text, and hiding either puts it on Play.
- On the Mac, the keyboard check cannot see a move between SwiftUI controls that share a hosting view.
- On the Mac `holdsVoiceOver` can keep the page still when VoiceOver is on a heading and the keyboard is elsewhere.
  Conversely `voiceOverIsElsewhere` prevents speech from pulling VoiceOver back to a page that still has the keyboard.
  When the two move separately, Control-Tab can still go to Play again and Play from VoiceOver's place may use a paragraph VoiceOver has left.

## The way in on the Mac
<!-- id: formatted-text-focus-way-in; keys: B290, takeKeyboard, pageHasKeyboard, live, longestWaitForPage, Book content web content; src: TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouthProductionTests/VoiceOverLandingTests.swift -->

AppKit tells VoiceOver of the keyboard as the web view gets it, and WebKit tells the page a moment later.
Only a page that knows it has the keyboard answers where the focus is, and a question that came first left VoiceOver on "Book content, web content".
So for a keyboard that the app hands over (`FormattedTextWebView.takeKeyboard()`), the view names what had it before until the page's `live` message (`pageHasKeyboard()`), and then tells VoiceOver itself.
It waits 0.25 seconds at most; the longest of 166 waits on GitHub's Mac was 0.055.
VoiceOver read the right place there in 136 of 136 ways in, and in 40 of 135 without this (B290).

## On the iPhone
<!-- id: formatted-text-focus-iphone; keys: PhoneFormattedFocusWatcher, landingAfterFocus, tellOfSwipes, voiceOverMovedInText, sayIfVoiceOverStays, plainTextStandsIn, B286, B389; src: TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Phone/PhoneReaderModel.swift -->

- The iPhone's VoiceOver moves no keyboard focus, and UIKit names one element for every paragraph of a page.
  So `PhoneFormattedFocusWatcher` reads from its frame only whether VoiceOver is in the text, outside it (also under a sheet), or unknown, in which the view holds still.
  The paragraph is told by the page's `focusin` just before VoiceOver lands (`landingAfterFocus`): where the app sent it, on a page's button, and at a swipe onto a paragraph that `tellOfSwipes` made one item.
  It does so only with Play from VoiceOver's place on, and never where a link would be lost.
  Any other landing makes it unknown (`voiceOverMovedInText()`), and a skip then asks VoiceOver there.
  If no landing follows, VoiceOver was there, and a paused skip's sentence is said (`sayIfVoiceOverStays`), except on a new page (`pageIsNew`).
  [Go to Spoken Passage](platforms-phone-reader.md#book-content-and-the-magic-tap) lets Book Actions finish closing before it moves the page.
- VoiceOver lists the elements around its place as a screen opens, before the page has any, and WebKit on iOS tells nobody of a loaded page.
  So the view tells it of each page that comes in while it is outside the text (`pageCameIn`), by a changed layout, which has no sound.
  The notice names no element, so VoiceOver stays where it is.
  Without it VoiceOver went from Skip backward to the title, past the whole text (B357).
- A page that takes WebKit seconds, as the first one after a cold start or one whose process has ended, comes too late for that: VoiceOver went on passing over the place that had been empty (B389).
  So while VoiceOver runs, the plain text stands in for the page until that is in (`PhoneTextModeWatcher.plainTextStandsIn(for:)`), and the empty page is hidden from VoiceOver.
  A listener who is on the plain text by then reads on there.
  UIKit is asked at that moment (`VoiceOverLanding.isOnElement`): between two elements VoiceOver is on nothing that the app can read, which otherwise counts as in the text.
  The page takes its place at VoiceOver's next landing outside the text, or at a command that moves VoiceOver into the page (`pageTakesPlace()`).
  On GitHub's simulators VoiceOver passed over the text in 8 of 8 first openings without this, and in none of 20 with it.
  The Mac's VoiceOver finds a page that comes in late, so the Mac has no stand-in.
- iOS doesn't tell of every swipe, so VoiceOver can have left the paragraph it is taken to be on.
  While the book plays, a skip asks it there all the same (`land()`, B286): VoiceOver that never left says nothing.
  Paused, it isn't asked, since the sentence that the skip came to would wait for the answer.
- Each iPhone reader has its own view and coordinator (`.id` of the reader), so no book gets the last one's page.
  A reader that closes can make its text once more after the next one's, so `PhoneFocusRegistry` gives the newest view that is on a screen.

## A focus that waits for its page
<!-- id: formatted-text-focus-waiting; keys: focusWhenReady, pendingFocusStands, keyboardHolder, owesFocus, focusWentElsewhere, B57; src: TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift, TextMouth/Views/Reader/ReaderView.swift -->

- A focus asked for while a page loads waits in `focusWhenReady`, with the view outside the text that held the keyboard when it was asked (B57).
  When the page settles, `pendingFocusStands` gives it only if the window is still the key window and no other view took the keyboard in between; a keyboard that went from a view to no view moved nowhere, since the text a switch replaced gives it up as it goes.
  `FormattedTextView.keyboardHolder(outside:)` and `windowIsActive` answer on the Mac.
  Control-Tab to the controls (`ReaderBookContent.moveFocusToControls`) drops it by `focusWentElsewhere()`, and so does VoiceOver's landing outside the text on the iPhone, which has no keyboard holder, but for the system's own as the old page goes or a sheet closes (`voiceOverLandedOutside()`).
  `owesFocus` counts a waiting focus as focus in the text, so Control-Tab pressed twice during a load goes in and out.

## What only a hand can check
<!-- id: formatted-text-focus-hand-checks; keys: XCUIVoiceOverService, double tap, Next part, Magic Tap, swipes; src: TextMouthiOSUITests/FormattedTextVoiceOverUITests.swift; status: incomplete; issues: Q107 -->

- Xcode's VoiceOver service (see [Testing VoiceOver](../developer/testing-voiceover.md#the-formatted-text-tests)) cannot press a paragraph or a part button or make the two-finger double tap, so these are left to hand checks:
  - a double tap on a paragraph and on Next part, and the two-finger double tap with Play from VoiceOver's place on;
  - that VoiceOver lands on the new part when a part is shown, and the swipes from the text to Play in a long chapter.
