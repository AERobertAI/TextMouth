import GameController
import SwiftUI
import UIKit
import XCTest
@testable import TextMouth

/// The keys the iPhone's menus and VoiceOver actions name with their commands
/// (FR22), and its audio editor's buttons in their hints (FR111): only while a
/// hardware keyboard is connected, only the keys the screen takes, each with
/// the command it does run, and following a changed or removed shortcut at
/// once. The keyboard is the test's own, told of by the test's own
/// notification center, and so is each store. The menus themselves are
/// `ShortcutKeyNamesUITests`' to read.
@MainActor
final class PhoneShortcutKeysTests: XCTestCase {
    private let commandI = KeyBinding(key: "i", command: true)
    private let controlCommandR = KeyBinding(key: "r", command: true, control: true)

    // MARK: - Which Keys

    /// Without a keyboard no command names a key. The names come with the
    /// first keyboard and go with the last, as GameController tells of them.
    func testKeysAreNamedOnlyWhileAKeyboardIsConnected() {
        let center = NotificationCenter()
        let keyboard = PhoneHardwareKeyboard(isConnected: false, center: center)
        let manager = makeManager("connected")
        let library = screen(.library, PhoneShortcuts.library)
        XCTAssertEqual(library.namedKeys(of: manager, on: keyboard), ShortcutKeys())

        center.post(name: .GCKeyboardDidConnect, object: nil)
        XCTAssertTrue(waitUntil { keyboard.isConnected })
        XCTAssertEqual(library.namedKeys(of: manager, on: keyboard).words(for: .showBookInfo), "Command + I")

        center.post(name: .GCKeyboardDidDisconnect, object: nil)
        XCTAssertTrue(waitUntil { !keyboard.isConnected })
        XCTAssertEqual(library.namedKeys(of: manager, on: keyboard), ShortcutKeys())
    }

    /// Each screen's commands name the keys that screen takes, in the
    /// Shortcuts list's words, and follow a changed and a removed one. A
    /// letter alone is no key in the Library, where it finds a title.
    func testEachScreenNamesTheKeysItTakes() {
        let keyboard = PhoneHardwareKeyboard(isConnected: true, center: NotificationCenter())
        let manager = makeManager("screens")
        /// The words for `action`'s keys on `screen` now.
        func words(for action: ShortcutAction, on screen: PhoneShortcuts) -> String? {
            screen.namedKeys(of: manager, on: keyboard).words(for: action)
        }
        let library = screen(.library, PhoneShortcuts.library)
        let reader = screen(.reader, PhoneShortcuts.reader)
        let editor = screen(.audioEditor, PhoneShortcuts.editor)
        XCTAssertEqual(words(for: .openSelectedBook, on: library), "Return")
        XCTAssertEqual(words(for: .moveBookUp, on: library), "Shift + Command + Up Arrow")
        XCTAssertEqual(words(for: .togglePlayback, on: library), "Space")
        XCTAssertEqual(words(for: .togglePlayback, on: reader), "Space or K")
        XCTAssertEqual(words(for: .whereAmIFull, on: reader), "W twice")
        XCTAssertNil(words(for: .whereAmIFull, on: library))
        XCTAssertNil(words(for: .moveBookUp, on: reader))
        XCTAssertEqual(words(for: .editorPlayPause, on: editor), "Space or K")
        XCTAssertNil(words(for: .showBookInfo, on: editor))

        XCTAssertNil(manager.updateBindings(for: .moveBookUp, to: [controlCommandR]))
        XCTAssertEqual(words(for: .moveBookUp, on: library), "Control + Command + R")
        XCTAssertNil(manager.updateBindings(for: .moveBookUp, to: []))
        XCTAssertNil(words(for: .moveBookUp, on: library))
    }

    /// The hint of a button of the audio editor ends with the keys its screen
    /// takes, and follows a changed key, a removed one, and the keyboard
    /// (FR111). A command that only the Mac has a key for says what it does
    /// and no more: no key without Command or Control selects, marks or edits
    /// here, and Escape is iOS's.
    func testTheAudioEditorsHintsEndWithTheKeysItTakes() {
        let center = NotificationCenter()
        let keyboard = PhoneHardwareKeyboard(isConnected: true, center: center)
        let manager = makeManager("editor-hints")
        let editor = screen(.audioEditor, PhoneShortcuts.editor)
        let commands = PhoneAudioEditorButtons.commandLists.flatMap(\.actions)
        /// The hint of `action`'s button now, while the button can act.
        func hint(_ action: ShortcutAction) -> String {
            editor.namedKeys(of: manager, on: keyboard).hint(AudioEditorWording.explanation(of: action), naming: action)
        }
        /// The commands whose hints name no key now, in the screen's order.
        func withoutKeys() -> [ShortcutAction] { commands.filter { hint($0) == AudioEditorWording.explanation(of: $0) } }

        let theMacsAlone: [ShortcutAction] = [
            .editorMarkIn, .editorMarkOut, .editorSelectToPreviousPause, .editorSelectToNextPause, .editorSelectChapter,
            .editorClearSelection, .editorAddMarker, .editorTrimToSelection, .editorInsertSilence, .editorInsertChapter,
            .editorApplyFilter, .editorPunchIn,
        ]
        XCTAssertEqual(withoutKeys(), theMacsAlone)
        XCTAssertEqual(hint(.editorPlayPause), "Plays from the cursor, or pauses. Shortcuts: Space or K.")
        XCTAssertEqual(hint(.editorGoToTime), "Moves the cursor to a time you type. Shortcut: G.")
        XCTAssertEqual(hint(.editorCopy), "Copies the selection for Paste. Shortcut: Command + C.")
        XCTAssertEqual(hint(.editorCut), "Cuts the selection out, and keeps it for Paste. Shortcut: Command + X.", "Delete is the Mac's")

        XCTAssertNil(manager.updateBindings(for: .editorCopy, to: [controlCommandR]))
        XCTAssertEqual(hint(.editorCopy), "Copies the selection for Paste. Shortcut: Control + Command + R.")
        XCTAssertNil(manager.updateBindings(for: .editorCopy, to: []))
        XCTAssertEqual(hint(.editorCopy), "Copies the selection for Paste.")

        center.post(name: .GCKeyboardDidDisconnect, object: nil)
        XCTAssertTrue(waitUntil { !keyboard.isConnected })
        XCTAssertEqual(withoutKeys(), commands)
        center.post(name: .GCKeyboardDidConnect, object: nil)
        XCTAssertTrue(waitUntil { keyboard.isConnected })
        XCTAssertEqual(withoutKeys(), commands.filter { theMacsAlone.contains($0) || $0 == .editorCopy })
    }

    /// New Recording's first button ends its hint with the key that presses it
    /// as it stands: Record's, then, once a take is under way, that of Pause or
    /// Resume. Stop and Add Marker have their own (B200).
    func testNewRecordingsButtonsNameTheKeysThatPressThem() {
        let keyboard = PhoneHardwareKeyboard(isConnected: true, center: NotificationCenter())
        let keys = screen(.recording, PhoneShortcuts.recording).namedKeys(of: makeManager("recording"), on: keyboard)
        let states: [(state: RecordingService.State, title: String, key: String)] = [
            (.idle, "Record", "Command + R"), (.recording, "Pause", "Command + P"), (.paused, "Resume", "Command + P"),
        ]
        for (state, title, key) in states {
            let button = PhoneRecordSheet.primary(in: state, device: "AirPods Pro", canRecord: true)
            XCTAssertEqual(button.title, title)
            XCTAssertEqual(keys.hint(button.hint, naming: button.action), "\(button.hint) Shortcut: \(key).", title)
        }
        XCTAssertEqual(keys.words(for: .recordingStop), "Command + Period")
        XCTAssertEqual(keys.words(for: .recordingAddMarker), "Command + K")
    }

    /// Add to Library takes the Library's keys for its choices while it is
    /// open, so each choice names its key, and the key chooses it. Add from
    /// URL names one once the listener has given it one (B200).
    func testAddToLibrarysChoicesNameTheKeysThatChooseThem() {
        let keyboard = PhoneHardwareKeyboard(isConnected: true, center: NotificationCenter())
        let manager = makeManager("add-to-library")
        let choices = AddToLibraryChoice.allCases.map(\.action)
        var chosen: [ShortcutAction] = []
        let sheet = PhoneAddToLibrarySheet.shortcuts(available: { true }) { chosen.append($0) }
        /// The key each choice names now, in the sheet's order.
        func named() -> [String?] { choices.map { sheet.namedKeys(of: manager, on: keyboard).words(for: $0) } }

        let keys: [String?] = [
            "Command + O", "Shift + Command + O", "Shift + Command + T", "Option + Command + N", "Shift + Command + F",
        ]
        XCTAssertEqual(named(), keys + [nil])
        XCTAssertNil(manager.updateBindings(for: .addFromURL, to: [controlCommandR]))
        XCTAssertEqual(named(), keys + ["Control + Command + R"])

        for choice in choices { sheet.handler(choice)?() }
        XCTAssertEqual(chosen, choices)
    }

    // MARK: - Which Key Runs a Command

    /// On every kind of row, each key the row takes is named by the command
    /// it runs there: Book Info's, by Feed Info on a feed and by Speak Full
    /// Info on a folder. So no name promises what its key does not do.
    func testARowsCommandNamesTheKeyThatRunsItThere() {
        let feedFolder = UUID()
        let feedInFolder: (UUID) -> UUID? = { $0 == feedFolder ? UUID() : nil }
        let rows: [PhoneRowID] = [
            .book(UUID()), .folder(UUID()), .folder(feedFolder), .feed(UUID()), .feedItem(feedID: UUID(), itemID: "guid:1"),
        ]
        for row in rows {
            /// The action whose key, of `keys`, runs `command` on this row.
            func shortcut(for command: PhoneLibraryOffer.Action, in keys: ShortcutKeys) -> ShortcutAction? {
                PhoneShortcuts.shortcut(for: command, on: row, in: keys, feedInFolder: feedInFolder)
            }
            for action in PhoneShortcuts.rowActions.keys {
                let command = PhoneShortcuts.rowChoice(action, on: row, feedInFolder: feedInFolder)
                XCTAssertEqual(
                    command.flatMap { shortcut(for: $0, in: ShortcutKeys([action: [commandI]])) }, action,
                    "\(action.rawValue) on \(row)"
                )
            }
            let everyKey = ShortcutKeys(Dictionary(uniqueKeysWithValues: PhoneShortcuts.library.map { ($0, [commandI]) }))
            XCTAssertEqual(shortcut(for: .spokenInfo(.full), in: everyKey), .speakFullInfo, "a command's own key comes first")
            XCTAssertEqual(shortcut(for: .feedItem(.open), in: everyKey), .openSelectedBook, "Return opens the row")
            for command in [.select, .export, .renameFolder, .deleteFolder, .feed(.checkFeed)] as [PhoneLibraryOffer.Action] {
                XCTAssertNil(shortcut(for: command, in: everyKey), "\(command) on \(row)")
            }
        }
    }

    /// The reader's Book Actions know the actions whose keys do the same on
    /// its screen: the sheets that have a key, and the commands of the Mac's
    /// that open none.
    func testTheReadersBookActionsKnowTheActionsThatRunThem() {
        XCTAssertEqual(
            PhoneReaderControl.bookActionItems.map { PhoneShortcuts.shortcut(for: $0) },
            [.searchInBook, .showSleepTimer, nil, .showBookInfo, nil]
        )
        let keyed = PhoneBookActionCommand.allCases.filter { PhoneShortcuts.shortcut(for: $0) != nil }
        XCTAssertEqual(keyed, [.goToSpokenPassage, .moveToLibrary, .reloadFromWeb])
        XCTAssertEqual(keyed.map { PhoneShortcuts.shortcut(for: $0) }, [.goToSpokenPassage, .moveToLibrary, .reloadFromWeb])
    }

    // MARK: - On a Screen

    /// A control's VoiceOver actions name their keys, and follow a changed
    /// key, a removed one, and the keyboard going, though nothing else on the
    /// screen changes.
    func testAControlsActionsFollowTheKeysAndTheKeyboard() throws {
        let center = NotificationCenter()
        let keyboard = PhoneHardwareKeyboard(isConnected: true, center: center)
        let manager = makeManager("control")
        var control: UIView?
        let view = PhoneControl(
            describe: {
                PhoneControlDescription(label: "Where Am I?", traits: .button, actions: [.whereAmIFullSummary, .copyReadingPosition])
            },
            viewChanged: { control = $0 }
        )
        .namesShortcutKeys(of: screen(.reader, PhoneShortcuts.reader), from: manager, on: keyboard)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        defer { window.isHidden = true }

        /// Fails unless the control's two actions come to be named `names`.
        func assertNames(_ names: [String], _ change: String, line: UInt = #line) {
            /// The names VoiceOver would be given now.
            func shown() -> [String] { control?.accessibilityCustomActions?.map(\.name) ?? [] }
            XCTAssertTrue(waitUntil { shown() == names }, "\(change), the actions are \(shown())", line: line)
        }
        assertNames(["Where Am I? Full Summary, W twice", "Copy Reading Position, Shift + Command + P"], "At first")
        XCTAssertNil(manager.updateBindings(for: .copyReadingPosition, to: [controlCommandR]))
        assertNames(["Where Am I? Full Summary, W twice", "Copy Reading Position, Control + Command + R"], "With another key")
        XCTAssertNil(manager.updateBindings(for: .copyReadingPosition, to: []))
        assertNames(["Where Am I? Full Summary, W twice", "Copy Reading Position"], "Without its key")
        center.post(name: .GCKeyboardDidDisconnect, object: nil)
        assertNames(["Where Am I? Full Summary", "Copy Reading Position"], "Without a keyboard")
    }

    // MARK: - Helpers

    /// A screen of `kind` that takes `actions`, in front, each doing nothing.
    private func screen(_ kind: ShortcutWindowKind, _ actions: Set<ShortcutAction>) -> PhoneShortcuts {
        PhoneShortcuts(kind: kind, actions: actions, available: { true }, handler: { _ in nil })
    }

    /// A shortcut manager with the default keys, from a preferences store of
    /// the test's own, posting where nothing listens.
    private func makeManager(_ label: String) -> KeyboardShortcutManager {
        KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("phone-shortcut-keys-\(label)"), notificationCenter: NotificationCenter()
        )
    }

    /// Runs the main run loop until `condition` holds, for at most 5 seconds;
    /// returns whether it came to hold.
    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            guard Date() < deadline else { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return true
    }
}
