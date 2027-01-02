import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The setting for closing, as a test changes it under a registry that asks for it.
@MainActor
private final class ClosingSetting {
    var choice = TemporaryBookClosing.askWhenChanged
}

/// What counts as a change in a temporary book, when closing one asks first, what a quit does with the open ones, and what
/// the next start clears away (FR131).
final class TemporaryBookChangeTests: TemporaryBookTestCase {
    /// An open book in a registry of the test's own, with the place of its mark.
    @MainActor
    private func open(_ name: String = "Harbour Notes.txt", in sessions: TemporaryBookSessions) throws -> (id: UUID, library: LibraryViewModel, mark: URL) {
        let owner = try TemporaryBook.make(from: note(name))
        let mark = try directory(of: owner.imported.book).appendingPathComponent(TemporaryBookSessions.changedMarkName)
        let id = try XCTUnwrap(sessions.begin(owner))
        return (id, try XCTUnwrap(sessions.library(ofBook: id)), mark)
    }

    // MARK: - The listener's work

    /// A bookmark, its note, a detail and a setting of the book are the listener's work. The place, the dates of
    /// listening, the checksum and where a bookmark lies in the text are not.
    func testOnlyWhatTheListenerMadeCounts() throws {
        var book = Book(title: "Tide Tables", format: .txt, filePath: "", md5Hash: "first")
        let start = TemporaryBookWork(of: book)
        book.readingPosition = ReadingPosition(chapterIndex: 2, characterOffset: 40)
        book.lastOpened = Date()
        book.lastPlaybackStarted = Date()
        book.lastPlaybackStopped = Date()
        book.md5Hash = "second"
        XCTAssertEqual(TemporaryBookWork(of: book), start)

        /// Whether `change` makes the work of the book another.
        func counts(_ change: (inout Book) -> Void) -> Bool {
            var changed = book
            change(&changed)
            return TemporaryBookWork(of: changed) != TemporaryBookWork(of: book)
        }
        XCTAssertTrue(counts { $0.title = "Tide Tables, Corrected" })
        XCTAssertTrue(counts { $0.author = "Odalys Brennecke" })
        XCTAssertTrue(counts { $0.localWPM = 240 })
        XCTAssertTrue(counts { $0.localVoiceID = "a voice" })
        XCTAssertTrue(counts { $0.skippedHeadingIDs = ["h1"] })
        XCTAssertTrue(counts { $0.textEncoding = "windows-1252" })

        var library = Library(books: [book])
        library.addBookmark(bookID: book.id, chapterIndex: 0, characterOffset: 3, label: "")
        let marked = try XCTUnwrap(library.books.first)
        XCTAssertNotEqual(TemporaryBookWork(of: marked), start, "a bookmark without a note")
        var moved = marked
        moved.bookmarks = marked.bookmarks.map { bookmark in
            var elsewhere = bookmark
            elsewhere.characterOffset = 90
            return elsewhere
        }
        XCTAssertEqual(TemporaryBookWork(of: moved), TemporaryBookWork(of: marked), "a text read anew moves its bookmarks")
        var noted = marked
        noted.bookmarks = marked.bookmarks.map { bookmark in
            var reworded = bookmark
            reworded.label = "the ferry"
            return reworded
        }
        XCTAssertNotEqual(TemporaryBookWork(of: noted), TemporaryBookWork(of: marked))
    }

    /// Each choice of the setting asks for exactly its cases.
    func testTheSettingsThreeChoices() throws {
        XCTAssertEqual(TemporaryBookClosing.standard, .askWhenChanged)
        // What config.json stores never changes, and a value that it can't read is the second choice.
        XCTAssertEqual(TemporaryBookClosing.allCases.map(\.rawValue), ["Delete Silently", "Ask When Changed", "Always Ask"])
        XCTAssertEqual(ConfigService.AppConfig().temporaryBookClosing, .askWhenChanged)
        for stored in [#"{"temporaryBookClosing": "Always Ask"}"#, #"{"temporaryBookClosing": "Shred"}"#, "{}"] {
            let config = try JSONDecoder().decode(ConfigService.AppConfig.self, from: Data(stored.utf8))
            XCTAssertEqual(config.temporaryBookClosing, stored.contains("Always") ? .alwaysAsk : .askWhenChanged, stored)
        }
        XCTAssertEqual(TemporaryBookClosing.allCases.count, 3)
        let asked = TemporaryBookClosing.allCases.map { [$0.asks(changed: false), $0.asks(changed: true)] }
        XCTAssertEqual(asked, [[false, false], [false, true], [true, true]])
    }

    /// A registry that no test gave a setting asks as config.json says, at each question anew.
    @MainActor
    func testTheRegistryAsksAsTheStoredSettingSays() throws {
        let config = ConfigService.shared
        let stored = config.config.temporaryBookClosing
        addTeardownBlock { @MainActor in config.config.temporaryBookClosing = stored }
        let sessions = TemporaryBookSessions()
        let (id, _, _) = try open(in: sessions)
        config.config.temporaryBookClosing = .askWhenChanged
        XCTAssertFalse(sessions.asksBeforeClosing(id))
        config.config.temporaryBookClosing = .alwaysAsk
        XCTAssertTrue(sessions.asksBeforeClosing(id))
        sessions.noteChanged(id)
        config.config.temporaryBookClosing = .deleteSilently
        XCTAssertFalse(sessions.asksBeforeClosing(id))
        sessions.endAll()
    }

    // MARK: - An open book

    /// Saving the place changes nothing. A bookmark does, for good: taking it away again leaves the book changed, and the
    /// mark in its folder says so to the next start.
    @MainActor
    func testABookmarkCountsAndThePlaceDoesNot() throws {
        let sessions = TemporaryBookSessions()
        let (id, library, mark) = try open(in: sessions)
        let setting = ClosingSetting()
        sessions.closing = { setting.choice }

        library.persistReadingPosition(bookID: id, position: ReadingPosition(chapterIndex: 0, characterOffset: 12))
        library.markBookOpened(id)
        XCTAssertFalse(sessions.isChanged(id))
        XCTAssertFalse(isThere(mark))
        XCTAssertFalse(sessions.asksBeforeClosing(id))
        setting.choice = .alwaysAsk
        XCTAssertTrue(sessions.asksBeforeClosing(id))
        setting.choice = .askWhenChanged

        XCTAssertTrue(library.addBookmark(bookID: id, chapterIndex: 0, characterOffset: 5, label: "the mail"))
        XCTAssertTrue(sessions.isChanged(id))
        XCTAssertTrue(isThere(mark))
        XCTAssertTrue(sessions.asksBeforeClosing(id))
        let bookmark = try XCTUnwrap(library.bookByID(id)?.bookmarks.first)
        XCTAssertTrue(library.removeBookmark(bookID: id, bookmarkID: bookmark.id))
        XCTAssertTrue(sessions.isChanged(id), "taking a change back was work too")
        setting.choice = .deleteSilently
        XCTAssertFalse(sessions.asksBeforeClosing(id))

        // Nothing is known, and nothing asked, of a book that isn't open here.
        XCTAssertFalse(sessions.isChanged(UUID()))
        setting.choice = .alwaysAsk
        XCTAssertFalse(sessions.asksBeforeClosing(UUID()))
        sessions.noteChanged(UUID())
        try library.home.waitForSaves()
        sessions.endAll()
        XCTAssertFalse(isThere(mark.deletingLastPathComponent()))
    }

    /// A quit asks about the changed books alone, by title. Delete for all lets them go as the app ends. A book that had
    /// a question and got no answer stays on the disk with its mark, and one that changed after its answer is asked
    /// about again.
    @MainActor
    func testAQuitAsksOnceAndKeepsWhatNobodyAnswered() throws {
        let sessions = TemporaryBookSessions()
        let plain = try open("Plain.txt", in: sessions)
        let first = try open("Anchorage.txt", in: sessions)
        let second = try open("Breakwater.txt", in: sessions)
        for book in [first, second] {
            XCTAssertTrue(book.library.addBookmark(bookID: book.id, chapterIndex: 0, characterOffset: 1))
            try book.library.home.waitForSaves()
        }
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [first.id, second.id])

        // The system ends the session: nothing was asked, so the changed books stay for the next start.
        sessions.endForTermination()
        XCTAssertFalse(sessions.holds(plain.id))
        XCTAssertFalse(isThere(plain.mark.deletingLastPathComponent()))
        XCTAssertEqual(sessions.bookIDs, [first.id, second.id])
        XCTAssertTrue(isThere(first.mark))

        // The listener answers Delete for both, and the quit is then cancelled elsewhere.
        sessions.noteDeleteAtQuit([first.id, second.id])
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [])
        XCTAssertTrue(first.library.addBookmark(bookID: first.id, chapterIndex: 0, characterOffset: 2))
        try first.library.home.waitForSaves()
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [first.id], "it changed after the answer")
        XCTAssertTrue(sessions.asksBeforeClosingWindow(of: second.id), "a window asks for itself")
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [first.id, second.id])
        sessions.noteDeleteAtQuit([first.id, second.id])
        sessions.forgetDeletesAtQuit()
        XCTAssertEqual(sessions.booksToAskAboutAtQuit.map(\.id), [first.id, second.id], "the quit was cancelled")

        sessions.noteDeleteAtQuit([second.id])
        sessions.endForTermination()
        XCTAssertEqual(sessions.bookIDs, [first.id])
        XCTAssertFalse(isThere(second.mark.deletingLastPathComponent()))
        XCTAssertTrue(isThere(first.mark))
        sessions.endAll()
        XCTAssertFalse(isThere(first.mark.deletingLastPathComponent()))
    }

    // MARK: - The next start

    /// A changed book that was open when TextMouth ended without a word comes back at the next start as it was, changed
    /// and with its bookmark. After two such starts in a row the Mac leaves it alone on the disk, until an end that was clean.
    /// An unchanged book, and a folder whose record can't be read, never come back, and the second one stays.
    @MainActor
    func testAChangedBookComesBackAfterAnEndWithoutAWord() throws {
        /// The owners that a start finds for `folder` alone: other tests' books are none of this one's business.
        func found(in folder: URL) -> [TemporaryBook] {
            TemporaryBookSessions.changedBooksLeft().filter { $0.imported.book.home.directory?.lastPathComponent == folder.lastPathComponent }
        }
        var sessions: TemporaryBookSessions? = TemporaryBookSessions()
        let changed = try open("Changed.txt", in: try XCTUnwrap(sessions))
        let plain = try open("Plain.txt", in: try XCTUnwrap(sessions))
        let folder = changed.mark.deletingLastPathComponent()
        let untouched = plain.mark.deletingLastPathComponent()
        XCTAssertTrue(changed.library.addBookmark(bookID: changed.id, chapterIndex: 0, characterOffset: 2, label: "the mail"))
        try changed.library.home.waitForSaves()
        addTeardownBlock {
            for left in [folder, untouched] { try? FileManager.default.removeItem(at: left) }
        }

        // TextMouth ends without a word: nothing is ended, and the registry is gone.
        sessions = nil
        TemporaryBook.waitForRemovals()
        XCTAssertTrue(isThere(changed.mark))

        for start in 1...TemporaryBookSessions.reopeningLimit {
            let next = TemporaryBookSessions()
            let owners = found(in: folder)
            XCTAssertEqual(owners.count, 1, "start \(start)")
            XCTAssertEqual(next.takeBack(owners), [changed.id])
            XCTAssertTrue(next.isChanged(changed.id))
            XCTAssertTrue(next.asksBeforeClosing(changed.id))
            XCTAssertEqual(next.library(ofBook: changed.id)?.bookByID(changed.id)?.bookmarks.map(\.label), ["the mail"])
        }
        TemporaryBook.waitForRemovals()
        // Only the Mac counts its starts: the iPhone opens none by itself, and asks about the book every time.
        XCTAssertEqual(found(in: folder).count, ThisDevice.isPhone ? 1 : 0, "it was opened again twice, and TextMouth ended twice")
        XCTAssertEqual(found(in: untouched).count, 0, "nobody changed it")
        XCTAssertTrue(isThere(changed.mark), "a book left alone is still the listener's")

        // An owner that is lost unclaimed takes nothing away either.
        _ = try TemporaryBook.reopen(at: folder)
        TemporaryBook.waitForRemovals()
        XCTAssertTrue(isThere(changed.mark))

        // An end that was clean, with the question unanswered: the next start opens the book again.
        let last = TemporaryBookSessions()
        XCTAssertEqual(last.takeBack([try TemporaryBook.reopen(at: folder)]), [changed.id])
        XCTAssertEqual(last.takeBack([try TemporaryBook.reopen(at: folder)]), [], "an open book was taken a second time")
        last.endForTermination()
        XCTAssertTrue(last.holds(changed.id))
        XCTAssertEqual(found(in: folder).count, 1)

        // A record that can't be read: no book comes back, and the folder stays for whoever can read it.
        try Data("{".utf8).write(to: folder.appendingPathComponent("Book.tmb/bookInfo.json"))
        XCTAssertEqual(found(in: folder).count, 0)
        XCTAssertThrowsError(try TemporaryBook.reopen(at: folder))
        XCTAssertTrue(isThere(changed.mark))
        // No folder elsewhere is taken for a home.
        XCTAssertThrowsError(try LibraryHome.reopened(at: sources))
    }

    /// What a start finds among the temporary books, in random mixtures: a changed book stays, an unchanged or half
    /// imported one, a folder on its way out and the empty file that kept a name go, and so does nothing else: not a link,
    /// what it leads to, a loose file, or a folder that this run made. Compared with a small model of what should be left.
    func testAStartClearsOnlyWhatNobodyWouldMiss() throws {
        let parent = MachineLocalPaths.temporaryBooks
        let files = FileManager.default
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let outside = sources.appendingPathComponent("Outside", isDirectory: true)
        try files.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data("kept".utf8).write(to: outside.appendingPathComponent("Kept.txt"))
        let before = try ItemOnDisk.all(in: sources)
        var random = SystemRandomNumberGenerator()
        enum Kind: CaseIterable { case changed, unchanged, halfImported, leaving, link, file, keptName, thisRun }

        for round in 0..<12 {
            var made: [URL] = []
            var expected: Set<String> = []
            defer { for item in made { try? files.removeItem(at: item) } }
            let kinds = Kind.allCases.filter { $0 != .thisRun }
            let early = (0..<Int.random(in: 1...6, using: &random)).compactMap { _ in kinds.randomElement(using: &random) }
            /// Makes one item of `kind` and notes whether the start should leave it.
            func make(_ kind: Kind) throws {
                let name = (kind == .leaving ? LibraryHome.removalPrefix : "") + UUID().uuidString
                let item = parent.appendingPathComponent(name)
                made.append(item)
                switch kind {
                case .link:
                    try files.createSymbolicLink(at: item, withDestinationURL: outside)
                case .file:
                    try Data("loose".utf8).write(to: item)
                case .keptName:
                    try Data().write(to: item)
                default:
                    try files.createDirectory(at: item, withIntermediateDirectories: false)
                    if kind != .halfImported {
                        let package = item.appendingPathComponent("Book.tmb", isDirectory: true)
                        try files.createDirectory(at: package, withIntermediateDirectories: false)
                        try Data("text".utf8).write(to: package.appendingPathComponent("content.md"))
                        try files.createSymbolicLink(at: item.appendingPathComponent("Link"), withDestinationURL: outside)
                    }
                    if kind == .changed || kind == .leaving {
                        try Data().write(to: item.appendingPathComponent(TemporaryBookSessions.changedMarkName))
                    }
                }
                if [.changed, .link, .file, .thisRun].contains(kind) { expected.insert(name) }
            }
            try early.forEach(make)
            // The disk keeps a folder's date to the second on some volumes.
            let launch = Date().addingTimeInterval(1.5)
            Thread.sleep(forTimeInterval: 2.5)
            try make(.thisRun)

            TemporaryBookSessions.clearLeftovers(madeBefore: launch)
            let left = Set(try files.contentsOfDirectory(atPath: parent.path)).intersection(made.map(\.lastPathComponent))
            XCTAssertEqual(left, expected, "round \(round): \(early)")
            XCTAssertEqual(try ItemOnDisk.all(in: sources), before, "round \(round)")
        }
    }

    // MARK: - Whole lives

    /// What a small model expects of one temporary book.
    private struct ExpectedBook {
        let folder: URL
        /// Whether the listener changed something in it, which its mark says.
        var isChanged = false
        /// Whether the registry of this run has it.
        var isOpen = true
        /// The Mac's starts that opened it again without a clean end since.
        var tries = 0
    }

    /// Books are made, changed, closed as the iPhone closes them, deleted, cut off by an end without a word and kept or
    /// cleared by an end that was clean, each followed by a new start, in random order. After every step the disk and the
    /// registry hold exactly what a small model expects: an unchanged book never outlives its run, a changed one is never
    /// lost without Delete, and no book is in two registries' hands.
    @MainActor
    func testRandomLivesLeaveWhatAModelExpects() throws {
        var random = SystemRandomNumberGenerator()
        for round in 0..<6 {
            var sessions = TemporaryBookSessions()
            var expected: [UUID: ExpectedBook] = [:]
            var gone: [URL] = []
            var made = 0
            var log: [String] = []
            defer {
                sessions.endAll()
                for book in expected.values { try? FileManager.default.removeItem(at: book.folder) }
            }
            /// A new start: the leftovers go, and the changed books come back, as far as the Mac's count lets them.
            func start() {
                sessions = TemporaryBookSessions()
                TemporaryBook.waitForRemovals()
                TemporaryBookSessions.clearLeftovers(madeBefore: .distantFuture)
                for (id, book) in expected where !book.isChanged {
                    gone.append(book.folder)
                    expected[id] = nil
                }
                let names = Set(expected.values.map(\.folder.lastPathComponent))
                let owners = TemporaryBookSessions.changedBooksLeft().filter {
                    names.contains($0.imported.book.home.directory?.lastPathComponent ?? "")
                }
                let back = Set(sessions.takeBack(owners))
                for (id, book) in expected {
                    let comes = ThisDevice.isPhone || book.tries < TemporaryBookSessions.reopeningLimit
                    XCTAssertEqual(back.contains(id), comes, "round \(round): \(log)")
                    expected[id]?.isOpen = comes
                    if comes, !ThisDevice.isPhone { expected[id]?.tries += 1 }
                }
            }

            for _ in 0..<Int.random(in: 6...14, using: &random) {
                let open = expected.filter { $0.value.isOpen }.keys.sorted { $0.uuidString < $1.uuidString }
                let chosen = open.randomElement(using: &random)
                switch Int.random(in: 0..<6, using: &random) {
                case 0:
                    made += 1
                    let owner = try TemporaryBook.make(from: note("Round \(round) Book \(made).txt"))
                    let folder = try directory(of: owner.imported.book)
                    expected[try XCTUnwrap(sessions.begin(owner))] = ExpectedBook(folder: folder)
                    log.append("made")
                case 1:
                    guard let chosen, let library = sessions.library(ofBook: chosen) else { continue }
                    XCTAssertTrue(library.addBookmark(bookID: chosen, chapterIndex: 0, characterOffset: made))
                    try library.home.waitForSaves()
                    expected[chosen]?.isChanged = true
                    log.append("changed")
                case 2:
                    guard let chosen, let book = expected[chosen] else { continue }
                    let asked = sessions.readerClosedAskingAfterwards(ofBook: chosen)
                    XCTAssertEqual(asked?.id, book.isChanged ? chosen : nil, "round \(round): \(log)")
                    if !book.isChanged {
                        gone.append(book.folder)
                        expected[chosen] = nil
                    }
                    log.append("closed")
                case 3:
                    guard let chosen, let book = expected[chosen] else { continue }
                    sessions.end(chosen)
                    gone.append(book.folder)
                    expected[chosen] = nil
                    log.append("deleted")
                case 4:
                    log.append("ended without a word")
                    start()
                default:
                    log.append("ended cleanly")
                    sessions.endForTermination()
                    // What stays in the registry saw a clean end, and the Mac's count of it begins anew.
                    for (id, book) in expected where book.isOpen && book.isChanged { expected[id]?.tries = 0 }
                    start()
                }

                TemporaryBook.waitForRemovals()
                for folder in gone { XCTAssertFalse(isThere(folder), "round \(round): \(log)") }
                XCTAssertEqual(sessions.bookIDs, Set(expected.filter { $0.value.isOpen }.keys), "round \(round): \(log)")
                for (id, book) in expected {
                    XCTAssertTrue(isThere(book.folder.appendingPathComponent("Book.tmb")), "round \(round): \(log)")
                    let mark = book.folder.appendingPathComponent(TemporaryBookSessions.changedMarkName)
                    XCTAssertEqual(isThere(mark), book.isChanged, "round \(round): \(log)")
                    XCTAssertEqual(sessions.isChanged(id), book.isChanged && book.isOpen, "round \(round): \(log)")
                }
            }
        }
    }
}
