import AppKit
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

    /// A letter alone in the Library stays the list's, in any layout, and a field being typed in keeps it.
    func testTypingStaysTyping() throws {
        let (manager, posted) = makeManager("typing", command: "j")
        let press = try ShortcutKeyPresses.keyDown(keyCode: 38, characters: "о", modifiers: [])
        XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: makeShortcutWindow(.library), firstResponder: nil))
        XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: makeShortcutWindow(.reader), firstResponder: NSTextView()))
        XCTAssertEqual(posted.names, [])
    }

    /// Which keys have a Latin key beneath them, and what that key may be.
    func testWhichKeysAreWrittenInAnotherScript() {
        for key in ["о", "б", "ξ", "ח", "ت", "لا", "١"] {
            XCTAssertTrue(KeyBinding(key: key).isWrittenInAnotherScript, key)
        }
        for key in ["j", "é", "ß", "²", "§", "№", "\u{F72D}", "space", "7", ",", ""] {
            XCTAssertFalse(KeyBinding(key: key).isWrittenInAnotherScript, key)
        }
        XCTAssertEqual(KeyBinding(key: "о", control: true).inLatin("J"), KeyBinding(key: "j", control: true))
        for unusable in [nil, "", "о", " ", "\u{3}", "jk"] {
            XCTAssertNil(KeyBinding(key: "о").inLatin(unusable))
        }
    }

    /// A manager with a store of its own, the keys as this build gives them, whose layout gives `command` for every key with
    /// Command held, and what it posts.
    private func makeManager(
        _ label: String, command: String
    ) -> (manager: KeyboardShortcutManager, posted: PostedShortcutActions) {
        let center = NotificationCenter()
        let manager = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("key-layout-\(label)"), installsEventMonitor: false, notificationCenter: center
        )
        manager.commandCharacters = { _ in command }
        return (manager, PostedShortcutActions(on: center))
    }
}
