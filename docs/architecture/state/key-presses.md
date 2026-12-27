# Keys: what a press does, and what menus name
<!-- id: key-presses-state; keys: keyboard shortcuts, hotkey, menu keys, key monitor; src: TextMouth/Services/KeyboardShortcutManager.swift, TextMouth/Services/ShortcutPressDispatcher.swift -->

Part of [TextMouth's architecture](../../../ARCHITECTURE.md).

## Key presses
<!-- id: key-press-actions; keys: hotkey, keystroke, press twice, local monitor, edit field, Option key, Shift key; src: TextMouth/Services/KeyboardShortcutManager.swift, TextMouth/Services/ShortcutPressDispatcher.swift, TextMouth/Models/TextEditingKeys.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouthProductionTests/TextFieldEditingKeysTests.swift, TextMouthProductionTests/ShortcutPressDispatcherTests.swift, TextMouth/Views/Library/LibraryView.swift, TextMouth/Models/ShortcutEdits.swift, TextMouth/Platform/macOS/Services/MenuVisibilityManager.swift, TextMouth/Views/Library/LibraryTitleTyping.swift, TextMouth/Platform/macOS/Views/SilentKeyEquivalent.swift -->

Key presses: which action a key press is, single or double, and the keys a text field keeps (B03).

- Owner: KeyboardShortcutManager (Services/KeyboardShortcutManager.swift), which every window shares.
  Its local event monitor sees each key press before the menus do and hands it to its ShortcutPressDispatcher (Services/ShortcutPressDispatcher.swift, FR12's branch B), which matches it against the manager's bindings, every action's keys in force ([Keyboard shortcuts](preferences-shortcuts.md)).
  A press it takes never reaches the menus, but a key equivalent's key is never the manager's.
  Before it leaves a press to the menus, `MenuVisibilityManager.bringItemsUpToDate(in:)` updates their items if one could have the key.
  SwiftUI changes a menu's items only when AppKit asks, so a key just changed or removed could otherwise still run its old item (FR22).
  No other action holds it, once or twice, in a kind of window where its command works (KeyClaims), and elsewhere its menu item shows no key and is dimmed ([Menus](windows.md#menus)), so Shift-Command-T is New from Text…'s in a Library window and Show Sleep Timer's in a reader (FR12's branch E).
- Who may write it: no one but the manager. handleKeyEvent(_:keyWindow:firstResponder:) takes each key-down with the key window and its first responder and, unless a recorder of the Shortcuts tab records or Try a Double Press runs, hands it to the dispatcher as a Press:
  - its stroke (KeyBinding.from(event:)), its timestamp, the key window,
  - the kind of window it was pressed in (windowKind(ofKeyWindow:), whose cases windowKind(of:) lists; a sheet, and a sheet over a sheet, count as the window under them all, found as menu commands are routed (WindowCommandRouting.rootWindow(for:))),
  - the keys its window keeps for its own buttons (`keysKept(by:)`, below),
  - whether text input has the keyboard, and whether it is a held key's repeat.

  A sheet over a reader is a kind of its own, readerSheet, or headings for the Headings sheet ([below](#keys-in-a-sheet-over-a-reader)).
  A press has no kind (nil, so no shortcut matches) over an audio editor (pressKind(window:sheetParent:)), and in the Search Library window or a sheet over it; with no key window the kind is .other.
  An Open or Save panel, an alert, and a window showing another process's view (such as Share…) are a kind of their own, `panelOrAlert` (`isPanelOrAlert(_:)`: an `NSSavePanel`, a window whose delegate is an `NSAlert`, or `showsAnotherProcessView(_:)`, which looks for `NSRemoteView`, B209).
  No scope reaches it, so every key there is the panel's, and a recorder and Try a Double Press leave it its keys too (B170).

### How the dispatcher reads a press
<!-- id: key-press-dispatcher; keys: Press, Trigger, PressTimer, Index, double press, escalates, singleWaits, text field keys; src: TextMouth/Services/ShortcutPressDispatcher.swift, TextMouth/Models/TextEditingKeys.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouth/Services/KeyboardShortcutManager.swift, TextMouthProductionTests/ShortcutPressDispatcherTests.swift, TextMouthProductionTests/TextFieldEditingKeysTests.swift -->

The dispatcher posts back a Trigger, at once or, for a single press that waits, when its PressTimer fires (MainQueuePressTimer in the app; the clock and the timer are injected, so its tests never wait).
Its Index is built in ShortcutAction.allCases order and rebuilt whenever the bindings in force change (rebuild(from:), from the manager's take(_:), which also runs a waiting single press at once).
It gives each kind of window's keys a single and a double action, each action's entered in every kind where its keys act (ShortcutScope.windowKinds(of:)), except that:
- a letter alone (KeyBinding.isLetterAlone: one letter, of any alphabet, with none of Command, Option, Shift, or Control, once or twice) is left out of every kind of window that navigatesByLetter (ShortcutWindowKind.navigatesByLetter, which only the Library's does).
  A sheet over a Library window counts as one.
- so the list takes it, no key of that kind waits on it, and Shift-J and Shift-L find no J or L there to fall back to (B10),
- and a key equivalent's noted there (isKeyEquivalent(_:in:)) and given to no action,

And marks singleWaits where the double action is neither the single one nor the action it escalates (ShortcutAction.escalates, read from the table ShortcutAction.escalations, in ShortcutPressDispatcher.swift: since FR12's branch C, Where Am I?
Full Summary escalates Where Am I?, and Speak Full Info escalates Speak Info, whatever keys they have, so the first W or Shift-Command-I acts at once).
Its rules: a second press of the same key, with the same modifiers, in the same kind of window and window, less than the double-press time after the first by the events' own timestamps, is the double press, and one at exactly the time a single press.
Another key, another window, or a key a text field keeps ends a wait at once, running the waiting single press.
A held key's repeats are ignored for a key with a double action, and act as its presses do for any other.
Once a double press has acted, each further press of its key within the time of the one before is ignored.
And a waiting single press acts in its own window, held weakly, or nowhere once that window is gone.
A press with Shift that matches no binding of its own matches its binding without Shift, and posts shiftHeld, only for an action that takes Shift along (ShortcutAction.actionsTakingShiftAlong, in ShortcutPressDispatcher.swift: Skip Forward, Skip Backward, and Increase Speed).
And never while text input has the keyboard.
No press matches a key equivalent's key in a kind of window where its action works, nor one of the keys its window keeps (`Press.windowKeys`), which press that window's own buttons.
The dispatcher asks shouldHandle(binding:whenTextInputIsFocused:) of each press's stroke.
While a text field or text view has the keyboard (isTextInput(_:): any text view, editable or only selectable, the field editor of a text field or a search field included, or a text field; SwiftUI's selectable text, which refuses the keyboard, is none of these), the field keeps:
- every key with neither Command nor Control,
- and every key TextEditingKeys (Models/TextEditingKeys.swift) lists:
  - Delete, Forward Delete, the arrows, Home, End, Page Up, and Page Down with any modifiers;
  - the Edit menu's Command-A, C, V, X, and Z and Shift-Command-Z, which KeyBinding.editMenuCommands writes once, with their names (KeyBinding.systemCommands and TextEditingKeys.editMenuKeys derive from it), matched by the binding's stroke (TextEditingKeys.contains(_:)).
    So a double press of such a key stays the field's;
  - and Control, without Command, with the letters AppKit's standard key bindings give a command.

For those the manager posts nothing and returns the event, so the Edit menu and then the field get it.
Every other Command or Control binding acts from a field too, as Command-I's Book Settings does, and Shift-Command-T, which closes the sleep timer's panel from its own minutes field.
One Space is the Library list's, not Play / Pause's ([Letter navigation in the Library list](windows.md#letter-navigation-in-the-library-list)).
With an NSTableView as the first responder and TitleTypingSpaceClaim.shared.takesSpace(in:) true for the key window, handleKeyEvent returns false before the dispatcher sees the press.
One Return is the formatted text's, not Open Selected Book's: with its Previous part, Next part, or a web link focused (FormattedTextView.takesReturn), handleKeyEvent returns false and WebKit presses it; a Space stays Play / Pause's.

### The keys a window keeps for its buttons
<!-- id: keys-a-window-keeps; keys: dialogKeys, buttonKeys, Escape, Return, keepsWindowKeys, B143; src: TextMouth/Services/KeyboardShortcutManager.swift, TextMouth/Platform/macOS/Views/SilentKeyEquivalent.swift, TextMouth/Models/KeyboardShortcut.swift, TextMouth/Views/Reader/ReaderView.swift, TextMouth/Views/Reader/ReaderJumpPanels.swift, TextMouth/Views/Library/DataDirectoryUnavailableView.swift, TextMouth/Views/Library/DataDirectoryMoveSheet.swift -->

`KeyboardShortcutManager.keysKept(by:)` gives them, and no shortcut takes one there, whichever action has it.
- In a dialog (`isDialog(_:)`: a sheet, a window styled as one, or a modal session's window) they are `KeyBinding.dialogKeys`.
  Those are `buttonKeys`, which are Return, the keypad's Enter, Escape, and Command-Period, each with no other modifier, and Control-Tab, Control-Shift-Tab, and Space.
- In any other window they are the ones the views it shows name with `View.keepsWindowKeys(_:)` (B143).

The rule for new code: a view that shows a default or a Cancel button in an ordinary window marks itself with the keys of those buttons: `defaultButtonKeys`, `cancelButtonKeys`, or `buttonKeys` for both.
The New Recording window, the reader's cloud, password and Go To panels, Library Not Available, and Storage settings during a move are marked.
Leave the audio editor unmarked: its Escape is a shortcut, which clears the selection or cancels a punch-in.
The import overlay is unmarked too, so Escape never cancels an import.

### Keys in a sheet over a reader
<!-- id: keys-in-a-reader-sheet; keys: B229, FR119, needsTheOpenBook, readerSheet, hidesTheBook, pressElement, Space with VoiceOver, Current Heading; src: TextMouth/Models/KeyboardShortcut.swift, TextMouth/Services/KeyboardShortcutManager.swift, TextMouth/Platform/macOS/Views/VoiceOverFocus.swift, TextMouth/Views/Reader/HeadingNavigatorView.swift, TextMouthProductionTests/SheetKeysTests.swift -->

The user pressed Space on the Sleep Timer's "10 minutes" several times, and the book played with no timer set (B229).

- The actions of `ShortcutAction.needsTheOpenBook` play the open book, move in it, or show another in its place.
  `ShortcutScope.windowKinds(of:)` gives them no kind of window that `hidesTheBook`: a sheet over a reader, Settings, or the Record window.
  A new action of this sort goes into that set.
- Space in a dialog is for VoiceOver's own element there, if it is on one: `VoiceOverLanding.pressElement()` presses it, once for a key held down, and the key is taken.
  So it is on a panel drawn in an ordinary window that keeps its buttons' keys (`keepsWindowKeys`), such as Go to Percent: `KeptWindowKeysView.surrounds(_:in:)` tells whether the element is on one.
  Beside such a panel the book is in front, and Space is Play / Pause's.
  Its answer isn't used, since a segment of a segmented control and AppKit's own buttons act and answer false.
  With VoiceOver off or elsewhere, a field with the keyboard, or an alert or an Open or Save panel in front, Space goes on to the window.
  Text that is only read is no such field.
- The Headings sheet is told from the others by its window's identifier (`HeadingNavigatorView.windowIdentifier`), for the key of its Current Heading button (FR119).
  That action's scope, `ShortcutScope.headings`, is fixed, so its Control-C is free everywhere else.
  It was C in 0.6.11 (FR120): VoiceOver's Quick Nav takes a letter alone, and on the iPhone C is its next form control.
- Control-C arrives with the character U+0003, the keypad Enter's too.
  `KeyBinding.from(event:)` and `phoneKey(_:)` go by the characters without modifiers, which are "c".
  On a non-Latin layout, a key no shortcut holds is tried as the Latin key beneath it (`ShortcutPressDispatcher.Index.stroke(matching:latin:in:)`, B242; on iOS, by the key's US position), while shortcuts on the listener's own layout still match first.

### The keys a menu names
<!-- id: keys-a-menu-names; keys: FR22, badge, key equivalent, ShortcutMenuItem, context menu, VoiceOver action, dimmed item; src: TextMouth/Views/ShortcutKeys.swift, TextMouth/App/MenuCommands.swift, TextMouth/Platform/macOS/App/FrontWindowKind.swift, TextMouth/Platform/iOS/App/PhoneShortcutKeys.swift, TextMouthProductionTests/ShortcutKeysTests.swift, TextMouthProductionTests/MenuKeyShortcutTests.swift, TextMouth/Platform/iOS/Views/Import/PhoneAddToLibrarySheet.swift -->

`KeyboardShortcutManager.keys(in:)` gives the keys in force in one kind of window, by action, as a `ShortcutKeys`.
- A `ShortcutMenuItem` posts its action's notification when it is chosen, as its key does, and names the action's keys with `View.menuKey(_:in:)`.
- `menuKey` shows a key equivalent only when `ShortcutKeys.keyEquivalent(for:)` gives one, and otherwise the Shortcuts tab's words, as a badge, which never acts.
- A menu acts on every key equivalent that reaches it, even while it is closed or hidden.
  So the key is one only if the manager always takes it before the menus see it: the action's only key, one press with Command or Control that no text field edits with.
  Nor is it one of `dialogKeys`, or a key of an action that takes Shift along.
- A dimmed item names no key.
- The menus that belong to one kind of window take their keys from `menuKeys(in:front:)`.
  It gives none unless that window is in front (`FrontWindowKind.kind`: the key window's kind, or the main window's while none is key), and for a sheet over a reader those that act in it.
  So it gives none while an alert, an Open or Save panel or another window has the keyboard.
- Context menus and VoiceOver actions read their window's keys from the environment, as `shortcutKeys`, which `View.namesShortcutKeys(of:in:)` puts on the window's root.
  `VoiceOverAction` says them after the action's name.
- `View.accessibilityHint(_:naming:)` ends a button's hint with its keys, as in the iPhone's audio editor (FR111), its New Recording screen, and its Add to Library sheet (B200).
  Put `disabled(_:)` after it, or a dimmed button names its keys.

On the iPhone the keys come from `PhoneShortcuts.namedKeys(of:on:)` ([A hardware keyboard on iPhone](preferences-shortcuts.md#a-hardware-keyboard-on-iphone)).

### How others observe a key press
<!-- id: key-press-observers; keys: notification, shiftHeld, Shift units, WindowCommandRouting, test stand-in; src: TextMouth/Services/KeyboardShortcutManager.swift, TextMouthProductionTests/TextFieldEditingKeysTests.swift, TextMouthProductionTests/ShortcutPressDispatcherTests.swift -->

- How others observe it: a press the manager takes posts its action's notification, with the window it was pressed in as its source (WindowCommandRouting) and shiftHeld when Shift was held beyond the binding's own, on the notification center the manager was given, the default one in the app.
  A reader's Skip Forward and Skip Backward then go by the Playback tab's Shift units.
  TextFieldEditingKeysTests gives it one of its own and presses made-up key events with a stand-in first responder, so no key is really pressed and no window hears one, and ShortcutPressDispatcherTests drive the dispatcher with a clock and a timer of their own.
