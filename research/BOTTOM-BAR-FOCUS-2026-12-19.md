# VoiceOver and the iPhone's bottom bar: what is known (B104)

Written on December 19, 2026 by `fr87check`, who checked Folder Settings on the iPhone (FR87), for the agents who take over VoiceOver's focus (B104).
After a sheet opened from the Library's bottom bar closes, VoiceOver is on Back and not on the button that opened it.
That is measured; why it happens is my reading, and nobody has heard a cure yet.

## What was measured

[Run 50486748610](https://github.com/AERobertAI/TextMouth/actions/runs/50486748610): the iPhone 17 simulator, iOS 27.2, with VoiceOver turned on by the test.
Each sheet was opened with the first button of the bottom bar and closed with Done.
VoiceOver's last words were read every quarter of a second for 3 seconds after Done had gone, and then it was moved one element back and one forward.

Three closings:

1. Folder Settings, in the folder Lectures: the screen set its focus state to the button 0.35 seconds after the sheet's `onDismiss`.
2. Feed Settings, in a feed's folder: the same request.
3. Feed Settings, with no request at all.

All three ended alike:

- **What VoiceOver said:** "Done Button" in the first two or three readings, then "Library Back button" in all the rest.
  It never said the button's name.
- **Where it was:** on Back, the first element of the screen.
  A move back said "Library Back button" again and took 2.3 seconds, as a move does where the screen ends.
  A move forward said the screen's title, such as "Lectures Heading".
- **When it got there:** between 0.75 and 1 second after Done had gone in the first closing, and between 0.5 and 0.75 in the others.

Not measured: New Folder and Sort, which asked in the same way; the way back to a row whose menu opened the sheet; a real iPhone; and the two-finger scrub, which the test service can't make.

## Why the request did nothing

The run fits two explanations.

1. **SwiftUI's focus state never reaches a button in the bar.**
   I think this is the likelier, though I found no Apple document that says so.
   UIKit draws these buttons, as `_UIButtonBarButton` (the comment on `bottomBar` in `PhoneLibraryView.swift`), from items that SwiftUI hands it.
   `accessibilityFocused` moves VoiceOver to an element of SwiftUI's own, and here SwiftUI has none, so nothing moves and nothing says so.
2. **The request came too early.**
   VoiceOver's own move to Back was heard more than half a second after Done had gone, and may have undone a request that worked.
   The run didn't record when `onDismiss` came, so the order isn't known.

## The attempt taken out

Commit b085b01cf gave up the focus state for Settings (or Folder Settings or Feed Settings), New Folder and Sort.
It had never run, so commit 644728b96 took it out before 0.6.9; `git revert 644728b96` brings it back with its tests.

- Each button has an accessibility identifier instead (`PhoneLibraryFocus.BarButton`).
- 0.35 seconds after the sheet has closed, `PhoneBarButtonFocus` looks for the `UIToolbar` item with that identifier, and takes the UIKit control under the middle of the item's frame.
- It posts `.layoutChanged` with that control, once, as `PhoneFocusRegistry` does for the reader's controls.

It rests on two things I haven't seen:

- **A `UIToolbar` in the window still has the items.**
  It doesn't draw them: in the accessibility tree my run kept, the buttons stand in an element named Toolbar, as large as the screen.
  Another project's [report](https://github.com/callstack/agent-device/issues/5240) names that element `_UIFloatingBarContainerView`.
  A [third project's](https://github.com/arnaudmaillet/core-platform-ios/issues/562) says that on iOS 27 a toolbar's glass is outside the `UIToolbar`'s view tree.
- **SwiftUI gives the item the identifier.**

`PhoneBarButtonFocusTests` checks both without VoiceOver, and lists every view of the window if it fails.
If no control is found, nothing is asked, and VoiceOver stays on Back.

## The ways to try

The scratch test in the appendix looks for the button in three places, writes what it finds in each, and uses the first view found:

- `toolbar`: b085b01cf's, by the item of a `UIToolbar` in the window.
- `any item`: by that item, or the one among the `toolbarItems` the screen gave its navigation controller, whichever view draws it.
- `identifier`: by a view's own identifier, with no item, which would serve a navigation bar too.

Then it asks for VoiceOver's focus in these ways:

- `none`: asks for nothing, to show where VoiceOver goes by itself.
- `control`: as b085b01cf asks.
- `control-now`: the same, the moment the sheet has closed.
  If it works, VoiceOver might land once, with no stop on Back.
- `screen-now`: `.screenChanged` with the control, the moment the sheet has closed.
  It says where to start on a new screen, so it might replace VoiceOver's own move.
- `screen`: the same after 0.35 seconds.
- `item`: `.layoutChanged` with the `UIBarButtonItem` itself, the least code, if VoiceOver takes the item for its button.

Three more are not written:

- **SwiftUI's state, late:** put `accessibilityFocused` back, and set the state 1.5 seconds after the sheet has closed.
  Only this tells the two explanations apart.
  If it lands, none of the UIKit code is needed.
- **A bar in a view of its own,** which doesn't change as a sheet opens and closes.
  If SwiftUI remakes the bar's items at each change (a guess), VoiceOver loses the one it was on, and keeping them might let it return by itself.
- **UIKit buttons of our own in the bar,** registered in `PhoneFocusRegistry`.
  They would have to keep four icons in reach at the largest text size and pass Apple's audit (B41).

## Sending the test

- On a scratch branch that never merges, revert 644728b96 and put the appendix in.
- Send it with `github_run.run_remotely`, with the request keys `"voiceover_probe": true` and `"ios_ui_classes": ["PhoneFolderSettingsVoiceOverUITests", "PhoneBarButtonFocusTests"]`.
- My run took 36.5 minutes, 25 of them for its 21 tests.
  Under VoiceOver a tap took 5.5 to 7.5 seconds, a double tap 1.1 to 1.7, and a move 0.5.
  I reckon 20 seconds for each way, so under 3 minutes for each scratch test; the runner stops a test at 5.
- `launch` sets `continueAfterFailure` to false, so set it to true after the launch.
  My tests stopped at the first failure, and the way back to a row was never heard.
- One landing proves little, so the scratch tests try the likeliest ways more than once.
  Every tenth of a second they write what VoiceOver said last, so a stop on Back before the button shows.

## The same fault elsewhere

By reading, Add Bookmark in the Bookmarks sheet (`PhoneBookmarksSheet.swift`) should fail alike: it is a `Label` in the navigation bar, given focus by `accessibilityFocused`.
`PhoneBarButtonFocus` looks only in a `UIToolbar`, so it can't help there; finding a view by its own identifier could.

## Appendix: the scratch test

It type-checks beside the files of a9c5a053c, which has b085b01cf in it, and has never run.
Its comments call b085b01cf's code the branch's.

### The app's side

In `TextMouth/Platform/iOS/Views/PhoneBarButtonFocus.swift`, this takes the place of `focus(on:)`.
With no ways given it asks as b085b01cf does.

```swift
    static func focus(on identifier: String) {
        // SCRATCH: each request uses the next way; with none given, every request is the branch's, "control".
        let way = scratchWays[min(scratchRound, scratchWays.count - 1)]
        scratchRound += 1
        let delay = way.hasSuffix("-now") ? 0 : PhoneListFocus.settleDelay
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            let found = scratchFound(identifier)
            scratchNote(way, identifier, found: found)
            let target: NSObject? = switch way {
            case "none": nil
            case "item": scratchItem(marked: identifier)
            default: found.lazy.compactMap { $0.view }.first
            }
            guard let target else { return }
            UIAccessibility.post(notification: way.hasPrefix("screen") ? .screenChanged : .layoutChanged, argument: target)
        }
    }

    /// SCRATCH: how many requests were made.
    private static var scratchRound = 0
    /// SCRATCH: the way each request uses, in turn; the last goes on.
    private static let scratchWays = (ProcessInfo.processInfo.environment["TEXTMOUTH_BAR_WAYS"] ?? "control")
        .split(separator: ",").map(String.init)

    /// SCRATCH: every window of the app.
    private static var scratchWindows: [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    }

    /// SCRATCH: `view` and every view under it.
    private static func scratchViews(_ view: UIView) -> [UIView] {
        [view] + view.subviews.flatMap { scratchViews($0) }
    }

    /// SCRATCH: the items of every `UIToolbar` in the windows, where the branch looks.
    private static var scratchToolbarItems: [UIBarButtonItem] {
        scratchWindows.flatMap { toolbars(under: $0) }.flatMap { $0.items ?? [] }
    }

    /// SCRATCH: the items the screen on top of each navigation controller gave its bottom bar, whichever view draws them.
    private static var scratchScreenItems: [UIBarButtonItem] {
        scratchWindows.compactMap(\.rootViewController)
            .flatMap { Array(sequence(first: $0, next: \.presentedViewController)) }
            .flatMap { scratchScreenItems(under: $0) }
    }

    /// SCRATCH: the same, for `controller` and the controllers under it.
    private static func scratchScreenItems(under controller: UIViewController) -> [UIBarButtonItem] {
        ((controller as? UINavigationController)?.topViewController?.toolbarItems ?? [])
            + controller.children.flatMap { scratchScreenItems(under: $0) }
    }

    /// SCRATCH: the bar's item marked `identifier`, from either place.
    private static func scratchItem(marked identifier: String) -> UIBarButtonItem? {
        (scratchToolbarItems + scratchScreenItems).first { $0.accessibilityIdentifier == identifier }
    }

    /// SCRATCH: the control under the middle of the item marked `identifier`, in whichever window shows it.
    private static func scratchControl(marked identifier: String) -> UIControl? {
        guard let item = scratchItem(marked: identifier) else { return nil }
        return scratchWindows.lazy.compactMap { window -> UIControl? in
            guard let frame = item.frame(in: window),
                  let touched = window.hitTest(CGPoint(x: frame.midX, y: frame.midY), with: nil)
            else { return nil }
            return sequence(first: touched, next: \.superview).lazy.compactMap { $0 as? UIControl }.first
        }.first
    }

    /// SCRATCH: what each lookup finds for the button marked `identifier`: the branch's, by a `UIToolbar`'s item; by the
    /// item from either place; and by the view's own identifier. The first that finds a view is the one VoiceOver is given.
    private static func scratchFound(_ identifier: String) -> [(lookup: String, view: UIView?)] {
        [
            ("toolbar", control(marked: identifier)),
            ("any item", scratchControl(marked: identifier)),
            ("identifier", scratchWindows.flatMap { scratchViews($0) }.first { $0.accessibilityIdentifier == identifier }),
        ]
    }

    /// SCRATCH: what each lookup found, on every window's identifier, where the test reads it.
    private static func scratchNote(_ way: String, _ identifier: String, found: [(lookup: String, view: UIView?)]) {
        /// A view's class, spoken name, whether VoiceOver takes it for an element, and place.
        func name(_ view: UIView?) -> String {
            guard let view else { return "none" }
            return "\(type(of: view)) \"\(view.accessibilityLabel ?? "nil")\" element \(view.isAccessibilityElement) \(view.convert(view.bounds, to: nil))"
        }
        /// Each item's identifier and spoken name.
        func names(_ items: [UIBarButtonItem]) -> [String] {
            items.map { "\($0.accessibilityIdentifier ?? "nil")/\($0.accessibilityLabel ?? "nil")" }
        }
        let note = (["way \(way)"] + found.map { "by \($0.lookup): \(name($0.view))" }
            + ["toolbars' items \(names(scratchToolbarItems))", "screens' items \(names(scratchScreenItems))"]).joined(separator: "; ")
        for window in scratchWindows { window.accessibilityIdentifier = note }
    }
```

### The interface tests

In `TextMouthiOSUITests/PhoneFolderSettingsVoiceOverUITests.swift`, these join the class's own tests.
They use Sort at the top of the Library, which needs no book and no typing.

```swift
    /// SCRATCH: every way once, with what VoiceOver does when nothing is asked of it first.
    func testScratchEachWayBackToSort() throws {
        try tryWays(["none", "control", "control-now", "screen-now", "screen", "item"])
    }

    /// SCRATCH: the four ways that differ only in when and how they ask, again, in another order.
    func testScratchTheFourWaysAgain() throws {
        try tryWays(["control", "screen-now", "control-now", "screen", "control", "screen-now", "control-now"])
    }

    /// SCRATCH: each of `ways` of giving VoiceOver the bar's button, in turn, on Sort at the top of the Library: what
    /// VoiceOver says as the sheet closes, where it is then, and what the app found.
    private func tryWays(_ ways: [String]) throws {
        try requireVoiceOver()
        guard #available(iOS 27.0, *) else { throw VoiceOverProbeUITests.needsIOS27() }
        let service = try voiceOverService()
        let app = try launch(sendingBookAt: nil, environment: ["TEXTMOUTH_BAR_WAYS": ways.joined(separator: ",")])
        continueAfterFailure = true
        let sort = button(beginning: "Sort books by", in: app)
        XCTAssertTrue(sort.waitForExistence(timeout: Self.patience), "The Library has no Sort:\n\(app.debugDescription)")
        let record = VoiceOverProbeRecord(place: "bar-ways", budget: 240)
        turnVoiceOverOffAtTheEnd(service, record: record)
        try turnOn(service, record: record)
        let cancel = app.buttons["Cancel"]
        for way in ways {
            record.note("way \(way)")
            try pressUnderVoiceOver(sort, called: "Sort", until: { cancel.exists }, service: service, record: record)
            try pressUnderVoiceOver(cancel, called: "Cancel", until: { !cancel.exists }, service: service, record: record)
            _ = listen(service, record: record, after: "Cancel, way \(way)", for: 2.5, every: 0.1)
            record.speech("way \(way) moveBackward") { try service.moveBackward() }
            let place = record.speech("way \(way) moveForward") { try service.moveForward() }
            record.note("way \(way) ended on \(place ?? "nothing"); \(app.windows.allElementsBoundByIndex.map(\.identifier))")
        }
    }
```
