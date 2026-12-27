import XCTest
@testable import TextMouthParsers

/// How the reader of Keynote, Numbers, and Pages documents reads a text and
/// walks each kind of document: paragraphs and their breaks, what is
/// anchored in a text, tracked deletions, headings by style, footnotes,
/// text boxes and groups, slides in order with their titles and notes, and
/// sheets. Each test builds the objects it reads (`IWorkFixture`).
final class IWorkTextTests: XCTestCase {

    /// A changed text may still be a valid object. Only the ZIP checksum
    /// distinguishes this file from the same document with no checksum.
    func testAChangedObjectFileIsRefusedEvenWhenItsObjectsParse() throws {
        let file = try makeIWorkDocument(named: "Notice.pages", objects: [
            IWorkFixture.pagesDocument(body: 100), IWorkFixture.storage(100, "Pier nine")
        ])
        let part = "Index/Document.iwa"
        try setRecordedChecksum(of: part, in: file, to: 0)
        XCTAssertNoThrow(try IWorkPackage.contents(of: file))

        try setRecordedChecksum(of: part, in: file, to: 1)
        XCTAssertThrowsError(try IWorkPackage.contents(of: file)) { error in
            XCTAssertEqual(error as? IWorkDamage, .malformed)
        }
    }

    // MARK: - Helpers

    /// What a Pages document reads as whose body is `body` (object 100),
    /// with `others` beside it.
    private func pagesLines(_ body: IWorkFixtureObject, _ others: [IWorkFixtureObject] = []) throws -> [String] {
        try IWorkFixture.lines([IWorkFixture.pagesDocument(body: 100), body] + others, expecting: .pages)
    }

    /// Where `needle` starts in `text`, in UTF-16 units, as the attribute
    /// tables count; -1 when it is not there.
    private func index(of needle: String, in text: String) -> Int {
        guard let range = text.range(of: needle) else { return -1 }
        return text.utf16.distance(from: text.utf16.startIndex, to: range.lowerBound)
    }

    // MARK: - Paragraphs

    /// A line feed ends a paragraph, and so do a paragraph separator, a
    /// page break, a section break, and a column break; a line separator
    /// and a vertical tab are line breaks inside one; empty paragraphs and
    /// other control characters are no text.
    func testParagraphsAndTheCharactersThatEndThem() throws {
        let text = "One\n\n\nTwo\u{2029}Three\u{05}Four\u{04}Five\u{0C}Six\u{2028}still six\u{0B}and still\n"
            + "  Seven\u{01}\u{FEFF} with a\ttab  \n"
        XCTAssertEqual(try pagesLines(IWorkFixture.storage(100, text)), [
            "P: One", "P: Two", "P: Three", "P: Four", "P: Five",
            "P: Six / still six / and still", "P: Seven with a\ttab",
        ])
    }

    /// A text kept as several strings is their whole, and a text with no
    /// words gives nothing.
    func testATextInSeveralStringsAndATextWithoutWords() throws {
        let split = IWorkFixtureObject(100, 2001, [.string(3, "A sentence cut "), .string(3, "in two.\nAnd"), .string(3, " a second.")])
        XCTAssertEqual(try pagesLines(split), ["P: A sentence cut in two.", "P: And a second."])
        XCTAssertEqual(try pagesLines(IWorkFixture.storage(100, "\n \n\u{05}\n")), [])
        XCTAssertEqual(try pagesLines(IWorkFixtureObject(100, 2001, [])), [])
    }

    /// Indexes count UTF-16 units: an emoji before an anchor takes two.
    func testAttributeIndexesCountUTF16Units() throws {
        let text = "Boats 🚤🚤 and a box\u{FFFC} beside them."
        let body = IWorkFixture.storage(100, text, attachments: [(index(of: "\u{FFFC}", in: text), 300)])
        XCTAssertEqual(index(of: "\u{FFFC}", in: text), 20)
        XCTAssertEqual(
            try pagesLines(body, [
                IWorkFixtureObject(300, 2003, [.reference(1, 310)]),
                IWorkFixture.shape(310, storage: 311),
                IWorkFixture.storage(311, "In the box."),
            ]),
            ["P: Boats 🚤🚤 and a box beside them.", "P: In the box."]
        )
    }

    /// What a tracked change deleted is not read: from an entry that names
    /// its change to the next entry, or to the end of the text.
    func testTrackedDeletionsAreLeftOut() throws {
        let text = "Keep this, drop this, keep that.\nDrop the rest of it."
        let body = IWorkFixture.storage(100, text, deletions: [
            (index(of: "drop this, ", in: text), 900),
            (index(of: "keep that", in: text), nil),
            (index(of: "Drop the rest", in: text), 900),
        ])
        XCTAssertEqual(try pagesLines(body), ["P: Keep this, keep that."])
        // A deletion across a paragraph's end joins what is left.
        let joined = "First half\nsecond half."
        let across = IWorkFixture.storage(100, joined, deletions: [(index(of: " half\n", in: joined), 900), (index(of: "second", in: joined), nil)])
        XCTAssertEqual(try pagesLines(across), ["P: Firstsecond half."])
    }

    // MARK: - Headings

    /// The styles of the heading tests: built-in identifiers, a variation,
    /// an old document's outline levels, and styles that are no heading's.
    private var styles: [IWorkFixtureObject] {
        [
            IWorkFixture.paragraphStyle(201, styleIdentifier: "text-0-paragraphstyle-Title"),
            IWorkFixture.paragraphStyle(202, styleIdentifier: "text-6-paragraphstyle-Subtitle"),
            IWorkFixture.paragraphStyle(203, styleIdentifier: "text-11-paragraphstyle-Heading 1"),
            IWorkFixture.paragraphStyle(204, styleIdentifier: "text-13-paragraphstyle-Heading 3"),
            IWorkFixture.paragraphStyle(205, styleIdentifier: "text-19-paragraphstyle-Heading 9"),
            IWorkFixture.paragraphStyle(206, styleIdentifier: "text-10-paragraphstyle-Heading"),
            IWorkFixture.paragraphStyle(207, styleIdentifier: "text-20-paragraphstyle-Body 1", outline: 0),
            // A variation, and a variation of it, of Heading 3.
            IWorkFixture.paragraphStyle(208, parent: 204),
            IWorkFixture.paragraphStyle(209, parent: 208, outline: 7),
            // An old document's styles: numbered identifiers and outline levels.
            IWorkFixture.paragraphStyle(210, styleIdentifier: "paragraph-style-35", outline: 0),
            IWorkFixture.paragraphStyle(211, styleIdentifier: "paragraph-style-33", outline: 1),
            IWorkFixture.paragraphStyle(212, styleIdentifier: "paragraph-style-5122", outline: 8),
            IWorkFixture.paragraphStyle(213, styleIdentifier: "paragraph-style-32", outline: 4_294_967_295),
            IWorkFixture.paragraphStyle(214, styleIdentifier: "paragraph-style-40"),
            // An old variation takes its parent's outline level.
            IWorkFixture.paragraphStyle(215, parent: 211),
            // Styles whose parents lead back to themselves, or nowhere.
            IWorkFixture.paragraphStyle(216, parent: 217),
            IWorkFixture.paragraphStyle(217, parent: 216),
            IWorkFixture.paragraphStyle(218, parent: 218),
            IWorkFixture.paragraphStyle(219, parent: 9_999),
        ]
    }

    /// A paragraph's heading level comes from its style: the built-in
    /// style's name at the end of the style's identifier, a parent's for a
    /// variation, or, in an old document, the outline level.
    func testHeadingLevelsComeFromTheStyle() throws {
        let expected: [(UInt64, String)] = [
            (201, "H1"), (202, "H2"), (203, "H1"), (204, "H3"), (205, "H6"), (206, "H1"), (207, "P"),
            (208, "H3"), (209, "H3"),
            (210, "H1"), (211, "H2"), (212, "H6"), (213, "P"), (214, "P"), (215, "H2"),
            (216, "P"), (217, "P"), (218, "P"), (219, "P"),
        ]
        var text = ""
        var entries: [(Int, UInt64?)] = []
        for (style, _) in expected {
            entries.append((text.utf16.count, style))
            text += "Paragraph in style \(style)\n"
        }
        XCTAssertEqual(
            try pagesLines(IWorkFixture.storage(100, text, styles: entries), styles),
            expected.map { "\($0.1): Paragraph in style \($0.0)" }
        )
    }

    /// An entry without a style carries on the style before it, a style
    /// that is no object is no heading's, a heading is one line, and a
    /// paragraph takes the style in force where it starts.
    func testStyleEntriesWithoutAStyleCarryOn() throws {
        let text = "First heading\nSecond heading\nBody\nStill body\nA heading\u{2028}on two lines\nLast"
        let body = IWorkFixture.storage(100, text, styles: [
            (index(of: "First", in: text), 203),
            (index(of: "Second", in: text), nil),
            (index(of: "Body", in: text), 207),
            (index(of: "Still", in: text), nil),
            (index(of: "A heading", in: text), 204),
            // A second entry inside the paragraph does not change it.
            (index(of: "on two", in: text), 207),
            (index(of: "Last", in: text), 8_888),
        ])
        XCTAssertEqual(try pagesLines(body, styles), [
            "H1: First heading", "H1: Second heading", "P: Body", "P: Still body", "H3: A heading on two lines", "P: Last",
        ])
    }

    /// The built-in names are read from the end of an identifier, whatever
    /// stands before them.
    func testBuiltInStyleNames() {
        XCTAssertEqual(IWorkContentReader.builtInStyleName(in: "text-12-paragraphstyle-Heading 2"), "Heading 2")
        XCTAssertEqual(IWorkContentReader.builtInStyleName(in: "captions-0-paragraphstyle-Caption Title"), "Caption Title")
        XCTAssertNil(IWorkContentReader.builtInStyleName(in: "paragraph-style-33"))
        XCTAssertNil(IWorkContentReader.builtInStyleName(in: ""))
        for (name, level) in [
            ("Title", 1), ("Subtitle", 2), ("Heading", 1), ("Heading 1", 1), ("Heading 4", 4), ("Heading 6", 6),
            ("Heading 9", 6), ("Heading 0", 1), ("Heading Red", 1), ("Body", 0), ("Caption Title", 0), ("", 0),
        ] {
            XCTAssertEqual(IWorkContentReader.headingLevel(ofBuiltInStyle: name), level, name)
        }
    }

    // MARK: - What Is Anchored in a Text

    /// A footnote is read after the text its mark stands in, in the order
    /// of the marks; a page number and an unknown attachment are not read.
    func testFootnotesFollowTheText() throws {
        let text = "A claim\u{FFFC} and another\u{FFFC}, on page \u{FFFC}.\nThe next paragraph\u{FFFC}."
        let marks = text.utf16.enumerated().filter { $0.element == 0xFFFC }.map(\.offset)
        XCTAssertEqual(marks.count, 4)
        let body = IWorkFixture.storage(100, text, attachments: [(marks.first ?? 0, 501), (marks.dropFirst().first ?? 0, 502), (marks.dropFirst(2).first ?? 0, 503), (marks.last ?? 0, 504)])
        XCTAssertEqual(
            try pagesLines(body, [
                IWorkFixtureObject(501, 2008, [.reference(2, 511)]),
                IWorkFixtureObject(502, 2008, [.reference(2, 512)]),
                IWorkFixtureObject(503, 2043, [.string(3, "7")]),
                IWorkFixture.storage(511, "The first note."),
                IWorkFixture.storage(512, "The second note,\u{FFFC} which has a note of its own.", attachments: [(16, 505)]),
                IWorkFixtureObject(505, 2008, [.reference(2, 513)]),
                IWorkFixture.storage(513, "A note in a note is not read."),
            ]),
            [
                "P: A claim and another, on page .", "P: The next paragraph.",
                "P: The first note.", "P: The second note, which has a note of its own.",
            ]
        )
    }

    /// A text box, a group, and a picture anchored in a text are read right
    /// after the paragraph that holds them, a drawable met twice is read
    /// once, and a group that holds itself ends. A picture without a
    /// description is there as such (FR62); a movie without one is silent.
    func testDrawablesAnchoredInAText() throws {
        let text = "Before\u{FFFC}\u{FFFC}\u{FFFC}\nAfter"
        let body = IWorkFixture.storage(100, text, attachments: [(6, 301), (7, 302), (8, 301)])
        XCTAssertEqual(
            try pagesLines(body, [
                IWorkFixtureObject(301, 2003, [.reference(1, 320)]),
                IWorkFixtureObject(302, 2003, [.reference(1, 330)]),
                // A group of a text box, a picture, itself, and a nested group.
                IWorkFixtureObject(320, 3008, [.reference(2, 321), .reference(2, 322), .reference(2, 320), .reference(2, 323)]),
                IWorkFixture.shape(321, storage: 341),
                IWorkFixture.storage(341, "Box one."),
                IWorkFixtureObject(322, 3005, [.message(1, [.string(8, "  A lighthouse  seen\nfrom the pier. ")])]),
                IWorkFixtureObject(323, 3008, [.reference(2, 321), .reference(2, 324)]),
                // A movie with no description, and a picture whose description is only spaces.
                IWorkFixtureObject(324, 3007, [.message(1, [])]),
                IWorkFixtureObject(330, 3005, [.message(1, [.string(8, "   ")])]),
            ]),
            ["P: Before", "P: Box one.", "picture: A lighthouse seen from the pier.", "picture without words", "P: After"]
        )
    }

    /// A picture without a description is known by the number of its file in
    /// the document, so one that every page shows is an ornament.
    func testAPictureWithoutADescriptionIsKnownByItsFile() throws {
        var reader = IWorkContentReader(
            store: try IWorkFixture.store([
                IWorkFixture.pagesDocument(body: 100),
                IWorkFixture.storage(100, "Before\u{FFFC}", attachments: [(6, 301)]),
                IWorkFixtureObject(301, 2003, [.reference(1, 320)]),
                IWorkFixtureObject(320, 3005, [.message(1, []), .reference(11, 57)]),
            ]),
            labels: IWorkFixture.labels
        )
        XCTAssertEqual(try reader.read(expecting: .pages).blocks.last, .picture(PictureMarkdown.words(description: nil, picture: "data57")))
    }

    /// Text boxes nested deeper than the limit stop being read, without a
    /// trap or an endless walk.
    func testNestingIsHeldToTheLimit() throws {
        // Each text holds a box whose text holds the next box.
        var objects: [IWorkFixtureObject] = [IWorkFixture.pagesDocument(body: 100)]
        for depth in 0..<40 {
            let base = UInt64(100 + depth * 10)
            objects += [
                IWorkFixture.storage(base, "Level \(depth)\u{FFFC}", attachments: [("Level \(depth)".utf16.count, base + 1)]),
                IWorkFixtureObject(base + 1, 2003, [.reference(1, base + 2)]),
                IWorkFixture.shape(base + 2, storage: base + 10),
            ]
        }
        let lines = try IWorkFixture.lines(objects, expecting: .pages)
        XCTAssertEqual(lines.first, "P: Level 0")
        XCTAssertTrue(lines.count > 2 && lines.count < 12, "\(lines.count) levels were read")
    }

    // MARK: - Pages

    /// A Pages document reads its body, then its footnotes, then what
    /// floats on its pages; a page-layout document has only the last.
    func testAPagesDocumentsBodyThenItsFloatingDrawables() throws {
        let floating = IWorkFixtureObject(300, 10_012, [
            .message(1, [.int(1, 0), .message(4, [.reference(1, 310)]), .message(2, [.reference(1, 320)])]),
            .message(1, [.int(1, 1), .message(3, [.reference(1, 330)]), .message(4, [.reference(1, 310)])]),
        ])
        let boxes = [
            IWorkFixture.shape(310, storage: 311), IWorkFixture.storage(311, "A box on page one."),
            IWorkFixture.shape(320, storage: 321), IWorkFixture.storage(321, "A background box."),
            IWorkFixture.shape(330, storage: 331), IWorkFixture.storage(331, "A box on page two."),
        ]
        XCTAssertEqual(
            try IWorkFixture.lines(
                [IWorkFixture.pagesDocument(body: 100, floating: 300), IWorkFixture.storage(100, "The body."), floating] + boxes,
                expecting: .pages),
            ["P: The body.", "P: A background box.", "P: A box on page one.", "P: A box on page two."]
        )
        // No body storage at all: a page-layout document.
        XCTAssertEqual(
            try IWorkFixture.lines([IWorkFixtureObject(1, 10_000, [.reference(3, 300)]), floating] + boxes, expecting: .pages),
            ["P: A background box.", "P: A box on page one.", "P: A box on page two."]
        )
    }

    // MARK: - Keynote

    /// A placeholder (type 7) of `kind` holding the text `storage`.
    private func placeholder(_ identifier: UInt64, kind: UInt64, storage: UInt64) -> IWorkFixtureObject {
        IWorkFixtureObject(identifier, 7, [.message(1, [.reference(4, storage)]), .int(2, kind)])
    }

    /// A Keynote document whose show lists `nodes`, or keeps a tree under
    /// `root`.
    private func show(nodes: [UInt64], root: UInt64? = nil) -> [IWorkFixtureObject] {
        var tree: [IWorkField] = nodes.map { .reference(2, $0) }
        if let root { tree.append(.reference(1, root)) }
        return [IWorkFixtureObject(1, 1, [.reference(2, 2)]), IWorkFixtureObject(2, 2, [.message(3, tree)])]
    }

    /// One slide with its node: node `node`, slide `node * 100` (so that
    /// no two slides' objects share a number), a title
    /// placeholder holding `title` (owned unless `ownsTitle` is false), and
    /// the other drawables given.
    private func slide(
        node: UInt64, title: String, ownsTitle: Bool = true, skipped: Bool = false,
        drawables: [UInt64] = [], children: [UInt64] = [], note: UInt64? = nil
    ) -> [IWorkFixtureObject] {
        let slide = node * 100
        var fields: [IWorkField] = [.reference(5, slide + 1)]
        fields += (drawables + (ownsTitle ? [slide + 1] : [])).map { .reference(7, $0) }
        if let note { fields.append(.reference(27, note)) }
        return [
            IWorkFixtureObject(node, 4, children.map { .reference(1, $0) } + [.reference(2, slide), .int(4, skipped ? 1 : 0)]),
            IWorkFixtureObject(slide, 5, fields),
            placeholder(slide + 1, kind: 2, storage: slide + 2),
            IWorkFixture.storage(slide + 2, title),
        ]
    }

    /// Slides are read in the show's order, each a page and a heading; the
    /// title is read first wherever it was placed, a slide without one is
    /// "Slide N", a skipped slide keeps its number, and notes follow.
    func testSlidesInOrderWithTitlesAndNotes() throws {
        let objects = show(nodes: [11, 12, 13, 14])
            + slide(node: 11, title: "Opening\u{2028}remarks", drawables: [400, 410], note: 600)
            + slide(node: 12, title: "Removed title", ownsTitle: false, drawables: [420], note: 610)
            + slide(node: 13, title: "Skipped", skipped: true)
            + slide(node: 14, title: "   ")
            + [
                IWorkFixture.shape(400, storage: 401), IWorkFixture.storage(401, "First point\nSecond point"),
                // The slide's number, which repeats on every slide.
                placeholder(410, kind: 1, storage: 411), IWorkFixture.storage(411, "1"),
                // A body placeholder.
                placeholder(420, kind: 3, storage: 421), IWorkFixture.storage(421, "Only a body."),
                IWorkFixtureObject(600, 15, [.reference(1, 601)]),
                IWorkFixture.storage(601, "\nSay hello.\n\nThen begin."),
                IWorkFixtureObject(610, 15, [.reference(1, 611)]),
                IWorkFixture.storage(611, ""),
            ]
        XCTAssertEqual(try IWorkFixture.lines(objects, expecting: .keynote), [
            "slide 1: Opening remarks", "P: First point", "P: Second point", "notes", "P: Say hello.", "P: Then begin.",
            "slide 2", "P: Only a body.",
            "slide 4",
        ])
    }

    /// An older file keeps its slides in a tree: each node before its
    /// children, and a node that leads back up ends.
    func testSlidesKeptInATree() throws {
        let objects = show(nodes: [], root: 10)
            + [IWorkFixtureObject(10, 4, [.reference(1, 11), .reference(1, 13)])]
            + slide(node: 11, title: "One", children: [12])
            + slide(node: 12, title: "One and a half", children: [10, 11, 12])
            + slide(node: 13, title: "Two")
        XCTAssertEqual(try IWorkFixture.lines(objects, expecting: .keynote), [
            "slide 1: One", "slide 2: One and a half", "slide 3: Two",
        ])
    }

    /// A master slide, an object of another type where a slide should be,
    /// and a node without a slide read as nothing; the count of slides is
    /// held to the limit.
    func testWhatIsNoSlideIsNotReadAndSlidesAreLimited() throws {
        let objects = show(nodes: [11, 12, 13, 14, 9_999])
            + slide(node: 11, title: "Real")
            + [
                // A node whose "slide" is a text, and a "node" that is a slide.
                IWorkFixtureObject(12, 4, [.reference(2, 700)]), IWorkFixture.storage(700, "Not a slide"),
                IWorkFixtureObject(13, 5, [.reference(2, 1_100)]),
            ]
            + slide(node: 14, title: "Also real")
        XCTAssertEqual(try IWorkFixture.lines(objects, expecting: .keynote), ["slide 1: Real", "slide 4: Also real"])
        var limits = IWorkLimits.standard
        limits.slides = 1
        try IWorkLimits.$current.withValue(limits) {
            XCTAssertEqual(try IWorkFixture.lines(objects, expecting: .keynote), ["slide 1: Real"])
        }
    }

    // MARK: - Numbers and the Kind of a Document

    /// Each sheet that is not hidden is a heading, and its text boxes and
    /// tables follow in order.
    func testSheetsAreHeadingsAndHiddenSheetsAreLeftOut() throws {
        let objects: [IWorkFixtureObject] = [
            IWorkFixtureObject(1, 1, [.reference(1, 50), .reference(1, 60), .reference(1, 70), .reference(1, 700)]),
            IWorkFixtureObject(50, 2, [.string(1, " Costs "), .reference(2, 500), .reference(2, 400)]),
            IWorkFixtureObject(60, 2, [.string(1, "Hidden"), .reference(2, 400), .int(25, 1)]),
            IWorkFixtureObject(70, 2, [.string(1, "Empty sheet")]),
            IWorkFixture.shape(400, storage: 401), IWorkFixture.storage(401, "A note beside the table."),
            IWorkFixture.storage(700, "No sheet"),
        ] + IWorkFixture.table(
            base: 500, name: "Fuel", nameShown: true, columns: 2,
            tiles: [(0, [IWorkFixture.row(0, [0: IWorkFixture.cell(3, string: 1), 1: IWorkFixture.cell(3, string: 2)], columns: 2)])],
            strings: [1: "Diesel", 2: "Petrol"]
        )
        XCTAssertEqual(try IWorkFixture.lines(objects, expecting: .numbers), [
            "H1: Costs", "H2: Fuel", "P: Diesel, Petrol", "P: A note beside the table.", "H1: Empty sheet",
        ])
    }

    /// The objects say which app wrote a document, whatever its name says;
    /// the name decides only for a document with neither slides nor sheets.
    func testTheObjectsSayWhichAppWroteADocument() throws {
        /// The kind the reader finds in `objects` when the name says `expected`.
        func kind(_ objects: [IWorkFixtureObject], expecting expected: IWorkKind) throws -> IWorkKind {
            var reader = IWorkContentReader(store: try IWorkFixture.store(objects), labels: IWorkFixture.labels)
            return try reader.read(expecting: expected).kind
        }
        let pages = [IWorkFixture.pagesDocument(body: 100), IWorkFixture.storage(100, "Body")]
        let keynote = show(nodes: [11]) + slide(node: 11, title: "A slide")
        let numbers = IWorkFixture.numbersDocument(drawables: [])
        let bare = [IWorkFixtureObject(1, 1, [])]
        for expected in [IWorkKind.pages, .keynote, .numbers] {
            XCTAssertEqual(try kind(pages, expecting: expected), .pages)
            XCTAssertEqual(try kind(keynote, expecting: expected), .keynote)
            XCTAssertEqual(try kind(numbers, expecting: expected), .numbers)
        }
        XCTAssertEqual(try kind(bare, expecting: .keynote), .keynote)
        XCTAssertEqual(try kind(bare, expecting: .numbers), .numbers)
        // What is no document of the three is damage.
        for (objects, expected) in [
            (bare, IWorkKind.pages), ([IWorkFixture.storage(7, "No first object")], .pages),
            ([IWorkFixtureObject(1, 77, [])], .keynote), ([], .numbers),
        ] {
            XCTAssertThrowsError(try kind(objects, expecting: expected)) { error in
                XCTAssertEqual(error as? IWorkDamage, .malformed)
            }
        }
    }

    // MARK: - Limits and Cancelling

    /// A document that gives more blocks than the limit is too large, and
    /// a cancelled reading stops with the canceller's own error.
    func testTheBlockLimitAndCancelling() throws {
        let text = (1...600).map { "Paragraph \($0)" }.joined(separator: "\n")
        let objects = [IWorkFixture.pagesDocument(body: 100), IWorkFixture.storage(100, text)]
        var limits = IWorkLimits.standard
        limits.blocks = 599
        try IWorkLimits.$current.withValue(limits) {
            XCTAssertThrowsError(try IWorkFixture.lines(objects, expecting: .pages)) { error in
                XCTAssertEqual(error as? IWorkDamage, .tooLarge)
            }
        }
        // The text itself is held to its limit: what is past it is not read.
        limits = .standard
        limits.textUnits = 25
        try IWorkLimits.$current.withValue(limits) {
            XCTAssertEqual(try IWorkFixture.lines(objects, expecting: .pages), ["P: Paragraph 1", "P: Paragraph 2", "P: P"])
        }
        struct Stopped: Error {}
        var checks = 0
        var reader = IWorkContentReader(store: try IWorkFixture.store(objects), labels: IWorkFixture.labels) {
            checks += 1
            if checks == 2 { throw Stopped() }
        }
        XCTAssertThrowsError(try reader.read(expecting: .pages)) { XCTAssertTrue($0 is Stopped) }
        XCTAssertEqual(reader.blocks.count, 512, "the reading stopped at the second check")
    }
}
