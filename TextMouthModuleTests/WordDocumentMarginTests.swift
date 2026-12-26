import XCTest
@testable import TextMouthParsers

/// The reader of Word 97-2003 documents reads the headers and footers of a
/// document's sections (DR16) and its comments (DR15) only when it is asked
/// to, from the two stories the file keeps them in ([MS-DOC] 2.3.3 and 2.3.4).
final class WordDocumentMarginTests: XCTestCase {
    private typealias Run = WordDocumentBuilder.Run
    private typealias Paragraph = WordDocumentBuilder.Paragraph

    // MARK: - Fixtures

    /// The places of a section's headers and footers in the file.
    private enum Place: Int, CaseIterable {
        case evenHeader, oddHeader, evenFooter, oddFooter, firstHeader, firstFooter
    }

    /// The document whose sections each hold one of `sections`: a paragraph,
    /// and the headers and footers that begin with it, by their places.
    private func document(
        _ sections: [(text: [Run], margins: [Place: [Run]])], hasEvenPages: Bool = false
    ) -> WordDocumentBuilder {
        var builder = WordDocumentBuilder()
        // The separators of the notes, which come first; one of them has words here.
        var story = [Paragraph("Separator")]
        var starts = [0] + [Int](repeating: 10, count: 5)
        for (index, section) in sections.enumerated() {
            let isLast = index == sections.count - 1
            builder.paragraphs.append(Paragraph(runs: section.text, mark: isLast ? 0x0D : 0x0C))
            if !isLast { builder.sectionBreaks.append((index, nil)) }
            for place in Place.allCases {
                starts.append(length(of: story))
                // Each ends its own paragraph and then the story.
                if let runs = section.margins[place] { story += [Paragraph(runs: runs), Paragraph("")] }
            }
        }
        starts.append(length(of: story))
        story.append(Paragraph(""))
        builder.stories[.headers] = story
        builder.extraStructures[.headerText] = (starts + [length(of: story)]).flatMap(WordDocumentBuilder.le32)
        builder.extraStructures[.documentProperties] = [hasEvenPages ? 1 : 0, 0]
        return builder
    }

    /// How many characters `paragraphs` take, marks included.
    private func length(of paragraphs: [Paragraph]) -> Int {
        paragraphs.reduce(0) { $0 + $1.runs.reduce(1) { $0 + $1.text.utf16.count } }
    }

    /// Puts the comments `comments` into `builder`, each on the character of
    /// the main text at its mark.
    private func addComments(_ comments: [(mark: Int, author: Int, paragraphs: [Paragraph])], by authors: [String], to builder: inout WordDocumentBuilder) {
        var story: [Paragraph] = []
        var starts: [Int] = []
        for comment in comments {
            starts.append(length(of: story))
            story += comment.paragraphs
        }
        starts.append(length(of: story))
        builder.stories[.comments] = story + [Paragraph("")]
        builder.extraStructures[.commentText] = (starts + [length(of: story) + 1]).flatMap(WordDocumentBuilder.le32)
        builder.extraStructures[.commentReferences] = (comments.map(\.mark) + [9_999]).flatMap(WordDocumentBuilder.le32)
            + comments.flatMap { [UInt8](repeating: 0, count: 20) + WordDocumentBuilder.le16($0.author) + [UInt8](repeating: 0, count: 8) }
        builder.extraStructures[.commentAuthors] = authors.flatMap { name in
            WordDocumentBuilder.le16(name.utf16.count) + name.utf16.flatMap { WordDocumentBuilder.le16(Int($0)) }
        }
    }

    /// The body of the HTML of the document, read as `reading`.
    private func body(_ builder: WordDocumentBuilder, as reading: MarginReading, pages: Bool = false) throws -> String {
        try MarginReading.$current.withValue(reading) { try wordBody(of: builder.build(), pages: pages) }
    }

    /// The document's paragraphs as a listener hears them.
    private func heard(_ builder: WordDocumentBuilder, as reading: MarginReading, pages: Bool = false) throws -> [String] {
        try officeHeard("<html><body>\(body(builder, as: reading, pages: pages))</body></html>")
    }

    // MARK: - Not asked

    /// With neither asked for, the HTML is that of the same document with no
    /// header, footer, or comment at all, to the byte.
    func testNothingIsReadUnlessAsked() throws {
        var full = document([([Run("First")], [.oddHeader: [Run("Harbour Report")]]), ([Run("Second")], [:])])
        addComments([(1, 0, [Paragraph("Check")])], by: ["Oda Brandt"], to: &full)
        var bare = full
        bare.stories = [:]
        bare.extraStructures = [:]
        for pages in [false, true] {
            XCTAssertEqual(try body(full, as: .neither, pages: pages), try body(bare, as: .neither, pages: pages))
        }
    }

    // MARK: - Headers and footers

    /// A header is read where it first applies or changes, before the words of
    /// its section and on their page; a section that names none has those of
    /// the section before. The separators of the notes are no header.
    func testAHeaderIsReadWhereItFirstAppliesOrChanges() throws {
        let builder = document([
            ([Run("One")], [.oddHeader: [Run("Tides")], .oddFooter: [Run("Port Authority")]]), ([Run("Two")], [:]),
            ([Run("Three")], [.oddHeader: [Run("Moorings")]]), ([Run("Four")], [.oddHeader: [Run("Tides")]]),
        ])
        XCTAssertEqual(try heard(builder, as: .headersAndFooters), [
            "Header: Tides", "Footer: Port Authority", "One", "Two", "Header: Moorings", "Three", "Header: Tides", "Four",
        ])
        let paged = try body(builder, as: .headersAndFooters, pages: true)
        XCTAssertTrue(paged.contains("<p>\(page(3))Header: Moorings</p>\n<p>Three</p>\n"), paged)
        XCTAssertEqual(paged.components(separatedBy: "doc-pagebreak").count - 1, 4)
    }

    /// The page-break element of page `number`.
    private func page(_ number: Int) -> String { "<span role=\"doc-pagebreak\" aria-label=\"\(number)\"></span>" }

    /// The first page's header counts only where the section has a title page,
    /// and the even pages' only where the document's pages differ.
    func testTheHeadersOfTheFirstAndTheEvenPages() throws {
        let margins: [Place: [Run]] = [.firstHeader: [Run("The first")], .oddHeader: [Run("The odd")], .evenHeader: [Run("The even")]]
        XCTAssertEqual(try heard(document([([Run("Words")], margins)]), as: .headersAndFooters), ["Header: The odd", "Words"])
        var titled = document([([Run("Words")], margins)], hasEvenPages: true)
        titled.titlePageSections = [0]
        XCTAssertEqual(try heard(titled, as: .headersAndFooters), ["Header: The first", "Header: The odd", "Header: The even", "Words"])
    }

    /// The parts of a line, its fields, and its hidden and deleted words; the
    /// page's number is the page's own where the book has pages.
    func testTheLineOfAHeader() throws {
        var deleted = Run("gone")
        deleted.isDeleted = true
        let header = [
            Run("Harbour "), Run("secret", hidden: 1), deleted, Run("Report\t\u{13} STYLEREF \"Heading 1\" \u{14}Chapter 9\u{15}\t"),
            Run("page \u{13} PAGE  \\* MERGEFORMAT \u{14}7\u{15} of \u{13} NUMPAGES \u{14}12\u{15}"),
        ]
        let builder = document([([Run("One")], [:]), ([Run("Two")], [.oddHeader: header, .oddFooter: [Run("- \u{13} PAGE \u{14}7\u{15} -")]])])
        XCTAssertEqual(try heard(builder, as: .headersAndFooters), ["One", "Header: Harbour Report, page 7 of 12", "Two"])
        XCTAssertEqual(try heard(builder, as: .headersAndFooters, pages: true), ["One", "Header: Harbour Report, page 2 of 12", "Two"])
        let only = document([([Run("Words")], [.oddFooter: [Run("\u{13} PAGE \u{14}7\u{15}")]])])
        XCTAssertEqual(try heard(only, as: .neither, pages: true), ["Words"])
        XCTAssertEqual(try heard(only, as: .headersAndFooters, pages: true), ["Page 1", "Words"])
        XCTAssertEqual(try heard(only, as: .headersAndFooters), ["Page 7", "Words"])
    }

    /// A section may begin with a table, whose first cell may be empty: the
    /// header comes before the whole of it.
    func testAHeaderComesBeforeATable() throws {
        let inTable = WordDocumentBuilder.modifier(WordSprm.inTable, 1)
        let rowEnd = inTable + WordDocumentBuilder.modifier(WordSprm.rowEnd, 1)
        var builder = document([([Run("Words")], [.oddHeader: [Run("Tides")]])])
        builder.paragraphs = [
            Paragraph("", modifiers: inTable, mark: 0x07), Paragraph("Vik", modifiers: inTable, mark: 0x07), Paragraph("", modifiers: rowEnd, mark: 0x07),
            Paragraph("After"),
        ]
        let read = try body(builder, as: .headersAndFooters)
        XCTAssertTrue(read.hasPrefix("<p>Header: Tides</p>\n<table>"), read)
        XCTAssertEqual(read.replacingOccurrences(of: "<p>Header: Tides</p>\n", with: ""), try body(builder, as: .neither))
    }

    /// A lone section with no title or even pages uses only its odd
    /// header and footer. Spare slots and oversized runs stop at the reader.
    func testOnlyReachableHeaderRangesAreDecoded() {
        let starts = [Int](repeating: 0, count: 6) + [0, 1, 100_000, 100_001, 100_002, 100_003, 100_004, 100_005, 100_006]
        let table = OLEBytes(starts.flatMap(WordDocumentBuilder.le32))
        var decoded: [Range<Int>] = []
        let margins = WordHeaders.margins(
            of: 0..<100_006, positions: 0..<table.count, in: table, titlePages: [false], hasEvenPages: false
        ) { ranges in
            decoded = ranges
            return ranges.map { _ in ["Words"] }
        }
        XCTAssertEqual(decoded, [1..<(1 + MarginLines.inputLimit), 100_001..<100_002])
        XCTAssertEqual(margins.first?.map(\.kind), [.header, .footer])
    }

    /// A table of the headers that does not fit their story loses the headers
    /// and nothing else.
    func testADamagedHeaderTableLosesTheHeadersOnly() throws {
        let whole = document([([Run("One")], [.oddHeader: [Run("Tides")]]), ([Run("Two")], [:])])
        let table = try XCTUnwrap(whole.extraStructures[.headerText])
        let damages: [[UInt8]] = [[], [1, 2, 3], Array(table.dropLast(2)), [UInt8](repeating: 0xFF, count: table.count), Array(table.reversed())]
        for damage in damages {
            var damaged = whole
            damaged.extraStructures[.headerText] = damage
            XCTAssertEqual(try heard(damaged, as: .headersAndFooters), ["One", "Two"], "\(damage)")
        }
    }

    /// A document whose only words are in a header is read as it always was.
    func testADocumentWithWordsInItsHeaderAlone() throws {
        var builder = document([([], [.oddHeader: [Run("Harbour Report")]])])
        addComments([(0, 0, [Paragraph("Check")])], by: ["Oda"], to: &builder)
        let usual = try body(builder, as: .neither)
        XCTAssertTrue(usual.contains("Harbour Report"))
        XCTAssertEqual(try body(builder, as: .both), usual)
    }

    // MARK: - Comments

    /// Comments follow the notes and the text boxes, though the file keeps
    /// them before, each after the name of who wrote it, said once; one whose
    /// mark is hidden is not read.
    func testCommentsFollowTheNotesAndTheBoxes() throws {
        var builder = document([([Run("Words go on")], [:])])
        builder.paragraphs = [Paragraph(runs: [Run("Words"), Run("secret", hidden: 1), Run(" go on")])]
        builder.stories[.footnotes] = [Paragraph("A note")]
        builder.stories[.endnotes] = [Paragraph("An endnote")]
        builder.stories[.textBoxes] = [Paragraph("A box")]
        addComments([
            (2, 1, [Paragraph("\u{05}Is this so?"), Paragraph("I doubt it.")]), (7, 0, [Paragraph("Hidden")]), (12, 0, [Paragraph("Yes & no")]),
            (13, 9, [Paragraph("Unsigned")]), (14, 0, [Paragraph("")]),
        ], by: ["Åse Vik", "Oda Brandt"], to: &builder)
        XCTAssertEqual(try heard(builder, as: .comments, pages: true), [
            "Words go on", "A note", "An endnote", "A box", "Comment by Oda Brandt: Is this so?", "I doubt it.", "Comment by Åse Vik: Yes & no",
            "Comment: Unsigned",
        ])
        XCTAssertEqual(try heard(builder, as: .headersAndFooters), ["Words go on", "A note", "An endnote", "A box"])
    }

    /// A long name stored once must also be formatted just once, however
    /// often the comments refer to it before the writer limits its output.
    func testCommentsShareTheIntroductionOfOneAuthor() throws {
        var builder = WordDocumentBuilder()
        let name = String(repeating: "Verbruggen ", count: 500)
        let count = 100
        addComments((0..<count).map { ($0, 0, [Paragraph("Yes")]) }, by: [name], to: &builder)
        let references = try XCTUnwrap(builder.extraStructures[.commentReferences])
        let texts = try XCTUnwrap(builder.extraStructures[.commentText])
        let authors = try XCTUnwrap(builder.extraStructures[.commentAuthors])
        let table = OLEBytes(references + texts + authors)
        let start = references.count + texts.count
        var introductions = 0
        let comments = WordComments.shown(
            of: 0..<(count * 4), references: 0..<references.count, texts: references.count..<start, authors: start..<table.count,
            in: table, leadForAuthor: { author in
                introductions += 1
                return MarginWording.comment(by: author)
            }, isNotShown: { $0.map { _ in false } }
        )
        XCTAssertEqual(comments.count, count)
        XCTAssertEqual(introductions, 1)
        XCTAssertEqual(comments.last?.lead, MarginWording.comment(by: name))
    }

    /// The body and comments, about 50 KB and 60 KB of escaped HTML, each
    /// fit a 100 KB output allowance. Only their sum must be refused.
    func testCommentsShareTheOutputLimitWithTheBody() throws {
        let words = "Read " + String(repeating: "&", count: 10_000)
        var builder = document([([Run(words)], [:])])
        addComments((0..<3).map { ($0, 0, [Paragraph("Reported")]) }, by: [String(repeating: "&", count: 4_000)], to: &builder)
        let file = builder.build()
        XCTAssertLessThan(file.count, 50_000)
        try MarginReading.$current.withValue(.comments) {
            let full = try WordDocumentReader.html(from: file, includesPages: false)
            XCTAssertGreaterThan(try XCTUnwrap(full).utf8.count, 100_000)
            try DocumentByteLimit.$current.withValue(50_000) {
                XCTAssertThrowsError(try WordDocumentReader.html(from: file, includesPages: false)) {
                    XCTAssertEqual($0 as? DocumentTooLargeError, DocumentTooLargeError(limit: 100_000))
                }
            }
        }
    }

    /// Tables of the comments that do not fit read them as one of nobody's:
    /// no words are lost to damage.
    func testDamagedCommentTables() throws {
        var builder = document([([Run("Words")], [:])])
        addComments([(1, 0, [Paragraph("Check")]), (2, 0, [Paragraph("Again")])], by: ["Oda"], to: &builder)
        builder.extraStructures[.commentReferences] = [1, 2, 3]
        XCTAssertEqual(try heard(builder, as: .comments), ["Words", "Comment: Check", "Again"])
        addComments([(1, 0, [Paragraph("Check")])], by: ["Oda"], to: &builder)
        builder.extraStructures[.commentAuthors] = [0xFF, 0xFF, 0x41]
        XCTAssertEqual(try heard(builder, as: .comments), ["Words", "Comment: Check"])
    }
}
