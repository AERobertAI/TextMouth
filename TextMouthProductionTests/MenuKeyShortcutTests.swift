import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthExport

/// The menu commands' and the Record window's keys as shortcut actions of
/// their own (FR12's branch D): Open Book…, New from Text…, New Recording…,
/// Import DAISY Folder…, Add Feed…, Copy Reading Position, Search in Book,
/// Search Library…, and the Record window's Record, Pause or Resume, and Stop. Each key is
/// the key equivalent of its menu item or button, which acts on it; the
/// shortcut manager never takes it, and no other action has it, pressed
/// once or twice. Every store is the test's own.
@MainActor
final class MenuKeyShortcutTests: XCTestCase {

    // MARK: - Keys Used Below

    private let commandO = KeyBinding(key: "o", command: true)
    private let shiftCommandT = KeyBinding(key: "t", command: true, shift: true)
    private let shiftCommandP = KeyBinding(key: "p", command: true, shift: true)
    private let commandP = KeyBinding(key: "p", command: true)
    private let commandJ = KeyBinding(key: "j", command: true)

    // MARK: - The Actions

    /// The ten keys fixed before, and Search Library…'s, are actions of their
    /// own, each in the group named as its menu is, listed where its menu
    /// lists it, with its old key as its default; each title is the menu's or
    /// button's own.
    func testTheFixedKeysAreActionsWithTheirOldKeys() {
        let expected: [(action: ShortcutAction, title: String, group: String, key: KeyBinding)] = [
            (.copyReadingPosition, "Copy Reading Position", "Playback", shiftCommandP),
            (.searchInBook, "Search in Book", "Playback", KeyBinding(key: "f", command: true)),
            (.importDAISYFolder, "Import Folder…", "Library", KeyBinding(key: "o", command: true, shift: true)),
            (.addFeed, "Add Feed…", "Library", KeyBinding(key: "f", command: true, shift: true)),
            (.searchLibrary, "Search Library…", "Library", KeyBinding(key: "f", command: true, option: true)),
            (.syncNow, "Sync Now", "Library", KeyBinding(key: "s", command: true, option: true)),
            (.openBook, "Open Book…", "File", commandO),
            (.newFromText, "New from Text…", "File", shiftCommandT),
            (.newRecording, "New Recording…", "File", KeyBinding(key: "n", command: true, option: true)),
            (.recordingRecord, "Record", "New Recording", KeyBinding(key: "r", command: true)),
            (.recordingPauseOrResume, "Pause or Resume", "New Recording", commandP),
            (.recordingStop, "Stop", "New Recording", KeyBinding(key: ".", command: true)),
            // The Record window's Add Marker (FR60), last of its group.
            (.recordingAddMarker, "Add Marker", "New Recording", KeyBinding(key: "k", command: true)),
        ]

        XCTAssertEqual(ShortcutAction.allCases.filter(\.isKeyEquivalent), expected.map(\.action), "in Settings order")
        for (action, title, group, key) in expected {
            XCTAssertEqual(action.title, title)
            XCTAssertEqual(action.category, group, title)
            XCTAssertEqual(ShortcutAction.defaultBindings[action], [key], title)
            XCTAssertTrue(key.canBeKeyEquivalent, title)
        }
        XCTAssertEqual(ShortcutAction.recordingStop.rawValue, "New Recording: Stop", "config.json tells it from the editor's Stop")
        XCTAssertEqual(ShortcutAction.recordingWindowCategory, RecordingWording.windowTitle, "the group is named as VoiceOver names the window")
        XCTAssertEqual(ShortcutAction.recordingRecord.title, RecordingWording.recordTitle)
        XCTAssertEqual(ShortcutAction.recordingStop.title, CommonWording.stop)
        // Add Marker (FR60) is the button's own title and the audio editor's command's, and config.json tells the
        // two apart by their groups.
        XCTAssertEqual(ShortcutAction.recordingAddMarker.title, RecordingWording.addMarkerTitle)
        XCTAssertEqual(ShortcutAction.recordingAddMarker.title, ShortcutAction.editorAddMarker.title)
        XCTAssertEqual(ShortcutAction.recordingAddMarker.rawValue, "New Recording: Add Marker")
        XCTAssertEqual(ShortcutAction.recordingAddMarker.fullTitle, "New Recording: Add Marker")
        XCTAssertEqual(ShortcutAction.recordingAddMarker.availableScopes, [.recording], "it works in the Record window alone")
        XCTAssertEqual(ShortcutAction.allCases.filter { $0.category == "Playback" }.suffix(2), [.copyReadingPosition, .searchInBook])
        // Search Library… is Edit's, but the Shortcuts tab lists it whole with
        // the Library group, last of it (`testEveryActionIsListedWithItsGroup`).
        XCTAssertEqual(ShortcutAction.allCases.filter { $0.category == "Library" }.suffix(4), [.importDAISYFolder, .addFeed, .searchLibrary, .syncNow])
    }

    /// The manager never posts a key equivalent's action: its notification
    /// is the one choosing its menu item posts, or none of its own for a
    /// command that acts directly.
    func testTheirNotificationsAreTheirMenuItems() {
        let posted: [ShortcutAction: Notification.Name] = [
            .copyReadingPosition: .copyReadingPosition,
            .searchInBook: .searchInBook,
            .searchLibrary: .searchLibrary,
            .syncNow: .actsWithoutNotification,
            .importDAISYFolder: .importDAISYFolder,
            .addFeed: .addFeed,
            .openBook: .openBookFile,
            .newFromText: .newFromText,
            .newRecording: .actsWithoutNotification,
            .recordingRecord: .actsWithoutNotification,
            .recordingPauseOrResume: .actsWithoutNotification,
            .recordingStop: .actsWithoutNotification,
            .recordingAddMarker: .actsWithoutNotification,
        ]
        for (action, name) in posted {
            XCTAssertEqual(action.notificationName, name, action.rawValue)
        }
    }

    /// A key equivalent is one press with Command or Control that a text
    /// field does not edit with: no double press, no plain or Shift key, and
    /// none of a field's arrows, deletes, or Edit menu keys.
    func testWhatCanBeAKeyEquivalent() {
        XCTAssertTrue(commandO.canBeKeyEquivalent)
        XCTAssertTrue(KeyBinding(key: "g", control: true).canBeKeyEquivalent)
        XCTAssertTrue(KeyBinding(key: "o", command: true, control: true).canBeKeyEquivalent)
        XCTAssertTrue(KeyBinding(key: ".", command: true).canBeKeyEquivalent)
        XCTAssertFalse(commandO.asDoublePress(true).canBeKeyEquivalent)
        XCTAssertFalse(KeyBinding(key: "w").canBeKeyEquivalent)
        XCTAssertFalse(KeyBinding(key: "w", option: true, shift: true).canBeKeyEquivalent)
        XCTAssertFalse(KeyBinding(key: "leftArrow", command: true).canBeKeyEquivalent)
        XCTAssertFalse(KeyBinding(key: "delete", command: true).canBeKeyEquivalent)
        XCTAssertFalse(KeyBinding(key: "a", command: true).canBeKeyEquivalent)
        XCTAssertFalse(KeyBinding(key: "a", control: true).canBeKeyEquivalent, "Control-A moves to a line's start in a field")
        XCTAssertFalse(KeyBinding(key: "o", control: true).canBeKeyEquivalent, "Control-O opens a line in a field")
    }

    // MARK: - Search Library… (Edit > Find)

    /// Search Library… is a menu command of Edit > Find on Option-Command-F:
    /// a key equivalent in the Library group, titled as the Search Library
    /// window is, posting the name the window listens for, and working in
    /// every window, which is the one scope it can be given, so its menu item
    /// shows its key whichever kind of window is in front, but for a panel or
    /// an alert.
    func testSearchLibraryIsAMenuCommandOnOptionCommandFInEveryWindow() {
        let action = ShortcutAction.searchLibrary
        let optionCommandF = KeyBinding(key: "f", command: true, option: true)

        XCTAssertEqual(action.rawValue, "Search Library…")
        XCTAssertEqual(action.title, LibrarySearchWording.windowTitle + "…", "the menu item and the window are named alike")
        XCTAssertEqual(action.category, "Library")
        XCTAssertTrue(action.isKeyEquivalent)
        XCTAssertEqual(action.notificationName, .searchLibrary)
        XCTAssertEqual(Notification.Name.searchLibrary.rawValue, "searchLibrary")
        XCTAssertEqual(ShortcutAction.defaultBindings[action], [optionCommandF])
        XCTAssertTrue(optionCommandF.canBeKeyEquivalent)
        XCTAssertNil(action.refusal(ofKeys: [optionCommandF]))
        XCTAssertEqual(action.defaultScope, .app)
        XCTAssertEqual(action.availableScopes, [.app], "a Library-group menu command's scope is fixed, and this one's is every window")
        for kind in ShortcutWindowKind.allCases where kind != .panelOrAlert {
            XCTAssertTrue(ShortcutScope.app.admitsMenuCommand(in: kind), "\(kind)")
            XCTAssertTrue(ShortcutScope.app.windowKinds(of: action).contains(kind), "its key is claimed in a \(kind) window")
        }
        XCTAssertTrue(ShortcutScope.app.admitsMenuCommand(in: nil))
        XCTAssertEqual(makeManager("search-library-key").keyEquivalent(for: action), optionCommandF)
    }

    /// Option-Command-F is Search Library…'s alone: no other action has it as
    /// a default, once or twice, and none of macOS's own commands does.
    func testNoOtherDefaultAndNoSystemCommandHasOptionCommandF() {
        let optionCommandF = KeyBinding(key: "f", command: true, option: true)

        for (other, keys) in ShortcutAction.defaultBindings where other != .searchLibrary {
            XCTAssertFalse(keys.contains(optionCommandF), "\(other.rawValue) has Option-Command-F too")
            XCTAssertFalse(keys.contains(optionCommandF.asDoublePress(true)), "\(other.rawValue) has Option-Command-F twice")
        }
        XCTAssertNil(KeyBinding.systemCommands[optionCommandF])
        XCTAssertNil(KeyBinding.systemCommands[optionCommandF.asDoublePress(true)])
        XCTAssertEqual(ShortcutAction.defaultBindings.values.flatMap { $0 }.filter { $0 == optionCommandF }.count, 1)
    }

    /// The running app's Edit menu offers Search Library… in a Find submenu
    /// with Option-Command-F. Skipped when this run's menu bar has no Edit
    /// menu.
    func testTheEditMenuOffersSearchLibraryInFind() throws {
        guard let edit = Self.menu(titled: "Edit") else {
            throw XCTSkip("This run's menu bar has no Edit menu")
        }
        let found = try XCTUnwrap(Self.itemsAndParents(of: edit).first { $0.item.title == ShortcutAction.searchLibrary.title })

        XCTAssertEqual(found.parentTitle, "Find")
        XCTAssertEqual(Self.keyEquivalent(of: found.item).key, "f")
        XCTAssertEqual(Self.keyEquivalent(of: found.item).modifiers, [.option, .command])
        XCTAssertTrue(found.item.isEnabled)
        // One Find submenu: none that SwiftUI adds of its own (as a
        // searchable list might) beside ours, which VoiceOver would read as
        // two menus of one name.
        XCTAssertEqual(
            edit.items.filter { $0.title == "Find" }.count, 1,
            "the Edit menu's items: \(edit.items.map(\.title))"
        )
    }

    // MARK: - Shift-Command-T in Its Two Kinds of Window (FR12's Branch E)

    /// New from Text works in Library windows and Show Sleep Timer in reader
    /// windows, as the user chose, so both have Shift-Command-T (#1451): in
    /// a reader the manager takes it for Show Sleep Timer; in a Library
    /// window it goes on to New from Text's menu item, which shows it; and in
    /// any other window, Settings's say, it is neither's.
    func testShiftCommandTIsEachsInItsOwnKindOfWindow() throws {
        let center = NotificationCenter()
        let manager = makeManager("shift-command-t", center: center)
        let posted = PostedShortcutActions(on: center)

        XCTAssertEqual(ShortcutAction.newFromText.defaultScope, .library)
        XCTAssertEqual(ShortcutAction.showSleepTimer.defaultScope, .reader)
        XCTAssertEqual(manager.bindingsFor(.showSleepTimer), [shiftCommandT])
        XCTAssertEqual(manager.keyEquivalent(for: .newFromText), shiftCommandT)
        XCTAssertNil(manager.keyEquivalent(for: .showSleepTimer), "the manager matches its own actions' keys")

        let press = try ShortcutKeyPresses.keyPress(of: shiftCommandT)
        XCTAssertTrue(manager.handleKeyEvent(press, keyWindow: makeShortcutWindow(.reader), firstResponder: nil))
        XCTAssertEqual(posted.names, [ShortcutAction.showSleepTimer.rawValue])
        XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: makeShortcutWindow(.library), firstResponder: nil))
        XCTAssertFalse(manager.handleKeyEvent(press, keyWindow: makeShortcutWindow(.other), firstResponder: nil))
        XCTAssertEqual(posted.names, [ShortcutAction.showSleepTimer.rawValue], "nothing else posted")
    }

    /// The Shortcuts tab says, for an action following its defaults, which
    /// action has a default key it goes without: no default does with
    /// nothing edited, now New from Text and Show Sleep Timer each have
    /// Shift-Command-T in its own kind of window; Book Settings' row says Where
    /// Am I? has Command-I once given it, as Open Book's names the action
    /// whose double press keeps Command-O from its menu item; an edited
    /// action says nothing of the kind.
    func testTheTabSaysWhoHasADefaultKey() {
        let manager = makeManager("defaults-held")
        let commandI = KeyBinding(key: "i", command: true)
        XCTAssertEqual(ShortcutAction.allCases.flatMap(manager.defaultKeysHeldElsewhere(for:)), [])

        manager.addBinding(commandI, to: .whereAmI)
        manager.updateBindings(for: .goToLibrary, to: [commandO.asDoublePress(true)])

        XCTAssertEqual(
            ShortcutsSettingsWording.rowLabel(
                for: .showBookInfo,
                keys: [],
                isEdited: false,
                defaultsHeldElsewhere: manager.defaultKeysHeldElsewhere(for: .showBookInfo)
            ),
            "Book Settings: No shortcut. Where Am I? has its default, Command + I."
        )
        XCTAssertEqual(manager.defaultKeysHeldElsewhere(for: .showBookInfo), [DefaultKeyHeldElsewhere(key: commandI, holder: .whereAmI)])
        XCTAssertEqual(manager.defaultKeysHeldElsewhere(for: .openBook), [DefaultKeyHeldElsewhere(key: commandO, holder: .goToLibrary)])
        XCTAssertEqual(manager.defaultKeysHeldElsewhere(for: .whereAmI), [], "an edited action's keys are the user's")
        XCTAssertEqual(
            ShortcutsSettingsWording.defaultsHeldElsewhere(manager.defaultKeysHeldElsewhere(for: .showBookInfo)),
            "Where Am I? has its default, Command + I."
        )
    }

    // MARK: - The Manager Never Takes Them

    /// Every key equivalent's key in force goes on to its menu item or
    /// button, pressed in a window where its command works, from a field and
    /// elsewhere, with nothing posted.
    func testTheManagerLeavesEveryKeyEquivalentsKeyToItsItem() throws {
        let center = NotificationCenter()
        let manager = makeManager("leaves-key-equivalents", center: center)
        let posted = PostedShortcutActions(on: center)
        let firstResponders: [NSResponder?] = [nil, NSTextView(), NSTableView()]

        for action in ShortcutAction.keyEquivalentActions {
            let key = try XCTUnwrap(manager.keyEquivalent(for: action), action.rawValue)
            let kind = try XCTUnwrap(ShortcutWindowKind.allCases.first(where: action.defaultScope.reaches))
            let window = makeShortcutWindow(kind)
            for firstResponder in firstResponders {
                XCTAssertFalse(
                    manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: key), keyWindow: window, firstResponder: firstResponder),
                    action.rawValue
                )
            }
        }
        XCTAssertEqual(posted.names, [])
    }

    /// Shift never turns a key equivalent's key into another action's: with
    /// Command-P given to Skip Forward, which takes Shift along, Shift-Command-P
    /// stays Copy Reading Position's in a reader, while Command-P skips.
    func testShiftNeverTurnsAKeyEquivalentsKeyIntoAnotherAction() throws {
        let center = NotificationCenter()
        let manager = makeManager("shift-and-key-equivalents", center: center)
        let posted = PostedShortcutActions(on: center)
        let reader = makeShortcutWindow(.reader)

        manager.updateBindings(for: .skipForward, to: [commandP])

        XCTAssertEqual(manager.bindingsFor(.recordingPauseOrResume), [commandP], "nothing skips in the Record window, so it keeps its Command-P (B229)")
        XCTAssertFalse(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: shiftCommandP), keyWindow: reader, firstResponder: nil))
        XCTAssertEqual(posted.names, [])
        XCTAssertTrue(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: commandP), keyWindow: reader, firstResponder: nil))
        XCTAssertEqual(posted.names, [ShortcutAction.skipForward.rawValue])
    }

    // MARK: - One Owner for a Key Equivalent's Key

    /// A double press of a key equivalent's key takes the key from it, since
    /// the double press's first press would never reach the menu: Command-O
    /// twice for Book Settings leaves Open Book… with no key, still TextMouth's,
    /// says so as the key it lost, and gives it back once Book Settings is reset.
    func testADoublePressOfAKeyEquivalentsKeyTakesItFromTheMenu() {
        let manager = makeManager("double-takes-key-equivalent")
        let before = manager.bindings

        manager.updateBindings(for: .showBookInfo, to: [commandO.asDoublePress(true)])

        XCTAssertEqual(manager.bindingsFor(.openBook), [])
        XCTAssertNil(manager.keyEquivalent(for: .openBook))
        XCTAssertFalse(manager.isEdited(.openBook))
        XCTAssertEqual(manager.actions(thatLostKeysSince: before, besides: .showBookInfo), [.openBook])
        XCTAssertEqual(
            ShortcutsSettingsWording.recorded(commandO.asDoublePress(true), for: .showBookInfo, takenFrom: [.openBook]),
            "Command + O twice, recorded for Book Settings. Taken from Open Book…"
        )

        manager.resetToDefault(.showBookInfo)

        XCTAssertEqual(manager.keyEquivalent(for: .openBook), commandO)
    }

    /// A key equivalent given a key takes the key's double press from an
    /// edited action, which stays edited, and the key itself from any.
    func testAKeyEquivalentTakesItsKeysDoublePressFromAnotherAction() {
        let manager = makeManager("key-equivalent-takes-double")
        manager.updateBindings(for: .goToLibrary, to: [commandJ.asDoublePress(true)])

        manager.updateBindings(for: .openBook, to: [commandJ])

        XCTAssertEqual(manager.bindingsFor(.goToLibrary), [])
        XCTAssertTrue(manager.isEdited(.goToLibrary))
        XCTAssertEqual(manager.keyEquivalent(for: .openBook), commandJ)
    }

    /// Two actions' single and double presses of one key share it, as
    /// before, unless one of them is a key equivalent's; the audio editor's
    /// keys stay apart from the rest, but for a menu command's, whose menu
    /// item acts in an editor window too (REV11).
    func testOnlyAKeyEquivalentClashesWithItsKeysDoublePress() {
        let edits = ShortcutEdits()
        let plainJ = KeyBinding(key: "j")

        XCTAssertFalse(edits.key(plainJ, of: .skipBackward, clashesWith: plainJ.asDoublePress(true), of: .goToLibrary))
        XCTAssertTrue(edits.key(commandJ, of: .openBook, clashesWith: commandJ.asDoublePress(true), of: .goToLibrary))
        XCTAssertTrue(edits.key(commandJ.asDoublePress(true), of: .goToLibrary, clashesWith: commandJ, of: .openBook))
        XCTAssertTrue(edits.key(commandJ, of: .openBook, clashesWith: commandJ, of: .searchInBook))
        XCTAssertFalse(edits.key(commandJ, of: .openBook, clashesWith: commandO, of: .searchInBook))
        XCTAssertFalse(edits.key(commandJ, of: .goToLibrary, clashesWith: commandJ, of: .editorSave), "the audio editor's keys are apart")
        XCTAssertTrue(edits.key(commandJ, of: .openBook, clashesWith: commandJ, of: .editorSave), "Open Book… acts in an editor window too")
        XCTAssertTrue(edits.key(commandJ, of: .editorSave, clashesWith: commandJ.asDoublePress(true), of: .newRecording))
        XCTAssertFalse(
            edits.key(commandJ, of: .importDAISYFolder, clashesWith: commandJ, of: .editorSave),
            "the Library menu's command acts in Library windows alone"
        )
        XCTAssertFalse(
            edits.key(commandJ, of: .newFromText, clashesWith: commandJ, of: .editorSave),
            "New from Text… acts in Library windows alone by default"
        )
    }

    /// A key equivalent's key and its double press, held by two edited
    /// actions after an edit of config.json, are settled as one key two
    /// actions hold: the changed one keeps it, else the one Settings lists
    /// first, and the debug log names both keys.
    func testAKeyEquivalentAndItsKeysDoublePressAreSettled() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let edits = ShortcutEdits([.showBookInfo: [commandO.asDoublePress(true)], .openBook: [commandO]])

        let neither = edits.resolvingSharedKeys(favoring: [])
        XCTAssertEqual(neither.edits.keys(of: .showBookInfo), [commandO.asDoublePress(true)], "Book Settings is listed first")
        XCTAssertEqual(neither.edits.keys(of: .openBook), [])
        XCTAssertEqual(neither.sharedKeys, [
            ShortcutEdits.SharedKey(key: commandO, keeper: .showBookInfo, loser: .openBook, keepersKey: commandO.asDoublePress(true)),
        ])
        let openBookChanged = edits.resolvingSharedKeys(favoring: [.openBook])
        XCTAssertEqual(openBookChanged.edits.keys(of: .openBook), [commandO])
        XCTAssertEqual(openBookChanged.edits.keys(of: .showBookInfo), [])

        let source = "menu-keys-test-\(UUID().uuidString)"
        ShortcutEdits.log(neither.sharedKeys, source: source, field: "keyboardShortcuts")
        XCTAssertEqual(debugLogLines(containing: source).map { $0.components(separatedBy: "STORED_VALUE_REPAIRED ").last ?? $0 }, [
            "\(source) keyboardShortcuts.Open Book…: \"command+o\" clashed with \"Book Info\"'s \"command+o twice\", "
                + "which keeps it; \"Open Book…\" goes without it",
        ])
    }

    // MARK: - A Menu Command's Key in an Audio Editor's Window (REV11)

    /// A File menu command working in every window acts in an audio
    /// editor's window too, so its key is claimed there: Command-S given to
    /// Open Book… is taken from the editor's Save, the Shortcuts tab says so
    /// ("Taken from Audio Editor: Save"), Save's row names the action that
    /// has its default, and a press of Command-S in an editor window goes on
    /// to Open Book…'s menu item, which shows it. Reset to Default gives Save
    /// its key back. Before, no clash was found: the editor took the key in
    /// its window while the menu showed it, enabled.
    func testAMenuCommandsKeyIsTakenFromTheAudioEditorToo() throws {
        let center = NotificationCenter()
        let manager = makeManager("menu-key-in-editor", center: center)
        let posted = PostedShortcutActions(on: center)
        let commandS = KeyBinding(key: "s", command: true)
        let before = manager.bindings

        XCTAssertNil(manager.updateBindings(for: .openBook, to: [commandS]))

        XCTAssertEqual(manager.keyEquivalent(for: .openBook), commandS)
        XCTAssertEqual(manager.bindingsFor(.editorSave), [], "the editor's Save kept Command-S")
        XCTAssertFalse(manager.isEdited(.editorSave), "losing its key made Save the user's")
        XCTAssertEqual(manager.actions(thatLostKeysSince: before, besides: .openBook), [.editorSave])
        XCTAssertEqual(
            ShortcutsSettingsWording.recorded(commandS, for: .openBook, takenFrom: [.editorSave]),
            "Command + S, recorded for Open Book… Taken from Audio Editor: Save."
        )
        XCTAssertEqual(manager.defaultKeysHeldElsewhere(for: .editorSave), [DefaultKeyHeldElsewhere(key: commandS, holder: .openBook)])
        XCTAssertEqual(
            ShortcutKeyOwners.actions(holding: commandS, in: manager.bindings, sharingAWindowWith: .editorSave, scopes: manager.scope(of:)),
            [.openBook],
            "Command-S is not Open Book…'s alone in the audio editor"
        )
        let editor = makeShortcutWindow(.audioEditor)
        XCTAssertFalse(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: commandS), keyWindow: editor, firstResponder: nil))
        XCTAssertEqual(posted.names, [], "the editor took Open Book…'s key in its window")

        manager.resetToDefault(.openBook)

        XCTAssertEqual(manager.bindingsFor(.editorSave), [commandS])
        XCTAssertEqual(manager.keyEquivalent(for: .openBook), commandO)
        XCTAssertTrue(manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: commandS), keyWindow: editor, firstResponder: nil))
        XCTAssertEqual(posted.names, [ShortcutAction.editorSave.rawValue])
    }

    /// An audio editor action given a File menu command's key takes it from
    /// the command, whose menu item would answer it in the editor's window:
    /// Command-O given to the editor's Stop leaves Open Book… with no key,
    /// still TextMouth's, and its row says which action has its default.
    func testAnEditorActionGivenAMenuCommandsKeyTakesIt() {
        let manager = makeManager("editor-takes-menu-key")
        let before = manager.bindings

        XCTAssertNil(manager.updateBindings(for: .editorStop, to: [commandO]))

        XCTAssertNil(manager.keyEquivalent(for: .openBook))
        XCTAssertFalse(manager.isEdited(.openBook))
        XCTAssertEqual(manager.actions(thatLostKeysSince: before, besides: .editorStop), [.openBook])
        XCTAssertEqual(manager.defaultKeysHeldElsewhere(for: .openBook), [DefaultKeyHeldElsewhere(key: commandO, holder: .editorStop)])
        XCTAssertEqual(ShortcutPressDispatcher.Index(manager.bindings).actions(for: commandO, in: .audioEditor)?.single, .editorStop)
    }

    /// Only a menu command whose menu item acts in an editor window claims
    /// its key there: New from Text…, working in Library windows by default,
    /// and the Library menu's Import DAISY Folder… leave an editor action
    /// their keys; New from Text… given every window takes its key from the
    /// editor's Stop, which stays the user's with its other key, as it takes
    /// it from Show Sleep Timer, and VoiceOver names both.
    func testOnlyAMenuCommandActingInAnEditorTakesAnEditorsKey() {
        let manager = makeManager("menu-key-scope-editor")
        let shiftCommandO = KeyBinding(key: "o", command: true, shift: true)

        manager.updateBindings(for: .editorStop, to: [shiftCommandT, shiftCommandO])

        XCTAssertEqual(manager.bindingsFor(.editorStop), [shiftCommandT, shiftCommandO])
        XCTAssertEqual(manager.keyEquivalent(for: .newFromText), shiftCommandT)
        XCTAssertEqual(manager.keyEquivalent(for: .importDAISYFolder), shiftCommandO)

        let before = manager.bindings
        manager.setScope(.app, for: .newFromText)

        XCTAssertEqual(manager.bindingsFor(.editorStop), [shiftCommandO])
        XCTAssertTrue(manager.isEdited(.editorStop))
        XCTAssertEqual(manager.keyEquivalent(for: .newFromText), shiftCommandT)
        XCTAssertEqual(manager.actions(thatLostKeysSince: before, besides: .newFromText), [.showSleepTimer, .editorStop])
        XCTAssertEqual(
            ShortcutsSettingsWording.scopeChanged(.newFromText, to: .app, takenFrom: [.showSleepTimer, .editorStop]),
            "New from Text… works in every window. Taken from Show Sleep Timer and Audio Editor: Stop."
        )
    }

    /// A menu command's key and an audio editor action's, both the user's
    /// after an edit of config.json, are settled as any key two actions hold
    /// where both act: the changed one keeps it, else the one Settings lists
    /// first, Open Book….
    func testAMenuCommandAndAnEditorActionHoldingOneKeyAreSettled() {
        let commandS = KeyBinding(key: "s", command: true)
        let edits = ShortcutEdits([.openBook: [commandS], .editorSave: [commandS]])

        let neither = edits.resolvingSharedKeys(favoring: [])
        XCTAssertEqual(neither.edits.keys(of: .openBook), [commandS])
        XCTAssertEqual(neither.edits.keys(of: .editorSave), [])
        XCTAssertEqual(neither.sharedKeys, [ShortcutEdits.SharedKey(key: commandS, keeper: .openBook, loser: .editorSave)])

        let saveChanged = edits.resolvingSharedKeys(favoring: [.editorSave])
        XCTAssertEqual(saveChanged.edits.keys(of: .editorSave), [commandS])
        XCTAssertEqual(saveChanged.edits.keys(of: .openBook), [])
    }

    // MARK: - The Index

    /// The index notes each key equivalent's key as one, gives it to no
    /// action, and, between a key equivalent and another action holding its
    /// key, once or twice, leaves it to the one Settings lists first.
    func testTheIndexNotesKeyEquivalentsAndTheFirstListedHasAKey() {
        let defaults = ShortcutPressDispatcher.Index(ShortcutAction.defaultBindings)
        // Open Book… works in every window, its menu item in an audio
        // editor's too (REV11), and in no panel or alert (B170).
        for kind in ShortcutWindowKind.allCases {
            XCTAssertEqual(defaults.isKeyEquivalent(commandO, in: kind), kind != .panelOrAlert, "\(kind)")
            XCTAssertNil(defaults.actions(for: commandO, in: kind), "\(kind)")
        }
        // Shift-Command-T is New from Text's key equivalent in a Library
        // window, Show Sleep Timer's in a reader, and neither's elsewhere.
        XCTAssertTrue(defaults.isKeyEquivalent(shiftCommandT, in: .library))
        XCTAssertNil(defaults.actions(for: shiftCommandT, in: .library))
        XCTAssertFalse(defaults.isKeyEquivalent(shiftCommandT, in: .reader))
        XCTAssertEqual(defaults.actions(for: shiftCommandT, in: .reader)?.single, .showSleepTimer)
        XCTAssertFalse(defaults.isKeyEquivalent(shiftCommandT, in: .other))
        XCTAssertNil(defaults.actions(for: shiftCommandT, in: .other))

        let raw = ShortcutPressDispatcher.Index([.showBookInfo: [commandO.asDoublePress(true)], .openBook: [commandO]])
        XCTAssertFalse(raw.isKeyEquivalent(commandO, in: .library))
        XCTAssertEqual(raw.actions(for: commandO, in: .library)?.double, .showBookInfo)
    }

    // MARK: - The Menus and the Record Window Show the Keys in Force

    /// A binding becomes the key equivalent a menu item or a button takes:
    /// its key with its modifiers, a named key by SwiftUI's name, a function
    /// key by its character; a binding that can be no key equivalent becomes
    /// none.
    func testABindingBecomesTheKeyEquivalentAnItemTakes() throws {
        let expected: [(binding: KeyBinding, key: KeyEquivalent, modifiers: EventModifiers)] = [
            (commandO, "o", .command),
            (KeyBinding(key: "n", command: true, option: true), "n", [.command, .option]),
            (shiftCommandT, "t", [.command, .shift]),
            (KeyBinding(key: ".", command: true), ".", .command),
            (KeyBinding(key: "g", control: true), "g", .control),
            (KeyBinding(key: "space", command: true, control: true), .space, [.command, .control]),
            (KeyBinding(key: "return", command: true), .return, .command),
            (KeyBinding(key: "\u{F708}", command: true), KeyEquivalent("\u{F708}"), .command),
        ]
        for (binding, key, modifiers) in expected {
            let shortcut = try XCTUnwrap(binding.keyboardShortcut, binding.configText)
            XCTAssertEqual(shortcut.key, key, binding.configText)
            XCTAssertEqual(shortcut.modifiers, modifiers, binding.configText)
        }
        for binding in [KeyBinding(key: "w"), commandO.asDoublePress(true), KeyBinding(key: "leftArrow", command: true)] {
            XCTAssertNil(binding.keyboardShortcut, binding.configText)
        }
        let manager = makeManager("keyboard-shortcuts")
        XCTAssertEqual(manager.keyboardShortcut(for: .openBook)?.key, "o")
        XCTAssertEqual(manager.keyboardShortcut(for: .newFromText)?.key, "t")
        XCTAssertNil(manager.keyboardShortcut(for: .whereAmI), "no key equivalent's action")
    }

    /// The Record window's buttons read their keys from the record in the
    /// store, and follow a change of it, published once.
    func testTheRecordWindowsKeysFollowTheRecord() {
        let store = makeSandboxedPreferences("menu-keys-record-window")
        let keys = StoredKeyEquivalents(store: store)
        var changes = 0
        let subscription = keys.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }
        XCTAssertEqual(keys.keyEquivalent(for: .recordingRecord), KeyBinding(key: "r", command: true))
        XCTAssertEqual(keys.keyEquivalent(for: .recordingStop), KeyBinding(key: ".", command: true))

        let optionCommandR = KeyBinding(key: "r", command: true, option: true)
        KeyboardShortcutManager.editsPreference.write(ShortcutEdits([.recordingRecord: [optionCommandR]]), to: store)

        XCTAssertEqual(keys.keyEquivalent(for: .recordingRecord), optionCommandR)
        XCTAssertEqual(changes, 1)
        XCTAssertNil(keys.keyEquivalent(for: .togglePlayback), "no key equivalent's action")
    }

    /// The running app's menus show each menu command's key in force:
    /// Command-O for Open Book…, Shift-Command-T for New from Text… (FR12's
    /// branch E), Option-Command-N for New Recording…,
    /// Shift-Command-O and Shift-Command-F in the Library menu, and
    /// Shift-Command-P and Command-F in the Playback menu. Given another key
    /// in the app's own store, a test sandbox's, Open Book… shows it, and
    /// shows Command-O again once the store is as it was. Skipped when this
    /// run's menu bar has no File menu.
    func testTheMenusShowTheKeysInForceAndFollowAChange() throws {
        guard Self.menu(titled: "File") != nil else {
            throw XCTSkip("This run's menu bar has no File menu")
        }
        let shown: [(menu: String, action: ShortcutAction, key: String, modifiers: NSEvent.ModifierFlags)] = [
            ("File", .openBook, "o", .command),
            ("File", .newFromText, "t", [.shift, .command]),
            ("File", .newRecording, "n", [.option, .command]),
            ("Library", .importDAISYFolder, "o", [.shift, .command]),
            ("Library", .addFeed, "f", [.shift, .command]),
            ("Playback", .copyReadingPosition, "p", [.shift, .command]),
            ("Playback", .searchInBook, "f", .command),
        ]
        // Each item acts, with its key, only where its action works, as the
        // window in front of this run tells (FR12's branch E).
        let front = FrontWindowKind.shared.kind
        // A test before this one may have put another window in front, which
        // the menus take a moment to follow back.
        _ = waitUntil(timeout: 5) {
            shown.allSatisfy { menuTitle, action, _, _ in
                Self.menu(titled: menuTitle).flatMap { Self.item(action.title, in: $0) }?.isEnabled
                    == action.defaultScope.admitsMenuCommand(in: front)
            }
        }
        for (menuTitle, action, key, modifiers) in shown {
            let item = try XCTUnwrap(Self.menu(titled: menuTitle).flatMap { Self.item(action.title, in: $0) }, action.rawValue)
            let acts = action.defaultScope.admitsMenuCommand(in: front)
            XCTAssertEqual(item.isEnabled, acts, "\(action.rawValue) with \(String(describing: front)) in front")
            XCTAssertEqual(Self.keyEquivalent(of: item).key, acts ? key : "", action.rawValue)
            XCTAssertEqual(Self.keyEquivalent(of: item).modifiers, acts ? modifiers : [], action.rawValue)
        }

        let store = TextMouthRuntime.current.preferences
        let recordKey = KeyboardShortcutManager.editsPreference.key
        let before = store.data(forKey: recordKey)
        // Puts the app's store back however the test ends.
        addTeardownBlock { @MainActor in
            if let before {
                store.set(before, forKey: recordKey)
            } else {
                store.removeObject(forKey: recordKey)
            }
        }
        var edits = KeyboardShortcutManager.editsPreference.read(from: store)
        edits.setKeys([KeyBinding(key: "o", command: true, control: true)], for: .openBook)
        KeyboardShortcutManager.editsPreference.write(edits, to: store)

        // Read afresh each time, as SwiftUI may build the menu again.
        func openBookKey() -> (key: String, modifiers: NSEvent.ModifierFlags)? {
            Self.menu(titled: "File").flatMap { Self.item(ShortcutAction.openBook.title, in: $0) }.map(Self.keyEquivalent(of:))
        }
        XCTAssertTrue(
            waitUntil(timeout: 5) { openBookKey()?.key == "o" && openBookKey()?.modifiers == [.control, .command] },
            "Open Book… shows \(String(describing: openBookKey()))"
        )

        if let before {
            store.set(before, forKey: recordKey)
        } else {
            store.removeObject(forKey: recordKey)
        }
        XCTAssertTrue(
            waitUntil(timeout: 5) { openBookKey()?.key == "o" && openBookKey()?.modifiers == .command },
            "Open Book… shows \(String(describing: openBookKey()))"
        )
    }

    // MARK: - The Window Menus Name the Shortcuts' Keys (FR22)

    /// The Playback, Navigate, Bookmarks, and Book menus name their commands'
    /// keys while a reader is in front, and the Library menu its own while a
    /// Library window is: each key the shortcut manager takes, once, the way
    /// `ShortcutKeys` says, which `ShortcutKeysTests` checks. A dimmed item
    /// names none, as Go to Page… is with no reader's pages to go to. With any
    /// other window in front, or none, they name none, since the items of a
    /// hidden menu still answer their key equivalents, and with a sheet over a
    /// reader only the keys that act there (B229). The running app's menu
    /// bar is only read. Skipped when this run's has no Library menu.
    func testTheWindowMenusNameTheirKeysWhileTheirWindowIsInFront() throws {
        guard Self.menu(titled: "Library") != nil else {
            throw XCTSkip("This run's menu bar has no Library menu")
        }
        let manager = KeyboardShortcutManager(installsEventMonitor: false, notificationCenter: NotificationCenter())
        let remove = LibraryRemoveCommandWording.menuBarTitle(preferences: RemovalPreferencesModel.shared.preferences)
        let examples: [(front: ShortcutWindowKind, menu: String, title: String, keys: String)] = [
            (.reader, "Playback", ShortcutAction.togglePlayback.title, "(Space or K)"),
            (.reader, "Playback", ShortcutAction.skipForward.title, "(Command + Right Arrow or L)"),
            (.reader, "Playback", ShortcutAction.increaseSpeed.title, "(Command + Plus)"),
            (.reader, "Playback", ShortcutAction.decreaseSpeed.title, "[⌘-]"),
            (.reader, "Playback", ShortcutAction.whereAmIFull.title, "(W twice)"),
            (.reader, "Navigate", ShortcutAction.goBack.title, "[⌘[]"),
            (.reader, "Navigate", ShortcutAction.nextHeading.title, "(Option + Command + Down Arrow)"),
            (.reader, "Navigate", ShortcutAction.nextInFolder.title, ""),
            (.reader, "Navigate", ShortcutAction.goToPage.title, ""),
            (.reader, "Bookmarks", ShortcutAction.previousBookmark.title, "[⌥⌘B]"),
            (.reader, "Book", ShortcutAction.reloadFromWeb.title, ""),
            (.library, "Library", ShortcutAction.speakInfo.title, "[⇧⌘I]"),
            (.library, "Library", ShortcutAction.moveBookUp.title, "(Shift + Command + Up Arrow)"),
            (.library, "Library", MenuWording.moveToFolder, "[⇧⌘M]"),
            (.library, "Library", remove, "(Command + Delete)"),
            // File > New Recording… answers the key itself.
            (.library, "Library", ShortcutAction.newRecording.title, "(Option + Command + N)"),
        ]
        for front in [.reader, .library, .audioEditor, .other, nil] as [ShortcutWindowKind?] {
            putInFront(front)
            let name = String(describing: front)
            XCTAssertTrue(
                waitUntil(timeout: 5) { Self.wronglyKeyedItems(under: manager, front: front).isEmpty },
                "with \(name) in front: \(Self.wronglyKeyedItems(under: manager, front: front))"
            )
            for example in examples {
                XCTAssertEqual(
                    Self.shownKeys(of: example.title, in: example.menu),
                    example.front == front ? example.keys : "",
                    "\(example.menu) > \(example.title) with \(name) in front"
                )
            }
        }
        putInFront(.readerSheet)
        XCTAssertTrue(
            waitUntil(timeout: 5) { Self.wronglyKeyedItems(under: manager, front: .readerSheet).isEmpty },
            "with a reader's sheet in front: \(Self.wronglyKeyedItems(under: manager, front: .readerSheet))"
        )
        let inASheet: [(menu: String, action: ShortcutAction, keys: String)] = [
            ("Playback", .togglePlayback, ""), ("Playback", .skipForward, ""), ("Navigate", .goBack, ""), ("Bookmarks", .previousBookmark, ""),
            ("Playback", .decreaseSpeed, "[⌘-]"), ("Playback", .whereAmIFull, "(W twice)"),
        ]
        for item in inASheet {
            XCTAssertEqual(Self.shownKeys(of: item.action.title, in: item.menu), item.keys, "\(item.action.title) with a reader's sheet in front")
        }
        let goToPage = try XCTUnwrap(Self.menu(titled: "Navigate").flatMap { Self.item(ShortcutAction.goToPage.title, in: $0) })
        XCTAssertFalse(goToPage.isEnabled, "Go to Page… is not dimmed, so it showed nothing about a dimmed item")
        XCTAssertFalse(manager.bindingsFor(.goToPage).isEmpty, "Go to Page… has no key to leave out")
    }

    /// What VoiceOver is given for a window menu's item that says its keys in
    /// words: its name, then the words, once. A key equivalent is no part of
    /// it, since AppKit gives VoiceOver that apart. Skipped when this run's
    /// menu bar has no Library menu.
    func testAWindowMenusItemGivesVoiceOverItsNameThenItsKeys() throws {
        guard Self.menu(titled: "Library") != nil else {
            throw XCTSkip("This run's menu bar has no Library menu")
        }
        putInFront(.library)
        let expected: [(action: ShortcutAction, label: String)] = [
            (.moveBookUp, "Move Book Up, Shift + Command + Up Arrow"),
            (.speakFullInfo, "Speak Full Info, Shift + Command + I twice"),
            (.speakInfo, "Speak Info"),
        ]
        for (action, label) in expected {
            /// What the item gives VoiceOver now.
            func given() -> String? {
                Self.menu(titled: "Library").flatMap { Self.item(action.title, in: $0) }?.accessibilityLabel()
            }
            XCTAssertTrue(waitUntil(timeout: 5) { given() == label }, "\(String(describing: given())) in place of \(label)")
        }
    }

    /// While an alert has the keyboard, nothing in the running app's menus
    /// acts on the window behind it (B170), a reader or a Library window:
    /// TextMouth's own items can't be chosen, those working in every window
    /// among them, and show no key. Once the alert has gone, the same items
    /// act as before. Skipped when this run's menu bar has no Library menu.
    func testNoMenuCommandActsBehindAnAlert() throws {
        guard Self.menu(titled: "Library") != nil else {
            throw XCTSkip("This run's menu bar has no Library menu")
        }
        let everywhere: [ShortcutAction] = [.openBook, .newRecording, .searchLibrary]
        let places: [(kind: ShortcutWindowKind, commands: [ShortcutAction])] = [
            (.reader, everywhere + [.searchInBook, .copyReadingPosition]),
            (.library, everywhere + [.newFromText, .addFeed, .importDAISYFolder, .newFolder]),
        ]
        for (kind, commands) in places {
            let titles = commands.map(\.title) + [BookExportWording.commandTitle]
            let window = makeShortcutWindow(kind)
            putInFront(window)
            // The menus take a moment to follow the window in front: they
            // have once two looks at them agree.
            var acting: [String] = []
            XCTAssertTrue(
                waitUntil(timeout: 5) {
                    let before = acting
                    acting = Self.actingItems()
                    return acting == before && titles.allSatisfy { title in acting.contains { $0.hasPrefix(title) } }
                },
                "with a \(kind) window in front, only these act: \(acting)"
            )

            putInFront(makeShortcutAlert(over: window))
            XCTAssertTrue(
                waitUntil(timeout: 5) { Self.actingItems().isEmpty },
                "behind an alert over a \(kind) window: \(Self.actingItems())"
            )

            putInFront(window)
            XCTAssertTrue(waitUntil(timeout: 5) { Self.actingItems() == acting }, "\(Self.actingItems()), before: \(acting)")
        }
    }

    /// A window menu's item follows a shortcut changed in the app's own store,
    /// a test sandbox's, as the Shortcuts tab changes it: another key, a key
    /// pressed twice, a second key, and none. Skipped when this run's menu bar
    /// has no Library menu.
    func testAWindowMenusItemFollowsAChange() throws {
        guard Self.menu(titled: "Library") != nil else {
            throw XCTSkip("This run's menu bar has no Library menu")
        }
        preservePreferences([KeyboardShortcutManager.editsPreference.key], in: TextMouthRuntime.current.preferences)
        putInFront(.library)
        /// What Library > Edit Mode shows after its name now.
        func shownKeys() -> String? {
            Self.shownKeys(of: ShortcutAction.toggleEditMode.title, in: "Library")
        }
        let commandE = KeyBinding(key: "e", command: true)
        let controlCommandR = KeyBinding(key: "r", command: true, control: true)
        let changes: [(keys: [KeyBinding], shown: String)] = [
            ([controlCommandR], "[⌃⌘R]"),
            ([commandE.asDoublePress(true)], "(Command + E twice)"),
            ([commandE, controlCommandR], "(Command + E or Control + Command + R)"),
            ([], ""),
            ([commandE], "[⌘E]"),
        ]
        for (keys, shown) in changes {
            giveInTheAppsStore(keys, to: .toggleEditMode)
            XCTAssertTrue(
                waitUntil(timeout: 5) { shownKeys() == shown },
                "Library > Edit Mode shows \(String(describing: shownKeys())) in place of \(shown)"
            )
        }
    }

    /// A key press no shortcut takes goes on to the menus, so every menu of
    /// the bar is brought up to date first, once: it keeps its items as they
    /// were when it last opened, and a key taken from a command since would
    /// still run it. A press a shortcut takes goes no further, and typing is
    /// no menu's, so neither asks the menus anything.
    func testAPressLeftToTheMenusBringsThemUpToDate() throws {
        let manager = makeManager("press-left-to-the-menus")
        let counters = [MenuUpdateCounter(), MenuUpdateCounter()]
        let menuBar = NSMenu(title: "Menu bar")
        for counter in counters {
            let menu = NSMenu(title: "Menu")
            menu.delegate = counter
            menuBar.addItem(withTitle: "Menu", action: nil, keyEquivalent: "").submenu = menu
        }
        let newFolder = try XCTUnwrap(manager.bindingsFor(.newFolder).first, "New Folder works in every window")
        let presses: [(name: String, key: KeyBinding, isTaken: Bool, asks: Int)] = [
            ("Open Book…'s, a menu command's", commandO, false, 1),
            ("no command's", KeyBinding(key: "r", command: true, control: true), false, 1),
            ("New Folder's, a shortcut's", newFolder, true, 0),
            ("typing", KeyBinding(key: "z", shift: true), false, 0),
        ]
        for press in presses {
            let before = counters.map(\.asked)
            let isTaken = manager.handleKeyEvent(try ShortcutKeyPresses.keyPress(of: press.key), before: menuBar)
            XCTAssertEqual(isTaken, press.isTaken, press.name)
            XCTAssertEqual(counters.map(\.asked), before.map { $0 + press.asks }, press.name)
        }
    }

    /// The running app's Library menu gives up an item's key by the next key
    /// press, though it has not opened since the item lost it: to a panel
    /// that took the keyboard, or because the user removed the key. Read with
    /// nothing asked of the menu. Skipped when this run's menu bar has no
    /// Library menu.
    func testTheNextPressFindsAnItemWithoutTheKeyItLost() throws {
        guard Self.menu(titled: "Library") != nil else {
            throw XCTSkip("This run's menu bar has no Library menu")
        }
        preservePreferences([KeyboardShortcutManager.editsPreference.key], in: TextMouthRuntime.current.preferences)
        let manager = KeyboardShortcutManager(installsEventMonitor: false, notificationCenter: NotificationCenter())
        // No command's key, so the press goes on to the menus whichever window
        // of this run has the keyboard.
        let press = try ShortcutKeyPresses.keyPress(of: KeyBinding(key: "r", command: true, control: true))
        let losses: [(name: String, lose: () -> Void)] = [
            ("a panel took the keyboard", { self.putInFront(.other) }),
            ("the user removed it", { self.giveInTheAppsStore([], to: .toggleEditMode) }),
        ]
        for loss in losses {
            putInFront(.library)
            for (keyWanted, change) in [("e", {}), ("", loss.lose)] {
                change()
                XCTAssertTrue(
                    waitUntil(timeout: 5) {
                        !manager.handleKeyEvent(press, before: NSApp.mainMenu) && Self.keyOfEditMode == keyWanted
                    },
                    "\(loss.name): Edit Mode holds \(String(describing: Self.keyOfEditMode)) in place of \"\(keyWanted)\""
                )
            }
        }
    }

    /// The running app's Library menu gives its keys up to an alert, and has
    /// them back once the alert has gone, by itself: before any key press and
    /// with nothing asked of it (B170). The keys of an Open or Save panel,
    /// which runs in a process of its own, may come to the menus without
    /// passing the event monitor, which asks them. It does so whether the
    /// alert comes and goes in a block of the main queue or not, which SwiftUI
    /// takes at different moments, and in the run loop's mode of an alert run
    /// on its own as in the ordinary one. Skipped when this run's menu bar has
    /// no Library menu.
    func testAnAlertTakesTheMenusKeysBeforeAnyPress() throws {
        guard Self.menu(titled: "Library") != nil else {
            throw XCTSkip("This run's menu bar has no Library menu")
        }
        let library = makeShortcutWindow(.library)
        let alert = makeShortcutAlert(over: library)
        putInFront(library)
        XCTAssertTrue(waitUntil(timeout: 5) {
            MenuVisibilityManager.bringItemsUpToDate(in: NSApp.mainMenu)
            return Self.keyOfEditMode == "e"
        })
        let changes: [(window: NSWindow, kind: ShortcutWindowKind, key: String)] = [
            (alert, .panelOrAlert, ""), (library, .library, "e"),
        ]
        for mode in [RunLoop.Mode.default, .modalPanel] {
            for fromABlock in [false, true] {
                for (window, kind, key) in changes {
                    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
                    if fromABlock {
                        DispatchQueue.main.async { self.putInFront(window) }
                    } else {
                        putInFront(window)
                    }

                    // Until the block has run too, whatever the item holds:
                    // one left behind would run in the next test and end the
                    // whole run, asking this one for a teardown.
                    let deadline = Date().addingTimeInterval(5)
                    while FrontWindowKind.shared.kind != kind || Self.keyOfEditMode != key, Date() < deadline {
                        _ = RunLoop.main.run(mode: mode, before: Date().addingTimeInterval(0.02))
                    }
                    XCTAssertEqual(
                        Self.keyOfEditMode, key,
                        "the alert \(window === alert ? "came" : "went") \(fromABlock ? "in a block" : "at once"), \(mode.rawValue)"
                    )
                }
            }
        }
    }

    // MARK: - A Menu Command Acts Where Its Action Works (FR12's Branch E)

    /// A menu command working in every window acts in any, an audio
    /// editor's included, as menus always have; one working in a kind of
    /// window acts only in that kind; any acts with no window open; and none
    /// acts behind a panel or an alert (B170).
    func testAMenuCommandActsWhereItsActionWorks() {
        for kind in ShortcutWindowKind.allCases {
            XCTAssertEqual(ShortcutScope.app.admitsMenuCommand(in: kind), kind != .panelOrAlert, "\(kind)")
        }
        XCTAssertTrue(ShortcutScope.library.admitsMenuCommand(in: .library))
        XCTAssertFalse(ShortcutScope.library.admitsMenuCommand(in: .reader))
        XCTAssertFalse(ShortcutScope.library.admitsMenuCommand(in: .other))
        XCTAssertFalse(ShortcutScope.library.admitsMenuCommand(in: .audioEditor))
        XCTAssertTrue(ShortcutScope.reader.admitsMenuCommand(in: .reader))
        XCTAssertFalse(ShortcutScope.reader.admitsMenuCommand(in: .recording))
        for scope in ShortcutScope.allCases {
            XCTAssertTrue(scope.admitsMenuCommand(in: nil), "\(scope) with no window")
            XCTAssertFalse(scope.admitsMenuCommand(in: .panelOrAlert), "\(scope) behind an alert")
        }
    }

    /// The menus take the kind of the window in front as the shortcut
    /// manager tells kinds apart: a reader's, a Library window, an audio
    /// editor's, the Record window, an alert, any other window, or none. A
    /// sheet counts as the window under it (`AudioEditorShortcutTests`), but
    /// an alert there is an alert.
    func testTheMenusTellTheWindowInFrontApart() {
        XCTAssertNil(FrontWindowKind.kind(of: nil))
        for kind in ShortcutWindowKind.allCases {
            let window = makeShortcutWindow(kind)
            XCTAssertEqual(FrontWindowKind.kind(of: window), kind, "\(kind)")
            XCTAssertEqual(FrontWindowKind.kind(of: makeShortcutAlert(over: window)), .panelOrAlert, "an alert over \(kind)")
        }
    }

    /// An alert on the screen is an alert to the shortcuts and the menus,
    /// whether SwiftUI shows it or AppKit (B170), as the ones of the other
    /// tests are, which are never shown; a sheet is the window under it.
    func testAnAlertOnTheScreenIsToldFromASheet() throws {
        try TestMachine.skipUnlessGitHubRunner("It shows alerts and a sheet")
        let alert = NSAlert()
        try checkKindsOnTheScreen { window, model in
            [
                .init(name: "SwiftUI's alert", kind: .panelOrAlert, show: { model.shown = .alert }, putAway: { _ in model.shown = nil }),
                .init(name: "SwiftUI's sheet", kind: .library, show: { model.shown = .sheet }, putAway: { _ in model.shown = nil }),
                .init(
                    name: "AppKit's alert", kind: .panelOrAlert,
                    show: { alert.beginSheetModal(for: window) }, putAway: { window.endSheet($0) }
                ),
            ]
        }
    }

    /// An Open or Save panel on the screen is one to the shortcuts and the
    /// menus, whether SwiftUI shows it, as for Open Book…, or AppKit (B170).
    func testAnOpenOrSavePanelOnTheScreenIsOneToTheMenus() throws {
        try TestMachine.skipUnlessGitHubRunner("It shows Open and Save panels")
        /// Cancels the panel, as its Cancel button does.
        func cancel(_ panel: NSWindow) {
            (panel as? NSSavePanel)?.cancel(nil)
        }
        try checkKindsOnTheScreen { window, model in
            [
                .init(name: "SwiftUI's file importer", kind: .panelOrAlert, show: { model.shown = .fileImporter }, putAway: cancel),
                .init(
                    name: "AppKit's Open panel", kind: .panelOrAlert,
                    show: { NSOpenPanel().beginSheetModal(for: window) { _ in } }, putAway: cancel
                ),
                .init(
                    name: "AppKit's Save panel", kind: .panelOrAlert,
                    show: { NSSavePanel().beginSheetModal(for: window) { _ in } }, putAway: cancel
                ),
            ]
        }
    }

    /// Shows each of `things`, made for a window on the screen and the model
    /// of what SwiftUI shows over it, and checks its kind, then what goes by
    /// the keyboard: the menus take its kind, and behind an alert the key of
    /// a button in the window does nothing. The test ends skipped, naming
    /// what never had the keyboard, where a run's windows don't get it.
    private func checkKindsOnTheScreen(_ things: (NSWindow, ShownOverAWindow) -> [ThingOnTheScreen]) throws {
        let model = ShownOverAWindow()
        let window = SilentTestWindow(contentViewController: NSHostingController(rootView: WindowWithThingsOverIt(model: model)))
        // The test owns this window; AppKit must not release it again on close.
        window.isReleasedWhenClosed = false
        window.title = "Hosted alerts and panels"
        defer { window.close() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        var withoutKeyboard: [String] = []
        let press = try ShortcutKeyPresses.keyPress(of: WindowWithThingsOverIt.buttonsKey)
        if waitUntil(timeout: 5, { window.isKeyWindow }) {
            XCTAssertTrue(waitUntil(timeout: 5) {
                NSApp.sendEvent(press)
                return model.buttonPresses > 0
            }, "the window's button never answered its key")
        } else {
            withoutKeyboard.append("the window")
        }

        /// What is shown over the window now: its sheet, or an Open or Save
        /// panel standing beside it.
        func shown() -> NSWindow? {
            window.attachedSheet ?? NSApp.windows.first { $0.isVisible && $0 is NSSavePanel }
        }
        for thing in things(window, model) {
            thing.show()
            guard waitUntil(timeout: 20, { shown() != nil }), let front = shown() else {
                XCTFail("\(thing.name) never came up")
                return
            }
            XCTAssertEqual(KeyboardShortcutManager.windowKind(ofKeyWindow: front), thing.kind, thing.name)
            if waitUntil(timeout: 5, { front.isKeyWindow }) {
                XCTAssertEqual(FrontWindowKind.shared.kind, thing.kind, "\(thing.name), to the menus")
                if front.delegate is NSAlert {
                    let pressesBefore = model.buttonPresses
                    NSApp.sendEvent(press)
                    XCTAssertFalse(
                        waitUntil(timeout: 1) { model.buttonPresses > pressesBefore },
                        "behind \(thing.name) the window's button answered its key"
                    )
                }
            } else {
                withoutKeyboard.append(thing.name)
            }
            thing.putAway(front)
            guard waitUntil(timeout: 20, { shown() == nil }) else {
                XCTFail("\(thing.name) stayed")
                return
            }
        }
        if !withoutKeyboard.isEmpty {
            throw XCTSkip("This run gave no keyboard to \(withoutKeyboard.joined(separator: ", "))")
        }
    }

    // MARK: - Keys a Menu Command Cannot Take

    /// A menu command's key is one press of a key with Command or Control
    /// that no text field edits with, and the command has one: anything else
    /// is refused, with the reason VoiceOver hears and the log says; any
    /// other action takes any key.
    func testAMenuCommandRefusesWhatCannotBeItsKey() {
        let plainW = KeyBinding(key: "w")
        let commandLeft = KeyBinding(key: "leftArrow", command: true)
        let controlG = KeyBinding(key: "g", control: true)

        XCTAssertEqual(ShortcutAction.openBook.refusal(of: plainW), .notOnePressWithCommandOrControl(plainW))
        XCTAssertEqual(ShortcutAction.openBook.refusal(of: commandO.asDoublePress(true)), .notOnePressWithCommandOrControl(commandO.asDoublePress(true)))
        XCTAssertEqual(ShortcutAction.recordingStop.refusal(of: commandLeft), .editsText(commandLeft))
        XCTAssertNil(ShortcutAction.openBook.refusal(of: controlG))
        XCTAssertNil(ShortcutAction.whereAmI.refusal(of: plainW))
        XCTAssertEqual(ShortcutAction.openBook.refusal(ofKeys: [commandO, controlG]), .secondKeyEquivalent(controlG))
        XCTAssertNil(ShortcutAction.togglePlayback.refusal(ofKeys: [KeyBinding(key: "space"), KeyBinding(key: "k"), plainW]))
        // One rule, holding keys as the Shortcuts tab holds those in force:
        // a key held already is never refused, and the key past the number
        // held is the one named, whichever place it is given in.
        XCTAssertNil(ShortcutAction.openBook.refusal(ofKeys: [plainW], holding: [plainW]))
        XCTAssertEqual(ShortcutAction.openBook.refusal(ofKeys: [plainW, controlG], holding: [plainW]), .secondKeyEquivalent(controlG))
        XCTAssertEqual(ShortcutAction.openBook.refusal(ofKeys: [controlG, commandO], holding: [commandO]), .secondKeyEquivalent(controlG))
        XCTAssertNil(ShortcutAction.openBook.refusal(ofKeys: [commandO, controlG], holding: [commandO, controlG]))
        XCTAssertEqual(
            ShortcutAction.openBook.refusal(ofKeys: [commandO, plainW], holding: [commandO]),
            .notOnePressWithCommandOrControl(plainW),
            "a key it cannot take is named before a second key"
        )

        XCTAssertEqual(
            ShortcutsSettingsWording.refused(.notOnePressWithCommandOrControl(plainW), for: .openBook),
            "W not recorded for Open Book…: a menu command's shortcut is one press of a key with Command or Control."
        )
        XCTAssertEqual(
            ShortcutsSettingsWording.refused(.editsText(commandLeft), for: .recordingStop),
            "Command + Left Arrow not recorded for New Recording: Stop: text fields use it for editing."
        )
        XCTAssertEqual(
            ShortcutsSettingsWording.refused(.secondKeyEquivalent(controlG), for: .openBook),
            "Control + G not recorded for Open Book…: a menu command has one shortcut."
        )
        XCTAssertEqual(ShortcutsSettingsWording.mostKeys(for: .openBook), 1)
        XCTAssertEqual(ShortcutsSettingsWording.mostKeys(for: .whereAmI), 3)
        XCTAssertEqual(ShortcutsSettingsWording.recordingKeyEquivalentLabel, "Recording shortcut. Press a key with Command or Control.")
    }

    /// The manager refuses what an action cannot take, changing nothing and
    /// saying why, but never a key the action has already, so an action a
    /// store edited by hand gave a key it cannot take can still be changed.
    func testTheManagerRefusesAndChangesNothing() {
        let plainW = KeyBinding(key: "w")
        let controlG = KeyBinding(key: "g", control: true)
        let manager = makeManager("refuses")

        XCTAssertEqual(manager.updateBindings(for: .openBook, to: [plainW]), .notOnePressWithCommandOrControl(plainW))
        XCTAssertEqual(manager.addBinding(controlG, to: .openBook), .secondKeyEquivalent(controlG))
        XCTAssertEqual(manager.bindingsFor(.openBook), [commandO])
        XCTAssertFalse(manager.isEdited(.openBook))
        XCTAssertNil(manager.updateBindings(for: .openBook, to: [controlG]))
        XCTAssertEqual(manager.keyEquivalent(for: .openBook), controlG)

        let store = makeSandboxedPreferences("menu-keys-edited-by-hand")
        KeyboardShortcutManager.editsPreference.write(ShortcutEdits([.openBook: [plainW]]), to: store)
        let handEdited = KeyboardShortcutManager(userDefaults: store, installsEventMonitor: false, notificationCenter: NotificationCenter())
        XCTAssertNil(handEdited.keyEquivalent(for: .openBook), "the menu shows no key it cannot take")
        XCTAssertEqual(handEdited.addBinding(controlG, to: .openBook), .secondKeyEquivalent(controlG))
        XCTAssertNil(handEdited.updateBindings(for: .openBook, to: [controlG]))
        XCTAssertEqual(handEdited.keyEquivalent(for: .openBook), controlG)
    }

    /// A recording that takes no double press, a menu command's, records the
    /// first key pressed as it goes down, with no wait and no timer.
    func testARecordingThatTakesNoDoublePressRecordsAtOnce() {
        var outcomes: [ShortcutRecording.Outcome] = []
        var timers = 0
        let recording = ShortcutRecording(
            doublePressTime: 0.5,
            takesDoublePresses: false,
            clock: { 10 },
            startTimer: { delay, fire in
                timers += 1
                return HandFiredTimer(delay: delay, fire: fire)
            },
            finish: { outcomes.append($0) }
        )

        XCTAssertTrue(recording.take(commandO, at: 10, isRepeat: false, isEscape: false))

        XCTAssertEqual(outcomes, [.recorded(commandO)])
        XCTAssertEqual(timers, 0)
        XCTAssertFalse(recording.take(commandO, at: 10.1, isRepeat: false, isEscape: false), "the recording has ended")
    }

    /// config.json's entries giving a menu command keys it cannot take are
    /// left out and logged, each command keeping its key, and the file is to
    /// be saved again to show the keys in force; an entry it can take is
    /// read; an entry the record already holds is never refused again.
    func testConfigJSONLeavesOutKeysAMenuCommandCannotTake() throws {
        try TextMouthPaths.ensureDirectoryStructure()
        let store = makeSandboxedPreferences("menu-keys-config")
        let controlG = KeyBinding(key: "g", control: true)

        let repaired = KeyboardShortcutManager.adopt([
            .openBook: ["w"],
            .searchInBook: ["command+f twice"],
            .copyReadingPosition: ["command+leftArrow"],
            .newRecording: ["option+command+n", "control+g"],
            .addFeed: ["control+g"],
        ], in: store)

        XCTAssertTrue(repaired)
        XCTAssertEqual(KeyboardShortcutManager.editsPreference.read(from: store), ShortcutEdits([.addFeed: [controlG]]))
        let logged = [
            #"keyboardShortcuts.Open Book…: "w" cannot be its shortcut: a menu command's shortcut is one press of a key with Command or Control; keeping its shortcuts"#,
            #"keyboardShortcuts.Search in Book: "command+f twice" cannot be its shortcut"#,
            #"keyboardShortcuts.Copy Reading Position: "command+leftArrow" cannot be its shortcut: a text field edits with it"#,
            #"keyboardShortcuts.New Recording…: "control+g" cannot be its shortcut: a menu command has one shortcut"#,
        ]
        for line in logged {
            XCTAssertFalse(debugLogLines(containing: line).isEmpty, line)
        }

        KeyboardShortcutManager.editsPreference.write(ShortcutEdits([.openBook: [KeyBinding(key: "w")]]), to: store)
        XCTAssertFalse(KeyboardShortcutManager.adopt([.openBook: ["w"]], in: store), "the record holds it already")
    }

    // MARK: - Keys macOS's Own Commands Keep (Finding 10)

    /// No action takes a system command's key, pressed once or twice: Quit,
    /// Close, Settings, Hide, Minimize, and the Edit menu's keys stay
    /// macOS's, said with the command's name; but an action's own default,
    /// which stands for that command, as Select All's Command-A and the
    /// audio editor's Undo do, may be given back.
    func testNoActionTakesASystemCommandsKey() {
        let commandQ = KeyBinding(key: "q", command: true)
        let commandA = KeyBinding(key: "a", command: true)
        let commandZ = KeyBinding(key: "z", command: true)

        XCTAssertEqual(ShortcutAction.togglePlayback.refusal(of: commandQ), .systemCommand(commandQ, command: "Quit TextMouth"))
        XCTAssertEqual(
            ShortcutAction.togglePlayback.refusal(of: commandQ.asDoublePress(true)),
            .systemCommand(commandQ.asDoublePress(true), command: "Quit TextMouth")
        )
        XCTAssertEqual(ShortcutAction.openBook.refusal(of: KeyBinding(key: "w", command: true)), .systemCommand(KeyBinding(key: "w", command: true), command: "Close"))
        XCTAssertEqual(ShortcutAction.showBookInfo.refusal(of: commandA), .systemCommand(commandA, command: "Select All"))
        XCTAssertNil(ShortcutAction.selectAll.refusal(of: commandA), "Select All's own default")
        XCTAssertNil(ShortcutAction.editorUndo.refusal(of: commandZ), "the editor's own Undo")
        XCTAssertEqual(ShortcutAction.editorCopy.refusal(of: commandZ), .systemCommand(commandZ, command: "Undo"))
        XCTAssertNil(ShortcutAction.togglePlayback.refusal(of: KeyBinding(key: "q", command: true, shift: true)), "Shift-Command-Q is no command of TextMouth's menus")
        XCTAssertEqual(
            ShortcutsSettingsWording.refused(.systemCommand(commandQ, command: "Quit TextMouth"), for: .togglePlayback),
            "Command + Q not recorded for Play / Pause: Quit TextMouth uses it in the menus."
        )
        // No default key is checked here: refusal(of:) never refuses an
        // action's own default, so KeyboardReachabilityTests checks them
        // without it (testNoDefaultTakesASystemCommandsKey and
        // testAKeyEquivalentActionHasOneDefaultItsMenuCanTake).
        // Through the manager and config.json alike, the key stays macOS's.
        let manager = makeManager("system-commands")
        XCTAssertEqual(manager.addBinding(commandQ, to: .togglePlayback), .systemCommand(commandQ, command: "Quit TextMouth"))
        XCTAssertEqual(manager.bindingsFor(.togglePlayback), [KeyBinding(key: "space"), KeyBinding(key: "k")])
        let store = makeSandboxedPreferences("menu-keys-system-config")
        XCTAssertTrue(KeyboardShortcutManager.adopt([.whereAmI: ["command+h"]], in: store))
        XCTAssertEqual(KeyboardShortcutManager.editsPreference.read(from: store), ShortcutEdits())
    }

    // MARK: - Names in config.json

    /// A name ending in an ellipsis is read with three periods or none in
    /// its place, in any letter case; no two actions' names read alike.
    func testNamesReadWithOrWithoutTheirEllipsis() {
        XCTAssertEqual(ShortcutAction.named("Open Book…"), .openBook)
        XCTAssertEqual(ShortcutAction.named("open book..."), .openBook)
        XCTAssertEqual(ShortcutAction.named("OPEN BOOK"), .openBook)
        XCTAssertEqual(ShortcutAction.named("Import DAISY Folder"), .importDAISYFolder)
        XCTAssertEqual(ShortcutAction.named("new recording: stop"), .recordingStop)
        XCTAssertEqual(ShortcutAction.named("Audio Editor: Go to Time"), .editorGoToTime)
        XCTAssertEqual(ShortcutAction.named("where am i?"), .whereAmI)
        XCTAssertNil(ShortcutAction.named("Stop"), "Stop alone names neither the editor's nor the Record window's")
        XCTAssertNil(ShortcutAction.named("Open Book…?"))
        // The Record window's buttons' former names, under "Recording
        // Window", still name them (REV11), exactly and in any letter case.
        XCTAssertEqual(ShortcutAction.named("Recording Window: Record"), .recordingRecord)
        XCTAssertEqual(ShortcutAction.named("recording window: pause or resume"), .recordingPauseOrResume)
        XCTAssertEqual(ShortcutAction.exactlyNamed("Recording Window: Stop"), .recordingStop)
        XCTAssertNil(ShortcutAction.exactlyNamed("recording window: stop"), "the record names actions letter for letter")
        // The bookmark command's one name is the Bookmarks menu's; its old
        // name, Add Bookmark, is still read (#1937).
        XCTAssertEqual(ShortcutAction.addBookmark.rawValue, "Toggle Bookmark")
        XCTAssertEqual(ShortcutAction.named("Toggle Bookmark"), .addBookmark)
        XCTAssertEqual(ShortcutAction.named("Add Bookmark"), .addBookmark)
        XCTAssertEqual(ShortcutAction.named("add bookmark"), .addBookmark)
        XCTAssertEqual(ShortcutAction.exactlyNamed("Add Bookmark"), .addBookmark)
        let compared = (ShortcutAction.allCases.map(\.rawValue) + ShortcutAction.formerNames.keys).map(ShortcutAction.comparableName)
        XCTAssertEqual(Set(compared).count, compared.count)
    }

    // MARK: - Helpers

    /// The running app's top-level menu titled `title`, brought up to date
    /// as it is before it opens, or nil when the menu bar has none.
    private static func menu(titled title: String) -> NSMenu? {
        guard let menu = NSApp.mainMenu?.items.first(where: { $0.title == title })?.submenu else { return nil }
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu
    }

    /// Every item of `menu` and of its submenus, each with the title of the
    /// item whose submenu holds it (`parentTitle`, `menu`'s own title at the
    /// top), every menu brought up to date first.
    private static func itemsAndParents(of menu: NSMenu, parentTitle: String? = nil) -> [(item: NSMenuItem, parentTitle: String)] {
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu.items.flatMap { item -> [(item: NSMenuItem, parentTitle: String)] in
            [(item, parentTitle ?? menu.title)] + (item.submenu.map { itemsAndParents(of: $0, parentTitle: item.title) } ?? [])
        }
    }

    /// The item titled `title` in `menu`, brought up to date first.
    private static func item(_ title: String, in menu: NSMenu) -> NSMenuItem? {
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu.items.first { $0.title == title }
    }

    /// The key equivalent `item` shows: its key in lower case, and its
    /// modifiers, Shift included when the key is a capital, as AppKit reads
    /// a capital.
    private static func keyEquivalent(of item: NSMenuItem) -> (key: String, modifiers: NSEvent.ModifierFlags) {
        var modifiers = item.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])
        if item.keyEquivalent != item.keyEquivalent.lowercased() {
            modifiers.insert(.shift)
        }
        return (item.keyEquivalent.lowercased(), item.keyEquivalent.isEmpty ? [] : modifiers)
    }

    /// The menus the menu bar has only with one kind of window in front
    /// (`MenuVisibilityManager`), each with that kind.
    private static var windowMenus: [(title: String, kind: ShortcutWindowKind)] {
        [
            (MenuWording.playback, .reader), (MenuWording.navigate, .reader),
            (MenuWording.bookmarks, .reader), (MenuWording.book, .reader),
            (MenuWording.library, .library),
        ]
    }

    /// Makes the menus take a window of `kind`, never shown, for the one in
    /// front, or none for nil, until the test ends.
    private func putInFront(_ kind: ShortcutWindowKind?) {
        putInFront(kind.map { makeShortcutWindow($0) })
    }

    /// Makes the menus take `window` for the one in front, which has the
    /// keyboard, nil for none, until the test ends.
    private func putInFront(_ window: NSWindow?) {
        let front = FrontWindowKind.shared
        let frontBefore = front.frontWindow
        addTeardownBlock { @MainActor in
            front.frontWindow = frontBefore
            front.refresh()
        }
        front.frontWindow = { window }
        front.refresh()
    }

    /// The key Library > Edit Mode would answer now, read as AppKit reads it
    /// for a press, with nothing asked of the menu.
    private static var keyOfEditMode: String? {
        NSApp.mainMenu?.items.first { $0.title == "Library" }?.submenu?.items
            .first { $0.title == ShortcutAction.toggleEditMode.title }?.keyEquivalent
    }

    /// The commands of TextMouth's own in the menu bar that can be chosen now,
    /// or that show a key, each with the keys it shows: every item of the
    /// window menus but those that only open a submenu, and TextMouth's among
    /// macOS's in the File and Edit menus.
    private static func actingItems() -> [String] {
        let amongMacOSs = [ShortcutAction.openBook, .newFromText, .newRecording, .searchLibrary].map(\.title)
            + [BookExportWording.commandTitle]
        /// Every item of the menu titled `title`, its submenus' included.
        func items(ofMenu title: String) -> [NSMenuItem] {
            menu(titled: title).map { itemsAndParents(of: $0).map(\.item) } ?? []
        }
        let commands = ["File", "Edit"].flatMap(items).filter { amongMacOSs.contains($0.title) }
            + windowMenus.map(\.title).flatMap(items)
        return commands.filter { !$0.isSeparatorItem && !$0.hasSubmenu }
            .map { (item: $0, keys: ShownMenuKeys.text(of: $0)) }
            .filter { $0.item.isEnabled || !$0.keys.isEmpty }
            .map { "\($0.item.title) \($0.keys)" }
    }

    /// Gives `action` the keys `keys`, none for an empty list, in the app's
    /// own store, a test sandbox's, as the Shortcuts tab does.
    private func giveInTheAppsStore(_ keys: [KeyBinding], to action: ShortcutAction) {
        let store = TextMouthRuntime.current.preferences
        var edits = KeyboardShortcutManager.editsPreference.read(from: store)
        edits.setKeys(keys, for: action)
        writeSetting(edits, as: KeyboardShortcutManager.editsPreference, to: store)
    }

    /// The keys the item titled `title` of the running app's menu titled
    /// `menuTitle` shows after its name (`ShownMenuKeys`), or nil when the
    /// menu has no such item.
    private static func shownKeys(of title: String, in menuTitle: String) -> String? {
        menu(titled: menuTitle).flatMap { item(title, in: $0) }.map(ShownMenuKeys.text(of:))
    }

    /// Every item of the window menus that shows other keys than `manager`
    /// has in force for its command, with a window of kind `front` in front,
    /// or that shows any while it is dimmed: what it shows, and what it
    /// should. A menu command's item is left out, since it shows its own key
    /// (`View.menuCommandKey`), and so are the audio editor's actions, which
    /// have no menu: its Play / Pause and Where Am I? are named as the
    /// Playback menu's items are.
    private static func wronglyKeyedItems(under manager: KeyboardShortcutManager, front: ShortcutWindowKind?) -> [String] {
        var wrong: [String] = []
        for (title, kind) in windowMenus {
            for action in ShortcutAction.allCases where !action.isKeyEquivalent && action.category != ShortcutAction.audioEditorCategory {
                guard let item = Self.menu(titled: title).flatMap({ Self.item(action.title, in: $0) }) else { continue }
                let shown = ShownMenuKeys.text(of: item)
                let keys = item.isEnabled ? manager.menuKeys(in: kind, front: front) : ShortcutKeys()
                let words = keys.words(for: action).map { "(\($0))" } ?? ""
                let isKeyEquivalent = keys.keyEquivalent(for: action) != nil
                let expected = isKeyEquivalent ? "[\(manager.bindingsFor(action)[0].displayString)]" : words
                if shown != expected {
                    wrong.append("\(title) > \(action.title) shows \"\(shown)\", not \"\(expected)\"")
                }
            }
        }
        return wrong
    }

    /// A shortcut manager with the default keys, from a preferences store
    /// of the test's own, watching no key presses and posting on `center`.
    private func makeManager(_ label: String, center: NotificationCenter = NotificationCenter()) -> KeyboardShortcutManager {
        KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("menu-keys-\(label)"),
            installsEventMonitor: false,
            notificationCenter: center
        )
    }
}

/// Something shown over a window on the screen, for the tests that only
/// GitHub's runners run.
@MainActor
private struct ThingOnTheScreen {
    /// What it is, for a failure.
    let name: String
    /// The kind of window it is to the shortcuts and the menus.
    let kind: ShortcutWindowKind
    /// Shows it over its window.
    let show: () -> Void
    /// Puts it away again, given its own window.
    let putAway: (NSWindow) -> Void
}

/// What SwiftUI shows over a test's window on the screen.
@MainActor
private final class ShownOverAWindow: ObservableObject {
    /// SwiftUI's own ways to show something over a window.
    enum Way {
        case alert, sheet, fileImporter
    }

    /// The way in use, or nil with nothing shown.
    @Published var shown: Way?
    /// How often the window's button was pressed.
    var buttonPresses = 0

    /// Whether `way` is in use, which SwiftUI ends when what it shows closes.
    func isShown(_ way: Way) -> Binding<Bool> {
        Binding(get: { self.shown == way }, set: { if !$0, self.shown == way { self.shown = nil } })
    }
}

/// The content of a test's window on the screen: a button with a key of its
/// own, and over it what `model` says.
private struct WindowWithThingsOverIt: View {
    /// The button's key, which no command of TextMouth has.
    static let buttonsKey = KeyBinding(key: "j", command: true, option: true, control: true)

    /// What is shown over the window.
    @ObservedObject var model: ShownOverAWindow

    var body: some View {
        Button("In the window") { model.buttonPresses += 1 }
            .keyboardShortcut(Self.buttonsKey.keyboardShortcut)
            .frame(width: 400, height: 300)
            .alert("An alert", isPresented: model.isShown(.alert)) {}
            .sheet(isPresented: model.isShown(.sheet)) { Text("A sheet").frame(width: 200, height: 100) }
            .fileImporter(isPresented: model.isShown(.fileImporter), allowedContentTypes: [.folder]) { _ in }
    }
}

/// A menu's delegate that counts how often it is asked to bring its menu up to
/// date.
@MainActor
private final class MenuUpdateCounter: NSObject, NSMenuDelegate {
    /// How often it was asked.
    private(set) var asked = 0

    func menuNeedsUpdate(_ menu: NSMenu) {
        asked += 1
    }
}
