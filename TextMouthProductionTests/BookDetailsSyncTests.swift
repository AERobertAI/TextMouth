import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A book's series, its number there, and its narrator between devices
/// (FR110, FR114): each travels as a shared value of its own
/// (`BookSharedValues.details`) with the note that a person typed it, is
/// written to the other device's row with nothing read again, and passes
/// through a TextMouth that doesn't know it.
final class BookDetailsSyncTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    /// A book whose file named the series "Harbour Almanacs", 4 and whose
    /// narrator the person typed.
    private func detailedBook(id: UUID = UUID()) -> Book {
        var book = Fixtures.book(id: id)
        book.details = BookDetails(NamedDetails(series: "Harbour Almanacs", number: "4"))
        book.details[.narrator] = "Odile Przybylski"
        book.markEditedByHand([.narrator])
        return book
    }

    /// The key a detail of the book `id` travels under.
    private func key(_ id: UUID, _ detail: Book.MetadataField) -> SyncKey {
        .bookValue(id, name: detail.rawValue)
    }

    // MARK: - Projecting

    /// The names beyond the first reach both an existing row and a new
    /// placeholder without downloading the EPUB. The same registers need
    /// no second change, and hand edits retain their priority (B395).
    func testCoauthorsTravelBesideTheFirstName() throws {
        var sent = Fixtures.book(author: "Duval, Jo")
        let others = ["Olive Dias", "Ramos, Eric"]
        sent.details.authors = [sent.author] + others
        let key = SyncKey.bookValue(sent.id, name: "coauthors")
        XCTAssertTrue(key.isReadFromFile)
        for typed in [false, true] {
            if typed {
                sent.applyMetadataEdit(Book.MetadataEdit(opened: [.author: sent.author], saved: [.author: "Jo Duval"]))
            }
            let projection = SyncProjection.of(Fixtures.library(books: [sent]), contents: [sent.id: Fixtures.content(of: sent)])
            XCTAssertEqual(projection.values[.book(sent.id, .author)], .string(sent.author))
            XCTAssertEqual(projection.values[key], .array(others.map(JSONValue.string)))
            XCTAssertEqual(projection.byHand.contains(key), typed)
            let winners = Fixtures.registers(projection.values.map {
                Fixtures.entry($0.key, $0.value, wall: 1, byHand: projection.byHand.contains($0.key))
            })
            let initial = Fixtures.library(books: [Fixtures.book(id: sent.id)])
            let application = SyncMerge.apply(winners, to: initial, voices: nil)
            let landed = SyncRowMerge.make(applying: application, start: initial, current: initial, added: [])
            let placeholder = SyncMerge.apply(winners, to: Fixtures.library(), voices: nil)
            XCTAssertTrue(application.appliedKeys.contains(key))
            XCTAssertTrue(placeholder.appliedKeys.contains(key))
            for book in [landed.library.books.first, placeholder.booksToAdd.first?.book] {
                let row = try XCTUnwrap(book)
                XCTAssertEqual(row.authorNames, [sent.author] + others)
                XCTAssertEqual(row.fieldsEditedByHand.contains(.author), typed)
                XCTAssertTrue(row.matchesAuthor { $0 == "Ramos, Eric" })
                let again = SyncMerge.apply(winners, to: Fixtures.library(books: [row]), voices: nil)
                XCTAssertEqual(again.library.books.first, row)
                XCTAssertTrue(again.sharedValueUpdates.isEmpty)
            }
        }
    }

    /// Older peers can send the primary author alone. A missing list or
    /// an unreadable one must not clear names. An explicit clear must,
    /// even if the old list is still in a separate register.
    func testAnOlderPeerCanClearButDoesNotLoseCoauthorsOnRename() throws {
        var mine = Fixtures.book(author: "Jo Duval")
        mine.details.authors = [mine.author, "Nadia Sato"]
        let key = SyncKey.bookValue(mine.id, name: "coauthors")
        let author = SyncKey.book(mine.id, .author)
        let old = Fixtures.entry(key, .array([.string("Nadia Sato")]), wall: 1)
        let renamed = Fixtures.entry(author, .string("Duval, Jo"), wall: 2, byHand: true)
        let cleared = Fixtures.entry(author, .string(Book.unknownAuthor), wall: 3, byHand: true)
        let library = Fixtures.library(books: [mine])
        let base = Fixtures.presence(of: mine, wall: 1)
        let changed = SyncMerge.apply(Fixtures.registers(base + [renamed]), to: library, voices: nil)
        XCTAssertEqual(changed.library.books.first?.authorNames, ["Duval, Jo", "Nadia Sato"])
        let empty = SyncMerge.apply(Fixtures.registers(base + [cleared, old]), to: library, voices: nil)
        let merged = SyncRowMerge.make(applying: empty, start: library, current: library, added: [])
        let row = try XCTUnwrap(merged.library.books.first)
        XCTAssertTrue(row.authorNames.isEmpty)
        XCTAssertEqual(row.details.authors, [])
        XCTAssertEqual(SyncProjection.of(merged.library, contents: [:]).values[key], .array([]))

        let invalid = Fixtures.entry(key, .array([.string("Other"), .integer(7)]), wall: 4)
        let kept = SyncMerge.apply(Fixtures.registers(base + [invalid]), to: library, voices: nil)
        XCTAssertEqual(kept.library.books.first?.details, mine.details)
        XCTAssertFalse(kept.appliedKeys.contains(key))

        var typed = Fixtures.book(id: mine.id, author: "Jo Duval")
        typed.markEditedByHand([.author])
        let own = SyncMerge.apply(Fixtures.registers(base + [old]), to: Fixtures.library(books: [typed]), voices: nil)
        XCTAssertNil(own.library.books.first?.details.authors)
    }

    /// Each detail a book has is a key of its own, the typed one noted as a
    /// person's; one cleared by hand is an empty text; and a book nothing
    /// has named a detail of projects no key, so a library of such books
    /// sends nothing at its first sync after the upgrade.
    func testEachDetailIsProjectedWithItsNote() {
        var book = detailedBook()
        book.details[.series] = ""
        book.markEditedByHand([.series])
        let plain = Fixtures.book()
        let projection = SyncProjection.of(Fixtures.library(books: [book, plain]), contents: [:])

        XCTAssertEqual(projection.values[key(book.id, .series)], .string(""))
        XCTAssertEqual(projection.values[key(book.id, .seriesNumber)], .string("4"))
        XCTAssertEqual(projection.values[key(book.id, .narrator)], .string("Odile Przybylski"))
        // As sets: `filter` beside a plain list gives an array, in the order of the keys' hashes, which each run draws anew.
        XCTAssertEqual(projection.byHand.filter(\.isSharedValue), [key(book.id, .series), key(book.id, .narrator)] as Set)
        XCTAssertFalse(projection.values.keys.contains { $0.isSharedValue && $0.bookID == plain.id })
    }

    // MARK: - Applying

    /// Another device's details are written to the row, a typed one with its
    /// note, their keys applied at once: nothing is listed to be read again.
    /// A book new to the device has them in its first row.
    func testAnotherDevicesDetailsAreWrittenToTheRow() throws {
        let sent = detailedBook()
        let winners = Fixtures.registers(Fixtures.presence(of: sent, wall: 1) + [
            Fixtures.entry(key(sent.id, .series), .string("Harbour Almanacs"), wall: 5),
            Fixtures.entry(key(sent.id, .narrator), .string("Odile Przybylski"), wall: 5, byHand: true),
        ])
        for library in [Fixtures.library(books: [Fixtures.book(id: sent.id)]), Fixtures.library()] {
            let application = SyncMerge.apply(winners, to: library, voices: nil)
            let row = try XCTUnwrap(application.library.books.first ?? application.booksToAdd.first?.book)
            XCTAssertEqual(row.details[.series], "Harbour Almanacs")
            XCTAssertNil(row.details[.seriesNumber])
            XCTAssertEqual(row.details[.narrator], "Odile Przybylski")
            XCTAssertEqual(row.fieldsEditedByHand, [.narrator])
            XCTAssertTrue(application.appliedKeys.isSuperset(of: [key(sent.id, .series), key(sent.id, .narrator)]))
            XCTAssertTrue(application.sharedValueUpdates.isEmpty)
        }
    }

    /// Details the row holds that this TextMouth can't read are neither sent
    /// nor written over; and a value that is no text leaves the book its own.
    func testWhatCannotBeReadIsLeftAlone() throws {
        let plain = Fixtures.book()
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(plain)) as? [String: Any])
        stored["details"] = ["narrator": ["first": "Odile"]]
        let later = try JSONDecoder().decode(Book.self, from: JSONSerialization.data(withJSONObject: stored))
        XCTAssertTrue(later.hasUnreadableDetails)
        XCTAssertFalse(SyncProjection.of(Fixtures.library(books: [later]), contents: [:]).values.keys.contains(where: \.isSharedValue))

        let narrator = key(plain.id, .narrator)
        let coauthors = SyncKey.bookValue(plain.id, name: "coauthors")
        let winners = Fixtures.registers(Fixtures.presence(of: plain, wall: 1) + [
            Fixtures.entry(narrator, .string("Benedikt Vandersloot"), wall: 5),
            Fixtures.entry(coauthors, .array([.string("Nadia Sato")]), wall: 5),
        ])
        let left = SyncMerge.apply(winners, to: Fixtures.library(books: [later]), voices: nil)
        XCTAssertEqual(left.library.books.first?.unreadableFields["details"], later.unreadableFields["details"])
        XCTAssertFalse(left.appliedKeys.contains(narrator))
        XCTAssertFalse(left.appliedKeys.contains(coauthors))

        let mine = detailedBook(id: plain.id)
        for value in [JSONValue.null, .integer(4)] {
            let other = Fixtures.registers(Fixtures.presence(of: plain, wall: 1) + [Fixtures.entry(narrator, value, wall: 5)])
            let kept = SyncMerge.apply(other, to: Fixtures.library(books: [mine]), voices: nil)
            XCTAssertEqual(kept.library.books.first?.details, mine.details)
            XCTAssertFalse(kept.appliedKeys.contains(narrator))
        }
    }

    /// A row whose file named the narrator the person typed on the other
    /// device takes the note alone, so no later reading of its file writes
    /// over it.
    func testTheNoteComesToARowWithTheSameValue() throws {
        let sent = detailedBook()
        var mine = sent
        mine.details = BookDetails(NamedDetails(series: "Harbour Almanacs", number: "4", narrators: ["Odile Przybylski"]))
        let library = Fixtures.library(books: [mine])
        let winners = Fixtures.registers(Fixtures.presence(of: sent, wall: 1) + [
            Fixtures.entry(key(sent.id, .narrator), .string("Odile Przybylski"), wall: 5, byHand: true),
        ])
        let application = SyncMerge.apply(winners, to: library, voices: nil)
        let merge = SyncRowMerge.make(applying: application, start: library, current: library, added: [])
        XCTAssertEqual(merge.changedBookIDs, [sent.id])
        XCTAssertEqual(merge.library.books.first?.details, sent.details)
        XCTAssertTrue(merge.staleBookIDs.isEmpty)
    }

    // MARK: - Two devices

    /// The person types a narrator on one device and a series on the other
    /// while they are apart, and both stay on both, with their notes. A
    /// later reading of the file on either never writes over them, and
    /// nothing that arrived is sent back.
    func testDetailsTypedOnTwoDevicesBothStay() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("book-details"))
        let id = UUID()
        let plain = Fixtures.library(books: [Fixtures.book(id: id)])
        var onMac = try await world.sync(world.mac.engine, holding: plain).library
        var onPhone = try await world.sync(world.phone.engine, holding: plain).library

        onMac.edit(id) { $0.applyMetadataEdit(Book.MetadataEdit(opened: [:], saved: [.narrator: "Odile Przybylski"])) }
        onMac = try await world.sync(world.mac.engine, holding: onMac).library
        // The iPhone's launch refresh names both from the file, later than the Mac's edit, and then the person types the series.
        onPhone.edit(id) {
            $0.details = BookDetails(NamedDetails(series: "Almanacs", narrators: ["Computer Voice"]))
            $0.applyMetadataEdit(Book.MetadataEdit(opened: [.series: "Almanacs"], saved: [.series: "Harbour Almanacs"]))
        }
        onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
        let mac = try await world.sync(world.mac.engine, holding: onMac)
        let phone = try await world.sync(world.phone.engine, holding: onPhone)

        for (library, sentBack) in [mac, phone] {
            let row = try XCTUnwrap(library.books.first)
            XCTAssertEqual(row.details[.series], "Harbour Almanacs")
            XCTAssertEqual(row.details[.narrator], "Odile Przybylski")
            XCTAssertEqual(row.fieldsEditedByHand, [.series, .narrator])
            XCTAssertEqual(sentBack, 0)
        }
    }

    /// A detail the person changes here while another device's is being
    /// applied stays, and is sent as the newer word; the other details
    /// arrive.
    func testADetailChangedMeanwhileStays() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("book-details-meanwhile"))
        let sent = detailedBook()
        _ = try await world.sync(world.mac.engine, holding: Fixtures.library(books: [sent]))

        let phone = try await world.sync(world.phone.engine, holding: Fixtures.library(books: [Fixtures.book(id: sent.id)])) { library in
            library.edit(sent.id) {
                $0.applyMetadataEdit(Book.MetadataEdit(opened: [:], saved: [.narrator: "Benedikt Vandersloot"]))
            }
        }

        let row = try XCTUnwrap(phone.library.books.first)
        XCTAssertEqual(row.details[.narrator], "Benedikt Vandersloot")
        XCTAssertEqual(row.details[.series], "Harbour Almanacs")
        XCTAssertEqual(phone.sentBack, 1)
    }

    /// The first launch of a TextMouth that reads the details takes them from
    /// the file of every book, one that the other device removed meanwhile
    /// included. Nobody chose them, so the book stays removed on both:
    /// whether this device records them before it hears of the removal or
    /// after, and whether or not the other one had sent its own before it. The
    /// details of the book that nobody removed reach the other device.
    func testDetailsReadFromTheFileNeverBringARemovedBookBack() async throws {
        for hearsFirst in [false, true] {
            for macSentThem in [false, true] {
                let what = "the removal heard of \(hearsFirst ? "first" : "later"), the Mac's own details \(macSentThem ? "" : "not ")sent"
                let gone = UUID(), stays = UUID()
                let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("book-details-removed"))
                var (onMac, onPhone) = try await plainLibraries(of: [gone, stays], in: world)
                if macSentThem {
                    refresh(&onMac)
                    onMac = try await world.sync(world.mac.engine, holding: onMac).library
                    // The iPhone's TextMouth has them in its registers, and does not know them.
                    _ = try await world.phone.engine.exchange(in: world.folder)
                }
                onMac.removeBook(id: gone)
                onMac = try await world.sync(world.mac.engine, holding: onMac).library

                if hearsFirst { _ = try await world.phone.engine.exchange(in: world.folder) }
                refresh(&onPhone)
                onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
                onMac = try await world.sync(world.mac.engine, holding: onMac).library

                XCTAssertEqual(onPhone.books.map(\.id), [stays], "on the iPhone, \(what)")
                XCTAssertEqual(onMac.books.map(\.id), [stays], "on the Mac, \(what)")
                XCTAssertEqual(onMac.books.first?.details[.narrator], "Computer Voice", what)
            }
        }
    }

    /// A narrator the person types after the other device removed the book is
    /// a wish to keep it, as any change they make is: it comes back there.
    func testATypedDetailBringsARemovedBookBack() async throws {
        let id = UUID()
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("book-details-typed-later"))
        var (onMac, onPhone) = try await plainLibraries(of: [id], in: world)
        onMac.removeBook(id: id)
        onMac = try await world.sync(world.mac.engine, holding: onMac).library

        refresh(&onPhone)
        onPhone.edit(id) { $0.applyMetadataEdit(Book.MetadataEdit(opened: [:], saved: [.narrator: "Odile Przybylski"])) }
        onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
        onMac = try await world.sync(world.mac.engine, holding: onMac).library

        for library in [onMac, onPhone] {
            XCTAssertEqual(library.books.map(\.id), [id])
            XCTAssertEqual(library.books.first?.details[.narrator], "Odile Przybylski")
        }
    }

    /// Two devices whose files of a book name different narrators show the
    /// same one after two syncs each, and still do after both start again.
    /// Where the iPhone had heard of the Mac's before it read its own file,
    /// that is the Mac's; where its row had taken the Mac's already, its
    /// file's, read later, replaces it, as a changed detail does.
    func testDevicesWithDifferentFilesAgreeOnTheDetails() async throws {
        enum Meeting: CaseIterable { case afterBothRead, heardOfTheMacs, tookTheMacs }
        for meeting in Meeting.allCases {
            let id = UUID()
            var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("book-details-files"))
            var (onMac, onPhone) = try await plainLibraries(of: [id], in: world)
            refresh(&onMac, narrator: "Computer Voice")
            onMac = try await world.sync(world.mac.engine, holding: onMac).library
            switch meeting {
            case .afterBothRead: break
            case .heardOfTheMacs: _ = try await world.phone.engine.exchange(in: world.folder)
            case .tookTheMacs:
                onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
                XCTAssertEqual(onPhone.books.first?.details[.narrator], "Computer Voice")
            }
            refresh(&onPhone, narrator: "Benedikt Vandersloot")

            for launch in ["at first", "after the next launch"] {
                for _ in 0..<2 {
                    onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
                    onMac = try await world.sync(world.mac.engine, holding: onMac).library
                }
                let macs = onMac.books.first?.details[.narrator], phones = onPhone.books.first?.details[.narrator]
                XCTAssertNotNil(macs, "\(meeting) \(launch)")
                XCTAssertEqual(macs, phones, "\(meeting) \(launch)")
                if meeting == .heardOfTheMacs { XCTAssertEqual(phones, "Computer Voice", launch) }
                if meeting == .tookTheMacs { XCTAssertEqual(phones, "Benedikt Vandersloot", launch) }
                try world.restart(\.mac)
                try world.restart(\.phone)
            }
        }
    }

    /// A newer reader can read a book's title, author, publisher, date, or
    /// narrator otherwise than the one before, as a braille title page. That
    /// is no person's word either: a book removed on the other device stays
    /// removed on both, and what was read of the other book reaches it.
    func testATitleReadOtherwiseNeverBringsARemovedBookBack() async throws {
        for hearsFirst in [false, true] {
            let what = "the removal heard of \(hearsFirst ? "first" : "later")"
            let gone = UUID(), stays = UUID()
            let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("book-title-removed"))
            var (onMac, onPhone) = try await plainLibraries(of: [gone, stays], in: world)
            refresh(&onMac)
            onMac = try await world.sync(world.mac.engine, holding: onMac).library
            onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
            onMac.removeBook(id: gone)
            onMac = try await world.sync(world.mac.engine, holding: onMac).library

            if hearsFirst { _ = try await world.phone.engine.exchange(in: world.folder) }
            readOtherwise(&onPhone)
            onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
            onMac = try await world.sync(world.mac.engine, holding: onMac).library

            for library in [onMac, onPhone] {
                XCTAssertEqual(library.books.map(\.id), [stays], what)
                let values = library.books.first.map { Book.MetadataField.values(in: $0.editableMetadata) } ?? [:]
                XCTAssertEqual(values.filter { Self.readOtherwise[$0.key] != nil }, Self.readOtherwise, what)
            }
        }
    }

    /// A title the person typed wins over one a newer reader read later on
    /// the other device, and one typed after the book was removed elsewhere
    /// brings it back.
    func testATypedTitleWinsAndBringsARemovedBookBack() async throws {
        let renamed = UUID(), removed = UUID()
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("book-title-typed"))
        var (onMac, onPhone) = try await plainLibraries(of: [renamed, removed], in: world)
        onMac.edit(renamed) { $0.applyMetadataEdit(Book.MetadataEdit(opened: [:], saved: [.title: "Harbour Tables"])) }
        onMac.removeBook(id: removed)
        onMac = try await world.sync(world.mac.engine, holding: onMac).library

        readOtherwise(&onPhone)
        onPhone.edit(removed) { $0.applyMetadataEdit(Book.MetadataEdit(opened: [:], saved: [.title: "Signal Flags"])) }
        onPhone = try await world.sync(world.phone.engine, holding: onPhone).library
        onMac = try await world.sync(world.mac.engine, holding: onMac).library

        for library in [onMac, onPhone] {
            let titles = Dictionary(library.books.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
            XCTAssertEqual(titles, [renamed: "Harbour Tables", removed: "Signal Flags"])
        }
    }

    /// What a newer reader reads of every book in `readOtherwise(_:)`.
    private static let readOtherwise: Book.MetadataValues = [
        .title: "Tide-Tables", .author: "O. Przybylski", .publisher: "Vandersloot & Daughters", .publicationDate: "1931",
        .narrator: "Benedikt Vandersloot",
    ]

    /// What the launch refresh gives every book of `library` once a newer reader reads its file otherwise.
    private func readOtherwise(_ library: inout Library) {
        for id in library.books.map(\.id) {
            library.edit(id) { book in
                for (field, value) in Self.readOtherwise { field.set(value, in: &book) }
            }
        }
    }

    /// Both devices' libraries once they share the books `ids`, which name no detail and whose files the Mac has sent.
    private func plainLibraries(of ids: [UUID], in world: SyncTwoDevices) async throws -> (mac: Library, phone: Library) {
        let plain = Fixtures.library(books: ids.map { Fixtures.book(id: $0) })
        _ = try await world.sync(world.mac.engine, holding: plain)
        for book in plain.books { try await world.mac.engine.recordContent(Fixtures.content(of: book), for: book.id) }
        let mac = try await world.sync(world.mac.engine, holding: plain).library
        return (mac, try await world.sync(world.phone.engine, holding: plain).library)
    }

    /// What the launch refresh gives every book of `library`, whose file names `narrator`.
    private func refresh(_ library: inout Library, narrator: String = "Computer Voice") {
        for id in library.books.map(\.id) {
            library.edit(id) { $0.details = BookDetails(NamedDetails(series: "Almanacs", narrators: [narrator])) }
        }
    }

    // MARK: - Older versions of TextMouth

    /// An older TextMouth between two that have the details reads what the
    /// one wrote, changes nothing of its book, and sends nothing back; and
    /// the snapshot it writes a day later gives another device every detail
    /// with its note, though the first device's own files are gone.
    ///
    /// This build stands in for the older one: the files in the folder, in
    /// the sync's own encoding, are shown to it with the details under names
    /// it doesn't know, as "series" is one to TextMouth 0.6.5 to 0.6.10.
    func testAnOlderTextMouthKeepsTheDetailsAndPassesThemOn() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("book-details-older"))
        var sent = detailedBook()
        sent.details.authors = [sent.author, "Dias, Olive"]
        let plain = Fixtures.book(id: sent.id)
        _ = try await world.sync(world.mac.engine, holding: Fixtures.library(books: [sent]))

        try renameDetails(in: world.folder, from: "", to: "later")
        let older = try await world.sync(world.phone.engine, holding: Fixtures.library(books: [plain]))
        XCTAssertEqual(older.library.books, [plain], "a name it doesn't know changes nothing of the book")
        XCTAssertEqual(older.sentBack, 0)

        // A day later the person renames the book there, and the device writes a snapshot of all it knows.
        let nextDay: @Sendable () -> Date = { Date().addingTimeInterval(86_410) }
        world.phone.engine = try SyncEngine(local: world.phone.files, identity: world.phone.identity, now: nextDay)
        var renamed = plain
        renamed.title = "Neap Tides"
        _ = try await world.sync(world.phone.engine, holding: Fixtures.library(books: [renamed]))
        let macID = await world.mac.engine.deviceID
        try FileManager.default.removeItem(at: world.folder.deviceFolder(macID))
        try renameDetails(in: world.folder, from: "later", to: "")

        let third = try SyncEngine(
            local: SyncLocalFiles(root: world.sandbox.appendingPathComponent("Third", isDirectory: true)),
            identity: SyncDeviceIdentity(name: "Third", platform: "test", appVersion: "0.7.0", installID: "install-third"),
            now: nextDay
        )
        let arrived = try await world.sync(third, holding: Fixtures.library(books: [plain]))
        let row = try XCTUnwrap(arrived.library.books.first)
        XCTAssertEqual(row.title, "Neap Tides")
        XCTAssertEqual(row.details, sent.details)
        XCTAssertEqual(row.fieldsEditedByHand, [.narrator])
    }

    /// Gives the details' names in every file of `folder` the prefix `new`
    /// for the prefix `old`.
    private func renameDetails(in folder: SyncFolder, from old: String, to new: String) throws {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: folder.root, includingPropertiesForKeys: nil))
        var renamed = 0
        for case let file as URL in files where file.pathExtension == "json" {
            var text = try String(contentsOf: file, encoding: .utf8)
            for name in BookSharedValues.details.map(\.name) {
                // The end of a key: `bookValue/<book id>/<name>`.
                let parts = text.components(separatedBy: "/\(old)\(name)\"")
                renamed += parts.count - 1
                text = parts.joined(separator: "/\(new)\(name)\"")
            }
            try Data(text.utf8).write(to: file)
        }
        XCTAssertGreaterThanOrEqual(renamed, 4, "the folder's files held no detail to rename")
    }
}
