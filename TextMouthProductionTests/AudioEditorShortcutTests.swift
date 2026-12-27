import AppKit
import XCTest
@testable import TextMouth

/// The audio editor's shortcuts (FR04): a group of their own, matched only
/// while an editor window is key, so they share Space, J, K, and L with
/// the reader; within the group no two actions share a key, every action
/// has one, and no Command shortcut is a menu command's but the Edit
/// menu's own, which the editor answers itself. A key moved to an editor
/// action leaves the reader's actions alone, and the other way round; and
/// every shortcut is said in words.
@MainActor
final class AudioEditorShortcutTests: XCTestCase {

    /// The editor's actions, in the order Settings lists them.
    private var editorActions: [ShortcutAction] {
        ShortcutAction.allCases.filter { $0.defaultScope == .audioEditor }
    }

    // MARK: - Where the Keys Work

    /// An editor window matches the editor's keys and no other; a sheet over
    /// it matches none, so its fields take every key; every other window, or
    /// none, matches the app's, which never reach an editor's window.
    func testTheEditorsKeysAreMatchedOnlyInItsWindows() {
        let editorWindow = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        editorWindow.isReleasedWhenClosed = false
        editorWindow.identifier = NSUserInterfaceItemIdentifier(AudioEditorWindowController.windowIdentifier)
        defer { editorWindow.close() }
        XCTAssertEqual(KeyboardShortcutManager.windowKind(ofKeyWindow: editorWindow), .audioEditor)
        XCTAssertNil(KeyboardShortcutManager.pressKind(window: .other, sheetParent: .audioEditor))
        XCTAssertEqual(KeyboardShortcutManager.pressKind(window: .other, sheetParent: .reader), .readerSheet)
        XCTAssertEqual(KeyboardShortcutManager.pressKind(window: .headings, sheetParent: .reader), .headings)
        XCTAssertEqual(KeyboardShortcutManager.windowKind(ofKeyWindow: nil), .other)
        XCTAssertEqual(ShortcutScope.audioEditor.windowKinds, [.audioEditor])
        XCTAssertFalse(ShortcutScope.app.reaches(.audioEditor))
        XCTAssertTrue(ShortcutScope.app.windowKinds.isDisjoint(with: ShortcutScope.audioEditor.windowKinds))
        XCTAssertEqual(ShortcutAction.togglePlayback.defaultScope, .app)
        XCTAssertEqual(ShortcutAction.editorPlayPause.defaultScope, .audioEditor)
        XCTAssertEqual(ShortcutAction.editorPlayPause.title, "Play / Pause")
        XCTAssertEqual(ShortcutAction.editorPlayPause.category, "Audio Editor")
        XCTAssertEqual(ShortcutAction.togglePlayback.title, "Play / Pause")
        XCTAssertEqual(ShortcutAction.editorPlayPause.notificationName, .audioEditorShortcut)
    }

    /// A sheet over a sheet counts as the window under them both, as a sheet
    /// counts as its window: a Library window's, the Record window's, or
    /// another window's shortcuts work in it, and the menus take it for that
    /// window too; over a reader both are a reader's sheet, whose book is
    /// behind them (B229); over an audio editor none match.
    /// Before, it counted as a sheet over the sheet beneath it, a titled
    /// window taken for a Library window (REV11).
    func testASheetOverASheetCountsAsTheWindowUnderneath() {
        for kind in [ShortcutWindowKind.library, .reader, .recording, .other] {
            let window = makeShortcutWindow(kind)
            let expected = kind == .reader ? ShortcutWindowKind.readerSheet : kind
            let sheet = makeShortcutSheet(on: window)
            let sheetOverSheet = makeShortcutSheet(on: sheet)
            XCTAssertTrue(WindowCommandRouting.rootWindow(for: sheetOverSheet) === window, "\(kind)")
            XCTAssertEqual(KeyboardShortcutManager.windowKind(ofKeyWindow: sheet), expected, "a sheet over \(kind)")
            XCTAssertEqual(KeyboardShortcutManager.windowKind(ofKeyWindow: sheetOverSheet), expected, "a sheet over a sheet over \(kind)")
            XCTAssertEqual(FrontWindowKind.kind(of: sheetOverSheet), expected, "the menus, a sheet over a sheet over \(kind)")
            XCTAssertTrue(KeyboardShortcutManager.isDialog(sheetOverSheet), "a sheet over a sheet over \(kind) is no dialog")
        }
        let editor = makeShortcutWindow(.audioEditor)
        let editorSheet = makeShortcutSheet(on: editor)
        XCTAssertNil(KeyboardShortcutManager.windowKind(ofKeyWindow: editorSheet))
        XCTAssertNil(KeyboardShortcutManager.windowKind(ofKeyWindow: makeShortcutSheet(on: editorSheet)))
        XCTAssertEqual(FrontWindowKind.kind(of: editorSheet), .other, "to the menus, nil is no window, where every command acts")
    }

    // MARK: - The Defaults

    /// Within the editor's group no two actions share a key, every action
    /// has at least one, and its names, with the group's, are unique
    /// among all actions, as config.json keys them.
    func testTheEditorsDefaultsClashWithNothingInTheirGroup() {
        let defaults = ShortcutAction.defaultBindings
        var owners: [KeyBinding: ShortcutAction] = [:]
        for action in editorActions {
            let bindings = defaults[action] ?? []
            XCTAssertFalse(bindings.isEmpty, "\(action.rawValue) has no default shortcut")
            for binding in bindings {
                XCTAssertNil(owners[binding], "\(binding.displayString) is \(owners[binding]?.rawValue ?? "")'s and \(action.rawValue)'s")
                owners[binding] = action
            }
        }
        XCTAssertEqual(Set(ShortcutAction.allCases.map(\.rawValue)).count, ShortcutAction.allCases.count)
        XCTAssertEqual(defaults[.editorPlayPause], [KeyBinding(key: "space"), KeyBinding(key: "k")])
        XCTAssertEqual(defaults[.editorSkipBack], [KeyBinding(key: "j"), KeyBinding(key: ",")])
        XCTAssertEqual(defaults[.editorSkipForward], [KeyBinding(key: "l"), KeyBinding(key: ".")])
    }

    /// No Command shortcut of the editor's is a menu command's, but the
    /// Edit menu's Undo, Redo, Cut, Copy, Paste, and Select All, which the
    /// editor answers itself; so Close, Quit, Minimize, Settings, and the
    /// rest keep working in its window. The menus shown only with a reader
    /// or a Library window in front are left out: they show, and answer, the
    /// shortcuts' keys there (FR22), and none of them with an editor in
    /// front, so Navigate > Book Settings' Command-I is the editor's Info's too.
    func testTheEditorsCommandShortcutsAreNoMenuCommands() throws {
        let menu = try XCTUnwrap(NSApp.mainMenu)
        let editMenuCommands: Set<String> = ["z", "Z", "x", "c", "v", "a"]
        let windowMenus = MenuVisibilityManager.allContextMenuTitles
        var answered: [String: String] = [:]
        for shown in menu.items where !windowMenus.contains(shown.title) {
            for item in shown.submenu.map(Self.allItems(of:)) ?? [] where !item.keyEquivalent.isEmpty {
                let modifiers = item.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask)
                answered[Self.signature(item.keyEquivalent, modifiers)] = item.title
            }
        }
        XCTAssertFalse(answered.isEmpty, "no menu item has a key, so nothing is compared")
        let manager = KeyboardShortcutManager(userDefaults: makeSandboxedPreferences("editor-window-menus"), installsEventMonitor: false)
        for kind in [ShortcutWindowKind.reader, .library] {
            XCTAssertEqual(manager.menuKeys(in: kind, front: .audioEditor), ShortcutKeys(), "\(kind)'s menus answer keys in an editor's window")
        }
        for action in editorActions {
            for binding in ShortcutAction.defaultBindings[action] ?? [] where binding.command || binding.control {
                guard let signature = Self.signature(of: binding) else { continue }
                if let title = answered[signature] {
                    let isEditMenus = editMenuCommands.contains(binding.shift ? binding.key.uppercased() : binding.key)
                    XCTAssertTrue(isEditMenus, "\(action.rawValue)'s \(binding.displayString) is the menu command \(title)'s")
                }
            }
        }
    }

    // MARK: - Changing Them

    /// A key given to an editor action leaves the other editor actions,
    /// and only them: the reader's Space stays.
    func testAKeyMovesOnlyWithinItsGroup() {
        let store = makeSandboxedPreferences("editor-shortcuts")
        let manager = KeyboardShortcutManager(userDefaults: store, installsEventMonitor: false)

        manager.addBinding(KeyBinding(key: "space"), to: .editorStop)

        XCTAssertEqual(manager.bindingsFor(.editorStop), [KeyBinding(key: "s"), KeyBinding(key: "space")])
        XCTAssertEqual(manager.bindingsFor(.editorPlayPause), [KeyBinding(key: "k")])
        XCTAssertEqual(manager.bindingsFor(.togglePlayback), [KeyBinding(key: "space"), KeyBinding(key: "k")])

        manager.addBinding(KeyBinding(key: "s"), to: .whereAmI)
        XCTAssertEqual(manager.bindingsFor(.editorStop), [KeyBinding(key: "s"), KeyBinding(key: "space")], "a reader key took an editor key")
    }

    /// The editor's defaults reach shortcuts saved before the editor
    /// existed, moved to the record of the user's edits (FR12), skipping
    /// only the keys the editor's own group holds.
    func testDefaultsAddedLaterSkipOnlyTheirOwnGroupsKeys() {
        var saved = ShortcutAction.defaultBindings.filter { $0.key.defaultScope != .audioEditor }
        saved[.whereAmI] = [KeyBinding(key: "w"), KeyBinding(key: "j", command: true)]

        let moved = ShortcutEdits.migrating(savedMap: saved, fileLists: nil)
        let loaded = moved.edits.effectiveBindings(defaults: ShortcutAction.defaultBindings)

        XCTAssertEqual(moved.edits.editedActions, [.whereAmI])
        XCTAssertEqual(loaded[.editorPlayPause], [KeyBinding(key: "space"), KeyBinding(key: "k")])
        XCTAssertEqual(loaded[.editorWhereAmI], [KeyBinding(key: "w")])
        XCTAssertEqual(loaded[.togglePlayback], [KeyBinding(key: "space"), KeyBinding(key: "k")])
    }

    /// A shortcut config.json gives an editor action moves from the other
    /// editor actions only.
    func testConfigMovesAKeyOnlyWithinItsGroup() {
        let adopted = ShortcutEdits().adopting([.editorStop: ["space"]]).edits
            .effectiveBindings(defaults: ShortcutAction.defaultBindings)

        XCTAssertEqual(adopted[.editorStop], [KeyBinding(key: "space")])
        XCTAssertEqual(adopted[.editorPlayPause], [KeyBinding(key: "k")])
        XCTAssertEqual(adopted[.togglePlayback], [KeyBinding(key: "space"), KeyBinding(key: "k")])
    }

    // MARK: - Words

    /// Every shortcut is said in words, its modifiers first, as the
    /// Shortcuts tab says it, from the one table of key names (#1508):
    /// "Shift + J", where the editor's hints once said "Shift-J".
    func testShortcutsAreSaidInWords() {
        XCTAssertEqual(AudioEditorWording.shortcutSentence([KeyBinding(key: "j", shift: true)]), "Shortcut: Shift + J.")
        XCTAssertEqual(AudioEditorWording.shortcutSentence([KeyBinding(key: ",", option: true)]), "Shortcut: Option + Comma.")
        XCTAssertEqual(
            AudioEditorWording.shortcutSentence([KeyBinding(key: "upArrow", command: true, option: true)]),
            "Shortcut: Option + Command + Up Arrow."
        )
        XCTAssertEqual(AudioEditorWording.shortcutSentence([KeyBinding(key: "space")]), "Shortcut: Space.")
        XCTAssertEqual(AudioEditorWording.shortcutSentence([]), "No shortcut.")
        XCTAssertEqual(AudioEditorWording.shortcutSentence([KeyBinding(key: "w")]), "Shortcut: W.")
        XCTAssertEqual(AudioEditorWording.shortcutSentence([KeyBinding(key: "j"), KeyBinding(key: ",")]), "Shortcuts: J or Comma.")
        XCTAssertEqual(
            AudioEditorWording.shortcutSentence([KeyBinding(key: "j"), KeyBinding(key: ","), KeyBinding(key: "delete")]),
            "Shortcuts: J, Comma, or Delete."
        )
        XCTAssertEqual(
            AudioEditorWording.hint(for: .editorSkipBackLong, bindings: [KeyBinding(key: "j", shift: true)]),
            "Moves the cursor back ten seconds. Shortcut: Shift + J."
        )
        for binding in ShortcutAction.audioEditorDefaultBindings.values.flatMap({ $0 }) {
            XCTAssertEqual(AudioEditorWording.shortcutSentence([binding]), "Shortcut: \(binding.accessibleDisplayString).")
        }
        for action in editorActions {
            XCTAssertFalse(AudioEditorWording.explanation(of: action).isEmpty, "\(action.rawValue) says nothing of what it does")
        }
    }

    // MARK: - Helpers

    /// Every item of `menu` and of its submenus.
    private static func allItems(of menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { item in [item] + (item.submenu.map(allItems(of:)) ?? []) }
    }

    /// A menu key equivalent and its modifiers, as one string; a capital
    /// letter counts as Shift held, as AppKit reads it.
    private static func signature(_ key: String, _ modifiers: NSEvent.ModifierFlags) -> String {
        let shift = modifiers.contains(.shift) || key != key.lowercased()
        return "\(modifiers.contains(.control) ? "^" : "")\(modifiers.contains(.option) ? "~" : "")"
            + "\(shift ? "$" : "")\(modifiers.contains(.command) ? "@" : "")\(key.lowercased())"
    }

    /// A binding as a menu would hold it, or nil for a key no menu uses.
    private static func signature(of binding: KeyBinding) -> String? {
        let named: [String: Int] = [
            "upArrow": NSUpArrowFunctionKey, "downArrow": NSDownArrowFunctionKey,
            "leftArrow": NSLeftArrowFunctionKey, "rightArrow": NSRightArrowFunctionKey,
        ]
        let key: String
        if let code = named[binding.key], let scalar = UnicodeScalar(code) {
            key = String(Character(scalar))
        } else if binding.key == "delete" {
            key = "\u{8}"
        } else if binding.key.count == 1 {
            key = binding.key
        } else {
            return nil
        }
        var modifiers: NSEvent.ModifierFlags = []
        if binding.control { modifiers.insert(.control) }
        if binding.option { modifiers.insert(.option) }
        if binding.shift { modifiers.insert(.shift) }
        if binding.command { modifiers.insert(.command) }
        return signature(key, modifiers)
    }
}
