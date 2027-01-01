import Combine
import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// Small libraries for the iPhone Library's tests, held in memory: nothing is
/// read from or written to a disk, and no book is ever opened.
@MainActor
enum PhoneLibraryFixture {
    /// A book of `title` in `folder`, with `percent` of its text read when
    /// given, so its row says progress and time left.
    static func book(
        _ title: String,
        by author: String = "Odile Halvorsen",
        in folder: String = "",
        percent: Int? = nil,
        opened: Bool = true,
        order: Int? = nil
    ) -> Book {
        Book(
            title: title,
            author: author,
            format: .txt,
            filePath: "/nonexistent/\(title).txt",
            md5Hash: "hash-\(title)",
            folderPath: folder,
            lastOpened: opened ? Date(timeIntervalSince1970: 50_000) : nil,
            readingPosition: percent.map { ReadingPosition(characterOffset: $0 * 100, globalCharacterOffset: $0 * 100) },
            totalWordCount: 2_000,
            totalCharacterCount: 10_000,
            manualSortOrder: order
        )
    }

    /// A library model of `books` and `folders`, with no services running.
    static func model(books: [Book], folders: [BookFolder] = [], readingList: [UUID] = []) -> LibraryViewModel {
        let model = LibraryViewModel(initializeServices: false)
        model.library = Library(books: books, folders: folders, readingList: ReadingList(bookIDs: readingList))
        return model
    }

    /// The removal preferences of a phone: ask first, and delete for good.
    static let phoneRemoval = RemovalPreferences(confirmsFirst: true, movesToTrash: false)

    /// The rows of `model` at `location`, with the open book told by
    /// `listening`, and `reach` the book in reach. `defaultAudioSpeed` reads
    /// the speed an audiobook with none of its own plays at, at each build.
    /// Which books are transcribed comes from `transcribedBooks`, a store of
    /// the test's own unless given, never the app's. The books' cloud states
    /// are the app's unless `cloudStates` gives others.
    static func rows(
        of model: LibraryViewModel,
        at location: LibraryLocation = LibraryLocation(category: .folders, folderPath: ""),
        defaultAudioSpeed: @escaping @MainActor () -> Double = { AudioSpeed.normal },
        listening: CurrentValueSubject<PhoneLibraryListening, Never> = CurrentValueSubject(.nothingOpen),
        reach: @escaping @MainActor () -> Book? = { nil },
        transcribedBooks: TranscribedBooks = TranscribedBooks(),
        cloudStates: BookCloudStates = .shared
    ) -> PhoneLibraryRows {
        PhoneLibraryRows(
            library: model,
            location: location,
            wordsPerMinute: { 200 },
            defaultAudioSpeed: defaultAudioSpeed,
            removalPreferences: { phoneRemoval },
            bookInReach: reach,
            listening: listening.eraseToAnyPublisher(),
            transcribedBooks: transcribedBooks,
            cloudStates: cloudStates
        )
    }

    /// An audiobook of `title`, in a package of its own, as a transcription needs.
    static func audiobook(_ title: String) -> Book {
        Book(
            title: title,
            format: .audio,
            filePath: "/nonexistent/\(title).m4b",
            md5Hash: "hash-\(title)",
            tmbDirectoryName: "\(title).tmb"
        )
    }
}

/// `PhoneLibraryRows`: the iPhone Library's list as values, whose words never
/// change under a listener while a book plays (the engineering review's F11).
@MainActor
final class PhoneLibraryRowsTests: XCTestCase {
    /// With the setting on (FR121), an audiobook's row says its narrator
    /// right after the author, and shows it, and a narrator changed while the
    /// list is open reaches the row. With it off, and for any other book, the
    /// row is as it was.
    func testAnAudiobookRowNamesItsNarratorOnlyWhenAskedTo() async throws {
        preservePreferences([LibraryRowPreferences.showsNarrator.key])
        let preferences = TextMouthRuntime.current.preferences
        LibraryRowPreferences.showsNarrator.write(false, to: preferences)
        var audio = PhoneLibraryFixture.audiobook("Tides")
        audio.details[.narrator] = "Ines Okafor"
        var text = PhoneLibraryFixture.book("Pages")
        text.details[.narrator] = "Ines Okafor"
        var silent = PhoneLibraryFixture.audiobook("Quiet")
        silent.details[.narrator] = ""
        let without = [audio, text, silent].map { BookRow(book: $0).rowAccessibilityLabel }
        XCTAssertFalse(without.joined().contains("Narrated by"))

        let named = BookRow(book: audio, showsNarrator: true).rowAccessibilityLabel
        XCTAssertTrue(named.hasPrefix("Tides, by \(Book.displayAuthor(audio.author)), Narrated by Ines Okafor, "), named)
        XCTAssertEqual([text, silent].map { BookRow(book: $0, showsNarrator: true).rowAccessibilityLabel }, Array(without.dropFirst()))

        LibraryRowPreferences.showsNarrator.write(true, to: preferences)
        let model = PhoneLibraryFixture.model(books: [audio])
        let rows = PhoneLibraryFixture.rows(of: model)
        let row = try XCTUnwrap(rows.row(.book(audio.id)))
        XCTAssertEqual(row.label, named)
        XCTAssertEqual(row.detail?.contains("Narrated by Ines Okafor"), true, row.detail ?? "")

        model.library.books[0].details[.narrator] = "Ute Halvorsen"
        let followed = await eventually(timeout: 2) { rows.row(.book(audio.id))?.label.contains("Narrated by Ute Halvorsen") == true }
        XCTAssertTrue(followed, "A changed narrator did not reach the row")
    }

    /// A protected book's row shows "Locked", which its label already says (FU10).
    func testAProtectedBookShowsItIsLocked() throws {
        let book = Book(title: "Sealed", format: .pdf, filePath: try makeLockedPDF().path, md5Hash: "sealed")
        // The launch's look, which the list's words come from.
        XCTAssertNotNil(book.protectionScheme)
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(books: [book]))

        let row = try XCTUnwrap(rows.row(.book(book.id)))
        XCTAssertEqual(row.detail?.contains(ProtectionWording.lockedState), true, row.detail ?? "")
        XCTAssertTrue(row.label.contains(ProtectionWording.lockedState), row.label)
    }

    /// A folder renamed while its screen is open, as a sync renames one,
    /// keeps the screen on it: its books stay listed and Folder Settings
    /// stays offered (FU71).
    func testAFolderScreenFollowsARename() throws {
        let folder = BookFolder(name: "Talks")
        let model = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Harbor Notes", in: "Talks")], folders: [folder])
        let rows = PhoneLibraryFixture.rows(of: model, at: LibraryLocation(category: .folders, folderPath: "Talks"))
        let listed = rows.rowIDs

        var renamed = model.library
        renamed.folders[0].name = "Lectures"
        renamed.books[0].folderPath = "Lectures"
        model.library = renamed
        rows.rebuild()

        XCTAssertEqual(rows.location.folderPath, "Lectures")
        XCTAssertEqual(rows.rowIDs, listed)
        XCTAssertNotNil(rows.settingsTarget())
    }

    /// Back returns to an existing screen. Its location has no didSet
    /// when the child goes away, but its Search Library button is current.
    func testSearchLibraryUsesTheParentAfterLeavingASubfolder() {
        let model = PhoneLibraryFixture.model(books: [])
        let parent = PhoneLibraryFixture.rows(of: model, at: LibraryLocation(category: .folders, folderPath: "Talks"))
        let child = PhoneLibraryFixture.rows(of: model, at: LibraryLocation(category: .folders, folderPath: "Talks/June"))
        child.prepareLibrarySearch()
        XCTAssertEqual(model.librarySearchSource.shownPlace()?.name, "June")
        parent.prepareLibrarySearch()
        XCTAssertEqual(model.librarySearchSource.shownPlace()?.name, "Talks")
    }

    // MARK: - A Book's Row

    /// The envelope on each platform has a spoken equivalent in the label.
    func testEmailRowNamesItsFormat() throws {
        var message = PhoneLibraryFixture.book("Desk")
        message.format = .email
        let model = PhoneLibraryFixture.model(books: [message])
        let rows = PhoneLibraryFixture.rows(of: model)
        let row = try XCTUnwrap(rows.row(.book(message.id)))
        XCTAssertEqual(row.formatSymbol, "envelope")
        XCTAssertEqual(row.formatSymbol, BookRow(book: message).formatSymbol)
        XCTAssertTrue(row.label.contains("Email"), row.label)
    }

    /// A book's row says exactly what the Mac's row says, title first.
    func testABookRowSaysExactlyTheMacsLabel() throws {
        let book = PhoneLibraryFixture.book("Middlemarch", by: "George Eliot", percent: 42)
        let model = PhoneLibraryFixture.model(books: [book], readingList: [book.id])
        let rows = PhoneLibraryFixture.rows(of: model)

        let row = try XCTUnwrap(rows.sections.flatMap(\.rows).first { $0.id == .book(book.id) })
        let mac = BookRow(book: book, isOpenInWindow: false, wpm: 200, isInReadingList: true).rowAccessibilityLabel
        XCTAssertEqual(row.label, mac)
        XCTAssertTrue(row.label.hasPrefix("Middlemarch, by George Eliot, In reading list, 42 percent"), row.label)
        XCTAssertEqual(row.title, "Middlemarch")
        XCTAssertEqual(row.detail, "George Eliot, 42%")
        XCTAssertEqual(row.kind, .book)
    }

    /// In the Reading List, where every book is in it, a row doesn't say so,
    /// as on the Mac.
    func testAReadingListRowLeavesOutInReadingList() throws {
        let book = PhoneLibraryFixture.book("Middlemarch")
        let model = PhoneLibraryFixture.model(books: [book], readingList: [book.id])
        let rows = PhoneLibraryFixture.rows(of: model, at: LibraryLocation(category: .readingList, folderPath: ""))

        let row = try XCTUnwrap(rows.sections.flatMap(\.rows).first)
        XCTAssertFalse(row.label.contains(ReadingListWording.inReadingListNote), row.label)
        XCTAssertEqual(row.commands.map(\.action), [.bookInfo, .removeFromReadingList, .moveToFolder, .export, .setPassword, .remove])
    }

    // MARK: - What Republishes

    /// A checkpoint, which moves a reading position alone, publishes nothing:
    /// the row keeps the words it had.
    func testACheckpointLeavesTheRowsAsTheyWere() throws {
        let book = PhoneLibraryFixture.book("Middlemarch", percent: 10)
        let model = PhoneLibraryFixture.model(books: [book])
        let rows = PhoneLibraryFixture.rows(of: model)
        let before = rows.sections
        let builds = rows.buildCount
        var published = 0
        let subscription = rows.$sections.dropFirst().sink { _ in published += 1 }

        model.library.updateReadingPosition(bookID: book.id, position: ReadingPosition(characterOffset: 9_000))
        drainMainQueue()

        XCTAssertEqual(rows.buildCount, builds, "A checkpoint built the rows again")
        XCTAssertEqual(published, 0)
        XCTAssertEqual(rows.sections, before)
        subscription.cancel()
    }

    /// A title changed is a change of the list, and its row says it.
    func testARenamedBookRepublishes() throws {
        let book = PhoneLibraryFixture.book("Middlemarch")
        let model = PhoneLibraryFixture.model(books: [book])
        let rows = PhoneLibraryFixture.rows(of: model)
        let builds = rows.buildCount

        let index = try XCTUnwrap(model.library.books.firstIndex { $0.id == book.id })
        model.library.books[index].title = "Daniel Deronda"
        drainMainQueue()

        XCTAssertEqual(rows.buildCount, builds + 1)
        XCTAssertEqual(rows.sections.flatMap(\.rows).first?.title, "Daniel Deronda")
    }

    /// A book added is a change of the list.
    func testAnAddedBookRepublishes() {
        let model = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Middlemarch")])
        let rows = PhoneLibraryFixture.rows(of: model)

        model.library.books.append(PhoneLibraryFixture.book("Adam Bede"))
        drainMainQueue()

        XCTAssertEqual(rows.sections.flatMap(\.rows).map(\.title), ["Adam Bede", "Middlemarch"])
        XCTAssertEqual(rows.sections.last?.header, "Books (2)")
    }

    /// When a book stops playing, the rows are built afresh with the place it
    /// reached; starting to play builds nothing.
    func testStoppingPlaybackBuildsTheRowsAfresh() throws {
        let book = PhoneLibraryFixture.book("Middlemarch", percent: 10)
        let model = PhoneLibraryFixture.model(books: [book])
        let listening = CurrentValueSubject<PhoneLibraryListening, Never>(PhoneLibraryListening(bookID: book.id, isPlaying: false))
        let rows = PhoneLibraryFixture.rows(of: model, listening: listening)
        drainMainQueue()
        let builds = rows.buildCount

        listening.send(PhoneLibraryListening(bookID: book.id, isPlaying: true))
        drainMainQueue()
        XCTAssertEqual(rows.buildCount, builds, "Starting to play built the rows")

        model.library.updateReadingPosition(bookID: book.id, position: ReadingPosition(characterOffset: 5_000, globalCharacterOffset: 5_000))
        drainMainQueue()
        XCTAssertEqual(rows.buildCount, builds, "A checkpoint built the rows")

        listening.send(PhoneLibraryListening(bookID: book.id, isPlaying: false))
        drainMainQueue()
        XCTAssertEqual(rows.buildCount, builds + 1)
        let row = try XCTUnwrap(rows.sections.flatMap(\.rows).first)
        XCTAssertTrue(row.label.contains("50 percent"), row.label)
    }

    // MARK: - Folders

    /// Keep an action from the row while the library changes. A new book
    /// arriving under a subfolder must not join the announced count.
    func testAnOpenFolderMenuRefusesAChangedCountOrPath() throws {
        let folder = BookFolder(name: "Accounts")
        let child = BookFolder(name: "April", parentPath: folder.fullPath)
        let first = PhoneLibraryFixture.book("Invoices", in: folder.fullPath)
        let second = PhoneLibraryFixture.book("Credits", in: child.fullPath)
        let model = PhoneLibraryFixture.model(books: [first, second], folders: [folder, child])
        let row = try XCTUnwrap(PhoneLibraryFixture.rows(of: model).row(.folder(folder.id)))
        let offer = try XCTUnwrap(row.commands.firstResult { command -> LibraryFolderExport.Offer? in
            if case .exportFolder(let offered) = command.action { return offered }
            return nil
        })
        XCTAssertEqual(offer.title, "Export 2 Books…")
        XCTAssertEqual(offer.selection(in: model.library)?.books.map(\.id), [first.id, second.id])
        model.library.books.append(PhoneLibraryFixture.book("Payments", in: child.fullPath))
        XCTAssertNil(offer.selection(in: model.library))
        model.library.books = [first]
        XCTAssertNil(offer.selection(in: model.library))

        // Keep the ID, the number of books and their old paths. Only the
        // parent has changed, as can happen before its books are relisted.
        var moved = folder
        moved.parentPath = "Reports"
        model.library.books = [first, second]
        model.library.folders = [moved, child]
        XCTAssertNil(offer.selection(in: model.library))
    }

    /// Folder Export keeps the books it named through presentation and
    /// writing. Accept a new position, never a replacement file or folder.
    func testFolderExportChecksTheFolderAndItsBooksAgain() throws {
        let folder = BookFolder(name: "Études")
        let child = BookFolder(name: "Duos", parentPath: folder.fullPath)
        let first = PhoneLibraryFixture.book("Parts", in: child.fullPath)
        let second = PhoneLibraryFixture.book("Index", in: folder.fullPath)
        var download = PhoneLibraryFixture.book("Episode", in: folder.fullPath)
        download.feedLink = FeedBookLink(feedID: UUID(), itemID: "1")
        let outside = PhoneLibraryFixture.book("Receipts", in: "Études 2")
        let model = PhoneLibraryFixture.model(books: [first, outside, download, second], folders: [folder, child])
        let offer = try XCTUnwrap(LibraryFolderExport.Offer(folder, count: 2))
        let export = try XCTUnwrap(offer.selection(in: model.library))
        XCTAssertEqual(export.books.map(\.id), [first.id, second.id])
        let check = export.check(in: model)
        var updated = first
        updated.readingPosition = ReadingPosition(characterOffset: 40)
        model.library.books = [updated, second]
        XCTAssertEqual(try check(export.books).get().first?.readingPosition?.characterOffset, 40)

        updated.md5Hash = "other"
        model.library.books = [updated, second]
        XCTAssertThrowsError(try check(export.books).get())
        model.library.books = [first]
        XCTAssertThrowsError(try check(export.books).get())
        model.library.books = [first, second]
        model.library.folders = [BookFolder(name: folder.name), child]
        XCTAssertThrowsError(try check(export.books).get())
        XCTAssertNil(offer.selection(in: model.library))
        model.library.books = []
        XCTAssertNil(LibraryFolderExport.Offer(child, count: 1)?.selection(in: model.library))
    }

    /// At the top of Folders, the folders come first under "Folders", each
    /// with the Mac's label and commands, then the books at the top.
    func testTheTopListsFoldersThenBooks() throws {
        let fiction = BookFolder(name: "Fiction")
        let books = [
            PhoneLibraryFixture.book("Kiln Atlas", in: "Fiction"),
            PhoneLibraryFixture.book("Weir", in: "Fiction"),
            PhoneLibraryFixture.book("Orchard"),
        ]
        let model = PhoneLibraryFixture.model(books: books, folders: [fiction])
        let rows = PhoneLibraryFixture.rows(of: model)

        XCTAssertEqual(rows.sections.map(\.header), ["Folders", "Books (1)"])
        let folderRow = try XCTUnwrap(rows.sections.first?.rows.first)
        XCTAssertEqual(folderRow.id, .folder(fiction.id))
        XCTAssertEqual(folderRow.label, "Fiction, 2 books")
        XCTAssertEqual(folderRow.label, FolderRow.accessibilityLabel(name: "Fiction", bookCount: 2, feedCounts: nil))
        XCTAssertEqual(folderRow.detail, "2 books")
        XCTAssertEqual(folderRow.commands.map(\.title), ["Folder Settings", "Rename Folder...", "Move Folder...", "Export 2 Books…", "Delete Folder..."])
        XCTAssertEqual(rows.sections.last?.rows.map(\.title), ["Orchard"])
    }

    /// The bottom bar and the row offer settings for the same folder.
    /// A search from a different view still acts on the row.
    func testFolderSettingsFollowTheScreenOrTheChosenRow() {
        let folder = BookFolder(name: "Lectures")
        let model = PhoneLibraryFixture.model(books: [], folders: [folder])
        let rows = PhoneLibraryFixture.rows(of: model)
        let target = LibraryFolderSettingsTarget.folder(folderID: folder.id, name: folder.name)
        XCTAssertNil(rows.settingsTarget())
        rows.show(LibraryLocation(category: .folders, folderPath: folder.fullPath))
        XCTAssertEqual(rows.settingsTarget(), target)
        rows.show(LibraryLocation(category: .allItems, folderPath: ""))
        XCTAssertNil(rows.settingsTarget())
        XCTAssertEqual(rows.settingsTarget(for: folder), target)
        // The keyboard's Folder or Feed Settings opens the list's options.
        rows.show(LibraryLocation(category: .readingList, folderPath: ""))
        XCTAssertEqual(rows.settingsTarget(), .readingList)
    }

    /// A folder renamed keeps its row's identity, with its new name.
    func testARenamedFolderKeepsItsRow() throws {
        let fiction = BookFolder(name: "Fiction")
        let model = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Weir", in: "Fiction")], folders: [fiction])
        let rows = PhoneLibraryFixture.rows(of: model)

        let index = try XCTUnwrap(model.library.folders.firstIndex { $0.id == fiction.id })
        model.library.folders[index].name = "Novels"
        drainMainQueue()

        XCTAssertEqual(rows.sections.first?.rows.first?.id, .folder(fiction.id))
        XCTAssertEqual(rows.sections.first?.rows.first?.title, "Novels")
    }

    /// Sync folds two same-named folders into the older one. Only the ID
    /// changes. Activate the visible row after that publication alone,
    /// with the ordinary list and a title search both already open.
    func testAFoldedFolderOpensUnderItsSurvivingID() throws {
        let local = BookFolder(name: "Schedules")
        let model = PhoneLibraryFixture.model(books: [], folders: [local])
        let root = PhoneLibraryFixture.rows(of: model)
        let search = PhoneLibraryFixture.rows(of: model)
        search.search(for: "sched")
        let survivor = UUID()
        let entries = SyncTestFixtures.registers([
            SyncTestFixtures.entry(.folder(survivor, .presence), .bool(true), wall: 1),
            SyncTestFixtures.entry(.folder(survivor, .name), .string(local.name), wall: 1),
        ])
        let plan = SyncFolderPlan(library: model.library, entries: entries.entries)
        XCTAssertEqual(plan.redirect[local.id], survivor)
        XCTAssertEqual(plan.folders.map(\.fullPath), [local.fullPath])
        XCTAssertEqual(root.rowIDs, [.folder(local.id)])
        XCTAssertEqual(search.rowIDs, [.folder(local.id)])
        model.library.folders = plan.folders
        drainMainQueue()
        for rows in [root, search] {
            guard case .folder(let id) = rows.rowIDs.first else { return XCTFail("No folder row") }
            XCTAssertEqual(id, survivor)
            XCTAssertEqual(rows.libraryFolder(id)?.fullPath, local.fullPath)
            XCTAssertNil(rows.libraryFolder(local.id))
            XCTAssertEqual(rows.folderRotorEntries().map(\.id), [.folder(survivor)])
        }
    }

    /// Two feeds can use the same title and even the same item ID. The
    /// commands on each row must still address the feed that remains.
    func testAnIdenticalFeedReplacementChangesBothRowIDs() throws {
        let folder = BookFolder(name: "Reports")
        let model = PhoneLibraryFixture.model(books: [], folders: [folder])
        var environment = FeedEnvironment.app
        environment.records = .folder(try makeSandboxDirectory("PhoneFeedReplacement"))
        environment.preferences = makeSandboxedPreferences("PhoneFeedReplacement")
        environment.fetchStateFolder = nil
        environment.finishedBooksSource = nil
        environment.transfers = nil
        let center = makeFeedEngine(on: environment)
        model.feedEngine = center
        let url = try XCTUnwrap(URL(string: "https://example.org/reports"))
        let now = Date()
        let old = Feed(feedURL: url, folderID: folder.id, subscribedDate: now)
        let new = Feed(feedURL: url, folderID: folder.id, subscribedDate: now)
        let item = FeedItem(id: "one", title: "Timetables", firstSeen: now)
        center.store.add(FeedRecord(feed: old, items: [item]))
        let root = PhoneLibraryFixture.rows(of: model, at: LibraryLocation(category: .allItems, folderPath: ""))
        let child = PhoneLibraryFixture.rows(of: model, at: LibraryLocation(category: .folders, folderPath: folder.fullPath))
        XCTAssertTrue(root.contains(.feed(old.id)))
        XCTAssertTrue(child.contains(.feedItem(feedID: old.id, itemID: item.id)))
        center.store.remove(old.id)
        center.store.add(FeedRecord(feed: new, items: [item]))
        drainMainQueue()
        XCTAssertTrue(root.contains(.feed(new.id)))
        XCTAssertTrue(child.contains(.feedItem(feedID: new.id, itemID: item.id)))
        XCTAssertFalse(root.contains(.feed(old.id)))
        XCTAssertFalse(child.contains(.feedItem(feedID: old.id, itemID: item.id)))
    }

    /// A folder's count changing is a change of the list.
    func testAFolderCountChangeRepublishes() throws {
        let model = PhoneLibraryFixture.model(
            books: [PhoneLibraryFixture.book("Weir", in: "Fiction"), PhoneLibraryFixture.book("Orchard")],
            folders: [BookFolder(name: "Fiction")]
        )
        let rows = PhoneLibraryFixture.rows(of: model)
        XCTAssertEqual(rows.sections.first?.rows.first?.label, "Fiction, 1 book")

        let index = try XCTUnwrap(model.library.books.firstIndex { $0.title == "Orchard" })
        model.library.books[index].folderPath = "Fiction"
        drainMainQueue()

        XCTAssertEqual(rows.sections.first?.rows.first?.label, "Fiction, 2 books")
    }

    // MARK: - Empty States

    /// A library with nothing in it shows its one sentence, and nothing else.
    func testAnEmptyLibrarySaysSo() {
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(books: []))

        XCTAssertEqual(rows.sections.count, 1)
        XCTAssertNil(rows.sections.first?.header)
        XCTAssertEqual(rows.rowIDs, [.note(.emptyLibrary)])
        XCTAssertEqual(rows.sections.first?.rows.first?.label, "Your library is empty. Add to Library adds a book.")
        XCTAssertNil(rows.summary)
    }

    /// An empty folder has "Books (0)", then its sentence.
    func testAnEmptyFolderSaysSo() {
        let model = PhoneLibraryFixture.model(
            books: [PhoneLibraryFixture.book("Orchard")],
            folders: [BookFolder(name: "Fiction")]
        )
        let rows = PhoneLibraryFixture.rows(of: model, at: LibraryLocation(category: .folders, folderPath: "Fiction"))

        XCTAssertEqual(rows.sections.map(\.header), ["Books (0)"])
        XCTAssertEqual(rows.rowIDs, [.note(.emptyFolder)])
        XCTAssertEqual(rows.sections.first?.rows.first?.label, "This folder is empty.")
    }

    /// An empty Reading List, and a view that lists nothing, say their own
    /// sentences.
    func testEmptyViewsSayTheirSentences() {
        let model = PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Orchard", opened: true)])

        let list = PhoneLibraryFixture.rows(of: model, at: LibraryLocation(category: .readingList, folderPath: ""))
        XCTAssertEqual(list.rowIDs, [.note(.emptyReadingList)])
        XCTAssertEqual(
            list.sections.first?.rows.first?.label,
            "The reading list is empty. To add a book, choose Add to Reading List from its actions."
        )

        let unopened = PhoneLibraryFixture.rows(of: model, at: LibraryLocation(category: .unopened, folderPath: ""))
        XCTAssertEqual(unopened.rowIDs, [.note(.emptyView)])
        XCTAssertEqual(unopened.sections.first?.rows.first?.label, "Nothing matches this view now.")
    }

    // MARK: - Searching

    /// Run on both platforms. A moved article is already an ordinary
    /// book. Searching its title must not give it a second Open action.
    func testTitleSearchCountsEachFeedItemOnceAfterAMoveToLibrary() async throws {
        let folder = BookFolder(name: "Weekly reports")
        let url = try XCTUnwrap(URL(string: "https://reports.example/feed.xml"))
        var feed = Feed(feedURL: url, folderID: folder.id, subscribedDate: Date())
        feed.title = folder.name
        let moved = PhoneLibraryFixture.book("Fares and tickets")
        var download = PhoneLibraryFixture.book("Fares by route")
        download.feedLink = FeedBookLink(feedID: feed.id, itemID: "saved")
        let library = PhoneLibraryFixture.model(books: [moved, download], folders: [folder])
        let sandbox = try makeSandboxDirectory("PhoneFeedSearch")
        var environment = FeedEnvironment.app
        environment.records = .folder(sandbox.appendingPathComponent("records"))
        environment.downloadsFolder = sandbox.appendingPathComponent("downloads")
        environment.resumeFolder = sandbox.appendingPathComponent("resume")
        environment.fetchStateFolder = nil
        environment.finishedBooksSource = nil
        environment.transfers = nil
        environment.preferences = makeSandboxedPreferences("PhoneFeedSearch")
        let center = makeFeedEngine(on: environment)
        library.feedEngine = center
        await center.start(library: library)?.value
        center.store.add(FeedRecord(feed: feed, items: [
            FeedItem(id: "moved", title: moved.title, firstSeen: Date(), state: .inLibrary(bookID: moved.id)),
            FeedItem(id: "saved", title: download.title, firstSeen: Date(), state: .downloaded(bookID: download.id)),
            FeedItem(id: "online", title: "Fares next year", firstSeen: Date()),
        ]))
        let rows = PhoneLibraryFixture.rows(of: library)
        rows.search(for: "fares")
        XCTAssertEqual(Set(rows.rowIDs), [.book(moved.id), .book(download.id), .feedItem(feedID: feed.id, itemID: "online")])
        XCTAssertEqual(rows.rowIDs.count, 3)
        XCTAssertEqual(rows.searchAnnouncement, "1 book, 2 articles")
        XCTAssertEqual(Set(rows.listedBookIDs), [moved.id, download.id])

        // A batch and a single update must preserve the same commands,
        // including the absence of the feed's commands on the moved book.
        await waitForMainQueueTurnAsync()
        let before = rows.sections.flatMap(\.rows).map(\.commands)
        let builds = rows.buildCount
        let saved = try XCTUnwrap(rows.row(.book(download.id)))
        XCTAssertTrue(saved.commands.contains { $0.action == .feedItem(.deleteDownload) })
        library.openBookIDs = [moved.id, download.id]
        await waitForMainQueueTurnAsync()
        XCTAssertTrue(rows.row(.book(download.id))?.label.contains(LibrarySubviewWording.nowReading) == true)
        XCTAssertEqual(rows.sections.flatMap(\.rows).map(\.commands), before)
        library.openBookIDs = [moved.id]
        await waitForMainQueueTurnAsync()
        XCTAssertEqual(rows.row(.book(download.id)), saved)
        XCTAssertEqual(rows.buildCount, builds)

        // A downloaded book is outside the ordinary Books section, but
        // a Reading List change must still refresh its label and actions.
        library.library.readingList = ReadingList(bookIDs: [download.id])
        await waitForMainQueueTurnAsync()
        let added = try XCTUnwrap(rows.row(.book(download.id)))
        XCTAssertTrue(added.commands.contains { $0.action == .removeFromReadingList })
        XCTAssertFalse(added.commands.contains { $0.action == .addToReadingList })
        library.library.readingList = ReadingList(bookIDs: [])
        await waitForMainQueueTurnAsync()
        XCTAssertEqual(rows.row(.book(download.id)), saved)
    }

    /// A search at the top of a library kept in folders finds the books in
    /// its folders, and the folders whose names hold the text, and the
    /// summary steps aside.
    func testSearchCoversTheWholeLibrary() {
        let seaStories = BookFolder(name: "Sea Stories")
        let model = PhoneLibraryFixture.model(
            books: [
                PhoneLibraryFixture.book("Dune", in: "Sea Stories"),
                PhoneLibraryFixture.book("Sea Room", in: "Fiction/Old"),
                PhoneLibraryFixture.book("Orchard"),
            ],
            folders: [BookFolder(name: "Fiction"), BookFolder(name: "Old", parentPath: "Fiction"), seaStories]
        )
        let rows = PhoneLibraryFixture.rows(of: model)
        XCTAssertNotNil(rows.summary)

        rows.search(for: "sea")

        XCTAssertTrue(rows.isSearching)
        XCTAssertEqual(rows.rowIDs.first, .folder(seaStories.id))
        XCTAssertEqual(rows.sections.flatMap(\.rows).filter { $0.kind == .book }.map(\.title), ["Sea Room"])
        XCTAssertEqual(rows.searchCounts.books, 1)
        XCTAssertEqual(rows.searchCounts.folders, 1)
        XCTAssertNil(rows.summary)

        rows.search(for: "dune")
        XCTAssertEqual(rows.sections.flatMap(\.rows).map(\.title), ["Dune"])

        rows.search(for: "")
        XCTAssertFalse(rows.isSearching)
        XCTAssertEqual(rows.sections.map(\.header), ["Folders", "Books (1)"])
    }

    /// An iPhone's keyboard types a curly apostrophe and a Mac's a straight one, and a title or a folder's name has
    /// either: a search finds it under each kind.
    func testASearchFindsANameWhicheverApostropheItHas() {
        let folder = BookFolder(name: "Children\u{2019}s Shelf")
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(
            books: [
                PhoneLibraryFixture.book("Cooper's Yard"),
                PhoneLibraryFixture.book("Coopers and Smiths"),
                PhoneLibraryFixture.book("Pilot\u{2019}s Almanac"),
                PhoneLibraryFixture.book("\u{201C}Second\u{201D} Boat"),
            ],
            folders: [folder]
        ))
        for mark in ["'", "\u{2018}", "\u{2019}", "\u{02BC}"] {
            rows.search(for: "COOPER\(mark)S")
            XCTAssertEqual(rows.sections.flatMap(\.rows).map(\.title), ["Cooper's Yard"], mark)
            rows.search(for: "pilot\(mark)s")
            XCTAssertEqual(rows.sections.flatMap(\.rows).map(\.title), ["Pilot\u{2019}s Almanac"], mark)
            rows.search(for: "children\(mark)s")
            XCTAssertEqual(rows.rowIDs, [.folder(folder.id)], mark)
        }
        rows.search(for: "\"second\" b")
        XCTAssertEqual(rows.sections.flatMap(\.rows).map(\.title), ["\u{201C}Second\u{201D} Boat"], "So with double quotation marks")
    }

    /// A French title has a no-break space before its question mark, and an EPUB keeps it: a search finds the title by the
    /// plain space that a keyboard types.
    func testASearchFindsATitleAcrossItsNoBreakSpaces() {
        let title = "O\u{F9} es-tu\u{A0}?"
        let books = [PhoneLibraryFixture.book(title), PhoneLibraryFixture.book("Dr.\u{202F}Vance"), PhoneLibraryFixture.book("Tuesday?")]
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(books: books))
        rows.search(for: "es-tu ?")
        XCTAssertEqual(rows.sections.flatMap(\.rows).map(\.title), [title])
        rows.search(for: "dr. v")
        XCTAssertEqual(rows.sections.flatMap(\.rows).map(\.title), ["Dr.\u{202F}Vance"])
    }

    /// An iPhone's keyboard adds a space after a word it suggested, and a contracted braille word is finished with one:
    /// the title that ends with the word is found all the same, and a space alone searches for nothing.
    func testTheSpacesAroundASearchDoNotCount() {
        let folder = BookFolder(name: "Dune")
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(
            books: [PhoneLibraryFixture.book("Children of Dune"), PhoneLibraryFixture.book("Orchard")], folders: [folder]
        ))
        rows.search(for: "dune ")
        XCTAssertEqual(rows.sections.flatMap(\.rows).map(\.title), ["Dune", "Children of Dune"])
        let builds = rows.buildCount
        rows.search(for: " dune")
        XCTAssertEqual(rows.buildCount, builds, "the same search builds nothing again")

        rows.search(for: "  ")
        XCTAssertFalse(rows.isSearching)
    }

    /// A search that matches nothing has its one sentence.
    func testASearchThatFindsNothingSaysSo() {
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(books: [PhoneLibraryFixture.book("Orchard")]))

        rows.search(for: "zebra")

        XCTAssertEqual(rows.rowIDs, [.note(.noMatches)])
        XCTAssertEqual(rows.sections.first?.rows.first?.label, "No books match.")
    }

    /// XCUIVoiceOverService cannot turn a rotor. Alongside the entry
    /// tests, catch a detached modifier or a list missing its scroll ID.
    /// The Library, Headings and Bookmarks know a row by their `ForEach`:
    /// with an `.id` on the row, a list makes every row as it opens (B221,
    /// FU103). `PhoneLongListTests` sees such a row scrolled to from far off.
    func testPhoneRotorsAreAttachedToTheListsWithTheirScrollTargets() throws {
        let views = AppSourceFile.folder.appendingPathComponent("Platform/iOS/Views")
        let lists = [
            ("Library/PhoneLibraryView", "LibraryRotors.phone(rows", "PhoneLibraryRowSections(sections: rows.sections", "proxy.scrollTo"),
            ("Reader/PhoneHeadingsSheet", "ListRotor.headings(rows", "ForEach(rows, id: \\.focus)", "proxy: proxy"),
            ("Reader/PhoneBookmarksSheet", "ListRotor.bookmarks(model.rows", "ForEach(model.rows, id: \\.focus)", "proxy: proxy"),
            ("Reader/PhoneSearchSheet", "ListRotor.searchResults(model.results", "ForEach(model.results)", "proxy: proxy"),
        ]
        for (path, modifier, target, scroll) in lists {
            let source = try String(contentsOf: views.appendingPathComponent(path + ".swift"), encoding: .utf8)
            XCTAssertTrue(source.contains(target), "\(path) lost its destination")
            let line = source.split(separator: "\n").first { $0.contains(".modifier(" + modifier) }
            XCTAssertTrue(line?.contains(scroll) == true, "\(path) lost its rotor or scroll proxy")
        }
        // The Library's `ForEach` stands in a view of its own, and knows a row by what its rotors scroll to.
        let sections = try String(contentsOf: views.appendingPathComponent("Library/PhoneLibraryRowViews.swift"), encoding: .utf8)
        XCTAssertTrue(sections.contains("ForEach(section.rows, id: \\.focusID)"), "The Library's rows lost their identity")
        XCTAssertTrue(sections.contains("var focusID: PhoneLibraryFocus { .row(id) }"), "The rotors scroll to another identity")
    }

    /// Turning Folders must not build Books. The list can change between
    /// turns, even in Edit Mode, and a note is never a destination.
    func testRotorsDeferWorkAndFollowSearchEditAndViewChanges() {
        let folder = BookFolder(name: "Letters")
        let inside = PhoneLibraryFixture.book("Letters from home", in: folder.name)
        let outside = PhoneLibraryFixture.book("Accounts")
        let library = PhoneLibraryFixture.model(books: [inside, outside], folders: [folder])
        let rows = PhoneLibraryFixture.rows(of: library)
        var requested: [PhoneRowID] = []
        var scrolled: [PhoneRowID] = []
        let rotors = LibraryRotors.phone(rows, target: { id in
            requested.append(id)
            return id
        }, prepare: { scrolled.append($0) })
        XCTAssertTrue(requested.isEmpty)
        let shown = LibraryFeedFolders.following(library.feeds).folderRows([folder], at: rows.location)
        XCTAssertEqual(shown.shown, [folder])
        XCTAssertTrue(shown.rotorEntries.isEmpty, "Listing folders must not also build the rotor")
        XCTAssertEqual(rotors.folders().map(\.id), [.folder(folder.id)])
        XCTAssertEqual(requested, [.folder(folder.id)])
        XCTAssertTrue(scrolled.isEmpty)
        if let target = rotors.folders().first { rotors.prepare(target.id) }
        XCTAssertEqual(scrolled, [.folder(folder.id)])
        XCTAssertEqual(rotors.books().map(\.id), [.book(outside.id)])

        rows.toggleEditing(selecting: outside.id)
        rows.search(for: "letters")
        XCTAssertEqual(rotors.books(), [ListRotorEntry(label: inside.title, id: .book(inside.id))])
        XCTAssertEqual(rotors.folders().map(\.label), rows.sections.first?.rows.map(\.label))
        rows.search(for: "absent")
        XCTAssertTrue(rotors.books().isEmpty)
        XCTAssertTrue(rotors.folders().isEmpty)

        rows.search(for: "")
        rows.show(LibraryLocation(category: .allItems, folderPath: ""))
        XCTAssertTrue(rotors.folders().isEmpty)
        XCTAssertEqual(rotors.books().map(\.id), rows.rowIDs)
        XCTAssertEqual(Set(rows.rowIDs), [.book(outside.id), .book(inside.id)])
    }

    // MARK: - Letters

    /// More than 30 books sorted by title have the books' heading, then a
    /// heading for each letter, the books in their order.
    func testManyBooksByTitleHaveLetterSections() {
        let titles = (0..<31).map { "\(["Almanac", "Bestiary", "Codex"][$0 % 3]) \($0)" }
        let model = PhoneLibraryFixture.model(books: titles.map { PhoneLibraryFixture.book($0) })
        let rows = PhoneLibraryFixture.rows(of: model)

        XCTAssertEqual(rows.sections.map(\.header), ["Books (31)", "A", "B", "C"])
        XCTAssertEqual(rows.sections.map(\.indexLabel), [nil, "A", "B", "C"])
        XCTAssertEqual(rows.sections.first?.rows, [])
        XCTAssertEqual(rows.sections.dropFirst().map(\.rows.count), [11, 10, 10])
        XCTAssertEqual(Set(rows.sections.map(\.id)).count, rows.sections.count, "Two sections share an identity")
    }

    /// Thirty books, or a sort by date, have no letter sections.
    func testFewBooksOrAnotherSortHaveNone() {
        let model = PhoneLibraryFixture.model(books: (0..<30).map { PhoneLibraryFixture.book("Almanac \($0)") })
        XCTAssertEqual(PhoneLibraryFixture.rows(of: model).sections.map(\.header), ["Books (30)"])

        model.library.books.append(PhoneLibraryFixture.book("Bestiary"))
        model.library.folderSortSettings[""] = FolderSortSetting(sortField: .dateAdded, sortAscending: true)
        XCTAssertEqual(PhoneLibraryFixture.rows(of: model).sections.map(\.header), ["Books (31)"])
    }

    // MARK: - Moves and Removal

    /// A shortcut refused in a title search and a previously offered row
    /// action delivered after the search began must leave every book in
    /// place, including the ones the listener cannot hear in the results.
    func testSearchCannotReorderAHiddenListOrManualFolder() throws {
        var random = SeededGenerator(state: 409)
        let books = ["Talk 1", "Tuesday", "Talk 2", "Wednesday", "Talk 3"].enumerated().map {
            PhoneLibraryFixture.book($0.element, order: $0.offset)
        }
        let model = PhoneLibraryFixture.model(books: books, readingList: books.map(\.id))
        model.library.folderSortSettings[""] = FolderSortSetting(sortField: .manual, sortAscending: true)
        let rows = PhoneLibraryFixture.rows(of: model)
        for step in 0..<32 {
            // A fresh order between searches represents a reload or an
            // edit in another window. Check both orders, whichever is shown.
            let list = step == 0 ? books : books.shuffled(using: &random)
            let folder = step == 0 ? books : books.shuffled(using: &random)
            model.library.readingList = ReadingList(bookIDs: list.map(\.id))
            model.library.books = folder.enumerated().map { index, original in
                var book = original
                book.manualSortOrder = index
                return book
            }
            let reading = step.isMultiple(of: 2)
            rows.show(LibraryLocation(category: reading ? .readingList : .folders, folderPath: ""))
            rows.search(for: "Talk")
            let id = try XCTUnwrap(rows.listedBookIDs.dropFirst().first)
            let book = try XCTUnwrap(model.bookByID(id))
            let direction = step == 0 || Bool.random(using: &random) ? -1 : 1
            let actions = try XCTUnwrap(rows.row(.book(id))).commands.map(\.action)
            XCTAssertFalse(actions.contains(.moveUp) || actions.contains(.moveDown))
            XCTAssertEqual(rows.moveRefusal(on: .book(id), direction: direction), PhoneRowWording.clearSearchToMove)
            XCTAssertEqual(rows.move(book, direction: direction), PhoneRowWording.clearSearchToMove)
            XCTAssertEqual(model.readingList.bookIDs, list.map(\.id))
            XCTAssertEqual(model.library.books.map(\.manualSortOrder), folder.indices.map { Optional($0) })
            rows.search(for: "")
            XCTAssertEqual(rows.listedBookIDs, (reading ? list : folder).map(\.id))
        }
    }

    /// In a folder in manual order, rows offer Move Up and Move Down where
    /// the book can move.
    func testManualOrderOffersMoves() throws {
        let books = [
            PhoneLibraryFixture.book("Kiln Atlas", order: 0),
            PhoneLibraryFixture.book("Granary", order: 1),
        ]
        let model = PhoneLibraryFixture.model(books: books)
        model.library.folderSortSettings[""] = FolderSortSetting(sortField: .manual, sortAscending: true)
        let rows = PhoneLibraryFixture.rows(of: model)

        let listed = rows.sections.flatMap(\.rows)
        XCTAssertEqual(listed.map(\.title), ["Kiln Atlas", "Granary"])
        XCTAssertEqual(listed.first?.commands.map(\.action), [.bookInfo, .addToReadingList, .moveToFolder, .export, .setPassword, .moveDown, .remove])
        XCTAssertEqual(listed.last?.commands.map(\.action), [.bookInfo, .addToReadingList, .moveToFolder, .export, .setPassword, .moveUp, .remove])
    }

    /// Once a row leaves, focus goes to the row after it, or the one before
    /// it when it was the last.
    func testTheNeighborOfARemovedRow() {
        let books = ["Almanac", "Bestiary", "Codex"].map { PhoneLibraryFixture.book($0) }
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(books: books))

        XCTAssertEqual(rows.neighbor(of: .book(books[0].id)), .book(books[1].id)) // lint-ok: books is the three-title literal above
        XCTAssertEqual(rows.neighbor(of: .book(books[2].id)), .book(books[1].id)) // lint-ok: books is the three-title literal above
        XCTAssertNil(rows.neighbor(of: .book(UUID())))
    }

    /// The summary is the Mac's spoken summary of the books listed.
    func testTheSummaryIsTheMacs() {
        let books = [PhoneLibraryFixture.book("Almanac", percent: 50), PhoneLibraryFixture.book("Bestiary", opened: false)]
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(books: books))

        let mac = TimeRemainingBar(books: books, wpm: 200, defaultAudioSpeed: AudioSpeed.normal)
        XCTAssertEqual(rows.summary, mac.summaryAccessibilityLabel)
        XCTAssertTrue(rows.summary?.hasPrefix("2 books. ") == true, rows.summary ?? "nil")
    }

    // MARK: - An Audiobook's Time Left (FU33)

    /// The default audiobook speed the rows are built with, which a test
    /// changes between builds as Settings does.
    @MainActor
    private final class DefaultSpeed {
        var value = AudioSpeed.normal
    }

    /// An audiobook of an hour with no speed of its own, so its row, the
    /// Continue row, and the summary count its time left at the default
    /// audiobook speed, read at each build: a default of 1.5 says 40 minutes
    /// where normal speed says an hour, in the Mac's words.
    func testAnAudiobooksTimeLeftFollowsTheDefaultAudiobookSpeed() throws {
        let book = Book(
            title: "Dune", author: "Frank Herbert", format: .audio, filePath: "/nonexistent/dune.m4b", md5Hash: "dune-audio",
            lastOpened: Date(timeIntervalSince1970: 50_000), audioDuration: 3_600
        )
        let model = PhoneLibraryFixture.model(books: [book])
        let speed = DefaultSpeed()
        let rows = PhoneLibraryFixture.rows(of: model, defaultAudioSpeed: { speed.value }, reach: { model.bookByID(book.id) })
        /// The book's row label and the summary, as built now.
        func rowLabel() throws -> String {
            try XCTUnwrap(rows.sections.flatMap(\.rows).first { $0.id == .book(book.id) }).label
        }
        /// The Mac's summary bar for the book at `defaultSpeed`.
        func macSummary(at defaultSpeed: Double) -> String {
            TimeRemainingBar(books: [book], wpm: 200, defaultAudioSpeed: defaultSpeed).summaryAccessibilityLabel
        }

        let atNormal = try rowLabel()
        XCTAssertTrue(atNormal.contains(BookRow.remainingText(3_600).spoken), atNormal)
        XCTAssertEqual(rows.continueRow?.timeText, BookRow.remainingText(3_600).visible)
        XCTAssertEqual(rows.summary, macSummary(at: AudioSpeed.normal))

        speed.value = 1.5
        rows.rebuild()
        let atOneAndAHalf = try rowLabel()
        XCTAssertTrue(atOneAndAHalf.contains(BookRow.remainingText(2_400).spoken), atOneAndAHalf)
        XCTAssertEqual(rows.continueRow?.timeText, BookRow.remainingText(2_400).visible)
        XCTAssertEqual(rows.continueRow?.label, LibraryView.continueAccessibilityLabel(for: book, wpm: 200, defaultAudioSpeed: 1.5))
        XCTAssertEqual(rows.summary, macSummary(at: 1.5))
        XCTAssertNotEqual(macSummary(at: 1.5), macSummary(at: AudioSpeed.normal), "The summary ignores the default speed")
    }

    // MARK: - The Continue Row

    /// Not playing, the Continue row says the Mac's words with the time left;
    /// playing, "Now Playing:" and the title, and a checkpoint changes neither.
    func testTheContinueRowFollowsPlayingAlone() throws {
        let book = PhoneLibraryFixture.book("Emma", percent: 50)
        let model = PhoneLibraryFixture.model(books: [book])
        let listening = CurrentValueSubject<PhoneLibraryListening, Never>(.nothingOpen)
        let rows = PhoneLibraryFixture.rows(of: model, listening: listening, reach: { model.bookByID(book.id) })

        let resting = try XCTUnwrap(rows.continueRow)
        XCTAssertEqual(resting.label, LibraryView.continueAccessibilityLabel(for: book, wpm: 200, defaultAudioSpeed: AudioSpeed.normal))
        XCTAssertEqual(resting.visibleTitle, "Continue: Emma")
        XCTAssertFalse(resting.isPlaying)

        listening.send(PhoneLibraryListening(bookID: book.id, isPlaying: true))
        drainMainQueue()
        XCTAssertEqual(rows.continueRow?.label, "Now Playing: Emma")
        XCTAssertNil(rows.continueRow?.timeText)

        model.library.updateReadingPosition(bookID: book.id, position: ReadingPosition(characterOffset: 8_000, globalCharacterOffset: 8_000))
        drainMainQueue()
        XCTAssertEqual(rows.continueRow?.label, "Now Playing: Emma", "A checkpoint changed the row")
    }

    /// The book in reach leaving the library takes the row with it.
    func testTheContinueRowLeavesWithItsBook() {
        let book = PhoneLibraryFixture.book("Emma")
        let model = PhoneLibraryFixture.model(books: [book, PhoneLibraryFixture.book("Dune")])
        let rows = PhoneLibraryFixture.rows(of: model, reach: { model.bookByID(book.id) })
        XCTAssertEqual(rows.continueRow?.bookID, book.id)

        model.library.removeBook(id: book.id)
        drainMainQueue()

        XCTAssertNil(rows.continueRow)
    }

    // MARK: - What Changes One Row by Itself (DR27, FR43, FU60)

    /// Count visits directly. A batch sees each entry at most once, a
    /// single change none after its own, and both take the first match.
    /// Print both costs beside the FU60 timings without a speed limit.
    func testOnePassForAThousandChangedFeedBooks() throws {
        let feed = UUID()
        let books = (0..<1_000).map { PhoneLibraryFixture.audiobook("Recording \($0)") }
        let entries = books.map { book in
            FeedFolderEntry.book(book, actions: [FeedItemAction(
                command: .markPlayed, feedID: feed, itemID: book.title, itemTitle: book.title,
                isArticle: false, title: "Mark Played"
            )])
        }
        let ids = Set(books.map(\.id))
        let middle = try XCTUnwrap(books.dropFirst(500).first)
        let clock = ContinuousClock()
        var visits = 0
        let counted = entries.lazy.map { entry in
            visits += 1
            return entry
        }
        let start = clock.now
        let single = PhoneFeedRows.actionsByBook(for: [middle.id], in: counted)
        let singleTime = clock.now - start
        XCTAssertEqual(visits, 501)
        XCTAssertEqual(single[middle.id]?.map(\.command), [.markPlayed])

        visits = 0
        let batchStart = clock.now
        let all = PhoneFeedRows.actionsByBook(for: ids, in: counted)
        let batchTime = clock.now - batchStart
        XCTAssertEqual(visits, 1_000)
        XCTAssertEqual(all.count, ids.count)
        XCTAssertEqual(all[middle.id], single[middle.id])
        print("PHONE_ROWS_TIMING: 1,000 feed books, single \(singleTime), batch \(batchTime)")

        // Ask for a missing ID too, so both copies are visited even if
        // collection stops as soon as every requested ID is found.
        let repeated = entries + [.book(middle, actions: [])]
        let subset = PhoneFeedRows.actionsByBook(for: [UUID(), middle.id], in: repeated)
        XCTAssertEqual(subset, single)
        let reversed = PhoneFeedRows.actionsByBook(for: [UUID(), middle.id], in: repeated.reversed())
        XCTAssertEqual(reversed, [middle.id: []])
    }

    /// A transcribed audiobook's row says Transcribed after its title, as the Mac's does, and offers Retranscribe
    /// Audio… and Delete Transcript…; one being transcribed says Transcribing. Each change of the rows' store of
    /// transcribed books changes that row alone. The store is the test's own, never the app's (`TranscribedBooks.shared`),
    /// which feed, import, and sync tests write to.
    ///
    /// The library is a thousand books, held in memory and never read from a disk, and what each change cost is printed on
    /// a line starting "PHONE_ROWS_TIMING:", beside a build of the whole list: it is what a transcription's start, its saved
    /// transcript, and its end each cost every Library screen.
    func testATranscriptionChangeBuildsOneRowInALibraryOfAThousandBooks() throws {
        let audiobooks = (0..<500).map { PhoneLibraryFixture.audiobook("Harbour Bells \($0)") }
        let textBooks = (0..<500).map { PhoneLibraryFixture.book("Almanac \($0)", percent: $0 % 100) }
        let model = PhoneLibraryFixture.model(books: audiobooks + textBooks)
        let transcribed = TranscribedBooks()
        let rows = PhoneLibraryFixture.rows(of: model, transcribedBooks: transcribed)
        drainMainQueue()
        // An audiobook from the middle of the list, so the row is found among many.
        let book = try XCTUnwrap(audiobooks.dropFirst(audiobooks.count / 2).first)
        /// The book's row as the list holds it now.
        func row() -> PhoneRowValue? { rows.sections.flatMap(\.rows).first { $0.id == .book(book.id) } }
        XCTAssertEqual(rows.sections.flatMap(\.rows).count, 1_000)
        XCTAssertEqual(row()?.commands.map(\.action).contains(.transcribe), true)
        XCTAssertEqual(row()?.label.contains("Transcribed"), false)
        /// Every row but the book's, in order.
        func others() -> [PhoneRowValue] { rows.sections.flatMap(\.rows).filter { $0.id != .book(book.id) } }
        let (order, unchanged, builds) = (rows.rowIDs, others(), rows.buildCount)

        // Each change timed from the change to its row built.
        let clock = ContinuousClock()
        var costs: [(change: String, time: Duration)] = []
        /// Makes `change`, named `name`, and lets the rows follow it.
        func timed(_ name: String, _ change: () -> Void) {
            let started = clock.now
            change()
            drainMainQueue()
            costs.append((name, clock.now - started))
        }

        timed("start") { transcribed.setTranscribing(book.id) }
        XCTAssertEqual(row()?.label.contains("Transcribing"), true, row()?.label ?? "")
        timed("saved") { transcribed.record(book.id, isTranscribed: true) }
        timed("end") { transcribed.setTranscribing(nil) }
        XCTAssertEqual(row()?.label.contains("Transcribed"), true, row()?.label ?? "")
        XCTAssertEqual(row()?.detail?.contains("Transcribed"), true, row()?.detail ?? "")
        XCTAssertEqual(row()?.commands.map(\.action).contains(.retranscribe), true)
        XCTAssertEqual(row()?.commands.map(\.action).contains(.deleteTranscript), true)

        XCTAssertEqual(rows.buildCount, builds, "one book's change built a thousand rows again")
        XCTAssertEqual(rows.rowIDs, order)
        XCTAssertEqual(others(), unchanged)
        timed("the whole list") { rows.rebuild() }

        let words = costs.map { cost in
            let milliseconds = Double(cost.time.components.seconds) * 1_000 + Double(cost.time.components.attoseconds) / 1e15
            return "\(cost.change) \(String(format: "%.1f", milliseconds)) ms"
        }
        print("PHONE_ROWS_TIMING: \(model.library.books.count) books, one Library screen: \(words.joined(separator: ", "))")
    }

    /// A web placeholder uses the cloud's download command. The row on
    /// each device should say where it waits only once and keep progress.
    func testWaitingWebBooksOmitOnlyTheInCloudNote() throws {
        var waiting = PhoneLibraryFixture.book("Rail timetable")
        waiting.webSource = WebSource(address: try XCTUnwrap(URL(string: "https://timetable.invalid/")))
        waiting.webSource?.awaitsFirstLoad = true
        let cloud = PhoneLibraryFixture.book("Bus timetable")
        let states = BookCloudStates()
        states.setSyncIsOn(true)
        states.record(.inCloud, for: [waiting.id, cloud.id])
        let model = PhoneLibraryFixture.model(books: [waiting, cloud])
        let rows = PhoneLibraryFixture.rows(of: model, cloudStates: states)
        let row = try XCTUnwrap(rows.row(.book(waiting.id)))
        let desktop = BookRow(book: waiting, cloudState: .inCloud)
        for words in [desktop.rowAccessibilityLabel, row.label, row.detail ?? ""] {
            XCTAssertFalse(words.contains("In Cloud"), words)
            XCTAssertTrue(words.contains(WebSourceWording.notLoadedYet()), words)
        }
        XCTAssertTrue(row.commands.contains { $0.action == .downloadNow })
        XCTAssertEqual(rows.row(.book(cloud.id))?.label.contains("In Cloud"), true)
        states.record(.downloadFailed("Offline."), for: waiting.id)
        drainMainQueue()
        XCTAssertEqual(rows.row(.book(waiting.id))?.label.contains("Download Failed"), true)
        XCTAssertEqual(rows.row(.book(waiting.id))?.detail?.contains("Download Failed"), true)
    }

    /// A web book's row says that it couldn't be reloaded as soon as the third reload has failed, and no longer that it isn't on this
    /// iPhone once it has come, while the list is on the screen (FR69). The list isn't built again, and a row that has no such news
    /// keeps its words, also when its book's place has moved (F11).
    func testAWebBooksNoteChangesItsRowAndNoOther() throws {
        let page = try XCTUnwrap(URL(string: "https://example.org/page"))
        let books = ["Almanac", "Gazette", "Tide Tables"].map { title -> Book in
            var book = PhoneLibraryFixture.book(title, percent: 10)
            book.webSource = title == "Almanac" ? nil : WebSource(address: page)
            book.webSource?.awaitsFirstLoad = title == "Tide Tables"
            return book
        }
        let model = PhoneLibraryFixture.model(books: books)
        let rows = PhoneLibraryFixture.rows(of: model)
        drainMainQueue()
        let builds = rows.buildCount
        /// Which rows say `note`, in the list's order.
        func rowsSaying(_ note: String) -> [Bool] { rows.sections.flatMap(\.rows).map { $0.label.contains(note) } }
        XCTAssertEqual(rowsSaying(WebSourceWording.notLoadedYet()), [false, false, true])

        var library = model.library
        library.books[1].webSource?.failedReloads = WebSource.failuresThatMarkTheRow
        library.books[0].readingPosition = ReadingPosition(characterOffset: 9_000, globalCharacterOffset: 9_000)
        model.library = library
        drainMainQueue()
        XCTAssertEqual(rowsSaying(WebSourceWording.couldNotBeReloaded), [false, true, false])
        XCTAssertEqual(rowsSaying("10 percent"), [true, true, true])

        library.books[2].webSource?.awaitsFirstLoad = false
        model.library = library
        drainMainQueue()
        XCTAssertEqual(rowsSaying(WebSourceWording.notLoadedYet()), [false, false, false])
        XCTAssertEqual(rows.buildCount, builds, "one row's note built the whole list")
    }

    /// A row stops saying "New" once another device has opened its book, and says "Now Reading" only while the book is open here,
    /// while the list is on the screen; the list isn't built again.
    func testABookOpenedElsewhereOrHereChangesItsRowAndNoOther() {
        let books = ["Almanac", "Gazette"].map { PhoneLibraryFixture.book($0, opened: false) }
        let model = PhoneLibraryFixture.model(books: books)
        let rows = PhoneLibraryFixture.rows(of: model)
        drainMainQueue()
        let builds = rows.buildCount
        /// Which rows say "New" and which "Now Reading", in the list's order.
        func said() -> [[Bool]] {
            [LibrarySubviewWording.new, LibrarySubviewWording.nowReading].map { note in
                rows.sections.flatMap(\.rows).map { $0.label.components(separatedBy: ", ").contains(note) }
            }
        }
        XCTAssertEqual(said(), [[true, true], [false, false]])

        model.library.books[1].lastOpened = Date(timeIntervalSince1970: 60_000)
        drainMainQueue()
        XCTAssertEqual(said(), [[true, false], [false, false]])
        model.openBookIDs = [books[1].id]
        drainMainQueue()
        XCTAssertEqual(said(), [[true, false], [false, true]])
        model.openBookIDs = []
        drainMainQueue()
        XCTAssertEqual(said(), [[true, false], [false, false]])
        XCTAssertEqual(rows.buildCount, builds, "one row's note built the whole list")
    }

    /// While a book downloads, its row follows each step of the progress, found by a search too, and the list isn't built again: a
    /// title being typed in the Library, and the jump to it, last only until the next build. Turning sync on or off changes what
    /// every row says, so it builds them all.
    func testADownloadsProgressChangesItsRowAndNoOther() {
        let books = ["Almanac", "Harbour Bells", "Tide Tables"].map { PhoneLibraryFixture.book($0) }
        let states = BookCloudStates()
        let rows = PhoneLibraryFixture.rows(of: PhoneLibraryFixture.model(books: books), cloudStates: states)
        drainMainQueue()
        states.record(.inCloud, for: books.map(\.id))
        drainMainQueue()
        XCTAssertEqual(rows.sections.flatMap(\.rows).filter { $0.label.contains("In Cloud") }.count, 0, "said with sync off")

        var builds = rows.buildCount
        states.setSyncIsOn(true)
        drainMainQueue()
        XCTAssertEqual(rows.buildCount, builds + 1)
        XCTAssertEqual(rows.sections.flatMap(\.rows).filter { $0.label.contains("In Cloud") }.count, 3)

        builds = rows.buildCount
        for percent in [10, 40] {
            states.record(
                .downloading(BookDownloadProgress(completedFiles: 0, totalFiles: 1, completedBytes: Int64(percent), totalBytes: 100)),
                for: books[1].id
            )
            drainMainQueue()
            let labels = rows.sections.flatMap(\.rows).map(\.label)
            XCTAssertEqual(labels.map { $0.contains("Downloading, \(percent) percent") }, [false, true, false], "\(labels)")
        }
        XCTAssertEqual(rows.buildCount, builds, "a download's progress built the whole list")

        rows.search(for: "bells")
        builds = rows.buildCount
        states.record(.downloaded, for: books[1].id)
        drainMainQueue()
        XCTAssertEqual(rows.sections.flatMap(\.rows).map { $0.label.contains("Downloading") }, [false])
        XCTAssertEqual(rows.buildCount, builds)
    }

    // MARK: - Helpers

    /// Lets the main queue run what was put on it before now, as the rows'
    /// subscriptions put the library's changes there.
    private func drainMainQueue(file: StaticString = #filePath, line: UInt = #line) {
        let drained = expectation(description: "the main queue ran")
        DispatchQueue.main.async { drained.fulfill() } // lint-ok: one block, so fulfilled once
        wait(for: [drained], timeout: 5)
    }
}

extension PhoneLibraryRowsTests {
    /// The rebuilt list and search speak and file exactly what they show.
    /// Authors keep their initial even when titles break an author tie.
    func testLeadingArticlesReachTheIndexSpokenTitlesSearchAndTies() throws {
        let store = TextMouthRuntime.current.preferences
        preservePreferences([LeadingArticles.preference.key], in: store)
        LeadingArticles.preference.write(.ignoredWhenTyping, to: store)
        var german = PhoneLibraryFixture.book("Die Verwandlung")
        german.epubLanguage = "de"
        let hobbit = PhoneLibraryFixture.book("The Hobbit")
        let books = (1...29).map { PhoneLibraryFixture.book("Ivanhoe \($0)") }
        let model = PhoneLibraryFixture.model(books: books + [german, hobbit])
        let rows = PhoneLibraryFixture.rows(of: model)
        XCTAssertEqual(rows.sections.compactMap(\.indexLabel), ["D", "I", "T"])
        rows.toggleEditing(selecting: hobbit.id)
        LeadingArticles.preference.write(.ignoredWhenTypingAndSorting, to: store)
        XCTAssertEqual(rows.editSelection, [hobbit.id])
        XCTAssertEqual(rows.sections.compactMap(\.indexLabel), ["H", "I", "V"])
        let first = try XCTUnwrap(rows.sections.flatMap(\.rows).first)
        let rotors = LibraryRotors.phone(rows, target: { $0 })
        XCTAssertEqual(rotors.books().map(\.id), rows.rowIDs)
        XCTAssertEqual(rotors.books().first?.label, "Hobbit, The")
        XCTAssertEqual(rotors.books().last?.label, "Verwandlung, Die")
        XCTAssertEqual(first.title, "Hobbit, The")
        XCTAssertTrue(first.label.hasPrefix("Hobbit, The,"), first.label)
        XCTAssertEqual(rows.sections.flatMap(\.rows).last?.title, "Verwandlung, Die")
        model.library.folderSortSettings[""] = FolderSortSetting(sortField: .author, sortAscending: true)
        rows.rebuild()
        XCTAssertEqual(rows.sections.compactMap(\.indexLabel), ["O"])
        XCTAssertEqual(rows.rowIDs.first, .book(hobbit.id))
        XCTAssertEqual(rows.rowIDs.last, .book(german.id))
        rows.search(for: "hobbit, the")
        XCTAssertEqual(rows.rowIDs, [.book(hobbit.id)])
        XCTAssertEqual(model.library.books.last?.title, "The Hobbit")
        LeadingArticles.preference.write(.partOfTitle, to: store)
        XCTAssertTrue(rows.isSearching)
        XCTAssertEqual(rows.rowIDs, [.note(.noMatches)])
        XCTAssertEqual(rows.editSelection, [])
    }
}
