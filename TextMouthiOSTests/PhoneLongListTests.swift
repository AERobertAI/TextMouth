import SwiftUI
import UIKit
import XCTest
@testable import TextMouth

/// Headings and Bookmarks of the iPhone app in a book that has thousands of them (B221).
@MainActor
final class PhoneLongListTests: XCTestCase {
    /// The most seconds a sheet may take to show its row, on a busy simulator too.
    private static let patience: TimeInterval = 30

    /// A list whose rows are all one kind of view, known by its `ForEach`, makes those near the screen as it opens. While the
    /// mark for VoiceOver made one row another kind of view, a list made each of its rows, twice, and an `.id` on the row did
    /// the same. The marked row still says that the list shows it, which VoiceOver's landing waits for.
    func testALongListMakesOnlyTheRowsNearTheScreen() throws {
        let count = 3_000, target = 1_500
        let landing = VoiceOverLandingRow()
        var made = 0
        /// A row with the sheets' mark on it, counted.
        @MainActor func row(_ index: Int) -> some View {
            made += 1
            return Button("Row \(index)") {}.voiceOverLandingRow(landing, isTarget: index == target)
        }
        let list = ScrollViewReader { proxy in
            List { ForEach(0..<count, id: \.self) { row($0) } }
                .onAppear { DispatchQueue.main.async { proxy.scrollTo(target, anchor: .center) } }
        }
        let window = try phoneWindow(showing: list)
        defer { window.isHidden = true }
        XCTAssertTrue(eventually(within: Self.patience) { landing.isShown }, "The list never showed the marked row")
        XCTAssertLessThan(made, count / 2, "The list made \(made) rows as it opened, of its \(count)")
    }

    /// The Library's rows are of five kinds and come in sections; a list still makes only those near the screen as it opens
    /// (FU103), and a row far down is still reached by the identity that VoiceOver's returns and the rotors use.
    func testTheLibrarysRowsAreMadeOnlyNearTheScreen() throws {
        let count = 3_000, target = 2_000
        let values = (0..<count).map { index in
            let id: PhoneRowID = index % 3 == 0 ? .folder(UUID()) : (index % 3 == 1 ? .book(UUID()) : .feed(UUID()))
            return PhoneRowValue(id: id, label: "Row \(index)", title: "Row \(index)", detail: nil, commands: [])
        }
        let sections = [
            PhoneLibrarySection(id: "a", header: "A", indexLabel: "A", rows: Array(values.prefix(1_000))),
            PhoneLibrarySection(id: "b", header: "B", indexLabel: "B", rows: Array(values.dropFirst(1_000)))
        ]
        var made = 0
        /// The row of the kind's own view, counted.
        @MainActor func row(_ value: PhoneRowValue) -> some View {
            made += 1
            return Group {
                switch value.id {
                case .book: PhoneBookRow(value: value, selected: nil, selectionCount: nil, open: {}, perform: { _ in }).equatable()
                case .folder: PhoneFolderRow(value: value, editing: false, open: {}, perform: { _ in }).equatable()
                default: PhoneNoteRow(value: value)
                }
            }
        }
        var scroller: ScrollViewProxy?
        let list = ScrollViewReader { proxy in
            List { PhoneLibraryRowSections(sections: sections, highlighted: nil) { row($0) } }
                .onAppear { scroller = proxy }
        }
        let window = try phoneWindow(showing: list)
        defer { window.isHidden = true }
        XCTAssertTrue(eventually(within: Self.patience) { scroller != nil && made > 0 }, "The list never appeared")
        XCTAssertLessThan(made, count / 2, "The list made \(made) rows as it opened, of its \(count)")
        scroller?.scrollTo(values[target].focusID, anchor: .center)
        let path = IndexPath(item: target - 1_000, section: 1)
        XCTAssertTrue(eventually(within: Self.patience) { shows(path, in: window) }, "The list didn't reach the row by its identity")
    }

    /// The Library itself gains one progress row during a launch update.
    /// Leaving Settings closed must not keep that progress out of reach.
    func testTheLibraryShowsAndClearsTheLaunchTextProgress() throws {
        let library = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Index")])
        let model = try makeModel(over: library)
        let location = LibraryLocation(category: .folders, folderPath: "")
        let window = try phoneWindow(showing: NavigationStack { PhoneLibraryView(model: model, location: location) })
        defer { window.isHidden = true }

        /// Count every section, independent of the current view and its headings.
        func rows() -> Int {
            guard let list = collection(in: window) else { return 0 }
            return (0..<list.numberOfSections).reduce(0) { $0 + list.numberOfItems(inSection: $1) }
        }
        settle(window, passes: 10, of: 0.1) { rows() > 0 }
        let idle = rows()
        XCTAssertGreaterThan(idle, 0)
        library.textExtraction.begin("Updating text cache", total: 2)
        let shown = eventually(within: Self.patience) { rows() == idle + 1 }
        XCTAssertTrue(shown, "Expected one progress row above \(idle) library rows, found \(rows())")
        library.textExtraction.advance()
        library.textExtraction.end()
        XCTAssertTrue(eventually(within: Self.patience) { rows() == idle }, "The progress row stayed after the batch ended")
    }

    /// A folder shown for one of its rows, as the folder of a book whose audio editor has closed (FU28), opens with that row
    /// on screen, however far down it is: VoiceOver can't be sent to one below it. The wish is taken once.
    func testAFolderOpensAtTheRowItIsShownFor() throws {
        let books = (0..<400).map { PhoneLibraryFixture.book(String(format: "Harbour %03d", $0), in: "Shelf", opened: false) }
        let library = PhoneLibraryFixture.model(books: books, folders: [BookFolder(name: "Shelf")])
        let model = try makeModel(over: library)
        let location = LibraryLocation(category: .folders, folderPath: "Shelf")
        let wanted = PhoneRowID.book(books[300].id)
        let item = try XCTUnwrap(PhoneLibraryFixture.rows(of: library, at: location).rowIDs.firstIndex(of: wanted))
        model.path = [.folder(path: "Shelf")]
        model.pendingRowFocus = wanted
        let window = try phoneWindow(showing: NavigationStack { PhoneLibraryView(model: model, location: location) })
        defer { window.isHidden = true }
        let isShown = eventually(within: Self.patience) {
            // The books stand in one section, whose place depends on what the list shows above them.
            guard let list = collection(in: window),
                  let section = (0..<list.numberOfSections).first(where: { list.numberOfItems(inSection: $0) == books.count })
            else { return false }
            return list.indexPathsForVisibleItems.contains(IndexPath(item: item, section: section))
        }
        XCTAssertTrue(isShown, "The folder opened away from the row it was shown for")
        XCTAssertNil(model.pendingRowFocus)
    }

    /// Closing an editor opened from Continue inside a folder must also reach a book filed at the top (FU28).
    /// Mount only the departing folder so the request can be read before the Library takes it.
    func testClosingTheEditorPopsTheFolderForABookAtTheTop() throws {
        let book = PhoneLibraryFixture.book("Pilot")
        let library = PhoneLibraryFixture.model(books: [book], folders: [BookFolder(name: "Shelf")])
        let model = try makeModel(over: library)
        model.path = [.folder(path: "Shelf")]
        let location = LibraryLocation(category: .folders, folderPath: "Shelf")
        let window = try phoneWindow(showing: NavigationStack { PhoneLibraryView(model: model, location: location) })
        defer { window.isHidden = true }
        XCTAssertTrue(eventually(within: Self.patience) { (collection(in: window)?.numberOfSections ?? 0) > 0 })

        PhoneAudioEditorHub.shared.closedBooks.send(book.id)
        XCTAssertEqual(model.path, [])
        XCTAssertEqual(model.pendingRowFocus, .book(book.id))
    }

    /// `library`, which holds a book Pilot, in a window of its own, and its keys, which act on Pilot's row. It opens on All
    /// Folders, the first view it offers, whatever its `location` said.
    private func keysOnPilot(in library: LibraryViewModel) throws -> (window: MagicTapWindow, keys: PhoneShortcutHost) {
        let model = try makeModel(over: library)
        let location = LibraryLocation(category: .folders, folderPath: "")
        let window = try keyWindow(showing: UIHostingController(rootView: NavigationStack {
            PhoneLibraryView(model: model, location: location)
        }))
        XCTAssertTrue(eventually(within: Self.patience) { window.shortcutHosts.anyObject?.acceptsKeys == true }, "The Library took no keys")
        let keys = try XCTUnwrap(window.shortcutHosts.anyObject)
        XCTAssertEqual(keys.shortcuts?.typeTitle?("p"), true, "The Library found no title")
        return (window, keys)
    }

    /// A key for a command that its row doesn't offer says why, as on the Mac: Move Book Up where the listener arranges no order,
    /// and those for a book of the reading list, of a feed or of the web. Each press ended in silence.
    func testTheKeysOfCommandsThatARowDoesNotOfferSayWhy() throws {
        let library = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Pilot")])
        let keys = try keysOnPilot(in: library).keys
        let poster = VoiceOverAnnouncer.poster, schedule = PhoneAnnouncer.schedule
        defer { (VoiceOverAnnouncer.poster, PhoneAnnouncer.schedule) = (poster, schedule) }
        var said: [String] = []
        VoiceOverAnnouncer.poster = { announcement, _ in said.append(announcement.message) }
        PhoneAnnouncer.schedule = { _, work in work() }
        let reasons: [(ShortcutAction, String)] = [
            (.moveBookUp, ManualBookOrder.noArrangedOrderAnnouncement(at: LibraryLocation(category: .folders, folderPath: ""))),
            (.removeFromReadingList, ReadingListWording.removeRefusal(selected: ["Pilot"])),
            (.moveToLibrary, FeedWording.nothingToMoveToLibrary),
            (.reloadFromWeb, WebSourceWording.notFromWeb)
        ]
        for (command, reason) in reasons {
            said = []
            let press = try XCTUnwrap(keys.shortcuts?.handler(command), "\(command.rawValue) does nothing")
            press()
            XCTAssertEqual(said, [reason], command.rawValue)
        }
    }

    /// Another device can delete the book whose Book Settings is open. The sheet stays, with its rows and Done: it stood empty,
    /// with nothing for VoiceOver to read and no button to close it.
    func testBookSettingsKeepsItsRowsWhenItsBookIsDeletedElsewhere() throws {
        let library = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Pilot"), PhoneLibraryFixture.book("Tides")])
        let (window, keys) = try keysOnPilot(in: library)
        XCTAssertTrue(keys.press(KeyBinding(key: "i", command: true), at: 1), "Pilot has no Book Settings")
        /// The rows of the sheet in front, or nil while it has no list.
        func rows() -> Int? {
            guard let sheet = window.rootViewController?.presentedViewController?.viewIfLoaded else { return nil }
            return collection(in: sheet).map { list in (0..<list.numberOfSections).reduce(0) { $0 + list.numberOfItems(inSection: $1) } }
        }
        XCTAssertTrue(eventually(within: Self.patience) { (rows() ?? 0) > 0 }, "Book Settings never opened")

        library.library.books.removeFirst()
        settle(window, passes: 5, of: 0.2)
        XCTAssertGreaterThan(rows() ?? 0, 0, "Book Settings stood empty")
    }

    /// The Library's search and the podcast directory's look for a name as it is typed. The keyboard's correction, which comes
    /// with the Search key too, made another of one it doesn't know, so that nothing was found.
    func testTheKeyboardCorrectsNoSearch() throws {
        let library = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Index")])
        let model = try makeModel(over: library)
        let location = LibraryLocation(category: .folders, folderPath: "")
        let libraryWindow = try phoneWindow(showing: NavigationStack { PhoneLibraryView(model: model, location: location) })
        defer { libraryWindow.isHidden = true }
        let addFeed = PhoneAddFeedSheet(
            model: AddFeedModel(center: .shared, parentPath: "", announce: { _ in }), library: library, feedFolders: .shared,
            onSubscribed: { _ in }, onCancel: {}
        )
        let feedWindow = try phoneWindow(showing: addFeed)
        defer { feedWindow.isHidden = true }
        /// The text fields of `window`, once SwiftUI has made them.
        func fields(in window: UIWindow) -> [UITextField] { views(in: window) { $0 is UITextField }.compactMap { $0 as? UITextField } }
        // The Library has its search field alone; Add Feed has the address and the search.
        for (window, count) in [(libraryWindow, 1), (feedWindow, 2)] {
            XCTAssertTrue(eventually(within: Self.patience) {
                let found = fields(in: window)
                return found.count == count && found.allSatisfy { $0.autocorrectionType == .no }
            }, "Of \(count) fields: \(fields(in: window).map(\.autocorrectionType.rawValue))")
        }
    }

    /// Among thousands of rows, Headings opens at the current heading and Bookmarks at the bookmark at the place being read. The
    /// row must be on screen when VoiceOver is asked for it, since VoiceOver can't be sent to one below it.
    func testHeadingsAndBookmarksOpenAtTheirPlace() throws {
        let saved = VoiceOverLanding.voiceOverRuns
        defer {
            VoiceOverLanding.shared.listenerActed()
            VoiceOverLanding.voiceOverRuns = saved
        }
        VoiceOverLanding.voiceOverRuns = { true }
        let place = 500
        let reader = makeLongBookReader(openAt: place, bookmarks: 1_000)
        defer { reader.close() }
        let farewell = PhoneSheetFarewell()
        // Headings has its filters in a section above the headings.
        let sheets = [
            ("Headings", IndexPath(item: place, section: 1), AnyView(PhoneHeadingsSheet(reader: reader, farewell: farewell) {})),
            ("Bookmarks", IndexPath(item: place, section: 0), AnyView(PhoneBookmarksSheet(reader: reader, farewell: farewell) {}))
        ]
        for (name, path, sheet) in sheets {
            let window = try phoneWindow(showing: sheet)
            defer { window.isHidden = true }
            XCTAssertTrue(eventually(within: Self.patience) { shows(path, in: window) }, "\(name) opened away from its place")
        }
    }

    /// Control-C, the key of Current Heading, brings the list to the heading being read, where the book has got to since the sheet
    /// opened (FR119, FR120). C alone and the reader's own keys do nothing under the sheet (B229).
    func testCurrentHeadingReturnsToTheHeadingBeingRead() throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let former = scene.keyWindow
        let window = MagicTapWindow(windowScene: scene)
        let reader = makeLongBookReader(openAt: 500)
        window.rootViewController = UIHostingController(rootView: PhoneHeadingsSheet(reader: reader, farewell: PhoneSheetFarewell()) {})
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            former?.makeKey()
            reader.close()
        }
        let opened = eventually(within: Self.patience) {
            window.shortcutHosts.anyObject?.acceptsKeys == true && shows(IndexPath(item: 500, section: 1), in: window)
        }
        XCTAssertTrue(opened, "The sheet takes no keys, or opened away from its place")
        let heading = reader.headings[1_720]
        reader.navigateToHeading(heading)
        // The sheet goes by the place that the reader shows, which follows a jump a moment later (`playbackUIRefreshInterval`).
        let shown = eventually(within: Self.patience) { PhoneHeadingsModel(reader: reader).currentHeadingID == heading.id }
        XCTAssertTrue(shown, "The reader never showed the heading it went to")
        let sheet = try XCTUnwrap(window.shortcutHosts.anyObject)
        for (time, key) in ["space", "k", "l", "c"].enumerated() {
            XCTAssertFalse(sheet.press(KeyBinding(key: key), at: Double(time + 1)), "The sheet took \(key)")
        }
        XCTAssertTrue(sheet.press(KeyBinding(key: "c", control: true), at: 10))
        XCTAssertTrue(eventually(within: Self.patience) { shows(IndexPath(item: 1_720, section: 1), in: window) }, "The list didn't come along")
    }

    /// Whether the list in `window` shows the whole row at `path` between the title and the bottom of the screen.
    private func shows(_ path: IndexPath, in window: UIWindow) -> Bool {
        guard let list = collection(in: window), let row = list.cellForItem(at: path) else { return false }
        return list.bounds.inset(by: list.adjustedContentInset).contains(row.frame)
    }
}

extension XCTestCase {
    /// The app's model over `library`, with settings, sounds and a session of the test's own.
    @MainActor
    func makeModel(over library: LibraryViewModel) throws -> PhoneAppModel {
        let preferences = makeSandboxedPreferences("phone-model")
        let config = makeConfigService(fileURL: try makeSandboxDirectory("Phone Model").appendingPathComponent("config.json"))
        let settings = SettingsViewModel(
            notificationCenter: NotificationCenter(), initializeServices: false, userDefaults: preferences
        )
        let sounds = SoundEffectService(preferences: preferences, player: SilentSoundEffectPlayer())
        let session = PhoneSession(
            library: library, settings: settings, soundEffects: sounds, notificationCenter: NotificationCenter(),
            preferences: preferences, config: config
        )
        return PhoneAppModel(library: library, settings: settings, soundEffects: sounds, session: session, config: config)
    }
}
