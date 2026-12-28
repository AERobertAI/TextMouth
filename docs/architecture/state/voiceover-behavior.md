# What VoiceOver does, and how sure we are
<!-- id: voiceover-behavior; keys: VoiceOver rules, screen reader, sources, measured, braille display, WebKit, Chrome, Firefox; src: TextMouth/Services/VoiceOverArrival.swift, TextMouth/Services/VoiceOverAnnouncer.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

VoiceOver's rules are published nowhere, so each rule here ends with how it is known:

- *measured*: by TextMouth's own runs, with the count and the system; these win over every other source.
- *read in public code*: in WebKit, Chrome or Firefox, whose authors met the rule; the file is named.
- *Apple says*: in a header of the 27.2 SDK or in the VoiceOver User Guide.
- *reported*: in a public bug report, by its number at bugs.webkit.org; not proven.

Where TextMouth lands VoiceOver, and every count behind it, is in [Where VoiceOver lands](voiceover-landing.md) and is not repeated.
The public code was read at WebKit 3cf0e887a3fa, Chrome 09fbda942670 and Firefox 75dd3802a34c.

## The place VoiceOver stands on
<!-- id: voiceover-behavior-place; keys: focus notice, destroyed element, replaced element, same task, AXFocusedUIElementChanged, UIElementDestroyed, stale focus; src: TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Platform/macOS/Views/LongList.swift, TextMouth/Platform/iOS/Views/VoiceOverFocus+iOS.swift -->

The Mac:

- AppKit hands a notice to VoiceOver only once VoiceOver has registered for it, and a new process is too young for that, so WebKit sends a page's load notice from the app's own process (read in public code: WebKit, AXObjectCacheMac.mm).
- At a focus notice VoiceOver at once asks the app for its focused element, and where the answer is old or nothing it doesn't move (read in public code: WebKit, AXObjectCache.cpp and AXObjectCacheMac.mm).
  The notice itself crosses to VoiceOver's process later than the call returns.
- A focus notice for the element VoiceOver is on is ignored (read in public code: Chrome, browser_accessibility_manager_mac.mm; measured: [Current Heading](voiceover-landing.md#current-heading-a-landing-asked-for-again)).
  Chrome makes a new element to be heard again, and keeps the old one alive for a second, or the new one isn't said.
- VoiceOver doesn't move when the focus goes to an element that holds the one it is on, as long as that one still answers (read in public code: WebKit, AXObjectCache.cpp).
  So an element that is only hidden keeps VoiceOver; measured the same way in Plain Text, 35 of 35 ([Out of Plain Text](voiceover-landing.md#out-of-plain-text-to-play)).
- Focus set on an element made in the same turn is often not followed, and a frame later it is (reported: 324278, 314893, 327619, macOS 26 and 27.0).
  TextMouth asks a turn after its marked control reaches the window, and VoiceOver followed 305 of 305 such requests (measured, macOS 27.2).
- An element that is no view may post notices only if it lives as long as what it stands for, posts the destroyed notice as that goes, and answers yes to `accessibilityNotifiesWhenDestroyed` (Apple says: NSAccessibility.h).
  Firefox and Chrome both post the destroyed notice.
  A `LongListElement` posts none, and VoiceOver was on the next bookmark 0.33 seconds after a Delete all the same, 20 of 20 (measured).
- A notice from an element that has no window can hang AppKit, and VoiceOver then says that the app is not responding (read in public code: Chrome, ax_platform_node_mac.mm).
- An element without height or width doesn't exist for VoiceOver (read in public code: Chrome, browser_accessibility_cocoa.mm).
- An element's vertical place is counted from the first screen's height, whichever screen its window is on; its own height stays as it is (read in public code: Firefox, MacUtils.mm).

The iPhone:

- A screen change names "a new view" over most of the screen, a layout change one element that came or went, and both may name where VoiceOver should go (Apple says: UIAccessibilityConstants.h).
- After a sheet closes VoiceOver goes to its opener and then on to what lies where it stood in the sheet (reported: 273635); TextMouth sees the same two landings (measured, [the arrival rules](voiceover-landing.md#where-voiceover-lands)).
- VoiceOver's place lags behind the focus while the screen animates or scrolls (reported: 317754).

## A request to go to another element
<!-- id: voiceover-behavior-requests; keys: lab, layout change, screen changed, second request, same window, own landing, long text, second window; src: TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Services/VoiceOverArrival.swift -->

Measured on the Mac in a small test app of its own (eight runs, 1,600 tries, macOS 27.0.1), with the request TextMouth makes: SwiftUI's notice of a changed screen, which names the element.

- In a window that has just opened, VoiceOver follows it: made as VoiceOver lands there by itself 30 of 30, and before that landing 30 of 30.
  It follows even 2 seconds after that landing, 30 of 30, so what counts is that VoiceOver chose the place itself, not the time.
  TextMouth's own requests before the landing were lost, 0 of 17, so it goes on waiting for the landing.
- A later request to another control of the same window isn't followed: VoiceOver stayed on a button 329 of 329 times, SwiftUI's or AppKit's, on a short text 30 of 30, and on a text field with the keyboard 30 of 30.
  It lands on its own element again 0.27 seconds after the request, without a word.
  It makes no difference whether a request (0 of 20), the keyboard (0 of 30) or the listener's own VO-Right (0 of 20) had brought it to its button.
- It is followed when VoiceOver loses its own element in that moment: hidden from it, removed, or only renamed, 30 of 30 each, and a long text hidden from it 30 of 30.
  With its button dimmed, or replaced by a new one of the same name, it stays, 0 of 30 each.
  A target that is made in that moment, or 0.1 seconds before, changes nothing, 0 of 30 each.
- How soon the request comes makes no difference: it was lost 0, 0.1, 0.3, 0.8 and 2 seconds after VoiceOver had come to the button.
  Neither does how it is made: SwiftUI's or AppKit's notice of a changed layout, a notice that the focus has changed, or two requests 0.3 or 1.2 seconds apart, 0 of 30 each.
- Out of a text that is much higher than its scroll area VoiceOver goes each time: 30 of 30 with 200 words in an area of 120 points, 30 of 30 with 2,000, and 30 of 30 with 2,000 in AppKit's label.
  It stays on what the area shows whole: a text of 60 words, one word and a button there, 0 of 30 each, and a text of 120 words without a scroll area, 0 of 30.
  An AppKit text view keeps it all the same: 200 words in such an area 30 of 30, and TextMouth's Plain Text 35 of 35 ([Out of Plain Text](voiceover-landing.md#out-of-plain-text-to-play)).
- The keyboard, moved to a button of the same window, takes VoiceOver along within 0.04 seconds, 60 of 60, and VoiceOver says the button once.
  With a request in the same moment it stays where it was, 0 of 30.
- SwiftUI's focus state (`AccessibilityFocusState`) takes it along too, 30 of 30, but then VoiceOver adds "1 updated item" each time.
- A request into a second window that opened 0.1 seconds before is followed, 30 of 30.
- So is one into a sheet, 0.1 seconds after it opened 120 of 120 and 0.8 seconds after it 30 of 30, whether the keyboard, a request or VO-Right had brought VoiceOver to its button.
  It lands on the sheet's first control before that, and breaks the control's name off after about 0.35 seconds if the request comes at once.
  In these sheets VoiceOver landed directly; in TextMouth's it came over the window beneath first, and then ignored 49 of 49 ([where the keyboard leads](voiceover-landing.md#where-the-keyboard-leads-voiceover-on-the-mac)).
- As a sheet closed, VoiceOver went to the window's first text field and not to the button a request named, 30 of 30.
- A little later it does follow: 0.7 seconds after the question over Kept Copies had closed, a request took VoiceOver to the next row's button in 20 of 20, 13 of them from the list's heading, within 0.35 seconds (measured in TextMouth, `vo-kept`).
  By itself it had come back to that heading in 20 of 24, since the row it came from was deleted, to nothing in 3, and to the next row in 1.

## The keyboard and VoiceOver's cursor
<!-- id: voiceover-behavior-keyboard; keys: keyboard focus, first responder, cursor tracking, web view, press, modal, menu closed, AXPress; src: TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift, TextMouth/Platform/macOS/Views/LongList.swift -->

- Which of the two leads in TextMouth's windows is measured case by case: [Where the keyboard leads](voiceover-landing.md#where-the-keyboard-leads-voiceover-on-the-mac).
- On the Mac, WebKit makes its view the first responder when VoiceOver sets the focus on something in a page; on the iPhone it leaves the first responder alone on purpose (read in public code: WebKit, AccessibilityObject.cpp).
  So the keyboard came back into Formatted Text 0.4 to 0.6 seconds before VoiceOver was on its paragraph, 28 of 28 (measured, macOS 27.2).
- VoiceOver waits for the answer to a press.
  WebKit puts the pressed element's work off to a later turn "so that VoiceOver doesn't hang indefinitely" where the press opens something modal (read in public code: WebKit, WebAccessibilityObjectWrapperMac.mm).
  A `LongListElement` answers first and presses a turn later for the same reason.
- The first action an element names is the one VoiceOver takes as its press (read in public code: WebKit and Chrome).
- After a press VoiceOver asks for the element's value so fast that it can get the old one, unless the new one is set before the press returns (read in public code: Chrome, browser_accessibility_cocoa.mm).
- VoiceOver has to hear that a menu closed, or it may not tell of what changes next; a notice from a menu that is already being taken away is not reliably sent (read in public code: Chrome, Firefox mozSelectableElements.mm).
- A press through accessibility reaches a page as a click of the first mouse button with a count of 1 from WebKit 322978@main on, and with a count of 0 and no pointer events before (read in public code: WebKit, SimulatedClick.cpp).
  TextMouth's page takes either as a press while VoiceOver runs (`FormattedTextFollowPolicy.clickActivates`).

## Speech: announcements on the Mac
<!-- id: voiceover-behavior-announcements; keys: announcementRequested, priority, interrupt, queue, application element, inactive window; src: TextMouth/Services/VoiceOverAnnouncer.swift, TextMouth/ViewModels/ImportProgress.swift, TextMouth/ViewModels/FeedDownloadProgress.swift -->

- An announcement "should be posted for the application element", and its priority is required: with it VoiceOver decides to speak "immediately or after the current speech is completed" (Apple says: NSAccessibilityConstants.h).
  WebKit and Firefox post on the application, and Chrome on a window.
  TextMouth posts on a window: the one its caller names, else the key window, else the main one, and on the application where there is none (`VoiceOverAnnouncer.postingElement(for:)`).
- While the app is in front it makes no difference where it posts: from the window in front, from one behind it and from the application a sentence began within 0.08 seconds, and was whole in 46 of 48 each (measured, `vo-posted`).
  The hint of the button VoiceOver was on had cut off the other two.
- With every window of the app closed, a sentence posted on the application was whole in 40 of 40, half of them of high priority and half of medium (measured, `lab-d-closed`).
- While another app is in front nothing is spoken, from wherever it is posted: 0 of 72 (measured, `vo-posted`; read in public code for an inactive window: Chrome, ax_platform_node_mac.mm).
  TextMouth has no key window and no main one then, 24 of 24.
  So news for a listener in another app needs another voice than VoiceOver's (FR75).
- High priority stops what VoiceOver is saying (read in public code: Firefox, mozAccessible.mm).
  Posted up to 0.8 seconds after VoiceOver had landed on Play, a sentence was whole in 71 of 72, and the button's name was cut off in 71 of 72 (measured, `vo-said`).
  A report says that such a sentence is lost while VoiceOver names an element (291748, since macOS 15); none was here.
  A long name takes longer: "Deleted …", 0.6 seconds after the landing on a copy's row, cut the row's name off in 18 of 18 (measured, `vo-kept`).
- Medium and low priority wait for the name: posted 0.1 to 0.8 seconds after the landing, the name and then the sentence were whole in 108 of 108, and in 180 of 180 at VoiceOver's fastest rate (measured, `vo-said`, `vo-said-fast`).
  Posted in the moment of the landing, they came in place of the name, which was never said in 35 of 36.
  So `VoiceOverLanding.whenArrived(in:_:)` has words wait until 0.15 seconds after the landing.
- VoiceOver's own move cuts an announcement off: "Jumped to page 6." was broken off in 73 of 84 jumps to another chapter, as the panel closed and VoiceOver went elsewhere (measured, macOS 27.0.1, B343).
- VoiceOver's words about a selection do the same: Return selects a field's text again, and "200 selected" broke off the reason why a page number was refused, said in that moment, in 15 of 15 (measured, `refused`, B368).
  With medium priority and 0.15 seconds after Return it was whole in 10 of 10, after "200 selected" (`VoiceOverAnnouncer.afterFieldSelectsItsText`).
- A sentence said 0.6 seconds after a sheet closed was heard whole (measured; `VoiceOverAnnouncer.afterSheetDelay`).
- The Mac sends no notice of an announcement's end.
- `VoiceOverAnnouncer.audioIsBusy` is always false on the Mac, so what `announceProgress` holds back on the iPhone while a book plays is said on the Mac.

## Speech: announcements on the iPhone
<!-- id: voiceover-behavior-announcements-iphone; keys: announcementDidFinish, announcementWasSuccessful, dropped announcement, cut off, sheet opens, flick, empty announcement; src: TextMouth/Services/VoiceOverAnnouncer.swift -->

- High priority interrupts and "cannot be interrupted once started"; default interrupts and can be interrupted by the next thing said; low waits until other speech has ended (Apple says: UIAccessibilityConstants.h).
- What becomes of a sentence when the app moves VoiceOver to the button beside it, at once or up to 0.3 seconds after the post (measured, iOS 27.2, `vo-beside`, 266 sentences):
  - Of low or default priority and already begun: broken off by the landing in 109 of 109, and the app was told "not said" then, half a second later at the most.
  - Of low priority and still behind a button's name: dropped, never said, 33 of 33.
    The app hears "not said" only with the next announcement, so a missing notice doesn't mean that a sentence was said (B372; reported too: 337128, on iOS 27 and not on iOS 26).
  - Of high priority: it goes on through the landing, 53 of 53, and the button's name follows whole.
  - With nobody moving VoiceOver: whole in 71 of 71; behind a button's name it began 1.3 seconds after the post.
- As a sheet opens or closes, VoiceOver leaves the old screen about 0.1 seconds later, and lands in the new one 1.3 seconds after that (measured, iOS 27.2, `vo-screens`, 86 sentences).
  - A sentence that has begun falls silent half a second after VoiceOver left, and the app is told then that it was said, 72 of 72.
    In 42 of them half of it was missing.
    VoiceOver is on nothing in that moment (`VoiceOverAnnouncer.place`), and it was on an element at the end of 14 of 14 that nothing disturbed.
  - One that waits behind a name is dropped, 14 of 14, and "not said" comes as VoiceOver lands.
  - `VoiceOverAnnouncer.onceLanded` holds back words that come between the two moments (B232).
- As a page of a navigation stack comes in or goes, a sentence that has begun falls silent, and the app is told that it was said, 127 of 127 (measured, iOS 27.2).
  In a stack of SwiftUI's, as all of the app's are, that happens as the page comes to rest, 0.5 to 0.65 seconds after it was chosen (`vo-stacks`, 80 sentences).
  In one that UIKit alone made it happens after 0.1 seconds, with the page still on its way (`vo-pushes`, 47).
  VoiceOver may still be on an element of the old page then, so its place tells nothing.
  Another page is in front than as the sentence was posted, or one is still on its way (`VoiceOverLanding.pageInFront`).
  Posted while a page was on its way already, a sentence was cut off as well, 27 of 28 (`vo-app-pages`).
- The listener's own flick cuts a sentence off at once, and the app is told "said" in 32 of 39 (measured, `vo-movers`, `vo-screens`).
  One that waits behind a name is dropped, and "not said" comes at once in 31 of 34 (`vo-asks`).
- A request that names the element VoiceOver is on already, or a change without an element, disturbs no sentence, and VoiceOver lands nowhere anew: 64 of 64 (measured, `vo-again`).
- A second announcement of low priority waits for the first.
  The app is told "not said" of the first in that moment, though it is said whole: 53 of 53 (measured with a blank one, `vo-asks`).
- An empty announcement cuts off what VoiceOver is saying, a sentence in 11 of 11 and a button's name in 15 of 15 (measured, `vo-asks`), so `VoiceOverAnnouncer.announce` drops it.
- So the app can't go by iOS's word alone (Apple says that it tells whether an announcement was said to its end).
  `PhoneAnnouncementWait` weighs it with VoiceOver's landings, and TextMouth posts a lost result again, three times at most (`AnnouncementResults`).
  A result that a new screen cut off is then heard whole in 16 of 16, against 0 of 16 by iOS's word alone, and one dropped as the app moved VoiceOver in 15 of 15, against 0 of 15 (measured, `vo-results`).
  One that a page cut off comes again on the new page: between the app's own Library and reader 69 of 71 were heard whole, and the test's own end cut off the two others (measured, `vo-app-pages-r3`).
  One that another announcement follows is said once in 15 of 15, where it was said twice in 16 of 16.
- A control with the trait `startsMediaSession` starts sound "that should not be interrupted by output" of VoiceOver's (Apple says); the iPhone's Play has it.

## What VoiceOver says by itself
<!-- id: voiceover-behavior-own-words; keys: updated item, Current location, current item, aria-current, title changed, value changed, percent, said twice; src: TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/Services/FormattedText/FormattedTextFollowPolicy.swift -->

- "1 updated item": a layout-changed notice carries a list of the elements "added or changed" (Apple says: NSAccessibilityConstants.h), and SwiftUI's focus state sends one; VoiceOver added the words in 77 of 79 openings (measured, macOS 27.2, B241).
  TextMouth's own request names one element and no list.
- "Current location" on the iPhone: said each time a page sets `aria-current`, wherever VoiceOver is (measured, iOS 27.2; reported: 336502 on iOS 27.2.1 and 27.4, 284874 since iOS 18).
  On the Mac WebKit posts a notice of its own for it (read in public code: AXObjectCacheMac.mm), and Chrome found none; what VoiceOver says there is not measured.
- On the iPhone, WebKit itself announces the new name of the element that has a page's focus when its label or its text changes (read in public code: WebKit, AXObjectCacheIOS.mm).
- Chrome and Firefox found no notice on the Mac for a changed description, a changed role, or a control that was dimmed (read in public code), so VoiceOver learns of those when it asks again.
  WebKit posts a changed name as a changed title (read in public code: AXObjectCacheMac.mm).
- A check box and a radio button should post a value change "whenever accessibilityValue changes", so not at a press that changes nothing (Apple says: NSAccessibilityProtocols.h).
- A range control without a value description is said as a percentage (read in public code: Chrome).
- A group is read only if its name is its description, not its title, and a title element counts only on a control (read in public code: Chrome, ax_platform_node_cocoa.mm).
- A name is said twice when a label holds its own control, or is a block that ends in a space (read in public code: Firefox, mozAccessible.mm).
- Positions that an app counts itself make VoiceOver drop "N of N" for the last item; its own count of the children is right (read in public code: Chrome).
- A test tool is served differently from VoiceOver: WebKit asks who the client is at each request, and the iPhone decides once for each process whether a web text's value is its words (measured, iOS 27.2, B356; read in public code: WebKit, AXObjectCacheMac.mm).

## Braille
<!-- id: voiceover-behavior-braille; keys: braille display, flash message, alert duration, status cells, panning, auto advance, aria-braillelabel, SSML; src: TextMouth/Services/VoiceOverAnnouncer.swift, TextMouth/Platform/iOS/Views/Reader/PhoneBookTextView.swift, TextMouth/Views/Reader/FormattedTextScript.swift -->

Nothing here is measured: no run of TextMouth's has had a braille display.

- An announcement is shown on the display as well as spoken, for a few seconds, and then the line that was there comes back (read in public code: Chrome, browser_accessibility_manager_mac.mm).
  How long is the listener's setting, "Show alert messages for duration" on the Mac (Apple says: VoiceOver User Guide, Braille, Layout).
  So every sentence TextMouth announces takes the line away from somebody who reads the book there.
- The general status cell's dots 1 and 2 stand for unread and read announcements, and dots 7 and 8 say that the line can be panned (Apple says: User Guide, Braille, Status).
- The display shows the items to both sides of VoiceOver's cursor unless the listener turns that off, and marks the cursor with dots 7 and 8 (Apple says: User Guide, Braille, Layout).
- A pan moves by the display's width, status cells included, with words wrapped whole; with Auto Advance the display goes to the next line by itself after a set time (Apple says).
- "Turn pages when panning" is for Books alone on the Mac (Apple says).
  On the iPhone an element with the trait `causesPageTurn` is scrolled on by VoiceOver when its content is read to the end, until the content stops changing (Apple says: UIAccessibilityConstants.h); the iPhone's plain text has it, and Formatted Text has not.
- To have the line written anew for an element whose words changed, Chrome replaces the element, which also has it spoken again (read in public code: Chrome, browser_accessibility_mac.mm).
- A page can give braille its own words with `aria-braillelabel` and `aria-brailleroledescription` (read in public code: WebKit WebAccessibilityObjectWrapperIOS.mm, Firefox mozAccessible.mm).
- With `AXSpeechAttributeSSML` on a range, speech follows the fragment while "the visible and Braille-rendered text remain unchanged" (Apple says: AXAttributeConstants.h, from 27.0).
- In iOS 18.0 announcements came in uncontracted braille though contractions were on; that is cured since 18.1 (reported: AppleVis).
- Braille characters that stand in a text come out as blank cells with the table that VoiceOver has by itself for English (measured, macOS 27.0.1, `lab-cells`).
  That was so in a SwiftUI label, a label of such characters alone, a text view, and a web page's `aria-braillelabel`.
  The liblouis tables that macOS brings keep each as its own cell (read in their files: `braille-patterns.cti`, which 159 of them take in).
  So whether such a text can be read depends on the table that the listener chose, and no public interface tells an app which one that is.
- On a Mac without a braille display, VO-Command-F9 shows the line that a display would have: raised dots are yellow, the others gray (measured, `lab-cells`).

## Web pages
<!-- id: voiceover-behavior-web; keys: WKWebView, AXLoadComplete, remote element, aria-hidden, mark element, role text, heading level, link pieces; src: TextMouth/Views/Reader/FormattedTextScript.swift, TextMouth/Views/Reader/FormattedTextCoordinator.swift, TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift, TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift -->

Both:

- `aria-hidden` doesn't hide the element that has the focus, nor the page's body (read in public code: WebKit, AccessibilityObject.cpp).
- A paragraph that holds a `mark` element is said as "Highlighted" and loses the words before the mark (reported: 268110, to Safari 26.2).
  TextMouth paints with CSS highlights, which change nothing VoiceOver reads.
- VoiceOver's cursor and its scrolling go to the wrong place for an element that wasn't painted when WebKit first made its object, as below the window's edge (reported: 335662, cured after 27.2).

The Mac:

- A page's elements live in WebKit's own process, and the web view answers with one remote element for the focus and for every point; it has none while that process is suspended (read in public code: WebKit, WebViewImpl.mm).
  That is why AppKit names another element as VoiceOver lands on a paragraph ([VoiceOver in a web page](voiceover-landing.md#voiceover-in-a-web-page)).
- At a page's load notice VoiceOver "moves focus to the web content", and may read the whole page, "sometimes even when the window is minimized" or another window is in front (read in public code: Chrome, browser_accessibility_manager_mac.mm).
  TextMouth's pages don't do that: as a playing book went into its next chapter and Formatted Text loaded the page, VoiceOver said nothing and stayed on its element in 108 of 108.
  A third of those were with the book in front, a third with another app and a third with TextMouth's Library (measured, `vo-chapters`, macOS 27.0.1); Plain Text, where nothing loads, was as quiet, 90 of 90.
  The iPhone is as quiet: 70 of 70 in Formatted Text, though its view tells of a changed layout at each page, and 75 of 75 in Plain Text (measured, `vo-chapters-iphone`, iOS 27.2).
- In a page a moved selection is posted on the page's top element and on the one that holds it (read in public code: WebKit, AXObjectCacheMac.mm).
- Rotor lists and "next heading" are answered by one search call with a count of results, -1 for all (read in public code: Chrome, WebKit).
- A group with nothing in it carries a subrole by which VoiceOver passes over it (read in public code: Chrome).

The iPhone:

- A heading is no element: its texts are, with the header trait and the level as their value.
  A link is one element only when it holds plain text alone, and text that is only spaces is none (read in public code: WebKit, WebAccessibilityObjectWrapperIOS.mm).
  So a paragraph with a link is three stops, which is why VoiceOver was on the word before the link after Cancel (measured, iOS 27.2, FU46).
- VoiceOver presses at the element's click point, not at the middle of its frame (read in public code: WebKit).
- A press sent two pointer-down events to pages that listen for touches or pointers, until WebKit 324488@main (reported: 328499); TextMouth's page listens for clicks alone.
- VoiceOver jumped to a page's top from paragraphs in a container that can take focus and is taller than the screen (reported: 175737, gone in iOS 27.5).

## Lists, sliders and speed
<!-- id: voiceover-behavior-lists-speed; keys: slider, increment, setAccessibilityValue, long list, quadratic, not responding, main thread, tab panel; src: TextMouth/Views/HintedSlider.swift, TextMouth/Platform/macOS/Views/LongList.swift, TextMouth/Platform/PlatformControlStyles.swift -->

- After an increment or decrement VoiceOver at once sets the slider's value to 5% of its range, and Chrome refuses that call so its sliders don't stick there (read in public code: Chrome, ax_platform_node_cocoa.mm).
  `SteppedSlider` accepts the call and puts the value on its nearest step; what VoiceOver sends to an AppKit slider is not measured.
- On the iPhone a labeled row (SwiftUI's `LabeledContent`) that is hidden from VoiceOver keeps its label as a stop: a slider under such a row had two stops with one name (measured, iOS 27.2, 4 of 4 walks; none of 4 with plain texts, or with the whole row as one element).
  So make the row and its control one element, as `PhoneSliderRow` is.
- VoiceOver asks about every row it is given before it lands and again as it speaks, and SwiftUI's cost grows with the square of the rows (measured: [the one list](voiceover-landing.md#the-one-list-of-headings-bookmarks-and-search-in-book)).
  WebKit met the same on the iPhone: walking a container by index must not build the whole list each time (read in public code: WebAccessibilityObjectWrapperIOS.mm).
- What a hidden tab holds should not be given, or VoiceOver walks through it (read in public code: Firefox, mozActionElements.mm).
  Rows beyond the window's edge may be: a `LongList` gives 100 to each side, and VoiceOver was right in 56 of 56 openings (measured).
- Every question is answered on the main thread, so a busy main thread is silence, and then "not responding" (read in public code: Chrome; WebKit answers VoiceOver from a thread of its own for that reason).
- Very large texts have made VoiceOver call Safari not responding (reported: 297103, 294055); TextMouth keeps a page to 200,000 units, and VoiceOver's speed above that is not measured.
- An element whose label or value changes too often for notices has the trait `updatesFrequently` on the iPhone, and VoiceOver asks it again by itself (Apple says).

## Where a source and TextMouth disagree
<!-- id: voiceover-behavior-disagreements; keys: contradiction, slider value, progress while playing, cases to measure; src: TextMouth/Services/VoiceOverAnnouncer.swift, TextMouth/Views/HintedSlider.swift -->

Each is a case to measure, and until then what was measured stands.

- Nearly all of the Mac's sentences are high, so one that comes within a second of a landing takes away the name of what VoiceOver is on.
- Chrome refuses VoiceOver's set-value on a slider; `SteppedSlider` takes it.
- The comment on `announceProgress` says automatic news never competes with a book; on the Mac it does.
