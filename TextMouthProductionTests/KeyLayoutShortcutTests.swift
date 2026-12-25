import AppKit
import Carbon
import XCTest
@testable import TextMouth

/// Letter shortcuts in a keyboard layout that isn't Latin (B242). The presses are made up with the characters macOS's own
/// layouts give the keys, read from the layouts' data on December 24, 2026; no key is pressed and no layout is changed.
@MainActor
final class KeyLayoutShortcutTests: XCTestCase {
    /// The key with code 38, J on a US keyboard, as each layout of another script gives it. Command gives "j" in each.
    private static let jInOtherScripts = ["о", "ξ", "ח", "ت"]

    /// A press of J's key in a Russian, Greek, Hebrew, or Arabic layout does what J does, and so does Shift-J, which skips
    /// by the Shift unit.
    func testAKeyOfAnotherScriptDoesWhatTheLatinKeyBeneathItDoes() throws {
        let reader = makeShortcutWindow(.reader)
        for shift in [false, true] {
            let latin = makeManager("latin-\(shift)", command: "j")
            XCTAssertTrue(latin.manager.handleKeyEvent(
                try ShortcutKeyPresses.keyPress(of: KeyBinding(key: "j", shift: shift)), keyWindow: reader, firstResponder: nil
            ))
            XCTAssertEqual(latin.posted.names.count, 1)
            for (number, character) in Self.jInOtherScripts.enumerated() {
                let other = makeManager("other-\(shift)-\(number)", command: shift ? "J" : "j")
                let press = try ShortcutKeyPresses.keyDown(
                    keyCode: 38, characters: shift ? character.uppercased() : character, modifiers: shift ? .shift : []
                )
                XCTAssertTrue(other.manager.handleKeyEvent(press, keyWindow: reader, firstResponder: nil), character)
                XCTAssertEqual(other.posted.names, latin.posted.names, character)
            }
        }
    }

    /// A key the listener assigned in their own layout is theirs: the Latin key beneath it isn't tried, so one press never
    /// runs two commands.
    func testAShortcutOfTheListenersOwnLayoutGoesFirst() throws {
        let (manager, posted) = makeManager("own", command: "j")
        XCTAssertNil(manager.updateBindings(for: .nextBookmark, to: [KeyBinding(key: "о")]))
        XCTAssertTrue(manager.handleKeyEvent(
            try ShortcutKeyPresses.keyDown(keyCode: 38, characters: "о", modifiers: []),
            keyWindow: makeShortcutWindow(.reader), firstResponder: nil
        ))
        XCTAssertEqual(posted.names, [ShortcutAction.nextBookmark.rawValue])
    }

    /// A key with Control is found by its place too: Control-C in a Russian layout is Current Heading's in Headings.
    func testControlWithAKeyOfAnotherScript() throws {
        let (manager, posted) = makeManager("control", command: "c")
        let press = try ShortcutKeyPresses.keyDown(keyCode: 8, characters: "\u{3}", ignoringModifiers: "с", modifiers: .control)
        XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: makeShortcutWindow(.headings), firstResponder: nil))
        XCTAssertEqual(posted.names, [ShortcutAction.goToCurrentHeading.rawValue])
    }

    /// A Latin layout keeps its own letters: Dvorak's key gives "h", and French's "é" is Latin, so neither is tried as the
    /// key beneath, though a layout gives "j" with Command.
    func testALatinLayoutStaysAsItIs() throws {
        let (manager, posted) = makeManager("dvorak", command: "j")
        let reader = makeShortcutWindow(.reader)
        for character in ["h", "é"] {
            let press = try ShortcutKeyPresses.keyDown(keyCode: 38, characters: character, modifiers: [])
            XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: reader, firstResponder: nil), character)
        }
        XCTAssertEqual(posted.names, [])
    }

    /// macOS's own layouts, read as they are and none of them chosen: in those of other scripts the reader's letter keys do
    /// what they do on a US keyboard, and in the Latin ones no key, with Shift or without, is tried as another.
    func testTheReadersLettersInMacOSsOwnLayouts() throws {
        let reader = makeShortcutWindow(.reader)
        let keys: [(code: UInt16, action: ShortcutAction)] = [
            (38, .skipBackward), (40, .togglePlayback), (37, .skipForward), (3, .cycleForwardNavigationUnit),
            (11, .cycleBackwardNavigationUnit), (13, .whereAmI),
        ]
        for name in ["Russian", "Ukrainian", "Greek", "Hebrew", "Arabic", "Persian", "Urdu", "Devanagari", "Thai", "2SetHangul"] {
            let layout = try XCTUnwrap(SystemKeyboardLayout(name), "macOS has no layout \(name)")
            let (manager, posted) = makeManager("system-\(name)", command: nil)
            manager.commandCharacters = { layout.characters(ofKey: $0.keyCode, modifiers: cmdKey) }
            for (code, action) in keys {
                let press = try ShortcutKeyPresses.keyDown(keyCode: code, characters: layout.characters(ofKey: code), modifiers: [])
                XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: reader, firstResponder: nil), "\(name), \(action.rawValue)")
            }
            XCTAssertEqual(posted.names, keys.map(\.action.rawValue), name)
        }
        for name in ["US", "British", "French", "French-PC", "German", "SwissGerman", "Spanish-ISO", "Polish", "Turkish",
                     "Dvorak", "DVORAK-QWERTYCMD", "Vietnamese"] {
            let layout = try XCTUnwrap(SystemKeyboardLayout(name), "macOS has no layout \(name)")
            for code in UInt16(0)...50 {
                for shift in [0, shiftKey] {
                    let key = KeyBinding(key: layout.characters(ofKey: code, modifiers: shift).lowercased())
                    XCTAssertNil(key.inLatin(layout.characters(ofKey: code, modifiers: shift | cmdKey)), "\(name), \(key.key)")
                }
            }
        }
    }

    /// AppKit itself says what a key gives with Command, in the layout in use: "j" for J's key, whatever the press says it gave.
    func testAppKitGivesTheLatinKey() throws {
        try TestMachine.skipUnlessGitHubRunner("It reads the keyboard layout in use")
        let (manager, posted) = makeManager("appkit", command: nil)
        for (character, modifiers) in [("о", []), ("О", .shift)] as [(String, NSEvent.ModifierFlags)] {
            let press = try ShortcutKeyPresses.keyDown(keyCode: 38, characters: character, modifiers: modifiers)
            XCTAssertEqual(manager.commandCharacters(press)?.lowercased(), "j")
            XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: makeShortcutWindow(.reader), firstResponder: nil))
        }
        XCTAssertEqual(posted.names, [ShortcutAction.skipBackward, .skipBackward].map(\.rawValue))
    }

    /// A key that gives a mark of its script is tried as its Latin key too: W in a Hebrew layout, and Shift-L in an Arabic one,
    /// which skips by the Shift unit.
    func testTheMarksOfAScriptAreTriedToo() throws {
        let reader = makeShortcutWindow(.reader)
        for (code, character, command, action): (UInt16, String, String, ShortcutAction) in [
            (13, "׳", "w", .whereAmI), (37, "٬", "L", .skipForward),
        ] {
            let (manager, posted) = makeManager("marks-\(command)", command: command)
            let press = try ShortcutKeyPresses.keyDown(
                keyCode: code, characters: character, modifiers: command == "L" ? .shift : []
            )
            XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: reader, firstResponder: nil), character)
            XCTAssertEqual(posted.names, [action.rawValue])
        }
    }

    /// A letter alone in the Library stays the list's, in any layout, and a field being typed in keeps it.
    func testTypingStaysTyping() throws {
        let (manager, posted) = makeManager("typing", command: "j")
        let press = try ShortcutKeyPresses.keyDown(keyCode: 38, characters: "о", modifiers: [])
        XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: makeShortcutWindow(.library), firstResponder: nil))
        XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: makeShortcutWindow(.reader), firstResponder: NSTextView()))
        XCTAssertEqual(posted.names, [])
    }

    /// A letter of another script alone in the Library stays the list's, which goes to the books that begin with it, though the
    /// key beneath is a mark that a shortcut has: the Russian "б" is the comma's key. In a reader the shortcut acts.
    func testALetterOverAMarkStaysTheLibrarysLetter() throws {
        let (manager, posted) = makeManager("mark", command: ",")
        XCTAssertNil(manager.updateBindings(for: .goToLibrary, to: [KeyBinding(key: ",")]))
        let press = try ShortcutKeyPresses.keyDown(keyCode: 43, characters: "б", modifiers: [])
        XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: makeShortcutWindow(.library), firstResponder: nil))
        XCTAssertEqual(posted.names, [])
        XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: makeShortcutWindow(.reader), firstResponder: nil))
        XCTAssertEqual(posted.names, [ShortcutAction.goToLibrary.rawValue])
    }

    /// Which keys have a Latin key beneath them, and what that key may be.
    func testWhichKeysAreWrittenInAnotherScript() {
        for key in ["о", "б", "ξ", "ח", "׳", "ت", "لا", "١", "٬", "،", "ـ", "ๆ", "か"] {
            XCTAssertTrue(KeyBinding(key: key).isWrittenInAnotherScript, key)
        }
        for key in ["j", "é", "ß", "²", "µ", "§", "£", "€", "¿", "«", "№", "\u{F72D}", "space", "7", ",", ""] {
            XCTAssertFalse(KeyBinding(key: key).isWrittenInAnotherScript, key)
        }
        XCTAssertEqual(KeyBinding(key: "о", control: true).inLatin("J"), KeyBinding(key: "j", control: true))
        for unusable in [nil, "", "о", " ", "\u{3}", "jk"] {
            XCTAssertNil(KeyBinding(key: "о").inLatin(unusable))
        }
    }

    /// A manager with a store of its own, the keys as this build gives them, whose layout gives `command` for every key with
    /// Command held, or AppKit's own for nil, and what it posts.
    private func makeManager(
        _ label: String, command: String?
    ) -> (manager: KeyboardShortcutManager, posted: PostedShortcutActions) {
        let center = NotificationCenter()
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("key-layout-\(label)"), installsEventMonitor: false, notificationCenter: center
        )
        if let command { manager.commandCharacters = { _ in command } }
        return (manager, PostedShortcutActions(on: center))
    }
}

/// One of macOS's keyboard layouts, read from its data without being chosen.
private struct SystemKeyboardLayout {
    /// The layout's table, which `UCKeyTranslate` reads.
    private let table: Data

    /// The layout that macOS calls `com.apple.keylayout.NAME`; nil when it has none.
    init?(_ name: String) {
        let wanted = [kTISPropertyInputSourceID as String: "com.apple.keylayout.\(name)"] as CFDictionary
        guard let sources = TISCreateInputSourceList(wanted, true)?.takeRetainedValue() as? [TISInputSource],
              let source = sources.first,
              let data = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        table = Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue() as Data
    }

    /// What the key with `code` gives with Carbon's `modifiers` held; nothing for a dead key.
    func characters(ofKey code: UInt16, modifiers: Int = 0) -> String {
        let capacity = 8
        var units = [UniChar](repeating: 0, count: capacity)
        var length = 0
        var deadKeys: UInt32 = 0
        _ = table.withUnsafeBytes { bytes in
            UCKeyTranslate(
                bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress, code, UInt16(kUCKeyActionDown),
                UInt32(modifiers >> 8), UInt32(LMGetKbdType()), 0, &deadKeys, capacity, &length, &units
            )
        }
        return String(utf16CodeUnits: units, count: length)
    }
}
