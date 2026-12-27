import XCTest
@testable import TextMouth
@testable import TextMouthArchives
@testable import TextMouthParsers

/// Reading an eBraille book (FMT40): the walk of its content documents into
/// blocks and pages, whose cells the tests write in North American Braille
/// ASCII so they read as words (`EBrailleFixtures.cells`), and the Markdown a
/// translation of them makes, which uses TextMouth's own forward translation to
/// make the braille and its liblouis tables to read it back. Each test makes its
/// books in a sandbox folder of its own; none holds any real book's text.
final class EBrailleReaderTests: XCTestCase {

    /// The blank cell, U+2800.
    private let blank = "\u{2800}"

    /// The cells of `ascii` (`EBrailleFixtures.cells(_:)`), short for the
    /// markup the tests write.
    private func c(_ ascii: String) -> String { EBrailleFixtures.cells(ascii) }

    /// The structure the walk finds in the book whose one content document has
    /// `body`, as an unpacked folder and as a packaged `.ebrl` read the same.
    private func structure(of body: String, xhtml: Bool = false) throws -> EBrailleReader.Structure {
        let files = EBrailleFixtures.files(body: body, xhtml: xhtml)
        let fromFolder = try EBrailleReader.structure(of: EBraillePackage.open(at: EBrailleFixtures.folder(files, for: self)))
        let fromArchive = try EBrailleReader.structure(of: EBraillePackage.open(at: EBrailleFixtures.archive(files, for: self)))
        XCTAssertEqual(fromFolder.blocks, fromArchive.blocks)
        XCTAssertEqual(fromFolder.pages, fromArchive.pages)
        return fromFolder
    }

    // MARK: - The Blocks

    /// Headings of their levels, paragraphs, list items (a nested item at its
    /// depth, the words after a nested list at the outer item's), table rows as
    /// paragraphs of their cells, an `object`'s fallback, and a line break and
    /// `<?blank-line?>` as a blank cell: each in the order the markup has it.
    func testTheBlocksFollowTheMarkup() throws {
        let found = try structure(of: """
        <h1 id="h_1">\(c("SALT"))</h1>
        <?blank-line?>
        <p class="left-justified">\(c("ORSOLYA COUNTED"))<br/>\(c("TWICE"))<?blank-line?>\(c("AGAIN"))</p>
        <h2>\(c("PIER"))</h2>
        <ul style="list-style-type: none">
          <li><strong>\(c("A"))</strong></li>
          <li>\(c("B")) <em>\(c("C"))</em>\(c("D"))</li>
          <li>\(c("OUTER")) <ul><li>\(c("INNER"))</li></ul> \(c("AFTER"))</li>
        </ul>
        <table><tr><td>\(c("ONE"))</td><td>\(c("TWO"))</td></tr><tr><th>\(c("THREE"))</th></tr></table>
        <object data="images\\map.pdf" type="application/pdf" aria-label="{_auto_gen}{braille_page}">
          <p>\(c("MAP"))</p>
        </object>
        <div><span class="transcriber-note">\(c("NOTE"))</span></div>
        <h6>\(c("SMALL"))</h6>
        """)
        XCTAssertEqual(found.blocks, [
            .heading(level: 1, text: c("SALT")),
            .paragraph(text: c("ORSOLYA COUNTED TWICE AGAIN")),
            .heading(level: 2, text: c("PIER")),
            .listItem(depth: 1, text: c("A")),
            .listItem(depth: 1, text: c("B CD")),
            .listItem(depth: 1, text: c("OUTER")),
            .listItem(depth: 2, text: c("INNER")),
            .listItem(depth: 1, text: c("AFTER")),
            .paragraph(text: c("ONE TWO")),
            .paragraph(text: c("THREE")),
            .paragraph(text: c("MAP")),
            .paragraph(text: c("NOTE")),
            .heading(level: 6, text: c("SMALL")),
        ])
        XCTAssertEqual(found.skippedCharacters, 0)
        XCTAssertTrue(found.pages.isEmpty)
        XCTAssertFalse(found.usesPrintPages)
    }

    /// Any white space between words, a newline, a tab, a no-break space, and
    /// the blank cell itself, is one blank cell; none stands at a block's start
    /// or end.
    func testWhiteSpaceIsOneBlankCellBetweenWords() throws {
        let found = try structure(of: "<p>\n   \(c("AB"))  \n\t \(c("C"))\u{2800}\(c("D"))\u{00A0}\(c("E")) \n</p><p>  </p>")
        XCTAssertEqual(found.blocks, [.paragraph(text: c("AB C D E"))])
        let text = try XCTUnwrap(found.blocks.first).text
        XCTAssertFalse(text.hasPrefix(blank))
        XCTAssertFalse(text.hasSuffix(blank))
    }

    /// A graphic reads as its `alt`, where eBraille writes its description in
    /// braille (eBraille Tagging Best Practices, 2.9, whose figure has a caption
    /// after it), a word apart from the text around it; an image with no
    /// description adds nothing.
    func testAnImageReadsAsItsBrailleDescription() throws {
        let found = try structure(of: """
        <figure><img width="54" src="..\\images\\map.jpg" alt="\(c("MAP OF THE PIER"))"/>
        <figcaption>\(c("FIGURE ONE"))</figcaption></figure>
        <p>\(c("A"))<img alt="\(c("B"))"/>\(c("C")) <img src="x.jpg"/><img alt=""/>\(c("D"))</p>
        """)
        XCTAssertEqual(found.blocks, [
            .paragraph(text: c("MAP OF THE PIER")),
            .paragraph(text: c("FIGURE ONE")),
            .paragraph(text: c("A B C D")),
        ])
        XCTAssertEqual(found.skippedCharacters, 0)
    }

    /// Hidden elements, scripts, styles, a page list, and the head are not the
    /// book's text; the print a producer left in is counted, and an invisible
    /// format character (a zero width space, a soft hyphen) is not.
    func testWhatIsNotTheBooksTextIsLeftOut() throws {
        let found = try structure(of: """
        <p>\(c("A"))</p><p hidden>\(c("HIDDEN"))</p>
        <script>var cells = "\(c("SCRIPT"))";</script><style>p { color: red }</style>
        <nav epub:type="page-list" role="doc-pagelist"><ol><li><a href="#x">\(c("NAV"))</a></li></ol></nav>
        <p>\(c("B")) X\u{200B}\u{00AD}\(c("C")) \(c("D"))</p>
        """)
        XCTAssertEqual(found.blocks, [.paragraph(text: c("A")), .paragraph(text: c("B C D"))])
        XCTAssertEqual(found.skippedCharacters, 1)
    }

    /// A cell with dot 7 or 8 refuses the book: TextMouth reads six-dot
    /// braille only. A book with no braille in it, as a book of print given
    /// an eBraille name, is refused in words that say so (E2), not as a file
    /// with no text, which it is not.
    func testEightDotBrailleAndNoBrailleAreRefused() throws {
        let eightDot = try EBraillePackage.open(at: EBrailleFixtures.folder(EBrailleFixtures.files(body: "<p>\(c("A"))\u{2841}</p>"), for: self))
        XCTAssertThrowsError(try EBrailleReader.structure(of: eightDot)) { error in
            XCTAssertEqual(error as? BrailleFileError, .eightDotBraille)
        }
        let printOnly = try EBrailleFixtures.folder(EBrailleFixtures.files(body: "<h1>Just print</h1><p>Words.</p>"), for: self)
        XCTAssertThrowsError(try EBrailleReader.read(at: printOnly)) { error in
            XCTAssertEqual(error as? EBrailleRefusal, .noBraille, "\(error)")
            XCTAssertEqual(error.localizedDescription, "This eBraille book holds no braille to read.")
        }
    }

    /// A content document written as XHTML (an XML declaration, the namespace)
    /// reads as the same book as one written as APH writes it, page marks
    /// included, though the two are parsed by different parsers.
    func testXHTMLReadsAsTheSameBookAsPlainHTML() throws {
        let body = "<?braille-page ?><h1>\(c("SALT"))</h1><p>\(c("ONE TWO"))<?braille-page ?>\n\(c("THREE"))</p>"
        let plain = try structure(of: body)
        let xhtml = try structure(of: body, xhtml: true)
        XCTAssertEqual(xhtml.blocks, plain.blocks)
        XCTAssertEqual(xhtml.pages, plain.pages)
        XCTAssertEqual(plain.pages.count, 2)
    }

    // MARK: - Pages

    /// A braille page begins where its instruction stands: at a block's start,
    /// at the word after a line's end in the middle of a paragraph (the
    /// instruction is written straight after a line's last word and a newline
    /// follows it, as Treasure Island writes it), at the next block when
    /// nothing of its block follows, and after the last block. A page that
    /// begins in a paragraph's cell 8 is at the cell after the blank cell.
    func testBraillePagesBeginWhereTheirInstructionsStand() throws {
        let found = try structure(of: """
        <?braille-page ?>
        <h1>\(c("SALT"))</h1>
        <?blank-line?>
        <p>\(c("ONE TWO"))<?braille-page ?>
        \(c("THREE FOUR"))</p>
        <p>\(c("FIVE SIX"))<?braille-page ?></p>
        <p>\(c("SEVEN"))</p>
        <?braille-page ?>
        <?braille-page ?>
        """)
        XCTAssertEqual(found.blocks.count, 4)
        let second = try XCTUnwrap(found.blocks.dropFirst().first)
        XCTAssertEqual(second, .paragraph(text: c("ONE TWO THREE FOUR")))
        let places = found.pages.map { [$0.blockIndex, $0.cellOffset] }
        XCTAssertEqual(places, [[0, 0], [1, 8], [3, 0], [4, 0], [4, 0]])
        // The cell a page begins at follows a blank cell, so a paragraph's print can be cut there.
        XCTAssertEqual(Array(second.text.unicodeScalars.dropFirst(7).prefix(2)), [BrailleCells.blank] + Array(c("T").unicodeScalars))
        XCTAssertEqual(found.pages.map(\.marker.label), ["1", "2", "3", "4", "5"])
        XCTAssertFalse(found.usesPrintPages)
    }

    /// A book that marks print pages (`role="doc-pagebreak"`) has them as its
    /// pages, not its braille pages (question 35): each named by its own title,
    /// else by the page list's title for its id, else by its place among the
    /// pages; its content, the page's number in braille, is not the book's text.
    func testPrintPagesWinOverBraillePagesAndAreNamedByTheirTitles() throws {
        let body = """
        <?braille-page ?>
        <h1>\(c("SALT"))</h1>
        <span role="doc-pagebreak" id="p1" title="xii" aria-label="\(c("XII"))">\(c("XII"))</span>
        <p>\(c("ONE TWO"))<?braille-page ?>
        <span role="doc-pagebreak" id="p2" aria-label="\(c("TWO"))"></span>\(c("THREE"))</p>
        <div role="doc-pagebreak" id="p3"></div>
        <p>\(c("FOUR"))</p>
        <span epub:type="pagebreak" title="7"></span>
        """
        let files = EBrailleFixtures.files(body: body, pageList: [("ebraille/vol0.html#p2", "2"), ("ebraille/vol0.html#p3", "iii")])
        let package = try EBraillePackage.open(at: EBrailleFixtures.folder(files, for: self))
        let found = try EBrailleReader.structure(of: package)
        XCTAssertTrue(found.usesPrintPages)
        XCTAssertEqual(found.pages.map(\.marker.label), ["xii", "2", "iii", "7"])
        XCTAssertEqual(found.pages.map { [$0.blockIndex, $0.cellOffset] }, [[1, 0], [1, 8], [2, 0], [3, 0]])
        XCTAssertEqual(found.blocks, [
            .heading(level: 1, text: c("SALT")), .paragraph(text: c("ONE TWO THREE")), .paragraph(text: c("FOUR")),
        ])
    }

    /// A page list whose links spell the content document in another letter
    /// case than its file (a package made on another system) still names the
    /// pages, as the content document is still found; the id after "#" is
    /// matched as written.
    func testAPageListInAnotherLetterCaseStillNamesThePages() throws {
        let body = "<p>\(c("A"))</p><span role=\"doc-pagebreak\" id=\"p3\"></span><p>\(c("B"))</p><span role=\"doc-pagebreak\" id=\"p4\"></span>"
        let files = EBrailleFixtures.files(body: body, pageList: [("EBraille/VOL0.html#p3", "iii"), ("ebraille/vol0.html#P4", "4")])
        let found = try EBrailleReader.structure(of: EBraillePackage.open(at: EBrailleFixtures.folder(files, for: self)))
        XCTAssertEqual(found.pages.map(\.marker.label), ["iii", "2"])
    }

    /// A page with neither a title nor an id the page list names is named by its
    /// place among the pages, and so is one whose title is only the word "Page".
    func testAPrintPageWithNoNameIsNamedByItsPlace() throws {
        let found = try structure(of: "<p>\(c("A"))</p><span role=\"doc-pagebreak\"></span><p>\(c("B"))</p><span role=\"doc-pagebreak\" title=\"Page\"></span>")
        XCTAssertEqual(found.pages.map(\.marker.label), ["1", "2"])
    }

    /// Several content documents are one book: blocks and page places run on
    /// from one to the next in the reading order, and a page marked at the end
    /// of one document begins the first block of the next.
    func testSeveralDocumentsAreOneBook() throws {
        var files = EBrailleFixtures.files(body: "<?braille-page ?><p>\(c("ONE"))</p><?braille-page ?>")
        files["package.opf"] = EBrailleFixtures.packageDocument(contentFiles: ["ebraille/vol0.html", "ebraille/vol1.html"])
        files["ebraille/vol1.html"] = EBrailleFixtures.contentDocument("<p>\(c("TWO"))</p><?braille-page ?><h2>\(c("THREE"))</h2>")
        let found = try EBrailleReader.structure(of: EBraillePackage.open(at: EBrailleFixtures.folder(files, for: self)))
        XCTAssertEqual(found.blocks, [.paragraph(text: c("ONE")), .paragraph(text: c("TWO")), .heading(level: 2, text: c("THREE"))])
        XCTAssertEqual(found.pages.map { [$0.blockIndex, $0.cellOffset] }, [[0, 0], [1, 0], [2, 0]])
    }

    /// A book with more pages than a book may have (a hostile one marks a page
    /// at every cell) is refused, as a BRF's form feeds are.
    func testTooManyPagesAreRefused() throws {
        let marks = String(repeating: "<?braille-page ?>", count: MarkdownPageMarker.maximumPagesPerBook + 1)
        let package = try EBraillePackage.open(at: EBrailleFixtures.folder(EBrailleFixtures.files(body: "<p>\(c("A"))</p>" + marks), for: self))
        XCTAssertThrowsError(try EBrailleReader.structure(of: package)) { error in
            XCTAssertEqual(error as? BrailleFileError, .tooManyPages)
        }
    }

    // MARK: - The Size

    /// Content documents past the one limit a braille book has (32 MB) refuse
    /// the book by their sizes, before any is read.
    func testContentPastTheLimitIsRefusedBeforeItIsRead() throws {
        let folder = try EBrailleFixtures.folder(EBrailleFixtures.files(body: "<p>\(c("A"))</p>"), for: self)
        let big = String(repeating: " ", count: Int(BrailleBookReader.maximumFileBytes) + 1)
        try Data(big.utf8).write(to: folder.appendingPathComponent("ebraille/vol0.html"))
        let package = try EBraillePackage.open(at: folder)
        XCTAssertThrowsError(try EBrailleReader.structure(of: package)) { error in
            XCTAssertEqual(error as? BrailleFileError, .fileTooLarge)
        }
    }

    /// The structure of a packaged book of two content documents whose central
    /// directory declares the ZIP64 `sizes` (path → size), opened with the
    /// package guard's limit lifted (it stands in front of the reader and
    /// refuses sizes this large itself, `PackageGuard`), so the reader's own
    /// sum is what the test reaches.
    private func structure(declaringZIP64 sizes: [String: UInt64]) throws -> EBrailleReader.Structure {
        var files = EBrailleFixtures.files(body: "<p>\(c("A"))</p>")
        files["package.opf"] = EBrailleFixtures.packageDocument(contentFiles: ["ebraille/vol0.html", "ebraille/vol1.html"])
        files["ebraille/vol1.html"] = EBrailleFixtures.contentDocument("<p>\(c("B"))</p>")
        let archive = try EBrailleFixtures.archive(files, for: self)
        try setRecordedZIP64Values(sizes: sizes, in: archive)
        let unguarded = PackageLimits(maximumEntries: PackageLimits.standard.maximumEntries, maximumInflatedBytes: .max)
        return try PackageLimits.$current.withValue(unguarded) {
            try EBrailleReader.structure(of: EBraillePackage.open(at: archive))
        }
    }

    /// Each declared 17 MiB passes the single-document check in
    /// EBraillePackage.text. Only their sum exceeds the 32 MiB limit.
    func testZIP64SizesTogetherPastTheLimitAreRefusedBeforeAnyIsRead() throws {
        let size: UInt64 = 17 * 1_048_576
        XCTAssertThrowsError(try structure(declaringZIP64: ["ebraille/vol0.html": size, "ebraille/vol1.html": size])) { error in
            XCTAssertEqual(error as? BrailleFileError, .fileTooLarge)
        }
    }

    /// B61: ZIP64 sizes that add to more than an Int64 holds (two of 2^62), or
    /// one of 2^63 or more, which an Int64 cannot hold, refuse the book as too
    /// large and never trap. Broken, the sum or the conversion would trap, so
    /// this runs on GitHub only.
    func testZIP64SizesThatOverflowRefuseTheBookAndNeverTrap() throws {
        try TestMachine.skipUnlessGitHubRunner("A sum or a conversion of sizes that overflows would trap the host")
        let overflowing: [[String: UInt64]] = [
            ["ebraille/vol0.html": 1 << 62, "ebraille/vol1.html": 1 << 62],
            ["ebraille/vol0.html": 1 << 63],
            ["ebraille/vol0.html": .max, "ebraille/vol1.html": .max],
        ]
        for sizes in overflowing {
            XCTAssertThrowsError(try structure(declaringZIP64: sizes), "\(sizes)") { error in
                XCTAssertEqual(error as? BrailleFileError, .fileTooLarge)
            }
        }
    }

    // MARK: - List Items

    /// A list item is a bullet, inside the item above it when it is deeper,
    /// and a page that begins inside one begins at its word, as in a
    /// paragraph (DR08). A paragraph after it is a plain paragraph.
    /// The print is given as the translation would give it, so no table is asked.
    func testListItemsAreNestedBulletsAndAPageInsideOneBeginsAtItsWord() throws {
        let blocks: [BrailleBlock] = [
            .heading(level: 1, text: c("A")), .listItem(depth: 1, text: c("B C")),
            .listItem(depth: 2, text: c("D E")), .paragraph(text: c("F G")),
        ]
        // The page begins at the cell of "C", the second word of the first item.
        let pageMarker = MarkdownPageMarker(label: "", ordinal: 1)
        let starts = [BrailleBookReader.PageStart(marker: pageMarker, blockIndex: 1, cellOffset: 2)]
        let translation = BrailleBookReader.PagedTranslation(blocks: blocks, starts: starts, volumeStarts: [])
        XCTAssertEqual(translation.texts.count, blocks.count + 2, "the item is cut into two pieces as well")
        let printed = ["Title", "one two", "three four", "five six", "one", "two"].map { EmphasizedText($0) }
        let markdown = try XCTUnwrap(translation.markdown(from: printed))
        let lines = markdown.components(separatedBy: "\n").filter { !$0.isEmpty }
        XCTAssertEqual(lines, ["# Title", "- one" + pageMarker.markdown, "  two", "  - three four", "five six"])
    }

    // MARK: - The Markdown

    /// The book reads as the print it was made from: headings of their levels,
    /// paragraphs, and bullets, each block a line and a blank line between,
    /// from the folder and from the packaged file alike.
    func testTheMarkdownIsThePrintTheBrailleWasMadeFrom() throws {
        let files = EBrailleFixtures.files(body: try EBrailleFixtures.body(translatedWith: "en-ueb-g2.ctb", for: self))
        let expected = """
        # The Salt Ledger

        Orsolya counted the barrels twice and wrote both numbers in her ledger.

        ## The Pier

        The totals did not agree, so she counted a third time on the pier.

        - A letter arrived on Friday from a cousin.

        - Nobody at the harbour office could explain the missing barrel.
        """
        for source in [try EBrailleFixtures.folder(files, for: self), try EBrailleFixtures.archive(files, for: self)] {
            // Markdown writes a character that could be read as a mark with a backslash before it.
            let markdown = try EBrailleReader.markdown(of: source, table: "en-ueb-g2.ctb")
            XCTAssertEqual(markdown.replacingOccurrences(of: "\\", with: ""), expected, source.lastPathComponent)
        }
    }

    /// The parsed book reads the same words: its headings are the book's,
    /// at their levels, as the reader lists them.
    func testTheParsedBookHasTheHeadings() throws {
        let source = try EBrailleFixtures.folder(EBrailleFixtures.files(body: try EBrailleFixtures.body(translatedWith: "en-ueb-g2.ctb", for: self)), for: self)
        let content = try EBrailleReader.parse(url: source, title: "The Salt Ledger", table: "en-ueb-g2.ctb")
        let text = content.chapters.map(\.text).joined(separator: "\n")
        for word in ["Salt Ledger", "barrels", "Pier", "Friday", "harbour"] {
            XCTAssertTrue(text.contains(word), word)
        }
    }

    /// With pages, a page marker stands where each braille page begins and the
    /// reading text is the same, word for word: with the markers left out the
    /// Markdown is what it is without them.
    func testPageMarkersChangeNoWord() throws {
        let files = EBrailleFixtures.files(body: try EBrailleFixtures.body(translatedWith: "en-ueb-g2.ctb", pageBefore: [0, 3, 5], for: self))
        let source = try EBrailleFixtures.folder(files, for: self)
        let plain = try EBrailleReader.markdown(of: source, table: "en-ueb-g2.ctb")
        let paged = try EBrailleReader.markdown(of: source, table: "en-ueb-g2.ctb", includesPages: true)
        XCTAssertFalse(plain.contains("<!-- page:"))
        XCTAssertEqual(paged.components(separatedBy: "<!-- page: ").count - 1, 3)
        XCTAssertTrue(paged.hasPrefix("<!-- page: 1 -->"), paged)
        // A page that begins at an item of a list stands in the item (DR08), and the item's words follow on a line of
        // their own, at the item's margin.
        let markers = try NSRegularExpression(pattern: "<!-- page: [^>]* -->\\s*")
        let stripped = markers.stringByReplacingMatches(in: paged, range: NSRange(paged.startIndex..., in: paged), withTemplate: "")
        XCTAssertEqual(stripped, plain)
    }

    // MARK: - The Table

    /// A book that says "UEB" and no grade is read as contracted when its
    /// braille is, as uncontracted when it is not, and either way it is said to
    /// be guessed; one that states its grade is not. Each table reads the
    /// book it chose into its print.
    func testTheTableIsChosenFromWhatTheBookSaysAndItsBraille() throws {
        let cases: [(system: String, table: String, origin: BrailleTableOrigin?)] = [
            ("UEB", "en-ueb-g2.ctb", .guessed), ("UEB grade 2", "en-ueb-g2.ctb", nil),
        ]
        for (system, table, origin) in cases {
            let files = EBrailleFixtures.files(body: try EBrailleFixtures.body(translatedWith: "en-ueb-g2.ctb", for: self), systems: [system])
            let reading = try EBrailleReader.read(at: EBrailleFixtures.folder(files, for: self))
            XCTAssertEqual(try reading.tableChoice(settingTable: "en-ueb-g1.ctb"), .init(table: table, origin: origin), system)
        }
        // The same book in uncontracted braille is guessed to be uncontracted,
        // and the table it chose reads it.
        let plain = EBrailleFixtures.files(body: try EBrailleFixtures.body(translatedWith: "en-ueb-g1.ctb", for: self), systems: ["UEB"])
        let source = try EBrailleFixtures.folder(plain, for: self)
        let reading = try EBrailleReader.read(at: source)
        XCTAssertEqual(try reading.tableChoice(settingTable: "en-ueb-g2.ctb"), .init(table: "en-ueb-g1.ctb", origin: .guessed))
        let markdown = try EBrailleReader.markdown(of: reading.structure, table: "en-ueb-g1.ctb", workingBeside: source)
        XCTAssertTrue(markdown.contains("Orsolya counted the barrels twice"), markdown)
    }

    /// A book whose code TextMouth has no table for is refused naming it as
    /// the braille code it is written in, and a table that is not offered is
    /// refused by name too.
    func testACodeWithNoTableIsRefused() throws {
        var files = EBrailleFixtures.files(body: "<p>\(c("A"))</p>", systems: ["Klingon grade2"])
        files["package.opf"] = EBrailleFixtures.packageDocument(systems: ["Klingon grade2"])
        let source = try EBrailleFixtures.folder(files, for: self)
        let reading = try EBrailleReader.read(at: source)
        XCTAssertThrowsError(try reading.tableChoice(settingTable: "en-ueb-g2.ctb")) { error in
            XCTAssertEqual(error as? EBrailleRefusal, .unknownBrailleCode("Klingon grade2"))
            XCTAssertEqual(
                error.localizedDescription,
                "This eBraille book is written in the braille code “Klingon grade2”, which TextMouth has no table for."
            )
        }
        XCTAssertThrowsError(try EBrailleReader.markdown(of: source, table: "no-such-table.ctb")) { error in
            XCTAssertEqual(error as? BrailleTranslator.Failure, .unknownTable("no-such-table.ctb"))
        }
    }
}
