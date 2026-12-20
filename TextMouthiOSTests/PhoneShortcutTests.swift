import UIKit
import XCTest
@testable import TextMouth

/// Hardware key translation, dispatch and availability in the iPhone bundle.
@MainActor
final class PhoneShortcutTests: XCTestCase {
    /// Keep the reader's sheets on their own controls and the Library's
    /// selection commands on the row's rotor. Never dispatch through both.
    func testScreensAndControls() {
        XCTAssertEqual(PhoneShortcuts.controls[.addBookmark], .addBookmark)
        XCTAssertEqual(PhoneShortcuts.controls[.showHeadingList], .headings)
        XCTAssertEqual(PhoneShortcuts.rowActions[.removeFromLibrary], .remove)
        XCTAssertTrue(PhoneShortcuts.recording.isDisjoint(with: PhoneShortcuts.reader))
        XCTAssertFalse(PhoneShortcuts.library.contains(.showSleepTimer))
        XCTAssertTrue(PhoneShortcuts.library.isSuperset(of: [.goForward, .toggleEditMode, .goBack]))
        XCTAssertEqual(PhoneShortcuts.groups([.showBookInfo, .skipForward, .showBookInfo]),
                       [ShortcutAction.showBookInfo.category, ShortcutAction.skipForward.category])
    }

    /// The selector receives a property-list string. Every shipped chord
    /// must survive that round trip, including plus and arrow keys.
    func testUIKitInputs() {
        for action in PhoneShortcuts.reader.union(PhoneShortcuts.library).union(PhoneShortcuts.recording) {
            for key in ShortcutAction.defaultBindings[action] ?? [] {
                XCTAssertNotNil(key.phoneInput, action.rawValue)
                XCTAssertEqual(KeyBinding(configText: key.stroke.configText), key.stroke)
            }
        }
        XCTAssertEqual(KeyBinding(key: "rightArrow").phoneInput, UIKeyCommand.inputRightArrow)
        XCTAssertEqual(KeyBinding(key: "b", command: true, option: true, shift: true).phoneFlags, [.command, .alternate, .shift])
        XCTAssertNil(KeyBinding(key: "unsupported").phoneInput)
    }

    /// Holding Control or Option alone must still work. The VoiceOver
    /// modifier and the system Search combination cannot become app keys.
    func testSystemChords() {
        XCTAssertFalse(PhoneShortcuts.admits(KeyBinding(key: "f", option: true, control: true)))
        XCTAssertFalse(PhoneShortcuts.admits(KeyBinding(key: "space", command: true)))
        XCTAssertTrue(PhoneShortcuts.admits(KeyBinding(key: "f", command: true, option: true)))
        XCTAssertTrue(PhoneShortcuts.admits(KeyBinding(key: "f", control: true)))
        XCTAssertFalse(PhoneShortcutWording.reserved.isEmpty)
    }
}
