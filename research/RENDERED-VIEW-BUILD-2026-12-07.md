# The formatted Book content (FR78): build plan

The build plan for FR78 from the answers to questions 11 to 26 of December 6, 2026, for a builder who works phase by phase from December 7.
It supersedes [the design](RENDERED-VIEW-2026-12-06.md) wherever the answers changed it; the design's research (the two routes, the lockdown, its sources) stands where this page is silent.
Line numbers are those of main at 6334ae5a9; where the code and this plan differ later, the code wins.
Every line count and size marked "estimate" is one; the probe's figures were measured on the development Mac on December 6 (What the probe measured).
Questions 28 and 29 are built as recommended until they are answered; open questions A to D are at the end.

## The names

- The three ways to show the text are Formatted Text, Plain Text, and Hidden, chosen with Show Text As (question A).
- "Page" is not used: it already means a printed page (Go to Page…, `ReaderViewModel+Pages.swift`), and the answer to Q24 asked what "the page" meant.
- Types and files say `Formatted`, never `Page`: `FormattedChapterWriter`, `FormattedTextView`, and the choice's type, `BookContentMode`.
- The text keeps the name VoiceOver knows: `aria-label` on the `html` element names the web area "Book content", as the probe read back.

## Where the code goes

- The writers and the plain rules (following, focus, window, links) go in `TextMouth/Services/FormattedText/`, the script and the coordinator in `TextMouth/Views/Reader/`.
- Both apps compile those folders: the iPhone target leaves out only `Platform/macOS/**`, `Resources/**`, and the catalog (`project.yml:674-679`).
- None goes in `TextMouth/Parsers/`: on `exp/modules` that folder is the `TextMouthParsers` module, which cannot reach `ReaderPageWording` (`TextMouth/Models/`), and no module links WebKit.
- If `exp/modules` has merged, `XMLEscaping` is in `TextMouth/Base/` and `Chapter` is a `package` type the apps see.
- Each phase starts a branch from main's tip; the Mac's test host reaches the plain rules as it reaches `PhonePassagePolicy`.

## Decisions: where the view goes

- **In place, never twice:** Formatted Text takes the text area's place between the info bar and the playback controls (`ReaderView.swift:88`), so VoiceOver's order stays: header, info bar, Book content, Playback controls.
  Q11: "yes it shouldn't show twice (replacing the current text view in its place)".
- **Hidden** leaves the header, the info bar, and the controls; on the Mac a `Spacer` keeps the controls at the window's bottom.
  Q12: "yes".
- **The iPhone, one button for three views:** a button cycles Plain Text, Formatted Text, and Hidden; the view stands in Book content's place, at its height (`PhoneReaderControls.bookContentHeight`, `PhoneReaderControls.swift:212`).
  Q14: "there is just a button that cycles between 'text hidden', 'scrollable text', 'fancy text'"; "scrollable text" is today's plain text.
  This replaces the design's iPhone screen of its own.
- **The Mac, a menu and a key:** View > Show Text As holds the three as checked items, and Option-Command-R switches between Formatted Text and Plain Text (from Hidden, to Formatted Text).
  Q20: "ok".
- **No picker in Settings:** the menu, the key, and the iPhone's button are the controls, and a picker would be a second control for the same choice.
- **One choice for all books, kept on each device:** an `@AppStorage` preference in `SettingsViewModel`, as `showsPageInReader` is (`SettingsViewModel.swift:350`, `636`), listed in `ConfigService.Portability.localStoreKeys` (`ConfigService.swift:801`).
  So config.json and sync never carry it, since a phone and a Mac have different screens (my choice, not a rule of the user's); Q15's wish for a choice per book is the extent's, later.
- **Control-Tab** moves between Book content and the playback controls on the Mac (Control-Tab, below).
  Q11: "to move between them using the keyboard with like 'control-tab' like browser tabs".
- **Audiobooks** keep Plain Text, since their place is a time.

## Decisions: following the speech

- **Two highlights,** CSS Custom Highlights that change nothing VoiceOver reads: the sentence with a light background, the word with a darker one and a thick underline.
  A setting, Highlight each word (on), turns the word's off.
  Q18: "yes thats the plan, though measure the processing time" (What the probe measured).
- **No live region,** and `aria-current="location"` on the spoken paragraph.
  Q22: "yes, definitely no live region".
- **VoiceOver moves only when it is moved, or with the book when a setting says so;** two settings, both off at first (Q29, built as recommended):
  - Move VoiceOver to the spoken paragraph: while VoiceOver is in Formatted Text, it moves to each new paragraph speech reaches; once it leaves the view, nothing pulls it back.
  - Play from VoiceOver's place: while the book is paused and VoiceOver is in Formatted Text, Play/Pause, Space, or VoiceOver's two-finger double tap on the iPhone (`MagicTapWindow.swift`) plays from VoiceOver's paragraph, or resumes where speech stopped when that is the paragraph speech stopped in.
  Q19: "I definitely want a lot of tests there to make sure VO focus never moves", unless moved by hand "or when the book moves forward".
- **No timer** moves VoiceOver back every few seconds (question D).
- **Go to Spoken Passage** is in the Navigate menu and in Keyboard Shortcuts with no key, and in the iPhone's Book Actions menu.
  Q21: "have the option maybe have an option in one of the menu bars and the shortcut settings".
- **The reader's keys work in the view,** Space included, since TextMouth's key monitor sees each key before WebKit (Control-Tab, below).
  Q24: "I just wanted the standard play / pause keys to do it with the webkit area just being the text".
- **Activating plays:** while paused, activating a paragraph with VoiceOver (VO-Space, or a double tap on the iPhone) plays from its start, as the iPhone's plain text does with Listen from Here (`PhoneBookTextView.swift:403`, `PhoneReaderModel.swift:591`).
  A mouse double-click does too; a single click does not.
  Q24, asked whether activating meant with VoiceOver: "I guess so".

## Decisions: links, style, and later work

- **Links within the book** move the view and VoiceOver; speech moves too only while Play from VoiceOver's place is on.
  Go Back (Command-[, or the button VoiceOver reads as "Return to previous reading position", in the Mac's toolbar and on the iPhone's reader) undoes the latest jump.
  After a link that moved only the view, it brings the view and VoiceOver back to the link; after any other jump it returns speech, as today (`ReaderViewModel+Bookmarks.swift:410-454`).
  Q23: "isn't there a return to previus place button? that should probably be made to work with links".
- **Web links** (http, https, mailto) open the browser after a question that names the host, unless the setting Ask before opening web links is off.
  Q23: "a link should open the browser and have a option in settings to ask or not".
- **The book's style** (phase 5; Q28, built as recommended) is on, TextMouth's rules keep every word it speaks visible, and a setting, Use the book's style, turns it off.
  Q17: "I think the rendered text should get a published style but that shouldn't effet the Text Mouth speech".
- **Every format** gets the generated view from phase 0; EPUB, HTML, DAISY 2.02, and web archives get their own markup in phase 5.
  Q16: "yes this should be as much as possible for all formats".
- **Show notes** are phase 4 (Q25: "yes"); **eBraille** shows print only (Q26: "print, I don't think the braille cells are usable").
- **How much to show comes later, per book,** after the measurements: a printed page with Next and Previous page, a chapter or heading, or the whole file.
  Q13: "I'm just nervice the rendering would overload memory for a large chunk and be very slow on VO"; Q15: "it shouldn't be in the first phases though".
  Until then the view shows the chapter, or in a chapter over 200,000 characters a window of whole paragraphs around the place (estimate).

## Control-Tab

- Apple's list gives Control-Tab as "Move to the next control when a text field is selected" and Control-Shift-Tab as "Move to the previous grouping of controls" ([Apple](https://support.apple.com/en-us/102650)).
- AppKit adds Show Next Tab (Control-Tab) for window tabs, which TextMouth turns off (`AppDelegate.swift:92`).
- VoiceOver's list of its 430 commands (generated on macOS 26.3.1; macOS 27's not checked) puts its next-key command on VO-Tab, Control-Option-Tab, and nothing on Control-Tab.
- WebKit's own handling was not read, since its source holds LGPL parts, and it does not matter: TextMouth's monitor gets each key before `-[NSApplication sendEvent:]` dispatches it, and returning nil stops it there (`NSEvent.h:547`, `KeyboardShortcutManager.swift:576`).
- No action or system command of TextMouth's uses Control-Tab (`KeyboardShortcut.swift:1085`, defaults from line 2172), and no text-editing key is Control-Tab (`TextEditingKeys.swift:45`), so it acts from every reader view.
- So Control-Tab is free in a reader window, and no other key is needed; whether Full Keyboard Access takes it first is unverified.
- Sheets keep Control-Tab and Control-Shift-Tab for AppKit: both join `KeyBinding.dialogKeys` (`KeyboardShortcut.swift:1190`), which no shortcut takes in a sheet (`ShortcutPressDispatcher.swift:342`).
- The action moves from Book content to Play/Pause (`voiceOverFocusID`, `PlaybackControlsView.swift:35`) by `StandardVoiceOverFocusTriggerView.placeFocus(on:in:)` (`VoiceOverFocus.swift:215`), and from elsewhere into Book content: to the paragraph VoiceOver was last on there, or the spoken one.
- With Book content hidden it says "Book content is hidden." and stays.

## What the probe measured

A scratch program on macOS 27.2, which never used VoiceOver, hosted a `WKWebView` with the design's lockdown in a window never shown, on generated text.
- The page's own inline script did not run; TextMouth's script, in its own content world, ran and posted messages.
- The content rule list blocked a load from a second custom scheme (no request, against one without the list), so rules match custom schemes.
- `CSS.highlights` exists; two highlights and one `aria-current` were set, and the page had no live region.
- An in-process accessibility client found nothing 0.5 and 2 seconds after the load; by 4 seconds it found the web area named "Book content" (role description "HTML content"), headings with their levels, and each paragraph as a group holding its text.
- `role="doc-pagebreak"` reads as a splitter; with `aria-roledescription="page break"`, its role description is "page break".
- A paragraph with its own click listener offers the press action, and a press gave TextMouth's script a trusted click with `detail` 0 (a mouse's click has 1 or more); a paragraph without one offers no press.
- Setting accessibility focus on a paragraph with `tabindex="-1"` fired `focusin` in TextMouth's script, so the app learns VoiceOver's place if VoiceOver focuses paragraphs as it moves, which a hand test shows.
- The first load took 1.6 seconds, since it starts the web content process; later loads to the script's message, layout forced: 20,000 characters in 48 to 52 ms, 200,000 in 13 to 42 ms, 1,000,000 in 32 to 39 ms.
- One highlight update's round trip: 0.09 to 0.15 ms at the median, 0.14 to 0.29 ms at the 95th percentile, and 4 to 76 ms at most, across runs.
- The web content process's footprint: 36 MB at 20,000 characters, 57 MB at 200,000, 112 MB at 1,000,000; a shown window's painting adds to it.
- The library on the development Mac, counted read-only from each book's `contentIndex.json`: 759 text books, 30,751 chapters, the median 8,860 characters, 239 over 200,000, 51 over 1,000,000, the largest 3,395,906; the largest book holds 28.8 million.

## Tests in every phase

- No test on the development Mac turns VoiceOver on, moves it, or reads its words; the VoiceOver tests run on GitHub only, behind a variable only a GitHub run sets, and skip elsewhere.
- The writers' invariant runs on every chapter of every book in `TestData/`: each block's text equals the reading text at its offsets.
- The page's contract runs in a hosted `WKWebView` through TextMouth's script: block texts, heading levels, `aria-current` on exactly one block, the highlights' text, no live region, and no DOM change but `aria-current` while speech moves (a `MutationObserver` count).
  It needs no accessibility, so it runs on the runner too, if WebKit loads in the test host there, which phase 0's first train shows.
- The accessibility tree is read with `clientElements(in:)` (`AccessibilityTestSupport.swift:1114`), waiting up to 10 seconds for the web area.
  Hosted windows show no AppKit controls on the runner (`docs/developer/testing.md`), but WebKit's tree comes from its own process: phase 0's test prints `FORMATTED_AX elements=N`, and if N is 0 there, the class goes into `Scripts/agents/runner-skips.conf` with that reason.
- A test that could crash the host, such as answering a stopped scheme task (`WKURLSchemeTask.h:43-69`), calls `TestMachine.skipUnlessGitHubRunner`.
- The iPhone's interface tests on GitHub find the view's text among the app's elements (`app.webViews`), the button's values, and Play.
- A new area, `[formatted]`, in `Scripts/test/areas.conf`; each class also sits in the area of the code it touches.

## If VoiceOver speaks on GitHub

voprobe's run decides (TL50, branch `tools/voiceover-probe`, `VoiceOverProbeUITests`, gated by `TEXTMOUTH_VOICEOVER_PROBE`).
Q13: "tested as much as possible in the simulators to see if VO tries focusing on the new renderings".
If the iPhone simulator speaks, `FormattedTextVoiceOverUITests` joins `TextMouthiOSUITests` behind the same kind of gate, with `XCUIDevice.shared.voiceOverService`:
- focus holds: VoiceOver on paragraph 3, play, wait 5 seconds; `currentSpeech()` still gives paragraph 3, and `moveForward()` paragraph 4;
- with Move VoiceOver to the spoken paragraph on, `currentSpeech()` follows speech to the next paragraph, and stops following once VoiceOver is on Play;
- Play from VoiceOver's place: VoiceOver on paragraph 5, paused, Play; the place becomes paragraph 5's start;
- the words: each paragraph's utterance is its text, a heading's says its level, the page break says "Page 12";
- new content: VoiceOver on Play while speech crosses a chapter's end or the window moves; `currentSpeech()` still says Play;
- the `moveForward()` steps from the text to Play, and each step's time, at each window size.
`currentSpeech()` returns "the speech for the currently focused element" (`XCUIVoiceOverService.h:49`), so whether VoiceOver speaks by itself when `aria-current` moves stays a hand test.
If the Mac speaks too, the same tests need a Mac interface test bundle, which TextMouth lacks: TL50's follow-up, not FR78's.

## If VoiceOver does not speak on GitHub

- The automatic checks are those of Tests in every phase: the DOM and its `aria` attributes, the accessibility tree on the Mac, and the iPhone's element tree.
- Each VoiceOver test above becomes a hand test in its phase, run by the user with VoiceOver and a braille display.
- Each handoff note names the hand tests still to run, and the next phase starts from their results.

## Measurements before the extent setting

The extent setting waits for all five (Q13).
- **Memory:** the physical footprint (`proc_pid_rusage`, `ri_phys_footprint`) of the `com.apple.WebKit.WebContent` processes that appeared after the test began (found with `ps`), at 20,000, 200,000, 1,000,000, and 3,400,000 characters of generated text, the last the library's largest chapter.
  `FormattedTextMeasurementTests`, on GitHub only, so no large page loads on the development Mac.
- **Load time:** from `load` to the script's message with layout forced, at the same sizes; and by hand, from Option-Command-R to VoiceOver reading in the largest book.
- **Update cost:** 1,000 updates' round trips (median, 95th percentile, most), and the Swift side's time for the ranges.
- **VoiceOver's speed on the largest books:** with TL50, each `moveForward()` and the entry into the view, timed at each size; without it, a hand test: the wait after VO-Shift-Down, and any lag moving by paragraphs.
- **Whether VoiceOver jumps to new content:** a chapter change and a window move with VoiceOver outside the view and inside it; VoiceOver must stay put both times.

## Phase 0: Formatted Text on the Mac, to try

About 650 to 720 lines (estimate); the user gets Formatted Text in the Mac's reader for every text format, switched by Option-Command-R.
- `TextMouth/Services/FormattedText/FormattedChapterWriter.swift` (new): `write(_:range:)` makes a chapter's HTML from `Chapter` alone (`DocumentContent.swift:197`), so it serves every format, a book with a password, and a refused chapter.
  - Two or more line feeds end a block; a block is a `p` with `white-space: pre-wrap`, so a single line feed stays a character; each has an `id` and `tabindex="-1"`.
  - A block is a heading when a `Heading` (line 258) starts at its first character with its text; a picture's words are a `figure`'s caption (`PictureLine`, `MarkdownPictureMarker.swift:121`).
  - A page break is a `span` with `role="doc-pagebreak"`, `aria-roledescription`, and `aria-label` "Page 12" (`ReaderPageWording.arrived(at:)`), holding its visible number in an `aria-hidden` child that the map skips.
  - It returns the HTML and each block's offsets, which go to the script after the load, never into the document.
  - A new `XMLEscaping` mode (`XMLEscaping.swift:11`) keeps every length: `&`, `<`, `>` escaped, a carriage return as `&#13;` (the parser makes a raw one a line feed), NUL as U+FFFD (the parser drops it); no white space between tags.
- `TextMouth/Views/Reader/FormattedTextScript.swift` (new): the script and style sheet as Swift strings, since the iPhone app has no `Resources/`.
  The script's `setup(map)` checks each block's length; `show(s0, s1, w0, w1, scroll)` sets the highlights and `aria-current`; `focusBlock(i)`; each block's click listener posts an activation for `detail` 0 or 2; `focusin` and the user's scrolls post messages.
- `TextMouth/Views/Reader/FormattedTextCoordinator.swift` (new, both apps): the lockdown, the `textmouth-page:` scheme handler (tracking stopped tasks), the rule list compiled once (`WKContentRuleListStore`), the message handler for TextMouth's world alone, the window, and the follow rules.
  It writes each `focusin` as `FORMATTED_FOCUS block=N`, with no text, by `DiagnosticLog.event(.focus, …)` (`DiagnosticLog.swift:127`).
- `TextMouth/Platform/macOS/Views/Reader/FormattedTextView.swift` (new): the `NSViewRepresentable`; focus is in the view while the window's first responder is the web view or inside it.
- `ReaderView.swift:88` shows `ReaderTextArea`, `FormattedTextView`, or a `Spacer`, by `settingsViewModel.bookContentMode`; audiobooks always get `ReaderTextArea`.
- `ReaderViewModel` sends a `spokenPlace` subject at the end of `refreshPlaybackUI` (line 2182), since the shown-state announcement (line 2260) fires only when the window's text changes.
  The coordinator caches the sentence's range (`PhonePassagePolicy.spokenSentence`, `PhonePassagePolicy.swift:126`) and takes the word from `SpeechService.wordStarting(at:in:)` (`SpeechService.swift:2591`).
- The window: `VisibleTextWindowPolicy.bounds(in:around:maximumLength:)` and `shouldRefresh` (`ReaderViewModel.swift:59`, `19`) at 200,000 characters (estimate).
  The view scrolls, moves its window, or changes chapter only while focus is outside it, and not within 5 seconds of the user's own scroll (`PhonePassagePolicy.highlightFollows`, line 63).
- `ShortcutAction.switchBookContent`, Option-Command-R, unbound today, with its notification, category, and scope (`KeyboardShortcut.swift:568`, `650`, `554`), received in `ReaderView` as Go Back is (`ReaderView.swift:678-683`).
  A switch moves focus into the new view only if it was in the old one.
- A map mismatch, a bug, stops the highlights, shows "Formatted text can't follow the speech in this chapter.", and is logged.

## Phase 0: tests, words, and the stop

- `FormattedChapterWriterTests` [formatted, reader-text]: the invariant on `TestData/`; carriage returns, NUL, emoji, combining marks, right-to-left text, text that spells HTML, headings that do and don't match, page breaks inside and between blocks, pictures, three line feeds, an empty chapter.
- `FormattedTextScriptTests` [formatted]: the contract, and an accessibility press on a block posting its activation.
- `FormattedTextLockdownTests` [formatted]: no inline script, no load of another scheme or of `https:`, the configuration's settings; the stopped task on GitHub only.
- `FormattedTextAccessibilityTreeTests` [formatted, accessibility]: "Book content", "HTML content", heading levels, paragraph texts, "page break", and the Playback controls group after the web area.
- `FormattedTextFollowTests` [formatted]: the ranges, their cache, and when the view may scroll, move its window, or change chapter.
- `FormattedTextMeasurementTests` [formatted, performance]: GitHub only; prints `FORMATTED_MEASURE` lines and asserts only that each size finishes.
- `BookContentModeTests` [formatted, settings]: the preference's round trip, Plain Text by default, audiobooks Plain, never in config.json; the shortcuts area checks every default key.
- Words, in `BookContentWording` (new), each with a `// Translators:` line, translated into the 24 languages (`make l10n-sync`, `l10n.py todo` and `apply`, `l10n.py check`).
  They are "Formatted text" and "Plain text" (said after the key), "page break", and the can't-follow line; the action's title, "Switch Formatted and Plain Text", goes in `ShortcutAction.title` (`KeyboardShortcut.swift:256`).
- Docs: `docs/user/reader-windows.md`, `docs/user/settings-shortcuts.md`, `docs/architecture/state/reader.md`, the area in `docs/developer/testing.md`, and a new `docs/architecture/formatted-text.md` linked from `ARCHITECTURE.md`.
- The iPhone half: the shared files type-check for the iPhone; nothing shows there yet.
- Size: WebKit is a system framework, so each app grows by its glue, under 100 KB (estimate); `--mac-size` measures it.
- The stop: after `make typecheck-tests REF=<tip>` and `make typecheck-ios`, `build-train.py request` with the classes above, `--areas formatted,reader-text,shortcuts,settings,accessibility`, and `--mac-size`; then the handoff note in the report, and stop.
  The note gives the branch, its tip, and the request, and what to watch: whether WebKit loads in the runner's test host, the `FORMATTED_AX` and `FORMATTED_MEASURE` lines, and the size.
  Its known risks: map mismatches on real books, the scheme handler's stopped tasks, and whether the `FORMATTED_FOCUS` lines of the hand tests show VoiceOver's moves.

## Phase 0: what to try

On the Mac, with VoiceOver and a braille display:
1. With VoiceOver in Book content, press Option-Command-R: VoiceOver lands on the spoken paragraph; note what it says for the view.
2. Interact (VO-Shift-Down), move by headings with the rotor and by paragraphs: each reads once, whole, on the display too; a new page says "Page 12, page break".
3. Press Space, then move VoiceOver to another paragraph: VoiceOver and the display stay there while the book plays, and VoiceOver says nothing as the highlight moves.
4. Pause, and press VO-Space on a paragraph: the book plays from its start.
5. Let a chapter end with VoiceOver in the view: the view stays; leave it (VO-Shift-Up), and the new chapter is there.
6. Press K, J, L, W, and Command-[ in the view: each does what it does elsewhere in the reader.
7. In the largest book, time VoiceOver's start after VO-Shift-Down, and note any lag moving by paragraphs.
8. With VoiceOver off: the two highlights differ without color, in light and dark mode.

## Phase 1: the iPhone's view and the Mac's commands

About 550 lines (estimate); the user gets Formatted Text on the iPhone, and on the Mac the View menu, Control-Tab, and Go to Spoken Passage.
- `TextMouth/Platform/iOS/Views/Reader/PhoneFormattedTextView.swift` (new): the `UIViewRepresentable` on the shared coordinator, in `PhoneBookContent`'s place (`PhoneReaderView.swift:140-150`), at its height.
  - Focus is in the view while VoiceOver's focused element (`UIAccessibility.elementFocusedNotification`, `UIAccessibilityConstants.h:183`) has its frame inside the web view; the script's `blockAt(x, y)` names the paragraph, logged as `FORMATTED_FOCUS`.
  - Activation while paused calls `PhoneReaderModel.listen(fromChapter:offset:)`: any click while VoiceOver runs, otherwise a double tap, since a touch's click looks like a mouse's.
- `PhoneReaderControl.showTextAs` (new, `PhoneReaderState.swift:8`) fills a fourth grid row after Book Actions (`gridRows`, line 59), so no control moves (question B).
  Its words, in `PhoneReaderControls.description(of:in:)` (`PhoneReaderControls.swift:14`): label "Show text as", value "Formatted text", "Plain text", or "Hidden", and a hint.
  `screen(timerRuns:)` (line 74) leaves Book content out while Hidden, and the comment that controls never come and go names that exception.
- `PhoneBookActionCommand.goToSpokenPassage` (line 179), titled by the Mac's action.
- Both apps: `webViewWebContentProcessDidTerminate` (`WKNavigationDelegate.h:167`) loads the view again at the place.
- Mac: `ViewCommands` (new, in `MenuCommands.swift`, listed in `TextMouthApp.swift:48-58`) puts a Show Text As `Picker` in the View menu with `CommandGroup(after: .toolbar)`.
  It is bound to a binding the reader window publishes as it publishes `readerHasPages` (`BookReaderWindowView.swift:188`), and disabled outside a text book's reader.
- `ShortcutAction.moveBetweenContentAndControls`: Control-Tab and Control-Shift-Tab, in reader windows (Control-Tab, above).
- `ShortcutAction.goToSpokenPassage`: no key, in the Navigate menu (`MenuCommands.swift:359`); it focuses the spoken paragraph, or in Plain Text and Hidden says "Go to Spoken Passage works in formatted text."
- Tests: `PhoneReaderControlsTests` [phone]: the button's words, the order with the fourth row, no Book content while Hidden.
- `ReaderUITests` (GitHub): `controls` (`ReaderUITests.swift:15`) gains the button, and a new test presses it through its three values, finds the chapter's first heading in the web view, and reaches Play.
- `FormattedTextCommandsTests` [formatted, shortcuts]: Control-Tab moves the first responder between the web view and Play both ways; a sheet keeps Control-Tab; Go to Spoken Passage makes the spoken block `document.activeElement`, or says why; the menu's three items.
- `FormattedTextFollowTests` [formatted, phone]: the iPhone's focus rule from frames, as a plain function.
- Words: the two actions' titles (in `ShortcutAction.title`), "Show Text As", "Book content is hidden.", the Go to Spoken Passage line, and the button's label and hint.
- Docs: `docs/user/reader-on-iphone.md`, `docs/user/reader-windows.md`, `docs/user/settings-shortcuts.md`, `docs/architecture/platforms-phone-reader.md`.
- Size: under 100 KB more in each app (estimate); `--ios-size` measures the iPhone app against its 30 MB limit.
- To try on the iPhone with VoiceOver: press Show text as until it says Formatted text, read a few paragraphs, play and pause with the two-finger double tap in the text, and double-tap a paragraph while paused; count the swipes from the text to Play in a long chapter.
- To try on the Mac: View > Show Text As; Control-Tab from the text to Play and back, VoiceOver following; Go to Spoken Passage, given a key in Keyboard Shortcuts.
- The stop: those classes, `--areas formatted,phone,shortcuts`, and `--ios-size`; the note's risks are the iPhone's focus rule, the two-finger double tap inside web content, and the swipe count.

## Phase 2: following VoiceOver, and long chapters

About 450 lines (estimate); the user gets the three following settings, and Previous part and Next part in long chapters, on both apps.
- The settings sit in a Formatted Text section of the Mac's Playback tab after Pages (`SettingsView.swift:556-585`), and in the Reading section of the iPhone's Settings (`PhoneSettingsView.swift:203-206`).
  - Highlight each word (on): portable, an `AppConfig` field beside `showsPageInReader` (`ConfigService.swift:313`), in the Playback group of `Portability.mirrored` (line 692), written and read back as it is (`SettingsViewModel.swift:799`, `901`).
  - Move VoiceOver to the spoken paragraph (off): `focusBlock` on each new spoken paragraph, only while VoiceOver is in the view; kept on each device, in `localStoreKeys`, as the iPhone's Follow in Braille is.
  - On the iPhone it replaces Follow in Braille for both kinds of text (question C), taking its value once from `PhoneDefaults.followInBrailleKey` (`PhoneDefaults.swift:114`).
  - Play from VoiceOver's place (off), portable, built only if the `FORMATTED_FOCUS` lines of phases 0 and 1 showed VoiceOver's moves reaching the app on that device; otherwise left out, and the report says so.
- Play from VoiceOver's place moves first by `navigatePreservingReturnPosition` (`ReaderViewModel+Bookmarks.swift:440`), then plays (`playUnlessUnderWay`, `ReaderViewModel+Playback.swift:225`).
- Previous part and Next part: buttons at the window's ends that load the next window, VoiceOver on its first paragraph; the window's size from phase 0's measurements.
- Tests: `FormattedTextFollowTests` [formatted]: each setting's rule, with focus in the view and outside; `BookContentModeTests` [formatted, settings]; `OnDiskContractTests` and `ConfigSyncTests` [settings]; `PhoneSettingsModelTests` [phone, settings]: the switch and its carried value.
- `FormattedTextVoiceOverUITests` joins here if TL50 speaks (If VoiceOver speaks on GitHub).
- Words: the three settings' titles and hints, "Formatted Text", "Previous part", "Next part".
- Docs: `docs/user/settings.md`, `docs/user/reader-on-iphone.md`, `docs/user/config-json.md`, `docs/architecture/formatted-text.md`.
- Size: under 100 KB in each app (estimate).
- To try: with Move VoiceOver on, play with VoiceOver in the view: it moves to each new paragraph; leave the view, and it stays where you put it.
  With Play from VoiceOver's place on, pause, move VoiceOver three paragraphs on, and press Space: speech starts there.
- The stop: `--areas formatted,settings,phone`, and the VoiceOver class if there is one; the note names the hand tests left, and the risk is Follow in Braille's carried value.

## Phase 3: the book's structure

About 450 lines (estimate); the user gets lists, tables, emphasis, code, and quotations, in every format content.md holds, on both apps.
- `MarkdownParser.swift`: `PlainTextExtractor` (lines 131-586) takes an observer of block starts and ends, inline spans, link destinations, and text runs with their offsets, through a `package` entry point; a no-op observer keeps today's walk.
- `TextMouth/Services/FormattedText/FormattedMarkdownWriter.swift` (new): the HTML from those events, with phase 0's blocks, ids, escaping, and map; links show as their text until phase 4.
- Raw HTML stays out, as the reading text leaves it out, reading only TextMouth's markers in it (`MarkdownParser.swift:512-585`).
- The shown chapter's Markdown is parsed again off the main actor from content.md (`MarkdownCacheService.cacheURL(for:)`, `loadFromCache`, `parseChapters`: lines 591, 612, 923).
- A walk whose text differs from the reader's chapter is a bug: it is logged as one, the chapter shows phase 0's view, and the writer's test fails on any book in `TestData/` that has one.
- A book with a password, which has no content.md (`MarkdownCacheService.swift:190`), and a refused chapter take phase 0's route by rule.
- Tests: `FormattedMarkdownWriterTests` [formatted, reader-text]: the invariant on every Markdown, EPUB, HTML, and Word book in `TestData/`; empty table cells, nested lists, code, quotations, raw HTML, and the depth limits.
- The import area's text goldens and `IntegrationReadingTextTests` must pass unchanged.
- Words: none expected.
- Docs: `docs/architecture/formatted-text.md`, `docs/user/reader-windows.md`.
- Size: under 100 KB in each app (estimate).
- To try: a book with a table and a list, read with VoiceOver's table and list commands.
- The stop: `--areas formatted,reader-text,import`; the risk is the walk's observer changing the reading text.

## Phase 4: web links and show notes

About 350 lines (estimate); the user gets working web links in books, and feed descriptions and show notes with their structure and links, on both apps.
- The navigation delegate (`WKNavigationDelegate.h:84`) allows only the view's own `textmouth-page:` loads and cancels every other navigation.
- An http, https, or mailto link goes to the question naming its host, or straight to the browser while Ask before opening web links (portable, on) is off; every other link stays text until phase 5.
- Feed Info and Show Description… (`FeedInfoSheet.swift:377`, `600`; `PhoneFeedInfoSheet.swift:127`; `PhoneFeedItemDescriptionSheet.swift:24`) show `FeedText.markdown` (`FeedItem.swift:457`) through phase 3's writer, with no place or highlight, so a feed's HTML never reaches the view.
- Tests: `FormattedTextLinkTests` [formatted]: the link rule and the question's seam; `FeedShowNotesFormattedTests` [formatted, feeds]; the settings tests take the new key.
- Words: "Ask before opening web links" and its hint; "Open \(host) in your browser?" and "Open".
- Docs: `docs/user/settings.md`, `docs/user/feed-commands.md`, `docs/user/feeds-on-iphone.md`, `docs/user/config-json.md`, `docs/architecture/formatted-text.md`.
- Size: under 100 KB in each app (estimate).
- To try: a web link in a book, with and without the question; Show Description… on an episode with links.
- The stop: `--areas formatted,feeds,settings`; the risk is a feed sheet's focus, which `takesFocus` gives today.

## Phase 5: the book's own markup

About 700 lines (estimate); the user gets an EPUB's, HTML book's, DAISY 2.02 book's, or web archive's pictures, tables, MathML, footnote links, and style, on both apps.
- The scheme handler serves the book's documents and files from its package or ZIP, under `ArchiveEntryLimits.standard` (`ArchiveEntryReader.swift:27`), refusing any path outside the book; the chapter-to-document map is kept in the Caches folder, as `ReadingTextCache` is.
- The script's text nodes line up with the chapter's words by `FineWords` (`FineWords.swift:35`) and `PatienceDiff.alignment(of:in:)` (`PatienceDiff.swift:55`), as `PlaceRelocator` does.
  Unaligned words get no highlight, and a chapter that aligns poorly takes the generated route, its score in the diagnostic log.
- Links within the book move there, with Go Back's rule (Decisions), so an EPUB's own contents page works.
- The book's style is on; TextMouth's style sheet, last, makes visible any element with aligned text that the book's style hides; Use the book's style (portable, on) turns the book's style sheets off.
- eBraille (FMT40) joins, print only, when its reader exists.
- Tests: alignment on `TestData/`'s EPUBs with a floor on the score; the path rule; a hidden spoken word made visible; links and Go Back.
- Words: "Use the book's style" and its hint.
- Docs: `docs/architecture/formatted-text.md`, `docs/user/reader-windows.md`, `docs/user/settings.md`, `docs/user/config-json.md`.
- To try: an EPUB with footnotes and a contents page; a picture's description; the book's style off.
- The stop: `--areas formatted,import,places` and `--ios-size`; the risks are paths that leave the book and alignment time in long chapters.

## Later

- The extent setting, per book (Q13, Q15): a printed page with Next and Previous page, a chapter or heading, or the whole file, once the measurements are in.
- DAISY 3, whose DTBook is not HTML; Add from URL's script render (FR67's phase 4); TextMouth's markup keeping pictures, tables, and equations (FR42, FR83).

## Questions

- Question A, recommended: call the three ways to show the book's text Formatted Text, Plain Text, and Hidden, chosen with Show Text As.
  On the Mac that is a submenu of the View menu; on the iPhone, a button VoiceOver reads as "Show text as, Formatted text, button".
  Why: "page" already means a printed page in TextMouth, "fancy" doesn't say what changes, and a button named Book content would sound like the text itself.
- Question B, recommended: on the iPhone, put that button after Book Actions, as the last button on the reader screen.
  Why: no other button moves, and VoiceOver stays on it while the text above it appears or goes.
- Question C, recommended: on the iPhone, Follow in Braille, the switch in the Reading part of Settings that lets the plain text move on with speech, becomes Move VoiceOver to the spoken paragraph, one switch for both kinds of text, keeping your current choice.
  Why: both switches ask for the same thing, VoiceOver following speech, and two would be one more to find.
- Question D, recommended: no choice that moves VoiceOver back to the spoken paragraph every few seconds; with the setting on, VoiceOver moves when speech reaches a new paragraph, and never once you leave the text.
  Why: a timer would pull VoiceOver away from Play and the other buttons while you use them.

## What stays unverified

- Whether VoiceOver focuses paragraphs as it moves, so the Mac learns its place, and where the iPhone's VoiceOver reports focus inside a web view.
- What VoiceOver says for the web area, a page break, and a moved `aria-current`, and how a braille display shows them.
- Whether VO-Space presses a paragraph (the probe pressed through the accessibility interface), what an iPhone double tap's click carries, and whether the two-finger double tap reaches the window from inside web content.
- Whether WebKit loads, and shows its tree, in the runner's test host; memory and load time in a shown window, which paints.

## Sources

- Apple, [Mac keyboard shortcuts](https://support.apple.com/en-us/102650): Control-Tab and Control-Shift-Tab.
- Xcode 27.2's SDK headers: `NSEvent.h:547`; WebKit's `WKWebpagePreferences.h:94-102`, `WKContentWorld.h:76`, `WKUserContentController.h:78`, `WKUserScript.h:72`, `WKContentRuleListStore.h:36-39`, `WKPreferences.h:66`, and `WKWebView.h:363`, `691`.
- WebKit's `WKURLSchemeTask.h:43-69` and `WKNavigationDelegate.h:84`, `167`; UIKit's `UIAccessibilityConstants.h:183-186` and `UIAccessibility.h:328`; XCUIAutomation's `XCUIVoiceOverService.h`.
- SwiftUI's `CommandGroupPlacement.toolbar`, "Placement for commands that manipulate the toolbar", the View menu's group, in the SDK's interface and documentation files.
- A list of VoiceOver's commands generated on macOS 26.3.1, outside the repository.
- The probe and the chapter counter, kept in the scratch folder and not committed.
