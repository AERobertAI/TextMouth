# Hosted tests: windows, controls, and waits
<!-- id: hosted-test-views-waits; keys: hosted view tests, NSHostingView, accessibility tests, waiting; src: TextMouthProductionTests/AccessibilityTestSupport.swift, TextMouthProductionTests/ViewsAndWindowsTestSupport.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).
What a hosted test must keep apart from the app and from the next test is in [The hosted-test sandbox](hosted-test-sandbox.md).

## Hosted windows and accessibility controls
<!-- id: hosted-windows-accessibility-controls; keys: GitHub Actions runner, accessibility tree, ClientControl, accessibleControls, title text, placeholder; src: TextMouthProductionTests/ReaderTextAreaTests.swift, TextMouthProductionTests/AccessibilityTestSupport.swift, TextMouthProductionTests/AccessibilityTestSupportTests.swift -->

How a test names what VoiceOver would say of a hosted control.

- Owner: `accessibleControls(in:)` (TextMouthProductionTests/AccessibilityTestSupport.swift), which lists every element VoiceOver can land on in a hosted window, read through the accessibility server (see below), on the development Mac and on a GitHub Actions runner alike.
  A selectable Text appears as one static text whose value a test reads (ReaderTextAreaAccessibilityTests).
  The window is a `SilentTestWindow`, which plays no alert sound for a key no view takes (see [Speech a hosted test makes](hosted-test-sandbox.md#speech-a-hosted-test-makes)).
- A control's name is `ClientControl.label`: its description, else its title, else the text of the element that titles it, else, only while a text field is empty, its placeholder.
  A filled field speaks no placeholder, so a field named by its placeholder alone has no name once it holds text.
- A static text that titles a control is that control's name and no control of its own; one that titles another text stays, since a text's spoken words are its value.
- `control(labelled:)` requires a control: a static text or heading with the same words never stands in, so a missing control fails.
- A row's words must be spoken once: a test requires them exactly once across the element's description, title, and value, as VoiceOver speaks them.

## Hosted controls read as VoiceOver reads them
<!-- id: hosted-controls-client-read; keys: accessibility client, AXUIElement, ClientControl, ClientPopUp, SwiftUIControlDrawing, skipUnlessMenusMayOpen, macOS 27 controls, TL33; src: TextMouthProductionTests/FeedInfoRowRoleTests.swift, TextMouth/Views/Feeds/FeedInfoSheet.swift, TextMouthProductionTests/AccessibilityTestSupport.swift, TextMouthProductionTests/AccessibilityTestSupportTests.swift -->

A hosted view's controls, found and pressed through the accessibility server.
On macOS 27 a combined row with its own accessibility label can report AXUnknown.
`FeedInfoRowRoleTests` checks that the static text trait gives it AXStaticText and the value occurs once.

- Owner: the test.
  Built with the macOS 27 SDK, SwiftUI draws its pickers, checkboxes, radio buttons, and sliders itself, with no AppKit control to find as a view; switches, steppers, and text fields stay AppKit views.
  The tests therefore find, read, and press them as VoiceOver does: `clientControls(in:)`, `clientPopUps(in:)`, `clientCheckboxes(in:)`, and the like return ClientControl, ClientPopUp, ClientButton, and ClientSlider, on every macOS.
- A process may ask the server about its own windows without Accessibility permission, on the main thread only, since a press asked elsewhere stops at SwiftUI's main-thread check and ends the test host.
  The first such read turns in-process accessibility on for the rest of the process; since every test reads through the server, none skips for want of SwiftUI's own elements.
- `ClientPopUp.itemTitles` and `ClientPopUpMenu.performActionForItem(at:)` open the menu with AXPress, which is what VoiceOver's VO-Space does.
  A menu opens on the screen, so those tests call `skipUnlessMenusMayOpen()` and run only on a GitHub runner.
  AXShowMenu opens nothing on SwiftUI's own pop-ups.
- `skipUnlessSwiftUIDrawsAppKitControls()` skips with one message where `SwiftUIControlDrawing` finds no AppKit pop-up or checkbox; a probe measures that once per run, never on the view under test.
  A check of AppKit controls asks only where SwiftUI draws them, as the Settings reach check does (the Voice, Braille, Sounds, Stats, and Miscellaneous tabs draw none on macOS 27), and the Hindi braille read-back is pinned per release (liblouis 3.37.0 on macOS 27).
- A pop-up below a scroll view's fold is scrolled into view before its press, and a form hosted for a read has the frame of its window, so the window does not follow the form's width.

## SwiftUI's checkboxes and steppers in a hosted test
<!-- id: swiftui-checkboxes-steppers-hosted-test; keys: press a checkbox, switch, dropdown menu, stepper increment, click simulation, testing controls; src: TextMouth/Views/Settings/RepeatedSymbolsSettingsView.swift, TextMouthProductionTests/AccessibilityTestSupport.swift, TextMouthProductionTests/FeedUISettingsTests.swift, TextMouthProductionTests/RepeatedSymbolSettingsViewTests.swift, TextMouthProductionTests/FeedItemUIPolicyControlsTests.swift, TextMouth/Views/Feeds/FeedThresholdControl.swift -->

SwiftUI's checkboxes and steppers in a hosted test.

- Owner: the test.
  SwiftUI draws a Toggle checkbox as a button with no target and no action, so a test can read its state but not press it.
  What a checkbox's binding does belongs in static functions the test calls, as FeedThresholdControl's isOff(_:rule:), shownNumber(_:remembering:rule:), and value(off:remembering:rule:) and RepeatedSymbolsSettingsView's neverCollapses(_:) are.
  NSStepper's accessibilityPerformIncrement() on the view changes nothing, so a test raises a stepper through its accessibility element from accessibleControls(in:), as RepeatedSymbolSettingsViewTests and FeedUISettingsTests do.
  SwiftUI gives a menu Picker's NSPopUpButton no action of its own, so a test chooses an item through NSMenu.performActionForItem(at:), as a click does (FeedItemUIPolicyControlsTests).
  Where SwiftUI draws pickers and checkboxes itself (macOS 27 SDK), a test presses them through the accessibility server instead (see Hosted controls read as VoiceOver reads them).

## A hosted view's work during a wait
<!-- id: hosted-view-work-during-wait; keys: async test, test hangs, never runs, view tasks, task starvation; src: TextMouthProductionTests/AccessibilityTestSupport.swift, TextMouthProductionTests/TranscriptionSheetViewTests.swift -->

A hosted view's own work while a test waits.

- Owner: the test.
  An asynchronous test method runs as a job of the main queue, and the run loop a test spins while it waits (waitUntil, which withHostedView uses) never drains that queue.
  So a hosted view's own tasks, such as the Transcribe Audio sheet's loading and a transcription's progress, never run while an asynchronous test waits for them.
  A task a hosted view starts in an asynchronous test begins, but cannot resume after its first suspension, since the test's waits do not let the main queue run.
  A test that waits for such work is synchronous, as TranscriptionSheetViewTests' are, and so are the Transcript rows of Book Information's tests.
  Or it is asynchronous and waits with `withHostedView(_:size:awaiting:_:)`, which suspends between layouts instead of turning the run loop, so the main queue runs and the view's `.task` finishes: Feed Info's formatted description is written by one.
- A read of a pop-up's open menu works in both kinds of test, since it never uses the main queue: ClientMenuSession takes the open menu from a timer of the run loop's common modes, which fires while AppKit tracks a menu.
  A hand-off through DispatchQueue.main.async in an asynchronous test never ran, so the menu sat open until its 5-second closer and the read came back empty.
  A read that gets no menu logs a CLIENT_MENU_UNREAD line with the pop-up's state and place.

## Waits that end in time
<!-- id: hosted-test-waits; keys: MainLoopTicks, letTheMainQueueRun, waitForMainQueueTurn, waitPastLibrarySaveDebounce, WaitingTime, WAIT_HELD, TL93, B296; src: TextMouthProductionTests/HostedTestObservers.swift, TextMouthProductionTests/RunLoopWaiting.swift, TextMouthProductionTests/LibraryIndexTestSupport.swift, TextMouthProductionTests/AccessibilityTestSupport.swift -->

- XCTest waits in slices that sleep until the run loop has something to do, for at most 0.1 seconds, though what the test waits for may have come just before.
  So `MainLoopTicks`, which the test bundle's principal class registers, turns the main run loop every 5 milliseconds while the hosted tests run.
- `letTheMainQueueRun(for:)` waits out a delay of the app's in the main queue's own order: a block that the app asked for earlier, with the same delay or a shorter one, has run by then.
  So a test adds no time to spare, not even for a busy Mac.
  A delay that begins only as another ends needs a wait of its own after the first.
- `waitUntil` and `eventually` count the turns the app had, not the clock: one pass counts for a quarter of a second at most (`WaitingTime`).
  XCTest reports a runtime warning on the main thread, and its first report in a process takes seconds, so a wait by the clock could be over before the app's next turn (B296).
  A pass longer than a second prints a `WAIT_HELD` line.
- What another queue or thread does keeps no order with the main queue, so there a test needs time to spare.
  `waitPastLibrarySaveDebounce()` waits 0.8 seconds for the library's saves, which come due after 0.5 on the writers' queues, and then for a write under way.
  The write of a reading checkpoint, due within five minutes, stays pending.

## Redraw counts
<!-- id: redraw-counts; keys: view redraw, render count, SwiftUI performance, unnecessary redraw, lazy list; src: TextMouth/Views/Reader/BookSearchView.swift, TextMouth/Views/ViewBodyCounter.swift -->

Redraw counts.

- Owner: ViewBodyCounter, which each view the hosted tests measure calls on the first line of its body, SearchResultRow among them, so a test tells that the search list draws every row.
  Debug builds and the Mac candidate count each view's body evaluations by name.
  The shipping build compiles the calls to nothing.
- SwiftUI learns how to compare a view's type from the first comparison in the process, and until then draws every child of a parent that draws again.
  So a test publishes, uncounted, until three publishes in a row draw what they should (`publishUntilSteady`, `publishUntilNoneDraws`), and counts after that.
