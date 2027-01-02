import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

/// A book's shared values (FU25, `BookSharedValues`): the choices of how a book is read (its text
/// encoding, its braille table, its braille file characters) travel as registers of their own,
/// `bookValue/<book id>/<name>`. A device that has not read the book takes the value for its first
/// reading; one that has is handed the value to read the book again with; and a value a device
/// can't use leaves the book as it is.
final class SyncSharedValueTests: XCTestCase {
    private typealias Fixtures = SyncTestFixtures

    /// A text book that records the encoding a person chose.
    private func chosenBook(_ identifier: String = "koi8-r", id: UUID = UUID()) -> Book {
        var book = Fixtures.book(id: id)
        book.textEncodingRecord = TextEncodingRecord(identifier: identifier, source: .chosen)
        return book
    }

    /// The value of a chosen encoding, as a register holds it.
    private func chosenValue(_ identifier: String) -> JSONValue {
        .object(["encoding": .string(identifier), "source": .string("chosen")])
    }

    /// The key of a book's text encoding.
    private func encodingKey(_ id: UUID) -> SyncKey { .bookValue(id, name: "textEncoding") }

    // MARK: - The key

    /// A shared value's key is one line of text, read back as itself, and a name that is no name is no key.
    func testTheKeyIsWrittenAndReadBack() {
        let id = Fixtures.id(7)
        let key = SyncKey.bookValue(id, name: "textEncoding")
        XCTAssertEqual(key.text, "bookValue/00000000-0000-0000-0000-000000000007/textEncoding")
        XCTAssertEqual(SyncKey(text: key.text), key)
        XCTAssertEqual(key.bookID, id)
        XCTAssertTrue(key.isSharedValue)
        XCTAssertNil(SyncKey(text: "bookValue/00000000-0000-0000-0000-000000000007/"))
        XCTAssertNil(SyncKey(text: "bookValue/00000000-0000-0000-0000-000000000007/a.b"))
        XCTAssertNil(SyncKey(text: "bookValue/not-an-id/textEncoding"))
        // A later TextMouth's value is a key here too, kept and applied to nothing.
        XCTAssertNotNil(SyncKey(text: "bookValue/00000000-0000-0000-0000-000000000007/aLaterChoice"))
        XCTAssertNil(BookSharedValues.named("aLaterChoice"))
    }

    /// Every shared value's row keys are classified as that value's, so the table and the values agree.
    func testEachSharedValueIsClassifiedByItsRowKeys() {
        for shared in BookSharedValues.all {
            XCTAssertTrue(BookSharedValues.isName(shared.name), shared.name)
            for key in shared.rowKeys {
                XCTAssertEqual(BookDataTravel.rowKeys[key], .travels(shared.detail == nil ? .sharedValue(shared.name) : .details), key)
            }
        }
        // And every row key the table gives to a shared value is one of a value that exists.
        for (key, verdict) in BookDataTravel.rowKeys {
            guard case .travels(.sharedValue(let name)) = verdict else { continue }
            XCTAssertEqual(BookSharedValues.named(name)?.rowKeys.contains(key), true, "\(key) names the shared value \(name)")
        }
    }

    // MARK: - How much of the formatted text shows at once (FR95)

    /// The key of how much of a book's formatted text shows at once.
    private func scopeKey(_ id: UUID) -> SyncKey { .bookValue(id, name: "formattedTextScope") }

    /// The choice is the person's once made: a book nobody chose for sends nothing, and one gone back to
    /// a chapter says so, or the other devices would keep the page.
    func testHowMuchTextShowsIsSentOnceChosen() {
        var paged = Fixtures.book()
        paged.formattedTextScope = "page"
        var goneBack = Fixtures.book()
        goneBack.formattedTextScope = "chapter"
        let plain = Fixtures.book()
        let values = SyncProjection.of(Fixtures.library(books: [paged, goneBack, plain]), contents: [:]).values

        XCTAssertEqual(values[scopeKey(paged.id)], .string("page"))
        XCTAssertEqual(values[scopeKey(goneBack.id)], .string("chapter"))
        XCTAssertNil(values[scopeKey(plain.id)])
    }

    /// Another device's choice goes into the row at once, in a book held here and in one new here, with
    /// nothing read again. One only a later TextMouth knows goes in too, shows a chapter, and is sent on
    /// as it came. One that is no text changes nothing.
    func testAnotherDevicesChoiceOfHowMuchTextShowsIsWrittenToTheRow() throws {
        let sent = Fixtures.book()
        let held = Fixtures.library(books: [Fixtures.book(id: sent.id)])
        for scope in ["page", "aLaterScope"] {
            let winners = Fixtures.registers(Fixtures.presence(of: sent, wall: 1) + [
                Fixtures.entry(scopeKey(sent.id), .string(scope), wall: 5),
            ])
            for library in [held, Fixtures.library()] {
                let application = SyncMerge.apply(winners, to: library, voices: nil)
                let row = try XCTUnwrap(application.library.books.first ?? application.booksToAdd.first?.book)
                XCTAssertEqual(row.formattedTextScope, scope)
                XCTAssertTrue(application.appliedKeys.contains(scopeKey(sent.id)))
                XCTAssertTrue(application.sharedValueUpdates.isEmpty)
                XCTAssertEqual(SyncProjection.of(Fixtures.library(books: [row]), contents: [:]).values[scopeKey(sent.id)], .string(scope))
            }
            // The row the library holds by now takes it from the merge.
            let application = SyncMerge.apply(winners, to: held, voices: nil)
            let merge = SyncRowMerge.make(applying: application, start: held, current: held, added: [])
            XCTAssertEqual(merge.library.books.first?.formattedTextScope, scope)
        }
        XCTAssertEqual(FormattedTextScope(kept: "page"), .page)
        XCTAssertEqual(FormattedTextScope(kept: "aLaterScope"), .chapter)
        XCTAssertEqual(FormattedTextScope(kept: nil), .chapter)

        let noText = Fixtures.registers(Fixtures.presence(of: sent, wall: 1) + [Fixtures.entry(scopeKey(sent.id), .null, wall: 5)])
        var mine = Fixtures.book(id: sent.id)
        mine.formattedTextScope = "page"
        let kept = SyncMerge.apply(noText, to: Fixtures.library(books: [mine]), voices: nil)
        XCTAssertEqual(kept.library.books.first?.formattedTextScope, "page")
    }

    /// A row whose choice is no text at all, as a later TextMouth's may be, still opens with its library.
    /// The choice reads as none, is written back as it was, and is neither sent nor written over, until
    /// the listener chooses.
    func testAChoiceThatCannotBeReadIsLeftAlone() throws {
        let plain = Fixtures.book()
        var stored = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(plain)) as? [String: Any])
        stored["formattedTextScope"] = ["headings": 2]
        var later = try JSONDecoder().decode(Book.self, from: JSONSerialization.data(withJSONObject: stored))
        XCTAssertNil(later.formattedTextScope)
        let written = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(later)) as? [String: Any])
        XCTAssertEqual(written["formattedTextScope"] as? [String: Int], ["headings": 2])
        XCTAssertNil(SyncProjection.of(Fixtures.library(books: [later]), contents: [:]).values[scopeKey(plain.id)])

        let winners = Fixtures.registers(Fixtures.presence(of: plain, wall: 1) + [
            Fixtures.entry(scopeKey(plain.id), .string("page"), wall: 5),
        ])
        let application = SyncMerge.apply(winners, to: Fixtures.library(books: [later]), voices: nil)
        XCTAssertNil(application.library.books.first?.formattedTextScope)
        XCTAssertFalse(application.appliedKeys.contains(scopeKey(plain.id)))

        later.formattedTextScope = "page"
        let chosen = try JSONDecoder().decode(Book.self, from: JSONEncoder().encode(later))
        XCTAssertEqual(chosen.formattedTextScope, "page")
        XCTAssertTrue(chosen.unreadableFields.isEmpty)
    }

    // MARK: - Projecting

    /// A book that made a choice projects its key; a book that made none projects no key at all,
    /// so the first sync after the upgrade stamps nothing for it.
    func testOnlyABookWithAChoiceProjectsAKey() {
        let chosen = chosenBook()
        let plain = Fixtures.book()
        var braille = Fixtures.book()
        braille.brailleTable = "en-ueb-g2.ctb"
        braille.brailleFileCode = "unicode"
        let projection = SyncProjection.of(Fixtures.library(books: [chosen, plain, braille]), contents: [:])

        XCTAssertEqual(projection.values[encodingKey(chosen.id)], chosenValue("koi8-r"))
        XCTAssertFalse(projection.values.keys.contains { $0.isSharedValue && $0.bookID == plain.id })
        XCTAssertEqual(projection.values[.bookValue(braille.id, name: "brailleTable")]?["table"], .string("en-ueb-g2.ctb"))
        XCTAssertEqual(projection.values[.bookValue(braille.id, name: "brailleFileCode")], .string("unicode"))
    }

    /// A choice made is a change; the same choice again is none.
    func testAChoiceIsAChangeOnce() {
        let plain = Fixtures.book()
        let before = SyncProjection.of(Fixtures.library(books: [plain]), contents: [:])
        var baseline = SyncProjection()
        baseline.absorb(before.values.map { Fixtures.entry($0.key, $0.value, wall: 1) })

        let after = SyncProjection.of(Fixtures.library(books: [chosenBook(id: plain.id)]), contents: [:])
        let changes = SyncMerge.changes(from: baseline, to: after, atLaunch: false)
        XCTAssertEqual(changes[encodingKey(plain.id)], chosenValue("koi8-r"))

        baseline.absorb(changes.map { Fixtures.entry($0.key, $0.value, wall: 2) })
        XCTAssertNil(SyncMerge.changes(from: baseline, to: after, atLaunch: false)[encodingKey(plain.id)])
    }

    // MARK: - Applying

    /// A book this device holds, whose winner differs from its own, is listed for the host to read
    /// again; its key is not applied, and its row is not touched.
    func testAnotherDevicesChoiceIsHandedToTheHost() {
        let book = Fixtures.book()
        let winners = Fixtures.registers(Fixtures.presence(of: book, wall: 1) + [
            Fixtures.entry(encodingKey(book.id), chosenValue("koi8-r"), wall: 5),
        ])
        let application = SyncMerge.apply(winners, to: Fixtures.library(books: [book]), voices: nil, held: [book.id: Fixtures.content(of: book)])

        XCTAssertEqual(application.sharedValueUpdates, [
            SyncSharedValueUpdate(bookID: book.id, name: "textEncoding", value: chosenValue("koi8-r")),
        ])
        XCTAssertFalse(application.appliedKeys.contains(encodingKey(book.id)))
        XCTAssertNil(application.library.books.first?.textEncoding, "the pure merge reads nothing again")
    }

    /// A book whose own choice is the winner already has its key applied, and nothing to do.
    func testTheSameChoiceIsAppliedWithNothingToDo() {
        let book = chosenBook()
        let winners = Fixtures.registers(Fixtures.presence(of: book, wall: 1) + [
            Fixtures.entry(encodingKey(book.id), chosenValue("koi8-r"), wall: 5),
        ])
        let application = SyncMerge.apply(winners, to: Fixtures.library(books: [book]), voices: nil, held: [book.id: Fixtures.content(of: book)])

        XCTAssertTrue(application.sharedValueUpdates.isEmpty)
        XCTAssertTrue(application.appliedKeys.contains(encodingKey(book.id)))
    }

    /// A book new to this device takes the value in its row, so its first reading here uses it.
    func testABookNewToTheDeviceTakesTheChoiceInItsRow() throws {
        let book = Fixtures.book()
        let winners = Fixtures.registers(Fixtures.presence(of: book, wall: 1) + [
            Fixtures.entry(encodingKey(book.id), chosenValue("windows-1251"), wall: 5),
            Fixtures.entry(.bookValue(book.id, name: "brailleFileCode"), .string("unicode"), wall: 5),
        ])
        let application = SyncMerge.apply(winners, to: Fixtures.library(), voices: nil)

        let added = try XCTUnwrap(application.booksToAdd.first?.book)
        XCTAssertEqual(added.textEncodingRecord, TextEncodingRecord(identifier: "windows-1251", source: .chosen))
        XCTAssertEqual(added.brailleFileCode, "unicode")
        XCTAssertTrue(application.appliedKeys.contains(encodingKey(book.id)))
        XCTAssertTrue(application.sharedValueUpdates.isEmpty)
    }

    /// An import's guess reaches a book new to the device too, though it is no choice to read a
    /// book again for.
    func testAnImportsGuessReachesANewBookAndRereadsNothing() throws {
        let book = Fixtures.book()
        let guess = JSONValue.object(["encoding": .string("koi8-r"), "source": .null])
        let winners = Fixtures.registers(Fixtures.presence(of: book, wall: 1) + [Fixtures.entry(encodingKey(book.id), guess, wall: 5)])
        let application = SyncMerge.apply(winners, to: Fixtures.library(), voices: nil)

        XCTAssertEqual(application.booksToAdd.first?.book.textEncodingRecord, TextEncodingRecord(identifier: "koi8-r", source: nil))
        XCTAssertNil(BookSharedValues.textEncoding.reread(guess), "a guess is no choice")
        XCTAssertEqual(BookSharedValues.textEncoding.reread(chosenValue("koi8-r")), .textEncoding(.encoding("koi8-r")))
        // An encoding the catalog names alike with another is read again as the option that stands for both.
        XCTAssertEqual(BookSharedValues.textEncoding.reread(chosenValue("cp950")), .textEncoding(.encoding("big5")))
        let automatic = JSONValue.object(["encoding": .null, "source": .string("automatic")])
        XCTAssertEqual(BookSharedValues.textEncoding.reread(automatic), .textEncoding(.automatic))
    }

    /// A value this device can't use (an encoding it does not know, a later TextMouth's source) is
    /// neither applied nor handed to the host: the book keeps its own.
    func testAValueTheDeviceCannotUseIsLeftAlone() {
        let book = chosenBook()
        for value in [chosenValue("an-encoding-of-a-later-textmouth"), JSONValue.object(["encoding": .string("koi8-r"), "source": .string("aLaterSource")]), .string("not an object")] {
            let winners = Fixtures.registers(Fixtures.presence(of: book, wall: 1) + [Fixtures.entry(encodingKey(book.id), value, wall: 5)])
            let application = SyncMerge.apply(winners, to: Fixtures.library(books: [book]), voices: nil, held: [book.id: Fixtures.content(of: book)])
            XCTAssertTrue(application.sharedValueUpdates.isEmpty, "\(value)")
            XCTAssertFalse(application.appliedKeys.contains(encodingKey(book.id)), "\(value)")
            XCTAssertEqual(application.library.books.first?.textEncoding, "koi8-r")
        }
    }

    /// Automatic is one choice on every device, whatever each device's own guess was.
    func testAutomaticIsComparedByItsSourceAlone() {
        var book = Fixtures.book()
        book.textEncodingRecord = TextEncodingRecord(identifier: "koi8-r", source: .automatic)
        let other = JSONValue.object(["encoding": .string("windows-1251"), "source": .string("automatic")])
        let winners = Fixtures.registers(Fixtures.presence(of: book, wall: 1) + [Fixtures.entry(encodingKey(book.id), other, wall: 5)])
        let application = SyncMerge.apply(winners, to: Fixtures.library(books: [book]), voices: nil, held: [book.id: Fixtures.content(of: book)])

        XCTAssertTrue(application.sharedValueUpdates.isEmpty)
        XCTAssertTrue(application.appliedKeys.contains(encodingKey(book.id)))
    }

    /// Two braille tables are one choice when they name one table, whatever version each device read it under.
    func testABrailleTableIsComparedByItsTableAlone() {
        let key = SyncKey.bookValue(UUID(), name: "brailleTable")
        let mac = JSONValue.object(["table": .string("en-ueb-g2.ctb"), "version": .string("3.34.0"), "origin": .null])
        let phone = JSONValue.object(["table": .string("en-ueb-g2.ctb"), "version": .null, "origin": .string("guessed")])
        let other = JSONValue.object(["table": .string("en-us-g2.ctb"), "version": .null, "origin": .null])
        XCTAssertTrue(SyncValueCoding.isSame(mac, phone, for: key))
        XCTAssertFalse(SyncValueCoding.isSame(mac, other, for: key))
    }

    /// An HTML book's Reading travels as a shared value (FR67): a book that chose one projects it, a book
    /// that records none (read whole) projects nothing, a reading this TextMouth does not know is no
    /// choice, and a device that holds the book is handed the other's choice to read it again with.
    func testAnHTMLBooksReadingTravels() {
        var page = Fixtures.book()
        page.htmlReading = .article
        let plain = Fixtures.book()
        let key = SyncKey.bookValue(page.id, name: "htmlReading")
        let projection = SyncProjection.of(Fixtures.library(books: [page, plain]), contents: [:])
        XCTAssertEqual(projection.values[key], .string("article"))
        XCTAssertNil(projection.values[.bookValue(plain.id, name: "htmlReading")])

        XCTAssertEqual(BookSharedValues.htmlReading.reread(.string("wholePage")), .htmlReading(.wholePage))
        XCTAssertNil(BookSharedValues.htmlReading.reread(.string("aLaterReading")))
        XCTAssertFalse(BookSharedValues.htmlReading.isUsableHere(.string("aLaterReading")))

        let winners = Fixtures.registers(Fixtures.presence(of: page, wall: 1) + [Fixtures.entry(key, .string("wholePage"), wall: 5)])
        let application = SyncMerge.apply(winners, to: Fixtures.library(books: [page]), voices: nil, held: [page.id: Fixtures.content(of: page)])
        XCTAssertEqual(application.sharedValueUpdates, [SyncSharedValueUpdate(bookID: page.id, name: "htmlReading", value: .string("wholePage"))])
    }

    /// How a book's tables are read travels as a shared value (B26): a book whose tables were read with
    /// commas projects it, a book that records none projects nothing, a reading this TextMouth does not
    /// know is no reading, and a device that holds the book read the old way is handed the reading to
    /// read it again with.
    func testABooksTableReadingTravels() {
        var tabled = Fixtures.book()
        tabled.tableReading = .commas
        let plain = Fixtures.book()
        let key = SyncKey.bookValue(tabled.id, name: "tableReading")
        let projection = SyncProjection.of(Fixtures.library(books: [tabled, plain]), contents: [:])
        XCTAssertEqual(projection.values[key], .string("commas"))
        XCTAssertNil(projection.values[.bookValue(plain.id, name: "tableReading")])

        XCTAssertEqual(BookSharedValues.tableReading.reread(.string("commas")), .tableReading(.commas))
        XCTAssertNil(BookSharedValues.tableReading.reread(.string("aLaterReading")))
        XCTAssertFalse(BookSharedValues.tableReading.isUsableHere(.string("aLaterReading")))
        XCTAssertTrue(TextRereadChoice.tableReading(.commas).fits(plain))
        XCTAssertFalse(TextRereadChoice.tableReading(.commas).isOffered(to: plain), "Book Settings offers no such choice")

        let winners = Fixtures.registers(Fixtures.presence(of: plain, wall: 1) + [Fixtures.entry(.bookValue(plain.id, name: "tableReading"), .string("commas"), wall: 5)])
        let application = SyncMerge.apply(winners, to: Fixtures.library(books: [plain]), voices: nil, held: [plain.id: Fixtures.content(of: plain)])
        XCTAssertEqual(application.sharedValueUpdates, [SyncSharedValueUpdate(bookID: plain.id, name: "tableReading", value: .string("commas"))])
    }

    /// The column names of a book's tables travel the same way (FR25), but by a word of their own: with a
    /// spreadsheet's, an older TextMouth would read the book again without any, and say so to every device.
    /// A format whose tables never name their columns is not read again for them.
    func testABooksColumnNamesTravelByAWordOfTheirOwn() throws {
        for (format, word) in [(BookFormat.epub, "tableColumnNames"), (.html, "tableColumnNames"), (.csv, "columnNames")] {
            var named = Fixtures.book(format: format)
            named.tableReading = .columnNames
            let projection = SyncProjection.of(Fixtures.library(books: [named]), contents: [:])
            XCTAssertEqual(projection.values[.bookValue(named.id, name: "tableReading")], .string(word), "\(format)")
            XCTAssertEqual(BookSharedValues.tableReading.reread(.string(word)), .tableReading(.columnNames), "\(format)")
            XCTAssertTrue(BookSharedValues.tableReading.isUsableHere(.string(word)), "\(format)")
            XCTAssertTrue(TextRereadChoice.tableReading(.columnNames).fits(named), "\(format)")

            var plain = Fixtures.book(format: format)
            XCTAssertTrue(BookSharedValues.tableReading.set(.string(word), &plain))
            XCTAssertEqual(plain.tableReading, .columnNames, "\(format)")
        }
        XCTAssertNil(TableReading(rawValue: "tableColumnNames"), "an older TextMouth would take the word for a spreadsheet's")
        for format in [BookFormat.txt, .pdf, .audio] {
            XCTAssertFalse(TextRereadChoice.tableReading(.columnNames).fits(Fixtures.book(format: format)), "\(format)")
        }
    }

    /// What is read of a document's margins travels the same way (DR15, DR16): a document read with its
    /// headers projects it, one that records nothing projects nothing, a reading this TextMouth does not
    /// know is no reading, and a device that holds the document is handed the other's to read it again
    /// with. A book of a format without any is never read again for it.
    func testWhatIsReadOfADocumentsMarginsTravels() {
        var headed = Fixtures.book(format: .docx)
        headed.marginReading = .headersAndFooters
        let plain = Fixtures.book(format: .docx)
        let key = SyncKey.bookValue(headed.id, name: "marginReading")
        let projection = SyncProjection.of(Fixtures.library(books: [headed, plain]), contents: [:])
        XCTAssertEqual(projection.values[key], .string("headersAndFooters"))
        XCTAssertNil(projection.values[.bookValue(plain.id, name: "marginReading")])

        XCTAssertEqual(BookSharedValues.marginReading.reread(.string("both")), .marginReading(.both))
        XCTAssertNil(BookSharedValues.marginReading.reread(.string("aLaterReading")))
        XCTAssertFalse(BookSharedValues.marginReading.isUsableHere(.string("aLaterReading")))
        XCTAssertTrue(TextRereadChoice.marginReading(.both).fits(plain))
        XCTAssertFalse(TextRereadChoice.marginReading(.both).fits(Fixtures.book(format: .pdf)))
        XCTAssertFalse(TextRereadChoice.marginReading(.both).isOffered(to: plain), "Book Settings offers no such choice")

        let winners = Fixtures.registers(Fixtures.presence(of: plain, wall: 1) + [Fixtures.entry(.bookValue(plain.id, name: "marginReading"), .string("both"), wall: 5)])
        let application = SyncMerge.apply(winners, to: Fixtures.library(books: [plain]), voices: nil, held: [plain.id: Fixtures.content(of: plain)])
        XCTAssertEqual(application.sharedValueUpdates, [SyncSharedValueUpdate(bookID: plain.id, name: "marginReading", value: .string("both"))])
    }

    // MARK: - Two devices

    /// Both devices choose for one book while apart: the later choice wins on both, and the device
    /// that lost is handed the winner. Two different values of one book both stand.
    func testBothDevicesChoosingForOneBookSettleOnTheLaterChoice() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("shared-values"))
        let id = UUID()
        var onMac = chosenBook("koi8-r", id: id)
        var onPhone = chosenBook("windows-1251", id: id)
        // Each device's library is recorded once without a choice, as before the choices were made.
        let plain = Fixtures.book(id: id)
        _ = try await world.mac.engine.record(library: Fixtures.library(books: [plain]))
        _ = try await world.phone.engine.record(library: Fixtures.library(books: [plain]))
        // The Mac chooses first, the iPhone later; the iPhone also sets braille file characters.
        _ = try await world.mac.engine.record(library: Fixtures.library(books: [onMac]))
        try await Task.sleep(for: .milliseconds(5))
        onPhone.brailleFileCode = "unicode"
        _ = try await world.phone.engine.record(library: Fixtures.library(books: [onPhone]))

        _ = try await world.mac.engine.exchange(in: world.folder)
        _ = try await world.phone.engine.exchange(in: world.folder)
        _ = try await world.mac.engine.exchange(in: world.folder)

        // The iPhone's later choice stands on both.
        let macEntry = await world.mac.engine.entry(for: encodingKey(id))
        let phoneEntry = await world.phone.engine.entry(for: encodingKey(id))
        XCTAssertEqual(macEntry?.value, chosenValue("windows-1251"))
        XCTAssertEqual(phoneEntry, macEntry)

        // The Mac is handed both of the iPhone's values; the iPhone has nothing to do.
        let forMac = await world.mac.engine.application(for: Fixtures.library(books: [onMac]), voices: nil)
        XCTAssertEqual(Set(forMac.sharedValueUpdates.map(\.name)), ["textEncoding", "brailleFileCode"])
        let forPhone = await world.phone.engine.application(for: Fixtures.library(books: [onPhone]), voices: nil)
        XCTAssertTrue(forPhone.sharedValueUpdates.isEmpty)

        // Once the Mac's book follows them and the keys land, the Mac records nothing new: no echo.
        onMac.textEncodingRecord = TextEncodingRecord(identifier: "windows-1251", source: .chosen)
        onMac.brailleFileCode = "unicode"
        try await world.mac.engine.didApply(forMac, keys: forMac.appliedKeys.union(forMac.sharedValueUpdates.map(\.key)))
        let echoed = try await world.mac.engine.record(library: Fixtures.library(books: [onMac]))
        XCTAssertEqual(echoed.recorded, 0)
    }

    /// A value that has not landed stays out of the baseline, so the device's own choice is not
    /// recorded over the winner while the book waits to be read again.
    func testAValueThatWaitsIsNotOverwrittenByTheDevicesOwn() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("shared-values-wait"))
        let id = UUID()
        let onMac = chosenBook("koi8-r", id: id)
        let onPhone = chosenBook("windows-1251", id: id)
        _ = try await world.mac.engine.record(library: Fixtures.library(books: [Fixtures.book(id: id)]))
        _ = try await world.phone.engine.record(library: Fixtures.library(books: [Fixtures.book(id: id)]))
        _ = try await world.mac.engine.record(library: Fixtures.library(books: [onMac]))
        try await Task.sleep(for: .milliseconds(5))
        _ = try await world.phone.engine.record(library: Fixtures.library(books: [onPhone]))
        _ = try await world.phone.engine.exchange(in: world.folder)
        _ = try await world.mac.engine.exchange(in: world.folder)

        // The Mac's book is busy: nothing lands. Its own older choice is not recorded again.
        let forMac = await world.mac.engine.application(for: Fixtures.library(books: [onMac]), voices: nil)
        try await world.mac.engine.didApply(forMac, keys: forMac.appliedKeys)
        let recorded = try await world.mac.engine.record(library: Fixtures.library(books: [onMac]))
        XCTAssertEqual(recorded.recorded, 0)
        let winner = await world.mac.engine.entry(for: encodingKey(id))
        XCTAssertEqual(winner?.value, chosenValue("windows-1251"))
        // And it is offered again at the next apply.
        let again = await world.mac.engine.application(for: Fixtures.library(books: [onMac]), voices: nil)
        XCTAssertEqual(again.sharedValueUpdates.map(\.name), ["textEncoding"])
    }

    /// The choices a library already held when shared values first travel are stamped as old as a
    /// joining library's, so they never outrank a choice a person makes afterwards; a choice made
    /// after that first record is stamped as any change is.
    func testTheFirstRecordOfSharedValuesIsStampedAsJoining() async throws {
        let world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("shared-values-joining"))
        let held = chosenBook("koi8-r")
        _ = try await world.mac.engine.record(library: Fixtures.library(books: [held]))
        let first = await world.mac.engine.entry(for: encodingKey(held.id))
        XCTAssertEqual(first?.stamp.wall, 0, "what the book already held is no fresh choice")

        let changed = chosenBook("windows-1251", id: held.id)
        _ = try await world.mac.engine.record(library: Fixtures.library(books: [changed]))
        let second = await world.mac.engine.entry(for: encodingKey(held.id))
        XCTAssertGreaterThan(second?.stamp.wall ?? 0, 0, "a choice made afterwards is a person's")
        XCTAssertEqual(second?.value, chosenValue("windows-1251"))
    }

    /// A device that synced before shared values traveled (its device file lacks the mark) stamps
    /// its books' choices as joining at its first record after the upgrade, once.
    func testTheUpgradeStampsTheChoicesAlreadyHeldAsJoining() async throws {
        var world = try SyncTwoDevices(sandbox: try makeSandboxDirectory("shared-values-upgrade"))
        let held = chosenBook("koi8-r")
        // Before the upgrade: the book is recorded, and its choice is not, as an older TextMouth leaves it.
        _ = try await world.mac.engine.record(library: Fixtures.library(books: [Fixtures.book(id: held.id)]))
        var device = try XCTUnwrap(world.mac.files.loadDevice())
        XCTAssertEqual(device.hasRecordedSharedValues, true)
        device.hasRecordedSharedValues = nil
        try world.mac.files.saveDevice(device)
        try world.restart(\.mac)

        _ = try await world.mac.engine.record(library: Fixtures.library(books: [held]))
        let upgraded = await world.mac.engine.entry(for: encodingKey(held.id))
        XCTAssertEqual(upgraded?.stamp.wall, 0)
        XCTAssertEqual(world.mac.files.loadDevice()?.hasRecordedSharedValues, true)

        // An older device file that comes back lacks the mark too. What was recorded since and then changed is a fresh choice.
        try world.mac.files.saveDevice(device)
        try world.restart(\.mac)
        _ = try await world.mac.engine.record(library: Fixtures.library(books: [chosenBook("windows-1251", id: held.id)]))
        let changed = await world.mac.engine.entry(for: encodingKey(held.id))
        XCTAssertGreaterThan(changed?.stamp.wall ?? 0, 0)
    }

    // MARK: - The library

    /// Another device's choice reads a book here again over text edited here (FU25, FU26): the key
    /// lands, the edit is kept beside the new reading, and the listener hears where, since nobody asked
    /// for the re-read on this device.
    @MainActor
    func testAChoiceFromAnotherDeviceSaysWhereTextEditedHereWasKept() async throws {
        let world = try makeIntegrationWorld("Shared Value Over An Edit")
        world.library.textRereads = TextRereads()
        let imported = try importMarkdown("# Ledger\n\nPlain words, alike in every encoding.", named: "Ledger.md", into: world)
        let edited = "# Ledger\n\nWords edited on this device."
        let book = try await takeEditSavedWhileClosed(of: imported, to: edited)
        XCTAssertTrue(world.replaceRow(with: book))
        let update = SyncSharedValueUpdate(bookID: book.id, name: "textEncoding", value: chosenValue("koi8-r"))

        var outcome: SyncSharedValueOutcome?
        let recorder = await recordingAnnouncementsWhileAwaiting { outcome = await world.library.syncApplySharedValue(update) }

        XCTAssertEqual(outcome, .landed)
        XCTAssertEqual(world.library.bookByID(book.id)?.textEncodingRecord, TextEncodingRecord(identifier: "koi8-r", source: .chosen))
        try assertSaidOnceWhereTextWasKept(recorder.announcements.map(\.message), of: book, holding: edited)
    }

    /// A book read here whose download was freed keeps its reading while its file is away: another
    /// device's choice waits for the file, as Book Settings' choice does, and is read in once the
    /// file is back; an import's guess leaves a book read here alone. A book never read here takes any
    /// value in its row, for its first reading.
    @MainActor
    func testAChoiceWaitsForAFreedBooksFileAndABookNeverReadHereTakesIt() async throws {
        let world = try makeIntegrationWorld("Shared Value Freed Book")
        world.library.textRereads = TextRereads()
        let book = try importMarkdown("# Ledger\n\nPlain words.", named: "Freed Ledger.md", into: world)
        // Freed: the pointer stays and so does the text; the book's own file goes.
        let fileBytes = try Data(contentsOf: book.bookFileURL)
        let pointer = StorePointer(
            formatVersion: SyncFormats.currentVersion, storeID: UUID(), bookID: book.id, manifest: "m", uploaded: nil, files: []
        )
        try StoreFetch.write(pointer, in: book.tmbDirectory)
        try FileManager.default.removeItem(at: book.bookFileURL)

        let guess = JSONValue.object(["encoding": .string("koi8-r"), "source": .null])
        let left = await world.library.syncApplySharedValue(SyncSharedValueUpdate(bookID: book.id, name: "textEncoding", value: guess))
        XCTAssertEqual(left, .left, "an import's guess changed a book read here")
        let chosen = SyncSharedValueUpdate(bookID: book.id, name: "textEncoding", value: chosenValue("koi8-r"))
        let waits = await world.library.syncApplySharedValue(chosen)
        XCTAssertEqual(waits, .waits, "a choice was taken while the book's file was away")
        XCTAssertNil(world.library.bookByID(book.id)?.textEncodingSource, "the row took a choice its text was not read in")

        // The file is back: the choice is read in, as Book Settings' would be.
        try fileBytes.write(to: book.bookFileURL)
        let landed = await world.library.syncApplySharedValue(chosen)
        XCTAssertEqual(landed, .landed)
        let row = try XCTUnwrap(world.library.bookByID(book.id))
        XCTAssertEqual(row.textEncodingRecord, TextEncodingRecord(identifier: "koi8-r", source: .chosen))
        XCTAssertEqual(row.cacheFormatVersion, MarkdownCacheService.currentCacheVersion, "the text was not read again")

        // Never read here: the row takes even an import's guess, for its first reading.
        let arrived = try world.bookFromAnotherDevice(named: "Arrived Ledger", fileText: nil)
        let taken = await world.library.syncApplySharedValue(SyncSharedValueUpdate(bookID: arrived.id, name: "textEncoding", value: guess))
        LibraryPersistenceService.writePendingBookInfoNow(bookID: arrived.id)
        XCTAssertEqual(taken, .landed)
        XCTAssertEqual(world.library.bookByID(arrived.id)?.textEncodingRecord, TextEncodingRecord(identifier: "koi8-r", source: nil))
    }

    /// A re-read that fails for a reason that may pass, as a file that can't be opened just now, is tried again by a later
    /// sync, which takes the choice (B93). An encoding that the file's bytes are not valid in is refused for good.
    @MainActor
    func testAChoiceWaitsOutAFailureThatMayPass() async throws {
        let world = try makeIntegrationWorld("Shared Value Refused")
        world.library.textRereads = TextRereads()
        // "Café" in Latin-1: its last letter is no UTF-8.
        let file = try makeSandboxDirectory("Latin Ledger").appendingPathComponent("Latin Ledger.md")
        try (Data("# Ledger\n\nCaf".utf8) + Data([0xE9]) + Data(" accounts.".utf8)).write(to: file)
        let book = try world.importBook(from: file)
        /// What the choice of `encoding` on another device comes to here.
        func outcome(choosing encoding: String) async -> SyncSharedValueOutcome {
            await world.library.syncApplySharedValue(
                SyncSharedValueUpdate(bookID: book.id, name: "textEncoding", value: chosenValue(encoding))
            )
        }

        XCTAssertEqual(chmod(book.bookFileURL.path, 0o000), 0)
        let whileUnreadable = await outcome(choosing: "koi8-r")
        XCTAssertEqual(chmod(book.bookFileURL.path, 0o600), 0)
        XCTAssertEqual(whileUnreadable, .failed)
        XCTAssertNil(world.library.bookByID(book.id)?.textEncodingSource, "the row took a choice its text was not read in")

        let invalid = await outcome(choosing: "utf-8")
        XCTAssertEqual(invalid, .left)
        let readable = await outcome(choosing: "koi8-r")
        XCTAssertEqual(readable, .landed)
        XCTAssertEqual(world.library.bookByID(book.id)?.textEncodingRecord, TextEncodingRecord(identifier: "koi8-r", source: .chosen))
    }

    /// A book whose tables another device read with commas (B26) takes that reading before it is
    /// first read here, so its first reading here reads them alike, though no content.md came with it
    /// to say so; its record keeps the reading for every reading after.
    @MainActor
    func testABookNeverReadHereTakesItsTableReadingForItsFirstReading() async throws {
        let world = try makeIntegrationWorld("Shared Table Reading")
        let arrived = try world.bookFromAnotherDevice(
            named: "Arrived Quays", fileText: "| Port | Fee |\n| --- | --- |\n| Alder Quay | 4.2 |\n"
        )
        let update = SyncSharedValueUpdate(bookID: arrived.id, name: "tableReading", value: .string("commas"))

        let outcome = await world.library.syncApplySharedValue(update)
        LibraryPersistenceService.writePendingBookInfoNow(bookID: arrived.id)

        XCTAssertEqual(outcome, .landed)
        let row = try XCTUnwrap(world.library.bookByID(arrived.id))
        XCTAssertEqual(row.tableReading, .commas)
        XCTAssertEqual(try BookInfo.load(from: arrived.tmbDirectory).metadata.tableReading, .commas)
        let first = try XCTUnwrap(MarkdownCacheService.generateReportedCacheContent(for: row))
        XCTAssertEqual(first.content.chapters.first?.text, "Port, Fee\n\nAlder Quay, 4.2")
    }

    /// An older TextMouth reads no shared value's key: its entries are left out of what it reads,
    /// and counted, as a later TextMouth's keys always were.
    func testAShareValuesKeyIsAStringAnOlderTextMouthLeavesOut() throws {
        let entry = Fixtures.entry(encodingKey(Fixtures.id(3)), chosenValue("koi8-r"), wall: 9)
        let data = try JSONEncoder().encode([entry.key])
        XCTAssertEqual(String(data: data, encoding: .utf8), "[\"bookValue\\/00000000-0000-0000-0000-000000000003\\/textEncoding\"]")
        XCTAssertEqual(try JSONDecoder().decode([SyncKey].self, from: data), [entry.key])
    }
}
