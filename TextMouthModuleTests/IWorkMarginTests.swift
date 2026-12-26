import XCTest
@testable import TextMouthParsers

/// The Pages reader reads the headers and footers of a document's sections
/// (DR16) and the comments on its texts (DR15) only when it is asked to.
///
/// The objects are those real documents of 2013 and 2025 hold, by the numbers
/// research/IWORK-READING-2026-11-28.md gives.
final class IWorkMarginTests: XCTestCase {

    // MARK: - Fixtures

    /// What the document of `objects` reads as, each block on a line.
    private func lines(_ objects: [IWorkFixtureObject], as reading: MarginReading) throws -> [String] {
        try MarginReading.$current.withValue(reading) { try IWorkFixture.lines(objects, expecting: .pages) }
    }

    /// The body (type 2001, number 2) that reads `text`, with its attribute
    /// tables by their fields' numbers.
    private func body(_ text: String, _ tables: [Int: [(Int, UInt64?)]], _ fields: [IWorkField] = []) -> [IWorkFixtureObject] {
        [
            IWorkFixture.pagesDocument(body: 2),
            IWorkFixtureObject(2, 2001, [.string(3, text)] + tables.map { IWorkFixture.attributes($0.key, $0.value) } + fields)
        ]
    }

    /// A section numbered `number`, with the masters of its first, even, and
    /// odd pages, which hold `texts` ("first header", "odd footer") at the
    /// right, and `flags` set.
    private func section(_ number: UInt64, _ texts: [String: String], flags: [Int] = []) -> [IWorkFixtureObject] {
        var objects: [IWorkFixtureObject] = []
        var masters: [IWorkField] = []
        for (index, pages) in ["first", "even", "odd"].enumerated() {
            let master = number + UInt64(index + 1) * 10
            var columns: [IWorkField] = []
            for (field, kind) in [(1, "header"), (2, "footer")] {
                let storage = master + UInt64(field)
                // At the left and in the middle stands nothing, as in most documents
                columns += [.reference(field, 999), .reference(field, 999), .reference(field, storage)]
                objects.append(IWorkFixture.storage(storage, texts["\(pages) \(kind)"] ?? ""))
            }
            objects.append(IWorkFixtureObject(master, 10_143, columns))
            masters.append(.reference(23 + index, master))
        }
        return objects + [
            IWorkFixture.storage(999, ""),
            IWorkFixtureObject(number, 10_011, flags.map { .int($0, 1) } + masters)
        ]
    }

    // MARK: - Headers and footers

    /// A section's are read before its first words, once, until they change.
    /// The first section has its own though it is marked to go on with the
    /// ones before it.
    func testTheHeadersOfTheSections() throws {
        let texts = ["odd header": "Harbour Report", "odd footer": "Draft", "even header": "Unused", "first header": "Unused"]
        let objects = body("One.\n\nMore.\u{4}Two.\u{4}Three.\u{4}Four.", [17: [(0, 100), (12, 200), (17, 300), (24, 400)]])
            + section(100, texts, flags: [17]) + section(200, ["odd header": "Unused"], flags: [17])
            + section(300, texts) + section(400, ["odd header": "Appendix"])
        XCTAssertEqual(try lines(objects, as: .headersAndFooters), [
            "P: Header: Harbour Report", "P: Footer: Draft", "P: One.", "P: More.", "P: Two.", "P: Three.", "P: Header: Appendix", "P: Four."
        ])
        for reading in [MarginReading.neither, .comments] {
            XCTAssertEqual(try lines(objects, as: reading), ["P: One.", "P: More.", "P: Two.", "P: Three.", "P: Four."])
        }
    }

    /// Forty sections name the same page master. There is enough work
    /// for the section lookups and one copy of the header, far too little
    /// to reopen its storage for every section.
    func testPagesReadsOneSharedPageMasterOnce() throws {
        let entries: [(Int, UInt64?)] = (0..<40).map { ($0 * 2, 100) }
        let text = String(repeating: "A\n", count: entries.count)
        let header = String(repeating: "Detail ", count: 100) + "end"
        let objects = body(text, [17: entries]) + section(100, ["odd header": header])
        var limits = IWorkLimits.standard
        limits.workFloor = 12_000
        limits.workFactor = 0
        let read = try IWorkLimits.$current.withValue(limits) {
            try lines(objects, as: .headersAndFooters)
        }
        XCTAssertEqual(read, ["P: Header: " + header] + Array(repeating: "P: A", count: entries.count))
    }

    /// The first page's and the even pages' are read only where they differ,
    /// and none of a first page that hides them.
    func testTheHeadersOfDifferentPages() throws {
        let texts = ["first header": "Title", "odd header": "Right", "even header": "Left"]
        let read = { (flags: [Int]) in
            try self.lines(self.body("Words.", [17: [(0, 100)]]) + self.section(100, texts, flags: flags), as: .both)
        }
        XCTAssertEqual(try read([]), ["P: Header: Right", "P: Words."])
        XCTAssertEqual(try read([18, 19]), ["P: Header: Title", "P: Header: Right", "P: Header: Left", "P: Words."])
        XCTAssertEqual(try read([18, 28]), ["P: Header: Right", "P: Words."])
    }

    /// The page's number and the count of pages read as the file last showed
    /// them, and a number on its own is read unless another line says it.
    func testTheNumbersInAHeader() throws {
        let number = { (identifier: UInt64, kind: UInt64, shown: String) in
            IWorkFixtureObject(identifier, 2043, [.message(1, [.int(2, kind)]), .string(3, shown)])
        }
        let numbers = [number(51, 0, "3"), number(52, 1, "12")]
        let plain = section(100, [:]).filter { $0.identifier != 131 && $0.identifier != 132 }
        let objects = body("Words.", [17: [(0, 100)]]) + plain + numbers + [
            IWorkFixture.storage(131, "Page \u{FFFC} of \u{FFFC}", attachments: [(5, 51), (10, 52)]),
            IWorkFixture.storage(132, "- \u{FFFC} -", attachments: [(2, 51)])
        ]
        XCTAssertEqual(try lines(objects, as: .headersAndFooters), ["P: Header: Page 3 of 12", "P: Words."])
        XCTAssertEqual(try lines(objects, as: .neither), ["P: Words."])
        let only = objects.filter { $0.identifier != 131 }
        XCTAssertEqual(try lines(only, as: .headersAndFooters), ["P: Page 3", "P: Words."])
        XCTAssertEqual(try lines(only, as: .neither), ["P: Words."])
    }

    /// The two characters that mark a page's number in a header are taken out
    /// of a header that holds them itself, and out of nothing else: the text
    /// keeps every character it had.
    func testTheMarksOfAPageNumberInAFile() throws {
        // (A string literal may not hold them.)
        let (start, end) = (MarginText.pageNumberStart, MarginText.pageNumberEnd)
        let words = "One" + start + " two" + end + "."
        let objects = body(words, [17: [(0, 100)]]) + section(100, ["odd header": "Har" + start + "bour" + end])
        XCTAssertEqual(try lines(objects, as: .neither), ["P: " + words])
        XCTAssertEqual(try lines(objects, as: .headersAndFooters), ["P: Header: Harbour", "P: " + words])
    }

    // MARK: - Comments

    /// A comment `identifier` that says `text`, by the author of that object,
    /// answered by `answers`.
    private func comment(_ identifier: UInt64, _ text: String, author: UInt64? = 80, answers: [UInt64] = []) -> IWorkFixtureObject {
        IWorkFixtureObject(
            identifier, 3056, [.string(1, text), .message(2, [.double(1, 700_000_000)])]
                + (author.map { [.reference(3, $0)] } ?? []) + answers.map { .reference(4, $0) }
        )
    }

    /// Comments are read after the text and its footnotes, in the order of
    /// the words they are on, whichever table holds them, each with its
    /// answers. A highlight without a comment and a comment on deleted words
    /// are not read.
    func testComments() throws {
        let highlight = { (identifier: UInt64) in IWorkFixtureObject(identifier, 2013, [.reference(1, identifier + 10)]) }
        let range = { (start: UInt64, object: UInt64) in
            IWorkField.message(1, [.message(1, [.int(1, start), .int(2, 3)]), .reference(2, object)])
        }
        let objects = body(
            "The quay\u{FFFC} is long and gone.",
            [9: [(8, 90)], 22: [(17, 5), (26, nil)], 23: [(4, 60), (7, nil), (12, 61), (21, 62)]],
            [.message(25, [range(4, 60), range(0, 63), range(26, 64)])]
        ) + (60...64).map(highlight) + [
            comment(70, "Which one?\n\nThe long one?", answers: [75, 76, 70]), comment(71, "", author: nil), comment(72, "On gone words"),
            comment(73, "First"), comment(74, "Last", author: nil), comment(75, "The north one.", author: 81), comment(76, ""),
            IWorkFixtureObject(80, 212, [.string(1, "Oda Brandt")]), IWorkFixtureObject(81, 212, [.string(1, "Ben Ito")]),
            IWorkFixtureObject(90, 2008, [.reference(2, 91)]), IWorkFixture.storage(91, "A note.")
        ]
        let text = ["P: The quay is long.", "P: A note."]
        XCTAssertEqual(try lines(objects, as: .comments), text + [
            "P: Comment by Oda Brandt: First", "P: Comment by Oda Brandt: Which one?", "P: The long one?",
            "P: Comment by Ben Ito: The north one.", "P: Comment: Last"
        ])
        XCTAssertEqual(try lines(objects, as: .headersAndFooters), text)
        XCTAssertEqual(try lines(objects, as: .neither), text)
    }

    /// The body uses the only block. The first comment has to stop the
    /// reading before the large reply has even been looked up.
    func testPagesStopsBeforeTheNextReplyWhenTheBookIsFull() throws {
        let objects = body("Words.", [23: [(0, 60)]]) + [
            IWorkFixtureObject(60, 2013, [.reference(1, 70)]),
            comment(70, "A remark.", author: nil, answers: [71]),
            comment(71, String(repeating: "Reply.", count: 1_000), author: nil)
        ]
        var limits = IWorkLimits.standard
        limits.blocks = 1
        limits.workFloor = 2_000
        limits.workFactor = 0
        try IWorkLimits.$current.withValue(limits) {
            XCTAssertEqual(try lines(objects, as: .neither), ["P: Words."])
            try MarginReading.$current.withValue(.comments) {
                let store = try IWorkFixture.store(objects)
                var withComments = IWorkContentReader(store: store, labels: IWorkFixture.labels)
                XCTAssertThrowsError(try withComments.read(expecting: .pages)) { error in
                    XCTAssertEqual(error as? IWorkDamage, .tooLarge)
                }
                XCTAssertFalse(store.workIsSpent)
            }
        }
    }

    /// References that lead nowhere, or to an object of another type, read
    /// as nothing.
    func testBrokenReferencesReadAsNothing() throws {
        let objects = body("Words.", [17: [(0, 2), (0, 3), (1, 500)], 23: [(0, 2), (1, 500), (2, 60)]]) + [
            IWorkFixtureObject(3, 10_011, [.reference(25, 2), .int(18, 1), .reference(23, 500)]),
            IWorkFixtureObject(60, 2013, [.reference(1, 2)])
        ]
        XCTAssertEqual(try lines(objects, as: .both), ["P: Words."])
    }

    // MARK: - The samples

    /// The samples read alike whatever is asked for: the real document's
    /// eighteen headers and footers are empty, and the other has none.
    func testTheSamplesReadAlike() throws {
        for path in ["pages/Pages_5.pages", "pages/allotment-minutes.pages"] {
            guard case .objects(let store) = try IWorkPackage.contents(of: try copyOfFormatSample(path)) else {
                return XCTFail("\(path) holds no objects")
            }
            let read = { (reading: MarginReading) in
                try MarginReading.$current.withValue(reading) {
                    var reader = IWorkContentReader(store: store, labels: IWorkFixture.labels)
                    return IWorkFixture.lines(try reader.read(expecting: .pages).blocks)
                }
            }
            let usual = try read(.neither)
            XCTAssertFalse(usual.isEmpty, path)
            XCTAssertEqual(try read(.both), usual, path)
        }
    }
}
