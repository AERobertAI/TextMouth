import AppKit
import SwiftUI
import XCTest
@testable import TextMouth

/// Each change to the library draws every Library window's list again, so
/// the list must cost little to draw again (PERF28): it reads its books
/// once per draw, its rows are equatable, so a change to one book redraws
/// one row and builds one context menu, and Move Up and Move Down follow
/// the order the list shows instead of sorting the folder for every row.
@MainActor
final class ViewsAndWindowsLibraryListTests: XCTestCase {

    // MARK: - Move Up and Move Down

    /// Move Up and Move Down, read from the list's own manual order, are
    /// offered exactly where moving the book is possible, in random folders
    /// with positions that repeat, are missing, or tie on the title, and at
    /// the root of Folders, whose manual order is the root's.
    func testMovesFollowTheManualOrderTheListShows() {
        var generator = SeededGenerator(state: 0x5EED_2028)
        for round in 0..<40 {
            let model = LibraryViewModel(initializeServices: false)
            model.library = Self.randomLibrary(using: &generator)
            for location in [
                LibraryLocation(category: .folders, folderPath: "Shelf"),
                LibraryLocation(category: .folders, folderPath: ""),
            ] {
                model.library.folderSortSettings[location.sortSettingsKey] = FolderSortSetting(sortField: .manual, sortAscending: true)
                let shown = model.displayedBooks(at: location)
                let folder = location.manualOrderFolder ?? ""
                let moves = LibraryManualMoves.moves(in: shown)
                XCTAssertEqual(Set(moves.keys), Set(shown.map(\.id)), "round \(round)")
                for book in shown {
                    let expected = LibraryManualMoves(
                        canMoveUp: ManualBookOrder.canMove(in: model.library, bookID: book.id, direction: -1, folderPath: folder),
                        canMoveDown: ManualBookOrder.canMove(in: model.library, bookID: book.id, direction: 1, folderPath: folder)
                    )
                    XCTAssertEqual(moves[book.id], expected, "round \(round), \(location.category), \(book.title)")
                }
            }
        }
    }

    /// The first book cannot move up, the last cannot move down, and a
    /// folder of one book offers neither move.
    func testEndsOfTheOrderOfferOneMoveOrNone() {
        let books = (0..<3).map { Book(title: "Book \($0)", format: .txt, filePath: "/nonexistent/\($0).txt", md5Hash: "\($0)") }
        let moves = LibraryManualMoves.moves(in: books)
        XCTAssertEqual(moves[books[0].id], LibraryManualMoves(canMoveUp: false, canMoveDown: true))
        XCTAssertEqual(moves[books[1].id], LibraryManualMoves(canMoveUp: true, canMoveDown: true))
        XCTAssertEqual(moves[books[2].id], LibraryManualMoves(canMoveUp: true, canMoveDown: false))

        let alone = LibraryManualMoves.moves(in: [books[0]])
        XCTAssertEqual(alone[books[0].id], LibraryManualMoves(canMoveUp: false, canMoveDown: false))
        XCTAssertEqual(alone[books[0].id]?.canMove, false)
    }

    // MARK: - Equatable Rows

    /// Two rows are equal when they show the same thing, whatever their
    /// actions, and differ when anything they show differs.
    func testRowsCompareWhatTheyShowAndNotTheirActions() {
        let book = Book(title: "Compared", format: .txt, filePath: "/nonexistent/compared.txt", md5Hash: "compared")
        let other = Book(title: "Other", format: .txt, filePath: "/nonexistent/other.txt", md5Hash: "other")
        let live = LiveReadingPosition.inert
        let row = Self.row(book, livePosition: live)

        XCTAssertEqual(row, Self.row(book, livePosition: live, actions: Self.otherActions))
        var renamed = book
        renamed.title = "Renamed"
        let differing: [(String, LibraryBookListRow)] = [
            ("book", Self.row(renamed, livePosition: live)),
            // The Leading articles setting shows the title inverted.
            ("shown title", Self.row(book, shownTitle: "Compared, The", livePosition: live)),
            ("open in a window", Self.row(book, isOpenInWindow: true, livePosition: live)),
            ("speed", Self.row(book, wpm: 250, livePosition: live)),
            // An audiobook's time left follows the default audiobook speed (FU33).
            ("default audio speed", Self.row(book, defaultAudioSpeed: 1.5, livePosition: live)),
            ("edit mode", Self.row(book, isEditMode: true, livePosition: live)),
            ("selected", Self.row(book, isEditSelected: true, livePosition: live)),
            ("cloud state", Self.row(book, cloudState: .inCloud, livePosition: live)),
            ("kept on this Mac", Self.row(book, isKeptOnThisMac: true, livePosition: live)),
            ("targets", Self.row(book, targets: [book, other], livePosition: live)),
            ("moves", Self.row(book, manualMoves: LibraryManualMoves(canMoveUp: true, canMoveDown: false), livePosition: live)),
            ("removal", Self.row(book, removal: RemovalPreferences(confirmsFirst: false, movesToTrash: false), livePosition: live)),
            ("live position", Self.row(book, livePosition: LiveReadingPosition())),
            ("in reading list", Self.row(book, livePosition: live, isInReadingList: true)),
            ("reading list commands", Self.row(
                book,
                livePosition: live,
                readingListCommands: ReadingListCommand.commands(for: [book], isSelection: false, inList: [])
            )),
        ]
        for (difference, changed) in differing {
            XCTAssertNotEqual(row, changed, difference)
        }
    }

    // MARK: - Drawing Again

    /// How long the Library list's own opening work is given. It was the 1.2 seconds after which the list asked
    /// VoiceOver to move to its first element; since B104 that element's arrival begins a turn after it appears
    /// (`InitialVoiceOverFocusModifier` on the element `LibraryFocusTarget.preferred` picks: here the time summary,
    /// as no book is the one last opened), so the wait is longer than it needs to be.
    private static let listOwnDelay: TimeInterval = 1.2

    /// A change to one book in a 134-book folder in manual order draws the
    /// list once, redraws the changed book's row alone, and leaves every
    /// other row as it was; a publish that changes nothing redraws no row.
    func testOneChangedBookRedrawsOneRow() throws {
        let model = LibraryViewModel(initializeServices: false)
        model.library = ViewsAndWindowsFixtures.shapedLibrary()
        let folder = ViewsAndWindowsFixtures.manualFolder
        let location = LibraryLocation(category: .folders, folderPath: folder)
        model.library.folderSortSettings[location.sortSettingsKey] = FolderSortSetting(sortField: .manual, sortAscending: true)
        // The first book in the folder's order, on screen at the top.
        let changing = try XCTUnwrap(model.displayedBooks(at: location).first?.id)
        let settings = SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false)
        let hosted = hostOffscreen(
            LibraryView(
                currentFolderPath: .constant(folder),
                category: .constant(.folders),
                showFileImporter: .constant(false),
                showTextInput: .constant(false),
                onOpenBook: { _ in }
            )
            .environmentObject(model)
            .environmentObject(settings)
        )
        defer { takeDown(hosted.window) }
        let watched = ["LibraryView.list", "LibraryBookListRow"]
        // The list's own opening work can draw it again whatever else happens: let it end first.
        settleUntilQuiet(hosted.hostingView, watching: watched, longerThan: Self.listOwnDelay)

        var offset = 1_000
        func changeTheBook() {
            offset += 1
            ViewsAndWindowsFixtures.move(changing, to: offset, in: model)
        }
        // Each change draws the list once and the changed row alone only once SwiftUI compares the
        // rows by their own ==, which a loaded runner can hold off past fixed warm-ups (Q54): so
        // change the book until three changes in a row draw so, then count.
        publishUntilSteady(of: watched, in: hosted.hostingView, isSteady: { runs in
            runs["LibraryView.list"] == 1 && runs["LibraryBookListRow", default: 0] <= 1
        }) { changeTheBook() }
        let publishes = 10
        // Counted one change at a time, the same publishes and flushes, so a failure says which change drew more.
        let eachChange = (0..<publishes).map { _ in
            bodyRuns(of: watched, in: hosted.hostingView, publishing: 1, warmUps: 0) { _ in changeTheBook() }
        }
        let listDraws = eachChange.map { $0["LibraryView.list", default: 0] }
        let rowDraws = eachChange.map { $0["LibraryBookListRow", default: 0] }
        XCTAssertEqual(listDraws.reduce(0, +), publishes,
                       "The list drew other than once per change (draws for each change: \(listDraws))")
        let rowsRedrawn = rowDraws.reduce(0, +)
        XCTAssertGreaterThan(rowsRedrawn, 0, "The changed book's row never drew again")
        XCTAssertLessThanOrEqual(rowsRedrawn, publishes,
                                 "Rows the change left alone drew again (rows drawn for each change: \(rowDraws))")

        // A publish that changes nothing draws the list, and no row once the rows compare by ==.
        publishUntilNoneDraws(of: ["LibraryBookListRow"], in: hosted.hostingView) { model.objectWillChange.send() }
        let republish = bodyRuns(of: watched, in: hosted.hostingView, publishing: publishes, warmUps: 0) { _ in
            model.objectWillChange.send()
        }
        XCTAssertEqual(republish["LibraryBookListRow"], 0, "A publish that changed nothing redrew rows")
    }

    /// A changed shortcut draws neither the list of a Library window nor any row of its 134 books again, and makes no
    /// row's context menu, whose items are made as it opens (FR22). What follows the change is what VoiceOver is given
    /// for the rows on screen: their actions are named again, with the new key, and no other row's are.
    ///
    /// The window's own view is hosted, as the app makes it, since what it hands its list decides how often the list is
    /// drawn: with a binding made of closures it was drawn for every change around it, of a shortcut or of the window in
    /// front (`LibraryWindowView.shownViewID`).
    func testAChangedShortcutRedrawsNoRow() {
        let model = LibraryViewModel(initializeServices: false)
        // A new window shows the top of Folders: here all the books, in manual order.
        model.library = Library(books: (0..<134).map { (number: Int) in
            Book(
                title: "Book \(number)", format: .epub, filePath: "/nonexistent/keys-\(number).epub",
                md5Hash: "keys-\(number)", manualSortOrder: number
            )
        }, folders: [])
        model.library.folderSortSettings[LibraryLocation(category: .folders, folderPath: "").sortSettingsKey] =
            FolderSortSetting(sortField: .manual, sortAscending: true)
        // From a preferences store of the test's own, watching no key presses and posting where nothing listens.
        let shortcuts = KeyboardShortcutManager(
            userDefaults: makeSandboxedPreferences("library-list-keys"),
            installsEventMonitor: false,
            notificationCenter: NotificationCenter()
        )
        let rowsBefore = ViewBodyCounter.count(of: "BookRow")
        let hosted = hostOffscreen(
            LibraryWindowView()
                .environmentObject(model)
                .environmentObject(SettingsViewModel(notificationCenter: NotificationCenter(), initializeServices: false))
                .environmentObject(LibraryWindowRouter())
                .namesShortcutKeys(of: shortcuts, in: .library)
        )
        defer { takeDown(hosted.window) }
        let drawn = ["LibraryView.list", "LibraryBookListRow", "BookRow", "MenuItemKeys"]
        settleUntilQuiet(hosted.hostingView, watching: drawn, longerThan: Self.listOwnDelay)
        XCTAssertGreaterThan(ViewBodyCounter.count(of: "BookRow"), rowsBefore, "No row was drawn, so none could be drawn again")

        var changes = 0
        /// Gives Move Up the other of two keys, Control-Command-R and
        /// Control-Command-Y; returns what its key is called.
        @discardableResult
        func changeTheShortcut() -> String {
            changes += 1
            let key = KeyBinding(key: changes.isMultiple(of: 2) ? "y" : "r", command: true, control: true)
            XCTAssertNil(shortcuts.updateBindings(for: .moveBookUp, to: [key]))
            return key.accessibleDisplayString
        }
        publishUntilNoneDraws(of: drawn, in: hosted.hostingView) { changeTheShortcut() }
        let namedBefore = ViewBodyCounter.count(of: "OfferedVoiceOverActions")
        let runs = bodyRuns(of: drawn, in: hosted.hostingView, publishing: 10, warmUps: 0) { _ in changeTheShortcut() }
        XCTAssertEqual(runs, Dictionary(uniqueKeysWithValues: drawn.map { ($0, 0) }), "A changed shortcut drew the list again")
        // Counted before anything reads the list: macOS 27.2 makes every row for a client that goes through them all, as the
        // looks below do, and each row made then names its actions anew.
        let named = ViewBodyCounter.count(of: "OfferedVoiceOverActions") - namedBefore
        XCTAssertLessThan(named, 10 * 134 / 2, "Rows off the screen named their actions again")

        /// Fails unless VoiceOver comes to be given `key` after Move Up on
        /// every row on screen that offers it.
        func assertMoveUpNames(_ key: String, line: UInt = #line) {
            /// Move Up's names now, as an assistive app is given them.
            func names() -> Set<String> {
                let actions = clientElements(in: hosted.hostingView).flatMap { $0.accessibilityCustomActions().map(\.name) }
                return Set(actions.filter { $0.hasPrefix(LibraryManualMove.up.title) })
            }
            let expected: Set<String> = ["\(LibraryManualMove.up.title), \(key)"]
            XCTAssertTrue(waitUntil(timeout: 10) { names() == expected }, "\(names()) in place of \(expected)", line: line)
        }
        assertMoveUpNames(changeTheShortcut())
        assertMoveUpNames(changeTheShortcut())
    }

    // MARK: - Fixtures

    /// Actions that do nothing, for rows that are only compared.
    private static let noActions = LibraryBookRowActions(
        open: { _ in }, showInfo: { _ in }, select: { _ in }, toggleSelection: { _ in },
        moveToFolder: { _ in }, moveInManualOrder: { _, _ in }, performCloudCommand: { _ in }, remove: { _ in }
    )

    /// Other actions that do nothing, which a row must not compare.
    private static let otherActions = LibraryBookRowActions(
        open: { _ in }, showInfo: { _ in }, select: { _ in }, toggleSelection: { _ in },
        moveToFolder: { _ in }, moveInManualOrder: { _, _ in }, performCloudCommand: { _ in }, remove: { _ in }
    )

    /// A row for `book` with the given inputs, the defaults a plain row has.
    private static func row(
        _ book: Book,
        shownTitle: String? = nil,
        isOpenInWindow: Bool = false,
        wpm: Double = 200,
        defaultAudioSpeed: Double = AudioSpeed.normal,
        isEditMode: Bool = false,
        isEditSelected: Bool = false,
        cloudState: BookCloudState? = nil,
        isKeptOnThisMac: Bool = false,
        targets: [Book]? = nil,
        manualMoves: LibraryManualMoves? = nil,
        removal: RemovalPreferences = RemovalPreferences(confirmsFirst: true, movesToTrash: true),
        livePosition: LiveReadingPosition,
        isInReadingList: Bool = false,
        readingListCommands: [ReadingListCommand] = [],
        actions: LibraryBookRowActions = noActions
    ) -> LibraryBookListRow {
        LibraryBookListRow(
            book: book,
            shownTitle: shownTitle,
            isOpenInWindow: isOpenInWindow,
            wpm: wpm,
            defaultAudioSpeed: defaultAudioSpeed,
            isEditMode: isEditMode,
            isEditSelected: isEditSelected,
            cloudState: cloudState,
            isKeptOnThisMac: isKeptOnThisMac,
            targets: targets ?? [book],
            cloudCommands: [],
            manualMoves: manualMoves,
            removalPreferences: removal,
            livePosition: livePosition,
            isInReadingList: isInReadingList,
            readingListCommands: readingListCommands,
            actions: actions
        )
    }

    /// A library of 1 to 30 books, each in "Shelf" or at the root, with a
    /// manual position that is often repeated or missing and a title that
    /// often ties, so the order falls back on titles and IDs.
    private static func randomLibrary(using generator: inout SeededGenerator) -> Library {
        let count = Int.random(in: 1...30, using: &generator)
        let books = (0..<count).map { number in
            Book(
                title: "Title \(Int.random(in: 0...4, using: &generator))",
                format: .txt,
                filePath: "/nonexistent/random-\(number).txt",
                md5Hash: "random-\(number)",
                folderPath: Bool.random(using: &generator) ? "Shelf" : "",
                manualSortOrder: Int.random(in: 0...3, using: &generator) == 0 ? nil : Int.random(in: 0...6, using: &generator)
            )
        }
        return Library(books: books, folders: [BookFolder(name: "Shelf")])
    }
}
