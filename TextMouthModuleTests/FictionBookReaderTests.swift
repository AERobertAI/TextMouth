import XCTest
@testable import TextMouthBase
@testable import TextMouthParsers

/// FictionBook (`.fb2`, FMT26) as TextMouth's own reader reads it: what the
/// book says of itself, its chapters and headings, how each part of its text
/// reads, the encodings, and what is refused. How one is imported is
/// `FictionBookImportTests`'.
final class FictionBookReaderTests: XCTestCase {

    // MARK: - Helpers

    /// A FictionBook that holds `parts` after a description of `titleInfo`.
    private func fictionBook(
        titleInfo: String = "<book-title>Ropes</book-title>", _ parts: String...,
        declaration: String = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
    ) -> String {
        """
        \(declaration)
        <FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink">
        <description><title-info>\(titleInfo)</title-info></description>
        \(parts.joined(separator: "\n"))
        </FictionBook>
        """
    }

    /// A section titled `title`, when it has one, that holds `content`.
    private func section(_ title: String? = nil, _ content: String) -> String {
        "<section>\(title.map { "<title><p>\($0)</p></title>" } ?? "")\(content)</section>"
    }

    /// A file named `name` that holds `data`, in a folder of its own.
    private func file(_ data: Data, named name: String = "Ropes.fb2") throws -> URL {
        let url = try makeSandboxDirectory("FictionBook").appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// The book the reader makes of `text`.
    private func read(_ text: String) throws -> MOBIParser.PreparedBook {
        try FictionBookParser.prepareBook(url: file(Data(text.utf8)))
    }

    /// The titles of the chapters of `book`.
    private func titles(of book: MOBIParser.PreparedBook) -> [String] { book.chapters.map(\.chapter.title) }

    /// The lines of each chapter of `book` that hold words, as they are read.
    private func lines(of book: MOBIParser.PreparedBook) -> [[String]] {
        book.chapters.map { prepared in
            prepared.chapter.text.components(separatedBy: .newlines).filter { !$0.allSatisfy(\.isWhitespace) }
        }
    }

    /// The headings of each chapter of `book`, each after its level: "2: Low Water".
    private func headings(of book: MOBIParser.PreparedBook) -> [[String]] {
        book.chapters.map { $0.chapter.headings.map { "\($0.level): \($0.text)" } }
    }

    /// The lines of the one chapter a section that holds `content` makes.
    private func readingOf(_ content: String) throws -> [String] {
        try XCTUnwrap(lines(of: read(fictionBook("<body>\(section(nil, content))</body>"))).first)
    }

    /// Asserts that the reader refuses `data` as damaged, for a reason that
    /// holds `reason`, in seconds, whatever the data claims.
    private func assertDamaged(
        _ data: Data, _ label: String, reason: String = "", file path: StaticString = #filePath, line: UInt = #line
    ) throws {
        let url = try file(data)
        // On another thread, so that a read that hangs fails the test.
        let outcome = finishing(within: TestMachine.allowed(5), label, file: path, line: line) { try FictionBookParser.prepareBook(url: url) }
        guard case .failure(FictionBookError.damaged(let given))? = outcome else {
            return XCTFail("\(label) gave \(String(describing: outcome))", file: path, line: line)
        }
        XCTAssertTrue(reason.isEmpty || given.contains(reason), "\(label): \(given)", file: path, line: line)
    }

    // MARK: - What the Book Says of Itself

    /// The names are the book's own: not the original's of a translation,
    /// nor those of whoever made the file or printed the edition.
    func testTheDescriptionNamesTheBook() throws {
        let url = try copyOfFormatSample("fb2/tariff-office.fb2")
        let metadata = try FictionBookParser.readMetadata(url: url)
        XCTAssertEqual(metadata.title, "The Tariff Office")
        XCTAssertEqual(metadata.author, "Odile P. Banerjee, Quayside")
        XCTAssertEqual(metadata.language, "en")
        XCTAssertEqual(metadata.publisher, "Pierhead Press")
        XCTAssertEqual(metadata.publicationDate, "2026")
        XCTAssertEqual(metadata.isbn, "978-0-00-000000-2")
        XCTAssertEqual(metadata.identifier, "textmouth-sample-tariff")
        var details = NamedDetails(
            series: "Harbour Tales", number: "2", authors: ["Odile P. Banerjee", "Quayside"]
        )
        details.translators = ["Bram Oyelaran"]
        details.subjects = ["prose_contemporary"]
        details.bookDescription = "Two clerks and a crate that nobody will sign for."
        XCTAssertEqual(metadata.details, details)

        let book = try FictionBookParser.prepareBook(url: url)
        XCTAssertEqual(book.title, metadata.title)
        XCTAssertEqual(book.author, metadata.author)
        XCTAssertEqual(book.language, "en")
        let direct = try FictionBookParser.parse(url: url)
        XCTAssertEqual(direct.title, metadata.title)
        XCTAssertEqual(direct.author, metadata.author)
        XCTAssertEqual(direct.chapters.map(\.text), book.chapters.map(\.chapter.text))
    }

    /// Inline emphasis must not cut off the start of a paragraph. A
    /// translator can have a nickname containing a comma, just as an author can.
    func testAnnotationAndTranslatorsSurviveASequenceAfterThem() throws {
        let text = fictionBook(titleInfo: """
            <book-title>Ropes</book-title>
            <genre>history</genre><genre>history</genre><keywords>ropes, knots</keywords>
            <annotation><p>Eight <emphasis>knots</emphasis> &amp; a splice.</p>
            <p><![CDATA[How to make them.]]></p></annotation>
            <translator><nickname>Leclerc, F.</nickname></translator>
            <translator><first-name>R.</first-name><last-name>Das</last-name></translator>
            <sequence name="Aboard" number="2"/>
            """, "<body/>")
        let metadata = try FictionBookParser.readMetadata(url: file(Data(text.utf8)))
        XCTAssertEqual(metadata.details.translators, ["Leclerc, F.", "R. Das"])
        XCTAssertEqual(metadata.details.subjects, ["history", "ropes, knots"])
        XCTAssertEqual(metadata.details.bookDescription, "Eight knots & a splice.\n\nHow to make them.")
        XCTAssertEqual(metadata.details.series, "Aboard")
        XCTAssertEqual(metadata.details.seriesNumber, "2")
        XCTAssertTrue(metadata.author.isEmpty)
    }

    /// A book that names nothing is listed by its file's name, and one whose
    /// author's names are blank by the nickname, or as unknown.
    func testMissingNamesFallBack() throws {
        let body = "<body>\(section(nil, "<p>Words</p>"))</body>"
        let unnamed = try read(fictionBook(titleInfo: "<author><first-name> </first-name><last-name/></author><book-title/>", body))
        let repeated = "<author><nickname>Koh, Lin</nickname></author>"
        let single = try read(fictionBook(titleInfo: repeated + repeated, body))
        XCTAssertEqual(single.author, "Koh, Lin")
        XCTAssertEqual(unnamed.title, "Ropes")
        XCTAssertEqual(unnamed.author, AuthorPlaceholder.unknownAuthor)
        let nicknamed = try read(fictionBook(
            titleInfo: "<author><first-name/><last-name/><nickname>Splice</nickname></author>", body))
        XCTAssertEqual(nicknamed.author, "Splice")
    }

    /// The names are read without the text, so damage in the text does not
    /// lose them; the text itself is then refused.
    func testTheNamesAreReadWithoutTheText() throws {
        let cut = try file(Data(fictionBook("<body>").replacingOccurrences(of: "</FictionBook>", with: "").utf8))
        XCTAssertEqual(try FictionBookParser.readMetadata(url: cut).title, "Ropes")
        XCTAssertThrowsError(try FictionBookParser.prepareBook(url: cut))
    }

    /// The library lists the first series that has a name, with the book's
    /// number in it (FR110), and not one inside it. The text names none: a
    /// listener would hear words that aren't the book's.
    func testTheFirstNamedSeriesIsListedAndNotRead() throws {
        let series = "<sequence number=\"1\"/><sequence name=\"Deck\" number=\"3\"><sequence name=\"Night Watch\"/></sequence>"
        let text = fictionBook(
            titleInfo: "<book-title>Ropes</book-title>\(series)",
            "<body><title><p>Ropes</p></title><epigraph><p>Haul.</p></epigraph>\(section("Low Water", "<p>One</p>"))</body>")
        XCTAssertEqual(lines(of: try read(text)), [["Ropes", "Haul."], ["Low Water", "One"]])
        XCTAssertEqual(try FictionBookParser.readMetadata(url: file(Data(text.utf8))).details, NamedDetails(series: "Deck", number: "3"))
    }

    // MARK: - Chapters and Headings

    /// The whole of the sample, as it is read: parts are chapters, the
    /// chapters in them headings, and every kind of block has its words.
    func testTheSampleReadsInItsChapters() throws {
        let book = try FictionBookParser.prepareBook(url: copyOfFormatSample("fb2/tariff-office.fb2"))
        XCTAssertEqual(headings(of: book), [
            ["1: Odile P. Banerjee. The Tariff Office"],
            ["1: Part One. Inward", "2: 1", "2: 2. Who Signs?", "3: The rates"],
            ["1: Part Two. Outward", "2: 3", "3: The Clerk's Round"],
            ["1: Notes", "2: The office staff"],
        ])
        XCTAssertEqual(lines(of: book), [
            ["Odile P. Banerjee. The Tariff Office", "A crane over the quay",
             "Weigh it twice, charge it once.", "Dockside saying"],
            ["Part One. Inward", "1",
             "The crate came in on the Marigold with no papers. Pilar read the stencil aloud: DO NOT WEIGH.",
             "Goods without papers are weighed, whatever they say.", "Rule 9", "* * *",
             "Rule 9 is on the office's page, and on the wall (see the rates).",
             "2. Who Signs?", "Nobody signed, so Pilar drew up the table.", "The rates",
             "Goods By weight By crate", "Rope 4 11", "Lamp oil, sealed 9", "The scales, empty", "The scales on Monday",
             "Half of the lamp oil was H2O."],
            ["Part Two. Outward", "3", "The Clerk's Round", "To be sung while stamping.",
             "Stamp it once for the rope,", "stamp it twice for the oil,", "and once more for the crate", "that nobody will open.",
             "Pilar, of the day shift", "1 March", "The crate went out on the evening boat, still unweighed."],
            ["Notes", "The Marigold never had any.", "Signing was the night shift's work.", "The office staff", "Two clerks, one stamp."],
        ])
        XCTAssertEqual(titles(of: book), ["Odile P. Banerjee. The Tariff Office", "Part One. Inward", "Part Two. Outward", "Notes"])
    }

    /// A heading's level is how many titled sections it lies in: a section
    /// without a title lowers nothing, and none is below the sixth level.
    func testNestedSectionsGiveTheHeadingLevels() throws {
        let deep = (1...8).reversed().reduce("<p>Deep</p>") { section("Level \($1)", $0) }
        let book = try read(fictionBook(
            "<body><title><p>Ropes</p></title>",
            section(nil, section("Wrapped", section(nil, section("Below", "<p>Words</p>")))),
            deep, "</body>"))
        XCTAssertEqual(headings(of: book), [
            ["1: Ropes"], ["1: Wrapped", "2: Below"],
            ["1: Level 1", "2: Level 2", "3: Level 3", "4: Level 4", "5: Level 5", "6: Level 6", "6: Level 7", "6: Level 8"],
        ])
    }

    /// A section without a title reads on in the chapter before it.
    func testAnUntitledSectionContinuesTheChapter() throws {
        let book = try read(fictionBook(
            "<body>", section(nil, "<p>Before</p>"), section("Low Water", "<p>One</p>"), section(nil, "<p>Two</p>"),
            section("High Water", "<title><p> </p></title><p>Three</p>"), section(nil, "<title><empty-line/></title><p>Four</p>"), "</body>"))
        XCTAssertEqual(lines(of: book), [["Before"], ["Low Water", "One", "Two"], ["High Water", "Three", "Four"]])
        XCTAssertEqual(titles(of: book), ["Ropes", "Low Water", "High Water"])
    }

    /// A book none of whose sections has a title has a chapter for each, so
    /// it can still be moved through; a book of one section is one chapter.
    func testABookWithoutTitlesHasAChapterForEachSection() throws {
        let start = "<body><epigraph><p>Haul.</p></epigraph>"
        let one = try read(fictionBook(start, section(nil, "<p>One</p>"), "</body>"))
        XCTAssertEqual(lines(of: one), [["Haul.", "One"]])
        XCTAssertEqual(titles(of: one), ["Ropes"])
        let three = try read(fictionBook(
            start, section(nil, "<p>One</p>"), section(nil, "<p>Two</p>"), section(nil, " "), section(nil, "<p>Three</p>"), "</body>"))
        XCTAssertEqual(lines(of: three), [["Haul.", "One"], ["Two"], ["Three"]])
        XCTAssertEqual(titles(of: three), ["Ropes", "Chapter 2", "Chapter 3"])
    }

    /// The lines of a title are one heading, with a full stop only where a
    /// line ends without punctuation, and its styles and notes left out.
    func testTheLinesOfATitleAreOneHeading() throws {
        let title = "<title><p>Chapter <strong>1</strong></p><empty-line/><p>Who Goes?<a l:href=\"#n\" type=\"note\">[3]</a></p><p>Pilar</p></title>"
        let book = try read(fictionBook("<body><section>\(title)<p>Words</p></section></body>"))
        XCTAssertEqual(headings(of: book), [["1: Chapter 1. Who Goes? Pilar"]])
    }

    /// Line breaks inside a single XML paragraph are layout. A real
    /// paragraph break and a space in running text still separate words.
    func testSourceBreaksInsideAHeadingAndAParagraph() throws {
        let part = section("出\n発", "<p>停\n  车<emphasis>场</emphasis>。</p><p>旅 行</p>")
        let book = try read(fictionBook("<body>", part, "</body>"))
        XCTAssertEqual(titles(of: book), ["出発"])
        XCTAssertEqual(lines(of: book), [["出発", "停车场。", "旅 行"]])
    }

    // MARK: - Notes

    /// A note's mark is read neither in the text nor before the note, and
    /// words that a link holds are always read.
    func testNoteMarksAreNotRead() throws {
        for (linked, reading) in [
            ("rope<a l:href=\"#n\" type=\"note\">[1]</a>.", "rope."),
            ("rope<a l:href=\"#n\" type=\"note\"><sup>12</sup></a>.", "rope."),
            ("rope<a l:href=\"#n\" type=\"note\">*</a>.", "rope."),
            ("rope<a l:href=\"#n\" type=\"note\">a</a>.", "rope."),
            ("rope<a l:href=\"#n\" type=\"note\">[see note 2]</a>.", "rope."),
            ("rope<a l:href=\"#n\">{2}</a>.", "rope."),
            ("the <a l:href=\"#n\" type=\"note\">bowline</a>.", "the bowline."),
            ("the winter of <a l:href=\"#n\" type=\"note\">1812</a>.", "the winter of 1812."),
            ("page <a l:href=\"#p12\">12</a>.", "page 12."),
            ("rope <a l:href=\"https://example.com/\">[a list]</a>.", "rope [a list]."),
        ] {
            XCTAssertEqual(try readingOf("<p>\(linked)</p>"), [reading], linked)
        }
    }

    /// The notes are the last chapter, under the title of their body, or
    /// listed by the name the file gives the body, which is not read.
    func testNotesAreTheLastChapter() throws {
        let text = "<body>\(section("Low Water", "<p>One</p>"))</body>"
        let notes = section("1", "<p>First note</p>") + section("[2]", "<p>Second note</p>") + section("On knots", "<p>Third</p>")
        let titled = try read(fictionBook(text, "<body name=\"notes\"><title><p>Notes</p></title>\(notes)</body>"))
        XCTAssertEqual(lines(of: titled), [["Low Water", "One"], ["Notes", "First note", "Second note", "On knots", "Third"]])
        XCTAssertEqual(headings(of: titled).last, ["1: Notes", "2: On knots"])
        let untitled = try read(fictionBook(text, "<body name=\"notes\">\(notes)</body>"))
        XCTAssertEqual(lines(of: untitled), [["Low Water", "One"], ["First note", "Second note", "On knots", "Third"]])
        XCTAssertEqual(titles(of: untitled), ["Low Water", "notes"])
        XCTAssertEqual(headings(of: untitled).last, ["1: notes", "2: On knots"])
    }

    /// A later body that is more of the book has chapters of its own, and its
    /// titles do not join the untitled sections of the first into one.
    func testALaterBodyWithoutANameHasChapters() throws {
        let later = "<body>\(section("Three", "<p>Third</p>"))</body>"
        let titled = try read(fictionBook("<body>\(section("One", "<p>First</p>"))</body>", later))
        XCTAssertEqual(titles(of: titled), ["One", "Three"])
        let untitled = try read(fictionBook("<body>\(section(nil, "<p>First</p>"))\(section(nil, "<p>Second</p>"))</body>", later))
        XCTAssertEqual(lines(of: untitled), [["First"], ["Second"], ["Three", "Third"]])
    }

    // MARK: - Blocks and Words

    /// No words run together and none are lost where a file breaks the
    /// schema: text outside a paragraph, blocks in a cell, a block inside a
    /// style or a link, an element the format does not have.
    func testNoWordIsLostOrRunTogether() throws {
        XCTAssertEqual(try readingOf("Loose<p>One</p>words<p>Two</p>"), ["Loose", "One", "words", "Two"])
        XCTAssertEqual(try readingOf("<emphasis>Leaning<p>One</p><p>Two</p>over</emphasis>"), ["Leaning", "One", "Two", "over"])
        XCTAssertEqual(try readingOf("<a l:href=\"#n\">Linked<p>One</p>over</a>"), ["Linked", "One", "over"])
        XCTAssertEqual(try readingOf("<p>One</p><sidebar>Aside<note>Two</note></sidebar>"), ["One", "Aside", "Two"])
        XCTAssertEqual(try readingOf("<table><tr><td><p>Two</p><p>lines</p></td><td>Next</td></tr></table>"), ["Two lines Next"])
        XCTAssertEqual(try readingOf("<poem><v>A verse</v><stanza><title><p>I</p></title><v>Another</v></stanza></poem>"),
                       ["A verse", "I", "Another"])
        XCTAssertEqual(try readingOf("<p>Bits &amp; <![CDATA[<b>obs]]></p>"), ["Bits & <b>obs"])
        // A body has one title in a sound file.
        let titles = ["Ropes", "A Tale", "In Three Parts"].map { "<title><p>\($0)</p></title>" }
        let titled = try read(fictionBook("<body>\(titles[0])\(titles[1])<cite>\(titles[2])</cite>\(section("One", "<p>Words</p>"))</body>"))
        XCTAssertEqual(lines(of: titled), [["Ropes", "A Tale", "In Three Parts"], ["One", "Words"]])
    }

    /// A soft hyphen, which would hide its word from a search, is left out,
    /// and a hard space is a space: in the text, the names, and a picture's
    /// description.
    func testSoftHyphensAndHardSpacesAreRead() throws {
        let text = "<p>The of\u{AD}fice\u{A0}— shut&#173;ters and all</p><image l:href=\"#a.png\" alt=\"A\u{A0}cra\u{AD}ne\"/>"
        let book = try read(fictionBook(
            titleInfo: "<book-title>Ta\u{AD}riff\u{A0}Office</book-title>", "<body>\(section("Low\u{A0}Wa\u{AD}ter", text))</body>"))
        XCTAssertEqual(book.title, "Tariff Office")
        XCTAssertEqual(lines(of: book), [["Low Water", "The office — shutters and all", "A crane"]])
    }

    /// Emphasis, quotations, verses, links, and tables are kept as such in
    /// the text the library stores.
    func testTheStoredTextKeepsItsShape() throws {
        let book = try read(fictionBook("<body>", section("Low Water", """
            <epigraph><p>Mind the tide</p></epigraph>
            <p>A <strong>taut</strong> <emphasis>rope</emphasis></p><cite><p>Haul away</p></cite>
            <poem><stanza><v>One</v><v>Two</v></stanza></poem><p>See <a l:href="https://example.com/a?b=1&amp;c=2">this</a></p>
            """), "</body>"))
        let markdown = try XCTUnwrap(book.chapters.first).markdown
        for piece in [
            "# Low Water", "> Mind the tide", "**taut** *rope*", "> Haul away", "One  \nTwo", "[this](<https://example.com/a?b=1&c=2>)",
        ] {
            XCTAssertTrue(markdown.contains(piece), "no “\(piece)” in \(markdown)")
        }
    }

    /// A picture is read as its description, or as its title when it has
    /// none; one with neither keeps its place in the text, where the note that
    /// it has none is written (FR62), unless its description is empty, which
    /// calls it decoration.
    func testAPictureIsItsDescription() throws {
        XCTAssertEqual(try readingOf("<image l:href=\"#a.png\" alt=\"A crane\"/><image l:href=\"#b.png\" title=\"The quay\"/>"),
                       ["A crane", "The quay"])
        XCTAssertEqual(try readingOf("<image l:href=\"#a.png\" alt=\"A crane\" title=\"Plate 1\"/>"), ["A crane", "Plate 1"])
        XCTAssertEqual(try readingOf("<p>Pull the <image l:href=\"#a.png\" alt=\"left\"/> rope</p>"), ["Pull the left rope"])
        let silent = try read(fictionBook("<body>", section("Low Water", "<image l:href=\"#a.png\"/><p>Words</p>"), "</body>"))
        XCTAssertEqual(lines(of: silent), [["Low Water", "Words"]])
        let markdown = try XCTUnwrap(silent.chapters.first).markdown
        XCTAssertTrue(markdown.contains("![](<#a.png>)"), markdown)
        let decorated = try read(fictionBook("<body>", section("Low Water", "<image l:href=\"#a.png\" alt=\"\"/><p>Words</p>"), "</body>"))
        let pictures = PictureMarkdown.images(in: try XCTUnwrap(decorated.chapters.first).markdown)
        XCTAssertEqual(pictures.map(\.isDecoration), [true])
    }

    // MARK: - Encodings

    /// The file is read in the encoding its first line names, or that its
    /// byte-order mark shows.
    func testTheDeclaredEncodingIsRead() throws {
        let sample = try FictionBookParser.prepareBook(url: copyOfFormatSample("fb2/harbour-windows-1251.fb2"))
        XCTAssertEqual(sample.title, "Записки о порте")
        XCTAssertEqual(sample.author, "А. Примеров")
        XCTAssertEqual(sample.language, "ru")
        XCTAssertEqual(titles(of: sample).suffix(3), ["Паром", "Послесловие", "notes"])

        let words = "Канат — «ёлка»"
        let body = "<body>\(section("Паром", "<p>\(words)</p>"))</body>"
        func text(_ encoding: String) -> String {
            fictionBook(body, declaration: "<?xml version=\"1.0\" encoding=\"\(encoding)\"?>")
        }
        for (label, name, encoding) in [
            ("windows-1251", "windows-1251", String.Encoding.windowsCP1251), ("in capitals", "WINDOWS-1251", .windowsCP1251),
            ("UTF-16, little-endian", "UTF-16", .utf16LittleEndian), ("UTF-16, big-endian", "UTF-16", .utf16BigEndian),
        ] {
            var data = try XCTUnwrap(text(name).data(using: encoding), label)
            if encoding == .utf16LittleEndian { data = Data([0xFF, 0xFE]) + data }
            if encoding == .utf16BigEndian { data = Data([0xFE, 0xFF]) + data }
            XCTAssertEqual(lines(of: try FictionBookParser.prepareBook(url: file(data))), [["Паром", words]], label)
        }
        // KOI8-R has no guillemets or dash.
        let koi = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.KOI8_R.rawValue)))
        let plain = text("koi8-r").replacingOccurrences(of: words, with: "Канат")
        XCTAssertEqual(
            lines(of: try FictionBookParser.prepareBook(url: file(try XCTUnwrap(plain.data(using: koi))))), [["Паром", "Канат"]])
        let marked = Data([0xEF, 0xBB, 0xBF]) + Data(text("UTF-8").utf8)
        XCTAssertEqual(lines(of: try FictionBookParser.prepareBook(url: file(marked))), [["Паром", words]])
    }

    /// A book converted to UTF-8 is read as UTF-8, its names too, though its
    /// first line still names another encoding, as a text file is.
    func testUTF8IsReadWhateverTheDeclarationSays() throws {
        let words = "Канат — «ёлка»"
        for encoding in ["windows-1251", "utf-16"] {
            let text = fictionBook(
                titleInfo: "<book-title>\(words)</book-title>", "<body>\(section("Паром", "<p>\(words)</p>"))</body>",
                declaration: "<?xml version=\"1.0\" encoding=\"\(encoding)\"?>")
            for mark in [Data(), Data([0xEF, 0xBB, 0xBF])] {
                let url = try file(mark + Data(text.utf8))
                let label = "\(encoding), \(mark.count) bytes of a mark"
                XCTAssertEqual(lines(of: try FictionBookParser.prepareBook(url: url)), [["Паром", words]], label)
                XCTAssertEqual(try FictionBookParser.readMetadata(url: url).title, words, label)
            }
        }
    }

    // MARK: - What Is Refused

    /// Another kind of file under the name is refused as damaged, saying what
    /// it begins with, and a book without words as having no text.
    func testAnotherKindOfFileIsRefused() throws {
        try assertDamaged(
            Data("<?xml version=\"1.0\"?><rss><channel/></rss>".utf8), "a feed", reason: "its first element is “rss”, not “FictionBook”")
        try assertDamaged(Data("Just some words, no markup.".utf8), "plain text")
        try assertDamaged(Data(contentsOf: formatSampleURL("fb2/harbour-utf8.fb2.zip")), "a ZIP archive")
        try assertDamaged(Data(" \n ".utf8), "white space", reason: "the file is empty")
        let pictures = "<body><section><image l:href=\"#a.png\"/></section></body>"
        for text in ["", fictionBook(), fictionBook(pictures), fictionBook(titleInfo: "<sequence name=\"Deck\" number=\"3\"/>", pictures)] {
            XCTAssertThrowsError(try read(text)) { error in
                guard case .noTextToRead? = error as? FileImportError else { return XCTFail("\(error)") }
            }
        }
    }

    /// A file cut off anywhere, or with something after its end, is refused:
    /// half a book is never read as if it were whole, even when only a
    /// picture's data is missing.
    func testAFileCutOffAnywhereIsRefused() throws {
        let whole = try Data(contentsOf: formatSampleURL("fb2/tariff-office.fb2"))
        let end = try XCTUnwrap(whole.range(of: Data("</FictionBook>".utf8), options: .backwards)).upperBound
        for length in stride(from: 1, to: end, by: 97) {
            try assertDamaged(whole.prefix(length), "cut at \(length)")
        }
        try assertDamaged(whole + Data("<more/>".utf8), "markup after the end")
    }

    /// The limits of a book's XML hold: entities of the file's own are
    /// refused as unsafe, as is an encoding TextMouth cannot check, and an
    /// undeclared entity, nesting past the cap, and a tag with too many
    /// attributes as damage. A reference to an outside definition is not
    /// followed.
    func testEntitiesAndDeepNestingAreRefused() throws {
        let body = "<body>\(section("Low Water", "<p>Words</p>"))</body>"
        let laughs = "<?xml version=\"1.0\"?><!DOCTYPE FictionBook [<!ENTITY a \"ha\"><!ENTITY b \"&a;&a;&a;&a;\">]>"
        for (text, problem) in [
            (fictionBook(body, declaration: laughs), XMLInputGuard.Problem.ownDefinitions),
            (fictionBook(body, declaration: "<?xml version=\"1.0\" encoding=\"UTF-7\"?>"), .encoding("UTF-7")),
        ] {
            XCTAssertThrowsError(try read(text)) { error in
                guard case .unsafeFile(let name, let given)? = error as? EPUBParserError else { return XCTFail("\(error)") }
                XCTAssertEqual(name, "Ropes.fb2")
                XCTAssertEqual(given, problem)
            }
        }
        try assertDamaged(Data(fictionBook("<body><section><p>&laugh;</p></section></body>").utf8), "an undeclared entity", reason: "named character entity")
        for name in ["section", "emphasis", "cite", "stanza"] {
            let deep = String(repeating: "<\(name)>", count: 50_000) + "words" + String(repeating: "</\(name)>", count: 50_000)
            try assertDamaged(Data(fictionBook("<body>\(deep)</body>").utf8), "nested \(name)", reason: "nested too deeply")
        }
        let attributes = (0..<5_000).map { "a\($0)=\"\"" }.joined(separator: " ")
        try assertDamaged(Data(fictionBook("<body><section \(attributes)/></body>").utf8), "attributes", reason: "too many attributes")

        let outside = "<?xml version=\"1.0\"?><!DOCTYPE FictionBook SYSTEM \"https://example.com/fb2.dtd\">"
        XCTAssertEqual(lines(of: try read(fictionBook(body, declaration: outside))), [["Low Water", "Words"]])
    }

    /// A file past the byte limit is refused by its size, before it is
    /// parsed.
    func testAFilePastTheLimitIsRefused() throws {
        let url = try file(Data(fictionBook("<body>", section(nil, "<p>Words</p>"), "</body>").utf8))
        try DocumentByteLimit.$current.withValue(100) {
            XCTAssertThrowsError(try FictionBookParser.prepareBook(url: url)) {
                XCTAssertEqual($0 as? DocumentTooLargeError, DocumentTooLargeError(limit: 100))
            }
        }
    }

    /// Markup made to cost time is read or refused in seconds: one paragraph
    /// of links, of styles, or of note marks, and sections of nothing. Each
    /// takes about two seconds at most on a busy Mac.
    func testHostileMarkupTakesSeconds() throws {
        let count = 20_000
        for (label, unit) in [
            ("links", "<a l:href=\"https://example.com/\">x</a>"), ("marks", "x<a l:href=\"#n\" type=\"note\">[1]</a>"),
            ("styles", "<strong>x</strong>y"), ("authors", ""), ("sections", "</p></section><section><p>"),
        ] {
            let info = label == "authors" ? String(repeating: "<author><nickname>x</nickname></author>", count: count) : ""
            let body = "<body><section><p>\(String(repeating: unit, count: count))end</p></section></body>"
            let url = try file(Data(fictionBook(titleInfo: info, body).utf8))
            _ = finishing(within: TestMachine.allowed(20), label) { try FictionBookParser.prepareBook(url: url) }
        }
    }

    /// Cancel stops the read inside one long paragraph: its entities reach
    /// the reader one by one, and each is a step it asks at.
    func testCancelStopsTheRead() throws {
        let text = fictionBook("<body>\(section(nil, "<p>\(String(repeating: "&amp;", count: 5_000))</p>"))</body>")
        let reader = FictionBookContentReader(data: Data(text.utf8), file: "Ropes.fb2", stopsAtText: false)
        let cancellation = ImportCancellation()
        cancellation.cancel()
        XCTAssertThrowsError(try ImportCancellation.$current.withValue(cancellation) { try reader.read() }) {
            XCTAssertTrue($0 is ImportCancelled, "\($0)")
        }
    }

    /// Bytes flipped in the sample give a book or a refusal the reader names,
    /// every time, with a fixed seed.
    func testFlippedBytesNeverTrap() throws {
        let whole = try Data(contentsOf: formatSampleURL("fb2/tariff-office.fb2"))
        var generator = SeededGenerator(state: 20_261_221)
        for round in 0..<120 {
            var damaged = whole
            for _ in 0..<(1 + round % 8) {
                damaged[Int.random(in: 0..<damaged.count, using: &generator)] = UInt8.random(in: 0...255, using: &generator)
            }
            let url = try file(damaged)
            guard case .failure(let error)? = finishing(within: 5, "round \(round)", { try FictionBookParser.prepareBook(url: url) })
            else { continue }
            XCTAssertTrue(
                error is FictionBookError || error is EPUBParserError || error is FileImportError || error is MarkupRefusal,
                "round \(round): \(error)")
        }
    }

    // MARK: - Wrong Closing Tags (FU84)

    /// One wrong closing tag no longer costs the listener the book. Each of
    /// these reads as the same book with the right tags does.
    func testWrongClosingTagsAreReadPast() throws {
        let one = "<title><p>Low Water</p></title><p>The <emphasis>slow <strong>ferry</strong></emphasis> waits.</p><p>A bell rings.</p>"
        let right = "<body><section>\(one)</section><section><title><p>High Water</p></title><p>Gulls.</p></section></body>"
        let expected = [["Low Water", "The slow ferry waits.", "A bell rings."], ["High Water", "Gulls."]]
        XCTAssertEqual(lines(of: try read(fictionBook(right))), expected)
        for (tags, wrong) in [
            ("</strong></emphasis>", "</emphasis></strong>"), ("</strong></emphasis>", "</strong></emphasys>"),
            ("</strong></emphasis>", "</strong>"), ("</strong></emphasis> waits.", "</strong></emphasis></emphasis> waits."),
            ("waits.</p>", "waits."), ("waits.</p>", "waits.</P>"), ("waits.</p>", "waits.</v>"), ("waits.</p>", "waits.</p></p>"),
            ("Water</p></title><p>The", "Water</title></p><p>The"), ("Water</p></title><p>The", "Water</title><p>The"),
            ("Water</p></title><p>The", "Water</p></titel><p>The"), ("rings.</p></section>", "rings.</p></Section>"),
            ("rings.</p></section>", "rings.</section>"), ("rings.</p></section>", "rings.</p></section></section>"),
            ("rings.</p></section>", "rings.</p>"), ("rings.</p></section>", "rings."),
            ("Gulls.</p></section></body>", "Gulls.</p></body>"), ("Gulls.</p></section></body>", "Gulls.</p>"),
            ("</section></body>", "</section></body></body>"), ("waits.</p>", "waits.</b></i></p>"),
        ] {
            let text = right.replacingOccurrences(of: tags, with: wrong)
            XCTAssertNotEqual(text, right, wrong)
            XCTAssertEqual(lines(of: try read(fictionBook(text))), expected, wrong)
        }
    }

    /// A chapter or a note whose end is missing ends where the next begins,
    /// rather than take every later one into itself. Where chapters of the
    /// file do hold text and chapters both, they stay as they are.
    func testAChapterWithoutItsEndTakesInNoOther() throws {
        let first = section("One", "<p>a</p>"), second = section("Two", "<p>b</p>"), third = section("Three", "<p>c</p>")
        let parts = "<body><section><title><p>Part</p></title>\(first)\(second)</section>\(third)</body>"
        let expected = headings(of: try read(fictionBook(parts)))
        for wrong in ["", "</secton>", "</p>"] {
            let damaged = parts.replacingOccurrences(of: first, with: first.dropLast("</section>".count) + wrong)
            XCTAssertEqual(headings(of: try read(fictionBook(damaged))), expected, wrong)
        }

        let text = "<body>\(section(nil, "<p>Wait<a l:href=\"#n1\" type=\"note\">[1]</a>.</p>"))</body>"
        let notes = "<body name=\"notes\"><section id=\"n1\"><p>First</p></section><section id=\"n2\"><p>Second</p></section></body>"
        XCTAssertEqual(
            lines(of: try read(fictionBook(text, notes.replacingOccurrences(of: "First</p></section>", with: "First</p>")))),
            lines(of: try read(fictionBook(text, notes))))

        let mixed = "<body><section><title><p>One</p></title><p>a</p>\(second)\(third)</section></body>"
        XCTAssertEqual(
            headings(of: try read(fictionBook(mixed.replacingOccurrences(of: "c</p>", with: "c</b></p>")))),
            headings(of: try read(fictionBook(mixed))))
    }

    /// An unclosed part used to take in all the later parts as extra
    /// chapters. Check the chapter breaks as well as the heading levels.
    func testAnUnclosedPartEndsBeforeTheNextGroupOfChapters() throws {
        let one = section("Inward", section("Permit", "<p>Pay on entry.</p>") + section("Receipt", "<p>Sign twice.</p>"))
        let two = section("Outward", section("Docket", "<p>Keep the slip.</p>"))
        let three = section("Accounts", section("Totals", "<p>Balance each till.</p>"))
        let expected = try read(fictionBook("<body>", one, two, three, "</body>"))
        let missing = String(one.dropLast("</section>".count))
        for next in [two, String(two.dropLast("</section>".count))] {
            let fixed = try read(fictionBook("<body>", missing, next, three, "</body>"))
            XCTAssertEqual(headings(of: fixed), headings(of: expected))
            XCTAssertEqual(lines(of: fixed), lines(of: expected))
        }

        // A whole volume can lack its end, with another level of sections.
        let volume = section("Procedures", one + two)
        let later = section("Records", three)
        let book = try read(fictionBook("<body>", String(volume.dropLast("</section>".count)), later, "</body>"))
        XCTAssertEqual(headings(of: book), headings(of: try read(fictionBook("<body>", volume, later, "</body>"))))

        // When the missing end is inside a volume, the last part can
        // borrow the volume's own closing tag.
        let inside = section("Procedures", one + String(two.dropLast("</section>".count)) + three)
        let nested = try read(fictionBook("<body>", inside, "</body>"))
        let whole = try read(fictionBook("<body>", section("Procedures", one + two + three), "</body>"))
        XCTAssertEqual(headings(of: nested), headings(of: whole))
    }

    /// A later volume can be whole, or have the same missing tag. In
    /// both cases the first volume needs its own closing tag back.
    func testAnUnclosedPartInAnEarlierVolumeLeavesLaterVolumesOutsideIt() throws {
        let one = section("Receipts", section("Cash", "<p>Coins.</p>"))
        let two = section("Claims", section("Post", "<p>By hand.</p>"))
        let both = one + two
        let broken = String(one.dropLast("</section>".count)) + two
        let whole = fictionBook("<body>", section("First", both), section("Second", both), "</body>")
        for later in [both, broken] {
            let book = fictionBook("<body>", section("First", broken), section("Second", later), "</body>")
            let mended = try XCTUnwrap(FictionBookTags.mended(Data(book.utf8)))
            XCTAssertEqual(mended.data, Data(whole.utf8))
        }
    }

    /// Two parts of one volume can lack their ends. The next volume
    /// must stay outside the first even if its own tags are all present.
    func testTwoUnclosedPartsOfOneVolumeKeepTheirOwnChapters() throws {
        let parts = ["Intake", "Accounts", "Claims"].map { section($0, section("Terms", "<p>Due today.</p>")) }
        let later = section("Second", parts.joined())
        // Adjacent volumes make the tag's byte position unambiguous.
        let whole = fictionBook("<body>", section("First", parts.joined()) + later, "</body>")
        for complete in parts.indices {
            let damaged = parts.enumerated().map { number, part in
                number == complete ? part : String(part.dropLast("</section>".count))
            }.joined()
            let book = fictionBook("<body>", section("First", damaged) + later, "</body>")
            let mended = try XCTUnwrap(FictionBookTags.mended(Data(book.utf8)))
            XCTAssertEqual(mended.data, Data(whole.utf8), "Part \(complete) had its end")
            XCTAssertEqual(mended.corrections, 2)
        }
    }

    /// A real subsection after a shorter chapter is allowed. An intact
    /// section retains its end even when a different one needs repair.
    func testARealNestedPartKeepsItsExplicitEnd() throws {
        let mixed = section("Forms", section("First", "<p>Receipt.</p>") + section("More", section("Next", "<p>Claim.</p>")))
        let last = section("Appendix", "<p>Fee.</p>")
        let fixed = try read(fictionBook("<body>", mixed, String(last.dropLast("</section>".count)), "</body>"))
        XCTAssertEqual(headings(of: fixed), [["1: Forms", "2: First", "2: More", "3: Next"], ["1: Appendix"]])
        XCTAssertEqual(lines(of: fixed), lines(of: try read(fictionBook("<body>", mixed, last, "</body>"))))
    }

    /// Move only the inferred end. The prefix, multi-byte words and the
    /// following group's markup must remain byte for byte as written.
    func testTheMissingPartEndUsesItsOriginalNamespace() throws {
        let start = "<body xmlns:f=\"http://www.gribuser.ru/xml/fictionbook/2.0\"><f:section>"
        let left = start + section("左", "<p>出口</p>")
        let right = section("右", section("封筒", "<p>切手</p>")) + "</body>"
        let broken = Data(fictionBook(left + right).utf8)
        let mended = try XCTUnwrap(FictionBookTags.mended(broken))
        XCTAssertEqual(mended.corrections, 1)
        XCTAssertEqual(mended.data, Data(fictionBook(left + "</f:section>" + right).utf8))
    }

    /// A wrong closing tag among what the book says of itself costs neither
    /// its title, nor its author, nor its language, which comes after what it
    /// tells of its story (FU111).
    func testWrongTagsInTheDescriptionKeepItsNamesAndLanguage() throws {
        let info = "<author><first-name>Odile</first-name><last-name>Banerjee</last-name></author><book-title>Ropes</book-title>"
            + "<annotation><p>On knots.</p></annotation><date>1901</date><coverpage><image l:href=\"#c.png\"/></coverpage><lang>en</lang>"
        for (tags, wrong) in [
            ("</first-name>", ""), ("</first-name>", "</firstname>"), ("</last-name>", ""), ("</author>", ""), ("</author>", "</autor>"),
            ("</last-name></author>", ""), ("</book-title>", ""), ("</book-title>", "</title>"), ("</lang>", ""),
            ("</annotation>", ""), ("</p></annotation>", ""), ("</annotation>", "</anotation>"),
            ("</date>", ""), ("</coverpage>", ""),
        ] {
            let damaged = info.replacingOccurrences(of: tags, with: wrong)
            let book = try read(fictionBook(titleInfo: damaged, "<body>\(section("One", "<p>a</p>"))</body>"))
            XCTAssertEqual([book.title, book.author, book.language], ["Ropes", "Odile Banerjee", "en"], "\(tags) as \(wrong)")
        }
    }

    /// What follows an annotation without its end, the cover first of all,
    /// stands beside it again, in the description and in a chapter.
    func testAnAnnotationWithoutItsEndTakesInNothing() throws {
        let cover = "<coverpage><image l:href=\"#c.png\"/></coverpage>", section = "<section><p>a</p></section>"
        for next in ["<keywords>k</keywords>", "<date>1901</date>", cover, "<lang>en</lang>", "<sequence name=\"Tales\"/>", section] {
            let whole = "<FictionBook><description><annotation><p>On knots.</p></annotation>\(next)</description></FictionBook>"
            let damaged = whole.replacingOccurrences(of: "</annotation>", with: "")
            let mended = try XCTUnwrap(FictionBookTags.mended(Data(damaged.utf8)), next)
            XCTAssertEqual(String(decoding: mended.data, as: UTF8.self), whole)
            XCTAssertEqual(mended.corrections, 1)
        }
    }

    /// A "&" and a "<" that the author typed as they are no longer cost the
    /// listener the book: they are read as themselves, in the text, the
    /// title, and an address, beside a wrong tag too (FU111).
    func testSignsThatStandForThemselvesAreRead() throws {
        let words = "Smith & Sons, AT&T: 3 < 5 &amp; <3&hellip;"
        let literal = "<p><![CDATA[a & b < c]]><!-- d & e < f --> and <a l:href=\"https://harbour.example/?a=1&b=2\">tides</a></p>"
        for end in ["</p>", "</v>"] {
            let body = "<body>\(section("Low & High", "<p>\(words)\(end)\(literal)"))</body>"
            let book = try read(fictionBook(titleInfo: "<book-title>Ropes & Knots</book-title>", body))
            XCTAssertEqual(book.title, "Ropes & Knots")
            XCTAssertEqual(lines(of: book), [["Low & High", "Smith & Sons, AT&T: 3 < 5 & <3…", "a & b < c and tides"]], end)
        }
    }

    /// Only a sign that can be nothing else is written anew, and a name that
    /// HTML alone knows, by its characters' numbers. No other reference, known
    /// or not, and no tag, whole or cut off, is touched.
    func testOnlyLoneSignsAreEscaped() {
        for (text, expected) in [
            ("a & b", "a &amp; b"), ("&", "&amp;"), ("&&amp;", "&amp;&amp;"), ("&#; &;", "&amp;#; &amp;;"), ("1 << 2", "1 &lt;&lt; 2"),
            ("<a b=\"c & d < e\">", "<a b=\"c &amp; d &lt; e\">"), ("a <- b <.5", "a &lt;- b &lt;.5"),
            ("a&nbsp;b&nbsp;&mdash;", "a&#160;b&#160;&#8212;"), ("&Eacute;&eacute;&NotEqualTilde;", "&#201;&#233;&#8770;&#824;"),
        ] {
            let escaped = XMLTagScanner.escapingLoneSigns(in: Array(text.utf8))
            XCTAssertEqual(String(decoding: escaped.bytes, as: UTF8.self), expected)
            XCTAssertGreaterThan(escaped.count, 0, text)
        }
        for text in ["&amp;&#233;&#xE9;&laugh;&notit;", "<p>a</p>", "<p", "<", "</", "<б>", "<!-- & < -->", "<![CDATA[& <]]>", "<?a & <?>", "<!A & >", ""] {
            let escaped = XMLTagScanner.escapingLoneSigns(in: Array(text.utf8))
            XCTAssertEqual(String(decoding: escaped.bytes, as: UTF8.self), text)
            XCTAssertEqual(escaped.count, 0, text)
        }
    }

    /// Whatever is done to the closing tags of a file, the words between its
    /// tags stay as they are, each once, whether it reads or is refused.
    func testPuttingTagsRightTouchesNoWord() throws {
        let whole = try String(contentsOf: formatSampleURL("fb2/harbour-utf8.fb2"), encoding: .utf8)
        /// Everything outside the tags of `text`.
        func words(_ text: String) -> String { text.replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression) }
        let closing = try NSRegularExpression(pattern: "</[^>]*>").matches(in: whole, range: NSRange(whole.startIndex..., in: whole))
        var generator = SeededGenerator(state: 20_261_224)
        var read = 0
        for round in 0..<200 {
            var damaged = whole
            // From the last back, so that the places before stay right.
            let chosen = (0..<(1 + round % 3)).compactMap { _ in closing.randomElement(using: &generator)?.range }
            for range in Set(chosen).sorted(by: { $0.location > $1.location }) {
                let place = try XCTUnwrap(Range(range, in: damaged))
                // The last leaves the right tag, after two that end nothing.
                let others = ["", "</p>", "</section>", "</emphasis>", "</nothing>", "</nothing></strong>" + damaged[place]]
                damaged.replaceSubrange(place, with: others.randomElement(using: &generator) ?? "")
            }
            guard let mended = try FictionBookTags.mended(Data(damaged.utf8)) else { continue }
            XCTAssertEqual(words(String(decoding: mended.data, as: UTF8.self)), words(damaged), "round \(round)")
            read += 1
        }
        XCTAssertGreaterThan(read, 100, "most files with a wrong closing tag can be read")
    }

    /// A link whose end is missing keeps its words, which would else pass for
    /// the mark of a note.
    func testALinkWithoutAnEndKeepsItsWords() throws {
        XCTAssertEqual(
            try readingOf("<p>Wait <a l:href=\"#n1\">[1] for the tide (it is late)</p><p>Then row.</p>"),
            ["Wait [1] for the tide (it is late)", "Then row."])
    }

    /// Where the tags don't say what the text is, the book is refused with
    /// what is wrong and the line: a title that never ends, a body that ends
    /// before its sections do, and other damage beside a wrong tag.
    func testAnUnclearFileIsRefusedWithWhatIsWrong() throws {
        let body = "<body><section><title><p>One</p></title><p>Words</p></section></body>"
        for (label, text, reason) in [
            ("a title without an end", body.replacingOccurrences(of: "</title>", with: ""), "a closing tag does not match the element it closes (line 4"),
            ("words after the body", "<body><section><p>One</p></body><section><p>Two</p></section></body>", "a closing tag does not match"),
            ("a wrong tag and an unknown entity", "<body><section><p>One &laugh;</v></section></body>", "named character entity"),
        ] {
            try assertDamaged(Data(fictionBook(text).utf8), label, reason: reason)
        }
    }

    /// A file made of wrong closing tags is read or refused in seconds, also
    /// where each is looked for through a long text without any tag.
    func testManyWrongClosingTagsTakeSeconds() throws {
        let long = "<p>" + String(repeating: "</x>", count: 1_000) + String(repeating: "word ", count: 400_000) + "</p>"
        for (label, unit, count) in [
            ("strays", "</x>", 20_000), ("missing", "<p>x", 20_000), ("crossed", "<strong><emphasis>x</strong></emphasis>", 20_000),
            ("chapters", "<section><p>x</p>", 20_000), ("a long text", long, 1),
        ] {
            let body = "<body><section>\(String(repeating: unit, count: count))<p>end</p></section></body>"
            let url = try file(Data(fictionBook(body).utf8))
            _ = finishing(within: TestMachine.allowed(20), label) { try FictionBookParser.prepareBook(url: url) }
        }
    }
}
