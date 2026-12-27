import SwiftUI
import TextMouthBase

// MARK: - The Keys a Command Names (FR22)

/// The keys in force in one kind of window, by the action they run there:
/// what a menu bar item, a context menu item, a VoiceOver action, and a
/// button's hint name with their command (FR22, FR111). The shortcut manager
/// gives them (`KeyboardShortcutManager.keys(in:)`), and gives new ones
/// whenever a shortcut changes, so whatever names a key follows the change
/// at once.
struct ShortcutKeys: Equatable, Sendable {
    /// Each action's keys, in the order Settings lists them, with no entry
    /// for an action no key runs.
    private let keysByAction: [ShortcutAction: [KeyBinding]]

    /// The keys `keysByAction` gives: none unless given, as in a window
    /// where no shortcut works.
    init(_ keysByAction: [ShortcutAction: [KeyBinding]] = [:]) {
        self.keysByAction = keysByAction.filter { !$0.value.isEmpty }
    }

    /// `action`'s keys: none for a command no key runs here.
    func keys(for action: ShortcutAction) -> [KeyBinding] {
        keysByAction[action] ?? []
    }

    /// `action`'s keys in the words the Shortcuts tab says them in, "Space
    /// or K" or "W twice"; nil for a command no key runs here.
    func words(for action: ShortcutAction?) -> String? {
        action.flatMap { keysByAction[$0] }.map(KeyBinding.accessibleDisplayString(for:))
    }

    /// `title` with `action`'s keys after it, for a command with nothing but
    /// a name to say them in, as a VoiceOver action is: "Move Up, Shift +
    /// Command + Up Arrow"; `title` alone for a command no key runs here.
    func title(_ title: String, naming action: ShortcutAction?) -> String {
        guard let words = words(for: action) else { return title }
        return SentenceWording.commaJoined([title, words])
    }

    /// `hint` with `action`'s keys after it, in a sentence of their own, as
    /// the Mac's audio editor ends its hints: "Moves the cursor back one
    /// second. Shortcuts: J or Comma."; `hint` alone for a command no key
    /// runs here.
    func hint(_ hint: String, naming action: ShortcutAction?) -> String {
        guard let keys = action.flatMap({ keysByAction[$0] }) else { return hint }
        return SentenceWording.joined([hint, AudioEditorWording.shortcutSentence(keys)])
    }

    /// `action`'s key as a key equivalent, which the Mac shows in its own
    /// signs at a menu item's right and VoiceOver reads; nil when a menu says
    /// its keys in words instead (`View.menuKey(_:in:)`).
    ///
    /// A menu also acts on every key equivalent that reaches it, even while
    /// it is closed or hidden. So this is only a key the shortcut manager
    /// always takes, in the window it acts in, before the menus see it:
    /// - one press with Command or Control, and no key a text field edits
    ///   with (`canBeKeyEquivalent`): with Command-Delete as a key
    ///   equivalent, deleting a line of the search field would have removed
    ///   the selected book from the library;
    /// - no key a sheet's buttons answer (`dialogKeys`);
    /// - no key of an action that takes Shift along (`takesShiftAlong`),
    ///   which the manager leaves alone in a text field: a US keyboard types
    ///   Increase Speed's Command-Plus with Shift, and a menu answers that.
    ///
    /// It is nil as well for an action with two keys, since an item shows
    /// one key equivalent, and for a menu command's action, whose own item
    /// has the key and answers it (`View.menuCommandKey`).
    func keyEquivalent(for action: ShortcutAction?) -> KeyboardShortcut? {
        guard let action, !action.isKeyEquivalent, !action.takesShiftAlong,
              let keys = keysByAction[action], keys.count == 1, let key = keys.first,
              !KeyBinding.dialogKeys.contains(key) else { return nil }
        return key.keyboardShortcut
    }
}

extension KeyboardShortcutManager {
    /// The keys in force that act in windows of `kind`, by action, less the
    /// letters alone that a Library window's list keeps for finding a title
    /// (`ShortcutWindowKind.navigatesByLetter`); none for nil, a window where
    /// no shortcut works.
    func keys(in kind: ShortcutWindowKind?) -> ShortcutKeys {
        guard let kind else { return ShortcutKeys() }
        let acting = bindings.filter { action, _ in scope(of: action).windowKinds(of: action).contains(kind) }
        return ShortcutKeys(acting.mapValues { keys in
            keys.filter { !(kind.navigatesByLetter && $0.isLetterAlone) }
        })
    }
}

// MARK: - Naming the Keys

extension EnvironmentValues {
    /// The keys in force in this window, which its context menu items
    /// (`View.menuKey(_:in:)`), its VoiceOver actions (`VoiceOverAction`), and
    /// its buttons' hints (`View.accessibilityHint(_:naming:)`) name (FR22,
    /// FR111). None unless the window gives them
    /// (`View.namesShortcutKeys(of:in:)`), or, on the iPhone, the screen,
    /// while a hardware keyboard is connected (`View.phoneShortcuts(_:)`).
    @Entry var shortcutKeys = ShortcutKeys()
}

/// Gives a window's views the keys in force in windows of its kind, and new
/// ones as soon as a shortcut changes.
private struct WindowShortcutKeys: ViewModifier {
    /// The shortcuts, observed so a change reaches the window at once.
    @ObservedObject var shortcuts: KeyboardShortcutManager
    /// The window's kind.
    let kind: ShortcutWindowKind

    func body(content: Content) -> some View {
        content.environment(\.shortcutKeys, shortcuts.keys(in: kind))
    }
}

extension View {
    /// Lets the context menus and VoiceOver actions of a window of `kind`
    /// name the keys `shortcuts` has in force there (FR22). Put it on the
    /// window's root.
    func namesShortcutKeys(of shortcuts: KeyboardShortcutManager, in kind: ShortcutWindowKind) -> some View {
        modifier(WindowShortcutKeys(shortcuts: shortcuts, kind: kind))
    }

    /// Shows the keys that run `action` at the right of a menu item (FR22),
    /// where VoiceOver reads them after the item's name: the way the Mac
    /// shows a key when it can (`ShortcutKeys.keyEquivalent(for:)`), and
    /// otherwise in the Shortcuts tab's words, as a badge, which says "W
    /// twice", "Space or K", or a key that must stay a text field's, and
    /// never acts. An item shows one or the other, so no key is said twice,
    /// and nothing for a command no key runs. A dimmed item, which does
    /// nothing now, names no key either, so `disabled(_:)` goes after this,
    /// where the item sees it. The Mac's alone: the iPhone's menus show
    /// neither, and say their keys in a second line (`PhoneMenuItem`).
    /// - Parameter keys: The keys in force, for a menu bar item, which
    ///   belongs to no window; nil, for a context menu's item, takes its
    ///   window's (`EnvironmentValues.shortcutKeys`).
    func menuKey(_ action: ShortcutAction?, in keys: ShortcutKeys? = nil) -> some View {
        modifier(MenuItemKeys(action: action, keys: keys))
    }

    /// Hints what a button does, then names the keys that run its command,
    /// `action`, in the window or on the screen it is in: how the iPhone's
    /// audio editor names them (FR111). A dimmed button, whose key does
    /// nothing now either, names none, so `disabled(_:)` goes after this,
    /// where the button sees it.
    func accessibilityHint(_ hint: String, naming action: ShortcutAction?) -> some View {
        modifier(HintedKeys(hint: hint, action: action))
    }
}

/// Ends a button's hint with its keys (`View.accessibilityHint(_:naming:)`).
/// What surrounds the button is read here, so the hint follows a changed key
/// though the button is not drawn again.
private struct HintedKeys: ViewModifier {
    /// What the button does.
    let hint: String
    /// The action its command is, or nil for one no key can run.
    let action: ShortcutAction?
    /// The keys in force around the button.
    @Environment(\.shortcutKeys) private var keys
    /// Whether the button can act now.
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.accessibilityHint(keys.hint(hint, naming: isEnabled ? action : nil))
    }
}

/// Shows a menu item's keys (`View.menuKey(_:in:)`). What surrounds the item
/// is read as the menu is made, so a context menu follows a changed key
/// though the row it belongs to is not drawn again (`LibraryBookListRow`
/// compares only what it shows).
private struct MenuItemKeys: ViewModifier {
    /// The action the item's command is, or nil for one no key can run.
    let action: ShortcutAction?
    /// The keys in force the item was given, or nil for its window's.
    let keys: ShortcutKeys?
    /// The window's keys in force.
    @Environment(\.shortcutKeys) private var windowKeys
    /// Whether the item can be chosen now.
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let _ = ViewBodyCounter.record("MenuItemKeys")
        let named = isEnabled ? keys ?? windowKeys : ShortcutKeys()
        let keyEquivalent = named.keyEquivalent(for: action)
        let words = keyEquivalent == nil ? named.words(for: action) : nil
        content.keyboardShortcut(keyEquivalent).badge(words.map { Text(verbatim: $0) })
    }
}

// MARK: - A Menu Bar Item

/// The three inputs shared by menus with configurable shortcuts. Each
/// Commands value observes its own copy so a change of language, bindings
/// or front window rebuilds the menu, including its titles and dimmed items.
@MainActor
struct MenuShortcuts: DynamicProperty {
    @ObservedObject private var language = InterfaceLanguage.observer
    @ObservedObject var shortcuts: KeyboardShortcutManager
    @ObservedObject var front = FrontWindowKind.shared

    /// Follow the same bindings as the app's keyboard handler.
    init(shortcuts: KeyboardShortcutManager) {
        _shortcuts = ObservedObject(wrappedValue: shortcuts)
    }

    /// Only a visible window menu should answer these keys.
    func keys(in kind: ShortcutWindowKind) -> ShortcutKeys {
        shortcuts.menuKeys(in: kind, front: front.kind)
    }

    /// A command whose menu item handles its key. Its notification can
    /// have a different name, as Open Book does.
    func posting(_ action: ShortcutAction, as name: Notification.Name) -> some View {
        Button(action.title, posting: name)
            .menuCommandKey(action, shortcuts: shortcuts, frontKind: front.kind)
    }
}

extension Button where Label == Text {
    /// Post a menu command with no payload, keeping the button's plain title.
    init(_ title: String, posting name: Notification.Name) {
        self.init(title) { NotificationCenter.default.post(name: name, object: nil) }
    }
}

/// A menu bar item for a command whose key the shortcut manager takes, for
/// the window it is pressed in, before a menu could: choosing the item posts
/// the command's notification, as its key does, and the item shows the keys
/// in force (`View.menuKey(_:in:)`), which never act a second time.
struct ShortcutMenuItem: View {
    /// The command.
    private let action: ShortcutAction
    /// What the item says, read as the menu makes the item, so that it
    /// follows a switch of the interface language.
    private let title: String
    /// The keys the menu's items show.
    private let keys: ShortcutKeys

    /// The item for `action`, named `title`, or by the action's own name,
    /// the one the Shortcuts tab uses, showing its key of `keys`.
    init(_ action: ShortcutAction, titled title: String? = nil, keys: ShortcutKeys) {
        self.action = action
        self.title = title ?? action.title
        self.keys = keys
    }

    var body: some View {
        Button(title, posting: action.notificationName)
            .menuKey(action, in: keys)
    }
}
