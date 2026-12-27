import AppKit
import Combine
import XCTest
@testable import TextMouth

/// Key presses made up for the shortcut tests, as the shortcut manager's
/// event monitor is handed them, and the actions the manager posts. No key
/// is really pressed, and no event is sent to any window.
enum ShortcutKeyPresses {
    /// The key code and characters the keyboard gives each key a binding
    /// names rather than spells; a binding matches these keys by code.
    static let namedKeyPresses: [String: (keyCode: UInt16, characters: String)] = [
        "space": (49, " "),
        "tab": (48, "\t"),
        "return": (36, "\r"),
        "delete": (51, "\u{7F}"),
        "escape": (53, "\u{1B}"),
        "leftArrow": (123, "\u{F702}"),
        "rightArrow": (124, "\u{F703}"),
        "downArrow": (125, "\u{F701}"),
        "upArrow": (126, "\u{F700}"),
    ]

    /// A key-down event for `binding`'s key with exactly its modifiers, at
    /// `time` on the events' time line: the Mac's uptime unless given, so a
    /// second press follows the first well within the double-press time.
    static func keyPress(of binding: KeyBinding, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) throws -> NSEvent {
        var flags: NSEvent.ModifierFlags = []
        if binding.command { flags.insert(.command) }
        if binding.option { flags.insert(.option) }
        if binding.shift { flags.insert(.shift) }
        if binding.control { flags.insert(.control) }
        let named = namedKeyPresses[binding.key]
        // A key a binding spells is matched by its character, which Shift
        // capitalizes as the keyboard does; its code goes unread.
        let characters = named?.characters ?? (binding.shift ? binding.key.uppercased() : binding.key)
        return try keyDown(
            keyCode: named?.keyCode ?? 0,
            characters: binding.control ? controlCharacter(of: characters) ?? characters : characters,
            ignoringModifiers: characters,
            modifiers: flags,
            at: time
        )
    }

    /// The control character the keyboard gives a Latin letter with Control
    /// held, U+0003 for Control-C, or nil for any other key. The event's
    /// `characters` hold it, and the letter stays in its
    /// `charactersIgnoringModifiers` (measured for FR120 from an event made
    /// for the key's code).
    static func controlCharacter(of letter: String) -> String? {
        guard letter.count == 1, let ascii = letter.lowercased().first?.asciiValue, (97...122).contains(ascii) else { return nil }
        return String(UnicodeScalar(ascii - 96))
    }

    /// A key-down event giving `characters` for the key with code
    /// `keyCode`, `modifiers` held, at `time`; for `isRepeat`, one the keyboard
    /// sends while the key is held down. `ignoringModifiers` is what the key
    /// gives without them, where that is something else, as with Control.
    static func keyDown(
        keyCode: UInt16,
        characters: String,
        ignoringModifiers: String? = nil,
        modifiers: NSEvent.ModifierFlags,
        at time: TimeInterval = ProcessInfo.processInfo.systemUptime,
        isRepeat: Bool = false
    ) throws -> NSEvent {
        let event = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: time,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: ignoringModifiers ?? characters,
            isARepeat: isRepeat,
            keyCode: keyCode
        )
        return try XCTUnwrap(event, "no key press for the key with code \(keyCode)")
    }
}

extension XCTestCase {
    /// A window, never shown, that the shortcut manager takes for a window
    /// of `kind` (`KeyboardShortcutManager.windowKind(of:)`, FR12's branch
    /// E): a reader's, an audio editor's, or the Record window by their
    /// identifiers, a sheet over a reader, Headings by its identifier, a
    /// Library window as any other titled window is taken, an alert's own
    /// (`makeShortcutAlert(over:)`), and a panel for any other kind. It is
    /// closed when the test ends.
    @MainActor
    func makeShortcutWindow(_ kind: ShortcutWindowKind) -> NSWindow {
        if kind == .panelOrAlert {
            return makeShortcutAlert()
        }
        if kind.isReaderSheet {
            let sheet = makeShortcutSheet(on: makeShortcutWindow(.reader))
            if kind == .headings { sheet.identifier = NSUserInterfaceItemIdentifier(HeadingNavigatorView.windowIdentifier) }
            return sheet
        }
        let frame = NSRect(x: 0, y: 0, width: 320, height: 120)
        let window = kind == .other
            ? NSPanel(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
            // Silent, whatever a view in it asks for or a key comes to.
            : SilentTestWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: true)
        // The test owns the window; AppKit must not release it again on close.
        window.isReleasedWhenClosed = false
        // A titled window that is not key stays off screen, as a hosted test
        // view's does (`withHostedView`).
        window.title = "Hosted test view"
        switch kind {
        case .reader: window.identifier = NSUserInterfaceItemIdentifier("book-reader-AppWindow-1")
        case .audioEditor: window.identifier = NSUserInterfaceItemIdentifier(AudioEditorWindowController.windowIdentifier)
        case .recording: window.identifier = NSUserInterfaceItemIdentifier(RecordingWindowController.windowIdentifier)
        case .library, .readerSheet, .headings, .panelOrAlert, .other: break
        }
        addTeardownBlock { @MainActor in window.close() }
        return window
    }

    /// A window, never shown, that says it is a sheet presented on `window`
    /// (`ShortcutTestSheet`), as the shortcut manager and the menus read a
    /// sheet, and a sheet over a sheet when `window` is one. It is closed
    /// when the test ends.
    @MainActor
    func makeShortcutSheet(on window: NSWindow) -> NSWindow {
        let sheet = ShortcutTestSheet(
            contentRect: NSRect(x: 0, y: 0, width: 240, height: 100),
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        // The test owns the window; AppKit must not release it again on close.
        sheet.isReleasedWhenClosed = false
        sheet.title = "Hosted test sheet"
        sheet.presentedOn = window
        addTeardownBlock { @MainActor in sheet.close() }
        return sheet
    }

    /// An alert's own window as AppKit makes it, never shown; or, over
    /// `window`, a window that says it is a sheet there
    /// (`makeShortcutSheet(on:)`) and has the alert for its delegate, as the
    /// window of an alert shown there has.
    @MainActor
    func makeShortcutAlert(over window: NSWindow? = nil) -> NSWindow {
        let alert = NSAlert()
        // A window doesn't keep its delegate, so the test does, as AppKit
        // keeps an alert while it shows it.
        addTeardownBlock { @MainActor in withExtendedLifetime(alert) {} }
        guard let window else { return alert.window }
        let sheet = makeShortcutSheet(on: window)
        sheet.delegate = alert.window.delegate
        return sheet
    }

    /// Checks that the window `hosting` is in, an ordinary one, keeps `keys`
    /// and no other key from the shortcuts, for the buttons it shows (B143):
    /// with each of them given to Go to Library, which works in every window
    /// but an audio editor's, a press there posts nothing and is left to the
    /// window, while a press in another window still posts it.
    @MainActor
    func assertWindow(
        of hosting: NSView,
        keeps keys: Set<KeyBinding>,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let center = NotificationCenter()
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("window-keys"),
            installsEventMonitor: false,
            notificationCenter: center
        )
        XCTAssertNil(manager.updateBindings(for: .goToLibrary, to: Array(keys)), file: file, line: line)
        let posted = PostedShortcutActions(on: center)
        let window = try XCTUnwrap(hosting.window, file: file, line: line)
        let presses = try keys.map { try ShortcutKeyPresses.keyPress(of: $0) }

        XCTAssertEqual(KeyboardShortcutManager.keysKept(by: window), keys, file: file, line: line)
        for press in presses {
            XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: window, firstResponder: nil), file: file, line: line)
        }
        XCTAssertEqual(posted.names, [], "a shortcut took the window's own key", file: file, line: line)

        let elsewhere = makeShortcutWindow(.library)
        for press in presses {
            XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: elsewhere, firstResponder: nil), file: file, line: line)
        }
        XCTAssertEqual(posted.names, presses.map { _ in ShortcutAction.goToLibrary.rawValue }, file: file, line: line)
    }
}

/// The keys a menu's items show after their names, read from the menu AppKit
/// has (FR22), in the menu bar and in a context menu alike.
@MainActor
enum ShownMenuKeys {
    /// What `item` shows: "[⌘I]" for a key equivalent, in the signs the
    /// Shortcuts tab shows a key in, "(W twice)" for words, both for an item
    /// that would say its key twice, and "" for none.
    static func text(of item: NSMenuItem) -> String {
        let words = item.badge?.stringValue.map { "(\($0))" } ?? ""
        guard !item.keyEquivalent.isEmpty else { return words }
        let modifiers = item.keyEquivalentModifierMask
        let key = KeyBinding(
            key: item.keyEquivalent.lowercased(),
            command: modifiers.contains(.command),
            option: modifiers.contains(.option),
            // AppKit reads a capital as its letter with Shift held.
            shift: modifiers.contains(.shift) || item.keyEquivalent != item.keyEquivalent.lowercased(),
            control: modifiers.contains(.control)
        )
        return "[\(key.displayString)]" + words
    }

    /// The context menu of the view `hosting` shows, brought up to date as it
    /// is before it opens, or nil while there is none. Nothing opens, and no
    /// event is sent: each view under a point is asked for its menu, as a
    /// right-click there asks it. A row's menu belongs to what the row draws,
    /// so the whole view is looked over, and not its middle alone, which may
    /// be empty.
    static func contextMenu(in hosting: NSView) -> NSMenu? {
        let bounds = hosting.bounds
        for y in stride(from: bounds.minY + 5, to: bounds.maxY, by: 10) {
            for x in stride(from: bounds.minX + 5, to: bounds.maxX, by: 10) {
                if let menu = contextMenu(at: NSPoint(x: x, y: y), in: hosting) {
                    menu.delegate?.menuNeedsUpdate?(menu)
                    return menu
                }
            }
        }
        return nil
    }

    /// The context menu a right-click at `point`, in `hosting`'s own
    /// coordinates, asks for: the menu of the view there, or of the nearest
    /// view around it that has one.
    private static func contextMenu(at point: NSPoint, in hosting: NSView) -> NSMenu? {
        guard let window = hosting.window, let click = NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: hosting.convert(point, to: nil),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1
        ) else { return nil }
        var view = hosting.hitTest(hosting.superview.map { hosting.convert(point, to: $0) } ?? point)
        while let current = view {
            if let menu = current.menu(for: click) { return menu }
            view = current.superview
        }
        return nil
    }

    /// The items of the context menu `hosting` shows, without its dividers,
    /// each as its name and the keys it shows: "Book Settings [⌘I]", "Open
    /// (Return)", or "Select"; none while there is no menu.
    static func contextMenuItems(in hosting: NSView) -> [String] {
        (contextMenu(in: hosting)?.items ?? []).filter { !$0.isSeparatorItem }.map { item in
            [item.title, text(of: item)].filter { !$0.isEmpty }.joined(separator: " ")
        }
    }
}

/// A window, never shown, that says it is a sheet presented on
/// `presentedOn`, as an attached sheet says (`sheetParent`), without a sheet
/// being presented, which would show it.
///
/// It is silent: a view in it that closes itself, as Bookmarks does when a
/// bookmark is pressed, asks a window with no close button to close, which
/// AppKit answers with the alert sound (make check heard it on December 26,
/// 2026).
final class ShortcutTestSheet: SilentTestWindow {
    /// The window it says it is presented on.
    weak var presentedOn: NSWindow?

    override var sheetParent: NSWindow? {
        presentedOn
    }
}

/// Who holds each key where it works, for the tests that every key has one
/// owner in each kind of window (FR12's branches D and E).
enum ShortcutKeyOwners {
    /// Each key `bindings` gives two actions in one kind of window, each
    /// action working where `scopes` says, its default scope unless given,
    /// and its keys acting where they do there (`ShortcutScope.windowKinds(of:)`,
    /// a menu command's wherever its menu item acts): the same key, or a key
    /// equivalent's key and the same key pressed twice
    /// (`KeyClaims.forms(of:for:)`). Each is described once, as "⇧⌘T in
    /// library: Show Sleep Timer and New from Text…", in the order Settings
    /// lists the actions; none when every key has one owner wherever it
    /// works.
    static func keysOnTwoActions(
        in bindings: [ShortcutAction: [KeyBinding]],
        scopes: (ShortcutAction) -> ShortcutScope = { $0.defaultScope }
    ) -> [String] {
        var owners: [ShortcutWindowKind: [KeyBinding: ShortcutAction]] = [:]
        var clashes: [String] = []
        for action in ShortcutAction.allCases {
            let actsIn = scopes(action).windowKinds(of: action)
            for binding in bindings[action] ?? [] {
                let forms = KeyClaims.forms(of: binding, for: action)
                for kind in ShortcutWindowKind.allCases where actsIn.contains(kind) {
                    if let owner = forms.lazy.compactMap({ owners[kind]?[$0] }).first(where: { $0 != action }) {
                        let clash = "\(binding.displayString) in \(kind): \(owner.rawValue) and \(action.rawValue)"
                        if !clashes.contains(clash) {
                            clashes.append(clash)
                        }
                        continue
                    }
                    for form in forms {
                        owners[kind, default: [:]][form] = action
                    }
                }
            }
        }
        return clashes
    }

    /// The actions among whose keys `bindings` puts `binding` that act in a
    /// kind of window `action` acts in, each working where `scopes` says,
    /// its default scope unless given, by the clash rule's overlap
    /// (`ShortcutAction.sharesAWindow(in:with:in:)`, a menu command's key
    /// counting wherever its menu item acts), in the order Settings lists
    /// them: who answers the key where `action` would, `action` itself
    /// included. An action working only in other windows, as the audio
    /// editor's keep their own keys, is left out.
    static func actions(
        holding binding: KeyBinding,
        in bindings: [ShortcutAction: [KeyBinding]],
        sharingAWindowWith action: ShortcutAction,
        scopes: (ShortcutAction) -> ShortcutScope = { $0.defaultScope }
    ) -> [ShortcutAction] {
        ShortcutAction.allCases.filter { holder in
            bindings[holder]?.contains(binding) == true
                && holder.sharesAWindow(in: scopes(holder), with: action, in: scopes(action))
        }
    }
}

/// Every shortcut action posted on a notification center, in the order
/// posted: each action's name, or the notification's own name for one that
/// carries no action. It listens until it is released.
@MainActor
final class PostedShortcutActions {
    /// What was posted, oldest first.
    private(set) var names: [String] = []
    /// The subscription to every action's notification.
    private var subscription: AnyCancellable?

    /// Starts listening on `center` for every action's notification; the
    /// audio editor's actions share one.
    init(on center: NotificationCenter) {
        let notificationNames = Set(ShortcutAction.allCases.map(\.notificationName))
        subscription = Publishers.MergeMany(notificationNames.map { center.publisher(for: $0) })
            .sink { [weak self] notification in
                // The manager posts on the main thread, within the press.
                MainActor.assumeIsolated {
                    self?.names.append(notification.userInfo?["action"] as? String ?? notification.name.rawValue)
                }
            }
    }
}
