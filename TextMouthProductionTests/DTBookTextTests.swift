import XCTest
@testable import TextMouthParsers

/// How the text of a DAISY 3 book is read (B201): every word as the file has
/// it, whatever it looks like in Markdown and however the file breaks and
/// indents its lines, and none of the marks that stand for its markup.
final class DTBookTextTests: XCTestCase {

    // MARK: - Words

    /// Words that would be marks in Markdown, at the start of a paragraph or
    /// inside it, are read as they are.
    func testWordsThatLookLikeMarkdownAreRead() throws {
        for words in [
            "1. The harbour", "2019. That was the year.", "3) Cast off", "- 40 degrees", "+ 2 knots", "# of copies: 12", "> 5 boats",
            "Write <b> for bold, and a < b.", "Press *9 or 2*3*4, then file_name_here.", "_Kittiwake_ and __Fulmar__", "~~struck~~",
            "`tide` [1] [the map](map.html) ![a](b.png)", "| Boat | Departs |", "\"Ahoy,\" she said -- 'twas late...", "AT&T &copy; &#35;",
            "<!-- page: 4 -->", "http://example.org/a_b_c", "a\\b \\* c", "---", "===", "* * *",
        ] {
            let escaped = words.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")

            XCTAssertEqual(try reading("<p>Ahead</p><p>\(escaped)</p><p>Astern</p>"), "Ahead\n\n\(words)\n\nAstern")
        }
    }

    /// The lines and the indentation of the file are only spaces between
    /// words, in a paragraph and in the containers around it.
    func testTheFilesLinesAndIndentationAreSpaces() throws {
        let body = """

                <level2>
                    <div>
                        <p>
                            The <em>Kittiwake</em>
                            sails at
            \t\t<strong>noon</strong>,
                            tide permitting.
                        </p>
                    </div>
                </level2>

            """

        XCTAssertEqual(try reading(body), "The Kittiwake sails at noon, tide permitting.")
        XCTAssertEqual(try markdown(body), "The *Kittiwake* sails at **noon**\\, tide permitting\\.")
    }

    /// Emphasis is marked only where Markdown reads the marks, so none is
    /// ever read aloud.
    func testEmphasisIsNeverReadWithItsMarks() throws {
        for (line, expected) in [
            ("The <em>Kittiwake </em>sails.", "The Kittiwake sails."),
            ("The<strong> Kittiwake</strong> sails.", "The Kittiwake sails."),
            ("<em>Kitti</em>wake", "Kittiwake"),
            ("<em>Kittiwake</em><em>s</em>", "Kittiwakes"),
            ("<strong>The <em>Kittiwake</em></strong> sails", "The Kittiwake sails"),
            ("She said <em>\"Ahoy!\"</em>loudly", "She said \"Ahoy!\"loudly"),
            ("2<em> * </em>3", "2 * 3"),
            ("<em></em>Nothing <strong> </strong>at all", "Nothing at all"),
        ] {
            XCTAssertEqual(try reading("<p>\(line)</p>"), expected)
        }
    }

    // MARK: - Headings

    /// A heading has its words, and only they are its label, wherever the
    /// file breaks its lines and whatever markup it holds.
    func testAHeadingKeepsItsWordsWhereverItsLinesBreak() throws {
        for (heading, label) in [
            ("<h2>\n      Moorings\n    </h2>", "Moorings"),
            ("<h2>Chapter 1<br/>The <em>Kittiwake </em>sails</h2>", "Chapter 1 The Kittiwake sails"),
            ("<h2>1. The harbour #</h2>", "1. The harbour #"),
            ("<h2><a href=\"#map\">The map</a> of\n the sound</h2>", "The map of the sound"),
        ] {
            let chapter = try chapter("<p>Ahead</p>\n    \(heading)\n    <p>Astern</p>")

            XCTAssertEqual(chapter.text, "Ahead\n\n\(label)\n\nAstern")
            XCTAssertEqual(chapter.headings.map(\.text), [label])
            XCTAssertEqual(chapter.headings.map(\.level), [2])
        }
    }

    // MARK: - Lists

    /// A list is a list however the file indents it. The marks its items hold
    /// as words are read, and the number that only a numbered list's kind
    /// gives is left out, as in every other format.
    func testAnIndentedListReadsItsItemsWords() throws {
        for (kind, items, expected) in [
            ("pl", ["1. Cast off", "2. <em>Haul</em> in"], "1. Cast off\n\n2. Haul in"),
            ("ol", ["Cast off", "<em>Haul</em> in"], "Cast off\n\nHaul in"),
            ("ul", ["- 40 degrees", "<p>Two</p><p>paragraphs</p>"], "- 40 degrees\n\nTwo\n\nparagraphs"),
        ] {
            let list = "\n        <list type=\"\(kind)\">\n" + items.map { "            <li>\n                \($0)\n            </li>\n" }.joined() + "        </list>\n"

            XCTAssertEqual(try reading("<p>Ahead</p>\(list)<p>Astern</p>"), "Ahead\n\n\(expected)\n\nAstern")
        }
    }

    /// A list in an item of a list stays in that item, and so does what
    /// follows it there.
    func testAListInAListStaysInItsItem() throws {
        let body = """
            <list type="ol">
              <li>Charts
                <list type="ul">
                  <li><a href="#north">North</a></li>
                  <li><p>South</p><p>and west</p></li>
                </list>
                of <em>both</em> coasts
              </li>
              <li/>
              <li>Tides</li>
            </list>
            """

        XCTAssertEqual(
            try markdown(body),
            "1. Charts\n\n   - [North](<#north>)\n   - South\n\n     and west\n\n   of *both* coasts\n3. Tides"
        )
        XCTAssertEqual(try reading(body), "Charts\n\nNorth\n\nSouth\n\nand west\n\nof both coasts\n\nTides")
    }

    // MARK: - Blocks

    /// The words of two blocks never run together, though nothing stands
    /// between them in the file, and those of a citation stay in their
    /// sentence.
    func testEveryBlockIsAParagraph() throws {
        for (body, expected) in [
            ("<dl><dt>Ebb</dt><dd>The tide going out</dd><dt>Flood</dt><dd>coming in</dd></dl>", "Ebb\n\nThe tide going out\n\nFlood\n\ncoming in"),
            ("<div>One</div><div>Two</div>", "One\n\nTwo"),
            ("<poem><title>Ebb</title><linegroup><line>Low</line><line>water</line></linegroup><author>A. Sample</author></poem>", "Ebb\n\nLow\n\nwater\n\nA. Sample"),
            ("<p>Ahead</p><sidebar><hd>Tip</hd>Arrive early.</sidebar><note><p>1. See the map.</p></note>", "Ahead\n\nTip\n\nArrive early.\n\n1. See the map."),
            ("<bridgehead>North</bridgehead><byline>A. Sample</byline>", "North\n\nA. Sample"),
            ("<list type=\"pl\"><li><lic>Moorings</lic><lic>12</lic></li></list>", "Moorings 12"),
            ("<poem><line><linenum>5</linenum>Low water</line></poem>", "5 Low water"),
            ("<p>See <cite><title>Moorings</title>, <author>A. Sample</author></cite>.</p>", "See Moorings, A. Sample."),
        ] {
            XCTAssertEqual(try reading(body), expected)
        }
    }

    /// A line break is one, as in a web page or an EPUB, wherever the file
    /// breaks its own lines. Two in a row end the paragraph, and one with no
    /// words before or after it is nothing.
    func testALineBreakIsALineBreak() throws {
        for (body, expected) in [
            ("<p>Low<br/>water</p>", "Low\nwater"),
            ("<p>\n  Low <br/>\n  <em>water</em>\n</p>", "Low\nwater"),
            ("<p>春は曙<br/>やうやう白く</p>", "春は曙\nやうやう白く"),
            ("<p>Low<br/> <br/>water</p>", "Low\n\nwater"),
            ("<p><br/>Low water<br/></p><p>Ebb</p>", "Low water\n\nEbb"),
            ("<list type=\"ul\"><li>Low<br/>water</li></list>", "Low\nwater"),
            ("<blockquote>Low<br/>water</blockquote>", "Low\nwater"),
            ("<table><tr><td>Low<br/>water</td><td>noon</td></tr></table>", "Low\nwater noon"),
        ] {
            XCTAssertEqual(try reading(body), expected, body)
        }
    }

    /// A quotation holds all of its paragraphs and lists.
    func testAQuotationHoldsItsParagraphs() throws {
        let body = "<p>Ahead</p>\n  <blockquote>\n    <p>- Low</p>\n    <list type=\"ul\"><li>water</li></list>\n  </blockquote>\n  <p>Astern</p>"

        XCTAssertEqual(try markdown(body), "Ahead\n\n> \\- Low\n>\n> - water\n\nAstern")
        XCTAssertEqual(try reading(body), "Ahead\n\n- Low\n\nwater\n\nAstern")
    }

    // MARK: - Pages

    /// A page number is never read, wherever it stands, and the words beside
    /// it stay one space apart.
    func testAPageNumberInAnyBlockIsNotRead() throws {
        for (body, expected) in [
            ("<p>The tide <pagenum>4</pagenum> <em>turns</em></p>", "The tide turns"),
            ("<p>The tide<em><pagenum>4</pagenum> turns</em></p>", "The tide turns"),
            ("<p><em><pagenum>4</pagenum>The tide</em> turns</p>", "The tide turns"),
            ("<h2>\n  <pagenum>4</pagenum>\n  The tide</h2>", "The tide"),
            ("<list type=\"ol\"><li>\n  <pagenum>4</pagenum>\n  The tide</li> <pagenum>5</pagenum> <li>turns</li></list>", "The tide\n\nturns"),
            ("<blockquote><pagenum>4</pagenum><p>The tide</p></blockquote>", "The tide"),
            ("<p>The tide<br/> <pagenum>4</pagenum> <em>turns</em></p>", "The tide\nturns"),
        ] {
            let chapter = try chapter(body)

            XCTAssertEqual(chapter.text, expected, body)
            XCTAssertEqual(chapter.pages.first?.label, "4", body)
        }
    }

    // MARK: - Without Pages

    /// Read without pages, as a book from before pages is compared with its
    /// file, the Markdown is what that release wrote, byte for byte.
    func testReadingWithoutPagesIsAsBefore() throws {
        let body = """
            <h1>
                1. Moorings</h1>
              <p>The <em>Kittiwake </em>sails<br/>at <strong>noon</strong>.</p>
              <list type="ol"><li>Cast <a href="#off">off</a></li><li><list><li>Haul<pagenum>4</pagenum></li></list></li></list>
              <blockquote>Low <a id="w">water</a></blockquote><poem><line>Ebb</line><line>Flood</line></poem>
              <table><caption>Boats</caption><tr><td>1. Fulmar</td><td>*</td></tr></table><hr/><hd>Tip</hd><div>One</div><div>Two</div>
            """

        XCTAssertEqual(try markdown(body, includesPages: false), """
            #
                1. Moorings


            The *Kittiwake *sails
            at **noon**.


            1. Cast [off](#off)
            2.
                - Haul
            [Page 4]


            > Low [water]

            Ebb
            Flood


            Boats

            1\\. Fulmar \\*

            ---

            ## Tip

            OneTwo
            """)
    }

    // MARK: - Helpers

    /// The Markdown of a DAISY 3 book whose one section holds `body`.
    private func markdown(_ body: String, includesPages: Bool = true) throws -> String {
        let dtbook = "<dtbook xmlns=\"http://www.daisy.org/z3986/2005/dtbook/\"><book><bodymatter><level1>\(body)</level1></bodymatter></book></dtbook>"
        return try DTBookToMarkdownConverter(data: Data(dtbook.utf8), file: "book.xml", includesPages: includesPages).convert().markdown
    }

    /// The chapter that Markdown is read as, as a book's text is.
    private func chapter(_ body: String) throws -> Chapter {
        try MarkdownDocParser.parseChapter(markdown: markdown(body), title: "", includeNavigationHeadings: true)
    }

    /// The words of that chapter.
    private func reading(_ body: String) throws -> String {
        try chapter(body).text
    }
}
