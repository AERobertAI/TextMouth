import XCTest
@testable import TextMouth
@testable import TextMouthBase

/// The sync of books added from web addresses (FR69), between two devices
/// that share registers: the `source` register carries the address and the
/// reload interval and nothing a server said; a manual book travels as any
/// book does, with its address; a scheduled book stays off the backup and
/// is made on the other device from the registers alone, to be fetched
/// there; a change from manual to scheduled and back follows; and a
/// TextMouth before the register sees no book it can't hold. Pure but for
/// the package tests, which use a scratch library folder.
final class WebSourceSyncTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    /// The scratch folders this test made, removed afterwards.
    private var scratch: [URL] = []

    override func tearDownWithError() throws {
        for folder in scratch { try? FileManager.default.removeItem(at: folder) }
        try super.tearDownWithError()
    }

    // MARK: - Fixtures

    /// The address the books are said to come from.
    private static let address = WebTestPages.address

    /// A book added from the web on one device, reloaded every `hours`
    /// hours when given, with what its server said of its copy.
    private func webBook(reloadEvery hours: Int? = nil) -> Book {
        var source = WebSource(address: Self.address)
        source.etag = "\"v7\""
        source.digest = "abc123"
        source.lastChecked = Date(timeIntervalSince1970: 1_796_000_000)
        source.lastProblem = "The server is busy."
        source.failedReloads = 2
        source.reloadHours = hours
        var book = Fixtures.book(title: "Gazette")
        book.webSource = source
        return book
    }

    /// What one device records of `library`, stamped at `wall` by `device`:
    /// every key of its projection, with the content of `backedUp` books.
    private func recorded(_ library: Library, backedUp: [Book] = [], wall: Int64, device: String) -> [SyncEntry] {
        let contents = Dictionary(uniqueKeysWithValues: backedUp.map { ($0.id, Fixtures.content(of: $0)) })
        return SyncProjection.of(library, contents: contents).values.map {
            Fixtures.entry($0.key, $0.value, wall: wall, device: device)
        }
    }

    /// The value of `book`'s source register, as the projection gives it.
    private func sourceValue(of book: Book) -> JSONValue? {
        SyncProjection.of(Fixtures.library(books: [book]), contents: [:]).values[.book(book.id, .source)]
    }

    // MARK: - The Register

    /// The register holds the address and the interval, and nothing a
    /// server said; a book added any other way records none, though the
    /// applier still reads its null, so it can take another device's.
    func testTheSourceRegisterHoldsOnlyWhatAPersonDecided() throws {
        let scheduled = try XCTUnwrap(sourceValue(of: webBook(reloadEvery: 6)))
        XCTAssertEqual(SyncValueCoding.decode(SyncSourceValue.self, from: scheduled), SyncSourceValue(address: Self.address, reload: 6))
        guard case .object(let members) = scheduled else { return XCTFail("the source is no object") }
        XCTAssertEqual(Set(members.keys), ["address", "reload"])

        let manual = try XCTUnwrap(sourceValue(of: webBook()))
        XCTAssertEqual(SyncValueCoding.decode(SyncSourceValue.self, from: manual), SyncSourceValue(address: Self.address, reload: nil))
        XCTAssertNil(sourceValue(of: Fixtures.book()), "a book added any other way recorded a source")
        XCTAssertEqual(SyncBookValues.value(of: .source, in: Fixtures.book()), .null)
        XCTAssertEqual(SyncKey(text: SyncKey.book(Fixtures.id(7), .source).text), .book(Fixtures.id(7), .source))
    }

    /// Only a book from a web address records a source, so the register's
    /// arrival stamps no entry for each of the library's other books on the
    /// first sync after the upgrade, and an older TextMouth meets the new
    /// key only for books from the web.
    func testOnlyBooksFromTheWebRecordASource() {
        let plain = Fixtures.book(title: "Ledger")
        let web = webBook(reloadEvery: 6)
        let keys = SyncProjection.of(Fixtures.library(books: [plain, web]), contents: [:]).values.keys
        let sources = keys.filter { key in
            if case .book(_, .source) = key { return true }
            return false
        }
        XCTAssertEqual(sources, [.book(web.id, .source)])

        // A baseline a TextMouth before the register recorded (no source key at all) has no change to stamp now.
        let now = SyncProjection.of(Fixtures.library(books: [plain]), contents: [:])
        var recordedBefore = SyncProjection()
        recordedBefore.absorb(now.values.compactMap { key, value -> SyncEntry? in
            if case .book(_, .source) = key { return nil }
            return Fixtures.entry(key, value, wall: 1_000)
        })
        XCTAssertEqual(SyncMerge.changes(from: recordedBefore, to: now, atLaunch: false), [:])
    }

    /// A reload's own record (validators, check times, failures) changes no
    /// register, so a reload schedules no sync by itself.
    func testWhatAServerSaidIsNoChange() {
        let before = webBook(reloadEvery: 6)
        var after = before
        after.webSource?.etag = "\"v8\""
        after.webSource?.digest = "def456"
        after.webSource?.lastChecked = Date(timeIntervalSince1970: 1_796_100_000)
        after.webSource?.lastProblem = nil
        after.webSource?.failedReloads = nil
        after.webSource?.lastFailed = Date(timeIntervalSince1970: 1_796_100_000)
        let changes = SyncMerge.changes(
            from: SyncProjection.of(Fixtures.library(books: [before]), contents: [:]),
            to: SyncProjection.of(Fixtures.library(books: [after]), contents: [:]),
            atLaunch: false
        )
        XCTAssertNil(changes[.book(before.id, .source)])
    }

    /// A value the register can't hold changes nothing, and null never
    /// takes a web record away.
    func testTheRegisterIsSetOnlyByASource() {
        var book = webBook(reloadEvery: 6)
        XCTAssertTrue(SyncBookValues.set(.source, to: .null, in: &book))
        XCTAssertEqual(book.webSource?.reloadHours, 6, "null took the record away")
        XCTAssertFalse(SyncBookValues.set(.source, to: .string("https://news.example"), in: &book))
        XCTAssertFalse(SyncBookValues.set(.source, to: .integer(6), in: &book))
        XCTAssertEqual(book.webSource?.address, Self.address)
        // An interval a later TextMouth allows reads as never here.
        let later = SyncValueCoding.json(SyncSourceValue(address: Self.address, reload: 500))
        XCTAssertTrue(SyncBookValues.set(.source, to: later, in: &book))
        XCTAssertNil(book.webSource?.reloadHours)
    }

    // MARK: - Two Devices

    /// A manual book reaches the other device as any book does, from its
    /// uploaded content, and its row there holds the address, so Reload
    /// from Web is offered there too; nothing a server said crosses.
    func testAManualBookTravelsAsABookWithItsAddress() throws {
        let book = webBook()
        let mac = Fixtures.library(books: [book])
        let entries = recorded(mac, backedUp: [book], wall: 5, device: "mac")

        let onPhone = SyncMerge.apply(Fixtures.registers(entries), to: Fixtures.library(), voices: nil)

        XCTAssertTrue(onPhone.webBooksToAdd.isEmpty)
        let offered = try XCTUnwrap(onPhone.booksToAdd.first)
        XCTAssertEqual(offered.book.id, book.id)
        XCTAssertEqual(offered.book.webSource?.address, Self.address)
        XCTAssertNil(offered.book.webSource?.reloadHours)
        XCTAssertNil(offered.book.webSource?.etag)
        XCTAssertNil(offered.book.webSource?.lastProblem)
        XCTAssertEqual(offered.book.webSource?.awaitsFirstLoad, false, "a book the store holds is fetched from the store")
        XCTAssertTrue(offered.book.offersWebReload)
        XCTAssertTrue(onPhone.appliedKeys.contains(.book(book.id, .source)))
    }

    /// A scheduled book has no content in the registers; the other device
    /// makes its row from them, named and dated, waiting for its own fetch,
    /// under a checksum of its own; and the Mac's book stays off its backup.
    func testAScheduledBookIsMadeFromTheRegistersToBeFetchedThere() throws {
        let book = webBook(reloadEvery: 6)
        XCTAssertTrue(book.staysOffSyncBackup)
        XCTAssertFalse(webBook().staysOffSyncBackup)
        let entries = recorded(Fixtures.library(books: [book]), wall: 5_000, device: "mac")
        XCTAssertFalse(entries.contains { $0.key == .book(book.id, .content) })

        let onPhone = SyncMerge.apply(Fixtures.registers(entries), to: Fixtures.library(), voices: nil)

        XCTAssertTrue(onPhone.booksToAdd.isEmpty)
        let made = try XCTUnwrap(onPhone.webBooksToAdd.first)
        XCTAssertEqual(made.id, book.id)
        XCTAssertEqual(made.title, "Gazette")
        XCTAssertEqual(made.webSource?.address, Self.address)
        XCTAssertEqual(made.webSource?.reloadHours, 6)
        XCTAssertTrue(made.awaitsFirstWebLoad)
        XCTAssertTrue(made.staysOffSyncBackup)
        XCTAssertEqual(made.dateAdded, Date(timeIntervalSince1970: 5))
        XCTAssertEqual(made.md5Hash, "web-" + book.id.uuidString.lowercased())
        XCTAssertTrue(onPhone.movesPackages)
        XCTAssertTrue(onPhone.appliedKeys.contains(.book(book.id, .source)))
        XCTAssertTrue(onPhone.appliedKeys.contains(.book(book.id, .presence)))
        XCTAssertTrue(made.webSource?.isDue(at: Date()) == true, "the scheduled reloads would not fetch it")
        XCTAssertEqual(WebSourceWording.rowNote(for: made, isPhone: true), "Not loaded on this iPhone yet")
        XCTAssertEqual(WebSourceWording.rowNote(for: made, isPhone: false), "Not loaded on this Mac yet")
    }

    /// A device that already holds a book of the address adds no second
    /// one, and of two new books of one address every device adds the same.
    func testOneAddressStaysOneBook() {
        let theirs = webBook(reloadEvery: 6)
        let entries = recorded(Fixtures.library(books: [theirs]), wall: 5_000, device: "mac")

        let holding = SyncMerge.apply(Fixtures.registers(entries), to: Fixtures.library(books: [webBook()]), voices: nil)
        XCTAssertTrue(holding.webBooksToAdd.isEmpty)
        XCTAssertFalse(holding.appliedKeys.contains(.book(theirs.id, .source)), "a copy left out had its keys applied")

        let other = webBook(reloadEvery: 12)
        let both = entries + recorded(Fixtures.library(books: [other]), wall: 9_000, device: "ipad")
        let forward = SyncMerge.apply(Fixtures.registers(both), to: Fixtures.library(), voices: nil)
        let backward = SyncMerge.apply(Fixtures.registers(both.reversed()), to: Fixtures.library(), voices: nil)
        XCTAssertEqual(forward.webBooksToAdd.map(\.id), [theirs.id], "the older was not the one added")
        XCTAssertEqual(backward.webBooksToAdd.map(\.id), [theirs.id])
    }

    /// The scheduled books of a collection share an address. The first
    /// book on the receiving device only accounts for its own member.
    func testAnArchiveSendsEachMemberOnceWithItsWholePath() throws {
        var one = webBook(reloadEvery: 6)
        one.webSource?.archiveMember = ["Week.zip", "North/Log.txt"]
        var two = webBook(reloadEvery: 12)
        two.webSource?.archiveMember = ["Week.zip", "South/Log.txt"]
        let entries = recorded(Fixtures.library(books: [one, two]), wall: 5_000, device: "mac")
        let applied = SyncMerge.apply(Fixtures.registers(entries), to: Fixtures.library(books: [one]), voices: nil)
        XCTAssertEqual(applied.webBooksToAdd.map(\.id), [two.id])
        let copy = try XCTUnwrap(applied.webBooksToAdd.first?.webSource)
        XCTAssertEqual(copy.archiveMember, two.webSource?.archiveMember)
        XCTAssertEqual(copy.address, Self.address)
        XCTAssertNil(copy.etag)
        XCTAssertTrue(copy.awaitsFirstLoad)
    }

    /// An older TextMouth sends an interval without the path, which stays.
    /// A book replaced on another device by a file with an address of its
    /// own must lose it, or every reload here would refuse that file.
    func testAPathInAnArchiveStaysOnlyWithItsAddress() throws {
        var book = webBook(reloadEvery: 6)
        book.webSource?.archiveMember = ["North/Log.txt"]
        book.webSource?.lastModified = "Tue, 01 Dec 2026 10:00:00 GMT"
        book.webSource?.finalAddress = Self.address.appendingPathComponent("mirror")
        let earlier = book.webSource
        XCTAssertTrue(SyncBookValues.set(.source, to: SyncValueCoding.json(SyncSourceValue(address: Self.address, reload: 24)), in: &book))
        XCTAssertEqual(book.webSource?.archiveMember, ["North/Log.txt"], "an older device's interval took the path")
        XCTAssertEqual(book.webSource?.reloadHours, 24)
        XCTAssertEqual(book.webSource?.etag, earlier?.etag)
        XCTAssertEqual(book.webSource?.lastModified, earlier?.lastModified)
        XCTAssertEqual(book.webSource?.digest, earlier?.digest)

        let file = try XCTUnwrap(URL(string: "https://news.example/log.txt"))
        XCTAssertTrue(SyncBookValues.set(.source, to: SyncValueCoding.json(SyncSourceValue(address: file, reload: 24)), in: &book))
        XCTAssertEqual(book.webSource?.address, file)
        XCTAssertNil(book.webSource?.archiveMember, "a plain file kept the path in the archive before it")
        XCTAssertNil(book.webSource?.etag)
        XCTAssertNil(book.webSource?.lastModified)
        XCTAssertNil(book.webSource?.finalAddress)
        XCTAssertNil(book.webSource?.digest)
        XCTAssertNil(book.webSource?.lastProblem)
        XCTAssertNil(book.webSource?.failedReloads)
    }

    /// Compare the local record with the resource the last success
    /// described. A move forgets what its server said, even if a later move
    /// goes back. What file is held changes only with the member.
    func testOnlyTheSameArchiveMemberRetainsItsValidatorsAcrossSync() throws {
        let first = try XCTUnwrap(URL(string: "https://books.example/guides"))
        let second = try XCTUnwrap(URL(string: "https://books.example/guides/"))
        XCTAssertEqual(WebSource.comparisonKey(of: first), WebSource.comparisonKey(of: second))
        var book = webBook(reloadEvery: 6)
        book.webSource = WebSource(address: first)
        var address = first
        var path = ["Overview.txt"]
        book.webSource?.archiveMember = path
        var tag: String?
        var held: String?
        var random = SeededGenerator(state: 437)
        enum Step { case check, fail, move, member, interval, save }
        let order = Array(repeating: [Step.check, .check, .fail, .move, .member, .interval, .save], count: 10)
            .flatMap { $0.shuffled(using: &random) }
        for (index, step) in order.enumerated() {
            switch step {
            case .check:
                tag = "edition-\(index)"
                held = tag
                book.webSource?.etag = tag
                book.webSource?.digest = tag
                book.webSource?.lastFailed = nil
            case .fail:
                book.webSource?.lastFailed = Date(timeIntervalSince1970: TimeInterval(index))
            case .move, .member, .interval:
                if step == .move { address = address == first ? second : first }
                if step == .member {
                    path = path == ["Overview.txt"] ? ["Tasks.txt"] : ["Overview.txt"]
                    held = nil
                }
                if step != .interval { tag = nil }
                let incoming = SyncSourceValue(address: address, reload: index + 1, archiveMember: path)
                XCTAssertTrue(SyncBookValues.set(.source, to: SyncValueCoding.json(incoming), in: &book))
                if step != .interval { XCTAssertNil(book.webSource?.lastFailed) }
            case .save:
                let bytes = try JSONEncoder().encode(XCTUnwrap(book.webSource))
                book.webSource = try JSONDecoder().decode(WebSource.self, from: bytes)
            }
            XCTAssertEqual(book.webSource?.address, address)
            XCTAssertEqual(book.webSource?.archiveMember, path)
            XCTAssertEqual(book.webSource?.etag, tag, "step \(index)")
            XCTAssertEqual(book.webSource?.digest, held, "step \(index)")
        }
    }

    /// The interval a person sets on one device reaches the book on the
    /// other: manual to scheduled takes it off that device's backup too,
    /// and back to manual puts it on again; its own server's record stays.
    func testAChangeBetweenManualAndScheduledFollows() throws {
        let manual = webBook()
        var onPhone = manual
        onPhone.webSource?.etag = "\"phone\""
        let phone = Fixtures.library(books: [onPhone])

        var scheduled = manual
        scheduled.webSource?.reloadHours = 24
        let toScheduled = recorded(Fixtures.library(books: [scheduled]), backedUp: [scheduled], wall: 9, device: "mac")
        let applied = SyncMerge.apply(Fixtures.registers(toScheduled), to: phone, voices: nil, held: [manual.id: Fixtures.content(of: manual)])
        let row = try XCTUnwrap(applied.library.books.first)
        XCTAssertEqual(row.webSource?.reloadHours, 24)
        XCTAssertEqual(row.webSource?.etag, "\"phone\"", "the other device's change took this device's validators")
        XCTAssertTrue(row.staysOffSyncBackup)
        XCTAssertFalse(row.awaitsFirstWebLoad)
        XCTAssertTrue(applied.webBooksToAdd.isEmpty)

        let backToManual = recorded(Fixtures.library(books: [manual]), backedUp: [manual], wall: 12, device: "mac")
        let again = SyncMerge.apply(Fixtures.registers(toScheduled + backToManual), to: applied.library, voices: nil, held: [manual.id: Fixtures.content(of: manual)])
        XCTAssertNil(again.library.books.first?.webSource?.reloadHours)
        XCTAssertEqual(again.library.books.first?.staysOffSyncBackup, false)
    }

    /// The row merge sets the interval onto the library as it is now, and
    /// keeps an interval the person changed here meanwhile.
    func testTheRowMergeTakesTheIntervalUnlessItChangedHere() throws {
        let start = webBook()
        var merged = start
        merged.webSource?.reloadHours = 24
        let application = SyncApplication(
            library: Fixtures.library(books: [merged]), booksToAdd: [], booksToRemove: [], movesPackages: false,
            entriesToRecord: [:], appliedKeys: [.book(start.id, .source)]
        )
        let untouched = SyncRowMerge.make(
            applying: application, start: Fixtures.library(books: [start]), current: Fixtures.library(books: [start]), added: []
        )
        XCTAssertEqual(untouched.library.books.first?.webSource?.reloadHours, 24)

        var changedHere = start
        changedHere.webSource?.reloadHours = 2
        let stale = SyncRowMerge.make(
            applying: application, start: Fixtures.library(books: [start]), current: Fixtures.library(books: [changedHere]), added: []
        )
        XCTAssertEqual(stale.library.books.first?.webSource?.reloadHours, 2)
        XCTAssertTrue(stale.staleBookIDs.contains(start.id))
    }

    // MARK: - An Older TextMouth

    /// A TextMouth before the register reads no `source` key, and a
    /// scheduled book, which has no content, makes no row there: what an
    /// older applier requires of a new book is its content.
    func testAnOlderVersionIgnoresTheRegister() throws {
        let book = webBook(reloadEvery: 6)
        let entries = recorded(Fixtures.library(books: [book]), wall: 5_000, device: "mac")
        // The key's text is one an older `SyncKey(text:)` finds no field for, so its entry is left out there.
        XCTAssertEqual(SyncKey.book(book.id, .source).text, "book/\(book.id.uuidString.lowercased())/source")
        XCTAssertNil(SyncKey(text: "book/\(book.id.uuidString.lowercased())/aLaterField"), "an unknown field is no key")
        // Without the source entry, as an older TextMouth holds the registers, nothing is added: no content.
        let older = entries.filter { $0.key != .book(book.id, .source) }
        let application = SyncMerge.apply(Fixtures.registers(older), to: Fixtures.library(), voices: nil)
        XCTAssertTrue(application.booksToAdd.isEmpty)
        XCTAssertTrue(application.webBooksToAdd.isEmpty)
        // A change file holding the entry still reads here, key by key.
        let stored = try JSONEncoder().encode(entries)
        XCTAssertEqual(try JSONDecoder().decode([SyncEntry].self, from: stored).count, entries.count)
    }

    // MARK: - The Package That Waits

    /// The package of a scheduled book made on this device: its record and
    /// a marker, no pointer; it reads as a book whose files are away, and
    /// making it again changes nothing.
    func testTheWaitingPackageHoldsARecordAndAMarker() throws {
        let library = FileManager.default.temporaryDirectory.appendingPathComponent("WebSourceSync-\(UUID().uuidString)", isDirectory: true)
        scratch.append(library)
        try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
        var row = webBook(reloadEvery: 6)
        row.webSource?.awaitsFirstLoad = true
        row.filePath = ""
        row.tmbDirectoryName = ""

        let made = try SyncPlaceholder.makeWebPackage(for: row, libraryDirectory: library)
        let again = try SyncPlaceholder.makeWebPackage(for: made, libraryDirectory: library)

        XCTAssertEqual(again, made)
        XCTAssertFalse(made.tmbDirectoryName.isEmpty)
        let package = SyncPlaceholder.packageDirectory(of: made, in: library)
        let names = Set(try FileManager.default.contentsOfDirectory(atPath: package.path))
        XCTAssertTrue(names.isSuperset(of: ["bookInfo.json", SyncPlaceholder.webMarkerName]), "\(names.sorted())")
        XCTAssertFalse(names.contains(StorePointer.fileName), "the store holds no copy to point at")
        XCTAssertTrue(SyncPlaceholder.awaitsWebLoad(package))
        XCTAssertTrue(SyncPlaceholder.filesAreAway(package))
        XCTAssertTrue(SyncPlaceholder.isPlaceholder(package: package, contentFile: URL(fileURLWithPath: made.filePath)))
        XCTAssertNil(StoreFetch.pointer(in: package))
        XCTAssertEqual(try BookInfo.load(from: package).metadata.webSource?.awaitsFirstLoad, true)
        XCTAssertTrue(SyncPlaceholder.webMarkerName.hasPrefix("."), "the marker would count as a book's content")
    }
}
