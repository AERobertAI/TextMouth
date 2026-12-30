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

    /// A keyboard that goes with a key down, switched off or its battery
    /// spent, may send no release. The key goes with it, so the next
    /// keyboard's first press of it isn't taken for a repeat.
    func testTheKeysHeldGoWithTheLastKeyboard() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = MagicTapWindow(windowScene: scene)
        let center = NotificationCenter()
        window.forgetKeysWithTheKeyboard(center: center)
        XCTAssertTrue(window.permits(.keyboardSlash, flags: .command, at: 1))
        XCTAssertFalse(window.permits(.keyboardSlash, flags: .command, at: 2), "The key was never released, and yet it is free")

        center.post(name: .GCKeyboardDidDisconnect, object: nil)
        XCTAssertTrue(
            waitUntil { window.permits(.keyboardSlash, flags: .command, at: 3) }, "The key still counts as down without a keyboard"
        )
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
        let headings = screen(.headings, PhoneShortcuts.headings)
        XCTAssertEqual(words(for: .openSelectedBook, on: library), "Return")
        XCTAssertEqual(words(for: .moveBookUp, on: library), "Shift + Command + Up Arrow")
        XCTAssertEqual(words(for: .togglePlayback, on: library), "Space")
        XCTAssertEqual(words(for: .togglePlayback, on: reader), "Space or K")
        XCTAssertEqual(words(for: .whereAmIFull, on: reader), "W twice")
        XCTAssertEqual(words(for: .goBack, on: reader), "Command + Left Bracket")
        XCTAssertEqual(words(for: .searchLibrary, on: reader), "Option + Command + F")
        XCTAssertEqual(words(for: .searchLibrary, on: library), words(for: .searchLibrary, on: reader))
        XCTAssertNil(words(for: .whereAmIFull, on: library))
        XCTAssertNil(words(for: .moveBookUp, on: reader))
        // Not a letter alone, which VoiceOver's Quick Nav takes in a list (FR120).
        XCTAssertEqual(words(for: .goToCurrentHeading, on: headings), "Control + C")
        XCTAssertNil(words(for: .goToCurrentHeading, on: reader))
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
        // The first button in a state, with a microphone, and allowed to record; nothing records here.
        let primary = PhoneRecordSheet.primary(in:device:canRecord:)
        let buttons = [
            (primary(.idle, "AirPods Pro", true), "Record", "Command + R"),
            (primary(.recording, "AirPods Pro", true), "Pause", "Command + P"),
            (primary(.paused, "AirPods Pro", true), "Resume", "Command + P"),
        ]
        for (button, title, key) in buttons {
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

    /// Sync Now's key answers with sync off, where it can do nothing: its silence would pass for a sync.
    func testTheKeyForSyncNowSaysThatSyncIsOff() throws {
        XCTAssertFalse(SyncCenter.shared.status.isOn, "No test syncs the app's own library")
        let press = try XCTUnwrap(
            PhoneShortcuts.commonHandler(.syncNow, library: LibraryViewModel(initializeServices: false)), "The key does nothing"
        )
        let schedule = PhoneAnnouncer.schedule
        PhoneAnnouncer.schedule = { _, work in work() }
        defer { PhoneAnnouncer.schedule = schedule }
        XCTAssertEqual(VoiceOverAnnouncer.collectingAnnouncements { press() }.map(\.message), [SyncWording.statusOff])
    }

    /// On every kind of row, each key the row takes is named by the command
    /// it runs there: Book Settings', by Feed Settings on a feed and by Speak Full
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

    /// A downloaded episode's row offers Delete Download in place of the
    /// removal, and Command-Delete runs the removal there, which asks first,
    /// as on any other book's row (B162): each command names that key. It
    /// runs nothing in Edit Mode, where the checked books are its, and
    /// nothing on an episode's own row, whose Delete Download names no key.
    func testTheRemovalsKeyActsOnADownloadedEpisodesRow() {
        let link = FeedBookLink(feedID: UUID(), itemID: "guid:1")
        let episode = Book(title: "A map you can touch", format: .audio, filePath: "/nowhere/map.m4a", md5Hash: "map", feedLink: link)
        let book = Book(title: "Field Notes", format: .txt, filePath: "/nowhere/notes.txt", md5Hash: "notes")
        /// What the episode offers, downloaded: on its book's row, or on its own.
        func itemActions(onBookRow: Bool) -> [FeedItemAction] {
            PhoneFeedRows.offered(FeedItemAction.actions(
                feedID: link.feedID, itemID: link.itemID, itemTitle: episode.title, state: .downloaded(bookID: episode.id),
                isPlayed: false, isArticle: false, onBookRow: onBookRow, canMoveToLibrary: onBookRow
            ))
        }
        /// The row `id`, offering `commands`.
        func row(_ id: PhoneRowID, offering commands: [PhoneLibraryOffer.Command]) -> PhoneRowValue {
            PhoneRowValue(id: id, label: "", title: "", detail: nil, commands: commands)
        }
        /// The row of `book`, with its feed item's commands.
        func bookRow(_ book: Book, _ feedActions: [FeedItemAction] = []) -> PhoneRowValue {
            row(.book(book.id), offering: PhoneLibraryOffer.bookCommands(
                for: book, isInReadingList: false, moves: nil, removal: PhoneLibraryFixture.phoneRemoval, feedActions: feedActions
            ))
        }
        let deleteDownload = PhoneLibraryOffer.Action.feedItem(.deleteDownload)
        let ownCommands = itemActions(onBookRow: false).map { PhoneLibraryOffer.Command($0) }
        // Each row, the command it offers to remove what is there, and whether the key does it.
        let rows: [(row: PhoneRowValue, command: PhoneLibraryOffer.Action, hasKey: Bool)] = [
            (bookRow(episode, itemActions(onBookRow: true)), deleteDownload, true),
            (bookRow(book), .remove, true),
            (row(.feedItem(feedID: link.feedID, itemID: link.itemID), offering: ownCommands), deleteDownload, false),
        ]
        let keys = ShortcutKeys([.removeFromLibrary: [KeyBinding(key: "delete", command: true)]])
        for (row, command, hasKey) in rows {
            let removals = row.commands.map(\.action).filter { [.remove, deleteDownload].contains($0) }
            XCTAssertEqual(removals, [command], "what \(row.id) offers")
            /// What the key runs on the row.
            func run(editing: Bool) -> PhoneLibraryOffer.Action? {
                PhoneShortcuts.rowCommand(.removeFromLibrary, on: row, editing: editing, feedInFolder: { _ in nil })
            }
            XCTAssertEqual(run(editing: false), hasKey ? .remove : nil, "Command-Delete on \(row.id)")
            XCTAssertNil(run(editing: true), "Command-Delete on \(row.id) in Edit Mode")
            XCTAssertEqual(
                PhoneShortcuts.shortcut(for: command, on: row.id, in: keys, feedInFolder: { _ in nil }), hasKey ? .removeFromLibrary : nil,
                "the key \(command) names on \(row.id)"
            )
        }
    }

    /// The reader's Book Actions know the actions whose keys do the same on
    /// its screen: the sheets that have a key, and the commands of the Mac's
    /// that open none.
    func testTheReadersBookActionsKnowTheActionsThatRunThem() {
        XCTAssertEqual(
            PhoneReaderControl.bookActionItems.map { PhoneShortcuts.shortcut(for: $0) },
            [.searchInBook, .showSleepTimer, .showBookInfo, nil]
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

    /// Command-Slash lists the shortcuts again once their list has left the
    /// screen. One pressed while the list still closes is lost, as every key
    /// is while a screen comes or goes, and must not cost the next (B168).
    func testCommandSlashListsTheShortcutsAgainOnceTheListHasGone() throws {
        let window = try keyWindow(showing: UIHostingController(rootView: Color.clear.phoneShortcuts(screen(.library, []))))
        /// What decides whether a screen takes keys, for a failure's words.
        func state() -> String {
            let isActive = window.windowScene?.activationState == .foregroundActive
            return "scene active \(isActive), key window \(window.isKeyWindow), in front \(String(describing: window.frontController))"
        }
        XCTAssertTrue(
            waitUntil(within: 20) { window.shortcutHosts.anyObject?.acceptsKeys == true }, "The screen took no keys at first: \(state())"
        )
        let library = try XCTUnwrap(window.shortcutHosts.anyObject)

        /// The way out of the list, once the list has come to rest in front.
        func wayOut() -> PhoneSheetEscapeHost? {
            guard let front = window.frontController?.viewIfLoaded,
                  let host = firstView(PhoneSheetEscapeHost.self, in: front), host.belongsToFrontScreen else { return nil }
            return host
        }
        XCTAssertTrue(library.press(PhoneShortcuts.help, at: 1))
        XCTAssertTrue(waitUntil(within: 20) { wayOut() != nil }, "Command-Slash listed nothing")

        // Closed as its own Close button does it. No run-loop turn passes before the next press.
        try XCTUnwrap(wayOut()?.action)()
        XCTAssertFalse(library.press(PhoneShortcuts.help, at: 2), "The list was still on the screen")
        XCTAssertTrue(waitUntil(within: 20) { library.acceptsKeys }, "The screen takes no keys after its list: \(state())")
        XCTAssertTrue(library.press(PhoneShortcuts.help, at: 3))
        XCTAssertTrue(waitUntil(within: 20) { wayOut() != nil }, "The second Command-Slash listed nothing")
    }

    /// Settings' key opens Settings from the Library, written in any script,
    /// and does nothing under a sheet. No shortcut can take it (FR123).
    func testSettingsHasItsKeyInTheLibrary() throws {
        var opened = 0
        var commands = screen(.library, [])
        XCTAssertNil(commands.openSettings, "A screen has the key unasked")
        commands.openSettings = { opened += 1 }
        let window = try keyWindow(showing: UIHostingController(rootView: Color.clear.phoneShortcuts(commands)))
        XCTAssertTrue(waitUntil(within: 20) { window.shortcutHosts.anyObject?.acceptsKeys == true }, "The screen took no keys")
        let library = try XCTUnwrap(window.shortcutHosts.anyObject)

        XCTAssertTrue(library.press(PhoneShortcuts.settings, at: 1))
        XCTAssertTrue(library.press(KeyBinding(key: "б", command: true), latin: ",", at: 2))
        XCTAssertFalse(library.press(KeyBinding(key: ","), at: 3), "A comma alone is no command")
        XCTAssertEqual(opened, 2)

        XCTAssertTrue(library.press(PhoneShortcuts.help, at: 4))
        XCTAssertTrue(waitUntil(within: 20) { !library.belongsToFrontScreen }, "Command-Slash listed nothing")
        XCTAssertFalse(library.press(PhoneShortcuts.settings, at: 5))
        XCTAssertEqual(opened, 2, "Settings opened under a sheet")

        XCTAssertNotNil(ShortcutAction.newFolder.refusal(of: PhoneShortcuts.settings))
    }

    /// UIKit asks whether Paste is possible before any press. Only the press
    /// may ask for a web address, and a sheet keeps its own Paste.
    func testOnlyPasteInTheFrontLibraryAsksForAnAddress() throws {
        var requests = 0
        var commands = screen(.library, [])
        commands.pasteAddress = { requests += 1 }
        let window = try windowTakingKeys(of: commands)
        let paste = #selector(MagicTapWindow.paste(_:))
        XCTAssertTrue(MagicTapWindow.current === window)
        XCTAssertTrue(window.rootIsInFront)
        XCTAssertTrue(window.canPerformAction(paste, withSender: nil))
        XCTAssertEqual(requests, 0)
        window.paste(nil)
        XCTAssertEqual(requests, 1)

        let host = try XCTUnwrap(window.shortcutHosts.anyObject)
        XCTAssertTrue(host.press(PhoneShortcuts.help, at: 1))
        XCTAssertTrue(waitUntil(within: 20) { !host.belongsToFrontScreen })
        XCTAssertFalse(window.rootIsInFront, "An outstanding address could still cover the shortcut list")
        XCTAssertFalse(window.canPerformAction(paste, withSender: nil))
        window.paste(nil)
        XCTAssertEqual(requests, 1)
    }

    /// A field keeps Paste even when the host still names a Library
    /// action. Ask the window alone so the test never reads the clipboard.
    func testAnEditingFieldKeepsPasteFromTheLibrary() throws {
        var commands = screen(.library, [])
        var requests = 0
        commands.pasteAddress = { requests += 1 }
        let window = try windowTakingKeys(of: commands)
        let owner = try XCTUnwrap(window.rootViewController)
        let field = UITextField(frame: CGRect(x: 10, y: 10, width: 200, height: 40))
        field.inputView = UIView()
        owner.view.addSubview(field)
        defer { field.removeFromSuperview() }
        XCTAssertTrue(field.becomeFirstResponder())
        XCTAssertFalse(window.canPerformAction(#selector(MagicTapWindow.paste(_:)), withSender: nil))
        window.paste(nil)
        XCTAssertEqual(requests, 0)
    }

    /// Progress can begin or end without rebuilding the Library's shortcut host. Only a live card on the front
    /// screen answers Command-Period, including the physical period key on another keyboard layout.
    func testCommandPeriodReachesOnlyAnActiveLibraryCardInFront() throws {
        var isBusy = false
        var cancels = 0
        var commands = screen(.library, [])
        commands.cancelProgress = {
            guard isBusy else { return nil }
            return {
                cancels += 1
                isBusy = false
            }
        }
        let window = try keyWindow(showing: UIHostingController(rootView: Color.clear.phoneShortcuts(commands)))
        XCTAssertTrue(waitUntil(within: 20) { window.shortcutHosts.anyObject?.acceptsKeys == true })
        let host = try XCTUnwrap(window.shortcutHosts.anyObject)
        let key = KeyBinding(key: ".", command: true)
        XCTAssertFalse(host.press(key, at: 1))
        isBusy = true
        XCTAssertFalse(host.press(KeyBinding(key: "."), at: 2))
        XCTAssertTrue(host.press(key, at: 3))
        XCTAssertFalse(host.press(key, at: 4))
        isBusy = true
        XCTAssertTrue(host.press(KeyBinding(key: "ю", command: true), latin: ".", at: 5))

        isBusy = true
        XCTAssertTrue(host.press(PhoneShortcuts.help, at: 6))
        XCTAssertTrue(waitUntil(within: 20) { !host.belongsToFrontScreen })
        XCTAssertFalse(host.press(key, at: 7))
        XCTAssertEqual(cancels, 2)
        XCTAssertTrue(isBusy)
    }

    /// Command-Period comes as a command of the menu. The window takes it, ahead of the system, only while a card of
    /// the Library in front can be cancelled. A held key comes again at once, and must not cancel the next book.
    func testTheWindowTakesCommandPeriodForACardOfTheLibrary() throws {
        var isBusy = false
        var cancels = 0
        var commands = screen(.library, [])
        commands.cancelProgress = {
            guard isBusy else { return nil }
            return {
                cancels += 1
                // The next book's card follows at once.
                isBusy = true
            }
        }
        let window = try windowTakingKeys(of: commands)
        XCTAssertNil(stopCommand(of: window), "There is nothing to cancel")

        isBusy = true
        let cancel = try XCTUnwrap(stopCommand(of: window))
        XCTAssertEqual(cancel.title, "Cancel")
        XCTAssertTrue(cancel.wantsPriorityOverSystemBehavior)
        try press(cancel, in: window)
        try press(cancel, in: window)
        XCTAssertEqual(cancels, 1, "The held key cancelled the next book too")

        let host = try XCTUnwrap(window.shortcutHosts.anyObject)
        XCTAssertTrue(host.press(PhoneShortcuts.help, at: 1))
        XCTAssertTrue(waitUntil(within: 20) { !host.belongsToFrontScreen })
        XCTAssertNil(stopCommand(of: window), "The sheet in front lost its own use of the key")
    }

    /// UIKit names the keys that type nothing in words, and Command-Period as Escape. The Library took those words for a
    /// title: it kept Command-Period from its card, and said "No matches" at Page Down (B332).
    func testAKeyThatTypesNothingIsNoTitle() {
        let named = [
            UIKeyCommand.inputEscape, UIKeyCommand.inputDelete, UIKeyCommand.inputPageUp, UIKeyCommand.inputPageDown,
            UIKeyCommand.inputHome, UIKeyCommand.inputEnd, UIKeyCommand.inputUpArrow, UIKeyCommand.inputDownArrow,
            UIKeyCommand.inputLeftArrow, UIKeyCommand.inputRightArrow, UIKeyCommand.f1, UIKeyCommand.f12,
        ]
        for name in named {
            XCTAssertFalse(LibraryTitleTyping.isTyping(name, modifiers: []), "\(name.debugDescription) types a title")
        }
    }

    /// Stop in New Recording has the same key, and needs the same command while something records. One that UIKit held
    /// on to after the end does nothing.
    func testTheWindowTakesCommandPeriodForStopInNewRecording() throws {
        var isRecording = false
        var stops = 0
        let window = try windowTakingKeys(of: PhoneShortcuts(
            kind: .recording, actions: PhoneShortcuts.recording, available: { true }
        ) { action in
            guard action == .recordingStop, isRecording else { return nil }
            return { stops += 1 }
        })
        XCTAssertNil(stopCommand(of: window), "Nothing records")

        isRecording = true
        let stop = try XCTUnwrap(stopCommand(of: window))
        XCTAssertEqual(stop.title, "Stop")
        try press(stop, in: window)
        isRecording = false
        try press(stop, in: window)
        XCTAssertEqual(stops, 1)
    }

    /// Command-Return comes as a command of the menu too, so that no field being typed in can take it (B358). It is
    /// Save's in a sheet that has one, and only while that sheet is in front.
    func testTheWindowTakesCommandReturnForSaveOfTheSheetInFront() throws {
        var saves = 0
        var cancels = 0
        let screen = UIViewController()
        let window = try keyWindow(showing: screen)
        XCTAssertNil(menuCommand("\r", of: window), "The screen has no Save")

        let editor = UIHostingController(rootView: Color.clear.phoneSheetEscape(save: { saves += 1 }) { cancels += 1 })
        screen.present(editor, animated: false)
        XCTAssertTrue(waitUntil(within: 20) { menuCommand("\r", of: window) != nil }, "The sheet's Save has no key")
        let save = try XCTUnwrap(menuCommand("\r", of: window))
        XCTAssertEqual(save.title, "Save")
        XCTAssertTrue(save.wantsPriorityOverSystemBehavior)
        try press(save, in: window)
        XCTAssertEqual([saves, cancels], [1, 0])

        // The same Escape bridge serves different concrete sheet types.
        // The second sheet must never inherit the first sheet's Save.
        let question = UIHostingController(rootView: Text("Discard changes?").phoneSheetEscape {})
        editor.present(question, animated: false)
        XCTAssertTrue(waitUntil(within: 20) { question.view.belongsToFrontScreen }, "The second sheet didn't open")
        XCTAssertNil(menuCommand("\r", of: window), "The covered sheet kept the key")
        try press(save, in: window)
        XCTAssertEqual(saves, 1, "The covered sheet saved")
    }

    /// UIKit can give Command-Return to the title being typed in and run no command for it. The application then saves once the key has been
    /// delivered (B358). A command that comes as well, before that or after it, saves no second time; the next press does.
    func testCommandReturnSavesOnceHoweverUIKitDeliversIt() throws {
        /// What the application does after UIKit's delivery of Command-Return going down at `time`, in `window`.
        @MainActor func fallback(at time: TimeInterval, in window: MagicTapWindow) -> (@MainActor () -> Void)? {
            _ = window.beforeKeyDispatch(CommandPress.return(.ended, at: time - 0.1).event)
            return window.beforeKeyDispatch(CommandPress.return(.began, at: time).event)
        }
        var saves = 0
        let screen = UIViewController()
        let window = try keyWindow(showing: screen)
        XCTAssertNil(fallback(at: 1, in: window), "The screen has no Save")

        let editor = UIHostingController(rootView: Color.clear.phoneSheetEscape(save: { saves += 1 }) {})
        screen.present(editor, animated: false)
        XCTAssertTrue(waitUntil(within: 20) { menuCommand("\r", of: window) != nil }, "The sheet's Save has no key")
        let command = try XCTUnwrap(menuCommand("\r", of: window))
        for (number, comes) in ["never", "first", "later"].enumerated() {
            let save = try XCTUnwrap(fallback(at: Double(number) + 2, in: window), comes)
            if comes == "first" { try press(command, in: window) }
            save()
            if comes == "later" { try press(command, in: window) }
            XCTAssertEqual(saves, number + 1, "the command comes: \(comes)")
        }

        let late = try XCTUnwrap(fallback(at: 6, in: window))
        let question = UIHostingController(rootView: Color.clear.phoneSheetEscape {})
        editor.present(question, animated: false)
        XCTAssertTrue(waitUntil(within: 20) { question.view.belongsToFrontScreen }, "The second sheet didn't open")
        late()
        XCTAssertNil(fallback(at: 7, in: window), "The covered sheet kept the key")
        XCTAssertEqual(saves, 3, "The covered sheet saved")
    }

    /// The list a screen shows at Command-Slash names the keys that can't be
    /// changed: its own, and those of the screens it opens, which have no list
    /// (FR123). Each is a key a button can have, but for Paste, which UIKit answers.
    func testTheListNamesTheKeysThatCannotBeChanged() {
        var library = screen(.library, PhoneShortcuts.library)
        library.openSettings = {}
        library.cancelProgress = { nil }
        XCTAssertFalse(library.fixedKeys.contains { $0.name == "Paste Web Address" }, "No Add to Library in Edit Mode")
        library.pasteAddress = {}
        XCTAssertEqual(library.fixedKeys.map { "\($0.name): \($0.key.accessibleDisplayString)" }, [
            "Settings: Command + Comma", "Paste Web Address: Command + V",
            "Cancel Import: Command + Period", "Cancel Audio Conversion: Command + Period",
            "Search Library: Stop: Command + Period", "Edit Details: Save: Command + Return",
        ])
        XCTAssertEqual(library.fixedKeys.filter { $0.key.keyboardShortcut == nil }.map(\.name), ["Paste Web Address"])

        XCTAssertEqual(screen(.reader, PhoneShortcuts.reader).fixedKeys.map(\.name), ["Search Library: Stop", "Edit Details: Save"])
        XCTAssertEqual(screen(.recording, PhoneShortcuts.recording).fixedKeys.map(\.name), [])
    }

    /// While a sheet covers the reader, a key does what the sheet has it do,
    /// and Play's does nothing. Once the sheet has gone, though no key closed
    /// it, Play's key is the book's again at its first press (FU89).
    func testTheReadersKeysComeBackOnceASheetHasGone() throws {
        var heard: [String] = []
        /// The commands of a screen of `kind`, each noted under `name`.
        func commands(_ kind: ShortcutWindowKind, _ name: String) -> PhoneShortcuts {
            PhoneShortcuts(kind: kind, actions: PhoneShortcuts.reader, available: { true }) { action in
                { heard.append("\(name): \(action.rawValue)") }
            }
        }
        var reader = commands(.reader, "reader")
        reader.inSheet = { _ in commands(.readerSheet, "sheet") }
        let screen = UIHostingController(rootView: Color.clear.phoneShortcuts(reader))
        let window = try keyWindow(showing: screen)
        XCTAssertTrue(waitUntil(within: 20) { window.shortcutHosts.anyObject?.acceptsKeys == true }, "The reader took no keys at first")
        let host = try XCTUnwrap(window.shortcutHosts.anyObject)
        let play = try XCTUnwrap(ShortcutAction.defaultBindings[.togglePlayback]?.first)
        let faster = try XCTUnwrap(ShortcutAction.defaultBindings[.increaseSpeed]?.first)
        XCTAssertTrue(host.press(play, at: 1))

        for turn in 1...2 {
            let sheet = UIViewController()
            sheet.view.addSubview(PhoneSheetEscapeHost())
            screen.present(sheet, animated: false)
            XCTAssertTrue(waitUntil(within: 20) { sheet.view.belongsToFrontScreen && host.acceptsKeys }, "The sheet took no keys")
            XCTAssertFalse(host.press(play, at: Double(turn * 10)), "The sheet took Play's key")
            XCTAssertTrue(host.press(faster, at: Double(turn * 10 + 1)))
            sheet.dismiss(animated: false)
            XCTAssertTrue(waitUntil(within: 20) { host.belongsToFrontScreen }, "The sheet stayed")
            XCTAssertTrue(host.press(play, at: Double(turn * 10 + 2)), "Play's key was dead after sheet \(turn)")
        }
        let played = "reader: \(ShortcutAction.togglePlayback.rawValue)", sped = "sheet: \(ShortcutAction.increaseSpeed.rawValue)"
        XCTAssertEqual(heard, [played, sped, played, sped, played])
    }

    /// After Delete Everything is confirmed, closing the sheet cannot call
    /// off the work. Try its Escape while the removal is still under way,
    /// using a stand-in that touches neither a file nor a book.
    func testEscapeCannotDismissAConfirmedFolderRemovalInProgress() async throws {
        let library = LibraryViewModel(initializeServices: false)
        let folder = BookFolder(name: "Accounts")
        library.library.folders = [folder, BookFolder(name: "Receipts", parentPath: folder.name)]
        var operations = PhoneFolderOperations.calling(library)
        weak var escape: PhoneSheetEscapeHost?
        operations.removeFolderAndEverything = { _ in
            guard let press = escape?.action else { return XCTFail("No Escape during removal") }
            press()
        }
        let model = PhoneFolderSheetModel(task: .deleteFolder(folder), library: library, operations: operations)
        var finishes = 0
        let screen = UIHostingController(rootView: NavigationStack {
            PhoneFolderDeleteQuestion(model: model) { _ in finishes += 1 }
        })
        let window = try keyWindow(showing: screen)
        XCTAssertTrue(waitUntil(within: 20) {
            escape = self.firstView(PhoneSheetEscapeHost.self, in: window)
            return escape?.action != nil
        })

        _ = await model.deleteEverything()
        XCTAssertEqual(finishes, 0, "The sheet answered Cancel while Delete Everything was still running")
        try XCTUnwrap(escape?.action)()
        XCTAssertEqual(finishes, 1, "Escape stopped working when the operation ended")
    }

    // MARK: - Helpers

    /// A screen of `kind` that takes `actions`, in front, each doing nothing.
    private func screen(_ kind: ShortcutWindowKind, _ actions: Set<ShortcutAction>) -> PhoneShortcuts {
        PhoneShortcuts(kind: kind, actions: actions, available: { true }, handler: { _ in nil })
    }

    /// A key window whose screen takes the keys of `commands`.
    private func windowTakingKeys(of commands: PhoneShortcuts) throws -> MagicTapWindow {
        let window = try keyWindow(showing: UIHostingController(rootView: Color.clear.phoneShortcuts(commands)))
        XCTAssertTrue(waitUntil(within: 20) { window.shortcutHosts.anyObject?.acceptsKeys == true }, "The screen took no keys")
        return window
    }

    /// The menu's command for Command-Period, or nil while `window` can't do it.
    private func stopCommand(of window: MagicTapWindow) -> UIKeyCommand? {
        menuCommand(".", of: window)
    }

    /// The menu's command for Command and `input`, asked for and named as UIKit does it, or nil while `window` can't do it.
    private func menuCommand(_ input: String, of window: MagicTapWindow) -> UIKeyCommand? {
        guard let command = MagicTapWindow.menuCommands.first(where: { $0.input == input && $0.modifierFlags == .command }),
              let action = command.action, window.canPerformAction(action, withSender: command) else { return nil }
        window.validate(command)
        return command
    }

    /// Runs `command` as UIKit does at its key.
    private func press(_ command: UIKeyCommand, in window: MagicTapWindow) throws {
        XCTAssertTrue(UIApplication.shared.sendAction(try XCTUnwrap(command.action), to: window, from: command, for: nil))
    }

    /// A shortcut manager with the default keys, from a preferences store of
    /// the test's own, posting where nothing listens.
    private func makeManager(_ label: String) -> KeyboardShortcutManager {
        KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("phone-shortcut-keys-\(label)"), notificationCenter: NotificationCenter()
        )
    }

    /// The first view of `type` at or under `root`, or nil.
    private func firstView<Found: UIView>(_ type: Found.Type, in root: UIView) -> Found? {
        if let found = root as? Found { return found }
        for view in root.subviews {
            if let found = firstView(type, in: view) { return found }
        }
        return nil
    }

    /// Runs the main run loop until `condition` holds, for at most `limit`
    /// seconds; returns whether it came to hold.
    private func waitUntil(within limit: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(limit)
        while !condition() {
            guard Date() < deadline else { return false }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return true
    }
}
