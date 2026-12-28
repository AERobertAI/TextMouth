import XCTest
@testable import TextMouth
@testable import TextMouthBase
@testable import TextMouthParsers

// MARK: - The Same Tables in Every Kind of File

/// The kinds of file whose tables can say each column's name before its cells
/// (FR58, FR25), each for a book of three tables under headings of their own:
/// the same few words again and again, so that nothing but its cell tells
/// where a place is. Every kind reads as one chapter of the same words, but
/// for an empty cell and the number of a slide.
enum GoodsFile: CaseIterable {
    case workbook, webPage, epub, kindle, document(TableDocument)

    static var allCases: [GoodsFile] { [.workbook, .webPage, .epub, .kindle] + TableDocument.allCases.map(GoodsFile.document) }

    /// Those that are no spreadsheets.
    static var books: [GoodsFile] { allCases.filter { !$0.format.isSpreadsheet } }

    /// The rows of each table, its columns' names first.
    static let goods = [
        ["Item", "Finish", "Amount"],
        ["Linen", "plain", "40 metres"],
        ["Linen", "plain", "40 metres"],
        ["Linen", "", "40 metres"],
        ["Linen", "plain", "40 metres"],
    ]

    /// The rows of a later version of the file, which puts one more first.
    static let restocked: [[String]] = [goods[0], ["Rope", "tarred", "9 coils"]] + goods.dropFirst()

    /// The heading over each table. The listener skips the middle one.
    static let headings = ["Shed", "Attic", "Loft"]

    /// The same as the file's text has them.
    var headings: [String] {
        guard case .document(let document) = self, document.hasSlides else { return Self.headings }
        return Self.headings.enumerated().map { "Slide \($0 + 1): \($1)" }
    }

    var format: BookFormat {
        switch self {
        case .workbook: return .spreadsheet
        case .webPage: return .html
        case .epub: return .epub
        case .kindle: return .mobi
        case .document(let document): return document.format
        }
    }

    var fileExtension: String {
        switch self {
        case .workbook: return "xlsx"
        case .webPage: return "html"
        case .epub: return "epub"
        case .kindle: return "mobi"
        case .document(let document): return document.fileExtension
        }
    }

    /// What a book of the file records of its tables while the switch is off:
    /// a spreadsheet nothing, as every one from before the switch, nor a deck, a
    /// Pages or a Keynote document, and any other book the commas it was read
    /// with (B26).
    var readingBefore: TableReading? {
        if case .document(let document) = self, !document.saysItHasCommas { return nil }
        return format.isSpreadsheet ? nil : .commas
    }

    // MARK: What It Reads As

    /// What the rows of one table read as, each way, written out by hand.
    func lines(_ reading: TableReading, restocked: Bool = false) -> [String] {
        let names = reading == .columnNames
        let whole = names ? "Item: Linen, Finish: plain, Amount: 40 metres" : "Linen, plain, 40 metres"
        // Some keep an empty cell's room, between two commas, a sheet only without names.
        let keepsRoom = if case .document(let document) = self { document.keepsEmptyCells } else { format.isSpreadsheet && !names }
        let unfinished = (names ? ["Item: Linen", "Amount: 40 metres"] : ["Linen", "40 metres"]).joined(separator: keepsRoom ? ", , " : ", ")
        let added = names ? "Item: Rope, Finish: tarred, Amount: 9 coils" : "Rope, tarred, 9 coils"
        return ["Item, Finish, Amount"] + (restocked ? [added] : []) + [whole, whole, unfinished, whole]
    }

    /// The text of the file's one chapter, each way.
    func text(_ reading: TableReading, restocked: Bool = false) -> String {
        headings.flatMap { [$0] + lines(reading, restocked: restocked) }.joined(separator: "\n\n")
    }

    /// The same text with its headings, for places to be saved in.
    func content(_ reading: TableReading) throws -> DocumentContent {
        let words = text(reading)
        let headings = try headings.map { name in
            Heading(level: 1, text: name, chapterIndex: 0, characterOffset: try Phrase.offset(of: name, in: words))
        }
        return DocumentContent(title: "Goods", author: "", chapters: [Chapter(title: "Goods", text: words, headings: headings)])
    }

    /// The heading the listener skips.
    func skippedHeading(_ reading: TableReading) throws -> Heading {
        try XCTUnwrap(content(reading).allHeadings.first { $0.text == headings[1] })
    }

    // MARK: Places in It

    /// One place, by its offset in each reading's text.
    typealias Spot = [TableReading: Int]

    /// The place `units` into the `occurrence`-th `words` (from 0) of the last
    /// table, which the text with column names has as `named`, when given.
    func spot(_ words: String, _ occurrence: Int, plus units: Int = 0, named: String? = nil, restocked: Bool = false) throws -> Spot {
        /// Where `words` begin in the text read as `reading` says, which the
        /// last table's rows end.
        func offset(of words: String, _ reading: TableReading) throws -> Int {
            let table = lines(reading, restocked: restocked).joined(separator: "\n\n")
            let start = text(reading, restocked: restocked).utf16.count - table.utf16.count
            return start + (try Phrase.offset(of: words, in: table, occurrence: occurrence)) + units
        }
        return [.commas: try offset(of: words, .commas), .columnNames: try offset(of: named ?? words, .columnNames)]
    }

    /// A place of every kind, all in the last table: first the reading
    /// position, in the middle of a cell; then the bookmarks, in the order of
    /// the text: in the row of names, at a cell's start (with names, its
    /// column's), in a cell after an empty one, in a row's first cell, and at
    /// the end.
    func spots(restocked: Bool = false) throws -> [Spot] {
        [
            try spot("40 metres", 1, plus: 3, restocked: restocked),
            try spot("Finish, Amount", 0, plus: 2, restocked: restocked),
            try spot("plain", 1, named: "Finish: plain", restocked: restocked),
            try spot("40 metres", 2, plus: 1, restocked: restocked),
            try spot("Linen", 3, plus: 2, restocked: restocked),
            [
                .commas: text(.commas, restocked: restocked).utf16.count,
                .columnNames: text(.columnNames, restocked: restocked).utf16.count,
            ],
        ]
    }
}

// MARK: - The Switch

extension XCTestCase {
    /// The process's own preferences, where "Say column names before cells",
    /// and how far the library followed it, are put back when the test ends.
    /// The library of the app that hosts the tests, which is empty, hears the
    /// switch there too, so only a test of what reads no other store uses them.
    func preservedColumnNamesSwitch() -> UserDefaults {
        preservePreferences([
            SpreadsheetPreferences.namesColumns.key, SpreadsheetPreferences.progress.key, BookTableReading.progress.key,
        ])
        return TextMouthRuntime.current.preferences
    }
}

// MARK: - Following the Switch

@MainActor
extension CloudMaintenanceTestCase {
    /// Has the library of `model` follow the switch in `store`, first turned
    /// to `names` unless that is nil, and returns what VoiceOver was told by
    /// the time it had.
    func followColumnNames(
        _ store: UserDefaults, turnedTo names: Bool? = nil, in model: LibraryViewModel, atLaunch: Bool = false,
        access: MaintenanceFileAccess = .live
    ) async -> [String] {
        if let names { SpreadsheetPreferences.namesColumns.write(names, to: store) }
        let heard = await recordingAnnouncementsWhileAwaiting {
            model.followColumnNamesSwitch(in: store, atLaunch: atLaunch, access: access)
            await model.columnNamesPass?.value
        }
        return heard.announcements.map(\.message)
    }

    /// Adds a line of the listener's own to `book`'s text, saved while no edit
    /// was open, and returns the text as it then is.
    func addOwnLine(to book: Book) throws -> Data {
        let text = MarkdownCacheService.cacheURL(for: book)
        let own = try Data(contentsOf: text) + Data("\nCounted on Tuesday.\n".utf8)
        try own.write(to: text)
        return own
    }

    /// Brings `book` in `model` the reading with column names, as a sync does
    /// once another device's switch was turned on, and returns what became of
    /// it.
    func syncColumnNames(to book: Book, in model: LibraryViewModel) async -> SyncSharedValueOutcome {
        let names = book.format.isSpreadsheet ? "columnNames" : "tableColumnNames"
        return await model.syncApplySharedValue(SyncSharedValueUpdate(bookID: book.id, name: "tableReading", value: .string(names)))
    }

    /// Asserts that `book`, of `kind`, reads as `reading` says, in `model`'s
    /// row and in its text.
    func assertReads(
        _ book: Book, of kind: GoodsFile, in model: LibraryViewModel, _ reading: TableReading, file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let row = try XCTUnwrap(model.bookByID(book.id), "\(kind)", file: file, line: line)
        XCTAssertEqual(row.saysColumnNames, reading == .columnNames, "\(kind)", file: file, line: line)
        let texts = try MarkdownCacheService.loadFromCache(for: row).chapters.map(\.text)
        XCTAssertEqual(texts, [kind.text(reading)], "\(kind)", file: file, line: line)
    }
}

// MARK: - Its Books

extension CloudMaintenanceTestCase {
    /// Writes a file of `kind` whose three tables each hold `rows`, in place
    /// of whatever is at `url`, as a workbook with a printed header when
    /// `printsHeader` says so.
    func writeGoods(_ rows: [[String]] = GoodsFile.goods, as kind: GoodsFile, to url: URL, printsHeader: Bool = false) throws {
        /// The tables under their headings, as a web page's markup.
        func markup() -> String {
            GoodsFile.headings.map { heading in
                let lines = rows.enumerated().map { index, texts -> String in
                    let tag = index == 0 ? "th" : "td"
                    return "<tr>\(texts.map { "<\(tag)>\($0)</\(tag)>" }.joined())</tr>"
                }
                return "<h1>\(heading)</h1><table>\(lines.joined())</table>"
            }.joined()
        }
        switch kind {
        case .workbook:
            let elements = rows.enumerated().map { index, texts -> String in
                let number = index + 1
                let cells = zip(["A", "B", "C"], texts).filter { !$0.1.isEmpty }.map { xlsxText("\($0.0)\(number)", $0.1) }
                return "<row r=\"\(number)\">\(cells.joined())</row>"
            }
            let printed = printsHeader ? "<headerFooter><oddHeader>Storage</oddHeader></headerFooter>" : ""
            let sheets = GoodsFile.headings.map { XLSXTestSheet(name: $0, rows: elements.joined(), after: printed) }
            let package = try makeSheetPackage(named: "Goods.xlsx", parts: xlsxParts(sheets: sheets))
            try Data(contentsOf: package).write(to: url)
        case .webPage:
            try Data("<!DOCTYPE html><html lang=\"en\"><head><title>Goods</title></head><body>\(markup())</body></html>".utf8).write(to: url)
        case .epub:
            try Data(contentsOf: writePictureEPUB(chapters: [markup()], pictures: [:])).write(to: url)
        case .kindle:
            var book = MOBIFixture()
            book.html = "<html><head></head><body>\(markup())</body></html>"
            try Data(book.data()).write(to: url)
        case .document(let document):
            let table = TableDocument.Table(rows: rows.map { $0.map { TableDocument.Cell($0) } })
            let parts = GoodsFile.headings.flatMap { [TableDocument.Part.heading($0), .table(table)] }
            try Data(contentsOf: makeTableDocument(parts, as: document)).write(to: url)
        }
    }

    /// A book of `kind` in a package of its own in this test's folder,
    /// recorded as read in `reading`, nil as it was before the switch, with
    /// its text cache committed.
    func makeGoods(
        _ kind: GoodsFile, reading: TableReading? = nil, hash: String = UUID().uuidString, printsHeader: Bool = false
    ) throws -> Book {
        var book = try makePackagedFile("Goods", format: kind.format, fileExtension: kind.fileExtension) {
            try writeGoods(as: kind, to: $0, printsHeader: printsHeader)
        }
        book.md5Hash = hash
        book.tableReading = reading ?? kind.readingBefore
        return try commitCache(of: book)
    }

    /// `book`, of `kind`, with a place saved at each of `spots` in the text
    /// read as `reading` says, and its middle table's heading skipped, in its
    /// record too. Each place has the words around it, but for the one
    /// numbered `wordless` (from 0), as one saved before places kept them.
    func saving(_ spots: [GoodsFile.Spot], in reading: TableReading, wordless: Int? = nil, on book: Book, of kind: GoodsFile) throws -> Book {
        let text = try kind.content(reading)
        let measure = TextAnchor.measure(ofTextCachedBy: MarkdownCacheService.currentCacheVersion)
        /// The words around `offset`.
        func anchor(at offset: Int) -> TextAnchor? { text.anchor(at: TextPlace(chapter: 0, offset: offset), measuredIn: measure) }

        var saved = book
        saved.bookmarks = []
        for (number, spot) in spots.enumerated() {
            let offset = try XCTUnwrap(spot[reading])
            let words = number == wordless ? nil : anchor(at: offset)
            if number == 0 {
                saved.readingPosition = ReadingPosition(chapterIndex: 0, characterOffset: offset, globalCharacterOffset: offset, anchor: words)
            } else {
                saved.bookmarks.append(
                    Bookmark(number: number, chapterIndex: 0, characterOffset: offset, label: "Place \(number)", anchor: words)
                )
            }
        }
        let skipped = try kind.skippedHeading(reading)
        saved.setSkippedHeadings([SkippedHeading(skipped, anchor: anchor(at: skipped.characterOffset))])
        try saved.saveBookInfoThrowing()
        return saved
    }

    /// Asserts that `book`, of `kind`, holds `spots` as the text read as
    /// `reading` says has them, each bookmark with its own name, and skips the
    /// same heading there.
    func assertPlaces(
        of book: Book, of kind: GoodsFile, are spots: [GoodsFile.Spot], in reading: TableReading, _ whose: String,
        file: StaticString = #filePath, line: UInt = #line
    ) throws {
        let whose = "\(kind): \(whose)"
        XCTAssertEqual(book.readingPosition?.characterOffset, spots.first?[reading], "\(whose): position", file: file, line: line)
        XCTAssertEqual(
            book.bookmarks.map(\.characterOffset), spots.dropFirst().compactMap { $0[reading] }, "\(whose): bookmarks", file: file, line: line
        )
        XCTAssertEqual(
            book.bookmarks.map(\.label), spots.indices.dropFirst().map { "Place \($0)" }, "\(whose): bookmarks' names", file: file, line: line
        )
        XCTAssertEqual(book.skippedHeadingIDs, [try kind.skippedHeading(reading).id], "\(whose): skipped heading", file: file, line: line)
    }

    /// How often the debug log says that all seven places of `book` went with
    /// their cells: the position, five bookmarks, and the skipped heading.
    func timesAllPlacesFollowedTheirCells(of book: Book) -> Int {
        logLineCount(
            "PLACES_RELOCATED: \(book.title): unchanged 0, moved by the diff 0, by the saved words 0, guessed 0, with their cells 7"
        )
    }
}
