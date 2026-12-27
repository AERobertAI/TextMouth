import AppKit
import SwiftUI
import XCTest
@testable import TextMouth

/// The keys a menu bar item, a context menu item, a VoiceOver action, and a
/// button's hint name with their command (FR22, FR111): which keys a menu
/// shows the Mac's way and which it says in the Shortcuts tab's words, the
/// keys each kind of window has, and the menus, rows and buttons that name
/// them, each following a changed or removed shortcut at once.
/// `MenuKeyShortcutTests` reads the running app's menu bar, and
/// `VoiceOverActionsTests` a view's actions. Every store is the test's own,
/// and no menu opens.
@MainActor
final class ShortcutKeysTests: XCTestCase {

    // MARK: - Keys Used Below

    private let commandE = KeyBinding(key: "e", command: true)
    private let optionCommandG = KeyBinding(key: "g", command: true, option: true)
    private let controlCommandR = KeyBinding(key: "r", command: true, control: true)
    private let shiftCommandUp = KeyBinding(key: "upArrow", command: true, shift: true)

    // MARK: - How a Menu Shows a Key

    /// A menu shows a key as a key equivalent, which it would act on, only
    /// when the shortcut manager always takes that key first: an action's one
    /// key, one press with Command or Control. It says every other in words,
    /// which never act: a plain key, a double press, two keys, a key a text
    /// field edits with, one a sheet's buttons answer, and the key of an
    /// action that takes Shift along. The words are always the Shortcuts tab's.
    func testAMenuShowsAsAKeyEquivalentOnlyAKeyTheManagerAlwaysTakes() {
        let expected: [(action: ShortcutAction, keys: [KeyBinding], isKeyEquivalent: Bool, words: String)] = [
            (.toggleEditMode, [commandE], true, "Command + E"),
            (.goToPage, [optionCommandG], true, "Option + Command + G"),
            (.goToPage, [KeyBinding(key: "g", control: true)], true, "Control + G"),
            (.goBack, [KeyBinding(key: "[", command: true)], true, "Command + Left Bracket"),
            (.whereAmI, [KeyBinding(key: "w")], false, "W"),
            (.toggleEditMode, [commandE.asDoublePress(true)], false, "Command + E twice"),
            (.togglePlayback, [KeyBinding(key: "space"), KeyBinding(key: "k")], false, "Space or K"),
            (.toggleEditMode, [commandE, optionCommandG], false, "Command + E or Option + Command + G"),
            (.moveBookUp, [shiftCommandUp], false, "Shift + Command + Up Arrow"),
            (.removeFromLibrary, [KeyBinding(key: "delete", command: true)], false, "Command + Delete"),
            (.goBack, [KeyBinding(key: ".", command: true)], false, "Command + Period"),
            (.goBack, [KeyBinding(key: "tab", control: true)], false, "Control + Tab"),
            (.increaseSpeed, [KeyBinding(key: "+", command: true)], false, "Command + Plus"),
        ]
        for (action, bindings, isKeyEquivalent, words) in expected {
            let keys = ShortcutKeys([action: bindings])
            XCTAssertEqual(keys.keyEquivalent(for: action) != nil, isKeyEquivalent, words)
            XCTAssertEqual(keys.words(for: action), words)
            XCTAssertEqual(KeyBinding.accessibleDisplayString(for: bindings), words, "the Shortcuts tab says it otherwise")
        }
    }

    /// A menu command's key is its own item's to show and answer
    /// (`View.menuCommandKey`), so a second item for the command, as the
    /// Library menu's New Recording… is, says it in words.
    func testAMenuCommandsKeyIsWordsOnAnyOtherItem() {
        let keys = makeManager("menu-command").keys(in: .library)

        XCTAssertNil(keys.keyEquivalent(for: .newRecording))
        XCTAssertEqual(keys.words(for: .newRecording), "Option + Command + N")
    }

    /// A command with a name alone says its keys after it, and a hint in a
    /// sentence at its end; one that no key runs, or that is no action, stays
    /// as it is. An action left without keys is as one never given any.
    func testANameOrAHintSaysItsKeysOrStaysAsItIs() {
        let keys = ShortcutKeys([.moveBookUp: [shiftCommandUp], .toggleEditMode: []])

        XCTAssertEqual(keys.title("Move Up", naming: .moveBookUp), "Move Up, Shift + Command + Up Arrow")
        XCTAssertEqual(keys.hint("Moves it up.", naming: .moveBookUp), "Moves it up. Shortcut: Shift + Command + Up Arrow.")
        for action in [nil, .toggleEditMode, .newFolder] as [ShortcutAction?] {
            XCTAssertEqual(keys.title("Rename", naming: action), "Rename")
            XCTAssertEqual(keys.hint("Renames it.", naming: action), "Renames it.")
            XCTAssertNil(keys.words(for: action))
            XCTAssertNil(keys.keyEquivalent(for: action))
        }
        XCTAssertEqual(keys, ShortcutKeys([.moveBookUp: [shiftCommandUp]]))
    }

    // MARK: - The Keys of a Kind of Window

    /// Each kind of window has the keys that act there: an action's where it
    /// works, by default or as the user chose, none of the app's in an audio
    /// editor's, none where no shortcut works, and no letter alone in a
    /// Library window, whose list finds titles by letters.
    func testEachKindOfWindowHasTheKeysThatActThere() {
        let manager = makeManager("kinds-of-window")
        XCTAssertEqual(manager.keys(in: .reader).words(for: .togglePlayback), "Space or K")
        XCTAssertEqual(manager.keys(in: .library).words(for: .togglePlayback), "Space")
        XCTAssertNil(manager.keys(in: .library).words(for: .whereAmI), "W finds a title")
        XCTAssertEqual(manager.keys(in: .library).words(for: .goToView1), "Command + 1")
        XCTAssertNil(manager.keys(in: .reader).words(for: .goToView1))
        XCTAssertEqual(manager.keys(in: .reader).words(for: .showSleepTimer), "Shift + Command + T")
        XCTAssertNil(manager.keys(in: .library).words(for: .showSleepTimer))
        XCTAssertNil(manager.keys(in: .audioEditor).words(for: .showBookInfo))
        XCTAssertEqual(manager.keys(in: nil), ShortcutKeys())

        manager.setScope(.reader, for: .moveBookUp)

        XCTAssertNil(manager.keys(in: .library).words(for: .moveBookUp))
        XCTAssertEqual(manager.keys(in: .reader).words(for: .moveBookUp), "Shift + Command + Up Arrow")
    }

    /// A menu shown with one kind of window in front has its keys only then,
    /// and in a sheet over that window those that act in the sheet (B229): the
    /// items of a hidden menu still answer their key equivalents.
    func testAHiddenMenuHasNoKeys() {
        let manager = makeManager("hidden-menus")
        let menus: [(kind: ShortcutWindowKind, fronts: Set<ShortcutWindowKind>)] = [
            (.library, [.library]), (.reader, [.reader, .readerSheet, .headings]),
        ]
        for (kind, fronts) in menus {
            for front in ShortcutWindowKind.allCases {
                let expected = fronts.contains(front) ? manager.keys(in: front) : ShortcutKeys()
                XCTAssertEqual(manager.menuKeys(in: kind, front: front), expected, "\(kind)'s menus with \(front) in front")
                XCTAssertEqual(expected == ShortcutKeys(), !fronts.contains(front), "\(front) has no keys at all")
            }
            XCTAssertEqual(manager.menuKeys(in: kind, front: nil), ShortcutKeys())
        }
    }

    /// Every key a Library's or a reader's menus show as a key equivalent is
    /// the shortcut manager's before a menu could act on it, wherever the
    /// keyboard is: on nothing, in a text field, or in a list, and in a sheet,
    /// where a reader's menus show fewer (B229), as in the window itself. So
    /// no press acts twice, and none acts through a menu where the manager
    /// leaves it to a field or a sheet. Restart Sleep Timer is left out: its
    /// press writes the sleep timer's log.
    func testTheManagerTakesEveryKeyAMenuCouldActOn() throws {
        let manager = makeManager("taken-first")
        for kind in [ShortcutWindowKind.library, .reader] {
            let window = makeShortcutWindow(kind)
            let responders: [NSResponder?] = [nil, NSTextView(), NSTableView()]
            for keyWindow in [window, makeShortcutSheet(on: window)] {
                let keys = manager.menuKeys(in: kind, front: KeyboardShortcutManager.windowKind(ofKeyWindow: keyWindow))
                let shown = ShortcutAction.allCases.filter { $0 != .restartSleepTimer && keys.keyEquivalent(for: $0) != nil }
                XCTAssertGreaterThan(shown.count, 5, "\(kind): too few keys to have checked anything")
                for action in shown {
                    let press = try ShortcutKeyPresses.keyPress(of: try XCTUnwrap(manager.bindingsFor(action).first))
                    for responder in responders {
                        XCTAssertTrue(
                            manager.handleKeyEvent(press, keyWindow: keyWindow, firstResponder: responder),
                            "\(action.rawValue) in \(kind)\(keyWindow === window ? "" : "'s sheet"), the keyboard in \(String(describing: responder))"
                        )
                    }
                }
            }
        }
    }

    // MARK: - Context Menus

    /// A context menu's items show their window's keys, once each, and follow
    /// a changed key, one pressed twice, a second key, and a removed one the
    /// next time the menu opens, though the row is not drawn again.
    func testAContextMenuShowsItsKeysAndFollowsEachChange() throws {
        let manager = makeManager("context-menu")
        let row = Text("A row")
            .frame(width: 200, height: 40)
            .contextMenu {
                Button("Edit") {}.menuKey(.toggleEditMode)
                Button("Up") {}.menuKey(.moveBookUp)
                Button("Select") {}.menuKey(nil)
            }
            .namesShortcutKeys(of: manager, in: .library)
        try withHostedView(row, size: NSSize(width: 200, height: 40), until: { ShownMenuKeys.contextMenu(in: $0) != nil }) { hosting in
            let others = ["Up (Shift + Command + Up Arrow)", "Select"]
            XCTAssertEqual(ShownMenuKeys.contextMenuItems(in: hosting), ["Edit [⌘E]"] + others)
            // What VoiceOver is given for each: its name, then the words of
            // its keys, once. AppKit gives it a key equivalent apart.
            XCTAssertEqual(
                ShownMenuKeys.contextMenu(in: hosting)?.items.map { $0.accessibilityLabel() },
                ["Edit", "Up, Shift + Command + Up Arrow", "Select"]
            )
            // The key shown is the one that acts, on every keyboard and in a
            // right-to-left language.
            let edit = try XCTUnwrap(ShownMenuKeys.contextMenu(in: hosting)?.items.first)
            XCTAssertFalse(edit.allowsAutomaticKeyEquivalentLocalization)
            XCTAssertFalse(edit.allowsAutomaticKeyEquivalentMirroring)

            let changes: [(keys: [KeyBinding], shown: String)] = [
                ([controlCommandR], "Edit [⌃⌘R]"),
                ([commandE.asDoublePress(true)], "Edit (Command + E twice)"),
                ([commandE, controlCommandR], "Edit (Command + E or Control + Command + R)"),
                ([], "Edit"),
                ([commandE], "Edit [⌘E]"),
            ]
            for (keys, shown) in changes {
                XCTAssertNil(manager.updateBindings(for: .toggleEditMode, to: keys))
                XCTAssertTrue(
                    waitUntil(timeout: 5) { ShownMenuKeys.contextMenuItems(in: hosting) == [shown] + others },
                    "the menu shows \(ShownMenuKeys.contextMenuItems(in: hosting)) in place of \(shown)"
                )
            }
        }
    }

    /// A dimmed item does nothing, so it names no key, neither one the Mac
    /// shows nor one said in words, whether the item or the whole menu is
    /// dimmed; the items beside it name theirs. It names its key as soon as it
    /// can be chosen.
    func testADimmedItemNamesNoKey() {
        let manager = makeManager("dimmed")
        let menu = DimmedMenu()
        let size = NSSize(width: 200, height: 40)
        let row = DimmedMenuRow(menu: menu, keys: manager.keys(in: .library))
            .frame(width: size.width, height: size.height)
            .namesShortcutKeys(of: manager, in: .library)
        withHostedView(row, size: size, until: { ShownMenuKeys.contextMenu(in: $0) != nil }) { hosting in
            let states: [(dims: DimmedMenu.Part, shown: [String])] = [
                (.items, ["Edit", "Up", "Down", "Info [⌘I]"]),
                (.nothing, ["Edit [⌘E]", "Up (Shift + Command + Up Arrow)", "Down (Shift + Command + Down Arrow)", "Info [⌘I]"]),
                (.everything, ["Edit", "Up", "Down", "Info"]),
            ]
            for (dims, shown) in states {
                menu.dims = dims
                XCTAssertTrue(
                    waitUntil(timeout: 5) { ShownMenuKeys.contextMenuItems(in: hosting) == shown },
                    "\(dims) dimmed, the menu shows \(ShownMenuKeys.contextMenuItems(in: hosting))"
                )
            }
        }
    }

    /// Choosing a menu's item does what its key does: it posts its command's
    /// own notification, once, whatever the item is titled. The items are the
    /// menu bar's, in a context menu, where a test can choose them.
    func testChoosingAnItemPostsItsCommand() throws {
        let keys = makeManager("choosing").keys(in: .library)
        let size = NSSize(width: 200, height: 40)
        let row = Text("A row")
            .frame(width: size.width, height: size.height)
            .contextMenu {
                ShortcutMenuItem(.toggleEditMode, keys: keys)
                ShortcutMenuItem(.moveBookUp, titled: "Up", keys: keys)
            }
        try withHostedView(row, size: size, until: { ShownMenuKeys.contextMenu(in: $0) != nil }) { hosting in
            XCTAssertEqual(ShownMenuKeys.contextMenuItems(in: hosting), ["Edit Mode [⌘E]", "Up (Shift + Command + Up Arrow)"])
            let menu = try XCTUnwrap(ShownMenuKeys.contextMenu(in: hosting))
            let posted = PostedShortcutActions(on: .default)
            for index in menu.items.indices {
                menu.performActionForItem(at: index)
            }
            let expected = [ShortcutAction.toggleEditMode, .moveBookUp].map(\.notificationName.rawValue)
            XCTAssertTrue(waitUntil(timeout: 5) { posted.names == expected }, "choosing them posted \(posted.names)")
        }
    }

    /// A book's row in the Library names the keys of its commands: its context
    /// menu each command's that a key runs, one the user just gave Add to
    /// Reading List included, and its VoiceOver actions the same keys after
    /// their names.
    func testABooksRowNamesTheKeysOfItsCommands() throws {
        let manager = makeManager("book-row")
        manager.updateBindings(for: .addToReadingList, to: [controlCommandR])
        let book = Book(title: "The Tactile Atlas", format: .txt, filePath: "/Users/reader/atlas.txt", md5Hash: "atlas")
        let size = NSSize(width: 440, height: 60)
        let row = LibraryBookListRow(
            book: book,
            isOpenInWindow: false,
            wpm: 200,
            defaultAudioSpeed: AudioSpeed.normal,
            isEditMode: false,
            isEditSelected: false,
            cloudState: nil,
            isKeptOnThisMac: false,
            targets: [book],
            cloudCommands: [],
            manualMoves: LibraryManualMoves(canMoveUp: true, canMoveDown: true),
            removalPreferences: RemovalPreferences(confirmsFirst: true, movesToTrash: true),
            livePosition: .inert,
            readingListCommands: ReadingListCommand.commands(for: [book], isSelection: false, inList: []),
            actions: LibraryBookRowActions(
                open: { _ in }, showInfo: { _ in }, select: { _ in }, toggleSelection: { _ in },
                moveToFolder: { _ in }, moveInManualOrder: { _, _ in }, performCloudCommand: { _ in }, remove: { _ in }
            )
        )
        .frame(width: size.width, height: size.height)
        .namesShortcutKeys(of: manager, in: .library)
        let label = BookRow(book: book).rowAccessibilityLabel

        try withHostedView(row, size: size, until: { hosting in
            ShownMenuKeys.contextMenu(in: hosting) != nil && !self.accessibilityElements(labelled: label, in: hosting).isEmpty
        }) { hosting in
            let items = ShownMenuKeys.contextMenuItems(in: hosting)
            XCTAssertEqual(items.filter { $0.hasSuffix("]") || $0.hasSuffix(")") }, [
                "Open (Return)",
                "Book Settings [⌘I]",
                "Move to Folder... [⇧⌘M]",
                "Add to Reading List [⌃⌘R]",
                "Move Up (Shift + Command + Up Arrow)",
                "Move Down (Shift + Command + Down Arrow)",
                "Remove from Library... (Command + Delete)",
            ])
            XCTAssertTrue(items.contains("Select"), "a command no key runs shows none: \(items)")
            let element = try XCTUnwrap(accessibilityElements(labelled: label, in: hosting).first, "\(label) was not drawn")
            XCTAssertEqual(element.accessibilityCustomActions().map(\.name), [
                "Move Up, Shift + Command + Up Arrow",
                "Move Down, Shift + Command + Down Arrow",
                "Add to Reading List, Control + Command + R",
            ])
        }
    }

    // MARK: - A Button's Hint

    /// A button's hint ends with the keys that run it, once, and VoiceOver,
    /// which reads a hint last, finds none of them in its name or its value
    /// (FR111). The hint follows a changed key, a second one and a removed one.
    /// It names none while the button is dimmed, and none for a command that no
    /// key runs.
    func testAButtonsHintEndsWithItsKeysAndFollowsEachChange() {
        let manager = makeManager("button-hint")
        let menu = DimmedMenu()
        menu.dims = .nothing
        let size = NSSize(width: 200, height: 80)
        let buttons = HintedButtons(menu: menu)
            .frame(width: size.width, height: size.height)
            .namesShortcutKeys(of: manager, in: .library)
        withHostedView(buttons, size: size, until: { !self.accessibilityElements(labelled: "Up", in: $0).isEmpty }) { hosting in
            /// What VoiceOver is given of each button now: name, value, hint.
            @MainActor func given() -> [[String]] {
                accessibleControls(in: hosting).filter { $0.role == .button }.map { [$0.label, $0.element.value, $0.hint] }
            }
            /// Fails unless Up comes to be hinted `hint`, and Select as ever.
            @MainActor func assertUp(_ hint: String, line: UInt = #line) {
                let expected = [["Up", "", hint], ["Select", "", "Selects it."]]
                XCTAssertTrue(waitUntil(timeout: 5) { given() == expected }, "VoiceOver is given \(given())", line: line)
            }
            assertUp("Moves it up. Shortcut: Shift + Command + Up Arrow.")
            let changes: [(keys: [KeyBinding], hint: String)] = [
                ([controlCommandR.asDoublePress(true)], "Moves it up. Shortcut: Control + Command + R twice."),
                ([shiftCommandUp, controlCommandR], "Moves it up. Shortcuts: Shift + Command + Up Arrow or Control + Command + R."),
                ([], "Moves it up."),
                ([controlCommandR], "Moves it up. Shortcut: Control + Command + R."),
            ]
            for (keys, hint) in changes {
                XCTAssertNil(manager.updateBindings(for: .moveBookUp, to: keys))
                assertUp(hint)
            }
            menu.dims = .items
            assertUp("Moves it up.")
            menu.dims = .nothing
            assertUp("Moves it up. Shortcut: Control + Command + R.")
        }
    }

    // MARK: - Which Key Runs a Row's Command

    /// Each of a row's commands is told the action whose keys run it on the
    /// selected row: the two moves, the reading list's two commands, Feed
    /// Settings…, which Book Settings' key opens on a feed, and a feed item's Open,
    /// Move to Library…, and, on its book's row, Delete Download, which is
    /// what Remove from Library does there. Every other command has none.
    func testEachRowCommandKnowsTheActionThatRunsIt() {
        XCTAssertEqual([LibraryManualMove.up, .down].map(\.shortcut), [.moveBookUp, .moveBookDown])

        let books = ["Atlas", "Almanac"].map { Book(title: $0, format: .txt, filePath: "/Users/reader/\($0).txt", md5Hash: $0) }
        let readingList = ReadingListCommand.commands(for: books, isSelection: true, inList: Set(books.suffix(1).map(\.id)))
        XCTAssertEqual(readingList.map(\.shortcut), [.addToReadingList, .removeFromReadingList])

        let feed = FeedAction.actions(for: UUID(), noun: .episode)
        XCTAssertEqual(feed.map(\.shortcut), feed.map { $0.command == .feedInfo ? .showBookInfo : nil })
        XCTAssertTrue(feed.contains { $0.command == .feedInfo })

        /// The keyed commands of a downloaded item's row, or its book's.
        func keyed(onBookRow: Bool) -> [FeedItemCommand: ShortcutAction] {
            let actions = FeedItemAction.actions(
                feedID: UUID(), itemID: "guid:1", itemTitle: "Item", state: .downloaded(bookID: UUID()),
                isPlayed: false, isArticle: false, onBookRow: onBookRow, canMoveToLibrary: true
            )
            return actions.reduce(into: [:]) { $0[$1.command] = $1.shortcut(onBookRow: onBookRow) }
        }
        XCTAssertEqual(keyed(onBookRow: true), [.moveToLibrary: .moveToLibrary, .deleteDownload: .removeFromLibrary])
        XCTAssertEqual(keyed(onBookRow: false), [.open: .openSelectedBook, .moveToLibrary: .moveToLibrary])
    }

    // MARK: - The App's Windows

    /// The app gives the Library window and the reader window the keys that
    /// act in them, for their context menus and VoiceOver actions to name.
    /// SwiftUI makes both windows where a test cannot host them, so this reads
    /// the app's source.
    func testTheAppGivesEachWindowItsKeys() throws {
        let app = try XCTUnwrap(try AppSourceFile.all().first { $0.path == "Platform/macOS/App/TextMouthApp.swift" })
        for kind in ["library", "reader"] {
            XCTAssertTrue(app.text.contains(".namesShortcutKeys(of: shortcutManager, in: .\(kind))"), kind)
        }
    }

    /// The iPhone's Library names the same keys in a row's VoiceOver actions
    /// as in its context menu, which `ShortcutKeyNamesUITests` reads: no test
    /// can list a row's actions there, so this reads the app's source.
    func testAnIPhoneRowsActionsNameTheKeysItsMenuShows() throws {
        let rows = try XCTUnwrap(try AppSourceFile.all().first { $0.path == "Platform/iOS/Views/Library/PhoneLibraryRowViews.swift" })
        XCTAssertTrue(rows.text.contains("Button(keys.title(command.title, naming: shortcut(of: command)))"))
        XCTAssertTrue(rows.text.contains("PhoneMenuItem(command.title, shortcut: shortcut(of: command)"))
    }

    /// The iPhone's buttons whose hints name their keys take them from their
    /// screen, and each is dimmed outside that hint, so a dimmed one names
    /// none: the audio editor's (FR111), New Recording's, and Add to
    /// Library's, which are never dimmed (B200). Only VoiceOver tells a test a
    /// hint there, in a run of `ShortcutKeyNamesUITests` sent by hand, so this
    /// reads the app's source.
    func testTheIPhonesScreensHintTheirButtonsWithTheirKeys() throws {
        let screens: [(file: String, hints: [String])] = [
            ("AudioEditor/PhoneAudioEditorView.swift", [
                ".accessibilityHint(button.hint, naming: button.action)\n        .disabled(!button.isEnabled)\n",
            ]),
            ("Recording/PhoneRecordSheet.swift", [
                ".accessibilityHint(primary.hint, naming: primary.action)\n            .disabled(!primary.isEnabled)\n",
                ".accessibilityHint(RecordingWording.stopHint(key: nil), naming: .recordingStop)\n            .disabled(!model.canStop)\n",
                ".accessibilityHint(RecordingWording.addMarkerHint, naming: .recordingAddMarker)\n            .disabled(!model.canAddMarker)\n",
            ]),
            ("Import/PhoneAddToLibrarySheet.swift", [".accessibilityHint(summary, naming: choice.action)\n"]),
        ]
        let sources = try AppSourceFile.all()
        for (file, hints) in screens {
            let screen = try XCTUnwrap(sources.first { $0.path == "Platform/iOS/Views/\(file)" }, file)
            for hint in hints {
                XCTAssertTrue(screen.text.contains(hint), "\(file) has no \(hint)")
            }
        }
    }

    // MARK: - Helpers

    /// A shortcut manager with the default keys, from a preferences store of
    /// the test's own, watching no key presses and posting where nothing
    /// listens.
    private func makeManager(_ label: String) -> KeyboardShortcutManager {
        KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("shortcut-keys-\(label)"),
            installsEventMonitor: false,
            notificationCenter: NotificationCenter()
        )
    }
}

// MARK: - Commands That Can Be Dimmed

/// Which items of `DimmedMenuRow`'s menu are dimmed now, or which of
/// `HintedButtons`.
private final class DimmedMenu: ObservableObject {
    /// What is dimmed: nothing, three items one by one, or the whole menu.
    enum Part {
        case nothing, items, everything
    }

    @Published var dims = Part.items
}

/// A row whose context menu has items of both kinds, the row's own and the
/// menu bar's, three of which `menu` dims, and one that only the whole menu
/// dims.
private struct DimmedMenuRow: View {
    @ObservedObject var menu: DimmedMenu
    /// The keys the menu bar's item is given.
    let keys: ShortcutKeys

    var body: some View {
        Text("A row").contextMenu {
            Group {
                Button("Edit") {}.menuKey(.toggleEditMode).disabled(menu.dims == .items)
                Button("Up") {}.menuKey(.moveBookUp).disabled(menu.dims == .items)
                ShortcutMenuItem(.moveBookDown, titled: "Down", keys: keys).disabled(menu.dims == .items)
                Button("Info") {}.menuKey(.showBookInfo)
            }
            .disabled(menu.dims == .everything)
        }
    }
}

/// Two buttons whose hints name their keys (`View.accessibilityHint(_:naming:)`):
/// Up, which `menu` dims with the items of its menu, and Select, which no key
/// runs.
private struct HintedButtons: View {
    @ObservedObject var menu: DimmedMenu

    var body: some View {
        VStack {
            Button("Up") {}.accessibilityHint("Moves it up.", naming: .moveBookUp).disabled(menu.dims == .items)
            Button("Select") {}.accessibilityHint("Selects it.", naming: nil)
        }
    }
}
